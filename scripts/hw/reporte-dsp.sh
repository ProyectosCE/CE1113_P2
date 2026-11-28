#!/usr/bin/env bash
# reporte-dsp.sh
# Reporte de síntesis de dsp_filter: recursos del módulo y timing a 50 MHz, a partir de la
# compilación completa del sistema (make hw). No compila nada.
#
# Uso (desde Reproductor/, después de make clean && make hw):
#     ../scripts/hw/reporte-dsp.sh             placa de .board.mk (seleccionar_placa.sh), o la DE1-SoC
#     ../scripts/hw/reporte-dsp.sh de1|de10    salida de esa placa (output_de1/ u output_de10/)
#     ../scripts/hw/reporte-dsp.sh <carpeta>   cualquier otra carpeta de salida de make hw
#
# Deja los reportes en <carpeta>/reporte-dsp/ y muestra un resumen en la terminal:
#     recursos.txt              filas del sistema y de dsp_filter en Resource Utilization by Entity
#     fmax.txt, relojes.txt     Fmax de cada reloj y relojes definidos
#     sin-restringir.txt        caminos y relojes sin restricciones (report_ucp)
#     setup-caminos.txt         10 caminos más lentos dentro de dsp_filter (Slow 85 °C)
#     setup-camino-critico.txt  detalle del camino más lento (Slow 85 °C)
#     hold-caminos.txt          10 caminos de hold más justos dentro de dsp_filter (Fast 0 °C)
#     timing.log                salida completa de quartus_sta
set -euo pipefail

DIR=$(cd "$(dirname "$0")" && pwd)
RAIZ=$(cd "$DIR/../.." && pwd)
SV="$RAIZ/Reproductor/ip/dsp_filter/dsp_filter.sv"
SISTEMA=reproductor
INSTANCIA='dsp_filter:dsp_filter'   # nodo de la jerarquía: entidad:instancia en reproductor.qsys

error() { echo "ERROR: $*" >&2; exit 1; }

# Misma carpeta que usa el Makefile: la placa de .board.mk o, si no existe, la DE1-SoC
case "${1:-}" in
    "")
        OUT=output_de1
        if [ -f .board.mk ]; then
            OUT=$(awk '$1 == "OUT" { print $3 }' .board.mk)
        fi
        ;;
    de1|de1-soc)         OUT=output_de1 ;;
    de10|de10-standard)  OUT=output_de10 ;;
    *)                   OUT=$1 ;;
esac
[ -d "$OUT" ] || error "no existe la carpeta '$OUT'. Corra el script desde Reproductor/ después de make hw."
OUT=$(cd "$OUT" && pwd)
[ -f "$OUT/$SISTEMA.qpf" ] || error "no hay proyecto $SISTEMA.qpf en '$OUT'. Compile primero con make hw."

FIT=$(ls "$OUT/output_files/$SISTEMA.fit.rpt" "$OUT/$SISTEMA.fit.rpt" 2>/dev/null | head -1 || true)
[ -n "$FIT" ] || error "no hay $SISTEMA.fit.rpt en '$OUT': la compilación no llegó al fitter (ver $OUT/build.log)."

# make hw no recompila si solo cambia el RTL: no reportar cifras de un dsp_filter viejo
if [ "$SV" -nt "$FIT" ]; then
    error "dsp_filter.sv es más nuevo que la compilación. Corra make clean && make hw."
fi

DEST="$OUT/reporte-dsp"
mkdir -p "$DEST"

