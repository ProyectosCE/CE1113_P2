# Integración de `dsp_filter` en el reproductor

Fases 7 y 8 del filtro DSP: el software del ARM usa `dsp_filter_0` para los tres filtros del
reproductor (pasa-altos, pasa-banda y ecualizador de 3 bandas) y para el ecualizador de 5 bandas
que va después de ellos, con los coeficientes calculados por el modelo de Python. Este documento
explica cómo se conectan las partes, cómo se verificó la integración y cuánto tarda el cambio de
filtro.

Las pruebas en la placa de las secciones 4 y 5 son de la Fase 7 (2026-11-29, DE10-Standard), con
la versión `0x02` del módulo (3 etapas, solo los filtros de SW[1:0]). La DE1-SoC usa el mismo
hardware y el mismo firmware (solo cambian los pines). El ecualizador de 5 bandas (versión `0x03`,
8 etapas) está en la sección 7.

---

## 1. Recorrido de una muestra

```mermaid
flowchart LR
    SD[("microSD")] --> WAV["wav.c + fat.c"]
    WAV --> RS["remuestreo.c<br/>a 44,1 kHz"]
    RS --> FL["filtros_procesar()<br/>canal 0 y canal 1"]
    FL -- "CTRL, DATA_IN,<br/>STATUS, DATA_OUT" --> DSP["dsp_filter_0<br/>(FPGA)"]
    DSP --> FL
    FL --> VOL["volumen"]
    VOL --> COLA["cola de audio<br/>4096 muestras"]
    COLA -- "IRQ del codec" --> COD["Audio Core<br/>FIFO de 128"]
    COD --> OUT(["Line Out"])
    SW(["SW[1:0], SW2-SW7"]) --> SEL["filtros_actualizar()"]
    SEL -- "COEF_IDX, COEF_DATA, EN" --> DSP
```

En cada vuelta del lazo de `main.c`:

1. `filtros_actualizar(switches)`: si cambió el filtro (SW[1:0]) o las bandas del ecualizador de
   5 bandas (SW2-SW7), configura `dsp_filter` (sección 7).
2. Llena los lugares libres de la cola de audio. Cada muestra estéreo pasa por
   `filtros_procesar(izq, 0)` y `filtros_procesar(der, 1)` y luego por el volumen.
3. `ui_actualizar()`: displays, LEDs, consola y VGA.

La interrupción del codec saca muestras de la cola y las escribe en el FIFO del Audio Core. Así,
leer la SD o actualizar la pantalla no corta el sonido.

## 2. Selección del filtro (`filtros.c`)

Con el ecualizador de 5 bandas apagado (SW2 abajo):

| SW[1:0] | Modo | LEDR[1:0] | Qué hace `filtros.c` |
|---|---|---|---|
| `00` | bypass | `00` | `EN = 0`; la muestra no pasa por el hardware |
| `01` | pasa-altos 800 Hz | `01` | Carga la fila 0 de `coeficientes_dsp` y pone `EN = 1` |
| `10` | pasa-banda 300-3000 Hz | `10` | Carga la fila 1 y pone `EN = 1` |
| `11` | ecualizador 3 bandas | `11` | Carga la fila 2 y pone `EN = 1` |

- `filtros_actualizar()` se llama en cada vuelta del lazo, pero solo hace algo cuando un switch
  cambia. Cargar una configuración son 80 escrituras por el puente LW (40 × `COEF_IDX` +
  `COEF_DATA`; con la versión `0x02` eran 30), decenas de microsegundos.
- Cada escritura de `COEF_DATA` borra el estado de los dos canales: el filtro nuevo empieza sin
  memoria del anterior. No se procesa ninguna muestra mientras se cargan los coeficientes (todo
  pasa en la misma vuelta del lazo), así que nunca se filtra con una mezcla de coeficientes viejos
  y nuevos.
- En **bypass**, `filtros_procesar()` devuelve la muestra sin tocar el bus: el bypass no puede
  distorsionar y se ahorran cuatro accesos al puente por muestra.
