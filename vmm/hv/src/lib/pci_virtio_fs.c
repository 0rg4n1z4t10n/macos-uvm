/*
 * virtio-fs: a folder of the host for the guest, which mounts it by its tag.
 *
 *   -s N,virtio-fs,[ro,][uid=UID,][gid=GID,][cache=MS,]tag=TAG,path=FOLDER
 *
 * path comes last and may hold commas. The files of the user who runs the VMM belong to UID and GID in the guest (0 and 0),
 * and the guest may use what it knows of a file for MS milliseconds before it asks again (100).
 * UVM_VMM_FS_TRACE=1 prints each request and each batch of changes on the host, 2 only those.
 *
 * The device moves requests between the queues and fuse_server.c. The guest puts those that mustn't wait behind others into
 * queue 0. A few threads serve both, so that a slow file doesn't hold up the rest.
 */

#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/uio.h>
#include <xhyve/fuse_server.h>
#include <xhyve/pci_emul.h>
#include <xhyve/share_watch.h>
#include <xhyve/support/misc.h>
#include <xhyve/virtio.h>
#include <xhyve/xhyve.h>

#define VTFS_RINGSZ 512
#define VTFS_MAXSEGS 512
#define VTFS_QUEUES 2
#define VTFS_WORKERS 4
#define VTFS_CACHE_MS 100
/* What macOS makes of less than a second is none. */
#define VTFS_HOLD_MS 1000

struct vtfs_config {
	char tag[36];
	uint32_t num_request_queues;
} __packed;

struct pci_vtfs_softc {
	struct virtio_softc vs;
	struct vqueue_info queues[VTFS_QUEUES];
	pthread_mutex_t mtx;
	pthread_cond_t work, idle;
	int busy;
	struct vtfs_config cfg;
	struct fuse_server *fs;
};

static void pci_vtfs_reset(void *);
static void pci_vtfs_notify(void *, struct vqueue_info *);
static int pci_vtfs_cfgread(void *, int, int, uint32_t *);
static int pci_vtfs_cfgwrite(void *, int, int, uint32_t);

static struct virtio_consts vtfs_vi_consts = {
	.vc_name = "vtfs",
	.vc_nvq = VTFS_QUEUES,
	.vc_cfgsize = sizeof(struct vtfs_config),
	.vc_reset = pci_vtfs_reset,
	.vc_qnotify = pci_vtfs_notify,
	.vc_cfgread = pci_vtfs_cfgread,
	.vc_cfgwrite = pci_vtfs_cfgwrite,
	.vc_hv_caps = VIRTIO_RING_F_INDIRECT_DESC,
};

static void
pci_vtfs_reset(void *vsc)
{
	struct pci_vtfs_softc *sc = vsc;

	/* Once this returns the guest may use the buffers for anything. */
	for (int i = 0; i < VTFS_QUEUES; i++)
		sc->queues[i].vq_flags = 0;
	while (sc->busy > 0)
		pthread_cond_wait(&sc->idle, &sc->mtx);
	fuse_server_reset(sc->fs);
	vi_reset_dev(&sc->vs);
}

static void
pci_vtfs_notify(void *vsc, UNUSED struct vqueue_info *vq)
{
	struct pci_vtfs_softc *sc = vsc;

	pthread_cond_signal(&sc->work);
}

static struct vqueue_info *
vtfs_waiting(struct pci_vtfs_softc *sc)
{
	for (int i = 0; i < VTFS_QUEUES; i++)
		if (vq_has_descs(&sc->queues[i]))
			return (&sc->queues[i]);
	return (NULL);
}

static void *
pci_vtfs_worker(void *arg)
{
	struct pci_vtfs_softc *sc = arg;
	struct fuse_scratch *scratch = malloc(sizeof(*scratch));
	struct iovec iov[VTFS_MAXSEGS];
	uint16_t flags[VTFS_MAXSEGS], idx;
	struct vqueue_info *vq;
	int n, in;

	if (scratch == NULL)
		abort();
#ifdef __APPLE__
	pthread_setname_np("shared folder");
#endif
	pthread_mutex_lock(&sc->mtx);
	for (;;) {
		if ((vq = vtfs_waiting(sc)) == NULL) {
			pthread_cond_wait(&sc->work, &sc->mtx);
			continue;
		}
		n = vq_getchain(vq, &idx, iov, VTFS_MAXSEGS, flags);
		for (in = 0; in < n && in < VTFS_MAXSEGS && (flags[in] & VRING_DESC_F_WRITE) == 0; in++)
			;
		for (int i = in; i < n && i < VTFS_MAXSEGS; i++)
			if ((flags[i] & VRING_DESC_F_WRITE) == 0)
				n = -1;
		if (n < 1 || n > VTFS_MAXSEGS) {
			vq_disable(vq);
			continue;
		}
		if (vtfs_waiting(sc) != NULL)
			pthread_cond_signal(&sc->work);
		sc->busy++;
		pthread_mutex_unlock(&sc->mtx);

		size_t reply = fuse_server_request(sc->fs, scratch, iov, in, iov + in, n - in);

		pthread_mutex_lock(&sc->mtx);
		if (vq_ring_ready(vq)) {
			vq_relchain(vq, idx, (uint32_t)reply);
			vq_endchains_locked(vq, 0);
		}
		if (--sc->busy == 0)
			pthread_cond_broadcast(&sc->idle);
	}
	return (NULL);
}

