#!/usr/bin/env bash
# Verifica que el binario crudo represente exactamente la imagen cargable del ELF.
set -euo pipefail

ELF="${1:?Uso: verificar_bin.sh <firmware.elf> <firmware.bin>}"
BIN="${2:?Uso: verificar_bin.sh <firmware.elf> <firmware.bin>}"
NM="${NM:-arm-none-eabi-nm}"
OBJDUMP="${OBJDUMP:-arm-none-eabi-objdump}"
READELF="${READELF:-arm-none-eabi-readelf}"

test -s "$BIN" || {
    echo "ERROR: binario vacio: $BIN" >&2
    exit 1
}

inicio_hex="$($NM -n "$ELF" | awk '$3 == "_start" { print $1; encontrado=1 } END { if (!encontrado) exit 1 }')"
ocram_hex="$($NM -n "$ELF" | awk '$3 == "__ocram_inicio" { print $1; encontrado=1 } END { if (!encontrado) exit 1 }')"
entrada_hex="$($READELF -h "$ELF" | awk '/Entry point address:/ { sub(/^0x/, "", $4); print $4 }')"

inicio=$((0x$inicio_hex))
ocram=$((0x$ocram_hex))
entrada=$((0x$entrada_hex))

if (( entrada != inicio || inicio != ocram || inicio != 0xFFFF0000 )); then
    printf 'ERROR: entrada=0x%08X, _start=0x%08X, OCRAM=0x%08X\n' \
        "$entrada" "$inicio" "$ocram" >&2
    exit 1
fi

carga_inicio=-1
carga_fin=0
while read -r direccion_hex tamano_hex; do
    direccion=$((0x$direccion_hex))
    tamano=$((0x$tamano_hex))
    (( tamano > 0 )) || continue
    fin=$((direccion + tamano))
    if (( carga_inicio < 0 || direccion < carga_inicio )); then
        carga_inicio=$direccion
    fi
    if (( fin > carga_fin )); then
        carga_fin=$fin
    fi
done < <("$OBJDUMP" -h "$ELF" | awk '
    /^[[:space:]]*[0-9]+[[:space:]]/ {
        tamano=$3; direccion_carga=$5
        getline atributos
        if (atributos ~ /LOAD/) print direccion_carga, tamano
    }
')

tamano_esperado=$((carga_fin - carga_inicio))
tamano_real="$(stat -c '%s' "$BIN")"
if (( carga_inicio != entrada || tamano_real != tamano_esperado )); then
    echo "ERROR: el BIN no coincide con el rango LOAD del ELF" >&2
    printf '       LOAD: 0x%08X..0x%08X (%u bytes); BIN: %u bytes\n' \
        "$carga_inicio" "$carga_fin" "$tamano_esperado" "$tamano_real" >&2
    exit 1
fi

# La primera instrucción es `b reset`: EA000006 en ARM little-endian.
vector_inicial="$(od -An -tx1 -N4 "$BIN" | tr -d '[:space:]')"
if [[ "$vector_inicial" != "060000ea" ]]; then
    echo "ERROR: vector inicial inesperado: $vector_inicial" >&2
    exit 1
fi

printf 'BIN:\n'
printf '  entrada y carga: 0x%08X\n' "$entrada"
printf '  rango LOAD:      0x%08X..0x%08X\n' "$carga_inicio" "$carga_fin"
printf '  tamaño:          %u bytes\n' "$tamano_real"
printf '  vector inicial:  %s (b reset)\n' "$vector_inicial"
sha256sum "$BIN"
