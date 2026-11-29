"""Genera los encabezados de C de los filtros para el ARM.

1. Reproductor/sw/reproductor/coeficientes_dsp.h: tablas con los coeficientes
Q3.15 de 18 bits a 44,1 kHz (la frecuencia fija del codec), tal como los
calcula fixed_coefficients.py, como enteros con signo de C: el driver los
escribe en COEF_DATA y el hardware toma los bits 17:0.
   - coeficientes_dsp: las 8 etapas de cada filtro de SW[1:0] con el
     ecualizador de 5 bandas apagado (los mismos valores de
     dsp/vectors/44100/<modo>/coefs.hex).
   - coeficientes_eq5: la etapa peaking de cada banda del ecualizador de
     5 bandas, que el firmware pone en las etapas 3 a 7 si la banda está
     encendida.
   - coeficientes_identidad: la etapa identidad (banda apagada, o las
     etapas 0 a 2 sin filtro de SW[1:0]).
2. tests/hex-dsp/vectores_dsp.h: los vectores de 44,1 kHz (entrada y salida
   esperada de cada filtro) y si el modelo satura, para la prueba bit a bit
   de dsp_filter en la placa. Del ecualizador de 5 bandas lleva solo
   HEX_DSP_EQ5 (eq5_todas y equalizer_eq5, con sus 40 coeficientes), porque
   el programa corre en los 64 KB de la OCRAM.

Los dos archivos generados se versionan. Si cambia algún filtro en
filter_config.py, hay que regenerar los vectores y volver a correr este
script (la prueba test_c_header.py lo revisa).

Uso:
    python dsp/model/generate_c_header.py
"""

import argparse
from pathlib import Path

import numpy as np

from filter_config import (
    BANDPASS,
    EQ5,
    EQ5_STAGES,
    EQUALIZER,
    FILTER_NAMES,
    HIGHPASS,
    HW_STAGES,
    IDENTITY,
    NUM_STAGES,
)
from fixed_coefficients import (
    COEF_BITS,
    FixedBiquad,
    build_fixed_chain,
    build_fixed_eq5,
    build_fixed_filters,
    quantize_stage,
)
from fixed_model import SAMPLE_BITS, process_fixed
from fixed_point import from_hex
from generate_vectors import VECTORS_DIR, case_chain

# Casos del ecualizador de 5 bandas que se prueban en la placa (tests/hex-dsp): las 5 etapas
# nuevas y la cadena completa de 8 etapas, el peor caso de saturación
HEX_DSP_EQ5 = ("eq5_todas", "equalizer_eq5")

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

COEF_PER_STAGE = len(FixedBiquad._fields)            # 5
NUM_COEF = HW_STAGES * COEF_PER_STAGE                # 40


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


def _stage_line(stage, indent: str, comment: str) -> str:
    values = ", ".join(f"{v:7d}" for v in stage)
    return f"{indent}{values},   /* {comment} */"