static int
pci_vtfs_cfgread(void *vsc, int offset, int size, uint32_t *retval)
{
	struct pci_vtfs_softc *sc = vsc;

	*retval = 0;
	memcpy(retval, (uint8_t *)&sc->cfg + offset, (size_t)size);
	return (0);
}

static int
pci_vtfs_cfgwrite(UNUSED void *vsc, UNUSED int offset, UNUSED int size, UNUSED uint32_t value)
{
	return (0);
}

static int
vtfs_number(const char *s, uint32_t *out)
{
	char *end;
	unsigned long v;

	errno = 0;
	v = strtoul(s, &end, 10);
	if (*s < '0' || *s > '9' || *end != '\0' || errno != 0 || v >= UINT32_MAX)
		return (-1);
	*out = (uint32_t)v;
	return (0);
}

static int
vtfs_options(char *opts, struct fuse_options *o, const char **tag, const char **path)
{
	uint32_t cache = VTFS_CACHE_MS, hold = VTFS_HOLD_MS;
	char *word;

	*tag = *path = NULL;
	while (opts != NULL && *opts != '\0') {
		if (strncmp(opts, "path=", 5) == 0) {
			*path = opts + 5;
			break;
		}
		word = strsep(&opts, ",");
		if (strcmp(word, "ro") == 0)
			o->readonly = true;
		else if (strncmp(word, "tag=", 4) == 0)
			*tag = word + 4;
		else if (!(strncmp(word, "uid=", 4) == 0 && vtfs_number(word + 4, &o->uid) == 0) &&
		    !(strncmp(word, "gid=", 4) == 0 && vtfs_number(word + 4, &o->gid) == 0) &&
		    !(strncmp(word, "cache=", 6) == 0 && vtfs_number(word + 6, &cache) == 0) &&
		    !(strncmp(word, "hold=", 5) == 0 && vtfs_number(word + 5, &hold) == 0)) {
			fprintf(stderr, "virtio-fs: unknown option '%s'\n", word);
			return (-1);
		}
	}
	o->cache_ms = cache;
	o->hold_ms = hold;
	if (*path == NULL || **path == '\0' || *tag == NULL || **tag == '\0' ||
	    strlen(*tag) > sizeof(((struct vtfs_config *)0)->tag)) {
		fprintf(stderr, "virtio-fs: expected tag=TAG,path=FOLDER, with at most 36 bytes for the tag\n");
		return (-1);
	}
	return (0);
}

static int
pci_vtfs_init(struct pci_devinst *pi, char *opts)
{
	const char *trace = getenv("UVM_VMM_FS_TRACE"), *tag, *path;
	struct fuse_options o = { .trace = trace != NULL && strcmp(trace, "1") == 0 };
	struct share_watch *watch;
	struct pci_vtfs_softc *sc;
	pthread_t thread;

	if (vtfs_options(opts, &o, &tag, &path) != 0)
		return (1);
	if ((sc = calloc(1, sizeof(*sc))) == NULL)
		return (1);
	watch = share_watch_new(path);
	o.never_looks = share_watch_begin;
	o.settle = share_watch_settle;
	o.arg = watch;
	if (watch == NULL || (sc->fs = fuse_server_open(path, &o)) == NULL) {
		fprintf(stderr, "virtio-fs: cannot share %s: %s\n", path, strerror(errno));
		free(sc);
		return (1);
	}
	share_watch_serves(watch, sc->fs);
	memcpy(sc->cfg.tag, tag, strlen(tag));
	sc->cfg.num_request_queues = 1;
	pthread_mutex_init(&sc->mtx, NULL);
	pthread_cond_init(&sc->work, NULL);
	pthread_cond_init(&sc->idle, NULL);

	vi_softc_linkup(&sc->vs, &vtfs_vi_consts, sc, pi, sc->queues);
	sc->vs.vs_mtx = &sc->mtx;
	for (int i = 0; i < VTFS_QUEUES; i++)
		sc->queues[i].vq_qsize = VTFS_RINGSZ;

	pci_set_cfgdata16(pi, PCIR_DEVICE, VIRTIO_DEV_FS);
	pci_set_cfgdata16(pi, PCIR_VENDOR, VIRTIO_VENDOR);
	pci_set_cfgdata8(pi, PCIR_CLASS, PCIC_STORAGE);
	pci_set_cfgdata8(pi, PCIR_SUBCLASS, PCIS_STORAGE_OTHER);
	pci_set_cfgdata16(pi, PCIR_SUBDEV_0, VIRTIO_TYPE_FS);
	pci_set_cfgdata16(pi, PCIR_SUBVEND_0, VIRTIO_VENDOR);

	if (vi_intr_init(&sc->vs, 1, fbsdrun_virtio_msix()))
		return (1);
	vi_set_io_bar(&sc->vs, 0);

	for (int i = 0; i < VTFS_WORKERS; i++)
		if (pthread_create(&thread, NULL, pci_vtfs_worker, sc) != 0)
			return (1);
	return (0);
}

static struct pci_devemu pci_de_vfs = {
	.pe_emu = "virtio-fs",
	.pe_init = pci_vtfs_init,
	.pe_barwrite = vi_pci_write,
	.pe_barread = vi_pci_read,
};
PCI_EMUL_SET(pci_de_vfs);
