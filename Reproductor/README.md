# Reproductor de audio — DE1-SoC

Proyecto II de CE-1113 Sistemas Empotrados: reproductor de audio WAV desde la microSD, con filtros
digitales (al menos uno en hardware propio), control por botones con interrupciones, tiempo en los
7 segmentos y metadatos por VGA.

**Arquitectura:** el HPS (ARM Cortex-A9) corre en bare metal y es el único procesador. Los
periféricos de la FPGA (audio, botones, switches, ADC, 7 segmentos, filtro DSP propio) cuelgan del
puente lightweight HPS-to-FPGA (`0xFF20_0000`).

> Estado de la base, módulos y pendientes: [`docs/README.md`](../docs/README.md).
>
> Placa: **DE1-SoC rev. F/G** (ADC LTC2308, no AD7928 como dice el enunciado).

## Archivos

| Archivo | Función |
|---|---|
| `reproductor.qsys` | Sistema de Platform Designer (top-level `reproductor`) |
| `pines_de1_soc.qsf`, `pines_de10_standard.qsf` | Asignación de pines de la FPGA en cada placa (los del HPS son dedicados) |
| `seleccionar_placa.sh` | Elige la placa (DE1-SoC o DE10-Standard) para `make`; escribe `.board.mk` (no versionado) |
| `timing.sdc` | Reloj de 50 MHz (`clk_clk`) |
| `Makefile` | Hardware (`qsys-generate`, Quartus, programación) y software del ARM (`make sw`, `make load`) |
| `ip/` | Componentes propios: `hex_ctrl`, `dsp_filter`, `vga_texto` |
| `sw/` | Software del ARM (bare metal) |

## Requisitos

- Quartus Prime Lite **25.1std** en `~/altera_lite/25.1std` (otra ruta: `export ALTERA_ROOT=...`).
- IP del **University Program** en el IP Catalog (audio, ADC y VGA). Vienen con Quartus 25.1std.
- DE1-SoC o DE10-Standard conectada por el USB-Blaster II (conector USB tipo B) y reglas udev
  instaladas (ver *Reglas udev del USB-Blaster* en [`scripts/README.md`](../scripts/README.md)).
  `jtagconfig` debe mostrar el HPS en la posición 1 y la FPGA en la 2:

  | Placa | (1) HPS | (2) FPGA |
  |---|---|---|
  | DE1-SoC | `4BA00477 SOCVHPS` | `02D120DD 5CSE(BA5\|MA5)` |
  | DE10-Standard | `4BA00477 SOCVHPS` | `02D020DD 5CSEBA6(.\|ES)/5CSEMA6/..` (es el 5CSXFC6D6; Quartus lo confirma al programar) |
- Software del ARM: compilador de 32 bits y gdb con soporte ARM:
  `sudo apt install gcc-arm-none-eabi binutils-arm-none-eabi gdb-multiarch`.
  El gdb-server para el Cortex-A9 es el de Ashling que viene con Quartus
  (`riscfree/debugger/gdbserver-arm/ash-arm-gdb-server`); se arranca con `scripts/hps/gdb-server.sh`.

Entorno en cada terminal:

```bash
source ../scripts/general/env.sh
```

## Compilar el hardware

El proyecto se compila para la DE1-SoC (por defecto) o para la DE10-Standard. Cada placa tiene su
FPGA, sus pines y sus carpetas de salida, así que las dos compilaciones pueden convivir:

| Placa | FPGA | Pines | Salida de Quartus | Sistema generado |
|---|---|---|---|---|
| DE1-SoC | 5CSEMA5F31C6 | `pines_de1_soc.qsf` | `output_de1/` | `reproductor_de1/` |
| DE10-Standard | 5CSXFC6D6F31C6 | `pines_de10_standard.qsf` | `output_de10/` | `reproductor_de10/` |

```bash
./seleccionar_placa.sh de10   # (opcional) fija la placa para los siguientes make; de1 para volver
make info                     # placa, FPGA, pines y carpeta de salida activos
make hw BOARD=de10            # o elegir la placa solo para un comando
```

`reproductor.qsys` queda con el FPGA de la DE1-SoC; `make` le pasa el de la placa activa a
`qsys-generate` (`--part`) y al firmware el nombre de la placa (`PLACA_NOMBRE`, se ve en la consola
y en el VGA). `make run` y `make load` usan la misma placa que el resto de `make`.

Los IP del University Program que tienen una placa elegida no cambian con `--part`, y sirven en las
dos placas: el ADC (*DE1-SoC*, rev. F o posterior, LTC2308) y `av_config` (*DE10-Standard*,
codec WM8731 en las dos) se probaron en las dos placas, incluida
[`tests/inc2-audio/`](../tests/inc2-audio/README.md) en la DE1-SoC con esta configuración.

