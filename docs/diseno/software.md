# Documento de diseño de software

Software del ARM Cortex-A9 (HPS) del reproductor: requisitos, arquitectura, API de cada módulo,
gestión de memoria y lista de cumplimiento. El código está en
[`Reproductor/sw/`](../../Reproductor/sw/); cómo compilarlo y cargarlo, en
[`Reproductor/sw/README.md`](../../Reproductor/sw/README.md).

---

## 1. Requisitos de software

### 1.1 Del enunciado (solo software)

| ID | Requisito |
|---|---|
| RS-01 | Control de almacenamiento: acceso y manejo de los archivos de audio de la tarjeta SD mediante el HPS |
| RS-02 | Sistema de interrupciones para los botones de control (play/pausa, siguiente, anterior) |
| RS-03 | Parseo de metadatos: título, artista, álbum y duración desde los archivos de audio |
| RS-04 | Interfaz de usuario: control y coordinación de todas las funcionalidades del sistema |
| RS-05 | Gestión de memoria: optimización del mapa de memoria y manejo eficiente de recursos |
| RS-06 | En el HPS, sistema operativo mínimo sin visualización ni interacción directa con el SO |
| RS-07 | Acceso directo al hardware, minimizando bibliotecas de abstracción (HAL) |

### 1.2 Funcionales que resuelve el software

| ID | Requisito |
|---|---|
| RF-01 | Al menos 10 canciones en la SD |
| RF-02 | WAV de 16 bits a 8, 16 y 44,1 kHz |
| RF-03 | Navegación anterior/siguiente con reproducción continua |
| RF-04 | Play, pausa, stop, anterior y siguiente con los botones de la placa |
| RF-05 | Indicación del estado (reproduciendo, pausado, detenido) |
| RF-06 | Tiempo transcurrido MM:SS en los 7 segmentos |
| RF-07 | Metadatos, número de canción / total y filtro activo en una pantalla externa |
| RF-08 | Selección de filtros con switches en tiempo real; bypass sin distorsión |
| RF-09 | Volumen con un potenciómetro en el ADC |
| RF-10 | Cambio de filtro < 100 ms; respuesta a botones < 200 ms; cambio de canción < 2 s |
| RF-11 | Operativo en < 10 s tras el reset; reproducción sin interrupciones ni reinicios |

### 1.3 Créditos extra implementados

| ID | Requisito |
|---|---|
| RX-01 | Ecualizador de 5 bandas en tiempo real (SW2-SW7), en el hardware DSP propio |
| RX-02 | Recepción de audio por Bluetooth (HC-06 + UART propio), con SW9 |

### 1.4 Restricciones de la plataforma

- La microSD está cableada solo al HPS, así que el ARM es obligatorio.
- El programa corre en la OCRAM: 64 KB en `0xFFFF0000`, sin caché de datos ni MMU.
- No hay biblioteca de C (`-nostdlib -ffreestanding`): solo `mem.c` con `memset`, `memcpy`,
  `memmove` y `memcmp`.
- Placa del grupo: DE1-SoC rev. F/G, con ADC LTC2308 (no AD7928). El IP *ADC Controller for
  DE-series Boards* y su mapa de registros son los mismos.

---

## 2. Arquitectura

### 2.1 Capas

