// smc-osk: read the OSK0/OSK1 keys from this Mac's SMC and write the 64
// bytes to a file (mode 600), so a guest can be given them without the repo
// or the CI logs ever holding them. Prints only the length and a checksum.
// Build: clang -O2 -o smc-osk smc-osk.c -framework IOKit
#include <IOKit/IOKitLib.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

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

static int smc_read(io_connect_t c, const char *k, char out[32]) {
    SMCKeyData in = {0}, res = {0};
    size_t sz = sizeof res;
    in.key = (uint32_t)k[0] << 24 | (uint32_t)k[1] << 16 | (uint32_t)k[2] << 8 | (uint32_t)k[3];
    in.data8 = 9; // get key info
    if (IOConnectCallStructMethod(c, 2, &in, sizeof in, &res, &sz) != KERN_SUCCESS || res.result) return -1;
    in.info.dataSize = res.info.dataSize;
    in.data8 = 5; // read key
    memset(&res, 0, sizeof res);
    sz = sizeof res;
    if (IOConnectCallStructMethod(c, 2, &in, sizeof in, &res, &sz) != KERN_SUCCESS || res.result) return -1;
    memcpy(out, res.bytes, 32);
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2) { fprintf(stderr, "usage: smc-osk OUTFILE\n"); return 2; }
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!s) { fprintf(stderr, "no AppleSMC service\n"); return 1; }
    io_connect_t c;
    if (IOServiceOpen(s, mach_task_self(), 0, &c) != KERN_SUCCESS) { fprintf(stderr, "open failed\n"); return 1; }
    char key[64];
    if (smc_read(c, "OSK0", key) || smc_read(c, "OSK1", key + 32)) { fprintf(stderr, "read failed\n"); return 1; }
    int fd = open(argv[1], O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0 || write(fd, key, 64) != 64) { perror("write"); return 1; }
    close(fd);
    uint32_t sum = 0;
    for (int i = 0; i < 64; i++) sum = sum * 31 + (uint8_t)key[i];
    printf("smc-osk: 64 bytes, checksum %08x\n", sum);
    return 0;
}
