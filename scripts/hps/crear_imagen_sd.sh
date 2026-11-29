#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Especificación única del layout MBR (Hito 4: A2 + SYSTEM)
# Unidades: sectores de 512 bytes, alineamiento a 1 MiB (2048 sectores)
# ==============================================================================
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

# Espacio reservado posterior (a partir del sector 534528 = 261 MiB) para futura P2 MUSIC
readonly MUSIC_RESERVED_START_SEC=$((SYSTEM_END_SEC + 1))

# Tamaño total mínimo de la imagen: 262 MiB (1 MiB margen final limpio)
readonly IMG_TOTAL_MIB=262
readonly IMG_TOTAL_SECTORS=$((IMG_TOTAL_MIB * 1024 * 1024 / SECTOR_SIZE))  # 536576 sectores
readonly IMG_TOTAL_BYTES=$((IMG_TOTAL_SECTORS * SECTOR_SIZE))

# ==============================================================================
# Argumentos y validaciones de seguridad
# ==============================================================================
usage() {
    cat << USAGE
Uso: $0 --uboot-sfp <ruta/u-boot-with-spl.sfp> --out <ruta/salida.img> [--uboot-commit <hash>]

Opciones:
  --uboot-sfp     Ruta al binario combinado u-boot-with-spl.sfp (SPL x4 + u-boot.img)
  --out           Archivo .img de salida a crear (PROHIBIDO usar rutas /dev/*)
  --uboot-commit  Tag/commit de U-Boot para registrar en MANIFEST.TXT (opcional)
USAGE
    exit 1
}

UBOOT_SFP=""
OUT_IMG=""
UBOOT_COMMIT="v2025.01 (6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72)"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --uboot-sfp)
            UBOOT_SFP="$2"
            shift 2
            ;;
        --out)
            OUT_IMG="$2"
            shift 2
            ;;
        --uboot-commit)
            UBOOT_COMMIT="$2"
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            echo "ERROR: Argumento desconocido: $1" >&2
            usage
            ;;
    esac
done

[[ -n "$UBOOT_SFP" && -n "$OUT_IMG" ]] || usage

# Seguridad: jamás permitir escribir sobre dispositivos de bloque /dev/*
case "$OUT_IMG" in
    /dev/*)
        echo "ERROR FATAL: Se prohíbe escribir directamente sobre dispositivos /dev/* ($OUT_IMG)." >&2
        exit 1
        ;;
esac

if [[ -e "$OUT_IMG" && ! -f "$OUT_IMG" ]]; then
    echo "ERROR FATAL: La ruta de salida existe y no es un archivo regular: $OUT_IMG" >&2
    exit 1
fi

for cmd in sfdisk mkfs.vfat mcopy mdir sha256sum dd xxd; do
    command -v "$cmd" >/dev/null 2>&1 || {
        echo "ERROR: Herramienta requerida no encontrada: $cmd" >&2
        exit 1
    }
done

[[ -f "$UBOOT_SFP" ]] || {
    echo "ERROR: No existe el archivo u-boot-with-spl.sfp: $UBOOT_SFP" >&2
    exit 1
}

# ==============================================================================
# Validaciones de alineamiento, límites y contenido de u-boot-with-spl.sfp
# ==============================================================================
echo "==> [1/6] Validando geometría MBR y tamaño de u-boot-with-spl.sfp..."

(( LOADER_START_SEC % ALIGN_SECTORS == 0 )) || { echo "ERROR: LOADER no alineado a 1 MiB"; exit 1; }
(( SYSTEM_START_SEC % ALIGN_SECTORS == 0 )) || { echo "ERROR: SYSTEM no alineado a 1 MiB"; exit 1; }
(( LOADER_END_SEC < SYSTEM_START_SEC ))     || { echo "ERROR: Solapamiento LOADER y SYSTEM"; exit 1; }
(( SYSTEM_END_SEC < IMG_TOTAL_SECTORS ))    || { echo "ERROR: SYSTEM excede tamaño de imagen"; exit 1; }

LOADER_MAX_BYTES=$((LOADER_SECTORS * SECTOR_SIZE))
SFP_SIZE_BYTES=$(stat -c '%s' "$UBOOT_SFP")

if (( SFP_SIZE_BYTES <= 262144 )); then
    echo "ERROR: u-boot-with-spl.sfp ($SFP_SIZE_BYTES bytes) no contiene u-boot.img tras los 256 KiB de SPL." >&2
    exit 1
fi

if (( SFP_SIZE_BYTES > LOADER_MAX_BYTES )); then
    echo "ERROR: u-boot-with-spl.sfp ($SFP_SIZE_BYTES bytes) excede la partición LOADER ($LOADER_MAX_BYTES bytes)." >&2
    exit 1
fi

# Verificar las 4 firmas BootROM ("AS01" = 41533031) en offsets 0x00000, 0x10000, 0x20000, 0x30000
for idx in 0 1 2 3; do
    off=$((idx * 65536))
    magic=$(dd if="$UBOOT_SFP" bs=1 skip=$((off + 64)) count=4 2>/dev/null | xxd -p)
    if [[ "$magic" != "41533031" ]]; then
        echo "ERROR: Firma BootROM inválida en copia SPL #$((idx+1)) (offset 0x$(printf '%05X' $off)): '$magic' != '41533031'" >&2
        exit 1
    fi
done

echo "    OK: LOADER=${LOADER_SIZE_MIB}MiB (sec ${LOADER_START_SEC}..${LOADER_END_SEC}), SYSTEM=${SYSTEM_SIZE_MIB}MiB (sec ${SYSTEM_START_SEC}..${SYSTEM_END_SEC})"
echo "    OK: u-boot-with-spl.sfp = ${SFP_SIZE_BYTES} bytes (4 firmas AS01 verificadas)"

# ==============================================================================
# Creación de archivo limpio y tabla de particiones MBR
# ==============================================================================
echo "==> [2/6] Creando archivo de imagen vacío (${IMG_TOTAL_MIB} MiB) y tabla MBR..."

mkdir -p "$(dirname "$OUT_IMG")"
rm -f "$OUT_IMG"
truncate -s "$IMG_TOTAL_BYTES" "$OUT_IMG"

# Escribir tabla MBR con sfdisk (partición 1 = SYSTEM 0x0C, partición 3 = LOADER 0xA2)
sfdisk --quiet --label dos "$OUT_IMG" << SFDISK_EOF
unit: sectors

${OUT_IMG}1 : start=${SYSTEM_START_SEC}, size=${SYSTEM_SECTORS}, type=${SYSTEM_TYPE}, bootable
${OUT_IMG}3 : start=${LOADER_START_SEC}, size=${LOADER_SECTORS}, type=${LOADER_TYPE}
SFDISK_EOF

# ==============================================================================
# Escritura de SPL x4 + U-Boot dentro de partición 3 (0xA2)
# ==============================================================================
echo "==> [3/6] Escribiendo u-boot-with-spl.sfp en partición 3 (0xA2)..."

dd if="$UBOOT_SFP" of="$OUT_IMG" bs="$SECTOR_SIZE" seek="$LOADER_START_SEC" conv=notrunc status=none

# ==============================================================================
# Formateo FAT32 reproducible y carga de manifiesto en partición 1 (SYSTEM)
# ==============================================================================
echo "==> [4/6] Formateando partición 1 (${SYSTEM_LABEL}, FAT32) e inyectando MANIFEST.TXT..."

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

SYSTEM_PART_IMG="${TMP_DIR}/system_fat32.img"
truncate -s $((SYSTEM_SECTORS * SECTOR_SIZE)) "$SYSTEM_PART_IMG"

mkfs.vfat -F 32 -n "$SYSTEM_LABEL" -i "$SYSTEM_VOL_ID" -s 8 "$SYSTEM_PART_IMG" >/dev/null

SFP_SHA256=$(sha256sum "$UBOOT_SFP" | awk '{print $1}')
MANIFEST_FILE="${TMP_DIR}/MANIFEST.TXT"

cat << MANIFEST_EOF > "$MANIFEST_FILE"
PROYECTO=Reproductor Audio HPS/FPGA (DE1-SoC)
HITO=Hito 4 - Imagen minima MBR (A2 + SYSTEM)
PLACA=Terasic DE1-SoC (5CSEMA5F31C6)
UBOOT_VERSION=${UBOOT_COMMIT}
LAYOUT_MBR_P3_LOADER=start=${LOADER_START_SEC},sectors=${LOADER_SECTORS},type=0xA2,size=${LOADER_SIZE_MIB}MiB
LAYOUT_MBR_P1_SYSTEM=start=${SYSTEM_START_SEC},sectors=${SYSTEM_SECTORS},type=0x0C,size=${SYSTEM_SIZE_MIB}MiB,label=${SYSTEM_LABEL}
LAYOUT_MBR_P2_MUSIC_RESERVED_START=${MUSIC_RESERVED_START_SEC}
UBOOT_WITH_SPL_SFP_BYTES=${SFP_SIZE_BYTES}
UBOOT_WITH_SPL_SFP_SHA256=${SFP_SHA256}
MANIFEST_EOF

mcopy -i "$SYSTEM_PART_IMG" "$MANIFEST_FILE" ::/MANIFEST.TXT

# Volcar partición FAT32 al offset exacto dentro de la imagen MBR
dd if="$SYSTEM_PART_IMG" of="$OUT_IMG" bs="$SECTOR_SIZE" seek="$SYSTEM_START_SEC" conv=notrunc status=none

# ==============================================================================
# Relectura y auditoría completa de la imagen generada
# ==============================================================================
echo "==> [5/6] Releyendo tabla MBR y verificando integridad de particiones..."

sfdisk --dump "$OUT_IMG"

# Verificar firma BootROM dentro del archivo .img final en el offset físico de LOADER
LOADER_BYTE_OFFSET=$((LOADER_START_SEC * SECTOR_SIZE))
for idx in 0 1 2 3; do
    off=$((LOADER_BYTE_OFFSET + idx * 65536))
    magic=$(dd if="$OUT_IMG" bs=1 skip=$((off + 64)) count=4 2>/dev/null | xxd -p)
    if [[ "$magic" != "41533031" ]]; then
        echo "ERROR: Fallo de verificación post-escritura en SPL #$((idx+1)) dentro de $OUT_IMG" >&2
        exit 1
    fi
done

echo "==> [6/6] Inspeccionando contenido de SYSTEM (FAT32)..."
SYSTEM_BYTE_OFFSET=$((SYSTEM_START_SEC * SECTOR_SIZE))
mdir -i "${OUT_IMG}@@${SYSTEM_BYTE_OFFSET}" ::/

echo "--- Contenido extraído de SYSTEM/MANIFEST.TXT ---"
mcopy -i "${OUT_IMG}@@${SYSTEM_BYTE_OFFSET}" ::/MANIFEST.TXT -

IMG_SHA256=$(sha256sum "$OUT_IMG" | awk '{print $1}')
echo "=============================================================================="
echo "EXITO: Imagen mínima generada y verificada sin hardware."
echo "Archivo : $OUT_IMG ($(stat -c '%s' "$OUT_IMG") bytes)"
echo "SHA-256 : $IMG_SHA256"
echo "=============================================================================="
