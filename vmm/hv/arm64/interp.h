#pragma once
/*
 * An interpreter for the x86 code that the engine doesn't run: 16-bit code, 32-bit code without paging,
 * and single instructions that the engine hands back.
 */
#include <stdbool.h>
#include <stdint.h>

enum { X_ES, X_CS, X_SS, X_DS, X_FS, X_GS, X_SEGS };
enum { X_RAX, X_RCX, X_RDX, X_RBX, X_RSP, X_RBP, X_RSI, X_RDI };

/* Access rights as in a VMCS: type 0-3, s 4, dpl 5-6, p 7, avl 12, l 13, db 14, g 15, unusable 16. */
#define X_SEG_L (1u << 13)
#define X_SEG_DB (1u << 14)
#define X_SEG_UNUSABLE (1u << 16)

struct x86_seg {
	uint64_t base;
	uint32_t limit, access;
	uint16_t sel;
};

struct x86_table {
	uint64_t base;
	uint32_t limit;
};

struct x86_state {
	uint64_t gpr[16], rip, rflags;
	uint64_t cr0, cr2, cr3, cr4, cr8, efer, xcr0;
	uint64_t star, lstar, cstar, sfmask, kernel_gs_base, tsc_aux;
	uint64_t sysenter_cs, sysenter_esp, sysenter_eip;
	struct x86_seg seg[X_SEGS], ldt, tr;
	struct x86_table gdt, idt;
	uint32_t cpl, mxcsr;
	uint64_t xmm[16][2], ymm_hi[16][2];
	uint64_t mm[8];
	uint16_t fp_exp[8], fcw, fsw, fop, fcs, fds;
	uint8_t fp_top, fp_tags;	/* a tag's bit is set when the register is in use */
	uint64_t fip, fdp;
	bool irq_shadow;
};

struct x86_env {
	void *arg;
	/* Host address of LEN bytes of guest memory at GPA, all in one page, or NULL for a device. */
	void *(*memory)(void *arg, uint64_t gpa, uint32_t len);
	void (*written)(void *arg, uint64_t gpa, uint32_t len);
	void (*device)(void *arg, uint64_t gpa, bool write, uint32_t len, uint64_t *val);
	void (*port)(void *arg, uint16_t port, bool write, uint32_t len, uint32_t *val);
	bool (*msr)(void *arg, uint32_t msr, bool write, uint64_t *val);
	void (*cpuid)(void *arg, uint32_t leaf, uint32_t sub, uint32_t out[4]);
	uint64_t (*tsc)(void *arg);
};

enum x86_result {
	X86_OK,			/* one instruction, or the start of the handler of its fault */
	X86_HLT,		/* the instruction was hlt; rip is past it */
	X86_TRIPLE_FAULT,
	X86_UNKNOWN		/* nothing has changed */
};

enum x86_result x86_step(struct x86_state *s, const struct x86_env *env);
/* Go to the guest's handler for VECTOR. A software interrupt's rip is past its instruction. */
enum x86_result x86_deliver(struct x86_state *s, const struct x86_env *env, int vector, bool has_error, uint32_t error, bool software);
/* The guest's page tables: false for a page that isn't there. */
bool x86_translate(struct x86_state *s, const struct x86_env *env, uint64_t va, uint64_t *gpa);
