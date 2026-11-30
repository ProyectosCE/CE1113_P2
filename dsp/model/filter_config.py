"""Parámetros de los filtros de audio y generación de sus coeficientes.

Aquí se definen en un solo lugar los valores acordados para cada filtro.
Si se quiere cambiar un filtro (por ejemplo, su frecuencia de corte), se
cambia solo en este archivo y todo lo demás se recalcula.

Cada filtro de SW[1:0] se representa como una cascada de exactamente
NUM_STAGES biquads. Los filtros que usan menos etapas se completan con
biquads identidad (dejan pasar la señal igual).

Después de ese filtro va el ecualizador de 5 bandas (EQ5), con EQ5_STAGES
biquads peaking: uno por banda. La cadena completa que procesa el hardware
tiene HW_STAGES = NUM_STAGES + EQ5_STAGES etapas (build_chain).

Uso rápido:
    python dsp/model/filter_config.py
"""

import math

from biquad_design import Biquad, bandpass, highpass, highshelf, lowshelf, peaking

# Configuración general
# Frecuencias de muestreo soportadas (Hz)
SAMPLE_RATES = (8000, 16000, 44100)

# Número de etapas biquad de cada filtro de SW[1:0]
NUM_STAGES = 3

# Número de etapas del ecualizador de 5 bandas (una por banda)
EQ5_STAGES = 5

# Número de etapas biquad en cascada que procesa el hardware
HW_STAGES = NUM_STAGES + EQ5_STAGES   # 8

# Biquad identidad: y[n] = x[n]
IDENTITY = Biquad(b0=1.0, b1=0.0, b2=0.0, a1=0.0, a2=0.0)

# Orden de los filtros; el índice será el número de filtro en el registro CTRL
FILTER_NAMES = ("highpass", "bandpass", "equalizer")

# Parámetros de cada filtro
# Pasa-altos Butterworth de segundo orden
HIGHPASS = {
    "f0": 800.0,                 # frecuencia de corte (Hz)
    "q": 1 / math.sqrt(2),       # ~0.707
}

# Pasa-banda (efecto teléfono / radio vieja)
BANDPASS = {
    "f_low": 300.0,              # corte inferior (Hz)
    "f_high": 3000.0,            # corte superior (Hz)
}

# Ecualizador de 3 bandas con ganancias fijas
EQUALIZER = {
    # Se aplica dentro de la primera etapa para dejar margen y evitar saturación
    "pre_gain_db": -6.0,
    "low_shelf": {"f0": 200.0, "gain_db": 6.0},
    "peaking": {"f0": 1000.0, "gain_db": -3.0, "q": 1.0},
    "high_shelf": {"f0": 3000.0, "gain_db": 4.0},
}

# Modos de SW[1:0]: 0 = sin filtro (sus 3 etapas son identidad), 1..3 = FILTER_NAMES
CHAIN_FILTERS = ("bypass", *FILTER_NAMES)

# Ecualizador de 5 bandas (SW3..SW7). Cada banda solo atenúa: apagada deja
# la señal igual (etapa identidad), encendida baja gain_db en su campana.
EQ5 = {
    "bands_hz": (100.0, 400.0, 1500.0, 4000.0, 10000.0),
    "gain_db": -12.0,
    "q": 1.0,
}

# El EQ5 solo existe a la frecuencia del codec: a 8 y 16 kHz la banda de
# 10 kHz queda por encima de Nyquist (4 y 8 kHz)
EQ5_SAMPLE_RATE = 44100

# Todas las bandas apagadas
EQ5_OFF = (False,) * EQ5_STAGES

# Funciones auxiliares
def apply_gain(stage: Biquad, gain_db: float) -> Biquad:
    """Multiplica el numerador de un biquad por una ganancia en dB.

    Equivale a poner un amplificador antes de la etapa, pero sin agregar
    un multiplicador extra en el hardware.
    """
    gain = 10 ** (gain_db / 20)
    return stage._replace(b0=stage.b0 * gain, b1=stage.b1 * gain, b2=stage.b2 * gain)


def pad_stages(stages: list[Biquad]) -> list[Biquad]:
    """Completa una lista de etapas con biquads identidad hasta NUM_STAGES."""
    if len(stages) > NUM_STAGES:
        raise ValueError(f"Un filtro no puede tener más de {NUM_STAGES} etapas")
    return stages + [IDENTITY] * (NUM_STAGES - len(stages))