```mermaid
flowchart TB
    subgraph APP["main.c — lazo principal"]
        MAIN["inicialización y lazo"]
    end
    subgraph REP["reproductor/ — lógica"]
        PLAYER["player<br/>estados, canción, tiempo"]
        FIL["filtros<br/>SW → coeficientes"]
        VOL["volumen"]
        UI["ui<br/>HEX, LEDs, consola"]
        PAN["pantalla<br/>VGA"]
        FAT["fat<br/>FAT32, MUSIC"]
        WAV["wav<br/>formato y LIST/INFO"]
        RS["remuestreo<br/>→ 44,1 kHz"]
        TONO["tono<br/>respaldo"]
    end
    subgraph DRV["drivers/ — un módulo por periférico"]
        HPS["hps"]
        GIC["gic"]
        KEYS["keys"]
        AUD["audio"]
        SDMMC["sdmmc"]
        DSP["dsp"]
        HEX["hex"]
        VGA["vga"]
        BT["bt_uart"]
        ADC["adc"]
        OTROS["leds, switches, jtag_uart"]
    end
    subgraph ARR["arranque/"]
        START["start.S + ocram.ld"]
    end
    START --> MAIN
    MAIN --> PLAYER & FIL & VOL & UI
    PLAYER --> FAT & WAV & RS & TONO & AUD & BT
    FAT --> SDMMC
    WAV --> FAT
    FIL --> DSP
    VOL --> ADC
    UI --> HEX & PAN & OTROS
    PAN --> VGA
    MAIN --> GIC & KEYS & HPS
```

| Capa | Responsabilidad | Regla |
|---|---|---|
| `arranque/` | Vectores, pilas, `.bss`, mapa de memoria; script de U-Boot | Solo ensamblador y linker script |
| `drivers/` | Acceso a registros de un periférico | Únicos que tocan direcciones (todas en `include/hw.h`); no conocen al reproductor |
| `reproductor/` | Lógica del reproductor | Usan los drivers por su API; no acceden a registros |
| `main.c` | Inicializa todo y corre el lazo | Une entradas, audio y salidas |

### 2.2 Inicialización

`start.S` (vectores en VBAR, watchdog del BootROM, pilas IRQ y SVC, caché de instrucciones y
predicción de saltos, `.bss` en cero) → `main()`:

1. `hps_iniciar()`: PLL a 800 MHz (CPU) y 200/100 MHz (L3/L4), puentes HPS→FPGA fuera de reset.
2. `gic_iniciar()`, `keys_iniciar()`, `audio_iniciar()`, `adc_iniciar()`, `ui_iniciar()`,
   `filtros_iniciar()`, `bt_uart_iniciar()`.
3. Revisa que respondan `hex_ctrl` (ID `0x4E58`) y `dsp_filter` (ID y versión).
4. `sdmmc_iniciar()` → `fat_montar()`: busca la partición `MUSIC` y lista los `.wav` de la raíz.
5. `player_iniciar(n)` con las canciones encontradas (o 10 tonos de prueba si no hay) y habilita
   las interrupciones.

### 2.3 Lazo principal e interrupciones

Todo el trabajo pesado (leer la SD, decodificar, filtrar, actualizar pantallas) está en el lazo
principal. Las interrupciones solo mueven datos o anotan eventos, para que sean cortas.

| Interrupción | GIC ID | Manejador | Qué hace |
|---|---|---|---|
| Audio Core (FIFO de salida con espacio) | 72 | `audio.c` | Pasa muestras de la cola de software (2048 pares estéreo, ~46 ms) al FIFO del codec; si la cola se vacía, manda silencio |
| `keys` (flanco de un botón) | 73 | `keys.c` | Lee y limpia el *edge capture* y acumula el evento para el lazo |
| `bt_uart` (nivel de RX ≥ umbral) | 74 | `bt_uart.c` | Saca los bytes del FIFO de hardware a un búfer circular |

Cada vuelta del lazo:

1. **Entradas:** switches (fuente Bluetooth con SW9, eco con SW8), eventos de botones y del
   cliente Bluetooth → `player_eventos()`; `filtros_actualizar(sw)`; volumen desde el ADC.
2. **Audio:** mientras la cola tenga espacio, pide un par estéreo a `player_muestra()` (de la SD,
   del Bluetooth o del tono), lo pasa por `filtros_procesar()` (hardware `dsp_filter`) y
   `volumen_aplicar()` y lo encola con `audio_escribir()`.
