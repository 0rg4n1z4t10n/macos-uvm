#!/usr/bin/env python3
"""Who gets one of GitHub's Macs, and what becomes of a lost one. GitHub runs twenty of our jobs at once, five of them on Macs.

mac_desk.py turn STREAM   before a job that needs a Mac (.github/workflows/mac-turn.yml). LINE sessions may run or wait at GitHub, which
                          takes some ten minutes to find a Mac; each kind of Mac has a line of its own. The others wait, the first
                          stream in ORDER first; one that has waited AGE goes ahead of all that haven't, so nobody waits forever.
                          A push that replaces a waiting run takes over its place and the time it has waited. A run that has to wait ends, so that
                          it holds no runner, and reads as cancelled. The desk starts it again when its turn comes. Without a desk it
                          waits in its job. Who is named in vmm/ci/mac-first goes ahead of all others. Streams on hold there get none. To take a waiting run back, delete it, or push a newer one of the same workflow.
                          Before all that the run's own jobs on Linux have to pass.
mac_desk.py desk          one job for the whole repository (session-watch.yml): starts the waiting runs again in their turn, and watches the
                          sessions. They push their logs to vmm-logs/RUN-NAME every few seconds; the longest pause of a healthy
                          one was 89 s among 5,867 (docs/what-runs-where.md). When one has been silent for SILENT seconds its Mac is lost,
                          which GitHub notices after some 45 minutes: the run is ended and started again, and live.sh goes on where the
                          lost Mac stopped. After RETRIES Macs lost in the same script it isn't. A new desk looks for runs that the
                          one before it ended and didn't start again. So is a run that GitHub gave up on before any Mac was free, and one whose
                          session asks for a new Mac after its share of VM starts (starts.sh): it leaves the branch vmm-logs/next-RUN-ATTEMPT.
Needs gh with GH_TOKEN (actions: write), GITHUB_REPOSITORY and, for turn, GITHUB_RUN_ID, GITHUB_RUN_ATTEMPT and GITHUB_OUTPUT."""
import base64, calendar, collections, concurrent.futures, json, os, re, subprocess, sys, time, urllib.parse

ORDER = "arm64 uvm runner hostbase tools xcode versions ports checks vmm channel memory".split()
MAC = "macos-15-intel"
LINE, OTHER_LINE, AGE = {MAC: 7}, 5, 120 * 60
SILENT, RETRIES, IDLE, STEP, LONGEST = 120, 5, 600, 20, 340 * 60
# Copies tens of gigabytes at a time, and loses hours with a Mac.
PATIENT = {"xcode": 200}
SESSION = re.compile(r"(?:.* / )?([\w-]+) \(ask \d+\)$")
TURN = re.compile(r"(?:.* / )?Mac turn ([\w-]+)$")
# Jobs that log like a session but are none: job name, step, name of the log branch, how to start them again.
OTHERS = [(re.compile("Installed PKG boots(?!.*macos-26)"), re.compile("Recovery base round trip|Plain Intel image"), "vmm", "rerun-failed-jobs"),
          (re.compile("Installed PKG boots.*macos-26"), re.compile("Recovery base round trip|Plain Intel image"), "vmm-26", "rerun-failed-jobs")]
# Who goes ahead of everybody for now: streams, numbers of runs or names of workflow files, the first line first. All desks read it from this branch at each step.
FIRST = "vmm/ci/mac-first", "claude/project-thread-jbhtcc"
NO_MACS = re.compile("linux|session-watch|ci-watch|bins|images|layers")
PARKED = "Waits for its turn without a runner"


