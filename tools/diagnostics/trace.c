/*
 * trace.efi: starts Apple Diagnostics, gives it the font that a Mac's firmware has, and tells on the serial port what it asks of the firmware: protocols and variables, with the answer, and files that it starts. It is put where boot.efi would be,
 * so that OpenCore starts it as it starts macOS, or where a plain UEFI firmware looks first.
 */
#include <efi.h>
#include <efilib.h>
#include "unpack.h"

static EFI_BOOT_SERVICES old;
static EFI_RUNTIME_SERVICES was;
static EFI_HANDLE self;

static void
byte(UINT8 c)
{
	UINT8 s;
	do
		__asm__ volatile("inb %w1, %0" : "=a"(s) : "Nd"(0x3fd));
	while (!(s & 0x20));
	__asm__ volatile("outb %0, %w1" : : "a"(c), "Nd"(0x3f8));
}

static void
say(const CHAR16 *f, ...)
{
	CHAR16 line[400];
	va_list a;
	va_start(a, f);
	VSPrint(line, sizeof line, (CHAR16 *)f, a);
	va_end(a);
	EFI_TPL tpl = old.RaiseTPL(TPL_HIGH_LEVEL);
	for (CHAR16 *p = line; *p; p++)
		byte(*p);
	byte('\r'), byte('\n');
	old.RestoreTPL(tpl);
}

static struct { EFI_GUID g; void *from; UINTN n, bad; } seen[400];
static UINTN known;

/* The same question a second time isn't worth a line. */
static BOOLEAN
first(EFI_GUID *g, BOOLEAN bad)
{
	for (UINTN i = 0; i < known; i++)
		if (!CompareMem(&seen[i].g, g, sizeof *g) && seen[i].bad == bad)
			return (seen[i].n++ < 4);
	if (known == 400)
		return (FALSE);
	seen[known].g = *g, seen[known].bad = bad, seen[known++].n = 1;
	return (TRUE);
}

static EFI_GUID volume = {0x389F751F, 0x1838, 0x4388, {0x83, 0x90, 0xCD, 0x81, 0x54, 0xBD, 0x27, 0xF8}};

/* Each file system has calls of its own, so what was there before is kept by the thing that it belongs to. */
static struct { void *of, *was; } kept[2000];

static void **
before(void *of)
{
	UINTN i = 0;
	while (i < 1999 && kept[i].of && kept[i].of != of)
		i++;
	kept[i].of = of;
	return (&kept[i].was);
}

/* What a Mac's firmware has for the windows of Apple Diagnostics, from the file font beside System. */
static EFI_GUID font_name = {0xD0CFD67C, 0xE8BE, 0x499E, {0xA6, 0xC7, 0x5A, 0x90, 0x34, 0x8A, 0x17, 0x0B}};
static void *font;
static UINTN font_size;

typedef EFIAPI EFI_STATUS (*fv_call)(void *, void *, UINTN, UINTN, UINTN, UINTN, UINTN);
static fv_call fv_old[6];

static EFIAPI EFI_STATUS
opened(EFI_FILE *f, EFI_FILE **n, CHAR16 *name, UINT64 mode, UINT64 attributes)
{
	EFI_STATUS s = ((EFI_FILE_OPEN)*before(f))(f, n, name, mode, attributes);
	say(L"TRACE file %s %r", name, s);
	if (!s && (void *)(*n)->Open != (void *)opened)
		*before(*n) = (*n)->Open, (*n)->Open = (void *)opened;
	return (s);
}

static EFIAPI EFI_STATUS
mounted(EFI_FILE_IO_INTERFACE *v, EFI_FILE **root)
{
	EFI_STATUS s = ((EFI_VOLUME_OPEN)*before(v))(v, root);
	say(L"TRACE volume %r", s);
	if (!s && (void *)(*root)->Open != (void *)opened)
		*before(*root) = (*root)->Open, (*root)->Open = (void *)opened;
	return (s);
}

/* EDK's protocol for unpacking, which Apple's firmware has and a later EDK II doesn't. */
static EFI_GUID unpack_name = {0xE84CF29C, 0x191F, 0x4EAE, {0x96, 0xE1, 0xF4, 0x6A, 0xEC, 0xEA, 0xEA, 0x0B}};

