# uvm-vmm for Intel guests on ARM processors: the devices as everywhere, Hybrid Hypervisor in place of the processor's half
# of vmm/. ENGINE is what intel-guests/engine/build-*.sh made: its headers, engine.a, and cc and link for this target.
override CC := $(ENGINE)/cc
GUEST_CC ?= clang
CFLAGS  += -Iarm64/include
INC     := -I$(ENGINE)/include $(INC)
SRC     := $(filter-out src/lib/vmm/intel/% src/lib/vmm/vmm_mem.c src/lib/uvm_prof.c,$(SRC))
GUEST   := src/lib/ahead.c src/lib/firmware/kcboot.c
PROCESSOR := $(patsubst arm64/%.c,build/arm64/%.o,$(wildcard arm64/*.c)) build/arm64/guest_code.o

build/arm64/%.o: arm64/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INC) -Wextra -MMD -c $< -o $@

build/arm64/guest_code.s: arm64/guest_code.py $(GUEST)
	@mkdir -p $(dir $@)
	python3 $< $(GUEST_CC) $@ $(GUEST)

build/arm64/guest_code.o: build/arm64/guest_code.s
	$(CC) -c $< -o $@
