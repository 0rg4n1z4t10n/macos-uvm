/* uvm_prng.c: kernel random number generator behind register_and_init_prng(). */
#ifdef UVM_SELFTEST
#include "selftest_shim.h"
#include <corecrypto/cckprng.h>
#else
#include <string.h>
#include <mach/boolean.h>
#include <mach/machine.h>
#include <kern/cpu_number.h>
#include <kern/debug.h>
#include <kern/startup.h>
#include <machine/machine_routines.h>
#include <prng/random.h>

extern void read_frandom(void *buffer, unsigned int numBytes);
#endif
#include "uvm_crypto.h"

#define UVM_REFRESH_CYCLES (1ULL << 27)

struct uvm_lock {
	uint32_t held;
};

struct uvm_gen {
	struct uvm_lock lock;
	bool ready;
	uint64_t epoch;
	uint8_t key[32];
} __attribute__((aligned(64)));

static struct {
	struct uvm_lock lock;
	bool has_rdrand;
	uint64_t epoch;
	uint8_t key[32];
	uint64_t last_refresh;
	cckprng_getentropy getentropy;
	void *getentropy_arg;
	struct uvm_gen gens[MAX_CPUS];
} uvm_prng;

/*
 * Random numbers are wanted with spinlocks held and with preemption off, so
 * the state is guarded by plain spinning with interrupts disabled.
 */
static boolean_t
lock_state(struct uvm_lock *l)
{
	boolean_t enabled = ml_set_interrupts_enabled(FALSE);

	while (__atomic_exchange_n(&l->held, 1, __ATOMIC_ACQUIRE) != 0) {
		__asm__ volatile ("pause");
	}
	return enabled;
}

static void
unlock_state(struct uvm_lock *l, boolean_t enabled)
{
	__atomic_store_n(&l->held, 0, __ATOMIC_RELEASE);
	ml_set_interrupts_enabled(enabled);
}

static bool
cpu_has_rdrand(void)
{
	uint32_t a = 1, b, c = 0, d;

	__asm__ volatile ("cpuid" : "+a"(a), "=b"(b), "+c"(c), "=d"(d));
	return (c >> 30) & 1;
}

static uint64_t
hardware_noise(void)
{
	uint64_t v = 0;
	uint8_t ok = 0;

	if (uvm_prng.has_rdrand) {
		for (unsigned tries = 0; tries < 10 && !ok; tries++) {
			__asm__ volatile ("rdrand %0; setc %1" : "=r"(v), "=qm"(ok) : : "cc");
		}
	}
	return v;
}

struct uvm_mix {
	char label[8];
	uint8_t key[32];
	uint8_t input[32];
	uint64_t index;
	uint64_t cycles;
	uint64_t noise;
};

static void
mix_key(uint8_t key[32], const char label[8], const uint8_t input[32], uint64_t index)
{
	struct uvm_mix m = {
		.index = index,
		.cycles = __builtin_readcyclecounter(),
		.noise = hardware_noise(),
	};

	memcpy(m.label, label, sizeof(m.label));
	memcpy(m.key, key, sizeof(m.key));
	memcpy(m.input, input, sizeof(m.input));
	uvm_sha256(&m, sizeof(m), key);
	uvm_wipe(&m, sizeof(m));
}

static void
prng_reseed(__unused struct cckprng_ctx *ctx, size_t nbytes, const void *seed)
{
	uint8_t digest[32];
	boolean_t enabled;

	uvm_sha256(seed, nbytes, digest);
	enabled = lock_state(&uvm_prng.lock);
	mix_key(uvm_prng.key, "uvmseed", digest, 0);
	__atomic_fetch_add(&uvm_prng.epoch, 1, __ATOMIC_RELEASE);
	unlock_state(&uvm_prng.lock, enabled);
	uvm_wipe(digest, sizeof(digest));
}

static void
prng_init(struct cckprng_ctx *ctx, size_t seed_nbytes, const void *seed,
    size_t nonce_nbytes, const void *nonce, cckprng_getentropy getentropy,
    void *getentropy_arg)
{
	uvm_prng.has_rdrand = cpu_has_rdrand();
	uvm_prng.getentropy = getentropy;
	uvm_prng.getentropy_arg = getentropy_arg;
	uvm_prng.last_refresh = __builtin_readcyclecounter();
	prng_reseed(ctx, seed_nbytes, seed);
	prng_reseed(ctx, nonce_nbytes, nonce);
}

static void
prng_init_with_getentropy(struct cckprng_ctx *ctx, unsigned max_ngens,
    size_t seed_nbytes, const void *seed, size_t nonce_nbytes, const void *nonce,
    cckprng_getentropy getentropy, void *getentropy_arg)
{
	if (max_ngens > MAX_CPUS) {
		panic("uvm_prng: %u generators asked for, %u available",
		    max_ngens, (unsigned)MAX_CPUS);
	}
	prng_init(ctx, seed_nbytes, seed, nonce_nbytes, nonce, getentropy, getentropy_arg);
}

static struct uvm_gen *
find_gen(unsigned gen_idx)
{
	if (gen_idx >= MAX_CPUS) {
		panic("uvm_prng: generator %u out of range", gen_idx);
	}
	return &uvm_prng.gens[gen_idx];
}

static void
rekey_gen(struct uvm_gen *g, unsigned gen_idx)
{
	uint8_t root[32];
	boolean_t enabled = lock_state(&uvm_prng.lock);

	memcpy(root, uvm_prng.key, sizeof(root));
	g->epoch = uvm_prng.epoch;
	unlock_state(&uvm_prng.lock, enabled);
	mix_key(g->key, "uvm-gen", root, gen_idx);
	uvm_wipe(root, sizeof(root));
}

static void
prng_initgen(__unused struct cckprng_ctx *ctx, unsigned gen_idx)
{
	struct uvm_gen *g = find_gen(gen_idx);
	boolean_t enabled = lock_state(&g->lock);

	rekey_gen(g, gen_idx);
	g->ready = true;
	unlock_state(&g->lock, enabled);
}

static void
prng_refresh(struct cckprng_ctx *ctx)
{
	uint64_t now = __builtin_readcyclecounter();
	uint64_t last = __atomic_load_n(&uvm_prng.last_refresh, __ATOMIC_RELAXED);
	uint8_t entropy[CCKPRNG_ENTROPY_SIZE];
	size_t nbytes = sizeof(entropy);

	if (uvm_prng.getentropy == NULL || now - last < UVM_REFRESH_CYCLES ||
	    !__atomic_compare_exchange_n(&uvm_prng.last_refresh, &last, now, false,
	    __ATOMIC_RELAXED, __ATOMIC_RELAXED)) {
		return;
	}
	if (uvm_prng.getentropy(&nbytes, entropy, uvm_prng.getentropy_arg) > 0 && nbytes > 0) {
		prng_reseed(ctx, nbytes, entropy);
	}
	uvm_wipe(entropy, sizeof(entropy));
}

static void
prng_generate(__unused struct cckprng_ctx *ctx, unsigned gen_idx, size_t nbytes, void *out)
{
	static const uint8_t nonce[12];
	struct uvm_gen *g = find_gen(gen_idx);
	uint8_t *dst = out;

	while (nbytes > 0) {
		size_t chunk = nbytes < CCKPRNG_GENERATE_MAX_NBYTES ? nbytes : CCKPRNG_GENERATE_MAX_NBYTES;
		uint8_t block[64], next_key[32];
		size_t pos = sizeof(next_key);
		uint32_t counter = 0;
		boolean_t enabled = lock_state(&g->lock);

		if (!g->ready) {
			panic("uvm_prng: generator %u used before it was set up", gen_idx);
		}
		if (g->epoch != __atomic_load_n(&uvm_prng.epoch, __ATOMIC_ACQUIRE)) {
			rekey_gen(g, gen_idx);
		}
		uvm_chacha20_block(g->key, counter++, nonce, block);
		memcpy(next_key, block, sizeof(next_key));
		nbytes -= chunk;
		while (chunk > 0) {
			size_t n;

			if (pos == sizeof(block)) {
				uvm_chacha20_block(g->key, counter++, nonce, block);
				pos = 0;
			}
			n = chunk < sizeof(block) - pos ? chunk : sizeof(block) - pos;
			memcpy(dst, block + pos, n);
			pos += n;
			dst += n;
			chunk -= n;
		}
		memcpy(g->key, next_key, sizeof(next_key));
		unlock_state(&g->lock, enabled);
		uvm_wipe(block, sizeof(block));
		uvm_wipe(next_key, sizeof(next_key));
	}
}

static const struct cckprng_funcs uvm_prng_funcs = {
	.init = prng_init,
	.initgen = prng_initgen,
	.reseed = prng_reseed,
	.refresh = prng_refresh,
	.generate = prng_generate,
	.init_with_getentropy = prng_init_with_getentropy,
};

/* read_frandom() also works before the generator is registered; read_random() does not. */
void
uvm_random(void *out, size_t len)
{
	uint8_t *dst = out;

	while (len > 0) {
		unsigned n = len < 4096 ? (unsigned)len : 4096;

		read_frandom(dst, n);
		dst += n;
		len -= n;
	}
}

void
uvm_prng_register(void)
{
	register_and_init_prng((struct cckprng_ctx *)&uvm_prng, &uvm_prng_funcs);
}

#ifndef UVM_SELFTEST
STARTUP(SYSCTL, STARTUP_RANK_LATE_NTH(1), uvm_prng_register);
#endif
