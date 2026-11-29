# Arranque autónomo desde SD (Hitos 3 a 8)

Este documento registra la cadena de arranque autónomo para la DE1-SoC y la
DE10-Standard. El reproductor continúa siendo bare metal: no hay Linux, kernel
ni `rootfs`, y la aplicación permanece enlazada para la OCRAM en `0xFFFF0000`.
El arranque en frío se validó físicamente en DE1 con el layout anterior; el
layout actualizado de particiones debe volver a probarse en hardware.

## Cadena resultante

```text
Boot ROM -> SPL en A2 -> U-Boot en DDR3 -> boot.scr en SYSTEM
         -> reproductor.rbf -> puentes HPS-FPGA
         -> reproductor.bin en OCRAM -> _start -> main()
```

La UART usa 115200, 8N1 y sin control de flujo. El puerto del equipo de prueba
con la DE1-SoC fue `/dev/ttyUSB0`.

## Hito 3: SPL y U-Boot moderno

Se fijó U-Boot **v2025.01**, commit
`6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72`. Cada placa usa su propio
`defconfig`, QTS y directorio de build:

| Placa | Defconfig | Build externo |
|---|---|---|
| DE1-SoC | `socfpga_de1_soc_defconfig` | `~/build/uboot-de1soc` |
| DE10-Standard | `socfpga_de10_standard_defconfig` | `~/build/uboot-de10-standard` |

El Makefile configura y compila la variante elegida:

```bash
make uboot BOARD=de1-soc
make uboot BOARD=de10-standard
```

Cambios de configuración necesarios respecto al `defconfig`:

- U-Boot se carga desde el sector absoluto `0xA00` de la SD. Es el sector
  `0x200` dentro de A2, cuya base es `0x800`.
- `CONFIG_BOOTCOMMAND` carga y ejecuta `boot.scr` desde `mmc 0:1`.
- `CONFIG_BOOTDELAY=2` se conserva para permitir diagnóstico por UART.
- EFI y `mkeficapsule` se deshabilitan: este flujo no usa UEFI y así no añade
  una dependencia innecesaria de GnuTLS al build de DE10.

Configuración relevante comprobada en el build:

```text
CONFIG_SYS_MMCSD_RAW_MODE_U_BOOT_USE_SECTOR=y
CONFIG_SYS_MMCSD_RAW_MODE_U_BOOT_SECTOR=0xa00
CONFIG_BOOTCOMMAND="mmc dev 0; if fatload mmc 0:1 ${scriptaddr} boot.scr; then source ${scriptaddr}; else echo ERROR FATAL: No se encontro boot.scr en mmc 0:1; fi"
```

Los QTS upstream de DE1 y DE10 no son intercambiables: difieren en DDR3,
PLL, pinmux e IOCSR. Por eso una imagen DE10 no reutiliza el SPL de DE1. En la
DE1, la DDR3 coincide con la configuración QTS incluida en U-Boot:
400 MHz, bus de 32 bits, 15 bits de fila, 10 de columna, 8 bancos, una fila de
chips, CL=7, tRCD=6, tRP=6, tRAS=15, tRFC=120 y tREFI=3120. Esto corresponde a
dos ISSI IS43TR16256A de 256M x 16 (1 GiB total). La prueba física confirmó
`DRAM: 1 GiB`.

Importante: se reutilizaron las cabeceras QTS mantenidas por U-Boot para la
DE1-SoC. La geometría y tiempos DDR sí coinciden exactamente con el handoff del
proyecto, pero el pinmux y los PLL generales no fueron regenerados literalmente
desde `hps.xml`. Esta es una desviación documentada del enunciado original del
Hito 3; no bloqueó SD, UART ni DDR y quedó validada en hardware, pero debe
revisarse si se habilita otro periférico dedicado del HPS.

Artefactos del build usado:

| Artefacto | Bytes | SHA-256 |
|---|---:|---|
| `spl/u-boot-spl-dtb.bin` | 51 610 | `ef0c9c4ff30c8bd52d3de931a5ac302217a4d8975d3b638be64d932fe5b1c6f5` |
| `u-boot.img` | 397 388 | `e688863c5ccacdf70d471878d19afc2d1f7a233e9716398bc67261923590b2e8` |
| `u-boot-with-spl.sfp` | 659 532 | `80b036bf780be418f8b0ea354b980014106676fded33257892943e3e097363f8` |

El SPL crudo ocupa menos de 60 KiB. El `.sfp` contiene cuatro imágenes Boot ROM
separadas 64 KiB; la firma `AS01` se comprobó en `0x40`, `0x10040`, `0x20040`
y `0x30040`. U-Boot comienza en `0x40000` dentro de A2.

### Dependencias recomendadas durante la implementación

El registro de implementación de los Hitos 3 y 4 recomendó instalar exactamente
estos paquetes de Ubuntu/Debian:

```bash
sudo apt update
sudo apt install -y \
  device-tree-compiler bison flex swig \
  libssl-dev python3-dev python3-setuptools \
  mtools dosfstools fdisk
```

| Paquete | Uso en este flujo |
|---|---|
| `device-tree-compiler` | Compilar y manipular los Device Trees de U-Boot (`dtc`). |
| `bison`, `flex` | Generar los analizadores usados durante el build de U-Boot. |
| `swig` | Generar enlaces que requieren algunas herramientas internas de U-Boot. |
| `libssl-dev` | Cabeceras y biblioteca criptográfica para herramientas como `mkimage`. |
| `python3-dev`, `python3-setuptools` | Soporte Python de build y herramientas auxiliares. |
| `mtools` | `mcopy`, `mdir` y acceso FAT dentro de la imagen sin montar ni usar `sudo`. |
| `dosfstools` | Crear `SYSTEM` FAT32 mediante `mkfs.vfat`. |
| `fdisk` | Proporcionar `sfdisk` para crear y releer la tabla MBR. |

`apt update` actualiza el índice de paquetes; no instala otra herramienta. El
toolchain `arm-none-eabi` ya estaba instalado cuando se dieron estas
recomendaciones y por eso no aparece en esos dos comandos de instalación.

### Fuentes y archivos externos usados

Ninguna dependencia externa se copia dentro de este repositorio. El inventario
usado para los Hitos 0 a 8 es el siguiente:

| Recurso externo | Origen/versión fijada | ¿Es necesario? | Uso y destino local |
|---|---|---|---|
| Código fuente U-Boot | Repositorio oficial `https://source.denx.de/u-boot/u-boot.git`, tag `v2025.01`, commit `6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72` | Sí, para reconstruir el loader; no para arrancar una SD ya preparada | Clonado fuera del proyecto, por convenio en `~/src/u-boot`. |
| Builds de U-Boot | Generados desde el commit anterior con el `defconfig` de cada placa | Sí, para crear la imagen SD | `~/build/uboot-de1soc` y `~/build/uboot-de10-standard`; aportan SPL, `u-boot.img`, `u-boot-with-spl.sfp` y `tools/mkimage`. |
| Quartus Prime Lite + University Program | Quartus Prime Lite `25.1std` | Sí, para regenerar SOF/RBF; no durante el arranque autónomo | Instalación externa, actualmente `~/altera_lite/25.1std`; aporta `quartus_cpf`, síntesis y los IP de audio/VGA/ADC. |
| Toolchain ARM GNU | Paquetes Ubuntu `gcc-arm-none-eabi` y `binutils-arm-none-eabi` | Sí, para compilar el firmware y U-Boot | Instalación del sistema; no se versionan binarios del compilador. |
| Herramientas Ubuntu del build | Los diez paquetes enumerados arriba, además de `make` y `git` | Sí según la fase | Instalación del sistema mediante APT. |
| Consola y depuración | `picocom`, `gdb-multiarch`, `xxd` | `picocom` para observar UART; las otras dos para diagnóstico/verificación | Instalación del sistema. No intervienen en el arranque autónomo una vez preparada la SD. |
| Imagen de referencia Terasic | `DE1_SoC_SD.zip` / `DE1_SoC_SD.img` del System CD | No para construir ni arrancar la versión final | Se inspeccionó únicamente para conocer el esquema MBR/A2. Sus binarios U-Boot 2013 no se reutilizan. |
| System CD y datasheet ISSI | DE1-SoC v5.1.3 HW rev. F/G; `43TR16256A-85120AL(ISSI).pdf` | Solo para validación | Se usó para contrastar geometría y tiempos DDR3. No se copia a la SD. |
| System CD DE10-Standard | DE10-Standard v1.4.0 | Solo como referencia | Referencias de placa, pines y DDR3; no se copia a la imagen. |

