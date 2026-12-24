/** @file
  Boots \EFI\BOOT\BOOTx64.EFI from the EFI system partition of the first disk.

  No boot options, hot keys, timeout or menu. Only disks are connected; the
  second firmware volume, with drivers for disks that the VMM's request port
  doesn't serve, stays untouched in flash unless there is nothing to boot
  without it.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Guid/EventGroup.h>
#include <Guid/GlobalVariable.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/DevicePathLib.h>
#include <Library/DxeServicesTableLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/PcdLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Library/UefiLib.h>
#include <Library/UefiRuntimeServicesTableLib.h>
#include <Protocol/Bds.h>
#include <Protocol/BlockIo.h>
#include <Protocol/LoadedImage.h>
#include <Protocol/PartitionInfo.h>
#include <Protocol/SimpleFileSystem.h>
#include <UvmPorts.h>

#define BOOT_FILE  L"\\EFI\\BOOT\\BOOTx64.EFI"
#define LANGUAGE   "en-US"

//
// A loader that hasn't left boot services by now is stuck, for example at a
// menu that nobody will answer.
//
#define LOADER_LIMIT  EFI_TIMER_PERIOD_SECONDS (60)

STATIC
VOID
EFIAPI
OnExitBootServices (
  IN EFI_EVENT  Event,
  IN VOID       *Context
  )
{
  IoWrite32 (UVM_PORT_MARK, (UINT32)(UINTN)Context);
}

STATIC
VOID
EFIAPI
OnLoaderStuck (
  IN EFI_EVENT  Event,
  IN VOID       *Context
  )
{
  UVM_MARK ('S', 'T', 'C', 'K');
  gRT->ResetSystem (EfiResetCold, EFI_TIMEOUT, 0, NULL);
}

STATIC
VOID
PublishIdentity (
  VOID
  )
{
  UINT32  Attributes;

  gST->FirmwareVendor   = AllocateRuntimeCopyPool (PcdGetSize (PcdFirmwareVendor), PcdGetPtr (PcdFirmwareVendor));
  gST->FirmwareRevision = PcdGet32 (PcdFirmwareRevision);
  gST->Hdr.CRC32        = 0;
  gBS->CalculateCrc32 (gST, sizeof (*gST), &gST->Hdr.CRC32);

  Attributes = EFI_VARIABLE_BOOTSERVICE_ACCESS | EFI_VARIABLE_RUNTIME_ACCESS;
  gRT->SetVariable (EFI_PLATFORM_LANG_CODES_VARIABLE_NAME, &gEfiGlobalVariableGuid, Attributes, sizeof (LANGUAGE), LANGUAGE);
  gRT->SetVariable (EFI_PLATFORM_LANG_VARIABLE_NAME, &gEfiGlobalVariableGuid, Attributes | EFI_VARIABLE_NON_VOLATILE, sizeof (LANGUAGE), LANGUAGE);
}

STATIC
VOID
ConnectDisks (
  VOID
  )
{
  EFI_HANDLE             *Handles;
  UINTN                  Count, Index;
  EFI_BLOCK_IO_PROTOCOL  *BlockIo;

  if (EFI_ERROR (gBS->LocateHandleBuffer (ByProtocol, &gEfiBlockIoProtocolGuid, NULL, &Count, &Handles))) {
    return;
  }

  for (Index = 0; Index < Count; Index++) {
    gBS->HandleProtocol (Handles[Index], &gEfiBlockIoProtocolGuid, (VOID **)&BlockIo);
    if (!BlockIo->Media->LogicalPartition) {
      gBS->ConnectController (Handles[Index], NULL, NULL, TRUE);
    }
  }

  FreePool (Handles);
}

STATIC
BOOLEAN
IsSystemPartition (
  IN EFI_HANDLE  Handle
  )
{
  EFI_PARTITION_INFO_PROTOCOL  *Info;

  return !EFI_ERROR (gBS->HandleProtocol (Handle, &gEfiPartitionInfoProtocolGuid, (VOID **)&Info)) && (Info->System == 1);
}

/**
  Start the boot file of each file system that has one: EFI system partitions
  first, then the others. Returns once nothing is left to start.
**/
STATIC
VOID
BootFileSystems (
  VOID
  )
{
  EFI_HANDLE                *Handles, Image;
  UINTN                     Count, Index, Pass;
  EFI_DEVICE_PATH_PROTOCOL  *Path;
  EFI_STATUS                Status;
  EFI_EVENT                 Limit;

  if (EFI_ERROR (gBS->LocateHandleBuffer (ByProtocol, &gEfiSimpleFileSystemProtocolGuid, NULL, &Count, &Handles))) {
    return;
  }

  for (Pass = 0; Pass < 2; Pass++) {
    for (Index = 0; Index < Count; Index++) {
      if (IsSystemPartition (Handles[Index]) != (Pass == 0)) {
        continue;
      }

      Path = FileDevicePath (Handles[Index], BOOT_FILE);
      if (Path == NULL) {
        continue;
      }

      UVM_MARK ('L', 'D', 'O', 'S');
      Status = gBS->LoadImage (TRUE, gImageHandle, Path, NULL, 0, &Image);
      FreePool (Path);
      if (EFI_ERROR (Status)) {
        if (Status == EFI_SECURITY_VIOLATION) {
          gBS->UnloadImage (Image);
        }

        continue;
      }

      EfiSignalEventReadyToBoot ();
      gBS->CreateEvent (EVT_TIMER | EVT_NOTIFY_SIGNAL, TPL_CALLBACK, OnLoaderStuck, NULL, &Limit);
      gBS->SetTimer (Limit, TimerRelative, LOADER_LIMIT);
      Status = gBS->StartImage (Image, NULL, NULL);
      gBS->CloseEvent (Limit);
      Print (L"uvm firmware: %s returned: %r\r\n", BOOT_FILE, Status);
    }
  }

  FreePool (Handles);
}

