echo "=================================================="
echo " Reproductor HPS/FPGA - Arranque autonomo (Hito 7)"
echo "=================================================="

# 1. Seleccion explicita de SD (mmc 0)
mmc dev 0
if test $? -ne 0; then
    echo "ERROR FATAL: No se detecto tarjeta SD en mmc 0."
    exit 1
fi

# 2. Verificar existencia y tamano exacto de reproductor.rbf
setenv rbf_file reproductor.rbf
setenv rbf_expected_size @RBF_EXPECTED_HEX@

fatsize mmc 0:1 ${rbf_file}
if test $? -ne 0; then
    echo "ERROR FATAL: No se encontro ${rbf_file} en SYSTEM (mmc 0:1)."
    exit 1
fi

if test "${filesize}" != "${rbf_expected_size}"; then
    echo "ERROR FATAL: Tamano de ${rbf_file} invalido (${filesize} != 0x${rbf_expected_size})."
    exit 1
fi

# 3. Cargar reproductor.rbf a DDR3 (${loadaddr} = 0x01000000)
echo "Cargando ${rbf_file} (0x${filesize} bytes) en ${loadaddr}..."
fatload mmc 0:1 ${loadaddr} ${rbf_file}
if test $? -ne 0; then
    echo "ERROR FATAL: Fallo al leer ${rbf_file} desde mmc 0:1."
    exit 1
fi

if test "${filesize}" != "${rbf_expected_size}"; then
    echo "ERROR FATAL: Tamano leido de ${rbf_file} corrupto (${filesize} != 0x${rbf_expected_size})."
    exit 1
fi

# 4. Poner puentes HPS-FPGA en estado seguro antes de reconfigurar
echo "Deshabilitando puentes HPS-FPGA..."
bridge disable

# 5. Programar FPGA y validar retorno
echo "Programando FPGA desde ${loadaddr} (0x${filesize} bytes)..."
fpga load 0 ${loadaddr} ${filesize}
if test $? -ne 0; then
    echo "ERROR FATAL: Fallo la programacion de la FPGA (fpga load)."
    exit 1
fi

# 6. Habilitar puentes solo tras configuracion exitosa
echo "Habilitando puentes HPS-FPGA..."
bridge enable
if test $? -ne 0; then
    echo "ERROR FATAL: Fallo al habilitar los puentes HPS-FPGA."
    exit 1
fi

# 7. Evidencia no destructiva del estado del FPGA Manager y del puente LW.
# En la DE1 validada se observo FPGAMGR_STAT=0x54 tras una carga correcta.
echo "Estado FPGA Manager y registros inocuos del puente LW:"
md.l 0xff706000 1
md.l 0xff200040 1
md.l 0xff200000 1

# 8. Validar tamano y rango OCRAM de reproductor.bin antes de cargar
setenv fw_file reproductor.bin
setenv fw_addr 0xffff0000
setenv fw_expected_size @BIN_EXPECTED_HEX@
setenv fw_max_size 0xd3f8

fatsize mmc 0:1 ${fw_file}
if test $? -ne 0; then
    echo "ERROR FATAL: No se encontro ${fw_file} en SYSTEM (mmc 0:1)."
    exit 1
fi

if test "${filesize}" != "${fw_expected_size}"; then
    echo "ERROR FATAL: Tamano de ${fw_file} invalido (${filesize} != 0x${fw_expected_size})."
    exit 1
fi

if test 0x${filesize} -gt ${fw_max_size}; then
    echo "ERROR FATAL: ${fw_file} excede el limite seguro de OCRAM (${filesize} > ${fw_max_size})."
    exit 1
fi

# 9. Cargar reproductor.bin en DDR3 (${loadaddr}) para cumplir LMB y copiar a OCRAM
echo "Cargando ${fw_file} (0x${filesize} bytes) en ${loadaddr}..."
fatload mmc 0:1 ${loadaddr} ${fw_file}
if test $? -ne 0; then
    echo "ERROR FATAL: Fallo al leer ${fw_file} desde mmc 0:1."
    exit 1
fi

if test "${filesize}" != "${fw_expected_size}"; then
    echo "ERROR FATAL: Tamano leido de ${fw_file} corrupto (${filesize} != 0x${fw_expected_size})."
    exit 1
fi

echo "Copiando ${fw_file} a OCRAM (${fw_addr})..."
cp.b ${loadaddr} ${fw_addr} 0x${filesize}

# 10. Entregar el CPU al firmware sin el mapa virtual de U-Boot.
#
# El comando `go` de U-Boot es un salto directo: no llama a
# cleanup_before_linux(). En ARMv7, `dcache off` limpia la D-cache y tambien
# desactiva la MMU. Esto hace visibles en OCRAM los bytes escritos por cp.b y
# elimina los atributos XN del mapa de U-Boot antes de buscar la primera
# instruccion en 0xFFFF0000. No ejecutar comandos que dependan de direcciones
# virtuales despues de este punto.
echo "Preparando CPU: limpiando D-cache y desactivando MMU/cache..."
dcache off
icache off

# 11. Saltar al punto de entrada _start (0xFFFF0000)
go ${fw_addr}
