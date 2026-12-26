#pragma once
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>
typedef uint8_t uuid_t[16];
#define uuid_s_ok 0
#define uuid_s_invalid_string_uuid 5

static inline void
uuid_from_string(const char *s, uuid_t *u, uint32_t *status)
{
	unsigned a, b, c, d[8];

	*status = uuid_s_invalid_string_uuid;
	if (sscanf(s, "%8x-%4x-%4x-%2x%2x-%2x%2x%2x%2x%2x%2x", &a, &b, &c, &d[0], &d[1],
	    &d[2], &d[3], &d[4], &d[5], &d[6], &d[7]) != 11)
		return;
	for (int i = 0; i < 4; i++)
		(*u)[i] = (uint8_t)(a >> (24 - 8 * i));
	(*u)[4] = (uint8_t)(b >> 8), (*u)[5] = (uint8_t)b;
	(*u)[6] = (uint8_t)(c >> 8), (*u)[7] = (uint8_t)c;
	for (int i = 0; i < 8; i++)
		(*u)[8 + i] = (uint8_t)d[i];
	*status = uuid_s_ok;
}

static inline void
uuid_generate_random(uuid_t u)
{
	int fd = open("/dev/urandom", O_RDONLY);

	if (fd < 0 || read(fd, u, 16) != 16)
		perror("uuid");
	close(fd);
	u[6] = (uint8_t)((u[6] & 0x0f) | 0x40);
	u[8] = (uint8_t)((u[8] & 0x3f) | 0x80);
}

static inline void
uuid_enc_le(void *buf, uuid_t *uuid)
{
	static const uint8_t from[16] = { 3, 2, 1, 0, 5, 4, 7, 6, 8, 9, 10, 11, 12, 13, 14, 15 };

	for (int i = 0; i < 16; i++)
		((uint8_t *)buf)[i] = (*uuid)[from[i]];
}
