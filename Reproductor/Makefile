SHELL := /bin/bash
S     := ../scripts
SYS   := reproductor

-include .board.mk

BOARD ?= de1-soc

ifeq ($(filter $(BOARD),de1 de1-soc DE1-SoC de10 de10-standard DE10-Standard),)
  $(error BOARD='$(BOARD)' no es válida; use de1-soc o de10-standard)
endif

ifeq ($(filter $(BOARD),de10 de10-standard DE10-Standard),$(BOARD))
  DEVICE  := 5CSXFC6D6F31C6
  PINS    := pines_de10_standard.qsf
  OUT     := output_de10
  SYS_DIR := reproductor_de10
  PLACA   := DE10-Standard
  PLACA_ID:= de10-standard
  UBOOT_DEFCONFIG := socfpga_de10_standard_defconfig
  UBOOT_TARGET    := CONFIG_TARGET_SOCFPGA_TERASIC_DE10_STANDARD=y
  UBOOT_BUILD_NAME:= uboot-de10-standard
else
  DEVICE  := 5CSEMA5F31C6
  PINS    := pines_de1_soc.qsf
  OUT     := output_de1
  SYS_DIR := reproductor_de1
  PLACA   := DE1-SoC
  PLACA_ID:= de1-soc
  UBOOT_DEFCONFIG := socfpga_de1_soc_defconfig
  UBOOT_TARGET    := CONFIG_TARGET_SOCFPGA_TERASIC_DE1_SOC=y
  UBOOT_BUILD_NAME:= uboot-de1soc
endif

ENV     := source $(S)/general/env.sh >/dev/null &&
FILTRO  := { grep -E "^(Error|Critical Warning)|was (successful|unsuccessful)" || true; }
PIN_TCL := $(CURDIR)/$(SYS_DIR)/synthesis/submodules/hps_sdram_p0_pin_assignments.tcl
SOF     := $(OUT)/$(SYS).sof
RBF     := $(OUT)/$(SYS).rbf

# ---------------- Arranque autónomo desde SD ----------------
UBOOT_SRC       ?= $(HOME)/src/u-boot
UBOOT_BUILD     ?= $(HOME)/build/$(UBOOT_BUILD_NAME)
UBOOT_COMMIT    ?= 6d41f0a39d6423c8e57e92ebbe9f8c0333a63f72
UBOOT_SFP       := $(UBOOT_BUILD)/u-boot-with-spl.sfp
UBOOT_MKIMAGE   := $(UBOOT_BUILD)/tools/mkimage
UBOOT_CFG_STAMP := $(UBOOT_BUILD)/.reproductor-$(PLACA_ID)-config
IMG             ?= $(abspath ../build/sd-reproductor-$(PLACA_ID).img)
IMG_SCRIPT      := $(S)/hps/crear_imagen_sd.sh
SD_SCRIPT       := $(S)/hps/grabar_imagen_sd.sh

all: hw

help:
	@echo "Uso principal:"
	@echo "  make hw    BOARD=de1-soc|de10-standard   Compilar FPGA"
	@echo "  make run   BOARD=...                     Ejecutar por JTAG"
	@echo "  make load  BOARD=...                     Programar FPGA y ejecutar por JTAG"
	@echo "  make img   BOARD=...                     Crear imagen autónoma"
	@echo "  make sd    BOARD=...                     Crear y grabar microSD (confirma antes)"
	@echo "  make info  BOARD=...                     Mostrar rutas seleccionadas"
	@echo "Opciones: IMG=/ruta/salida.img, UBOOT_SRC=/ruta/u-boot, SD_ARGS='...'"

test-bt-uart:
	@BT_UART_WORK=$$(mktemp -d /tmp/reproductor-bt-uart.XXXXXX); \
	  $(ENV) cd $$BT_UART_WORK && vlib work >/dev/null && \
	  vlog -sv $(CURDIR)/ip/bt_uart/bt_uart.sv $(CURDIR)/ip/bt_uart/tb_bt_uart.sv && \
	  vsim -c tb_bt_uart -do 'run -all; quit -f'
	python3 sw/tests/test_mulaw.py

