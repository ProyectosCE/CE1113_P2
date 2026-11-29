#!/usr/bin/env bash
# ejecutar.sh
# Compila y corre la prueba de filtros.c en la computadora (sin placa): el filtros.c real del
# firmware con un driver de dsp_filter falso (main.c). Usa el gcc del sistema con las mismas
# advertencias del firmware, y cualquier warning cuenta como falla.
#
# Uso (desde cualquier carpeta del repositorio):
#     tests/filtros-pc/ejecutar.sh
#
# Sale con 0 si pasan todos los casos.
set -euo pipefail

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SW="$AQUI/../../Reproductor/sw"
BUILD="$AQUI/build"

mkdir -p "$BUILD"
gcc -std=c11 -O2 -Wall -Wextra -Werror \
    -I"$SW/include" -I"$SW/drivers" -I"$SW/reproductor" \
    "$AQUI/main.c" "$SW/reproductor/filtros.c" \
    -o "$BUILD/prueba-filtros"

"$BUILD/prueba-filtros"
