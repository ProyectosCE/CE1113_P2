# Análisis de recursos y consumo

Costo en recursos y potencia del sistema, obtenido de los reportes de Quartus, y efecto de la
partición hardware/software.

Cifras de la compilación final para la DE1-SoC (Quartus Prime Lite 25.1std, fitter y Power
Analyzer del 2026-12-01), con los cuatro módulos propios integrados.

---

## 1. Cómo se obtienen

Desde `Reproductor/`, con Quartus Prime Lite 25.1std (no hace falta la placa):

```bash
make clean && make hw                 # DE1-SoC; BOARD=de10 para la DE10-Standard
../scripts/hw/reporte-dsp.sh          # recursos y timing de dsp_filter → output_de1/reporte-dsp/
source ../scripts/general/env.sh      # quartus_pow fuera del Makefile necesita el entorno
cd output_de1 && quartus_pow reproductor   # PowerPlay Power Analyzer → reproductor.pow.rpt
```

| Dato | Archivo | Sección del reporte |
|---|---|---|
| Totales del sistema | `output_de1/reproductor.fit.summary` | — |
| Recursos por módulo | `output_de1/reproductor.fit.rpt` | *Fitter Resource Utilization by Entity* |
| Fmax y holgura | `output_de1/reproductor.sta.rpt` | *Fmax Summary*, *Setup Summary* |
| Potencia | `output_de1/reproductor.pow.summary`, `output_de1/reproductor.pow.rpt` | *Power Analyzer Summary*, *Thermal Power Dissipation by Hierarchy*, *by Block Type*, *by Clock Domain* |

La potencia se estima sin vectores de simulación (*vectorless*): Quartus asume una tasa de
conmutación por defecto en las señales sin actividad conocida. Es una estimación del orden de
magnitud, no una medición; se indica en el resultado el nivel de confianza que reporta la
herramienta.

---

## 2. Sistema completo (DE1-SoC, 5CSEMA5F31C6)

De `reproductor.fit.summary`:

| Recurso | Usado | Disponible | % |
|---|---:|---:|---:|
| ALMs (*ALMs needed*) | 4 208 | 32 070 | 13 % |
| Registros | 5 963 (5 737 de lógica + 226 de E/S) | — | — |
| Bits de memoria en bloque | 111 104 | 4 065 280 | 3 % |
| Bloques M10K | 21 | 397 | 5 % |
| Bloques DSP | 1 | 87 | 1 % |
| Pines | 188 | 457 | 41 % |
| PLLs | 1 (audio) | 6 | 17 % |
| DLLs | 1 (SDRAM del HPS) | 4 | 25 % |

## 3. Módulos por separado

De *Fitter Resource Utilization by Entity* (`reproductor.fit.rpt`). Registros = *Dedicated Logic
Registers*; los porcentajes de ALMs son sobre el total del sistema (4 207,5).

| Módulo | ALMs | % del sistema | Registros | Bits de memoria | M10K | DSP |
|---|---:|---:|---:|---:|---:|---:|
| `dsp_filter` (propio) | 1 279,0 | 30,4 % | 2 723 | 0 | 0 | 1 |
| `vga_texto` (propio) | 670,3 | 15,9 % | 71 | 38 400 | 8 | 0 |
| `bt_uart` (propio) | 208,9 | 5,0 % | 291 | 67 584 | 9 | 0 |
| `hex_ctrl` (propio) | 154,3 | 3,7 % | 40 | 0 | 0 | 0 |
| **Subtotal propio** | **2 312,5** | **55,0 %** | **3 125** | **105 984** | **17** | **1** |
| Interconexión Avalon (`mm_interconnect_0`) | 1 534,4 | 36,5 % | 1 970 | 0 | 0 | 0 |
| Audio Config (`av_config`) | 109,8 | 2,6 % | 178 | 0 | 0 | 0 |
| Audio Core (`audio`) | 79,0 | 1,9 % | 132 | 4 096 | 2 | 0 |
| JTAG UART | 57,6 | 1,4 % | 115 | 1 024 | 2 | 0 |
| Hub de depuración (`sld_hub`) | 54,0 | 1,3 % | 82 | 0 | 0 | 0 |
| ADC Controller | 42,3 | 1,0 % | 89 | 0 | 0 | 0 |
| PIO (botones, LEDs, switches) | 16,7 | 0,4 % | 40 | 0 | 0 | 0 |
| Resets y nivel superior | 1,1 | 0,0 % | 6 | 0 | 0 | 0 |
| HPS (`hps_0`) | 0 | 0 % | 0 | 0 | 0 | 0 |
| **Total** | **4 207,5** | 100 % | **5 737** | **111 104** | **21** | **1** |

