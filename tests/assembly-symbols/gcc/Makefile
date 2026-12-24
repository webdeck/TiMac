# make TOOLS=<folder of tms9900-gcc>/bin OUT=<folder for the cartridge, .elf and .map>
TOOLS ?= $(HOME)/tms9900-gcc/bin
OUT ?= .
CC = $(TOOLS)/tms9900-gcc
FLAGS ?= -O2

$(OUT)/gcctest.bin: main.c start.asm link.ld
	$(CC) $(FLAGS) -c main.c -o $(OUT)/main.o
	$(TOOLS)/tms9900-as start.asm -o $(OUT)/start.o
	cd $(OUT) && $(TOOLS)/tms9900-ld -T $(CURDIR)/link.ld -Map gcctest.map start.o main.o `$(CC) -print-libgcc-file-name` -o gcctest.elf
	$(TOOLS)/tms9900-objcopy -O binary --pad-to 0x8000 -j .text -j .data $(OUT)/gcctest.elf $@