# ---------------- Recursos (Fitter Resource Utilization by Entity) ----------------
# Se guardan el encabezado de la tabla, la fila del sistema completo (la primera) y las filas
# de dsp_filter y sus hijos. En la terminal se muestran solo las columnas principales.
awk -F';' -v inst="$INSTANCIA" -v dest="$DEST/recursos.txt" '
    function limpiar(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    function sangria(s) { sub(/[ \t]+$/, "", s); sub(/^ /, "", s); return s }
    /^; Fitter Resource Utilization by Entity/ { tabla = 1; next }
    tabla && /^; Compilation Hierarchy Node/ {
        print > dest
        for (i = 2; i <= NF; i++) {
            c = limpiar($i)
            if (c ~ /^ALMs needed/)               col_alm = i
            if (c == "Dedicated Logic Registers") col_reg = i
            if (c == "Block Memory Bits")         col_mem = i
            if (c == "DSP Blocks")                col_dsp = i
            if (c == "Full Hierarchy Name")       col_jer = i
        }
        encabezado = 1; next
    }
    encabezado && /^\+/ { if (filas > 0) exit; next }
    encabezado && /^;/ {
        filas++
        jerarquia = limpiar($col_jer)
        if (filas == 1 || index(jerarquia, inst) > 0) {
            print > dest
            printf "  %-40s %18s %16s %12s %6s\n", sangria($2), limpiar($col_alm), limpiar($col_reg),
                   limpiar($col_mem), limpiar($col_dsp)
            if (index(jerarquia, inst) > 0) encontrado = 1
        }
    }
    END {
        if (!encabezado) { print "ERROR: no encontré la tabla Fitter Resource Utilization by Entity" > "/dev/stderr"; exit 2 }
        if (!col_jer) { print "ERROR: la tabla no tiene la columna Full Hierarchy Name" > "/dev/stderr"; exit 2 }
        if (!encontrado) { print "ERROR: dsp_filter no aparece en la tabla (¿cambió la instancia en reproductor.qsys?)" > "/dev/stderr"; exit 2 }
    }
' "$FIT" > "$DEST/recursos-resumen.txt" || error "no se pudieron leer los recursos de $FIT"

# ---------------- Timing (quartus_sta sobre la compilación existente) ----------------
TCL="$DEST/reporte-dsp.tcl"
cat > "$TCL" <<'EOF'
# Generado por scripts/hw/reporte-dsp.sh: timing de dsp_filter
set proyecto [lindex $quartus(args) 0]
set dest     [lindex $quartus(args) 1]
set patron   {*dsp_filter:dsp_filter|*}

project_open $proyecto -revision $proyecto
create_timing_netlist
read_sdc
update_timing_netlist

# Peores casos del Cyclone V: setup en el modelo lento a 85 °C y hold en el rápido a 0 °C
set cond_setup ""
set cond_hold  ""
set disponibles {}
foreach_in_collection oc [get_available_operating_conditions] {
    set modelo [string tolower [get_operating_conditions_info $oc -model]]
    set temp   [get_operating_conditions_info $oc -temperature]
    lappend disponibles [get_operating_conditions_info $oc -display_name]
    if {$modelo eq "slow" && $temp == 85} { set cond_setup $oc }
    if {$modelo eq "fast" && $temp == 0}  { set cond_hold  $oc }
}
if {$cond_setup eq "" || $cond_hold eq ""} {
    post_message -type error "No encontré los modelos Slow 85C y Fast 0C. Disponibles: $disponibles"
    qexit -error
}

proc registros_dsp {patron} {
    set regs [get_registers -nowarn $patron]
    if {[get_collection_size $regs] == 0} {
        post_message -type error "No hay registros que coincidan con $patron"
        qexit -error
    }
    return $regs
}

proc slack {resultado} {
    set s [lindex $resultado 1]
    if {$s eq ""} { return "sin caminos" }
    return [format "%.3f ns" $s]
}

# ---- Setup ----
set_operating_conditions $cond_setup
update_timing_netlist
set nombre_setup [get_operating_conditions_info $cond_setup -display_name]
set regs [registros_dsp $patron]

report_clocks -file "$dest/relojes.txt"
report_clock_fmax_summary -file "$dest/fmax.txt"
report_ucp -file "$dest/sin-restringir.txt"
set r_dsp [report_timing -setup -from $regs -to $regs -npaths 10 -detail summary \
               -file "$dest/setup-caminos.txt"]
report_timing -setup -from $regs -to $regs -npaths 1 -detail full_path \
    -file "$dest/setup-camino-critico.txt"
set r_clk [report_timing -setup -to_clock [get_clocks clk_clk] -npaths 1 -detail summary \
               -file "$dest/setup-clk_clk.txt"]

set relojes {}
foreach_in_collection c [all_clocks] { lappend relojes [get_clock_info -name $c] }

puts "RESUMEN: Relojes definidos: [join $relojes {, }]"
puts "RESUMEN: Setup ($nombre_setup)"
puts "RESUMEN:   dsp_filter (registro a registro): slack [slack $r_dsp]"
puts "RESUMEN:   clk_clk (todo el dominio)       : slack [slack $r_clk]"

# ---- Hold ----
set_operating_conditions $cond_hold
update_timing_netlist
set nombre_hold [get_operating_conditions_info $cond_hold -display_name]
set regs [registros_dsp $patron]

set h_dsp [report_timing -hold -from $regs -to $regs -npaths 10 -detail summary \
               -file "$dest/hold-caminos.txt"]
set h_clk [report_timing -hold -to_clock [get_clocks clk_clk] -npaths 1 -detail summary \
               -file "$dest/hold-clk_clk.txt"]

puts "RESUMEN: Hold ($nombre_hold)"
puts "RESUMEN:   dsp_filter (registro a registro): slack [slack $h_dsp]"
puts "RESUMEN:   clk_clk (todo el dominio)       : slack [slack $h_clk]"

delete_timing_netlist
project_close
EOF

set +u   # env.sh no está escrito para set -u
# shellcheck source=/dev/null
source "$RAIZ/scripts/general/env.sh" >/dev/null || error "no se pudo cargar el entorno de Quartus"
set -u

echo ">> Timing con quartus_sta (log completo: $DEST/timing.log)"
if ! (cd "$OUT" && quartus_sta -t "$TCL" "$SISTEMA" "$DEST") > "$DEST/timing.log" 2>&1; then
    grep -E "^(Error|Critical Warning)" "$DEST/timing.log" >&2 || true
    error "quartus_sta falló (ver $DEST/timing.log)"
fi

# ---------------- Resumen ----------------
echo
echo "== Recursos ($FIT)"
printf "  %-40s %18s %16s %12s %6s\n" "Nodo" "ALMs" "Registros" "Bits RAM" "DSP"
cat "$DEST/recursos-resumen.txt"
echo "  (entre paréntesis: lo que usa la entidad sola, sin sus hijos)"
echo
echo "== Timing"
sed -n 's/^RESUMEN: /  /p' "$DEST/timing.log"
# Fila de clk_clk en el Fmax Summary: ; Fmax ; Restricted Fmax ; Clock Name ; Note ;
awk -F';' '$4 ~ /clk_clk/ { gsub(/^ +| +$/, "", $2); gsub(/^ +| +$/, "", $3)
                            printf "  Fmax de clk_clk: %s (restringida: %s)\n", $2, $3 }' \
    "$DEST/fmax.txt"
# Fila del Unconstrained Paths Summary: ; Unconstrained Clocks ; setup ; hold ;
awk -F';' '$2 ~ /Unconstrained Clocks/ { gsub(/ +/, ""); printf "  Relojes sin restringir: %s (setup), %s (hold)\n", $3, $4; v = 1 }
           END { if (!v) print "  Relojes sin restringir: ver sin-restringir.txt" }' "$DEST/sin-restringir.txt"
echo
echo "Reportes en $DEST/"
