"""Pruebas de los vectores de prueba de dsp/vectors/.

La verificación principal recalcula la salida esperada con el modelo
bit-exacto a partir del input.hex que está en el repositorio. Así se detecta
si el modelo o los coeficientes cambiaron sin regenerar los vectores, y la
prueba da el mismo resultado en cualquier máquina.

Uso:
    pytest dsp -v
"""

from pathlib import Path

import numpy as np
import pytest

from filter_config import EQ5_SAMPLE_RATE, FILTER_NAMES, NUM_STAGES, SAMPLE_RATES
from fixed_coefficients import COEF_BITS, build_fixed_filters
from fixed_model import SAMPLE_BITS, process_fixed
from fixed_point import from_hex
from generate_vectors import (
    ALL_CASES,
    EQ5_CASES,
    MODES,
    NUM_COEF,
    SEGMENTS,
    VECTORS_DIR,
    build_input,
    case_coefficients,
    case_names,
    expected_output,
    readme_text,
    segment_starts,
)

CASES = ALL_CASES
IDENTITY_STAGE = [1 << 15, 0, 0, 0, 0]   # b0 = 1.0 en Q3.15
TOTAL_SAMPLES = sum(n for _, n, _ in SEGMENTS)

# Señales calculadas solo con enteros: deben coincidir exactamente en
# cualquier máquina (las de senos, chirp y ruido usan decimales)
EXACT_SEGMENTS = ("impulso", "escalon_pos", "escalon_neg", "extremos", "silencio")

def read_hex(path: Path, bits: int) -> list[int]:
    lines = path.read_text().splitlines()
    digits = (bits + 3) // 4
    for line in lines:
        assert len(line) == digits, f"{path}: '{line}' no tiene {digits} dígitos"
        assert line == line.upper(), f"{path}: '{line}' debe ir en mayúsculas"
    return [from_hex(line, bits) for line in lines]

def case_dir(fs: int, mode: str) -> Path:
    return VECTORS_DIR / str(fs) / mode

# Estructura
@pytest.mark.parametrize("fs, mode", CASES)
def test_cada_caso_tiene_sus_tres_archivos(fs, mode):
    for name in ("coefs.hex", "input.hex", "expected.hex"):
        assert (case_dir(fs, mode) / name).is_file()

def test_readme_al_dia():
    assert (VECTORS_DIR / "README.md").read_text() == readme_text()

# Contenido
@pytest.mark.parametrize("fs, mode", CASES)
def test_coeficientes_al_dia(fs, mode):
    coefs = read_hex(case_dir(fs, mode) / "coefs.hex", COEF_BITS)
    assert len(coefs) == NUM_COEF == 40
    assert coefs == case_coefficients(fs, mode)

@pytest.mark.parametrize("fs, mode", CASES)
def test_entrada_tiene_la_longitud_y_las_senales_exactas(fs, mode):
    samples = read_hex(case_dir(fs, mode) / "input.hex", SAMPLE_BITS)
    assert len(samples) == TOTAL_SAMPLES

    generated = build_input(fs).tolist()
    for name, start, end in segment_starts():
        if name in EXACT_SEGMENTS:
            assert samples[start:end + 1] == generated[start:end + 1], name

@pytest.mark.parametrize("fs", SAMPLE_RATES)
def test_misma_entrada_en_todos_los_modos(fs):
    inputs = [(case_dir(fs, mode) / "input.hex").read_text() for mode in case_names(fs)]
    assert all(text == inputs[0] for text in inputs)

@pytest.mark.parametrize("fs, mode", CASES)
def test_salida_esperada_coincide_con_el_modelo(fs, mode):
    # Verificación principal: el modelo actual, con la entrada del repo,
    # debe dar exactamente expected.hex
    samples = np.array(read_hex(case_dir(fs, mode) / "input.hex", SAMPLE_BITS), dtype=np.int16)
    expected = read_hex(case_dir(fs, mode) / "expected.hex", SAMPLE_BITS)
    assert expected_output(fs, mode, samples).tolist() == expected

# Propiedades esperadas
@pytest.mark.parametrize("fs", SAMPLE_RATES)
def test_bypass_igual_a_la_entrada(fs):
    folder = case_dir(fs, "bypass")
    assert (folder / "expected.hex").read_text() == (folder / "input.hex").read_text()


