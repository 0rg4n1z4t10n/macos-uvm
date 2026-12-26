#!/usr/bin/env python3
"""pieces.py PART [PATH...]: reads single files out of an encrypted part of Apple's restore image, over the network, without fetching the whole part."""
import base64
import collections
import hashlib
import hmac
import json
import struct
import sys
import urllib.request

import importlib.util
import pathlib

spec = importlib.util.spec_from_file_location("parts", pathlib.Path(__file__).with_name("apple-parts.py"))
parts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(parts)


def hkdf(key, salt, info, size):
    first, out, last = hmac.new(salt or b"\0" * 32, key, hashlib.sha256).digest(), b"", b""
    while len(out) < size:
        last = hmac.new(first, last + info + bytes([len(out) // 32 + 1]), hashlib.sha256).digest()
        out += last
    return out[:size]


def unwrap(pem, request, wrapped):
    """HPKE, RFC 9180: P-256, HKDF-SHA256, AES-256-GCM, no info."""
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    private = serialization.load_pem_private_key(pem, None)
    other = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), request)
    mine = private.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)

    def extract(suite, salt, label, key):
        return hmac.new(salt or b"\0" * 32, b"HPKE-v1" + suite + label + key, hashlib.sha256).digest()

    def expand(suite, key, label, info, size):
        info, out, last = struct.pack(">H", size) + b"HPKE-v1" + suite + label + info, b"", b""
        while len(out) < size:
            last = hmac.new(key, last + info + bytes([len(out) // 32 + 1]), hashlib.sha256).digest()
            out += last
        return out[:size]

    kem, whole = b"KEM\0\x10", b"HPKE\0\x10\0\x01\0\x02"
    shared = expand(kem, extract(kem, b"", b"eae_prk", private.exchange(ec.ECDH(), other)), b"shared_secret", request + mine, 32)
    context = b"\0" + extract(whole, b"", b"psk_id_hash", b"") + extract(whole, b"", b"info_hash", b"")
    secret = extract(whole, shared, b"secret", b"")
    return AESGCM(expand(whole, secret, b"key", context, 32)).decrypt(expand(whole, secret, b"base_nonce", context, 12), wrapped, b"")


def ctr(key, iv, data):
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
    return Cipher(algorithms.AES(key), modes.CTR(iv)).decryptor().update(data)


class Sealed:
    """An AEA archive: clusters of segments, each with a key of its own, so any place can be read by itself."""

    def __init__(self, read):
        self.read, start = read, read(0, 12)
        assert start[:4] == b"AEA1", start
        self.profile, size = start[4:8], struct.unpack("<I", start[8:])[0]
        about, fields, p = read(12, size), {}, 0
        while p < size:
            n = struct.unpack("<I", about[p:p + 4])[0]
            name, value = about[p + 4:p + n].split(b"\0", 1)
            fields[name.decode()] = value
            p += n
        sealed = json.loads(fields["com.apple.wkms.fcs-response"])
        url = fields["com.apple.wkms.fcs-key-url"].decode()
        assert url.startswith("https://wkms-public.apple.com/")
        key = unwrap(urllib.request.urlopen(url, timeout=30).read(), base64.b64decode(sealed["enc-request"]), base64.b64decode(sealed["wrapped-key"]))
        head = read(12 + size, 32 + 32 + 48 + 32)
        self.main = hkdf(key, head[:32], b"AEA_AMK" + self.profile, 32)
        keys = hkdf(self.main, b"", b"AEA_RHEK", 80)
        root = ctr(keys[32:64], keys[64:], head[64:112])
        self.size, self.packed, self.segment, self.count, self.way, self.sum = struct.unpack("<QQII2c", root[:26])
        self.first = 12 + size + 32 + 32 + 48 + 32
        assert not any(root[26:]), "the header's key doesn't fit"
        self.clusters, self.done = [self.first], collections.OrderedDict()

    def cluster(self, n):
        """Where cluster N starts, the sizes of its segments, and its key."""
        each = 8 + 32
        while True:
            c = len(self.clusters) - 1
            if isinstance(self.clusters[c], tuple):
                break
            at, key = self.clusters[c], hkdf(self.main, b"", b"AEA_CK" + struct.pack("<I", c), 32)
            keys = hkdf(key, b"", b"AEA_CHEK", 80)
            table = ctr(keys[32:64], keys[64:], self.read(at, each * self.count))
            sizes = [struct.unpack("<II", table[k * 8:k * 8 + 8]) for k in range(self.count)]
            if sum(s[0] for s in sizes) != min(self.size - c * self.count * self.segment, self.count * self.segment):
                sizes = [struct.unpack("<II", table[k * each:k * each + 8]) for k in range(self.count)]
            assert sum(s[0] for s in sizes) == min(self.size - c * self.count * self.segment, self.count * self.segment), sizes[:3]
            data = at + each * self.count + 32 + 32 * self.count
            self.clusters[c] = (data, sizes, key)
            if (c + 1) * self.count * self.segment < self.size and c < n:
                self.clusters.append(data + sum(s[1] for s in sizes))
            else:
                break
        if n >= len(self.clusters):
            last = self.clusters[-1]
            self.clusters.append(last[0] + sum(s[1] for s in last[1]))
            return self.cluster(n)
        return self.clusters[n]

    def part(self, n):
        if n not in self.done:
            import liblzfse
            data, sizes, key = self.cluster(n // self.count)
            k = n % self.count
            keys = hkdf(key, b"", b"AEA_SK" + struct.pack("<I", k), 80)
            out = ctr(keys[32:64], keys[64:], self.read(data + sum(s[1] for s in sizes[:k]), sizes[k][1]))
            self.done[n] = out if sizes[k][0] == sizes[k][1] else liblzfse.decompress(out)
            assert len(self.done[n]) == sizes[k][0]
            if len(self.done) > 200:
                self.done.popitem(last=False)
        return self.done[n]

    def at(self, at, size):
        out = b""
        while size:
            some = self.part(at // self.segment)[at % self.segment:][:size]
            out, at, size = out + some, at + len(some), size - len(some)
        return out


class Volume:
    """The first volume of an APFS container, after Apple's file system reference."""

    def __init__(self, read):
        self.read, self.size, self.nodes = read, 4096, {}
        first = read(0, 4096)
        assert first[32:36] == b"NXSB", first[:64]
        self.size = struct.unpack("<I", first[36:40])[0]
        blocks, base = struct.unpack("<I", first[104:108])[0] & 0x7FFFFFFF, struct.unpack("<Q", first[112:120])[0]
        newest = max([first] + [b for b in map(self.block, range(base, base + blocks)) if b[32:36] == b"NXSB"], key=lambda b: b[16:24][::-1])
        omap = self.map(struct.unpack("<Q", newest[160:168])[0])
        volume = self.block(omap(struct.unpack("<Q", newest[184:192])[0]))
        assert volume[32:36] == b"APSB"
        self.features, kind = struct.unpack("<Q", volume[56:64])[0], struct.unpack("<I", volume[116:120])[0]
        self.root = struct.unpack("<Q", volume[136:144])[0]
        inner = self.map(struct.unpack("<Q", volume[128:136])[0]) if struct.unpack("<Q", volume[128:136])[0] else None
        self.where = (lambda oid: oid) if kind & 0x40000000 else inner
        self.name = volume[704:960].split(b"\0")[0].decode()
        self.pieces, piece_kind = struct.unpack("<QI", volume[1032:1044])
        self.piece_where = (lambda oid: oid) if piece_kind & 0x40000000 else inner
        self.files = struct.unpack("<Q", volume[184:192])[0]

    def block(self, n):
        return self.read(n * self.size, self.size)

    def map(self, at):
        tree = struct.unpack("<Q", self.block(at)[48:56])[0]

        def find(oid):
            best = None
            for key, value in self.scan(tree, lambda x: x, lambda k: struct.unpack("<Q", k[:8])[0], oid):
                best = struct.unpack("<Q", value[8:16])[0]
            assert best is not None, oid
            return best
        return find

    def node(self, at):
        if at not in self.nodes:
            b = self.block(at)
            flags, level, count, off, size = struct.unpack("<HHIHH", b[32:44])
            keys, end, out = 56 + off + size, self.size - (40 if flags & 1 else 0), []
            for i in range(count):
                if flags & 4:
                    k, v = struct.unpack("<HH", b[56 + off + 4 * i:60 + off + 4 * i])
                    out.append((b[keys + k:keys + k + 16], b[end - v:end] if v != 0xFFFF else b""))
                else:
                    k, kn, v, vn = struct.unpack("<HHHH", b[56 + off + 8 * i:64 + off + 8 * i])
                    out.append((b[keys + k:keys + k + kn], b[end - v:end - v + vn]))
            self.nodes[at] = level, out
        return self.nodes[at]

    def scan(self, at, where, rank, want):
        """All entries of a tree with the rank WANT, in order."""
        level, entries = self.node(at)
        if not level:
            yield from ((k, v) for k, v in entries if rank(k) == want)
            return
        for i, (k, v) in enumerate(entries):
            if rank(k) > want:
                break
            if i + 1 == len(entries) or rank(entries[i + 1][0]) >= want:
                yield from self.scan(where(struct.unpack("<Q", v[:8])[0]), where, rank, want)

    def records(self, id, kind):
        def rank(k):
            n = struct.unpack("<Q", k[:8])[0]
            return (n & (1 << 60) - 1, n >> 60)
        return self.scan(self.where(self.root), self.where, rank, (id, kind))

    def names(self, id):
        for k, v in self.records(id, 9):
            size = struct.unpack("<I", k[8:12])[0] & 1023
            yield k[12:12 + size].rstrip(b"\0").decode(), struct.unpack("<Q", v[:8])[0], struct.unpack("<H", v[16:18])[0] & 15

    def find(self, path):
        id = 2
        for part in path.strip("/").split("/"):
            id = next((i for n, i, _ in self.names(id) if n == part), None) if part else id
            if id is None:
                return None
        return id

    def inode(self, id):
        value = next(v for _, v in self.records(id, 3))
        out = {"stream": struct.unpack("<Q", value[8:16])[0], "flags": struct.unpack("<I", value[68:72])[0], "mode": struct.unpack("<H", value[80:82])[0], "size": 0}
        count, p = struct.unpack("<H", value[92:94])[0], 96
        data = p + 4 * count
        for i in range(count):
            kind, _, size = struct.unpack("<BBH", value[p + 4 * i:p + 4 * i + 4])
            if kind == 8:
                out["size"] = struct.unpack("<Q", value[data:data + 8])[0]
            data += size + 7 & ~7
        return out

    def extents(self, stream):
        if self.pieces:
            for k, v in self.scan(self.piece_where(self.pieces), self.piece_where, lambda k: struct.unpack("<Q", k[:8])[0], stream):
                yield struct.unpack("<Q", k[8:16])[0], struct.unpack("<Q", v[:8])[0] & (1 << 56) - 1, struct.unpack("<Q", v[8:16])[0]
        else:
            for k, v in self.records(stream, 8):
                yield struct.unpack("<Q", k[8:16])[0], struct.unpack("<Q", v[:8])[0] & (1 << 56) - 1, struct.unpack("<Q", v[8:16])[0]

    def stream(self, id, size):
        out = bytearray(size)
        for at, n, block in self.extents(id):
            n = min(n, size - at)
            if block and n > 0:
                out[at:at + n] = self.read(block * self.size, n)
        return bytes(out)

    def attribute(self, id, name):
        for k, v in self.records(id, 4):
            if k[10:].rstrip(b"\0").decode() == name:
                flags, size = struct.unpack("<HH", v[:4])
                if flags & 1:
                    return self.stream(*struct.unpack("<QQ", v[4:20]))
                return v[4:4 + size]
        return None

    def content(self, id):
        node = self.inode(id)
        if not node["flags"] & 0x20:
            return self.stream(node["stream"], node["size"])
        import liblzfse
        about = self.attribute(id, "com.apple.decmpfs")
        kind, size = struct.unpack("<IQ", about[4:16])
        if kind in (3, 7, 9, 11):
            data, table = about[16:], [(0, len(about) - 16)]
        else:
            data = self.attribute(id, "com.apple.ResourceFork")
            if kind == 4:
                base = struct.unpack(">I", data[:4])[0] + 4
                count = struct.unpack("<I", data[base:base + 4])[0]
                table = [(base + o, n) for o, n in struct.iter_unpack("<II", data[base + 4:base + 4 + 8 * count])]
            else:
                offsets = struct.unpack("<%dI" % (struct.unpack("<I", data[:4])[0] // 4), data[:struct.unpack("<I", data[:4])[0]])
                table = [(a, b - a) for a, b in zip(offsets, offsets[1:])]
        out = b""
        for at, n in table:
            piece, want = data[at:at + n], min(65536, size - len(out))
            if n == want + 1 or kind in (9, 10):
                out += piece[-want:]
            elif kind in (3, 4):
                out += parts.zlib.decompress(piece)
            elif kind in (7, 8):
                try:
                    out += liblzfse.decompress(b"bvxn" + struct.pack("<II", want, n) + piece + b"bvx$")
                except liblzfse.error:
                    raise ValueError("size %d, table %s of %d, data %d, first %s, last %s" % (size, table[:3], len(table), len(data), piece[:1].hex(), piece[-10:].hex()))
            elif kind in (11, 12):
                out += liblzfse.decompress(piece)
            else:
                raise ValueError("compression %d" % kind)
        assert len(out) == size, (len(out), size)
        return out


def weigh(v, id):
    """Files and bytes below a folder."""
    node = v.inode(id)
    if node["mode"] >> 12 != 4:
        size = node["size"]
        if node["flags"] & 0x20:
            size = struct.unpack("<Q", v.attribute(id, "com.apple.decmpfs")[8:16])[0]
        return 1, size
    files = size = 0
    for _, below, kind in v.names(id):
        if kind in (4, 8):
            more = weigh(v, below)
            files, size = files + more[0], size + more[1]
    return files, size


def open_part(name):
    files = parts.entries()
    for one in parts.plistlib.loads(parts.read(files["BuildManifest.plist"]))["BuildIdentities"]:
        if "vma2" in one["Info"].get("DeviceClass", "") and name in one["Manifest"]:
            _, _, _, offset = files[one["Manifest"][name]["Info"]["Path"]]
            break
    n, extra = struct.unpack("<HH", parts.get(parts.IMAGE, offset + 26, 4))
    base = offset + 30 + n + extra
    return Sealed(lambda at, size: count(parts.get(parts.IMAGE, base + at, size)))


fetched = [0, 0]


def count(data):
    fetched[0] += 1
    fetched[1] += len(data)
    return data


def main():
    a = open_part(sys.argv[1])
    print("size %.1f GB, packed %.1f, segments of %d, %d to a cluster, compression %s, checksum %s" % (a.size / 1e9, a.packed / 1e9, a.segment, a.count, a.way, a.sum))
    v = Volume(a.at)
    print("volume %s, %d files, features %#x, pieces %d" % (v.name, v.files, v.features, v.pieces))
    for path in sys.argv[2:]:
        whole = path.startswith("+")
        path = path.lstrip("+")
        id = v.find(path)
        if not id:
            print("missing", path)
            continue
        node = v.inode(id)
        if whole:
            files, size = weigh(v, id)
            print("%9.2f MB  %6d files  %s" % (size / 1e6, files, path))
        elif node["mode"] >> 12 == 4:
            for name, _, kind in v.names(id):
                print("  %2d  %s/%s" % (kind, path.rstrip("/"), name))
        else:
            data = v.content(id)
            print("%9d  %s  %s%s" % (len(data), path, data[:4].hex(), ", compressed" if node["flags"] & 0x20 else ""))
        print("   so far %d requests, %.1f MB" % (fetched[0], fetched[1] / 1e6))


if __name__ == "__main__":
    main()
