/** @file
  TSC and local APIC timer frequencies.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <Base.h>
#include <Library/BaseLib.h>
#include <Library/IoLib.h>
#include <Library/UvmTscLib.h>

#define HPET_BASE            0xFED00000
#define HPET_PERIOD          (HPET_BASE + 0x004)
#define HPET_CONFIG          (HPET_BASE + 0x010)
#define HPET_COUNTER         (HPET_BASE + 0x0F0)
#define HPET_ENABLE          BIT0
#define HPET_MAX_PERIOD_FS   0x05F5E100

#define MEASURE_CYCLES       8000000
#define DEFAULT_TSC_KHZ      4000000
#define DEFAULT_APIC_BUS_KHZ 134217

STATIC
BOOLEAN
Plausible (
  IN UINT64  KHz
  )
{
  return KHz >= 100000 && KHz <= 20000000;
}

STATIC
UINT32
MeasureTscKHz (
  VOID
  )
{
  UINT32  Period, Config, Start, Ticks;
  UINT64  T0, T1, Femto;

  Period = MmioRead32 (HPET_PERIOD);
  if ((Period == 0) || (Period > HPET_MAX_PERIOD_FS)) {
    return 0;
  }

  Config = MmioRead32 (HPET_CONFIG);
  MmioWrite32 (HPET_CONFIG, Config | HPET_ENABLE);
  Start = MmioRead32 (HPET_COUNTER);
  T0    = AsmReadTsc ();
  do {
    T1 = AsmReadTsc ();
  } while (T1 - T0 < MEASURE_CYCLES);

  Ticks = MmioRead32 (HPET_COUNTER) - Start;
  T1    = AsmReadTsc ();
  MmioWrite32 (HPET_CONFIG, Config);
  if (Ticks == 0) {
    return 0;
  }

  Femto = MultU64x32 (Ticks, Period);
  return (UINT32)DivU64x64Remainder (MultU64x64 (T1 - T0, 1000000000), DivU64x32 (Femto, 1000), NULL);
}

VOID
UvmDetectFrequencies (
  OUT UINT32  *TscKHz,
  OUT UINT32  *ApicBusKHz
  )
{
  UINT32  Eax, Ebx, Ecx;
  UINT64  Hz;

  *ApicBusKHz = DEFAULT_APIC_BUS_KHZ;
  AsmCpuid (0x40000000, &Eax, NULL, NULL, NULL);
  if ((Eax >= 0x40000010) && (Eax < 0x50000000)) {
    AsmCpuid (0x40000010, &Eax, &Ebx, NULL, NULL);
    if (Plausible (Eax)) {
      *TscKHz = Eax;
      if (Ebx != 0) {
        *ApicBusKHz = Ebx;
      }

      return;
    }
  }

  AsmCpuid (0, &Eax, NULL, NULL, NULL);
  if (Eax >= 0x15) {
    AsmCpuid (0x15, &Eax, &Ebx, &Ecx, NULL);
    if ((Eax != 0) && (Ebx != 0) && (Ecx != 0)) {
      Hz = DivU64x32 (MultU64x32 (Ecx, Ebx), Eax);
      if (Plausible (DivU64x32 (Hz, 1000))) {
        *TscKHz = (UINT32)DivU64x32 (Hz, 1000);
        return;
      }
    }
  }

  *TscKHz = MeasureTscKHz ();
  if (!Plausible (*TscKHz)) {
    *TscKHz = DEFAULT_TSC_KHZ;
  }
}
