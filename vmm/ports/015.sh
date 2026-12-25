# The clean ways to tell macOS about the host's changes: rename() to nowhere drops a name, msync() drops old contents; whether a
# request to open a file may wait for that; how the driver cuts reads and writes.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; export VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core; down x; for _ in $(seq 50); do pgrep -f uvm-vmm-core > /dev/null || break; sleep 0.1; done
rm -rf vt; cp -R "$W/vmm" vt && rm -rf vt/hv/build
python3 - vt/hv/src/lib <<'P' || exit 1
import sys
def sub(name, pairs):
    p = sys.argv[1] + "/" + name; s = open(p).read()
    for a, b in pairs:
        assert s.count(a) == 1, a
        s = s.replace(a, b)
    open(p, "w").write(s)
sub("fuse_server.c", [
    ("struct request {\n", """static int knob[16];	/* errno of GETATTR, of OPEN; follow a replaced file; its inode number; a change: 1 no size once, 2 a new inode number, 3 no size until opened */
static void knobs(void) { FILE *f = fopen(getenv("T_KNOB"), "r"); if (f) { if (0) {} for (int i = 0; i < 16; i++) if (fscanf(f, "%d", &knob[i]) != 1) break; fclose(f); } }
struct request {
"""),
    ("	bool found;", "	bool found; int hold; ino_t said, more; off_t size; struct timespec mt; int zero;"),
    ("struct at {\n	int fd;", """static void
node_move(struct fuse_server *fs, struct node *n, const struct stat *st)
{
	pthread_mutex_lock(&fs->lock);
	node_lose(n);
	if (!knob[3] && n->said == 0) n->said = n->ino;
	if (knob[3]) n->said = 0;
	n->dev = st->st_dev; n->ino = st->st_ino; n->found = true;
	LIST_INSERT_HEAD(file_bucket(fs, n->dev, n->ino), n, by_file);
	pthread_mutex_unlock(&fs->lock);
}

struct at {
	int fd;"""),
    ("				e = ESTALE;\n			if (e != 0)", "				{ if (knob[2] && (st->st_mode & S_IFMT) == n->type) node_move(fs, n, st); else e = ESTALE; }\n			if (e != 0)"),
    ("		e = node_stat(r->fs, r->node, &st);\n	return (e != 0 ? e : reply_attr(r, &st));", """		e = node_stat(r->fs, r->node, &st);
	if (e == ESTALE || e == ENOENT) e = knob[0];
	struct node *n = r->node;
	if (e != 0 && knob[12]) {
		if (n->hold == 0) {
			n->hold = 1;
			for (int i = 0; i < 1500 && n->hold == 1; i++) usleep(1000);
			fprintf(stderr, "uvm-vmm: fs request HELD: %s\\r\\n", n->hold == 2 ? "was told to forget it" : "nobody came");
			n->hold = 0; usleep(20000);
		}
	}
	if (e != 0) return (e);
	bool changed = n->type == S_IFREG && n->mt.tv_sec != 0 && (n->size != st.st_size || n->mt.tv_sec != MTIME(&st).tv_sec || n->mt.tv_nsec != MTIME(&st).tv_nsec);
	n->size = st.st_size; n->mt = MTIME(&st);
	if (n->said) st.st_ino = n->said;
	if (changed && knob[4] == 2) n->more++;
	if (changed && knob[4] == 1) n->zero = 1;
	if (n->hold == 1) { n->hold = 2; n->zero = 1; }
	else if (changed && knob[4] == 4) {
		n->hold = 1;
		for (int i = 0; i < 1500 && n->hold == 1; i++) usleep(1000);
		fprintf(stderr, "uvm-vmm: fs request HELD: %s\\r\\n", n->hold == 2 ? "another one came" : "nobody came");
		n->hold = 0; usleep(20000);
	}
	if (changed && knob[4] == 3) n->zero = 2;
	st.st_ino += n->more << 33;
	if (n->zero) { st.st_size = 0; if (n->zero == 1) n->zero = 0; }
	e = reply_attr(r, &st);
	((struct attr_out *)(void *)r->scratch->out)->valid = 0; ((struct attr_out *)(void *)r->scratch->out)->nsec = (uint32_t)knob[5] * 1000000;
	return (e);"""),
    ("	bool dir = r->h->opcode == FUSE_OPENDIR;\n", """	bool dir = r->h->opcode == FUSE_OPENDIR;
	if (knob[13] && !dir && r->node->hold++ == 0) {
		for (int i = 0; i < 1500 && access(getenv("T_GO"), F_OK) != 0; i++) usleep(1000);
		fprintf(stderr, "uvm-vmm: fs request OPEN: %s\\r\\n", access(getenv("T_GO"), F_OK) == 0 ? "went on" : "waited in vain");
	}
	if (knob[14]) return (knob[14]);
"""),
    ("	oh.error = -linux_errno(e);\n", "	oh.error = -linux_errno(e);\n	if (e != 0 && e == knob[14]) oh.error = knob[15];\n"),
    ("static int\nopen_node(struct fuse_server *fs, struct node *n, int flags, int *fd)\n{", "static int open_node1(struct fuse_server *, struct node *, int, int *);\nstatic int\nopen_node(struct fuse_server *fs, struct node *n, int flags, int *fd)\n{\n	int e = open_node1(fs, n, flags, fd);\n	return (e == ESTALE || e == ENOENT ? knob[1] : e);\n}\nstatic int\nopen_node1(struct fuse_server *fs, struct node *n, int flags, int *fd)\n{"),
    ("	want = 0;\n" if False else "	struct out_header oh = { 0 };\n	struct iovec *head = out;\n", "	struct out_header oh = { 0 };\n	struct iovec *head = out;\n	knobs();\n"),
    ("	case FUSE_UNLINK:", "	case 99:"),
    ("	o->time_gran = 1;\n	o->max_pages = MAX_WRITE / 4096;\n", """	o->time_gran = 1;
	o->max_pages = MAX_WRITE / 4096;
	if (knob[6]) o->max_write = (uint32_t)knob[6];
	if (knob[7]) o->minor = (uint32_t)knob[7];
	if (knob[8]) o->flags |= (uint32_t)knob[8];
	if (knob[9]) o->max_pages = (uint16_t)knob[9];
	fprintf(stderr, "uvm-vmm: fs init: %zu bytes, second flags %#x\\r\\n", r->len, r->arg_len >= 20 ? ((const uint32_t *)(const void *)r->arg)[4] : 0);
"""),
    ("		e = serve(&r);\n", """		if (r.h->opcode == FUSE_UNLINK && knob[11] && r.node != NULL) {
			struct node *n;
			pthread_mutex_lock(&fs->lock);
			for (int b = 0; b < BUCKETS; b++)
				LIST_FOREACH(n, &fs->by_id[b], by_id)
					if (n->nplaces > 0 && n->places[0].dir == r.node && strcmp(n->places[0].name, (const char *)r.arg) == 0) n->hold = 2;
			pthread_mutex_unlock(&fs->lock);
			e = 0;
		} else
		e = serve(&r);
"""),
    ("\"%s\\\": error" if False else "uvm-vmm: fs request %u node %llu,", "uvm-vmm: fs request %u pid %u node %llu,"),
    ("r->h->opcode,\n		(unsigned long long)r->h->nodeid, r->len,", "r->h->opcode, r->h->pid,\n		(unsigned long long)r->h->nodeid, r->len,"),
])
sub("pci_virtio_fs.c", [("#define VTFS_MAXSEGS 512", "#define VTFS_MAXSEGS 4096"), ("vq_qsize = VTFS_RINGSZ;", "vq_qsize = (uint16_t)atoi(getenv(\"T_RING\"));")])
P
make -C vt/hv -j4 > vt.log 2>&1 || { grep -A3 error: vt.log | head -40; exit 1; }
export VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core T_KNOB=$PWD/knob SHARES="share=$PWD/share" UVM_VMM_FS_TRACE=1 T_RING=512
rm -rf share/t; mkdir -p share/t; k=y; M=/private/tmp/s; T=$M/t; P=/private/tmp/poke; export T_GO=$PWD/go; rm -f go
cc -O2 -Wall -arch x86_64 -o poke "$W/vmm/ports/poke.c" || exit 1
dd if=/dev/zero of=share/zero bs=1048576 count=4 2> /dev/null
echo "=== sizes of reads and writes in 014's six mounts"; grep -aE "fs init: the|fs request (15|16) " vm-x/vmm.err | sed 's/.*init.*/init/; s/.*request \([0-9]*\) pid 0 node [0-9]*, \([0-9]*\) bytes.* \([0-9]*\) bytes of.*/\1 \2 \3/' | uniq -c | head -90
mark() { m=$(grep -ac "fs request" vm-$k/vmm.err); }
got() { grep -a "fs request" vm-$k/vmm.err | tail -n +$((m + 1)) | sed 's/uvm-vmm: fs request//' | grep -v "^ 17 " > t.txt; head -${1:-20} t.txt; }
echo "2 2 0 0 0 100 0 0 0 0 0 0 0 0 0 0" > knob
boot $k "$B/uvm-start" base/disk.img vm-$k > boot-$k.txt 2>&1; [ -s vm-$k/ready.json ] || { cat boot-$k.txt vm-$k/start.log; exit 1; }
cp poke share/poke; guest $k "mkdir -p $M; /sbin/mount_virtiofs share $M; cp $M/poke $P; $P mounts; $P write $T/w 128 484 496 500 504 508 512 1024 4096" 2>&1
echo "=== a removed file"; echo first > share/t/a; guest $k "cat $T/a"; rm share/t/a; mark; guest $k "stat -f 'size %z' $T/a; $P drop $T/a; stat -f 'size %z' $T/a" 2>&1; got
echo "=== a replaced file"; echo first > share/t/b; guest $k "cat $T/b"; echo second > share/t/b.new; mv share/t/b.new share/t/b; mark; guest $k "$P drop $T/b; cat $T/b" 2>&1; got
echo "=== a folder"; mkdir share/t/d; echo x > share/t/d/x; guest $k "cat $T/d/x"; rm -r share/t/d; mkdir share/t/d; echo y > share/t/d/x; mark; guest $k "$P drop $T/d; cat $T/d/x" 2>&1; got
echo "=== contents, sync"; echo first > share/t/c; guest $k "cat $T/c"; echo "second one" > share/t/c; mark; guest $k "cat $T/c; $P sync $T/c; cat $T/c" 2>&1; got 30
echo "=== contents, async"; echo first > share/t/e; guest $k "cat $T/e"; echo "second one" > share/t/e; guest $k "cat $T/e; $P sync $T/e 1; cat $T/e" 2>&1
echo "=== open waits, another process on the same file"; echo first > share/t/h; guest $k "cat $T/h"; echo "second one" > share/t/h; echo "2 2 0 0 0 100 0 0 0 0 0 0 0 1 0 0" > knob; mark
guest $k "cat $T/h & sleep 0.3; $P sync $T/h; echo >> $T/log; wait" 2>&1; got 30
echo "=== the same, let on after the sync"; echo first > share/t/i; echo "2 2 0 0 0 100 0 0 0 0 0 0 0 0 0 0" > knob; guest $k "cat $T/i"; echo "second one" > share/t/i; echo "2 2 0 0 0 100 0 0 0 0 0 0 0 1 0 0" > knob; mark
(guest $k "cat $T/i" > held.txt 2>&1) & sleep 0.3; guest $k "$P sync $T/i"; touch go; wait $!; cat held.txt; got 30
echo "=== errors of open as macOS sees them"
for e in 6 7 35 78 85 512 1000 -512 -6; do echo "2 2 0 0 0 100 0 0 0 0 0 0 0 0 88 $e" > knob; echo "$e: $(guest $k "cat $T/c" 2>&1 | head -2 | cut -c1-90)"; done
grep -a -i panic vm-$k/serial.log | head -2
