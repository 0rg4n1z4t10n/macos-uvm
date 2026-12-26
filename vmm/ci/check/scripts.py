#!/usr/bin/env python3
"""Check shell, Python, Perl, YAML and plist files without running them.

scripts.py [--live | --all] TREE FILE...   prints "path:line: problem" lines; exits 1 if any.
Lines that start with "note:" are advice and don't count as problems.
With --live only what is certain counts: syntax errors (vmm/ci/live.sh uses this on the Mac).
With --all, files missing from numbered live scripts are advice: most of those have run already.
"""
import ast
import concurrent.futures
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import warnings

try:
    import yaml
except ImportError:
    yaml = None
try:
    from pyflakes import checker, messages
    UNDEFINED = (messages.UndefinedName, messages.UndefinedLocal, messages.ReturnOutsideFunction)
except ImportError:
    checker = None

SUFFIX = {".sh": "sh", ".bash": "sh", ".py": "py", ".pl": "pl", ".yml": "yaml", ".yaml": "yaml",
          ".plist": "plist", ".entitlements": "plist"}
INTERPRETER = re.compile(r"^#!\s*\S*?(?:env\s+)?(bash|sh|python3?|perl)\b")
KIND = {"bash": "sh", "sh": "sh", "python": "py", "python3": "py", "perl": "pl"}
HEREDOC = re.compile(r"(?<![<\d(])<<(-?)\s*(['\"\\]?)([A-Za-z_]\w*)\2?")
GUEST = re.compile(r"(?:\bvmsh(?:\.py\"?)?|\bgsh\.py\"?|\$g)\s(?:[^'\"\n;|&]|\"[^\"\n]*\")*?'([^']*)'(?!['\\\w\"$])")
BUILT = re.compile(r"(^|/)(build|out|dist|osx-kvm|fw|node_modules)(/|$)")

# bash 3.2 is what macOS has.
NEWER_BASH = [
    (re.compile(r"\b(?:declare|local|typeset)\s+-[a-z]*[An]"), "declare -A and -n need bash 4"),
    (re.compile(r"(?:^|[;&|(]\s*|\bdo\s+|\bthen\s+)(?:mapfile|readarray|coproc)\b"), "mapfile, readarray and coproc need bash 4"),
    (re.compile(r"\$\{[A-Za-z_]\w*(?:\[[^]]*\])?(?:,,?|\^\^?|@[A-Z])\}"), "${x,,}, ${x^^} and ${x@Q} need bash 4"),
    (re.compile(r"&>>|\|&(?!&)"), "&>> and |& need bash 4"),
    (re.compile(r"\bwait\s+-n\b"), "wait -n needs bash 4.3"),
    (re.compile(r"\$\{?EPOCH(?:SECONDS|REALTIME)\b"), "EPOCHSECONDS and EPOCHREALTIME need bash 5"),
]
COMMAND = r"(?:^|[;&|(`]\s*|\$\(\s*|\b(?:do|then|else|sudo|time|env|if|while|until|!)\s+)"
NOT_ON_MACOS = [
    (re.compile(COMMAND + r"(timeout|nproc|setsid|tac|ldd|free|lsblk|apt-get|systemctl|unshare)(?=\s|$|\))"), "macOS has no {}"),
    (re.compile(COMMAND + r"(sed\s+(?:-E\s+)?-i(?=\s+(?!''|\"\"|\.)))"), "macOS's sed wants a suffix: sed -i ''"),
    (re.compile(COMMAND + r"(stat\s+-c|grep\s+-[A-Za-z]*P[A-Za-z]*\b|date\s+(?:-d\b|--date)|head\s+-n?\s*-\d|base64\s+-w|find\s+[^|;]*\s-printf|xargs\s+-d)"), "GNU-only: {}"),
]
LINUX_ONLY = ("vmm/ci/check", "vmm/firmware/", "vmm/opencore/", "vmm/hv/", "vmm/kvm/", "vmm/kernel/linux/", "runner/test/", "compat/")


