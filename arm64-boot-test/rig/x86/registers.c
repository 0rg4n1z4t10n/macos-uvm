/* What a VM of Hypervisor.framework answers to three registers that macOS uses for Intel programs. GIC=1: with the framework's own interrupt controller. Needs the hypervisor entitlement. */
#include <stdlib.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <sys/wait.h>
#define F(r, n, ...) r (*n)(__VA_ARGS__) = dlsym(h, #n)
int main(void) {
    void *h = dlopen("/System/Library/Frameworks/Hypervisor.framework/Hypervisor", RTLD_NOW);
    F(void *, hv_vm_config_create, void); F(int, hv_vm_config_set_isa, void *, uint32_t); F(int, hv_vm_config_get_isa, void *, uint32_t *); F(int, hv_vm_create, void *); F(int, hv_vm_map, void *, uint64_t, size_t, uint64_t); F(int, hv_vcpu_create, uint64_t *, void **, void *);
    F(int, hv_vcpu_set_reg, uint64_t, uint32_t, uint64_t); F(int, hv_vcpu_get_reg, uint64_t, uint32_t, uint64_t *); F(int, hv_vcpu_set_sys_reg, uint64_t, uint16_t, uint64_t); F(int, hv_vcpu_run, uint64_t); F(int, hv_vm_destroy, void);
    printf("set_isa %s, get_isa %s\n", hv_vm_config_set_isa ? "there" : "not there", hv_vm_config_get_isa ? "there" : "not there");
    for (int isa = -1; isa < 0; isa++) {
        fflush(stdout);
        pid_t p = fork();
        if (p) { int s; waitpid(p, &s, 0); if (WIFSIGNALED(s)) printf("isa %d: ended by signal %d\n", isa, WTERMSIG(s)); continue; }
        void *c = hv_vm_config_create(); int set = isa < 0 ? 0 : hv_vm_config_set_isa ? hv_vm_config_set_isa(c, (uint32_t)isa) : -1, made = hv_vm_create(c); { F(void *, hv_gic_config_create, void); F(int, hv_gic_config_set_distributor_base, void *, uint64_t); F(int, hv_gic_config_set_redistributor_base, void *, uint64_t); F(int, hv_gic_create, void *); if (getenv("GIC")) { void *g = hv_gic_config_create(); hv_gic_config_set_distributor_base(g, 0x8000000); hv_gic_config_set_redistributor_base(g, 0x10000000); printf("gic %#x\n", hv_gic_create(g)); } }
        printf("isa %d: set %#x, VM %#x\n", isa, set, made); fflush(stdout);
        if (made) _exit(0);
        static const uint32_t what[] = {0xd53ef861, 0xd53ef2a1, 0xd5381021, 0xd51ef861, 0xd51ef2a1}; static const char *const name[] = {"S3_6_C15_C8_3", "S3_6_C15_C2_5", "ACTLR_EL1 after setting 0x72", "write S3_6_C15_C8_3", "write S3_6_C15_C2_5"};
        uint8_t *m = mmap(NULL, 0x4000, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); uint64_t v; uint32_t *left;
        const uint32_t hvc = 0xd4000002, bad = 0xd4000022;
        for (int i = 0; i < 16; i++) memcpy(m + 0x800 + 0x80 * i, &bad, 4);
        for (int i = 0; i < 5; i++) { uint32_t code[] = {i == 2 ? 0xd5181020 : 0xd503201f, 0xd5033fdf, what[i], hvc}; memcpy(m + 64 * i, code, 16); }
        printf("  map %#x, cpu %#x\n", hv_vm_map(m, 0x4000, 0x4000, 5), hv_vcpu_create(&v, (void **)&left, NULL));
        for (int i = 0; i < 5; i++) {
            uint64_t got = 0, pc = 0; hv_vcpu_set_reg(v, 0, 0x72); hv_vcpu_set_reg(v, 1, 0); hv_vcpu_set_reg(v, 31, 0x4000 + 64 * i); hv_vcpu_set_reg(v, 34, 0x3c5); hv_vcpu_set_sys_reg(v, 0xc600, 0x4800); hv_vcpu_set_sys_reg(v, 0xc080, getenv("SCTLR") ? strtoull(getenv("SCTLR"), 0, 0) : 0x30d00800); hv_vcpu_set_sys_reg(v, 0xc005, 0x80000000); if (getenv("TSOFIRST")) printf("tso %#x\n", hv_vcpu_set_sys_reg(v, 0xc081, 2));
            int ran = hv_vcpu_run(v); hv_vcpu_get_reg(v, 1, &got); hv_vcpu_get_reg(v, 31, &pc);
            printf("  %s: ran %#x, reason %u, syndrome %#llx, %s, value %#llx, pc %#llx\n", name[i], ran, left[0], *(uint64_t *)(left + 2), pc >= 0x4800 ? "UNDEFINED" : "no exception", got, pc);
        }
        fflush(stdout); _exit(0);
    }
}
