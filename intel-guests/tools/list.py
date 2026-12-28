#!/usr/bin/env python3
"""list.py CATALOG...: the packages of Apple's command line tools in its software update catalogs, one line each: date, product, size, digest, address."""
import plistlib, sys

for path in sys.argv[1:]:
    products = plistlib.load(open(path, "rb"))["Products"]
    print("==", path)
    for name, product in sorted(products.items(), key=lambda p: p[1]["PostDate"]):
        packages = [p for p in product.get("Packages", []) if "CLTools" in p["URL"]]
        for p in packages:
            print(product["PostDate"].date(), name, p["Size"], p.get("Digest", "-"), p["URL"])