class GitHub:
    def __init__(self):
        self.repo = os.environ["GITHUB_REPOSITORY"]
        self.old, self.past, self.cancelled = {}, {}, (0, [])

    def api(self, path, *args):
        done = subprocess.run(["gh", "api", *args, "repos/%s/%s" % (self.repo, path)], capture_output=True, text=True, timeout=60)
        if done.returncode:
            raise OSError(done.stderr.strip() or done.stdout.strip())
        return json.loads(done.stdout) if done.stdout.strip() else {}

    def runs(self, status, more=""):
        return self.api("actions/runs?per_page=100&status=%s%s" % (status, more))["workflow_runs"]

    def open_runs(self):
        return {r["id"]: r for status in ("in_progress", "queued") for r in self.runs(status)}

    def cancelled_runs(self):
        if time.time() - self.cancelled[0] < 60:
            return self.cancelled[1]
        since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 24 * 3600))
        found = {}
        for page in range(1, 11):
            runs = self.runs("cancelled", "&page=%d&created=%%3E%s" % (page, since))
            found.update((r["id"], r) for r in runs)
            if len(runs) < 100:
                break
        self.cancelled = time.time(), [r for r in found.values() if not NO_MACS.search(r["path"])]
        return self.cancelled[1]

    def log(self, name):
        """When a session last pushed its logs, and the names of their files."""
        commit = self.api("commits/vmm-logs/" + name)["commit"]
        return when(commit["committer"]["date"]), [f["path"] for f in self.api("git/trees/" + commit["tree"]["sha"])["tree"]]

    def first(self):
        """Who goes first, {run: attempt} of those that gave up their place at GitHub for them, and the streams on hold."""
        file = self.api("contents/%s?ref=%s" % FIRST)
        lines = [line.split("#")[0].split() for line in base64.b64decode(file["content"]).decode().splitlines()]
        return [w[0] for w in lines if len(w) == 1 and w[0] != "hold"], {int(w[1]): int(w[2]) for w in lines if len(w) == 3 and w[0] == "back"}, {name for w in lines if w[:1] == ["hold"] for name in w[1:]}

    def runs_of(self, workflow, more=""):
        return self.api("actions/workflows/%s/runs?per_page=30%s" % (workflow, more))["workflow_runs"]

    def history(self, path, branch):
        """The runs of a workflow on a branch, the newest first."""
        asked, runs = self.past.get((path, branch), (0, None))
        if time.time() - asked > 60:
            runs = self.runs_of(os.path.basename(path), "&branch=" + urllib.parse.quote(branch, ""))
            self.past[(path, branch)] = time.time(), runs
        return runs

    def run(self, run):
        return self.api("actions/runs/%d" % run)

    def jobs(self, run, ended=False):
        if ended and run in self.old:
            return self.old[run]
        jobs = self.api("actions/runs/%d/jobs?per_page=100" % run)["jobs"]
        if ended:
            self.old[run] = jobs
        return jobs

    def end(self, run):
        self.api("actions/runs/%d/force-cancel" % run, "-X", "POST")

    def again(self, run, how):
        self.api("actions/runs/%d/%s" % (run, how), "-X", "POST")

    def tips(self):
        out = subprocess.run(["git", "ls-remote", "https://github.com/" + self.repo, "refs/heads/vmm-logs/*"], capture_output=True, text=True, timeout=60, check=True)
        return {ref[len("refs/heads/vmm-logs/"):]: sha for sha, ref in (line.split("\t") for line in out.stdout.splitlines())}


def side_by_side(what, items):
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        return list(pool.map(what, items))


def fetch(github, runs):
    """The jobs of the open runs that may use a Mac."""
    ids = [i for i, r in runs.items() if not NO_MACS.search(r["path"])]
    return dict(zip(ids, side_by_side(github.jobs, ids)))


def when(text):
    return calendar.timegm(time.strptime(text, "%Y-%m-%dT%H:%M:%SZ"))


def on_mac(job):
    return any(label.startswith("macos") for label in job["labels"])


def has_one(job, jobs):
    """Whether another ask of the same session has a Mac or had one."""
    name = re.sub(r" \(ask \d+\)$", "", job["name"])
    return any(j is not job and re.sub(r" \(ask \d+\)$", "", j["name"]) == name and j["status"] != "queued" for j in jobs)


def kinds(jobs):
    """The kinds of Mac a run asks for."""
    return {label for j in jobs if on_mac(j) and j["conclusion"] != "skipped" for label in j["labels"]} or {MAC}


