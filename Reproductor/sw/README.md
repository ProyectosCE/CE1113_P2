# Software del reproductor (ARM Cortex-A9, bare metal)

Corre en el HPS sin sistema operativo, en la OCRAM (64 KB en `0xFFFF0000`). Se carga por JTAG
para desarrollar, o lo lanza U-Boot desde la microSD en el arranque autónomo
([`../ARRANQUE_SD.md`](../ARRANQUE_SD.md)). Acceso directo a registros, sin HAL. Todas las
direcciones están en `include/hw.h`; el nombre de la placa (`PLACA_NOMBRE`), en `include/placa.h`.

## Compilar, cargar y ver la consola

Desde `Reproductor/`:

```bash
make sw          # genera reproductor.elf y reproductor.bin; valida OCRAM
make gdbserver   # terminal 1: gdb-server del Cortex-A9 (se queda corriendo)
make consola     # terminal 2: consola JTAG UART
make load        # programa la FPGA, carga el programa y lo deja corriendo
make debug       # en vez de load: carga y abre gdb detenido en main
```

Requiere `gcc-arm-none-eabi`, `binutils-arm-none-eabi` y `gdb-multiarch`.

## Estructura

```
sw/
├── arranque/
│   ├── start.S            vectores, watchdog, VBAR, pilas IRQ/SVC, .bss, salto a main
│   ├── ocram.ld           mapa de memoria: código y datos en la OCRAM, pilas al final
│   ├── boot.cmd           script de U-Boot (boot.scr): carga el RBF y lanza reproductor.bin
│   ├── reporte_ocram.sh   reporte de uso de la OCRAM de make sw
│   └── verificar_bin.sh   verifica el BIN (entrada, rango de carga, tamaño, vector inicial)
├── include/               hw.h (direcciones e IDs de IRQ) y placa.h
├── drivers/               un módulo por periférico
├── reproductor/           lógica del reproductor
├── tests/                 pruebas en la PC (FAT, OCRAM, μ-law) y utilidades del HC-06
├── main.c                 inicialización y lazo principal
├── mem.c                  memset, memcpy, memmove y memcmp (no hay biblioteca de C)
└── cargar.gdb             script de make debug
```

### Drivers

| Módulo | Periférico | Estado |
|---|---|---|
| `hps` | Puentes HPS→FPGA, watchdog del BootROM | Listo |
| `gic` | Controlador de interrupciones: registro de manejadores y despacho | Listo |
| `jtag_uart` | Consola de depuración | Listo |
| `leds`, `switches` | PIO | Listo |
| `keys` | Botones por interrupción (GIC ID 73); entrega eventos al lazo principal | Listo |
| `adc` | LTC2308, conversión continua | Listo |
| `audio` | Audio Core por interrupción (GIC ID 72) con cola de 2048 muestras estéreo (unos 46 ms, `AUDIO_COLA`); si la cola se vacía manda silencio | Listo |
| `bt_uart` | UART 8N1 propio a 115200 bit/s: divisor programable, FIFO RX de 8 KiB en M10K, FIFO TX, IRQ 74 por umbral y tramas con CRC8 | Listo |
| `hex` | `hex_ctrl_0` | Listo |
| `dsp` | `dsp_filter_0` (versión `0x03`, 8 etapas): habilitar, cargar los 40 coeficientes Q3.15, procesar una muestra de un canal, leer SATURO | Listo |
| `vga` | `vga_texto_0`: celdas de 80x30 con copia en memoria (solo escribe lo que cambia), texto UTF-8/Latin-1 | Listo |
| `sdmmc` | Controlador SD/MMC del HPS: inicialización (CMD0/8, ACMD41, CMD2/3/7, ACMD6) y lectura de sectores por sondeo; bus de 4 bits con respaldo a 1 bit | Listo (solo lectura) |

### Reproductor

