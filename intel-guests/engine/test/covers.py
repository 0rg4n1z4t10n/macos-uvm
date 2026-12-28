#!/usr/bin/env python3
"""covers.py PROGRAM FILE...: which instructions in the 64-bit Intel code of Mach-O files neither the engine nor our
interpreter knows. FILE can hold several, as a prelinked kernel or a disk does; EVERY=N takes one of N of them. PROGRAM
is what runs covers, in quotes if it has arguments. Prints instructions' names with how many there are, and nothing else of the files."""
import collections, mmap, os, re, signal, struct, subprocess, sys, tempfile


def code(data, every):
    n = 0
    at = data.find(b'\xcf\xfa\xed\xfe\x07\x00\x00\x01')
    while at >= 0:
        ncmds, size = struct.unpack_from('<II', data, at + 16)
        p = at + 32
        n += 1
        if n % every == 0 and ncmds < 1000 and p + size <= len(data):
            for _ in range(ncmds):
                if p + 8 > at + 32 + size:
                    break
                cmd, length = struct.unpack_from('<II', data, p)
                if length < 8 or p + length > at + 32 + size:
                    break
                if cmd == 0x19:
                    text = data[p + 8:p + 24].rstrip(b'\0') == b'__TEXT'
                    base = struct.unpack_from('<Q', data, p + 24)[0]
                    for s in range(p + 72, p + length, 80):
                        address, bytes_, offset = struct.unpack_from('<QQI', data, s + 32)
                        if text:
                            offset = address - base
                        flags = struct.unpack_from('<I', data, s + 64)[0]
                        if flags & 0x80000000 and offset and at + offset + bytes_ <= len(data):
                            yield data[at + offset:at + offset + bytes_]
                p += length
        at = data.find(b'\xcf\xfa\xed\xfe\x07\x00\x00\x01', at + 32)


def instructions(section):
    with tempfile.NamedTemporaryFile() as f:
        f.write(section)
        f.flush()
        p = subprocess.Popen(['objdump', '-D', '-w', '-z', '-b', 'binary', '-m', 'i386:x86-64', f.name], stdout=subprocess.PIPE, text=True)
        for line in p.stdout:
            part = line.rstrip('\n').split('\t')
            if len(part) == 3 and '(bad)' not in part[2]:
                yield part[1].replace(' ', ''), part[2].split('#')[0].strip()
        p.wait()


def main():
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    program, files = sys.argv[1].split(), sys.argv[2:]
    count = collections.Counter()
    total = sections = 0
    for name in files:
        with open(name, 'rb') as f:
            data = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
        for section in code(data, int(os.environ.get('EVERY', 1))):
            sections += 1
            for pair in instructions(section):
                count[pair] += 1
                total += 1
    out = subprocess.run(program, input=''.join(f'{b} {b} {t}\n' for b, t in count), stdout=subprocess.PIPE, text=True, check=True).stdout
    found = collections.Counter()
    for line in out.splitlines():
        what, reason, bytes_, text = re.fullmatch(r'(\w+) \((.*)\) (\w+) (.*)', line).groups()
        words = [w for w in text.split() if w not in ('rep', 'repz', 'repnz', 'lock', 'data16', 'cs', 'ds', 'es', 'ss', 'fs', 'gs')]
        found[what, words[0] if words else text, reason] += count[bytes_, text]
    print(f'{total} instructions, {len(count)} different, in {sections} sections')
    for (what, name, reason), n in sorted(found.items(), key=lambda i: (i[0][0] != 'missing', -i[1])):
        print(f'{what:12}{n:8}  {name}  ({reason})')


main()
