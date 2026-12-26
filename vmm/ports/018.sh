# 017 with new files for each answer.
# answer to CREATE and LINK change that?
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; export VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core; down g; for _ in $(seq 50); do pgrep -f uvm-vmm-core > /dev/null || break; sleep 0.1; done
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
    ("	e->generation = 0;\n", "	e->generation = knob[10] == 2 ? st->st_ino : (uint64_t)knob[10];\n"),
    ("	oh.unique = r.h->unique;\n", "	oh.unique = r.h->unique;\n	if (knob[8] && r.h->opcode == FUSE_CREATE) oh.error = -knob[8];\n"),
    ("	oh.error = -linux_errno(e);\n", "	oh.error = -linux_errno(e);\n	if (e != 0 && e == knob[14]) oh.error = knob[15];\n"),
    ("static int\nopen_node(struct fuse_server *fs, struct node *n, int flags, int *fd)\n{", "static int open_node1(struct fuse_server *, struct node *, int, int *);\nstatic int\nopen_node(struct fuse_server *fs, struct node *n, int flags, int *fd)\n{\n	int e = open_node1(fs, n, flags, fd);\n	return (e == ESTALE || e == ENOENT ? knob[1] : e);\n}\nstatic int\nopen_node1(struct fuse_server *fs, struct node *n, int flags, int *fd)\n{"),
    ("	want = 0;\n" if False else "	struct out_header oh = { 0 };\n	struct iovec *head = out;\n", "	struct out_header oh = { 0 };\n	struct iovec *head = out;\n	knobs();\n"),
    ("	case FUSE_UNLINK:", "	case FUSE_UNLINK: /**/"),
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
rm -rf share/t; mkdir -p share/t; k=g; M=/private/tmp/s; T=$M/t
export T_RING=512; echo "2 2 0 0 0 100 0 0 0 0 0 0 0 0 0 0" > knob
boot $k "$B/uvm-start" base/disk.img vm-$k > boot-$k.txt 2>&1; [ -s vm-$k/ready.json ] || { cat boot-$k.txt; exit 1; }
cat > two.sh <<'C'
cd /; umount /private/tmp/s 2> /dev/null; mkdir -p /private/tmp/s; /sbin/mount_virtiofs share /private/tmp/s; cd /private/tmp/s/t; ls -a | tr '\\n' ' '
show() { echo "$1: $(tr '\0\n' '0/')"; }
echo one > f; ln f hard; echo two >> hard; cat f | show "two names (one/two)"
exec 5<> none_runs; echo still > none_runs; cat <&5 | show "made, then written by name (still)"; exec 5>&-
(echo a; sleep 0.2; echo b; sleep 0.2; echo c) > log & sleep 0.1; cat log | show "a log (a)"; sleep 0.2; cat log | show "a log (a/b)"; wait; cat log | show "a log (a/b/c)"
exec 6<> old; exec 6>&-; exec 6<> old; echo more > old; cat <&6 | show "opened, then written by name (more)"; exec 6>&-
echo x > new; echo y >> new; cat new | show "appended (x/y)"; mv new newer; cat newer | show "renamed (x/y)"; stat -f "links %l" f
C
try() { echo "$2" > knob; rm -rf share/t; mkdir -p share/t; echo "=== $1"; guest $k "$(cat two.sh)" 2>&1; }
try "as it is" "2 2 0 0 0 100 0 0 0 0 0 0 0 0 0 0"
try "generation 1" "2 2 0 0 0 100 0 0 0 0 1 0 0 0 0 0"
try "generation is the inode number" "2 2 0 0 0 100 0 0 0 0 2 0 0 0 0 0"
try "no CREATE" "2 2 0 0 0 100 0 0 38 0 0 0 0 0 0 0"
try "no CREATE, generation 1" "2 2 0 0 0 100 0 0 38 0 1 0 0 0 0 0"
grep -a "fs request" vm-$k/vmm.err | sed "s/uvm-vmm: fs request//" | grep -v "^ 17 " | grep -a -A24 "\"none_runs\"" | tail -30
echo "=== on the VM's own disk"; guest $k "$(sed -e '1s,.*,mkdir -p /private/tmp/own; cd /private/tmp/own; rm -rf ./*,' two.sh)" 2>&1
grep -a -i panic vm-$k/serial.log | head -2
