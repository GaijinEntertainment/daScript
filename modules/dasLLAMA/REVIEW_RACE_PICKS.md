# dasLLAMA Race Picks Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture docs:
`ARCHITECTURE_MEASUREMENT.md`, `ARCHITECTURE_MEASUREMENT_KERNEL_RACE.md`,
`ARCHITECTURE_MEASUREMENT_FAT_START.md`. Planned work: the
`followup_<theme>.md` files beside this file.

A pick is a diff's change to which candidate ships, new code's first choice included; a diff that
times a candidate and keeps the shipped code picks nothing.

A box race times candidates on the box that will run them, which serves the winner; the tuner runs it and the box's
tune file keeps the result, or the program runs it as it loads. A timing whose winner a diff writes into the code
is not a box race. A start-up probe runs a kernel as the program loads and checks its output, to learn whether this
box runs it right.

**Where neither a set environment knob nor a setter called from outside `dasllama/` chooses for it, GPU code whose
choice a box race on synthetic inputs or a start-up probe decides takes the result the box's tune file holds, or runs
the race or probe as the program loads - it never skips one, ignores its result, or picks by a fixed rule instead.** A
file without a race's name holds no result of it. Load time and another box's timing are no reason to skip.

**A diff that removes a box race, a GPU kernel from one, or all but one of its candidates, while the tree serves the
work it decides, is a defect - keep the candidates and the race.**

**A diff that adds a form to serve in place of a box race's winner adds it to that race as a candidate, and keeps the
race and the candidates already in it.**

**A diff that reads the result of one race or probe as what hardware the box has, and so skips another whose kernels
compile on that box, is a defect - run each.** The same hardware can win one race and lose the next.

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

**A shipped exe's startup race races only what a runtime knob sets on the GPU - which precompiled
pipeline-state objects the dispatcher runs, or a number a dispatch reads - never a `[tune]` kernel family,
whose pick ships in a `performance/defaults/` profile instead**
(`ARCHITECTURE_MEASUREMENT_FAT_START.md#fat-first-start`). A `[tune]` winner needs a recompiled
clone the shipped exe does not carry.
