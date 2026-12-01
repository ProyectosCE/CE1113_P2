# Guía de inicio

Para quien quiere reproducir el sistema: de clonar el repo a ver el reproductor funcionando en la
placa, cargado desde la PC o arrancando solo desde la microSD. Toma unos 30–60 minutos (más la
primera compilación del hardware, unos 10).

Sistema: Linux (probado en Ubuntu 24.04). Placa: DE1-SoC (rev. F/G) o DE10-Standard.

---

## Paso 1 — Clonar y conocer el repo

```bash
git clone https://github.com/ProyectosCE/CE1113_P2.git
cd CE1113_P2
```

| Ruta | Qué es |
|---|---|
| `Reproductor/` | El proyecto: sistema de Platform Designer, pines, `Makefile`, hardware propio (`ip/`) y software del ARM (`sw/`) |
| `ClienteBT/` | Cliente en Python (PC) para el streaming por Bluetooth |
| `tests/` | Pruebas: simulación del hardware propio (`hw/`) y pruebas en la placa |
| `scripts/` | Scripts de Quartus, del HPS (gdb-server, imagen de la SD), del DSP y del Nios V (ejemplos) |
| `dsp/` | Modelo del filtro DSP en Python (ver [`docs/dsp/README.md`](dsp/README.md)) |
| `docs/` | Arquitectura y estado, convenciones de Git, esta guía |
| `ejemplo-blink/`, `ejemplo-niosv/` | Ejemplos de referencia (no son parte del reproductor) |

Leer después de esta guía: [`docs/README.md`](README.md) (arquitectura, módulos y estado final).

## Paso 2 — Instalar las herramientas

1. **Quartus Prime Lite 25.1std** con Questa y RiscFree, en `~/altera_lite/25.1std`.
   Si está en otra ruta, agregar a `~/.bashrc`: `export ALTERA_ROOT=/ruta/a/25.1std`.
2. **Licencia de Questa** en `~/.altera.quartus/questa_lic.dat`.
3. **Compilador y depurador para el ARM:**
   ```bash
   sudo apt install gcc-arm-none-eabi binutils-arm-none-eabi gdb-multiarch
   ```
4. **Permisos del USB-Blaster** (sin esto, `jtagconfig` solo funciona con `sudo`):
   ```bash
   sudo tee /etc/udev/rules.d/51-usbblaster.rules > /dev/null <<'EOF'
   SUBSYSTEM=="usb", ATTRS{idVendor}=="09fb", ATTRS{idProduct}=="6001", MODE="0666"
   SUBSYSTEM=="usb", ATTRS{idVendor}=="09fb", ATTRS{idProduct}=="6002", MODE="0666"
   SUBSYSTEM=="usb", ATTRS{idVendor}=="09fb", ATTRS{idProduct}=="6003", MODE="0666"
   SUBSYSTEM=="usb", ATTRS{idVendor}=="09fb", ATTRS{idProduct}=="6010", MODE="0666"
   SUBSYSTEM=="usb", ATTRS{idVendor}=="09fb", ATTRS{idProduct}=="6810", MODE="0666"
   EOF
   sudo udevadm control --reload-rules && sudo udevadm trigger
   ```
5. **Permisos de ejecución** de los scripts (Git a veces los pierde):
   ```bash
   chmod +x scripts/*/*.sh tests/hw/sim.sh
   ```

> No usar `sudo` con `make` ni con los scripts del repo: como root no encuentran Quartus y dejan
> procesos que después bloquean el cable.

## Paso 3 — Conectar la placa

1. **Poner la microSD con las canciones antes de encender** (el BootROM configura el controlador
   de la SD al arrancar; si se mete después, el reproductor no la lee y usa tonos de prueba).
2. Cable USB al conector **USB-Blaster II** (tipo B, junto a la alimentación), no al USB pequeño
   (*UART to USB*). Es igual en la DE1-SoC y en la DE10-Standard.
3. Encender la placa y verificar:
   ```bash
   source scripts/general/env.sh
   jtagconfig
   ```
   Debe mostrar `4BA00477 SOCVHPS` (el ARM) y la FPGA: `02D120DD 5CSE(BA5|MA5)` en la DE1-SoC o
   `02D020DD 5CSEBA6(.|ES)/5CSEMA6/..` en la DE10-Standard.
   Si dice `No JTAG hardware available`: revisar el paso 2.4, desconectar y conectar el cable.

## Paso 4 — Compilar y programar el hardware

```bash
cd Reproductor
make hw      # ~10 min la primera vez: Platform Designer + síntesis + fitter
make prog    # programa la FPGA (hay que repetirlo cada vez que se apaga la placa)
```

`make hw` compila para la DE1-SoC; para la DE10-Standard use `make hw BOARD=de10` (o
`./seleccionar_placa.sh de10` una vez). Debe terminar con `Bitstream: .../output_de1/reproductor.sof`
(`output_de10/` en la DE10). El log completo queda en `Reproductor/output_de1/build.log`.

## Paso 5 — (Opcional) Simular el hardware propio

Desde la raíz del repo:

```bash
tests/hw/sim.sh todos
```

Debe imprimir `RESULTADO hex_ctrl: OK` y `RESULTADO dsp_filter: OK`.

## Paso 6 — Compilar y correr el software

Tres terminales, todas en `Reproductor/`:

```bash
make gdbserver          # terminal 1: se queda corriendo (Q para salir)
make consola            # terminal 2: consola del programa
make sw && make load    # terminal 3: compila y carga el programa en el ARM
```

