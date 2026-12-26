// serialtest.efi: write a marker line to every EFI_SERIAL_IO_PROTOCOL in the
// system and report what it found on the console. No edk2 needed.
// Build: clang -target x86_64-unknown-windows -ffreestanding -fshort-wchar -mno-red-zone
//        -nostdlib -fuse-ld=lld -Wl,-entry:efi_main -Wl,-subsystem:efi_application
//        -o serialtest.efi serialtest.c
typedef unsigned long long u64;
typedef unsigned int u32;
typedef unsigned short u16;
typedef unsigned char u8;
typedef u64 status;
typedef struct { u32 a; u16 b, c; u8 d[8]; } guid;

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
typedef struct {
    u32 revision, pad;
    fn reset, set_attributes, set_control, get_control;
    status (*write)(void *, u64 *, const void *);
    status (*read)(void *, u64 *, void *);
    void *mode;
} serial_io;

static guid serial_guid = {0xBB25CF6F, 0xF1D4, 0x11D2, {0x9A, 0x0C, 0x00, 0x90, 0x27, 0x3F, 0xC1, 0xFD}};
static guid virtio_guid = {0xFA920010, 0x6785, 0x4941, {0xB6, 0xEC, 0x49, 0x8C, 0x57, 0x9F, 0x16, 0x0A}};
static guid pciio_guid = {0x4CF5B200, 0x68B8, 0x4CA5, {0x9E, 0xEC, 0xB2, 0x3E, 0x3F, 0x50, 0x02, 0x9A}};
static system_table *st;

static void puts16(const u16 *s) { st->conout->out(st->conout, s); }
static void putnum(u64 n) {
    u16 b[24]; int i = 22; b[23] = 0;
    do { b[i--] = (u16)('0' + n % 10); n /= 10; } while (n && i >= 0);
    puts16(b + i + 1);
}
static u64 count(guid *g, void ***handles) {
    u64 n = 0; *handles = 0;
    // LocateHandleBuffer(ByProtocol, guid, NULL, &n, &handles)
    typedef status (*locate_fn)(u64, guid *, void *, u64 *, void ***);
    if (((locate_fn)st->bs->f[36])(2ULL, g, (void *)0, &n, handles)) return 0;
    return n;
}

status efi_main(void *image, system_table *sys) {
    (void)image;
    st = sys;
    void **h;
    puts16(u"serialtest: firmware ");
    puts16(st->vendor);
    puts16(u"\r\nserialtest: PCI I/O handles ");
    putnum(count(&pciio_guid, &h));
    puts16(u"\r\nserialtest: VIRTIO_DEVICE handles ");
    putnum(count(&virtio_guid, &h));
    u64 n = count(&serial_guid, &h);
    puts16(u"\r\nserialtest: SERIAL_IO handles ");
    putnum(n);
    puts16(u"\r\n");
    static const char msg[] = "UVM-SERIAL-OK from serialtest.efi\r\n";
    for (u64 i = 0; i < n; i++) {
        serial_io *s = 0;
        typedef status (*handle_fn)(void *, guid *, void **);
        if (((handle_fn)st->bs->f[16])(h[i], &serial_guid, (void **)&s) || !s) continue;
        u64 len = sizeof msg - 1;
        status r = s->write(s, &len, msg);
        // Some drivers (edk2's VirtioSerialDxe) only send buffered bytes when
        // the port is polled: GetControl flushes.
        u32 ctl = 0;
        typedef status (*getctl_fn)(void *, u32 *);
        ((getctl_fn)s->get_control)(s, &ctl);
        puts16(u"serialtest: wrote ");
        putnum(len);
        puts16(r ? u" bytes, error\r\n" : u" bytes, ok\r\n");
        // Host input: read for up to 3 s, show what arrived.
        typedef status (*stall_fn)(u64);
        u16 shown[130];
        u64 got = 0;
        for (int t = 0; t < 30 && got < 120; t++) {
            u8 buf[64];
            u64 n2 = sizeof buf;
            if (s->read(s, &n2, buf) == 0 || n2) {
                for (u64 k = 0; k < n2 && got < 120; k++)
                    shown[got++] = (buf[k] >= 32 && buf[k] < 127) ? buf[k] : u'.';
            }
            ((stall_fn)st->bs->f[28])(100000);
        }
        shown[got] = 0;
        puts16(u"serialtest: read ");
        putnum(got);
        puts16(u" bytes: ");
        puts16(shown);
        puts16(u"\r\n");
    }
    return 0;
}
