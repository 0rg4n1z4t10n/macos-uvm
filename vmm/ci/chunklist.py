#!/usr/bin/env python3
"""Check Apple's signature on a recovery image's chunklist and the image against it (the format of OpenCore's macrecovery.py).

Usage: chunklist.py IMAGE CHUNKLIST    prints the image's SHA-256; exits 1 if the signature or a chunk doesn't match.
"""
import hashlib, struct, sys

APPLE_KEY = 0xC3E748CAD9CD384329E10E25A91E43E1A762FF529ADE578C935BDDF9B13F2179D4855E6FC89E9E29CA12517D17DFA1EDCE0BEBF0EA7B461FFE61D94E2BDF72C196F89ACD3536B644064014DAE25A15DB6BB0852ECBD120916318D1CCDEA3C84C92ED743FC176D0BACA920D3FCF3158AFF731F88CE0623182A8ED67E650515F75745909F07D415F55FC15A35654D118C55A462D37A3ACDA08612F3F3F6571761EFCCBCC299AEE99B3A4FD6212CCFFF5EF37A2C334E871191F7E1C31960E010A54E86FA3F62E6D6905E1CD57732410A3EB0C6B4DEFDABE9F59BF1618758C751CD56CEF851D1C0EAA1C558E37AC108DA9089863D20E2E7E4BF475EC66FE6B3EFDCF


def chunks(path):
    data = open(path, "rb").read()
    magic, size, version, method, signing, count, at, sig_at = struct.unpack_from("<4sIBBBxQQQ", data)
    if (magic, size, version, method, at) != (b"CNKL", 0x24, 1, 1, 0x24) or sig_at != at + 0x24 * count or signing != 1:
        raise ValueError("not a chunklist signed by Apple")
    digest = hashlib.sha256(data[:sig_at]).digest()
    padded = int("1" + "f" * 404 + "003031300d060960864801650304020105000420" + "0" * 64, 16) | int.from_bytes(digest, "big")
    if len(data) != sig_at + 256 or pow(int.from_bytes(data[sig_at:], "little"), 0x10001, APPLE_KEY) != padded:
        raise ValueError("Apple's signature doesn't match")
    return [struct.unpack_from("<I32s", data, at + 0x24 * n) for n in range(count)]


def main(image, chunklist):
    whole = hashlib.sha256()
    with open(image, "rb") as f:
        for n, (size, digest) in enumerate(chunks(chunklist)):
            part = f.read(size)
            if len(part) != size or hashlib.sha256(part).digest() != digest:
                raise ValueError("chunk %d doesn't match" % n)
            whole.update(part)
        if f.read(1):
            raise ValueError("the image is longer than its chunklist")
    print(whole.hexdigest())


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__.strip())
    try:
        main(*sys.argv[1:])
    except (OSError, ValueError) as e:
        sys.exit("chunklist: %s" % e)
