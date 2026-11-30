#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/../.." && pwd)
PROJECT_DIR="$REPO_ROOT/Reproductor"

readonly SECTOR_SIZE=512
readonly ALIGN_SECTORS=2048

# Partición 3: LOADER (0xA2) — colocada físicamente primero en disco
readonly LOADER_PART_NUM=3
readonly LOADER_TYPE="a2"
readonly LOADER_START_SEC=2048          # 1 MiB
readonly LOADER_SIZE_MIB=4
readonly LOADER_SECTORS=$((LOADER_SIZE_MIB * 1024 * 1024 / SECTOR_SIZE))   # 8192 sectores
readonly LOADER_END_SEC=$((LOADER_START_SEC + LOADER_SECTORS - 1))         # 10239

# Partición 1: SYSTEM (FAT32 LBA, 0x0C) — colocada físicamente después de LOADER
readonly SYSTEM_PART_NUM=1
readonly SYSTEM_TYPE="0c"
readonly SYSTEM_LABEL="SYSTEM"
readonly SYSTEM_VOL_ID="20261128"
readonly SYSTEM_START_SEC=10240         # 5 MiB (alineado a 1 MiB)
readonly SYSTEM_SIZE_MIB=256
readonly SYSTEM_SECTORS=$((SYSTEM_SIZE_MIB * 1024 * 1024 / SECTOR_SIZE))   # 524288 sectores
readonly SYSTEM_END_SEC=$((SYSTEM_START_SEC + SYSTEM_SECTORS - 1))         # 534527

# Partición 2: MUSIC. La imagen usa 256 MiB; al grabarla, el script expande P2
# hasta el final útil de la tarjeta y vuelve a formatearla.
readonly MUSIC_PART_NUM=2
readonly MUSIC_TYPE="0c"
readonly MUSIC_LABEL="MUSIC"
readonly MUSIC_VOL_ID="20261129"
readonly MUSIC_START_SEC=$((SYSTEM_END_SEC + 1))
readonly MUSIC_SIZE_MIB=256
readonly MUSIC_SECTORS=$((MUSIC_SIZE_MIB * 1024 * 1024 / SECTOR_SIZE))
readonly MUSIC_END_SEC=$((MUSIC_START_SEC + MUSIC_SECTORS - 1))

# Un MiB final permite conservar alineación y detectar límites con claridad.
readonly IMG_TOTAL_MIB=518
readonly IMG_TOTAL_SECTORS=$((IMG_TOTAL_MIB * 1024 * 1024 / SECTOR_SIZE))  # 536576 sectores
readonly IMG_TOTAL_BYTES=$((IMG_TOTAL_SECTORS * SECTOR_SIZE))

usage() {
    cat <<EOF
Uso simple (recomendado):
  $0 --board de1-soc
  $0 --board de10-standard

Genera por defecto:
  $REPO_ROOT/build/sd-reproductor-<placa>.img

Opciones avanzadas:
  --board <placa>         de1-soc o de10-standard (por defecto: BOARD o de1-soc)
  --uboot-build <dir>     Build U-Boot específico de la placa
  --uboot-sfp <archivo>   (por defecto: <uboot-build>/u-boot-with-spl.sfp)
  --out <archivo.img>     (por defecto: build/sd-reproductor-<placa>.img)
  --rbf <archivo>         (por defecto: output_de1/ o output_de10/reproductor.rbf)
  --bin <archivo>         (por defecto: $PROJECT_DIR/sw/build/reproductor.bin)
  --boot-cmd <archivo>    (por defecto: $PROJECT_DIR/sw/arranque/boot.cmd)
  --mkimage <programa>    (por defecto: <uboot-build>/tools/mkimage)
  --uboot-commit <texto>  Identidad para MANIFEST.TXT
  --no-build              No ejecutar 'make artifacts BOARD=<placa>'
EOF
}

BOARD_NAME=${BOARD:-de1-soc}
UBOOT_BUILD_ARG=${UBOOT_BUILD:-__DEFAULT__}
UBOOT_SFP=__DEFAULT__
OUT_IMG=__DEFAULT__
RBF_FILE=__DEFAULT__
BIN_FILE=__DEFAULT__
BOOT_CMD=__DEFAULT__
MKIMAGE_BIN=__DEFAULT__
UBOOT_COMMIT="v2025.01 (6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72)"
BUILD_ARTIFACTS=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --board)        BOARD_NAME="$2"; shift 2 ;;
        --uboot-build)  UBOOT_BUILD_ARG="$2"; shift 2 ;;
        --uboot-sfp)    UBOOT_SFP="$2"; shift 2 ;;
        --out)          OUT_IMG="$2"; shift 2 ;;
        --rbf)          RBF_FILE="$2"; shift 2 ;;
        --bin)          BIN_FILE="$2"; shift 2 ;;
        --boot-cmd)     BOOT_CMD="$2"; shift 2 ;;
        --mkimage)      MKIMAGE_BIN="$2"; shift 2 ;;
        --uboot-commit) UBOOT_COMMIT="$2"; shift 2 ;;
        --no-build)     BUILD_ARTIFACTS=0; shift ;;
        -h|--help)      usage; exit 0 ;;
        *)              echo "ERROR: Argumento desconocido: $1" >&2; usage >&2; exit 2 ;;
    esac
