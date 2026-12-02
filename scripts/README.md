# Scripts de línea de comandos

Scripts para trabajar con Quartus Prime Lite 25.1std, la DE1-SoC y la DE10-Standard desde la
terminal. El `Makefile` de `Reproductor/` los usa; para el proyecto, ver el
[README principal](../README.md).

Por categoría:

**`scripts/general/`** (cualquier proyecto Quartus / DE1-SoC)

| Script | Funcion |
|---|---|
| `env.sh` | Configura el entorno (Quartus, Nios V, toolchain RISC-V, Questa, licencia SALT) |
| `build.sh` | Sintesis, fitter y assembler: genera el `.sof` desde fuentes + pines, un `.qsys` o un `.qpf` |
| `create-project.sh` | Solo crea el proyecto (.qpf/.qsf) desde un `.qsys`/`.qip` + pines, sin compilar |
| `program.sh` | Programa la FPGA de la DE1-SoC con un `.sof` por JTAG |
| `terminal.sh` | Abre la consola JTAG UART (`juart-terminal`) |

**`scripts/nios/`** (software para el Nios V, ejemplos)

| Script | Funcion |
|---|---|
| `build-sw.sh` | Desde un `.sopcinfo`: crea (si falta) el proyecto de software, genera el BSP y compila el ELF |
| `download.sh` | Descarga un `.elf` al Nios V por JTAG y lo ejecuta |
| `bake.sh` | Mete el firmware en la RAM on-chip del `.sof` sin volver a sintetizar |

Solo los usa `ejemplo-niosv/`: el reproductor no tiene Nios V.

**`scripts/hps/`** (ARM Cortex-A9 del HPS)

| Script | Funcion |
|---|---|
| `crear_imagen_sd.sh` | Con `--board de1-soc` o `de10-standard`, genera/valida `build/sd-reproductor-<placa>.img` con LOADER, SYSTEM y MUSIC FAT32 de 1 GiB; nunca escribe `/dev/*` |
| `grabar_imagen_sd.sh` | Coloca P2 `MUSIC` de 1 GiB al final de la SD; en actualizaciones escribe solo LOADER/SYSTEM, preservando íntegramente MUSIC |
| `gdb-server.sh` | Arranca el gdb-server de Ashling (incluido en Quartus) para el Cortex-A9, puerto 3334 |

**`scripts/dsp/`** (modelo del filtro en Python)

| Script | Funcion |
|---|---|
| `setup-env.sh` | `source scripts/dsp/setup-env.sh`: crea y activa el entorno virtual de `dsp/` e instala `dsp/requirements.txt` (ver [`docs/dsp/entorno-python.md`](../docs/dsp/entorno-python.md)) |

**`scripts/hw/`** (verificación del hardware propio)

| Script | Funcion |
|---|---|
| `docker.sh` | Lint y simulación en Docker con Verilator y cocotb (imagen en `Dockerfile`; ver `tests/hw/README.md`) |
| `reporte-dsp.sh` | Recursos y timing de `dsp_filter` a partir de la compilación de `make hw` (correr desde `Reproductor/`; `de1` o `de10` elige la placa, por defecto la de `.board.mk` o la DE1-SoC; deja los reportes en `output_de1/reporte-dsp/` u `output_de10/reporte-dsp/`) |

Plantilla de pines de la DE1-SoC en la raíz del repo: `de1-soc-pines.qsf` (CLOCK, KEY, SW, LEDR, HEX0-5).

## Requisitos

- Quartus instalado en `~/altera_lite/25.1std` (otra ruta: `export ALTERA_ROOT=/ruta/a/altera_lite/25.1std`).
- DE1-SoC o DE10-Standard conectada por el USB-Blaster (puerto USB-Blaster II/USB de la placa) y encendida.
- Reglas udev del USB-Blaster en `/etc/udev/rules.d/51-usbblaster.rules` (ver abajo; sin ellas
  `jtagconfig` solo funciona con `sudo`).

### Reglas udev del USB-Blaster (una vez por PC)

Sin este archivo, el usuario normal no tiene permiso sobre el cable y `jtagconfig` responde
`No JTAG hardware available`, aunque `lsusb` muestre `09fb:6810` o `09fb:6010` y
`sudo jtagconfig` sí vea la placa.