STATIC
VOID
LoadFallbackDrivers (
  VOID
  )
{
  EFI_HANDLE  Volume, *Handles;
  UINTN       Count, Index;

  if (EFI_ERROR (
        gDS->ProcessFirmwareVolume (
               (VOID *)(UINTN)FixedPcdGet32 (PcdUvmFallbackFvBase),
               FixedPcdGet32 (PcdUvmFallbackFvSize),
               &Volume
               )
        ))
  {
    return;
  }

  gDS->Dispatch ();
  if (EFI_ERROR (gBS->LocateHandleBuffer (AllHandles, NULL, NULL, &Count, &Handles))) {
    return;
  }

  for (Index = 0; Index < Count; Index++) {
    gBS->ConnectController (Handles[Index], NULL, NULL, TRUE);
  }

  FreePool (Handles);
}

STATIC
VOID
EFIAPI
BdsEntry (
  IN EFI_BDS_ARCH_PROTOCOL  *This
  )
{
  EFI_EVENT  Event;
  UINTN      Index;

  UVM_MARK ('D', 'X', 'E', 'E');
  UVM_MARK ('B', 'D', 'S', 'S');

  gBS->CreateEventEx (EVT_NOTIFY_SIGNAL, TPL_NOTIFY, OnExitBootServices, (VOID *)(UINTN)SIGNATURE_32 ('X', 'B', 'S', 'S'), &gEfiEventBeforeExitBootServicesGuid, &Event);
  gBS->CreateEvent (EVT_SIGNAL_EXIT_BOOT_SERVICES, TPL_CALLBACK, OnExitBootServices, (VOID *)(UINTN)SIGNATURE_32 ('X', 'B', 'S', 'E'), &Event);

  EfiEventGroupSignal (&gEfiEndOfDxeEventGroupGuid);
  PublishIdentity ();
  ConnectDisks ();
  BootFileSystems ();

  LoadFallbackDrivers ();
  while (TRUE) {
    ConnectDisks ();
    BootFileSystems ();
    Print (L"uvm firmware: no disk has %s; press a key to look again\r\n", BOOT_FILE);
    gST->ConIn->Reset (gST->ConIn, FALSE);
    gBS->WaitForEvent (1, &gST->ConIn->WaitForKey, &Index);
  }
}

STATIC EFI_BDS_ARCH_PROTOCOL  mBds = { BdsEntry };

EFI_STATUS
EFIAPI
UvmBdsEntry (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  EFI_HANDLE  Handle;

  Handle = NULL;
  return gBS->InstallProtocolInterface (&Handle, &gEfiBdsArchProtocolGuid, EFI_NATIVE_INTERFACE, &mBds);
}
