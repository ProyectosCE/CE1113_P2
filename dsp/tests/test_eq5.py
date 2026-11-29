"""Pruebas del ecualizador de 5 bandas (EQ5) diseñado en punto flotante.

Revisan:
  - que cada banda sola baje -12 dB en su frecuencia y casi nada lejos de ella,
  - que el EQ5 nunca refuerce (solo atenúa) y que todas las etapas sean estables,
  - que una banda apagada sea exactamente una etapa identidad,
  - que el EQ5 solo se acepte a 44,1 kHz cuando hay bandas encendidas,
  - que la cadena del hardware tenga 8 etapas: 3 del filtro de SW[1:0] y 5 del EQ5.

Uso:
    pytest dsp -v
"""

import numpy as np
import pytest

from filter_config import (
    CHAIN_FILTERS,
    EQ5,
    EQ5_OFF,
    EQ5_SAMPLE_RATE,
    EQ5_STAGES,
    FILTER_NAMES,
    HW_STAGES,
    IDENTITY,
    NUM_STAGES,
    SAMPLE_RATES,
    build_chain,
    build_eq5,
    build_filters,
)
from test_filters import gain_db, is_stable, pole_radius

FS = EQ5_SAMPLE_RATE
BANDS = EQ5["bands_hz"]
ALL_ON = (True,) * EQ5_STAGES

# Frecuencias de 20 Hz a 21 kHz para revisar la respuesta completa
SWEEP = np.geomspace(20, 21000, 400)


def only_band(index: int) -> tuple[bool, ...]:
    """Bandas con solo la banda index encendida."""
    return tuple(i == index for i in range(EQ5_STAGES))


# Parámetros
def test_parametros_acordados():
    assert BANDS == (100.0, 400.0, 1500.0, 4000.0, 10000.0)
    assert EQ5["gain_db"] == -12.0
    assert EQ5["q"] == 1.0
    assert EQ5_STAGES == len(BANDS) == 5
    assert HW_STAGES == NUM_STAGES + EQ5_STAGES == 8


# Cada banda sola
@pytest.mark.parametrize("index", range(EQ5_STAGES))
def test_banda_sola_baja_12_db_en_su_frecuencia(index):
    stages = build_eq5(FS, only_band(index))
    assert gain_db(stages, BANDS[index], FS) == pytest.approx(-12.0, abs=0.01)


@pytest.mark.parametrize("index", range(EQ5_STAGES))
def test_banda_sola_casi_no_cambia_lejos(index):
    # Tres octavas por arriba y por abajo (las que caen en 20 Hz - 20 kHz)
    stages = build_eq5(FS, only_band(index))
    f0 = BANDS[index]
    far = [f for f in (f0 / 8, f0 * 8) if 20 <= f <= 20000]
    assert far, "debe haber al menos una frecuencia lejana para revisar"
    for f in far:
        assert gain_db(stages, f, FS) > -0.3, f"{f:.0f} Hz"


@pytest.mark.parametrize("index", range(EQ5_STAGES))
def test_banda_sola_solo_atenua(index):
    stages = build_eq5(FS, only_band(index))
    assert max(gain_db(stages, f, FS) for f in SWEEP) <= 1e-6


@pytest.mark.parametrize("index", range(EQ5_STAGES))
def test_solo_la_banda_encendida_es_peaking(index):
    stages = build_eq5(FS, only_band(index))
    for number, stage in enumerate(stages):
        if number == index:
            assert stage != IDENTITY
            assert stage.b1 == stage.a1   # relación del peaking
        else:
            assert stage == IDENTITY


# Todas las bandas
def test_todas_las_bandas_atenuan_al_menos_12_db_en_cada_frecuencia():
    # Las campanas vecinas se suman: cada frecuencia central baja de -12 dB a -17 dB
    stages = build_eq5(FS, ALL_ON)
    for f0 in BANDS:
        assert -17.0 < gain_db(stages, f0, FS) <= -12.0, f"{f0:.0f} Hz"


def test_todas_las_bandas_solo_atenuan():
    stages = build_eq5(FS, ALL_ON)
    assert max(gain_db(stages, f, FS) for f in SWEEP) <= 1e-6


def test_todas_las_bandas_son_estables():
    for number, stage in enumerate(build_eq5(FS, ALL_ON)):
        assert is_stable(stage), f"banda {number} inestable: {stage}"
        assert pole_radius(stage) < 1


def test_todas_apagadas_es_identidad():
    assert build_eq5(FS) == [IDENTITY] * EQ5_STAGES
    assert build_eq5(FS, EQ5_OFF) == [IDENTITY] * EQ5_STAGES


# Frecuencias de muestreo y argumentos
@pytest.mark.parametrize("fs", [fs for fs in SAMPLE_RATES if fs != EQ5_SAMPLE_RATE])
@pytest.mark.parametrize("index", range(EQ5_STAGES))
def test_con_bandas_encendidas_solo_acepta_44100(fs, index):
    with pytest.raises(ValueError, match="solo está diseñado"):
        build_eq5(fs, only_band(index))


@pytest.mark.parametrize("fs", SAMPLE_RATES)
def test_apagado_acepta_todas_las_fs(fs):
    assert build_eq5(fs, EQ5_OFF) == [IDENTITY] * EQ5_STAGES


def test_fs_no_soportada():
    with pytest.raises(ValueError):
        build_eq5(22050, EQ5_OFF)


@pytest.mark.parametrize("bands", [(), (True,), (True,) * 4, (True,) * 6])
def test_cantidad_de_bandas_incorrecta(bands):
    with pytest.raises(ValueError, match="5 bandas"):
        build_eq5(FS, bands)


# Cadena del hardware
@pytest.mark.parametrize("fs", SAMPLE_RATES)
@pytest.mark.parametrize("name", CHAIN_FILTERS)
def test_cadena_tiene_8_etapas(fs, name):
    assert len(build_chain(fs, name)) == HW_STAGES


@pytest.mark.parametrize("fs", SAMPLE_RATES)
@pytest.mark.parametrize("name", FILTER_NAMES)
def test_cadena_con_eq5_apagado_es_el_filtro_mas_identidades(fs, name):
    chain = build_chain(fs, name)
    assert chain[:NUM_STAGES] == build_filters(fs)[name]
    assert chain[NUM_STAGES:] == [IDENTITY] * EQ5_STAGES


def test_cadena_sin_filtro_y_sin_eq5_es_toda_identidad():
    assert build_chain(FS) == [IDENTITY] * HW_STAGES


@pytest.mark.parametrize("name", CHAIN_FILTERS)
def test_cadena_pone_el_eq5_despues_del_filtro(name):
    chain = build_chain(FS, name, ALL_ON)
    assert chain[NUM_STAGES:] == build_eq5(FS, ALL_ON)
    expected_first = ([IDENTITY] * NUM_STAGES if name == "bypass"
                      else build_filters(FS)[name])
    assert chain[:NUM_STAGES] == expected_first


def test_cadena_filtro_desconocido():
    with pytest.raises(ValueError, match="Filtro desconocido"):
        build_chain(FS, "lowpass")


def test_cadena_rechaza_eq5_a_8000():
    with pytest.raises(ValueError, match="solo está diseñado"):
        build_chain(8000, "highpass", ALL_ON)
