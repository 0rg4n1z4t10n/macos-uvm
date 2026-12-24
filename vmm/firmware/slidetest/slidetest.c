// slidetest.efi: can boot.efi have the kernel's memory at each address it may
// pick? It loads the kernel collection at 1 MB plus a random multiple of 2 MB
// (0 to 255) and gives up if the firmware has anything in the way.
// Build: like serialtest.c. PAGES is what macOS 15.8.3's recovery kernel asks for.
typedef unsigned long long u64;
typedef unsigned int u32;
typedef unsigned short u16;
typedef u64 status;

typedef status (*fn)(void);
typedef struct { char hdr[24]; fn f[38]; } boot_services;
typedef struct { fn reset; status (*out)(void *, const u16 *); } text_out;
typedef struct {
    char hdr[24];
    u16 *vendor;
    u32 revision, pad;
    void *conin_h, *conin, *conout_h;
    text_out *conout;
    void *stderr_h, *stderr_, *runtime;
    boot_services *bs;
} system_table;

#define PAGES 49791ull
#define SLIDES 256u

static system_table *st;
static void puts16(const u16 *s) { st->conout->out(st->conout, s); }
static void putnum(u64 n) {
    u16 b[24]; int i = 22; b[23] = 0;
    do { b[i--] = (u16)('0' + n % 10); n /= 10; } while (n && i >= 0);
    puts16(b + i + 1);
}

status efi_main(void *image, system_table *sys) {
    // AllocatePages(AllocateAddress, EfiLoaderData, pages, &address), FreePages(address, pages)
    typedef status (*alloc_fn)(u64, u64, u64, u64 *);
    typedef status (*free_fn)(u64, u64);
    typedef status (*stall_fn)(u64);
    u32 ok = 0;
    (void)image;
    st = sys;
    puts16(u"\r\nslidetest: refused:");
    for (u32 i = 0; i < SLIDES; i++) {
        u64 a = 0x100000ull + i * 0x200000ull;
        if (((alloc_fn)st->bs->f[2])(2, 2, PAGES, &a)) { puts16(u" "); putnum(i); }
        else { ok++; ((free_fn)st->bs->f[3])(a, PAGES); }
    }
    puts16(u"\r\nslidetest: ");
    putnum(ok);
    puts16(u" of 256 kernel addresses are free\r\nslidetest: done\r\n");
    for (;;) ((stall_fn)st->bs->f[28])(1000000);
}
