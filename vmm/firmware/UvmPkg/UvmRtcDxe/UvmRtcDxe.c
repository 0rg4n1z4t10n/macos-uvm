/** @file
  Real time clock that reads the CMOS clock once and then goes by the TSC.

  Boot loaders ask for the time often (log lines, random seeds), and each
  CMOS register costs two port accesses. After ExitBootServices the TSC is the
  operating system's, so then every call reads the CMOS clock.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Guid/UvmPlatform.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/HobLib.h>
#include <Library/IoLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Library/UefiRuntimeLib.h>
#include <Library/UefiRuntimeServicesTableLib.h>
#include <Protocol/RealTimeClock.h>

#define CMOS_INDEX         0x70
#define CMOS_DATA          0x71
#define RTC_SECONDS        0x00
#define RTC_MINUTES        0x02
#define RTC_HOURS          0x04
#define RTC_DAY            0x07
#define RTC_MONTH          0x08
#define RTC_YEAR           0x09
#define RTC_A              0x0A
#define RTC_A_UPDATING     BIT7
#define RTC_B              0x0B
#define RTC_B_24_HOURS     BIT1
#define RTC_B_BINARY       BIT2
#define RTC_B_SET          BIT7
#define RTC_CENTURY        0x32
#define HOUR_PM            BIT7
#define UPDATE_POLLS       10000
#define SECONDS_PER_DAY    86400

STATIC UINT64   mTscHz;
STATIC BOOLEAN  mCached;
STATIC UINT64   mCachedSeconds;
STATIC UINT64   mCachedTsc;

STATIC
UINT8
Cmos (
  IN UINT8  Register
  )
{
  IoWrite8 (CMOS_INDEX, Register);
  return IoRead8 (CMOS_DATA);
}

STATIC
VOID
CmosSet (
  IN UINT8  Register,
  IN UINT8  Value
  )
{
  IoWrite8 (CMOS_INDEX, Register);
  IoWrite8 (CMOS_DATA, Value);
}

STATIC
BOOLEAN
IsLeap (
  IN UINTN  Year
  )
{
  return ((Year % 4) == 0) && (((Year % 100) != 0) || ((Year % 400) == 0));
}

STATIC
UINTN
DaysInMonth (
  IN UINTN  Year,
  IN UINTN  Month
  )
{
  STATIC CONST UINT8  Days[] = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };

  return Days[Month - 1] + (((Month == 2) && IsLeap (Year)) ? 1 : 0);
}

/**
  Seconds since 1900-01-01.
**/
STATIC
UINT64
ToSeconds (
  IN CONST EFI_TIME  *Time
  )
{
  UINTN  Days, Index;

  Days = Time->Day - 1;
  for (Index = 1900; Index < Time->Year; Index++) {
    Days += IsLeap (Index) ? 366 : 365;
  }

  for (Index = 1; Index < Time->Month; Index++) {
    Days += DaysInMonth (Time->Year, Index);
  }

  return (UINT64)Days * SECONDS_PER_DAY + Time->Hour * 3600 + Time->Minute * 60 + Time->Second;
}

STATIC
VOID
FromSeconds (
  IN  UINT64    Seconds,
  OUT EFI_TIME  *Time
  )
{
  UINTN  Days, Rest, Length;

  Days = (UINTN)(Seconds / SECONDS_PER_DAY);
  Rest = (UINTN)(Seconds % SECONDS_PER_DAY);
  ZeroMem (Time, sizeof (*Time));
  Time->Hour   = (UINT8)(Rest / 3600);
  Time->Minute = (UINT8)(Rest / 60 % 60);
  Time->Second = (UINT8)(Rest % 60);
  for (Time->Year = 1900; Days >= (Length = IsLeap (Time->Year) ? 366 : 365); Time->Year++) {
    Days -= Length;
  }

  for (Time->Month = 1; Days >= (Length = DaysInMonth (Time->Year, Time->Month)); Time->Month++) {
    Days -= Length;
  }

  Time->Day      = (UINT8)(Days + 1);
  Time->TimeZone = EFI_UNSPECIFIED_TIMEZONE;
}

STATIC
BOOLEAN
IsValid (
  IN CONST EFI_TIME  *Time
  )
{
  return (Time->Year >= 1998) && (Time->Year <= 2099) && (Time->Month >= 1) && (Time->Month <= 12) &&
         (Time->Day >= 1) && (Time->Day <= DaysInMonth (Time->Year, Time->Month)) &&
         (Time->Hour < 24) && (Time->Minute < 60) && (Time->Second < 60) && (Time->Nanosecond < 1000000000) &&
         ((Time->TimeZone == EFI_UNSPECIFIED_TIMEZONE) || ((Time->TimeZone >= -1440) && (Time->TimeZone <= 1440)));
}

STATIC
UINT8
Decode (
  IN UINT8    Value,
  IN BOOLEAN  Binary
  )
{
  return Binary ? Value : BcdToDecimal8 (Value);
}

STATIC
UINT8
Encode (
  IN UINTN    Value,
  IN BOOLEAN  Binary
  )
{
  return Binary ? (UINT8)Value : DecimalToBcd8 ((UINT8)Value);
}