Los PDF de conversaciones usados para recuperar decisiones no son dependencias
del build. Tampoco lo son Linux, Yocto, `rootfs`, el preloader antiguo de SoC
EDS ni los binarios U-Boot 2013 de la imagen Terasic.

Versiones observadas en la máquina donde se validó el flujo (29 de noviembre
de 2026):

```text
Quartus Prime Lite       25.1std.0 Build 1129
U-Boot fuente            v2025.01 / 6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72
gcc-arm-none-eabi        14.2.1 (paquete 15:14.2.rel1-1)
binutils-arm-none-eabi   2.45.50.20251209
device-tree-compiler     1.7.2
bison / flex / swig      3.8.2 / 2.6.4 / 4.4.0
OpenSSL dev              3.5.5
Python dev / setuptools  3.14.3 / 78.1.1
mtools / dosfstools      4.0.49 / 4.2
fdisk                    2.41.3
make / git               4.4.1 / 2.53.0
picocom / gdb-multiarch  3.1 / 17.1
```

Las versiones exactas de paquetes pueden variar entre distribuciones; las
identidades que sí deben permanecer fijadas para reproducir los binarios son
la versión de Quartus, el tag/commit de U-Boot y el destino ARM.

#### Descarga reproducible de U-Boot

El repositorio U-Boot es obligatorio porque el proyecto no versiona binarios
precompilados del loader. Para recrear exactamente el árbol usado:

```bash
mkdir -p ~/src ~/build
git clone --depth 1 --branch v2025.01 \
  https://source.denx.de/u-boot/u-boot.git ~/src/u-boot

test "$(git -C ~/src/u-boot rev-parse HEAD)" = \
  6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72
git -C ~/src/u-boot status --short
```

El último comando debe quedar vacío. No se modificaron
`board/terasic/de1-soc/qts/`: los parámetros DDR3 de esas cabeceras se
compararon con el handoff actual y coinciden. Esta decisión evita mantener un
fork local de U-Boot, pero conserva la desviación documentada de PLL/pinmux.

Configurar el build externo:

El flujo recomendado es `make uboot BOARD=<placa>`. La secuencia manual que
sigue muestra DE1; para DE10 se sustituyen el directorio por
`~/build/uboot-de10-standard` y el defconfig por
`socfpga_de10_standard_defconfig`:

```bash
make -C ~/src/u-boot O=~/build/uboot-de1soc \
  ARCH=arm CROSS_COMPILE=arm-none-eabi- socfpga_de1_soc_defconfig

~/src/u-boot/scripts/config --file ~/build/uboot-de1soc/.config \
  --enable USE_BOOTCOMMAND \
  --set-str BOOTCOMMAND 'mmc dev 0; if fatload mmc 0:1 ${scriptaddr} boot.scr; then source ${scriptaddr}; else echo ERROR FATAL: No se encontro boot.scr en mmc 0:1; fi' \
  --enable SYS_MMCSD_RAW_MODE_U_BOOT_USE_SECTOR \
  --disable SYS_MMCSD_RAW_MODE_U_BOOT_USE_PARTITION \
  --disable SYS_MMCSD_RAW_MODE_U_BOOT_USE_PARTITION_TYPE \
  --disable EFI_LOADER \
  --disable TOOLS_MKEFICAPSULE \
  --set-val SYS_MMCSD_RAW_MODE_U_BOOT_SECTOR 0xa00 \
  --set-val BOOTDELAY 2

make -C ~/src/u-boot O=~/build/uboot-de1soc \
  ARCH=arm CROSS_COMPILE=arm-none-eabi- olddefconfig
make -C ~/src/u-boot O=~/build/uboot-de1soc \
  ARCH=arm CROSS_COMPILE=arm-none-eabi- -j"$(nproc)"
```

