/* A disk and a network card beside the socket. */
#include <xhyve/block_cow.h>
#include "testvm.h"
#include <fcntl.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <unistd.h>

#define DISK_SIZE (8u << 20)

static struct gvq q[2];
static uint64_t head, data, status;

struct head { uint32_t op, priority; uint64_t sector; };

static void up(unsigned slot, unsigned device, uint64_t bar, int queues, uint32_t features) {
    vm_slot = slot;
    vm_device = device;
    vm_enumerate(bar);
    vm_irq_mode(&vm, getenv("TEST_LINE") ? IRQ_LINE : vm.cap_msix ? IRQ_MSIX : IRQ_MSI);
    vio_negotiate(&vm, features);
    for (int i = 0; i < queues; i++) gvq_setup(&q[i], &vm, i);
    vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 15);
}

static void *wait_for(struct gvq *one, uint32_t *len) {
    for (void *t;;) {
        if ((t = gvq_get(one, len))) return t;
        gvq_intr(one, true);
        if (gvq_pending(one)) continue;
        CHECK(vm_irq_wait(&vm));
    }
}

static int request(uint32_t op, uint64_t sector, uint32_t len, int pieces, uint32_t *used) {
    struct gseg s[20] = {{head, 16, false}};
    uint32_t got;
    *(struct head *)(vm_ram + head) = (struct head){op, 0, sector};
    vm_ram[status] = 0xee;
    for (int i = 0; i < pieces; i++) s[1 + i] = (struct gseg){data + i * (len / pieces), len / pieces, op != 1};
    s[1 + pieces] = (struct gseg){status, 1, true};
    CHECK(gvq_add(&q[0], s, pieces + 2, &q));
    gvq_kick(&q[0]);
    CHECK(wait_for(&q[0], &got) == &q);
    if (used) *used = got;
    return vm_ram[status];
}

/* KEPT: the disk keeps its writes in another file, so FD only follows what the guest should see. */
static void disk_test(unsigned slot, bool read_only, bool kept, int fd) {
    static uint8_t copy[1 << 20];
    uint32_t used;
    up(slot, 0x1042, MEM + slot * 0x10000, 1, 0);
    CHECK(mmio_read(vm.config, 8) == DISK_SIZE / 512);
    vio_write(VIRTIO_PCI_COMMON_DFSELECT, 4, 0);
    CHECK((vio_read(VIRTIO_PCI_COMMON_DF, 4) >> 5 & 1) == read_only);
    for (int i = 0; i < 400; i++) {
        uint32_t len = 512u << i % 12;
        uint64_t sector = (uint64_t)i * 7919 % ((DISK_SIZE - len) / 512);
        int pieces = len >= 16 * 512 ? 1 + i % 16 : 1;
        len -= len % (512u * pieces);
        if (i % 3 == 0 && !read_only) {
            pattern(i, 0, vm_ram + data, len);
            CHECK(request(1, sector, len, pieces, NULL) == 0);
            if (kept) CHECK(pwrite(fd, vm_ram + data, len, (off_t)sector * 512) == len);
            CHECK(pread(fd, copy, len, (off_t)sector * 512) == len && pattern_ok(i, 0, copy, len));
        } else {
            memset(vm_ram + data, 0, len);
            CHECK(request(0, sector, len, pieces, &used) == 0 && used == len + 1);
            CHECK(pread(fd, copy, len, (off_t)sector * 512) == len && !memcmp(copy, vm_ram + data, len));
        }
    }
    CHECK(request(4, 0, 0, 0, NULL) == 0);
    CHECK(request(0, DISK_SIZE / 512 - 1, 1024, 1, NULL) == 1);
    CHECK(request(0, ~0ull, 512, 1, NULL) == 1);
    if (read_only) CHECK(request(1, 0, 512, 1, NULL) == 1);
    CHECK(request(77, 0, 512, 1, NULL) == 2);
    CHECK(request(8, 0, 20, 1, NULL) == 0 && !memcmp(vm_ram + data, "BHYVE-", 6));
    /* Many at once, answered in any order. */
    for (int round = 0; round < 20; round++) {
        uint64_t at = vm_alloc(64 * 32), room = data;
        for (int i = 0; i < 32; i++) {
            *(struct head *)(vm_ram + at + i * 32) = (struct head){0, 0, (uint64_t)(i * 200 + round)};
            CHECK(gvq_add(&q[0], (struct gseg[]){{at + i * 32, 16, false}, {room + i * 4096u, 4096, true}, {at + i * 32 + 16, 1, true}}, 3, (void *)(uintptr_t)(i + 1)));
        }
        gvq_kick(&q[0]);
        for (int i = 0; i < 32; i++) {
            uint32_t n = (uint32_t)(uintptr_t)wait_for(&q[0], &used) - 1;
            CHECK(vm_ram[at + n * 32 + 16] == 0 && pread(fd, copy, 4096, (off_t)(n * 200 + round) * 512) == 4096);
            CHECK(!memcmp(copy, vm_ram + room + n * 4096u, 4096));
        }
    }
    /* A request without room for the status: the queue stays off until the next reset. */
    CHECK(gvq_add(&q[0], &(struct gseg){head, 16, false}, 1, &q));
    gvq_kick(&q[0]);
    CHECK(vio_read(VIRTIO_PCI_COMMON_Q_ENABLE, 2) == 0);
    vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
}

