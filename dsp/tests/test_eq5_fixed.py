"""Pruebas en punto fijo del ecualizador de 5 bandas y del margen entre etapas.

Revisan:
  - los enteros Q3.15 del EQ5 y de la cadena de 8 etapas (40 coeficientes),
  - que la ganancia de cada banda siga cerca de -12 dB después de cuantizar
    (la de 100 Hz queda en -11,87 dB, documentado),
  - que con el EQ5 apagado la cadena de 8 etapas dé bit a bit lo mismo que
    las 3 etapas de cada filtro,
  - que la salida vuelva exactamente a 0 en silencio (sin ciclos límite),
  - que el margen de 2 bits evite la saturación dentro de las etapas en el
    peor caso (ecualizador de 3 bandas seguido del EQ5 completo).

Uso:
    pytest dsp -v
"""

import numpy as np
import pytest
from scipy import signal

from filter_config import (
    CHAIN_FILTERS,
    EQ5,
    EQ5_SAMPLE_RATE,
    EQ5_STAGES,
    FILTER_NAMES,
    HW_STAGES,
    NUM_STAGES,
    SAMPLE_RATES,
)
from fixed_coefficients import (
    COEF_BITS,
    FixedBiquad,
    build_fixed_chain,
    build_fixed_eq5,
    build_fixed_filters,
    peak_gain_db,
    to_float_stage,
)
from fixed_model import (
    DEFAULT_STATE_BITS,
    HEADROOM_BITS,
    SAMPLE_BITS,
    FixedBiquadCascade,
    headroom_bits_for,
    process_fixed,
)
from fixed_point import check_fits
from test_fixed_model import EXTREME_INPUTS, GAIN_2, IDENTITY, noise, signal_then_silence

FS = EQ5_SAMPLE_RATE
BANDS = EQ5["bands_hz"]
ALL_ON = (True,) * EQ5_STAGES
T = np.arange(4000) / FS


def only_band(index: int) -> tuple[bool, ...]:
    return tuple(i == index for i in range(EQ5_STAGES))


def to_int16(x: np.ndarray) -> np.ndarray:
    return np.clip(np.round(x * 32767), -32768, 32767).astype(np.int16)


# Señales fuertes que saturaban por dentro antes del margen
STRONG_INPUTS = {
    "cuadrada 100 Hz 0.99": to_int16(0.99 * np.sign(np.sin(2 * np.pi * 100 * T))),
    "cuadrada 1 kHz 0.99": to_int16(0.99 * np.sign(np.sin(2 * np.pi * 1000 * T))),
    "ruido 0.99": noise(4000, 0.99, seed=5),
}


def stage_saturations(stages: list[FixedBiquad], x: np.ndarray) -> tuple[np.ndarray, int, int]:
    """Procesa x y devuelve (salida, saturaciones en etapas, en la salida)."""
    cascade = FixedBiquadCascade(stages)
    y = np.array([cascade.process_sample(int(s)) for s in x], dtype=np.int16)
    inside = sum(stage.saturations for stage in cascade.stages)
    return y, inside, cascade.output_saturations


def float_reference(stages: list[FixedBiquad], x: np.ndarray) -> np.ndarray:
    """Misma cascada (coeficientes cuantizados) calculada en punto flotante."""
    y = x.astype(float)
    for stage in stages:
        f = to_float_stage(stage)
        y = signal.lfilter(f.b, f.a, y)
    return y


# Enteros del EQ5 y de la cadena
def test_banda_apagada_es_identidad_entera():
    assert build_fixed_eq5(FS) == [IDENTITY] * EQ5_STAGES
    assert IDENTITY == FixedBiquad(32768, 0, 0, 0, 0)


@pytest.mark.parametrize("index", range(EQ5_STAGES))
def test_banda_cuantizada_conserva_a1_igual_b1(index):
    stage = build_fixed_eq5(FS, only_band(index))[index]
    assert stage.a1 == stage.b1


@pytest.mark.parametrize("index", range(EQ5_STAGES))
def test_banda_cuantizada_es_estable(index):
    stage = to_float_stage(build_fixed_eq5(FS, only_band(index))[index])
    assert max(abs(np.roots(stage.a))) < 1


