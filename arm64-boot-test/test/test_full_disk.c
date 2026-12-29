/* What full/disk.c changes on made-up disks. Runs anywhere. */
#include "../full/disk.h"
#include <fcntl.h>
#include <openssl/sha.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int bad;
static void is(bool ok, const char *what) { printf("%s: %s\n", ok ? "right" : "WRONG", what); bad += !ok; }
#define DISK "/tmp/uvm-test-disk"
static void put(const void *b, size_t n, off_t at) { int f = open(DISK, O_WRONLY | O_CREAT, 0600); if (pwrite(f, b, n, at) != (ssize_t)n) bad++; close(f); }
static void get(void *b, size_t n, off_t at) { int f = open(DISK, O_RDONLY); if (pread(f, b, n, at) != (ssize_t)n) bad++; close(f); }

/* Fletcher's sum as Apple's reference has it: with the right sum in front all words together give 0. */
static bool sum_fits(const uint8_t *b) {
    uint64_t a = 0, c = 0;
    for (int i = 2; i < 1026; i++) { uint32_t w; memcpy(&w, b + 4 * (i % 1024), 4); a = (a + w) % 0xffffffff, c = (c + a) % 0xffffffff; }
    return !a && !c;
}

int main(void) {
    const char *why = "";
    static uint8_t b[4096], sector[512], table[16384];
    unlink(DISK);
    /* A partition table with a volume of 1 MB at sector 40, after one that isn't APFS. */
    memcpy(sector, "EFI PART", 8), put(sector, 512, 512);
    for (int i = 0; i < 2; i++) { uint64_t r[2] = {i ? 40 : 34, i ? 40 + 2047 : 39}; table[128 * i] = 1, memcpy(table + 128 * i + 32, r, 16); }
    put(table, sizeof table, 1024);
    memset(b, 7, sizeof b), memcpy(b + 32, "NXSB", 4), put(b, sizeof b, 40 * 512);
    b[0] = 9, put(b, 1, 40 * 512 + (1 << 20) - 1);
    struct stat s;
    is(!disk_bare(DISK, &why) && !stat(DISK, &s) && s.st_size == 1 << 20, "a partition table goes, and what lies behind the partition");
    get(b, 4096, 0), is(!memcmp(b + 32, "NXSB", 4) && b[0] == 7, "the container is at the front");
    is(!disk_bare(DISK, &why), "a disk without a table stays as it is");
    uint8_t group[16] = {0x7c, 0x1e, 1};
    is(disk_group(DISK, group, &why) == -1, "no volume, no change");
    /* Two states of a volume. The sums come from the function itself, so the test's own check has to agree. */
    for (int i = 0; i < 2; i++) {
        memset(b, 0, sizeof b), memcpy(b + 32, "APSB", 4), b[16] = (uint8_t)(5 + i), strcpy((char *)b + 0x2c0, "xarts");
        uint64_t a = 0, c = 0;
        for (int k = 2; k < 1024; k++) { uint32_t w; memcpy(&w, b + 4 * k, 4); a = (a + w) % 0xffffffff, c = (c + a) % 0xffffffff; }
        uint32_t lo = (uint32_t)(0xffffffff - (a + c) % 0xffffffff), hi = (uint32_t)(0xffffffff - (a + lo) % 0xffffffff);
        memcpy(b, &lo, 4), memcpy(b + 4, &hi, 4), is(sum_fits(b), "the made-up volume's own sum"), put(b, sizeof b, 8192 * (i + 1));
    }
    is(!disk_group(DISK, group, &why), "a group is written");
    get(b, 4096, 16384), is(!memcmp(b + 0x3f0, group, 16) && sum_fits(b), "into the newest state, with its sum");
    get(b, 4096, 8192), is(!b[0x3f0], "and not into the older one");
    is(!disk_role(DISK, "xarts", 0x100, &why), "a role by name");
    get(b, 4096, 16384), is(!b[0x3c4] && b[0x3c5] == 1 && sum_fits(b), "in its place");
    is(disk_role(DISK, "Data", 1, &why) == -1, "no volume of another name");
    uint8_t cert[4 + 0x105] = {0x30, 0x82, 1, 5, 0x30, 0x82}, sum[32];
    for (int i = 6; i < (int)sizeof cert; i++) cert[i] = (uint8_t)(i * 31);
    SHA256(cert, sizeof cert, sum), put(cert, sizeof cert, 777);
    char *text = find_certificate(DISK, sum);
    is(text && strstr(text, "-----BEGIN CERTIFICATE-----\nMIIBBTCC"), "a certificate by its sum");
    if (text) { FILE *f = fopen("/tmp/uvm-test-cert.pem", "w"); fputs(text, f), fclose(f); FILE *c = popen("grep -v -- ----- /tmp/uvm-test-cert.pem | base64 -d", "r"); is(fread(b, 1, sizeof b, c) == sizeof cert && !memcmp(b, cert, sizeof cert), "its text says the same"); pclose(c); }
    free(text), sum[0] ^= 1, is(!find_certificate(DISK, sum), "and none for another sum");
    unlink(DISK);
    printf("disks of a full system: %d wrong\n", bad);
    return bad != 0;
}
