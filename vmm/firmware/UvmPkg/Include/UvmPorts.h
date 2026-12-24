/** @file
  uvm-vmm's firmware ports: disk requests and boot timeline.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#ifndef UVM_PORTS_H_
#define UVM_PORTS_H_

#include <Library/IoLib.h>

#define UVM_PORT_BLK         0xB1D0
#define UVM_PORT_MARK        0xB1D4
#define UVM_PORT_MARK_VALUE  0xB1D8
#define UVM_MAGIC            SIGNATURE_32 ('U', 'V', 'M', 'B')

#define UVM_BLK_INFO   0
#define UVM_BLK_READ   1
#define UVM_BLK_WRITE  2
#define UVM_BLK_FLUSH  3

#define UVM_BLK_FLAG_READ_ONLY  BIT0
#define UVM_BLK_FLAG_AHCI       BIT1

#define UVM_BLK_MAX_LENGTH  SIZE_1GB

typedef struct {
  UINT32    Op;
  UINT32    Slot;
  UINT64    Offset;
  UINT64    Gpa;
  UINT64    Length;
  UINT32    Status;
  UINT32    Sector;
  UINT64    Size;
  UINT32    Flags;
  UINT32    Pad;
} UVM_BLK_REQUEST;

STATIC_ASSERT (sizeof (UVM_BLK_REQUEST) == 56, "uvmblk_req is 56 bytes");

#define UVM_MARK(a, b, c, d)  IoWrite32 (UVM_PORT_MARK, SIGNATURE_32 (a, b, c, d))

#endif
