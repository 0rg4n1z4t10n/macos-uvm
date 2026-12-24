/** @file
  CPU, timer and metronome architectural protocols.

  The tick comes from the local APIC timer in periodic mode: one MMIO write
  (EOI) per interrupt. The time reported to the DXE core is what the TSC says has
  passed, so late or merged ticks don't slow its clock down.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Guid/IdleLoopEvent.h>
#include <Guid/UvmPlatform.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/CpuLib.h>
#include <Library/HobLib.h>
#include <Library/IoLib.h>
#include <Library/NestedInterruptTplLib.h>
#include <Library/PcdLib.h>
#include <Library/TimerLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Protocol/Cpu.h>
#include <Protocol/Metronome.h>
#include <Protocol/Timer.h>
#include <UvmPorts.h>

#define APIC_BASE            0xFEE00000
#define APIC_EOI             (APIC_BASE + 0x0B0)
#define APIC_SPURIOUS        (APIC_BASE + 0x0F0)
#define APIC_LVT_TIMER       (APIC_BASE + 0x320)
#define APIC_TIMER_INITIAL   (APIC_BASE + 0x380)
#define APIC_TIMER_DIVIDE    (APIC_BASE + 0x3E0)
#define APIC_ENABLE          BIT8
#define APIC_LVT_MASKED      BIT16
#define APIC_LVT_PERIODIC    BIT17
#define APIC_DIVIDE_BY_16    0x3
#define SPURIOUS_VECTOR      0xFF
#define TIMER_VECTOR         0x20

#define DATA_SELECTOR        0x30
#define CODE_SELECTOR        0x38

VOID
EFIAPI
UvmLoadSegments (
  IN UINT16  Code,
  IN UINT16  Data
  );

VOID
EFIAPI
UvmTimerVector (
  VOID
  );

#define EXCEPTION_COUNT       32
#define EXCEPTION_ENTRY_SIZE  16

extern UINT8  UvmExceptionVectors[EXCEPTION_COUNT * EXCEPTION_ENTRY_SIZE];

STATIC CONST UINT64  mGdtTemplate[] = {
  0,
  0x00CF93000000FFFF,
  0x00CF9F000000FFFF,
  0x00CF93000000FFFF,
  0x00CF9B000000FFFF,
  0x000F9B000000FFFF,
  0x00CF93000000FFFF,
  0x00AF9B000000FFFF,
  0
};

STATIC UINT64            mGdt[ARRAY_SIZE (mGdtTemplate)];
STATIC IA32_IDT_GATE_DESCRIPTOR  mIdt[256];
STATIC BOOLEAN           mInterruptState;
STATIC UINT32            mTscKHz;
STATIC UINT32            mApicBusKHz;
STATIC EFI_TIMER_NOTIFY  mNotify;
STATIC UINT64            mPeriod;
STATIC UINT64            mLastTsc;
STATIC NESTED_INTERRUPT_STATE  mNested;

STATIC
EFI_STATUS
EFIAPI
CpuFlush (
  IN EFI_CPU_ARCH_PROTOCOL  *This,
  IN EFI_PHYSICAL_ADDRESS   Start,
  IN UINT64                 Length,
  IN EFI_CPU_FLUSH_TYPE     FlushType
  )
{
  return FlushType == EfiCpuFlushTypeWriteBackInvalidate || FlushType == EfiCpuFlushTypeInvalidate ? EFI_SUCCESS : EFI_UNSUPPORTED;
}

STATIC
EFI_STATUS
EFIAPI
CpuEnableInterrupt (
  IN EFI_CPU_ARCH_PROTOCOL  *This
  )
{
  mInterruptState = TRUE;
  EnableInterrupts ();
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
CpuDisableInterrupt (
  IN EFI_CPU_ARCH_PROTOCOL  *This
  )
{
  mInterruptState = FALSE;
  DisableInterrupts ();
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
CpuGetInterruptState (
  IN  EFI_CPU_ARCH_PROTOCOL  *This,
  OUT BOOLEAN                *State
  )
{
  if (State == NULL) {
    return EFI_INVALID_PARAMETER;
  }

  *State = mInterruptState;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
CpuInit (
  IN EFI_CPU_ARCH_PROTOCOL  *This,
  IN EFI_CPU_INIT_TYPE      InitType
  )
{
  return EFI_UNSUPPORTED;
}

STATIC
EFI_STATUS
EFIAPI
CpuRegisterInterruptHandler (
  IN EFI_CPU_ARCH_PROTOCOL      *This,
  IN EFI_EXCEPTION_TYPE         InterruptType,
  IN EFI_CPU_INTERRUPT_HANDLER  InterruptHandler
  )
{
  return EFI_UNSUPPORTED;
}

STATIC
EFI_STATUS
EFIAPI
CpuGetTimerValue (
  IN  EFI_CPU_ARCH_PROTOCOL  *This,
  IN  UINT32                 TimerIndex,
  OUT UINT64                 *TimerValue,
  OUT UINT64                 *TimerPeriod OPTIONAL
  )
{
  if (TimerValue == NULL) {
    return EFI_INVALID_PARAMETER;
  }

  if (TimerIndex != 0) {
    return EFI_INVALID_PARAMETER;
  }

  *TimerValue = AsmReadTsc ();
  if (TimerPeriod != NULL) {
    *TimerPeriod = DivU64x32 (1000000000000ULL, mTscKHz);
  }

  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
CpuSetMemoryAttributes (
  IN EFI_CPU_ARCH_PROTOCOL  *This,
  IN EFI_PHYSICAL_ADDRESS   BaseAddress,
  IN UINT64                 Length,
  IN UINT64                 Attributes
  )
{
  return EFI_SUCCESS;
}

STATIC EFI_CPU_ARCH_PROTOCOL  mCpu = {
  CpuFlush,
  CpuEnableInterrupt,
  CpuDisableInterrupt,
  CpuGetInterruptState,
  CpuInit,
  CpuRegisterInterruptHandler,
  CpuGetTimerValue,
  CpuSetMemoryAttributes,
  1,
  64
};

STATIC
VOID
Report (
  IN CONST CHAR8  *Name,
  IN UINT64       Value
  )
{
  INTN  Shift;

  while (*Name != 0) {
    IoWrite8 (0x3F8, *Name++);
  }

  for (Shift = 60; Shift >= 0; Shift -= 4) {
    IoWrite8 (0x3F8, "0123456789abcdef"[RShiftU64 (Value, Shift) & 0xF]);
  }
}

/**
  Say on COM1 what went wrong and stop.
**/
VOID
EFIAPI
UvmException (
  IN CONST UINT64  *Frame
  )
{
  STATIC CONST CHAR8  *Names[] = {
    "\r\nrax ", " rcx ", " rdx ", " rbx ", "\r\nrbp ", " rsi ", " rdi ", " r8  ", "\r\nr9  ", " r10 ", " r11 ", " r12 ",
    "\r\nr13 ", " r14 ", " r15 ", "\r\nuvm firmware: exception ", " error ", "\r\nrip ", " cs  ", " rfl ", " rsp "
  };
  UINTN  Index;

  for (Index = 15; Index < ARRAY_SIZE (Names); Index++) {
    Report (Names[Index], Frame[Index]);
  }

  Report ("\r\ncr2 ", AsmReadCr2 ());
  Report (" cr3 ", AsmReadCr3 ());
  for (Index = 0; Index < 15; Index++) {
    Report (Names[Index], Frame[Index]);
  }

  IoWrite8 (0x3F8, '\r');
  IoWrite8 (0x3F8, '\n');
  IoWrite32 (UVM_PORT_MARK_VALUE, (UINT32)Frame[15]);
  UVM_MARK ('E', 'X', 'C', 'P');
  CpuDeadLoop ();
}

