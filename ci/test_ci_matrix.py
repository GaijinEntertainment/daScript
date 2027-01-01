#!/usr/bin/env python3
"""Pins the per-PR and nightly job matrices ci_matrix.py emits, and the workflow shapes that
consume them."""
import contextlib
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import box_free  # noqa: E402
import ci_matrix  # noqa: E402

WORKFLOWS = os.path.join(os.path.dirname(HERE), ".github", "workflows")


def names(cells):
    # the fast-math cell is a Release/none cell too, so its flag has to reach the name; a
    # sanitizer cell is one job per phase, so the phase does too
    return sorted("%s-%s-%s-%s%s%s" % (c["target"], c["architecture"], c["cmake_preset"], c["sanitizers"],
                                       "-fastmath" if c.get("fast_math") == "ON" else "",
                                       "" if c.get("phase", "all") == "all" else "-" + c["phase"])
                  for c in cells)


PR_BUILD = sorted([
    "linux-64-Debug-none", "linux-64-Release-none",
    "linux_arm-64-Debug-none", "linux_arm-64-Release-none",
    "darwin15-arm64-Debug-none", "darwin15-arm64-Release-none",
    "darwin26-arm64-Debug-none", "darwin26-arm64-Release-none",
    "windows-32-Release-none", "windows-64-Release-none",
])
NIGHTLY_ONLY_BUILD = sorted(
    ["windows-64-Debug-none-compile", "linux-64-Release-none-fastmath"]
    + ["linux-64-Release-%s-%s" % (san, phase) for san in ("asan", "tsan", "ubsan")
       for phase in ("tests", "slow", "backend")])


class BuildMatrix(unittest.TestCase):
    def test_per_pr_cells(self):
        self.assertEqual(names(ci_matrix.build_cells(False)), PR_BUILD)

    def test_nightly_adds_exactly_the_slow_cells(self):
        release = [n for n in PR_BUILD if "-Release-" in n]
        self.assertEqual(names(ci_matrix.build_cells(True)), sorted(release + NIGHTLY_ONLY_BUILD))

    def test_nightly_only_cells_are_marked(self):
        marked = names(c for c in ci_matrix.build_cells(True) if c.get("nightly_only") == "ON")
        self.assertEqual(marked, NIGHTLY_ONLY_BUILD)
        self.assertFalse(any(c.get("nightly_only") for c in ci_matrix.build_cells(False)))

    def test_every_cell_names_a_runner_and_a_generator(self):
        for cell in ci_matrix.build_cells(True):
            self.assertTrue(cell.get("runner"), cell)
            self.assertEqual(cell.get("cmake_generator"), "Ninja", cell)
            self.assertEqual(cell.get("build_system"), "cmake", cell)

    def test_windows_release_64_is_the_llvm_free_gate(self):
        cell = [c for c in ci_matrix.build_cells(False)
                if c["target"] == "windows" and c["architecture"] == 64 and c["cmake_preset"] == "Release"][0]
        self.assertEqual((cell["llvm_disabled"], cell["jit_disabled"]), ("ON", "ON"))

    def test_release_cells_carry_archive_fields(self):
        for cell in ci_matrix.build_cells(False):
            self.assertIn("release_target", cell, cell)
            self.assertIn("release_arch", cell, cell)
            self.assertIn("archive_ext", cell, cell)

    def test_sanitizer_cells_carry_no_archive_fields(self):
        for cell in ci_matrix.build_cells(True):
            if cell["sanitizers"] != "none":
                self.assertNotIn("release_target", cell, cell)
                self.assertEqual(cell["build_name"], "linux_" + cell["sanitizers"])

    def test_only_sanitizer_cells_split_into_phases(self):
        # build.yml gates its three test steps on the phase; a cell that ran none of them would be
        # a build with no signal, and a non-sanitizer cell split would multiply the per-PR matrix.
        # windows 64 Debug is the one cell that runs none of the three: its signal is the compile
        for cell in ci_matrix.build_cells("schedule"):
            if cell["sanitizers"] != "none":
                self.assertIn(cell["phase"], ("tests", "slow", "backend"), cell)
            elif (cell["target"], cell["cmake_preset"]) == ("windows", "Debug"):
                self.assertEqual(cell["phase"], "compile", cell)
            else:
                self.assertEqual(cell["phase"], "all", cell)

    def test_the_compile_only_cell_has_a_step_that_compiles(self):
        # a phase no step's condition names is a job that configures and goes green
        text = open(os.path.join(WORKFLOWS, "build_matrix.yml"), encoding="utf-8").read()
        block = re.search(r"- name: \"Compile\"\n((?:      .*\n)+)", text)
        self.assertTrue(block, "build_matrix.yml has no Compile step")
        self.assertIn("if: matrix.phase == 'compile'", block.group(1))
        self.assertIn("cmake --build ./build", block.group(1))
        self.assertLess(text.index('- name: "Compile"'), text.index('- name: "Save sccache objects"'))

    def test_the_compile_only_cell_uses_no_sccache_and_keeps_no_slot(self):
        # a Debug slot takes 3 of the 40 GB of the repository's cache quota, for a cell that runs once a day
        for cell in ci_matrix.build_cells(True):
            if cell["target"] == "windows":
                (self.assertNotIn if cell["phase"] == "compile" else self.assertIn)(
                    "COMPILER_LAUNCHER=sccache", cell["cmake_extra"], cell)
        text = open(os.path.join(WORKFLOWS, "build_matrix.yml"), encoding="utf-8").read()
        for step in ("Restore sccache objects", "Save sccache objects", "Prune older sccache slots"):
            condition = re.search(r'- name: "%s"\n +if: (.*)\n' % step, text).group(1)
            self.assertIn("matrix.phase != 'compile'", condition, step)

    def test_every_sccache_slot_is_bounded(self):
        # sccache's default bound is 10G a slot; an unbounded slot grows to it and evicts the
        # slots the nightly cells save once a day
        for name in ("build_matrix.yml", "extended_checks.yml"):
            text = open(os.path.join(WORKFLOWS, name), encoding="utf-8").read()
            self.assertGreaterEqual(text.count('echo "SCCACHE_CACHE_SIZE='), 2, name)

    def test_the_linux_x86_cells_and_no_other_build_jit_code_for_one_cpu_class(self):
        # without it a DLL carries its runner's own CPU in the key, and the slot serves no other model
        for nightly in (False, True):
            for cell in ci_matrix.build_cells(nightly):
                (self.assertIn if cell["target"] == "linux" else self.assertNotIn)(
                    " -DDAS_TEST_JIT_CPU_CLASS=x86-avx2", cell["cmake_extra"], cell)
        tree = os.path.dirname(HERE)
        with open(os.path.join(tree, "tests", "CMakeLists.txt"), encoding="utf-8") as f:
            self.assertIn("        if(DAS_TEST_JIT_CPU_CLASS)\n"
                          "            list(APPEND _DAS_JIT_FLAGS --jit-target-arch=${DAS_TEST_JIT_CPU_CLASS})\n", f.read())
        with open(os.path.join(tree, "daslib", "cpu_class.das"), encoding="utf-8") as f:
            self.assertIn("JitCpuClass(klass = CpuClass.x86_avx2,", f.read())

    def test_one_per_pr_cell_prints_vector_lanes_with_a_host_separator(self):
        # a test that pins das's default "," passes everywhere else and fails only in a host
        cells = [c for c in ci_matrix.build_cells(False) if "-DDAS_PRINT_VEC_SEPARATOR=" in c["cmake_extra"]]
        self.assertEqual([(c["target"], c["cmake_preset"]) for c in cells], [("linux", "Debug")])
        self.assertIn(""" '-DDAS_PRINT_VEC_SEPARATOR=", "'""", cells[0]["cmake_extra"])

    def test_half_speed_sweeps_carry_raised_watchdogs(self):
        # the sanitizer cells run their sweeps at half speed and lose the default whole-suite
        # watchdog to runner variance; every other cell keeps the defaults, so a hang still
        # fails fast where the sweep is quick
        for cell in ci_matrix.build_cells(True):
            slow = cell["sanitizers"] != "none"
            for flag in ("-DDAS_TEST_TIMEOUT=3600", "-DDAS_TEST_TIMEOUT_ISOLATED=7200",
                         "-DDAS_TEST_TIMEOUT_AOT=3600"):
                (self.assertIn if slow else self.assertNotIn)(flag, cell["cmake_extra"], cell)
        for cell in ci_matrix.build_cells(False):
            self.assertNotIn("DAS_TEST_TIMEOUT", cell["cmake_extra"], cell)