El sector absoluto `0xA00` equivale a la base de A2 (`0x800`) más el sector
relativo `0x200` donde comienza `u-boot.img`. El chat de implementación probó
primero el modo de búsqueda por tipo `0xA2`; la configuración finalmente usada
y verificada en hardware es el sector absoluto `0xA00`. No deben mezclarse los
dos métodos.

Después del build se deben comprobar tag, commit, árbol fuente limpio,
configuración efectiva, tamaños, cuatro firmas `AS01` y SHA-256, tal como se
registra en la sección anterior. `~/src/u-boot` y ambos directorios de build
son reconstruibles y no se deben añadir a Git.

#### Integridad de los insumos de referencia usados

Estos hashes identifican las copias locales que se analizaron, pero no son
entradas del build final:

```text
DE1_SoC_SD.zip  d2f4b8587b8976e29cd9e429adcab933005d22e443872c13b780fea1a5e1965d
DE1_SoC_SD.img  0a333bc27cc424a1c6cf731331a9cbcc36fdd0f3cf78fe6c4919bb4fc545b73f
ISSI DDR3 PDF   1945a48f168c40a16f0ca29bc4bc5df88223f4a8e2d3cad6f38bc970e007da32
```

## Hito 4: imagen MBR A2 + SYSTEM

[`../scripts/hps/crear_imagen_sd.sh`](../scripts/hps/crear_imagen_sd.sh) crea
únicamente un archivo `.img` y rechaza destinos `/dev/*`.

| Partición | Número MBR | Inicio | Tamaño | Tipo/etiqueta |
|---|---:|---:|---:|---|
| LOADER | 3 | sector 2048 (1 MiB) | 4 MiB | `0xA2` |
| SYSTEM | 1 | sector 131072 (64 MiB) | 256 MiB | FAT32 `SYSTEM` |
| MUSIC | 2 | variable; al final del dispositivo | 1 GiB | FAT32 `MUSIC` |

La imagen base mide 1536 MiB; en ella MUSIC comienza en el sector 1046528
(511 MiB), mide 1 GiB y termina 1 MiB antes del final. Al grabarla en una
microSD mayor, el grabador reubica MUSIC para que conserve ese tamaño y quede
al final físico del dispositivo. Quedan 59 MiB entre LOADER y SYSTEM y espacio
libre entre SYSTEM y MUSIC para permitir ampliar esas particiones.

El script verifica geometría, tamaño del `.sfp`, las cuatro firmas SPL antes y
después de escribir, la tabla MBR y el contenido FAT. También genera
`MANIFEST.TXT` con versiones, tamaños y hashes.

Ejemplos para generar la imagen completa desde `Reproductor/`:

```bash
make img BOARD=de1-soc
make img BOARD=de10-standard
```

Los resultados son `~/CE1113_P2/build/sd-reproductor-de1-soc.img` y
`~/CE1113_P2/build/sd-reproductor-de10-standard.img`. El Makefile selecciona
en conjunto el SPL/U-Boot, el RBF, el firmware y el manifiesto. Las opciones
detalladas de `crear_imagen_sd.sh --help` quedan para rutas no estándar.

### Grabar la imagen en una microSD

La generación y la escritura están separadas deliberadamente. El generador
nunca acepta `/dev/*`. Para grabar, conecte la microSD y ejecute:

```bash
make sd BOARD=de1-soc
make sd BOARD=de10-standard
```

