#!/usr/bin/env python3
"""Tests turn.jq, the order in which sessions get Macs."""
import json, os, subprocess, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ORDER = "uvm arm64 checks hostbase versions ports runner vmm channel xcode tools memory"


def ago(minutes):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 60 * minutes))


def job(run, name, status, conclusion=None, label="macos-15-intel", started=1, ended=None):
    return {"run_id": run, "name": name, "status": status, "conclusion": conclusion, "labels": [label],
            "created_at": ago(started), "started_at": ago(started), "completed_at": ended is not None and ago(ended) or None}


def waiting(run, stream, minutes):
    return job(run, "turn / Mac turn " + stream, "in_progress", label="ubuntu-latest", started=minutes)


def running(*runs):
    return [job(r, "x / live (ask 0)", "in_progress") for r in runs]


def goes(jobs, run, stream, line=3):
    out = subprocess.run(["jq", "-r", "--arg", "order", ORDER, "--arg", "run", str(run), "--arg", "stream", stream, "--argjson", "line_max", str(line),
                          "--argjson", "age", "30", "-f", os.path.join(HERE, "turn.jq")], input=json.dumps(jobs), capture_output=True, text=True, check=True)
    return out.stdout.startswith("go")


class Turn(unittest.TestCase):
    def test_a_free_place_goes_to_the_first_in_order(self):
        jobs = running(1, 2) + [waiting(3, "xcode", 9), waiting(4, "uvm", 1)]
        self.assertEqual([goes(jobs, 3, "xcode"), goes(jobs, 4, "uvm")], [False, True])

    def test_nobody_goes_when_the_line_is_full(self):
        self.assertFalse(goes(running(1, 2, 3) + [waiting(4, "uvm", 1)], 4, "uvm"))

    def test_two_places_serve_two(self):
        jobs = running(1) + [waiting(3, "memory", 9), waiting(4, "uvm", 1), waiting(5, "vmm", 1)]
        self.assertEqual([goes(jobs, 3, "memory"), goes(jobs, 4, "uvm"), goes(jobs, 5, "vmm")], [False, True, True])

    def test_a_long_wait_goes_ahead(self):
        jobs = running(1, 2) + [waiting(3, "hostbase", 31), waiting(4, "uvm", 1), waiting(5, "memory", 35)]
        self.assertEqual([goes(jobs, 3, "hostbase"), goes(jobs, 4, "uvm"), goes(jobs, 5, "memory")], [False, False, True])

    def test_two_asks_are_one_session(self):
        jobs = running(1) + [job(1, "x / live (ask 1)", "queued"), job(2, "x / kboot (ask 0)", "queued"), job(2, "x / kboot (ask 1)", "queued")]
        self.assertTrue(goes(jobs + [waiting(3, "uvm", 1)], 3, "uvm"))

    def test_a_long_list_of_jobs_takes_two_places(self):
        jobs = [job(1, "uvm recovery %d" % n, "queued" if n else "in_progress") for n in range(9)]
        self.assertTrue(goes(jobs + [waiting(3, "uvm", 1)], 3, "uvm"))
        self.assertFalse(goes(jobs + running(2) + [waiting(3, "uvm", 1)], 3, "uvm"))

    def test_a_spare_left_over_holds_no_place(self):
        jobs = running(1, 2) + [job(3, "x / live (ask 0)", "completed", "success", ended=1), job(3, "x / live (ask 1)", "queued")]
        self.assertTrue(goes(jobs + [waiting(4, "uvm", 1)], 4, "uvm"))

    def test_one_that_has_just_left_holds_its_place(self):
        left = job(3, "turn / Mac turn vmm", "completed", "success", "ubuntu-latest", 5, 1)
        jobs = running(1, 2) + [left, waiting(4, "uvm", 1)]
        self.assertFalse(goes(jobs, 4, "uvm"))
        self.assertFalse(goes(jobs + [job(3, "x / live (ask 0)", "queued")], 4, "uvm"))
        self.assertTrue(goes(running(1, 2) + [dict(left, completed_at=ago(4)), waiting(4, "uvm", 1)], 4, "uvm"))

    def test_two_streams_of_one_run_wait_apart(self):
        jobs = running(1, 2) + [waiting(3, "channel", 1), waiting(3, "vmm", 1)]
        self.assertEqual([goes(jobs, 3, "channel"), goes(jobs, 3, "vmm")], [False, True])

    def test_an_unknown_stream_comes_last(self):
        self.assertFalse(goes(running(1, 2) + [waiting(3, "new", 9), waiting(4, "hostbase", 1)], 3, "new"))


if __name__ == "__main__":
    unittest.main()