info:
	@echo "Placa activa : $(BOARD)"
	@echo "Dispositivo  : $(DEVICE)"
	@echo "Pines        : $(PINS)"
	@echo "Salida HW    : $(OUT)/"
	@echo "Firmware     : PLACA_NOMBRE=\"$(PLACA)\""
	@echo "U-Boot       : $(UBOOT_BUILD)/"
	@echo "Imagen SD    : $(IMG)"

qsys:
	$(ENV) qsys-edit $(SYS).qsys &

gen: info
	$(ENV) qsys-generate $(SYS).qsys --synthesis=VERILOG --family="Cyclone V" \
	    --part=$(DEVICE) --output-directory=$(SYS_DIR)

hw: $(SOF)
$(SOF): $(SYS).qsys $(PINS) timing.sdc
	@$(MAKE) --no-print-directory info
	$(ENV) qsys-generate $(SYS).qsys --synthesis=VERILOG --family="Cyclone V" \
	    --part=$(DEVICE) --output-directory=$(SYS_DIR)
	$(S)/general/build.sh -C -d $(DEVICE) -p $(PINS) -o $(OUT) -t $(SYS) $(SYS_DIR)/synthesis/$(SYS).qip timing.sdc
	@echo ">> Analysis & Synthesis (log completo: $(OUT)/map.log)"
	set -o pipefail; $(ENV) cd $(OUT) && quartus_map $(SYS) 2>&1 | tee map.log | $(FILTRO)
	@echo ">> Asignando pines de la DDR3 del HPS (log: $(OUT)/pin_assign.log)"
	set -o pipefail; $(ENV) cd $(OUT) && quartus_sta -t $(PIN_TCL) $(SYS) 2>&1 | tee pin_assign.log | $(FILTRO)
	$(S)/general/build.sh $(OUT)/$(SYS).qpf
	@SOF=$$(ls $(OUT)/output_files/$(SYS).sof $(OUT)/$(SYS).sof 2>/dev/null | head -1); \
	  [ "$$SOF" = "$(OUT)/$(SYS).sof" ] || cp "$$SOF" $(OUT)/$(SYS).sof

prog: $(OUT)/$(SYS).sof
	$(S)/general/program.sh $(OUT)/$(SYS).sof

rbf: $(RBF) check-rbf
$(RBF): $(SOF)
	$(ENV) quartus_cpf -c -o bitstream_compression=on $< $@

check-rbf: $(RBF)
	@test -s $(RBF) || { echo "ERROR: RBF vacio: $(RBF)"; exit 1; }
	@printf 'RBF (%s): %s bytes\n' "$(BOARD)" "$$(stat -c '%s' $(RBF))"
	@sha256sum $(RBF)

rbf-de1:
	@$(MAKE) --no-print-directory rbf BOARD=de1-soc

rbf-de10:
	@$(MAKE) --no-print-directory rbf BOARD=de10-standard

artifacts: sw rbf

artifacts-all: sw rbf-de1 rbf-de10

