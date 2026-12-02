# Prueba del hardware propio en la placa: `hex_ctrl` y `dsp_filter`

Complementa la simulación de `tests/hw/` (que se corre antes de integrar): esta prueba verifica los
dos módulos ya dentro del sistema, accedidos por el ARM a través del puente lightweight.

`dsp_filter` (versión `0x03`, 8 etapas) se prueba **bit a bit** con los vectores de 44,1 kHz
(`vectores_dsp.h`, generado por `dsp/model/generate_c_header.py`) y con el mismo driver
(`Reproductor/sw/drivers/dsp.c`) y la misma tabla de coeficientes
(`Reproductor/sw/reproductor/coeficientes_dsp.h`) que usa el reproductor:

| # | Prueba | Qué revisa |
|---|---|---|
| 1 | INFO | `0xD5F10328`: ID `0xD5F1`, versión `0x03` y 40 coeficientes |
| 2–4 | Pasa-altos, pasa-banda, ecualizador | Carga la fila de `coeficientes_dsp`, `EN = 1`, 3700 muestras por el canal 0: cada salida igual a `expected.hex` y `SATURO` igual al del modelo |
| 5 | Bypass | Coeficientes del ecualizador cargados y `EN = 0`: las 3700 salidas iguales a la entrada (bypass sin distorsión) |
| 6 | Dos canales | Ecualizador con las muestras intercaladas por los canales 0 y 1: los dos dan `expected.hex` (los estados no se mezclan) |
| 7 | 5 bandas | Los 40 coeficientes de `eq5_todas` (etapas 0-2 identidad y las 5 bandas en las 3-7): 3700 muestras iguales al modelo, `SATURO` incluido |
| 8 | Ecualizador + 5 bandas | `equalizer_eq5`: las 8 etapas activas, el peor caso de saturación |

Del ecualizador de 5 bandas solo van esos dos casos porque el programa corre en los 64 KB de la
OCRAM: cada caso agrega unos 7,4 KB. Los 10 casos completos se verifican en simulación
([`tests/hw/README.md`](../hw/README.md)).

En cada muestra también se revisa que `STATUS.LISTO` haya subido: el driver devuelve la muestra
sin cambios si el hardware no responde, y en el bypass eso parecería correcto.

| Qué se ve | Qué se espera |
|---|---|
| Consola JTAG UART | Una línea por prueba con `OK`, `dsp_filter: 8/8 pruebas OK` y `hex_ctrl STATUS = 0x4E58....  (ID correcto)` |
| HEX3–HEX0 | Cronómetro `00 00`, `00 01`, … avanzando 1 por segundo (la base de tiempo es el codec a 44.1 kHz) |
| HEX5–HEX4 | El valor de SW[6:0] en decimal (00–99; arriba de 99 se queda en 99) |
| LEDR | Copia de los switches |

## Pasos

```bash
# Compilar (con el driver y los encabezados del firmware)
cd tests/hex-dsp
arm-none-eabi-gcc -mcpu=cortex-a9 -marm -O1 -g -nostdlib -ffreestanding -Wall -Wextra \
    -I../../Reproductor/sw/include -I../../Reproductor/sw/drivers -I../../Reproductor/sw/reproductor \
    -T ../hps-ocram/ocram.ld ../hps-ocram/start.S main.c ../../Reproductor/sw/drivers/dsp.c \
    -o hex-dsp.elf
arm-none-eabi-size hex-dsp.elf      # text + data + bss debe quedar por debajo de 65536 (OCRAM)

# Terminal 1: gdb-server
../../scripts/hps/gdb-server.sh

# Terminal 2: cargar y ejecutar
gdb-multiarch -x ../hps-ocram/cargar.gdb hex-dsp.elf
(gdb) continue

# Terminal 3: consola JTAG UART
../../scripts/general/terminal.sh
```

## Si algo falla

| Síntoma | Causa probable |
|---|---|
| Displays apagados o con segmentos sueltos | Pines de HEX sin asignar: `grep hex_hex Reproductor/output_de1/reproductor.pin` (DE10: `output_de10/`) debe mostrar los pines del `.qsf` de la placa |
| Dígitos que no se parecen a números | Orden de los bits de segmento distinto al esperado ({g,f,e,d,c,b,a}) |
| `ID INCORRECTO` o el programa se cuelga al leer | Dirección base distinta: `hex_ctrl` debe estar en `0x0020` y `dsp_filter` en `0x5000` |
| El cronómetro no avanza | El FIFO de audio no se vacía (ver la prueba de audio) |
| `ID o version INCORRECTOS` | La FPGA tiene un `.sof` viejo: `make clean && make hw && make prog` |
| Un filtro con `FALLA` y la primera diferencia en `i=0` | La tabla de coeficientes no coincide con los vectores: `python dsp/model/generate_c_header.py` y `pytest` |
| `LISTO no subio` | `dsp_filter` no responde o está en otra dirección (`0x5000`) |

## Resultados

Prueba hecha el 2026-11-29 en la DE10-Standard con la versión `0x02` de `dsp_filter`:

| Qué se probó | Resultado |
|---|---|
| `dsp_filter` INFO | `0xD5F1020F`: ID `0xD5F1`, versión `0x02`, 15 coeficientes |
| Pasa-altos, pasa-banda, ecualizador (3700 muestras cada uno) | Iguales al modelo, `SATURO` como el modelo |
| Bypass (3700 muestras, incluidas +32767 y −32768) | Iguales a la entrada |
| Dos canales intercalados (7400 muestras) | Iguales al modelo |
| Detección de errores: un coeficiente del pasa-altos cambiado en una unidad | Falla solo el pasa-altos (`5/6 pruebas OK`) |
| `hex_ctrl` STATUS | `0x4E580000`: ID `0x4E58`, sin fuera de rango |
| Cronómetro en HEX3–HEX0, SW[6:0] en HEX5–HEX4, switches → LEDR | Correcto |

Salida de la consola:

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

`SATURO = 1` en los tres filtros es lo esperado: la sección de "extremos" de los vectores satura a
propósito. Detalle de la integración en
[`docs/dsp/integracion-soc.md`](../../docs/dsp/integracion-soc.md).

Antes se probó en la DE1-SoC la versión anterior de esta prueba (paso directo con 7 muestras): el
2026-11-26 con el esqueleto `0x01` y el 2026-11-28 con la versión `0x02`, las dos correctas.

Instancias en `reproductor.qsys`: `hex_ctrl_0` (base `0x0020`, export `hex`) y `dsp_filter_0`
(base `0x5000`).
