#!/usr/bin/env bash
set -euo pipefail

[[ $# -eq 1 ]] || { echo "uso: $0 imagen-hito8.img" >&2; exit 2; }
IMAGE=$(readlink -f "$1")
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cc -std=c11 -Wall -Wextra -Werror \
    -I"$ROOT/sw/reproductor" -I"$ROOT/sw/drivers" \
    "$ROOT/sw/tests/fat_montar_host.c" "$ROOT/sw/reproductor/fat.c" \
    -o "$TMP/fat_montar_host"

# P1=SYSTEM aparece antes en el MBR; P3=LOADER está antes físicamente. MUSIC
# debe ganar únicamente por la etiqueta del BPB de P2.
"$TMP/fat_montar_host" "$IMAGE" 0 534528

# Dos FAT32 válidas y ninguna MUSIC: rechazo explícito, nunca montar SYSTEM.
cp --sparse=always "$IMAGE" "$TMP/sin-music.img"
printf 'OTRA       ' | dd of="$TMP/sin-music.img" bs=1 \
    seek=$((534528 * 512 + 71)) conv=notrunc status=none
"$TMP/fat_montar_host" "$TMP/sin-music.img" -15 0

# Medio heredado sin MBR: una FAT32 directa sigue siendo compatible.
truncate -s 64M "$TMP/heredada.img"
mkfs.vfat -F 32 -n LEGACY "$TMP/heredada.img" >/dev/null
"$TMP/fat_montar_host" "$TMP/heredada.img" 0 0

echo "OK: MUSIC por etiqueta, rechazo seguro y volumen heredado verificados"
