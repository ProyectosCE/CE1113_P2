# Instituto Tecnológico de Costa Rica

## Co-diseño Hardware/Software de SoC con Hardware Personalizado para Reproductor de Audio Avanzado

## Sistemas Empotrados (CE1113)

---

### Estudiantes

- José Bernardo Barquero Bonilla (2023150476)
- Jose Eduardo Campos Salazar (2023135620)
- Jimmy Feng Feng (2023060347)
- Alexander Montero Vargas (2023166058)

### Profesor

- Jeferson González Gómez <jgonzalez@itcr.ac.cr>

---

### Objetivo

Mediante el desarrollo de este proyecto el estudiante aplicará los conceptos de diseño a nivel de sistema (System Level Design) y co-diseño hardware/software mediante el modelado, análisis de trade-offs y implementación de un sistema en chip (SoC) para un reproductor de audio portable avanzado.

Al finalizar este proyecto, el estudiante habrá puesto en práctica metodologías modernas de diseño de sistemas embebidos, incluyendo la toma de decisiones arquitecturales sobre la partición hardware/software, así como aplicado técnicas de programación de bajo nivel Bare Metal y diseño de hardware personalizado.

---

### Descripción del sistema

Reproductor de audio WAV sobre la tarjeta **DE1-SoC** (Cyclone V SoC):

- **HPS (ARM Cortex-A9) en bare metal:** lectura de canciones desde la microSD, metadatos,
  lógica de reproducción, selección de filtros e interfaz de usuario.
- **FPGA (Platform Designer):** salida de audio por el codec WM8731, botones con interrupción,
  switches, ADC para el volumen, y hardware propio: controlador de displays de 7 segmentos
  (`hex_ctrl`), filtro de audio (`dsp_filter`, los tres filtros y un ecualizador de 5 bandas),
  pantalla VGA de texto (`vga_texto`) y UART para el módulo Bluetooth HC-06 (`bt_uart`).

Compila para la DE1-SoC y también para la DE10-Standard (mismo diseño, pines por placa).

Arquitectura, decisiones de diseño y estado de cada módulo: [`docs/README.md`](docs/README.md).

### Estado

El reproductor funciona en las dos placas: canciones WAV desde la microSD con metadatos, controles
por botones con interrupción, tiempo en los 7 segmentos, información en VGA, filtros en hardware
seleccionados por switches, volumen por potenciómetro, arranque autónomo desde la SD (sin PC) y
streaming por Bluetooth con SW9. Lo pendiente está en la sección 6 de
[`docs/README.md`](docs/README.md#6-qué-falta).

---

### Documentación

| Para... | Ver |
|---|---|
| Empezar: instalar, compilar y correr el reproductor | [`docs/GUIA_INICIO.md`](docs/GUIA_INICIO.md) |
| Arquitectura, módulos y estado | [`docs/README.md`](docs/README.md) |
| Reglas de colaboración y flujo de Git | [`CONTRIBUTING.md`](CONTRIBUTING.md) |
| Compilar el hardware, mapa de memoria | [`Reproductor/README.md`](Reproductor/README.md) |
| Arranque autónomo desde la microSD | [`Reproductor/ARRANQUE_SD.md`](Reproductor/ARRANQUE_SD.md) |
| Software del ARM | [`Reproductor/sw/README.md`](Reproductor/sw/README.md) |
| Filtro DSP: diseño, modelo en Python y vectores de prueba | [`docs/dsp/README.md`](docs/dsp/README.md) |
| UART Bluetooth (`bt_uart`) y protocolo | [`Reproductor/docs/bt_uart/especificacion.md`](Reproductor/docs/bt_uart/especificacion.md) |
| Scripts de línea de comandos (Quartus, USB-Blaster, SD) | [`scripts/README.md`](scripts/README.md) |

### Estructura del repositorio

```
CE1113_P2/
├── Reproductor/        el proyecto: sistema de Platform Designer, pines por placa, hardware
│                       propio (ip/), software del ARM (sw/) y Makefile
├── ClienteBT/          cliente en Python (PC) que transmite audio al reproductor por Bluetooth
├── tests/              simulación del hardware propio (hw/) y pruebas en la placa
├── dsp/                modelo del filtro DSP en Python: código, pruebas y vectores de prueba
├── scripts/            scripts de Quartus, HPS (gdb-server, imagen SD), DSP y Nios V
├── docs/               arquitectura y estado, guía de inicio, convenciones de Git (development/)
│                       y documentación del DSP (dsp/)
├── ejemplo-blink/      ejemplos de referencia (no son parte del reproductor)
└── ejemplo-niosv/
```

### Inicio rápido

Con el entorno instalado (ver la guía de inicio) y la placa conectada. Por JTAG, para desarrollar:

```bash
cd Reproductor
make hw && make prog    # hardware (BOARD=de10 para la DE10-Standard)
make gdbserver          # terminal 1
make consola            # terminal 2
make sw && make load    # terminal 3: software del ARM
```

Arranque autónomo: `make sd BOARD=de1-soc` genera la imagen y la graba en la microSD (pide
confirmar el dispositivo); ver [`Reproductor/ARRANQUE_SD.md`](Reproductor/ARRANQUE_SD.md).

---

### Licencia

MIT (ver [`LICENSE`](LICENSE)).
