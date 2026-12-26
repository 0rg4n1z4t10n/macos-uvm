# One VM whose shared folder changes its answers while it runs (the numbers in knob): what makes macOS drop a file's old contents,
# a removed name and a replaced file. A second and third VM with other queue sizes: how large a write may be.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; down() { "$B/direct-boot.sh" --stop "vm-$1" > /dev/null 2>&1; }; down v5
rm -rf vt; cp -R "$W/vmm" vt
python3 - vt/hv/src/lib <<'P' || exit 1
import sys
def sub(name, pairs):
    p = sys.argv[1] + "/" + name; s = open(p).read()
    for a, b in pairs:
        assert s.count(a) == 1, a
        s = s.replace(a, b)
    open(p, "w").write(s)
sub("fuse_server.c", [
    ("struct request {\n", """static int knob[6];	/* errno of GETATTR, of OPEN; follow a replaced file; its inode number; a change: 1 no size once, 2 a new inode number, 3 no size until opened */
static void knobs(void) { FILE *f = fopen(getenv("T_KNOB"), "r"); if (f) { if (fscanf(f, "%d %d %d %d %d %d", knob, knob+1, knob+2, knob+3, knob+4, knob+5) < 6) {} fclose(f); } }
struct request {
"""),
    ("	bool found;", "	bool found; ino_t said, more; off_t size; struct timespec mt; int zero;"),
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
	if (e != 0) return (e);
	struct node *n = r->node;
	bool changed = n->type == S_IFREG && n->mt.tv_sec != 0 && (n->size != st.st_size || memcmp(&n->mt, &MTIME(st), sizeof(n->mt)) != 0);
	n->size = st.st_size; n->mt = MTIME(st);
	if (n->said) st.st_ino = n->said;
	if (changed && knob[4] == 2) n->more++;
	if (changed && knob[4] == 1) n->zero = 1;
	if (changed && knob[4] == 3) n->zero = 2;
	st.st_ino += n->more << 33;
	if (n->zero) { st.st_size = 0; if (n->zero == 1) n->zero = 0; }
	e = reply_attr(r, &st);
	((struct attr_out *)(void *)r->scratch->out)->valid = 0; ((struct attr_out *)(void *)r->scratch->out)->nsec = (uint32_t)knob[5] * 1000000;
	return (e);"""),
    ("	bool dir = r->h->opcode == FUSE_OPENDIR;\n", "	bool dir = r->h->opcode == FUSE_OPENDIR;\n	r->node->zero = 0;\n"),
    ("static int\nopen_node(struct fuse_server *fs, struct node *n, int flags, int *fd)\n{", "static int open_node1(struct fuse_server *, struct node *, int, int *);\nstatic int\nopen_node(struct fuse_server *fs, struct node *n, int flags, int *fd)\n{\n	int e = open_node1(fs, n, flags, fd);\n	return (e == ESTALE || e == ENOENT ? knob[1] : e);\n}\nstatic int\nopen_node1(struct fuse_server *fs, struct node *n, int flags, int *fd)\n{"),
    ("	want = 0;\n" if False else "	struct out_header oh = { 0 };\n	struct iovec *head = out;\n", "	struct out_header oh = { 0 };\n	struct iovec *head = out;\n	knobs();\n"),
])
sub("pci_virtio_fs.c", [("#define VTFS_MAXSEGS 512", "#define VTFS_MAXSEGS 4096"), ("vq_qsize = VTFS_RINGSZ;", "vq_qsize = (uint16_t)atoi(getenv(\"T_RING\"));")])
P
make -C vt/hv -j4 > vt.log 2>&1 || { grep -A3 error: vt.log | head -40; exit 1; }
export VMM_CORE=$PWD/vt/hv/build/uvm-vmm-core T_KNOB=$PWD/knob SHARES="share=$PWD/share" UVM_VMM_FS_TRACE=1
echo "2 2 0 0 0 100" > knob
writes='mkdir -p /private/tmp/s; /sbin/mount_virtiofs share /private/tmp/s; cd /private/tmp/s/t && rm -rf ./*; for k in 256 260 320 384 448 500 504 508 512 1000 1024 2048; do dd if=/dev/zero of=w bs=${k}k count=1 2> /dev/null; [ "$(stat -f %z w)" = $((k * 1024)) ] && printf "$k " || printf "($k) "; rm -f w; done; echo'
try() { T_RING=$2 boot $1 "$B/uvm-start" base/disk.img vm-$1 > boot-$1.txt 2>&1; echo "=== queue of $2: writes in KB, () fails"; guest $1 "$writes" 2>&1 | tail -2; }
try r128 128; down r128
try r1024 1024
k=r1024
echo "=== the same steps on the VM's own disk"
guest $k 'cd /private/tmp; mkdir -p own; cd own; echo one > f; ln f hard; echo two >> hard; cat f; exec 5<> none_runs; echo still > none_runs; rm none_runs; cat <&5; exec 6<> open; echo more > open; cat <&6' 2>&1 | tr '\n' '/'; echo
n=0
see() { guest $k "stat -f 'size %z' /private/tmp/s/t/$1 2>&1; cat /private/tmp/s/t/$1 2>&1; cat /private/tmp/s/t/$1 2>&1" | tr '\0' '0' | tr '\n' '/' | sed 's,/private/tmp/s/t/,,g' | cut -c1-110; }
trial() { # TITLE KNOBS
  n=$((n + 1)); echo "$2" > knob; echo "=== $1 ($2)"; local f h; f=a$n h=share/t/a$n
  echo first > $h; echo "  new file:     $(see $f)"
  echo other > $h; echo "  same size:    $(see $f)"
  echo "rather longer" > $h; echo "  longer:       $(see $f)"
  echo s > $h; echo "  shorter:      $(see $f)"
  echo fourth > $h.new; mv $h.new $h; echo "  replaced:     $(see $f)"
  rm $h; echo "  removed:      $(see $f)"; echo "  listed:       $(guest $k "ls /private/tmp/s/t | grep '^$f'" 2>&1)"
  echo again > $h; echo "  made again:   $(see $f)"
}
trial "both ENOENT" "2 2 0 0 0 100"
trial "both ESTALE" "70 70 0 0 0 100"
trial "both EIO" "5 5 0 0 0 100"
trial "follows, old inode number" "2 2 1 0 0 100"
trial "follows, new inode number" "2 2 1 1 0 100"
trial "follows, new inode number, changes too" "2 2 1 1 2 100"
trial "no size once" "2 2 1 1 1 0"
trial "no size until opened" "2 2 1 1 3 0"
echo "=== requests of one change with 'no size once'"; echo "2 2 1 1 1 0" > knob
echo changed > share/t/a7; m=$(grep -ac "fs request" vm-$k/vmm.err); see a7
grep -a "fs request" vm-$k/vmm.err | tail -n +$((m + 1)) | sed 's/uvm-vmm: fs request//' > t.txt; head -40 t.txt
grep -a -i panic vm-$k/serial.log | head -2