El HPS es silicio dedicado y no usa lógica de la FPGA. Las cifras de `dsp_filter` coinciden con la
síntesis aislada ([`sintesis-modulo.md`](../dsp/sintesis-modulo.md): 1 277,7 ALMs y 2 717
registros); la diferencia es de cómo el fitter acomodó el resto del diseño.

## 4. Timing

De `reproductor.sta.rpt` (modelo Slow 1100 mV 85 °C, el peor caso):

| Reloj | Frecuencia | Fmax | Holgura de setup | Holgura de hold |
|---|---:|---:|---:|---:|
| `clk_clk` (sistema y módulos propios) | 50 MHz | 70,65 MHz | +5,845 ns | +0,238 ns |
| `altera_reserved_tck` (JTAG) | 30 MHz | 123,84 MHz | +12,629 ns | +0,472 ns |
| `afi_clk` (SDRAM del HPS) | 400 MHz | 717,36 MHz (restringida) | +1,730 ns | +0,143 ns |

Todos los relojes cumplen setup, hold, recovery y removal. El reloj del codec (`AUD_XCK`,
11,2896 MHz) sale del PLL de audio a su pin y no aparece entre los relojes analizados. En la
síntesis aislada el camino más lento de `clk_clk` era el MAC de `dsp_filter` (13,5 ns de 20 ns,
70,97 MHz); en el sistema completo la Fmax de 70,65 MHz es prácticamente la misma.

## 5. Potencia (PowerPlay Power Analyzer)

De `reproductor.pow.summary`. Condiciones por defecto: 25 °C de ambiente, dispositivo típico,
tasa de conmutación por defecto de 12,5 % y estimación *vectorless*.

| Componente | Potencia (mW) | % |
|---|---:|---:|
| Estática del núcleo | 416,58 | 64,4 % |
| Dinámica del núcleo | 148,76 | 23,0 % |
| E/S | 81,27 | 12,6 % |
| **Total** | **646,61** | 100 % |

**Confianza: baja** (*user provided insufficient toggle rate data*). El 99,5 % de las señales tomó
su actividad de la estimación *vectorless*, ninguna de una simulación. Las cifras sirven para
comparar bloques entre sí y como orden de magnitud, no como medición.

### 5.1 Por jerarquía

De *Thermal Power Dissipation by Hierarchy*. La potencia de cada bloque es dinámica (del bloque y
de su enrutamiento); la estática del dispositivo no se reparte por jerarquía.

| Bloque | Total (mW) | Del bloque (mW) | Enrutamiento (mW) |
|---|---:|---:|---:|
| HPS (`hps_0`): interfaz de la SDRAM DDR3 | 130,88 | 130,88 | 0,00 |
| `dsp_filter` (propio) | 20,70 | 14,46 | 6,24 |
| Interconexión Avalon | 8,86 | 5,72 | 3,14 |
| `bt_uart` (propio) | 4,21 | 3,43 | 0,78 |
| Controlador de reset | 3,43 | 0,01 | 3,42 |
| `vga_texto` (propio) | 3,41 | 2,31 | 1,10 |
| Audio Core | 1,21 | 1,03 | 0,18 |
| Audio Config | 0,81 | 0,55 | 0,26 |
| JTAG UART | 0,61 | 0,35 | 0,26 |
| PLL de audio | 0,54 | 0,24 | 0,30 |
| `hex_ctrl` (propio) | 0,50 | 0,24 | 0,26 |
| ADC Controller | 0,31 | 0,21 | 0,09 |
| Hub de depuración, PIO | 0,42 | 0,21 | 0,21 |
| Nivel superior (pines de E/S y su enrutamiento) | 45,02 | 35,00 + 2,82 estática | 7,20 |
| **Total de la jerarquía** | **220,89** | | |

Los cuatro módulos propios suman 28,82 mW (4,5 % del total); `dsp_filter` solo, 20,70 mW (3,2 %).

### 5.2 Por tipo de bloque y por reloj

| Tipo de bloque (*by Block Type*) | mW |
|---|---:|
| Interfaz DDR3 del HPS (cadena de retardo DQS, E/S DDR, FIFO de lectura, DLL) | 130,87 |
| E/S de propósito general | 37,90 |
| Registros | 25,91 |
| Habilitación de reloj | 10,74 |
| Lógica combinacional | 8,83 |
| M10K | 5,59 |
| Bloque DSP | 0,70 |
| PLL y JTAG | 0,34 |

| Dominio de reloj | Frecuencia | Dinámica del núcleo (mW) |
|---|---:|---:|
| `clk_clk` (toda la lógica en la FPGA) | 50 MHz | 51,65 |
| DQS de la SDRAM (4 grupos) y `afi_clk` | 400 MHz | 94,78 |
| `altera_reserved_tck` (JTAG) | 30 MHz | 0,47 |
| Sin reloj | — | 36,15 |

