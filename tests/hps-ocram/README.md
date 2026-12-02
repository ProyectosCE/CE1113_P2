# Prueba de carga en la OCRAM del HPS

Comprueba el flujo base de todo el software del ARM: compilar, cargar por JTAG con gdb y ejecutar
en los 64 KB de OCRAM (`0xFFFF0000`), sin preloader ni DDR3. Sus archivos de arranque los usan
también las demás pruebas en la placa (`audio-tono`, `hex-dsp`, `io-adc`).

| Archivo | Función |
|---|---|
| `start.S` | Arranque mínimo del Cortex-A9 (core 0): vectores, pila y salto a `main` |
| `ocram.ld` | Linker script: todo el programa en la OCRAM |
| `cargar.gdb` | Conecta al gdb-server, retiene el watchdog del BootROM, carga el ELF y para en `main` |
| `ocram-test.gdb` | Prueba de acceso del depurador a la OCRAM sin programa: escribe y relee los 16 bloques de 4 KB |
| `main.c` | Escribe y verifica 40 KB de la OCRAM y deja una firma con el resultado |

## Pasos

Requisito: la placa encendida y conectada por USB-Blaster.

```bash
cd tests/hps-ocram
arm-none-eabi-gcc -mcpu=cortex-a9 -marm -O1 -g -nostdlib -ffreestanding \
    -T ocram.ld start.S main.c -o hps-ocram.elf

# Terminal 1: gdb-server
../../scripts/hps/gdb-server.sh

# Terminal 2: prueba de acceso a la OCRAM (opcional) y carga del programa
gdb-multiarch -batch -x ocram-test.gdb      # debe terminar con "Bloques de 4 KB con falla: 0 de 16"
gdb-multiarch -x cargar.gdb hps-ocram.elf
(gdb) continue
# Ctrl+C después de unos segundos:
(gdb) p/x firma        # 0xc0ffee00 = los 40 KB se leen y escriben bien
(gdb) p contador       # aumenta entre dos lecturas: el programa sigue corriendo
```

Si `firma` vale `0xDEAD....`, los 16 bits bajos cuentan las palabras que fallaron.
