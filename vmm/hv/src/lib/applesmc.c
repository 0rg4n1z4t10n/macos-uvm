/*
 * uvm: Apple SMC at I/O ports 0x300 (data), 0x304 (command/status) and 0x31e
 * (error), enough for macOS's AppleSMC driver: key reads of REV, OSK0/OSK1,
 * NATJ, MSSP and MSSD. OSK0/OSK1 are read from this Mac's own SMC when the
 * guest first asks for them; they are never stored or logged. For a Mac that
 * doesn't give them, UVM_VMM_SMC_KEYS names a file of 64 bytes: OSK0, OSK1.
 * Lets macOS boot without OpenCore injecting VirtualSMC.
 */
#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <unistd.h>
#include <IOKit/IOKitLib.h>
#include <xhyve/support/misc.h>
#include <xhyve/inout.h>
#include <xhyve/applesmc.h>

#define SMC_DATA	0x300
#define SMC_CMD		0x304
#define SMC_ERR		0x31e

#define ST_DONE		0x00
#define ST_DATA_READY	0x01
#define ST_ACK		0x04
#define ST_NEW_CMD	0x08

#define ERR_OK		0x00
#define ERR_STILL_BAD	0x81
#define ERR_BAD_CMD	0x82
#define ERR_NOEXIST	0x84

#define CMD_READ	0x10

static struct {
	pthread_mutex_t mtx;
	uint8_t status, err, cmd;
	uint8_t key[4], keypos;
	uint8_t data[32], len, pos;
	int osk_state;	/* 0 unread, 1 ok, -1 unavailable */
	uint8_t osk[64];
} smc = { .mtx = PTHREAD_MUTEX_INITIALIZER };

typedef struct { char major, minor, build, reserved; uint16_t release; } SMCVersion;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, mem; } SMCPLimit;
typedef struct { uint32_t dataSize, dataType; char attributes; } SMCKeyInfo;
typedef struct {
	uint32_t key;
	SMCVersion vers;
	SMCPLimit plimit;
	SMCKeyInfo info;
	char result, status, data8;
	uint32_t data32;
	char bytes[32];
} SMCKeyData;

static int
host_smc_read(io_connect_t c, const char *k, uint8_t out[32])
{
	SMCKeyData in, res;
	size_t sz = sizeof res;

	memset(&in, 0, sizeof in);
	memset(&res, 0, sizeof res);
	in.key = (uint32_t)k[0] << 24 | (uint32_t)k[1] << 16 | (uint32_t)k[2] << 8 | (uint32_t)k[3];
	in.data8 = 9;	/* key info */
	if (IOConnectCallStructMethod(c, 2, &in, sizeof in, &res, &sz) != KERN_SUCCESS || res.result)
		return (-1);
	in.info.dataSize = res.info.dataSize;
	in.data8 = 5;	/* read */
	memset(&res, 0, sizeof res);
	sz = sizeof res;
	if (IOConnectCallStructMethod(c, 2, &in, sizeof in, &res, &sz) != KERN_SUCCESS || res.result)
		return (-1);
	memcpy(out, res.bytes, 32);
	return (0);
}

static bool
osk_from_file(const char *path, uint8_t osk[64])
{
	uint8_t all[65];
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	bool good = fd >= 0 && read(fd, all, sizeof all) == 64;

	if (fd >= 0)
		close(fd);
	if (good)
		memcpy(osk, all, 64);
	return (good);
}

/* Apple silicon Macs have several services of this class, and one of them answers for keys. */
static bool
osk_from_host(uint8_t osk[64])
{
	io_iterator_t all;
	io_service_t s;
	io_connect_t c;
	bool good = false;

	if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSMC"), &all) != KERN_SUCCESS)
		return (false);
	while (!good && (s = IOIteratorNext(all)) != 0) {
		if (IOServiceOpen(s, mach_task_self(), 0, &c) == KERN_SUCCESS) {
			good = host_smc_read(c, "OSK0", osk) == 0 && host_smc_read(c, "OSK1", osk + 32) == 0;
			IOServiceClose(c);
		}
		IOObjectRelease(s);
	}
	IOObjectRelease(all);
	return (good);
}

static void
load_osk(void)
{
	const char *file = getenv("UVM_VMM_SMC_KEYS");

	if (smc.osk_state)
		return;
	if (osk_from_host(smc.osk) || (file != NULL && osk_from_file(file, smc.osk))) {
		smc.osk_state = 1;
		return;
	}
	smc.osk_state = -1;
	fprintf(stderr, "applesmc: this Mac doesn't give the keys OSK0 and OSK1 that macOS up to 10.15 asks its Mac for%s. "
	    "For a start with windows, put them into a file of 64 bytes, OSK0 first, and name it in UVM_VMM_SMC_KEYS\n",
	    file != NULL ? ", and the file that UVM_VMM_SMC_KEYS names doesn't hold them" : "");
}