class Checks:
    def __init__(self, tree, files, live, whole):
        self.tree, self.files, self.live, self.whole = tree, files, live, whole
        listed = git(tree, "ls-files", "-s")
        if listed is None:
            self.tracked = {os.path.relpath(os.path.join(d, f), tree): None
                            for d, _, fs in os.walk(tree) for f in fs}
        else:
            self.tracked = {l.split("\t", 1)[1]: l.split()[0] for l in listed.splitlines()}
        self.folders = {""}
        for name in self.tracked:
            parts = name.split("/")
            self.folders.update("/".join(parts[:i]) for i in range(1, len(parts)))

    def file(self, name):
        path = os.path.join(self.tree, name)
        if not os.path.isfile(path) or os.path.islink(path):
            return []
        with open(path, errors="replace") as f:
            text = f.read()
        kind = SUFFIX.get(os.path.splitext(name)[1]) or by_interpreter(text)
        found = getattr(self, "check_" + kind)(name, text) if kind else []
        return [f"{name}:{line}: {what}" if not what.startswith("note:") else f"note: {name}:{line}: {what[5:].strip()}"
                for line, what in found]

    def check_py(self, name, text, first=1):
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                tree = ast.parse(text)
                compile(text, name, "exec", dont_inherit=True)
        except (SyntaxError, ValueError) as e:
            return [((getattr(e, "lineno", None) or 1) + first - 1, f"Python: {getattr(e, 'msg', None) or e}")]
        if not checker or self.live:
            return []
        return [(m.lineno + first - 1, "Python: " + m.message % m.message_args)
                for m in checker.Checker(tree, name).messages if isinstance(m, UNDEFINED)]

    def check_pl(self, name, text, first=1):
        with tempfile.NamedTemporaryFile("w", suffix=".pl") as f:
            f.write(text)
            f.flush()
            r = run(["perl", "-c", f.name])
        if r.returncode == 0:
            return []
        m = re.search(r"^(.*) at \S+ line (\d+)", r.stderr, re.M)
        return [(int(m[2]) + first - 1, "Perl: " + m[1])] if m else [(first, "Perl: " + r.stderr.strip()[:200])]

    def check_plist(self, name, text):
        try:
            plistlib.loads(text.encode())
        except Exception as e:
            return [(getattr(e, "lineno", 1), f"plist: {e}")]
        return []

    def check_yaml(self, name, text):
        if not yaml:
            return []
        try:
            doc = yaml.safe_load(text)
        except yaml.YAMLError as e:
            mark = getattr(e, "problem_mark", None)
            return [(mark.line + 1 if mark else 1, f"YAML: {getattr(e, 'problem', None) or e}")]
        if not name.startswith(".github/workflows/") or not isinstance(doc, dict):
            return []
        found = []
        for job, body in (doc.get("jobs") or {}).items():
            elsewhere = any("ref" in w and "path" not in w for w in (step.get("with") or {} for step in body.get("steps") or []
                            if str(step.get("uses", "")).startswith("actions/checkout@")))
            for step in body.get("steps") or []:
                script = step.get("run")
                if not isinstance(script, str):
                    continue
                first = next((i for i, l in enumerate(text.split("\n"), 1) if script.split("\n")[0].strip() in l), 1)
                flat = re.sub(r"\$\{\{.*?\}\}", "x", script)
                found += [(line, f"{job}: {what}") for line, what in syntax(flat, first)]
                if elsewhere or "working-directory" in step or re.search(r"\bcd\s", flat):
                    continue
                for m in re.finditer(r"(?<![\w/.$}~-])((?:\./)?([A-Za-z][\w-]*)/[\w./-]*\.(?:sh|py|pl|swift))\b(\s*=)?", flat):
                    path = os.path.normpath(m[1])
                    if m[2] in self.folders and not BUILT.search(path) and path not in self.tracked:
                        found.append((first, f"{job}: no such file: {path}"))
        return found

    def check_sh(self, name, text, first=1):
        found = syntax(text, first)
        if found:
            return found
        plain, docs = heredocs(text)
        for kind, line, body in docs:
            found += [(l + first - 1, f"in the here-document: {what}") for l, what in getattr(self, "check_" + kind)(name, body, line)]
        script = "\n".join(plain)
        for m in re.finditer(r"python3?\s+-c\s+'([^']*)'(?!['\\\w\"$])", script):
            found += [(l, "in python3 -c: " + w) for l, w in self.check_py(name, m[1], first + script.count("\n", 0, m.start(1)))]
        for m in GUEST.finditer(script):
            found += [(l, "in the guest's command: " + w) for l, w in syntax(m[1], first + script.count("\n", 0, m.start(1)))]
        found += self.paths(name, plain, first)
        if not self.live:
            found += self.unmade(plain, first)
        if self.on_macos(name):
            found += portability(plain, first)
        return found

    def on_macos(self, name):
        return not name.startswith(LINUX_ONLY) and "-variants" not in name

    def folders_of(self, name, plain):
        """Variables that hold a folder of the repository: name -> its path from the root."""
        known = {"GITHUB_WORKSPACE": "."}
        dropped = set()
        own = os.path.dirname(name) or "."
        for line in plain:
            for m in re.finditer(r"(?:^|[\s;(])([A-Za-z_]\w*)=(\"[^\"]*\"|\$\(.*?pwd\)|[^\s;\"']+)", line):
                var, value = m[1], m[2].strip('"')
                default = re.fullmatch(r"\$\{" + var + r":?-(.*)\}", value)
                value = default[1] if default else value
                here = re.fullmatch(r"\$\(cd \"?\$\(dirname \"?(?:\$0|\$\{?BASH_SOURCE(?:\[0\])?\}?)\"?\)(/[\w./-]*)?\"? && pwd\)", value)
                if m[2].startswith("$(cd") or here:
                    path = os.path.normpath(own + (here[1] or "")) if here else None
                else:
                    path = self.expand(value, known)
                if var in known and known[var] != path or path is None:
                    known.pop(var, None)
                    dropped.add(var)
                elif var not in dropped:
                    known[var] = path
        return known

    @staticmethod
    def expand(value, known):
        m = re.fullmatch(r"\$\{?(\w+)\}?((?:/[\w.-]+)*)", value)
        return os.path.normpath(known[m[1]] + m[2]) if m and m[1] in known else None

    def paths(self, name, plain, first):
        known, found = self.folders_of(name, plain), []
        numbered = re.fullmatch(r"\d+\.sh", os.path.basename(name))
        for number, line in enumerate(plain, first):
            code = re.sub(r"(^|\s)#.*", r"\1", line)
            for m in re.finditer(r"(\bcommand -v |\[ !? ?-[a-z] |[<>]>?\s*)?(\")?\$(\{)?(\w+)(?(3)\})\"?(/[\w./+-]*)(.?)", code):
                if m[4] not in known or m[1]:
                    continue
                path = os.path.normpath(known[m[4]] + m[5])
                if m[6] and m[6] in "$*{[?\\`":
                    path = os.path.dirname(known[m[4]] + m[5])
                    path = os.path.normpath(path)
                if path == "." or path.startswith("..") or BUILT.search(path):
                    continue
                if path in self.tracked:
                    mode = self.tracked[path]
                    runnable = mode == "100755" if mode else os.access(os.path.join(self.tree, path), os.X_OK)
                    before = code[:m.start(2) if m[2] else m.start()]
                    if not runnable and re.search(COMMAND.replace("time|env", "time") + r"$", before) and path.endswith((".sh", ".py", ".pl")):
                        found.append((number, f"{path} is run but not executable (git update-index --chmod=+x)"))
                    continue
                if path in self.folders:
                    continue
                top = path.split("/")[0]
                looks_like_source = path.endswith((".sh", ".py", ".pl", ".c", ".swift", ".entitlements", ".patch")) or m[4] == "GITHUB_WORKSPACE" or numbered
                if top not in self.folders or not looks_like_source:
                    continue
                if any(re.search(r"(>\s*|-o\s+|\btee\s+|\bcp\s.*|\bmv\s.*|mkdir.*)\"?\$\{?" + m[4] + r"\}?\"?" + re.escape(m[5]), l) for l in plain):
                    continue
                exists = os.path.exists(os.path.join(self.tree, path))
                found.append((number, f"{path} is not tracked by git (git add it?)" if exists else f"no such file: {path}"))
        advice = self.live or self.whole and numbered
        return [(n, "note: " + w) for n, w in found] if advice else found

    @staticmethod
    def unmade(plain, first):
        """The first use of a folder this script names is a redirection into it, and nothing made the folder."""
        found, named = [], {}
        for number, line in enumerate(plain, first):
            code = re.sub(r"(^|\s)#.*", r"\1", line)
            for var in list(named):
                use = re.search(r"(?<![\w<])\d?>>?\s*\"?\$\{?" + var + r"\}?\"?/[\w.-]+(?=[\s\";)]|$)", code)
                if re.search(r"\b(mkdir|cd|cp -R|ditto|mount|git clone|install -d|hdiutil)\b.*\$\{?" + var + r"\b", code):
                    del named[var]
                elif use:
                    found.append((number, f"writes into ${var} ({named.pop(var)}), which nothing in this script has made (mkdir -p)"))
            for m in re.finditer(r"(?:^|[\s;])([A-Za-z_]\w*)=\"?(\$\{\1:-.*/[\w.-]+\}|\$(?:PWD|OUT|\{OUT[^}]*\})/[\w./-]+)\"?(?=[\s;]|$)", code):
                if not re.search(r"\bmkdir\b.*\$\{?" + m[1] + r"\b", code[m.end():]) and not re.search(r"\.\w{1,4}\}?$", m[2]):
                    named[m[1]] = m[2]
        return found