@pytest.mark.parametrize("fs", SAMPLE_RATES)
@pytest.mark.parametrize("name", CHAIN_FILTERS)
def test_cadena_entera_tiene_40_coeficientes_de_18_bits(fs, name):
    bands = ALL_ON if fs == FS else (False,) * EQ5_STAGES
    chain = build_fixed_chain(fs, name, bands)
    values = [v for stage in chain for v in stage]
    assert len(chain) == HW_STAGES
    assert len(values) == HW_STAGES * 5 == 40
    for v in values:
        check_fits(v, COEF_BITS, "coeficiente")


# Ganancia de cada banda después de cuantizar
@pytest.mark.parametrize("index", range(EQ5_STAGES))
def test_ganancia_cuantizada_cerca_de_12_db(index):
    stage = to_float_stage(build_fixed_eq5(FS, only_band(index))[index])
    assert peak_gain_db(stage, BANDS[index], FS) == pytest.approx(-12.0, abs=0.2)


def test_banda_de_100_hz_queda_en_11_87_db():
    # Polo en 0,986: el redondeo a Q3.15 le quita 0,13 dB de atenuación.
    # Aceptado en la Fase 8 (no se oye) y documentado.
    stage = to_float_stage(build_fixed_eq5(FS, only_band(0))[0])
    assert peak_gain_db(stage, 100, FS) == pytest.approx(-11.87, abs=0.02)