class SelfHostedBuildCells(unittest.TestCase):
    def named(self, nightly):
        return [(c["target"], c["architecture"], c["cmake_preset"], c["self_hosted_label"],
                 c.get("self_hosted_pr_only"))
                for c in ci_matrix.build_cells(nightly) if "self_hosted_label" in c]

    def test_only_the_linux_and_win64_release_cells_name_a_self_hosted_label(self):
        win64 = ("windows", 64, "Release", "dasci-win")
        self.assertEqual(self.named(False), [("linux", 64, "Release", "dasci", "ON"), (*win64, "ON")])
        self.assertEqual(self.named(True), [(*win64, None)])

    def test_the_vcpkg_entry_of_each_windows_architecture_is_saved_by_a_hosted_cell(self):
        # a cell on the self-hosted runner saves no GitHub entry, and every hosted Windows job restores these
        text = open(os.path.join(WORKFLOWS, "build_matrix.yml"), encoding="utf-8").read()
        save = re.search(r'- name: "Save vcpkg \+ openssl"\n +if: (.*)\n', text).group(1)
        self.assertIn("github.ref == 'refs/heads/master'", save)
        self.assertIn("matrix.cmake_preset == (matrix.architecture == 32 && 'Release' || 'Debug')", save)
        for architecture, preset in ((32, "Release"), (64, "Debug")):
            savers = [c for c in ci_matrix.build_cells(True) if (c["target"], c["architecture"], c["cmake_preset"])
                      == ("windows", architecture, preset)]
            self.assertEqual(len(savers), 1, (architecture, preset))
            self.assertNotIn("self_hosted_label", savers[0])


# the cells of every lane extended_checks.yml can run
EXTENDED_LANES = [ci_matrix.extended_cells(False), ci_matrix.extended_cells(False, hosted=True),
                  ci_matrix.extended_cells(True), ci_matrix.extended_seed_cells()]