static EFIAPI EFI_STATUS
unpack_size(void *t, UINT32 *in, UINT32 size, UINT32 *full, UINT32 *room)
{
	if (size < 8 || in[0] + 8 > size)
		return (EFI_INVALID_PARAMETER);
	*full = in[1], *room = sizeof(struct unpacking);
	return (EFI_SUCCESS);
}

static EFIAPI EFI_STATUS
unpack_all(void *t, void *in, UINT32 size, void *out, UINT32 full, void *room, UINT32 room_size)
{
	EFI_STATUS s = room_size < sizeof(struct unpacking) || unpack(room, in, size, out, full, 5) ? EFI_INVALID_PARAMETER : EFI_SUCCESS;
	say(L"TRACE unpack %d to %d bytes: %r", size, full, s);
	return (s);
}

static void *unpacker[] = {(void *)unpack_size, (void *)unpack_all};

#define FV(n, what) static EFIAPI EFI_STATUS fv##n(void *t, void *a, UINTN b, UINTN c, UINTN d, UINTN e, UINTN f) \
	{ EFI_STATUS s = fv_old[n](t, a, b, c, d, e, f); say(L"TRACE FV " what L" %r", s); return (s); }
FV(0, L"attributes") FV(1, L"set") FV(5, L"next")

static EFIAPI EFI_STATUS
fv3(void *t, void *a, UINTN b, UINTN c, UINTN d, UINTN e, UINTN f)
{
	void **to = (void **)d;
	UINTN *size = (void *)e;
	EFI_STATUS s;
	if (font && (b & 0xff) == 0x19 && !CompareMem(a, &font_name, sizeof font_name)) {
		s = *to ? EFI_SUCCESS : old.AllocatePool(EfiBootServicesData, font_size, to);
		if (!s) {
			CopyMem(*to, font, font_size);
			*size = font_size;
			if (f)
				*(UINT32 *)f = 0;
		}
	} else
		s = fv_old[3](t, a, b, c, d, e, f);
	say(L"TRACE FV section %g type %x number %d: %r, %d bytes", a, b & 0xff, c, s, s ? 0 : *size);
	return (s);
}

static EFIAPI EFI_STATUS
fv2(void *t, void *a, UINTN b, UINTN c, UINTN d, UINTN e, UINTN f)
{
	EFI_STATUS s = fv_old[2](t, a, b, c, d, e, f);
	say(L"TRACE FV file %g %r", a, s);
	return (s);
}

/* OpenCore's reader of pictures knows only the plain size. Diagnostics asks for the double one of files that are drawn at it already. */
static EFI_GUID pictures = {0x0DFCE9F6, 0xC4E3, 0x45EE, {0xA0, 0x6A, 0xA8, 0x61, 0x3B, 0x98, 0xA5, 0x07}};
typedef EFIAPI EFI_STATUS (*picture_call)(void *from, UINTN n, void *a, void *b);
static picture_call picture_size, picture_pixels;

static EFIAPI EFI_STATUS
any_size(void *from, UINTN n, UINTN scale, void *w, void *h)
{
	EFI_STATUS s = picture_size(from, n, w, h);
	say(L"TRACE picture of %d bytes at %d: %r, %d by %d", n, scale, s, s ? 0 : *(UINT32 *)w, s ? 0 : *(UINT32 *)h);
	return (s);
}

/* OpenCore's says how many bytes the points take only when it's given a place for them. */
static EFIAPI EFI_STATUS
pixels(void *from, UINTN n, void **to, UINTN *size)
{
	UINT32 w, h;
	BOOLEAN ours = !*to;
	EFI_STATUS s = picture_pixels(from, n, to, size);
	if (!s && ours && !picture_size(from, n, &w, &h))
		*size = (UINTN)w * h * 4;
	return (s);
}

static EFIAPI EFI_STATUS
any_pixels(void *from, UINTN n, UINTN scale, void **to, UINTN *size)
{
	return (pixels(from, n, to, size));
}

