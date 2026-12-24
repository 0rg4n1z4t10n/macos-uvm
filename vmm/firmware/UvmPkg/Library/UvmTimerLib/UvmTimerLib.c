/** @file
  TimerLib on the TSC.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include "UvmTimerLib.h"

STATIC
VOID
Delay (
  IN UINT64  Cycles
  )
{
  UINT64  Start;

  Start = AsmReadTsc ();
  while (AsmReadTsc () - Start < Cycles) {
    CpuPause ();
  }
}

UINTN
EFIAPI
MicroSecondDelay (
  IN UINTN  MicroSeconds
  )
{
  Delay (DivU64x32 (MultU64x64 (MicroSeconds, UvmTscKHz ()), 1000));
  return MicroSeconds;
}

UINTN
EFIAPI
NanoSecondDelay (
  IN UINTN  NanoSeconds
  )
{
  Delay (DivU64x32 (MultU64x64 (NanoSeconds, UvmTscKHz ()), 1000000));
  return NanoSeconds;
}

UINT64
EFIAPI
GetPerformanceCounter (
  VOID
  )
{
  return AsmReadTsc ();
}

UINT64
EFIAPI
GetPerformanceCounterProperties (
  OUT UINT64  *StartValue  OPTIONAL,
  OUT UINT64  *EndValue    OPTIONAL
  )
{
  if (StartValue != NULL) {
    *StartValue = 0;
  }

  if (EndValue != NULL) {
    *EndValue = MAX_UINT64;
  }

  return MultU64x32 (UvmTscKHz (), 1000);
}

UINT64
EFIAPI
GetTimeInNanoSecond (
  IN UINT64  Ticks
  )
{
  UINT64  Seconds, Remainder, KHz;

  KHz     = UvmTscKHz ();
  Seconds = DivU64x64Remainder (Ticks, KHz, &Remainder);
  return MultU64x32 (Seconds, 1000000) + DivU64x64Remainder (MultU64x32 (Remainder, 1000000), KHz, NULL);
}
