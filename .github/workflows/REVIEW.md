# Workflows Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc:
`skills/internal/preflight.md` (repo root).

**A diff that adds or changes a command in `pages.yml` that copies a file or folder under `web/`
(repo root) into a site that workflow deploys applies `web/REVIEW.md` (repo root) too.**

A per-PR lane is a workflow job that runs, directly or through a workflow that calls it, on every
pull request, or on every push to a branch other than `master`, that its path filter matches. A job
the author opts into, with a label or a tag in the PR body, is not one.

A per-PR check is a step or a matrix cell that a per-PR lane runs on such a pull request or push and
that fails the lane when the tree or a published artifact is wrong, together with the script or
build target it runs and the job's trigger, `if:`, `needs:`, `runs-on` and `timeout-minutes`.

A provisioning step prepares the runner or carries the job's state between runs - a checkout, a
toolchain install, a version pin, a cache restore or save - and is not a per-PR check.

**A diff that shrinks what a per-PR check checks, or stops its failure from failing the lane
(`continue-on-error`, a trailing `|| true`, a swallowed exit code), is a defect.**

**A diff that deletes a per-PR check, a provisioning step it needs, or a step whose output its job's
`if:` or matrix reads is a defect while no per-PR lane still runs the check's cases.**

**A diff that narrows the condition of a per-PR check on a `pull_request` lane narrows it only to a
`matrix.role` condition that still runs it on every pull request, or to the nightly-cron condition
(`github.event_name == 'schedule' || github.event_name == 'workflow_dispatch'`).**

**A per-PR check the diff adds fails the lane when it finds a defect.**

**A workflow the diff adds declares a `concurrency` group and `permissions` naming only the
scopes its own steps use.**

**A diff that makes `REVIEW.das` (beside this file) read fewer workflow files or jobs, report
fewer cases than before, or word a finding so it no longer names what failed is a defect.**

**A workflow the diff adds or deletes, or whose trigger or matrix the diff adds, changes, or
removes, adds, corrects, or deletes in the same change its row in the table under
`## What CI runs (per-PR + nightly)` in `skills/internal/preflight.md` (repo root), naming every
event that triggers it, each with its path filter when it has one - its globs, or words a reader
matches to every glob from the glob's path alone - and what the lane runs.** A lane the table
does not list, or lists wrong, is one nobody mirrors before a push.

**A workflow the diff adds or deletes, or whose trigger or matrix the diff adds, changes, or
removes, adds, corrects, or deletes in the same change its section in
`skills/internal/preflight.md` (repo root) - the heading beginning `## <workflow>.yml` - naming
its local mirror or saying it has none; a workflow with one such heading per job answers in the
section of each job the diff changes, and a trigger change corrects every section that names the
trigger.**

**A step the diff adds, renames, or deletes, other than a provisioning step, adds, corrects, or
deletes its entry, in the same change, in `skills/internal/preflight.md` (repo root): in the
section headed for the job that runs it when there is one, else in the workflow's own section
when there is one, else in a new section headed for either. A job the diff adds is entered
once, by its job id, and that entry covers its steps; a step added, renamed, or deleted in an
existing job is entered by its `name:`.**

**A step with a local mirror that the diff adds, renames, or deletes adds, corrects, or deletes
its row in that section's mirror table, in the same change, adding the table when the section
has none.**

**A per-PR check leaves the per-PR path only to the nightly cron (`github.event_name ==
'schedule' || github.event_name == 'workflow_dispatch'`), and the diff either names the
preflight gate - a check `preflight` runs locally before a push - that keeps it per PR
(`skills/internal/preflight.md` sec."extended_checks.yml") or states the platform no per-PR
cell has.** A job on a `pull_request` lane fits 35 minutes; what does not fit moves.

**A diff that adds or changes a per-PR check's steps or matrix cells, or adds, changes, or
removes a provisioning step a per-PR check needs, states in its PR body or commit message a run
of that check's command on one of the lane's platforms, naming which; an author with none of
the lane's platforms states that in the PR body instead, with the URL of the lane's green run
on the PR's head commit.** A check that fails for a non-defect turns a green branch red for
everyone.

**A diff that changes a per-PR lane's trigger, path filter, `if:`, `needs:`, `runs-on`, or
`timeout-minutes`, or a step whose `if:` runs it only on a self-hosted runner
(`runner.environment == 'self-hosted'`), and leaves the lane running on that pull request, states
in its PR body the
URL of the lane's green run on the PR's head commit.**

**A step in `pages.yml` that names more than one id under `examples/games/` spells them as a
`for g in <ids>; do` loop, never inline.** `examples/games/REVIEW.das` (repo root) reads the
deployed list from those loops; an inline list beside a surviving loop is one nothing
cross-checks.

**A diff never adds an id of an example outside `examples/games/` to a `for g in <ids>; do` loop in
`pages.yml` - name it outside that loop.**
