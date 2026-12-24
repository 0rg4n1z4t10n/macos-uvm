/** @file
  TSC and local APIC timer frequencies.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#ifndef UVM_TSC_LIB_H_
#define UVM_TSC_LIB_H_

/**
  Ask the VMM (CPUID leaf 0x40000010), then the processor (leaf 0x15), and
  measure against the HPET if neither says.
**/
VOID
UvmDetectFrequencies (
  OUT UINT32  *TscKHz,
  OUT UINT32  *ApicBusKHz
  );

#endif
