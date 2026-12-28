/*
 * smc-keys FILE: asks this Mac's own system controller (SMC) for OSK0 and OSK1, the two values that macOS up to 10.15 wants to hear from the Mac it runs on.
 * It asks for the key's description first, as the driver wants it, and if there is none it reads without: the controller itself can hold keys that it doesn't describe.
 * A key that every Mac has and a made-up one, asked the same way, show what the answers mean; the SMC's list of its keys is searched for the two, but not shown.
 * If it gives both, they go to FILE, which only this user can read, for a VM on this Mac. A FILE that is there already is compared, not changed.
 * Shown are found or not, lengths and result codes, never the values.
 */
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef mach_port_t io_object_t;
extern void *IOServiceMatching(const char *name);
extern kern_return_t IOServiceGetMatchingServices(mach_port_t port, void *matching, io_object_t *iterator);
extern kern_return_t IORegistryCreateIterator(mach_port_t port, const char *plane, uint32_t options, io_object_t *iterator);
extern io_object_t IOIteratorNext(io_object_t iterator);
extern kern_return_t IOObjectGetClass(io_object_t object, char name[128]);
extern kern_return_t IOObjectRelease(io_object_t object);
extern kern_return_t IOServiceOpen(io_object_t service, task_port_t task, uint32_t type, io_object_t *connect);
extern kern_return_t IOServiceClose(io_object_t connect);
extern kern_return_t IOConnectCallStructMethod(mach_port_t connect, uint32_t selector, const void *in, size_t in_size, void *out, size_t *out_size);

enum { SMC_CALL = 2, SMC_READ = 5, SMC_KEY_AT = 8, SMC_KEY_INFO = 9 };

struct smc {
	uint32_t key;
	uint8_t version[4];
	uint16_t release, unused, limit_version, limit_length;
	uint32_t limits[3];
	uint32_t size, type;
	uint8_t attributes, unused_too[3];
	uint8_t result, status, command;
	uint32_t index;
	uint8_t bytes[32];
};
_Static_assert(sizeof(struct smc) == 80, "the SMC driver takes 80 bytes");

static kern_return_t
send(io_object_t connect, const struct smc *in, struct smc *out)
{
	size_t n = sizeof(*out);

	memset(out, 0, sizeof(*out));
	return (IOConnectCallStructMethod(connect, SMC_CALL, in, sizeof(*in), out, &n));
}

static kern_return_t
ask(io_object_t connect, const char *name, uint8_t command, uint32_t size, uint32_t type, struct smc *out)
{
	struct smc in = { .key = (uint32_t)name[0] << 24 | (uint32_t)name[1] << 16 | (uint32_t)name[2] << 8 | (uint32_t)name[3], .size = size, .type = type, .command = command };

	return (send(connect, &in, out));
}

/* The same two questions for a key that every SMC has, one that none has, and the two; then whether the SMC's own list of its keys names them. */
static void
compare(io_object_t connect)
{
	static const struct { const char *name, *said; uint32_t size; } keys[] = { { "#KEY", "is on every Mac", 4 }, { "ZQ9Z", "made up", 32 }, { "OSK0", "", 32 }, { "OSK1", "", 32 } };
	struct smc out;
	uint32_t count = 0, answered = 0, wanted = 0;

	for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
		kern_return_t ret = ask(connect, keys[i].name, SMC_KEY_INFO, 0, 0, &out);
		printf("  %s %-15s described: call 0x%x, SMC result 0x%02x, size %u; ", keys[i].name, keys[i].said, ret, out.result, out.size);
		ret = ask(connect, keys[i].name, SMC_READ, keys[i].size, 0, &out);
		printf("read without that: call 0x%x, SMC result 0x%02x\n", ret, out.result);
		if (i == 0 && ret == KERN_SUCCESS && out.result == 0)
			count = (uint32_t)out.bytes[0] << 24 | (uint32_t)out.bytes[1] << 16 | (uint32_t)out.bytes[2] << 8 | out.bytes[3];
	}
	if (count > 100000)
		count = __builtin_bswap32(count);
	for (uint32_t i = 0; i < count && count <= 100000; i++) {
		struct smc in = { .command = SMC_KEY_AT, .index = i };
		if (send(connect, &in, &out) == KERN_SUCCESS && out.result == 0) {
			answered++;
			wanted += out.key >> 8 == ('O' << 16 | 'S' << 8 | 'K');
		}
	}
	printf("  The SMC says it has %u keys and names %u of them; %u begin with OSK\n", count, answered, wanted);
}

static int
filled(const uint8_t *bytes, int n)
{
	int some = 0;

	while (n-- > 0)
		some |= bytes[n];
	return (some != 0);
}

