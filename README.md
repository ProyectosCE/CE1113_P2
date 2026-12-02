# Instituto Tecnológico de Costa Rica

## Co-diseño Hardware/Software de SoC con Hardware Personalizado para Reproductor de Audio Avanzado

## Sistemas Empotrados (CE1113)

---

### Estudiantes

- José Bernardo Barquero Bonilla (2023150476)
- Jose Eduardo Campos Salazar (2023135620)
- Jimmy Feng Feng (2023060347)
- Alexander Montero Vargas (2023166058)

### Profesor

- Jeferson González Gómez <jgonzalez@itcr.ac.cr>

---

### Objetivo

Mediante el desarrollo de este proyecto el estudiante aplicará los conceptos de diseño a nivel de sistema (System Level Design) y co-diseño hardware/software mediante el modelado, análisis de trade-offs y implementación de un sistema en chip (SoC) para un reproductor de audio portable avanzado.

Al finalizar este proyecto, el estudiante habrá puesto en práctica metodologías modernas de diseño de sistemas embebidos, incluyendo la toma de decisiones arquitecturales sobre la partición hardware/software, así como aplicado técnicas de programación de bajo nivel Bare Metal y diseño de hardware personalizado.

---

### Descripción del sistema

Reproductor de audio WAV sobre la tarjeta **DE1-SoC** (Cyclone V SoC):

- **HPS (ARM Cortex-A9) en bare metal:** lectura de canciones desde la microSD, metadatos,
  lógica de reproducción, selección de filtros e interfaz de usuario.
- **FPGA (Platform Designer):** salida de audio por el codec WM8731, botones con interrupción,
  switches, ADC para el volumen, y hardware propio: controlador de displays de 7 segmentos
  (`hex_ctrl`), filtro de audio (`dsp_filter`, los tres filtros y un ecualizador de 5 bandas),
  pantalla VGA de texto (`vga_texto`) y UART para el módulo Bluetooth HC-06 (`bt_uart`).

Compila para la DE1-SoC y también para la DE10-Standard (mismo diseño, pines por placa).

Arquitectura, decisiones de diseño y estado de cada módulo: [`docs/README.md`](docs/README.md).

### Estado

El proyecto está terminado y se presentó. El reproductor funciona en las dos placas: canciones WAV
desde la microSD con metadatos, controles por botones con interrupción, tiempo en los 7
segmentos, información en VGA, filtros en hardware seleccionados por switches, volumen por
potenciómetro, arranque autónomo desde la SD (sin PC) y streaming por Bluetooth con SW9.

---

### Documentación de diseño

| Entregable | Documento |
|---|---|
| Documento de diseño de software (requisitos, API, lista de cumplimiento) | [`docs/diseno/software.md`](docs/diseno/software.md) |
| Metodología de diseño de sistema y partición hardware/software | [`docs/diseno/metodologia.md`](docs/diseno/metodologia.md) |
| Diseño de hardware personalizado | [`docs/diseno/hardware-propio.md`](docs/diseno/hardware-propio.md) |
| Análisis de recursos y consumo | [`docs/diseno/recursos-potencia.md`](docs/diseno/recursos-potencia.md) |
| Herramientas de ingeniería (scripts, modelos, ecuaciones) | [`docs/diseno/herramientas.md`](docs/diseno/herramientas.md) |

---

### Arquitectura

#### Hardware

```mermaid
flowchart LR
    subgraph HPS["HPS (Cortex-A9, bare metal)"]
        CPU["Firmware en OCRAM 64 KB"]
        GIC["GIC"]
        SDC["Controlador SD/MMC"]
    end
    subgraph FPGA["FPGA (reproductor.qsys)"]
        LW["Puente lightweight<br/>0xFF20_0000"]
        PIO["leds, switches,<br/>keys (IRQ)"]
        ADC["adc (LTC2308)"]
        AUD["audio + av_config<br/>+ audio_pll"]
        JU["jtag_uart"]
        HEX["hex_ctrl (propio)"]
        DSP["dsp_filter (propio)"]
        VGA["vga_texto (propio)"]
        BT["bt_uart (propio)"]
    end
    MSD[("microSD")] --- SDC
    CPU --> LW --> PIO & ADC & AUD & JU & HEX & DSP & VGA & BT
    AUD --> CODEC(["WM8731 → Line Out"])
    HEX --> D7(["HEX5..HEX0"])
    VGA --> MON(["Monitor VGA"])
    BT --- HC(["HC-06"])
    PIO -- "IRQ 73" --> GIC
    AUD -- "IRQ 72" --> GIC
    BT -- "IRQ 74" --> GIC
    GIC --> CPU
```

