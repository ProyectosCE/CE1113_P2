#!/usr/bin/env bash
# Selecciona la placa destino (de1-soc o de10-standard) y separa los directorios de salida.
# Uso: ./seleccionar_placa.sh [de1|de10]
#
# Solo escribe .board.mk (no versionado). reproductor.qsys no se toca: queda con el FPGA de la
# DE1-SoC y el Makefile le pasa el de la placa elegida a qsys-generate (--part=$(DEVICE)), así
# cambiar de placa no deja archivos versionados modificados.
set -e

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CFG="$DIR/.board.mk"

CHOICE="${1:-}"
if [ -z "$CHOICE" ]; then
    echo "=========================================="
    echo " Selecciona la placa FPGA destino:"
    echo "   1) DE1-SoC       (5CSEMA5F31C6)"
    echo "   2) DE10-Standard (5CSXFC6D6F31C6)"
    echo "=========================================="
    read -rp "Opcion [1/2]: " CHOICE
fi

case "$CHOICE" in
    1|de1|de1-soc|DE1-SoC)
        BOARD="de1-soc"
        DEVICE="5CSEMA5F31C6"
        PINS="pines_de1_soc.qsf"
        OUT="output_de1"
        SYS_DIR="reproductor_de1"
        ;;
    2|de10|de10-standard|DE10-Standard)
        BOARD="de10-standard"
        DEVICE="5CSXFC6D6F31C6"
        PINS="pines_de10_standard.qsf"
        OUT="output_de10"
        SYS_DIR="reproductor_de10"
        ;;
    *)
        echo "Error: opcion '$CHOICE' no valida. Usa 'de1' o 'de10'." >&2
        exit 1
        ;;
esac

if [ ! -f "$DIR/$PINS" ]; then
    echo "ADVERTENCIA: Aun no existe '$PINS' en $DIR." >&2
fi

cat > "$CFG" <<EOF
# Generado automaticamente por seleccionar_placa.sh (no editar a mano)
BOARD   := $BOARD
DEVICE  := $DEVICE
PINS    := $PINS
OUT     := $OUT
SYS_DIR := $SYS_DIR
EOF

echo ">> Placa configurada: $BOARD ($DEVICE)"
echo ">> Pines: $PINS | Salida Quartus: $OUT/ | Salida Qsys: $SYS_DIR/"