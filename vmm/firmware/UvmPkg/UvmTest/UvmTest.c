/*
 * A UEFI application that exercises what OpenCore and boot.efi use of the
 * firmware and prints one PASS or FAIL line per item on the console. Runs as
 * \EFI\BOOT\BOOTx64.EFI; resets the machine at the end.
 */
#include <Uefi.h>
#include <Protocol/LoadedImage.h>
#include <Protocol/SimpleFileSystem.h>
#include <Protocol/BlockIo.h>
#include <Protocol/DiskIo.h>
#include <Protocol/DevicePath.h>
#include <Protocol/DevicePathToText.h>
#include <Protocol/GraphicsOutput.h>
#include <Protocol/PciIo.h>
#include <Protocol/PciRootBridgeIo.h>
#include <Protocol/SimpleTextInEx.h>
#include <Protocol/UnicodeCollation.h>
#include <Protocol/Cpu.h>
#include <Protocol/Timer.h>
#include <Protocol/DriverBinding.h>
#include <Guid/Acpi.h>
#include <Guid/SmBios.h>
#include <IndustryStandard/Acpi.h>
#include <IndustryStandard/SmBios.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/IoLib.h>
#include <Library/DevicePathLib.h>
#include <Library/PrintLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/UefiApplicationEntryPoint.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Library/UefiRuntimeServicesTableLib.h>
#include <Library/UefiLib.h>

STATIC UINTN  mFail;

STATIC VOID
EFIAPI
Check (
  IN BOOLEAN       Ok,
  IN CONST CHAR16  *Format,
  ...
  )
{
  CHAR16   Line[200];
  VA_LIST  Args;

  VA_START (Args, Format);
  UnicodeVSPrint (Line, sizeof (Line), Format, Args);
  VA_END (Args);
  if (!Ok) {
    mFail++;
  }

  Print (L"%s %s\r\n", Ok ? L"PASS" : L"FAIL", Line);
}

STATIC volatile UINTN  mTicks;

STATIC VOID
EFIAPI
OnTick (
  IN EFI_EVENT  Event,
  IN VOID       *Context
  )
{
  mTicks++;
}

STATIC UINT8
Sum (
  IN VOID   *P,
  IN UINTN  Len
  )
{
  return CalculateSum8 (P, Len);
}

STATIC VOID
TestTime (
  VOID
  )
{
  UINT64      T0, T1;
  EFI_EVENT   Event;
  UINTN       Index;
  EFI_STATUS  Status;
  EFI_TIME    Time;

  Status = gRT->GetTime (&Time, NULL);
  Check (!EFI_ERROR (Status) && Time.Year > 2020, L"GetTime %r %d-%02d-%02d %02d:%02d:%02d", Status, Time.Year, Time.Month, Time.Day, Time.Hour, Time.Minute, Time.Second);
  T0 = AsmReadTsc ();
  gBS->Stall (20000);
  T1 = AsmReadTsc ();
  Check (T1 > T0, L"Stall 20 ms = %ld TSC", T1 - T0);
  Status = gBS->CreateEvent (EVT_TIMER | EVT_NOTIFY_SIGNAL, TPL_NOTIFY, OnTick, NULL, &Event);
  gBS->SetTimer (Event, TimerPeriodic, 200000);
  gBS->Stall (400000);
  gBS->SetTimer (Event, TimerCancel, 0);
  gBS->CloseEvent (Event);
  Check (mTicks >= 15 && mTicks <= 21, L"periodic 20 ms timer ticked %d times in 400 ms", mTicks);
  gBS->CreateEvent (EVT_TIMER, TPL_NOTIFY, NULL, NULL, &Event);
  gBS->SetTimer (Event, TimerRelative, 1000000);
  T0     = T1 - T0;
  T1     = AsmReadTsc ();
  Status = gBS->WaitForEvent (1, &Event, &Index);
  T1     = AsmReadTsc () - T1;
  Check (!EFI_ERROR (Status) && T1 > T0 * 4 && T1 < T0 * 9, L"WaitForEvent 100 ms took %ld ms", DivU64x64Remainder (T1 * 20, T0, NULL));
  gBS->CloseEvent (Event);
}

