# Arquitectura y estado del reproductor

Reproductor de audio WAV para la DE1-SoC y la DE10-Standard (CE-1113 Sistemas Empotrados,
Proyecto II): arquitectura, decisiones de diseño, estado de cada módulo y estado final.

Estado al 2026-12-01. El reproductor completo (SD, WAV con metadatos, controles, filtros, volumen,
displays y VGA) se probó en las dos placas, y el arranque autónomo desde la SD en la DE1-SoC.

- Para empezar a trabajar: [`GUIA_INICIO.md`](GUIA_INICIO.md)
- Reglas de colaboración: [`../CONTRIBUTING.md`](../CONTRIBUTING.md)
- Diseño, modelo, verificación e integración del filtro DSP: [`dsp/README.md`](dsp/README.md)
- Arranque autónomo desde la SD: [`../Reproductor/ARRANQUE_SD.md`](../Reproductor/ARRANQUE_SD.md)
- UART Bluetooth: [`../Reproductor/docs/bt_uart/especificacion.md`](../Reproductor/docs/bt_uart/especificacion.md)

---

## 1. Resumen

| Parte | Estado |
|---|---|
| HPS (ARM Cortex-A9) en bare metal, cargado por JTAG | Funciona |
| Arranque autónomo desde la microSD (SPL + U-Boot → RBF → firmware) | Funciona en la DE1-SoC (arranques en frío sin PC); unos 4 s en promedio hasta estar listo |
| Puente lightweight HPS→FPGA | Funciona |
| LEDs, switches, botones con interrupción | Funciona |
| Audio (codec WM8731 a 44.1 kHz) | Funciona |
| ADC (potenciómetro de volumen) | Funciona |
| Controlador de 7 segmentos (hardware propio) | Funciona |
| Filtro DSP (hardware propio) | Funciona: los tres filtros en el reproductor, probados en la placa con la versión `0x02` (cambio de filtro: 95,8 ms medidos con la cola de audio anterior, ~49 ms calculados con la actual). Ahora es una cascada de 8 biquads (versión `0x03`) con el ecualizador de 5 bandas (SW2-SW7), verificada contra el modelo bit-exacto en simulación y sintetizada a 50 MHz en las dos placas con más de 5,6 ns de margen |
| Pantalla externa para metadatos (VGA) | Funciona: `vga_texto` (hardware propio), texto de 80×30 |
| UART Bluetooth (hardware propio, extra) | `bt_uart`: streaming μ-law de 8 kHz desde la PC (`ClienteBT/`) con SW9 |
| Software del reproductor (`Reproductor/sw/`) | Funciona: SD, WAV con metadatos, controles, filtros, volumen, displays, VGA y Bluetooth |
| Funcionalidad del enunciado | Completa (ver sección 6) |

Uso del FPGA en la versión final (fitter de la DE1-SoC, 2026-12-01): **4 208 ALMs (13 %)**,
5 737 registros de lógica y 226 de E/S, 111 104 bits de memoria en 21 bloques M10K, 1 bloque DSP,
188 pines; Fmax de `clk_clk` de 70,65 MHz. `dsp_filter` (8 etapas) ocupa 1 279 ALMs y el único
bloque DSP. Potencia estimada: 646,6 mW. Detalle por módulo, timing y potencia en
[`diseno/recursos-potencia.md`](diseno/recursos-potencia.md); síntesis aislada de `dsp_filter` en
las dos placas en [`dsp/sintesis-modulo.md`](dsp/sintesis-modulo.md).

---

## 2. Arquitectura

