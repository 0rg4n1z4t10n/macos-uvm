/* Stands in for boot.efi under OpenCore in QEMU (qemutest.sh): opens the kernel
   collection the way boot.efi does, reads it in 1 MiB pieces and says on COM1
   what it got and how long each part took. */
#include <Uefi.h>
#include <Protocol/LoadedImage.h>
#include <Protocol/SimpleFileSystem.h>
#include <Guid/FileInfo.h>

static EFI_GUID mLoadedImage = EFI_LOADED_IMAGE_PROTOCOL_GUID;
static EFI_GUID mFs = EFI_SIMPLE_FILE_SYSTEM_PROTOCOL_GUID;
static EFI_GUID mAppleBoot = { 0x7C436110, 0xAB2A, 0x4BBB, { 0xA8, 0x80, 0xFE, 0x41, 0x99, 0x5C, 0x9F, 0x82 } };

static void outb(UINT16 port, UINT8 v) { __asm__ volatile("outb %0, %1" : : "a"(v), "Nd"(port)); }
static UINT8 inb(UINT16 port) { UINT8 v; __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(port)); return v; }
static UINT64 tsc(void) { UINT32 a, d; __asm__ volatile("rdtsc" : "=a"(a), "=d"(d)); return ((UINT64)d << 32) | a; }
static void put(const char *s) { for (; *s; s++) { while (!(inb(0x3FD) & 0x20)) { } outb(0x3F8, *s); } }
static void num(UINT64 v)
{
  char b[24]; int i = 23; b[i] = 0;
  do { b[--i] = '0' + v % 10; v /= 10; } while (v);
  put(b + i);
}
static void say(const char *what, UINT64 v) { put("FAKEBOOT "); put(what); put(" "); num(v); put("\r\n"); }

EFI_STATUS EFIAPI efi_main(EFI_HANDLE image, EFI_SYSTEM_TABLE *st)
{
  EFI_BOOT_SERVICES *bs = st->BootServices;
  EFI_LOADED_IMAGE_PROTOCOL *li; EFI_SIMPLE_FILE_SYSTEM_PROTOCOL *fs; EFI_FILE_PROTOCOL *root, *kc;
  EFI_PHYSICAL_ADDRESS buf; UINT64 total = 0, sum = 0, t0, t1, t2; UINTN n; EFI_STATUS s;
  static char cfg[256];

  put("\r\n"); say("started", 1);
  bs->HandleProtocol(image, &mLoadedImage, (void **)&li);
  bs->HandleProtocol(li->DeviceHandle, &mFs, (void **)&fs);
  fs->OpenVolume(fs, &root);
  t0 = tsc();
  s = root->Open(root, &kc, L"System\\Library\\KernelCollections\\BootKernelExtensions.kc", EFI_FILE_MODE_READ, 0);
  t1 = tsc();
  if (EFI_ERROR(s)) say("open failed", s & 0xFF);
  else {
    bs->AllocatePages(AllocateAnyPages, EfiLoaderData, 256, &buf);
    for (;;) {
      n = 1 << 20;
      s = kc->Read(kc, &n, (void *)(UINTN)buf);
      if (EFI_ERROR(s) || n == 0) break;
      total += n;
      for (UINTN i = 0; i < n / 8; i += 512) sum += ((UINT64 *)(UINTN)buf)[i];
    }
    t2 = tsc();
    kc->Close(kc);
    say("open kcycles", (t1 - t0) / 1000);
    say("read kcycles", (t2 - t1) / 1000);
    say("bytes", total);
    say("sum", sum);
  }
  n = sizeof cfg - 1;
  s = st->RuntimeServices->GetVariable(L"bootercfg", &mAppleBoot, NULL, &n, cfg);
  put("FAKEBOOT bootercfg "); put(EFI_ERROR(s) ? "(none)" : cfg); put("\r\n");
  say("done", 1);
  st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, NULL);
  return EFI_SUCCESS;
}
