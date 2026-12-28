#include "chip.h"
#include "place.h"
#include "port.h"
#include <stdlib.h>
#include <stdio.h>
#include <string.h>

enum { AIC = 2, PINS = 3 };

bool old_port, old_card;

static void list(dt_node *n, const char *name, const char *const *words) {
    char all[256];
    uint32_t used = 0;
    for (; *words; words++) used += (uint32_t)snprintf(all + used, sizeof all - used, "%s", *words) + 1;
    dt_set(n, name, all, used);
}
#define LIST(n, name, ...) list(n, name, (const char *const[]){__VA_ARGS__, NULL})
#define SET(n, name, type, ...) dt_set(n, name, (const type[]){__VA_ARGS__}, sizeof((const type[]){__VA_ARGS__}))

static void cells(dt_node *n, uint32_t address, uint32_t size) { dt_set32(n, "#address-cells", address), dt_set32(n, "#size-cells", size); }

static void lock(dt_node *root) {
    dt_node *all = dt_ensure(root, "chosen/lock-regs/amcc"), *one = dt_ensure(root, "chosen/lock-regs/amcc/amcc-ctrr-a");
    dt_set32(all, "aperture-count", 1), dt_set32(all, "aperture-size", 0x4000), dt_set32(all, "plane-count", 1), dt_set32(all, "plane-stride", 0);
    dt_set64(all, "aperture-phys-addr", CHIP_BASE + CHIP_LOCK);
    dt_set32(all, "cache-status-reg-offset", LOCK_CACHE), dt_set32(all, "cache-status-reg-mask", 1), dt_set32(all, "cache-status-reg-value", 0);
    dt_set32(one, "page-size-shift", 14);
    static const struct { const char *name; uint32_t at, mask, value; } r[] = {
        {"lower-limit", LOCK_FIRST, ~0u, 0}, {"upper-limit", LOCK_LAST, ~0u, 0}, {"lock", LOCK_LOCK, 1, 1}, {"write-disable", LOCK_WRITES, 1, 1}};
    for (size_t i = 0; i < sizeof r / sizeof *r; i++) {
        char name[32];
        snprintf(name, sizeof name, "%s-reg-offset", r[i].name), dt_set32(one, name, r[i].at);
        snprintf(name, sizeof name, "%s-reg-mask", r[i].name), dt_set32(one, name, r[i].mask);
        if (i > 1) snprintf(name, sizeof name, "%s-reg-value", r[i].name), dt_set32(one, name, r[i].value);
    }
}

int old_clocks = 1;

/* A PCI host with one port. The calls to a GPIO controller and to a DMA translation that the driver wants go to the interrupt controller, which doesn't know them and does nothing: the port here needs no
 * reset line, and devices see memory where the kernel does. */