STATIC VOID
TestTables (
  VOID
  )
{
  UINTN                                         Index, Entry;
  EFI_ACPI_2_0_ROOT_SYSTEM_DESCRIPTION_POINTER  *Rsdp = NULL;
  EFI_ACPI_DESCRIPTION_HEADER                   *Xsdt, *Table;
  SMBIOS_TABLE_ENTRY_POINT                      *Smbios = NULL;
  UINT64                                        *Ptr;
  EFI_ACPI_2_0_FIXED_ACPI_DESCRIPTION_TABLE     *Fadt;

  for (Index = 0; Index < gST->NumberOfTableEntries; Index++) {
    if (CompareGuid (&gST->ConfigurationTable[Index].VendorGuid, &gEfiAcpi20TableGuid)) {
      Rsdp = gST->ConfigurationTable[Index].VendorTable;
    }

    if (CompareGuid (&gST->ConfigurationTable[Index].VendorGuid, &gEfiSmbiosTableGuid)) {
      Smbios = gST->ConfigurationTable[Index].VendorTable;
    }
  }

  Check (Rsdp != NULL && Sum (Rsdp, 20) == 0 && Sum (Rsdp, Rsdp->Length) == 0, L"RSDP %p", Rsdp);
  if (Rsdp != NULL) {
    Xsdt = (VOID *)(UINTN)Rsdp->XsdtAddress;
    Check (Sum (Xsdt, Xsdt->Length) == 0, L"XSDT %p", Xsdt);
    Entry = (Xsdt->Length - sizeof (*Xsdt)) / 8;
    Ptr   = (UINT64 *)(Xsdt + 1);
    for (Index = 0; Index < Entry; Index++) {
      Table = (VOID *)(UINTN)ReadUnaligned64 (Ptr + Index);
      Check (Sum (Table, Table->Length) == 0, L"  %.4a at %p len %d", &Table->Signature, Table, Table->Length);
      if (Table->Signature == SIGNATURE_32 ('F', 'A', 'C', 'P')) {
        Fadt  = (VOID *)Table;
        Table = (VOID *)(UINTN)(Fadt->XDsdt != 0 ? Fadt->XDsdt : Fadt->Dsdt);
        Check (Sum (Table, Table->Length) == 0, L"  %.4a at %p len %d", &Table->Signature, Table, Table->Length);
        Table = (VOID *)(UINTN)(Fadt->XFirmwareCtrl != 0 ? Fadt->XFirmwareCtrl : Fadt->FirmwareCtrl);
        Check (Table->Signature == SIGNATURE_32 ('F', 'A', 'C', 'S') && ((UINTN)Table & 63) == 0, L"  FACS at %p", Table);
      }
    }
  }

  Check (Smbios != NULL && Sum (Smbios, Smbios->EntryPointLength) == 0, L"SMBIOS %p, %d structures at %x", Smbios, Smbios == NULL ? 0 : Smbios->NumberOfSmbiosStructures, Smbios == NULL ? 0 : Smbios->TableAddress);
}

STATIC VOID
TestDisks (
  IN EFI_HANDLE  Boot
  )
{
  EFI_HANDLE             *Handles;
  UINTN                  Count, Index, Size;
  EFI_BLOCK_IO_PROTOCOL  *Blk;
  EFI_DISK_IO_PROTOCOL   *DiskIo;
  UINT8                  *Buf, *Buf2;
  EFI_STATUS             Status;
  CHAR16                 *Text;
  EFI_LBA                Last;

  gBS->LocateHandleBuffer (ByProtocol, &gEfiBlockIoProtocolGuid, NULL, &Count, &Handles);
  Check (Count > 0, L"%d BlockIo handles", Count);
  Buf  = AllocatePages (512);
  Buf2 = AllocatePages (512);
  for (Index = 0; Index < Count; Index++) {
    gBS->HandleProtocol (Handles[Index], &gEfiBlockIoProtocolGuid, (VOID **)&Blk);
    Text = ConvertDevicePathToText (DevicePathFromHandle (Handles[Index]), FALSE, FALSE);
    Print (L"  %s: %ld blocks of %d, align %d%s%s\r\n", Text, Blk->Media->LastBlock + 1, Blk->Media->BlockSize, Blk->Media->IoAlign, Blk->Media->LogicalPartition ? L" partition" : L"", Handles[Index] == Boot ? L" (boot)" : L"");
    Last   = Blk->Media->LastBlock;
    Status = Blk->ReadBlocks (Blk, Blk->Media->MediaId, 0, 512, Buf);
    Check (!EFI_ERROR (Status), L"  read first block %r", Status);
    Status = Blk->ReadBlocks (Blk, Blk->Media->MediaId, Last, 512, Buf);
    Check (!EFI_ERROR (Status), L"  read last block %r", Status);
    Status = Blk->ReadBlocks (Blk, Blk->Media->MediaId, Last + 1, 512, Buf);
    Check (Status == EFI_INVALID_PARAMETER, L"  read past the end %r", Status);
    Status = Blk->ReadBlocks (Blk, Blk->Media->MediaId, 0, 100, Buf);
    Check (Status == EFI_BAD_BUFFER_SIZE, L"  bad size %r", Status);
    Size   = MIN (SIZE_2MB, (UINTN)MultU64x32 (Last + 1, 512));
    Status = Blk->ReadBlocks (Blk, Blk->Media->MediaId, 0, Size, Buf);
    Check (!EFI_ERROR (Status), L"  read %ld bytes at once %r", Size, Status);
    Status = gBS->HandleProtocol (Handles[Index], &gEfiDiskIoProtocolGuid, (VOID **)&DiskIo);
    if (!EFI_ERROR (Status)) {
      Status = DiskIo->ReadDisk (DiskIo, Blk->Media->MediaId, 1001, 70001, Buf2);
      Check (!EFI_ERROR (Status) && CompareMem (Buf2, Buf + 1001, 70001) == 0, L"  unaligned DiskIo read %r", Status);
    }
  }
}

