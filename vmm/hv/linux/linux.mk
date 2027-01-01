# uvm-vmm on Linux/KVM, to test the devices, the firmware and direct kernel
# starts on Linux machines. Needs clang and libblocksruntime-dev.
PROCESSOR ?= build/linux/kvm.o
CC      := $(if $(ENGINE),$(ENGINE)/cc,clang)
CFLAGS  := $(filter-out -arch $(ARCH) -std=c11,$(CFLAGS)) -std=gnu11 -D_GNU_SOURCE -fblocks \
           -include linux/include/compat.h -Wno-format -Wno-deprecated-non-prototype
LDFLAGS := $(LINUX_LDFLAGS)
INC     := -Ilinux/include $(INC)
SRC     := $(filter-out src/lib/vmm/intel/% src/lib/pci_virtio_net_vmnet.c src/lib/net_vmnet.c src/lib/pci_e82545.c src/lib/uvm_prof.c,$(SRC))
OBJ     := $(SRC:src/%.c=build/%.o) $(PROCESSOR) build/linux/compat.o

all: build/uvm-vmm-core

build/%.o: src/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INC) -MMD -c $< -o $@

build/linux/%.o: linux/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INC) -Wextra -MMD -c $< -o $@

build/lib/pci_virtio_net_tap.o: CFLAGS += -DNET_TAP
# Linux's socket addresses have no length.
build/lib/dbgport.o: CFLAGS += '-Dsin_len=sin_zero[0]'

build/uvm-vmm-core: $(OBJ)
	$(if $(ENGINE),$(ENGINE)/link,$(CC)) $(LDFLAGS) -o $@ $(OBJ) $(if $(ENGINE),,-lBlocksRuntime) -lpthread
