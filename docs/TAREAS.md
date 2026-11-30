# Lo que falta: tareas para el grupo

La base está lista y probada en la placa: todo el hardware integrado en Platform Designer, el
software corriendo en el ARM y una prueba por cada bloque (ver [`README.md`](README.md)).
Este documento divide el trabajo en paquetes independientes para repartirlos; las casillas marcadas
están hechas (estado al 2026-11-29).

**Entrega: 2 de diciembre de 2026.** Prioridad: primero lo que bloquea la demostración
(reproducir canciones de la SD con filtros), después pantalla, arranque desde SD, reportes y
documentación.

---

## 1. Mapa de dependencias

```mermaid
flowchart LR
    A["A. SD + FAT32"] --> B["B. WAV, metadatos y remuestreo"]
    B --> C["C. Reproducción completa"]
    D["D. Filtros (HW + SW)"] --> C
    E["E. Volumen"] --> C
    C --> F["F. Pantalla externa"]
    A --> G["G. Arranque desde la SD"]
    C --> I["I. Reportes de recursos y potencia"]
    D --> I
    H["H. Limpieza del sistema"] --> I
    C & D & F & G & I --> J["J. Documentación y entrega"]
```

A, D, E, F y H pueden empezar ya, en paralelo. B depende de A (aunque el parser WAV se puede
escribir y probar antes con un arreglo en memoria). C integra todo.

---

## 2. Paquetes de trabajo

Cada paquete indica archivos, qué hay que hacer y cuándo se considera terminado. Sugerencia: un
issue de GitHub por paquete (o por viñeta grande) y una rama `feature/...` por issue.

### A. Lectura de la microSD (SD/MMC + FAT32) — riesgo alto, empezar ya

**Archivos:** `Reproductor/sw/drivers/sdmmc.c/.h`, `Reproductor/sw/reproductor/fat.c/.h`

- [x] `sdmmc_iniciar()`: inicializar la tarjeta con el controlador SD/MMC del HPS (`0xFF704000`):
      CMD0, CMD8, ACMD41, CMD2, CMD3, CMD7, cambio a bus de 4 bits. Referencia: *Cyclone V HPS
      Technical Reference Manual*, capítulo SD/MMC. En la fase 1 el BootROM ya dejó reloj y pines
      del controlador configurados al intentar arrancar desde la SD (hay que comprobarlo).
- [x] `sdmmc_leer()`: lectura de bloques de 512 bytes (CMD17/CMD18) desde el FIFO del controlador.
- [x] `fat_montar()`: MBR → primera partición FAT32 → sector de arranque (BPB).
- [x] `fat_contar_wav()`, `fat_nombre_wav()`, `fat_abrir_wav()`, `fat_leer()`: recorrer el
      directorio raíz y la cadena de clusters.
- **Terminado cuando:** con una SD de prueba, la consola lista los ≥10 `.wav` y se puede leer
  cualquiera de principio a fin comparando unos bytes con la PC.
- **Ojo:** la memoria es la OCRAM (64 KB): un bloque o un cluster de buffer, no archivos enteros.
  Si se quiere usar una biblioteca FAT (por ejemplo FatFs) con un `diskio` propio sobre `sdmmc.c`,
  consultarlo antes con el profesor (el enunciado pide minimizar bibliotecas de abstracción).

### B. WAV, metadatos y remuestreo

**Archivos:** `Reproductor/sw/reproductor/wav.c/.h`, `remuestreo.c/.h`, script de canciones

- [x] `wav_abrir()`: validar `RIFF`/`WAVE`, chunk `fmt ` (PCM, 16 bits, mono/estéreo, 8/16/44.1 kHz),
      buscar `LIST`/`INFO` (`INAM` título, `IART` artista, `IPRD` álbum) y `data`; calcular la
      duración.
- [x] `remuestreo`: interpolación lineal 8 kHz y 16 kHz → 44.1 kHz (el codec trabaja fijo a 44.1 kHz).
      Mono → estéreo duplicando la muestra.
- [ ] Script (por ejemplo `scripts/canciones/preparar.sh`) que convierta audios a WAV 16 bits con
      metadatos usando `ffmpeg -metadata title=... artist=... album=...`, en las tres frecuencias.
- [ ] Preparar la SD de demostración: ≥10 canciones, al menos una en 8 kHz y otra en 16 kHz.
- **Terminado cuando:** la consola imprime frecuencia, canales, duración, título, artista y álbum
  de cada canción, y las de 8/16 kHz suenan a la velocidad correcta.

### C. Reproducción completa

**Archivos:** `Reproductor/sw/reproductor/player.c`, `Reproductor/sw/main.c`, `drivers/audio.c`

- [x] Reemplazar `tono_siguiente()` por las muestras del WAV (lectura con doble buffer desde la SD).
- [x] Audio por interrupción (`IRQ_AUDIO`, GIC ID 72) en vez de sondeo, para no cortar mientras se
      lee la SD.