def macs(run, jobs, now):
    """How many Macs of each kind an open run has, waits for at GitHub or is about to ask for: two at most, as max-parallel
    holds back the rest of a longer list of jobs, which reads as queued all the same."""
    asked = {}
    for job in jobs:
        if on_mac(job) and job["conclusion"] != "skipped":
            asked.setdefault((job["labels"][0], re.sub(r" \(ask \d+\)$", "", job["name"])), []).append(job["status"])
    active = collections.Counter(kind for (kind, _), s in asked.items() if "in_progress" in s or set(s) == {"queued"})
    if asked:
        return collections.Counter({kind: min(n, 2) for kind, n in active.items()})
    turns = [j for j in jobs if TURN.match(j["name"])]
    if run["run_attempt"] > 1 and not turns:
        soon = now - when(run["run_started_at"]) < 900
    else:
        soon = any(j["conclusion"] == "success" and now - when(j["completed_at"]) < 900 or run["run_attempt"] > 1 and j["status"] != "completed" for j in turns)
    return collections.Counter(kinds(jobs) if soon else ())


def streams(jobs):
    return [TURN.match(j["name"])[1] for j in jobs if TURN.match(j["name"])]


def place(name):
    return ORDER.index(name) if name in ORDER else len(ORDER)


def is_parked(run, jobs):
    return run["run_attempt"] == 1 and run["conclusion"] == "cancelled" and any(
        TURN.match(j["name"]) and any(s["name"] == PARKED and s["conclusion"] == "cancelled" for s in j["steps"]) for j in jobs)


class Line:
    """Who waits, in order, and who may go."""

    def __init__(self, github, now, runs=None, jobs=None):
        self.github = github
        self.runs = github.open_runs() if runs is None else runs
        self.jobs = fetch(github, self.runs) if jobs is None else jobs
        self.taken = sum((macs(self.runs[i], j, now) for i, j in self.jobs.items()), collections.Counter())
        self.waiting, since, parked = [], {}, {}
        for i, jobs in self.jobs.items():
            r = self.runs[i]
            if r["run_attempt"] == 1 and any(TURN.match(j["name"]) and j["status"] != "completed" for j in jobs) and not macs(r, jobs, now):
                self.waiting.append((r, streams(jobs), False))
                since[i] = self.asked(r)[1]
        cancelled = github.cancelled_runs()
        for r, jobs in zip(cancelled, side_by_side(lambda r: github.jobs(r["id"], True), cancelled)):
            if is_parked(r, jobs):
                parked[r["path"], r["head_branch"]] = max(r, parked.get((r["path"], r["head_branch"]), r), key=lambda r: r["id"])
        for r in parked.values():
            newest, since[r["id"]] = self.asked(r)
            if newest:
                self.waiting.append((r, streams(github.jobs(r["id"], True)), True))

        try:
            self.first, back, self.hold = github.first()
        except (OSError, ValueError, KeyError):
            self.first, back, self.hold = [], {}, set()
        for r in cancelled:
            if back.get(r["id"]) == r["run_attempt"] and r["id"] not in since:
                since[r["id"]] = self.asked(r)[1]
                self.waiting.append((r, streams(github.jobs(r["id"], True)), True))

        def rank(entry):
            run = entry[0]["id"]
            if self.ahead(run, entry[1]) is not None:
                return (-1, self.ahead(run, entry[1]), since[run])
            return (0, since[run]) if now - since[run] >= AGE else (1, min(map(place, entry[1]), default=len(ORDER)), since[run])
        self.waiting.sort(key=rank)
        self.held = [w for w in self.waiting if self.on_hold(w)]
        self.waiting = [w for w in self.waiting if not self.on_hold(w)]

    def on_hold(self, entry):
        """A run of streams on hold gets no Mac, unless it goes first."""
        return bool(entry[1]) and set(entry[1]) <= self.hold and self.ahead(entry[0]["id"], entry[1]) is None

    def replaced(self):
        """Runs that wait for a Mac while a newer push of their branch asks for the same. One that has a Mac or had one goes on, and so does a release."""
        for i, jobs in self.jobs.items():
            run = self.runs[i]
            if run["path"].endswith("/release.yml") or not streams(jobs) or self.ahead(i, streams(jobs)) is not None or any(on_mac(j) and j["steps"] for j in jobs):
                continue
            if any(n["id"] > i and n["status"] != "completed" and streams(self.jobs.get(n["id"], [])) for n in self.github.history(run["path"], run["head_branch"])):
                yield i

    def asked(self, run):
        """Whether no newer run took this one's place, and since when it or those whose place it took have waited."""
        since = when(run["created_at"])
        for r in self.github.history(run["path"], run["head_branch"]):
            if r["id"] == run["id"]:
                continue
            jobs = self.jobs[r["id"]] if r["id"] in self.jobs else self.github.jobs(r["id"], r["status"] == "completed")
            if r["id"] > run["id"]:
                if r["run_attempt"] > 1 or streams(jobs) or not jobs:
                    return False, since
            elif r["run_attempt"] > 1 or any(on_mac(j) and j["steps"] for j in jobs):
                break
            elif streams(jobs):
                since = when(r["created_at"])
        return True, since

    def ahead(self, run, names):
        """The place of a run, its stream or its workflow in the list of those who go first, or None."""
        path = self.runs[run]["path"] if run in self.runs else ""
        return next((n for n, who in enumerate(self.first) if who == str(run) or who in names or path.endswith("/" + who)), None)

    def may_go(self):
        """Those who go first don't need a place, and while one of them still waits at GitHub for a Mac of some kind, nobody else asks for one."""
        left, go = collections.defaultdict(lambda: OTHER_LINE, LINE), []
        for kind, n in self.taken.items():
            left[kind] -= n
        held = {j["labels"][0] for i, jobs in self.jobs.items() if self.ahead(i, streams(jobs)) is not None for j in jobs
                if on_mac(j) and j["status"] == "queued" and not has_one(j, jobs)}
        for entry in self.waiting:
            wanted = kinds(self.jobs.get(entry[0]["id"]) or self.github.jobs(entry[0]["id"], entry[2]))
            first = self.ahead(entry[0]["id"], entry[1]) is not None
            if first:
                held |= wanted
            if first or all(left[kind] > 0 for kind in wanted) and not wanted & held:
                go.append(entry)
                for kind in wanted:
                    left[kind] -= 1
        return go

    def __str__(self):
        return "%s taken or asked for;%s waiting: %s%s" % (", ".join("%d %s" % (n, kind) for kind, n in sorted(self.taken.items())) or "no Mac",
            " first: %s;" % ", ".join(self.first) if self.first else "", ", ".join("%s (%d)" % (" ".join(s), r["id"]) for r, s, _ in self.waiting) or "nobody",
            "; on hold: " + ", ".join("%s (%d)" % (" ".join(s), r["id"]) for r, s, _ in self.held) if self.held else "")