#### Software

```mermaid
flowchart LR
    SD[("microSD")] --> SDMMC["sdmmc"] --> FAT["fat<br/>partición MUSIC"] --> WAV["wav<br/>metadatos"]
    WAV --> RS["remuestreo<br/>→ 44,1 kHz"]
    BTD["bt_uart<br/>μ-law"] --> RS
    RS --> FIL["filtros → dsp_filter"] --> VOL["volumen<br/>(ADC)"] --> AUDQ["cola de audio<br/>→ codec (IRQ)"]
    KEYS["keys (IRQ)"] --> PLAYER["player<br/>estados, tiempo"]
    PLAYER --> WAV
    PLAYER --> UI["ui + pantalla<br/>HEX, LEDs, VGA"]
```

El ARM corre sin sistema operativo: un lazo principal lee las entradas, llena la cola de audio
pasando cada muestra por el filtro en hardware y actualiza las salidas; las interrupciones solo
mueven datos (audio, botones, Bluetooth). Detalle en
[`docs/diseno/software.md`](docs/diseno/software.md) y [`docs/README.md`](docs/README.md).

#### Partición hardware/software

| Hardware (FPGA) | Software (ARM) |
|---|---|
| Filtros y ecualizador de 5 bandas (`dsp_filter`) | SD, FAT32, WAV, metadatos y remuestreo |
| Conversión a 7 segmentos (`hex_ctrl`) | Máquina de estados del reproductor y tiempo |
| Señal de video de texto (`vga_texto`) | Contenido de la pantalla y de los displays |
| UART con FIFO de 8 KiB (`bt_uart`) | Protocolo Bluetooth y decodificación μ-law |
| Audio al codec (IP del University Program) | Volumen y selección de filtros |

Justificación de cada decisión: [`docs/diseno/metodologia.md`](docs/diseno/metodologia.md).

---

### Mapa de memoria

Periféricos de la FPGA en el puente lightweight (`0xFF20_0000` + offset):

| Periférico | Dirección | IRQ (GIC ID) |
|---|---|---|
| `leds` | `0xFF20_0000` | — |
| `hex_ctrl` (propio) | `0xFF20_0020` | — |
| `switches` | `0xFF20_0040` | — |
| `keys` | `0xFF20_0050` | 73 |
| `jtag_uart_0` | `0xFF20_1000` | — |
| `av_config` | `0xFF20_3000` | — |
| `audio` | `0xFF20_3040` | 72 |
| `adc` | `0xFF20_4000` | — |
| `dsp_filter` (propio) | `0xFF20_5000` | — |
| `bt_uart` (propio) | `0xFF20_6000` | 74 |
| `vga_texto` (propio) | `0xFF20_8000` | — |

Memoria del ARM: el firmware completo (código, datos y pilas) en la OCRAM de 64 KB en
`0xFFFF_0000`; la DDR3 solo la usa U-Boot al arrancar.

---

### Módulo de hardware personalizado: `dsp_filter`

Cascada de 8 biquads (IIR de segundo orden) con una sola MAC secuencial: 50 ciclos por muestra a
50 MHz (1 µs). Las etapas 0-2 son el filtro de SW[1:0] y las 3-7, el ecualizador de 5 bandas.

| Offset | Registro | Acceso | Contenido |
|---|---|---|---|
| `0x00` | CTRL | RW | bit 0 EN (filtrar/bypass), bit 1 LIMPIAR, bit 2 CANAL |
| `0x04` | STATUS | R | bit 0 LISTO, bit 1 OCUPADO, bit 2 SATURO |
| `0x08` | DATA_IN | RW | Muestra de 16 bits; escribirla inicia el procesamiento |
| `0x0C` | DATA_OUT | R | Resultado de 16 bits |
| `0x10` | COEF_IDX | RW | Índice del coeficiente (0-39) |
| `0x14` | COEF_DATA | RW | Coeficiente Q3.15 de 18 bits |
| `0x18` | INFO | R | `0xD5F10328`: ID, versión `0x03`, 40 coeficientes |

