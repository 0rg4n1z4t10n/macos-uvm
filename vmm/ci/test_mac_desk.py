#!/usr/bin/env python3
"""Tests mac_desk.py with a stand-in for GitHub."""
import os, sys, time, unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mac_desk as m
m.AGE = 30 * 60

LINUX, MAC, T0 = "ubuntu-latest", "macos-15-intel", 1_800_000_000


def text(t):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t))


def job(name, status="in_progress", step=None, conclusion=None, label=None, ended=0):
    if label is None:
        label = LINUX if "Mac turn" in name else MAC
    return {"name": name, "status": status, "conclusion": conclusion, "labels": [label], "completed_at": text(T0 + ended) if status == "completed" else None,
            "steps": [{"name": step, "status": status, "conclusion": conclusion}] if step else []}


LIVE = [job("Live session / live (ask 0)", step="Scripts from vmm/live"), job("Live session / live (ask 1)", "queued")]
DESK = [job("Mac desk", label=LINUX)]


def asks(stream):
    return [job("x / turn / Mac turn " + stream)]


def parked(stream):
    return [job("x / turn / Mac turn " + stream, "completed", m.PARKED, "cancelled")]


class Fake:
    def __init__(self):
        self.all, self.sha, self.files, self.pushed, self.ended, self.started, self.now = {}, {}, {}, {}, [], [], T0
        self.ahead, self.back, self.hold = [], {}, set()

    def add(self, i, jobs, minutes=1, status="in_progress", conclusion=None, attempt=1, path=".github/workflows/vmm.yml", branch=None):
        self.all[i] = {"id": i, "status": status, "conclusion": conclusion, "run_attempt": attempt, "path": path, "head_branch": branch or "b%d" % i,
                       "created_at": text(self.now - 60 * minutes), "run_started_at": text(self.now - 60 * minutes), "updated_at": text(self.now), "jobs": jobs}

    def park(self, i, stream, minutes=1, kinds=(), **more):
        self.add(i, parked(stream) + [job("x / %s (ask 0)" % k, "completed", conclusion="cancelled", label=k) for k in kinds], minutes, "completed", "cancelled", **more)

    def open_runs(self): return {i: r for i, r in self.all.items() if r["status"] != "completed"}
    def cancelled_runs(self): return [r for r in self.all.values() if r["conclusion"] == "cancelled"]
    def first(self): return self.ahead, self.back, self.hold
    def history(self, path, branch): return [self.all[i] for i in sorted(self.all, reverse=True) if (self.all[i]["path"], self.all[i]["head_branch"]) == (path, branch)]
    def run(self, i):
        if i not in self.all:
            raise OSError("404")
        return self.all[i]

    def jobs(self, i, ended=False): return self.all[i]["jobs"]
    def tips(self): return dict(self.sha)

    def log(self, name):
        if name not in self.sha and name not in self.pushed:
            raise OSError("404")
        return self.pushed.get(name, self.now), self.files.get(name, [])

    def end(self, i):
        self.ended.append(i)
        self.all[i].update(status="completed", conclusion="cancelled")

    def again(self, i, how):
        self.started.append((i, how))
        self.all[i].update(status="in_progress", conclusion=None, run_attempt=self.all[i]["run_attempt"] + 1, run_started_at=text(self.now))
        if how == "rerun" and self.all[i]["jobs"][0]["name"].startswith("x / turn"):
            self.all[i]["jobs"] = asks("again")


