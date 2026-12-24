/* What OpenCore reads when boot.efi opens the kernel collection: runs its real
   OcKernelFileOpen (OpenCoreKernel.c) on this computer over a counting file.
   Usage: KcOpen OC_DIR KC_FILE [read|leave]   (exit code 1 if it does the other thing) */
#include <Library/BaseMemoryLib.h>
#include <Library/DebugLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/OcAppleKernelLib.h>
#include <Library/OcConfigurationLib.h>
#include <Library/OcFileLib.h>
#include <Library/OcMainLib.h>
#include <Library/OcVirtualFsLib.h>
#include <UserFile.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static const char *mOcDir;
static UINT8 *mFile;
static UINT32 mFileSize;
static UINT64 mPos, mBytes;
static UINT32 mReads, mVirtual, mReal;

static EFI_STATUS EFIAPI FSetPos(EFI_FILE_PROTOCOL *f, UINT64 p) { mPos = p == ~0ULL ? mFileSize : p; return EFI_SUCCESS; }
static EFI_STATUS EFIAPI FGetPos(EFI_FILE_PROTOCOL *f, UINT64 *p) { *p = mPos; return EFI_SUCCESS; }
static EFI_STATUS EFIAPI FClose(EFI_FILE_PROTOCOL *f) { return EFI_SUCCESS; }
static EFI_STATUS EFIAPI FRead(EFI_FILE_PROTOCOL *f, UINTN *n, VOID *b)
{
  if (*n > mFileSize - mPos) *n = mFileSize - mPos;
  memcpy(b, mFile + mPos, *n);
  mPos += *n; mBytes += *n; mReads++;
  return EFI_SUCCESS;
}
static EFI_FILE_PROTOCOL mKc = { .SetPosition = FSetPos, .GetPosition = FGetPos, .Close = FClose, .Read = FRead };

static EFI_STATUS TestFileOpen(CONST EFI_FILE_PROTOCOL *d, EFI_FILE_PROTOCOL **h, CONST CHAR16 *n, UINT64 m, UINT64 a) { *h = &mKc; return EFI_SUCCESS; }
static EFI_STATUS TestModTime(EFI_FILE_PROTOCOL *f, EFI_TIME *t) { memset(t, 0, sizeof *t); return EFI_SUCCESS; }
static EFI_STATUS TestReal(EFI_FILE_PROTOCOL *o, EFI_FILE_OPEN cb, BOOLEAN c, EFI_FILE_PROTOCOL **f) { mReal++; *f = o; return EFI_SUCCESS; }
static EFI_STATUS TestVirtual(CHAR16 *n, VOID *b, UINT64 s, CONST EFI_TIME *t, EFI_FILE_PROTOCOL **f) { mVirtual++; *f = &mKc; return EFI_SUCCESS; }
static VOID *TestStorage(OC_STORAGE_CONTEXT *c, CONST CHAR16 *path, UINT32 *size)
{
  char full[1024]; size_t n = snprintf(full, sizeof full, "%s/", mOcDir);
  for (; *path && n + 1 < sizeof full; path++) full[n++] = *path == '\\' ? '/' : (char)*path;
  full[n] = 0;
  return UserReadFile(full, size);
}
#define OcSafeFileOpen                 TestFileOpen
#define OcGetFileModificationTime      TestModTime
#define CreateRealFile                 TestReal
#define CreateVirtualFileFileNameCopy  TestVirtual
#define OcStorageReadFileUnicode       TestStorage
#include "../../Library/OcMainLib/OpenCoreKernel.c"

EFI_STATUS OcGetFileSize(EFI_FILE_PROTOCOL *f, UINT32 *s) { *s = mFileSize; return EFI_SUCCESS; }
EFI_STATUS OcGetFileData(EFI_FILE_PROTOCOL *f, UINT32 pos, UINT32 size, UINT8 *b)
{
  while (size > 0) {
    UINTN n = size < BASE_1MB ? size : BASE_1MB;
    f->SetPosition(f, pos); f->Read(f, &n, b);
    pos += n; b += n; size -= n;
  }
  return EFI_SUCCESS;
}

VOID OcAppleImg4RegisterOverride(CONST UINT8 *d, CONST UINT8 *i, UINT32 s) { }

int ENTRY_POINT(int argc, char **argv)
{
  static OC_GLOBAL_CONFIG config; static OC_CPU_INFO cpu;
  char path[1024]; UINT32 size, errors = 0; struct timespec a, b;
  EFI_FILE_PROTOCOL *h = NULL;
  if (argc < 3) return 2;
  mOcDir = argv[1];
  snprintf(path, sizeof path, "%s/config.plist", mOcDir);
  UINT8 *plist = UserReadFile(path, &size);
  mFile = UserReadFile(argv[2], &mFileSize);
  if (!plist || !mFile || EFI_ERROR(OcConfigurationInit(&config, plist, size, &errors))) return 2;
  mOcStorage = (OC_STORAGE_CONTEXT *)1; mOcConfiguration = &config; mOcCpuInfo = &cpu;
  clock_gettime(CLOCK_MONOTONIC, &a);
  EFI_STATUS st = OcKernelFileOpen(&mKc, &h, L"boot\\System\\Library\\KernelCollections\\BootKernelExtensions.kc", EFI_FILE_MODE_READ, 0);
  clock_gettime(CLOCK_MONOTONIC, &b);
  printf("open: status %llx, %u reads, %llu bytes, %s file, %.1f ms\n", (unsigned long long)st, mReads,
         (unsigned long long)mBytes, mVirtual ? "OpenCore's copy of the" : "the real",
         (b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) / 1e6);
  const char *want = argc > 3 ? argv[3] : "";
  int left = mReads == 0 && mReal == 1 && !mVirtual && h == &mKc && mPos == 0;
  return (!strcmp(want, "leave") && !left) || (!strcmp(want, "read") && left);
}