- Si `dsp_filter` no responde con el ID `0xD5F1` y la versión del driver (`0x03`; por ejemplo,
  con un `.sof` viejo), todos los modos funcionan como bypass. La consola ya lo informa al arrancar
  (`dsp_filter: PENDIENTE / no responde`) y el audio sigue sonando sin esperar al hardware.
- Varios `_Static_assert` en `filtros.c` revisan al compilar que los coeficientes sean de la
  frecuencia del codec (`DSP_COEF_FS == AUDIO_FS`), que cada fila tenga `DSP_NUM_COEF` valores y
  que las 5 bandas ocupen las etapas que siguen al filtro.

## 3. Coeficientes en el firmware

El codec trabaja fijo a 44,1 kHz (los WAV de 8 y 16 kHz se remuestrean antes de filtrar), así que
el firmware solo necesita los coeficientes de esa frecuencia.
`dsp/model/generate_c_header.py` los toma del modelo (los mismos de
`dsp/vectors/44100/<modo>/coefs.hex`) y genera dos archivos que se versionan:

| Archivo | Contenido |
|---|---|
| `Reproductor/sw/reproductor/coeficientes_dsp.h` | `coeficientes_dsp[3][40]`: una fila por filtro (pasa-altos, pasa-banda, ecualizador), las 8 etapas de `b0 b1 b2 a1 a2` en el orden de `COEF_IDX` con el ecualizador de 5 bandas apagado; `coeficientes_eq5[5][5]`: la etapa de cada banda; `coeficientes_identidad[5]` |
| `tests/hex-dsp/vectores_dsp.h` | Los vectores de 44,1 kHz (entrada y salida esperada de cada filtro y de dos casos del ecualizador de 5 bandas) y el `SATURO` esperado según el modelo, para la prueba en la placa |

Los coeficientes se escriben como enteros con signo. El driver los escribe en 32 bits y el
hardware toma los bits 17:0, que por complemento a dos son el mismo valor de 18 bits. Ejemplo de la
etapa 0 del pasa-altos:

| `coefs.hex` | Entero en C | Valor (÷ 32768) |
|---|---:|---:|
| `07616` | 30 230 | 0,9225 (`b0`) |
| `313D4` | −60 460 | −1,8451 (`b1`) |
| `31498` | −60 264 | −1,8391 (`a1`) |
| `06CF2` | 27 890 | 0,8511 (`a2`) |

Para regenerarlos (después de cambiar un filtro en `filter_config.py` y regenerar los vectores):

```bash
source scripts/dsp/setup-env.sh
python dsp/model/generate_c_header.py
```

`dsp/tests/test_c_header.py` revisa que los dos archivos estén al día, que las tablas coincidan
valor por valor con `coefs.hex` (las bandas, con las etapas 3 a 7 de los casos del ecualizador de
5 bandas) y que los bits que recibe `COEF_DATA` sean los esperados. El
workflow `dsp-modelo.yml` también corre si alguien edita a mano uno de los dos archivos.

## 4. Verificación

| Prueba | Dónde | Qué demuestra | Resultado |
|---|---|---|---|
| Encabezados generados | `dsp/tests/test_c_header.py` (pytest, CI) | Las tablas del firmware y los vectores de la placa salen del modelo | 16 pruebas en verde (Fase 8) |
| Lógica de `filtros.c` | [`tests/filtros-pc/`](../../tests/filtros-pc/README.md) (PC, CI) | Carga la fila correcta, no recarga sin cambio, bypass sin hardware, canales, respaldo sin `dsp_filter`, medición del cambio y, en la Fase 8, las bandas de SW2-SW7 | 22/22 casos (Fase 8) |
| Bit a bit en el sistema | [`tests/hex-dsp/`](../../tests/hex-dsp/README.md) (placa) | El módulo sintetizado, manejado por el ARM con el mismo driver y la misma tabla, da exactamente la salida del modelo | 6/6 pruebas (versión `0x02`) |
| Escucha | Reproductor en la placa | Los cuatro modos se distinguen claramente | Ver 4.2 |

