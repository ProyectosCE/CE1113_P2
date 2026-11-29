#!/usr/bin/env bash
# Reporta el uso real definido por ocram.ld: secciones, BSS, pilas y reservas.
set -euo pipefail

ELF="${1:?Uso: reporte_ocram.sh <firmware.elf>}"
NM="${NM:-arm-none-eabi-nm}"
OBJDUMP="${OBJDUMP:-arm-none-eabi-objdump}"

simbolo()
{
    local nombre="$1"
    local hex
    hex="$($NM -n "$ELF" | awk -v nombre="$nombre" '$3 == nombre { print $1; encontrado=1 } END { if (!encontrado) exit 1 }')" || {
        echo "ERROR: falta el simbolo de linker $nombre en $ELF" >&2
        exit 1
    }
    printf '%u' "$((0x$hex))"
}

ocram_inicio="$(simbolo __ocram_inicio)"
ocram_tamano="$(simbolo __ocram_tamano)"
imagen_inicio="$(simbolo __imagen_inicio)"
imagen_fin="$(simbolo __imagen_fin)"
pilas_tamano="$(simbolo __pilas_tamano)"
reserva_tope="$(simbolo __reserva_tope_tamano)"
libre="$(simbolo __ocram_libre)"
margen="$(simbolo __margen_ocram_minimo)"
usado_linker="$(simbolo __ocram_usada)"

imagen=$((imagen_fin - ocram_inicio))
usado=$((imagen + pilas_tamano + reserva_tope))
crecimiento=$((libre - margen))
porcentaje=$((usado * 100 / ocram_tamano))

if (( imagen_inicio != ocram_inicio )); then
    echo "ERROR: la imagen no comienza al inicio de OCRAM" >&2
    exit 1
fi

alloc_inicio=-1
alloc_fin=0
while read -r direccion_hex tamano_hex; do
    direccion=$((0x$direccion_hex))
    tamano=$((0x$tamano_hex))
    (( tamano > 0 )) || continue
    fin=$((direccion + tamano))
    if (( alloc_inicio < 0 || direccion < alloc_inicio )); then
        alloc_inicio=$direccion
    fi
    if (( fin > alloc_fin )); then
        alloc_fin=$fin
    fi
done < <("$OBJDUMP" -h "$ELF" | awk '
    /^[[:space:]]*[0-9]+[[:space:]]/ {
        tamano=$3; direccion=$4
        getline atributos
        if (atributos ~ /ALLOC/) print direccion, tamano
    }
')

if (( alloc_inicio != imagen_inicio || alloc_fin != imagen_fin )); then
    echo "ERROR: hay secciones ALLOC fuera de la imagen contabilizada por ocram.ld" >&2
    printf '       ALLOC: 0x%08X..0x%08X; imagen: 0x%08X..0x%08X\n' \
        "$alloc_inicio" "$alloc_fin" "$imagen_inicio" "$imagen_fin" >&2
    exit 1
fi

if (( usado != usado_linker || usado + libre != ocram_tamano )); then
    echo "ERROR: la aritmetica del reporte no coincide con los simbolos del linker" >&2
    exit 1
fi

if (( libre < margen )); then
    echo "ERROR: quedan $libre bytes libres; el minimo es $margen" >&2
    exit 1
fi

printf '%s\n' \
    "OCRAM:" \
    "  imagen (.text/.rodata/.data/.bss): $imagen bytes" \
    "  pilas IRQ+SVC:                   $pilas_tamano bytes" \
    "  reserva del tope:                $reserva_tope bytes" \
    "  usado total:                     $usado / $ocram_tamano bytes ($porcentaje %)" \
    "  libre antes de las pilas:        $libre bytes" \
    "  margen minimo obligatorio:       $margen bytes" \
    "  crecimiento disponible:          $crecimiento bytes"
