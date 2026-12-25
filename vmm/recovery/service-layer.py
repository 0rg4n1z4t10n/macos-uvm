#!/usr/bin/env python3
"""Make a layer that brings some of Apple's services to a base without them.

  service-layer.py ROOT OUT RECIPE... [--volume NAME]   ROOT is a mounted system, OUT the layer's new folder
  service-layer.py --list
  service-layer.py --try RECIPE                         the recipe's commands as a shell script for the guest

A recipe is services/NAME.json beside this file:
  why    what needs it            needs  other recipes that come along
  jobs   labels of Apple's jobs   own    our files from services/NAME/, @LAYER@ in them becomes the layer's folder; a .plist is a job too
  commands  our files for the command path
  try    [command, pattern its output has to match] or [command, pattern, status]
  cost   what it takes, once measured, and where it was
The layer holds copies of Apple's job files: make it where it's used, don't publish it. The programs are the base's own."""
import argparse, json, pathlib, plistlib, shlex, shutil, sys

HERE = pathlib.Path(__file__).resolve().parent / "services"
FIELDS = {"why", "needs", "jobs", "own", "commands", "try", "cost"}


def recipe(name):
    path = HERE / (name + ".json")
    if not path.is_file():
        sys.exit(f"service-layer: no recipe {name}; there are " + ", ".join(sorted(p.stem for p in HERE.glob("*.json"))))
    r = json.loads(path.read_text())
    if set(r) - FIELDS or not r.get("why"):
        sys.exit(f"service-layer: {path.name}: unknown or missing fields")
    return r


def with_needs(names, seen=()):
    out = []
    for name in names:
        if name in seen:
            sys.exit(f"service-layer: {name} needs itself")
        for n in with_needs(recipe(name).get("needs", []), (*seen, name)) + [name]:
            if n not in out:
                out.append(n)
    return out


def apples_jobs(root):
    jobs = {}
    for folder in ("LaunchDaemons", "LaunchDaemons.uvm-disabled"):
        for path in sorted((root / "System/Library" / folder).glob("*.plist")):
            jobs.setdefault(plistlib.loads(path.read_bytes()).get("Label"), path)
    return jobs


def make(root, out, names, volume):
    names, found = with_needs(names), apples_jobs(root)
    labels = list(dict.fromkeys(label for name in names for label in recipe(name).get("jobs", [])))
    missing = [label for label in labels if label not in found]
    if missing:
        sys.exit("service-layer: the system has no job " + ", ".join(missing))
    commands = [(name, f) for name in names for f in recipe(name).get("commands", [])]
    (out / "jobs").mkdir(parents=True)
    services = []
    for label in labels:
        shutil.copyfile(found[label], out / "jobs" / (label + ".plist"))
        services.append(f"jobs/{label}.plist")
    for name in names:
        for f in recipe(name).get("own", []):
            source = HERE / name / f
            target = out / ("jobs" if f.endswith(".plist") else "bin") / f
            target.parent.mkdir(exist_ok=True)
            target.write_text(source.read_text().replace("@LAYER@", "/Volumes/" + volume))
            shutil.copymode(source, target)
            if f.endswith(".plist"):
                services.append("jobs/" + f)
    for name, f in commands:
        (out / "commands").mkdir(exist_ok=True)
        shutil.copy(HERE / name / f, out / "commands" / f)
    (out / "uvm-layer.json").write_text(json.dumps({"order": 10, "services": services, "path": ["commands"] if commands else []}) + "\n")
    print("\n".join(services + [f"commands/{f}" for _, f in commands]))


def tries(name):
    lines = ["bad=0", "check() { out=$(perl -e 'alarm 30; exec @ARGV' /bin/bash -c \"$1\" 2>&1 < /dev/null); st=$?; "
             "if [ $st = $3 ] && printf '%s\\n' \"$out\" | grep -qE -- \"$2\"; then echo \"ok   $1\"; else echo \"FAIL $1: status $st: $(printf '%s' \"$out\" | tail -c 300 | tr '\\n' ' ')\"; bad=1; fi; }"]
    for t in recipe(name).get("try", []):
        lines.append("check " + " ".join(shlex.quote(str(x)) for x in (*t, 0)[:3]))
    return "\n".join(lines + ["exit $bad"])


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--try", dest="test", metavar="RECIPE")
    ap.add_argument("--volume")
    ap.add_argument("root", nargs="?", type=pathlib.Path)
    ap.add_argument("out", nargs="?", type=pathlib.Path)
    ap.add_argument("recipes", nargs="*")
    a = ap.parse_args()
    if a.list:
        for path in sorted(HERE.glob("*.json")):
            print(f"{path.stem}: {recipe(path.stem)['why']}")
    elif a.test:
        print(tries(a.test))
    elif not a.recipes:
        ap.error("ROOT, OUT and at least one recipe")
    else:
        make(a.root, a.out, a.recipes, a.volume or a.out.name)


if __name__ == "__main__":
    main()