### 4.1 Prueba bit a bit en la placa

`tests/hex-dsp/` pasa las 3700 muestras de los vectores de la Fase 2 por `dsp_filter` dentro del
sistema real. Salida en la DE10-Standard (2026-11-29, versión `0x02`):

```
prueba hex-dsp
dsp_filter INFO = 0xD5F1020F  (ID y version correctos)
pasa-altos: 3700/3700 iguales, SATURO 1  OK
pasa-banda: 3700/3700 iguales, SATURO 1  OK
ecualizador: 3700/3700 iguales, SATURO 1  OK
bypass: 3700/3700 iguales, SATURO 0  OK
dos canales: 7400/7400 iguales, SATURO 1  OK
dsp_filter: 6/6 pruebas OK
hex_ctrl STATUS = 0x4E580000  (ID correcto)
```

- **Bypass sin distorsión:** con `EN = 0` las 3700 salidas son idénticas a la entrada, incluidas
  las muestras extremas (+32767 y −32768).
- **Dos canales:** con el ecualizador y las muestras intercaladas (izquierda, derecha, izquierda…),
  los dos canales dan la salida esperada; si los estados se mezclaran, no coincidiría.
- `SATURO = 1` en los tres filtros es lo esperado: la sección de "extremos" de los vectores satura
  a propósito, y el modelo dice lo mismo.
- La prueba detecta errores: con un coeficiente del pasa-altos cambiado en una unidad, esa prueba
  falla (desde la muestra 0) y las demás siguen pasando.

### 4.2 Escucha

Con canciones reales y dos señales de prueba en la SD (ruido rosa y un barrido de 20 Hz a 20 kHz):

| Modo | Qué se oye |
|---|---|
| Pasa-altos | Desaparece la línea de bajo (*Another One Bites the Dust*) y el sub-bajo (*bad guy*); en el barrido el sonido aparece cerca de 800 Hz |
| Pasa-banda | Sonido de teléfono o radio; en el barrido aparece cerca de 300 Hz y se apaga después de unos 3 kHz |
| Ecualizador | Más bajo y más brillo que en bypass; es el más sutil de los tres |
| Bypass | La canción original |

Los dos canales suenan filtrados. Al cambiar de filtro se oye, a veces, un golpe leve: al
cargar los coeficientes se borra el estado y la señal cambia de un filtro a otro de inmediato.

## 5. Tiempo de cambio de filtro

### 5.1 De qué depende

Desde que se mueve el switch hasta que sale por el codec la primera muestra con el filtro nuevo:

```
latencia = espera hasta que el lazo lee el switch     (como máximo una vuelta del lazo)
         + muestras de la cola, ya filtradas con el filtro anterior
         + muestras del FIFO del codec                 (máximo 128 = 2,9 ms)
```

La carga de los coeficientes (unos microsegundos) no pesa. Las dos primeras partes se compensan:
mientras una vuelta del lazo tarda, la interrupción sigue sacando muestras de la cola, así que al
detectar el cambio hay menos muestras viejas. Mientras la cola no se vacíe, el peor caso es casi
fijo: la cola llena más el FIFO lleno, (4095 + 128) / 44 100 = **95,8 ms**.

### 5.2 Cómo se mide

El reloj es el propio codec: `audio_al_codec()` cuenta las muestras que salen, 44 100 por
segundo. `filtros_seleccionar()` anota en cada vuelta cuántas muestras salieron desde la vuelta
anterior y, al cambiar el filtro, cuántas muestras viejas quedaban en la cola. `ui.c` imprime una
línea por cambio:

```
  cambio de filtro: 4095 muestras en cola = 92,9 ms, vuelta del lazo 0,0 ms -> 95,8 ms (< 100 ms)
```

El total (vuelta + cola + 128) es una cota superior: supone el FIFO del codec lleno. La vuelta
del lazo se ve en saltos de unos 2,2 ms (0,0 o 2,2 ms), porque la interrupción llena el FIFO del
codec de golpe, unas 96 muestras cada vez.

