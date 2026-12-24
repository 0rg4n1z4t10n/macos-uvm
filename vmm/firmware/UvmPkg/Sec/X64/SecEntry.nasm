;------------------------------------------------------------------------------
; @file
; SPDX-License-Identifier: BSD-2-Clause-Patent
;------------------------------------------------------------------------------
#include <Base.h>

DEFAULT REL
SECTION .text

extern ASM_PFX(SecMain)

global ASM_PFX(_ModuleEntryPoint)
ASM_PFX(_ModuleEntryPoint):
    mov     esp, FixedPcdGet32 (PcdUvmPageTableBase)
    mov     ax, 0x30
    mov     ds, ax
    mov     es, ax
    mov     fs, ax
    mov     gs, ax
    mov     ss, ax
    fninit
    push    0x1F80
    ldmxcsr [rsp]
    pop     rax
    sub     rsp, 0x20
    call    ASM_PFX(SecMain)
    jmp     $
