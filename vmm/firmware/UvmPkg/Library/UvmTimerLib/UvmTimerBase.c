/** @file
  The TSC frequency for SEC and PEI modules, which may have no writable globals.

  SPDX-License-Identifier: Apache-2.0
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
