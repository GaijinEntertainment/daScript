# dasLLAMA Documents Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture docs:
`ARCHITECTURE.md`, `ARCHITECTURE_DOCS.md`. Planned work: the `followup_<theme>.md` files beside this file.

**A diff that adds a file under `dasllama/` adds its charter line - text naming the file and what it
holds - to a companion's charters section, never to `ARCHITECTURE.md`, and names the file, or a name
pattern it matches, in that companion's line of the routing block of `ARCHITECTURE.md#file-charters`.**

**A time, rate, ratio or error a diff writes into an `ARCHITECTURE*.md` - one whose value depends on the box
that measured it - names each box it holds on.** A parity claim (X runs at Y's time) and a measured ordering
with no number (the faster lane) are ratios.

**A diff that adds or rewrites text in a `HOW_TO_*.md` under this folder (a diff retargeting a path
or a name in a step rewrites that step) writes each step as an imperative or a specification of the
code to write - never a narrative - citing the `ARCHITECTURE*.md#<anchor>` section that owns the
mechanism the step touches, and never restating that section's reasoning.**

**A trap a diff writes into a `HOW_TO_*.md` under this folder - a place where the procedure does
not hold - is one sentence at the step it applies to, naming the consequence the author meets.**

**A sentence a diff adds to a `HOW_TO_*.md` under this folder that tells of an event - a run, a
probe, a fix, who found what - is a defect; git keeps what happened.**
