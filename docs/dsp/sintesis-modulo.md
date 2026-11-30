# Síntesis de `dsp_filter` en Quartus

Este documento reporta los recursos que ocupa el módulo `dsp_filter` en la
FPGA y su análisis de timing a 50 MHz, a partir de la compilación completa del
sistema `reproductor` en las dos placas. Compara los resultados con la
estimación de la [especificación](especificacion-modulo.md) (sección 8.4) y con
la versión anterior del módulo, y resume el costo de tener los filtros en
hardware.

El RTL sintetizado es la versión `0x03` (cascada de 8 biquads con 2 bits de
margen entre etapas), la misma que se verificó en simulación
([`tests/hw/README.md`](../../tests/hw/README.md)). La versión `0x02` (3 etapas)
se sintetizó el 2026-11-28 y sus cifras se usan aquí como referencia.

---

## 1. Cómo se obtienen los resultados

| Elemento | Valor |
|---|---|
| Herramienta | Quartus Prime Lite 25.1std (Build 1129) |
| Dispositivos | Cyclone V 5CSEMA5F31C6 (DE1-SoC) y 5CSXFC6D6F31C6 (DE10-Standard) |
| Reloj de `dsp_filter` | `clk_clk`, 50 MHz (periodo de 20 ns, `Reproductor/timing.sdc`) |
| Recursos | tabla *Fitter Resource Utilization by Entity* del reporte del fitter |
| Timing | Timing Analyzer: setup en el modelo *Slow 1100mV 85C* y hold en el *Fast 1100mV 0C*, los peores casos de cada uno |
| Fecha | 2026-11-29 |

```bash
cd Reproductor
make clean BOARD=de1-soc && make hw BOARD=de1-soc              # unos 16 minutos
../scripts/hw/reporte-dsp.sh de1                               # recursos y timing de dsp_filter
make clean BOARD=de10-standard && make hw BOARD=de10-standard
../scripts/hw/reporte-dsp.sh de10
```

El script deja los reportes en `Reproductor/output_de1/reporte-dsp/` y
`Reproductor/output_de10/reporte-dsp/`, y se niega a correr si `dsp_filter.sv`
es más nuevo que la compilación: `make hw` no recompila cuando solo cambia el
RTL, por eso hay que usar `make clean` antes. Cada compilación tardó unos
16 minutos (15 min 44 s la DE1-SoC y 16 min 20 s la DE10-Standard).

---

## 2. Recursos

### 2.1 `dsp_filter` frente al sistema y al dispositivo

**DE1-SoC (5CSEMA5F31C6):**

| Recurso | `dsp_filter` | Sistema completo | Dispositivo | `dsp_filter` / sistema | `dsp_filter` / dispositivo |
|---|---:|---:|---:|---:|---:|
| ALMs (*ALMs needed*) | 1 277,7 | 3 816,0 | 32 070 | 33,5 % | 4,0 % |
| Registros de lógica | 2 717 | 5 227 | — | 52,0 % | — |
| LUTs combinacionales (*ALUTs*) | 1 480 | 5 919 | — | 25,0 % | — |
| Bits de memoria en bloque | 0 | 43 520 | 4 065 280 | 0 % | 0 % |
| Bloques DSP | 1 | 1 | 87 | 100 % | 1,1 % |

**DE10-Standard (5CSXFC6D6F31C6):**

| Recurso | `dsp_filter` | Sistema completo | Dispositivo | `dsp_filter` / sistema | `dsp_filter` / dispositivo |
|---|---:|---:|---:|---:|---:|
| ALMs (*ALMs needed*) | 1 289,4 | 3 821,5 | 41 910 | 33,7 % | 3,1 % |
| Registros de lógica | 2 709 | 5 225 | — | 51,8 % | — |
| LUTs combinacionales (*ALUTs*) | 1 480 | 5 917 | — | 25,0 % | — |
| Bits de memoria en bloque | 0 | 43 520 | — | 0 % | 0 % |
| Bloques DSP | 1 | 1 | 112 | 100 % | 0,9 % |

Notas sobre las columnas:

- **Las dos placas dan casi lo mismo.** El RTL es el mismo; la diferencia
  (11,7 ALMs y 8 registros) es de cómo el fitter acomodó el diseño en cada
  dispositivo.
- **ALMs.** Se reporta *ALMs needed* y no *ALMs used in final placement*
  (1 929,0 en la DE1-SoC): la segunda incluye 654,8 ALMs que el fitter dejó a
  medio llenar porque el diseño cabe con holgura y podría empaquetar más
  apretado si hiciera falta.