def header_text() -> str:
    """Texto completo de coeficientes_dsp.h."""
    bands = EQ5["bands_hz"]
    eq5 = build_fixed_eq5(FIRMWARE_FS, (True,) * EQ5_STAGES)
    identity = quantize_stage(IDENTITY)[0]
    lines = [
        "/*",
        " * Coeficientes de dsp_filter a 44.1 kHz (Q3.15, 18 bits).",
        " *",
        " * GENERADO por dsp/model/generate_c_header.py: no editar a mano. Si cambia un filtro en",
        " * dsp/model/filter_config.py, se vuelve a correr el script.",
        " *",
        f" * El hardware procesa {HW_STAGES} etapas: de 0 a {NUM_STAGES - 1}, el filtro de SW[1:0], "
        f"y de {NUM_STAGES} a {HW_STAGES - 1}, el ecualizador",
        " * de 5 bandas. Cada etapa son 5 coeficientes (b0 b1 b2 a1 a2), en el orden de COEF_IDX.",
        " * Valor real = entero / 32768. El hardware toma los bits 17:0 de cada valor.",
        " *",
        " * coeficientes_dsp: una fila por filtro, en el orden de SW[1:0] - 1, con las 8 etapas y el",
        " * ecualizador de 5 bandas apagado (etapas 3 a 7 identidad):",
        *_description_lines(),
        " *",
        f" * coeficientes_eq5: la etapa de cada banda del ecualizador de 5 bandas (peaking, "
        f"{EQ5['gain_db']:+.0f} dB,",
        f" * Q {EQ5['q']:g}), en el orden de SW3 a SW7; la banda i va en la etapa {NUM_STAGES} + i.",
        " *",
        " * coeficientes_identidad: la etapa que deja pasar la señal (banda apagada, o etapas 0 a 2",
        " * sin filtro de SW[1:0]).",
        " */",
        "#ifndef COEFICIENTES_DSP_H",
        "#define COEFICIENTES_DSP_H",
        "",
        "#include <stdint.h>",
        "",
        f"#define DSP_COEF_FS             {FIRMWARE_FS}u",
        f"#define DSP_COEF_FILTROS        {len(FILTER_NAMES)}u",
        f"#define DSP_COEF_ETAPAS         {HW_STAGES}u",
        f"#define DSP_COEF_ETAPAS_FILTRO  {NUM_STAGES}u",
        f"#define DSP_COEF_BANDAS         {EQ5_STAGES}u",
        f"#define DSP_COEF_POR_ETAPA      {COEF_PER_STAGE}u",
        "",
        "static const int32_t coeficientes_dsp[DSP_COEF_FILTROS]"
        "[DSP_COEF_ETAPAS * DSP_COEF_POR_ETAPA] = {",
    ]
    for index, name in enumerate(FILTER_NAMES):
        lines.append(f"    /* [{index}] {C_NAMES[name]} */")
        lines.append("    {")
        for number, stage in enumerate(build_fixed_chain(FIRMWARE_FS, name)):
            lines.append(_stage_line(stage, "        ", f"etapa {number}: b0 b1 b2 a1 a2"))
        lines.append("    },")
    lines += [
        "};",
        "",
        "static const int32_t coeficientes_eq5[DSP_COEF_BANDAS][DSP_COEF_POR_ETAPA] = {",
    ]
    for index, (f0, stage) in enumerate(zip(bands, eq5)):
        values = ", ".join(f"{v:7d}" for v in stage)
        lines.append(f"    {{ {values} }},   /* [{index}] {f0:.0f} Hz (SW{index + 3}) */")
    lines += [
        "};",
        "",
        "static const int32_t coeficientes_identidad[DSP_COEF_POR_ETAPA] = {",
        _stage_line(identity, "    ", "b0 = 1.0: y = x"),
        "};",
        "",
        "#endif",
        "",
    ]
    return "\n".join(lines)


def _read_hex(path: Path) -> list[int]:
    return [from_hex(line, SAMPLE_BITS) for line in path.read_text().splitlines()]


def _read_coefs(path: Path) -> list[int]:
    return [from_hex(line, COEF_BITS) for line in path.read_text().splitlines()]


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
        " * saturo_esperado dice si el modelo satura con esa entrada (STATUS.SATURO, que cuenta",
        " * también la saturación de la salida final). Al final van dos casos del ecualizador de",
        " * 5 bandas.",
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
        "/* Ecualizador de 5 bandas: los 40 coeficientes de cada caso (los de dsp/vectors/44100/<caso>/",
        " * coefs.hex), la salida esperada y si el modelo satura, con la misma entrada */",
        f"#define VECTOR_CASOS_EQ5    {len(HEX_DSP_EQ5)}u",
        "",
        f"static const int32_t coeficientes_casos_eq5[VECTOR_CASOS_EQ5][{NUM_COEF}] = {{",
    ]
    eq5_saturates = []
    for index, case in enumerate(HEX_DSP_EQ5):
        assert _read_hex(base / case / "input.hex") == samples, f"{case}: otra entrada"
        lines.append(f"    /* [{index}] {case} */")
        lines.append("    {")
        coefs = _read_coefs(base / case / "coefs.hex")
        assert coefs == [v for stage in case_chain(FIRMWARE_FS, case) for v in stage], case
        for number in range(HW_STAGES):
            stage = coefs[number * COEF_PER_STAGE:(number + 1) * COEF_PER_STAGE]
            lines.append(_stage_line(stage, "        ", f"etapa {number}"))
        lines.append("    },")
        _, saturations = process_fixed(np.array(samples, dtype=np.int16),
                                       case_chain(FIRMWARE_FS, case))
        eq5_saturates.append(int(saturations > 0))
    lines += [
        "};",
        "",
        "static const int16_t vector_esperado_eq5[VECTOR_CASOS_EQ5][VECTOR_MUESTRAS] = {",
    ]
    for index, case in enumerate(HEX_DSP_EQ5):
        lines.append(f"    /* [{index}] {case} */")
        lines.append("    {")
        lines += _c_array(_read_hex(base / case / "expected.hex"), "        ")
        lines.append("    },")
    lines += [
        "};",
        "",
        "static const uint8_t saturo_esperado_eq5[VECTOR_CASOS_EQ5] = "
        f"{{ {', '.join(str(v) for v in eq5_saturates)} }};",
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