3. **Salidas:** `ui_actualizar()` (7 segmentos, LEDs, consola y VGA; solo redibuja lo que cambió).

### 2.4 Recorrido de una muestra

```mermaid
flowchart LR
    SD[("microSD")] -->|"bloques de 512 B<br/>sdmmc"| FAT["fat<br/>cadena de clusters"]
    FAT --> WAV["wav<br/>PCM 16 bits"]
    WAV --> RS["remuestreo<br/>→ 44,1 kHz, mono → estéreo"]
    BT(["HC-06"]) -->|"μ-law 8 kHz<br/>bt_uart"| RS
    RS --> FIL["filtros<br/>dsp_filter (FPGA)"]
    FIL --> VOL["volumen<br/>× factor Q15"]
    VOL --> COLA["cola de audio<br/>2048 pares"]
    COLA -->|"IRQ 72"| FIFO["FIFO del Audio Core"]
    FIFO --> CODEC["WM8731 → Line Out"]
```

### 2.5 Máquina de estados del reproductor (`player.c`)

```mermaid
stateDiagram-v2
    [*] --> Detenido
    Detenido --> Reproduciendo: KEY0
    Reproduciendo --> Pausado: KEY0
    Pausado --> Reproduciendo: KEY0
    Reproduciendo --> Detenido: KEY1 (vuelve al inicio)
    Pausado --> Detenido: KEY1
    Reproduciendo --> Reproduciendo: KEY2/KEY3 o fin de canción (abre la anterior/siguiente)
    Pausado --> Pausado: KEY2/KEY3 (cambia de canción)
    Detenido --> Detenido: KEY2/KEY3 (cambia de canción)
```

La lista es circular: KEY3 en la última canción vuelve a la primera y KEY2 en la primera va a la
última. Con SW9 (fuente Bluetooth) los botones se ignoran: el cliente de la PC controla el flujo
y la placa le devuelve el estado.

El tiempo transcurrido se cuenta en software a partir de las muestras ya reproducidas
(`player_muestra_enviada()`), así que usa como base de tiempo el reloj real del codec
(44 100 muestras por segundo) y no necesita un timer de hardware.

---

## 3. API

Todas las funciones son C11 sin estado dinámico (no hay `malloc`): cada módulo guarda su estado
en variables estáticas.

### 3.1 Drivers (`Reproductor/sw/drivers/`)

