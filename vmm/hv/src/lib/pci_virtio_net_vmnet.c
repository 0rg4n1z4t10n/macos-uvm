/*-
 * Copyright (c) 2011 NetApp, Inc.
 * Copyright (c) 2015 xhyve developers
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY NETAPP, INC ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL NETAPP, INC OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 * $FreeBSD$
 */

/*
 * virtio-net[,mac=ADDRESS]: the card of pci_virtio_net.c on macOS's vmnet (net_vmnet.c). vmnet takes 0.1 to 0.3 s for an
 * interface, so the VM starts meanwhile, and it calls back for new frames, which a pipe tells the card's thread.
 */

#include <fcntl.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <xhyve/support/misc.h>
#include <xhyve/support/linker_set.h>
#include <xhyve/xhyve.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>
#include <xhyve/virtio_net.h>
#include <xhyve/net_vmnet.h>

struct vmn {
	struct net_vmnet *iface;
	int wake[2];		/* a byte for each callback, until the frames are read */
	uint8_t mac[6];		/* vmnet's, unless one was given */
	bool given;
	pthread_t opener;
	pthread_mutex_t mtx;
	bool opening;		/* with mtx: opener isn't joined yet */
};

static void
vmn_readable(void *arg)
{
	struct vmn *v = arg;

	(void)!write(v->wake[1], "", 1);
}

static void *
vmn_open(void *arg)
{
	struct vmn *v = arg;
	uint8_t mac[6];

	v->iface = net_vmnet_open(NULL, mac, vmn_readable, v);
	if (v->iface == NULL)
		exit(1);
	if (!v->given)
		memcpy(v->mac, mac, sizeof(mac));
	return (NULL);
}

static void
vmn_wait(void *arg, uint8_t mac[6])
{
	struct vmn *v = arg;

	pthread_mutex_lock(&v->mtx);
	if (v->opening) {
		pthread_join(v->opener, NULL);
		v->opening = false;
	}
	pthread_mutex_unlock(&v->mtx);
	if (mac != NULL)
		memcpy(mac, v->mac, sizeof(v->mac));
}

static ssize_t
vmn_read(void *arg, struct iovec *iov, int n)
{
	struct vmn *v = arg;
	char woken[64];
	ssize_t len = net_vmnet_recv(v->iface, iov, n);

	if (len == 0 || len == -1) {
		/* Read again after emptying the pipe, so that a frame that came meanwhile isn't left. */
		while (read(v->wake[0], woken, sizeof(woken)) > 0)
			;
		len = net_vmnet_recv(v->iface, iov, n);
	}
	return (len);
}

static void
vmn_write(void *arg, struct iovec *iov, int n)
{
	struct vmn *v = arg;

	vmn_wait(v, NULL);
	/* A frame the host can't take now is lost, as on a real network. */
	(void)net_vmnet_send(v->iface, iov, n);
}

static int
pci_vtnet_vmnet_init(struct pci_devinst *pi, char *opts)
{
	struct vmn *v = calloc(1, sizeof(struct vmn));
	char *given;

	if (v == NULL || pipe(v->wake) != 0)
		return (1);
	fcntl(v->wake[0], F_SETFL, O_NONBLOCK);
	fcntl(v->wake[1], F_SETFL, O_NONBLOCK);
	pthread_mutex_init(&v->mtx, NULL);

	if (opts != NULL && (given = strstr(opts, "mac=")) != NULL) {
		uint8_t *m = v->mac;
		static const uint8_t zero[6];
		char after;

		if (sscanf(given + 4, "%hhx:%hhx:%hhx:%hhx:%hhx:%hhx%c", &m[0], &m[1], &m[2], &m[3], &m[4], &m[5], &after) != 6 ||
		    (m[0] & 0x01) || memcmp(m, zero, 6) == 0) {
			fprintf(stderr, "Invalid MAC address: %s\n", given + 4);
			return (1);
		}
		v->given = true;
	}

	v->opening = true;
	if (pthread_create(&v->opener, NULL, vmn_open, v) != 0)
		return (1);
	if (print_mac == 1) {
		vmn_wait(v, NULL);
		printf("MAC: %02x:%02x:%02x:%02x:%02x:%02x\n",
		    v->mac[0], v->mac[1], v->mac[2], v->mac[3], v->mac[4], v->mac[5]);
		exit(0);
	}
	if (getenv("UVM_VMM_VMNET_WAIT") != NULL)
		vmn_wait(v, NULL);

	struct pci_vtnet_backend backend = { .fd = v->wake[0], .read = vmn_read, .write = vmn_write, .wait = vmn_wait,
	    .arg = v };

	return (pci_vtnet_attach(pi, &backend, v->mac));
}

static struct pci_devemu pci_de_vnet_vmnet = {
	.pe_emu = 	"virtio-net",
	.pe_init =	pci_vtnet_vmnet_init,
	.pe_barwrite =	vi_pci_write,
	.pe_barread =	vi_pci_read
};
PCI_EMUL_SET(pci_de_vnet_vmnet);
