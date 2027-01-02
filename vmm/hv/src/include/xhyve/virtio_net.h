/* The virtio network card (pci_virtio_net.c) for other files: where its frames go, and how to make one. */
#pragma once
#include <stdint.h>
#include <sys/types.h>
#include <sys/uio.h>

struct pci_devinst;

struct pci_vtnet_backend {
	int fd;	/* readable when frames may wait */
	/* One frame: its length; 0 or -1 when there is none; -2 when the buffer is too small for any. */
	ssize_t (*read)(void *arg, struct iovec *iov, int n);
	void (*write)(void *arg, struct iovec *iov, int n);
	/* Returns once frames can move, with the card's address if MAC isn't NULL; NULL when there is nothing to wait for. */
	void (*wait)(void *arg, uint8_t mac[6]);
	void *arg;
};

/* A card on BACKEND; 0, or 1 when it can't be made. */
int pci_vtnet_attach(struct pci_devinst *pi, const struct pci_vtnet_backend *backend, const uint8_t mac[6]);
/*
 * The same on FD, which takes one frame per read and write; with FD -1, on the switch at SERVER (net_unixgram.c), which is
 * awaited unless it is NULL: the card then has no link.
 */
int pci_vtnet_start(struct pci_devinst *pi, int fd, const char *server, const uint8_t mac[6]);
