# uvm-init, the guest's process 1 and base services. On macOS: make -> build/uvm-init
# (universal). Elsewhere: make CROSS=1 build/uvm-init-x86_64 (python3's ziglang package).
# make build/agent-linux is the agent alone, for test_agent.py on Linux.
CFLAGS ?= -Os -g0
CFLAGS += -std=gnu11 -Wall -Wextra
MIN    := 12.0
# make old: build/old has what a macOS 10.8 to 10.15 needs (UVM_OLD in uvm.h). 10.8's libSystem lacks __strlcpy_chk, so no _FORTIFY_SOURCE.
OLD    := 10.9
SRC    := main.c init.c disks.c agent.c agent_conn.c agent_connect.c agent_exec.c agent_file.c agent_line.c agent_mux.c agent_refresh.c agent_spawn.c layers.c json.c \
          net.c net_dhcp.c net_iokit.c dns.c dns_msg.c writable.c sha256.c share.c
HDR    := $(wildcard *.h)

ifdef CROSS
CC_x86_64 := python3 -m ziglang cc -target x86_64-macos.$(MIN)
CC_arm64  := python3 -m ziglang cc -target aarch64-macos.$(MIN)
CC_old    := python3 -m ziglang cc -target x86_64-macos.$(OLD)
else
CC_x86_64 := clang -arch x86_64 -mmacosx-version-min=$(MIN)
CC_arm64  := clang -arch arm64 -mmacosx-version-min=$(MIN)
CC_old    := clang -arch x86_64 -mmacosx-version-min=$(OLD)
endif

all: build/uvm-init build/uvm-net build/uvm-ifname.dylib build/lookup build/resident build/memnow build/naps build/ktrace build/mapwrite build/signed build/early build/early-kill build/uvm-pid1

build/%-x86_64: ; @mkdir -p build; $(CC_x86_64) $(CFLAGS) -o $@ $(filter %.c,$^)
build/%-arm64:  ; @mkdir -p build; $(CC_arm64) $(CFLAGS) -o $@ $(filter %.c,$^)
build/uvm-init-x86_64 build/uvm-init-arm64: $(SRC) $(HDR)
# Apple silicon's fast start (arm64-boot-test) takes arm64e, as Apple's own programs are: the kernel keeps one mapping of the library
# cache for each kind of processor code, and the first command would have to make a second one.
build/uvm-init-arm64e: $(SRC) $(HDR)
	@mkdir -p build; clang -arch arm64e -mmacosx-version-min=$(MIN) $(CFLAGS) -o $@ $(filter %.c,$^)
build/lookup-x86_64 build/lookup-arm64: lookup.c
build/resident-x86_64 build/resident-arm64: resident.c
build/memnow-x86_64 build/memnow-arm64: memnow.c
build/naps-x86_64 build/naps-arm64: naps.c
build/ktrace-x86_64 build/ktrace-arm64: ktrace.c
build/mapwrite-x86_64 build/mapwrite-arm64: mapwrite.c
build/signed-x86_64 build/signed-arm64: signed.c
build/early-x86_64 build/early-arm64: early.c
build/ifname-x86_64 build/ifname-arm64: ifname.c net_iokit.c net_iokit.h
build/ifname-%: CFLAGS += -dynamiclib -install_name /usr/local/uvm/uvm-ifname.dylib

build/uvm-init: build/uvm-init-x86_64 build/uvm-init-arm64
	strip build/uvm-init-x86_64 build/uvm-init-arm64
	lipo -create -output $@ build/uvm-init-x86_64 build/uvm-init-arm64
	codesign -f -s - $@
# The same program with the entitlement to name network interfaces (README.md). Process 1 itself has none.
build/uvm-net: build/uvm-init net_entitlements.plist
	cp build/uvm-init $@
	codesign -f -s - --entitlements net_entitlements.plist $@
build/uvm-ifname.dylib: build/ifname-x86_64 build/ifname-arm64
	lipo -create -output $@ $^
	codesign -f -s - $@
build/lookup build/resident build/memnow build/naps build/ktrace build/mapwrite build/signed build/early: %: %-x86_64 %-arm64
	lipo -create -output $@ $^
	codesign -f -s - $@

build/early-kill: build/early
	cp build/early $@
	codesign -f -s - -o kill,hard $@

# No dyld, no libSystem; Apple silicon's kernel doesn't start static programs.
build/uvm-pid1.o: pid1.c uvm.h ; @mkdir -p build; $(CC_x86_64) $(CFLAGS) -fno-stack-protector -fno-builtin -mno-red-zone -c -o $@ pid1.c
build/uvm-pid1: build/uvm-pid1.o
	ld -arch x86_64 -static -platform_version macos $(MIN) $(MIN) -e _begin -o $@ $<
	codesign -f -s - $@

# macOS up to 10.10 knows only the older kind of hash in a signature; codesign adds it for programs with such a minimum.
old: build/old/uvm-init build/old/lookup build/old/uvm-pid1
build/old/uvm-init: $(SRC) $(HDR)
build/old/lookup: lookup.c uvm.h
build/old/uvm-init build/old/lookup:
	@mkdir -p build/old
	$(CC_old) $(CFLAGS) -D_FORTIFY_SOURCE=0 -Werror=unguarded-availability -o $@ $(filter %.c,$^)
	$(if $(CROSS),,strip $@ && codesign -f -s - $@)
build/old/uvm-pid1.o: pid1.c uvm.h
	@mkdir -p build/old
	$(CC_old) $(CFLAGS) -fno-stack-protector -fno-builtin -mno-red-zone -c -o $@ pid1.c
build/old/uvm-pid1: build/old/uvm-pid1.o
	ld -arch x86_64 -static -platform_version macos $(OLD) $(OLD) -e _begin -o $@ $<
	codesign -f -s - $@

build/agent-linux: agent.c agent_conn.c agent_connect.c agent_exec.c agent_file.c agent_line.c agent_mux.c agent_refresh.c agent_spawn.c layers.c json.c $(HDR)
	mkdir -p build
	printf '#include "uvm.h"\n#include <string.h>\nint main(int c, char **v) { int named = c > 1 && !strcmp(v[1], "agent"); if (c < 3 || strcmp(v[1], "layer")) return agent_main(c - named, v + named); int bad = 0; for (int i = 2; i < c; i++) bad += layer_found(v[i]); return bad; }' > build/agent-main.c
	$(CC) $(CFLAGS) -D_GNU_SOURCE -DLAYERS='"/tmp/uvm-layers"' -I. -o $@ $(filter %.c,$^) build/agent-main.c -lpthread -lutil -lm

clean: ; rm -rf build
.PHONY: all old clean
