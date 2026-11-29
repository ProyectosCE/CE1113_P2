#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/../.." && pwd)
readonly SECTOR_SIZE=512
readonly LOADER_START_SEC=2048
readonly LOADER_SECTORS=8192
readonly SYSTEM_START_SEC=10240
readonly SYSTEM_SECTORS=524288
readonly MUSIC_START_SEC=534528
readonly END_RESERVE_SECTORS=2048

usage() {
    cat <<EOF
Uso simple (recomendado):
  $0 --board de1-soc
  $0 --board de10-standard

Busca una microSD removible, muestra sus datos y pide confirmacion interactiva.
Imagen por defecto: build/sd-reproductor-<placa>.img

Opciones avanzadas:
  --board <placa>         de1-soc o de10-standard (por defecto: BOARD o de1-soc).
  --image <archivo.img>   Cambia la imagen.
  --device </dev/...>     Evita la deteccion y usa ese disco completo.
  --confirm </dev/...>    Confirmacion no interactiva; debe coincidir exactamente.
  --allow-non-removable   Permite lectores que reportan RM=0 (nunca el disco raiz).
  --no-unmount            Rechaza particiones montadas en vez de desmontarlas tras confirmar.
  --recreate-music        Borra y vuelve a crear MUSIC (destructivo y no recomendado).
EOF
}

BOARD_NAME=${BOARD:-de1-soc}
IMAGE=__DEFAULT__
DEVICE=""
CONFIRM=""
ALLOW_NON_REMOVABLE=0
AUTO_UNMOUNT=1
RECREATE_MUSIC=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --board) BOARD_NAME=${2-}; shift 2 ;;
        --image) IMAGE=${2-}; shift 2 ;;
        --device) DEVICE=${2-}; shift 2 ;;
        --confirm) CONFIRM=${2-}; shift 2 ;;
        --allow-non-removable) ALLOW_NON_REMOVABLE=1; shift ;;
        --no-unmount) AUTO_UNMOUNT=0; shift ;;
        --recreate-music) RECREATE_MUSIC=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "ERROR: argumento desconocido: $1" >&2; usage >&2; exit 2 ;;
    esac
done

case "$BOARD_NAME" in
    de1|de1-soc|DE1-SoC) BOARD_ID=de1-soc ;;
    de10|de10-standard|DE10-Standard) BOARD_ID=de10-standard ;;
    *) echo "ERROR: placa no válida: $BOARD_NAME (use de1-soc o de10-standard)" >&2; exit 2 ;;
esac
DEFAULT_IMAGE="$REPO_ROOT/build/sd-reproductor-${BOARD_ID}.img"
[[ "$IMAGE" != __DEFAULT__ ]] || IMAGE="$DEFAULT_IMAGE"

[[ -f "$IMAGE" ]] || {
    echo "ERROR: no existe la imagen: $IMAGE" >&2
    echo "Generela primero con: $SCRIPT_DIR/crear_imagen_sd.sh" >&2
    exit 1
}
IMAGE=$(readlink -f "$IMAGE")

root_source=$(findmnt -nro SOURCE /)
root_disk=$( (lsblk -srnpo PATH,TYPE "$root_source" 2>/dev/null || true) | awk '$2 == "disk" { print $1; exit }' )
[[ -n "$root_disk" ]] || root_disk="$root_source"

candidate_is_safe() {
    local dev=$1 type ro rm tran
    type=$(lsblk -dnro TYPE "$dev" 2>/dev/null || true)
    ro=$(lsblk -dnro RO "$dev" 2>/dev/null || true)
    rm=$(lsblk -dnro RM "$dev" 2>/dev/null || true)
    tran=$(lsblk -dnro TRAN "$dev" 2>/dev/null || true)
    [[ "$type" == "disk" && "$ro" == "0" && "$dev" != "$root_disk" ]] || return 1
    [[ "$rm" == "1" || "$tran" == "mmc" || "$ALLOW_NON_REMOVABLE" == "1" ]] || return 1
}

