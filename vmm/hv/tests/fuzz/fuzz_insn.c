/*
 * Any bytes as an instruction, with any registers and page tables, in all CPU
 * modes: the emulator may refuse them, no more. What it computes is checked
 * by test_insn.c.
 */
#include "../check.h"
#include "../insn.h"
#include "fuzz.h"
#include <xhyve/support/psl.h>

int
LLVMFuzzerInitialize(int *argc, char ***argv)
{
	(void)argc, (void)argv;
	fuzz_quiet();
	return (0);
}

int
LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	static _Alignas(4096) uint8_t pt[8 * 4096];
	static struct insn_cpu cpu;
	struct in in_ = { data, data + size }, *in = &in_;
	struct insn_env env = { 0 };
	uint8_t insn[VIE_INST_SIZE], mode = in8(in), seg = in8(in);
	bool again;

	env.paging.cpu_mode = (enum vm_cpu_mode[]){ CPU_MODE_REAL, CPU_MODE_PROTECTED, CPU_MODE_COMPATIBILITY, CPU_MODE_64BIT }[mode & 3];
	env.paging.paging_mode = (enum vm_paging_mode[]){ PAGING_MODE_FLAT, PAGING_MODE_32, PAGING_MODE_PAE, PAGING_MODE_64 }[mode >> 2 & 3];
	env.paging.cpl = mode & 16 ? 3 : 0;
	env.paging.cr3 = in16(in) & 0x7fff;
	env.cr0 = mode & 32 ? 0x80040031 : 0x80000031;
	env.seg.access = 0x90u | (seg & 0xf) | (seg & 16 ? 0x4000u : 0) | (seg & 32 ? 0x10000u : 0);
	env.seg.base = seg & 64 ? 0 : in32(in);
	env.seg.limit = seg & 128 ? 0xffffffff : in32(in);
	env.pt = pt;
	env.pt_size = sizeof(pt);
	in_bytes(in, insn, sizeof(insn));

	memset(&cpu, 0, sizeof(cpu));
	cpu.rflags = 2 | (in16(in) & (PSL_C | PSL_D | PSL_AC));
	for (int i = in8(in) & 15; i >= 0; i--) {
		uint8_t what = in8(in);

		cpu.r[what & 15] = what & 128 ? in64(in) : (uint64_t)(what & 64 ? insn_ram : insn_mmio) + in16(in) % 5000;
	}
	memset(pt, 0, sizeof(pt));
	for (int i = in8(in) & 31; i >= 0; i--) {
		uint32_t v = in32(in);

		*(uint32_t *)(void *)(pt + (v & 0x1ffc)) = v >> 13 & 0x70ff;
	}
	uint64_t gpa = (uint64_t)insn_mmio + in16(in) % 5000;
	(void)insn_emulate(&cpu, &env, insn, in8(in) % 16, mode & 64 ? gpa : VIE_INVALID_GLA, gpa, &again);
	return (0);
}