static int
look(io_object_t connect, const char *name, uint8_t value[32])
{
	static const struct { uint32_t size, type; const char *said; } tries[] = { { 32, 0, "32 bytes, no type" }, { 32, 0x6368382a, "32 bytes, type ch8*" }, { 16, 0, "16 bytes, no type" }, { 16, 0x6368382a, "16 bytes, type ch8*" } };
	struct smc out;
	kern_return_t ret = ask(connect, name, SMC_KEY_INFO, 0, 0, &out);
	int good = 0;

	if (ret == KERN_SUCCESS && out.result == 0) {
		uint32_t size = out.size, type = out.type;
		ret = ask(connect, name, SMC_READ, size, type, &out);
		good = ret == KERN_SUCCESS && out.result == 0 && size == 32;
		printf("  %s: described, %u bytes, %s (call 0x%x, SMC result 0x%02x)\n", name, size, good ? "read" : "not read", ret, out.result);
	} else {
		printf("  %s: not described (call 0x%x, SMC result 0x%02x)\n", name, ret, out.result);
		for (size_t i = 0; i < sizeof(tries) / sizeof(tries[0]) && !good; i++) {
			ret = ask(connect, name, SMC_READ, tries[i].size, tries[i].type, &out);
			int first = filled(out.bytes, 16), second = filled(out.bytes + 16, 16);
			good = ret == KERN_SUCCESS && out.result == 0 && first && second;
			printf("  %s: asked for %s: %s (call 0x%x, SMC result 0x%02x, size back %u, first half %s, second half %s)\n", name, tries[i].said, good ? "read" : "not read", ret, out.result, out.size, first ? "filled" : "empty", second ? "filled" : "empty");
		}
	}
	if (good)
		memcpy(value, out.bytes, 32);
	return (good);
}

static int
smc_classes(void)
{
	io_object_t all, o;
	char name[128], last[128] = "";

	printf("no service AppleSMC. Classes with SMC in their name:\n");
	if (IORegistryCreateIterator(MACH_PORT_NULL, "IOService", 1, &all) != KERN_SUCCESS)
		return (1);
	while ((o = IOIteratorNext(all)) != 0) {
		if (IOObjectGetClass(o, name) == KERN_SUCCESS && strstr(name, "SMC") != NULL && strcmp(name, last) != 0)
			printf("  %s\n", strcpy(last, name));
		IOObjectRelease(o);
	}
	IOObjectRelease(all);
	return (1);
}

static int
save(const char *path, const uint8_t values[64])
{
	uint8_t old[65];
	int fd = open(path, O_RDONLY);

	if (fd >= 0) {
		int same = read(fd, old, sizeof(old)) == 64 && memcmp(old, values, 64) == 0;
		close(fd);
		printf("This Mac gives both. %s is there already and holds %s. It wasn't changed.\n", path, same ? "the same" : "something else");
		return (!same);
	}
	fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0600);
	int good = fd >= 0 && write(fd, values, 64) == 64;

	if (fd < 0 || close(fd) != 0 || !good) {
		fprintf(stderr, "This Mac gives both, but %s can't be written: %s\n", path, strerror(errno));
		return (1);
	}
	printf("This Mac gives both. They are in %s, for this user only.\n", path);
	return (0);
}

int
main(int argc, char **argv)
{
	uint8_t values[64];
	io_object_t found, service, connect;
	int services = 0, both = 0;

	if (argc != 2) {
		fprintf(stderr, "usage: smc-keys FILE\n");
		return (2);
	}

	if (IOServiceGetMatchingServices(MACH_PORT_NULL, IOServiceMatching("AppleSMC"), &found) != KERN_SUCCESS)
		return (smc_classes());
	while ((service = IOIteratorNext(found)) != 0) {
		char name[128] = "?";
		IOObjectGetClass(service, name);
		kern_return_t ret = IOServiceOpen(service, mach_task_self(), 0, &connect);
		printf("service %s: %s (0x%x)\n", name, ret == KERN_SUCCESS ? "opened" : "not opened", ret);
		if (ret == KERN_SUCCESS) {
			uint8_t got[64];
			compare(connect);
			if (look(connect, "OSK0", got) & look(connect, "OSK1", got + 32)) {
				memcpy(values, got, 64);
				both = 1;
			}
			IOServiceClose(connect);
		}
		IOObjectRelease(service);
		services++;
	}
	IOObjectRelease(found);
	if (services == 0)
		return (smc_classes());
	if (both)
		return (save(argv[1], values));
	printf("This Mac doesn't give both. Nothing was written. (%s)\n", geteuid() == 0 ? "asked as root" : "asked as a user");
	return (1);
}
