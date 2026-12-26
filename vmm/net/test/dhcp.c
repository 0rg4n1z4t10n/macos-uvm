/* dhcp SERVER: through net_unixgram_open, a DHCP DISCOVER as one Ethernet frame, then the first reply's offered address. */
#include <arpa/inet.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <xhyve/net_unixgram.h>

static uint16_t sum(const uint8_t *p, int n) { uint32_t s = 0; for (int i = 0; i + 1 < n; i += 2) s += p[i] << 8 | p[i + 1]; if (n & 1) s += p[n - 1] << 8; while (s >> 16) s = (s & 0xffff) + (s >> 16); return ~s; }

int main(int argc, char **argv)
{
	uint8_t f[600] = {0}, r[2048], mac[6] = {0x5a, 0x94, 0xef, 0x00, 0x00, 0x02};
	int fd = net_unixgram_open(argv[1]);
	if (fd < 0) return 2;
	memset(f, 0xff, 6); memcpy(f + 6, mac, 6); f[12] = 0x08; f[13] = 0x00;
	uint8_t *ip = f + 14, *udp = ip + 20, *b = udp + 8;
	b[0] = 1; b[1] = 1; b[2] = 6; b[4] = 0x12; b[5] = 0x34; memcpy(b + 28, mac, 6);
	b[236] = 99; b[237] = 130; b[238] = 83; b[239] = 99;
	uint8_t *o = b + 240; *o++ = 53; *o++ = 1; *o++ = 1; *o++ = 55; *o++ = 2; *o++ = 1; *o++ = 3; *o++ = 255;
	int blen = o - b, ulen = 8 + blen, ilen = 20 + ulen;
	ip[0] = 0x45; ip[2] = ilen >> 8; ip[3] = ilen; ip[8] = 64; ip[9] = 17; memset(ip + 16, 0xff, 4);
	uint16_t c = sum(ip, 20); ip[10] = c >> 8; ip[11] = c;
	udp[1] = 68; udp[3] = 67; udp[4] = ulen >> 8; udp[5] = ulen;
	if (send(fd, f, 14 + ilen, 0) != 14 + ilen) { perror("send"); return 1; }
	struct pollfd p = { fd, POLLIN, 0 };
	for (int i = 0; i < 20 && poll(&p, 1, 500) >= 0; i++) {
		ssize_t n = recv(fd, r, sizeof r, MSG_DONTWAIT);
		if (n > 14 + 20 + 8 + 240 && r[12] == 8 && r[14 + 9] == 17 && r[14 + 20 + 1] == 67) {
			uint8_t *y = r + 14 + 20 + 8 + 16;
			printf("offer %u.%u.%u.%u in a frame of %zd bytes\n", y[0], y[1], y[2], y[3], n);
			return 0;
		}
	}
	fprintf(stderr, "no DHCP offer\n");
	return 1;
}
