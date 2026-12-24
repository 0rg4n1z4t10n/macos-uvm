"""config_defines.py <xnu> <configuration>: prints the -D flags XNU's config step makes for x86_64."""
import re
import sys

xnu, configuration = sys.argv[1:3]
master = open(f"{xnu}/config/MASTER").read()
machine = open(f"{xnu}/config/MASTER.x86_64").read()

groups = {}
for name, words in re.findall(r"^#\s+([A-Z_]+)\s*=\s*\[([^\]]*)\]", machine, re.M):
    groups[name] = words.split()


def expand(name):
    for word in groups.get(name, []):
        if word in groups and word.isupper():
            yield from expand(word)
        else:
            yield word


selected = set(expand(configuration))
defines = {}
for line in (master + machine).splitlines():
    m = re.match(r"^\s*options\s+([A-Za-z0-9_]+)(?:=(\"[^\"]*\"|\S+))?\s*(.*)$", line)
    if not m:
        continue
    name, value, rest = m.groups()
    tag = re.search(r"<([^>]*)>", rest)
    if tag:
        tags = [t.strip() for t in tag.group(1).split(",") if t.strip()]
        needed_off = [t[1:] for t in tags if t.startswith("!")]
        wanted = [t for t in tags if not t.startswith("!")]
        if any(t in selected for t in needed_off):
            continue
        if wanted and not any(t in selected for t in wanted):
            continue
    elif "$" in rest:
        continue
    defines[name] = (value or "1").strip('"')
for name, value in sorted(defines.items()):
    print(f"-D{name}={value}")