El reporte del Power Analyzer modela la parte FPGA del chip: del HPS cuenta la interfaz física de
la SDRAM y la corriente estática de sus rieles (`VCC_HPS`, 9,65 mA), pero no la actividad de los
núcleos ARM. Para eso Altera usa la hoja de estimación temprana (*Early Power Estimator*).

---

## 6. Efecto de la partición hardware/software

| Decisión | Costo en hardware | Lo que se gana |
|---|---|---|
| Los 3 filtros en `dsp_filter` | 1 279 ALMs (4 % de la FPGA, 30 % del sistema) y el único bloque DSP | 50 ciclos fijos por muestra (8,8 % del periodo de muestreo con los dos canales); el ARM no calcula ningún filtro. Poner uno o los tres en hardware cuesta lo mismo: comparten el núcleo y solo cambian los coeficientes |
| Ecualizador de 5 bandas en el mismo módulo | ~690 ALMs y ~1 600 registros más (estado de 5 etapas más por canal); ningún multiplicador | Un extra completo sin bloques DSP nuevos ni otro driver |
| MAC secuencial | 1 bloque DSP en lugar de 40 | Usa el 4,4 % del tiempo por canal; el paralelo no tendría beneficio audible |
| Estado del filtro en registros | 0 bits de memoria en bloque | Sin latencia de RAM; el costo aparece en registros (2 723, el 47 % de los del sistema) |
| `hex_ctrl` | 154 ALMs y 40 registros; sin memoria ni DSP | Conversión a decimal y segmentos sin trabajo del ARM; un componente en vez de 6 PIO |
| `vga_texto` en modo texto | 670 ALMs y 8 M10K (38 400 bits) | Sin framebuffer ni DMA; el ARM escribe solo caracteres |
| `bt_uart` con FIFO de 8 KiB | 209 ALMs y 9 M10K (67 584 bits, el 61 % de la memoria en bloque del sistema) | El ARM atiende el UART por bloques, no por byte |
| Volumen, tiempo, remuestreo y control en software | 0 | No justifican hardware: una multiplicación o un contador por muestra en el ARM a 800 MHz |
| JTAG UART como consola de depuración | 57,6 ALMs (1,4 %), 2 M10K, 0,61 mW | Medición del cambio de filtro y diagnóstico de la SD por el mismo cable USB-Blaster; no bloquea sin consola ([metodología 4.13](metodologia.md#413-consola-de-depuración-jtag_uart_0)) |
| Sin Nios V | 0 | Un procesador extra no tendría una función que el HPS no cubra |

**Lectura de los números.** El sistema usa el 13 % de los ALMs y el 5 % de la memoria en bloque
de la FPGA. Los cuatro módulos propios son el 55 % de la lógica usada; `dsp_filter` solo es el 30 %,
y su único bloque DSP es el multiplicador del filtro. Mover los filtros a hardware fue barato en
área porque el núcleo es secuencial y se reutiliza para los 8 biquads; el precio fue el tiempo de
diseño y verificación (modelo bit-exacto, testbenches) y no la FPGA.

El segundo bloque más grande no es propio: la interconexión Avalon ocupa 1 534 ALMs (36,5 %). Ese
costo sale de la partición: cada periférico en la FPGA (cuatro módulos propios, las IP de audio y
ADC, tres PIO y el JTAG UART) es un esclavo más del puente lightweight, con su decodificación de
direcciones y su adaptación de ancho y de reloj. Juntar los displays en `hex_ctrl` en vez de seis
PIO también ahorra entradas en esa interconexión.

La memoria en bloque es casi toda de los módulos propios: 61 % de los FIFOs de `bt_uart` y 35 % del
texto y la fuente de `vga_texto`. Los filtros no usan memoria porque su estado vive en registros.

En potencia pasa lo mismo que en área: la partición pesa poco. Casi dos tercios del total
(416,6 mW) son estática del dispositivo, que se paga igual con la FPGA vacía, y la parte dinámica
más grande es la interfaz DDR3 del HPS (130,9 mW), que existe por usar el ARM con su SDRAM y no
depende de qué se movió a hardware. La lógica propia suma 28,8 mW, el 4,5 % del total. Pasar los
filtros del ARM a `dsp_filter` costó unos 21 mW estimados.

Esa cifra de `dsp_filter` probablemente está inflada: la estimación *vectorless* propaga una
actividad por defecto a sus 2 723 registros sin saber que el módulo trabaja 50 de cada 1 133
ciclos por muestra y el resto del tiempo espera. El consumo real del filtro debería ser bastante menor; para
medirlo haría falta simular con actividad real (un VCD de Questa) y pasarlo al Power Analyzer. El
controlador de reset (3,4 mW, casi todo enrutamiento) es otro efecto de la estimación: una señal de
gran *fan-out* a la que se le supone actividad constante.
