# T: Apple's CommandLineTools folder. make hello, or all: a part of uvm itself, 23 files of C, and speed.c.
OUT := out
SDK := $(T)/SDKs/MacOSX11.1.sdk
CC := $(T)/usr/bin/clang -arch x86_64 -mmacosx-version-min=10.9 -isysroot $(SDK)
CFLAGS := -Os -std=gnu11 -D_FORTIFY_SOURCE=0 -Wall -Wextra
AGENT := main init disks agent agent_conn agent_connect agent_exec agent_file agent_line agent_mux agent_refresh agent_spawn layers json net net_dhcp net_iokit dns dns_msg writable sha256 share

all: $(OUT)/uvm-init $(OUT)/lookup $(OUT)/speed
hello: $(OUT)/hello

$(OUT)/uvm-init: $(AGENT:%=$(OUT)/%.o)
	$(CC) -o $@ $^
$(OUT)/lookup $(OUT)/speed $(OUT)/hello: $(OUT)/%: $(OUT)/%.o
	$(CC) -o $@ $<
$(OUT)/%.o: %.c | $(OUT)
	$(CC) $(CFLAGS) -c -o $@ $<
$(OUT):
	mkdir -p $@
.SECONDARY:
.PHONY: all hello
