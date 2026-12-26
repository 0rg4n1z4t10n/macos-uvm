/* frame SERVER PORT DST... : for each DST one TCP SYN or one UDP datagram from the VM (192.168.127.2) to DST:PORT, as an Ethernet
 * frame through net_unixgram_open. Whether it arrives is seen by whoever listens at DST:PORT. */
#include <arpa/inet.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <xhyve/net_unixgram.h>

static uint32_t add(const uint8_t *p, int n, uint32_t s) { for (int i = 0; i + 1 < n; i += 2) s += p[i] << 8 | p[i + 1]; if (n & 1) s += p[n - 1] << 8; return s; }
static uint16_t fold(uint32_t s) { while (s >> 16) s = (s & 0xffff) + (s >> 16); return ~s; }

int main(int argc, char **argv)
{
	if (argc < 4) return 64;
	uint8_t f[200] = {0}, gw[6] = {0x5a, 0x94, 0xef, 0xe4, 0x0c, 0xdd}, me[6] = {0x5a, 0x94, 0xef, 0x00, 0x00, 0x02};
	int fd = net_unixgram_open(argv[1]), port = atoi(argv[2]);
	if (fd < 0) return 2;
	for (int k = 3; k < argc; k++) for (int tcp = 0; tcp < 2; tcp++) {
	memset(f, 0, sizeof f);
	memcpy(f, gw, 6); memcpy(f + 6, me, 6); f[12] = 8;
	uint8_t *ip = f + 14, *l4 = ip + 20, src[4] = {192, 168, 127, 2}, dst[4];
	inet_pton(AF_INET, argv[k], dst);
	int l4len = tcp ? 20 : 8 + (int) strlen(argv[k]), len = 20 + l4len;
	ip[0] = 0x45; ip[2] = len >> 8; ip[3] = len; ip[4] = 0x12; ip[6] = 0x40; ip[8] = 64; ip[9] = tcp ? 6 : 17;
	memcpy(ip + 12, src, 4); memcpy(ip + 16, dst, 4);
	uint16_t c = fold(add(ip, 20, 0)); ip[10] = c >> 8; ip[11] = c;
	l4[0] = 0xc3; l4[1] = 0x50 + k; l4[2] = port >> 8; l4[3] = port;
	if (tcp) { l4[4] = 0x11; l4[7] = 0x22; l4[12] = 0x50; l4[13] = 0x02; l4[14] = 0xff; l4[15] = 0xff; }
	else { l4[4] = l4len >> 8; l4[5] = l4len; memcpy(l4 + 8, argv[k], strlen(argv[k])); }
	uint8_t ph[12]; memcpy(ph, src, 4); memcpy(ph + 4, dst, 4); ph[8] = 0; ph[9] = ip[9]; ph[10] = l4len >> 8; ph[11] = l4len;
	c = fold(add(l4, l4len, add(ph, 12, 0))); l4[tcp ? 16 : 6] = c >> 8; l4[tcp ? 17 : 7] = c;
	for (int i = 0; i < 2; i++) { send(fd, f, 14 + len, 0); usleep(100000); }
	}
	sleep(1);
	close(fd);
	return 0;
}
