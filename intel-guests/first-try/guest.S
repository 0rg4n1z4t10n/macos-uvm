/* What the probe of the processor's bits runs in the VM, without memory translation and without touching memory. */
#define ASPSR_EL1 S3_6_C15_C8_3

.section __TEXT,__const
.globl _guest_start, _guest_flags, _guest_scratch, _guest_end
.p2align 11
_guest_start:
.macro entry
    .p2align 7
    b sync
.endm
.rept 16
    entry
.endr

/* x26: ASPSR_EL1 may be used. x23: change the flags in here, as a real handler would. None of this changes them otherwise. */
sync:
    mrs x24, esr_el1
    lsr x25, x24, #26
    sub x25, x25, #0x15
    cbz x25, called
    mov x28, x24
    mrs x25, elr_el1
    add x25, x25, #4
    msr elr_el1, x25
    eret
called:
    and x25, x24, #0xffff
    sub x25, x25, #9
    cbz x25, end
    mrs x20, spsr_el1
    cbz x26, 1f
    mrs x21, ASPSR_EL1
1:  mrs x22, nzcv
    cbz x23, 2f
    mov x25, #1
    adds w25, w25, wzr
    cbz x26, 2f
    msr ASPSR_EL1, x21
2:  eret
end:
    hvc #7

.p2align 2
_guest_flags:
    mov w1, #0x0f
    mov w2, #0x01
    mov w4, #0x03
    adds w0, w1, w2
    mrs x3, nzcv
    adds w0, w4, wzr
    mrs x6, nzcv
    adds w0, w1, w2
    svc #0
    mrs x7, nzcv
    adds w0, w4, wzr
    svc #0
    mrs x8, nzcv
    svc #9

.p2align 2
_guest_scratch:
    .space 64
_guest_end:
