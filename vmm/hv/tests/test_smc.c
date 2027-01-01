/* The guest's side of applesmc.c: the two keys from this Mac's SMC (the shim's, all 'k'), from a file if it has none, and from neither. */
#include "compat.h"
#include "../src/lib/applesmc.c"
#include "check.h"

static bool
ask(const char *key, uint8_t out[32])
{
	uint32_t v = CMD_READ;

	smc_cmd_port(0, 0, SMC_CMD, 1, &v, NULL);
	for (int i = 0; i < 4; i++) {
		v = (uint8_t)key[i];
		smc_data_port(0, 0, SMC_DATA, 1, &v, NULL);
	}
	v = 32;
	smc_data_port(0, 0, SMC_DATA, 1, &v, NULL);
	smc_err_port(0, 1, SMC_ERR, 1, &v, NULL);
	if (v != ERR_OK)
		return (false);
	for (int i = 0; i < 32; i++) {
		smc_data_port(0, 1, SMC_DATA, 1, &v, NULL);
		out[i] = (uint8_t)v;
	}
	return (true);
}

static bool
all(const uint8_t v[32], int c)
{
	for (int i = 0; i < 32; i++)
		if (v[i] != c)
			return (false);
	return (true);
}

static void
file(const char *path, size_t n)
{
	FILE *f = fopen(path, "w");

	for (size_t i = 0; i < n; i++)
		fputc(i < 32 ? 'a' : 'b', f);
	fclose(f);
	setenv("UVM_VMM_SMC_KEYS", path, 1);
	smc.osk_state = 0;
}

int
main(void)
{
	uint8_t v[32];
	char path[] = "/tmp/uvm-test-smc.XXXXXX";

	close(mkstemp(path));
	CHECK(ask("OSK0", v) && all(v, 'k'));
	CHECK(ask("OSK1", v) && all(v, 'k'));
	file(path, 64);
	CHECK(ask("OSK0", v) && all(v, 'k'));
	shim_smc_result = 0x84;
	file(path, 64);
	CHECK(ask("OSK0", v) && all(v, 'a'));
	CHECK(ask("OSK1", v) && all(v, 'b'));
	file(path, 63);
	CHECK(!ask("OSK0", v));
	file(path, 65);
	CHECK(!ask("OSK1", v));
	unlink(path);
	smc.osk_state = 0;
	CHECK(!ask("OSK0", v));
	CHECK(!ask("NONE", v));
	puts("test_smc: ok");
	return (0);
}
