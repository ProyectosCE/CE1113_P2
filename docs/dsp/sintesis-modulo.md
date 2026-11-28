# Síntesis de `dsp_filter` en Quartus

Este documento reporta los recursos que ocupa el módulo `dsp_filter` en la
FPGA y su análisis de timing a 50 MHz, a partir de la compilación completa del
sistema `reproductor`. Compara los resultados con la estimación de la
[especificación](especificacion-modulo.md) (sección 8.4) y resume el costo de
tener los filtros en hardware.

El RTL sintetizado es la versión `0x02` (cascada de 3 biquads), la misma que
se verificó en simulación ([`tests/hw/README.md`](../../tests/hw/README.md)).

---

## 1. Cómo se obtienen los resultados

| Elemento | Valor |
|---|---|
| Herramienta | Quartus Prime Lite 25.1std (Build 1129) |
| Dispositivo | Cyclone V 5CSEMA5F31C6 (DE1-SoC) |
| Reloj de `dsp_filter` | `clk_clk`, 50 MHz (periodo de 20 ns, `Reproductor/timing.sdc`) |
| Recursos | tabla *Fitter Resource Utilization by Entity* del reporte del fitter |
| Timing | Timing Analyzer: setup en el modelo *Slow 1100mV 85C* y hold en el *Fast 1100mV 0C*, los peores casos de cada uno |

```bash
cd Reproductor
make clean && make hw            # compilación completa (unos 10 minutos)
../scripts/hw/reporte-dsp.sh     # recursos y timing de dsp_filter
```

El script deja los reportes en `Reproductor/output_de1/reporte-dsp/` y se niega a
correr si `dsp_filter.sv` es más nuevo que la compilación: `make hw` no
recompila cuando solo cambia el RTL, por eso hay que usar `make clean` antes.

Las cifras de este documento son de la DE1-SoC, la placa de la entrega. Para la DE10-Standard
(5CSXFC6D6F31C6) se compila con `make clean && make hw BOARD=de10` y se corre
`../scripts/hw/reporte-dsp.sh de10`, que deja los reportes en `output_de10/reporte-dsp/`.

---

## 2. Recursos

### 2.1 `dsp_filter` frente al sistema y al dispositivo

| Recurso | `dsp_filter` | Sistema completo | Dispositivo | `dsp_filter` / sistema | `dsp_filter` / dispositivo |
|---|---:|---:|---:|---:|---:|
| ALMs (*ALMs needed*) | 586,2 | 2 332 | 32 070 | 25,1 % | 1,8 % |
| Registros de lógica | 1 103 | 3 400 | — | 32,4 % | — |
| LUTs combinacionales (*ALUTs*) | 741 | 3 805 | — | 19,5 % | — |
| Bits de memoria en bloque | 0 | 5 120 | 4 065 280 | 0 % | 0 % |
| Bloques DSP | 1 | 1 | 87 | 100 % | 1,1 % |

Notas sobre las columnas:

- **ALMs.** Se reporta *ALMs needed* (586,2) y no *ALMs used in final
  placement* (815): la segunda incluye 230,3 ALMs que el fitter dejó a medio
  llenar porque el diseño cabe con holgura y podría empaquetar más apretado si
  hiciera falta.
- **Registros.** El sistema tiene 3 626 registros en total: 3 400 de lógica y
  226 de E/S. `dsp_filter` no usa registros de E/S.
- **Bloques DSP.** El único bloque DSP del sistema es el multiplicador de
  `dsp_filter`.
- **Memoria.** El estado y los coeficientes quedan en registros, no en
  bloques RAM, como se decidió en la especificación: la MAC los lee en el
  mismo ciclo, sin la latencia de lectura de un bloque M10K, el estado de los
  dos canales se borra en un solo ciclo (`LIMPIAR` o `COEF_DATA`) y los
  coeficientes toman su valor de identidad con el reset.

### 2.2 Comparación con la estimación

| Recurso | Estimación (especificación §8.4) | Quartus | Diferencia |
|---|---:|---:|---|
| Bloques DSP | 1 | 1 | igual: el multiplicador de 24 × 18 cabe en un bloque en modo 27 × 27 |
| Registros | ~1 086 (666 de estado, 270 de coeficientes y ~150 de control) | 1 103 | +17 (+1,6 %), dentro del "~150" de los registros de control |
| ALMs | unos cientos | 586,2 | dentro de lo esperado |
| Bits de RAM | 0 | 0 | igual |

---

## 3. Timing a 50 MHz

| Análisis | Modelo | Caminos | Slack peor |
|---|---|---|---:|
| Setup | Slow 1100mV 85C | dentro de `dsp_filter` | +7,274 ns |
| Setup | Slow 1100mV 85C | todo el dominio `clk_clk` | +7,274 ns |
| Hold | Fast 1100mV 0C | dentro de `dsp_filter` | +0,172 ns |
| Hold | Fast 1100mV 0C | todo el dominio `clk_clk` | +0,157 ns |