- [x] Al cambiar de canción: cerrar, abrir el siguiente WAV y leer metadatos (< 2 s).
- [x] Reproducción continua: al terminar una canción pasar a la siguiente.
- [x] Estéreo real: canal izquierdo y derecho por separado por filtros y volumen.
- **Terminado cuando:** play/pausa/stop/anterior/siguiente funcionan con canciones reales, sin
  cortes audibles, y el tiempo en los displays coincide con el de la canción.

### D. Filtros — los tres en hardware propio

**Archivos:** `Reproductor/ip/dsp_filter/dsp_filter.sv`, `tests/hw/tb_dsp_filter.sv`,
`tests/hw/cocotb/`, `Reproductor/sw/reproductor/filtros.c`

Los tres filtros van en `dsp_filter` (hardware propio); ninguno en software. Todos usan el mismo
núcleo: una cascada de biquads (IIR de segundo orden) que solo cambia en los coeficientes; desde la
Fase 8 son 8 etapas, para el ecualizador de 5 bandas que va después del filtro.
SW[1:0]: 0 = bypass, 1 = pasa-altos, 2 = pasa-banda, 3 = ecualizador de 3 bandas. SW2: ecualizador
de 5 bandas; SW3-SW7: sus bandas.

- [x] Elegir y diseñar los filtros: pasa-altos IIR (800 Hz), pasa-banda (300–3000 Hz) y
      ecualizador de 3 bandas. Diseño en Python, comparación FIR contra IIR y modelo bit-exacto en
      punto fijo con vectores de prueba ([`dsp/README.md`](dsp/README.md)).
- [x] **Filtro en hardware:** núcleo biquad en `dsp_filter.sv` (un solo archivo: MAC secuencial,
      estado separado por canal, redondeo y saturación como el modelo), `VERSION` `0x02`.
      Sintetizado a 50 MHz con 7,3 ns de margen; con 8 etapas (`0x03`), 5,9 ns
      ([`dsp/sintesis-modulo.md`](dsp/sintesis-modulo.md)).
- [x] Testbench: la salida coincide con los vectores del modelo en Python (impulso, escalón,
      senos, saturación, chirp, ruido) y con el modelo directamente (39 pruebas de cocotb). Casos y
      resultados en [`../tests/hw/README.md`](../tests/hw/README.md), antes de integrar.
- [x] `filtros.c` y `dsp.c`: al cambiar SW[1:0], cargar los coeficientes del filtro elegido en
      `dsp_filter` y procesar los dos canales (bit CANAL de CTRL). Tabla generada desde el modelo
      (`coeficientes_dsp.h`), prueba en la PC (`tests/filtros-pc/`) y prueba bit a bit en la placa
      (`tests/hex-dsp/`).
- [x] Medir que el cambio de filtro es < 100 ms y que el bypass no distorsiona: 95,8 ms medidos y,
      en bypass, salida igual a la entrada ([`dsp/integracion-soc.md`](dsp/integracion-soc.md)).
- [ ] Extensión (crédito extra, confirmar con el profesor): ecualizador de 5 bandas con el mismo
      núcleo biquad. Hechos sin placa: diseño y modelo (bandas de 100 Hz a 10 kHz, −12 dB, margen
      de 2 bits entre etapas), RTL de 8 etapas (versión `0x03`), verificación (39 pruebas de cocotb
      y 16 casos en Questa), síntesis en las dos placas y firmware con SW2-SW7 (`filtros-pc`
      22/22). Falta en la placa: `tests/hex-dsp/` (8 pruebas), escucha y tiempo de cambio.
- **Terminado cuando:** con SW[1:0] se escuchan claramente los 4 modos y hay evidencia (gráficas
  de respuesta en frecuencia, capturas) para el README.

### E. Volumen

**Archivos:** `Reproductor/sw/reproductor/volumen.c`

- [ ] Curva logarítmica (tabla) en vez de lineal; filtrar el ruido del ADC (±3 cuentas).
- **Terminado cuando:** el volumen cambia de forma pareja en todo el recorrido del potenciómetro.

### F. Pantalla externa con metadatos — requisito, pospuesto en la base

- [x] Elegir la pantalla (VGA es la opción natural en la DE1-SoC; la placa no trae LCD).
- [x] Platform Designer: controlador VGA de texto propio, `vga_texto_0` en `0x8000` (en lugar de los
      IP del University Program), con sus pines VGA.
- [x] Driver `drivers/vga.c` y `pantalla.c`: título, artista, álbum, duración, canción N/M, estado y
      filtro.
- **Terminado cuando:** la pantalla muestra la información de la canción actual y se actualiza al
  cambiar de canción, estado o filtro.

### G. Arranque desde la SD (< 10 s tras el reset)

Con la carga por JTAG, un reset borra el programa, así que este requisito necesita la fase 2.

- [ ] Preloader: U-Boot SPL para la DE1-SoC (`socfpga_de1_soc_defconfig` de U-Boot; usa la misma
      configuración de DDR3 que el sistema, tomada de la GHRD de Terasic).