$(UBOOT_CFG_STAMP): Makefile
	@test -d "$(UBOOT_SRC)/.git" || { \
	  echo "ERROR: no existe el árbol fuente de U-Boot en $(UBOOT_SRC)"; \
	  echo "       Consulte ARRANQUE_SD.md o use UBOOT_SRC=/otra/ruta"; exit 1; }
	@actual=$$(git -C "$(UBOOT_SRC)" rev-parse HEAD); \
	  test "$$actual" = "$(UBOOT_COMMIT)" || { \
	    echo "ERROR: U-Boot está en $$actual; se requiere $(UBOOT_COMMIT)"; exit 1; }
	@mkdir -p "$(UBOOT_BUILD)"
	$(MAKE) -C "$(UBOOT_SRC)" O="$(UBOOT_BUILD)" ARCH=arm \
	  CROSS_COMPILE=arm-none-eabi- $(UBOOT_DEFCONFIG)
	"$(UBOOT_SRC)/scripts/config" --file "$(UBOOT_BUILD)/.config" \
	  --enable USE_BOOTCOMMAND \
	  --set-str BOOTCOMMAND 'mmc dev 0; if fatload mmc 0:1 $${scriptaddr} boot.scr; then source $${scriptaddr}; else echo ERROR FATAL: No se encontro boot.scr en mmc 0:1; fi' \
	  --enable SYS_MMCSD_RAW_MODE_U_BOOT_USE_SECTOR \
	  --disable SYS_MMCSD_RAW_MODE_U_BOOT_USE_PARTITION \
	  --disable SYS_MMCSD_RAW_MODE_U_BOOT_USE_PARTITION_TYPE \
	  --disable EFI_LOADER \
	  --disable TOOLS_MKEFICAPSULE \
	  --set-val SYS_MMCSD_RAW_MODE_U_BOOT_SECTOR 0xa00 \
	  --set-val BOOTDELAY 2
	$(MAKE) -C "$(UBOOT_SRC)" O="$(UBOOT_BUILD)" ARCH=arm \
	  CROSS_COMPILE=arm-none-eabi- olddefconfig
	@touch "$@"

$(UBOOT_SFP): $(UBOOT_CFG_STAMP)
	$(MAKE) -C "$(UBOOT_SRC)" O="$(UBOOT_BUILD)" ARCH=arm \
	  CROSS_COMPILE=arm-none-eabi- -j$$(nproc)
	@test -s "$@" || { echo "ERROR: U-Boot no generó $@"; exit 1; }

check-uboot: $(UBOOT_SFP)
	@actual=$$(git -C "$(UBOOT_SRC)" rev-parse HEAD); \
	  test "$$actual" = "$(UBOOT_COMMIT)" || { \
	    echo "ERROR: U-Boot está en $$actual; se requiere $(UBOOT_COMMIT)"; exit 1; }
	@grep -qx '$(UBOOT_TARGET)' "$(UBOOT_BUILD)/.config" || { \
	  echo "ERROR: el build U-Boot no corresponde a $(PLACA)"; exit 1; }
	@grep -qx 'CONFIG_SYS_MMCSD_RAW_MODE_U_BOOT_SECTOR=0xa00' "$(UBOOT_BUILD)/.config" || { \
	  echo "ERROR: U-Boot no carga desde el sector absoluto 0xA00"; exit 1; }
	@grep -qx '# CONFIG_EFI_LOADER is not set' "$(UBOOT_BUILD)/.config" || { \
	  echo "ERROR: EFI debe estar deshabilitado en este loader bare metal"; exit 1; }
	@grep -qx '# CONFIG_TOOLS_MKEFICAPSULE is not set' "$(UBOOT_BUILD)/.config" || { \
	  echo "ERROR: mkeficapsule debe estar deshabilitado en este loader bare metal"; exit 1; }
	@test -x "$(UBOOT_MKIMAGE)" || { echo "ERROR: falta $(UBOOT_MKIMAGE)"; exit 1; }
	@printf 'U-Boot (%s): %s bytes\n' "$(PLACA_ID)" "$$(stat -c '%s' "$(UBOOT_SFP)")"

uboot: check-uboot

img: artifacts uboot
	"$(IMG_SCRIPT)" --board "$(PLACA_ID)" --uboot-build "$(UBOOT_BUILD)" \
	  --uboot-sfp "$(UBOOT_SFP)" --mkimage "$(UBOOT_MKIMAGE)" \
	  --uboot-commit "v2025.01 ($(UBOOT_COMMIT))" \
	  --rbf "$(RBF)" --bin "$(BIN)" --out "$(IMG)" --no-build

# SD_ARGS permite opciones avanzadas, por ejemplo:
# make sd BOARD=de10 SD_ARGS='--device /dev/sdb --allow-non-removable'
sd: img
	"$(SD_SCRIPT)" --board "$(PLACA_ID)" --image "$(IMG)" $(SD_ARGS)