STATIC
VOID
SetGate (
  IN UINTN  Vector,
  IN UINTN  Handler
  )
{
  IA32_IDT_GATE_DESCRIPTOR  *Gate;

  Gate                   = &mIdt[Vector];
  Gate->Bits.OffsetLow   = (UINT32)Handler & 0xFFFF;
  Gate->Bits.Selector    = CODE_SELECTOR;
  Gate->Bits.GateType    = IA32_IDT_GATE_TYPE_INTERRUPT_32;
  Gate->Bits.OffsetHigh  = ((UINT32)Handler >> 16) & 0xFFFF;
  Gate->Bits.OffsetUpper = (UINT32)RShiftU64 (Handler, 32);
}

/**
  Called by UvmTimerVector with the interrupted code's RFLAGS on the stack.
**/
VOID
EFIAPI
UvmTimerInterrupt (
  IN OUT UINT64  *Rflags
  )
{
  EFI_SYSTEM_CONTEXT_X64  Registers;
  EFI_SYSTEM_CONTEXT      Context;
  EFI_TPL                 OriginalTpl;
  UINT64                  Now, Elapsed;

  OriginalTpl = NestedInterruptRaiseTPL ();
  MmioWrite32 (APIC_EOI, 0);

  Now      = AsmReadTsc ();
  Elapsed  = DivU64x32 (MultU64x32 (Now - mLastTsc, 10000), mTscKHz);
  mLastTsc = Now;
  if (mNotify != NULL) {
    mNotify (Elapsed);
  }

  Registers.Rflags         = *Rflags;
  Context.SystemContextX64 = &Registers;
  NestedInterruptRestoreTPL (OriginalTpl, Context, &mNested);
  *Rflags = Registers.Rflags;
}