Si existe una sola unidad removible grabable, la selecciona como candidata; si
hay varias, presenta un menú. Siempre muestra modelo, capacidad, particiones e
imagen y exige escribir el nombre completo, por ejemplo `/dev/sdb`, antes de
desmontar y escribir. Presionar Enter, escribir otro texto o elegir Cancelar no
modifica ningún dispositivo.

El grabador rechaza particiones, el disco que contiene `/`, dispositivos de
solo lectura e imágenes que no caben. En la primera instalación escribe y
verifica la imagen, coloca P2 `MUSIC` de 1 GiB al final de la tarjeta y deja
sin asignar el espacio intermedio para futuras ampliaciones de P1/P3.

En ejecuciones posteriores, si encuentra P2 FAT32 `MUSIC` de 1 GiB al final y
P1/P3 con los inicios esperados, entra en modo persistente: no escribe el MBR
ni ningún sector de MUSIC. Actualiza únicamente el contenido base de P3
`LOADER` y P1 `SYSTEM`, acepta que estas particiones sean mayores que sus
tamaños iniciales y verifica ambos rangos por SHA-256. Los WAV y demás datos
del usuario se conservan.

Una tarjeta con el layout anterior u otra geometría no se migra
automáticamente. Para instalar el nuevo layout hay que autorizar explícitamente
el borrado y recreación de la tarjeta:

```bash
make sd BOARD=de1-soc SD_ARGS='--recreate-music'
```

Esto borra el contenido previo, incluida `MUSIC`; copie de nuevo los WAV
después de la instalación. Una P2 inesperada nunca se sobrescribe sin esa
opción.

Los dispositivos con transporte `mmc` se aceptan
aunque reporten `RM=0`, como ocurre con el lector interno de la máquina de
prueba. Para otros lectores no removibles se requieren las opciones avanzadas
`--device /dev/... --allow-non-removable`. Esta opción nunca permite escribir
el disco raíz.

## Hito 5: arranque sin PC

La imagen se escribió manualmente en una microSD después de confirmar dos veces
el dispositivo. En la DE1-SoC se verificó por UART:

- ejecución de `U-Boot SPL 2025.01` desde MMC;
- inicialización correcta de 1 GiB de DDR3;
- entrada a U-Boot y detección de `mmc 0`;
- lectura de la partición FAT32 `SYSTEM`;
- arranques en frío repetidos sin USB-Blaster ni Quartus.

`Warning - bad CRC, using default environment` solo indica que todavía no se
guardó un entorno persistente; el `bootcmd` compilado sigue disponible. El
error de MAC/Ethernet tampoco interviene en este reproductor autónomo.

## Hito 6: programación automática de FPGA

`sw/arranque/boot.cmd` se convierte a `boot.scr` con `mkimage`. El script:

1. selecciona `mmc 0:1`;
2. comprueba presencia y tamaño exacto de `reproductor.rbf`;
3. lo carga en DDR3 (`loadaddr=0x01000000`);
4. deshabilita los puentes;
5. ejecuta `fpga load` y aborta ante error;
6. vuelve a habilitar los puentes solo después del éxito;
7. muestra `FPGAMGR_STAT` y lee registros inocuos del puente LW antes de lanzar
   el firmware.

La primera prueba usó un RBF sin compresión de 7 007 184 bytes. Con MSEL
`01010`, `fpga load` devolvió `Error -6` y `FPGAMGR_STAT=0x52`: `MODE=2`, por
lo que la FPGA quedó a mitad de la configuración. También se descartaron dos
errores de procedimiento: pegar una tabla Markdown en Bash produjo errores de
sintaxis inocuos, y usar `quartus_cpf --hps` falló porque esa opción no aplica
al Cyclone V.

La solución validada fue:

```bash
quartus_cpf -c -o bitstream_compression=on \
  output_de1/reproductor.sof output_de1/reproductor.rbf
```