run: $(OUT)/$(SYS).sof sw
	BOARD=$(PLACA_ID) OUT=$(OUT) ./ejecutar_placa.sh

report:
	@cat $$(ls $(OUT)/output_files/$(SYS).fit.summary $(OUT)/$(SYS).fit.summary 2>/dev/null | head -1)

# ---------------- Software del ARM ----------------
CC       := arm-none-eabi-gcc
SIZE     := arm-none-eabi-size
NM       := arm-none-eabi-nm
OBJDUMP  := arm-none-eabi-objdump
OBJCOPY  := arm-none-eabi-objcopy
READELF  := arm-none-eabi-readelf
GDB      ?= gdb-multiarch
GDB_PORT ?= 3334
SW       := sw
SW_BUILD := $(SW)/build
ELF      := $(SW_BUILD)/reproductor.elf
BIN      := $(SW_BUILD)/reproductor.bin
OCRAM_REPORT := $(SW)/arranque/reporte_ocram.sh
BIN_CHECK := $(SW)/arranque/verificar_bin.sh
SW_SRCS  := $(wildcard $(SW)/arranque/*.S $(SW)/*.c $(SW)/drivers/*.c $(SW)/reproductor/*.c)
SW_HDRS  := $(wildcard $(SW)/include/*.h $(SW)/drivers/*.h $(SW)/reproductor/*.h)
CFLAGS   := -mcpu=cortex-a9 -marm -mno-unaligned-access -O2 -g -std=c11 -ffreestanding -nostdlib \
            -ffunction-sections -fdata-sections -Wall -Wextra \
            -I$(SW)/include -I$(SW)/drivers -I$(SW)/reproductor \
            -DPLACA_NOMBRE='"$(PLACA)"'
LDFLAGS  := -T $(SW)/arranque/ocram.ld -Wl,--gc-sections -Wl,-Map=$(SW_BUILD)/reproductor.map
LDLIBS   := -lgcc

# placa.txt guarda la placa del último build: si cambia, el .elf se recompila (el nombre de la
# placa va dentro del firmware). Solo se reescribe cuando cambia, así no recompila de más.
PLACA_SW := $(SW_BUILD)/placa.txt
$(PLACA_SW): FORCE
	@mkdir -p $(SW_BUILD)
	@echo '$(PLACA)' | cmp -s - $@ || echo '$(PLACA)' > $@

sw: $(ELF) $(BIN) check-ocram check-bin
$(ELF): $(SW_SRCS) $(SW_HDRS) $(SW)/arranque/ocram.ld $(PLACA_SW)
	@mkdir -p $(SW_BUILD)
	$(CC) $(CFLAGS) $(LDFLAGS) $(SW_SRCS) $(LDLIBS) -o $@
	@$(SIZE) $@

$(BIN): $(ELF)
	$(OBJCOPY) -O binary $< $@

check-ocram: $(ELF) $(OCRAM_REPORT)
	@NM=$(NM) OBJDUMP=$(OBJDUMP) bash $(OCRAM_REPORT) $(ELF)

check-bin: $(ELF) $(BIN) $(BIN_CHECK)
	@NM=$(NM) OBJDUMP=$(OBJDUMP) READELF=$(READELF) \
	  bash $(BIN_CHECK) $(ELF) $(BIN)

test-ocram-guard: $(ELF) $(OCRAM_REPORT) $(SW_SRCS) $(SW_HDRS) \
                  $(SW)/arranque/ocram.ld $(SW)/tests/ocram_overflow.c
	@mkdir -p $(SW_BUILD)
	@set -e; \
	 libre_hex=$$($(NM) -n $(ELF) | awk '$$3 == "__ocram_libre" { print $$1 }'); \
	 margen_hex=$$($(NM) -n $(ELF) | awk '$$3 == "__margen_ocram_minimo" { print $$1 }'); \
	 libre=$$((0x$$libre_hex)); \
	 margen=$$((0x$$margen_hex)); \
	 crecimiento=$$((libre - margen)); \
	 compilar_prueba() { \
	   bytes=$$1; nombre=$$2; \
	   $(CC) $(CFLAGS) -DPRUEBA_OCRAM_BYTES=$$bytes \
	     -T $(SW)/arranque/ocram.ld -Wl,--gc-sections \
	     -Wl,-Map=$(SW_BUILD)/ocram-guard-$$nombre.map \
	     -Wl,--undefined=prueba_desborde_ocram \
	     $(SW_SRCS) $(SW)/tests/ocram_overflow.c $(LDLIBS) \
	     -o $(SW_BUILD)/ocram-guard-$$nombre.elf; \
	 }; \
	 if ! compilar_prueba $$crecimiento frontera >$(SW_BUILD)/ocram-guard-frontera.log 2>&1; then \
	   echo "ERROR: el linker rechazo el margen exacto permitido"; \
	   cat $(SW_BUILD)/ocram-guard-frontera.log; \
	   exit 1; \
	 fi; \
	 NM=$(NM) OBJDUMP=$(OBJDUMP) bash $(OCRAM_REPORT) \
	   $(SW_BUILD)/ocram-guard-frontera.elf >$(SW_BUILD)/ocram-guard-frontera-report.log; \
	 frontera_hex=$$($(NM) -n $(SW_BUILD)/ocram-guard-frontera.elf | \
	   awk '$$3 == "__ocram_libre" { print $$1 }'); \
	 if (( 0x$$frontera_hex != margen )); then \
	   echo "ERROR: la prueba de frontera no dejo exactamente el margen minimo"; \
	   exit 1; \
	 fi; \
	 probar_fallo() { \
	   bytes=$$1; esperado=$$2; nombre=$$3; \
	   log=$(SW_BUILD)/ocram-guard-$$nombre.log; \
	   if compilar_prueba $$bytes $$nombre >$$log 2>&1; then \
	     echo "ERROR: el linker acepto la prueba OCRAM '$$nombre'"; \
	     exit 1; \
	   fi; \
	   if ! grep -q "$$esperado" $$log; then \
	     echo "ERROR: la prueba '$$nombre' fallo por una causa inesperada"; \
	     cat $$log; \
	     exit 1; \
	   fi; \
	 }; \
	 probar_fallo $$((crecimiento + 4)) "Margen de seguridad OCRAM menor a 8 KiB" margen; \
	 probar_fallo $$((libre + 4)) "El programa no cabe en la OCRAM junto con las pilas" solapamiento; \
	 echo "OK: acepto el limite exacto y rechazo margen insuficiente y solapamiento"

test-fat-music:
	@test -n "$(IMAGE)" || { echo "Uso: make test-fat-music IMAGE=/ruta/imagen.img"; exit 2; }
	@bash $(SW)/tests/probar_fat_music.sh "$(IMAGE)"

gdbserver:
	$(S)/hps/gdb-server.sh

load: $(OUT)/$(SYS).sof sw
	BOARD=$(PLACA_ID) OUT=$(OUT) ./ejecutar_placa.sh

debug: $(ELF)
	$(GDB) -x $(SW)/cargar.gdb $(ELF)

consola:
	$(S)/general/terminal.sh

clean-sw:
	rm -rf $(SW_BUILD)

clean: clean-sw
	rm -rf $(OUT) $(SYS_DIR) $(SYS).sopcinfo

clean-all: clean-sw
	rm -rf output_de1 output_de10 reproductor_de1 reproductor_de10 reproductor $(SYS).sopcinfo

.PHONY: all help info qsys gen hw prog rbf check-rbf rbf-de1 rbf-de10 artifacts \
        artifacts-all uboot check-uboot img sd run report sw check-ocram check-bin test-ocram-guard test-fat-music \
        gdbserver load debug consola clean-sw clean clean-all FORCE

FORCE:
