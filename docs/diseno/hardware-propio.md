# Diseño de hardware personalizado

El grupo diseñó cuatro módulos en SystemVerilog, todos esclavos Avalon-MM del puente lightweight
HPS→FPGA (base `0xFF20_0000`) e integrados en `reproductor.qsys` como componentes de Platform
Designer (`*_hw.tcl`):

| Módulo | Función | Offset | IRQ | Requisito |
|---|---|---|---|---|
| [`dsp_filter`](#1-dsp_filter--filtro-de-audio) | Cascada de 8 biquads: los 3 filtros y el ecualizador de 5 bandas | `0x5000` | — | Módulo propio y filtro DSP en HDL (principal) |
| [`hex_ctrl`](#2-hex_ctrl--displays-de-7-segmentos) | Tiempo MM:SS y número de canción en los 7 segmentos | `0x0020` | — | Manejo directo de los displays |
| [`vga_texto`](#3-vga_texto--pantalla-de-texto) | Pantalla VGA de texto de 80 × 30 | `0x8000` | — | Pantalla externa |
| [`bt_uart`](#4-bt_uart--uart-para-bluetooth) | UART con FIFO de 8 KiB para el HC-06 | `0x6000` | `f2h_irq0[2]` → GIC 74 | Crédito extra (Bluetooth) |

Fuentes: [`Reproductor/ip/`](../../Reproductor/ip/). Mapa de memoria completo del sistema:
[`Reproductor/README.md`](../../Reproductor/README.md#mapa-de-memoria-puente-lw-base-0xff20_0000).

```mermaid
flowchart LR
    ARM["HPS<br/>Cortex-A9"] --> LW["Puente LW<br/>0xFF20_0000"]
    LW --> HEX["hex_ctrl<br/>+0x0020"] --> D(["HEX5..HEX0"])
    LW --> DSP["dsp_filter<br/>+0x5000"]
    LW --> BT["bt_uart<br/>+0x6000"] <--> HC(["HC-06"])
    LW --> VGA["vga_texto<br/>+0x8000"] --> M(["DAC ADV7123 → monitor"])
    BT -- "IRQ 74" --> ARM
```

---

## 1. `dsp_filter` — filtro de audio

Es el módulo de hardware personalizado principal: el filtro DSP en HDL que exige el enunciado, con
registros de control, estado y datos. Implementa **los tres filtros del reproductor y el
ecualizador de 5 bandas**; ninguno se calcula en software. La especificación completa (ruta de
datos, anchos, FSM ciclo a ciclo, casos especiales) está en
[`docs/dsp/especificacion-modulo.md`](../dsp/especificacion-modulo.md); esta sección la resume.

### 1.1 Función

Cada muestra de 16 bits pasa por 8 biquads (IIR de segundo orden, forma directa I) en cascada:

```
y[n] = b0·x[n] + b1·x[n-1] + b2·x[n-2] − a1·y[n-1] − a2·y[n-2]
```

| Etapas | Uso | Control |
|---|---|---|
| 0 – 2 | Filtro elegido: pasa-altos 800 Hz, pasa-banda 300–3000 Hz o ecualizador de 3 bandas | SW[1:0] |
| 3 – 7 | Ecualizador de 5 bandas: −12 dB en 100 Hz, 400 Hz, 1,5 kHz, 4 kHz y 10 kHz | SW2 (encendido), SW3–SW7 (bandas) |

Una etapa sin uso se carga como identidad (`b0 = 1`, resto 0). El filtro activo depende solo de
los 40 coeficientes que carga el software, así que el hardware no cambia al agregar filtros.

### 1.2 Diagrama de bloques

```mermaid
flowchart TB
    CIDX["COEF_IDX"] -- "índice" --> COEF
    CDAT["COEF_DATA"] -- "dato" --> COEF
    DIN["DATA_IN<br/>16 b"] -- "× 64" --> X
    CTRL["CTRL<br/>EN, LIMPIAR, CANAL"] -.-> FSM

    COEF["coef[0:39]<br/>40 × 18 b"] --> MCO["Mux de coeficiente<br/>coef[etapa·5 + paso]"]
    X["x<br/>24 b"] --> MOP["Mux de operando<br/>x, x1, x2, y1, y2"]
    EST["Estado [canal][etapa]<br/>x1, x2, y1, y2: 24 b<br/>residuo: 15 b"] --> MOP
    MCO --> MUL["Multiplicador<br/>24 × 18 → 42 b<br/>(1 bloque DSP)"]
    MOP --> MUL
    MUL --> SUM["Suma o resta"]
    SUM --> ACC["acc<br/>48 b"]
    ACC --> SUM
    ACC --> RED["Redondeo y saturación<br/>a 24 b"]
    RED -- "y, residuo" --> EST
    RED -- "y: siguiente etapa" --> X
    X -- "tras la etapa 7" --> SAL["Redondeo de 6 bits<br/>saturación a 16 b"]
    SAL --> DOUT["DATA_OUT<br/>16 b"]
    DIN -- "bypass" --> DOUT
    FSM["FSM<br/>estado, etapa, paso, canal"] -.-> STATUS["STATUS<br/>LISTO, OCUPADO, SATURO"]

    classDef arm fill:#eeeeee,stroke:#888888,color:#222222
    class CTRL,CIDX,CDAT,DIN,DOUT,STATUS arm
```

Los bloques grises son registros que ve el ARM. Una sola MAC (multiplicador y acumulador) hace
los 40 productos de la muestra, uno por ciclo; la FSM elige en cada ciclo el coeficiente y el
operando.

### 1.3 Registros

| Offset | Registro | Acceso | Contenido |
|---|---|---|---|
| `0x00` | CTRL | RW | bit 0 EN (1 = filtrar, 0 = bypass), bit 1 LIMPIAR (borra el estado), bit 2 CANAL (0 = izquierdo, 1 = derecho) |
| `0x04` | STATUS | R | bit 0 LISTO, bit 1 OCUPADO, bit 2 SATURO (alguna etapa o la salida saturó; se borra con LIMPIAR o al escribir COEF_DATA) |
| `0x08` | DATA_IN | RW | Muestra de 16 bits con signo; escribirla inicia el procesamiento (se descarta si OCUPADO = 1) |
| `0x0C` | DATA_OUT | R | Resultado de 16 bits con signo |
| `0x10` | COEF_IDX | RW | Índice del coeficiente: 0–39 = etapa · 5 + (b0, b1, b2, a1, a2) |
| `0x14` | COEF_DATA | RW | Coeficiente Q3.15 de 18 bits en COEF_IDX (se lee extendido en signo); escribirlo borra el estado; con índice ≥ 40 se ignora |
| `0x18` | INFO | R | `0xD5F10328`: ID `0xD5F1`, versión `0x03`, 40 coeficientes |

Dirección para el ARM: `0xFF20_5000` + offset. Al reset cada etapa es la identidad, así que con
EN = 1 y sin coeficientes cargados el audio pasa sin cambios.

**Uso por muestra:** escribir CTRL (EN y CANAL) → escribir DATA_IN → esperar STATUS.LISTO → leer
DATA_OUT. **Cambio de filtro:** 40 pares de escrituras COEF_IDX/COEF_DATA (lo hace
`dsp_cargar_coeficientes()`).

### 1.4 Máquina de estados

```mermaid
flowchart LR
    INI(( )) -- "reset" --> REPOSO
    REPOSO(["REPOSO"]) -- "DATA_IN, EN = 1" --> MAC(["MAC"])
    MAC -- "paso 0 a 3" --> MAC
    MAC -- "paso = 4" --> CIERRE(["CIERRE_ETAPA"])
    CIERRE -- "etapa 0 a 6" --> MAC
    CIERRE -- "etapa = 7" --> SALIDA(["SALIDA"])
    REPOSO -. "DATA_IN, EN = 0 (bypass)" .-> SALIDA
    SALIDA --> REPOSO
```

| Estado | Ciclos | Qué hace |
|---|---:|---|
| `REPOSO` | 1 | Captura la muestra (× 64 para dejar 2 bits de margen) y el canal; carga el residuo de la etapa 0 |
| `MAC` | 5 por etapa | Un producto por ciclo; resta los términos de realimentación |
| `CIERRE_ETAPA` | 1 por etapa | Redondea, satura, actualiza el estado de la etapa y pasa `y` a la siguiente |
| `SALIDA` | 1 | Redondea a 16 bits, escribe DATA_OUT y sube LISTO |

| Caso | Ciclos | Tiempo a 50 MHz |
|---|---:|---:|
| Filtro activo: 1 + 8 × (5 + 1) + 1 | 50 | 1 µs |
| Bypass | 2 | 40 ns |
| Disponible por muestra a 44,1 kHz | ~1133 | 22,7 µs |

### 1.5 Diagramas de tiempo

Procesamiento de una muestra con el filtro activo (`OCUPADO` durante los ciclos 1-49, `LISTO` y
`DATA_OUT` desde el 50):

![Procesamiento de una muestra](../dsp/img/tiempo-procesamiento.svg)

Carga de un coeficiente (borra el estado de los dos canales y SATURO en el mismo flanco):

![Carga de un coeficiente](../dsp/img/tiempo-carga-coeficiente.svg)

Muestra en bypass (`LISTO` en el ciclo 2, salida igual a la entrada, estado sin cambios):

![Procesamiento en bypass](../dsp/img/tiempo-bypass.svg)

Las mismas señales capturadas en simulación (GTKWave, prueba de cocotb):

![Formas de onda con el filtro](../dsp/img/ondas-procesamiento.png)

### 1.6 Justificación técnica

| Decisión | Motivo |
|---|---|
| Biquad en vez de FIR | Para la misma especificación, 5 coeficientes contra 81 por canal; un mismo núcleo para todos los filtros ([comparación](../dsp/diseno-filtros-flotante.md#7-comparación-fir-contra-iir)) |
| MAC secuencial de un solo multiplicador | 50 de 1133 ciclos por muestra (4,4 % por canal); en paralelo gastaría 40 bloques DSP sin beneficio |
| Multiplicar y acumular en el mismo ciclo, sin pipeline | El camino más lento tarda 13,5 ns de los 20 ns: más de 5,6 ns de margen a 50 MHz ([síntesis](../dsp/sintesis-modulo.md#3-timing-a-50-mhz)) |
| Coeficientes Q3.15 de 18 bits | Rango [−4, 4) para los coeficientes de los ecualizadores, con 15 bits de fracción |
| Estado de 24 bits con 2 bits de margen y realimentación del error de redondeo | Las etapas intermedias de un filtro que atenúa pueden dar picos de 2× la entrada; realimentar el error de redondeo evita que la salida quede pegada en un valor constante (ciclo límite) tras el audio, como pasaba con el low-shelf de 200 Hz ([modelo](../dsp/modelo-punto-fijo.md#4-realimentación-del-error-de-redondeo)) |
| Estado separado por canal | Los dos canales se procesan intercalados sin mezclarse |
| Acceso indirecto a los coeficientes | 40 coeficientes en 8 direcciones; 80 escrituras por cambio, muy por debajo de los 100 ms |
| Escribir COEF_DATA borra el estado | Un filtro nuevo no arranca con el historial del anterior (evita un transitorio fuerte) |
| SATURO pegajoso | No se pierde una saturación de una sola muestra; sirve para depurar y como evidencia |
| Reset a identidad | Habilitar el filtro sin coeficientes no da silencio ni basura |

### 1.7 Verificación aislada

Antes de integrarlo, el módulo se verificó solo, en simulación
([`tests/hw/README.md`](../../tests/hw/README.md)):

| Prueba | Casos | Resultado |
|---|---|---|
| Testbench autoverificable en Questa (`tests/hw/tb_dsp_filter.sv`) | 16 casos calculados a mano: INFO, reset, coeficientes, identidad, bypass, canales, LIMPIAR, saturación, OCUPADO | 16/16, 0 errores |
| cocotb + Verilator contra el modelo bit-exacto (`tests/hw/cocotb/`) | 39 pruebas: 22 juegos de vectores de 3700 muestras (3 frecuencias × 4 modos y 10 casos del ecualizador de 5 bandas), ruido estéreo aleatorio, cambios de filtro, tiempos ciclo a ciclo y protocolo | 39/39 (81 400 muestras de vectores y 22 600 de ruido, todas iguales al modelo) |
| Roturas intencionales del RTL | Cada rotura (FSM corta, signo de la realimentación, canales mezclados, SATURO incompleto) | Todas detectadas |

Ya integrado, `tests/hex-dsp/` pasa los vectores de 44,1 kHz por el módulo desde el ARM con el
mismo driver del reproductor: los tres filtros, el bypass y los dos canales dan exactamente la
salida del modelo ([resultados](../../tests/hex-dsp/README.md#resultados)).

Evidencias de los filtros (respuesta en frecuencia del modelo, la misma que implementa el
hardware bit a bit):

| Pasa-altos | Pasa-banda | Ecualizador de 3 bandas |
|---|---|---|
| ![Pasa-altos](../dsp/img/respuesta_highpass.png) | ![Pasa-banda](../dsp/img/respuesta_bandpass.png) | ![Ecualizador](../dsp/img/respuesta_equalizer.png) |

![Ecualizador de 5 bandas](../dsp/img/ecualizador_5_bandas_44100.png)

---

## 2. `hex_ctrl` — displays de 7 segmentos

El software escribe el tiempo y la canción en binario; el hardware hace la conversión a decimal y
a 7 segmentos y maneja directamente los seis displays.

```mermaid
flowchart LR
    T["TIEMPO<br/>min 7 b, seg 6 b"] --> SAT["Saturación<br/>min ≤ 99, seg ≤ 59"]
    C["CANCION<br/>7 b"] --> SAT2["Saturación ≤ 99"]
    SAT --> DEC["Binario → 2 dígitos<br/>decenas y unidades"]
    SAT2 --> DEC2["Binario → 2 dígitos"]
    DEC --> SEG["Decodificador<br/>7 segmentos"] --> H30(["HEX3..HEX0<br/>MM:SS"])
    DEC2 --> SEG2["Decodificador<br/>7 segmentos"] --> H54(["HEX5..HEX4<br/>canción"])
    CTRL["CTRL<br/>EN_TIEMPO, EN_CANCION"] --> SEG & SEG2
    SAT & SAT2 --> ST["STATUS.FUERA_RANGO"]
```

| Offset | Registro | Acceso | Contenido |
|---|---|---|---|
| `0x0` | CTRL | RW | bit 0 EN_TIEMPO (HEX3–0), bit 1 EN_CANCION (HEX5–4) |
| `0x4` | TIEMPO | RW | bits 14:8 minutos (0–99), bits 5:0 segundos (0–59) |
| `0x8` | CANCION | RW | bits 6:0 número de canción (0–99) |
| `0xC` | STATUS | R | bit 0 FUERA_RANGO (el último valor se mostró saturado); bits 31:16 ID `0x4E58` |

Segmentos activos en bajo, orden `{g, f, e, d, c, b, a}`. Lecturas con latencia de 1 ciclo; las
escrituras toman efecto en el flanco siguiente y los displays cambian en el mismo ciclo.

**Justificación:** el enunciado pide manejar los displays en hardware. Con la conversión en el
módulo, el ARM escribe un registro por segundo en vez de seis patrones de segmentos, y el sistema
usa un componente en lugar de seis PIO.

**Verificación:** testbench en Questa con 8 casos (reset, ID, 03:27, extremos 59:59 y 00:00,
lectura, canción, saturación de segundos = 61 y EN_TIEMPO = 0): 8/8. En la placa, cronómetro y
canción en `tests/hex-dsp/`.

---

## 3. `vga_texto` — pantalla de texto

Controlador VGA de 640 × 480 a ~60 Hz (reloj de pixel de 25 MHz, del reloj de 50 MHz / 2) que
muestra 80 × 30 caracteres de 8 × 16 píxeles con color de letra y de fondo por celda. El software
solo escribe celdas; el hardware genera la imagen y las señales del DAC ADV7123.

```mermaid
flowchart LR
    AV["Avalon-MM<br/>escritura de celdas"] --> RAM["RAM de celdas<br/>2400 × 16 b (M10K)"]
    CNT["Contadores<br/>H y V"] --> SYNC["HS, VS, BLANK"]
    CNT -- "fila, columna" --> RAM
    RAM -- "código" --> ROM["ROM de la fuente<br/>vga_fuente.sv"]
    CNT -- "línea del carácter" --> ROM
    ROM -- "8 píxeles" --> PIX["Selección de píxel<br/>y paleta de 16 colores"]
    RAM -- "colores" --> PIX
    PIX --> DAC(["VGA_R/G/B → ADV7123"])
    SYNC --> DAC
```

| Dirección (palabra) | Registro | Acceso | Contenido |
|---|---|---|---|
| 0 – 2399 | CELDA | W | Celda `fila · 80 + columna`: bits 7:0 carácter, 11:8 color de la letra, 15:12 color del fondo |
| 4095 | CTRL | W | bit 0: video encendido |
| cualquiera | ID | R | bits 31:16 `0x5647` ("VG"), 15:8 columnas (80), 7:0 filas (30) |

Offset en bytes = 4 · palabra (16 KB de espacio en `0xFF20_8000`). La fuente (`vga_fuente.sv`,
generada por `gen_fuente.py`) incluye las letras del español y símbolos de reproductor (play,
pausa, stop, barra de progreso). Usa 8 bloques M10K (38 400 bits).

**Justificación:** un modo texto necesita 2 bytes por carácter en lugar de un framebuffer, no
usa DMA ni la DDR3, y el software no dibuja píxeles: escribir un título son tantas escrituras
como letras.

**Verificación:** en la placa con el reproductor (`pantalla.c`); el lint con Verilator lo revisa
en el CI.

---

## 4. `bt_uart` — UART para Bluetooth

UART 8N1 para el módulo HC-06, con FIFOs grandes para absorber las ráfagas del enlace. No usa el
IP RS232 del University Program ni otro UART de catálogo. Especificación completa:
[`Reproductor/docs/bt_uart/especificacion.md`](../../Reproductor/docs/bt_uart/especificacion.md).

```mermaid
flowchart LR
    RXD(["RXD"]) --> SYNC["Sincronizador<br/>2 flip-flops"] --> RXF["FSM RX<br/>inicio, 8 bits, parada"]
    RXF --> FRX["FIFO RX<br/>8192 B (M10K)"] --> AV["Avalon-MM<br/>DATOS"]
    AV --> FTX["FIFO TX<br/>256 B (M10K)"] --> TXF["FSM TX"] --> TXD(["TXD"])
    DIV["DIVISOR"] --> RXF & TXF
    FRX -- "nivel ≥ UMBRAL" --> IRQ(["IRQ → GIC 74"])
```

| Offset | Registro | Acceso | Contenido |
|---|---|---|---|
| `0x00` | DATOS | R/W | Leer extrae un byte de RX; escribir agrega uno a TX |
| `0x04` | ESTADO | R | bits 13:0 nivel de RX, 24:16 espacio en TX, bit 30 desborde de RX, bit 31 desborde de TX |
| `0x08` | CONTROL | R/W | bit 0 habilita la IRQ; bits 1/2 vacían RX/TX; bit 3 limpia los desbordes |
| `0x0C` | DIVISOR | R/W | Ciclos de 50 MHz por bit (434 para 115200 bit/s) |
| `0x10` | UMBRAL | R/W | Nivel de RX que dispara la interrupción (1–8192) |
| `0x14` | ID | R | `0x4254010D` ("BT", versión 1, log2 del FIFO RX = 13) |

**Justificación:** a 115,2 kbit/s el HC-06 entrega ráfagas irregulares; con 8 KiB de FIFO (~1 s
de audio μ-law) el ARM puede atender el UART cuando le conviene en el lazo, en lugar de una
interrupción por byte. El divisor programable permite configurar el HC-06 a otra velocidad sin
regenerar el hardware.

**Verificación:** testbench `Reproductor/ip/bt_uart/tb_bt_uart.sv` en Questa
(`make test-bt-uart`), que también corre la prueba del códec μ-law; en la placa, modo eco (SW8) y
streaming desde `ClienteBT/`.
