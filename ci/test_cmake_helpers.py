#!/usr/bin/env python3
"""Tests for the test-list helpers in cmake/das_lane.cmake and the gate mode of
web/build_site_wasm.cmake, run through `cmake -P`.

Run: python3 ci/test_cmake_helpers.py
"""
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LANE = os.path.join(ROOT, "cmake", "das_lane.cmake").replace(os.sep, "/")
SITE_WASM = os.path.join(ROOT, "web", "build_site_wasm.cmake")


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


@unittest.skipIf(os.name == "nt", "the stub tools are shell scripts")
class SiteWasmGateTest(unittest.TestCase):
    PROGRAMS = ["arcanoid", "pacman", "boulder-dash", "river_run", "storyteller"]
    # `release wasm --root <r> --out <o>` leaves <o>/<name>/<name>.wasm, as daspkg does
    DASLANG = """#!/bin/sh
[ "$3" = release ] || exit 0
name=$(basename "$6")
echo "$name" >> released.txt
[ "$name" = "$STUB_FAILS" ] && exit 1
[ "$name" = "$STUB_RENAMED" ] && exit 0
mkdir -p "$8/$name" && : > "$8/$name/$name.wasm"
"""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.stub("daslang", self.DASLANG)
        self.stub("emcmake", "#!/bin/sh\n")

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def stub(self, name, text):
        path = os.path.join(self.tmp, name)
        with open(path, "w") as f:
            f.write(text)
        os.chmod(path, 0o755)

    def gate(self, **stub_env):
        env = dict(os.environ, PATH=self.tmp + os.pathsep + os.environ["PATH"], **stub_env)
        r = subprocess.run(["cmake", f"-DDASLANG={self.tmp}/daslang", f"-DROOT={self.tmp}", "-DGATE=ON",
                            "-P", SITE_WASM], cwd=self.tmp, env=env, capture_output=True, text=True)
        with open(os.path.join(self.tmp, "released.txt")) as f:
            self.assertEqual(f.read().split(), self.PROGRAMS, r.stderr)
        return r

    def assert_red_naming_only(self, r, root):
        self.assertNotEqual(r.returncode, 0, r.stderr)
        self.assertIn(f"::error::the site's wasm build of these programs failed: {root}\n", r.stderr)

    def test_the_gate_is_green_when_every_program_builds(self):
        r = self.gate()
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_a_program_that_does_not_build_is_red_and_named(self):
        self.assert_red_naming_only(self.gate(STUB_FAILS="river_run"), "examples/games/river_run")

    def test_a_program_built_under_another_name_is_red_and_named(self):
        self.assert_red_naming_only(self.gate(STUB_RENAMED="pacman"), "examples/games/pacman")


if __name__ == "__main__":
    unittest.main()
