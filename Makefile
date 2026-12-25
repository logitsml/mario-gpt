PYTHON ?= python3
CA65   ?= ca65
LD65   ?= ld65
MESEN  ?= Mesen
ROM    ?= roms/smb1.nes
BUILD  := asm/build

BINS := $(BUILD)/stage1_subframe.bin $(BUILD)/stage15_loader.bin $(BUILD)/wh_stub.bin $(BUILD)/mario_gpt.bin

.PHONY: all asm ref build verify-rom play clean

all: asm build

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/stage1_subframe.bin: asm/stage1_subframe.s asm/s1.cfg | $(BUILD)
	$(CA65) -I asm asm/stage1_subframe.s -o $(BUILD)/stage1_subframe.o
	$(LD65) -C asm/s1.cfg -o $@ $(BUILD)/stage1_subframe.o

$(BUILD)/stage15_loader.bin: asm/stage15_loader.s asm/s15.cfg | $(BUILD)
	$(CA65) -I asm asm/stage15_loader.s -o $(BUILD)/stage15_loader.o
	$(LD65) -C asm/s15.cfg -o $@ $(BUILD)/stage15_loader.o

$(BUILD)/wh_stub.bin: asm/wh_stub.s asm/wh_stub.cfg | $(BUILD)
	$(CA65) -I asm asm/wh_stub.s -o $(BUILD)/wh_stub.o
	$(LD65) -C asm/wh_stub.cfg -o $@ $(BUILD)/wh_stub.o

$(BUILD)/mario_gpt.bin: asm/mario_gpt.s asm/mario_defs.inc asm/mario_gpt.cfg | $(BUILD)
	$(CA65) -I asm asm/mario_gpt.s -o $(BUILD)/mario_gpt.o
	$(LD65) -C asm/mario_gpt.cfg -o $@ $(BUILD)/mario_gpt.o

asm: $(BINS)

ref:
	$(PYTHON) scripts/mario_gpt_ref.py

build: $(BINS)
	$(PYTHON) scripts/build_mario_gpt.py

verify-rom:
	$(PYTHON) scripts/verify_rom.py $(ROM)

play:
	HEADLESS=1 $(MESEN) --testrunner --timeout=600 \
		--nes.region=Ntsc --nes.ramPowerOnState=AllZeros \
		--nes.randomizeCpuPpuAlignment=false --nes.randomizeMapperPowerOnState=false \
		--nes.consoleType=Nes001 --nes.autoConfigureInput=false \
		--nes.port1.type=NesController --nes.port2.type=NesController \
		--nes.expPort.type=None --nes.allowInvalidInput=true \
		$(ROM) lua/play_demo.lua

clean:
	rm -rf $(BUILD)
