#!/usr/bin/env python3
"""The job matrices of build.yml, nightly.yml and extended_checks.yml, one place, as JSON.

    ci_matrix.py build|build_nightly|extended|extended_hosted|extended_nightly|extended_seed
                                                          -> {"include": [cell, ...]}

A per-PR job fits a 35-minute wall or its cells run on the nightly cron (and on a manual
dispatch) instead. The workflow's pre_job step evaluates this script and the fan-out job reads
`fromJSON(needs.pre_job.outputs.<matrix>)`, so the cells are data here rather than an include
list the runner merges by its own rules. `ci/test_ci_matrix.py` pins every set.
"""
import json
import sys

CLANG = "-DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++"
# Hosted x86 runners come on several CPU models, and a JIT DLL built for one never serves another:
# one class every one of them runs keeps the slot's DLLs usable on the next runner
JIT_X86_CLASS = " -DDAS_TEST_JIT_CPU_CLASS=x86-avx2"
LINUX_ARM_EXTRA = CLANG + " -DDAS_GLFW_DISABLED=ON -DDAS_HV_DISABLED=OFF -DDAS_SQLITE_DISABLED=OFF"
WINDOWS_VCPKG = "-DCMAKE_TOOLCHAIN_FILE=$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake"
WINDOWS_EXTRA = "-DCMAKE_C_COMPILER_LAUNCHER=sccache -DCMAKE_CXX_COMPILER_LAUNCHER=sccache " + WINDOWS_VCPKG
# dastest's whole-suite watchdogs, raised for the cells whose sweep runs at half speed (the
# sanitizers) and then rides the hosted runner's ~1.4x swing; every other cell keeps
# tests/CMakeLists.txt's defaults, so a hang there still fails fast
SLOW_SWEEP_BUDGETS = " -DDAS_TEST_TIMEOUT=3600 -DDAS_TEST_TIMEOUT_ISOLATED=7200 -DDAS_TEST_TIMEOUT_AOT=3600"
# the separator a host's das_config.h prints vector lanes with, where it is not das's ","
HOST_VEC_SEPARATOR = """ '-DDAS_PRINT_VEC_SEPARATOR=", "'"""


SANITIZERS = ("asan", "tsan", "ubsan")
# one nightly sanitizer job per step: the per-PR sweeps, the full AOT suite, the backend sweeps -
# in one job they ran 2.5 to 4 hours back to back, and the tsan backend sweep never fit its cap
SANITIZER_PHASES = ("tests", "slow", "backend")


def _cells(target, architecture, presets, **props):
    props.setdefault("fast_math", "OFF")
    props.setdefault("phase", "all")
    return [dict(target=target, architecture=architecture, cmake_preset=preset, sanitizers="none", **props)
            for preset in presets]