```mermaid
flowchart LR
    subgraph HPS["HPS (Cortex-A9, bare metal)"]
        CPU["Core 0<br/>programa en OCRAM 64 KB"]
        GIC["GIC"]
        SD["Controlador SD/MMC"]
        DDR["DDR3 1 GB<br/>(solo U-Boot)"]
    end
    subgraph FPGA["FPGA (reproductor.qsys)"]
        LW["Puente LW<br/>0xFF20_0000"]
        LEDS["leds"]
        SW["switches"]
        KEYS["keys"]
        ADC["adc (LTC2308)"]
        AVC["av_config (I2C)"]
        AUD["audio"]
        PLL["audio_pll_0<br/>11.2896 MHz"]
        JU["jtag_uart_0"]
        HEX["hex_ctrl_0 (propio)"]
        DSP["dsp_filter_0 (propio)"]
        VGA["vga_texto_0 (propio)"]
        BT["bt_uart_0 (propio)"]
    end
    MSD[("microSD")] --- SD
    CPU --> LW
    LW --> LEDS & SW & KEYS & ADC & AVC & AUD & JU & HEX & DSP & VGA & BT
    HEX --> DISP(["HEX5..HEX0"])
    VGA --> MON(["Monitor VGA"])
    BT --- HC06(["HC-06"])
    KEYS -- "IRQ 1 (ID 73)" --> GIC
    AUD -- "IRQ 0 (ID 72)" --> GIC
    BT -- "IRQ 2 (ID 74)" --> GIC
    GIC --> CPU
    AVC --> CODEC["WM8731"]
    AUD --> CODEC
    PLL -- AUD_XCK --> CODEC
    CODEC --> OUT(["Line Out"])
```

**Decisiones de diseño tomadas:**

| Decisión | Motivo |
|---|---|
| El HPS es el único procesador; no se usa Nios V | La microSD solo está cableada al HPS, así que el ARM es obligatorio. Un segundo procesador no tendría una función justificada |
| El programa corre en la **OCRAM** (64 KB), cargado por JTAG o por U-Boot desde la SD | Sin preloader, el depurador y el CPU acceden a toda la OCRAM: no hace falta inicializar la DDR3 para desarrollar. En el arranque autónomo, U-Boot copia el mismo binario a la OCRAM |
| Bare metal, sin Linux | El enunciado pide un "sistema operativo mínimo sin visualización ni interacción directa"; el programa bare metal lo cumple y arranca en pocos segundos |
| Codec fijo a **44.1 kHz** | El WM8731 no tiene modo de 16 kHz. Con una sola frecuencia, los WAV de 44.1 kHz suenan sin remuestrear, los filtros usan un solo juego de coeficientes y no se reconfigura el codec entre canciones. Los WAV de 8 y 16 kHz se remuestrean en software |
| ADC **LTC2308** en vez de AD7928 | La placa del grupo es rev. F/G, que trae el LTC2308. El IP y el mapa de registros son los mismos |
| 4 botones para 5 controles | KEY0 = play/pausa (alterna), KEY1 = stop, KEY2 = anterior, KEY3 = siguiente |

---

## 3. Hardware: estado de cada módulo

Todos los periféricos de la FPGA están en el puente lightweight. La dirección para el ARM es
`0xFF20_0000` + offset.

| Módulo | Offset | IRQ (`f2h_irq0` → GIC ID) | Estado | Verificado con |
|---|---|---|---|---|
| `hps_0` | — | — | Funciona | `tests/hps-ocram/` |
| `clk_0` | — | — | Funciona | — |
| `leds` | `0x0000` | — | Funciona | `tests/io-adc/` |
| `hex_ctrl_0` (propio) | `0x0020` | — | Funciona | `tests/hw/`, `tests/hex-dsp/` |
| `switches` | `0x0040` | — | Funciona | `tests/io-adc/` |
| `keys` | `0x0050` | 1 → 73 | Funciona | `tests/io-adc/` |
| `jtag_uart_0` | `0x1000` | — | Funciona | todas las pruebas |
| `av_config` | `0x3000` | — | Funciona | `tests/audio-tono/` |
| `audio` | `0x3040` | 0 → 72 | Funciona | `tests/audio-tono/` |
| `audio_pll_0` | — | — | Funciona | `tests/audio-tono/` |
| `adc` | `0x4000` | — | Funciona | `tests/io-adc/` |
| `dsp_filter_0` (propio) | `0x5000` | — | Cascada de 8 biquads (versión `0x03`) | `tests/hw/`, `tests/hex-dsp/` |
| `bt_uart_0` (propio) | `0x6000` | 2 → 74 | Funciona | `make test-bt-uart`, reproductor con `ClienteBT/` |
| `vga_texto_0` (propio) | `0x8000` | — | Funciona | reproductor (`pantalla.c`) |

