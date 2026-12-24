#!/usr/bin/env python3
"""Which guest pages the kernel writes to for the first time, call by call: touched.py ELF OUT --kernel WORKDIR/kernel

ELF comes from mkboot.py. In emulation, with a breakpoint at each call that --fn's functions make and at --entry's functions.
Leave functions with long loops out of --fn: a breakpoint makes everything on its page very slow. OUT.pkl holds the pages.
Needs numpy, and 4 GB of host memory that nothing else uses."""
import numpy as np
import argparse, bisect, ctypes, json, os, pathlib, re, socket, struct, subprocess, sys, time
p=argparse.ArgumentParser(); p.add_argument("elf"); p.add_argument("out"); p.add_argument("--smp",default="4"); p.add_argument("--mem",type=int,default=4096)
p.add_argument("--kernel",required=True); 
p.add_argument("--fn",default="kernel_bootstrap_thread,bsd_init,bsd_startupearly,mbinit,bsdinit_task")
p.add_argument("--entry",default="vm_page_bootstrap,pmap_startup,pmap_init,load_init_program"); a=p.parse_args()
dsym=a.kernel+".dSYM/Contents/Resources/DWARF/kernel"
syms=sorted((int(x.split()[0],16),x.split()[2][1:]) for x in subprocess.run(["llvm-nm-18",dsym],capture_output=True,text=True).stdout.splitlines() if x[0]=='f')
addrs=[s[0] for s in syms]; byname={n:v for v,n in syms}
def name(x):
    i=bisect.bisect_right(addrs,x)-1
    return syms[i][1]
calls={}
for f in a.fn.split(","):
    if f not in byname: print("no",f); continue
    s=byname[f]; e=addrs[bisect.bisect_right(addrs,s)]
    d=subprocess.run(["llvm-objdump-18","-d","--no-show-raw-insn",f"--start-address={s:#x}",f"--stop-address={e:#x}",a.kernel],capture_output=True,text=True).stdout
    ins=[]
    for l in d.splitlines():
        m=re.match(r"\s*([0-9a-f]{16}):\s+(\S+)\s*(.*)",l)
        if m: ins.append((int(m[1],16),m[2],m[3]))
    calls[s]=(f,"entry",s)
    for i,(x,op,arg) in enumerate(ins):
        if op.startswith("call"):
            m=re.search(r"0x([0-9a-f]+)",arg); t=int(m[1],16) if m and not arg.startswith("*") else 0
            tn=name(t) if t>=addrs[0] else arg
            if "stub" in tn or "chk" in tn: pass
            calls[x]=(f,tn,x)
            if i+1<len(ins): calls.setdefault(ins[i+1][0],(f,"after "+tn,ins[i+1][0]))
for f in a.entry.split(","):
    if f and f in byname: calls[byname[f]]=(f,"fn",byname[f])
    elif f: print("no",f)
port=20000+os.getpid()%20000
libc=ctypes.CDLL(None,use_errno=True)
def pre(): libc.prctl(41,1,0,0,0)
env=dict(os.environ,SMP=a.smp,MEM=str(a.mem),ACCEL="tcg")
q=subprocess.Popen([str(pathlib.Path(__file__).resolve().with_name("qemu.sh")),a.elf,"-serial",f"file:{a.out}.serial","-gdb",f"tcp:127.0.0.1:{port}","-S","-object",f"memory-backend-ram,id=m,size={a.mem}M","-machine","memory-backend=m"],env=env,preexec_fn=pre)
for _ in range(50):
    try: s=socket.create_connection(("127.0.0.1",port)); break
    except OSError: time.sleep(.1)
s.setsockopt(socket.IPPROTO_TCP,socket.TCP_NODELAY,1)
buf=b""
def recv():
    global buf
    while True:
        m=re.search(rb"\$([^#]*)#..",buf)
        if m: buf=buf[m.end():]; s.sendall(b"+"); return m[1].decode("latin1")
        d=s.recv(65536)
        if not d: raise EOFError
        buf+=d
def cmd(c,wait=True):
    b=c.encode(); s.sendall(b"$"+b+b"#%02x"%(sum(b)&255))
    if wait: return recv()
recv_ok=cmd("qSupported"); cmd("?")
def regs():
    r=bytes.fromhex(cmd("g").replace("x","0")); return struct.unpack_from("<17Q",r)
pid=q.pid
# find RAM mapping
size=a.mem<<20
def ram():
    for l in open(f"/proc/{pid}/maps"):
        x,y=[int(v,16) for v in l.split()[0].split("-")]
        if y-x==size: return x
base=ram(); pm=open(f"/proc/{pid}/pagemap","rb",buffering=0); mem=open(f"/proc/{pid}/mem","rb",buffering=0)
import array
zero=None
def touched():
    global zero
    d=bytearray()
    while len(d)<size//4096*8: d+=os.pread(pm.fileno(),size//4096*8-len(d),base//4096*8+len(d))
    v=np.frombuffer(d,dtype=np.uint64); pres=(v>>np.uint64(63))!=0; pf=v&np.uint64((1<<55)-1)
    if zero is None:
        u,c=np.unique(pf[pres],return_counts=True); k=c.argmax()
        if c[k]>1: zero=u[k]
    z=pres&(pf==zero) if zero is not None else np.zeros_like(pres)
    return pres&~z,int(z.sum())
for x in calls: 
    assert cmd(f"Z0,{x:x},1")=="OK"
prev=np.zeros(size//4096,bool); first=np.full(size//4096,-1,np.int32); log=[]; t=time.monotonic(); run=0
import pickle
stopat=None
while True:
    t0=time.monotonic(); r=cmd("c"); run+=time.monotonic()-t0
    if r[0] in "WX": break
    m=re.search(r"thread:([p0-9a-f.]+)",r)
    if m: cmd("Hg"+m[1])
    rg=regs(); pc=rg[16]
    if pc not in calls: print("stop at",hex(pc),name(pc),r[:80]); 
    if pc in calls:
        w,rd=touched(); f,n,x=calls[pc]
        idx=len(log); first[w&~prev]=idx
        prev=w
        log.append((f,n,hex(pc),int(w.sum()),rd,round(run*1000,1),rg[7]))
        cmd(f"z0,{pc:x},1")
        if n=="fn":
            ra=struct.unpack("<Q",bytes.fromhex(cmd(f"m{rg[7]:x},8")))[0]
            if ra not in calls: calls[ra]=(f,"ret "+hex(ra),ra); cmd(f"Z0,{ra:x},1")
        if "load_init_program" in n and n[:3] in("ret","aft"): break
cr=cmd("qRcmd,"+b"info registers".hex())
txt=""
while cr!="OK" and cr:
    if cr[0]=="O": txt+=bytes.fromhex(cr[1:]).decode()
    cr=recv()
cr3=int(re.search(r"CR3=([0-9a-f]+)",txt)[1],16)
# final RAM copy (touched pages only)
pages={}
for i in np.nonzero(prev)[0].tolist():
    mem.seek(base+i*4096); pages[i]=mem.read(4096)
q.kill(); q.wait()
pickle.dump(dict(log=log,first=first,pages=pages,cr3=cr3,mem=a.mem),open(a.out+".pkl","wb"))
p0=0;t1=0
for l in log: print(f"{(l[3]-p0)*4:8} KB {l[5]-t1:8.1f} ms -> {l[0]}: {l[1]}  (total {l[3]*4//1024} MB, read-only {l[4]*4} KB)"); p0=l[3]; t1=l[5]
