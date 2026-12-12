# dasLLAMA Hooks, Overrides and Lane Pins Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc:
`ARCHITECTURE.md`. Planned work: the `followup_<theme>.md` files beside this file.

**A diff that adds or changes a function in a `dasllama/` file that performs work through a hook
another module registers makes it run its own CPU code for that work when the hook is unset or,
where it has no CPU code for that work, panic with a message naming the module to require.** A
function that returns quietly when the hook is unset leaves the program running without saying
which module it failed to require.

**A diff that adds or changes a function in a `dasllama/` file that reports whether a hook another
module registers is installed makes it return false when the hook is unset - never panic.**

**A diff that routes an existing `dasllama/` stage's work through a GPU hook, or registers a GPU
backend's implementation of an existing hook, keeps the stage's CPU code serving when the hook is
unset, and lands a test, run on each GPU backend the diff serves the hook from, that holds the
hook's output to the CPU code's output within a stated bar.** The CPU form serves every machine
with no GPU driver.

An override is an environment knob, a non-private setter in a `dasllama/` file whose value no
`dasllama/` code chooses and that a file outside `tests/` calls (a harness, tool, example or host -
a program embedding the engine), or an on-disk state file - one a run writes or a user places, never
data a build ships.

An override moves a gate, policy, threshold, or a folder or file the run reads or writes as data off
its default and so changes what the run executes, writes, reads, mints (writes as a prepared image),
or computes.

Submitting the same GPU work another way is such a change. A measured time, the run's own duration,
or the same work run at a different moment and submitted the same way is not. A CLI flag is never an
override, nor is an environment knob naming a program the run spawns whose path the run's record
carries in its `cmd`.

**A diff that adds an override without the announce is a defect.** An announce is the line the run
prints where the override changes the outcome.

**A diff that makes an override clamp or ignore its value at a site, or widens what it reaches,
makes that override's announce say so in the same change, adding the announce where none exists.**

**A diff that adds or changes an announce, or changes how a user sets an override or turns it
off, makes that override's announce name it by the spelling a user would set - the env variable,
the sidecar or file key, the setter's own name - and, for a knob that turns a default-on gate off,
the spelling that turns it off, or, when nothing turns it off, a statement that nothing does.**

**A call to a `set_*_q8` lane setter - one that picks whether a model family's weights run the
q8 or the float path - in a file under `dasllama/` or `harness/`, outside the body of another
`set_*_q8` setter, is followed at once by a `defer()` calling its `reset_*_q8` twin.** A q8 lane
choice still set after its caller returns silently changes the lane of the next model the process
loads.

**A diff that pins the CPU kernel backend - `pin_kernel_backend`, `select_kernel_backend`, or
`DASLLAMA_PIN_BACKEND` - pins it before the load it governs.** The loader repacks weights into the pinned
backend's layout, so a pin set after the load never reaches them.

**A diff that adds or changes a CPU kernel-backend pin path makes the run refuse or skip when
`kernel_backend_pin_refusal` names a reason - a backend the box has not registered, a batch-only backend, or
one the box cannot run - never fall through to the default.** A misspelled pin that falls through measures the
default backend under the pinned one's name.