El RBF resultante midió 2 117 068 bytes (`0x204dcc`). U-Boot leyó ese tamaño,
`fpga load` terminó sin error y `FPGAMGR_STAT=0x54` confirmó `MODE=4` (usuario)
con el mismo MSEL `01010`. Las lecturas de `0xFF200000` (LEDs) y `0xFF200040`
(switches) respondieron; en una prueba posterior los switches devolvieron
`0x44`, confirmando el puente y el mapa de periféricos. El RBF de DE10 es otro
artefacto y nunca debe copiarse a una imagen destinada a la otra placa.

El tamaño no queda escrito manualmente en `boot.cmd`: el generador de imagen
inyecta el tamaño esperado del RBF real para detectar archivos equivocados, y
la operación `fpga load` usa `${filesize}` producido por `fatload`. Así se
conservan tanto la integridad como la capacidad de regenerar el bitstream.

## Hito 7: entrega a la aplicación bare metal

La imagen incluye `reproductor.bin`; el manifiesto registra su carga en
`0xFFFF0000`, tamaño y SHA-256. `boot.scr` comprueba el tamaño, lo lee primero a
DDR3 y lo copia a OCRAM.

### Por qué falló el primer `go`

El primer intento terminó en `prefetch abort` antes de `_start`. El comando
`go` de U-Boot v2025.01 es un salto directo y **no** llama a
`cleanup_before_linux()`. Por tanto, la MMU y las cachés seguían activas y el
mapa de U-Boot no permitía ejecutar OCRAM; además, la copia podía permanecer en
D-cache. El PC reportado alrededor de `0xFFFEFFFC` es consecuencia del aborto,
no un punto de entrada incorrecto: ELF y BIN sí comienzan en `0xFFFF0000`.

La entrega correcta es:

```text
cp.b DDR OCRAM tamaño
dcache off    # limpia D-cache y en ARMv7 desactiva la MMU
icache off
go 0xffff0000
```

Después de `dcache off` no se debe volver a cargar archivos ni ejecutar lógica
compleja de U-Boot. `start.S` termina de normalizar CPSR, IRQ/FIQ, watchdog,
VBAR, TLB/predictor, pilas y BSS antes de llamar a `main()`. `hps_relojes()` es
idempotente cuando SPL ya configuró los PLL, y el remap L3 habilita H2F/LW sin
borrar bits ajenos. La JTAG UART deja de insistir tras detectar que no existe
un consumidor, evitando bloquear el arranque autónomo.

### Criterio para cerrar el Hito 7

Tras regenerar y escribir la imagen corregida deben comprobarse en DE1:

- ausencia de `prefetch abort` y llegada del firmware a `main()`;
- SD/FAT/WAV, audio, botones, switches, ADC, LEDs, HEX, VGA y DSP iguales a la
  línea base del Hito 0;
- al menos diez arranques completos en frío sin PC.

La prueba física se completó en la DE1-SoC: el firmware arrancó sin aborto ni
reinicio y todas las funciones de la línea base siguieron operativas. El Hito
7 quedó aceptado el 29 de noviembre de 2026.

## Hito 8: partición de música separada

La imagen contiene P1 `SYSTEM`, P2 `MUSIC` y P3 `LOADER`. `MUSIC` es estado
persistente del usuario: regenerar o volver a grabar firmware no borra sus
archivos. El firmware no
depende del número ni de la posición física: enumera las cuatro entradas MBR,
valida cada FAT32 y selecciona por la etiqueta BPB `MUSIC`.

El fallback es deliberadamente estricto: un volumen FAT32 sin MBR o una MBR
con exactamente una FAT32 conserva compatibilidad con tarjetas heredadas. Si
hay varias FAT32 y ninguna se llama `MUSIC`, devuelve `FAT_E_NO_MUSIC` y no
monta `SYSTEM` accidentalmente.

La selección puede probarse sin placa:

```bash
make test-fat-music IMAGE=~/CE1113_P2/build/sd-reproductor-de1-soc.img
```

Esto cubre MUSIC frente a SYSTEM, orden lógico/físico diferente, etiqueta
incorrecta y volumen heredado sin MBR. Para aceptar el hito todavía se debe
copiar al menos un WAV a `MUSIC` y confirmar su reproducción en la placa.