STATIC
EFI_STATUS
EFIAPI
TimerRegisterHandler (
  IN EFI_TIMER_ARCH_PROTOCOL  *This,
  IN EFI_TIMER_NOTIFY         NotifyFunction
  )
{
  if ((NotifyFunction == NULL) && (mNotify == NULL)) {
    return EFI_INVALID_PARAMETER;
  }

  if ((NotifyFunction != NULL) && (mNotify != NULL)) {
    return EFI_ALREADY_STARTED;
  }

  mNotify = NotifyFunction;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
TimerSetPeriod (
  IN EFI_TIMER_ARCH_PROTOCOL  *This,
  IN UINT64                   TimerPeriod
  )
{
  UINT64  Count;

  if (TimerPeriod == 0) {
    MmioWrite32 (APIC_LVT_TIMER, APIC_LVT_MASKED | TIMER_VECTOR);
    MmioWrite32 (APIC_TIMER_INITIAL, 0);
  } else {
    Count = DivU64x32 (MultU64x32 (TimerPeriod, mApicBusKHz), 10000 * 16);
    Count = MIN (MAX (Count, 1), MAX_UINT32);
    mLastTsc = AsmReadTsc ();
    MmioWrite32 (APIC_TIMER_DIVIDE, APIC_DIVIDE_BY_16);
    MmioWrite32 (APIC_LVT_TIMER, APIC_LVT_PERIODIC | TIMER_VECTOR);
    MmioWrite32 (APIC_TIMER_INITIAL, (UINT32)Count);
  }

  mPeriod = TimerPeriod;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
TimerGetPeriod (
  IN  EFI_TIMER_ARCH_PROTOCOL  *This,
  OUT UINT64                   *TimerPeriod
  )
{
  if (TimerPeriod == NULL) {
    return EFI_INVALID_PARAMETER;
  }

  *TimerPeriod = mPeriod;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
TimerGenerateSoftInterrupt (
  IN EFI_TIMER_ARCH_PROTOCOL  *This
  )
{
  return EFI_UNSUPPORTED;
}

STATIC EFI_TIMER_ARCH_PROTOCOL  mTimer = {
  TimerRegisterHandler,
  TimerSetPeriod,
  TimerGetPeriod,
  TimerGenerateSoftInterrupt
};

STATIC
EFI_STATUS
EFIAPI
MetronomeWaitForTick (
  IN EFI_METRONOME_ARCH_PROTOCOL  *This,
  IN UINT32                       TickNumber
  )
{
  MicroSecondDelay (TickNumber);
  return EFI_SUCCESS;
}

STATIC EFI_METRONOME_ARCH_PROTOCOL  mMetronome = {
  MetronomeWaitForTick,
  10
};

STATIC
VOID
EFIAPI
OnIdle (
  IN EFI_EVENT  Event,
  IN VOID       *Context
  )
{
  CpuSleep ();
}

EFI_STATUS
EFIAPI
UvmCpuEntry (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  UVM_PLATFORM              *Platform;
  IA32_DESCRIPTOR           Gdtr, Idtr;
  UINTN                     Index;
  EFI_EVENT                 Event;
  EFI_HANDLE                Handle;

  Platform    = UVM_GET_PLATFORM ();
  mTscKHz     = Platform->TscKHz;
  mApicBusKHz = Platform->ApicBusKHz;

  DisableInterrupts ();
  CopyMem (mGdt, mGdtTemplate, sizeof (mGdt));
  Gdtr.Base  = (UINTN)mGdt;
  Gdtr.Limit = sizeof (mGdt) - 1;
  AsmWriteGdtr (&Gdtr);
  UvmLoadSegments (CODE_SELECTOR, DATA_SELECTOR);

  Idtr.Base  = (UINTN)mIdt;
  Idtr.Limit = sizeof (mIdt) - 1;
  AsmWriteIdtr (&Idtr);
  for (Index = 0; Index < EXCEPTION_COUNT; Index++) {
    SetGate (Index, (UINTN)&UvmExceptionVectors[Index * EXCEPTION_ENTRY_SIZE]);
  }

  SetGate (TIMER_VECTOR, (UINTN)UvmTimerVector);
  MmioWrite32 (APIC_SPURIOUS, APIC_ENABLE | SPURIOUS_VECTOR);
  TimerSetPeriod (&mTimer, FixedPcdGet64 (PcdUvmTimerPeriod));

  gBS->CreateEventEx (EVT_NOTIFY_SIGNAL, TPL_NOTIFY, OnIdle, NULL, &gIdleLoopEventGuid, &Event);

  Handle = NULL;
  return gBS->InstallMultipleProtocolInterfaces (
                &Handle,
                &gEfiCpuArchProtocolGuid,
                &mCpu,
                &gEfiTimerArchProtocolGuid,
                &mTimer,
                &gEfiMetronomeArchProtocolGuid,
                &mMetronome,
                NULL
                );
}