El 2026-11-28 se probaron en las dos placas el reproductor completo (SD FAT32 con WAV, audio,
volumen, VGA, KEY y SW) y [`tests/io-adc/`](../tests/io-adc/README.md). Los filtros en el
reproductor y la prueba bit a bit de [`tests/hex-dsp/`](../tests/hex-dsp/README.md) se probaron
el 2026-11-29 en la DE10-Standard ([`docs/dsp/integracion-soc.md`](../docs/dsp/integracion-soc.md)). En el resto de esta sección, `output_de1/` es la carpeta de la DE1-SoC
(en la DE10-Standard, `output_de10/`).

```bash
cd Reproductor
make qsys      # (opcional) editar el sistema en Platform Designer
make hw        # qsys-generate -> proyecto -> pines DDR3 -> síntesis/fitter -> output_de1/reproductor.sof
make prog      # programa la FPGA por JTAG
make report    # resumen de recursos (ALMs, registros, memoria, DSP)
```

Qué hace `make hw`:

1. `build.sh -C` genera el sistema (`qsys-generate`) y crea `output_de1/reproductor.qpf` con el `.qip`,
   los pines y el `.sdc`.
2. `quartus_map` (Analysis & Synthesis).
3. `quartus_sta -t .../hps_sdram_p0_pin_assignments.tcl` agrega al proyecto las asignaciones de los
   pines de la DDR3 del HPS. Sin este paso el fitter falla con errores de I/O en `memory_*`.
4. Compilación completa -> `output_de1/reproductor.sof`.

Logs: `output_de1/map.log`, `output_de1/pin_assign.log`, `output_de1/build.log`.

Si el paso 3 falla desde la terminal, abra `output_de1/reproductor.qpf` en Quartus, corra *Analysis &
Synthesis*, luego **Tools > Tcl Scripts** -> `hps_sdram_p0_pin_assignments.tcl` -> Run, y compile.

## Software del ARM

```bash
make prog        # primero: programar la FPGA (la consola y los periféricos están en ella)
make sw          # compila sw/build/reproductor.elf
make gdbserver   # terminal 1 (se queda corriendo)
make consola     # terminal 2
make load        # terminal 3: carga y ejecuta (o make debug para abrir gdb en main)
```

`make run` hace `make prog` y `make load` seguidos. `make consola` solo funciona con la FPGA
programada: la JTAG UART es un periférico de la FPGA.

Estructura, módulos y estado: [`sw/README.md`](sw/README.md).

## Probar el puente HPS->FPGA (LEDs)

Con la FPGA programada, el gdb-server corriendo (`../scripts/hps/gdb-server.sh`) y gdb conectado
(`gdb-multiarch -ex "set architecture armv7" -ex "target remote :3334"`):

```gdb
set *(unsigned int*)0xFFD05014 = *(unsigned int*)0xFFD05014 | 0x40   # watchdog del BootROM off
set *(unsigned int*)0xFFD0501C = 0        # saca los puentes HPS<->FPGA de reset
set *(unsigned int*)0xFF800000 = 0x18     # habilita los puentes LW y H2F (L3 remap)
set *(unsigned int*)0xFF200000 = 0x3FF    # enciende LEDR[9:0]
```

## Mapa de memoria (puente LW, base `0xFF20_0000`)

| Periférico | Dirección | IRQ (`f2h_irq0` -> GIC ID) |
|---|---|---|
| `leds` (PIO, 10 bits) | `0xFF20_0000` | — |
| `hex_ctrl` (propio) | `0xFF20_0020` | — |
| `switches` (PIO) | `0xFF20_0040` | — |
| `keys` (PIO + IRQ) | `0xFF20_0050` | 1 -> 73 |
| `jtag_uart_0` | `0xFF20_1000` | — |
| `av_config` | `0xFF20_3000` | — |
| `audio` | `0xFF20_3040` | 0 -> 72 |
| `adc` | `0xFF20_4000` | — |
| `dsp_filter` (propio) | `0xFF20_5000` | — |
| `vga_texto` (propio, 16 KB) | `0xFF20_8000` | — |

## VGA

`vga_texto` (propio, [`ip/vga_texto/`](ip/vga_texto/)) genera 640x480 a ~60 Hz con un reloj de
pixel de 25 MHz (`clk` de 50 MHz / 2) y muestra **80 x 30 caracteres** de 8x16 con 16 colores. El
software solo escribe celdas (carácter + colores); la fuente está en una ROM del FPGA
(`vga_fuente.sv`, generada con `gen_fuente.py`) e incluye las letras del español y símbolos de
reproductor. Registros en el encabezado de `vga_texto.sv`; prueba en
[`tests/hw/tb_vga_texto.sv`](../tests/hw/README.md). Usa unos 10 bloques M10K (de 397).

## Audio

El codec WM8731 trabaja fijo a **44.1 kHz**: el Audio Clock genera `AUD_XCK` = 11.2896 MHz y el
codec divide su reloj maestro entre 256. En `av_config` el *Sampling Rate* dice 48 kHz porque el IP
no ofrece 44.1 kHz; con ese reloj el resultado es 44.1 kHz. Verificado con
[`tests/inc2-audio/`](../tests/inc2-audio/README.md).

## Limpiar

```bash
make clean     # borra output/, reproductor/ y reproductor.sopcinfo
```
