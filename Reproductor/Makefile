SHELL := /bin/bash
S     := ../scripts
SYS   := reproductor

-include .board.mk

BOARD ?= de1-soc

ifeq ($(filter $(BOARD),de10 de10-standard DE10-Standard),$(BOARD))
  DEVICE  := 5CSXFC6D6F31C6
  PINS    := pines_de10_standard.qsf
  OUT     := output_de10
  SYS_DIR := reproductor_de10
  PLACA   := DE10-Standard
  PLACA_ID:= de10-standard
else
  DEVICE  := 5CSEMA5F31C6
  PINS    := pines_de1_soc.qsf
  OUT     := output_de1
  SYS_DIR := reproductor_de1
  PLACA   := DE1-SoC
  PLACA_ID:= de1-soc
endif

ENV     := source $(S)/general/env.sh >/dev/null &&
FILTRO  := { grep -E "^(Error|Critical Warning)|was (successful|unsuccessful)" || true; }
PIN_TCL := $(CURDIR)/$(SYS_DIR)/synthesis/submodules/hps_sdram_p0_pin_assignments.tcl
SOF     := $(OUT)/$(SYS).sof
RBF     := $(OUT)/$(SYS).rbf

all: hw

info:
	@echo "Placa activa : $(BOARD)"
	@echo "Dispositivo  : $(DEVICE)"
	@echo "Pines        : $(PINS)"
	@echo "Salida HW    : $(OUT)/"
	@echo "Firmware     : PLACA_NOMBRE=\"$(PLACA)\""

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

load: $(ELF)
	BOARD=$(PLACA_ID) OUT=$(OUT) ./ejecutar_placa.sh --solo-sw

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

.PHONY: all info qsys gen hw prog rbf check-rbf rbf-de1 rbf-de10 artifacts \
        artifacts-all run report sw check-ocram check-bin test-ocram-guard test-fat-music \
        gdbserver load debug consola clean-sw clean clean-all FORCE

FORCE:
