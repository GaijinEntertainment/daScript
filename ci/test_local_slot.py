#!/usr/bin/env python3
"""Fixture tests for ci/local_slot.sh -- a self-hosted runner's local cache slot.

Each test stages a workspace and a DASCI_CACHE folder in a tempdir and runs the script from the
workspace, the way a workflow step runs it from the checkout.

Run: python3 ci/test_local_slot.py
"""
import os
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "local_slot.sh")


def find_bash():
    # the Windows runner runs the script under Git's bash (its cygpath branch); the `bash` on a
    # Windows PATH can be WSL's, which sees neither the script's Windows path nor DASCI_CACHE's
    if os.name == "nt":
        git = shutil.which("git")
        if git:
            for rel in (("..", "bin", "bash.exe"), ("..", "..", "bin", "bash.exe")):
                cand = os.path.normpath(os.path.join(os.path.dirname(git), *rel))
                if os.path.isfile(cand):
                    return cand
    return shutil.which("bash") or "bash"


BASH = find_bash()


class LocalSlotTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.work = os.path.join(self.tmp, "work")
        self.cache = os.path.join(self.tmp, "cache")
        os.makedirs(self.work)

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def put(self, root, rel, text="x"):
        path = os.path.join(root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)

    def run_slot(self, *args, cache=True):
        env = dict(os.environ)
        env.pop("DASCI_CACHE", None)
        if cache:
            env["DASCI_CACHE"] = self.cache
        return subprocess.run([BASH, SCRIPT, *args], cwd=self.work, env=env,
                              capture_output=True, text=True)

    def slot_files(self, slot):
        base = os.path.join(self.cache, slot)
        return sorted(os.path.relpath(os.path.join(d, f), base).replace(os.sep, "/")
                      for d, _, files in os.walk(base) for f in files)

    def test_save_then_restore_round_trips_folders_and_globbed_folders(self):
        self.put(self.work, ".cache/daslang/test_cache/a.json")
        self.put(self.work, ".cache/daslang/_anon_1/f.dll")
        self.put(self.work, ".cache/daslang/_anon_2/g.dll")
        self.put(self.work, ".cache/daslang/module_cache/m.bin")
        r = self.run_slot("save", "daslang/build-x", ".cache/daslang/test_cache", ".cache/daslang/_anon_*")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.slot_files("daslang/build-x"),
                         ["_anon_1/f.dll", "_anon_2/g.dll", "test_cache/a.json"])
        shutil.rmtree(os.path.join(self.work, ".cache"))
        r = self.run_slot("restore", "daslang/build-x", ".cache/daslang/test_cache", ".cache/daslang/_anon_*")
        self.assertEqual(r.returncode, 0, r.stderr)
        for rel in ("test_cache/a.json", "_anon_1/f.dll", "_anon_2/g.dll"):
            self.assertTrue(os.path.isfile(os.path.join(self.work, ".cache/daslang", rel)), rel)
        self.assertFalse(os.path.exists(os.path.join(self.work, ".cache/daslang/module_cache")))

    def test_restore_of_a_missing_slot_restores_nothing_and_succeeds(self):
        r = self.run_slot("restore", "vcpkg-x64", "vcpkg")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.work, "vcpkg")))

    def test_save_swaps_the_slot_in_whole(self):
        self.put(self.work, "vcpkg/old.txt")
        self.assertEqual(self.run_slot("save", "vcpkg-x64", "vcpkg").returncode, 0)
        shutil.rmtree(os.path.join(self.work, "vcpkg"))
        self.put(self.work, "vcpkg/new.txt")
        self.assertEqual(self.run_slot("save", "vcpkg-x64", "vcpkg").returncode, 0)
        self.assertEqual(self.slot_files("vcpkg-x64"), ["vcpkg/new.txt"])
        leftovers = [n for n in os.listdir(self.cache) if n.endswith((".new", ".old"))]
        self.assertEqual(leftovers, [])

    def start_under_lock(self, how, *args):
        import fcntl
        lock = os.path.join(self.cache, "s.lock")
        os.makedirs(self.cache, exist_ok=True)
        held = open(lock, "w")
        self.addCleanup(held.close)
        fcntl.flock(held, how)
        job = subprocess.Popen([BASH, SCRIPT, *args], cwd=self.work, stdout=subprocess.DEVNULL,
                               env=dict(os.environ, DASCI_CACHE=self.cache))
        self.addCleanup(job.wait)
        self.addCleanup(job.kill)
        return held, job

    @unittest.skipUnless(shutil.which("flock"), "no flock here: the script takes no lock")
    def test_a_save_and_a_restore_wait_for_another_jobs_save(self):
        import fcntl
        self.put(self.work, "d/a.txt")
        for mode in ("save", "restore"):
            held, job = self.start_under_lock(fcntl.LOCK_EX, mode, "s", "d")
            with self.assertRaises(subprocess.TimeoutExpired, msg=mode):
                job.wait(timeout=1)
            held.close()
            self.assertEqual(job.wait(timeout=60), 0, mode)

    @unittest.skipUnless(shutil.which("flock"), "no flock here: the script takes no lock")
    def test_a_save_waits_for_a_restore_and_two_restores_run_together(self):
        import fcntl
        self.put(self.work, "d/a.txt")
        held, job = self.start_under_lock(fcntl.LOCK_SH, "save", "s", "d")
        with self.assertRaises(subprocess.TimeoutExpired):
            job.wait(timeout=1)
        held.close()
        self.assertEqual(job.wait(timeout=60), 0)
        held, job = self.start_under_lock(fcntl.LOCK_SH, "restore", "s", "d")
        self.assertEqual(job.wait(timeout=60), 0)

    def test_a_job_without_dasci_cache_fails(self):
        r = self.run_slot("save", "vcpkg-x64", "vcpkg", cache=False)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("DASCI_CACHE is not set", r.stderr)

    def test_an_unknown_mode_fails(self):
        r = self.run_slot("refresh", "vcpkg-x64", "vcpkg")
        self.assertEqual(r.returncode, 2, r.stderr)


if __name__ == "__main__":
    unittest.main()