| Módulo | Función | Descripción |
|---|---|---|
| `hps` | `void hps_iniciar(void)` | Relojes, watchdog y puentes HPS→FPGA (L3 remap) |
| | `int hps_relojes(void)` | Programa el PLL principal (idempotente si ya lo hizo el SPL) |
| | `uint32_t hps_mhz(void)` | 800 si el PLL quedó programado, 25 si no |
| `gic` | `void gic_iniciar(void)` | Configura distribuidor e interfaz de CPU; cierra interrupciones que hayan quedado activas |
| | `int gic_registrar(uint32_t id, gic_manejador_t m)` | Asocia un manejador a un ID, lo configura por nivel y lo habilita |
| | `void irq_despachar(void)` | Llamado desde el vector IRQ: lee el ID, llama al manejador y cierra la interrupción |
| | `irq_habilitar()`, `irq_deshabilitar()` | `cpsie i` / `cpsid i` |
| `keys` | `void keys_iniciar(void)` | Interrupción por flanco de KEY[3:0] (ID 73) |
| | `uint32_t keys_eventos(void)` | Devuelve y borra los eventos acumulados (`KEY_PLAY_PAUSA`, `KEY_STOP`, `KEY_ANTERIOR`, `KEY_SIGUIENTE`) |
| `audio` | `void audio_iniciar(void)` | Vacía los FIFOs y habilita la interrupción de escritura (ID 72) |
| | `uint32_t audio_espacio(void)` | Pares libres en la cola de software |
| | `void audio_escribir(int16_t izq, int16_t der)` | Encola un par estéreo |
| | `void audio_vaciar(void)` | Descarta la cola (stop, cambio de canción) |
| | `uint32_t audio_al_codec(void)` | Muestras ya entregadas al codec: reloj de 44 100/s para medir tiempos |
| `sdmmc` | `int sdmmc_iniciar(void)` | Inicializa la tarjeta (CMD0, CMD8, ACMD41, CMD2, CMD3, CMD7, ACMD6); bus de 4 bits con respaldo a 1 bit |
| | `int sdmmc_leer(uint32_t lba, uint32_t bloques, void *dst)` | Lee bloques de 512 B por sondeo del FIFO |
| | `const char *sdmmc_error(int codigo)` | Texto de un código `SDMMC_E_*` |
| `dsp` | `int dsp_iniciar(void)` | 0 si `dsp_filter` responde con el ID `0xD5F1` y la versión esperada |
| | `void dsp_habilitar(bool filtrar)` | `false` = bypass |
| | `void dsp_cargar_coeficientes(const int32_t c[40])` | Carga los 40 coeficientes Q3.15 (8 etapas × 5); borra el estado |
| | `int16_t dsp_procesar(int16_t x, int canal)` | Procesa una muestra del canal 0 o 1 y espera `LISTO` |
| | `bool dsp_saturo(void)` | Alguna etapa o la salida saturó desde la última carga |
| `hex` | `void hex_encender(bool tiempo, bool cancion)` | Enciende HEX3-0 y/o HEX5-4 |
| | `void hex_tiempo(uint32_t segundos)` | Escribe minutos y segundos en binario; el hardware los muestra como MM:SS |
| | `void hex_cancion(uint32_t n)` | Número de canción (0-99) en HEX5-4 |
| `vga` | `int vga_iniciar(void)` | 0 si `vga_texto` responde (ID `0x5647`) |
| | `void vga_celda(int col, int fila, uint8_t cod, uint8_t color)` | Escribe una celda solo si cambió (copia en memoria) |
| | `int vga_texto(int col, int fila, const char *s, uint8_t color, int ancho)` | Texto UTF-8/Latin-1 recortado o rellenado a `ancho` |
| `adc` | `void adc_iniciar(void)` / `uint16_t adc_leer(unsigned canal)` | Conversión continua; lectura de 12 bits |
| `bt_uart` | `void bt_uart_iniciar(void)` | 115200 bit/s, umbral de IRQ, búferes |
| | `void bt_uart_procesar(void)` | Busca tramas, valida CRC8 y guarda audio, metadatos y eventos |
| | `uint32_t bt_uart_eventos(void)` | Eventos del cliente (inicio de stream, sincronización) para `player_eventos()` |
| | `int bt_uart_leer_muestra(int16_t *m)` | Siguiente muestra (μ-law → PCM 16 bits) |
| | `void bt_uart_enviar_estado(...)` | Devuelve estado, canción y tiempo al cliente |
| `leds`, `switches` | `leds_escribir(v)`, `switches_leer()` | PIO de 10 bits |
| `jtag_uart` | `uart_puts`, `uart_putu`, `uart_puthex` | Consola de depuración; si nadie lee, descarta sin esperar |

### 3.2 Reproductor (`Reproductor/sw/reproductor/`)