STATIC VOID
TestFiles (
  IN EFI_HANDLE  Boot
  )
{
  EFI_SIMPLE_FILE_SYSTEM_PROTOCOL  *Fs;
  EFI_FILE_PROTOCOL                *Root, *File;
  EFI_STATUS                       Status;
  UINTN                            Size;
  CHAR8                            Text[] = "written by uvmtest", Back[32];

  Status = gBS->HandleProtocol (Boot, &gEfiSimpleFileSystemProtocolGuid, (VOID **)&Fs);
  Check (!EFI_ERROR (Status), L"boot volume's file system %r", Status);
  if (EFI_ERROR (Status)) {
    return;
  }

  Fs->OpenVolume (Fs, &Root);
  Status = Root->Open (Root, &File, L"uvmtest.txt", EFI_FILE_MODE_READ | EFI_FILE_MODE_WRITE | EFI_FILE_MODE_CREATE, 0);
  if (!EFI_ERROR (Status)) {
    Size   = sizeof (Text);
    Status = File->Write (File, &Size, Text);
    File->Close (File);
  }

  Check (!EFI_ERROR (Status), L"write a file %r", Status);
  Status = Root->Open (Root, &File, L"UVMTEST.TXT", EFI_FILE_MODE_READ, 0);
  if (!EFI_ERROR (Status)) {
    Size   = sizeof (Back);
    Status = File->Read (File, &Size, Back);
    File->Delete (File);
  }

  Check (!EFI_ERROR (Status) && Size == sizeof (Text) && CompareMem (Text, Back, Size) == 0, L"read it back %r", Status);
}

STATIC VOID
TestVariables (
  VOID
  )
{
  EFI_GUID    Guid = { 0x7C436110, 0xAB2A, 0x4BBB, { 0xA8, 0x80, 0xFE, 0x41, 0x99, 0x5C, 0x9F, 0x82 }
  };
  UINT8       *Data, *Back;
  UINTN       Size;
  UINT32      Attr;
  EFI_STATUS  Status;
  UINT64      MaxStore, Free, MaxSize;

  Data = AllocateZeroPool (4096);
  Back = AllocateZeroPool (4096);
  SetMem (Data, 4000, 0x5A);
  Status = gRT->SetVariable (L"uvm-test", &Guid, 7, 4000, Data);
  Check (!EFI_ERROR (Status), L"set a 4000 byte non-volatile variable %r", Status);
  Size   = 4096;
  Status = gRT->GetVariable (L"uvm-test", &Guid, &Attr, &Size, Back);
  Check (!EFI_ERROR (Status) && Size == 4000 && Attr == 7 && CompareMem (Data, Back, Size) == 0, L"get it %r", Status);
  Status = gRT->SetVariable (L"uvm-test", &Guid, 0, 0, NULL);
  Check (!EFI_ERROR (Status), L"delete it %r", Status);
  Status = gRT->QueryVariableInfo (7, &MaxStore, &Free, &MaxSize);
  Check (!EFI_ERROR (Status), L"variable store %ld, free %ld, largest %ld", MaxStore, Free, MaxSize);
}

