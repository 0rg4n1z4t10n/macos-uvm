# Freestanding multiboot test kernel; see ../README.md. Build output goes to OUT.
OUT ?= build
CC  ?= cc
CFLAGS := -m64 -std=gnu11 -O2 -g -Wall -Wextra -ffreestanding -fno-pic -fno-pie -fno-stack-protector \
	-fno-asynchronous-unwind-tables -fcf-protection=none -mno-red-zone -mno-avx -fno-strict-aliasing \
	-mcmodel=small -MMD
SRC := start.S lib.c platform.c apic.c cpu.c clock.c irq.c $(wildcard mmio.c smp.c pci.c)
OBJ := $(patsubst %,$(OUT)/%.o,$(SRC))

$(OUT)/testkernel: $(OUT)/testkernel.64
	objcopy -g -O elf32-i386 $< $@

$(OUT)/testkernel.64: $(OBJ) link.ld
	ld -m elf_x86_64 -nostdlib -z max-page-size=4096 --no-warn-rwx-segments -T link.ld -o $@ $(OBJ)

$(OUT)/%.o: % Makefile
	@mkdir -p $(OUT)
	$(CC) $(CFLAGS) -c $< -o $@

clean:
	rm -rf $(OUT)

-include $(OBJ:.o=.d)
.PHONY: clean