### 5.3 Resultados

DE10-Standard, 2026-11-29, moviendo un switch a la vez:

| Situación | Cambios | Resultado |
|---|---:|---|
| Reproduciendo | 8 | 95,8 ms en todos |
| Cambio de filtro alrededor de un cambio de canción | 4 | 95,8 ms en todos |
| Detenido | 10 | 95,8 ms en 9; 97,9 ms en 1 |

Los 22 cambios cumplen el requisito de menos de 100 ms. Ejemplos de la consola:

```
reproduciendo  filtro: ecualizador 3 bandas  volumen: 10 %
  cambio de filtro: 4095 muestras en cola = 92,9 ms, vuelta del lazo 0,0 ms -> 95,8 ms (< 100 ms)
detenido  filtro: ecualizador 3 bandas  volumen: 10 %
  cambio de filtro: 4095 muestras en cola = 92,9 ms, vuelta del lazo 2,2 ms -> 97,9 ms (< 100 ms)
detenido  filtro: bypass  volumen: 10 %
  cambio de filtro: 4000 muestras en cola = 90,7 ms, vuelta del lazo 2,2 ms -> 95,8 ms (< 100 ms)
```

En la última línea se ve la compensación: la vuelta tardó 2,2 ms más y la cola tenía 95 muestras
(2,2 ms) menos.

### 5.4 Con la consola abierta y dos switches a la vez

Al mover los dos switches casi juntos (por ejemplo, de `01` a `10` se pasa un instante por `00`
o por `11`) hay dos cambios seguidos. En 4 de esos casos la medición dio entre 119 y 354 ms, con
la cola vacía:

```
detenido  filtro: pasa-altos 800 Hz  volumen: 10 %
  cambio de filtro: 0 muestras en cola = 0,0 ms, vuelta del lazo 351,1 ms -> 354,0 ms (>= 100 ms)
```

La causa es la consola, no el filtro. Cada cambio imprime dos líneas (unos 170 caracteres) y
`uart_putc()` espera a que haya espacio en el FIFO de 64 caracteres de la JTAG UART, que se vacía
solo cuando `juart-terminal` lo lee por JTAG. Mientras imprime el primer cambio, el lazo queda
detenido unos cientos de milisegundos y la cola se vacía; el segundo cambio se detecta tarde. Es
el mismo efecto que ya describe [`Reproductor/sw/README.md`](../../Reproductor/sw/README.md):
imprimir mucho mientras suena vacía la cola y se oyen pausas.

Sin la consola abierta no pasa: `uart_putc()` detecta que nadie lee y descarta los caracteres sin
esperar. Con la consola abierta, el requisito se cumple al mover un switch a la vez (5.3).

## 6. Archivos

| Archivo | Qué contiene |
|---|---|
| `Reproductor/sw/reproductor/filtros.c`, `filtros.h` | Selección de los cuatro modos y de las bandas, armado de los 40 coeficientes, procesamiento por muestra y medición del cambio |
| `Reproductor/sw/reproductor/coeficientes_dsp.h` | Tablas de coeficientes (generadas) |
| `Reproductor/sw/reproductor/ui.c`, `pantalla.c` | Consola (bandas y medición), LEDs y VGA |
| `Reproductor/sw/drivers/dsp.c`, `dsp.h` | Driver de `dsp_filter` (40 coeficientes y versión `0x03` desde la Fase 8) |
| `dsp/model/generate_c_header.py` | Genera `coeficientes_dsp.h` y `vectores_dsp.h` |
| `dsp/tests/test_c_header.py` | Pruebas de los encabezados generados |
| `tests/filtros-pc/` | Prueba de `filtros.c` en la computadora |
| `tests/hex-dsp/` | Prueba bit a bit de `dsp_filter` en la placa (y de `hex_ctrl`) |

## 7. Ecualizador de 5 bandas (Fase 8)