### 3.1 `hps_0` — Hard Processor System

El ARM Cortex-A9 que ejecuta todo el software. Configuración relevante:

- **DDR3:** 1 GB a 400 MHz, 32 bits (parámetros de la GHRD de Terasic). El firmware no la usa;
  U-Boot la usa como área de carga del RBF y del binario en el arranque desde la SD. Debe estar bien
  configurada para que el fitter ubique los pines.
- **Pines del HPS:** SD/MMC (HPS I/O Set 0, 4 bits) para la microSD y UART0 (Set 0), consola de
  U-Boot a 115200 8N1. Son pines dedicados: no ocupan la FPGA.
- **Interfaces con la FPGA:** solo el puente **lightweight** (maestro hacia los periféricos) y las
  **interrupciones FPGA→HPS**. Los puentes completos y los puertos FPGA→SDRAM están deshabilitados
  porque ningún bloque de la FPGA necesita acceder a la memoria del HPS.
- **Reset:** `h2f_reset` alimenta el reset de toda la lógica de la FPGA, que sale de reset junto con
  el HPS.

Antes de usar los periféricos, el software debe sacar los puentes de reset (`0xFFD0501C` = 0) y
habilitarlos en el L3 (`0xFF800000` |= `0x18`). Sin SD, el BootROM deja activo un watchdog que hay
que retener en reset (`0xFFD05014` |= `0x40`).

### 3.2 `leds` — PIO de salida, 10 bits

LEDR[9:0]. LEDR[1:0] muestran el filtro activo, LEDR2 si el ecualizador de 5 bandas tiene alguna
banda activa, LEDR[7:3] las bandas activas, LEDR8 que está reproduciendo y LEDR9 que la fuente es
Bluetooth: requisito "estado de filtros: indicación visual".

### 3.3 `switches` — PIO de entrada, 10 bits

SW[9:0], leídos por sondeo en cada vuelta del lazo principal. SW[1:0] eligen el filtro; SW2
enciende el ecualizador de 5 bandas y SW3-SW7 eligen sus bandas (100 Hz, 400 Hz, 1,5 kHz, 4 kHz y
10 kHz); SW9 cambia la fuente a Bluetooth y SW8 (con SW9 abajo) activa el eco del UART. El tiempo
de cambio lo fija la cola de audio (las muestras ya filtradas que esperan al codec): 95,8 ms
medidos en la placa con la cola de 4096 muestras; con la cola actual de 2048, el peor caso es
(2047 + 128) / 44 100 ≈ 49 ms. Los dos están dentro del requisito de 100 ms
([`dsp/integracion-soc.md`](dsp/integracion-soc.md)).

### 3.4 `keys` — PIO de entrada con interrupción, 4 bits

KEY[3:0]. Captura flancos de bajada (los botones son activos en bajo y la placa ya les quita el
rebote), con limpieza bit a bit del registro de captura e interrupción por flanco. Registros:
datos `+0x0`, máscara de interrupción `+0x8`, captura de flancos `+0xC` (se limpia escribiendo 1
en cada bit).

### 3.5 `jtag_uart_0` — consola de depuración

