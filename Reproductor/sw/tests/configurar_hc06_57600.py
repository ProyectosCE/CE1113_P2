#!/usr/bin/env python3
"""Compatibilidad: el diseño actual requiere 115200; ejecuta el configurador nuevo."""
from pathlib import Path
import runpy

print("AVISO: 57600 ya no se usa; configurando el HC-06 a 115200 para el UART propio.")
runpy.run_path(str(Path(__file__).with_name("configurar_hc06_115200.py")), run_name="__main__")
