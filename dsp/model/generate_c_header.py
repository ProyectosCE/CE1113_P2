"""Genera los encabezados de C de los filtros para el ARM.

1. Reproductor/sw/reproductor/coeficientes_dsp.h: tabla con los coeficientes
Q3.15 de 18 bits de los tres filtros a 44,1 kHz (la frecuencia fija del
codec), tal como los calcula fixed_coefficients.py. Son los mismos valores
de dsp/vectors/44100/<modo>/coefs.hex, pero como enteros con signo de C:
el driver los escribe en COEF_DATA y el hardware toma los bits 17:0.
2. tests/hex-dsp/vectores_dsp.h: los vectores de 44,1 kHz (entrada y salida
   esperada de cada filtro) y si el modelo satura, para la prueba bit a bit
   de dsp_filter en la placa.

Los dos archivos generados se versionan. Si cambia algún filtro en
filter_config.py, hay que regenerar los vectores y volver a correr este
script (la prueba test_c_header.py lo revisa).

Uso:
    python dsp/model/generate_c_header.py
"""

import argparse
from pathlib import Path

import numpy as np

from filter_config import BANDPASS, EQUALIZER, FILTER_NAMES, HIGHPASS, NUM_STAGES
from fixed_coefficients import FixedBiquad, build_fixed_filters
from fixed_model import SAMPLE_BITS, process_fixed
from fixed_point import from_hex
from generate_vectors import VECTORS_DIR

REPO_DIR = Path(__file__).resolve().parents[2]
HEADER_PATH = REPO_DIR / "Reproductor" / "sw" / "reproductor" / "coeficientes_dsp.h"
VECTORS_HEADER_PATH = REPO_DIR / "tests" / "hex-dsp" / "vectores_dsp.h"

# Frecuencia del codec: el firmware remuestrea todo a 44,1 kHz
FIRMWARE_FS = 44100

# Nombre de cada filtro en los comentarios del encabezado (orden de FILTER_NAMES)
C_NAMES = {
    "highpass": "pasa-altos",
    "bandpass": "pasa-banda",
    "equalizer": "ecualizador de 3 bandas",
}

NUM_COEF = NUM_STAGES * len(FixedBiquad._fields)   # 15


def _description_lines() -> list[str]:
    """Parámetros de cada filtro, para el comentario del encabezado."""
    eq = EQUALIZER
    return [
        f" *   [0] pasa-altos: Butterworth de segundo orden, corte en {HIGHPASS['f0']:.0f} Hz",
        f" *   [1] pasa-banda: {BANDPASS['f_low']:.0f} Hz a {BANDPASS['f_high']:.0f} Hz",
        f" *   [2] ecualizador: preganancia {eq['pre_gain_db']:+.0f} dB, "
        f"low-shelf {eq['low_shelf']['f0']:.0f} Hz {eq['low_shelf']['gain_db']:+.0f} dB,",
        f" *       peaking {eq['peaking']['f0']:.0f} Hz {eq['peaking']['gain_db']:+.0f} dB "
        f"(Q {eq['peaking']['q']:g}), high-shelf {eq['high_shelf']['f0']:.0f} Hz "
        f"{eq['high_shelf']['gain_db']:+.0f} dB",
    ]


def header_text() -> str:
    """Texto completo de coeficientes_dsp.h."""
    filters = build_fixed_filters(FIRMWARE_FS)
    lines = [
        "/*",
        " * Coeficientes de los filtros de dsp_filter a 44.1 kHz (Q3.15, 18 bits).",
        " *",
        " * GENERADO por dsp/model/generate_c_header.py: no editar a mano. Si cambia un filtro en",
        " * dsp/model/filter_config.py, se vuelve a correr el script.",
        " *",
        " * Una fila por filtro, en el orden de SW[1:0] - 1:",
        *_description_lines(),
        " *",
        " * Cada fila tiene 3 etapas de 5 coeficientes (b0 b1 b2 a1 a2), en el orden de COEF_IDX.",
        " * Valor real = entero / 32768. El hardware toma los bits 17:0 de cada valor.",
        " */",
        "#ifndef COEFICIENTES_DSP_H",
        "#define COEFICIENTES_DSP_H",
        "",
        "#include <stdint.h>",
        "",
        f"#define DSP_COEF_FS         {FIRMWARE_FS}u",
        f"#define DSP_COEF_FILTROS    {len(FILTER_NAMES)}u",
        "",
        f"static const int32_t coeficientes_dsp[DSP_COEF_FILTROS][{NUM_COEF}] = {{",
    ]
    for index, name in enumerate(FILTER_NAMES):
        lines.append(f"    /* [{index}] {C_NAMES[name]} */")
        lines.append("    {")
        for number, stage in enumerate(filters[name]):
            values = ", ".join(f"{v:7d}" for v in stage)
            lines.append(f"        {values},   /* etapa {number}: b0 b1 b2 a1 a2 */")
        lines.append("    },")
    lines += [
        "};",
        "",
        "#endif",
        "",
    ]
    return "\n".join(lines)


