"""Pruebas de los encabezados de C generados por generate_c_header.py.

Revisan que la tabla de coeficientes del firmware (coeficientes_dsp.h) esté
al día con el modelo, que sus valores sean los mismos de los vectores de
44,1 kHz con los que se verificó el hardware y que todos quepan en los 18
bits de COEF_DATA; y que los vectores de la prueba en la placa
(tests/hex-dsp/vectores_dsp.h) estén al día.

Uso:
    pytest dsp -v
"""

import re

import pytest

from filter_config import FILTER_NAMES
from fixed_coefficients import COEF_BITS
from fixed_point import fits, from_hex, to_unsigned
from generate_c_header import (
    FIRMWARE_FS,
    HEADER_PATH,
    NUM_COEF,
    VECTORS_HEADER_PATH,
    header_text,
    vectors_header_text,
)
from generate_vectors import VECTORS_DIR


def table_values() -> list[list[int]]:
    """Lee los enteros de la tabla tal como están escritos en el archivo."""
    text = HEADER_PATH.read_text()
    body = text.split("= {", 1)[1].split("};", 1)[0]
    body = re.sub(r"/\*.*?\*/", "", body, flags=re.DOTALL)   # sin comentarios
    values = [int(v) for v in re.findall(r"-?\d+", body)]
    assert len(values) == len(FILTER_NAMES) * NUM_COEF
    return [values[i:i + NUM_COEF] for i in range(0, len(values), NUM_COEF)]


def test_encabezado_al_dia():
    assert HEADER_PATH.read_text() == header_text(), (
        "coeficientes_dsp.h no coincide con el modelo: correr "
        "python dsp/model/generate_c_header.py")


@pytest.mark.parametrize("index, name", list(enumerate(FILTER_NAMES)))
def test_tabla_igual_a_los_vectores(index, name):
    # La tabla del firmware tiene las 3 etapas del filtro; los vectores, las 8
    # del hardware (las 5 del EQ5 apagado son identidad)
    lines = (VECTORS_DIR / str(FIRMWARE_FS) / name / "coefs.hex").read_text().splitlines()
    expected = [from_hex(line, COEF_BITS) for line in lines]
    assert table_values()[index] == expected[:NUM_COEF]
    assert expected[NUM_COEF:] == [1 << 15, 0, 0, 0, 0] * 5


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
