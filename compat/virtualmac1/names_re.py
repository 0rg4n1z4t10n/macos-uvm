"""Names of a virtual Mac in any bytes, as ASCII or UTF-16, with the text around them."""
import re

NEEDLES = ["vma1", "vma2", "vmaap", "vmamacos", "vmapple", "virtualmac", "avpbooter", "avpsep", "applevirtualplatform", "vmac300", "vmac200", "vmac100", "vmm-x86", "vmm-arm"]
PLAIN = re.compile("|".join(NEEDLES).encode())
WIDE = re.compile(b"|".join(n.encode("utf-16-le").replace(b"-", b"\\-") for n in NEEDLES))


def names(b):
    out, low = set(), b.lower()
    for m in PLAIN.finditer(low):
        s, e = m.span()
        while s and 32 <= b[s - 1] < 127 and m.end() - s < 120:
            s -= 1
        while e < len(b) and 32 <= b[e] < 127 and e - m.start() < 120:
            e += 1
        out.add(b[s:e].decode().strip())
    for m in WIDE.finditer(low):
        s, e = m.span()
        while s > 1 and 32 <= b[s - 2] < 127 and not b[s - 1] and m.end() - s < 240:
            s -= 2
        while e + 1 < len(b) and 32 <= b[e] < 127 and not b[e + 1] and e - m.start() < 240:
            e += 2
        out.add("UTF-16: " + b[s:e:2].decode())
    return {n for n in out if len(n) < 9 or not re.fullmatch(r"[A-Za-z0-9+/=]{40,}", n)}
