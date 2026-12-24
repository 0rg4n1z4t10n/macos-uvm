/** @file
  The TSC frequency for DXE modules: from SEC's HOB, or detected once per module.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Guid/UvmPlatform.h>
#include <Library/HobLib.h>
#include "UvmTimerLib.h"

STATIC UINT32  mTscKHz;

UINT32
UvmTscKHz (
  VOID
  )
{
  return mTscKHz;
}

EFI_STATUS
EFIAPI
UvmTimerDxeConstructor (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  EFI_HOB_GUID_TYPE  *Hob;
  UINT32             ApicBusKHz;

  Hob = GetFirstGuidHob (&gUvmPlatformHobGuid);
  if (Hob != NULL) {
    mTscKHz = ((UVM_PLATFORM *)GET_GUID_HOB_DATA (Hob))->TscKHz;
  } else {
    UvmDetectFrequencies (&mTscKHz, &ApicBusKHz);
  }

  return EFI_SUCCESS;
}