static int
find_key(void)
{
	static const struct { char k[5]; uint8_t len; uint8_t v[6]; } fixed[] = {
		{ "REV ", 6, { 0x01, 0x13, 0x0f, 0x00, 0x00, 0x03 } },
		{ "NATJ", 1, { 0x00 } },
		{ "MSSP", 1, { 0x00 } },
		{ "MSSD", 1, { 0x03 } },
	};
	size_t i;

	for (i = 0; i < sizeof fixed / sizeof fixed[0]; i++) {
		if (memcmp(smc.key, fixed[i].k, 4) == 0) {
			memcpy(smc.data, fixed[i].v, fixed[i].len);
			smc.len = fixed[i].len;
			return (0);
		}
	}
	if (memcmp(smc.key, "OSK", 3) == 0 && (smc.key[3] == '0' || smc.key[3] == '1')) {
		load_osk();
		if (smc.osk_state != 1)
			return (-1);
		memcpy(smc.data, smc.osk + (smc.key[3] == '1' ? 32 : 0), 32);
		smc.len = 32;
		return (0);
	}
	return (-1);
}

static int
smc_cmd_port(UNUSED int vcpu, int in, UNUSED int port, int bytes, uint32_t *eax, UNUSED void *arg)
{
	if (bytes != 1)
		return (-1);
	pthread_mutex_lock(&smc.mtx);
	if (in) {
		*eax = smc.status;
	} else if ((*eax & 0xff) == CMD_READ) {
		uint8_t st = smc.status & 0x0f;
		if (st == ST_DONE || st == ST_NEW_CMD) {
			smc.cmd = CMD_READ;
			smc.status = ST_NEW_CMD | ST_ACK;
		} else {
			smc.status = ST_NEW_CMD;
			smc.err = ERR_STILL_BAD;
		}
		smc.keypos = 0;
		smc.pos = 0;
	} else {
		smc.cmd = 0;
		smc.status = ST_NEW_CMD;
		smc.err = ERR_BAD_CMD;
		smc.keypos = 0;
		smc.pos = 0;
	}
	pthread_mutex_unlock(&smc.mtx);
	return (0);
}

static int
smc_data_port(UNUSED int vcpu, int in, UNUSED int port, int bytes, uint32_t *eax, UNUSED void *arg)
{
	if (bytes != 1)
		return (-1);
	pthread_mutex_lock(&smc.mtx);
	if (in) {
		*eax = 0;
		if (smc.cmd == CMD_READ && (smc.status & ST_DATA_READY) && smc.pos < smc.len) {
			*eax = smc.data[smc.pos++];
			if (smc.pos == smc.len) {
				smc.status = ST_DONE;
				smc.err = ERR_OK;
			} else {
				smc.status = ST_ACK | ST_DATA_READY;
			}
		}
	} else if (smc.cmd == CMD_READ && (smc.status & 0x0f) != ST_DONE) {
		if (smc.keypos < 4) {
			smc.key[smc.keypos] = (uint8_t)*eax;
			smc.status = ST_ACK;
		} else if (smc.keypos == 4) {
			/* the byte after the key is the length the guest expects */
			if (find_key() == 0) {
				smc.pos = 0;
				smc.status = ST_ACK | ST_DATA_READY;
				smc.err = ERR_OK;
			} else {
				smc.status = ST_DONE;
				smc.err = ERR_NOEXIST;
			}
		}
		smc.keypos++;
	} else if (!in) {
		smc.status = ST_DONE;
		smc.err = ERR_STILL_BAD;
	}
	pthread_mutex_unlock(&smc.mtx);
	return (0);
}

static int
smc_err_port(UNUSED int vcpu, int in, UNUSED int port, int bytes, uint32_t *eax, UNUSED void *arg)
{
	if (bytes != 1)
		return (-1);
	if (in) {
		pthread_mutex_lock(&smc.mtx);
		*eax = smc.err;
		pthread_mutex_unlock(&smc.mtx);
	}
	return (0);
}

INOUT_PORT(applesmc_data, SMC_DATA, IOPORT_F_INOUT, smc_data_port);
INOUT_PORT(applesmc_cmd, SMC_CMD, IOPORT_F_INOUT, smc_cmd_port);
INOUT_PORT(applesmc_err, SMC_ERR, IOPORT_F_INOUT, smc_err_port);

static void *
load_osk_thread(UNUSED void *arg)
{
	pthread_mutex_lock(&smc.mtx);
	load_osk();
	pthread_mutex_unlock(&smc.mtx);
	return (NULL);
}

/* Asking this Mac for its keys takes 20 to 30 ms, so it happens before the guest wants them. */
void
applesmc_load(void)
{
	pthread_t thread;

	if (pthread_create(&thread, NULL, load_osk_thread, NULL) == 0)
		pthread_detach(thread);
}