- **Bloques DSP.** El único bloque DSP del sistema sigue siendo el
  multiplicador de `dsp_filter`: pasar de 3 a 8 etapas no agregó
  multiplicadores.
- **Memoria.** El estado y los coeficientes siguen en registros, no en
  bloques RAM, como se decidió en la especificación. Los 43 520 bits de
  memoria del sistema son de otros módulos (el texto del VGA, entre otros).

### 2.2 Comparación con la estimación

Estimación de la especificación (sección 8.4) contra la DE1-SoC:

| Recurso | Estimación | Quartus | Diferencia |
|---|---:|---:|---|
| Bloques DSP | 1 | 1 | igual: el mismo multiplicador de 24 × 18 en modo 27 × 27 |
| Registros | ~2 650 (1 776 de estado, 720 de coeficientes y ~150 de control) | 2 717 | +67 (+2,5 %), dentro de lo que se esperaba para los registros de control |
| ALMs | ~1 500 | 1 277,7 | −15 %: los multiplexores salieron más compactos de lo estimado |
| Bits de RAM | 0 | 0 | igual |

### 2.3 Comparación con la versión de 3 etapas

| Recurso (DE1-SoC) | 3 etapas (`0x02`) | 8 etapas (`0x03`) | Cambio |
|---|---:|---:|---|
| ALMs | 586,2 | 1 277,7 | × 2,2 |
| Registros | 1 103 | 2 717 | × 2,5 |
| LUTs combinacionales | 741 | 1 480 | × 2,0 |
| Bloques DSP | 1 | 1 | igual |
| ALMs del dispositivo | 1,8 % | 4,0 % | +2,2 puntos |

Los registros crecen más o menos en proporción a las etapas (estado y
coeficientes por etapa); los ALMs crecen sobre todo por los multiplexores, que
pasan de elegir entre 25 a 65 operandos y de 15 a 40 coeficientes. El
multiplicador no cambia.

---

## 3. Timing a 50 MHz

| Placa | Análisis | Modelo | Caminos | Slack peor |
|---|---|---|---|---:|
| DE1-SoC | Setup | Slow 1100mV 85C | dentro de `dsp_filter` | +5,910 ns |
| DE1-SoC | Setup | Slow 1100mV 85C | todo el dominio `clk_clk` | +5,910 ns |
| DE1-SoC | Hold | Fast 1100mV 0C | dentro de `dsp_filter` | +0,144 ns |
| DE1-SoC | Hold | Fast 1100mV 0C | todo el dominio `clk_clk` | +0,144 ns |
| DE10-Standard | Setup | Slow 1100mV 85C | dentro de `dsp_filter` | +5,654 ns |
| DE10-Standard | Setup | Slow 1100mV 85C | todo el dominio `clk_clk` | +5,654 ns |
| DE10-Standard | Hold | Fast 1100mV 0C | dentro de `dsp_filter` | +0,173 ns |
| DE10-Standard | Hold | Fast 1100mV 0C | todo el dominio `clk_clk` | +0,129 ns |

- **Setup.** El camino más lento tarda 13,48 ns (DE1-SoC) y 13,73 ns
  (DE10-Standard) de los 20 ns del periodo; con el sesgo y la incertidumbre del
  reloj, el slack queda en 5,9 y 5,7 ns (cerca del 29 % del periodo). Ningún
  camino viola el timing.
- **Fmax.** La Fmax de `clk_clk` es **70,97 MHz** en la DE1-SoC y
  **69,71 MHz** en la DE10-Standard. En las dos placas el camino más lento de
  todo el dominio `clk_clk` está dentro de `dsp_filter` (los slacks de setup
  son iguales), así que esa Fmax la fija el filtro. Con 3 etapas era
  78,58 MHz (slack de +7,274 ns).
- **Hold.** Todos los caminos tienen slack positivo. En la DE1-SoC el más
  justo de todo el sistema está dentro de `dsp_filter` (de `coef_idx` al banco
  de coeficientes, 0,144 ns); en la DE10-Standard el de 0,129 ns está en el
  interconnect del VGA, fuera del módulo.

---

## 4. Camino crítico

En las dos placas el camino más lento es la operación de la MAC en el estado
`MAC` (sección 8 de la especificación), hecha en un solo ciclo: un
multiplexor elige un operando o un coeficiente, el producto pasa por el
bloque DSP y el sumador de 48 bits lo acumula en `acc`. Lo que cambia entre
placas es cuál de los dos multiplexores queda más lento después del
acomodo del fitter; los dos tienen tiempos parecidos.

