#!/usr/bin/env python3
"""Who gets one of GitHub's Macs, and what becomes of a lost one. GitHub runs twenty of our jobs at once, five of them on Macs.

mac_desk.py turn STREAM   before a job that needs a Mac (.github/workflows/mac-turn.yml). LINE sessions may run or wait at GitHub, which
                          takes some ten minutes to find a Mac. The others wait, the first stream in ORDER first; one that has
                          waited AGE goes ahead of all that haven't, so nobody waits forever. A run that has to wait ends, so that
                          it holds no runner, and reads as cancelled. The desk starts it again when its turn comes. Without a desk it
                          waits in its job. To take a waiting run back, delete it, or push a newer one of the same workflow.
mac_desk.py desk          one job for the whole repository (session-watch.yml): starts the waiting runs again in their turn, and watches the
                          sessions. They push their logs to vmm-logs/RUN-NAME every few seconds; the longest pause of a healthy
                          one was 89 s among 5,867 (docs/what-runs-where.md). When one has been silent for SILENT seconds its Mac is lost,
                          which GitHub notices after some 45 minutes: the run is ended and started again, RETRIES times at most, and
                          live.sh goes on where the lost Mac stopped. So is a run that GitHub gave up on before any Mac was free.
Needs gh with GH_TOKEN (actions: write), GITHUB_REPOSITORY and, for turn, GITHUB_RUN_ID, GITHUB_RUN_ATTEMPT and GITHUB_OUTPUT."""
import calendar, concurrent.futures, json, os, re, subprocess, sys, time

ORDER = "uvm arm64 checks hostbase versions ports runner vmm channel xcode tools memory".split()
LINE, AGE = 7, 30 * 60
SILENT, RETRIES, IDLE, STEP, LONGEST = 120, 5, 600, 20, 340 * 60
# Copies tens of gigabytes at a time, and loses hours with a Mac.
PATIENT = {"xcode": 200}
SESSION = re.compile(r"(?:.* / )?([\w-]+) \(ask \d+\)$")
TURN = re.compile(r"(?:.* / )?Mac turn ([\w-]+)$")
# Jobs that log like a session but are none: job name, step, name of the log branch, how to start them again.
OTHERS = [(re.compile("Installed PKG boots"), re.compile("Recovery base round trip|Plain Intel image"), "vmm", "rerun-failed-jobs")]
NO_MACS = re.compile("linux|session-watch|ci-watch|bins|images|release|layers")
PARKED = "Waits for its turn without a runner"


class GitHub:
    def __init__(self):
        self.repo = os.environ["GITHUB_REPOSITORY"]
        self.old = {}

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
        since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 24 * 3600))
        return [r for r in self.runs("cancelled", "&created=%3E" + since) if r["run_attempt"] == 1 and not NO_MACS.search(r["path"])]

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


def macs(run, jobs, now):
    """How many Macs an open run has, waits for at GitHub or is about to ask for: two at most, as max-parallel holds back
    the rest of a longer list of jobs, which reads as queued all the same."""
    asked = {}
    for job in jobs:
        if on_mac(job) and job["conclusion"] != "skipped":
            asked.setdefault(re.sub(r" \(ask \d+\)$", "", job["name"]), []).append(job["status"])
    active = sum("in_progress" in s or set(s) == {"queued"} for s in asked.values())
    if active or any(set(s) & {"queued", "in_progress", "completed"} for s in asked.values()):
        return min(active, 2)
    turns = [j for j in jobs if TURN.match(j["name"])]
    if run["run_attempt"] > 1 and not turns:
        return int(now - when(run["run_started_at"]) < 900)
    return int(any(j["conclusion"] == "success" and now - when(j["completed_at"]) < 900 or run["run_attempt"] > 1 and j["status"] != "completed" for j in turns))


def streams(jobs):
    return [TURN.match(j["name"])[1] for j in jobs if TURN.match(j["name"])]


def place(name):
    return ORDER.index(name) if name in ORDER else len(ORDER)