| Módulo | Función | Descripción |
|---|---|---|
| `fat` | `int fat_montar(void)` | Lee el MBR, elige la FAT32 con etiqueta `MUSIC` (o la única FAT32) y lista los `.wav` de la raíz (hasta 32) |
| | `int fat_contar_wav(void)`, `const char *fat_nombre_wav(int i)` | Cantidad y nombre (largo si existe) |
| | `int fat_abrir_wav(int i, fat_archivo_t *a)` | Abre un archivo por índice |
| | `int fat_leer(fat_archivo_t *a, void *dst, uint32_t n)` | Lee siguiendo la cadena de clusters |
| | `int fat_buscar(fat_archivo_t *a, uint32_t pos)` | Mueve la posición de lectura |
| `wav` | `int wav_abrir(fat_archivo_t *a, wav_info_t *info)` | Valida `RIFF/WAVE` y `fmt ` (PCM 16 bits, mono o estéreo), lee `LIST/INFO` (`INAM`, `IART`, `IPRD`) antes o después de `data` y calcula la duración |
| `remuestreo` | `remuestreo_iniciar(r, fs)`, `remuestreo_entrada(...)`, `remuestreo_salida(...)` | Interpolación lineal de 4-48 kHz a 44,1 kHz |
| `player` | `void player_iniciar(uint32_t total)` | Canciones de la SD o tonos de prueba |
| | `void player_eventos(uint32_t ev)` | Aplica los botones (máquina de estados de la sección 2.5) |
| | `int player_muestra(int16_t *izq, int16_t *der)` | Siguiente par estéreo a 44,1 kHz; al terminar una canción abre la siguiente |
| | `player_estado()`, `player_cancion()`, `player_total()`, `player_segundos()`, `player_wav()`, `player_titulo()` | Consultas para la interfaz |
| | `void player_fuente_bt(int activo)` | Cambia entre la SD y el Bluetooth |
| `filtros` | `void filtros_actualizar(uint32_t sw)` | Si cambiaron SW[1:0] o SW2-SW7, arma y carga los 40 coeficientes y mide el tiempo de cambio |
| | `int16_t filtros_procesar(int16_t x, int canal)` | Pasa la muestra por `dsp_filter`, o la devuelve igual en bypass |
| | `filtros_actual()`, `filtros_bandas()`, `filtros_nombre()`, `filtros_medicion()` | Consultas para la interfaz |
| `volumen` | `void volumen_desde_adc(uint16_t lectura)` | Factor Q15 lineal: 3300 cuentas (3,3 V) = 1,0 |
| | `int16_t volumen_aplicar(int16_t x)` | `x · factor >> 15` |
| `ui` | `void ui_actualizar(void)` | HEX (MM:SS y canción), LEDs (filtro, bandas, reproduciendo, Bluetooth), consola y `pantalla` |
| `pantalla` | `void pantalla_actualizar(void)` | Dibuja en el VGA título, artista, álbum, archivo, formato, canción N de M, estado, tiempo con barra, volumen, filtro, bandas y lista de canciones |
| `tono` | `int16_t tono_siguiente(void)` | Tono de prueba cuando no hay SD |

Los códigos de error de `sdmmc`, `fat` y `wav` son negativos y cada módulo tiene una función
`*_error()` que los traduce a texto para la consola.

### 3.3 Bibliotecas

No se usa ninguna biblioteca: ni HAL, ni biblioteca de C, ni FatFs. Todo acceso al hardware es
por punteros `volatile` a las direcciones de `include/hw.h`. Las únicas funciones de soporte son
las cuatro de `mem.c`, que GCC puede llamar por su cuenta al copiar estructuras.

---

## 4. Gestión de memoria

### 4.1 Mapa de memoria del ARM

