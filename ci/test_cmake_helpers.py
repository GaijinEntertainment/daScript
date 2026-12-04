#!/usr/bin/env python3
"""Tests for the test-list helpers in cmake/das_lane.cmake, run through `cmake -P`.

Run: python3 ci/test_cmake_helpers.py
"""
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LANE = os.path.join(ROOT, "cmake", "das_lane.cmake").replace(os.sep, "/")


class UnderscorePrefixedTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def select(self, call, source_dir, files):
        script = os.path.join(self.tmp, "t.cmake")
        with open(script, "w") as f:
            f.write(f'set(PROJECT_SOURCE_DIR "{source_dir}")\n')
            f.write(f'include("{LANE}")\n')
            f.write("set(L {})\n".format(" ".join(f'"{p}"' for p in files)))
            f.write(f"{call}(L)\n")
            f.write('message("RESULT=${L}")\n')
        r = subprocess.run(["cmake", "-P", script], cwd=self.tmp, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        line = [l for l in r.stderr.splitlines() if l.startswith("RESULT=")]
        self.assertEqual(len(line), 1, r.stderr)
        value = line[0][len("RESULT="):]
        return value.split(";") if value else []

    # a runner checks the tree out under `_work`: the old `EXCLUDE REGEX "/_"` matched that
    # folder in every absolute path and emptied the list
    TREE = "/home/runner/actions-runner/_work/daScript/daScript"
    FILES = [
        TREE + "/tests/language/a.das",
        TREE + "/tests/language/_helper.das",
        TREE + "/dastest/tests/_fixtures/b.das",
        "tests/linq/c.das",
        "tests/linq/_mod.das",
    ]

    def test_drop_keeps_the_entry_points_of_a_tree_under_an_underscore_folder(self):
        self.assertEqual(self.select("das_drop_underscore_prefixed", self.TREE, self.FILES),
                         [self.TREE + "/tests/language/a.das", "tests/linq/c.das"])

    def test_keep_selects_exactly_the_underscore_prefixed_entries(self):
        self.assertEqual(self.select("das_keep_underscore_prefixed", self.TREE, self.FILES),
                         [self.TREE + "/tests/language/_helper.das",
                          self.TREE + "/dastest/tests/_fixtures/b.das",
                          "tests/linq/_mod.das"])

    def test_an_empty_list_stays_empty(self):
        self.assertEqual(self.select("das_drop_underscore_prefixed", self.TREE, []), [])


if __name__ == "__main__":
    unittest.main()