# Construcción de los filtros
def build_filters(fs: int) -> dict[str, list[Biquad]]:
    """Calcula las etapas biquad de todos los filtros para una frecuencia fs.

    Devuelve un diccionario {nombre_filtro: [etapa0, etapa1, etapa2]}
    en el orden de FILTER_NAMES.
    """
    if fs not in SAMPLE_RATES:
        raise ValueError(f"fs={fs} Hz no soportada; use una de {SAMPLE_RATES}")

    eq = EQUALIZER
    equalizer_stages = [
        apply_gain(lowshelf(fs, **eq["low_shelf"]), eq["pre_gain_db"]),
        peaking(fs, **eq["peaking"]),
        highshelf(fs, **eq["high_shelf"]),
    ]

    filters = {
        "highpass": [highpass(fs, **HIGHPASS)],
        "bandpass": [bandpass(fs, **BANDPASS)],
        "equalizer": equalizer_stages,
    }

    return {name: pad_stages(filters[name]) for name in FILTER_NAMES}


def build_eq5(fs: int, bands: tuple[bool, ...] = EQ5_OFF) -> list[Biquad]:
    """Las EQ5_STAGES etapas del ecualizador de 5 bandas.

    bands dice qué bandas están encendidas, en el orden de EQ5["bands_hz"]
    (SW3..SW7). Una banda apagada es una etapa identidad; con todas apagadas
    el EQ5 no cambia la señal y se acepta cualquier fs de SAMPLE_RATES.
    Con alguna banda encendida, fs tiene que ser EQ5_SAMPLE_RATE.
    """
    if fs not in SAMPLE_RATES:
        raise ValueError(f"fs={fs} Hz no soportada; use una de {SAMPLE_RATES}")
    bands = tuple(bool(b) for b in bands)
    if len(bands) != EQ5_STAGES:
        raise ValueError(f"El EQ5 tiene {EQ5_STAGES} bandas, se recibieron {len(bands)}")
    if any(bands) and fs != EQ5_SAMPLE_RATE:
        raise ValueError(
            f"El EQ5 solo está diseñado a {EQ5_SAMPLE_RATE} Hz (fs={fs} Hz): "
            f"la banda de {EQ5['bands_hz'][-1]:.0f} Hz no cabe por debajo de Nyquist")

    return [peaking(fs, f0, EQ5["gain_db"], EQ5["q"]) if on else IDENTITY
            for f0, on in zip(EQ5["bands_hz"], bands)]


def build_chain(fs: int, filter_name: str = "bypass",
                bands: tuple[bool, ...] = EQ5_OFF) -> list[Biquad]:
    """Las HW_STAGES etapas que se cargan en el hardware.

    Primero las NUM_STAGES etapas del filtro de SW[1:0] (filter_name, de
    CHAIN_FILTERS; "bypass" son 3 identidades) y después las EQ5_STAGES del
    ecualizador de 5 bandas.
    """
    if filter_name not in CHAIN_FILTERS:
        raise ValueError(f"Filtro desconocido: {filter_name}; use uno de {CHAIN_FILTERS}")
    eq5 = build_eq5(fs, bands)   # revisa fs y las bandas
    if filter_name == "bypass":
        first = [IDENTITY] * NUM_STAGES
    else:
        first = build_filters(fs)[filter_name]
    return first + eq5

# Demostración
def _print_filters(fs: int) -> None:
    print(f"=== fs = {fs} Hz ===")
    for index, (name, stages) in enumerate(build_filters(fs).items()):
        print(f"[{index}] {name}")
        for number, stage in enumerate(stages):
            label = "identidad" if stage == IDENTITY else ""
            values = "  ".join(f"{field}={value:+.6f}" for field, value in stage._asdict().items())
            print(f"    etapa {number}: {values}  {label}")
    print()


def _print_eq5() -> None:
    fs = EQ5_SAMPLE_RATE
    print(f"=== Ecualizador de 5 bandas, fs = {fs} Hz "
          f"({EQ5['gain_db']:+.0f} dB por banda encendida, Q {EQ5['q']:g}) ===")
    stages = build_eq5(fs, (True,) * EQ5_STAGES)
    for number, (f0, stage) in enumerate(zip(EQ5["bands_hz"], stages)):
        values = "  ".join(f"{field}={value:+.6f}" for field, value in stage._asdict().items())
        print(f"    banda {number} ({f0:>5.0f} Hz, SW{number + 3}): {values}")
    print(f"\nCadena del hardware: {NUM_STAGES} etapas del filtro de SW[1:0] + "
          f"{EQ5_STAGES} del EQ5 = {HW_STAGES} etapas")


if __name__ == "__main__":
    for fs in SAMPLE_RATES:
        _print_filters(fs)
    _print_eq5()