| Región | Dirección | Uso |
|---|---|---|
| OCRAM | `0xFFFF_0000` – `0xFFFF_FFFF` (64 KB) | Código, datos y pilas del firmware |
| Puente lightweight HPS→FPGA | `0xFF20_0000` + offset | Periféricos de la FPGA ([mapa](../README.md#3-hardware-estado-de-cada-módulo)) |
| SD/MMC del HPS | `0xFF70_4000` | Controlador de la microSD |
| GIC | `0xFFFE_D000` (distribuidor), `0xFFFE_C100` (CPU) | Interrupciones |
| DDR3 | `0x0000_0000` (1 GB) | Solo la usa U-Boot como área de carga en el arranque desde la SD |

### 4.2 Distribución de la OCRAM

```
0xFFFF0000  .vectors .text .rodata .data .bss     (crece hacia arriba)
     ...    libre (el linker exige al menos 3 KiB)
tope - 3 KB pila SVC (2 KB, crece hacia abajo)
tope - 1 KB pila IRQ (1 KB)
0xFFFFFFF8  tope (alineado a 8 bytes)
```

`ocram.ld` detiene el build si la imagen y las pilas se solapan o si quedan menos de 3 KiB
libres entre ellas; `make test-ocram-guard` comprueba esos límites. `make sw` imprime un reporte
con BSS, pilas y crecimiento disponible.

### 4.3 Búferes principales

| Búfer | Módulo | Tamaño | Por qué ese tamaño |
|---|---|---|---|
| Cola de audio | `audio.c` | 2048 pares × 4 B = 8 KiB | ~46 ms: cubre una lectura de la SD sin cortes y fija el tiempo de cambio de filtro (~49 ms en el peor caso). Era de 4096; se redujo para dejar espacio al búfer del Bluetooth |
| Audio Bluetooth (μ-law) | `bt_uart.c` | 8 KiB | ~1 s a 8 kHz; se guarda comprimido (1 B por muestra) y se expande al consumirlo |
| Copia de la pantalla | `vga.c` | 2400 celdas × 2 B ≈ 4,7 KiB | Escribir en la FPGA solo lo que cambió |
| Lista de canciones | `fat.c` | 32 × 56 B ≈ 1,8 KiB | Nombre y primer cluster de cada `.wav` |
| Bloques de la SD | `fat.c`, `player.c` | 3 × 512 B | Un bloque de datos, uno de la FAT y uno de lectura: nunca se carga un archivo entero |

Decisiones que ahorran memoria: leer la SD bloque a bloque, guardar el audio Bluetooth
comprimido, no usar `malloc` ni biblioteca de C, y dejar los coeficientes de los filtros como
tablas `const` (en `coeficientes_dsp.h`, generadas desde el modelo en Python).

### 4.4 Ajustes por correr sin MMU

- `-mno-unaligned-access`: sin MMU la memoria es *strongly-ordered* y un acceso desalineado da
  *data abort*.
- Solo se enciende la caché de instrucciones; los datos van directo a la OCRAM y a los
  periféricos, así no hace falta limpiar la caché antes de escribir a la FPGA.

---

## 5. Arranque

| Modo | Cadena | Uso |
|---|---|---|
| JTAG | `make load`: programa la FPGA, gdb carga el ELF en la OCRAM y salta a `_start` | Desarrollo y depuración |
| Autónomo | BootROM → SPL (partición `LOADER`) → U-Boot → `boot.scr` → `fpga load` del RBF → copia `reproductor.bin` a la OCRAM → `go 0xFFFF0000` | Entrega: sin PC |

Detalle, decisiones y pruebas: [`Reproductor/ARRANQUE_SD.md`](../../Reproductor/ARRANQUE_SD.md).

---

## 6. Pruebas del software

| Prueba | Qué cubre | Dónde corre |
|---|---|---|
| [`tests/filtros-pc/`](../../tests/filtros-pc/README.md) | `filtros.c` con `dsp_filter` y audio falsos: 22 casos (carga de coeficientes, bypass, canales, bandas, medición) | PC y CI |
| `make test-fat-music` | Selección de la partición `MUSIC` sobre la imagen de la SD | PC |
| `make test-ocram-guard` | Límites de memoria del linker | PC |
| `sw/tests/fat_montar_host.c` | `fat.c`, `wav.c` y `remuestreo.c` contra una imagen FAT32 de prueba (nombre largo, archivo fragmentado, `LIST` antes y después de `data`, 8/16/44,1 kHz) | PC |
| `sw/tests/test_mulaw.py` | Decodificación μ-law igual a la del cliente | PC |
| `make sw` en el CI | Compila sin warnings y valida OCRAM y BIN | GitHub Actions |
| [`tests/io-adc/`](../../tests/io-adc/README.md), [`tests/inc2-audio/`](../../tests/inc2-audio/README.md), [`tests/hex-dsp/`](../../tests/hex-dsp/README.md) | Drivers de botones, switches, ADC, audio, `hex_ctrl` y `dsp_filter` | Placa |

---

## 7. Lista de cumplimiento

| ID | Requisito | Cómo se cumple | Evidencia | Estado |
|---|---|---|---|---|
| RS-01 | SD mediante el HPS | `sdmmc.c` (controlador SD/MMC del HPS) + `fat.c` | Consola al arrancar; `make test-fat-music` | Cumple |
| RS-02 | Botones por interrupción | PIO `keys` con *edge capture* → `f2h_irq0[1]` → GIC 73 → `keys.c` | `tests/io-adc/` | Cumple |
| RS-03 | Metadatos | `wav.c`: `LIST/INFO` y duración desde `data` | Consola y VGA | Cumple |
| RS-04 | Interfaz de usuario | `player`, `ui`, `pantalla` en el lazo principal | Demostración | Cumple |
| RS-05 | Gestión de memoria | Todo en OCRAM, búferes dimensionados, guardas del linker | Sección 4; `make test-ocram-guard` | Cumple |
| RS-06 | SO mínimo en el HPS | Bare metal: sin SO, sin consola de usuario | Sección 5 | Cumple |
| RS-07 | Sin HAL | Registros por punteros; sin bibliotecas | Sección 3.3 | Cumple |
| RF-01 | ≥ 10 canciones | Hasta 32 `.wav` en `MUSIC` | SD de la demostración | Cumple |
| RF-02 | WAV 8/16/44,1 kHz | `wav.c` + `remuestreo.c` (4-48 kHz) | `fat_montar_host.c`; demostración | Cumple |
| RF-03 | Navegación y reproducción continua | `player.c` abre la siguiente al terminar | Demostración | Cumple |
| RF-04 | Controles | KEY0 play/pausa, KEY1 stop, KEY2 anterior, KEY3 siguiente | Demostración | Cumple |
| RF-05 | Estado visible | LEDR8, VGA y consola | Demostración | Cumple |
| RF-06 | MM:SS en 7 segmentos | `hex.c` escribe binario; `hex_ctrl` convierte | `tests/hex-dsp/` | Cumple |
| RF-07 | Pantalla externa | `pantalla.c` sobre `vga_texto` | Fotos del VGA | Cumple |
| RF-08 | Filtros por switches; bypass sin distorsión | `filtros.c` + `dsp_filter`; en bypass la salida es igual a la entrada | [`integracion-soc.md`](../dsp/integracion-soc.md) | Cumple |
| RF-09 | Volumen por ADC | `volumen.c` (lineal) | Demostración | Cumple |
| RF-10 | Latencias | Cambio de filtro: 95,8 ms medidos con la cola de 4096; con la cola actual de 2048, ~49 ms en el peor caso. Botones y cambio de canción: el lazo atiende los eventos en cada vuelta | [`integracion-soc.md`](../dsp/integracion-soc.md), [herramientas 3.4](herramientas.md#34-tiempo-de-cambio-de-filtro) | Cumple |
| RF-11 | Arranque < 10 s; estabilidad | Arranque autónomo desde la SD; arranques en frío repetidos sin PC | [`ARRANQUE_SD.md`](../../Reproductor/ARRANQUE_SD.md) | Cumple *(anotar el tiempo medido)* |
| RX-01 | Ecualizador de 5 bandas | `filtros.c` carga las bandas en las etapas 3-7 de `dsp_filter` | `tests/filtros-pc/` (22/22), simulación | Extra |
| RX-02 | Bluetooth | `bt_uart` + `bt_uart.c` + `ClienteBT/` | Demostración | Extra |
