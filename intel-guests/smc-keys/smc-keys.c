/*
 * smc-keys FILE: asks this Mac's own system controller (SMC) for OSK0 and OSK1, the two values that macOS up to 10.15 wants to hear from the Mac it runs on.
 * If it gives both, they go to FILE, which only this user can read, for a VM on this Mac. Shown are found or not, the length and the result codes, never the values.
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

enum { SMC_CALL = 2, SMC_READ = 5, SMC_KEY_INFO = 9, SMC_NO_SUCH_KEY = 0x84 };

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

static int
look(io_object_t connect, const char *name, uint8_t value[32])
{
	struct smc in = { .key = (uint32_t)name[0] << 24 | (uint32_t)name[1] << 16 | (uint32_t)name[2] << 8 | (uint32_t)name[3], .command = SMC_KEY_INFO }, out = { 0 };
	size_t n = sizeof(out);
	kern_return_t ret = IOConnectCallStructMethod(connect, SMC_CALL, &in, sizeof(in), &out, &n);
	uint32_t size = out.size;
	uint8_t result = out.result;

	printf("  %s: ", name);
	if (ret != KERN_SUCCESS || result != 0) {
		printf("%s (call 0x%x, SMC result 0x%02x)\n", result == SMC_NO_SUCH_KEY ? "not there" : "no answer", ret, result);
		return (0);
	}
	in.size = size;
	in.command = SMC_READ;
	n = sizeof(out);
	ret = IOConnectCallStructMethod(connect, SMC_CALL, &in, sizeof(in), &out, &n);
	result = out.result;
	int good = ret == KERN_SUCCESS && result == 0 && size == 32;
	if (good)
		memcpy(value, out.bytes, 32);
	printf("there, %u bytes, %s (call 0x%x, SMC result 0x%02x)\n", size, good ? "can be read" : "can't be read", ret, result);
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
	unlink(path);
	int fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0600);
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
	printf("This Mac doesn't give both. Nothing was written.\n");
	return (1);
}