- [ ] SD con una partición tipo `A2` (preloader + programa) y la partición FAT32 con las canciones.
- [ ] El programa debe arrancar solo: revisar que `start.S` no dependa de nada que hoy hace gdb.
- [ ] Programar la FPGA desde la SD o desde la memoria de configuración, para no depender de la PC.
- **Terminado cuando:** con la placa desconectada de la PC, al encender o presionar reset el
  reproductor está listo en < 10 s.

### H. Limpieza del sistema

- [x] `av_config`: se deja *DE Board* en DE10-Standard (el mismo codec WM8731); probado en las dos
      placas.
- [ ] `jtag_uart_0`: justificarlo en la documentación (depuración) o quitarlo antes de la entrega.
- [x] Borrar `Reproductor/ip/presets/NewPreset_1.qprs` (DDR3 genérica, no corresponde a la placa).
- [ ] Renombrar `tests/inc0-hps/` e `tests/inc2-audio/` a nombres descriptivos y actualizar referencias.

### I. Reportes de recursos y potencia

- [ ] Recursos del sistema completo y del `dsp_filter` por separado (ALMs, registros, memoria,
      bloques DSP): `Reproductor/output_de1/reproductor.fit.rpt` (DE10: `output_de10/`), *Resource Utilization by Entity*.
      `dsp_filter` ya está reportado en [`dsp/sintesis-modulo.md`](dsp/sintesis-modulo.md)
      (`scripts/hw/reporte-dsp.sh`); el sistema completo se reporta con la versión final.
- [ ] Potencia del sistema con *PowerPlay Power Analyzer* (`quartus_pow`).
- [ ] Análisis: costo en recursos de tener el filtro en hardware frente a software.

### J. Documentación y entrega

- [ ] Documento de diseño de software: módulos, API de cada driver y módulo, requisitos y lista de
      cumplimiento (usar la tabla de requisitos de [`README.md`](README.md), sección 6.2).
- [ ] Metodología de diseño: alternativas evaluadas y justificación de la partición HW/SW (las
      decisiones están en [`README.md`](README.md), sección 2).
- [ ] Hardware propio: diagrama de bloques, registros, mapa de memoria, diagramas de tiempo de
      `dsp_filter` y `hex_ctrl`.
- [ ] Herramientas de ingeniería: scripts y modelos creados (Makefile, `scripts/`, diseño de filtros).
- [ ] README final: instalación, compilación, uso, diagramas de arquitectura, evidencias de los
      filtros, capturas y video de demostración.
- [ ] Presentación funcional (60 % de la nota).

---

## 3. Reparto sugerido

Ajustar al tamaño del grupo. Con cuatro personas, por ejemplo:

| Persona | Paquetes | Perfil |
|---|---|---|
| 1 | A, luego G | Bajo nivel del HPS (registros SD/MMC, arranque) |
| 2 | B, luego C | Formatos de archivo, flujo de audio, integración |
| 3 | D (diseño, hardware, testbench y `filtros.c`), luego I | HDL y DSP |
| 4 | E, F, H | Software y Platform Designer |
| Todos | J | Cada uno documenta lo suyo; una persona consolida |

Una sola persona a la vez debe modificar `reproductor.qsys` (ver la guía de colaboración).

---

## 4. Requisitos del enunciado y su estado

| Requisito | Paquete | Estado |
|---|---|---|
| ≥10 canciones WAV en la SD, por el HPS | A, B | Lectura lista; la SD de prueba tiene 7 canciones |
| WAV 16 bits, 8/16/44.1 kHz | B | Listo (remuestreo probado en la PC); en la placa se probaron WAV de 44.1 kHz |
| Metadatos: título, artista, álbum, duración | B, F | **Hecho** (consola y VGA) |
| Botones con interrupción: play, pausa, stop, anterior, siguiente | C | **Hecho** |
| Estado de reproducción visible | F | **Hecho** (LEDs, consola y VGA) |
| Reproducción continua | C | **Hecho** |
| Tiempo MM:SS en 7 segmentos, manejado por hardware | — | **Hecho** (`hex_ctrl`) |
| Metadatos, número de canción y filtro en pantalla externa | F | **Hecho** (`vga_texto`) |
| ≥3 filtros por switches, uno en HDL propio verificado aisladamente | D | **Hecho**: los tres en `dsp_filter`, verificados en simulación y en la placa |
| Cambio de filtro < 100 ms; bypass sin distorsión | D | **Hecho**: 95,8 ms medidos; bypass igual a la entrada |
| Volumen con potenciómetro por el ADC | E | Funciona (lineal; falta la curva logarítmica) |
| Audio por la FPGA (IP de audio), no por el HPS | — | **Hecho** |
| Respuesta a botones < 200 ms; cambio de canción < 2 s | C | Funciona; pendiente de medir |
| Operativo en < 10 s tras el reset | G | Pendiente |
| Sin componentes injustificados | H | Pendiente (`jtag_uart_0`) |
| Reporte de recursos y potencia | I | Parcial (`dsp_filter` reportado; faltan el sistema final y la potencia) |
| Documentación, README, Git (convención de commits, ramas, issues) | J | En curso |