static void
watch(EFI_GUID *g, void *i)
{
	if (!CompareMem(g, &pictures, sizeof *g)) {
		void **p = i;
		if (p[5] != (void *)any_size)
			picture_size = p[3], picture_pixels = p[4], p[4] = pixels, p[5] = any_size, p[6] = any_pixels;
	}
	if (!CompareMem(g, &gEfiSimpleFileSystemProtocolGuid, sizeof *g)) {
		EFI_FILE_IO_INTERFACE *v = i;
		if ((void *)v->OpenVolume != (void *)mounted)
			*before(v) = v->OpenVolume, v->OpenVolume = (void *)mounted;
	} else if (!CompareMem(g, &volume, sizeof *g)) {
		fv_call *f = i;
		if (f[0] != fv0) {
			CopyMem(fv_old, f, sizeof fv_old);
			f[0] = fv0, f[1] = fv1, f[2] = fv2, f[3] = fv3, f[5] = fv5;
		}
	}
}

static EFIAPI EFI_STATUS
locate(EFI_GUID *g, void *r, void **i)
{
	EFI_STATUS s = old.LocateProtocol(g, r, i);
	if (first(g, s != 0))
		say(L"TRACE locate %g %r", g, s);
	if (!s)
		watch(g, *i);
	return (s);
}

static EFIAPI EFI_STATUS
handle(EFI_HANDLE h, EFI_GUID *g, void **i)
{
	EFI_STATUS s = old.HandleProtocol(h, g, i);
	if (first(g, s != 0))
		say(L"TRACE handle %g %r", g, s);
	if (!s && i)
		watch(g, *i);
	return (s);
}

static EFIAPI EFI_STATUS
openp(EFI_HANDLE h, EFI_GUID *g, void **i, EFI_HANDLE a, EFI_HANDLE c, UINT32 how)
{
	EFI_STATUS s = old.OpenProtocol(h, g, i, a, c, how);
	if (first(g, s != 0))
		say(L"TRACE open %g %r", g, s);
	if (!s && i)
		watch(g, *i);
	return (s);
}

static EFIAPI EFI_STATUS
handles(EFI_LOCATE_SEARCH_TYPE t, EFI_GUID *g, void *k, UINTN *n, EFI_HANDLE **b)
{
	EFI_STATUS s = old.LocateHandleBuffer(t, g, k, n, b);
	if (g && first(g, s != 0))
		say(L"TRACE handles %g %r", g, s);
	return (s);
}

static EFIAPI EFI_STATUS
events(UINT32 t, EFI_TPL l, EFI_EVENT_NOTIFY f, void *c, EFI_GUID *g, EFI_EVENT *e)
{
	if (g)
		say(L"TRACE event group %g", g);
	return (old.CreateEventEx(t, l, f, c, g, e));
}

static EFIAPI EFI_STATUS
pool(EFI_MEMORY_TYPE t, UINTN size, void **to)
{
	EFI_STATUS s = old.AllocatePool(t, size, to);
	if (s || size > 1 << 20)
		say(L"TRACE memory %lx: %r", (UINT64)size, s);
	return (s);
}

static EFIAPI EFI_STATUS
pages(EFI_ALLOCATE_TYPE how, EFI_MEMORY_TYPE t, UINTN n, EFI_PHYSICAL_ADDRESS *to)
{
	EFI_STATUS s = old.AllocatePages(how, t, n, to);
	say(L"TRACE pages %lx at %lx: %r", (UINT64)n, *to, s);
	return (s);
}

static EFIAPI EFI_STATUS
load(BOOLEAN boot, EFI_HANDLE parent, EFI_DEVICE_PATH *path, void *from, UINTN size, EFI_HANDLE *image)
{
	EFI_STATUS s = old.LoadImage(boot, parent, path, from, size, image);
	CHAR16 *name = path ? DevicePathToStr(path) : NULL;
	say(L"TRACE load %s: %r", name ? name : L"-", s);
	return (s);
}

static EFIAPI EFI_STATUS
start(EFI_HANDLE image, UINTN *n, CHAR16 **data)
{
	known = 0;
	EFI_STATUS s = old.StartImage(image, n, data);
	say(L"TRACE started: %r %s", s, n && *n && data && *data ? *data : L"");
	return (s);
}

static EFIAPI EFI_STATUS
leave(EFI_HANDLE image, EFI_STATUS s, UINTN n, CHAR16 *data)
{
	say(L"TRACE exit: %r %s", s, n && data ? data : L"");
	return (old.Exit(image, s, n, data));
}

