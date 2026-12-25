# 011 again: its VM did not start.
# What Apple's driver does when a second request comes while one waits, when it is told that a file went that the host removed or
# replaced, and which answers to its first request let it write more than 480 KB at once.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; tail -5 boot-x.txt vm-x/start.log; pgrep -fl uvm-vmm-core | cut -c1-80; down r1024; for _ in $(seq 50); do pgrep -f uvm-vmm-core > /dev/null || break; sleep 0.1; done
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
    ("	bool dir = r->h->opcode == FUSE_OPENDIR;\n", "	bool dir = r->h->opcode == FUSE_OPENDIR;\n	r->node->zero = 0;\n"),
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
rm -rf share/t; mkdir -p share/t; k=x; M=/private/tmp/s; T=$M/t
dd if=/dev/zero of=share/zero bs=1048576 count=4 2> /dev/null
mark() { m=$(grep -ac "fs request" vm-$k/vmm.err); }
got() { grep -a "fs request" vm-$k/vmm.err | tail -n +$((m + 1)) | sed 's/uvm-vmm: fs request//' | grep -v "^ 17 " > t.txt; head -${1:-20} t.txt; }
echo "2 2 0 0 0 100" > knob
boot $k "$B/uvm-start" base/disk.img vm-$k > boot-$k.txt 2>&1; [ -s vm-$k/ready.json ] || { cat boot-$k.txt vm-$k/start.log; exit 1; }
again() { echo "$2" > knob; echo "=== $1 ($2)"; guest $k "cd /; umount $M 2>&1; mkdir -p $M; /sbin/mount_virtiofs share $M; cd $T; for k in 448 484 488 496 504 512 1024; do dd if=/dev/zero of=w bs=\${k}k count=1 2> /dev/null; [ \$(stat -f %z w) = \$((k * 1024)) ] && printf \"\$k \" || printf \"(\$k) \"; rm -f w; done; echo; dd if=../zero bs=4m of=/dev/null 2>&1 | tail -1" 2>&1; }
again "as it is" "2 2 0 0 0 100 0 0 0 0 0 0 0"
again "at most 64 KB" "2 2 0 0 0 100 65536 0 0 0 0 0 0"
again "at most 4 KB" "2 2 0 0 0 100 4096 0 0 0 0 0 0"
again "speaks 7.36" "2 2 0 0 0 100 0 36 1610612736 0 0 0 0"
again "big writes and pages" "2 2 0 0 0 100 0 0 4194336 32 0 0 0"
again "16 pages, 7.36" "2 2 0 0 0 100 65536 36 1614807072 16 0 0 0"
grep -a "fs init" vm-$k/vmm.err
again "as it is" "2 2 0 0 0 100 0 0 0 0 0 0 0" > /dev/null
echo "=== a second request while one waits"; echo "2 2 0 0 4 100" > knob
echo first > share/t/a; guest $k "cat $T/a"; echo "second" > share/t/a; mark
guest $k "cat $T/a & sleep 0.3; stat -f 'size %z' $T/a; wait; cat $T/a"; got
echo "=== unlink of what the host removed"; echo "2 2 0 0 0 100 0 0 0 0 0 1 0" > knob
rm share/t/a; mark; guest $k "stat -f 'size %z' $T/a; perl -e 'unlink(\$ARGV[0]) or print \"no: \$!\n\"' $T/a; stat -f 'size %z' $T/a; ls $T" 2>&1; got
echo "=== unlink of what the host replaced"; echo one > share/t/b; guest $k "cat $T/b"; echo two2 > share/t/b.new; mv share/t/b.new share/t/b; mark
guest $k "exec 5< $T/b; cat $T/b; perl -e 'unlink(\$ARGV[0]) or print \"no: \$!\n\"' $T/b; cat $T/b" 2>&1; got 30
echo "=== the same while a request waits"; echo "2 2 0 0 0 100 0 0 0 0 0 1 1" > knob
echo one > share/t/c; guest $k "cat $T/c"; rm share/t/c; mark
guest $k "stat -f 'size %z' $T/c & sleep 0.3; perl -e 'unlink(\$ARGV[0]) or print \"no: \$!\n\"' $T/c; wait; stat -f 'size %z' $T/c" 2>&1; got 30
grep -a -i panic vm-$k/serial.log | head -2
