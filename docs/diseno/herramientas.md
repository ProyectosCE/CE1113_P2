# Herramientas de ingeniería

Herramientas usadas en el proyecto y todo lo que el grupo creó o modificó para resolverlo:
scripts, modelos, ecuaciones y generadores.

---

## 1. Herramientas usadas

| Herramienta | Versión | Uso en el proyecto |
|---|---|---|
| Quartus Prime Lite | 25.1std | Síntesis, fitter, timing (`quartus_sta`), programación por JTAG, RBF (`quartus_cpf`), potencia (`quartus_pow`) |
| Platform Designer (`qsys-generate`) | 25.1std | Integración del SoC: HPS, IP de audio, ADC, PIO, JTAG UART y los 4 componentes propios |
| IP del University Program | Incluidos en 25.1std | Audio Core, Audio Clock, Audio and Video Config, ADC Controller |
| Questa Altera Starter FPGA Edition | 2025.2 | Testbenches autoverificables de `hex_ctrl`, `dsp_filter` y `bt_uart` |
| Verilator | 5.020 (lint, CI) y 5.040 (cocotb) | Lint de todo el HDL propio; simulador para cocotb |
| cocotb | 2.0.1 | Verificación de `dsp_filter` contra el modelo en Python |
| Docker | — | Imagen con Verilator, cocotb y el entorno de Python, igual para todo el grupo |
| GTKWave | — | Formas de onda de las simulaciones de cocotb |
| WaveDrom | — | Diagramas de tiempo de `dsp_filter` (`docs/dsp/img/*.json`) |
| Python + NumPy/SciPy/Matplotlib | Ver `dsp/requirements.txt` | Diseño de filtros, modelo en punto fijo, vectores, gráficas, cliente Bluetooth |
| pytest | — | Pruebas del modelo DSP |
| `gcc-arm-none-eabi` | 14.2.1 | Compilador del firmware del ARM (bare metal) |
| `gdb-multiarch` + gdb-server de Ashling (RiscFree, incluido en Quartus) | 17.1 | Carga y depuración del ARM por JTAG |
| U-Boot | v2025.01 | SPL y cargador para el arranque autónomo desde la SD |
| `mtools`, `dosfstools`, `sfdisk` | — | Imagen de la SD sin montar ni `sudo` |
| `ffmpeg` | — | Conversión de canciones a WAV de 16 bits con metadatos `LIST/INFO` |
| Git + GitHub | — | Repositorio, ramas, issues, pull requests |
| GitHub Actions | — | CI: formato de commits, lint del HDL, compilación del firmware, pruebas |
| Mermaid | — | Diagramas de la documentación |

---

## 2. Scripts y automatización creados

### 2.1 Makefile del reproductor (`Reproductor/Makefile`)

Un solo punto de entrada para todo el flujo, para las dos placas (`BOARD=de1-soc | de10-standard`):

| Target | Qué hace |
|---|---|
| `make hw` | `qsys-generate` → proyecto de Quartus → pines de la DDR3 del HPS → compilación completa |
| `make prog` | Programa la FPGA por JTAG |
| `make sw` | Compila el firmware, genera el BIN y valida OCRAM y BIN |
| `make load` / `make debug` | Programa la FPGA, carga el firmware y lo ejecuta o se detiene en `main` |
| `make gdbserver`, `make consola` | gdb-server del Cortex-A9 y consola JTAG UART |
| `make report` | Resumen de recursos |
| `make rbf`, `make artifacts` | RBF comprimido y artefactos del arranque por placa |
| `make uboot`, `make img`, `make sd` | U-Boot, imagen de la SD y grabación con confirmación |
| `make test-bt-uart`, `make test-ocram-guard`, `make test-fat-music` | Pruebas |

El paso de los pines de la DDR3 (`hps_sdram_p0_pin_assignments.tcl` entre el análisis y el
fitter) se automatizó porque sin él el fitter falla con errores de E/S en `memory_*`.

### 2.2 `scripts/`

| Script | Creado para |
|---|---|
| `general/build.sh`, `create-project.sh` | Crear y compilar un proyecto de Quartus desde fuentes, pines y un `.qsys`, sin la interfaz gráfica |
| `general/program.sh`, `terminal.sh`, `env.sh` | Programar, consola JTAG UART y entorno (Quartus, Questa, licencia) |
| `hps/gdb-server.sh` | Arrancar el gdb-server de Ashling para el Cortex-A9 |
| `hps/crear_imagen_sd.sh` | Imagen MBR con `LOADER`, `SYSTEM` y `MUSIC`, con verificación de firmas, tamaños y hashes y un manifiesto |
| `hps/grabar_imagen_sd.sh` | Grabar la imagen pidiendo confirmar el dispositivo; en actualizaciones conserva `MUSIC` |
| `hw/docker.sh` + `Dockerfile` | Lint y simulación con las mismas versiones en todas las máquinas |
| `hw/reporte-dsp.sh` | Recursos y timing de `dsp_filter` desde la compilación |
| `dsp/setup-env.sh` | Entorno virtual de Python del modelo |
| `Reproductor/seleccionar_placa.sh`, `ejecutar_placa.sh` | Elegir la placa y cargar por JTAG |
| `Reproductor/sw/arranque/reporte_ocram.sh`, `verificar_bin.sh` | Reporte de uso de la OCRAM y validación del BIN |
| `tests/hw/sim.sh` | Simulación de los testbenches en Questa |
| `tests/filtros-pc/ejecutar.sh` | Prueba de `filtros.c` en la PC |

