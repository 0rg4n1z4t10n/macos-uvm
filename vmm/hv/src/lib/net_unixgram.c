/*
 * virtio-tap,unixgram=SERVER: the guest's network card on a user-space switch instead of vmnet, so that no part of the VMM
 * needs root. gvproxy (gvisor-tap-vsock) takes one Ethernet frame per datagram on a unix socket, learns this side's address
 * from the first datagram, and serves DHCP, DNS and NAT. The greeting "VFKT" is what vfkit sends first.
 */

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <xhyve/net_unixgram.h>

int net_unixgram_open(const char *server)
{
	struct sockaddr_un me = { .sun_family = AF_UNIX }, them = { .sun_family = AF_UNIX };
	int fd, size;

	if (snprintf(them.sun_path, sizeof them.sun_path, "%s", server) >= (int) sizeof them.sun_path ||
	    snprintf(me.sun_path, sizeof me.sun_path, "%s.vm", server) >= (int) sizeof me.sun_path) {
		fprintf(stderr, "uvm-vmm: network socket path too long: %s\n", server);
		return -1;
	}
	if ((fd = socket(AF_UNIX, SOCK_DGRAM, 0)) < 0) {
		fprintf(stderr, "uvm-vmm: network socket: %s\n", strerror(errno));
		return -1;
	}
	unlink(me.sun_path);
	size = 1 << 20;
	setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, sizeof size);
	size = 4 << 20;
	setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, sizeof size);
	if (bind(fd, (struct sockaddr *) &me, sizeof me) < 0 || connect(fd, (struct sockaddr *) &them, sizeof them) < 0 ||
	    send(fd, "VFKT", 4, 0) != 4) {
		fprintf(stderr, "uvm-vmm: network switch at %s: %s\n", server, strerror(errno));
		close(fd);
		unlink(me.sun_path);
		return -1;
	}
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	return fd;
}