| Módulo | Función | Estado |
|---|---|---|
| `player` | Estados (detenido, reproduciendo, pausado), controles (`KEY0`: play/pausa, `KEY1`: stop, `KEY2`: anterior, `KEY3`: siguiente), abre el WAV de la canción actual y entrega sus muestras remuestreadas a 44.1 kHz (`player_muestra`), tiempo transcurrido y avance automático al terminar | Listo |
| `filtros` | Selección con `SW[1:0]` (`00`: bypass, `01`: pasa-altos 800 Hz, `10`: pasa-banda 300-3000 Hz, `11`: ecualizador 3 bandas) y ecualizador de 5 bandas con SW2 (encendido) y SW3-SW7 (bandas de 100 Hz a 10 kHz, −12 dB): al cambiar arma y carga los 40 coeficientes en `dsp_filter` (tablas de `coeficientes_dsp.h`, generadas desde el modelo) y procesa los dos canales; sin filtro ni bandas la muestra no pasa por el hardware. Mide el tiempo de cambio ([`docs/dsp/integracion-soc.md`](../../docs/dsp/integracion-soc.md)) | Listo |
| `volumen` | Factor de ganancia a partir del ADC | Básico (lineal); pendiente curva logarítmica |
| `ui` | HEX (MM:SS, canción), LEDs (filtro, bandas y estado), consola; llama a `pantalla` | Listo |
| `pantalla` | VGA: título, artista, álbum, archivo y formato; canción N de M; estado; tiempo con barra; volumen; filtro activo y bandas del ecualizador de 5 bandas; lista de canciones | Listo |
| `fat` | FAT32 de la SD: prefiere la partición etiquetada `MUSIC`, conserva tarjetas heredadas con una única FAT y lista los `.wav` de la raíz | Listo (solo raíz, nombres ASCII) |
| `wav` | Cabecera WAV (PCM 16 bits, mono/estéreo) y metadatos `LIST/INFO` (título, artista, álbum) antes o después de `data` | Listo |
| `remuestreo` | Cualquier frecuencia de 4 a 48 kHz → 44.1 kHz, interpolación lineal | Listo |
| `tono` | Tono de 441 Hz de prueba | Respaldo: suena solo si no hay SD o no tiene `.wav` |

### Streaming Bluetooth

Con SW9 activo, la placa abre un receptor G.711 μ-law mono de 8 kHz/8 bits. El cliente envía
bloques de 96 muestras cada 12 ms (unos 85 kbit/s incluyendo UART y protocolo), por debajo de
los 115,2 kbit/s del HC-06. La FIFO de hardware (8 KiB) absorbe hasta un segundo de ráfaga y el ARM
guarda hasta 8192 muestras comprimidas (~1 s); antes de sonar prellena 3072 muestras (~384 ms) y,
si la cola se vacía, vuelve a prellenar 384 (~48 ms). Play/Pause/Stop viajan como eventos independientes y el estado devuelto pausa o
reanuda el productor del cliente.

El periférico propio está en `0xFF206000`, usa `f2h_irq0[2]` (GIC 74) y expone divisor, umbral,
niveles y banderas de desborde. El HC-06 debe configurarse una vez a 115200 con
`sw/tests/configurar_hc06_115200.py` (`AT+BAUD8` en firmware linvor).

## Uso

| Acción | Resultado |
|---|---|
| Arranque | La consola muestra la placa, el estado de `hex_ctrl`, `dsp_filter`, la SD (bus, capacidad), FAT y la lista de `.wav` de la partición `MUSIC` (si no hay `.wav`, usa 10 tonos de prueba: `Fuente: TONOS`) |
| KEY0 | Play / pausa de la canción actual (o tono de prueba); el tiempo corre en HEX3–0 |
| KEY1 | Stop: vuelve al inicio de la canción, silencio y tiempo a 00:00 |
| KEY2 / KEY3 | Canción anterior / siguiente (de la SD o tonos de prueba), número en HEX5–4; la consola muestra título, artista, álbum y duración |
| SW[1:0] | Filtro: 0 bypass, 1 pasa-altos, 2 pasa-banda, 3 ecualizador (los tres en `dsp_filter`); se ve en LEDR[1:0] y en el VGA. La consola imprime una línea por cambio con el tiempo medido (requisito < 100 ms; peor caso calculado con la cola actual: ~49 ms) |
| Potenciómetro | Volumen |
| SW2, SW3–SW7 | Ecualizador de 5 bandas: SW2 lo enciende y SW3–SW7 encienden las bandas de 100 Hz, 400 Hz, 1,5 kHz, 4 kHz y 10 kHz (−12 dB cada una); se ve en LEDR2 (alguna banda activa), LEDR7–LEDR3 y en el VGA, y la consola imprime las bandas y el tiempo de cada cambio |
| SW9 | Fuente Bluetooth (ver *Streaming Bluetooth*) |
| SW8 con SW9 abajo | Modo eco del UART Bluetooth, para probar el enlace con el HC-06 |
| LEDR8 / LEDR9 | Reproduciendo / fuente Bluetooth activa (SW9) |

