"""Pruebas de los encabezados de C generados por generate_c_header.py.

Revisan que las tablas de coeficientes del firmware (coeficientes_dsp.h: los
filtros de SW[1:0] con 8 etapas, las 5 bandas del ecualizador de 5 bandas y la
identidad) estén al día con el modelo, que sus valores sean los mismos de los
vectores de 44,1 kHz con los que se verificó el hardware y que todos quepan en
los 18 bits de COEF_DATA; y que los vectores de la prueba en la placa
(tests/hex-dsp/vectores_dsp.h) estén al día.

Uso:
    pytest dsp -v
"""

import re

import pytest

from filter_config import EQ5, EQ5_STAGES, FILTER_NAMES, HW_STAGES, NUM_STAGES
from fixed_coefficients import COEF_BITS
from fixed_point import fits, from_hex, to_unsigned
from generate_c_header import (
    COEF_PER_STAGE,
    FIRMWARE_FS,
    HEADER_PATH,
    NUM_COEF,
    VECTORS_HEADER_PATH,
    header_text,
    vectors_header_text,
)
from generate_vectors import VECTORS_DIR


def array_values(name: str) -> list[int]:
    """Lee los enteros de un arreglo del encabezado tal como están escritos en el archivo."""
    text = HEADER_PATH.read_text()
    body = text.split(f"{name}[", 1)[1].split("= {", 1)[1].split("};", 1)[0]
    body = re.sub(r"/\*.*?\*/", "", body, flags=re.DOTALL)   # sin comentarios
    return [int(v) for v in re.findall(r"-?\d+", body)]


def table_values() -> list[list[int]]:
    """Las filas de coeficientes_dsp (40 enteros por filtro)."""
    values = array_values("coeficientes_dsp")
    assert len(values) == len(FILTER_NAMES) * NUM_COEF
    return [values[i:i + NUM_COEF] for i in range(0, len(values), NUM_COEF)]


def test_encabezado_al_dia():
    assert HEADER_PATH.read_text() == header_text(), (
        "coeficientes_dsp.h no coincide con el modelo: correr "
        "python dsp/model/generate_c_header.py")


@pytest.mark.parametrize("index, name", list(enumerate(FILTER_NAMES)))
def test_tabla_igual_a_los_vectores(index, name):
    # Cada fila tiene las 8 etapas del hardware, con el ecualizador de 5 bandas
    # apagado: lo mismo que coefs.hex de los vectores de 44,1 kHz
    lines = (VECTORS_DIR / str(FIRMWARE_FS) / name / "coefs.hex").read_text().splitlines()
    expected = [from_hex(line, COEF_BITS) for line in lines]
    assert len(table_values()[index]) == NUM_COEF == 40
    assert table_values()[index] == expected


@pytest.mark.parametrize("index, name", list(enumerate(FILTER_NAMES)))
def test_bits_que_recibe_el_hardware(index, name):
    # El driver escribe el entero en 32 bits y el hardware toma los bits 17:0
    lines = (VECTORS_DIR / str(FIRMWARE_FS) / name / "coefs.hex").read_text().splitlines()
    for value, line in zip(table_values()[index], lines):
        assert fits(value, COEF_BITS)
        assert to_unsigned(value, 32) & ((1 << COEF_BITS) - 1) == int(line, 16)


def test_vectores_al_dia():
    assert VECTORS_HEADER_PATH.read_text() == vectors_header_text(), (
        "tests/hex-dsp/vectores_dsp.h no coincide con dsp/vectors/44100: correr "
        "python dsp/model/generate_c_header.py")


# Ecualizador de 5 bandas
def test_tabla_de_bandas_igual_a_los_vectores():
    # La banda i de coeficientes_eq5 es la etapa 3 + i de eq5_todas
    lines = (VECTORS_DIR / str(FIRMWARE_FS) / "eq5_todas" / "coefs.hex").read_text().splitlines()
    expected = [from_hex(line, COEF_BITS) for line in lines]
    bands = array_values("coeficientes_eq5")
    assert len(bands) == EQ5_STAGES * COEF_PER_STAGE == 25
    assert bands == expected[NUM_STAGES * COEF_PER_STAGE:]


@pytest.mark.parametrize("index", range(EQ5_STAGES))
def test_banda_igual_a_su_caso_de_vectores(index):
    # La banda sola (eq5_100, eq5_400, ...) usa la misma etapa en la misma posición
    case = f"eq5_{EQ5['bands_hz'][index]:.0f}"
    lines = (VECTORS_DIR / str(FIRMWARE_FS) / case / "coefs.hex").read_text().splitlines()
    expected = [from_hex(line, COEF_BITS) for line in lines]
    start = (NUM_STAGES + index) * COEF_PER_STAGE
    bands = array_values("coeficientes_eq5")
    assert bands[index * COEF_PER_STAGE:(index + 1) * COEF_PER_STAGE] == \
        expected[start:start + COEF_PER_STAGE]


def test_identidad():
    assert array_values("coeficientes_identidad") == [1 << 15, 0, 0, 0, 0]


def test_tamanos_del_encabezado():
    text = HEADER_PATH.read_text()
    for define, value in (("DSP_COEF_ETAPAS", HW_STAGES), ("DSP_COEF_ETAPAS_FILTRO", NUM_STAGES),
                          ("DSP_COEF_BANDAS", EQ5_STAGES), ("DSP_COEF_POR_ETAPA", COEF_PER_STAGE)):
        assert re.search(rf"#define {define}\s+{value}u", text), define
