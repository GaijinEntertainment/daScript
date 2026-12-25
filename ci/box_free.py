#!/usr/bin/env python3
"""How many runners of the self-hosted box are free for this run, one `<label>=<count>` line per label.

    box_free.py        (GITHUB_TOKEN needs `actions: read`; the lines are GITHUB_OUTPUT's format)

GitHub has no "this runner, or else a hosted one": a job sent to a busy box waits. The list of
runners needs an administrator's token, so the count comes from the jobs instead - every job of an
active run that names the label and has not finished holds a runner or waits for one.

The jobs of one push start together and each workflow looks for itself, so this push's own jobs are
not counted here; `ci_matrix.py` keeps them apart with a claim number for each job.

Zero for every label when the run may not use the box, and when the jobs cannot be read: a hosted
runner always works.
"""
import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

# the runners the box registers under each label
RUNNERS = {"dasci": 3, "dasci-win": 2}
# the workflows with a job on the box; a run of any other holds none of its runners
WORKFLOWS = ("build.yml", "extended_checks.yml", "nightly.yml")


def may_use_box(event_name, event, repository, switch):
    """A fork's pull request is outside code: it never runs on the box."""
    if switch != "on":
        return False
    if event_name != "pull_request":
        return True
    return ((event["pull_request"]["head"].get("repo") or {}).get("full_name")) == repository


def own_run(run, event_name, event, sha):
    """This push's run, or a run of the same pull request that this push has just cancelled."""
    if run["event"] != event_name:
        return False
    if event_name != "pull_request":
        return run["head_sha"] == sha
    head = event["pull_request"]["head"]
    return (run["head_branch"] == head["ref"]
            and (run.get("head_repository") or {}).get("full_name") == head["repo"]["full_name"])


def count_free(jobs):
    taken = {label: sum(1 for j in jobs if j["status"] != "completed" and label in j["labels"]) for label in RUNNERS}
    return {label: max(0, total - taken[label]) for label, total in RUNNERS.items()}


def api(path):
    out = subprocess.run(["gh", "api", path], check=True, capture_output=True, encoding="utf-8", timeout=60)
    return json.loads(out.stdout)


def other_jobs(event_name, event, repository, sha):
    runs = {}
    for status in ("in_progress", "queued"):
        for run in api("repos/%s/actions/runs?status=%s&per_page=100" % (repository, status))["workflow_runs"]:
            if os.path.basename(run["path"].split("@")[0]) in WORKFLOWS and not own_run(run, event_name, event, sha):
                runs[run["id"]] = run
    with ThreadPoolExecutor(8) as pool:
        pages = pool.map(lambda i: api("repos/%s/actions/runs/%d/jobs?per_page=100" % (repository, i))["jobs"], runs)
        return [job for page in pages for job in page]


def main():
    event_name, repository = os.environ["GITHUB_EVENT_NAME"], os.environ["GITHUB_REPOSITORY"]
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as f:
        event = json.load(f)
    free = dict.fromkeys(RUNNERS, 0)
    if may_use_box(event_name, event, repository, os.environ.get("DASCI_RUNNERS")):
        try:
            free = count_free(other_jobs(event_name, event, repository, os.environ["GITHUB_SHA"]))
        except (subprocess.SubprocessError, OSError, ValueError, KeyError) as e:
            # one line: a workflow command ends at the first newline
            detail = " ".join(("%s %s" % (e, getattr(e, "stderr", None) or "")).split())
            sys.stderr.write("::warning::the box's load is unknown, every job goes to a hosted runner: %s\n" % detail)
    for label, count in free.items():
        print("%s=%d" % (label, count))
    return 0


if __name__ == "__main__":
    sys.exit(main())
