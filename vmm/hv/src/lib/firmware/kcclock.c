#include <stdbool.h>
#include <string.h>
#include <xhyve/firmware/kcclock.h>

/* movq TARGET(%rip), %REG */
static bool
is_load(struct kc_code c, size_t i, uint64_t *target)
{
	int32_t offset;

	if (i + 7 > c.size || (c.at[i] & 0xfb) != 0x48 || c.at[i + 1] != 0x8b || (c.at[i + 2] & 0xc7) != 0x05)
		return false;
	memcpy(&offset, c.at + i + 3, 4);
	*target = c.va + i + 7 + (uint64_t)(int64_t)offset;
	return true;
}

/* testq %REG, %REG, with the register of the load at i */
static bool
is_tested(struct kc_code c, size_t i)
{
	uint8_t reg = (c.at[i + 2] >> 3) & 7, high = c.at[i] & 4;

	return i + 10 <= c.size && c.at[i + 7] == (high ? 0x4d : 0x48) && c.at[i + 8] == 0x85 && c.at[i + 9] == (0xc0 | reg << 3 | reg);
}

/* callq *OFFSET(%REG) */
static bool
is_method(struct kc_code c, size_t i, uint32_t *offset)
{
	if (i + 6 > c.size || c.at[i] != 0xff || (c.at[i + 1] & 0xf8) != 0x90 || c.at[i + 1] == 0x94)
		return false;
	memcpy(offset, c.at + i + 2, 4);
	return *offset % 8 == 0 && *offset < 0x4000;
}

const char *
kc_time_inline(struct kc_code get, struct kc_code calendar, uint8_t *room, uint64_t room_va, uint32_t secs)
{
	/* movl $SECS, %eax; movq %rax, (%rsi); movl $0, (%rdx); ret */
	uint8_t made[KC_TIME_ROOM] = {0xb8, 0, 0, 0, 0, 0x48, 0x89, 0x06, 0xc7, 0x02, 0, 0, 0, 0, 0xc3};
	uint64_t platform = 0, target, object = room_va + 32, methods, code = room_va;
	uint32_t method = 0, offset;
	int platforms = 0, all = 0, loads = 0, calls = 0;
	size_t load = 0;

	for (size_t i = 0; i < get.size; i++) {
		if (is_load(get, i, &target) && is_tested(get, i)) {
			platform = target;
			platforms++;
		}
		if (is_method(get, i, &offset)) {
			method = offset;
			all++;
		}
	}
	if (platforms != 1 || all != 1)
		return "PEGetUTCTimeOfDay has another form";
	for (size_t i = 0; i < calendar.size; i++) {
		if (is_load(calendar, i, &target) && target == platform) {
			load = i;
			loads++;
		}
		if (is_method(calendar, i, &offset) && offset == method)
			calls++;
	}
	if (loads != 1 || calls != 1)
		return loads == 0 ? "clock_initialize_calendar doesn't use the platform's driver" : "clock_initialize_calendar uses the platform's driver more than once";
	int64_t to = (int64_t)(room_va + 24 - (calendar.va + load + 7));
	if (to != (int32_t)to || room_va % 8 != 0)
		return "the room is too far away";
	methods = room_va + 40 - method;
	memcpy(made + 1, &secs, 4);
	memcpy(made + 24, &object, 8);
	memcpy(made + 32, &methods, 8);
	memcpy(made + 40, &code, 8);
	memcpy(room, made, sizeof(made));
	memcpy(calendar.at + load + 3, &(int32_t){ (int32_t)to }, 4);
	return NULL;
}