STATIC VOID
TestPci (
  VOID
  )
{
  EFI_HANDLE                       *Handles;
  UINTN                            Count, Index, Seg, Bus, Dev, Func;
  EFI_PCI_IO_PROTOCOL              *PciIo;
  EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL  *Rb;
  UINT32                           Regs[16], Id;
  EFI_STATUS                       Status;

  Status = gBS->LocateProtocol (&gEfiPciRootBridgeIoProtocolGuid, NULL, (VOID **)&Rb);
  Check (!EFI_ERROR (Status), L"PciRootBridgeIo %r", Status);
  if (!EFI_ERROR (Status)) {
    Rb->Pci.Read (Rb, EfiPciWidthUint32, 0, 1, &Id);
    Check (Id != MAX_UINT32, L"  host bridge %08x", Id);
    Rb->Pci.Read (Rb, EfiPciWidthUint32, EFI_PCI_ADDRESS (1, 0, 0, 0), 1, &Id);
    Check (Id == MAX_UINT32, L"  nothing on bus 1: %08x", Id);
  }

  Count = 0;
  gBS->LocateHandleBuffer (ByProtocol, &gEfiPciIoProtocolGuid, NULL, &Count, &Handles);
  Check (Count > 0, L"%d PCI devices", Count);
  for (Index = 0; Index < Count; Index++) {
    gBS->HandleProtocol (Handles[Index], &gEfiPciIoProtocolGuid, (VOID **)&PciIo);
    PciIo->GetLocation (PciIo, &Seg, &Bus, &Dev, &Func);
    PciIo->Pci.Read (PciIo, EfiPciIoWidthUint32, 0, 16, Regs);
    Print (L"  %02x:%02x.%x id %08x cmd %04x class %06x bars %08x %08x %08x %08x %08x %08x %s\r\n", Bus, Dev, Func, Regs[0], Regs[1] & 0xffff, Regs[2] >> 8, Regs[4], Regs[5], Regs[6], Regs[7], Regs[8], Regs[9], ConvertDevicePathToText (DevicePathFromHandle (Handles[Index]), FALSE, FALSE));
  }
}

STATIC VOID
TestMisc (
  VOID
  )
{
  EFI_STATUS                         Status;
  EFI_GRAPHICS_OUTPUT_PROTOCOL       *Gop;
  EFI_SIMPLE_TEXT_INPUT_EX_PROTOCOL  *In;
  EFI_UNICODE_COLLATION_PROTOCOL     *Coll;
  EFI_CPU_ARCH_PROTOCOL              *Cpu;
  EFI_INPUT_KEY                      Key;
  EFI_GRAPHICS_OUTPUT_BLT_PIXEL      Red = { 0, 0, 255, 0 }, Back;

  Status = gBS->HandleProtocol (gST->ConsoleOutHandle, &gEfiGraphicsOutputProtocolGuid, (VOID **)&Gop);
  Print (L"GOP on the console handle: %r\r\n", Status);
  Status = gBS->LocateProtocol (&gEfiGraphicsOutputProtocolGuid, NULL, (VOID **)&Gop);
  if (!EFI_ERROR (Status)) {
    Gop->Blt (Gop, &Red, EfiBltVideoFill, 0, 0, 10, 10, 100, 100, 0);
    Status = Gop->Blt (Gop, &Back, EfiBltVideoToBltBuffer, 50, 50, 0, 0, 1, 1, 0);
    Check (!EFI_ERROR (Status) && Back.Red == 255 && Back.Blue == 0, L"GOP %dx%d mode %d/%d at %lx, blt %r", Gop->Mode->Info->HorizontalResolution, Gop->Mode->Info->VerticalResolution, Gop->Mode->Mode, Gop->Mode->MaxMode, Gop->Mode->FrameBufferBase, Status);
  }

  Status = gBS->HandleProtocol (gST->ConsoleInHandle, &gEfiSimpleTextInputExProtocolGuid, (VOID **)&In);
  Check (!EFI_ERROR (Status), L"SimpleTextInputEx on the console handle %r", Status);
  Status = gST->ConIn->ReadKeyStroke (gST->ConIn, &Key);
  Check (Status == EFI_NOT_READY || Status == EFI_SUCCESS, L"ReadKeyStroke %r", Status);
  Status = gBS->LocateProtocol (&gEfiUnicodeCollation2ProtocolGuid, NULL, (VOID **)&Coll);
  Check (!EFI_ERROR (Status) && Coll->StriColl (Coll, L"abc", L"ABC") == 0, L"UnicodeCollation2 %r", Status);
  Status = gBS->LocateProtocol (&gEfiCpuArchProtocolGuid, NULL, (VOID **)&Cpu);
  Check (!EFI_ERROR (Status), L"Cpu arch protocol %r", Status);
}

