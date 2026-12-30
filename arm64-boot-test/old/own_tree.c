#include "own_tree.h"
#include <stdio.h>
#include <string.h>

enum { GIC = 0x37 };

static void list(dt_node *n, const char *name, const char *const *words) {
    char all[256];
    uint32_t used = 0;
    for (; *words; words++) used += (uint32_t)snprintf(all + used, sizeof all - used, "%s", *words) + 1;
    dt_set(n, name, all, used);
}
#define LIST(n, name, ...) list(n, name, (const char *const[]){__VA_ARGS__, NULL})
#define SET(n, name, type, ...) dt_set(n, name, (const type[]){__VA_ARGS__}, sizeof((const type[]){__VA_ARGS__}))

static void cells(dt_node *n, uint32_t address, uint32_t size) { dt_set32(n, "#address-cells", address), dt_set32(n, "#size-cells", size); }

dt_node *own_tree(int cpus) {
    static const uint8_t empty[8 + 36 + 12] = {1, [8] = 'n', 'a', 'm', 'e', [40] = 12, [44] = 'd', 'e', 'v', 'i', 'c', 'e', '-', 't', 'r', 'e', 'e'};
    dt_node *root = dt_parse(empty, sizeof empty);
    if (!root) return NULL;
    cells(root, 2, 2);
    LIST(root, "compatible", "VMA2MACOSAP", "VirtualMac2,1", "AppleVirtualPlatformARM");
    dt_setstr(root, "model", "VirtualMac2,1"), dt_setstr(root, "target-type", "VMA2MACOS"), dt_setstr(root, "manufacturer", "Apple Inc."), dt_setstr(root, "device_type", "bootrom");
    dt_setstr(root, "secure-root-prefix", "md"), dt_set32(root, "clock-frequency", 0);
    static const char *const strings[] = {"serial-number", "mlb-serial-number", "model-number", "region-info", "regulatory-model-number", "config-number"};
    for (size_t i = 0; i < sizeof strings / sizeof *strings; i++) dt_set(root, strings[i], (const char[32]){0}, 32);
    dt_set(root, "platform-name", (const char[32]){0}, 32), dt_setstr(root, "model-config", "");

    dt_node *chosen = dt_ensure(root, "chosen");
    cells(chosen, 2, 2);
    static const char *const off[] = {"debug-enabled", "development-cert", "amfi-allows-trust-cache-load", "amfi-only-platform-code", "csr-allow-device-configuration", "ephemeral-storage",
                                      "display-rotation", "display-scale", "non-apple-or-untrusted-code"};
    for (size_t i = 0; i < sizeof off / sizeof *off; i++) dt_set32(chosen, off[i], 0);
    dt_set64(chosen, "die-id", 0), dt_set64(chosen, "consistent-debug-root", 0);
    dt_set32(chosen, "protected-data-access", 1), dt_set32(chosen, "allow-whitelist-disable", 1);
    dt_setstr(chosen, "crypto-hash-method", "sha2-384"), dt_set(chosen, "image4-supported", "", 0);
    dt_ensure(root, "chosen/memory-map"), dt_ensure(root, "chosen/carveout-memory-map"), dt_ensure(root, "chosen/lock-regs"), dt_ensure(root, "chosen/iBoot");
    dt_ensure(root, "chosen/manifest-properties"), dt_ensure(root, "chosen/manifest-object-properties"), dt_ensure(root, "chosen/boot-object-manifests"), dt_ensure(root, "chosen/secure-boot-hashes");
    dt_ensure(root, "options"), dt_ensure(root, "aliases"), dt_ensure(root, "buttons");

    dt_node *all = dt_ensure(root, "cpus");
    cells(all, 1, 0);
    for (int i = 0; i < cpus; i++) {
        char path[32];
        snprintf(path, sizeof path, "cpus/cpu%d", i);
        dt_node *c = dt_ensure(root, path);
        static const char *const clocks[] = {"timebase-frequency", "clock-frequency", "bus-frequency", "peripheral-frequency", "memory-frequency", "fixed-frequency"};
        for (size_t k = 0; k < sizeof clocks / sizeof *clocks; k++) dt_set64(c, clocks[k], 24000000);
        dt_setstr(c, "device_type", "cpu"), dt_setstr(c, "state", i ? "waiting" : "running"), LIST(c, "compatible", "ARM,v8");
        dt_set32(c, "cpu-id", (uint32_t)i), dt_set32(c, "reg", (uint32_t)i), dt_set32(c, "AAPL,phandle", 0x11 + (uint32_t)i);
        dt_set32(c, "interrupt-parent", GIC), SET(c, "interrupts", uint32_t, 1, 1, 0x17, 1, 1, 1);
        dt_set(c, "function-enable_core", "", 0);
        if (!i) dt_set32(c, "cpu-version", 0);
    }

    dt_node *memory = dt_ensure(root, "memory");
    dt_setstr(memory, "device_type", "memory"), dt_set64(memory, "reg", 0);
    dt_setstr(dt_ensure(root, "pmgr"), "compatible", "ARM,psci");

    dt_node *io = dt_ensure(root, "arm-io");
    cells(io, 2, 2);
    LIST(io, "compatible", "arm-io,vmapple1"), dt_setstr(io, "device_type", "vmapple1-io"), dt_setstr(io, "soc-generation", "VMApple2"), dt_set32(io, "chip-revision", 0);
    SET(io, "ranges", uint64_t, 0, 0x10000000, 0x70000000);

    dt_node *gic = dt_ensure(root, "arm-io/gic");
    LIST(gic, "compatible", "gic,vmapple1", "ARM,gicv3"), dt_setstr(gic, "device_type", "interrupt-controller"), dt_setstr(gic, "interrupt-controller", "master");
    dt_set32(gic, "#interrupt-cells", 2), dt_set32(gic, "#address-cells", 0), dt_set32(gic, "AAPL,phandle", GIC);
    dt_set(gic, "gicr-cpu-phys-id-list", "", 0); /* only macOS 11 reads it; the loader fills it for the processors in use */
    SET(gic, "reg", uint64_t, 0, 0x10000, 0x10000, 0x400000);

    dt_node *aes = dt_ensure(root, "arm-io/aes");
    LIST(aes, "compatible", "aes,s8000"), dt_setstr(aes, "device_type", "aes"), dt_set32(aes, "aes-version", 3), dt_set32(aes, "clock-gates", 0x30);
    dt_set32(aes, "interrupt-parent", GIC), SET(aes, "interrupts", uint32_t, 0x32, 1), SET(aes, "reg", uint64_t, 0x20220000, 0x4000, 0x20230000, 0x4000);

    /* As in Apple's tree for macOS 12. The loader takes them out when there's no card. */
    static const char *const cards[] = {"iosurface-mapper", "gfx"}, *const drivers[] = {"paravirtualizedgraphics,iosurface", "paravirtualizedgraphics,gpu"}, *const roles[] = {"APV_IOSFC", "APV_GFX"};
    for (uint32_t i = 0; i < 2; i++) {
        dt_node *card = dt_ensure(io, cards[i]);
        LIST(card, "compatible", drivers[i]), dt_setstr(card, "role", roles[i]), dt_setrange(card, "reg", i ? 0x20200000 : 0x20210000, 0x10000);
        dt_set32(card, "interrupt-parent", GIC), SET(card, "interrupts", uint32_t, 0x30 + i, 0), dt_set32(card, "AAPL,phandle", 0x3c + i);
    }

    dt_setrange(dt_ensure(root, "arm-io/uart0"), "reg", 0x10010000, 0x10000);
    dt_node *clock = dt_ensure(root, "arm-io/rtc");
    LIST(clock, "compatible", "ARM,pl031"), dt_setrange(clock, "reg", 0x10050000, 0x1000);

    dt_node *pcie = dt_ensure(root, "arm-io/pcie");
    cells(pcie, 3, 2);
    LIST(pcie, "compatible", "pcie,vmapple1"), dt_setstr(pcie, "device_type", "pci"), dt_set32(pcie, "device-interrupt-parent", GIC), dt_set32(pcie, "interrupt-base", 0x20); /* later releases read it; 11.3 always takes 32 + device number, so the monitor has to */
    SET(pcie, "bus-range", uint32_t, 0, 8), SET(pcie, "dev-range", uint32_t, 0, 0xff), SET(pcie, "ranges", uint32_t, 0x2000000, 0x50000000, 0, 0x40000000, 0, 0x2fff0000, 0);
    dt_setrange(pcie, "reg", 0x30000000, 0x10000000);

    static const char *const rooms[] = {"pram", "vram"};
    for (int i = 0; i < 2; i++) dt_setstr(dt_ensure(root, rooms[i]), "device_type", rooms[i]), dt_setrange(dt_ensure(root, rooms[i]), "reg", 0, 0);
    dt_node *defaults = dt_ensure(root, "defaults");
    dt_set32(defaults, "vmm-present", 1), dt_set32(defaults, "sleep-disabled", 1), dt_set32(defaults, "force-sep-nonce", 1), dt_set32(defaults, "kern.vm_compressor", 4), dt_set32(defaults, "pmap-max-asids", 0x4000);
    dt_set(defaults, "no-effaceable-storage", "", 0);
    dt_node *product = dt_ensure(root, "product");
    dt_setstr(product, "product-name", "Apple Virtual Machine 1"), dt_setstr(product, "product-description", "virtual machine for ARM-v8.4 with Apple Silicon extensions");
    dt_setstr(product, "artwork-device-idiom", "mac"), dt_set32(product, "artwork-scale-factor", 2), dt_setstr(product, "graphics-featureset-class", "APPLE7");
    return root;
}