**DE1-SoC** (de `etapa[1]` a `acc[44]`, 8 niveles de lógica): el camino del
**coeficiente**.

| Tramo | Elementos del reporte | Tiempo | Parte del total |
|---|---|---:|---:|
| Índice del coeficiente | `Add1` (`etapa·5 + paso`) | 1,34 ns | 10 % |
| Multiplexor del coeficiente | `Mux143~10` … `Mux143~13` (elige entre los 40 coeficientes) y el enrutamiento hasta el bloque DSP | 5,10 ns | 38 % |
| Multiplicador | `Mult0~mac` (bloque DSP) | 3,11 ns | 23 % |
| Sumador de 48 bits | `Add6`, cadena de acarreo en ALMs | 3,03 ns | 22 % |
| Selección de `acc` | `acc~11` y llegada al registro | 0,91 ns | 7 % |
| **Total** | 8 niveles de lógica | **13,48 ns** | 100 % |

**DE10-Standard** (de `x1[1][5][22]` a `acc[45]`, 7 niveles de lógica): el
camino del **operando**.

| Tramo | Elementos del reporte | Tiempo | Parte del total |
|---|---|---:|---:|
| Multiplexor del operando | `x2~113`, `x2~114` (por `etapa` y `canal_act`), `Mux115~10`, `Mux115~11` (por `paso`) y el enrutamiento hasta el bloque DSP | 6,59 ns | 48 % |
| Multiplicador | `Mult0~mac` (bloque DSP) | 3,00 ns | 22 % |
| Sumador de 48 bits | `Add6`, cadena de acarreo en ALMs | 3,30 ns | 24 % |
| Selección de `acc` | `acc~12` y llegada al registro | 0,84 ns | 6 % |
| **Total** | 7 niveles de lógica | **13,73 ns** | 100 % |

Lo que muestra:

- **Lo que creció son los multiplexores.** Con 3 etapas el tramo del
  multiplexor tardaba 5,33 ns; ahora el del operando tarda 6,59 ns y el del
  coeficiente, contando el cálculo del índice, 6,44 ns. El multiplicador
  (unos 3 ns) y el sumador (unos 3,1 ns) son los mismos de antes.
- **La suma se sigue haciendo en ALMs.** Quartus no usa el acumulador interno
  del bloque DSP, porque `acc` también se carga con el residuo de la etapa y
  cambia entre sumar y restar según el paso.
- **Los 10 caminos más lentos son de la MAC** y llegan a `acc`: en la
  DE1-SoC salen de `etapa` (slacks entre 5,91 y 6,01 ns) y en la
  DE10-Standard de los historiales (slacks entre 5,65 y 5,85 ns).
- **No hace falta segmentar la MAC.** La especificación (sección 2) dejaba
  previsto agregar un registro en la MAC si no se cumplían los 20 ns. Con más
  de 5,6 ns de margen en las dos placas se mantiene la MAC de un ciclo y los
  50 ciclos por muestra.

---

## 5. Costo de tener los filtros en hardware

| Medida | Valor |
|---|---|
| Ciclos por muestra | 50 (1 µs a 50 MHz) |
| Ciclos por par estéreo | 100 |
| Ciclos disponibles por periodo de muestreo a 44,1 kHz | 1 133 (22,7 µs) |
| Ocupación del filtro con audio estéreo | 8,8 % del periodo |
| ALMs del dispositivo | 4,0 % (DE1-SoC), 3,1 % (DE10-Standard) |
| Bloques DSP del dispositivo | 1 de 87 (DE1-SoC), 1 de 112 (DE10-Standard) |

Los tres filtros del reproductor y el ecualizador de 5 bandas usan este mismo
hardware con distintos coeficientes: agregar el ecualizador de 5 bandas costó
unos 690 ALMs y 1 600 registros más, y ningún multiplicador. A cambio, las 8
etapas tardan siempre lo mismo y no le quitan tiempo al ARM, que solo escribe
la muestra y lee el resultado.

---

## 6. Notas del análisis

- **Relojes.** El Timing Analyzer no encontró relojes sin restringir en
  ninguna de las dos placas.
- **Puertos de E/S.** Hay 21 puertos de entrada y 88 de salida sin retardos
  de E/S definidos (DE1-SoC). Ninguno de esos caminos pasa por `dsp_filter`,
  que solo se conecta al interconnect Avalon-MM.
- **PLL del audio.** El Timing Analyzer avisa que al `audio_pll_0` le falta
  un reloj generado (`timing.sdc` no incluye `derive_pll_clocks`). Ese reloj
  no llega a `dsp_filter`, que trabaja solo con `clk_clk`.