def linux_first(github, run, sleep, say):
    """Waits for the run's jobs that need no Mac. Returns the names of those that failed."""
    told = None
    while True:
        try:
            jobs = [j for j in github.jobs(run) if not on_mac(j) and not TURN.match(j["name"]) and "best effort" not in j["name"]]
            failed = [j["name"] for j in jobs if j["conclusion"] in ("failure", "timed_out", "cancelled")]
            left = [j["name"] for j in jobs if j["status"] != "completed"]
            if failed or not left:
                return failed
            if left != told:
                say("first come: " + ", ".join(left))
                told = left
        except (OSError, ValueError, KeyError, subprocess.SubprocessError) as e:
            say("GitHub didn't answer: %s" % str(e)[:200])
        sleep(20)


def turn(github, run, attempt, clock=time.time, sleep=time.sleep, say=print):
    """"go", "park" for a run that is to end until the desk starts it again, or "stop" for one whose jobs on Linux failed."""
    failed = linux_first(github, run, sleep, say)
    if failed:
        say("no Mac, because this failed on Linux: " + ", ".join(failed))
        return "stop"
    if attempt > 1:
        say("started again: goes on")
        return "go"
    while True:
        try:
            line = Line(github, clock())
            say(str(line))
            if run in [r["id"] for r, _, _ in line.held]:
                say("this stream is on hold (vmm/ci/mac-first)")
                return "park"
            waits = run not in line.runs or run in [r["id"] for r, _, _ in line.waiting]
            if not waits or run in [r["id"] for r, _, _ in line.may_go()]:
                return "go"
            if any(j["name"] == "Mac desk" and j["status"] == "in_progress" for i, r in line.runs.items() if "session-watch" in r["path"] for j in github.jobs(i)):
                return "park"
        except (OSError, ValueError, KeyError, subprocess.SubprocessError) as e:
            say("GitHub didn't answer: %s" % str(e)[:200])
        sleep(60)