@pytest.mark.parametrize("fs, mode", CASES)
def test_termina_en_silencio_exacto(fs, mode):
    expected = read_hex(case_dir(fs, mode) / "expected.hex", SAMPLE_BITS)
    assert expected[-100:] == [0] * 100

# Ocho etapas y ecualizador de 5 bandas
def test_casos_del_eq5_solo_a_44100():
    assert len(EQ5_CASES) == 10
    for fs in SAMPLE_RATES:
        folders = {p.name for p in (VECTORS_DIR / str(fs)).iterdir() if p.is_dir()}
        expected = set(MODES) | (set(EQ5_CASES) if fs == EQ5_SAMPLE_RATE else set())
        assert folders == expected, fs


@pytest.mark.parametrize("fs, mode", [(fs, m) for fs in SAMPLE_RATES for m in MODES])
def test_modos_de_sw_tienen_el_eq5_apagado(fs, mode):
    coefs = read_hex(case_dir(fs, mode) / "coefs.hex", COEF_BITS)
    name = "equalizer" if mode == "bypass" else mode
    first = [v for stage in build_fixed_filters(fs)[name] for v in stage]
    assert coefs[:NUM_STAGES * 5] == first
    assert coefs[NUM_STAGES * 5:] == IDENTITY_STAGE * 5


@pytest.mark.parametrize("fs, mode", [(fs, m) for fs in SAMPLE_RATES for m in FILTER_NAMES])
def test_modos_de_sw_igual_a_las_3_etapas(fs, mode):
    # Las 5 etapas identidad del EQ5 no cambian ni un bit de la salida
    samples = np.array(read_hex(case_dir(fs, mode) / "input.hex", SAMPLE_BITS), dtype=np.int16)
    expected = read_hex(case_dir(fs, mode) / "expected.hex", SAMPLE_BITS)
    y, _ = process_fixed(samples, build_fixed_filters(fs)[mode])
    assert y.tolist() == expected


@pytest.mark.parametrize("mode", EQ5_CASES)
def test_casos_del_eq5_usan_las_etapas_3_a_7(mode):
    coefs = read_hex(case_dir(EQ5_SAMPLE_RATE, mode) / "coefs.hex", COEF_BITS)
    name, bands, _ = EQ5_CASES[mode]
    stages = [coefs[i:i + 5] for i in range(0, NUM_COEF, 5)]
    first = ([IDENTITY_STAGE] * NUM_STAGES if name == "bypass"
             else [list(stage) for stage in build_fixed_filters(EQ5_SAMPLE_RATE)[name]])
    assert stages[:NUM_STAGES] == first
    for band, on in enumerate(bands):
        assert (stages[NUM_STAGES + band] != IDENTITY_STAGE) == on, f"banda {band}"


def test_eq5_ninguna_igual_a_la_entrada():
    folder = case_dir(EQ5_SAMPLE_RATE, "eq5_ninguna")
    assert (folder / "expected.hex").read_text() == (folder / "input.hex").read_text()


@pytest.mark.parametrize("mode", [m for m in EQ5_CASES if m != "eq5_ninguna"])
def test_casos_del_eq5_cambian_la_salida(mode):
    folder = case_dir(EQ5_SAMPLE_RATE, mode)
    assert (folder / "expected.hex").read_text() != (folder / "input.hex").read_text()


def test_eq5_todas_atenua_el_seno_grave():
    # El seno de 100 Hz cae en la banda de 100 Hz: en régimen debe bajar ~12 dB
    starts = {name: (start, end) for name, start, end in segment_starts()}
    start, end = starts["seno_grave"]
    folder = case_dir(EQ5_SAMPLE_RATE, "eq5_todas")
    x = np.array(read_hex(folder / "input.hex", SAMPLE_BITS)[start + 150:end + 1], dtype=float)
    y = np.array(read_hex(folder / "expected.hex", SAMPLE_BITS)[start + 150:end + 1], dtype=float)
    gain = 20 * np.log10(np.std(y) / np.std(x))
    assert -16 < gain < -10
