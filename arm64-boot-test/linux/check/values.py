#!/usr/bin/env python3
"""values.py INCLUDE: a program for a Mac that compares the constants of our declarations with Apple's."""
import pathlib
import re
import sys

print("#import <AppKit/AppKit.h>\n#import <Metal/Metal.h>\n#import <IOSurface/IOSurface.h>\n#import <Hypervisor/Hypervisor.h>\n#include <CommonCrypto/CommonCrypto.h>\n#include <compression.h>\n"
      "int main(void) {\n    int all = 0, wrong = 0;")
for path in sorted(pathlib.Path(sys.argv[1]).rglob("*.h")):
    for body in re.findall(r"enum[^{;()]*\{(.*?)\}", re.sub(r"/\*.*?\*/", "", path.read_text(), flags=re.S), re.S):
        for name, value in re.findall(r"(\w+)\s*=\s*([^,]+)", body):
            if re.search(r"[A-Za-z_]{2,}(?<!0x)", value) and not value.strip().startswith("0x"):
                continue
            print('    all++; if ((long long)(%s) != (long long)(%s)) wrong++, printf("%s is %%lld, not %s\\n", (long long)(%s));' % (name, value.strip(), name, value.strip(), name))
print('    printf("%d compared, %d wrong\\n", all, wrong);\n    return wrong != 0;\n}')
