/* kc_time_inline on this program's own code, which then runs: the made-up platform driver answers, and only in calendar(). */
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <xhyve/firmware/kcclock.h>
#include "check.h"

static int asked;

static void
get_time(void *platform, uint64_t *secs, uint32_t *nsecs)
{
	(void)platform;
	asked++;
	*secs = 7;
	*nsecs = 5000;
}

static void (*methods[400])(void *, uint64_t *, uint32_t *) = { [302] = get_time };
static void *object = methods;
void *platform = &object;

/* As clang writes PEGetUTCTimeOfDay(), and what calls and inlines look like; other registers in the second. */
__asm__(
"	.text\n	.balign 4096\ncode:\n"
"get:	pushq %rbp\n	movq %rsp, %rbp\n	pushq %rbx\n	subq $24, %rsp\n	movq %rsi, %rbx\n	movq %rdi, %rsi\n"
"	movl $0, -12(%rbp)\n	movq $0, (%rdi)\n	movq platform(%rip), %rdi\n	testq %rdi, %rdi\n	je 1f\n"
"	movq (%rdi), %rax\n	leaq -12(%rbp), %rdx\n	callq *0x970(%rax)\n"
"1:	movl -12(%rbp), %eax\n	movl %eax, (%rbx)\n	addq $24, %rsp\n	popq %rbx\n	popq %rbp\n	ret\n	.balign 16\n"
"calendar: pushq %rbp\n	movq %rsp, %rbp\n	pushq %rbx\n	pushq %r14\n	subq $32, %rsp\n	movq %rdi, %rbx\n"
"	movq $0, -40(%rbp)\n	movl $0, -28(%rbp)\n	movq platform(%rip), %rdi\n	leaq -40(%rbp), %rsi\n	testq %rdi, %rdi\n	je 1f\n"
"	movq (%rdi), %rcx\n	leaq -28(%rbp), %rdx\n	callq *0x970(%rcx)\n"
"1:	movq -40(%rbp), %rax\n	movl -28(%rbp), %ecx\n	movl %ecx, (%rbx)\n	addq $32, %rsp\n	popq %r14\n	popq %rbx\n	popq %rbp\n	ret\n	.balign 16\n"
"twice:	movq platform(%rip), %rdi\n	movq platform(%rip), %rax\n	callq *0x970(%rax)\n	ret\n	.balign 16\n"
"never:	callq *0x970(%rax)\n	ret\n	.balign 16\n"
"room:	.fill 64, 1, 0xcc\n	.balign 4096\nend:\n");
extern uint8_t code[], get[], calendar[], twice[], never[], room[], end[];

static struct kc_code
part(uint8_t *from, uint8_t *to)
{
	return (struct kc_code){ from, (size_t)(to - from), (uint64_t)from };
}

int
main(void)
{
	uint64_t (*volatile calendar_now)(uint32_t *) = (uint64_t (*)(uint32_t *))(uintptr_t)calendar;
	void (*volatile get_now)(uint64_t *, uint32_t *) = (void (*)(uint64_t *, uint32_t *))(uintptr_t)get;
	uint8_t before[8192];
	size_t size = (size_t)(end - code);
	uint64_t secs = 0;
	uint32_t nsecs = 0;

	CHECK(size <= sizeof(before) && mprotect(code, size, PROT_READ | PROT_WRITE | PROT_EXEC) == 0);
	memcpy(before, code, size);
	CHECK(calendar_now(&nsecs) == 7 && nsecs == 5000 && asked == 1);
	CHECK(kc_time_inline(part(get, calendar), part(twice, never), room, (uint64_t)room, 1) != NULL);
	CHECK(kc_time_inline(part(get, calendar), part(never, room), room, (uint64_t)room, 1) != NULL);
	CHECK(kc_time_inline(part(never, room), part(calendar, twice), room, (uint64_t)room, 1) != NULL);
	CHECK(kc_time_inline(part(get, calendar), part(calendar, twice), room, (uint64_t)room + (1ull << 40), 1) != NULL);
	CHECK(memcmp(before, code, size) == 0);

	CHECK(kc_time_inline(part(get, calendar), part(calendar, twice), room, (uint64_t)room, 0x676bd2f0) == NULL);
	nsecs = 9;
	CHECK(calendar_now(&nsecs) == 0x676bd2f0 && nsecs == 0 && asked == 1);
	get_now(&secs, &nsecs);
	CHECK(secs == 7 && nsecs == 5000 && asked == 2);
	CHECK(memcmp(before + (get - code), get, (size_t)(calendar - get)) == 0 && memcmp(before + (twice - code), twice, (size_t)(room - twice)) == 0);
	CHECK(room[KC_TIME_ROOM] == 0xcc);
	return 0;
}