Cada cambio se informa en la consola.

## Pruebas en la PC

Desde `Reproductor/`:

```bash
make test-ocram-guard                         # límites de memoria del linker (ver Memoria)
make test-fat-music IMAGE=../build/sd-reproductor-de1-soc.img   # selección de la partición MUSIC
make test-bt-uart                             # testbench de bt_uart (Questa) y códec μ-law
```

La lógica de `filtros.c` se prueba aparte con `tests/filtros-pc/ejecutar.sh` (también en el CI).

## La tarjeta SD

- **Encienda la placa con la SD ya puesta.** El BootROM es el que configura el reloj y los
  pines del controlador; si la SD se mete después, `sdmmc_iniciar` falla.
- Con la imagen de `make sd`, los `.wav` van en la raíz de la partición `MUSIC`. También sirve una
  tarjeta con una sola partición FAT32 (formateada en la PC).
- FAT32 (lo normal en tarjetas de hasta 32 GB). Los `.wav` van en la raíz; las carpetas como
  `System Volume Information`, los archivos ocultos y los `._*` de macOS se ignoran.
- WAV PCM de 16 bits, mono o estéreo, de 4 a 48 kHz (se remuestrea a 44.1 kHz).
- Si la SD falla, la consola dice en qué paso (`sdmmc_error`) y el programa sigue con el tono.

`fat.c`, `wav.c` y `remuestreo.c` se probaron en la computadora contra una imagen FAT32 de
prueba (nombre largo, archivo fragmentado, `LIST` antes y después de `data`, 8/16/44.1 kHz):
los datos leídos son idénticos a los originales.

## Relojes, caché e interrupciones (sin preloader)

Al cargar por JTAG no corre ningún preloader, así que el firmware hace lo que él haría (en el
arranque desde la SD el SPL ya lo hizo y estos pasos son inocuos):

- `hps_iniciar()` → `hps_relojes()` programa el PLL principal: CPU a 800 MHz, L3/L4 a
  200/100 MHz. Sin esto todo el HPS corre con el oscilador de 25 MHz y no alcanza para leer la
  SD y reproducir. `h2f_user0` y el reloj de la SD se dejan en 25 MHz, como estaban.
- `start.S` enciende la caché de instrucciones y la predicción de saltos.
- `gic_iniciar()` cierra las interrupciones que hayan quedado activas: el GIC no se reinicia al
  volver a hacer `make load`, y si gdb detuvo el programa dentro de una interrupción, el audio
  y los botones quedaban bloqueados.
- El Makefile compila con `-mno-unaligned-access`: sin MMU la memoria es *strongly-ordered* y
  un acceso desalineado (gcc junta lecturas de bytes) da *data abort*.
- La consola por JTAG UART es lenta: imprimir mucho mientras suena vacía la cola de audio y se
  oyen pausas. Imprima solo en eventos (botones, cambio de canción).
- Sin consola abierta el programa funciona igual: `uart_putc` detecta que nadie lee el FIFO y
  descarta los caracteres sin esperar. Al abrir `make consola` vuelve a imprimir (lo anterior se
  pierde).

## Memoria

Con `make sw` se imprime el tamaño de las secciones y un reporte que incluye BSS, pilas y las
reservas que no aparecen en el tamaño del archivo binario. El detalle por símbolo queda en
`build/reproductor.map`.

El código y los datos crecen desde `0xFFFF0000`; las pilas IRQ (1 KB) y SVC (2 KB) crecen desde
el extremo superior de los 64 KB de OCRAM. El linker aplica dos protecciones:

1. nunca permite que la imagen y las pilas se solapen;
2. exige conservar al menos 3 KiB libres entre BSS y las pilas (`MARGEN_OCRAM` en `ocram.ld`).

El segundo límite avisa con anticipación cuándo revisar buffers o evaluar la migración a DDR3.
Puede verificarse sin afectar el firmware normal con:

```bash
make test-ocram-guard
```

La prueba calcula sus tamaños desde el ELF actual y comprueba tres fronteras: acepta exactamente
3 KiB libres, rechaza el siguiente crecimiento alineado y rechaza por separado un solapamiento
real con las pilas. Los buffers de lectura de SD y audio deben dimensionarse teniendo en cuenta
el campo `crecimiento disponible` del reporte, no únicamente `arm-none-eabi-size`.
