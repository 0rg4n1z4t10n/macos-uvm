/* Stores that cross from one page into another that holds, or held a moment ago, a page table or code: each byte has to arrive, and nothing beside it. */
typedef unsigned long u64;
typedef unsigned char u8;
extern u64 level2[512];
enum { TABLE = 0x4000000, DATA = 0x4100000, VIEW_SLOT = 480 };
#define VIEW ((volatile u64 *)((u64)VIEW_SLOT << 21))

static void
put(char c)
{
	u8 ready;

	do
		__asm__ volatile("inb %w1, %0" : "=a"(ready) : "d"(0x3fd));
	while (!(ready & 0x20));
	__asm__ volatile("outb %0, %w1" ::"a"(c), "d"(0x3f8));
}

static void
say(const char *s)
{
	while (*s)
		put(*s++);
}

static void
number(u64 n)
{
	if (n >= 10)
		number(n / 10);
	put((char)('0' + n % 10));
}

static u64 state = 0x9e3779b97f4a7c15ul;

static u64
any(void)
{
	state ^= state << 13, state ^= state >> 7, state ^= state << 17;
	return (state);
}

/* What may stand in a table, or in a file: few bits, many zeros. */
static u64
word(void)
{
	u64 kind = any() % 4;

	return (kind == 0 ? 0 : kind == 1 ? any() : kind == 2 ? any() & 0x3ffffffful : DATA | (any() & 7) << 12 | (any() & 0xe63));
}

static u64
code(volatile u8 *at, unsigned value)
{
	at[0] = 0xb8;
	*(volatile unsigned *)(at + 1) = value;
	at[5] = 0xc3;
	return (((unsigned (*)(void))(u64)at)() != value);
}

int
main(void)
{
	static u8 want[128];
	volatile u8 *at = (volatile u8 *)TABLE;
	u64 wrong[4] = {0}, all = 0, stale = 0;

	say("UVM-INIT across pages\n");
	for (int round = 0; round < 4000; round++) {
		volatile u64 *table = (volatile u64 *)TABLE;
		for (int i = 0; i < 8; i++)
			table[i] = i == 0 && (round & 1) ? 0 : (DATA + i * 4096) | 3;
		level2[VIEW_SLOT] = TABLE | 3;
		__asm__ volatile("invlpg (%0)" ::"r"(VIEW));
		for (int i = 1; i < 8; i++)
			(void)VIEW[i * 512];
		if (round & 2) {
			level2[VIEW_SLOT] = 0;
			__asm__ volatile("movq %%cr3, %%rax; movq %%rax, %%cr3" ::: "rax", "memory");
		}
		if (round % 8 > 5)
			stale += code(at, (unsigned)round) + code(at - 64, (unsigned)round);
		for (int i = 0; i < 128; i++)
			want[i] = at[i - 64];
		int size = 2 << any() % 4, before = 1 + (int)(any() % (u64)(size - 1));
		u64 value[2] = { word(), word() };
		if (any() % 2)
			value[0] = value[0] << before * 8 % 64;
		volatile u8 *to = at - before;
		switch (size) {
		case 2:
			*(volatile unsigned short *)to = (unsigned short)value[0];
			break;
		case 4:
			*(volatile unsigned *)to = (unsigned)value[0];
			break;
		case 8:
			*(volatile u64 *)to = value[0];
			break;
		default:
			__asm__ volatile("movups (%0), %%xmm0; movups %%xmm0, (%1)" ::"r"(value), "r"(to) : "xmm0", "memory");
		}
		for (int i = 0; i < size; i++)
			want[64 - before + i] = ((u8 *)value)[i];
		int bad = 0;
		for (int i = 0; i < 128; i++)
			bad |= want[i] != at[i - 64];
		wrong[size == 2 ? 0 : size == 4 ? 1 : size == 8 ? 2 : 3] += (u64)bad;
		all += (u64)bad;
		level2[VIEW_SLOT] = 0;
		__asm__ volatile("invlpg (%0)" ::"r"(VIEW));
	}
	for (int i = 0; i < 4; i++) {
		say("UVM-INIT stores of ");
		number(2ul << i);
		say(" bytes, wrong: ");
		number(wrong[i]);
		say("\n");
	}
	say("UVM-INIT old code run: ");
	number(stale);
	all += stale;
	say("\nUVM-INIT wrong in all: ");
	number(all);
	say("\nUVM-INIT done\n");
	__asm__ volatile("outb %0, %w1" ::"a"((u8)6), "d"(0xcf9));
	return (0);
}
