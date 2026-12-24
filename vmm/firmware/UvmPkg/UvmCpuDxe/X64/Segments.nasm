;------------------------------------------------------------------------------
; @file
; SPDX-License-Identifier: BSD-2-Clause-Patent
;------------------------------------------------------------------------------
DEFAULT REL
SECTION .text

; VOID EFIAPI UvmLoadSegments (UINT16 Code, UINT16 Data);
global ASM_PFX(UvmLoadSegments)
ASM_PFX(UvmLoadSegments):
    mov     ds, dx
    mov     es, dx
    mov     fs, dx
    mov     gs, dx
    mov     ss, dx
    pop     rax
    movzx   rcx, cx
    push    rcx
    push    rax
    o64 retf

extern ASM_PFX(UvmTimerInterrupt)

; The timer's interrupt handler. UefiCpuPkg's common handler executes CPUID and
; reads and writes the debug and task priority registers each time, and all of
; those can leave the guest; this one saves only what C code may change.
global ASM_PFX(UvmTimerVector)
ASM_PFX(UvmTimerVector):
    push    rbp
    mov     rbp, rsp
    push    rax
    push    rcx
    push    rdx
    push    r8
    push    r9
    push    r10
    push    r11
    cld
    sub     rsp, 512 + 0x20
    and     rsp, ~0xF
    fxsave64 [rsp + 0x20]
    lea     rcx, [rbp + 0x18]
    call    ASM_PFX(UvmTimerInterrupt)
    fxrstor64 [rsp + 0x20]
    lea     rsp, [rbp - 7 * 8]
    pop     r11
    pop     r10
    pop     r9
    pop     r8
    pop     rdx
    pop     rcx
    pop     rax
    pop     rbp
    iretq

extern ASM_PFX(UvmException)

; One entry per processor exception, 16 bytes apart. The processor pushes an
; error code for some of them; a zero stands in for it for the others.
%macro ExceptionEntry 1
    align 16
  %if (%1 == 8) || ((%1 >= 10) && (%1 <= 14)) || (%1 == 17) || (%1 == 21) || (%1 == 29) || (%1 == 30)
  %else
    push    byte 0
  %endif
    push    byte %1
    jmp     near ExceptionCommon
%endmacro

align 16
global ASM_PFX(UvmExceptionVectors)
ASM_PFX(UvmExceptionVectors):
%assign vector 0
%rep 32
    ExceptionEntry vector
  %assign vector vector + 1
%endrep

; Nothing here resumes after an exception, so only what the report shows is
; saved: the general registers, below vector, error code, RIP, CS, RFLAGS,
; RSP and SS.
ExceptionCommon:
    push    r15
    push    r14
    push    r13
    push    r12
    push    r11
    push    r10
    push    r9
    push    r8
    push    rdi
    push    rsi
    push    rbp
    push    rbx
    push    rdx
    push    rcx
    push    rax
    cld
    mov     rcx, rsp
    and     rsp, ~0xF
    sub     rsp, 0x20
    call    ASM_PFX(UvmException)
    jmp     $