static void add_port(dt_node *io) {
    dt_node *host = dt_ensure(io, "apcie"), *bridge = dt_ensure(io, "apcie/pci-bridge0");
    uint64_t reg[18] = {PORT_SPACE, PORT_SPACE_SIZE};
    for (unsigned i = 1; i < 9; i++) reg[2 * i] = PORT_REGS + i * PORT_BLOCK, reg[2 * i + 1] = PORT_BLOCK;
    dt_set(host, "reg", reg, sizeof reg);
    struct __attribute__((packed)) { uint32_t kind; uint64_t bus, here, size; } window = {0x02000000, PORT_MEMORY, PORT_MEMORY, PORT_MEMORY_SIZE};
    dt_set(host, "ranges", &window, sizeof window);
    LIST(host, "compatible", "apcie,t8027"), dt_setstr(host, "device_type", "pci"), cells(host, 3, 2);
    dt_set32(host, "#ports", 1), SET(host, "bus-range", uint32_t, 0, 8), dt_set32(host, "lane-cfg", 0);
    dt_set32(host, "interrupts", PORT_LINE), dt_set32(host, "interrupt-parent", AIC);
    dt_set64(host, "msi-address", PORT_MESSAGE_ADDRESS), dt_set32(host, "#msi-vectors", PORT_MESSAGES), dt_set32(host, "msi-vector-offset", PORT_FIRST_MESSAGE), dt_set32(host, "msi-parent-controller", AIC);
    SET(host, "link-state-power", uint32_t, 0, 0, 0, 0), dt_set32(host, "perst-to-refclk-delay-us", 0);
    static const char *const empty[] = {"apcie-phy-tunables", "apcie-common-tunables", "apcie-config-tunables", "apcie-axi2af-tunables", "apcie-phy-ip-tunables"};
    for (size_t i = 0; i < sizeof empty / sizeof *empty; i++) dt_set(host, empty[i], "", 0);

    dt_set32(bridge, "apcie-port", 0), dt_setstr(bridge, "device_type", "pci"), cells(bridge, 3, 2), SET(bridge, "reg", uint32_t, 0, 0, 0, 0, 0);
    dt_set(bridge, "ranges", "", 0), dt_set(bridge, "pcie-rc-tunables", "", 0);
    SET(bridge, "function-perst", uint32_t, AIC, 'N' << 24 | 'O' << 16 | 'N' << 8 | 'E', 0, 0), SET(bridge, "function-clkreq", uint32_t, AIC, 'N' << 24 | 'O' << 16 | 'N' << 8 | 'E', 0, 0);
    SET(bridge, "function-dart_force_active", uint32_t, AIC, 'N' << 24 | 'O' << 16 | 'N' << 8 | 'E');
    static const char *const off[] = {"t-refclk-to-perst", "perst-to-config", "clkreq-wait-time", "msi-vector-base"}, *const on[] = {"maximum-link-speed", "l2-entry-timeout", "ignore-link-speed-mismatch", "ignore-link-width-mismatch",
        "disable-perst-to-config", "no-refclk-gating", "built-in"};
    for (size_t i = 0; i < sizeof off / sizeof *off; i++) dt_set32(bridge, off[i], 0);
    for (size_t i = 0; i < sizeof on / sizeof *on; i++) dt_set32(bridge, on[i], 1);
    dt_set32(bridge, "#msi-vectors", PORT_MESSAGES);
}

