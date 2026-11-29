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
else
  DEVICE  := 5CSEMA5F31C6
  PINS    := pines_de1_soc.qsf
  OUT     := output_de1
  SYS_DIR := reproductor_de1
endif

ENV     := source $(S)/general/env.sh >/dev/null &&
FILTRO  := { grep -E "^(Error|Critical Warning)|was (successful|unsuccessful)" || true; }
PIN_TCL := $(CURDIR)/$(SYS_DIR)/synthesis/submodules/hps_sdram_p0_pin_assignments.tcl

all: hw

info:
	@echo "Placa activa : $(BOARD)"
	@echo "Dispositivo  : $(DEVICE)"
	@echo "Pines        : $(PINS)"
	@echo "Salida HW    : $(OUT)/"

qsys:
	$(ENV) qsys-edit $(SYS).qsys &

gen: info
	$(ENV) qsys-generate $(SYS).qsys --synthesis=VERILOG --family="Cyclone V" \
	    --part=$(DEVICE) --output-directory=$(SYS_DIR)

hw: $(OUT)/$(SYS).sof
$(OUT)/$(SYS).sof: $(SYS).qsys $(PINS) timing.sdc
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

run: $(OUT)/$(SYS).sof sw
	BOARD=$(BOARD) OUT=$(OUT) ./ejecutar_placa.sh

report:
	@cat $$(ls $(OUT)/output_files/$(SYS).fit.summary $(OUT)/$(SYS).fit.summary 2>/dev/null | head -1)

# ---------------- Software del ARM ----------------
CC       := arm-none-eabi-gcc
SIZE     := arm-none-eabi-size
GDB      ?= gdb-multiarch
GDB_PORT ?= 3334
SW       := sw
SW_BUILD := $(SW)/build
ELF      := $(SW_BUILD)/reproductor.elf
SW_SRCS  := $(wildcard $(SW)/arranque/*.S $(SW)/*.c $(SW)/drivers/*.c $(SW)/reproductor/*.c)
SW_HDRS  := $(wildcard $(SW)/include/*.h $(SW)/drivers/*.h $(SW)/reproductor/*.h)
CFLAGS   := -mcpu=cortex-a9 -marm -mno-unaligned-access -O2 -g -std=c11 -ffreestanding -nostdlib \
            -ffunction-sections -fdata-sections -Wall -Wextra \
            -I$(SW)/include -I$(SW)/drivers -I$(SW)/reproductor
LDFLAGS  := -T $(SW)/arranque/ocram.ld -Wl,--gc-sections -Wl,-Map=$(SW_BUILD)/reproductor.map
LDLIBS   := -lgcc

sw: $(ELF)
$(ELF): $(SW_SRCS) $(SW_HDRS) $(SW)/arranque/ocram.ld
	@mkdir -p $(SW_BUILD)
	$(CC) $(CFLAGS) $(LDFLAGS) $(SW_SRCS) $(LDLIBS) -o $@
	@$(SIZE) $@

gdbserver:
	$(S)/hps/gdb-server.sh

load: $(ELF)
	BOARD=$(BOARD) OUT=$(OUT) ./ejecutar_placa.sh --solo-sw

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

.PHONY: all info qsys gen hw prog run report sw gdbserver load debug consola clean-sw clean clean-all