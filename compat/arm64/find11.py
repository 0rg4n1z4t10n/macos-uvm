#!/usr/bin/env python3
"""find11.py VERSION PATTERN: every file of a whole update whose path fits PATTERN, with the part that holds it. Names and sizes only."""
import concurrent.futures, os, re, sys, zipfile
from update11 import whole

whole.OTHERS, whole.SMALL = re.compile("nothing$"), re.compile(r"(?=.*(?:" + sys.argv[2] + "))")


def one(job):
    return job[1].rsplit("/", 1)[-1], [(t[0], t[1], t[6]) for t in whole.unpack(job)[1]]


if __name__ == "__main__":
    url = whole.address(sys.argv[1])
    z = zipfile.ZipFile(whole.cache.Remote(url))
    names = [n for n in z.namelist() if re.search(r"payloadv2/payload\.\d+$", n)]
    with concurrent.futures.ProcessPoolExecutor(os.cpu_count()) as pool:
        for name, found in pool.map(one, [(url, n, "/tmp/none", True, False, False) for n in names]):
            for f in found:
                print(name, *f)
    print("looked through", len(names), "parts")