Después del filtro de SW[1:0] va un ecualizador de 5 bandas que solo atenúa: cada banda
encendida baja 12 dB alrededor de su frecuencia (peaking con Q = 1). Los dos pueden estar
activos a la vez y sus efectos se suman. Diseño en
[diseno-filtros-flotante.md](diseno-filtros-flotante.md) (sección 10); en el hardware son las
etapas 3 a 7 de `dsp_filter` ([especificacion-modulo.md](especificacion-modulo.md)).

### 7.1 Switches e indicadores

| Switch | Qué hace | Indicador |
|---|---|---|
| SW2 | Enciende el ecualizador de 5 bandas. Abajo, las bandas no cuentan aunque SW3-SW7 estén arriba | LEDR2 encendido si hay alguna banda activa |
| SW3 | Banda de 100 Hz | LEDR3 |
| SW4 | Banda de 400 Hz | LEDR4 |
| SW5 | Banda de 1,5 kHz | LEDR5 |
| SW6 | Banda de 4 kHz | LEDR6 |
| SW7 | Banda de 10 kHz | LEDR7 |

La consola agrega las bandas a la línea de estado (por ejemplo,
`bandas: 100 Hz, 4 kHz (-12 dB)` o `bandas: apagado`) y el VGA las muestra a la derecha de los
filtros (columnas 40 a 79, filas 16 a 19), con las activas resaltadas.

### 7.2 Qué carga `filtros.c`

En cada cambio del filtro o de las bandas, `filtros_actualizar()` arma los 40 coeficientes y los
carga:

| Etapas | Coeficientes |
|---|---|
| 0 a 2 | La fila del filtro de SW[1:0] en `coeficientes_dsp`, o `coeficientes_identidad` si SW[1:0] = `00` |
| 3 + i (i = 0 a 4) | `coeficientes_eq5[i]` si la banda i está encendida; si no, `coeficientes_identidad` |

- **Bypass del hardware** (`EN = 0`, sin cargar coeficientes) solo con SW[1:0] = `00` y ninguna
  banda activa. Con SW[1:0] = `00` y alguna banda, el hardware sí se usa, con las etapas 0 a 2 en
  identidad.
- **Cambiar una sola banda** recarga los 40 coeficientes y borra el estado, igual que cambiar de
  filtro (puede oírse el mismo golpe leve).
- **La medición del cambio** (sección 5) cuenta también los cambios de bandas: la consola imprime
  la misma línea con el tiempo.
- `filtros_seleccionar(f)` sigue existiendo: elige solo el filtro, con las bandas apagadas.

### 7.3 Verificación sin placa

| Prueba | Dónde | Resultado |
|---|---|---|
| Diseño y modelo en punto fijo (bandas a −12 dB, la de 100 Hz en −11,87 dB por el redondeo; margen de 2 bits entre etapas) | `dsp/tests/` (pytest) | 604 pruebas en verde |
| RTL de 8 etapas contra el modelo (10 casos de vectores del ecualizador de 5 bandas, estéreo, cambios en medio del audio) | [`tests/hw/`](../../tests/hw/README.md) (cocotb y Questa) | 39/39 en cocotb, 16/16 en Questa |
| Síntesis en las dos placas | [sintesis-modulo.md](sintesis-modulo.md) | 1 278 y 1 289 ALMs, 1 bloque DSP, slack de +5,9 y +5,7 ns a 50 MHz |
| Tablas del firmware | `dsp/tests/test_c_header.py` | Iguales a los vectores |
| Lógica de SW2-SW7 en `filtros.c` | [`tests/filtros-pc/`](../../tests/filtros-pc/README.md) | 22/22 casos |
| Firmware | `make sw` en las dos placas | Sin warnings; 6 212 bytes de OCRAM libres además del margen de 8 192 |
| Prueba bit a bit para la placa | [`tests/hex-dsp/`](../../tests/hex-dsp/README.md) | Compila sin warnings: 48 240 bytes de los 64 KB de la OCRAM, con 8 pruebas (`eq5_todas` y `equalizer_eq5` además de las 6 de la Fase 7) |