def _read_hex(path: Path) -> list[int]:
    return [from_hex(line, SAMPLE_BITS) for line in path.read_text().splitlines()]


def _c_array(values: list[int], indent: str, per_line: int = 10) -> list[str]:
    return [indent + ", ".join(f"{v:6d}" for v in values[i:i + per_line]) + ","
            for i in range(0, len(values), per_line)]


def vectors_header_text() -> str:
    """Texto completo de tests/hex-dsp/vectores_dsp.h."""
    base = VECTORS_DIR / str(FIRMWARE_FS)
    samples = _read_hex(base / FILTER_NAMES[0] / "input.hex")
    for name in FILTER_NAMES:
        assert _read_hex(base / name / "input.hex") == samples, f"{name}: otra entrada"
    filters = build_fixed_filters(FIRMWARE_FS)
    saturates = []
    for name in FILTER_NAMES:
        _, saturations = process_fixed(np.array(samples, dtype=np.int16), filters[name])
        saturates.append(int(saturations > 0))

    lines = [
        "/*",
        " * Vectores de prueba de dsp_filter a 44.1 kHz para la prueba en la placa (tests/hex-dsp).",
        " *",
        " * GENERADO por dsp/model/generate_c_header.py a partir de dsp/vectors/44100/: no editar a",
        " * mano. La entrada es la misma para todos los filtros; vector_esperado tiene una fila por",
        " * filtro en el orden de coeficientes_dsp (pasa-altos, pasa-banda, ecualizador) y",
        " * saturo_esperado dice si el modelo satura con esa entrada (STATUS.SATURO).",
        " * El estado se borra una sola vez, antes de la primera muestra.",
        " */",
        "#ifndef VECTORES_DSP_H",
        "#define VECTORES_DSP_H",
        "",
        "#include <stdint.h>",
        "",
        f"#define VECTOR_MUESTRAS     {len(samples)}u",
        "",
        "static const int16_t vector_entrada[VECTOR_MUESTRAS] = {",
        *_c_array(samples, "    "),
        "};",
        "",
        f"static const int16_t vector_esperado[{len(FILTER_NAMES)}][VECTOR_MUESTRAS] = {{",
    ]
    for index, name in enumerate(FILTER_NAMES):
        lines.append(f"    /* [{index}] {C_NAMES[name]} */")
        lines.append("    {")
        lines += _c_array(_read_hex(base / name / "expected.hex"), "        ")
        lines.append("    },")
    lines += [
        "};",
        "",
        f"static const uint8_t saturo_esperado[{len(FILTER_NAMES)}] = "
        f"{{ {', '.join(str(v) for v in saturates)} }};",
        "",
        "#endif",
        "",
    ]
    return "\n".join(lines)


def write_header(path: Path = HEADER_PATH, text: str | None = None) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(header_text() if text is None else text)
    return path


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Genera coeficientes_dsp.h (firmware) y vectores_dsp.h (tests/hex-dsp)")
    parser.add_argument("--out", type=Path, default=HEADER_PATH,
                        help="tabla de coeficientes (por defecto Reproductor/sw/reproductor/"
                             "coeficientes_dsp.h)")
    parser.add_argument("--out-vectores", type=Path, default=VECTORS_HEADER_PATH,
                        help="vectores de prueba (por defecto tests/hex-dsp/vectores_dsp.h)")
    args = parser.parse_args()

    path = write_header(args.out)
    print(f"Coeficientes de {len(FILTER_NAMES)} filtros a {FIRMWARE_FS} Hz guardados en {path}")
    path = write_header(args.out_vectores, vectors_header_text())
    print(f"Vectores de prueba de {FIRMWARE_FS} Hz guardados en {path}")


if __name__ == "__main__":
    main()