@pytest.mark.parametrize("index", range(EQ5_STAGES))
def test_ganancia_medida_en_punto_fijo(index):
    # Seno de amplitud 0.5 en la frecuencia de la banda; se mide el segundo medio
    f0 = BANDS[index]
    t = np.arange(FS) / FS
    x = to_int16(0.5 * np.sin(2 * np.pi * f0 * t))
    y, _ = process_fixed(x, build_fixed_chain(FS, "bypass", only_band(index)))
    steady = slice(FS // 2, FS)
    gain = 20 * np.log10(np.std(y[steady].astype(float)) / np.std(x[steady].astype(float)))
    assert gain == pytest.approx(-12.0, abs=0.2)


# EQ5 apagado: la cadena de 8 etapas no cambia nada
@pytest.mark.parametrize("fs", SAMPLE_RATES)
@pytest.mark.parametrize("name", FILTER_NAMES)
def test_eq5_apagado_bit_a_bit_igual_a_las_3_etapas(fs, name):
    x = np.concatenate([noise(2000, 0.5, seed=fs), EXTREME_INPUTS["ruido a escala completa"]])
    y8, s8 = process_fixed(x, build_fixed_chain(fs, name))
    y3, s3 = process_fixed(x, build_fixed_filters(fs)[name])
    np.testing.assert_array_equal(y8, y3)
    assert s8 == s3


@pytest.mark.parametrize("fs", SAMPLE_RATES)
def test_cadena_toda_identidad_no_altera_la_senal(fs):
    x = np.concatenate([noise(2000, 1.0), [32767, -32768, 0, 1, -1]]).astype(np.int16)
    y, saturations = process_fixed(x, build_fixed_chain(fs))
    np.testing.assert_array_equal(y, x)
    assert saturations == 0


# Silencio: sin ciclos límite
SILENCE_CASES = ([("bypass", only_band(i)) for i in range(EQ5_STAGES)]
                 + [(name, ALL_ON) for name in CHAIN_FILTERS])


@pytest.mark.parametrize("name, bands", SILENCE_CASES)
def test_vuelve_exactamente_a_cero_en_silencio(name, bands):
    y, _ = process_fixed(signal_then_silence(FS), build_fixed_chain(FS, name, bands))
    assert not np.any(y[-2000:])


# Margen entre etapas
def test_margen_de_2_bits():
    assert HEADROOM_BITS == 2
    assert headroom_bits_for(DEFAULT_STATE_BITS) == 2
    assert headroom_bits_for(SAMPLE_BITS) == 0   # con 16 bits no hay espacio
    cascade = FixedBiquadCascade([IDENTITY])
    assert cascade.extra_bits == DEFAULT_STATE_BITS - SAMPLE_BITS - HEADROOM_BITS == 6


def test_muestra_maxima_vale_un_cuarto_de_la_escala_interna():
    cascade = FixedBiquadCascade([IDENTITY])
    seen = []
    cascade.stages[0].process = lambda x: seen.append(x) or x
    cascade.process_sample(32767)
    assert seen == [32767 << 6]
    assert seen[0] < (1 << (DEFAULT_STATE_BITS - 1)) // 4


def test_ganancia_2_satura_la_salida_y_no_la_etapa():
    # Con margen, la etapa puede valer 2 veces la escala completa; la que
    # satura es la salida de 16 bits, y eso también cuenta (SATURO)
    x = np.array([30000, -30000, 20000, -20000, 100, -100], dtype=np.int16)
    y, inside, output = stage_saturations([GAIN_2], x)
    assert y.tolist() == [32767, -32768, 32767, -32768, 200, -200]
    assert (inside, output) == (0, 4)


@pytest.mark.parametrize("signal_name", STRONG_INPUTS)
@pytest.mark.parametrize("name", CHAIN_FILTERS)
def test_con_margen_no_satura_dentro_de_las_etapas(name, signal_name):
    stages = build_fixed_chain(FS, name, ALL_ON)
    _, inside, _ = stage_saturations(stages, STRONG_INPUTS[signal_name])
    assert inside == 0


@pytest.mark.parametrize("signal_name", STRONG_INPUTS)
@pytest.mark.parametrize("name", CHAIN_FILTERS)
def test_con_margen_igual_al_flotante_donde_la_salida_cabe(name, signal_name):
    # Donde la salida ideal cabe en 16 bits, el error es de 1 LSB como máximo.
    # Donde no cabe, la salida se satura (eso no se puede evitar sin bajar el volumen).
    x = STRONG_INPUTS[signal_name]
    stages = build_fixed_chain(FS, name, ALL_ON)
    y, _ = process_fixed(x, stages)
    ideal = float_reference(stages, x)
    fits = np.abs(ideal) < 32767
    assert fits.mean() > 0.9
    assert np.max(np.abs(y[fits] - ideal[fits])) <= 1.0


def test_sin_margen_el_eq5_satura_por_dentro():
    # Documenta el problema que resuelve el margen: con 0 bits de margen la
    # cuadrada fuerte satura las etapas del EQ5 y la salida se aleja del ideal
    x = STRONG_INPUTS["cuadrada 1 kHz 0.99"]
    stages = build_fixed_chain(FS, "bypass", ALL_ON)
    cascade = FixedBiquadCascade(stages)
    cascade.extra_bits = DEFAULT_STATE_BITS - SAMPLE_BITS   # sin margen
    y = np.array([cascade.process_sample(int(s)) for s in x], dtype=np.int16)
    assert sum(stage.saturations for stage in cascade.stages) > 100
    assert np.max(np.abs(y - float_reference(stages, x))) > 1000


@pytest.mark.parametrize("signal_name", EXTREME_INPUTS)
def test_peor_caso_ecualizador_mas_eq5_con_entradas_extremas(signal_name):
    # Las 8 etapas activas. El modelo lanzaría OverflowError si el acumulador
    # se desbordara; además ninguna etapa debe saturar gracias al margen.
    stages = build_fixed_chain(FS, "equalizer", ALL_ON)
    assert sum(stage != IDENTITY for stage in stages) == NUM_STAGES + EQ5_STAGES
    y, inside, _ = stage_saturations(stages, EXTREME_INPUTS[signal_name])
    assert y.dtype == np.int16
    assert inside == 0


def test_cargar_coeficientes_borra_las_saturaciones():
    # Como escribir COEF_DATA en el hardware, que borra STATUS.SATURO: después de cargar
    # coeficientes nuevos no quedan saturaciones contadas, tampoco las de la salida final
    cascade = FixedBiquadCascade([GAIN_2])
    for s in (30000, -30000):
        cascade.process_sample(s)
    assert cascade.output_saturations == 2 and cascade.saturations == 2
    cascade.load_coefficients([IDENTITY])
    assert cascade.output_saturations == 0 and cascade.saturations == 0
