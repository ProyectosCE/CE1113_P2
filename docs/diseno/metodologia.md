# Metodología de diseño de sistema

Cómo se llegó a la arquitectura del reproductor: análisis del problema, investigación,
alternativas evaluadas en cada decisión y justificación de la partición hardware/software.
La arquitectura resultante está en [`docs/README.md`](../README.md).

---

## 1. Proceso seguido

```mermaid
flowchart LR
    A["1. Análisis<br/>requisitos y restricciones<br/>de la placa"] --> B["2. Investigación<br/>manuales, IP, U-Boot,<br/>diseño de filtros"]
    B --> C["3. Propuestas<br/>alternativas por<br/>cada decisión"]
    C --> D["4. Evaluación<br/>criterios y<br/>prototipos"]
    D --> E["5. Implementación<br/>por bloques, con<br/>prueba de cada uno"]
    E --> F["6. Integración<br/>y verificación<br/>en las dos placas"]
    F -. "medición contra<br/>los requisitos" .-> D
```

1. **Análisis:** se separaron los requisitos del enunciado en funcionales, de rendimiento y de
   partición obligatoria (lo que tiene que ir en hardware o en software), y se listaron las
   restricciones de la DE1-SoC que condicionan todo lo demás (sección 2).
2. **Investigación:** documentación de la plataforma y de los IP (sección 3) y pruebas mínimas
   en la placa para confirmar lo que los manuales no dejan claro (por ejemplo, si el depurador
   puede cargar código en la OCRAM sin preloader).
3. **Propuestas:** para cada decisión abierta se plantearon al menos dos alternativas.
4. **Evaluación:** se compararon con los criterios del enunciado: rendimiento, latencia, consumo
   de recursos y complejidad de implementación. Cuando la comparación dependía de números, se
   midió o se modeló (FIR contra IIR en Python, síntesis del filtro, tiempo de cambio de filtro).
5. **Implementación por bloques:** cada periférico se integró con una prueba propia en la placa
   (`tests/`) antes de pasar al siguiente, y el hardware propio se verificó en simulación antes
   de integrarlo.
6. **Integración y verificación:** el reproductor completo se probó contra los requisitos en la
   DE1-SoC y en la DE10-Standard.

### 1.1 Criterios de evaluación

| Criterio | Qué se mira |
|---|---|
| Rendimiento | Ciclos o tiempo por muestra, carga del procesador |
| Latencia | Tiempo de respuesta frente a los límites del enunciado (100 ms, 200 ms, 2 s, 10 s) |
| Recursos | ALMs, registros, memoria embebida, bloques DSP, memoria del ARM |
| Complejidad | Código o HDL a escribir y verificar, dependencias externas, riesgo |
| Requisito | Si la alternativa cumple o no una obligación del enunciado |

---

## 2. Análisis del problema

### 2.1 Requisitos que fijan la partición

| Obligatorio en hardware | Obligatorio en software | A decidir por el grupo |
|---|---|---|
| Módulo propio con registros de control, estado y datos | Acceso a la SD mediante el HPS | Filtros (al menos uno en HDL propio) |
| Audio por la FPGA (IP de audio) | Interrupciones de los botones | Volumen |
| Manejo directo de los 7 segmentos | Parseo de metadatos | Control temporal |
| Sin componentes injustificados | Interfaz de usuario, gestión de memoria | Pantalla externa |
| | SO mínimo en el HPS, sin HAL | Control de reproducción |

### 2.2 Restricciones de la plataforma

