echo "=================================================="
echo " Reproductor HPS/FPGA - Arranque autonomo (Hito 6)"
echo "=================================================="

# 1. Seleccion explicita de SD y particion SYSTEM (mmc 0:1)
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

# 3. Cargar reproductor.rbf a direccion segura en DDR3 (0x01000000)
echo "Cargando ${rbf_file} (0x${filesize} bytes) en ${loadaddr}..."
fatload mmc 0:1 ${loadaddr} ${rbf_file}
if test $? -ne 0; then
    echo "ERROR FATAL: Fallo al leer ${rbf_file} desde mmc 0:1."
    exit 1
fi

if test "${filesize}" != "${rbf_expected_size}"; then
    echo "ERROR FATAL: Tamano leido corrupto (${filesize} != 0x${rbf_expected_size})."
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

# 7. Verificacion inocua de registros del diseno FPGA (LW bridge 0xFF200000)
echo "Verificando acceso inocuo a registros FPGA (SWITCHES=0xFF200040, LEDS=0xFF200000):"
md.l 0xff200040 1
md.l 0xff200000 1

echo "EXITO HITO 6: FPGA programada y puentes activos."
