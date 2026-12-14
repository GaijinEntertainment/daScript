# dasLLAMA Race Picks Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture docs:
`ARCHITECTURE_MEASUREMENT.md`, `ARCHITECTURE_MEASUREMENT_KERNEL_RACE.md`,
`ARCHITECTURE_MEASUREMENT_FAT_START.md`. Planned work: the
`followup_<theme>.md` files beside this file.

A pick is a diff's change to which candidate ships, new code's first choice included; a diff that
times a candidate and keeps the shipped code picks nothing.

**A diff that cites a timing, anywhere it writes it, as the reason it picks one candidate over
another - a constant's value, or another way to compute the same quantity: a kernel body, a
predicate, a dispatch order, how kernels are launched (graph replay or direct launch, one stream or
several, the shared-memory carveout, where data moves between devices) - takes the winner from a
race: one script, in one process, timing every candidate once per round.** Timings from two
commits or processes pick nothing.

**A diff that picks a candidate by a race leaves every candidate it raced selectable by a flag or
argument - in the code the diff ships, or in a race script in the tree at the diff's tip when the
shipped code cannot select it.**

**A diff whose pick lands outside the `performance/defaults/` profile entries and rests on a race, wherever
the race ran, or that adds a race script whose winner lands outside those entries, or changes which candidates
such a script times, puts the race's output lines, one per candidate and each naming it, in the PR body.** A
defaults profile entry is the tuner's pick, whose backing tuner line `performance/REVIEW.md` asks for.

**A diff whose race picks a numeric threshold - a cutoff a predicate compares against, or any
integer compiled into a kernel variant as a constant - that lands outside the
`performance/defaults/` profile entries, between candidates that differ in that number alone, times
the chosen value and, on each side of it where the variant's template or emitter accepts a value, at least one
such value, in that race.**

**A diff that picks one candidate for several GPU backends off a race whose winner differs between
backends picks one that leads on at least one backend and is level on every other, and puts beside
the race's output lines each backend's noise - the largest gap between a candidate's times, summed
over the race's shapes, in two rounds.** A candidate is level when no other's summed time beats it
by more than that noise, and leads when it beats every other by more; a backend where the pick
trails ships its own winner.

**A race a diff adds to a shipped exe's startup - a timed run-off between candidate implementations whose
winner sets a knob - runs on synthetic inputs only, never loading a model, never spawning a child process.** A
shipped exe carries no vehicle model (a real model file a harness run drives) and no harness script, so a
model or a child there is a hang or a silent skip.

**A shipped exe's startup race races only a GPU pipeline-state twin - two precompiled pipeline-state
objects the dispatcher picks between at run time, raced to set a runtime knob - never a `[tune]`
kernel family, whose pick ships in a `performance/defaults/` profile instead**
(`ARCHITECTURE_MEASUREMENT_FAT_START.md#fat-first-start`). A `[tune]` winner needs a recompiled
clone the shipped exe does not carry.