![Diagrama de tiempo: una muestra con el filtro activo](docs/dsp/img/tiempo-procesamiento.svg)

Diagrama de bloques, FSM, diagramas de tiempo, justificación y los otros módulos propios
(`hex_ctrl`, `vga_texto`, `bt_uart`): [`docs/diseno/hardware-propio.md`](docs/diseno/hardware-propio.md).

---

### Instalación y configuración del entorno

En Linux (probado en Ubuntu 24.04):

1. **Quartus Prime Lite 25.1std** con Questa en `~/altera_lite/25.1std` (otra ruta:
   `export ALTERA_ROOT=/ruta/a/25.1std`). Los IP del University Program (audio, ADC) vienen
   incluidos.
2. **Toolchain del ARM:**
   `sudo apt install gcc-arm-none-eabi binutils-arm-none-eabi gdb-multiarch`.
3. **Reglas udev del USB-Blaster**, para usar `jtagconfig` sin `sudo`
   ([`scripts/README.md`](scripts/README.md#reglas-udev-del-usb-blaster-una-vez-por-pc)).
4. **Entorno** en cada terminal: `source scripts/general/env.sh`.
5. Opcional: modelo DSP en Python (`source scripts/dsp/setup-env.sh`), Docker para cocotb, y
   para el arranque desde la SD, U-Boot v2025.01 en `~/src/u-boot` y los paquetes de
   [`ARRANQUE_SD.md`](Reproductor/ARRANQUE_SD.md#dependencias-recomendadas-durante-la-implementación).

Paso a paso, con la verificación de la placa: [`docs/GUIA_INICIO.md`](docs/GUIA_INICIO.md).

---

### Compilación con Platform Designer

El sistema está en `Reproductor/reproductor.qsys`. El Makefile genera el sistema, crea el
proyecto de Quartus y compila sin abrir la interfaz gráfica:

```bash
cd Reproductor
make qsys      # (opcional) abrir y editar el sistema en Platform Designer
make hw        # qsys-generate → proyecto → pines de la DDR3 del HPS → .sof (~10 min)
make prog      # programar la FPGA por JTAG
make sw        # firmware del ARM: reproductor.elf y reproductor.bin
```

`BOARD=de10` (o `./seleccionar_placa.sh de10`) compila para la DE10-Standard. Qué hace cada paso
y cómo resolver errores: [`Reproductor/README.md`](Reproductor/README.md#compilar-el-hardware).

**Correr por JTAG** (desarrollo), en tres terminales desde `Reproductor/`:

```bash
make gdbserver          # terminal 1
make consola            # terminal 2
make load               # terminal 3: programa la FPGA, carga el firmware y lo ejecuta
```

**Arranque autónomo** (sin PC): `make sd BOARD=de1-soc` genera la imagen (SPL, U-Boot, RBF y
firmware) y la graba en la microSD, pidiendo confirmar el dispositivo. Las canciones van en la
partición `MUSIC` ([`ARRANQUE_SD.md`](Reproductor/ARRANQUE_SD.md)).

---

### Uso

Canciones: WAV PCM de 16 bits (mono o estéreo, 8, 16 o 44,1 kHz) en la raíz de la partición
`MUSIC`, con metadatos en el chunk `LIST/INFO`. Para convertir con metadatos:

```bash
ffmpeg -i original.mp3 -ar 44100 -ac 2 -c:a pcm_s16le \
  -metadata title="..." -metadata artist="..." -metadata album="..." cancion01.wav
```

Encender la placa con la microSD puesta. Audio por **Line Out** (jack verde).

| Control | Función |
|---|---|
| KEY0 | Play / pausa |
| KEY1 | Stop (vuelve al inicio de la canción) |
| KEY2 / KEY3 | Canción anterior / siguiente |
| SW[1:0] | Filtro: `00` bypass, `01` pasa-altos 800 Hz, `10` pasa-banda 300-3000 Hz, `11` ecualizador de 3 bandas |
| SW2 + SW3-SW7 | Ecualizador de 5 bandas: SW2 lo enciende; SW3-SW7 atenúan 12 dB en 100 Hz, 400 Hz, 1,5 kHz, 4 kHz y 10 kHz |
| SW9 | Fuente Bluetooth (audio desde la PC con el [cliente Bluetooth](ClienteBT/README.md)) |
| Potenciómetro en el ADC (canal 0) | Volumen |

| Indicador | Muestra |
|---|---|
| HEX3-HEX0 | Tiempo transcurrido MM:SS |
| HEX5-HEX4 | Número de canción |
| LEDR[1:0], LEDR2, LEDR[7:3] | Filtro activo, ecualizador de 5 bandas y sus bandas |
| LEDR8 / LEDR9 | Reproduciendo / fuente Bluetooth |
| Monitor VGA | Título, artista, álbum, formato, canción N de M, estado, tiempo con barra, volumen, filtro y lista de canciones |

---

### Evidencias de los filtros

Los tres filtros y el ecualizador de 5 bandas se diseñaron en Python y se implementaron en
`dsp_filter`. Respuesta en frecuencia (44,1 kHz):

| Pasa-altos 800 Hz | Pasa-banda 300-3000 Hz | Ecualizador de 3 bandas |
|---|---|---|
| ![Pasa-altos](docs/dsp/img/respuesta_highpass.png) | ![Pasa-banda](docs/dsp/img/respuesta_bandpass.png) | ![Ecualizador](docs/dsp/img/respuesta_equalizer.png) |

![Ecualizador de 5 bandas](docs/dsp/img/ecualizador_5_bandas_44100.png)

![Espectrograma de los tonos de prueba filtrados](docs/dsp/img/espectrograma_tonos_prueba.png)

| Verificación | Resultado |
|---|---|
| RTL contra el modelo bit-exacto (cocotb, 39 pruebas, 104 000 muestras) | Todas iguales al modelo |
| Testbench en Questa (16 casos) | 16/16 |
| En la placa, desde el ARM (`tests/hex-dsp/`): 3 filtros, bypass y dos canales | Salida idéntica al modelo; bypass igual a la entrada |
| Tiempo de cambio de filtro | 95,8 ms medidos con la cola de audio anterior; ~49 ms con la actual (requisito < 100 ms) |

Detalle: [`docs/dsp/README.md`](docs/dsp/README.md).

---

### Resultados

| Requisito | Resultado |
|---|---|
| ≥ 10 canciones WAV de 8, 16 y 44,1 kHz con metadatos | Cumple (hasta 32 canciones; remuestreo a 44,1 kHz) |
| Controles por interrupción y reproducción continua | Cumple |
| MM:SS en 7 segmentos por hardware | Cumple (`hex_ctrl`) |
| Metadatos, canción N/M y filtro en pantalla externa | Cumple (VGA, `vga_texto`) |
| ≥ 3 filtros por switches, uno en HDL propio | Los tres en HDL propio (`dsp_filter`) |
| Cambio de filtro < 100 ms; bypass sin distorsión | Cumple |
| Operativo en < 10 s sin PC | Cumple: arranque autónomo desde la SD sin PC en unos 4 s en promedio |
| Créditos extra | Ecualizador de 5 bandas en hardware; audio por Bluetooth |
| Recursos (DE1-SoC) | 4 208 ALMs (13 %), 21 M10K (5 %), 1 bloque DSP; Fmax de 70,65 MHz a 50 MHz. Detalle en [`docs/diseno/recursos-potencia.md`](docs/diseno/recursos-potencia.md) |

Lista de cumplimiento completa: [`docs/diseno/software.md`](docs/diseno/software.md#7-lista-de-cumplimiento).

#### Capturas y videos

**Montaje en la DE1-SoC:**

<p align="center">
  <img src="docs/imgs/fpga_setup.jpg" alt="DE1-SoC con el potenciómetro de volumen, el módulo Bluetooth HC-06, la salida VGA y los parlantes" height="420">
</p>

Se ven el potenciómetro de volumen en la protoboard (canal 0 del ADC), el módulo Bluetooth HC-06
en JP1, el cable VGA, los parlantes en Line Out y el tiempo en los displays de 7 segmentos.

**Pantalla VGA**, versión base (izquierda) y versión final con los créditos extra (derecha):

<p align="center">
  <img src="docs/imgs/UI.jpg" alt="Interfaz VGA de la versión base del reproductor" height="300">
  &nbsp;
  <img src="docs/imgs/UI_2.jpg" alt="Interfaz VGA final en modo Bluetooth, con el ecualizador de 5 bandas" height="300">
</p>

La versión base ya mostraba la canción N de M, el formato, el estado, el tiempo con su barra, el
volumen y la lista de canciones de la SD, con los filtros todavía en desarrollo. La versión final
agrega los metadatos, los tres filtros de `dsp_filter` (SW1–SW0), el estado del ecualizador de 5
bandas (SW2–SW7, con la frecuencia de cada banda), el modo Bluetooth (SW9) y una barra con la
ayuda de los controles. En la captura, el reproductor está en modo Bluetooth esperando el stream
de la PC.

**Videos de demostración** (clic en la imagen para abrir el video):

| Funcionamiento general | Extra: ecualizador de 5 bandas | Extra: audio por Bluetooth |
|:---:|:---:|:---:|
| [<img src="docs/imgs/miniaturas/funcionamiento_general_demo.jpg" alt="Video del funcionamiento general" width="230">](docs/vids/funcionamiento_general_demo.mp4) | [<img src="docs/imgs/miniaturas/extra_eq_demo.jpg" alt="Video del ecualizador de 5 bandas" width="230">](docs/vids/extra_eq_demo.mp4) | [<img src="docs/imgs/miniaturas/extra_bluetooth_demo.jpg" alt="Video del streaming por Bluetooth" width="230">](docs/vids/extra_bluetooth_demo.mp4) |
| Reproducción en la placa: controles con KEY0–KEY3, tiempo en los displays e información en la VGA (53 s) | Bandas de 100 Hz a 10 kHz ajustadas con SW2–SW7, con el estado en la VGA; grabado en la DE10-Standard (2 min 20 s) | Envío de un WAV desde el cliente en Python (`ClienteBT/`) al reproductor por el HC-06 (21 s) |

---

### Más documentación

| Para... | Ver |
|---|---|
| Empezar: instalar, compilar y correr el reproductor | [`docs/GUIA_INICIO.md`](docs/GUIA_INICIO.md) |
| Arquitectura, módulos y estado | [`docs/README.md`](docs/README.md) |
| Reglas de colaboración y flujo de Git | [`CONTRIBUTING.md`](CONTRIBUTING.md) |
| Compilar el hardware, mapa de memoria | [`Reproductor/README.md`](Reproductor/README.md) |
| Arranque autónomo desde la microSD | [`Reproductor/ARRANQUE_SD.md`](Reproductor/ARRANQUE_SD.md) |
| Software del ARM | [`Reproductor/sw/README.md`](Reproductor/sw/README.md) |
| Filtro DSP: diseño, modelo en Python y vectores de prueba | [`docs/dsp/README.md`](docs/dsp/README.md) |
| UART Bluetooth (`bt_uart`) y protocolo | [`Reproductor/docs/bt_uart/especificacion.md`](Reproductor/docs/bt_uart/especificacion.md) |
| Scripts de línea de comandos (Quartus, USB-Blaster, SD) | [`scripts/README.md`](scripts/README.md) |

### Estructura del repositorio

```
CE1113_P2/
├── Reproductor/        el proyecto: sistema de Platform Designer, pines por placa, hardware
│                       propio (ip/), software del ARM (sw/) y Makefile
├── ClienteBT/          cliente en Python (PC) que transmite audio al reproductor por Bluetooth
├── tests/              simulación del hardware propio (hw/) y pruebas en la placa
├── dsp/                modelo del filtro DSP en Python: código, pruebas y vectores de prueba
├── scripts/            scripts de Quartus, HPS (gdb-server, imagen SD), DSP y Nios V
├── docs/               documentos de diseño (diseno/), arquitectura y estado, guía de inicio,
│                       convenciones de Git (development/) y documentación del DSP (dsp/)
├── ejemplo-blink/      ejemplos de referencia (no son parte del reproductor)
└── ejemplo-niosv/
```

---

### Licencia

MIT (ver [`LICENSE`](LICENSE)).
