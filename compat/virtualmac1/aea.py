"""Reads the system disk of macOS 15 and later images, which Apple encrypts and gives out the key for. The unpacking is the boot test's (arm64-boot-test/src/pieces.c, fetched from its branch)."""
import base64, ctypes, json, pathlib, struct, subprocess
from cryptography.hazmat.primitives import hashes, hmac, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from apfs import lzfse
from images import get

READ = ctypes.CFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_size_t)
CODE = ctypes.CFUNCTYPE(ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t)


def key(head):
    """HPKE in base mode, as Apple wraps the key."""
    fields, r = {}, head[12:]
    while len(r) > 4:
        n, = struct.unpack_from("<I", r)
        if not 4 < n <= len(r):
            break
        k, _, v = r[4:n].partition(b"\0")
        fields[k.decode()], r = v, r[n:]
    url = fields["com.apple.wkms.fcs-key-url"].decode()
    assert url.startswith("https://wkms-public.apple.com/")
    with get(url) as x:
        secret = serialization.load_pem_private_key(x.read(), None)
    j = json.loads(fields["com.apple.wkms.fcs-response"])
    enc, wrapped = base64.b64decode(j["enc-request"]), base64.b64decode(j["wrapped-key"])

    def mac(k, m):
        h = hmac.HMAC(k, hashes.SHA256())
        h.update(m)
        return h.finalize()

    def pull(salt, label, ikm, suite):
        return mac(salt or bytes(32), b"HPKE-v1" + suite + label + ikm)

    def push(prk, label, info, n, suite):
        info, out, t, i = struct.pack(">H", n) + b"HPKE-v1" + suite + label + info, b"", b"", 1
        while len(out) < n:
            t = mac(prk, t + info + bytes([i]))
            out, i = out + t, i + 1
        return out[:n]

    curve = ec.SECP256R1()
    shared = secret.exchange(ec.ECDH(), ec.EllipticCurvePublicKey.from_encoded_point(curve, enc))
    own = secret.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    kem, suite = b"KEM\0\x10", b"HPKE\0\x10\0\1\0\2"
    s = push(pull(b"", b"eae_prk", shared, kem), b"shared_secret", enc + own, 32, kem)
    about = b"\0" + pull(b"", b"psk_id_hash", b"", suite) + pull(b"", b"info_hash", b"", suite)
    s = pull(s, b"secret", b"", suite)
    return AESGCM(push(s, b"key", about, 32, suite)).decrypt(push(s, b"base_nonce", about, 12, suite), wrapped, b"")


def library():
    src = pathlib.Path("/tmp/pieces")
    if not src.exists():
        src.mkdir()
        subprocess.run(f"git fetch -q --depth 1 origin claude/apple-silicon-boot-wmwqgu && git -C $(git rev-parse --show-toplevel) archive FETCH_HEAD arm64-boot-test/src | tar x -C {src}", shell=True, check=True)
    s = f"{src}/arm64-boot-test/src"
    subprocess.run(["cc", "-std=gnu11", "-O2", "-w", "-shared", "-fPIC", "-I", s, "-o", "/tmp/pieces.so", f"{s}/pieces.c", "aes_linux.c", "-lcrypto"], check=True)
    l = ctypes.CDLL("/tmp/pieces.so")
    l.sealed_open.restype, l.sealed_open.argtypes = ctypes.c_void_p, [READ, ctypes.c_void_p, ctypes.c_char_p]
    l.sealed_read.restype, l.sealed_read.argtypes = ctypes.c_bool, [ctypes.c_void_p, ctypes.c_uint64, ctypes.c_char_p, ctypes.c_size_t]
    return l


class Covered:
    """A disk for apfs.Volume behind PART(at, n), whose encrypted archive begins at BASE."""
    parts = [0]

    def __init__(self, part, base):
        start = part(base, 12)
        self.lib = l = library()

        def read(_, at, to, n):
            ctypes.memmove(to, part(base + at, n), n)
            return True

        def unpack(to, size, at, n):
            b = lzfse(ctypes.string_at(at, n), size)
            ctypes.memmove(to, b, min(len(b), size))
            return len(b)

        self.kept = READ(read), CODE(unpack)
        ctypes.c_void_p.in_dll(l, "piece_lzfse").value = ctypes.cast(self.kept[1], ctypes.c_void_p).value
        self.at = l.sealed_open(self.kept[0], None, key(part(base, 12 + struct.unpack_from("<I", start, 8)[0])))
        if not self.at:
            raise ValueError("the archive doesn't open")

    def read(self, at, n):
        out = ctypes.create_string_buffer(n)
        if not self.lib.sealed_read(self.at, at, out, n):
            raise ValueError("a piece of the archive doesn't open")
        return out.raw