| Restricción | Consecuencia |
|---|---|
| La microSD solo está cableada al controlador SD/MMC del HPS | El ARM es obligatorio; leer la SD desde la FPGA no es posible |
| OCRAM de 64 KB accesible sin inicializar nada; DDR3 de 1 GB que necesita preloader | Elegir dónde corre el programa (sección 4.3) |
| Codec WM8731 con frecuencias ligadas a su reloj maestro; sin modo de 16 kHz | Elegir cómo reproducir 8, 16 y 44,1 kHz (sección 4.5) |
| Reloj de la FPGA de 50 MHz | ~1133 ciclos por muestra a 44,1 kHz para el procesamiento en hardware |
| Placa del grupo rev. F/G: ADC LTC2308 en lugar del AD7928 del enunciado | Mismo IP (*ADC Controller for DE-series Boards*) y mismos registros; se configura para rev. F+ |
| La placa no trae LCD | La pantalla externa es VGA (conector y DAC ADV7123 en la placa) |
| Integrantes con DE1-SoC y con DE10-Standard | El proyecto compila para las dos (mismo diseño, pines y salida por placa) |

---

## 3. Investigación

| Tema | Fuentes | Para qué |
|---|---|---|
| HPS: SD/MMC, GIC, relojes, puentes, FPGA Manager | *Cyclone V Hard Processor System Technical Reference Manual* | Drivers bare metal sin HAL |
| IP de audio, ADC y periféricos | *Audio Core for Altera DE-Series Boards*, *DE1-SoC ADC Controller*, *Embedded Peripherals IP User Guide* (PIO, JTAG UART) | Registros e interrupciones |
| Platform Designer | *Platform Designer User Guide* | Integración del SoC, componentes propios con `_hw.tcl` |
| Placa | Manuales y System CD de Terasic (DE1-SoC rev. F/G, DE10-Standard) | Pines, ADC, VGA, DDR3, esquema de la SD de referencia |
| Arranque | U-Boot v2025.01 (`socfpga_de1_soc_defconfig`, `socfpga_de10_standard_defconfig`) | SPL y carga del RBF y del firmware |
| Formatos | Especificación RIFF/WAVE (chunks `fmt `, `data`, `LIST/INFO`), FAT32, G.711 | Lectura de la SD, metadatos, Bluetooth |
| Filtros | Diseño de biquads (fórmulas del *Audio EQ Cookbook*), SciPy | Diseño en Python y modelo en punto fijo |

Pruebas mínimas hechas durante la investigación, todas en `tests/`:

| Prueba | Pregunta que respondió |
|---|---|
| `tests/hps-ocram/` | ¿Se puede cargar y correr código en la OCRAM por JTAG sin preloader? Sí, los 64 KB |
| `tests/audio-tono/` | ¿Con qué reloj queda el codec en 44,1 kHz exactos? 11,2896 MHz y *Sampling Rate* de 48 kHz en `av_config` (~60 s medidos para 60 s de audio) |
| `tests/io-adc/` | ¿Llegan las interrupciones de los botones al GIC y lee bien el ADC rev. F+? Sí, en las dos placas |
| `tests/hex-dsp/` | ¿El hardware propio da exactamente la salida del modelo dentro del sistema? Sí, bit a bit |

---

## 4. Decisiones de diseño

Cada subsección resume las alternativas y por qué se eligió una. ✔ marca la elegida.

### 4.1 Elementos de procesamiento

| Alternativa | Rendimiento | Recursos | Complejidad | Requisito |
|---|---|---|---|---|
| ✔ Solo el HPS (Cortex-A9 a 800 MHz) | Sobrado para SD, WAV, interfaz | Ninguno en la FPGA | Un solo programa | La SD exige el HPS |
| HPS + Nios V/m | El Nios V no tendría una tarea que el ARM no pueda hacer | ALMs y memoria on-chip | Dos programas y comunicación entre ellos | Sería un componente sin función justificada |
| Solo Nios V | — | — | — | No puede leer la SD: descartado |

**Decisión:** el HPS es el único procesador. El procesamiento que sí conviene sacar del ARM (los
filtros) va a un acelerador propio en HDL, no a un segundo procesador.

### 4.2 Sistema operativo del HPS