def sessions(jobs, cut=False):
    """{name of the log branch: how to start it again} of the sessions that push logs now, or with cut of those that were cancelled at it."""
    found = {}
    for job in jobs:
        if job["conclusion"] != "cancelled" if cut else job["status"] != "in_progress":
            continue
        steps = [s["name"] for s in job["steps"] if (s["conclusion"] in ("cancelled", None) if cut else s["status"] == "in_progress")]
        ask = SESSION.match(job["name"])
        if ask and any(s.startswith("Scripts from") for s in steps):
            found[ask[1]] = "rerun"
        for name, step, log, how in OTHERS:
            if name.search(job["name"]) and any(step.search(s) for s in steps):
                found[log] = how
    return found


def wants_mac(jobs):
    return any(j["status"] != "completed" and (SESSION.match(j["name"]) or TURN.match(j["name"]) or any(o[0].search(j["name"]) for o in OTHERS)) for j in jobs)


def no_machine(jobs):
    """Whether jobs ended without ever getting a machine, and no session ran."""
    ran = any(s["name"].startswith("Scripts from") and s["conclusion"] != "skipped" for j in jobs for s in j["steps"])
    return not ran and any(SESSION.match(j["name"]) and j["conclusion"] == "cancelled" and not j["steps"] for j in jobs)


def cut_off(files):
    """The script that ran when the Mac was lost, and how many Macs it had lost before; live.sh keeps those logs as NNN-lostK.log."""
    scripts = [f[:3] for f in files if re.match(r"\d{3}\.log$", f)]
    if not scripts:
        return "", 0
    return max(scripts), len([f for f in files if re.match(max(scripts) + r"-lost\d+\.log$", f)])


class Desk:
    def __init__(self, github, clock=time.time, say=None):
        self.github, self.clock = github, clock
        self.say = say or (lambda text: print(time.strftime("%H:%M:%S", time.gmtime()), text, flush=True))
        self.seen, self.known, self.lost, self.ending = {}, set(), {}, {}
        self.busy, self.told, self.line, self.new = clock(), "", None, True
        self.answered = set()

    def restart(self, run, how, name=None):
        try:
            script, before = cut_off(self.github.log("%d-%s" % (run, name))[1]) if name else ("", 0)
        except OSError:
            script, before = "", 0
        lost = max(before, self.lost.get((run, script), 0)) + 1
        if lost > RETRIES:
            self.say("run %d: %s %d times, that was the last try" % (run, "script %s lost its Mac" % script if script else "it lost its Mac", lost))
            self.known.discard(run)
            return
        self.github.again(run, how)
        self.lost[run, script] = lost
        self.say("run %d starts again" % run)

    def next_macs(self, now):
        """Starts the runs again whose sessions have used up their Mac, once they have ended."""
        for name in self.github.tips():
            asked = re.fullmatch(r"next-(\d+)-(\d+)", name)
            if not asked or name in self.answered:
                continue
            try:
                state = self.github.run(int(asked[1]))
            except OSError:
                continue
            if state["run_attempt"] != int(asked[2]) or state["conclusion"] == "cancelled" or not self.line.asked(state)[0]:
                self.answered.add(name)
                continue
            self.busy = now
            if state["status"] == "completed":
                self.say("run %d goes on with a new Mac" % state["id"])
                self.github.again(state["id"], "rerun")

    def left_over(self, now):
        """Runs that a desk ended for a lost Mac and didn't start again, because it ended itself: their logs had stopped SILENT seconds before."""
        for run in self.github.cancelled_runs():
            if now - when(run["updated_at"]) > 3 * 3600:
                continue
            jobs = self.github.jobs(run["id"], True)
            end = max([when(j["completed_at"]) for j in jobs if j["completed_at"]], default=0)
            for name, how in sessions(jobs, True).items():
                try:
                    silent = end - self.github.log("%d-%s" % (run["id"], name))[0]
                except OSError:
                    continue
                if silent >= PATIENT.get(name, SILENT) and self.line.asked(run)[0]:
                    self.say("%d-%s was ended for a lost Mac and not started again" % (run["id"], name))
                    self.ending[run["id"]] = how, name
                    self.known.add(run["id"])

    def watch(self, runs, jobs, now):
        tips = None
        for run in sorted(jobs):
            if not wants_mac(jobs[run]):
                continue
            self.known.add(run)
            self.busy = now
            if run in self.ending:
                continue
            for name, how in sessions(jobs[run]).items():
                tips = self.github.tips() if tips is None else tips
                log = "%d-%s" % (run, name)
                old = self.seen.get(log)
                # A new attempt starts with the old one's logs.
                mark = (tips.get(log), runs[run]["run_attempt"])
                if old is None or old[0] != mark:
                    self.seen[log] = (mark, now)
                elif now - old[1] >= PATIENT.get(name, SILENT) and tips.get(log) and self.heard(log, jobs[run]):
                    self.say("%s: no sign of life for %d s, its Mac is lost" % (log, now - old[1]))
                    self.ending[run] = how, name
                    self.github.end(run)
                    break
        for run in sorted(self.known - set(runs)):
            try:
                self.ended(run, now)
            except (OSError, ValueError, KeyError, subprocess.SubprocessError) as e:
                self.say("run %d: GitHub didn't answer: %s" % (run, str(e)[:200]))

    def ended(self, run, now):
        state = self.github.run(run)
        if state["status"] != "completed":
            return
        self.busy = now
        if run in self.ending:
            self.restart(run, *self.ending[run])
            del self.ending[run]
        elif state["conclusion"] == "failure" and no_machine(self.github.jobs(run)):
            self.say("GitHub found no Mac for run %d" % run)
            self.restart(run, "rerun")
        else:
            self.say("run %d ended: %s" % (run, state["conclusion"]))
            self.known.discard(run)

    def heard(self, log, jobs):
        """Whether the session has pushed this log since its scripts began. If not, it may write to another one, and is left alone."""
        began = [s.get("started_at") for j in jobs if on_mac(j) and j["status"] == "in_progress" for s in j["steps"] if s["status"] == "in_progress"]
        return self.github.log(log)[0] >= min((when(t) for t in began if t), default=0)

    def start(self, entries):
        for run, names, parked in entries:
            if parked:
                self.say("%s's turn: run %d" % (" ".join(names), run["id"]))
                try:
                    self.github.again(run["id"], "rerun")
                except OSError as e:
                    self.say("run %d doesn't start: %s" % (run["id"], str(e)[:200]))

    def step(self):
        now, runs = self.clock(), self.github.open_runs()
        jobs = fetch(self.github, runs)
        self.watch(runs, jobs, now)
        self.line = Line(self.github, now, runs, jobs)
        if self.new:
            self.left_over(now)
            self.new = False
        self.next_macs(now)
        if str(self.line) != self.told:
            self.told = str(self.line)
            self.say(self.told)
        for run in list(self.line.replaced()):
            self.say("run %d still waited for a Mac, and a newer push takes its place" % run)
            self.known.discard(run)
            self.github.end(run)
        if self.line.waiting:
            self.busy = now
        self.start(self.line.may_go())
        return now - self.busy < IDLE


