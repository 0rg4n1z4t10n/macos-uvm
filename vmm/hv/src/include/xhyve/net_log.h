#pragma once

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/uio.h>

/* UVM_VMM_NET_LOG=1: a line for each IPv4 frame between the guest and the host, with whether its checksum holds. */
static inline void
net_log(const char *way, const struct iovec *iov, int n, size_t size)
{
	static int on = -1;
	uint8_t f[1600];
	uint32_t sum = 0;
	size_t len = 0, l4, end, i;

	if (on < 0)
		on = getenv("UVM_VMM_NET_LOG") != NULL;
	if (!on)
		return;
	for (int k = 0; k < n && len < size && len < sizeof(f); k++) {
		size_t part = iov[k].iov_len < size - len ? iov[k].iov_len : size - len;
		if (part > sizeof(f) - len)
			part = sizeof(f) - len;
		memcpy(f + len, iov[k].iov_base, part);
		len += part;
	}
	if (len < 42 || f[12] != 8 || f[13] != 0)
		return;
	l4 = 14 + (size_t)(f[14] & 15) * 4;
	end = 14 + ((size_t)f[16] << 8 | f[17]);
	if (end > len || l4 + 8 > end)
		return;
	for (i = 26; i < 34; i++)
		sum += i & 1 ? f[i] : (uint32_t)f[i] << 8;
	sum += f[23] + (uint32_t)(end - l4);
	for (i = l4; i < end; i++)
		sum += (i - l4) & 1 ? f[i] : (uint32_t)f[i] << 8;
	while (sum >> 16)
		sum = (sum & 0xffff) + (sum >> 16);
	fprintf(stderr, "net %s: protocol %d, %d.%d.%d.%d:%d to %d.%d.%d.%d:%d, %zu bytes, checksum %s\n", way, f[23],
	    f[26], f[27], f[28], f[29], f[l4] << 8 | f[l4 + 1], f[30], f[31], f[32], f[33], f[l4 + 2] << 8 | f[l4 + 3], end - 14,
	    f[23] != 6 && f[23] != 17 ? "not looked at" : f[23] == 17 && !(f[l4 + 6] | f[l4 + 7]) ? "none" : sum == 0xffff ? "good" : "bad");
}
