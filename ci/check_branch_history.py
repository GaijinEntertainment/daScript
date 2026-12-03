#!/usr/bin/env python3
"""Checks the commit history of a branch that is about to merge into master.

    check_branch_history.py merges BASE HEAD
        Fails when BASE..HEAD holds a merge commit. A branch catches up with
        master by a rebase, never by merging master into it.

    check_branch_history.py overwrites BASE HEAD
        Lists every commit of BASE..HEAD that changes or deletes lines an
        earlier commit of the same range added. Such a change belongs folded
        into the earlier commit, so each commit reads as final and reverts on
        its own. Fails when it lists any. A version pin restamped by several
        commits is a legitimate hit; the commit-auditor agent judges those.
"""
import re
import subprocess
import sys
from collections import defaultdict

HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+\d+(?:,\d+)? @@")
BLAME_HEADER = re.compile(r"^([0-9a-f]{40}) \d+ \d+")


def git(*args, cwd=None):
    return subprocess.run(
        ["git", "-c", "core.quotePath=false", *args],
        cwd=cwd, check=True, capture_output=True, text=True,
        encoding="utf-8", errors="replace",
    ).stdout


def subject(sha, cwd=None):
    return git("log", "-1", "--format=%h %s", sha, cwd=cwd).strip()


def merges(base, head, cwd=None):
    return git("rev-list", "--merges", f"{base}..{head}", cwd=cwd).split()


def removed_ranges(sha, cwd=None):
    """(old path, first line, line count) for each run of lines sha removes."""
    out = git("diff", "-U0", "--no-color", "--no-ext-diff", f"{sha}^", sha,
              cwd=cwd)
    path = None
    for line in out.splitlines():
        if line.startswith("--- "):
            path = None if line == "--- /dev/null" else line[6:]
        elif path and line.startswith("@@"):
            m = HUNK.match(line)
            if m:
                first, count = int(m.group(1)), int(m.group(2) or "1")
                if count:
                    yield path, first, count


def overwrites(base, head, cwd=None):
    """[(later sha, earlier sha, {path: lines})] in branch order."""
    commits = git("rev-list", "--reverse", "--no-merges", f"{base}..{head}",
                  cwd=cwd).split()
    on_branch = set(commits)
    found = []
    for sha in commits:
        hits = defaultdict(lambda: defaultdict(int))
        for path, first, count in removed_ranges(sha, cwd):
            blame = git("blame", "--porcelain", "-L", f"{first},+{count}",
                        f"{sha}^", "--", path, cwd=cwd)
            for line in blame.splitlines():
                m = BLAME_HEADER.match(line)
                if m and m.group(1) in on_branch:
                    hits[m.group(1)][path] += 1
        for earlier in commits:
            if earlier in hits:
                found.append((sha, earlier, dict(hits[earlier])))
    return found


def main(argv):
    if len(argv) != 4 or argv[1] not in ("merges", "overwrites"):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    mode, base, head = argv[1:]
    if mode == "merges":
        found = merges(base, head)
        for sha in found:
            print(f"merge commit on the branch: {subject(sha)}")
        if found:
            print("Rebase the branch onto master instead of merging master "
                  "into it (git rebase origin/master), then force-push.")
        return 1 if found else 0
    found = overwrites(base, head)
    for later, earlier, paths in found:
        print(f"{subject(later)}\n  rewrites lines added by {subject(earlier)}")
        for path, n in sorted(paths.items()):
            print(f"    {path}: {n} line(s)")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
