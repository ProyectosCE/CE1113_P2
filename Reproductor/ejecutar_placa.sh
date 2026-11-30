#!/usr/bin/env bash
# Programa la FPGA (.sof) y carga + ejecuta el firmware bare-metal (.elf) en el HPS.
# Uso: ./ejecutar_placa.sh [--solo-sw] [--solo-hw]
set -e

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="$DIR/../scripts"
source "$S/general/env.sh" >/dev/null

# Placa: la que pasa el Makefile (make run/load, con BOARD=... o .board.mk); si el script se
# corre directo, la de .board.mk (seleccionar_placa.sh) o, si no existe, la DE1-SoC.
if [ -z "${BOARD:-}" ] || [ -z "${OUT:-}" ]; then
    BOARD="de1-soc"
    OUT="output_de1"
    if [ -f "$DIR/.board.mk" ]; then
        BOARD=$(awk -F':= *' '/^BOARD/{print $2}' "$DIR/.board.mk")
        OUT=$(awk -F':= *' '/^OUT/{print $2}' "$DIR/.board.mk")
    fi
fi

SOF="$DIR/$OUT/reproductor.sof"
ELF="$DIR/sw/build/reproductor.elf"
PORT="${GDB_PORT:-3334}"
GDB="${GDB:-gdb-multiarch}"
SRV="$ALTERA_ROOT/riscfree/debugger/gdbserver-arm/ash-arm-gdb-server"

DO_HW=1
DO_SW=1
for arg in "$@"; do
    case "$arg" in
        --solo-sw) DO_HW=0 ;;
        --solo-hw) DO_SW=0 ;;
        *) echo "Uso: $0 [--solo-sw] [--solo-hw]" >&2; exit 1 ;;
    esac
done

echo ">> Placa destino: $BOARD ($OUT)"

# 1. Programar la FPGA
if [ "$DO_HW" -eq 1 ]; then
    [ -f "$SOF" ] || { echo "ERROR: No existe $SOF. Ejecuta 'make hw' primero." >&2; exit 1; }
    echo ">> Programando FPGA con $SOF..."
    "$S/general/program.sh" "$SOF"
fi

if [ "$DO_SW" -eq 0 ]; then
    echo ">> Listo: FPGA programada en $BOARD."
    exit 0
fi

# Solo software: la FPGA ya debe estar programada (la consola y los periféricos están en ella)
if [ "$DO_HW" -eq 0 ]; then
    echo ">> Solo software: la FPGA debe estar programada con $OUT/reproductor.sof (make prog)."
fi

# 2. Verificar ELF y servidor GDB
[ -f "$ELF" ] || { echo "ERROR: No existe $ELF. Ejecuta 'make sw' primero." >&2; exit 1; }
[ -x "$SRV" ] || { echo "ERROR: No encuentro $SRV." >&2; exit 1; }

IDCODE=$(jtagconfig 2>/dev/null | awk '/SOCVHPS/{print $1; exit}')
[ -n "$IDCODE" ] || { echo "ERROR: jtagconfig no detecta el HPS (SOCVHPS). Revisa cable y alimentacion." >&2; exit 1; }

# 3. Arrancar gdb-server temporal si no hay uno escuchando ya en $PORT
SRV_PID=""
LOG=$(mktemp)
cleanup() {
    if [ -n "$SRV_PID" ]; then
        kill "$SRV_PID" 2>/dev/null || true
    fi
    rm -f "$LOG"
}
trap cleanup EXIT

if ! ss -ltn 2>/dev/null | grep -q ":$PORT "; then
    "$SRV" --device "$IDCODE" --auto-detect true --probe-type usb-blaster-2 \
        --core-number 0 --gdb-port "$PORT" >"$LOG" 2>&1 &
    SRV_PID=$!

    READY=0
    for _ in $(seq 1 50); do
        if ! kill -0 "$SRV_PID" 2>/dev/null; then
            echo "ERROR: ash-arm-gdb-server termino inesperadamente:" >&2
            cat "$LOG" >&2
            exit 1
        fi
        if ss -ltn 2>/dev/null | grep -q ":$PORT "; then
            READY=1
            break
        fi
        sleep 0.2
    done

    if [ "$READY" -eq 0 ]; then
        echo "ERROR: Timeout esperando el puerto $PORT de ash-arm-gdb-server:" >&2
        cat "$LOG" >&2
        exit 1
    fi
fi

# 4. Cargar ELF en el Cortex-A9, habilitar puentes HPS<->FPGA y ejecutar
# Se fija PC explicitamente para no depender de donde se detuvo BootROM/U-Boot/Linux al conectar.
echo ">> Cargando y ejecutando $(basename "$ELF") en Cortex-A9 (core 0)..."
"$GDB" -batch \
    -ex "set architecture armv7" \
    -ex "set remotetimeout 30" \
    -ex "target extended-remote :$PORT" \
    -ex "set *(unsigned int *)0xFFD05014 = *(unsigned int *)0xFFD05014 | 0x40" \
    -ex "set *(unsigned int *)0xFFD0501C = 0" \
    -ex "set *(unsigned int *)0xFF800000 = 0x18" \
    -ex "load" \
    -ex "set \$pc = _start" \
    -ex "detach" \
    "$ELF"

if [ "$DO_HW" -eq 1 ]; then
    echo ">> Listo: FPGA programada y software en ejecucion en $BOARD."
else
    echo ">> Listo: software en ejecucion en $BOARD."
fi
echo ">> La salida del programa se ve con 'make consola' (despues de programar la FPGA)."