def git(tree, *args):
    r = run(["git", "-C", tree, *args])
    return r.stdout if r.returncode == 0 and r.stdout else None


def run(cmd, text=None):
    return subprocess.run(cmd, input=text, capture_output=True, text=True, errors="replace")


def by_interpreter(text):
    m = INTERPRETER.match(text.split("\n", 1)[0])
    return KIND[m[1]] if m else None


def syntax(text, first=1):
    r = run(["bash", "-n"], text)
    found = [(int(m[1]) + first - 1, "shell: " + m[2]) for m in re.finditer(r"line (\d+): (.*)", r.stderr)
             if not m[2].startswith("`")]
    return found or ([(first, "shell: " + r.stderr.strip()[:200])] if r.returncode else [])


def heredocs(text):
    """The script's lines with here-document bodies blanked, and the bodies whose language is known."""
    lines, docs, plain, i = text.split("\n"), [], [], 0
    while i < len(lines):
        line = lines[i]
        plain.append(line)
        i += 1
        for m in HEREDOC.finditer(line if not line.lstrip().startswith("#") else ""):
            end = next((j for j in range(i, len(lines))
                        if (lines[j].lstrip("\t") if m[1] else lines[j]) == m[3]), None)
            if end is None:
                continue
            body = [l.lstrip("\t") for l in lines[i:end]] if m[1] else lines[i:end]
            text_ = "\n".join(body) + "\n"
            kind = language(line, m.start(), text_)
            if kind and (m[2] or not re.search(r"[$`\\]", text_)):
                docs.append((kind, i + 1, text_))
            plain += [""] * (end + 1 - i)
            i = end + 1
    return plain, docs


