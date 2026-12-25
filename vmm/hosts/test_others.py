#!/usr/bin/env python3
"""Tests others.py on a list of processes such as GitHub's Macs have."""
import os, sys, unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import others

LIST = """    1     0      10:00 /sbin/launchd
  114     1      10:00 /usr/libexec/diskarbitrationd
  984     1   01:00:00 /opt/hca/hosted-compute-agent
  990   984      05:00 /var/folders/x/T/provjobd588691099
  996   984      05:00 /Users/runner/actions-runner/cached/bin/Runner.Listener run
 1002   996      05:00 /Users/runner/actions-runner/cached/bin/Runner.Worker spawnclient 143 146
 3593  1002      04:00 /bin/bash vmm/ci/live.sh
 3600  3593      04:00 /x/uvm-vmm-core -c 4
  263     1      10:00 /System/Library/Frameworks/CoreServices.framework/Frameworks/Metadata.framework/Versions/A/Support/mds_stores
 4015     1      00:30 /System/Library/Frameworks/CoreServices.framework/Frameworks/Metadata.framework/Versions/A/Support/mdworker_shared
10354     1      02:51 /bin/bash /Library/Application Support/Veertu/Anka/addons/ankaupd.sh
11172 10354      00:01 /bin/bash /Library/Application Support/Veertu/Anka/addons/ankaupd.sh
11173 11172      00:01 diskutil info disk0"""


class Others(unittest.TestCase):
    def test_who_belongs_to_whom(self):
        found = others.families(LIST)
        self.assertEqual({n: [p for p, _ in v] for n, v in found.items()},
                         {"launchd and ended": [1], "diskarbitrationd": [114], "agent": [984, 996], "provjobd": [990], "mds": [263, 4015], "ankaupd": [10354, 11172, 11173]})

    def test_percent_of_its_life_then_since_the_last_call(self):
        found = {"ankaupd": [(5, 100)]}
        parts, state = others.report(found, lambda pid: 70.0, {}, 1000.0)
        self.assertEqual(parts, ["ankaupd 70% (100 s old)"])
        self.assertEqual(others.report(found, lambda pid: 75.0, state, 1050.0)[0], ["ankaupd 10% (100 s old)"])

    def test_a_program_that_has_ended(self):
        self.assertEqual(others.report({"mds": [(5, 9)]}, lambda pid: None, {}, 1.0)[0], ["mds 0% (9 s old)"])

    def test_elapsed(self):
        self.assertEqual([others.elapsed(t) for t in ("00:01", "02:51", "01:00:00", "2-00:00:05")], [1, 171, 3600, 172805])


if __name__ == "__main__":
    unittest.main()
