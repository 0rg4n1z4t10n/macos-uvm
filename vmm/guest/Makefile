# uvm-init, the guest's process 1 and base services. On macOS: make -> build/uvm-init
# (universal). Elsewhere: make CROSS=1 (python3's ziglang package), or make linux for
# the parts that also run on Linux (agent, dns, net's logic; for the tests).
CFLAGS ?= -Os -g0
CFLAGS += -std=gnu11 -Wall -Wextra
MIN    := 12.0
SRC    := main.c init.c disks.c agent.c agent_conn.c agent_exec.c agent_file.c agent_mux.c agent_spawn.c json.c \
          net.c net_dhcp.c net_iokit.c dns.c dns_msg.c
HDR    := $(wildcard *.h)

ifdef CROSS
CC_x86_64 := python3 -m ziglang cc -target x86_64-macos.$(MIN)
CC_arm64  := python3 -m ziglang cc -target aarch64-macos.$(MIN)
else
CC_x86_64 := clang -arch x86_64 -mmacosx-version-min=$(MIN)
CC_arm64  := clang -arch arm64 -mmacosx-version-min=$(MIN)
endif

all: build/uvm-init build/uvm-net build/uvm-ifname.dylib build/lookup

build/%-x86_64: ; @mkdir -p build; $(CC_x86_64) $(CFLAGS) -o $@ $(filter %.c,$^)
build/%-arm64:  ; @mkdir -p build; $(CC_arm64) $(CFLAGS) -o $@ $(filter %.c,$^)
build/uvm-init-x86_64 build/uvm-init-arm64: $(SRC) $(HDR)
build/lookup-x86_64 build/lookup-arm64: lookup.c
build/ifname-x86_64 build/ifname-arm64: ifname.c net_iokit.c net_iokit.h
build/ifname-%: CFLAGS += -dynamiclib -install_name /usr/local/uvm/uvm-ifname.dylib

build/uvm-init: build/uvm-init-x86_64 build/uvm-init-arm64
	strip build/uvm-init-x86_64 build/uvm-init-arm64
	lipo -create -output $@ build/uvm-init-x86_64 build/uvm-init-arm64
	codesign -f -s - $@
# The same program, for "uvm-net net" alone: naming the network interface needs an
# entitlement that AMFI refuses to process 1 (the kernel panics).
build/uvm-net: build/uvm-init net_entitlements.plist
	cp build/uvm-init $@
	codesign -f -s - --entitlements net_entitlements.plist $@
build/uvm-ifname.dylib: build/ifname-x86_64 build/ifname-arm64
	lipo -create -output $@ $^
	codesign -f -s - $@
build/lookup: build/lookup-x86_64 build/lookup-arm64
	lipo -create -output $@ $^
	codesign -f -s - $@

clean: ; rm -rf build
.PHONY: all clean
