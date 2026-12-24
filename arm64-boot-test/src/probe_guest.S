#ifdef __arm64__
.section __TEXT,__const
.globl _pg_start, _pg_end, _pg_calls, _pg_bp, _pg_bp_insn, _pg_pac, _pg_timer, _pg_exits
.p2align 14
_pg_start:
.space 0x200
b .
.p2align 7
b .
.p2align 7
_pg_fiq:
    mrs x9, s3_0_c12_c8_0
    str x9, [x20]
    msr s3_0_c12_c8_1, x9
    mov x9, #2
    str x9, [x20, #8]
    msr cntv_ctl_el0, xzr
    hvc #7
.p2align 11

_pg_calls:
    mrs x9, cntfrq_el0
    str x9, [x20], #8
    mrs x9, id_aa64isar1_el1
    str x9, [x20], #8
    mrs x9, id_aa64isar2_el1
    str x9, [x20], #8
    mrs x9, id_aa64pfr1_el1
    str x9, [x20], #8
    mrs x9, id_aa64mmfr0_el1
    str x9, [x20], #8
1:  ldr x0, [x21], #8
    cbz x0, 2f
    mov x1, xzr
    mov x2, xzr
    hvc #0
    str x0, [x20], #8
    b 1b
2:  hvc #7

_pg_bp:
    movz x0, #0xc100, lsl #16
_pg_bp_insn:
    hvc #0
    cbnz x0, .
    hvc #7

_pg_pac:
    mrs x9, sctlr_el1
    orr x9, x9, #(1 << 31)
    msr sctlr_el1, x9
    isb
    adr x10, _pg_pac
    mov x11, #42
    .arch_extension pauth
    pacia x10, x11
    str x10, [x20]
    autia x10, x11
    str x10, [x20, #8]
    hvc #7

_pg_timer:
    adr x9, _pg_start
    msr vbar_el1, x9
    mrs x9, s3_0_c12_c12_5
    orr x9, x9, #1
    msr s3_0_c12_c12_5, x9
    isb
    ldr w9, [x22, #0x14]
    and w9, w9, #~2
    str w9, [x22, #0x14]
    add x23, x22, #0x10000
    mov w10, #(1 << 27)
    ldr w9, [x23, #0x80]
    bic w9, w9, w10
    str w9, [x23, #0x80]
    str w10, [x23, #0x100]
    mov w9, #0x3
    str w9, [x24]
    mov x9, #0xff
    msr s3_0_c4_c6_0, x9
    mov x9, #1
    msr s3_0_c12_c12_6, x9
    isb
    mov x9, #1000
    msr cntv_tval_el0, x9
    mov x9, #1
    msr cntv_ctl_el0, x9
    isb
    msr daifclr, #3
1:  wfi
    b 1b

_pg_exits:
1:  hvc #1
    subs x19, x19, #1
    b.ne 1b
    hvc #7
.p2align 14
_pg_end:
#endif
