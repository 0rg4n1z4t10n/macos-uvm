/** @file
  What SEC found out once, so that nothing after it asks the VMM again.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#ifndef UVM_PLATFORM_H_
#define UVM_PLATFORM_H_

typedef struct {
  UINT32     TscKHz;
  UINT32     ApicBusKHz;
  UINT64     LowMemory;
  UINT64     HighMemory;
  UINT32     PciMmio32Base;
  BOOLEAN    HasPorts;
} UVM_PLATFORM;

extern EFI_GUID  gUvmPlatformHobGuid;

#define UVM_GET_PLATFORM()  ((UVM_PLATFORM *)((EFI_HOB_GUID_TYPE *)GetFirstGuidHob (&gUvmPlatformHobGuid) + 1))

#endif