- **Setup.** El camino más lento tarda 12,39 ns de los 20 ns del periodo; el
  módulo cumple con un margen del 36 %. Ningún camino viola el timing.
- **Fmax.** La Fmax de `clk_clk` es **78,58 MHz** (1 / (20 − 7,274) ns). El
  camino más lento de todo el dominio `clk_clk` está dentro de `dsp_filter`
  (los dos slacks de setup son iguales), así que esa Fmax la fija el filtro.
- **Hold.** Todos los caminos tienen slack positivo. Dentro de `dsp_filter`
  los más justos son, en su mayoría, registros que se realimentan a sí mismos (`listo`,
  `saturo`, `canal_act`, el estado de la FSM). El de 0,157 ns del sistema
  está en el interconnect del audio, fuera del módulo.

---

## 4. Camino crítico

El camino más lento va de `etapa[1]` a `acc[47]`: la etapa en proceso elige
el operando, que pasa por el multiplicador y el sumador hasta el acumulador.
Es la operación de la MAC en el estado `MAC` (sección 8 de la
especificación), hecha en un solo ciclo.

| Tramo | Elementos del reporte | Tiempo | Parte del total |
|---|---|---:|---:|
| Multiplexor del operando | `x2~31`, `x2~7` (por `etapa` y `canal_act`), `Mux130~3`, `Mux130~4` (por `paso`) y el enrutamiento hasta el bloque DSP | 5,33 ns | 43 % |
| Multiplicador | `Mult0~mac` (bloque DSP) | 3,00 ns | 24 % |
| Sumador de 48 bits | `Add5`, cadena de acarreo en ALMs | 3,27 ns | 26 % |
| Selección de `acc` | `acc~12` y llegada al registro | 0,79 ns | 6 % |
| **Total** | 7 niveles de lógica | **12,39 ns** | 100 % |

Del total, 7,78 ns son retardo de las celdas y 4,62 ns de interconexión.

Lo que muestra:

- **El tramo más largo es el multiplexor, no el multiplicador.** `etapa[1]`
  tiene un *fanout* de 187: elige entre los historiales de las 3 etapas y los
  2 canales (`x1`, `x2`, `y1`, `y2` de 24 bits cada uno). La especificación
  ya lo señalaba como la parte que más ALMs ocupa.
- **La suma se hace en ALMs.** Quartus no usó el acumulador interno del
  bloque DSP, porque `acc` también se carga con el residuo de la etapa y
  cambia entre sumar y restar según el paso.
- **Los 10 caminos más lentos son de la MAC:** todos salen de `etapa[1]` o
  `canal_act` y llegan a `acc`, con slacks entre 7,27 y 7,35 ns.
- **No hace falta segmentar la MAC.** La especificación (sección 2) dejaba
  previsto agregar un registro en la MAC (un ciclo más por producto) si no se
  cumplían los 20 ns. Con 7,27 ns de margen se mantiene la MAC de un ciclo y los
  20 ciclos por muestra.

---

## 5. Costo de tener los filtros en hardware

| Medida | Valor |
|---|---|
| Ciclos por muestra | 20 (0,4 µs a 50 MHz) |
| Ciclos por par estéreo | 40 |
| Ciclos disponibles por periodo de muestreo a 44,1 kHz | 1 133 (22,7 µs) |
| Ocupación del filtro con audio estéreo | 3,5 % del periodo |
| ALMs del dispositivo | 1,8 % |
| Bloques DSP del dispositivo | 1 de 87 |

Los tres filtros del reproductor usan este mismo hardware con distintos
coeficientes, así que el costo no crece con la cantidad de filtros. A cambio
de una parte pequeña de la FPGA, el filtrado tarda siempre lo mismo y no le
quita tiempo al ARM, que solo escribe la muestra y lee el resultado. El
tiempo de esas transferencias por el puente HPS–FPGA se mide en la placa, en
la integración con el software.

---

## 6. Notas del análisis

- **Relojes.** El Timing Analyzer no encontró relojes sin restringir.
- **Puertos de E/S.** Hay 21 puertos de entrada (botones, switches, ADC,
  audio y JTAG) y 60 de salida sin retardos de E/S definidos. Ninguno de
  esos caminos pasa por `dsp_filter`, que solo se conecta al interconnect
  Avalon-MM.
- **PLL del audio.** El Timing Analyzer avisa que al `audio_pll_0` le falta
  un reloj generado (`timing.sdc` no incluye `derive_pll_clocks`). Ese reloj
  no llega a `dsp_filter`, que trabaja solo con `clk_clk`.
