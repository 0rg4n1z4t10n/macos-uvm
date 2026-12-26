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


def main():
    files = parts.entries()
    for one in parts.plistlib.loads(parts.read(files["BuildManifest.plist"]))["BuildIdentities"]:
        if "vma2" in one["Info"].get("DeviceClass", "") and sys.argv[1] in one["Manifest"]:
            way, packed, _, offset = files[one["Manifest"][sys.argv[1]]["Info"]["Path"]]
            break
    n, extra = struct.unpack("<HH", parts.get(parts.IMAGE, offset + 26, 4))
    base = offset + 30 + n + extra
    a = Sealed(lambda at, size: parts.get(parts.IMAGE, base + at, size))
    print("size %.1f GB, packed %.1f, segments of %d, %d to a cluster, compression %s, checksum %s, profile %s" % (
        a.size / 1e9, a.packed / 1e9, a.segment, a.count, a.way, a.sum, a.profile.hex()))


if __name__ == "__main__":
    main()