### 2.3 Generadores

| Generador | Salida | Por qué |
|---|---|---|
| `dsp/model/generate_vectors.py` | `dsp/vectors/` (coeficientes, entrada y salida esperada en `$readmemh`) | Los testbenches comparan el RTL con el modelo |
| `dsp/model/generate_c_header.py` | `Reproductor/sw/reproductor/coeficientes_dsp.h`, `tests/hex-dsp/vectores_dsp.h` | El firmware y la prueba en placa usan exactamente los coeficientes del modelo |
| `Reproductor/ip/vga_texto/gen_fuente.py` | `vga_fuente.sv` (ROM de la fuente) | Fuente de 8 × 16 con letras del español y símbolos del reproductor |
| `Reproductor/sw/arranque/boot.cmd` → `boot.scr` | Script de U-Boot | Carga del RBF y del firmware con verificación de tamaño |

### 2.4 Otras herramientas propias

| Herramienta | Uso |
|---|---|
| `ClienteBT/main.py` | Cliente con interfaz gráfica (Tkinter) que convierte cualquier WAV a μ-law de 8 kHz y lo transmite al reproductor por Bluetooth |
| `Reproductor/sw/tests/configurar_hc06_115200.py` | Configura el HC-06 a 115200 bit/s (`AT+BAUD8`) |
| `Reproductor/sw/tests/eco_bt.py` | Prueba de eco del enlace Bluetooth |
| `.github/workflows/ci.yml`, `dsp-modelo.yml` | CI del repositorio |

---

## 3. Modelos y ecuaciones

### 3.1 Biquad (forma directa I)

```
y[n] = b0·x[n] + b1·x[n−1] + b2·x[n−2] − a1·y[n−1] − a2·y[n−2]
```

Los coeficientes de cada filtro (pasa-altos, pasa-banda, *shelving* y *peaking*) se calculan con
las fórmulas del *Audio EQ Cookbook* (R. Bristow-Johnson) en `dsp/model/biquad_design.py`, a
partir de la frecuencia, la ganancia y el factor Q. Un filtro es estable si sus polos están dentro
del círculo unitario (`|p| < 1`), lo que se verifica para cada etapa
([diseño](../dsp/diseno-filtros-flotante.md#5-estabilidad)).

### 3.2 Punto fijo

| Magnitud | Formato |
|---|---|
| Muestras de entrada y salida | Q1.15 (16 bits) |
| Coeficientes | Q3.15 (18 bits): valor = entero / 2¹⁵, rango [−4, 4) |
| Estado entre etapas | 24 bits: la muestra entra multiplicada por 2⁶ (2 bits de margen) |
| Acumulador | 48 bits |

Redondeo de cada etapa con realimentación del error (el residuo se suma en la muestra siguiente)
y saturación a 24 bits; a la salida, redondeo de 6 bits y saturación a 16:

```
y_etapa = sat24((acc + residuo) >> 15)        salida = sat16((x + 2⁵) >> 6)
```

El modelo `dsp/model/fixed_model.py` hace exactamente estas operaciones y es la referencia
bit a bit del RTL ([modelo en punto fijo](../dsp/modelo-punto-fijo.md)).

### 3.3 Presupuesto de ciclos del filtro

```
ciclos disponibles = f_reloj / f_muestreo = 50 MHz / 44,1 kHz ≈ 1133
ciclos por muestra = 1 + 8 etapas × (5 MAC + 1 cierre) + 1 = 50
ocupación estéreo  = 2 × 50 / 1133 ≈ 8,8 %
```

### 3.4 Tiempo de cambio de filtro

El cambio se oye cuando sale del codec la primera muestra filtrada con los coeficientes nuevos,
así que el tiempo es lo que ya estaba encolado más una vuelta del lazo:

```
t_cambio = (muestras en la cola + FIFO del codec + muestras de la vuelta) / 44 100
```

En el peor caso la cola está llena. Con la cola de 4096 que se usó al medir, (4095 + 128) / 44 100
= 95,8 ms, lo mismo que se midió en la placa
([integración](../dsp/integracion-soc.md#5-tiempo-de-cambio-de-filtro)). La cola actual es de
2048 (se redujo para dejar OCRAM al Bluetooth): (2047 + 128) / 44 100 ≈ 49 ms. Los dos cumplen
los 100 ms.

### 3.5 Reloj del codec

```
f_muestreo = AUD_XCK / 256 = 11,2896 MHz / 256 = 44 100 Hz
```

### 3.6 Remuestreo lineal

Para una canción a `f_in`, cada muestra de salida a 44,1 kHz se interpola entre las dos muestras
de entrada que la rodean:

```
paso = f_in / 44 100           t ← t + paso en cada muestra de salida
y = x[k] + (t − k)·(x[k+1] − x[k]),   k = ⌊t⌋
```

### 3.7 Volumen

```
factor = min(ADC, 3300) · 2¹⁵ / 3300      (Q15: 1,0 con el potenciómetro a 3,3 V)
y = (x · factor) >> 15
```

### 3.8 Audio por Bluetooth

Ancho de banda del enlace con G.711 μ-law (8 bits a 8 kHz) en tramas de 96 muestras con 6 bytes
de cabecera y CRC, y 10 bits por byte en el UART 8N1:

```
(96 + 6) bytes / 12 ms × 10 bits ≈ 85 kbit/s  <  115,2 kbit/s del HC-06
```

PCM de 16 bits a 8 kHz necesitaría unos 170 kbit/s y no cabe; por eso se comprime con μ-law.