class Case(unittest.TestCase):
    def setUp(self):
        self.g, self.said = Fake(), []
        self.d = m.Desk(self.g, lambda: self.g.now, self.said.append)

    def steps(self, seconds, every=20):
        for _ in range(seconds // every):
            self.g.now += every
            going = self.d.step()
        return going

    def busy(self, *runs):
        for i in runs:
            self.g.add(i, LIVE)
            self.g.sha["%d-live" % i] = "a"

    def turn(self, i, attempt=1):
        def sleep(_): raise TimeoutError
        try:
            return m.turn(self.g, i, attempt, lambda: self.g.now, sleep, self.said.append)
        except TimeoutError:
            return "waits"


class Turns(Case):
    def test_a_free_place_is_taken_at_once(self):
        self.busy(1, 2)
        self.g.add(3, asks("memory"))
        self.assertEqual(self.turn(3), "go")

    def test_a_full_line_parks_a_run_when_there_is_a_desk(self):
        self.busy(1, 2, 3, 4, 5, 6, 7)
        self.g.add(8, asks("uvm"))
        self.assertEqual(self.turn(8), "waits")
        self.g.add(9, DESK, path=".github/workflows/session-watch.yml")
        self.assertEqual(self.turn(8), "park")

    def test_the_first_in_order_goes_first(self):
        self.busy(1, 2, 3, 4, 5, 6)
        self.g.add(7, asks("xcode"), 9)
        self.g.add(8, asks("uvm"), 1)
        self.assertEqual([self.turn(7), self.turn(8)], ["waits", "go"])

    def test_a_run_started_again_goes_on(self):
        self.busy(1, 2, 3, 4, 5, 6, 7)
        self.g.add(8, asks("memory"), attempt=2)
        self.assertEqual(self.turn(8, 2), "go")

    def test_one_run_waits_once_for_two_sessions(self):
        self.busy(1, 2, 3, 4, 5, 6, 7)
        self.g.add(8, [job("x / turn / Mac turn vmm", "completed", conclusion="success"), job("y / turn / Mac turn channel")])
        self.assertEqual(self.turn(8), "go")

    def test_the_desk_starts_a_parked_run_when_a_place_is_free(self):
        self.busy(1, 2, 3, 4, 5, 6, 7)
        self.g.park(8, "xcode")
        self.g.park(9, "arm64")
        self.steps(40)
        self.assertEqual(self.g.started, [])
        self.g.all[1].update(status="completed", conclusion="success")
        self.steps(40)
        self.assertEqual(self.g.started, [(9, "rerun")])

    def test_linux_comes_first(self):
        self.g.add(1, asks("uvm") + [job("check", label=LINUX), job("Mac", "queued")])
        self.assertEqual(self.turn(1), "waits")
        self.g.all[1]["jobs"][1].update(status="completed", conclusion="success")
        self.assertEqual(self.turn(1), "go")
        self.g.all[1]["jobs"][1].update(conclusion="failure")
        self.assertEqual([self.turn(1), self.turn(1, 2)], ["stop", "stop"])

    def test_a_stream_on_hold_gets_no_mac_unless_it_goes_first(self):
        self.g.hold = {"tools"}
        self.g.add(1, asks("tools"))
        self.assertEqual(self.turn(1), "park")
        self.g.end(1)
        self.g.park(2, "tools")
        self.assertFalse(self.steps(700))
        self.assertEqual(self.g.started, [])
        self.assertIn("on hold: ", self.said[-1])
        self.g.ahead = ["2"]
        self.steps(20)
        self.assertEqual(self.g.started, [(2, "rerun")])
        self.g.hold = set()
        self.g.add(3, asks("tools"))
        self.assertEqual(self.turn(3), "go")

    def test_a_newer_push_replaces_a_run_that_waits_for_its_mac(self):
        went = [job("x / turn / Mac turn uvm", "completed", conclusion="success")]
        self.g.add(1, went + [job("Mac", "queued")], branch="b")
        self.g.add(2, went + [job("Mac", step="build")], branch="c")
        self.g.add(3, went + [job("Mac", "queued")], branch="d", path=".github/workflows/release.yml")
        self.g.add(4, asks("uvm"), branch="b")
        self.g.add(5, asks("uvm"), branch="c")
        self.g.add(6, asks("uvm"), branch="d", path=".github/workflows/release.yml")
        self.steps(40)
        self.assertEqual(self.g.ended, [1])
        self.assertEqual(self.g.started, [])

    def test_a_long_wait_goes_ahead(self):
        self.busy(1, 2, 3, 4, 5, 6)
        self.g.park(8, "memory", 31)
        self.g.park(9, "uvm")
        self.steps(20)
        self.assertEqual(self.g.started, [(8, "rerun")])

    def test_a_newer_run_takes_the_place_of_a_parked_one(self):
        self.busy(1, 2, 3, 4, 5, 6)
        self.g.park(8, "vmm", 9, branch="b")
        self.g.park(9, "vmm", 1, branch="b")
        self.steps(100)
        self.assertEqual(self.g.started, [(9, "rerun")])

    def test_a_replaced_run_never_comes_back(self):
        self.g.park(8, "xcode", 40, branch="b")
        self.g.add(9, [], 1, branch="b", attempt=2)
        self.steps(100)
        self.g.add(9, [job("x / turn / Mac turn xcode", "completed", conclusion="success"), job("xcode (ask 0)", "completed", "Scripts from x", "success")], 1, "completed", "success", 2, branch="b")
        self.steps(100)
        self.assertEqual(self.g.started, [])

    def test_a_newer_run_without_a_session_replaces_nobody(self):
        self.g.park(8, "vmm", 5, branch="b")
        self.g.add(9, [job("plan", "completed", conclusion="success", label=LINUX)], 1, "completed", "success", branch="b")
        self.steps(20)
        self.assertEqual(self.g.started, [(8, "rerun")])

    def test_a_newer_run_keeps_the_time_the_older_waited(self):
        self.busy(1, 2, 3, 4, 5, 6)
        self.g.park(7, "memory", 200, branch="b")
        self.g.add(8, LIVE, 100, "completed", "success", 2, branch="b")
        self.g.park(9, "memory", 50, branch="b")
        self.g.add(10, [job("plan", "completed", "x", "cancelled", LINUX)], 2, "completed", "cancelled", branch="b")
        self.g.park(11, "memory", 1, branch="b")
        self.g.park(12, "uvm", 40)
        line = m.Line(self.g, self.g.now)
        self.assertEqual([r["id"] for r, _, _ in line.waiting], [11, 12])
        self.assertEqual(line.asked(self.g.all[11]), (True, self.g.now - 3000))

    def test_each_kind_of_mac_has_its_line(self):
        self.busy(1, 2, 3, 4, 5, 6, 7)
        self.g.park(8, "uvm", 40)
        self.g.park(9, "vmm", 5, ["macos-26-intel"])
        self.g.park(10, "vmm", 5, ["macos-26-intel", MAC])
        self.steps(20)
        self.assertEqual(self.g.started, [(9, "rerun")])

    def test_who_goes_first_needs_no_place_and_the_others_wait_for_it(self):
        self.busy(1, 2, 3, 4, 5, 6, 7)
        self.g.park(8, "uvm", 50)
        self.g.park(9, "runner", 3)
        self.g.park(10, "vmm", 40, ["macos-26-intel"])
        self.g.ahead = ["runner"]
        self.steps(20)
        self.assertEqual(self.g.started, [(9, "rerun"), (10, "rerun")])
        for i in 1, 2, 3:
            self.g.all[i].update(status="completed", conclusion="success")
        self.g.all[9]["jobs"] = asks("runner")[:0] + [job("x / turn / Mac turn runner", "completed", conclusion="success"), job("runner (ask 0)", "queued"), job("runner (ask 1)", "queued")]
        self.steps(60)
        self.assertEqual(len(self.g.started), 2)
        self.g.all[9]["jobs"][1]["status"] = "in_progress"
        self.steps(20)
        self.assertEqual(self.g.started[2:], [(8, "rerun")])

    def test_a_run_taken_back_starts_again_once(self):
        self.busy(1, 2, 3, 4, 5, 6)
        self.g.add(8, [job("x / turn / Mac turn ports", "completed", conclusion="success"), job("x / ports (ask 0)", "completed", conclusion="cancelled")], 9, "completed", "cancelled", 4, branch="b")
        self.g.add(10, [job("y / turn / Mac turn ports", "completed", conclusion="success")], 5, "completed", "success", branch="b")
        self.g.ahead, self.g.back = ["9"], {8: 4}
        self.g.add(9, [job("runner (ask 0)", "queued")])
        self.steps(40)
        self.assertEqual(self.g.started, [])
        self.g.all[9]["jobs"][0]["status"] = "in_progress"
        self.g.all[1].update(status="completed", conclusion="success")
        self.steps(20)
        self.assertEqual(self.g.started, [(8, "rerun")])
        self.g.all[8].update(status="completed", conclusion="cancelled")
        self.steps(100)
        self.assertEqual(self.g.started.count((8, "rerun")), 1)

    def test_first_by_number_and_by_workflow(self):
        self.busy(1, 2, 3, 4, 5, 6)
        self.g.add(7, [job("release", "queued")], path=".github/workflows/release.yml")
        self.g.park(8, "memory", 3)
        self.g.park(9, "uvm", 50)
        self.g.ahead = ["release.yml", "8"]
        line = m.Line(self.g, self.g.now)
        self.assertEqual([r["id"] for r, _, _ in line.may_go()], [8])

    def test_a_run_somebody_cancelled_stays_so(self):
        self.g.add(8, [job("x / turn / Mac turn vmm", "completed", m.PARKED, "skipped")], status="completed", conclusion="cancelled")
        self.g.add(9, [job("x / live (ask 0)", "completed", conclusion="cancelled")], status="completed", conclusion="cancelled")
        self.steps(100)
        self.assertEqual(self.g.started, [])

    def test_a_worn_out_mac_is_replaced(self):
        self.g.add(8, LIVE)
        self.g.sha = {"8-live": "a", "next-8-1": "b", "next-404-1": "c"}
        self.steps(40)
        self.assertEqual(self.g.started, [])
        self.g.all[8].update(status="completed", conclusion="success")
        self.steps(60)
        self.assertEqual(self.g.started, [(8, "rerun")])
        self.g.all[8].update(status="completed", conclusion="success")
        self.steps(60)
        self.assertEqual(len(self.g.started), 1)

    def test_no_new_mac_for_a_run_that_somebody_ended_or_a_newer_one_replaced(self):
        self.g.add(8, LIVE, status="completed", conclusion="cancelled")
        self.g.add(9, asks("vmm"), 9, "completed", "success", branch="b")
        self.g.add(10, asks("vmm"), 1, "completed", "success", branch="b")
        self.g.sha = {"next-8-1": "a", "next-9-1": "b"}
        self.steps(60)
        self.assertEqual(self.g.started, [])

    def test_what_takes_a_place(self):
        run = {"run_attempt": 1, "run_started_at": text(T0)}
        for want, jobs in ((1, LIVE), (1, [job("x / k (ask 0)", "queued"), job("x / k (ask 1)", "queued")]),
                           (0, [job("x / k (ask 0)", "completed", conclusion="success"), job("x / k (ask 1)", "queued")]),
                           (2, [job("uvm recovery %d" % n, "queued" if n else "in_progress") for n in range(9)]),
                           (1, [job("x / turn / Mac turn vmm", "completed", conclusion="success")]),
                           (0, [job("x / turn / Mac turn vmm", "completed", conclusion="skipped")]), (0, asks("vmm"))):
            self.assertEqual(sum(m.macs(run, jobs, T0 + 60).values()), want, jobs)
        self.assertEqual(m.macs(run, [job("x / turn / Mac turn vmm", "completed", conclusion="success")], T0 + 1000), {})
        self.assertEqual(m.macs(dict(run, run_attempt=2), [job("check", label=LINUX)], T0 + 60), {MAC: 1})


class HandOver(Case):
    def desks(self, **states):
        for i, status in states.items():
            self.g.add(int(i[1:]), DESK, status=status, conclusion="cancelled" if status == "completed" else None, path="session-watch.yml")
        self.g.runs_of = lambda workflow: [r for r in self.g.all.values() if r["path"] == workflow]

    def test_a_desk_that_waits_takes_over(self):
        self.desks(d5="completed", d6="in_progress", d7="pending")
        m.hand_over(self.d, self.g, 6)
        self.assertEqual(self.g.started, [])

    def test_otherwise_an_earlier_one_starts_again(self):
        self.desks(d4="completed", d5="completed", d6="in_progress")
        m.hand_over(self.d, self.g, 6)
        self.assertEqual(self.g.started, [(5, "rerun")])

    def test_without_one_whoever_waits_goes(self):
        self.busy(*range(11, 18))
        self.g.park(8, "memory")
        self.steps(20)
        self.desks(d6="in_progress")
        m.hand_over(self.d, self.g, 6)
        self.assertEqual(self.g.started, [(8, "rerun")])


class Watch(Case):
    def test_a_silent_session_starts_again(self):
        self.busy(7)
        self.steps(120)
        self.assertEqual(self.g.ended, [])
        self.steps(60)
        self.assertEqual((self.g.ended, self.g.started), ([7], [(7, "rerun")]))

    def test_a_session_that_logs_is_left_alone(self):
        self.busy(7)
        for n in range(30):
            self.g.sha["7-live"] = str(n)
            self.steps(100)
        self.assertEqual(self.g.ended, [])

    def test_it_gives_up_in_the_end(self):
        self.busy(7)
        self.steps(3000)
        self.assertEqual(len(self.g.started), m.RETRIES)
        self.assertIn("run 7: it lost its Mac 6 times, that was the last try", self.said)

    def test_a_run_that_gets_on_is_started_again_each_time(self):
        self.busy(7)
        for n in range(12):
            self.g.files["7-live"] = ["ready.txt", "0%02d.log" % n, "0%02d-lost2.log" % n, "003-lost1.log"]
            self.steps(260)
        self.assertGreater(len(self.g.started), 2 * m.RETRIES)

    def test_a_script_that_always_loses_its_mac_is_given_up_by_a_new_desk_too(self):
        self.busy(7)
        self.g.files["7-live"] = ["040.log", "041.log"] + ["041-lost%d.log" % n for n in range(1, 6)]
        self.steps(300)
        self.assertEqual((self.g.ended, self.g.started), ([7], []))
        self.assertIn("run 7: script 041 lost its Mac 6 times, that was the last try", self.said)

    def cut(self, i, silent, name="x / live (ask 0)", **more):
        self.g.add(i, [job(name, "completed", "Scripts from vmm/live", "cancelled")], status="completed", conclusion="cancelled", attempt=2, **more)
        self.g.pushed["%d-live" % i] = self.g.now - silent

    def test_a_new_desk_starts_what_the_old_one_only_ended(self):
        self.cut(7, 130)
        self.steps(100)
        self.assertEqual(self.g.started, [(7, "rerun")])

    def test_a_new_desk_leaves_what_somebody_else_cancelled(self):
        self.cut(7, 30)
        self.cut(8, 500, branch="b")
        self.g.add(9, LIVE, attempt=2, branch="b")
        self.g.sha["9-live"] = "a"
        self.steps(100)
        self.assertEqual(self.g.started, [])

    def test_a_start_that_github_refuses_is_tried_again(self):
        self.busy(7)
        again, tries = self.g.again, []
        def refuse(i, how):
            tries.append(i)
            if len(tries) < 3:
                raise OSError("502")
            again(i, how)
        self.g.again = refuse
        for _ in range(12):
            try:
                self.steps(20)
            except OSError:
                pass
        self.assertEqual(self.g.started, [(7, "rerun")])

    def test_a_log_from_before_the_scripts_began_says_nothing(self):
        self.busy(7)
        self.g.all[7]["jobs"] = [dict(j, steps=[dict(s, started_at=text(T0)) for s in j["steps"]]) for j in LIVE]
        self.g.pushed["7-live"] = T0 - 50
        self.steps(3000)
        self.assertEqual(self.g.ended, [])

    def test_xcode_has_more_time(self):
        self.g.add(7, [job("xcode (ask 1)", step="Scripts from recovery-xcode/live")])
        self.g.sha["7-xcode"] = "a"
        self.steps(200)
        self.assertEqual(self.g.ended, [])
        self.steps(60)
        self.assertEqual(self.g.ended, [7])

    def test_a_session_that_builds_is_not_silent(self):
        self.g.add(8, [job("x / live (ask 0)", step="OpenCore files and uvm-vmm")])
        self.assertTrue(self.steps(4000))
        self.assertEqual(self.g.ended, [])

    def test_the_package_test_keeps_its_build(self):
        self.g.add(7, [job("Installed PKG boots macOS recovery with uvm-vmm (Intel)", step="Recovery base round trip (build, pull, run)")])
        self.steps(3000)
        self.assertEqual(self.g.ended, [])
        self.g.sha["7-vmm"] = "a"
        self.steps(200)
        self.assertEqual(self.g.started, [(7, "rerun-failed-jobs")])

    def test_the_package_test_on_macos_26_has_its_own_log(self):
        self.g.add(7, [job("Installed PKG boots macOS recovery with uvm-vmm (Intel, macos-%d-intel)" % n, step="Recovery base round trip (full)") for n in (15, 26)])
        self.assertEqual(sorted(m.sessions(self.g.jobs(7))), ["vmm", "vmm-26"])

    def test_a_run_that_never_got_a_mac_starts_again(self):
        self.g.add(7, [job("x / live (ask 0)", "queued")], status="queued")
        self.steps(40)
        self.g.add(7, [job("x / live (ask 0)", "completed", conclusion="cancelled")], status="completed", conclusion="failure")
        self.steps(20)
        self.assertEqual(self.g.started, [(7, "rerun")])

    def test_one_that_ended_or_was_cancelled_does_not(self):
        for end in "success", "cancelled", "failure":
            self.setUp()
            self.busy(7)
            self.steps(40)
            self.g.add(7, [job("x / live (ask 0)", "completed", "Scripts from vmm/live", end), job("x / live (ask 1)", "completed", conclusion="cancelled")], status="completed", conclusion=end)
            self.steps(60)
            self.assertEqual(self.g.started, [], end)

    def test_it_ends_when_there_is_nothing_to_do(self):
        self.g.add(7, [job("inspect (first-24A335)", label=LINUX)])
        self.assertTrue(self.steps(m.IDLE - 20))
        self.assertFalse(self.steps(40))


if __name__ == "__main__":
    unittest.main()