class Line:
    """Who waits, in order, and who may go."""

    def __init__(self, github, now, runs=None, jobs=None):
        self.runs = github.open_runs() if runs is None else runs
        self.jobs = fetch(github, self.runs) if jobs is None else jobs
        self.taken = sum(macs(self.runs[i], j, now) for i, j in self.jobs.items())
        self.waiting, newest = [], {}
        for i, jobs in self.jobs.items():
            r = self.runs[i]
            if streams(jobs):
                newest[(r["path"], r["head_branch"])] = max(i, newest.get((r["path"], r["head_branch"]), 0))
            if r["run_attempt"] == 1 and any(TURN.match(j["name"]) and j["status"] != "completed" for j in jobs) and not macs(r, jobs, now):
                self.waiting.append((r, streams(jobs), False))
        cancelled = github.cancelled_runs()
        for r, jobs in zip(cancelled, side_by_side(lambda r: github.jobs(r["id"], True), cancelled)):
            if any(TURN.match(j["name"]) and any(s["name"] == PARKED and s["conclusion"] == "cancelled" for s in j["steps"]) for j in jobs):
                key = r["path"], r["head_branch"]
                if r["id"] >= newest.get(key, 0):
                    newest[key] = r["id"]
                    self.waiting = [w for w in self.waiting if not (w[2] and (w[0]["path"], w[0]["head_branch"]) == key)] + [(r, streams(jobs), True)]

        def rank(entry):
            since = when(entry[0]["created_at"])
            return (0, since) if now - since >= AGE else (1, min(map(place, entry[1])), since)
        self.waiting.sort(key=rank)

    def may_go(self):
        return self.waiting[:max(0, LINE - self.taken)]

    def __str__(self):
        return "%d Macs taken or asked for; waiting: %s" % (self.taken, ", ".join("%s (%d)" % (" ".join(s), r["id"]) for r, s, _ in self.waiting) or "nobody")


def turn(github, run, attempt, clock=time.time, sleep=time.sleep, say=print):
    """"go", or "park" for a run that is to end until the desk starts it again."""
    if attempt > 1:
        say("started again: goes on")
        return "go"
    while True:
        try:
            line = Line(github, clock())
            say(str(line))
            waits = run not in line.runs or run in [r["id"] for r, _, _ in line.waiting]
            if not waits or run in [r["id"] for r, _, _ in line.may_go()]:
                return "go"
            if any(j["name"] == "Mac desk" and j["status"] == "in_progress" for i, r in line.runs.items() if "session-watch" in r["path"] for j in github.jobs(i)):
                return "park"
        except (OSError, ValueError, KeyError, subprocess.SubprocessError) as e:
            say("GitHub didn't answer: %s" % str(e)[:200])
        sleep(60)


def sessions(jobs):
    """{name of the log branch: how to start it again} of the sessions that push logs now."""
    found = {}
    for job in jobs:
        if job["status"] != "in_progress":
            continue
        steps = [s["name"] for s in job["steps"] if s["status"] == "in_progress"]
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


class Desk:
    def __init__(self, github, clock=time.time, say=None):
        self.github, self.clock = github, clock
        self.say = say or (lambda text: print(time.strftime("%H:%M:%S", time.gmtime()), text, flush=True))
        self.seen, self.known, self.lost, self.ending = {}, set(), {}, {}
        self.busy, self.told, self.line = clock(), "", None

    def restart(self, run, how):
        self.lost[run] = self.lost.get(run, 0) + 1
        if self.lost[run] > RETRIES:
            self.say("run %d: that was the last try" % run)
            self.known.discard(run)
            return
        self.github.again(run, how)
        self.say("run %d starts again" % run)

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
                elif now - old[1] >= PATIENT.get(name, SILENT):
                    self.say("%s: no sign of life for %d s, its Mac is lost" % (log, now - old[1]))
                    self.ending[run] = how
                    self.github.end(run)
                    break
        for run in sorted(self.known - set(runs)):
            state = self.github.run(run)
            if state["status"] != "completed":
                continue
            self.busy = now
            how = self.ending.pop(run, None)
            if how:
                self.restart(run, how)
            elif state["conclusion"] == "failure" and no_machine(self.github.jobs(run)):
                self.say("GitHub found no Mac for run %d" % run)
                self.restart(run, "rerun")
            else:
                self.say("run %d ended: %s" % (run, state["conclusion"]))
                self.known.discard(run)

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
        if str(self.line) != self.told:
            self.told = str(self.line)
            self.say(self.told)
        if self.line.waiting:
            self.busy = now
        self.start(self.line.may_go())
        return now - self.busy < IDLE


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
    it.say("time is up: whoever waits goes now, as nobody may be here next")
    if it.line:
        it.start(it.line.waiting)


def main():
    if sys.argv[1:] == ["desk"]:
        desk(GitHub())
    elif len(sys.argv) == 3 and sys.argv[1] == "turn" and sys.argv[2] in ORDER:
        end = turn(GitHub(), int(os.environ["GITHUB_RUN_ID"]), int(os.environ["GITHUB_RUN_ATTEMPT"]))
        with open(os.environ["GITHUB_OUTPUT"], "a") as f:
            f.write("park=%s\n" % ("1" if end == "park" else ""))
    else:
        sys.exit(__doc__ + "\nStreams: " + " ".join(ORDER))


if __name__ == "__main__":
    main()
