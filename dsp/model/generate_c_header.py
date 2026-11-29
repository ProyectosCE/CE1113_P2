"""Genera la tabla de coeficientes de los filtros para el firmware del ARM.

Escribe Reproductor/sw/reproductor/coeficientes_dsp.h con los coeficientes
Q3.15 de 18 bits de los tres filtros a 44,1 kHz (la frecuencia fija del
codec), tal como los calcula fixed_coefficients.py. Son los mismos valores
de dsp/vectors/44100/<modo>/coefs.hex, pero como enteros con signo de C:
el driver los escribe en COEF_DATA y el hardware toma los bits 17:0.

El archivo generado se versiona. Si cambia algún filtro en filter_config.py,
hay que volver a correr este script (la prueba test_c_header.py lo revisa).

Uso:
    python dsp/model/generate_c_header.py
"""

import argparse
from pathlib import Path

from filter_config import BANDPASS, EQUALIZER, FILTER_NAMES, HIGHPASS, NUM_STAGES
from fixed_coefficients import FixedBiquad, build_fixed_filters

REPO_DIR = Path(__file__).resolve().parents[2]
HEADER_PATH = REPO_DIR / "Reproductor" / "sw" / "reproductor" / "coeficientes_dsp.h"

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


def write_header(path: Path = HEADER_PATH) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(header_text())
    return path


def main() -> None:
    parser = argparse.ArgumentParser(description="Genera coeficientes_dsp.h para el firmware")
    parser.add_argument("--out", type=Path, default=HEADER_PATH,
                        help="archivo de salida (por defecto Reproductor/sw/reproductor/"
                             "coeficientes_dsp.h)")
    args = parser.parse_args()

    path = write_header(args.out)
    print(f"Coeficientes de {len(FILTER_NAMES)} filtros a {FIRMWARE_FS} Hz guardados en {path}")


if __name__ == "__main__":
    main()