En la consola debe aparecer `=== Reproductor DE1-SoC ===` (o `DE10-Standard`), `hex_ctrl: ok`,
`dsp_filter: ok`, el estado de la SD y de FAT, y la lista de `.wav` con `Fuente: MUSIC`. Sin SD o
sin `.wav` dice `Fuente: TONOS` y reproduce 10 tonos de prueba.

Para que el reproductor arranque solo, sin la PC, ver
[`Reproductor/ARRANQUE_SD.md`](../Reproductor/ARRANQUE_SD.md) (`make sd BOARD=<placa>`).

## Paso 7 — Probar que todo responde

Conectar audífonos a **Line Out** (jack verde), con volumen bajo.

| Acción | Resultado esperado |
|---|---|
| KEY0 | Suena la canción (o un tono); el tiempo corre en HEX3–0; LEDR8 encendido. Otra vez: pausa |
| KEY1 | Se detiene y el tiempo vuelve a 00:00 |
| KEY2 / KEY3 | Canción anterior / siguiente: cambia el número en HEX5–4 |
| SW[1:0] | Cambia el filtro (se ve en LEDR[1:0], en el VGA y en la consola) |
| SW2 y SW3–SW7 | Ecualizador de 5 bandas |
| Monitor en el conector VGA | Título, artista, álbum, tiempo, filtro y lista de canciones |
| Potenciómetro en el conector del ADC (opcional, ver `tests/io-adc/`) | Cambia el volumen |

Si todo esto pasa, el entorno está listo.

## Paso 8 — Reproducir el sistema completo

Con el entorno funcionando, estos pasos dejan el reproductor como se entregó: arrancando solo desde
la microSD, sin la PC.

1. **Preparar las canciones.** `.wav` de 16 bits a 8, 16 o 44,1 kHz, con los metadatos en el chunk
   `LIST/INFO`. Desde un MP3, por ejemplo:
   ```bash
   ffmpeg -i original.mp3 -ar 44100 -ac 2 -c:a pcm_s16le \
       -metadata title="..." -metadata artist="..." -metadata album="..." cancion01.wav
   ```
   Se necesitan al menos 10 (el reproductor lista hasta 32).
2. **Grabar la microSD** desde `Reproductor/`:
   ```bash
   make sd BOARD=de1-soc        # o BOARD=de10-standard
   ```
   Compila el firmware y el RBF, arma U-Boot y graba la imagen con las particiones `LOADER`,
   `SYSTEM` y `MUSIC`. Después se copian los `.wav` a la raíz de `MUSIC`. Detalle y opciones en
   [`Reproductor/ARRANQUE_SD.md`](../Reproductor/ARRANQUE_SD.md).
3. **Arrancar sin la PC.** Poner los MSEL de la placa como indica `ARRANQUE_SD.md`, meter la
   microSD y encender: en unos 4 s el reproductor está listo y la VGA muestra la canción actual y la lista.
4. **Verificar el funcionamiento** con la tabla del paso 7. La lista de cumplimiento de cada
   requisito está en [`docs/diseno/software.md`](diseno/software.md#7-lista-de-cumplimiento).
5. **Regenerar los resultados del diseño** (opcional):

   | Resultado | Comando | Documento |
   |---|---|---|
   | Simulación del hardware propio | `tests/hw/sim.sh todos` | [`tests/hw/README.md`](../tests/hw/README.md) |
   | Pruebas del modelo DSP | `source scripts/dsp/setup-env.sh && cd dsp && pytest` | [`docs/dsp/README.md`](dsp/README.md) |
   | Recursos y timing | `make hw && make report` (en `Reproductor/`) | [`diseno/recursos-potencia.md`](diseno/recursos-potencia.md) |
   | Potencia | `source scripts/general/env.sh && cd Reproductor/output_de1 && quartus_pow reproductor` | [`diseno/recursos-potencia.md`](diseno/recursos-potencia.md) |

Para modificar el sistema: reglas y flujo de Git en [`CONTRIBUTING.md`](../CONTRIBUTING.md); el
software empieza en [`Reproductor/sw/README.md`](../Reproductor/sw/README.md).

---

## Si algo falla

| Síntoma | Solución |
|---|---|
| `jtagconfig`: *No JTAG hardware available* | Paso 2.4 (udev). Con `lsusb \| grep 09fb` se ve si el cable está detectado |
| *Permission denied* al correr un script | `chmod +x <script>` |
| *ERROR: no encuentro Quartus en '/root/...'* | Se usó `sudo`: correr sin `sudo` |
| `make consola`: *no JTAG UARTs available* | La FPGA no está programada: `make prog` |
| gdb-server: *Unexpected error during IR scan* | Se programó la FPGA con el gdb-server abierto: cerrar todo, apagar y encender la placa, repetir pasos 4 (solo `make prog`) y 6 |
| gdb se queda en `Remote debugging using :3334` | `Q` en el gdb-server y volver a arrancarlo |
| La placa se reinicia sola a los pocos segundos | Cargar siempre con `make load` o `make debug` (apagan el watchdog del BootROM) |
| No suena nada | Audífonos en Line Out (verde); KEY0 para reproducir; revisar el volumen (potenciómetro) |

Más detalles por tema: [`scripts/README.md`](../scripts/README.md) (scripts y USB-Blaster),
[`Reproductor/README.md`](../Reproductor/README.md) (compilación del hardware),
[`Reproductor/sw/README.md`](../Reproductor/sw/README.md) (software).