def language(line, at, body):
    before = re.split(r"[;|]|&&", line[:at])[-1]
    target = re.search(r"(?:>\s*|\btee\s+)\"?[^\s\"]*?(\.\w+)\"?(?=\s|$)", before + " " + re.split(r"[;|&]", line[at:])[0])
    if target and SUFFIX.get(target[1]) in ("sh", "py", "pl"):
        return SUFFIX[target[1]]
    if re.search(r"\bpython3?\s+(-\s|-$|$)", before):
        return "py"
    if re.search(r"\b(vmsh(\.py)?|gsh\.py)\b.*\s-\s*$|\b(ba)?sh(\s+-\w+)*\s*$", before):
        return "sh"
    return by_interpreter(body)


def portability(plain, first):
    found = []
    own = {m[1] for l in plain for m in re.finditer(r"(?:^|[\s;])([\w-]+)\s*\(\)", l)}
    for number, line in enumerate(plain, first):
        code = re.sub(r"'[^']*'|(^|\s)#.*", " ", line)
        found += [(number, what) for rx, what in NEWER_BASH if rx.search(code)]
        for rx, what in NOT_ON_MACOS:
            m = rx.search(code)
            if m and m[1] not in own and not any(re.search(r"\b(command -v|uname|which)\b", l) for l in plain):
                found.append((number, "note: " + what.format(m[1])))
    return found


def main():
    options = [a for a in sys.argv[1:] if a.startswith("--")]
    tree, *files = [a for a in sys.argv[1:] if not a.startswith("--")]
    checks = Checks(tree, files, "--live" in options, "--all" in options)
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count() * 2) as pool:
        lines = [l for found in pool.map(checks.file, checks.files) for l in found]
    print("\n".join(dict.fromkeys(lines)), end="\n" if lines else "")
    return 1 if any(not l.startswith("note:") for l in lines) else 0


if __name__ == "__main__":
    sys.exit(main())