dt_node *old_tree(int cpus) {
    static const uint8_t empty[8 + 36 + 12] = {1, [8] = 'n', 'a', 'm', 'e', [40] = 12, [44] = 'd', 'e', 'v', 'i', 'c', 'e', '-', 't', 'r', 'e', 'e'};
    dt_node *root = dt_parse(empty, sizeof empty);
    if (!root) return NULL;
    cells(root, 2, 2);
    LIST(root, "compatible", "J273aAP", "ADP3,2", "AppleARM");
    dt_setstr(root, "model", "ADP3,2"), dt_setstr(root, "target-type", "J273a"), dt_setstr(root, "manufacturer", "Apple Inc."), dt_setstr(root, "device_type", "bootrom");
    dt_set32(root, "clock-frequency", 24000000);
    static const char *const strings[] = {"serial-number", "mlb-serial-number", "model-number", "region-info", "regulatory-model-number", "config-number", "platform-name"};
    for (size_t i = 0; i < sizeof strings / sizeof *strings; i++) dt_set(root, strings[i], (const char[32]){0}, 32);

    dt_node *chosen = dt_ensure(root, "chosen");
    cells(chosen, 2, 2);
    static const char *const off[] = {"debug-enabled", "development-cert", "amfi-allows-trust-cache-load", "csr-allow-device-configuration", "ephemeral-storage", "display-rotation", "display-scale"};
    for (size_t i = 0; i < sizeof off / sizeof *off; i++) dt_set32(chosen, off[i], 0);
    dt_set32(chosen, "chip-id", 0x8027), dt_set32(chosen, "board-id", 0x20), dt_set64(chosen, "die-id", 0), dt_set64(chosen, "consistent-debug-root", 0);
    dt_setstr(chosen, "crypto-hash-method", "sha2-384"), dt_set(chosen, "image4-supported", "", 0);
    lock(root);
    static const char *const bare[] = {"chosen/memory-map", "chosen/carveout-memory-map", "chosen/iBoot", "chosen/manifest-properties", "chosen/manifest-object-properties", "options", "aliases", "buttons"};
    for (size_t i = 0; i < sizeof bare / sizeof *bare; i++) dt_ensure(root, bare[i]);

    cells(dt_ensure(root, "cpus"), 1, 0);
    static const char *const clocks[] = {"timebase-frequency", "clock-frequency", "bus-frequency", "peripheral-frequency", "memory-frequency", "fixed-frequency"};
    for (int n = 0; n < cpus && n < CHIP_CPUS; n++) {
        char path[16];
        snprintf(path, sizeof path, "cpus/cpu%d", n);
        dt_node *cpu = dt_ensure(root, path);
        uint32_t line = CHIP_LINES + 2 * (uint32_t)n, big = n > 3;
        uint64_t part = CHIP_BASE + 0x10000000 + big * 0x1000000, own = part + (uint64_t)(n & 3) * 0x100000;
        for (size_t i = 0; i < sizeof clocks / sizeof *clocks; i++) dt_set64(cpu, clocks[i], 24000000);
        dt_setstr(cpu, "device_type", "cpu"), dt_setstr(cpu, "state", n ? "waiting" : "running"), LIST(cpu, "compatible", "apple,tempest", "ARM,v8"), dt_setstr(cpu, "cluster-type", big ? "P" : "E");
        dt_set32(cpu, "cpu-id", (uint32_t)n), dt_set32(cpu, "reg", old_affinity(n)), dt_set32(cpu, "cluster-id", big), dt_set32(cpu, "die-id", 0), dt_set32(cpu, "l2-cache-id", big), dt_set32(cpu, "l2-cache-size", 0x200000);
        dt_set32(cpu, "AAPL,phandle", 0x11 + (uint32_t)n), dt_set32(cpu, "interrupt-parent", AIC), SET(cpu, "interrupts", uint32_t, line, 0x8d + (uint32_t)n, line + 1);
        SET(cpu, "function-ipi_dispatch", uint32_t, AIC, 'I' << 24 | 'P' << 16 | 'I' << 8 | 'D', line);
        if (cpus > 1) SET(cpu, "function-ipi_dispatch_other", uint32_t, AIC, 'I' << 24 | 'P' << 16 | 'I' << 8 | 'D', line + 1);
        SET(cpu, "cpu-impl-reg", uint64_t, own + 0x50000, 0x10000), SET(cpu, "coresight-reg", uint64_t, own + 0x10000, 0x10000);
        SET(cpu, "acc-impl-reg", uint64_t, part + 0xe00000, 0x40000), SET(cpu, "cpm-impl-reg", uint64_t, part + 0xe40000, 0x40000);
        if (n) SET(cpu, "function-enable_core", uint32_t, AIC, 'I' << 24 | 'P' << 16 | 'I' << 8 | 'D', CHIP_CORE_LINE + (uint32_t)n);
    }

    dt_node *memory = dt_ensure(root, "memory");
    dt_setstr(memory, "device_type", "memory"), dt_setrange(memory, "reg", 0, 0);

    dt_node *io = dt_ensure(root, "arm-io");
    cells(io, 2, 2);
    LIST(io, "compatible", "arm-io,t8027"), dt_setstr(io, "device_type", "t8027-io"), dt_setstr(io, "soc-generation", "H11"), dt_set32(io, "chip-revision", 0x11);
    SET(io, "ranges", uint64_t, 0, CHIP_BASE, CHIP_SIZE);
    SET(io, "reg", uint64_t, CHIP_BASE + 0x10e00000, 0x40000, CHIP_BASE + 0x11e00000, 0x40000, CHIP_BASE + 0x10e40000, 0x40000, CHIP_BASE + 0x11e40000, 0x40000);
    uint32_t rates[128];
    for (int i = 0; i < 128; i++) rates[i] = 24000000;
    static const uint32_t none[128];
    if (old_clocks) dt_set(io, "clock-frequencies", rates, sizeof rates);
    if (old_clocks == 2) dt_set(io, "clock-frequencies-nclk", none, sizeof none);
    dt_set32(io, "usbphy-frequency", 24000000);
    dt_set32(io, "no-clock-gate", 1), dt_set32(io, "no-power-gate", 1);

    dt_node *aic = dt_ensure(root, "arm-io/aic");
    uint32_t soft[CHIP_LINES / 32] = {0}; /* the lines that software may raise */
    if (cpus > 1) soft[CHIP_CORE_LINE / 32] = (1u << CHIP_CPUS) - 1;
    LIST(aic, "compatible", "aic,1"), dt_setstr(aic, "device_type", "interrupt-controller"), dt_setstr(aic, "interrupt-controller", "master");
    dt_set32(aic, "#interrupt-cells", 1), dt_set32(aic, "#address-cells", 0), dt_set32(aic, "AAPL,phandle", AIC), dt_set32(aic, "#main-cpus", (uint32_t)cpus), dt_set32(aic, "aic-version", 2);
    dt_set(aic, "ipid-mask", soft, sizeof soft), dt_set32(aic, "target-destinations", 1), dt_set32(aic, "#shared-timestamps", 1);
    SET(aic, "reg", uint64_t, CHIP_AIC, CHIP_AIC_SIZE, CHIP_CLOCK, 0x1000);
    dt_node *clock = dt_ensure(root, "arm-io/aic-timebase");
    LIST(clock, "compatible", "aic-timebase"), dt_setstr(clock, "device_type", "timer"), dt_setrange(clock, "reg", CHIP_CLOCK, 0x1000);

    if (cpus > 1) {
        dt_node *pins = dt_ensure(root, "arm-io/gpio");
        LIST(pins, "compatible", "gpio,t8027", "gpio,s5l8960x"), dt_setstr(pins, "device_type", "interrupt-controller"), dt_setstr(pins, "role", "AP");
        dt_set(pins, "interrupt-controller", "", 0), dt_set32(pins, "#interrupt-cells", 2), dt_set32(pins, "#address-cells", 0), dt_set32(pins, "AAPL,phandle", PINS), dt_set32(pins, "interrupt-parent", AIC);
        dt_set32(pins, "#gpio-pins", CHIP_PIN_COUNT), dt_set32(pins, "#gpio-int-groups", 7), SET(pins, "interrupts", uint32_t, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xcb);
        dt_setrange(pins, "reg", CHIP_PINS, 0x4000);
    }

    dt_node *uart = dt_ensure(root, "arm-io/uart0");
    /* This kernel writes every message to the serial port, two exits a letter, whatever "serial" says. Without a name that it knows it writes none. */
    if (old_quiet) LIST(uart, "compatible", "uart-none"); else LIST(uart, "compatible", "uart-1,samsung");
    dt_setstr(uart, "device_type", "uart"), dt_set32(uart, "uart-version", 1), dt_set32(uart, "boot-console", 1);
    dt_set32(uart, "interrupts", CHIP_UART_LINE), dt_set32(uart, "interrupt-parent", AIC), dt_setrange(uart, "reg", CHIP_UART, 0x4000);

    if (old_port) add_port(io);
    static const char *const cards[] = {"gfx", "iosurface-mapper"}, *const names[] = {"paravirtualizedgraphics,gpu", "paravirtualizedgraphics,iosurface"};
    for (uint32_t i = 0; i < 2 && old_card; i++) {
        dt_node *card = dt_ensure(io, cards[i]);
        LIST(card, "compatible", names[i]), dt_setstr(card, "device_type", cards[i]), dt_setrange(card, "reg", CHIP_CARD + i * CHIP_CARD_SIZE, CHIP_CARD_SIZE);
        dt_set32(card, "interrupts", CHIP_CARD_LINE + i), dt_set32(card, "interrupt-parent", AIC);
    }

    static const char *const rooms[] = {"pram", "vram"};
    for (int i = 0; i < 2; i++) dt_setstr(dt_ensure(root, rooms[i]), "device_type", rooms[i]), dt_setrange(dt_ensure(root, rooms[i]), "reg", 0, 0);
    dt_node *defaults = dt_ensure(root, "defaults");
    dt_set32(defaults, "vmm-present", 1), dt_set32(defaults, "sleep-disabled", 1), dt_set(defaults, "no-effaceable-storage", "", 0);
    dt_node *product = dt_ensure(root, "product");
    dt_setstr(product, "product-name", "Apple Development Platform"), dt_setstr(product, "product-description", "A12Z");
    return root;
}