class ExtendedMatrix(unittest.TestCase):
    def test_per_pr_is_one_job_on_the_self_hosted_runner_and_two_on_hosted_ones(self):
        cells = ci_matrix.extended_cells(False)
        self.assertEqual([(c["target"], c["role"]) for c in cells], [("linux", "pr")])
        cells = ci_matrix.extended_cells(False, hosted=True)
        self.assertEqual([(c["target"], c["role"]) for c in cells], [("linux", "core"), ("linux", "modules")])

    def test_the_one_job_builds_what_the_two_build(self):
        with open(os.path.join(HERE, "CMakeLists.txt"), encoding="utf-8") as f:
            text = f.read()
        members = dict(re.findall(r'^das_lane_group\(run_extended_(pr|core|modules) "[^"]+" (.*)\)$', text, re.M))
        self.assertEqual(members, {"pr": "${DAS_EXTENDED_CORE} ${DAS_EXTENDED_MODULES}",
                                   "core": "${DAS_EXTENDED_CORE}", "modules": "${DAS_EXTENDED_MODULES}"})

    def test_nightly_is_one_full_job_on_linux_and_two_halves_on_windows(self):
        cells = ci_matrix.extended_cells(True)
        self.assertEqual([(c["target"], c["role"]) for c in cells],
                         [("linux", "all"), ("windows", "all_core"), ("windows", "all_modules")])

    def test_every_role_names_a_group_and_the_two_halves_make_the_whole(self):
        with open(os.path.join(HERE, "CMakeLists.txt"), encoding="utf-8") as f:
            text = f.read()
        for cells in EXTENDED_LANES:
            for cell in cells:
                self.assertIn("das_lane_group(run_extended_%s " % cell["role"], text)
        self.assertIn("set(_extended_all_modules ${_extended_all})\n"
                      "list(REMOVE_ITEM _extended_all_modules ${DAS_EXTENDED_CORE} ${DAS_EXTENDED_NIGHTLY})\n"
                      "set(_extended_all_core ${_extended_all})\n"
                      "list(REMOVE_ITEM _extended_all_core ${_extended_all_modules})\n", text)
        self.assertRegex(text, r"das_lane_group\(run_extended_all_core \"[^\"]+\" \$\{_extended_all_core\}\)")
        self.assertRegex(text, r"das_lane_group\(run_extended_all_modules \"[^\"]+\" \$\{_extended_all_modules\}\)")

    def test_only_a_lane_that_runs_the_aot_subset_builds_it(self):
        """Every dastest target depends on dastest_cache_guard, so a binary it hashes is a binary
        every extended cell builds. The subset binary is hashed by a guard of its own, over a
        folder inside the cache: the main guard's drop takes it too, and the slot carries it."""
        tree = os.path.dirname(HERE)
        with open(os.path.join(tree, "CMakeLists.txt"), encoding="utf-8") as f:
            top = f.read()
        hashed = top.split("set(_das_test_binaries)", 1)[1].split("endforeach()", 1)[0]
        self.assertIn("foreach(_t daslang ", hashed)
        self.assertNotIn("test_aot", hashed)
        self.assertIn("add_dependencies(dastest_aot_cache_guard dastest_cache_guard test_aot_subset)", top)
        self.assertIn("-DDIR=${DAS_TEST_AOT_CACHE_DIR}", top)
        # a configure without the AOT tests has no subset binary to guard
        self.assertIn("    if(TARGET test_aot_subset)\n        set(_aot_identity ", top)
        self.assertIn("-E sha256sum $<TARGET_FILE:test_aot_subset> > ${_aot_identity}\n", top)
        # the guard script reads the last identity under this one name
        self.assertIn("-E copy ${_aot_identity} ${DAS_TEST_AOT_CACHE_DIR}/binary_identity.txt)\n", top)
        with open(os.path.join(tree, "cmake", "das_lane.cmake"), encoding="utf-8") as f:
            self.assertIn("set(DAS_TEST_AOT_CACHE_DIR ${DAS_TEST_CACHE_DIR}/aot_subset)\n", f.read())
        with open(os.path.join(tree, "tests", "CMakeLists.txt"), encoding="utf-8") as f:
            run = f.read().split("add_das_target(run_tests_aot_subset", 1)[1].split(")\n", 1)[0]
        self.assertIn("--cache-dir ${DAS_TEST_AOT_CACHE_DIR}", run)
        self.assertIn("DEPENDS test_aot_subset dastest_aot_cache_guard", run)
        self.assertNotIn("${DAS_TEST_CACHE_DIR}", run)

    def test_the_macos_only_check_rides_the_build_lane(self):
        # the extended checks have no macOS cell, so the one check cmake gives to APPLE alone has
        # to run where a macOS job still builds per PR
        text = open(os.path.join(os.path.dirname(HERE), "ci", "CMakeLists.txt"), encoding="utf-8").read()
        block = text.split("set(DAS_BUILD_LANE_APPLE", 1)[1].split("das_lane_group(run_build ", 1)
        self.assertIn("run_tests_llvm_vector_math", block[0])
        self.assertIn("${DAS_BUILD_LANE_APPLE}", block[1].split(")", 1)[0])

    def test_the_dasasm_tests_ride_the_build_lane_of_every_dasasm_jit_cell(self):
        text = open(os.path.join(os.path.dirname(HERE), "ci", "CMakeLists.txt"), encoding="utf-8").read()
        block = text.split("set(DAS_BUILD_LANE_DASASM", 1)[1].split("das_lane_group(run_build ", 1)
        self.assertIn("if(TARGET run_tests_jit_asm AND ", block[0])
        self.assertIn("run_tests_dasasm)", block[0])
        self.assertIn("${DAS_BUILD_LANE_DASASM}", block[1].split(")", 1)[0])
        isolated = text.split("das_lane_group(run_build_isolated ", 1)[1].split(")", 1)[0]
        self.assertIn("${DAS_BUILD_LANE_DASASM}", isolated)

    def test_the_math_bits_check_rides_the_build_lane(self):
        text = open(os.path.join(os.path.dirname(HERE), "ci", "CMakeLists.txt"), encoding="utf-8").read()
        block = text.split("set(DAS_BUILD_LANE_MATH_BITS", 1)[1].split("das_lane_group(run_build ", 1)
        self.assertIn("run_tests_math_bits)", block[0])
        self.assertIn("${DAS_BUILD_LANE_MATH_BITS}", block[1].split(")", 1)[0])
        isolated = text.split("das_lane_group(run_build_isolated ", 1)[1].split(")", 1)[0]
        self.assertIn("${DAS_BUILD_LANE_MATH_BITS}", isolated)

    def test_the_wasm_lane_runs_the_strict_math_checks(self):
        workflow = os.path.join(os.path.dirname(HERE), ".github", "workflows", "wasm_build.yml")
        text = open(workflow, encoding="utf-8").read()
        self.assertIn("cmake --build web/cmake_temp --target run_web_math_tests\n", text)

    def test_every_cell_names_a_runner(self):
        for cells in EXTENDED_LANES:
            for cell in cells:
                self.assertTrue(cell.get("runner"), cell)
                self.assertIn("architecture", cell, cell)

    def test_only_the_one_job_linux_cells_name_a_self_hosted_label(self):
        named = [(c["target"], c["role"], c["self_hosted_label"])
                 for cells in EXTENDED_LANES for c in cells if "self_hosted_label" in c]
        self.assertEqual(named, [("linux", "pr", "dasci"), ("linux", "all", "dasci")])



class BoxClaims(unittest.TestCase):
    """Which jobs of one push take the box, for every number of free runners."""

    def on_box(self, lane, free, pull_request=True):
        return [c["self_hosted_label"] for c in ci_matrix.lane_cells(lane, free, pull_request) if "self_hosted_label" in c]

    def per_pr(self, free):
        # build.yml's runs-on carries the claim of the one job that is no matrix cell
        with open(os.path.join(WORKFLOWS, "build.yml"), encoding="utf-8") as f:
            gcc = int(re.search(r"needs\.pre_job\.outputs\.dasci_free >= (\d+)\)", f.read()).group(1))
        taken = self.on_box("extended", free) + self.on_box("build", free)
        return taken + ["dasci"] * (free.get("dasci", 0) >= gcc)

    def test_the_jobs_of_one_push_take_exactly_the_free_runners(self):
        for linux in range(box_free.RUNNERS["dasci"] + 1):
            for windows in range(box_free.RUNNERS["dasci-win"] + 1):
                taken = self.per_pr({"dasci": linux, "dasci-win": windows})
                self.assertEqual((taken.count("dasci"), taken.count("dasci-win")), (linux, min(windows, 1)))

    def test_an_armed_nightly_takes_only_what_the_per_pr_jobs_leave(self):
        for linux in range(box_free.RUNNERS["dasci"] + 1):
            for windows in range(box_free.RUNNERS["dasci-win"] + 1):
                free = {"dasci": linux, "dasci-win": windows}
                taken = self.per_pr(free) + self.on_box("build_nightly", free) + self.on_box("extended_nightly", free)
                self.assertEqual((taken.count("dasci"), taken.count("dasci-win")), (linux, windows))

    def test_a_nightly_nobody_armed_needs_one_free_runner_for_each_job(self):
        for count in (0, 1):
            free = {"dasci": count, "dasci-win": count}
            self.assertEqual(self.on_box("build_nightly", free, False), ["dasci-win"] * count)
            self.assertEqual(self.on_box("extended_nightly", free, False), ["dasci"] * count)

    def test_a_label_nobody_counted_has_no_free_runner(self):
        self.assertEqual(self.per_pr({}), [])

    def test_a_cell_without_a_runner_keeps_everything_but_its_label(self):
        for lane, cells in (("build", ci_matrix.build_cells(False)), ("build_nightly", ci_matrix.build_cells(True)),
                            ("extended_nightly", ci_matrix.extended_cells(True))):
            stripped = [{k: v for k, v in c.items() if k != "self_hosted_label"} for c in cells]
            self.assertEqual(ci_matrix.lane_cells(lane, {}, True), stripped, lane)

    def test_the_extended_checks_split_in_two_when_no_runner_is_free(self):
        self.assertEqual(ci_matrix.lane_cells("extended", {"dasci": 1}, True), ci_matrix.extended_cells(False))
        self.assertEqual(ci_matrix.lane_cells("extended", {"dasci": 0}, True), ci_matrix.extended_cells(False, hosted=True))