done

case "$BOARD_NAME" in
    de1|de1-soc|DE1-SoC)
        BOARD_ID=de1-soc
        BOARD_LABEL="DE1-SoC"
        BOARD_DESCRIPTION="Terasic DE1-SoC (5CSEMA5F31C6)"
        OUT_DIR=output_de1
        UBOOT_BUILD_NAME=uboot-de1soc
        ;;
    de10|de10-standard|DE10-Standard)
        BOARD_ID=de10-standard
        BOARD_LABEL="DE10-Standard"
        BOARD_DESCRIPTION="Terasic DE10-Standard (5CSXFC6D6F31C6)"
        OUT_DIR=output_de10
        UBOOT_BUILD_NAME=uboot-de10-standard
        ;;
    *)
        echo "ERROR: placa no válida: $BOARD_NAME (use de1-soc o de10-standard)" >&2
        exit 2
        ;;
esac

[[ "$UBOOT_BUILD_ARG" != __DEFAULT__ ]] || UBOOT_BUILD_ARG="${HOME}/build/${UBOOT_BUILD_NAME}"
[[ "$UBOOT_SFP" != __DEFAULT__ ]] || UBOOT_SFP="$UBOOT_BUILD_ARG/u-boot-with-spl.sfp"
[[ "$OUT_IMG" != __DEFAULT__ ]] || OUT_IMG="$REPO_ROOT/build/sd-reproductor-${BOARD_ID}.img"
[[ "$RBF_FILE" != __DEFAULT__ ]] || RBF_FILE="$PROJECT_DIR/$OUT_DIR/reproductor.rbf"
[[ "$BIN_FILE" != __DEFAULT__ ]] || BIN_FILE="$PROJECT_DIR/sw/build/reproductor.bin"
[[ "$BOOT_CMD" != __DEFAULT__ ]] || BOOT_CMD="$PROJECT_DIR/sw/arranque/boot.cmd"
[[ "$MKIMAGE_BIN" != __DEFAULT__ ]] || MKIMAGE_BIN="$UBOOT_BUILD_ARG/tools/mkimage"

if (( BUILD_ARTIFACTS )); then
    echo "==> [0/6] Generando/verificando BIN y RBF de $BOARD_LABEL..."
    make -C "$PROJECT_DIR" --no-print-directory artifacts BOARD="$BOARD_ID"
fi