if [[ -z "$DEVICE" ]]; then
    mapfile -t all_disks < <(lsblk -dnrpo PATH,TYPE | awk '$2 == "disk" { print $1 }')
    candidates=()
    for dev in "${all_disks[@]}"; do
        if candidate_is_safe "$dev"; then
            candidates+=("$dev")
        fi
    done
    case ${#candidates[@]} in
        0)
            echo "ERROR: no se detecto ninguna unidad removible grabable." >&2
            echo "Conecte la microSD y vuelva a ejecutar el script." >&2
            echo "Si el lector reporta RM=0, use --device /dev/... --allow-non-removable." >&2
            exit 1 ;;
        1) DEVICE=${candidates[0]} ;;
        *)
            echo "Hay varias unidades removibles; seleccione la microSD:"
            select choice in "${candidates[@]}" "Cancelar"; do
                [[ "$choice" == "Cancelar" ]] && exit 1
                if [[ -n "$choice" ]]; then DEVICE=$choice; break; fi
                echo "Seleccion invalida."
            done ;;
    esac
fi

case "$DEVICE" in /dev/*) ;; *) echo "ERROR: --device debe ser /dev/..." >&2; exit 1 ;; esac
DEVICE=$(readlink -f "$DEVICE")
[[ -b "$DEVICE" ]] || { echo "ERROR: no es un dispositivo de bloque: $DEVICE" >&2; exit 1; }
device_type=$(lsblk -dnro TYPE "$DEVICE")
[[ "$device_type" == "disk" ]] || { echo "ERROR: use el disco completo: $DEVICE" >&2; exit 1; }
[[ "$DEVICE" != "$root_disk" ]] || { echo "ERROR FATAL: $DEVICE contiene / ($root_source)." >&2; exit 1; }
device_ro=$(lsblk -dnro RO "$DEVICE")
[[ "$device_ro" == "0" ]] || { echo "ERROR: $DEVICE es de solo lectura" >&2; exit 1; }
device_rm=$(lsblk -dnro RM "$DEVICE")
device_tran=$(lsblk -dnro TRAN "$DEVICE" 2>/dev/null || true)
if [[ "$device_rm" != "1" && "$device_tran" != "mmc" && "$ALLOW_NON_REMOVABLE" != "1" ]]; then
    echo "ERROR: $DEVICE reporta RM=$device_rm (TRAN=${device_tran:-desconocido})." >&2
    echo "Verifique el lector y use --allow-non-removable si corresponde." >&2
    exit 1
fi

image_size=$(stat -c '%s' "$IMAGE")
device_size=$(lsblk -bdnro SIZE "$DEVICE")
(( image_size > 0 && device_size >= image_size )) || {
    echo "ERROR: la imagen ($image_size bytes) no cabe en $DEVICE ($device_size bytes)" >&2
    exit 1
}
sfdisk --verify "$IMAGE" >/dev/null
image_hash=$(sha256sum "$IMAGE" | awk '{print $1}')
device_identity=$(lsblk -bdnro MAJ:MIN,SIZE,MODEL,SERIAL "$DEVICE")

case "$DEVICE" in
    *[0-9]) music_device="${DEVICE}p2" ;;
    *)      music_device="${DEVICE}2" ;;
esac

PRESERVE_MUSIC=0
if [[ -b "$music_device" ]]; then
    music_label=$(lsblk -dnro LABEL "$music_device" 2>/dev/null || true)
    music_type=$(lsblk -dnro FSTYPE "$music_device" 2>/dev/null || true)
    music_start=$(lsblk -dnro START "$music_device" 2>/dev/null || true)
    music_size_bytes=$(lsblk -bdnro SIZE "$music_device" 2>/dev/null || true)
    if [[ "$music_label" == "MUSIC" && "$music_type" == "vfat" &&
          "$music_start" == "$MUSIC_START_SEC" && ${music_size_bytes:-0} -ge 67108864 ]]; then
        PRESERVE_MUSIC=1
    elif (( ! RECREATE_MUSIC )); then
        echo "ERROR: existe $music_device, pero no es la particion MUSIC esperada." >&2
        echo "No se borrara automaticamente. Revise la SD o use --recreate-music conscientemente." >&2
        exit 1
    fi
fi
if (( RECREATE_MUSIC )); then
    PRESERVE_MUSIC=0
fi

if (( PRESERVE_MUSIC )); then
    case "$DEVICE" in
        *[0-9]) system_device="${DEVICE}p1"; loader_device="${DEVICE}p3" ;;
        *)      system_device="${DEVICE}1";  loader_device="${DEVICE}3" ;;
    esac
    [[ -b "$system_device" && -b "$loader_device" ]] || {
        echo "ERROR: faltan SYSTEM P1 o LOADER P3; no es seguro preservar MUSIC." >&2; exit 1
    }
    [[ "$(lsblk -dnro START "$system_device")" == "$SYSTEM_START_SEC" &&
       "$(( $(lsblk -bdnro SIZE "$system_device") / SECTOR_SIZE ))" == "$SYSTEM_SECTORS" &&
       "$(lsblk -dnro START "$loader_device")" == "$LOADER_START_SEC" &&
       "$(( $(lsblk -bdnro SIZE "$loader_device") / SECTOR_SIZE ))" == "$LOADER_SECTORS" ]] || {
        echo "ERROR: la geometria de SYSTEM/LOADER no coincide; MUSIC no se tocara." >&2; exit 1
    }
fi

echo "======================================================================"
if (( PRESERVE_MUSIC )); then
    echo "ATENCION: se actualizaran LOADER y SYSTEM; MUSIC no se escribira"
else
    echo "ATENCION: instalacion completa; se borrara y creara MUSIC"
fi
echo "IMAGEN     : $IMAGE"
echo "BYTES      : $image_size"
echo "SHA-256    : $image_hash"
echo "DISPOSITIVO: $DEVICE"
echo "CAPACIDAD  : $device_size bytes"
echo "MODELO     : $(lsblk -dnro MODEL "$DEVICE" | sed 's/[[:space:]]*$//')"
echo "TRAN/RM    : ${device_tran:-desconocido}/$device_rm"
if (( PRESERVE_MUSIC )); then
    echo "MODO       : actualizar LOADER + SYSTEM; PRESERVAR MUSIC"
else
    echo "MODO       : instalacion completa; crear/formatear MUSIC"
fi
echo "======================================================================"
lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS,MODEL,TRAN,RM,RO "$DEVICE"

if [[ -z "$CONFIRM" ]]; then
    [[ -t 0 ]] || { echo "ERROR: requiere terminal interactiva o --confirm '$DEVICE'." >&2; exit 1; }
    echo
    read -r -p "Para confirmar, escriba exactamente $DEVICE: " CONFIRM
fi
[[ "$CONFIRM" == "$DEVICE" ]] || { echo "Cancelado: no se escribio nada." >&2; exit 1; }

mounted=$(lsblk -nrpo NAME,MOUNTPOINTS "$DEVICE" | awk '$2 != "" { print $1 }')
if [[ -n "$mounted" ]]; then
    if (( ! AUTO_UNMOUNT )); then
        echo "ERROR: hay particiones montadas:" >&2; printf '%s\n' "$mounted" >&2; exit 1
    fi
    echo "==> Desmontando particiones de la microSD..."
    while IFS= read -r part; do [[ -z "$part" ]] || sudo umount "$part"; done <<< "$mounted"
fi

current_identity=$(lsblk -bdnro MAJ:MIN,SIZE,MODEL,SERIAL "$DEVICE" 2>/dev/null || true)
[[ -n "$current_identity" && "$current_identity" == "$device_identity" ]] || {
    echo "ERROR: la identidad de $DEVICE cambio; no se escribio nada." >&2; exit 1
}
mounted=$(lsblk -nrpo NAME,MOUNTPOINTS "$DEVICE" | awk '$2 != "" { print }')
[[ -z "$mounted" ]] || { echo "ERROR: todavia hay particiones montadas." >&2; exit 1; }

if (( PRESERVE_MUSIC )); then
    music_guard_before=$(sudo dd if="$DEVICE" bs="$SECTOR_SIZE" \
        skip="$MUSIC_START_SEC" count=2048 status=none | sha256sum | awk '{print $1}')
    echo "==> Actualizando LOADER sin tocar MUSIC..."
    sudo dd if="$IMAGE" of="$DEVICE" bs="$SECTOR_SIZE" \
        skip="$LOADER_START_SEC" seek="$LOADER_START_SEC" count="$LOADER_SECTORS" \
        conv=notrunc,fsync status=progress
    echo "==> Actualizando SYSTEM sin tocar MUSIC..."
    sudo dd if="$IMAGE" of="$DEVICE" bs="$SECTOR_SIZE" \
        skip="$SYSTEM_START_SEC" seek="$SYSTEM_START_SEC" count="$SYSTEM_SECTORS" \
        conv=notrunc,fsync status=progress
    sync
    echo "==> Verificando LOADER y SYSTEM mediante relectura..."
    for region in \
        "LOADER:$LOADER_START_SEC:$LOADER_SECTORS" \
        "SYSTEM:$SYSTEM_START_SEC:$SYSTEM_SECTORS"; do
        IFS=: read -r name start count <<< "$region"
        expected=$(dd if="$IMAGE" bs="$SECTOR_SIZE" skip="$start" count="$count" status=none | sha256sum | awk '{print $1}')
        actual=$(sudo dd if="$DEVICE" bs="$SECTOR_SIZE" skip="$start" count="$count" status=none | sha256sum | awk '{print $1}')
        [[ "$actual" == "$expected" ]] || {
            echo "ERROR FATAL: SHA-256 distinto en $name" >&2; exit 1
        }
        echo "    $name OK: $actual"
    done
    music_guard_after=$(sudo dd if="$DEVICE" bs="$SECTOR_SIZE" \
        skip="$MUSIC_START_SEC" count=2048 status=none | sha256sum | awk '{print $1}')
    [[ "$music_guard_after" == "$music_guard_before" ]] || {
        echo "ERROR FATAL: cambio inesperado en el inicio de MUSIC" >&2; exit 1
    }
    echo "    MUSIC preservada: $music_guard_after"
    read_hash="verificacion regional; MUSIC preservada"
else
    echo "==> Escribiendo instalacion completa en $DEVICE..."
    sudo dd if="$IMAGE" of="$DEVICE" bs=4M conv=fsync status=progress
    sync
    echo "==> Verificando SHA-256 mediante relectura completa..."
    read_hash=$(sudo head -c "$image_size" "$DEVICE" | sha256sum | awk '{print $1}')
    [[ "$read_hash" == "$image_hash" ]] || {
        echo "ERROR FATAL: SHA-256 distinto (imagen=$image_hash, SD=$read_hash)" >&2; exit 1
    }
    total_sectors=$((device_size / SECTOR_SIZE))
    music_sectors=$((total_sectors - MUSIC_START_SEC - END_RESERVE_SECTORS))
    (( music_sectors >= 131072 )) || {
        echo "ERROR: no quedan al menos 64 MiB para MUSIC" >&2; exit 1
    }
    echo "==> Expandiendo MBR P2 MUSIC al resto de la tarjeta..."
    printf 'start=%s, size=%s, type=c\n' "$MUSIC_START_SEC" "$music_sectors" |
        sudo sfdisk --quiet --force -N 2 "$DEVICE"
    sudo blockdev --rereadpt "$DEVICE"
    command -v udevadm >/dev/null && sudo udevadm settle
    for _ in 1 2 3 4 5; do
        [[ -b "$music_device" ]] && break
        sleep 1
    done
    [[ -b "$music_device" ]] || { echo "ERROR: no aparecio $music_device" >&2; exit 1; }
    echo "==> Formateando $music_device como FAT32, etiqueta MUSIC..."
    sudo mkfs.vfat -F 32 -n MUSIC -i 20261129 "$music_device" >/dev/null
    sync
    music_label=$(sudo blkid -s LABEL -o value "$music_device" || true)
    music_type=$(sudo blkid -s TYPE -o value "$music_device" || true)
    [[ "$music_label" == "MUSIC" && "$music_type" == "vfat" ]] || {
        echo "ERROR: verificacion de MUSIC fallo (label=$music_label, type=$music_type)" >&2
        exit 1
    }
fi
sudo blockdev --rereadpt "$DEVICE" 2>/dev/null || true
if (( PRESERVE_MUSIC )); then
    echo "EXITO: LOADER y SYSTEM actualizados; MUSIC se preservo sin escribir."
else
    echo "EXITO: microSD instalada; imagen verificada: $read_hash"
fi
lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS,MODEL,TRAN,RM,RO "$DEVICE"