REPO = "GaijinEntertainment/daScript"


def pr_event(ref="topic", repo=REPO):
    return {"pull_request": {"head": {"ref": ref, "sha": "aaa", "repo": repo and {"full_name": repo}}}}


def a_run(run_id, event="pull_request", branch="other", repo=REPO, sha="bbb", workflow="build.yml"):
    return {"id": run_id, "event": event, "head_branch": branch, "head_repository": {"full_name": repo},
            "head_sha": sha, "path": ".github/workflows/%s@refs/heads/x" % workflow}


def a_job(status, *labels):
    return {"status": status, "labels": list(labels)}


class BoxFree(unittest.TestCase):
    def test_a_waiting_job_takes_a_runner_as_a_running_one_does(self):
        jobs = [a_job("in_progress", "self-hosted", "dasci"), a_job("queued", "self-hosted", "dasci"),
                a_job("completed", "self-hosted", "dasci"), a_job("in_progress", "ubuntu-latest"),
                a_job("queued", "self-hosted", "dasci-win")]
        self.assertEqual(box_free.count_free(jobs), {"dasci": 1, "dasci-win": 1})
        self.assertEqual(box_free.count_free(jobs * 5), {"dasci": 0, "dasci-win": 0})

    def test_a_fork_and_a_switch_that_is_off_never_use_the_box(self):
        self.assertTrue(box_free.may_use_box("pull_request", pr_event(), REPO, "on"))
        self.assertTrue(box_free.may_use_box("schedule", {}, REPO, "on"))
        self.assertFalse(box_free.may_use_box("pull_request", pr_event(repo="someone/daScript"), REPO, "on"))
        self.assertFalse(box_free.may_use_box("pull_request", pr_event(repo=None), REPO, "on"))
        for switch in ("off", "", None):
            self.assertFalse(box_free.may_use_box("schedule", {}, REPO, switch))

    def counted(self, event_name, event, sha, runs):
        def api(path):
            if "/jobs?" in path:
                return {"jobs": [int(re.search(r"/runs/(\d+)/jobs", path).group(1))]}
            return {"workflow_runs": runs if "status=queued" in path else runs[:1]}
        with mock.patch.object(box_free, "api", api):
            return box_free.other_jobs(event_name, event, REPO, sha)

    def test_a_pull_request_does_not_count_its_own_runs(self):
        # the runs of this push, and those of the push before it, which this one has just cancelled
        runs = [a_run(1), a_run(2, branch="topic", sha="aaa"), a_run(3, branch="topic", sha="old"),
                a_run(4, branch="topic", repo="someone/daScript"), a_run(5, event="push", branch="topic")]
        self.assertEqual(self.counted("pull_request", pr_event(), "merge", runs), [1, 4, 5])

    def test_a_master_push_does_not_count_its_own_runs_only(self):
        runs = [a_run(1, event="push", branch="master", sha="old"), a_run(2, event="push", branch="master", sha="aaa"),
                a_run(3, event="schedule", branch="master", sha="aaa")]
        self.assertEqual(self.counted("push", {}, "aaa", runs), [1, 3])

    def test_only_a_workflow_with_a_job_on_the_box_is_read(self):
        self.assertEqual(self.counted("push", {}, "aaa", [a_run(1, workflow="nightly.yml"), a_run(2, workflow="doc.yml")]), [1])
        # a reusable workflow runs inside its caller's run, so the callers are what the list names
        named, calls = set(), {}
        for name in sorted(os.listdir(WORKFLOWS)):
            if name.endswith(".yml"):
                with open(os.path.join(WORKFLOWS, name), encoding="utf-8") as f:
                    text = f.read()
                calls[name] = set(re.findall(r"uses: \./\.github/workflows/([\w-]+\.yml)", text))
                if "self-hosted\"," in text:
                    named.add(name)
        started = {n for n in calls if n in named or calls[n] & named}
        self.assertEqual(started - {"build_matrix.yml"}, set(box_free.WORKFLOWS))

    def test_every_label_a_job_can_claim_has_its_runners_counted(self):
        self.assertEqual(set(box_free.RUNNERS), set(ci_matrix.PR_CLAIMS))
        for label, jobs in ci_matrix.PR_CLAIMS.items():
            self.assertLessEqual(len(jobs), box_free.RUNNERS[label], "job %d of %s never finds a runner" % (len(jobs), label))

    def run_main(self, event_name, event, switch, path=None):
        with tempfile.TemporaryDirectory() as folder:
            event_path = os.path.join(folder, "event.json")
            with open(event_path, "w", encoding="utf-8") as f:
                json.dump(event, f)
            env = dict(os.environ, GITHUB_EVENT_NAME=event_name, GITHUB_EVENT_PATH=event_path, GITHUB_REPOSITORY=REPO,
                       GITHUB_SHA="aaa", DASCI_RUNNERS=switch, PATH=folder)
            return subprocess.run([sys.executable, os.path.join(HERE, "box_free.py")], capture_output=True, text=True, env=env)

    def test_a_load_that_cannot_be_read_sends_every_job_to_a_hosted_runner_and_says_so(self):
        # the folder on PATH holds no gh
        out = self.run_main("push", {}, "on")
        self.assertEqual((out.returncode, out.stdout), (0, "dasci=0\ndasci-win=0\n"), out.stderr)
        self.assertIn("::warning::the box's load is unknown", out.stderr)

    def test_a_request_that_hangs_or_answers_nonsense_is_a_load_that_cannot_be_read(self):
        with tempfile.TemporaryDirectory() as folder:
            event_path = os.path.join(folder, "event.json")
            with open(event_path, "w", encoding="utf-8") as f:
                f.write("{}")
            env = dict(GITHUB_EVENT_NAME="push", GITHUB_EVENT_PATH=event_path, GITHUB_REPOSITORY=REPO, GITHUB_SHA="aaa",
                       DASCI_RUNNERS="on")
            for error in (subprocess.TimeoutExpired("gh", 60, stderr=b"half\na line"), KeyError("jobs"),
                          subprocess.CalledProcessError(1, "gh", stderr="rate limit\nexceeded\n")):
                out, err = io.StringIO(), io.StringIO()
                with mock.patch.dict(os.environ, env), mock.patch.object(box_free, "api", side_effect=error), \
                        contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                    self.assertEqual(box_free.main(), 0)
                self.assertEqual(out.getvalue(), "dasci=0\ndasci-win=0\n", error)
                self.assertRegex(err.getvalue(), r"^::warning::the box's load is unknown[^\n]+\n$", error)

    def test_a_fork_asks_nothing(self):
        out = self.run_main("pull_request", pr_event(repo="someone/daScript"), "on")
        self.assertEqual((out.returncode, out.stdout, out.stderr), (0, "dasci=0\ndasci-win=0\n", ""))


