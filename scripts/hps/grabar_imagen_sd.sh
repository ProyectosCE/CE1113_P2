#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/../.." && pwd)
DEFAULT_IMAGE="$REPO_ROOT/build/sd-reproductor-hito7.img"

usage() {
    cat <<EOF
Uso simple (recomendado):
  $0

Busca una microSD removible, muestra sus datos y pide confirmacion interactiva.
Imagen por defecto:
  $DEFAULT_IMAGE

Opciones avanzadas:
  --image <archivo.img>  Cambia la imagen.
  --device </dev/...>    Evita la deteccion y usa ese disco completo.
  --confirm </dev/...>   Confirmacion no interactiva; debe coincidir exactamente.
  --allow-non-removable  Permite lectores que reportan RM=0 (nunca el disco raiz).
  --no-unmount           Rechaza particiones montadas en vez de desmontarlas tras confirmar.
EOF
}

IMAGE="$DEFAULT_IMAGE"
DEVICE=""
CONFIRM=""
ALLOW_NON_REMOVABLE=0
AUTO_UNMOUNT=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --image) IMAGE=${2-}; shift 2 ;;
        --device) DEVICE=${2-}; shift 2 ;;
        --confirm) CONFIRM=${2-}; shift 2 ;;
        --allow-non-removable) ALLOW_NON_REMOVABLE=1; shift ;;
        --no-unmount) AUTO_UNMOUNT=0; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "ERROR: argumento desconocido: $1" >&2; usage >&2; exit 2 ;;
    esac
done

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

echo "======================================================================"
echo "ATENCION: se borrara la tabla de particiones de la unidad seleccionada"
echo "IMAGEN     : $IMAGE"
echo "BYTES      : $image_size"
echo "SHA-256    : $image_hash"
echo "DISPOSITIVO: $DEVICE"
echo "CAPACIDAD  : $device_size bytes"
echo "MODELO     : $(lsblk -dnro MODEL "$DEVICE" | sed 's/[[:space:]]*$//')"
echo "TRAN/RM    : ${device_tran:-desconocido}/$device_rm"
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

echo "==> Escribiendo la imagen en $DEVICE..."
sudo dd if="$IMAGE" of="$DEVICE" bs=4M conv=fsync status=progress
sync
echo "==> Verificando SHA-256 mediante relectura completa..."
read_hash=$(sudo head -c "$image_size" "$DEVICE" | sha256sum | awk '{print $1}')
[[ "$read_hash" == "$image_hash" ]] || {
    echo "ERROR FATAL: SHA-256 distinto (imagen=$image_hash, SD=$read_hash)" >&2; exit 1
}
sudo blockdev --rereadpt "$DEVICE" 2>/dev/null || true
echo "EXITO: microSD grabada y verificada: $read_hash"
lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS,MODEL,TRAN,RM,RO "$DEVICE"
