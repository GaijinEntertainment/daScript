# src/builtin - the job queue

Companion to `ARCHITECTURE.md`; each section is cited by its anchor.

### A job's panic is the caller's {#jobque-team-panic}

Every job body runs under the same catch (`runWithCatch`), whichever way it was dispatched, and its
panic reaches the caller as the caller's own panic, `JOB EXCEPTION: <what> at <where>` - recoverable
by a `try/recover` around the dispatch for a graceful shutdown, and an exit code of 1 where nothing
catches it. The re-raise always happens where the caller's frame holds nothing a longjmp would skip:
with exceptions off a panic is a longjmp that runs no destructor, so the clones, the guards and the
recorder live in an inner scope and the message crosses it in a stack buffer.

A team dispatch - `parallel_for` in team mode, its indexed form and the multi-stage chain - runs its
chunks on worker clones and on the caller's own slot; the first panic is recorded under a mutex, the
failed context's exception is cleared, since the same context - a fork, or the caller itself - serves
the op's next chunk on its slot and a stop flag left by the interrupted lambda would cut that chunk
short, the team runs to completion, the clones are cleaned up, and the caller re-raises. A panic on
the caller's slot never longjmps out of the team callback mid-run: that left the workers waiting on a
completion that never came, and the stage chain's dispatch mutex held.

A fifo job (`new_job`, `parallel_for` off team mode) panics on a worker with no caller frame under it:
the worker records the first panic and clears its context, notifies and releases every wait group the
job's lambda captured and had not released itself - the panic skipped the job's own
`notify_and_release`, and a join on that group would otherwise never return - and the job's siblings
run on. The caller re-raises when its enclosing `with_job_status` block ends - which is where
`parallel_for` returns - or when the `with_job_que` block ends, before the drain's own complaint.
A block that panics itself leaves with its own panic instead (`#wait-group-block-panic`). A
`join` never raises: it may run inside a block whose guard a longjmp would skip. A detached
`new_thread` has no join point to report at, so its panic reports on the thread and ends the process
there, as before.

### A panic of the `with_job_que` block releases the queue {#jobque-block-panic}

`with_job_que` holds the process queue through a `shared_ptr` of its own scope and releases the queue
on the way out when that reference is the last. A panic of the block's own body - on the caller's
thread, outside any dispatch - is a longjmp with exceptions off, and one that left through the scope
would skip that reference: the count never returns to one, so no later `with_job_que` releases the
queue and `is_job_que_available` answers true for the rest of the process. The block therefore runs
under `runWithCatch`; the queue is flushed, drained and released exactly as on a clean exit, and the
block's panic leaves from there. It is the one panic that leaves: a job's panic recorded while the
block ran is taken and dropped with it, so it does not surface at the end of a later, unrelated
scope, and the drain's complaint is not raised.

### A panic of a `with_job_status` block outlives no wait group {#wait-group-block-panic}

The wait group of `with_job_status` - and so of `with_wait_group` and `parallel_for` - is a
`JobStatus` on the caller's C++ stack. Every `JobStatus` is a node of the process-wide tracking
list (`count_jobque_leaks`, `--track-job-status`), and its destructor unlinks it. With exceptions
off, a panic of the block that a `try/recover` outside catches would longjmp over that destructor.
The dead node stays linked; the next insert or unlink writes into that dead frame, which by then
belongs to a live call, and a later dispatch jumps to garbage.

The block therefore runs under `runWithCatch`. On a panic, the jobs it already dispatched still
hold the wait group, since each capture took a reference. The batch is flushed and the caller
waits, running queued jobs itself, until its guard's reference is the only one. It then takes the
group's lock once: the last `notify_and_release` drops its reference inside that lock and still
touches the group before it unlocks. The group is destroyed in order and the block's panic leaves.

The wait is bounded by the `with_job_que` drain timeout (3000 ms). A reference still held at the
deadline - a job blocked on input the block would have sent after its panic, a `new_thread` that
captured the group, an `add_ref` never released - cannot be outlived, and destroying the group
under it is the corruption above. So the process prints the panic and how many references are
held, and exits with `DAS_PANIC_EXIT_CODE` without teardown, as `#jobque-panic-teardown` does.

A job's panic recorded while the block ran is dropped with the block's panic, as at the end of a
`with_job_que` block. A job panic already pending when the block started - an outer group's job,
another thread's group - is kept and raised where it would have been.

### Idle channel consumers {#channel-idle-wait}

`Channel::pop` waits on a condition variable until an item arrives or all producers
complete. Pushes and producer completion notify that condition, so an idle consumer
needs no periodic timeout or host-clock query.

### Thread-loop collection boundaries {#thread-loop-collection}

`invoke_job_lambda` roots the repeated lambda's capture throughout the loop. Heap
collection runs only after a step returns true, when that step's stack has unwound
and persistent values reside in globals or the rooted capture. A false return is
the final step: it releases captured handles, skips collection, and proceeds to
capture-release verification.

### A panic that strands a job ends the process {#jobque-panic-teardown}

An uncaught panic in the entry function skips the program's own shutdown, so a job parked on a
channel pop, or a `new_thread` loop, is still running when the host tears the modules down - and
`~JobQue` joins its workers while the module destructor waits for every detached thread, both
forever. A hung process holds its port with nothing serving it, and a supervisor that restarts
on exit never sees one. So after printing the panic the host calls
`jobque_teardown_or_exit_after_panic`: one deadline, under which the detached-thread count must
reach zero - a live thread can still enqueue work - and the global que must then drain with the
count still zero - a drained job can still start a thread; the two are rechecked until both hold
in one pass. When that does not happen in time it prints that it is exiting without teardown and `_Exit`s
with `DAS_PANIC_EXIT_CODE` (-2, which a POSIX parent reads as 254) - the code both hosts also
return after a panic that did tear down, so an uncaught exception is told apart from a compile
error's 1; the panic was fatal already, and the leak and
heap reports a teardown would print describe a program that never reached its shutdown. Both
hosts call it: `daslang`
(`utils/daslang/main.cpp`) and the standalone exe's `jit_run_main_guarded`
(`src/builtin/jit_runtime.cpp`).