```bash
sudo tee /etc/udev/rules.d/51-usbblaster.rules > /dev/null <<'EOF'
# USB-Blaster
SUBSYSTEM=="usb", ATTRS{idVendor}=="09fb", ATTRS{idProduct}=="6001", MODE="0666"
SUBSYSTEM=="usb", ATTRS{idVendor}=="09fb", ATTRS{idProduct}=="6002", MODE="0666"
SUBSYSTEM=="usb", ATTRS{idVendor}=="09fb", ATTRS{idProduct}=="6003", MODE="0666"
# USB-Blaster II (6810 = sin firmware, 6010 = con firmware cargado)
SUBSYSTEM=="usb", ATTRS{idVendor}=="09fb", ATTRS{idProduct}=="6010", MODE="0666"
SUBSYSTEM=="usb", ATTRS{idVendor}=="09fb", ATTRS{idProduct}=="6810", MODE="0666"
EOF
sudo udevadm control --reload-rules && sudo udevadm trigger
```

Luego desconecte y vuelva a conectar el cable (o apague y encienda la placa), y verifique como
usuario normal:

```bash
sudo killall jtagd     # por si quedo un jtagd corriendo como root
jtagconfig             # 4BA00477 SOCVHPS y la FPGA: 02D120DD (DE1-SoC) o 02D020DD (DE10-Standard)
```

## Uso

### Entorno

```bash
source scripts/general/env.sh     # desde la raíz del repo
```

Agrega las herramientas al `PATH` de la sesión actual y define `QUARTUS_ROOTDIR` y
`SALT_LICENSE_SERVER` (Questa usa SALT, no `LM_LICENSE_FILE`; por defecto
`~/.altera.quartus/questa_lic.dat`). Tambien agrega `scripts/general/` y `scripts/nios/` al `PATH`,
asi que despues de hacer `source` se pueden llamar sin ruta (`build.sh`, `program.sh`, `terminal.sh`,
`download.sh`, `bake.sh`, `build-sw.sh`, `create-project.sh`). Los demás scripts lo cargan solos.

Para tenerlo en cada terminal: `echo 'source /ruta/a/CE1113_P2/scripts/general/env.sh' >> ~/.bashrc`.

### Compilar (sintesis -> bitstream)

```bash
# Fuentes + archivo de pines (crea el proyecto automaticamente en ./output)
scripts/general/build.sh -t top_module -p pines.qsf top_module.v otro.sv timing.sdc

# Opciones: -d dispositivo (def. 5CSEMA5F31C6), -o directorio de salida, -n nombre
# Proyecto Quartus existente
scripts/general/build.sh ruta/proyecto.qpf
```

- `-t` es el modulo top-level; las fuentes pueden ser `.v .sv .vhd .qip .sdc`. Con `-q sistema.qsys`
  `-t` es opcional: por defecto es el nombre del sistema (`hello.qsys` -> `hello`); sin HDL propio, un
  `-t` distinto da un error inmediato. `-n` cambia solo el nombre del proyecto (`-t hello -n hello_auto`).
- El archivo de pines es cualquier `.qsf`/`.tcl` con `set_location_assignment` e
  `set_instance_assignment` (p. ej. el de Terasic para la DE1-SoC; los nombres de puerto
  del top deben coincidir con los del archivo, como `CLOCK_50`, `LEDR[0]`).
- Incluya un `.sdc` (p. ej. `create_clock -period 20 [get_ports CLOCK_50]`); sin el, Quartus
  avisa y no optimiza la temporizacion.
- Imprime la ruta del `.sof`; el log completo queda en `build.log`. El `.sof` queda en el directorio de salida (`./output`).

### Sistemas Platform Designer (.qsys)

```bash
# Genera el .qip con qsys-generate, crea el proyecto y compila
scripts/general/build.sh -t hello -p pines.qsf -q hello.qsys timing.sdc
# Solo crear el proyecto (abrirlo en Quartus), sin compilar
scripts/general/create-project.sh -t hello -p pines.qsf -q hello.qsys timing.sdc
# Si ya tiene el .qip generado, pasarlo como fuente
scripts/general/create-project.sh -t hello -p pines.qsf hello/synthesis/hello.qip timing.sdc
```

### Software para Nios V

El `.sopcinfo` (generado junto con el `.qip` por Platform Designer/`qsys-generate`) describe
la plataforma: de el salen el BSP (`system.h` con las bases de cada periferico, linker script,
drivers). Requisitos: `niosv-bsp`/`niosv-app` (incluidos en `env.sh`), `cmake`, la toolchain
`riscv32-unknown-elf` y el USB-Blaster para descargar.

```bash
scripts/nios/build-sw.sh sistema.sopcinfo [directorio] [-n nombre] [-s fuentes] [-f]
```