static EFIAPI EFI_STATUS
variable(CHAR16 *name, EFI_GUID *g, UINT32 *a, UINTN *n, void *d)
{
	EFI_STATUS s = was.GetVariable(name, g, a, n, d);
	EFI_GUID key = *g;
	for (CHAR16 *p = name; *p; p++)
		key.Data1 = key.Data1 * 31 + *p;
	if (first(&key, s != 0))
		say(L"TRACE variable %s %g %r", name, g, s);
	return (s);
}

static EFIAPI void
reset(EFI_RESET_TYPE t, EFI_STATUS s, UINTN n, CHAR16 *d)
{
	say(L"TRACE reset %d %r", t, s);
	was.ResetSystem(t, s, n, d);
}

EFI_STATUS
efi_main(EFI_HANDLE me, EFI_SYSTEM_TABLE *t)
{
	EFI_LOADED_IMAGE *mine;
	EFI_HANDLE image;
	EFI_STATUS s;
	EFI_GUID smbios = SMBIOS_TABLE_GUID;

	InitializeLib(me, t);
	old = *t->BootServices, was = *t->RuntimeServices;
	self = me;
	say(L"TRACE firmware %s", t->FirmwareVendor);
	for (UINTN i = 0; i < t->NumberOfTableEntries; i++)
		if (!CompareMem(&t->ConfigurationTable[i].VendorGuid, &smbios, sizeof smbios))
			for (UINT8 *p = (UINT8 *)(UINTN)*(UINT32 *)((UINT8 *)t->ConfigurationTable[i].VendorTable + 24), *q; p[0] != 127; p = q + 2) {
				for (q = p + p[1]; q[0] || q[1]; q++)
					;
				if (p[0] == 1 || p[0] == 2) {
					UINT8 *w = p + p[1];
					for (int k = 1; k < p[5]; k++)
						w += strlena(w) + 1;
					say(L"TRACE SMBIOS %d: %a", p[0], w);
				}
			}
	s = uefi_call_wrapper(t->BootServices->HandleProtocol, 3, me, &gEfiLoadedImageProtocolGuid, (void **)&mine);
	old = *t->BootServices, was = *t->RuntimeServices;
	EFI_FILE_HANDLE root = LibOpenRoot(mine->DeviceHandle), file;
	if (root && !root->Open(root, &file, L"font", EFI_FILE_MODE_READ, 0)) {
		EFI_FILE_INFO *about = LibFileInfo(file);
		font_size = about->FileSize;
		font = AllocatePool(font_size);
		if (file->Read(file, &font_size, font))
			font = NULL;
	}
	say(L"TRACE font: %d bytes", font ? font_size : 0);
	EFI_DEVICE_PATH *path = FileDevicePath(mine->DeviceHandle, L"\\System\\Library\\CoreServices\\.diagnostics\\diags.efi");
	s = old.LoadImage(FALSE, me, path, NULL, 0, &image);
	say(L"TRACE diags.efi: %r", s);
	if (EFI_ERROR(s))
		return (s);
	EFI_HANDLE mine_too = NULL;
	if (old.LocateProtocol(&unpack_name, NULL, (void **)&path))
		say(L"TRACE unpacker: %r", old.InstallProtocolInterface(&mine_too, &unpack_name, EFI_NATIVE_INTERFACE, unpacker));
	EFI_TPL tpl = old.RaiseTPL(TPL_HIGH_LEVEL);
	t->BootServices->LocateProtocol = (void *)locate, t->BootServices->HandleProtocol = (void *)handle, t->BootServices->OpenProtocol = (void *)openp;
	t->BootServices->LocateHandleBuffer = (void *)handles, t->BootServices->CreateEventEx = (void *)events, t->BootServices->LoadImage = (void *)load;
	t->BootServices->AllocatePool = (void *)pool, t->BootServices->AllocatePages = (void *)pages;
	t->BootServices->StartImage = (void *)start, t->BootServices->Exit = (void *)leave;
	t->RuntimeServices->GetVariable = (void *)variable, t->RuntimeServices->ResetSystem = (void *)reset;
	old.RestoreTPL(tpl);
	s = old.StartImage(image, NULL, NULL);
	say(L"TRACE end: %r", s);
	*t->BootServices = old, *t->RuntimeServices = was;
	for (;;)
		old.Stall(1000000);
}