Consola de texto por el mismo cable USB-Blaster (`make consola`). Se usa al cargar por JTAG, cuando
no hay preloader que configure la UART0 del HPS; sin nadie leyendo, el firmware descarta los
caracteres sin esperar, así que no afecta el arranque autónomo. Se mantiene como instrumento de
prueba y medición (latencia de cambio de filtro, diagnóstico de la SD y de los WAV); justificación
y alternativas en [`diseno/metodologia.md`](diseno/metodologia.md#413-consola-de-depuración-jtag_uart_0).

### 3.6 `audio_pll_0`, `av_config` y `audio` — cadena de audio

| Módulo | Función | Configuración |
|---|---|---|
| `audio_pll_0` (Audio Clock) | Genera el reloj maestro del codec (`AUD_XCK`) | 11.2896 MHz desde los 50 MHz |
| `av_config` (Audio and Video Config) | Configura el WM8731 por I2C al arrancar | 16 bits, Left Justified, Line In sin bypass, *Sampling Rate* 48 kHz (el IP no ofrece 44.1 kHz; con 11.2896 MHz el codec queda en 11.2896 MHz / 256 = 44.1 kHz) |
| `audio` (Audio Core) | FIFOs de 128 muestras por canal hacia el codec | Memory-mapped, solo salida, 16 bits |

Registros del Audio Core: control `+0x0` (bit 1 = interrupción de escritura, bit 3 = vaciar FIFOs
de salida), `fifospace` `+0x4` (bits 31:24 y 23:16 = espacio libre izquierdo/derecho), datos
izquierdo `+0x8` y derecho `+0xC`. La interrupción (ID 72) llena el FIFO desde la cola de audio del
software (`audio.c`).

En `av_config`, *DE Board* quedó en **DE10-Standard**. Funciona en las dos placas porque usan el
mismo codec (WM8731), y se probó en las dos (`tests/audio-tono/` y el reproductor completo).

### 3.7 `adc` — ADC Controller for DE-series Boards (LTC2308)

Lee el potenciómetro de volumen en el canal 0 (12 bits). Configurado para DE1-SoC rev. F+, 1 canal,
reloj de 12.5 MHz. Se habilita la conversión continua escribiendo 1 en `+0x4`; el canal 0 se lee
en `+0x0` (bits 11:0). Con el potenciómetro de 10 kΩ entre GND y 3.3 V se lee de 0 a ~3300.

### 3.8 `hex_ctrl` — controlador de 7 segmentos (hardware propio)

Componente Avalon-MM escrito por el grupo en SystemVerilog (`Reproductor/ip/hex_ctrl/`). El software escribe el
tiempo en binario y el hardware hace la conversión a decimal y a 7 segmentos: MM:SS en HEX3–HEX0 y
número de canción en HEX5–HEX4. Cumple el requisito de manejo de los displays en hardware.

| Offset | Registro | Acceso | Contenido |
|---|---|---|---|
| `0x0` | CTRL | RW | bit 0 = encender HEX3–0 (tiempo), bit 1 = encender HEX5–4 (canción) |
| `0x4` | TIEMPO | RW | bits 14:8 minutos (0–99), bits 5:0 segundos (0–59) |
| `0x8` | CANCION | RW | bits 6:0 número de canción (0–99) |
| `0xC` | STATUS | R | bit 0 = el último valor estaba fuera de rango (se muestra saturado); bits 31:16 = ID `0x4E58` |

Verificado en simulación (`tests/hw/`, 8 casos) y en la placa (`tests/hex-dsp/`).

### 3.9 `dsp_filter` — filtro DSP (hardware propio)

El filtro obligatorio en HDL propio, en SystemVerilog (`Reproductor/ip/dsp_filter/dsp_filter.sv`).
**Los tres filtros del reproductor y el ecualizador de 5 bandas se implementan en este módulo**
(ninguno en software): una cascada de 8 biquads (filtros IIR de segundo orden) con una MAC
secuencial de un solo multiplicador (50 ciclos por muestra, 2 en bypass). Las etapas 0 a 2 son el
filtro de SW[1:0] (pasa-altos, pasa-banda o ecualizador de 3 bandas) y las 3 a 7, las bandas del
ecualizador de 5 bandas.
El filtro activo depende de los coeficientes que carga el software; el estado se guarda por
separado para cada canal. El diseño de los filtros y el modelo de referencia en punto fijo, que el
RTL reproduce bit a bit, están en [`dsp/README.md`](dsp/README.md). La especificación del módulo
(ruta de datos, FSM y diagramas de tiempo) está en
[`dsp/especificacion-modulo.md`](dsp/especificacion-modulo.md).

| Offset | Registro | Acceso | Contenido |
|---|---|---|---|
| `0x00` | CTRL | RW | bit 0 EN (1 = filtrar, 0 = bypass), bit 1 LIMPIAR (borra el estado), bit 2 CANAL (0 = izq., 1 = der.) |
| `0x04` | STATUS | R | bit 0 LISTO, bit 1 OCUPADO, bit 2 SATURO (alguna etapa o la salida saturó; se borra con LIMPIAR o al escribir COEF_DATA) |
| `0x08` | DATA_IN | RW | muestra de 16 bits con signo; escribirla inicia el procesamiento (se descarta si OCUPADO = 1) |
| `0x0C` | DATA_OUT | R | resultado de 16 bits con signo |
| `0x10` | COEF_IDX | RW | índice del coeficiente (0–39: etapa·5 + b0, b1, b2, a1, a2) |
| `0x14` | COEF_DATA | RW | coeficiente Q3.15 de 18 bits en la posición COEF_IDX (se lee extendido en signo); escribirlo borra el estado; con índice ≥ 40 se ignora |
| `0x18` | INFO | R | `0xD5F10328`: ID `0xD5F1`, versión `0x03`, 40 coeficientes |

Al reset cada etapa es la identidad (`b0 = 1,0`), así que con EN = 1 y sin cargar coeficientes el
audio pasa sin cambios. Uso por muestra: escribir CTRL (EN y CANAL) → escribir DATA_IN → esperar
STATUS.LISTO → leer DATA_OUT. Versión `0x03` verificada en simulación (`tests/hw/`): 16 casos de
humo en Questa y 39 pruebas en cocotb contra el modelo bit-exacto (vectores de los filtros y del
ecualizador de 5 bandas, estéreo, cambios de filtro y tiempos ciclo a ciclo). En la placa,
`tests/hex-dsp/` pasa los vectores de 44,1 kHz por el módulo con el mismo driver y la misma tabla
del reproductor; con la versión `0x02` los tres filtros, el bypass y los dos canales dieron
exactamente la salida del modelo. Síntesis de la versión `0x03`: 1 278 ALMs (DE1-SoC) y 1 bloque
DSP, con 5,9 ns de margen a 50 MHz ([`dsp/sintesis-modulo.md`](dsp/sintesis-modulo.md)). Integración en el reproductor y
tiempo de cambio de filtro: [`dsp/integracion-soc.md`](dsp/integracion-soc.md).

### 3.10 `vga_texto` — pantalla VGA de texto (hardware propio)

Controlador VGA de texto en SystemVerilog (`Reproductor/ip/vga_texto/`): 80 × 30 caracteres de
8×16 píxeles a 640×480 y ~60 Hz, con color de letra y de fondo por celda (paleta de 16 colores) y
la fuente en una ROM (`vga_fuente.sv`, generada por `gen_fuente.py`). El software solo escribe
celdas (palabra `fila * 80 + columna`: código, color de letra, color de fondo); la palabra 4095
es CTRL (bit 0: video encendido) y al leer devuelve el ID `0x5647`. `pantalla.c` muestra título,
artista, álbum, canción N de M, estado, tiempo, volumen, filtro activo y la lista de canciones.

### 3.11 `bt_uart` — UART para el módulo Bluetooth (hardware propio, extra)

UART 8N1 en SystemVerilog (`Reproductor/ip/bt_uart/`) para un HC-06 conectado a los GPIO: divisor
programable (115200 bit/s por defecto), FIFO RX de 8 KiB y TX de 256 B en M10K, interrupción por
nivel (ID 74) y banderas de desborde. Con SW9 el reproductor toma el audio de la PC
(`ClienteBT/main.py`): G.711 μ-law mono a 8 kHz en tramas con CRC8, más los eventos
play/pausa/stop. Registros, protocolo y pruebas:
[`../Reproductor/docs/bt_uart/especificacion.md`](../Reproductor/docs/bt_uart/especificacion.md).

---

## 4. Pruebas

| Ruta | Contenido |
|---|---|
| `tests/hw/` | Testbenches autoverificables de `hex_ctrl` y `dsp_filter` en Questa (`sim.sh`) y pruebas de `dsp_filter` contra el modelo con cocotb (`scripts/hw/docker.sh`) |
| `Reproductor/ip/bt_uart/tb_bt_uart.sv` | Testbench de `bt_uart` (`make test-bt-uart` desde `Reproductor/`) |
| `tests/filtros-pc/` | Lógica de `filtros.c` en la computadora, con `dsp_filter` y el audio falsos (también corre en el CI) |
| `Reproductor/sw/tests/` | En la PC: FAT y partición `MUSIC`, límites de la OCRAM y códec μ-law; utilidades para configurar y probar el HC-06 |
| `tests/hps-ocram/` | Arranque mínimo (`start.S`), linker script de la OCRAM (`ocram.ld`), script de carga con gdb (`cargar.gdb`) y prueba de acceso a la OCRAM; lo usan las demás pruebas en la placa |
| `tests/audio-tono/` | Tono de 441 Hz por Line Out; verifica que el codec va a 44.1 kHz |
| `tests/io-adc/` | Arranque con interrupciones, GIC, botones por IRQ, switches y ADC |
| `tests/hex-dsp/` | `hex_ctrl` y `dsp_filter` en la placa: cronómetro en los displays y prueba bit a bit del filtro con los vectores del modelo |
| `dsp/tests/` | Modelo del filtro en Python (`pytest`, también en el CI) |

Las pruebas en la placa de `tests/` son programas independientes del reproductor; cada carpeta
tiene su README con los pasos (compilar con `arm-none-eabi-gcc`, cargar con
`gdb-multiarch -x tests/hps-ocram/cargar.gdb` y ver la consola con `scripts/general/terminal.sh`).

---

## 5. Software del reproductor

El software está en `Reproductor/sw/` y se describe en [`Reproductor/sw/README.md`](../Reproductor/sw/README.md):
estructura, estado de cada driver y módulo, y cómo compilar y cargar (`make sw`, `make load`).

Resumen de los módulos y el requisito que cubre cada uno:

| Módulo | Qué hace | Requisito que cubre | Estado |
|---|---|---|---|
| `arranque/` | Vectores, pilas IRQ/SVC, `.bss`, mapa de memoria en OCRAM, script de U-Boot | Gestión de memoria; arranque | Listo |
| `gic`, `keys` | Interrupciones; botones como eventos | Botones por interrupción | Listo |
| `sdmmc` + `fat` | Lectura de la microSD (controlador del HPS) y FAT32, partición `MUSIC` | SD mediante el HPS; ≥10 canciones | Listo (solo lectura, directorio raíz) |
| `wav` | Formato (PCM 16 bits, mono/estéreo) y metadatos `LIST/INFO` | Formatos; metadatos | Listo |
| `remuestreo` | 4 a 48 kHz → 44.1 kHz (interpolación lineal) | Formatos (codec fijo a 44.1 kHz) | Listo |
| `filtros` + `dsp` | 4 posiciones con SW[1:0]: bypass, pasa-altos, pasa-banda y ecualizador, los tres en `dsp_filter`; ecualizador de 5 bandas con SW2-SW7 | Filtros; latencia < 100 ms | Listo: < 100 ms (sección 3.3) |
| `volumen` + `adc` | Ganancia desde el potenciómetro | Control de volumen | Básico (lineal) |
| `audio` | Cola de 2048 muestras estéreo (~46 ms) hacia el FIFO del codec, por interrupción | Reproducción sin cortes | Listo |
| `player` | Estados, botones, canción, tiempo, avance automático | Controles; reproducción continua; cambio < 2 s | Listo |
| `ui` + `hex` + `pantalla` | MM:SS y canción en 7 segmentos, LEDs, consola y VGA | Visualización | Listo |
| `bt_uart` | Recepción de audio μ-law y eventos desde la PC | Extra (Bluetooth) | Listo |

### 5.1 Las canciones y la microSD (sin Linux)

No se usa Linux en ningún momento: el ARM corre en bare metal y lee la microSD con código propio.

- **Preparar la tarjeta:** `make sd BOARD=<placa>` desde `Reproductor/` graba la imagen con las
  particiones `LOADER` (SPL y U-Boot), `SYSTEM` (RBF, firmware y `boot.scr`) y `MUSIC` (FAT32 para
  las canciones); al actualizar conserva `MUSIC`. Para trabajar solo por JTAG también sirve una
  tarjeta con una sola partición FAT32.
- **Canciones:** `.wav` de 16 bits en la raíz de `MUSIC`. Los metadatos van dentro del WAV, en el
  chunk `LIST/INFO`; por ejemplo:
  `ffmpeg -i original.mp3 -ar 44100 -ac 2 -c:a pcm_s16le -metadata title="..." -metadata artist="..." -metadata album="..." cancion01.wav`.
- **En la placa:** `sdmmc.c` maneja el controlador SD/MMC del HPS (comandos de la tarjeta y lectura de
  bloques de 512 bytes), `fat.c` interpreta FAT32 para encontrar y leer los `.wav`, y `wav.c`
  extrae formato y metadatos. Es el requisito "control de almacenamiento (SD) mediante el HPS".

---

## 6. Estado final

### 6.1 Funcionalidad del enunciado

| Requisito | Módulo | Estado |
|---|---|---|
| ≥10 canciones WAV en la SD, leídas por el HPS | `sdmmc.c`, `fat.c` | Listo: SD de demostración con ≥10 canciones |
| WAV 16 bits a 8, 16 y 44.1 kHz | `wav.c`, `remuestreo.c` | Listo: 8, 16 y 44,1 kHz probados en la placa (remuestreo a 44,1 kHz) |
| Metadatos: título, artista, álbum, duración | `wav.c` | Listo (consola y VGA) |
| Play, pausa, stop, anterior, siguiente por botones con interrupción | `player.c`, `keys.c`, `gic.c` | Listo |
| Estado de reproducción visible | `ui.c`, `pantalla.c` | Listo (LEDs, consola y VGA) |
| Reproducción continua (siguiente canción al terminar) | `player.c` | Listo |
| Tiempo MM:SS en 7 segmentos (hardware) | `hex_ctrl`, `hex.c` | Listo |
| Metadatos, número de canción y filtro en pantalla | `vga_texto`, `pantalla.c` | Listo |
| ≥3 filtros por switches, uno en HDL propio | `dsp_filter`, `filtros.c` | Listo: los tres en `dsp_filter`, verificados en simulación y en la placa |
| Cambio de filtro < 100 ms; bypass sin distorsión | `filtros.c` | Listo: 95,8 ms medidos con la cola anterior, ~49 ms con la actual; en bypass la salida es igual a la entrada ([`dsp/integracion-soc.md`](dsp/integracion-soc.md)) |
| Volumen con potenciómetro (ADC) | `adc.c`, `volumen.c` | Listo (escala lineal) |
| Respuesta a botones < 200 ms; cambio de canción < 2 s | `player.c` | Listo: verificado en la demostración |
| Sistema funcionando en < 10 s tras el reset | Arranque desde la SD | Listo: unos 4 s en promedio en la DE1-SoC ([`ARRANQUE_SD.md`](../Reproductor/ARRANQUE_SD.md)) |
| Extra: ecualizador de 5 bandas (SW2-SW7) | `dsp_filter`, `filtros.c` | Listo: verificado en simulación y en la placa |

### 6.2 Entregables y cierre

- [x] Verificación aislada del `dsp_filter` (*testbench*, casos y resultados documentados en
      [`../tests/hw/README.md`](../tests/hw/README.md)).
- [x] Reporte de recursos del sistema completo con la versión final y de potencia (PowerPlay
      Power Analyzer, `quartus_pow`), con la discusión de la partición hardware/software
      ([`diseno/recursos-potencia.md`](diseno/recursos-potencia.md)).
- [x] Justificar `jtag_uart_0` (sección 3.5;
      [`diseno/metodologia.md`](diseno/metodologia.md#413-consola-de-depuración-jtag_uart_0)).
- [x] Documentos de diseño: [software](diseno/software.md), [metodología](diseno/metodologia.md),
      [hardware propio](diseno/hardware-propio.md) y [herramientas](diseno/herramientas.md).
- [ ] README final con evidencias de los filtros, capturas y video de demostración.