| Alternativa | Arranque | Latencia | Complejidad |
|---|---|---|---|
| ✔ Bare metal | Segundos (SPL + U-Boot + firmware) | Determinística: interrupciones directas al GIC | Drivers propios de SD, FAT y GIC |
| Linux mínimo (kernel + rootfs) | Mayor (kernel y servicios) | Depende del planificador | Drivers de kernel o `/dev/mem`; imagen mucho más grande |

**Decisión:** bare metal. Cumple el "sistema operativo mínimo sin visualización ni interacción",
da acceso directo al hardware como pide el enunciado (sin HAL) y facilita los < 10 s de arranque.
El costo es escribir los drivers de la SD y de FAT32, que además es parte de lo que el enunciado
pide demostrar (programación de bajo nivel).

### 4.3 Memoria del programa

| Alternativa | Ventaja | Desventaja |
|---|---|---|
| ✔ OCRAM (64 KB) | Funciona sin preloader: se carga por JTAG en segundos y U-Boot la copia igual | Obliga a búferes pequeños y a controlar el tamaño |
| DDR3 (1 GB) | Sin límite práctico | Necesita el SPL para inicializar la DDR3 incluso al depurar; más lenta sin caché de datos |

**Decisión:** OCRAM. El programa completo, con los búferes de audio, SD, VGA y Bluetooth, cabe con
margen. El linker exige al menos 3 KiB libres y detiene el build si no, para que la decisión de
pasar a DDR3 se tome a tiempo y no por un fallo en la placa
([software, sección 4](software.md#4-gestión-de-memoria)).

### 4.4 Carga del firmware y arranque

| Alternativa | Uso | Evaluación |
|---|---|---|
| ✔ JTAG (gdb + gdb-server de Ashling) | Desarrollo | Ciclo de prueba corto, depuración con puntos de parada |
| ✔ SPL + U-Boot v2025.01 desde la SD | Entrega | U-Boot programa la FPGA con el RBF y lanza el binario: no hace falta la PC; un solo flujo para las dos placas (cada una con su `defconfig`) |
| Preloader y U-Boot 2013 de la imagen de referencia de Terasic | — | Binarios ya compilados: no se pueden ajustar al sistema del proyecto ni reconstruir desde el repo |
| FPGA desde la memoria de configuración serial (EPCQ) y firmware desde la SD | — | Dos medios distintos que mantener sincronizados |

**Decisión:** JTAG para desarrollar y arranque autónomo desde la SD para la entrega, con la misma
imagen binaria en los dos casos. La SD queda con tres particiones (`LOADER`, `SYSTEM` y `MUSIC`)
para que actualizar el firmware no borre las canciones
([`ARRANQUE_SD.md`](../../Reproductor/ARRANQUE_SD.md)).

### 4.5 Frecuencia del codec

| Alternativa | Ventaja | Desventaja |
|---|---|---|
| ✔ Codec fijo a 44,1 kHz y remuestreo en software | Un solo juego de coeficientes por filtro; sin reconfigurar el codec entre canciones; los WAV de 44,1 kHz no se tocan | Interpolación en el ARM para 8 y 16 kHz |
| Reconfigurar el codec por canción | Sin remuestreo | El WM8731 no tiene modo de 16 kHz; reconfigurar por I2C al cambiar de canción; filtros con tres juegos de coeficientes |

**Decisión:** 44,1 kHz fijo e interpolación lineal en software (`remuestreo.c`, de 4 a 48 kHz).
El costo en el ARM es una multiplicación y una suma por muestra.

### 4.6 Filtros: hardware o software

| Alternativa | Rendimiento | Recursos | Complejidad |
|---|---|---|---|
| ✔ Los tres filtros en un solo módulo propio (`dsp_filter`) | 50 ciclos por muestra, siempre iguales; el ARM solo escribe y lee | ~1278 ALMs y 1 bloque DSP (4 % de la FPGA) | Un núcleo y un driver para los tres filtros |
| Uno en hardware (obligatorio) y dos en software | El ARM puede hacerlos, pero su tiempo depende de la carga (lectura de la SD, VGA) | Menos ALMs | Dos implementaciones del mismo cálculo que verificar por separado |
| IP de filtrado del catálogo | — | — | No permitido para el filtro obligatorio |

**Decisión:** los tres filtros (y luego el ecualizador de 5 bandas) en `dsp_filter`. Como los tres
comparten el mismo núcleo y solo cambian los coeficientes, ponerlos todos en hardware no cuesta
más hardware que poner uno: el costo es el del núcleo, no el del número de filtros. El ARM queda
libre para la SD, la interfaz y el Bluetooth, y el tiempo por muestra es fijo.

### 4.7 Tipo de filtro: FIR o IIR

Se diseñó en Python el pasa-altos FIR más corto que cumple la misma especificación que el biquad
([diseño de los filtros](../dsp/diseno-filtros-flotante.md#7-comparación-fir-contra-iir)):

| Por canal | IIR (biquad) | FIR a 44,1 kHz |
|---|---:|---:|
| Coeficientes y multiplicaciones por muestra | 5 | 81 |
| Muestras guardadas | 4 | 80 |
| Retardo a 2 kHz | ~0,05 ms | 0,91 ms |

**Decisión:** biquad (IIR de segundo orden) en cascada. Usa muchos menos registros y
multiplicaciones, un mismo núcleo resuelve pasa-altos, pasa-banda y ecualizador, y su tamaño no
crece con la frecuencia de muestreo. Lo que se cede (estabilidad garantizada y fase lineal del
FIR) se compensa verificando polos y ceros y modelando el punto fijo bit a bit.

### 4.8 Arquitectura de `dsp_filter`

| Decisión | Alternativa elegida | Alternativa descartada | Motivo |
|---|---|---|---|
| MAC | Secuencial, 1 multiplicador | 40 multiplicadores en paralelo | Una muestra usa 50 de 1133 ciclos; el paralelo gastaría 40 bloques DSP sin ganancia audible |
| Estado | Registros, por etapa y por canal | RAM interna | Sin latencia extra; refleja el modelo uno a uno |
| Coeficientes | Acceso indirecto (`COEF_IDX`/`COEF_DATA`) | Un registro por coeficiente | 40 coeficientes en 8 direcciones; cargar un filtro son 80 escrituras |
| Punto fijo | Coeficientes Q3.15, estado de 24 bits, 2 bits de margen, realimentación del error | Q1.15 sin margen | Los ecualizadores necesitan ganancia > 1 y las etapas intermedias saturaban sin margen |
| Etapas | 8 en el mismo módulo | Un segundo módulo para el ecualizador de 5 bandas | Reutiliza la MAC y la FSM: +690 ALMs y ningún bloque DSP más |

Detalle: [especificación del módulo](../dsp/especificacion-modulo.md#2-decisiones-de-diseño) y
[modelo en punto fijo](../dsp/modelo-punto-fijo.md).

### 4.9 Displays de 7 segmentos

| Alternativa | Evaluación |
|---|---|
| ✔ Módulo propio `hex_ctrl`: el software escribe minutos, segundos y canción en binario; el hardware convierte a decimal y a segmentos | Cumple "manejo directo de los displays" en hardware; el ARM escribe 2 registros por segundo |
| 6 PIO y conversión en software | Seis componentes y la conversión decimal en el ARM |

### 4.10 Pantalla externa

| Alternativa | Evaluación |
|---|---|
| ✔ Controlador VGA de texto propio (`vga_texto`): 80 × 30 caracteres, fuente en ROM, 16 colores | El software escribe solo celdas (2 bytes por carácter); 8 bloques M10K; sin framebuffer ni DMA |
| IP de video del University Program (pixel buffer + character buffer) | Más componentes y memoria para el framebuffer; el texto se dibuja igual en software |
| LCD o TFT externa | La placa no trae; hardware adicional |

### 4.11 Volumen, tiempo y control de reproducción

| Función | Elegido | Alternativa | Motivo |
|---|---|---|---|
| Volumen | Software: muestra × factor Q15 desde el ADC | Multiplicador en hardware antes del IP de audio | Una multiplicación por muestra en el ARM; otro multiplicador en la FPGA no aportaría nada |
| Control temporal | Contador en software de las muestras enviadas al codec | Timer de hardware | El codec ya es un reloj exacto de 44 100 muestras/s; un timer sería un componente más |
| Control de reproducción | Máquina de estados en software (`player.c`) | FSM en hardware | Depende de la SD y de los metadatos, que están en el ARM |
| Botones | PIO con *edge capture* e interrupción al GIC | Sondeo | Lo exige el enunciado; no se pierde una pulsación corta |
| Audio hacia el codec | Audio Core por interrupción + cola de 2048 pares | Sondeo del FIFO | La cola cubre las lecturas de la SD sin cortes y mantiene el cambio de filtro < 100 ms |

### 4.12 Créditos extra

| Extra | Decisión | Motivo |
|---|---|---|
| Ecualizador de 5 bandas | 5 biquads *peaking* más en `dsp_filter` (etapas 3-7), con SW2-SW7 | Reutiliza el núcleo; sin multiplicadores nuevos |
| Audio por Bluetooth | UART propio (`bt_uart`) con FIFO RX de 8 KiB + HC-06; audio G.711 μ-law de 8 kHz | El enlace de 115,2 kbit/s no alcanza para PCM de 16 bits; μ-law de 8 bits a 8 kHz usa unos 85 kbit/s con el protocolo. La FIFO grande absorbe las ráfagas del enlace sin que el ARM tenga que atender cada byte |

### 4.13 Consola de depuración (`jtag_uart_0`)

El enunciado no admite componentes sin una función justificada. La JTAG UART no implementa una
función del reproductor: es el instrumento de prueba y medición del sistema durante el desarrollo
y la verificación, y se dejó en el diseño final por tres razones.

1. **Mide requisitos.** Por la consola el firmware reporta el tiempo de cada cambio de filtro
   (muestras en cola y vuelta del lazo, convertidas a milisegundos y marcadas `< 100 ms` o
   `>= 100 ms`). De ahí salen los 95,8 ms y ~49 ms de la latencia de filtro (RF-10).
2. **Diagnostica la SD y los archivos.** Al arrancar imprime el estado de cada periférico, el
   resultado de la inicialización de la SD y de FAT32 con su código de error, la lista de
   canciones encontradas y, por cada canción, los metadatos, la frecuencia, la duración y dónde
   empiezan los datos. Es la evidencia de RS-01 y RS-03 en la lista de cumplimiento del
   [documento de software](software.md#7-lista-de-cumplimiento).
3. **No estorba en la operación normal.** El driver no bloquea: si nadie tiene la consola
   abierta, la primera espera agotada lo pasa a modo "sin consola" y desde ahí descarta los
   caracteres sin esperar. El arranque autónomo desde la SD y la reproducción no dependen de
   ella.

| Alternativa | Costo | Evaluación |
|---|---|---|
| ✔ JTAG UART (IP de Platform Designer) | 57,6 ALMs (1,4 % del sistema), 2 M10K, 0,61 mW estimados | Usa el mismo cable USB-Blaster con el que se programa la FPGA y se carga el programa por JTAG; funciona sin preloader |
| UART0 del HPS | 0 en la FPGA | Necesita que el preloader configure sus pines y su reloj, que no corre al cargar por JTAG; requiere un segundo cable USB-serie |
| Sin consola (solo LEDs y VGA) | 0 | Se pierden la medición de latencias y el diagnóstico de la SD; la VGA depende de que el resto del sistema ya funcione |
| Quitarla solo en la versión final | 57,6 ALMs menos | Una versión de entrega distinta de la verificada, sin forma de volver a medir en la placa |

---

## 5. Partición hardware/software resultante

```mermaid
flowchart LR
    subgraph SW["Software (ARM, bare metal)"]
        S1["SD/MMC + FAT32"]
        S2["WAV, metadatos, remuestreo"]
        S3["Reproductor (FSM), tiempo"]
        S4["Selección de filtros<br/>y coeficientes"]
        S5["Volumen"]
        S6["Interfaz: HEX, LEDs, VGA, consola"]
        S7["Protocolo Bluetooth, μ-law"]
    end
    subgraph HW["Hardware (FPGA)"]
        H1["dsp_filter<br/>8 biquads (propio)"]
        H2["hex_ctrl<br/>binario → 7 segmentos (propio)"]
        H3["vga_texto<br/>texto → video (propio)"]
        H4["bt_uart<br/>UART + FIFO 8 KiB (propio)"]
        H5["Audio Core + Audio Clock + av_config"]
        H6["PIO keys (IRQ), switches, leds; ADC"]
    end
    S4 <--> H1
    S6 --> H2 & H3
    S7 <--> H4
    S3 --> H5
    H6 --> S3
```

| Función | Dónde | Por qué |
|---|---|---|
| Lectura de la SD, FAT32, WAV, metadatos | SW | Obligatorio; solo el HPS ve la SD |
| Filtros y ecualizador | HW propio | Tiempo fijo por muestra, ARM libre, un núcleo para todos |
| Selección de filtro y carga de coeficientes | SW | Ocurre pocas veces; las tablas salen del modelo en Python |
| 7 segmentos | HW propio | Obligatorio; conversión a decimal en hardware |
| Pantalla | HW propio (video) + SW (contenido) | El hardware genera la señal; el software solo escribe texto |
| Audio al codec | HW (IP) + SW (cola) | Obligatorio por la FPGA; la cola en software amortigua la SD |
| Volumen, tiempo, control de reproducción | SW | Baratos en el ARM; no justifican hardware |
| Bluetooth | HW propio (UART) + SW (protocolo) | El hardware absorbe las ráfagas; el protocolo es lógica |
| Consola de depuración | HW (IP JTAG UART) + SW (mensajes) | Medición de latencias y diagnóstico; no bloquea sin consola ([4.13](#413-consola-de-depuración-jtag_uart_0)) |

El efecto de esta partición en los recursos se analiza en
[`recursos-potencia.md`](recursos-potencia.md).

---

## 6. Verificación

Cada nivel se verifica contra el anterior, empezando por un modelo de referencia:

```mermaid
flowchart LR
    M["Modelo Python<br/>flotante"] --> P["Modelo bit-exacto<br/>punto fijo"]
    P --> V["Vectores de prueba<br/>dsp/vectors/"]
    V --> Q["RTL en simulación<br/>Questa y cocotb"]
    P --> C["Tablas C generadas<br/>coeficientes_dsp.h"]
    C --> PC["filtros.c en la PC<br/>tests/filtros-pc/"]
    Q --> PL["Placa<br/>tests/hex-dsp/"]
    PC --> PL
    PL --> R["Reproductor completo"]
```

| Nivel | Qué se verifica | Resultado |
|---|---|---|
| Modelo (pytest, CI) | Filtros estables, respuesta en frecuencia, punto fijo | Todas las pruebas en verde |
| RTL de `dsp_filter` | 16 casos en Questa y 39 pruebas de cocotb contra el modelo bit-exacto | 39/39; se rompió el RTL a propósito para comprobar que las pruebas detectan errores |
| RTL de `hex_ctrl` | 8 casos en Questa | OK |
| `filtros.c` en la PC | 22 casos con el hardware falso | 22/22 |
| Placa | `dsp_filter` bit a bit con los vectores del modelo, `hex_ctrl`, botones, ADC, audio | Iguales al modelo |
| Sistema | Requisitos del enunciado | [Lista de cumplimiento](software.md#7-lista-de-cumplimiento) |

El CI de GitHub corre en cada push el formato de los commits, el lint de todo el HDL propio con
Verilator, la compilación del firmware, la prueba de `filtros.c` y las pruebas del modelo DSP.
