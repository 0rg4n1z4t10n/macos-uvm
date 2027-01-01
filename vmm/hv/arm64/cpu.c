/*
 * The Intel processor that the guest sees when the Mac has none: the answers of CPUID that x86.c starts from.
 * It says only what the engine and interp.c can do.
 *
 *   UVM_VMM_AVX=1   Haswell's instructions, which macOS 13 and later need; otherwise those of Penryn and a few more. Without
 *                   it UVM_VMM_CPU_MODEL decides: macOS uses AVX unasked on a model that always has it.
 */
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <xhyve/support/misc.h>
#include "cpu.h"

#define BIT(n) (1u << (n))

bool
uvm_cpu_avx(void)
{
	static const uint8_t haswell_to_comet_lake[] = {
		0x3c, 0x3d, 0x3f, 0x45, 0x46, 0x47, 0x4e, 0x4f, 0x55, 0x56, 0x5e, 0x8e, 0x9e, 0xa5, 0xa6,
	};
	static int on = -1;
	const char *e;

	if (on < 0) {
		if ((e = getenv("UVM_VMM_AVX")) != NULL) {
			on = *e == '1';
		} else {
			uint32_t id = (e = getenv("UVM_VMM_CPU_MODEL")) != NULL ? (uint32_t)strtoul(e, NULL, 16) : 0;
			uint8_t model = (uint8_t)((id >> 12 & 0xf0) | (id >> 4 & 0xf));
			on = (id >> 8 & 0xf) == 6 && memchr(haswell_to_comet_lake, model, sizeof(haswell_to_comet_lake)) != NULL;
		}
	}
	return (on);
}

void
cpuid_count(uint32_t leaf, uint32_t sub, uint32_t *r)
{
	static const char brand[48] = "Virtual processor";
	static const uint32_t caches[3][4] = {	/* 32 kB of data, 32 kB of code, 4 MB for both */
		{ 0x121, 7 << 22 | 63, 63, 1 }, { 0x122, 7 << 22 | 63, 63, 1 }, { 0x143, 15 << 22 | 63, 4095, 1 },
	};
	bool avx = uvm_cpu_avx();

	memset(r, 0, 16);
	switch (leaf) {
	case 0:
		r[0] = 0xd, r[1] = 0x756e6547, r[2] = 0x6c65746e, r[3] = 0x49656e69;
		break;
	case 1:
		r[0] = avx ? 0x306c3 : 0x10677;
		r[1] = 0x800;
		/* sse3 pclmul ssse3 cx16 pcid sse4.1 sse4.2 popcnt aes */
		r[2] = BIT(0) | BIT(1) | BIT(9) | BIT(13) | BIT(17) | BIT(19) | BIT(20) | BIT(23) | BIT(25);
		if (avx)	/* fma movbe xsave osxsave avx f16c rdrand */
			r[2] |= BIT(12) | BIT(22) | BIT(26) | BIT(27) | BIT(28) | BIT(29) | BIT(30);
		/* fpu de pse tsc msr pae mce cx8 apic sep mtrr pge mca cmov pat pse36 clfsh mmx fxsr sse sse2 ss */
		r[3] = 0x0f8bfbfd;
		break;
	case 2:
		r[0] = 1, r[3] = 0x2c307d;
		break;
	case 4:
		if (sub < 3)
			memcpy(r, caches[sub], 16);
		break;
	case 7:
		if (sub == 0 && avx)	/* bmi1 avx2 bmi2 erms */
			r[1] = BIT(3) | BIT(5) | BIT(8) | BIT(9);
		break;
	case 0xd:
		if (avx && sub == 0)
			r[0] = 7, r[1] = r[2] = 0x340;
		else if (avx && sub == 2)
			r[0] = 0x100, r[1] = 0x240;
		break;
	case 0x80000000:
		r[0] = 0x80000008;
		break;
	case 0x80000001:
		r[2] = BIT(0) | (avx ? BIT(5) : 0);
		r[3] = BIT(11) | BIT(20) | BIT(29);
		break;
	case 0x80000002 ... 0x80000004:
		memcpy(r, brand + 16 * (leaf - 0x80000002), 16);
		break;
	case 0x80000006:
		r[2] = 0x10008040;
		break;
	case 0x80000008:
		r[0] = 48 << 8 | 40;
		break;
	}
}