def build_cells(nightly):
    """build.yml: Release + Debug on every platform per PR; the sanitizer cells and windows
    64 Debug are nightly-only. A sanitizer cell is three jobs, one per test step (`phase`);
    windows 64 Debug compiles, without sccache, and runs no test (`phase` compile); every other
    cell runs every step (`phase` all)."""
    cmake = dict(build_system="cmake", cmake_generator="Ninja")
    cells = []
    cells += _cells("linux", 64, ["Debug", "Release"], release_target="linux", release_arch="x86_64",
                    runner="ubuntu-latest", archive_ext="tar.gz", cmake_extra=CLANG + JIT_X86_CLASS, **cmake)
    # a host can print vector lanes with its own separator: one cell per PR does, so no test pins ","
    for cell in cells:
        if cell["cmake_preset"] == "Debug":
            cell["cmake_extra"] += HOST_VEC_SEPARATOR
    if not nightly:
        for cell in cells:
            if cell["cmake_preset"] == "Release":
                cell.update(self_hosted_label="dasci", self_hosted_pr_only="ON")
    cells += _cells("linux_arm", 64, ["Debug", "Release"], release_target="linux", release_arch="arm64",
                    runner="ubuntu-24.04-arm", archive_ext="tar.gz", cmake_extra=LINUX_ARM_EXTRA, **cmake)
    cells += _cells("darwin15", "arm64", ["Debug", "Release"], release_target="darwin15", release_arch="arm64",
                    runner="macos-15", architecture_string="arm64", archive_ext="tar.gz",
                    cmake_extra=CLANG + " -DCMAKE_OSX_ARCHITECTURES=arm64", **cmake)
    cells += _cells("darwin26", "arm64", ["Debug", "Release"], release_target="darwin26", release_arch="arm64",
                    runner="macos-26", architecture_string="arm64", archive_ext="tar.gz",
                    cmake_extra=CLANG + " -DCMAKE_OSX_ARCHITECTURES=arm64", **cmake)
    # win32 Release is the 32-bit compile+test gate; win32 Debug outgrew its test budgets and is gone.
    cells += _cells("windows", 32, ["Release"], release_target="windows", release_arch="x86",
                    runner="windows-latest", architecture_string="Win32", archive_ext="zip",
                    cmake_extra=WINDOWS_EXTRA, **cmake)
    # The Win64 Release lane is the fast MSVC compile/interpreter gate: LLVM off, JIT off (the
    # nightly build_windows_release_llvm_nightly job keeps the JIT sweep). Win64 Debug skips JIT too.
    cells += _cells("windows", 64, ["Release"], release_target="windows", release_arch="x86_64",
                    runner="windows-latest", architecture_string="x64", archive_ext="zip",
                    llvm_disabled="ON", jit_disabled="ON", cmake_extra=WINDOWS_EXTRA,
                    self_hosted_label="dasci-win", **cmake)
    if nightly:
        cells += _cells("windows", 64, ["Debug"], release_target="windows", release_arch="x86_64",
                        runner="windows-latest", architecture_string="x64", archive_ext="zip",
                        jit_disabled="ON", nightly_only="ON", phase="compile", cmake_extra=WINDOWS_VCPKG,
                        **cmake)
        for san in SANITIZERS:
            for phase in SANITIZER_PHASES:
                cells.append(dict(target="linux", architecture=64, cmake_preset="Release", sanitizers=san,
                                  runner="ubuntu-latest", build_name="linux_" + san, nightly_only="ON",
                                  fast_math="OFF", phase=phase, cmake_extra=CLANG + JIT_X86_CLASS + SLOW_SWEEP_BUDGETS, **cmake))
        # the tree built -ffast-math, the way an embedder that passes it does (dagor is one). It
        # runs the per-PR lane only (build_matrix.yml skips its Nightly Tests step): the cell is a
        # second full build of the tree, and the full AOT suite on top would double the job
        cells.append(dict(target="linux", architecture=64, cmake_preset="Release", sanitizers="none",
                          fast_math="ON", runner="ubuntu-latest", build_name="linux_fastmath",
                          nightly_only="ON", phase="all",
                          cmake_extra="-DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++" + JIT_X86_CLASS, **cmake))
        cells = [c for c in cells if c["cmake_preset"] == "Release" or c.get("nightly_only")]
    return cells


def extended_cells(nightly, hosted=False):
    """extended_checks.yml: per PR one linux job on the self-hosted runner (role pr), or, where the
    run may not use that runner (`hosted`), two jobs split by role (core: the tree's own gates and
    utils; modules: the module and service suites), because one job on a hosted runner takes far
    longer than the 35-minute wall; the nightly runs every step on linux in one
    job (role all) and on windows in two (all_core, all_modules): the windows build step alone
    takes as long as a whole linux job. No macOS cell: the hosted macOS runner is 3 cores and
    7 GB against linux's 4 and 16, and ran the same steps in about twice the time."""
    cmake = dict(build_system="cmake", cmake_generator="Ninja")
    linux = dict(target="linux", architecture=64, runner="ubuntu-latest", **cmake)
    if nightly:
        return [
            dict(role="all", self_hosted_label="dasci", **linux),
        ] + [
            dict(target="windows", architecture=64, role=role, runner="windows-latest", architecture_string="x64", **cmake)
            for role in ("all_core", "all_modules")
        ]
    if hosted:
        return [dict(role=role, **linux) for role in ("core", "modules")]
    return [dict(role="pr", self_hosted_label="dasci", **linux)]


def extended_seed_cells():
    """The hosted job that compiles and saves the linux slot. The nightly's `all` job runs on the
    self-hosted runner and saves nothing to GitHub, while a fork's pull request restores the slot."""
    return [dict(role="seed", target="linux", architecture=64, runner="ubuntu-latest", build_system="cmake",
                 cmake_generator="Ninja")]


def main(argv):
    lanes = {
        "build": lambda: build_cells(False),
        "build_nightly": lambda: build_cells(True),
        "extended": lambda: extended_cells(False),
        "extended_hosted": lambda: extended_cells(False, hosted=True),
        "extended_nightly": lambda: extended_cells(True),
        "extended_seed": extended_seed_cells,
    }
    if len(argv) != 2 or argv[1] not in lanes:
        sys.stderr.write(__doc__)
        return 2
    print(json.dumps({"include": lanes[argv[1]]()}, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