static void net_test(unsigned slot, int peer) {
    uint8_t frame[1600];
    uint32_t len;
    uint64_t in = vm_alloc(256 * 2048), out = vm_alloc(4096);
    CHECK(send(peer, frame, 60, 0) == 60);
    up(slot, 0x1041, MEM + slot * 0x10000, 2, 1u << 5 | 1u << 16);
    CHECK((mmio_read(vm.config, 4) & 0xffffffff) == 0x55000252 && mmio_read(vm.config + 6, 2) == 1);
    for (int i = 0; i < 8; i++)
        CHECK(gvq_add(&q[0], (struct gseg[]){{in + i * 2048u, 12, true}, {in + i * 2048u + 12, 1514, true}}, 2, vm_ram + in + i * 2048u));
    gvq_kick(&q[0]);
    for (int i = 0; i < 2000; i++) {
        uint32_t size = 60 + (uint32_t)i * 37 % 1455;
        pattern(i, 0, frame, size);
        CHECK(send(peer, frame, size, 0) == size);
        uint8_t *got = wait_for(&q[0], &len);
        if (i == 0 && !pattern_ok(i, 0, got + 12, size)) { /* the frame from before the driver was up */
            CHECK(gvq_add(&q[0], &(struct gseg){(uint64_t)(got - vm_ram), 1526, true}, 1, got));
            gvq_kick(&q[0]);
            got = wait_for(&q[0], &len);
        }
        CHECK(len == size + 12 && got[10] == 1 && pattern_ok(i, 0, got + 12, size));
        CHECK(gvq_add(&q[0], &(struct gseg){(uint64_t)(got - vm_ram), 1526, true}, 1, got));
        gvq_kick(&q[0]);
        pattern(i + 1, 0, vm_ram + out + 12, size);
        CHECK(gvq_add(&q[1], (struct gseg[]){{out, 12, false}, {out + 12, size, false}}, 2, &q));
        gvq_kick(&q[1]);
        CHECK(recv(peer, frame, sizeof frame, 0) == size && pattern_ok(i + 1, 0, frame, size));
        CHECK(wait_for(&q[1], &len) == &q);
    }
    /* More frames than the guest has room for wait in the socket. */
    for (int i = 0; i < 40; i++) CHECK(send(peer, frame, 100, MSG_DONTWAIT) == 100 || i > 8);
    for (int i = 0; i < 8; i++) CHECK(wait_for(&q[0], &len) && len == 112);
    vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
}

static ssize_t read_file(void *arg, const struct iovec *iov, int n, off_t at) { return preadv((int)(intptr_t)arg, iov, n, at); }

int main(void) {
    char dir[] = "/tmp/pci-test-XXXXXX", path[64];
    int pair[2];
    CHECK(mkdtemp(dir));
    snprintf(path, sizeof path, "%s/disk", dir);
    int fd = open(path, O_RDWR | O_CREAT, 0600);
    static uint8_t all[DISK_SIZE];
    pattern(99, 0, all, sizeof all);
    CHECK(pwrite(fd, all, sizeof all, 0) == sizeof all);
    char other[64];
    snprintf(other, sizeof other, "%s/other", dir);
    int ofd = open(other, O_RDWR | O_CREAT, 0600);
    CHECK(pwrite(ofd, all, sizeof all, 0) == sizeof all);
    CHECK(socketpair(AF_UNIX, SOCK_DGRAM, 0, pair) == 0);
    CHECK(vm_start(3, dir) == 0);
    CHECK(pci_add_disk(path, false) == 0 && pci_add_disk(other, true) == 0 && pci_add_disk("/nowhere", true) == -1);
    CHECK(pci_add_net(pair[0], (const uint8_t[]){0x52, 2, 0, 0x55, 0, 7}) == 0);
    head = vm_alloc(64), status = head + 32, data = vm_alloc(2 << 20);
    char kept[80], copy[80], line[200];
    static uint8_t seen[DISK_SIZE], base[DISK_SIZE];
    snprintf(kept, sizeof kept, "%s/writes", dir), snprintf(copy, sizeof copy, "%s/writes-copy", dir);
    snprintf(line, sizeof line, "cp %s %s/still", path, dir);
    CHECK(system(line) == 0);
    snprintf(line, sizeof line, "%s/still", dir);
    int still = open(line, O_RDONLY), follow = memfd_create("follow", 0);
    CHECK(still >= 0 && pwrite(follow, all, sizeof all, 0) == sizeof all && pci_add_kept_disk(line, kept) == 0);
    CHECK(mmio_read(ECAM + (6ull << 15), 4) == 0xffffffff);
    disk_test(2, false, false, fd);
    disk_test(3, true, false, ofd);
    net_test(4, pair[1]);
    disk_test(2, false, false, fd);
    disk_test(5, false, true, follow);
    CHECK(pread(still, base, sizeof base, 0) == sizeof base && !memcmp(base, all, sizeof base));
    /* What the next start would find. The file itself is locked for as long as this process runs. */
    snprintf(line, sizeof line, "cp %s %s", kept, copy);
    CHECK(system(line) == 0);
    struct block_cow *next = block_cow_open(copy, still, DISK_SIZE, read_file, (void *)(intptr_t)still);
    CHECK(next && block_cow_preadv(next, &(struct iovec){seen, sizeof seen}, 1, 0) == sizeof seen);
    CHECK(pread(follow, base, sizeof base, 0) == sizeof base && !memcmp(base, seen, sizeof base) && memcmp(base, all, sizeof base));
    block_cow_close(next);
    puts("disk and network tests passed");
    return 0;
}