case "$OUT_IMG" in
    /dev/*) echo "ERROR FATAL: Prohibido escribir sobre /dev/* ($OUT_IMG)." >&2; exit 1 ;;
esac

[[ ! -e "$OUT_IMG" || -f "$OUT_IMG" ]] || { echo "ERROR: $OUT_IMG no es un archivo regular" >&2; exit 1; }
[[ -f "$UBOOT_SFP" ]] || { echo "ERROR: No existe $UBOOT_SFP" >&2; exit 1; }
[[ -z "$RBF_FILE" || -f "$RBF_FILE" ]] || { echo "ERROR: No existe $RBF_FILE" >&2; exit 1; }
[[ -z "$BIN_FILE" || -f "$BIN_FILE" ]] || { echo "ERROR: No existe $BIN_FILE" >&2; exit 1; }
if [[ -n "$BOOT_CMD" ]]; then
    [[ -f "$BOOT_CMD" ]] || { echo "ERROR: No existe $BOOT_CMD" >&2; exit 1; }
    [[ -x "$MKIMAGE_BIN" ]] || { echo "ERROR: No existe $MKIMAGE_BIN" >&2; exit 1; }
fi

echo "==> [1/6] Validando geometría MBR y tamaño de artefactos..."
(( LOADER_START_SEC % ALIGN_SECTORS == 0 )) || exit 1
(( SYSTEM_START_SEC % ALIGN_SECTORS == 0 )) || exit 1
(( MUSIC_START_SEC % ALIGN_SECTORS == 0 ))  || exit 1
(( LOADER_END_SEC < SYSTEM_START_SEC ))     || exit 1
(( SYSTEM_END_SEC < MUSIC_START_SEC ))      || exit 1
(( MUSIC_END_SEC < IMG_TOTAL_SECTORS ))     || exit 1

LOADER_MAX_BYTES=$((LOADER_SECTORS * SECTOR_SIZE))
SFP_SIZE_BYTES=$(stat -c '%s' "$UBOOT_SFP")
(( SFP_SIZE_BYTES > 262144 && SFP_SIZE_BYTES <= LOADER_MAX_BYTES )) || {
    echo "ERROR: Tamaño inválido de u-boot-with-spl.sfp ($SFP_SIZE_BYTES bytes)" >&2
    exit 1
}

for idx in 0 1 2 3; do
    off=$((idx * 65536))
    magic=$(dd if="$UBOOT_SFP" bs=1 skip=$((off + 64)) count=4 2>/dev/null | xxd -p)
    [[ "$magic" == "41533031" ]] || { echo "ERROR: Firma BootROM inválida en copia SPL #$((idx+1))" >&2; exit 1; }
done

echo "==> [2/6] Creando archivo de imagen vacío (${IMG_TOTAL_MIB} MiB) y tabla MBR..."
mkdir -p "$(dirname "$OUT_IMG")"
rm -f "$OUT_IMG"
truncate -s "$IMG_TOTAL_BYTES" "$OUT_IMG"

sfdisk --quiet --label dos "$OUT_IMG" << SFDISK_EOF
unit: sectors

${OUT_IMG}1 : start=${SYSTEM_START_SEC}, size=${SYSTEM_SECTORS}, type=${SYSTEM_TYPE}, bootable
${OUT_IMG}2 : start=${MUSIC_START_SEC}, size=${MUSIC_SECTORS}, type=${MUSIC_TYPE}
${OUT_IMG}3 : start=${LOADER_START_SEC}, size=${LOADER_SECTORS}, type=${LOADER_TYPE}
SFDISK_EOF

echo "==> [3/6] Escribiendo u-boot-with-spl.sfp en partición 3 (0xA2)..."
dd if="$UBOOT_SFP" of="$OUT_IMG" bs="$SECTOR_SIZE" seek="$LOADER_START_SEC" conv=notrunc status=none

echo "==> [4/6] Formateando partición 1 (${SYSTEM_LABEL}, FAT32) y preparando artefactos..."
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

SYSTEM_PART_IMG="${TMP_DIR}/system_fat32.img"
truncate -s $((SYSTEM_SECTORS * SECTOR_SIZE)) "$SYSTEM_PART_IMG"
mkfs.vfat -F 32 -n "$SYSTEM_LABEL" -i "$SYSTEM_VOL_ID" -s 2 "$SYSTEM_PART_IMG" >/dev/null

SFP_SHA256=$(sha256sum "$UBOOT_SFP" | awk '{print $1}')
MANIFEST_FILE="${TMP_DIR}/MANIFEST.TXT"
RBF_HEX="0"
BIN_HEX="0"

{
    echo "PROYECTO=Reproductor Audio HPS/FPGA ($BOARD_LABEL)"
    echo "PLACA=$BOARD_DESCRIPTION"
    echo "UBOOT_VERSION=${UBOOT_COMMIT}"
    echo "LAYOUT_MBR_P3_LOADER=start=${LOADER_START_SEC},sectors=${LOADER_SECTORS},type=0xA2,size=${LOADER_SIZE_MIB}MiB"
    echo "LAYOUT_MBR_P1_SYSTEM=start=${SYSTEM_START_SEC},sectors=${SYSTEM_SECTORS},type=0x0C,size=${SYSTEM_SIZE_MIB}MiB,label=${SYSTEM_LABEL}"
    echo "LAYOUT_MBR_P2_MUSIC=start=${MUSIC_START_SEC},sectors=${MUSIC_SECTORS},type=0x0C,size=${MUSIC_SIZE_MIB}MiB,label=${MUSIC_LABEL}; expanded_on_write=true"
    echo "UBOOT_WITH_SPL_SFP_BYTES=${SFP_SIZE_BYTES}"
    echo "UBOOT_WITH_SPL_SFP_SHA256=${SFP_SHA256}"
    if [[ -n "$RBF_FILE" ]]; then
        RBF_BYTES=$(stat -c '%s' "$RBF_FILE")
        RBF_HEX=$(printf '%x' "$RBF_BYTES")
        RBF_SHA256=$(sha256sum "$RBF_FILE" | awk '{print $1}')
        echo "RBF_FILE=reproductor.rbf"
        echo "RBF_BYTES=${RBF_BYTES} (0x${RBF_HEX})"
        echo "RBF_SHA256=${RBF_SHA256}"
    fi
    if [[ -n "$BIN_FILE" ]]; then
        BIN_BYTES=$(stat -c '%s' "$BIN_FILE")
        BIN_HEX=$(printf '%x' "$BIN_BYTES")
        BIN_SHA256=$(sha256sum "$BIN_FILE" | awk '{print $1}')
        echo "FW_BIN_FILE=reproductor.bin"
        echo "FW_BIN_LOAD_ADDR=0xFFFF0000"
        echo "FW_BIN_BYTES=${BIN_BYTES} (0x${BIN_HEX})"
        echo "FW_BIN_SHA256=${BIN_SHA256}"
    fi
    if [[ -n "$BOOT_CMD" ]]; then
        BOOT_CMD_RENDERED="${TMP_DIR}/boot.rendered.cmd"
        sed -e "s/@RBF_EXPECTED_HEX@/${RBF_HEX}/g" \
            -e "s/@BIN_EXPECTED_HEX@/${BIN_HEX}/g" \
            "$BOOT_CMD" > "$BOOT_CMD_RENDERED"
        BOOT_SCR="${TMP_DIR}/boot.scr"
        "$MKIMAGE_BIN" -A arm -O linux -T script -C none -n "Reproductor $BOARD_LABEL Boot" -d "$BOOT_CMD_RENDERED" "$BOOT_SCR" >/dev/null
        SCR_BYTES=$(stat -c '%s' "$BOOT_SCR")
        SCR_SHA256=$(sha256sum "$BOOT_SCR" | awk '{print $1}')
        echo "BOOT_SCR_BYTES=${SCR_BYTES}"
        echo "BOOT_SCR_SHA256=${SCR_SHA256}"
    fi
} > "$MANIFEST_FILE"

[[ -z "$RBF_FILE" ]] || mcopy -i "$SYSTEM_PART_IMG" "$RBF_FILE" ::/reproductor.rbf
[[ -z "$BIN_FILE" ]] || mcopy -i "$SYSTEM_PART_IMG" "$BIN_FILE" ::/reproductor.bin
[[ -z "$BOOT_CMD" ]] || mcopy -i "$SYSTEM_PART_IMG" "${TMP_DIR}/boot.scr" ::/boot.scr
mcopy -i "$SYSTEM_PART_IMG" "$MANIFEST_FILE" ::/MANIFEST.TXT

dd if="$SYSTEM_PART_IMG" of="$OUT_IMG" bs="$SECTOR_SIZE" seek="$SYSTEM_START_SEC" conv=notrunc status=none

MUSIC_PART_IMG="${TMP_DIR}/music_fat32.img"
truncate -s $((MUSIC_SECTORS * SECTOR_SIZE)) "$MUSIC_PART_IMG"
mkfs.vfat -F 32 -n "$MUSIC_LABEL" -i "$MUSIC_VOL_ID" "$MUSIC_PART_IMG" >/dev/null
dd if="$MUSIC_PART_IMG" of="$OUT_IMG" bs="$SECTOR_SIZE" seek="$MUSIC_START_SEC" conv=notrunc status=none

echo "==> [5/6] Releyendo tabla MBR y verificando firmas BootROM..."
sfdisk --dump "$OUT_IMG"

LOADER_BYTE_OFFSET=$((LOADER_START_SEC * SECTOR_SIZE))
for idx in 0 1 2 3; do
    off=$((LOADER_BYTE_OFFSET + idx * 65536))
    magic=$(dd if="$OUT_IMG" bs=1 skip=$((off + 64)) count=4 2>/dev/null | xxd -p)
    [[ "$magic" == "41533031" ]] || { echo "ERROR: Fallo post-escritura en SPL #$((idx+1))" >&2; exit 1; }
done

echo "==> [6/6] Inspeccionando contenido de SYSTEM (FAT32)..."
SYSTEM_BYTE_OFFSET=$((SYSTEM_START_SEC * SECTOR_SIZE))
mdir -i "${OUT_IMG}@@${SYSTEM_BYTE_OFFSET}" ::/

echo "--- Contenido extraído de SYSTEM/MANIFEST.TXT ---"
mcopy -i "${OUT_IMG}@@${SYSTEM_BYTE_OFFSET}" ::/MANIFEST.TXT -

echo "--- Contenido inicial de MUSIC (FAT32) ---"
MUSIC_BYTE_OFFSET=$((MUSIC_START_SEC * SECTOR_SIZE))
mdir -i "${OUT_IMG}@@${MUSIC_BYTE_OFFSET}" ::/

IMG_SHA256=$(sha256sum "$OUT_IMG" | awk '{print $1}')
echo "=============================================================================="
echo "EXITO: Imagen generada y verificada."
echo "Archivo : $OUT_IMG ($(stat -c '%s' "$OUT_IMG") bytes)"
echo "SHA-256 : $IMG_SHA256"
echo "=============================================================================="