class WorkflowShapes(unittest.TestCase):
    """The workflows consume the matrices through pre_job; the role split must leave every step
    running in some nightly job of each platform."""

    def read(self, name):
        with open(os.path.join(WORKFLOWS, name), encoding="utf-8") as f:
            return f.read()

    def test_both_workflows_read_their_matrix_from_pre_job(self):
        for name, job in (("build_matrix.yml", "matrix"), ("extended_checks.yml", "pre_job")):
            text = self.read(name)
            self.assertIn("matrix: ${{ fromJSON(needs.%s.outputs.matrix) }}" % job, text, name)
            self.assertIn("ci/ci_matrix.py ", text, name)

    def test_only_nightly_yml_carries_a_cron(self):
        # a workflow with a cron of its own is one a #nightly PR never arms
        for name in sorted(os.listdir(WORKFLOWS)):
            if not name.endswith(".yml") or name == "nightly.yml":
                continue
            text = self.read(name)
            self.assertFalse(re.search(r"^  schedule:", text, re.M), "%s carries a cron of its own" % name)
            self.assertFalse("uses: ./.github/workflows/nightly_issue.yml" in text, "%s files its own nightly issue" % name)

    SELF_HOSTED_GUARD = ("(github.event_name != 'pull_request' || "
                         "github.event.pull_request.head.repo.full_name == github.repository)")

    def assert_self_hosted_routing(self, name):
        # a fork's pull request runs its own workflow copy: outside code on a self-hosted runner
        runs_on = re.findall(r"^    runs-on: (.*)$", self.read(name), re.M)
        routed = [r for r in runs_on if "matrix.self_hosted_label" in r]
        self.assertEqual(len(routed), 1, (name, runs_on))
        self.assertIn("vars.DASCI_RUNNERS == 'on'", routed[0], name)
        self.assertIn(self.SELF_HOSTED_GUARD, routed[0], name)
        self.assertTrue(routed[0].rstrip().endswith("|| matrix.runner }}"), (name, routed[0]))

    def test_extended_checks_routes_its_labelled_cells_off_forks_and_behind_the_switch(self):
        self.assert_self_hosted_routing("extended_checks.yml")

    def test_every_matrix_is_read_with_the_free_runners_of_the_box(self):
        for name, lane in (("build_matrix.yml", "'${{ inputs.lane }}'"), ("extended_checks.yml", '"$LANE"')):
            text = self.read(name)
            self.assertIn("          GH_TOKEN: ${{ github.token }}\n          DASCI_RUNNERS: ${{ vars.DASCI_RUNNERS }}\n", text, name)
            self.assertIn("          free=$(python3 ci/box_free.py)\n          echo \"$free\"\n"
                          "          matrix=$(python3 ci/ci_matrix.py %s $free)\n" % lane, text, name)
        text = self.read("extended_checks.yml")
        self.assertIn("          LANE: ${{ inputs.lane || 'extended' }}\n", text)
        switch = "vars.DASCI_RUNNERS == 'on' && " + self.SELF_HOSTED_GUARD + ")"
        self.assertIn("runs-on: ${{ (matrix.self_hosted_label && " + switch + " && fromJSON(", text)

    def nightly_llvm_job(self):
        text = self.read("nightly.yml")
        start = text.index("\n  build_windows_release_llvm_nightly:\n")
        return text[start:text.index("\n  ####", text.index("    steps:\n", start))]

    def test_both_llvm_nightly_jobs_run_hosted_and_save_the_slot_a_release_restores(self):
        job = self.nightly_llvm_job()
        self.assertIn("    runs-on: windows-latest\n", job)
        self.assertNotIn("self-hosted", job)
        self.assertEqual(re.findall(r"- exceptions: '(\w+)'\n +slot: '([-\w]*)'\n", job),
                         [("OFF", ""), ("ON", "-eh")])
        self.assertIn('SCCACHE_SLOT=sccache-windows-64-Release-llvm"', self.read("release.yml"))
        save = job.split('name: "Save sccache objects"', 1)[1].split("\n\n", 1)[0]
        self.assertIn("        key: sccache-windows-64-Release-llvm${{ matrix.slot }}@", save)

    def test_the_nightly_seeds_the_linux_slot_exactly_when_its_linux_job_is_off_github(self):
        text = self.read("nightly.yml")
        job = text.split("\n  extended_seed:\n", 1)[1].split("\n\n", 1)[0]
        self.assertIn("    if: needs.pre_job.outputs.nightly == 'true' && github.event_name != 'pull_request'"
                      " && vars.DASCI_RUNNERS == 'on'\n", job)
        self.assertIn("      lane: extended_seed", job)
        # two calls of one workflow in one run wait for each other unless their groups differ
        group = re.search(r"^  group: (.*)$", self.read("extended_checks.yml"), re.M).group(1)
        self.assertIn("${{ inputs.lane }}", group)

    def test_every_nightly_job_is_in_the_issue_jobs_needs(self):
        text = self.read("nightly.yml").split("\njobs:\n", 1)[1]
        jobs = set(re.findall(r"^  ([a-z_0-9]+):$", text, re.M)) - {"pre_job", "nightly_issue"}
        needs = text.split("\n  nightly_issue:\n    needs:\n", 1)[1].split("    if:", 1)[0]
        self.assertEqual(set(re.findall(r"- ([a-z_0-9]+)", needs)), jobs)

    def test_build_matrix_routes_its_labelled_cells_off_forks_and_behind_the_switch(self):
        self.assert_self_hosted_routing("build_matrix.yml")
        self.assertIn("runs-on: ${{ (matrix.self_hosted_label && (matrix.self_hosted_pr_only != 'ON' || "
                      "github.event_name == 'pull_request') && vars.DASCI_RUNNERS == 'on' && ",
                      self.read("build_matrix.yml"))

    def test_build_yml_sends_only_this_repos_pull_requests_to_the_self_hosted_runner(self):
        # a master push stays hosted: it is what saves the slots a fork's pull request, a release
        # and every other hosted run restore
        text = self.read("build.yml")
        runs_on = re.findall(r"^    runs-on: (.*)$", text, re.M)
        claim = ci_matrix.claim("dasci", "build_linux_gcc")
        own_pr = ("${{ (github.event_name == 'pull_request' && vars.DASCI_RUNNERS == 'on' && "
                  "github.event.pull_request.head.repo.full_name == github.repository"
                  " && needs.pre_job.outputs.dasci_free >= %d)"
                  " && fromJSON('[\"self-hosted\",\"dasci\"]') || 'ubuntu-latest' }}" % claim)
        self.assertEqual(runs_on, ["ubuntu-latest", "ubuntu-24.04", own_pr])
        self.assertIn("      dasci_free: ${{ steps.box.outputs.dasci }}\n", text)
        self.assertIn("      - id: box\n        env:\n          GH_TOKEN: ${{ github.token }}\n"
                      "          DASCI_RUNNERS: ${{ vars.DASCI_RUNNERS }}\n"
                      "        run: python3 ci/box_free.py | tee -a \"$GITHUB_OUTPUT\"\n", text)

    def test_cache_steps_split_on_the_runner_kind(self):
        # a GitHub cache step on a self-hosted runner moves gigabytes the runner's own disk already
        # holds; a local-slot step on a hosted runner has no DASCI_CACHE to read or write
        routed = {n: self.read(n) for n in sorted(os.listdir(WORKFLOWS))
                  if n.endswith(".yml") and "matrix.self_hosted_label" in self.read(n)}
        self.assertEqual(sorted(routed), ["build_matrix.yml", "extended_checks.yml"])
        # build_linux_gcc keeps its objects on the runner's disk through the action
        with open(os.path.join(os.path.dirname(WORKFLOWS), "actions", "sccache-slot", "action.yml"),
                  encoding="utf-8") as f:
            action = f.read()
        self.assertIn('echo "SCCACHE_DIR=$DASCI_CACHE/sccache/', action)
        cache_steps = [s for s in re.split(r"\n(?=    - )", action) if "uses: actions/cache" in s]
        self.assertEqual(len(cache_steps), 2)
        for step in cache_steps:
            self.assertIn("runner.environment != 'self-hosted'", step)
        for name, text in routed.items():
            for step in re.split(r"\n(?=    - )", text):
                if "uses: actions/cache" in step:
                    self.assertIn("runner.environment != 'self-hosted'", step, (name, step))
                if "ci/local_slot.sh" in step:
                    self.assertIn("runner.environment == 'self-hosted'", step, (name, step))
            self.assertIn("ci/local_slot.sh save", text, name)
            # vcpkg on the box is the Windows image's own copy, never a slot
            self.assertNotRegex(text, r"local_slot\.sh \w+ vcpkg", name)
        self.assertIn("runner.environment == 'self-hosted' && 'C:/vcpkg'", routed["build_matrix.yml"])

    def test_the_deploy_keeps_one_wasm_artifact_entry(self):
        steps = re.split(r"\n(?=    - )", self.read("pages.yml").split("\n  placeholders:\n", 1)[0])
        restore, save, prune = ([i for i, s in enumerate(steps) if n in s] for n in (
            'name: "Restore wasm build artifacts"', 'name: "Save wasm build artifacts"',
            "uses: ./.github/actions/cache-prune"))
        self.assertEqual([len(restore), len(save), len(prune)], [1, 1, 1])
        self.assertLess(restore[0], save[0])
        self.assertLess(save[0], prune[0])
        # an entry restores only for the exact path list it was saved with
        paths = [re.search(r"^        path: \|\n((?:          .*\n)+)", steps[i[0]], re.M).group(1)
                 for i in (restore, save)]
        self.assertEqual(paths[0], paths[1])
        self.assertIn("key: ${{ steps.wasm-cache.outputs.cache-primary-key }}", steps[save[0]])
        self.assertIn("        key: wasm-${{ runner.os }}-${{ hashFiles(", steps[restore[0]])
        # the scripts that carry the build's flags: unhashed, an edit to one deploys the old wasm
        for script in ("web/build_wasm_host.sh", "web/build_site_wasm.cmake"):
            self.assertIn(f"'{script}'", steps[restore[0]])
        self.assertRegex(steps[prune[0]], r"(?m)^        key: wasm-\$\{\{ runner\.os \}\}-$")
        self.assertIn("github.ref == 'refs/heads/master'", steps[prune[0]])

    def test_role_conditions_only_exclude(self):
        # `matrix.role == 'core'` would drop the step from the nightly `all` job; the only admitted
        # spelling names the role a step does NOT run in
        text = self.read("extended_checks.yml")
        refs = re.findall(r"matrix\.role\s*(==|!=)\s*'([^']*)'", text)
        self.assertTrue(refs, "extended_checks.yml carries no role conditions")
        for op, role in refs:
            self.assertEqual(op, "!=", "matrix.role %s '%s'" % (op, role))
            self.assertIn(role, ("core", "modules", "all_modules"), "matrix.role %s '%s'" % (op, role))

    def test_one_job_of_a_slot_saves_it(self):
        # jobs of one platform share a slot key; the module-suite job of each pair leaves the save
        # and the prune to the other, so two jobs never write one key
        text = self.read("extended_checks.yml")
        steps = text.split("- name:")
        conditioned = [step.split("\n", 1)[0].strip() for step in steps if "matrix.role !=" in step]
        self.assertEqual(conditioned, ['"Save sccache objects"', '"Prune older sccache slots"'])
        for step in steps:
            if "matrix.role !=" in step:
                self.assertIn("matrix.role != 'modules' && matrix.role != 'all_modules'", step)
        for cells in EXTENDED_LANES:
            by_target = {}
            for cell in cells:
                by_target.setdefault(cell["target"], []).append(cell["role"])
            for target, roles in by_target.items():
                savers = [r for r in roles if r not in ("modules", "all_modules")]
                self.assertEqual(len(savers), 1, "%s: %s" % (target, roles))

    def test_every_cache_restore_runs_on_the_cron_too(self):
        # the nightly cells are the slow ones; a restore gated off `schedule` is the old cold-build
        # policy coming back
        for name in ("build.yml", "build_matrix.yml", "nightly.yml", "extended_checks.yml"):
            text = self.read(name)
            for block in re.findall(r"- name: \"(?:Restore|Cache) [^\"]*\"\n((?:      .*\n)+)", text):
                self.assertNotIn("github.event_name != 'schedule'", block, name)

    def test_each_sanitizer_slot_has_one_writer(self):
        # tests and backend share a slot the tests job writes; slow compiles the full test_aot,
        # which is in no other job's objects, so it keeps a slot of its own
        text = self.read("build_matrix.yml")
        self.assertIn("github.ref == 'refs/heads/master' && matrix.phase != 'backend'", text)
        self.assertEqual(text.count("${{ matrix.phase == 'slow' && '-slow' || '' }}@"), 4)
        self.assertNotIn("matrix.nightly_only != 'ON'", text)

    def test_the_three_test_steps_gate_on_the_phase(self):
        text = self.read("build_matrix.yml")
        self.assertIn("(matrix.phase == 'all' || matrix.phase == 'tests')", text)
        self.assertIn("inputs.lane == 'build_nightly' && matrix.phase == 'slow'", text)
        self.assertIn("inputs.lane == 'build_nightly' && matrix.phase == 'backend'", text)

    def test_the_fast_math_cell_runs_the_per_pr_lane_narrowed_and_no_nightly_step(self):
        cells = [c for c in ci_matrix.build_cells(True) if c["fast_math"] == "ON"]
        self.assertEqual([(c["phase"], c.get("nightly_only")) for c in cells], [("all", "ON")])
        # a clang older than 22 keeps test_uint_lanes_with_nan_bits blind to what the cell is for
        self.assertIn("-DCMAKE_C_COMPILER=clang-23 -DCMAKE_CXX_COMPILER=clang++-23", cells[0]["cmake_extra"])
        install = self.read("build_matrix.yml").split('- name: "Install: Required Dev Packages"', 1)[1].split("- name:", 1)[0]
        self.assertIn('if [ "${{ matrix.fast_math }}" = "ON" ]; then', install)
        self.assertIn("ci/apt_install.sh --no-install-recommends clang-23\n", install)
        step = self.read("build_matrix.yml").split('- name: "Nightly Tests"', 1)[1].split("- name:", 1)[0]
        self.assertIn("      if: matrix.cmake_preset == 'Release' && matrix.sanitizers == 'none'"
                      " && matrix.fast_math != 'ON' && inputs.lane == 'build_nightly'\n", step)
        tests_cmake = self.read_tests_cmake()
        self.assertIn("        elseif(DAS_FAST_MATH)\n"
                      "            set(_DAS_JIT_TEST_DIRS ${_DAS_FAST_MATH_JIT_DIRS})\n", tests_cmake)
        self.assertIn("    if(DAS_FAST_MATH)\n"
                      "        set(_aot_subset_test_dirs ${_DAS_FAST_MATH_AOT_DIRS})\n", tests_cmake)
        self.assertIn("set(_DAS_FAST_MATH_AOT_DIRS ${PROJECT_SOURCE_DIR}/tests/language"
                      " ${PROJECT_SOURCE_DIR}/tests/optimization\n"
                      "    ${PROJECT_SOURCE_DIR}/tests/math)\n", tests_cmake)

        with open(os.path.join(os.path.dirname(HERE), "tests", "aot", "CMakeLists.txt"), encoding="utf-8") as f:
            aot_cmake = f.read()
        self.assertIn("if(DAS_FAST_MATH)\n    list(APPEND AOT_SUBSET_DASLIB_MODULE_FILES"
                      " daslib/math_boost.das daslib/color_mapping.das)\n", aot_cmake)
        self.assertIn("if(DAS_FAST_MATH)\n    target_sources(test_aot_subset PRIVATE"
                      " ${MATH_AOT_GENERATED_SRC} ${MATH_MODULES_AOT_GENERATED_SRC})\n"
                      "    add_dependencies(test_aot_subset test_aot_math test_aot_math_modules)\n", aot_cmake)

    def read_tests_cmake(self):
        with open(os.path.join(os.path.dirname(HERE), "tests", "CMakeLists.txt"), encoding="utf-8") as f:
            return f.read()

    def test_the_fast_math_jit_sweep_takes_every_folder_with_a_fast_math_arm(self):
        """A JIT run on a fast-math host turns the JIT's own fast-math on, and a test says what it
        expects there through HOST_FAST_MATH. A folder with such a test that the fast-math sweep
        leaves out is an arm no JIT run reaches."""
        listed = re.search(r"set\(_DAS_FAST_MATH_JIT_DIRS\)\nforeach\(_dir ([a-z_ ]+)\)\n"
                           r"    list\(APPEND _DAS_FAST_MATH_JIT_DIRS \$\{PROJECT_SOURCE_DIR\}/tests/\$\{_dir\}\)\n",
                           self.read_tests_cmake())
        self.assertIsNotNone(listed)
        tests = os.path.join(os.path.dirname(HERE), "tests")
        with_arm = set()
        for folder, _, files in os.walk(tests):
            if "_generated" in folder:
                continue
            for name in files:
                if not name.endswith(".das"):
                    continue
                with open(os.path.join(folder, name), encoding="utf-8", errors="replace") as f:
                    if "HOST_FAST_MATH" in f.read():
                        with_arm.add(os.path.relpath(folder, tests).replace(os.sep, "/").split("/")[0])
        self.assertEqual(sorted(listed.group(1).split()), sorted(with_arm))

    def test_slots_are_saved_under_a_run_key_and_restored_by_prefix(self):
        # a delete-then-save refresh left the key empty for the length of a build, and a run
        # cancelled between the two left it empty for good; a run-unique key with a prefix restore
        # never has a gap, and the prune after the save keeps one entry per slot
        for name in ("build.yml", "build_matrix.yml", "nightly.yml", "extended_checks.yml"):
            text = self.read(name)
            self.assertNotIn("Refresh sccache slot", text, name)
            restores = re.findall(r"- name: \"Restore sccache objects\"\n((?:      .*\n)+)", text)
            saves = re.findall(r"- name: \"Save sccache objects\"\n((?:      .*\n)+)", text)
            prunes = text.count('- name: "Prune older sccache slots"')
            self.assertTrue(restores, name)
            self.assertEqual(len(saves), len(restores), name)
            self.assertEqual(prunes, len(saves), name)
            for block in restores:
                self.assertRegex(block, r"key: sccache-[^\n]+@\$\{\{ github\.run_id \}\}\n", name)
                self.assertRegex(block, r"restore-keys: sccache-[^\n]+@\n", name)
            for block in saves:
                self.assertRegex(block, r"key: sccache-[^\n]+@\$\{\{ github\.run_id \}\}\n", name)

    def test_every_workflow_restores_sccache_by_prefix(self):
        # a consumer in another workflow that restores a slot by its exact old name would go cold
        # the moment the writer moved to run keys
        for name in sorted(os.listdir(WORKFLOWS)):
            if not name.endswith(".yml"):
                continue
            text = self.read(name)
            for block in re.findall(r"uses: actions/cache/restore@v4\n((?:      .*\n)+)", text):
                if "key: sccache-" not in block:
                    continue
                self.assertRegex(block, r"key: sccache-[^\n]+@\$\{\{ github\.run_id \}\}\n", name)
                self.assertRegex(block, r"restore-keys: sccache-[^\n]+@\n", name)

    def test_master_push_builds_are_not_cancelled_by_the_next_merge(self):
        text = self.read("build.yml")
        self.assertIn("cancel-in-progress: ${{ github.event_name == 'pull_request' }}", text)

    def test_the_slot_is_saved_after_the_lane_compiled(self):
        # Build only configures; the lane targets compile, so a save placed before them lands
        # an empty slot
        text = self.read("build_matrix.yml")
        self.assertLess(text.index('- name: "Nightly Backend Sweeps"'), text.index('- name: "Save sccache objects"'))

    # the checks that run only on the nightly cron, pinned by name: moving another off the
    # per-PR path is a deliberate edit here, with its preflight mirror or platform reason stated
    NIGHTLY_ONLY = {
        "run_examples",
        "dry_run_tutorials",
        "check_doc_verify",
        "check_nano_arm",
        "check_ast_verify_tree",
        "run_coverage",
        "run_tests_llvm_tune_slow",
    }

    def test_nightly_only_checks_are_exactly_the_pinned_set(self):
        """extended_checks.yml runs one group target per role; ci/CMakeLists.txt assigns the
        checks, so the nightly-only set is read there rather than from step conditions."""
        text = open(os.path.join(os.path.dirname(HERE), "ci", "CMakeLists.txt"), encoding="utf-8").read()
        body = text.split("set(DAS_EXTENDED_NIGHTLY", 1)[1].split("das_lane_group", 1)[0]
        named = set(re.findall(r"\b(?:check|run|dry)_[a-z_0-9]+", body))
        self.assertEqual(named, self.NIGHTLY_ONLY)

    def test_the_windows_cell_leaves_out_only_checks_a_linux_cell_runs(self):
        """A check a windows configure drops must stay in a list the linux cells build, or no cell runs it."""
        text = self.cmake_lists()

        def names(list_name):
            body = text.split("set(" + list_name, 1)[1].split(")", 1)[0]
            return set(re.findall(r"\b(?:check|run|dry)_[a-z_0-9]+", body))

        dropped = names("DAS_EXTENDED_HOST_INDEPENDENT")
        self.assertTrue(dropped)
        self.assertEqual(dropped - names("DAS_EXTENDED_CORE") - names("DAS_EXTENDED_MODULES"), set())
        removal = "list(REMOVE_ITEM _extended_all ${DAS_EXTENDED_HOST_INDEPENDENT})"
        self.assertIn(removal, text)
        # the nearest `if` or `endif` above the removal is the windows guard, so only windows drops them
        guards = re.findall(r"^\s*(if|endif)\(([^)]*)\)", text[:text.index(removal)], flags=re.M)
        self.assertEqual(guards[-1], ("if", "WIN32"))

    def cmake_lists(self):
        with open(os.path.join(HERE, "CMakeLists.txt"), encoding="utf-8") as f:
            return f.read()

    def test_every_ci_python_test_is_a_target_of_an_extended_list(self):
        """das_lane_group skips a name that is no target and only prints a status line, so a test file
        with no das_lane_python, or a target in no list, stops running with nothing red."""
        text = self.cmake_lists()
        for name in sorted(os.listdir(HERE)):
            if not (name.startswith("test_") and name.endswith(".py")):
                continue
            lane = re.search(r'das_lane_python\((\w+)[^)]*"ci/' + re.escape(name) + r'[ "]', text)
            self.assertIsNotNone(lane, f"ci/{name} is no das_lane_python target")
            lists = "\n".join(line for line in text.splitlines()
                              if "das_lane_python(" not in line and not line.lstrip().startswith("#"))
            self.assertRegex(lists, r"\b" + lane.group(1) + r"\b", f"{lane.group(1)} is in no check list")

    # every job that drives a lane through ninja, with the build directory its configure names
    TIMED_JOBS = {
        "build_matrix.yml": ["build"],
        "extended_checks.yml": ["build"],
        "nightly.yml": ["build", "build", "build-mingw", "build-clangcl"],
    }

    def test_each_ninja_lane_prints_its_time_by_target_before_the_slot_is_saved(self):
        step = '- name: "Build time by target"'
        save = '- name: "Save sccache objects"'
        for workflow, build_dirs in self.TIMED_JOBS.items():
            text = self.read(workflow)
            found = [m.start() for m in re.finditer(re.escape(step), text)]
            self.assertEqual(len(found), len(build_dirs), workflow)
            for at, build_dir in zip(found, build_dirs):
                body = text[at:text.index(save, at)]
                self.assertEqual(body.count("- name:"), 1, f"{workflow}: the step is the last before the save")
                self.assertIn("if: ${{ !cancelled() }}", body)
                self.assertIn(f"run: python3 ci/ninja_log_report.py {build_dir}/.ninja_log", body)
                job = text[text.rfind(save, 0, at) + 1:at]
                self.assertRegex(job, r"-B\s*(\./)?" + re.escape(build_dir) + r"(?![-\w])",
                                 f"{workflow}: the job configures {build_dir}")
                self.assertIn("cmake --build", job)


