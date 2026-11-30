#!/usr/bin/env bash
set -euo pipefail

[[ $# -eq 1 ]] || { echo "uso: $0 imagen-sd.img" >&2; exit 2; }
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
partition_geometry() {
    local number=$1
    sfdisk --dump "$IMAGE" |
        awk -v partition="${IMAGE}${number}" '
        $1 == partition {
            line = $0
            sub(/^.*start=[[:space:]]*/, "", line)
            split(line, fields, /[,[:space:]]+/)
            start = fields[1]
            line = $0
            sub(/^.*size=[[:space:]]*/, "", line)
            split(line, fields, /[,[:space:]]+/)
            print start, fields[1]
            exit
        }'
}
read -r SYSTEM_START_SEC SYSTEM_SECTORS < <(partition_geometry 1)
read -r MUSIC_START_SEC MUSIC_SECTORS < <(partition_geometry 2)
read -r LOADER_START_SEC LOADER_SECTORS < <(partition_geometry 3)
IMAGE_SECTORS=$(($(stat -c '%s' "$IMAGE") / 512))
[[ "$MUSIC_START_SEC" =~ ^[0-9]+$ ]] || {
    echo "ERROR: no se pudo leer el inicio de P2 MUSIC en $IMAGE" >&2
    exit 1
}
(( SYSTEM_START_SEC == 10240 && SYSTEM_SECTORS == 524288 &&
   LOADER_START_SEC == 2048 && LOADER_SECTORS == 8192 &&
   MUSIC_START_SEC == 534528 && MUSIC_SECTORS == 524288 &&
   MUSIC_START_SEC % 2048 == 0 &&
   LOADER_START_SEC + LOADER_SECTORS <= SYSTEM_START_SEC &&
   SYSTEM_START_SEC + SYSTEM_SECTORS <= MUSIC_START_SEC &&
   MUSIC_START_SEC + MUSIC_SECTORS == IMAGE_SECTORS - 2048 )) || {
    echo "ERROR: la geometría de LOADER, SYSTEM o MUSIC no coincide con el layout esperado" >&2
    exit 1
}
"$TMP/fat_montar_host" "$IMAGE" 0 "$MUSIC_START_SEC"

# Dos FAT32 válidas y ninguna MUSIC: rechazo explícito, nunca montar SYSTEM.
cp --sparse=always "$IMAGE" "$TMP/sin-music.img"
printf 'OTRA       ' | dd of="$TMP/sin-music.img" bs=1 \
    seek=$((MUSIC_START_SEC * 512 + 71)) conv=notrunc status=none
"$TMP/fat_montar_host" "$TMP/sin-music.img" -15 0

# Medio heredado sin MBR: una FAT32 directa sigue siendo compatible.
truncate -s 64M "$TMP/heredada.img"
mkfs.vfat -F 32 -n LEGACY "$TMP/heredada.img" >/dev/null
"$TMP/fat_montar_host" "$TMP/heredada.img" 0 0

echo "OK: MUSIC por etiqueta, rechazo seguro y volumen heredado verificados"