STATIC VOID
TestMemory (
  VOID
  )
{
  UINTN                  Size = 0, Key, DescSize, Index;
  UINT32                 Version;
  EFI_MEMORY_DESCRIPTOR  *Map, *D;
  EFI_STATUS             Status;
  UINT64                 Low = 0;

  gBS->GetMemoryMap (&Size, NULL, &Key, &DescSize, &Version);
  Size += 4096;
  Map   = AllocatePool (Size);
  Status = gBS->GetMemoryMap (&Size, Map, &Key, &DescSize, &Version);
  Check (!EFI_ERROR (Status), L"memory map %r", Status);
  for (Index = 0; Index < Size / DescSize; Index++) {
    D = (VOID *)((UINT8 *)Map + Index * DescSize);
    Print (L"  %2d %012lx-%012lx %lx\r\n", D->Type, D->PhysicalStart, D->PhysicalStart + EFI_PAGES_TO_SIZE (D->NumberOfPages) - 1, D->Attribute);
    if (D->PhysicalStart <= SIZE_1MB && D->PhysicalStart + EFI_PAGES_TO_SIZE (D->NumberOfPages) > SIZE_1MB && D->Type == EfiConventionalMemory) {
      Low = D->PhysicalStart + EFI_PAGES_TO_SIZE (D->NumberOfPages);
    }
  }

  Print (L"free from 1 MB up to %lx\r\n", Low);
}

STATIC VOID
ListProtocols (
  VOID
  )
{
  EFI_HANDLE  *Handles;
  EFI_GUID    **Guids, **Seen;
  UINTN       Count, GuidCount, SeenCount, Index, Guid, Known;

  for (Index = 0; Index < gST->NumberOfTableEntries; Index++) {
    Print (L"  table %g\r\n", &gST->ConfigurationTable[Index].VendorGuid);
  }

  gBS->LocateHandleBuffer (AllHandles, NULL, NULL, &Count, &Handles);
  Seen      = AllocateZeroPool (512 * sizeof (*Seen));
  SeenCount = 0;
  for (Index = 0; Index < Count; Index++) {
    if (EFI_ERROR (gBS->ProtocolsPerHandle (Handles[Index], &Guids, &GuidCount))) {
      continue;
    }

    for (Guid = 0; Guid < GuidCount; Guid++) {
      for (Known = 0; Known < SeenCount && !CompareGuid (Seen[Known], Guids[Guid]); Known++) {
      }

      if (Known == SeenCount && SeenCount < 512) {
        Seen[SeenCount++] = Guids[Guid];
        Print (L"  protocol %g\r\n", Guids[Guid]);
      }
    }
  }

  Print (L"%d handles, %d protocols\r\n", Count, SeenCount);
}