Un solo comando, solo con el `.sopcinfo` como argumento obligatorio:
- el directorio del proyecto (por defecto `sw/` junto al `.sopcinfo`) se crea si no existe;
- si ya hay codigo (`.c`, `.cpp`, `.S`) en `src/` lo usa tal cual; si no, escribe un `src/main.c`
  minimo (hola mundo por la JTAG UART; cuenta en los LEDs si el sistema tiene un PIO `leds`);
- genera el BSP (`bsp/`, con `system.h`) y lo regenera solo si cambia el `.sopcinfo` (`-f` lo fuerza);
- compila y deja `build/app/build/<nombre>.elf` (por defecto `app.elf`) y `onchip_memory2_0.hex`.

Agregue sus `.c`/`.h` en `src/` y vuelva a ejecutarlo (la app se regenera cada vez). Los ajustes del
BSP estan en la variable `BSP_SETTINGS` (por defecto: drivers reducidos, `-Os`, sin `exit`, pensados
para RAM de 8 KB, donde no cabe `printf`: use `alt_putstr()`). Luego se descarga con
`download.sh build/app/build/app.elf`.

### Programar la FPGA

```bash
scripts/general/program.sh diseno.sof        # dispositivo 2 (FPGA)
scripts/general/program.sh diseno.sof 2      # indice explicito
```

La cadena JTAG de la DE1-SoC tiene dos dispositivos: `1` = HPS (ARM, `SOCVHPS`) y
`2` = FPGA (Cyclone V). Se puede verificar con `jtagconfig`.

### Terminal JTAG UART

```bash
scripts/general/terminal.sh          # instancia 0
scripts/general/terminal.sh 1        # otra instancia de JTAG UART
DEVICE=2 scripts/general/terminal.sh # dispositivo de la cadena (2 por defecto)
```

Salir con `Ctrl+C`. Requiere que la FPGA ya este programada con un diseno que
incluya el IP *JTAG UART*.

## Flujo tipico

```bash
scripts/general/build.sh -t top -p pines.qsf top.v timing.sdc
scripts/general/program.sh output/top.sof
scripts/general/terminal.sh
```

## Problemas comunes

- **"No se detecta el USB-Blaster" / `No JTAG hardware available`**:
  1. `lsusb | grep -i 09fb`: si no aparece nada, revise alimentacion y que el cable este en el
     conector USB-Blaster (tipo B, junto a la alimentacion), no en el mini-USB de la UART.
  2. Si aparece pero `jtagconfig` falla y `sudo $QUARTUS_ROOTDIR/bin/jtagconfig` funciona, faltan
     las reglas udev (ver *Requisitos*). Despues de probar con `sudo`, haga `sudo killall jtagd`:
     un `jtagd` de root impide que el usuario normal se conecte.
  3. Si no, reinicie el demonio: `jtagconfig --stop` (o `killall jtagd`) y reintente.
- **El terminal no muestra nada**: confirme que la FPGA esta programada y que la
  instancia coincide con la de su JTAG UART.

### Depurar el ARM (HPS) por JTAG

Requiere `sudo apt install gcc-arm-none-eabi binutils-arm-none-eabi gdb-multiarch` (el toolchain
`Arm/` de RiscFree solo trae `aarch64`, que no sirve para el Cortex-A9). El gdb-server si viene con
Quartus.

```bash
scripts/hps/gdb-server.sh                 # terminal 1: se queda esperando a gdb (Q para salir)
gdb-multiarch -x cargar.gdb programa.elf  # terminal 2: ver tests/hps-ocram/cargar.gdb
```

- Sin SD, el BootROM deja activo un watchdog que reinicia el HPS a los pocos segundos: hay que
  apagarlo desde gdb antes del `load` (lo hace `cargar.gdb`).
- No repita `target remote` en una sesion ya conectada: el gdb-server queda colgado. Si pasa,
  cierre gdb, `Q` en el gdb-server, vuelva a arrancarlo y reconecte.
- Probado en la DE1-SoC: sin preloader, el depurador y el CPU acceden a los 64 KB de la OCRAM
  (`0xFFFF0000`); ahi corre el programa. Prueba minima en `tests/hps-ocram/`.

### Descargar un ELF a mano

```bash
scripts/nios/download.sh programa.elf [--no-run] [--no-reset]
```

## Ejemplos

`ejemplo-blink/` (Verilog + pines) y `ejemplo-niosv/` (Platform Designer + Nios V) recorren todo el
flujo con estos scripts; cada uno tiene su `README.md` con los pasos.

## Licencia

MIT (ver `LICENSE`).
