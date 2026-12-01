# Análisis de recursos y consumo

Costo en recursos y potencia del sistema, obtenido de los reportes de Quartus, y efecto de la
partición hardware/software.

> **Pendiente:** las tablas marcadas con *(por completar)* se llenan con la compilación de la
> versión final (sección 1). Las cifras de `dsp_filter` de la sección 3 son de la síntesis previa
> a agregar `bt_uart` ([`sintesis-modulo.md`](../dsp/sintesis-modulo.md)); el módulo no cambió
> desde entonces, pero los totales del sistema sí.

---

## 1. Cómo se obtienen

Desde `Reproductor/`, con Quartus Prime Lite 25.1std (no hace falta la placa):

```bash
make clean && make hw                 # DE1-SoC; BOARD=de10 para la DE10-Standard
../scripts/hw/reporte-dsp.sh          # recursos y timing de dsp_filter → output_de1/reporte-dsp/
cd output_de1 && quartus_pow reproductor   # PowerPlay Power Analyzer → reproductor.pow.rpt
```

| Dato | Archivo | Sección del reporte |
|---|---|---|
| Totales del sistema | `output_de1/reproductor.fit.summary` | — |
| Recursos por módulo | `output_de1/reproductor.fit.rpt` | *Fitter Resource Utilization by Entity* |
| Fmax y holgura | `output_de1/reproductor.sta.rpt` | *Fmax Summary*, *Setup Summary* |
| Potencia | `output_de1/reproductor.pow.rpt` | *Power Analyzer Summary*, *Thermal Power Dissipation by Block* |

La potencia se estima sin vectores de simulación (*vectorless*): Quartus asume una tasa de
conmutación por defecto en las señales sin actividad conocida. Es una estimación del orden de
magnitud, no una medición; se indica en el resultado el nivel de confianza que reporta la
herramienta.

---

## 2. Sistema completo (DE1-SoC, 5CSEMA5F31C6)

*(por completar con `reproductor.fit.summary`)*

| Recurso | Usado | Disponible | % |
|---|---:|---:|---:|
| ALMs (*ALMs needed*) | | 32 070 | |
| Registros de lógica | | — | — |
| Bits de memoria en bloque | | 4 065 280 | |
| Bloques M10K | | 397 | |
| Bloques DSP | | 87 | |
| Pines | | | |
| PLLs | | | |

Referencia anterior, sin `bt_uart`: 3 816 ALMs (12 %), 5 227 registros, 43 520 bits de memoria
en 12 bloques, 1 bloque DSP y 186 pines.

## 3. Módulos propios por separado

*(por completar con *Resource Utilization by Entity*)*

| Módulo | ALMs | Registros | Bits de memoria | M10K | DSP |
|---|---:|---:|---:|---:|---:|
| `dsp_filter` | 1 277,7 * | 2 717 * | 0 * | 0 * | 1 * |
| `hex_ctrl` | | | | | |
| `vga_texto` | | | | | |
| `bt_uart` | | | | | |
| Resto (HPS, IP de audio, ADC, PIO, JTAG UART, interconexión) | | | | | |

\* Síntesis previa ([`sintesis-modulo.md`](../dsp/sintesis-modulo.md)); confirmar con la
compilación final.

## 4. Timing

*(por completar con `reproductor.sta.rpt`)*

| Reloj | Frecuencia | Fmax | Holgura de setup (Slow 85 °C) |
|---|---:|---:|---:|
| `clk_clk` (sistema) | 50 MHz | | |
| Reloj del codec (`AUD_XCK`) | 11,2896 MHz | | |

Referencia: el camino más lento de `dsp_filter` tarda 13,5 ns de 20 ns (+5,9 ns de holgura).

## 5. Potencia (PowerPlay Power Analyzer)

*(por completar con `reproductor.pow.rpt`)*

| Componente | Potencia (mW) |
|---|---:|
| Estática del núcleo | |
| Dinámica del núcleo | |
| E/S | |
| **Total** | |

| Bloque (*Thermal Power Dissipation by Block*) | Potencia (mW) |
|---|---:|
| HPS | |
| `dsp_filter` | |
| Resto de la FPGA | |

---

## 6. Efecto de la partición hardware/software

| Decisión | Costo en hardware | Lo que se gana |
|---|---|---|
| Los 3 filtros en `dsp_filter` | ~1 278 ALMs (4 % de la FPGA) y el único bloque DSP del sistema | 50 ciclos fijos por muestra (8,8 % del periodo de muestreo con los dos canales); el ARM no calcula ningún filtro. Poner uno o los tres en hardware cuesta lo mismo: comparten el núcleo y solo cambian los coeficientes |
| Ecualizador de 5 bandas en el mismo módulo | ~690 ALMs y ~1 600 registros más (estado de 5 etapas más por canal); ningún multiplicador | Un extra completo sin bloques DSP nuevos ni otro driver |
| MAC secuencial | 1 bloque DSP en lugar de 40 | Usa el 4,4 % del tiempo por canal; el paralelo no tendría beneficio audible |
| Estado del filtro en registros | 0 bits de memoria en bloque | Sin latencia de RAM; el costo aparece en registros (~52 % de los del sistema) |
| `hex_ctrl` | *(por completar)* | Conversión a decimal y segmentos sin trabajo del ARM; un componente en vez de 6 PIO |
| `vga_texto` en modo texto | ~10 M10K | Sin framebuffer ni DMA; el ARM escribe solo caracteres |
| `bt_uart` con FIFO de 8 KiB | Bloques M10K de los FIFOs | El ARM atiende el UART por bloques, no por byte |
| Volumen, tiempo, remuestreo y control en software | 0 | No justifican hardware: una multiplicación o un contador por muestra en el ARM a 800 MHz |
| Sin Nios V | 0 | Un procesador extra no tendría una función que el HPS no cubra |

**Lectura de los números.** El sistema usa una fracción pequeña de la FPGA: casi un tercio de los
ALMs propios son de `dsp_filter`, y su único bloque DSP es el multiplicador del filtro. Mover los
filtros a hardware fue barato en área porque el núcleo es secuencial y se reutiliza para los 8
biquads; el precio fue el tiempo de diseño y verificación (modelo bit-exacto, testbenches) y no
la FPGA. *(Completar con el reparto de potencia por bloque del reporte: qué parte es del HPS,
cuál de la lógica propia y cuál estática.)*