/**
  After ExitBootServices: move the runtime services to virtual addresses, the
  way an operating system does, and use them there. The upper half of the
  address space becomes an alias of the lower one for this.
**/
STATIC VOID
TestRuntime (
  IN EFI_MEMORY_DESCRIPTOR  *Map,
  IN UINTN                  Size,
  IN UINTN                  DescSize,
  IN UINT32                 Version
  )
{
  EFI_MEMORY_DESCRIPTOR  *In, *Out;
  UINT64                 *Pml4;
  UINTN                  Index, Count;
  EFI_STATUS             Status, TimeStatus, SetStatus, GetStatus;
  EFI_TIME               Time;
  EFI_RUNTIME_SERVICES   *Rt;
  UINT32                 Value, Back;
  BOOLEAN                Ok;
  STATIC UINT8           Runtime[8192];
  STATIC CHAR8           Msg[200];
  STATIC EFI_GUID        Vendor = { 0x7C436110, 0xAB2A, 0x4BBB, { 0xA8, 0x80, 0xFE, 0x41, 0x99, 0x5C, 0x9F, 0x82 } };

  Pml4      = (UINT64 *)(AsmReadCr3 () & ~(UINT64)0xFFF);
  AsmWriteCr0 (AsmReadCr0 () & ~(UINTN)BIT16);
  Pml4[256] = Pml4[0];
  Count     = 0;
  for (Index = 0; Index < Size / DescSize; Index++) {
    In = (VOID *)((UINT8 *)Map + Index * DescSize);
    if ((In->Attribute & EFI_MEMORY_RUNTIME) != 0) {
      Out = (VOID *)(Runtime + Count++ * DescSize);
      CopyMem (Out, In, DescSize);
      Out->VirtualStart = In->PhysicalStart + 0xFFFF800000000000ULL;
    }
  }

  Status     = gRT->SetVirtualAddressMap (Count * DescSize, DescSize, Version, (VOID *)Runtime);
  Rt         = (VOID *)((UINTN)gRT + 0xFFFF800000000000ULL);
  TimeStatus = Rt->GetTime (&Time, NULL);
  Value      = 0x12345678;
  SetStatus  = Rt->SetVariable (L"uvm-runtime", &Vendor, 7, sizeof (Value), &Value);
  Index      = sizeof (Back);
  GetStatus  = Rt->GetVariable (L"uvm-runtime", &Vendor, NULL, &Index, &Back);
  Ok         = !EFI_ERROR (Status) && !EFI_ERROR (TimeStatus) && !EFI_ERROR (SetStatus) && !EFI_ERROR (GetStatus) &&
               (Back == Value) && (Time.Year > 2020) && ((UINTN)Rt->GetTime >= 0xFFFF800000000000ULL);
  mFail += Ok ? 0 : 1;

  AsciiSPrint (
    Msg,
    sizeof (Msg),
    "%a virtual runtime services: map %r, GetTime %r %d-%02d-%02d %02d:%02d, SetVariable %r, GetVariable %r\r\n",
    Ok ? "PASS" : "FAIL",
    Status,
    TimeStatus,
    Time.Year,
    Time.Month,
    Time.Day,
    Time.Hour,
    Time.Minute,
    SetStatus,
    GetStatus
    );
  for (Index = 0; Msg[Index] != 0; Index++) {
    IoWrite8 (0x3F8, Msg[Index]);
  }

  gRT = Rt;
}

EFI_STATUS
EFIAPI
UefiMain (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  EFI_LOADED_IMAGE_PROTOCOL  *Image;
  UINTN                      Size, Key, DescSize;
  UINT32                     Version;
  EFI_MEMORY_DESCRIPTOR      *Map;
  EFI_STATUS                 Status;

  IoWrite32 (0xB1D4, SIGNATURE_32 ('T', 'E', 'S', 'T'));
  gBS->HandleProtocol (ImageHandle, &gEfiLoadedImageProtocolGuid, (VOID **)&Image);
  Print (L"UVMTEST start: %s %s, UEFI %x, %s\r\n", ConvertDevicePathToText (DevicePathFromHandle (Image->DeviceHandle), FALSE, FALSE), ConvertDevicePathToText (Image->FilePath, FALSE, FALSE), gST->Hdr.Revision, gST->FirmwareVendor);
  TestTables ();
  TestTime ();
  TestDisks (Image->DeviceHandle);
  TestFiles (Image->DeviceHandle);
  TestVariables ();
  TestPci ();
  TestMisc ();
  TestMemory ();
  ListProtocols ();

  Size = 0;
  gBS->GetMemoryMap (&Size, NULL, &Key, &DescSize, &Version);
  Size += 4096;
  Map   = AllocatePool (Size);
  gBS->GetMemoryMap (&Size, Map, &Key, &DescSize, &Version);
  Status = gBS->ExitBootServices (ImageHandle, Key);
  if (Status == EFI_INVALID_PARAMETER) {
    gBS->GetMemoryMap (&Size, Map, &Key, &DescSize, &Version);
    Status = gBS->ExitBootServices (ImageHandle, Key);
  }

  if (EFI_ERROR (Status)) {
    Print (L"FAIL ExitBootServices %r\r\nUVMTEST done: %d failures\r\n", Status, mFail + 1);
  } else {
    CHAR8  Msg[80];
    UINTN  Index;

    TestRuntime (Map, Size, DescSize, Version);
    AsciiSPrint (Msg, sizeof (Msg), "PASS ExitBootServices\r\nUVMTEST done: %d failures\r\n", mFail);
    for (Index = 0; Msg[Index] != 0; Index++) {
      IoWrite8 (0x3F8, Msg[Index]);
    }
  }

  gRT->ResetSystem (EfiResetCold, EFI_SUCCESS, 0, NULL);
  return EFI_SUCCESS;
}
