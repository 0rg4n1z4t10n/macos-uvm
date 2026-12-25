# uvm-vmm: our VMM on Hypervisor.framework (Intel hosts, x86_64 guests).
# Starts from hyperkit/xhyve/bhyve (BSD licensed; see LICENSE.hyperkit and the
# headers of each file). Build on macOS: make  ->  build/uvm-vmm
CC      ?= clang
ARCH    ?= x86_64
VERSION ?= $(shell cat ../../VERSION 2>/dev/null || echo dev)
CFLAGS  := -arch $(ARCH) -std=c11 -O2 -g -fno-common -fvisibility=hidden \
           -DXHYVE_CONFIG_ASSERT -DVERSION=\"$(VERSION)\" -DVERSION_SHA1=\"$(VERSION)\" \
           -Wall -Wno-unused-function -Wno-unused-variable -Wno-unused-but-set-variable \
           -Wno-deprecated-declarations -Wno-address-of-packed-member -Wno-unknown-warning-option \
           -Wno-gnu-variable-sized-type-not-at-end -Wno-pointer-sign -Wno-sometimes-uninitialized \
           -Wno-int-conversion -Wno-incompatible-function-pointer-types \
           $(EXTRA_CFLAGS)
LDFLAGS := -arch $(ARCH) -framework Hypervisor -framework vmnet -framework IOKit
INC     := -Isrc/include

SRC := $(wildcard src/lib/vmm/*.c src/lib/vmm/intel/*.c src/lib/vmm/io/*.c) \
       $(wildcard src/lib/*.c src/lib/firmware/*.c) src/hyperkit.c
OBJ := $(SRC:src/%.c=build/%.o)

# ZIG is set where ci/check.sh compiles the macOS build on Linux.
ifeq ($(shell uname -s)$(ZIG),Linux)
include linux/linux.mk
else

all: build/uvm-vmm-core build/uvm-vmm build/uvm-mem

src/include/xhyve/dtrace.h: src/lib/dtrace.d
	dtrace -h -s $< -o $@

$(OBJ): src/include/xhyve/dtrace.h

build/%.o: src/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INC) -MMD -c $< -o $@

build/uvm-vmm-core: $(OBJ) uvm-vmm.entitlements
	$(CC) $(LDFLAGS) -o $@ $(OBJ)
	codesign -f -s - --entitlements uvm-vmm.entitlements $@

build/uvm-mem: keeper/uvm-mem.c src/include/xhyve/vmm/vmm_keeper.h
	@mkdir -p build
	$(CC) $(CFLAGS) $(INC) -o $@ $<
	codesign -f -s - $@

# For tests on a Mac: is what one VM leaves in uvm-mem's memory gone for the next?
build/kept: tests/kept.c src/lib/vmm/vmm_keeper.c src/include/xhyve/vmm/vmm_keeper.h
	@mkdir -p build
	$(CC) $(CFLAGS) $(INC) -o $@ tests/kept.c src/lib/vmm/vmm_keeper.c

# uvm-mem without the clearing: build/kept has to find what is left there, or its test proves nothing.
build/uvm-mem-dirty: keeper/uvm-mem.c src/include/xhyve/vmm/vmm_keeper.h
	@mkdir -p build
	$(CC) $(CFLAGS) -DTEST_LEAVES_DIRTY $(INC) -o $@ $<

# uvm backend front end (bundle + control socket); runs uvm-vmm-core.
build/uvm-vmm: ../launcher/main.swift
	@mkdir -p build
	swiftc -O -swift-version 5 -target $(ARCH)-apple-macos13 -o $@ $<
	codesign -f -s - $@

endif

core: build/uvm-vmm-core

clean:
	rm -rf build src/include/xhyve/dtrace.h

-include $(OBJ:.o=.d)
.PHONY: all core clean
