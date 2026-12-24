/** @file
  The TSC frequency for SEC and PEI modules, which may have no writable globals.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include "UvmTimerLib.h"

UINT32
UvmTscKHz (
  VOID
  )
{
  UINT32  TscKHz, ApicBusKHz;

  UvmDetectFrequencies (&TscKHz, &ApicBusKHz);
  return TscKHz;
}
