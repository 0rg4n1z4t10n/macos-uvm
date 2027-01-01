/*
 * covers [32]: which instructions the engine and our interpreter know. Reads one to a line, "BYTES TEXT", and writes "WHAT TEXT" for each that the
 * engine doesn't translate: "interpreted" if interp.c takes it, "missing" if neither does, with the engine's reason. Nothing of the guest runs.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <engine_abi.h>
#include <translator.h>
#include "../../../vmm/hv/arm64/interp.h"

#define RAM (1u << 20)
#define FRAME 0x10000u
#define AT 0x100u

static uint8_t *ram, *scratch;

/* What where.h asks of the hypervisor. */
int __real_hv_vcpu_run(uint64_t cpu) { (void)cpu; return (-1); }
int hv_vcpu_get_reg(uint64_t cpu, uint32_t reg, uint64_t *value) { (void)cpu, (void)reg, (void)value; return (-1); }
int hv_vcpus_exit(uint64_t *cpus, uint32_t count) { (void)cpus, (void)count; return (-1); }

static void *
memory(void *arg, uint64_t gpa, uint32_t len)
{
	(void)arg, (void)len;
	return (gpa < RAM ? ram + gpa : scratch + (gpa & 0xfff));
}

static void written(void *arg, uint64_t gpa, uint32_t len) { (void)arg, (void)gpa, (void)len; }
static void port(void *arg, uint16_t p, bool write, uint32_t len, uint32_t *val) { (void)arg, (void)p, (void)write, (void)len; *val = 0; }
static bool msr(void *arg, uint32_t m, bool write, uint64_t *val) { (void)arg, (void)m, (void)write; *val = 0; return (true); }
static void cpuid(void *arg, uint32_t leaf, uint32_t sub, uint32_t out[4]) { (void)arg, (void)leaf, (void)sub; memset(out, 0, 16); }
static uint64_t tsc(void *arg) { (void)arg; return (0); }

/* What the engine has to say about the instruction at AT, or NULL if it translates it. */
static const char *
engine(uint8_t *priv, uint64_t rip, bool compat)
{
	uint64_t before = tr_stats().words;
	TrResult r = tr_translate(0, 0x1000, 0, compat, true, rip, true);
	uint32_t *w = (uint32_t *)(priv + (r.arm - PRIV_VA));
	uint64_t n = tr_stats().words - before;

	if (r.arm == 0)
		return ("doesn't decode");
	for (uint64_t i = 0; i < n; i++) {
		if (w[i] == (0xd4000001u | SVC_STOP << 5))
			return (i + 1 < n ? tr_stop_reason(w[i + 1]) : "stop");
		if (w[i] == (0xd4000001u | SVC_UD << 5))
			return ("undefined");
	}
	return (NULL);
}

static bool
interpreter(uint64_t rip, bool compat)
{
	const struct x86_env env = { NULL, memory, written, NULL, port, msr, cpuid, tsc };
	struct x86_state s = { .rip = rip, .rflags = 2, .cr0 = 0x80010033, .cr3 = 0x1000, .cr4 = 0x40620, .efer = 0xd00, .xcr0 = 7, .mxcsr = 0x1f80, .fcw = 0x37f };

	for (int i = 0; i < 16; i++)
		s.gpr[i] = (rip & ~0xfffull) + 0x800;
	for (int i = 0; i < X_SEGS; i++)
		s.seg[i] = (struct x86_seg){ .limit = 0xffffffff, .access = i == X_CS ? (compat ? 0xc09b : 0xa09b) : 0xc093, .sel = 8 };
	return (x86_step(&s, &env) != X86_UNKNOWN);
}

int
main(int argc, char **argv)
{
	bool compat = argc > 1 && strcmp(argv[1], "32") == 0;
	uint64_t rip = compat ? AT : 0xffffff8000000000ull + AT, size = 8ull << 30;
	uint8_t *priv = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);
	EngineCtx *ctx = (EngineCtx *)(priv + OFF_CTX);
	TrConfig config = { .priv = priv, .ram_size = RAM, .precise_flags = true, .hybrid = true, .has_tzcnt_lzcnt = true, .invalidation_membership = true };
	const uint64_t stubs = PRIV_VA + OFF_STUBS;
	uint64_t *table;
	char line[512];

	ram = calloc(1, RAM), scratch = calloc(1, 8192), config.ram = ram;
	if (priv == MAP_FAILED || ram == NULL || scratch == NULL)
		return (1);
	memset(priv + OFF_PAGEINFO, PI_RAM, RAM >> 12);
	for (int level = 0; level < 4; level++) {
		table = (uint64_t *)(ram + 0x1000 * (level + 1));
		table[level == 0 ? 0x1ff & rip >> 39 : 0] = table[0] = level == 3 ? FRAME | 7 : (0x1000u * (level + 2)) | 7;
	}
	config.stub_lookup = stubs, config.stub_ret_miss = stubs + 0x80, config.stub_pushf = stubs + 0x100, config.stub_sahf = stubs + 0x180;
	ctx->vcpu_count = 1;
	tr_init(&config);
	while (fgets(line, sizeof(line), stdin) != NULL) {
		char *text = strchr(line, ' ');
		uint8_t *to = ram + FRAME + AT;
		const char *why;
		unsigned byte;

		if (text == NULL)
			continue;
		memset(to, 0x90, 32);
		for (char *p = line; p + 1 < text && sscanf(p, "%2x", &byte) == 1; p += 2)
			*to++ = (uint8_t)byte;
		if ((why = engine(priv, rip, compat)) != NULL)
			printf("%s (%s)%s", interpreter(rip, compat) ? "interpreted" : "missing", why, text);
	}
	return (0);
}