class CommandLine(unittest.TestCase):
    def run_tool(self, *args, event="schedule"):
        tool = os.path.join(HERE, "ci_matrix.py")
        return subprocess.run([sys.executable, tool, *args], capture_output=True, text=True,
                              env=dict(os.environ, GITHUB_EVENT_NAME=event))

    def test_emits_one_json_line_the_workflow_can_fromjson(self):
        for kind in ("build", "extended"):
            out = self.run_tool(kind)
            self.assertEqual(out.returncode, 0, out.stderr)
            self.assertEqual(out.stdout.count("\n"), 1)
            self.assertIn("include", json.loads(out.stdout))

    def test_rejects_an_unknown_matrix(self):
        self.assertEqual(self.run_tool("release").returncode, 2)

    def test_rejects_a_missing_lane(self):
        self.assertEqual(self.run_tool().returncode, 2)

    def test_each_kind_emits_its_own_cell_shape(self):
        build = json.loads(self.run_tool("build").stdout)["include"]
        extended = json.loads(self.run_tool("extended").stdout)["include"]
        self.assertTrue(all("sanitizers" in c and "role" not in c for c in build))
        self.assertTrue(all("role" in c and "sanitizers" not in c for c in extended))

    def test_each_extended_lane_emits_its_own_cells(self):
        lanes = (("extended", "dasci=1"), ("extended", "dasci=0"), ("extended_nightly", "dasci=1"), ("extended_seed",))
        for args, cells in zip(lanes, EXTENDED_LANES):
            self.assertEqual(json.loads(self.run_tool(*args).stdout)["include"], cells, args)

    def test_a_nightly_reads_from_the_event_whether_a_pull_request_armed_it(self):
        for event, on_box in (("schedule", True), ("workflow_dispatch", True), ("pull_request", False)):
            cells = json.loads(self.run_tool("extended_nightly", "dasci=1", "dasci-win=1", event=event).stdout)["include"]
            self.assertEqual("self_hosted_label" in cells[0], on_box, event)


if __name__ == "__main__":
    unittest.main()