def hand_over(it, github, own):
    """The next desk is the one that waits already, or else an earlier one started again, which waits until this one has ended."""
    try:
        others = [r for r in github.runs_of("session-watch.yml") if r["id"] != own]
        if not any(r["status"] != "completed" for r in others):
            github.again(max(r["id"] for r in others), "rerun")
        it.say("time is up: the next desk takes over")
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as e:
        it.say("time is up, and there is no next desk (%s): whoever waits goes now" % str(e)[:200])
        if it.line:
            it.start(it.line.waiting)


def desk(github):
    it, began = Desk(github), time.time()
    while time.time() - began < LONGEST:
        try:
            if not it.step():
                it.say("nothing to do")
                return
        except (OSError, ValueError, KeyError, subprocess.SubprocessError) as e:
            it.say("GitHub didn't answer: %s" % str(e)[:200])
        time.sleep(STEP)
    hand_over(it, github, int(os.environ.get("GITHUB_RUN_ID", 0)))


def main():
    if sys.argv[1:] == ["desk"]:
        desk(GitHub())
    elif len(sys.argv) == 3 and sys.argv[1] == "turn" and sys.argv[2] in ORDER:
        end = turn(GitHub(), int(os.environ["GITHUB_RUN_ID"]), int(os.environ["GITHUB_RUN_ATTEMPT"]))
        with open(os.environ["GITHUB_OUTPUT"], "a") as f:
            f.write("park=%s\n" % ("1" if end == "park" else ""))
        sys.exit(end == "stop")
    else:
        sys.exit(__doc__ + "\nStreams: " + " ".join(ORDER))


if __name__ == "__main__":
    main()