STATIC
EFI_STATUS
ReadClock (
  OUT EFI_TIME  *Time
  )
{
  UINTN    Polls;
  UINT8    Format, Hour, Century;
  BOOLEAN  Binary, Pm;

  for (Polls = 0; (Cmos (RTC_A) & RTC_A_UPDATING) != 0; Polls++) {
    if (Polls == UPDATE_POLLS) {
      return EFI_DEVICE_ERROR;
    }
  }

  ZeroMem (Time, sizeof (*Time));
  Time->Second = Cmos (RTC_SECONDS);
  Time->Minute = Cmos (RTC_MINUTES);
  Hour         = Cmos (RTC_HOURS);
  Time->Day    = Cmos (RTC_DAY);
  Time->Month  = Cmos (RTC_MONTH);
  Time->Year   = Cmos (RTC_YEAR);
  Century      = Cmos (RTC_CENTURY);
  Format       = Cmos (RTC_B);

  Binary       = (Format & RTC_B_BINARY) != 0;
  Time->Second = Decode (Time->Second, Binary);
  Time->Minute = Decode (Time->Minute, Binary);
  Time->Day    = Decode (Time->Day, Binary);
  Time->Month  = Decode (Time->Month, Binary);
  Century      = Decode (Century, Binary);
  Time->Year   = (UINT16)((((Century == 19) || (Century == 20)) ? Century : 20) * 100 + Decode ((UINT8)Time->Year, Binary));
  if ((Format & RTC_B_24_HOURS) != 0) {
    Time->Hour = Decode (Hour, Binary);
  } else {
    Pm         = (Hour & HOUR_PM) != 0;
    Time->Hour = (UINT8)(Decode (Hour & ~HOUR_PM, Binary) % 12 + (Pm ? 12 : 0));
  }

  Time->TimeZone = EFI_UNSPECIFIED_TIMEZONE;
  return IsValid (Time) ? EFI_SUCCESS : EFI_DEVICE_ERROR;
}

STATIC
EFI_STATUS
EFIAPI
GetTime (
  OUT EFI_TIME               *Time,
  OUT EFI_TIME_CAPABILITIES  *Capabilities OPTIONAL
  )
{
  EFI_STATUS  Status;

  if (Time == NULL) {
    return EFI_INVALID_PARAMETER;
  }

  if (Capabilities != NULL) {
    Capabilities->Resolution = 1;
    Capabilities->Accuracy   = 50000000;
    Capabilities->SetsToZero = FALSE;
  }

  if (mCached && !EfiAtRuntime ()) {
    FromSeconds (mCachedSeconds + DivU64x64Remainder (AsmReadTsc () - mCachedTsc, mTscHz, NULL), Time);
    return EFI_SUCCESS;
  }

  Status = ReadClock (Time);
  if (!EFI_ERROR (Status) && !EfiAtRuntime ()) {
    mCachedSeconds = ToSeconds (Time);
    mCachedTsc     = AsmReadTsc ();
    mCached        = TRUE;
  }

  return Status;
}

STATIC
EFI_STATUS
EFIAPI
SetTime (
  IN EFI_TIME  *Time
  )
{
  UINT8    Format;
  BOOLEAN  Binary;
  UINTN    Hour;

  if ((Time == NULL) || !IsValid (Time)) {
    return EFI_INVALID_PARAMETER;
  }

  Format = Cmos (RTC_B);
  Binary = (Format & RTC_B_BINARY) != 0;
  Hour   = Time->Hour;
  CmosSet (RTC_B, Format | RTC_B_SET);
  CmosSet (RTC_SECONDS, Encode (Time->Second, Binary));
  CmosSet (RTC_MINUTES, Encode (Time->Minute, Binary));
  if ((Format & RTC_B_24_HOURS) != 0) {
    CmosSet (RTC_HOURS, Encode (Hour, Binary));
  } else {
    CmosSet (RTC_HOURS, Encode ((Hour % 12 == 0) ? 12 : Hour % 12, Binary) | ((Hour >= 12) ? HOUR_PM : 0));
  }

  CmosSet (RTC_DAY, Encode (Time->Day, Binary));
  CmosSet (RTC_MONTH, Encode (Time->Month, Binary));
  CmosSet (RTC_YEAR, Encode (Time->Year % 100, Binary));
  CmosSet (RTC_CENTURY, Encode (Time->Year / 100, Binary));
  CmosSet (RTC_B, Format & ~RTC_B_SET);
  mCached = FALSE;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
GetWakeupTime (
  OUT BOOLEAN   *Enabled,
  OUT BOOLEAN   *Pending,
  OUT EFI_TIME  *Time
  )
{
  return EFI_UNSUPPORTED;
}

STATIC
EFI_STATUS
EFIAPI
SetWakeupTime (
  IN BOOLEAN   Enable,
  IN EFI_TIME  *Time OPTIONAL
  )
{
  return EFI_UNSUPPORTED;
}

EFI_STATUS
EFIAPI
UvmRtcEntry (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  EFI_HANDLE  Handle;

  mTscHz             = MultU64x32 (UVM_GET_PLATFORM ()->TscKHz, 1000);
  gRT->GetTime       = GetTime;
  gRT->SetTime       = SetTime;
  gRT->GetWakeupTime = GetWakeupTime;
  gRT->SetWakeupTime = SetWakeupTime;

  Handle = NULL;
  return gBS->InstallProtocolInterface (&Handle, &gEfiRealTimeClockArchProtocolGuid, EFI_NATIVE_INTERFACE, NULL);
}
