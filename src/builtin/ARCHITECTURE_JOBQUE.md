# src/builtin - the job queue

Companion to `ARCHITECTURE.md`; each section is cited by its anchor.

### A job's panic is the caller's {#jobque-team-panic}

A job body that runs on a worker or a fork context runs under one catch (`runWithCatch`), whichever
way it was dispatched, and its panic reaches the caller as the caller's own panic, `JOB EXCEPTION:
<what> at <where>` - recoverable by a `try/recover` around the dispatch for a graceful shutdown, and
the host's `DAS_PANIC_EXIT_CODE` (`#jobque-panic-teardown`) where nothing catches it. A team
dispatch that runs inline - one chunk, no workers, or team mode off - calls the lambda on the caller
under no catch of its own: those frames hold no C++ object with a destructor, so the panic leaves as
the caller's own panic, without the `JOB EXCEPTION:` prefix, and the lambda's capture stays on the
context heap. The re-raise always happens where the caller's frame holds nothing a longjmp would
skip: with exceptions off a panic is a longjmp that runs no destructor, so the clones, the guards
and the recorder live in an inner scope and the message crosses it in a stack buffer.

A team dispatch - `parallel_for` in team mode, its indexed form and the multi-stage chain - runs its
chunks on worker clones and on the caller's own slot; the first panic is recorded under a mutex, the
failed context's exception is cleared, since the same context - a fork, or the caller itself - serves
the op's next chunk on its slot and a stop flag left by the interrupted lambda would cut that chunk
short, the team runs to completion, the clones are cleaned up, and the caller re-raises. A panic on
the caller's slot never longjmps out of the team callback mid-run: that left the workers waiting on a
completion that never came, and the stage chain's dispatch mutex held.

A fifo job (`new_job`, `parallel_for` off team mode) panics on a worker with no caller frame under
it, and its panic belongs to the wait groups its lambda captured and had not released itself. Its
groups are the top-level fields of the lambda's capture typed `JobStatus?`: a group reached through
a struct, tuple or array field is not one, and neither is a `Channel` or another `JobStatus`
subclass; a job holding none of them is group-less. The worker clears its context and notifies and
releases each such group - the panic skipped the job's own `notify_and_release`, and a join on that
group would otherwise never return - writing the panic into the group under the group's own lock as
it does; the job's siblings run on. A group keeps the first panic written into it, and a job that
captured two groups writes into both, so each group's owner learns its job failed. The record is a
pointer in the `JobStatus` that stays null until a panic: a group's clean end reads it once. A group
raises only its own record, at its own end: the end of its `with_job_status` block - which is where
`parallel_for` returns - or `job_status_remove` for a group made by `job_status_create`, after the
group is deleted. A group that is never removed leaks, and the jobque leak report names it. A job
that holds no group when it panics - it captured none, or released them before its panic - records
into the queue-level record instead, one per process. Every `with_job_que` block raises what that
record holds at its end, before the drain's own complaint - so a nested or concurrent `with_job_que`
raises a group-less job's panic dispatched under another scope too. A block that panics itself
leaves with its own panic instead (`#with-block-references`). A `join` never raises: it may run
inside a block whose guard a longjmp would skip. A detached `new_thread` has no join point to report
at, so its panic reports on the thread and ends the process there.

### A panic of the `with_job_que` block releases the queue {#jobque-block-panic}

`with_job_que` holds the process queue through a `shared_ptr` of its own scope and releases the queue
on the way out when that reference is the last. A panic of the block's own body - on the caller's
thread, outside any dispatch - is a longjmp with exceptions off, and one that left through the scope
would skip that reference: the count never returns to one, so no later `with_job_que` releases the
queue and `is_job_que_available` answers true for the rest of the process. The block therefore runs
under `runWithCatch`; the queue is flushed, drained and released exactly as on a clean exit, and the
block's panic leaves from there. It is the one panic that leaves: whatever the process-wide
queue-level record holds is taken and dropped with it - a group-less job's panic from this block,
or from another scope that recorded it meanwhile - and the drain's complaint is not raised.

### A user block runs where a panic skips no destructor {#invoke-under-catch}

With exceptions off a panic is a longjmp, and it runs no C++ destructor. So the binder invokes
user code - a block, a peek or gather callback - only where nothing with a destructor that
matters is live, or under `runWithCatch` with that object in a scope the panic is re-raised
after (`context->rethrow()`). An object whose destructor matters: a held mutex, a token, a
`JobStatus` linked in the tracking list, a container that owns items.

- A block the primitive's contract runs under its lock - `LockBox` `get`, `grab` and `update`,
  `Channel` `pop`, `try_pop` and `pop_with_timeout`, and the channel and stream peeks - keeps
  the lock for the block and runs it under the catch inside the locked scope, so the lock is
  released before the panic leaves. A panic that left under it would leave the mutex locked,
  and the next call on that primitive would wait forever.
- A panicked `grab` leaves the box as it was: still full, not cleared, its `isReady` unchanged,
  so a later `grab` takes the same value. A panicked `update` stores nothing: the box keeps the
  pointer it had, though a block that changed the value in place before its panic leaves the
  change.
- A stream pop holds the popped bytes, and a gather holds the drained items, across the
  callback; the catch wraps the item's invoke, or the gather's whole loop, so they are freed
  before the panic leaves - a gather's drained channel items are tracked `Feature`s, which a
  skipped destructor would leave in the tracking list. `gather_and_forward` forwards its items
  even when the callback panicked. The catch is a `setjmp`: a gather takes one per call, never
  one per item, since a gather runs every audio block.
- `with_jobserver_token` returns its token before the block's panic leaves. `with_jobserver`
  holds its `Jobserver` on the heap and destroys it once the queue drained, then raises the job
  queue's outcome as `with_job_que` does. A drain that did not finish leaves jobs running that
  can hold or take a token, and a token points into its `Jobserver`'s state: that `Jobserver` is
  kept alive and never freed, the one leak this path takes.

The stack primitives of the `with_*` blocks are the case that needs more than a catch
(`#with-block-references`).

### A `with_*` block outlives every reference to its primitive {#with-block-references}

`with_job_status` - and so `with_wait_group` and `parallel_for` - `with_channel`, `with_stream`,
`with_seq_box` and `with_lock_box` each put their primitive on the caller's C++ stack. Every
primitive is a `JobStatus`, a node of the process-wide tracking list (`count_jobque_leaks`,
`--track-job-status`), and its destructor unlinks it. A node whose destructor is skipped stays
linked; the next insert or unlink writes into that dead frame, which by then belongs to a live
call, and a later primitive or dispatch crashes.

The block runs under `runWithCatch`. When it ends - by a panic, or with references other than
its own still held - the jobs it dispatched may still hold the primitive, since each capture
took a reference. The batch is flushed and the caller waits, running queued jobs itself, until
the block's own reference is the only one. On every end, clean ones included, it then takes the
primitive's lock once: the last `notify_and_release` drops its reference inside that lock and
still touches the primitive before it unlocks. `job_status_remove`, `channel_remove`,
`lock_box_remove`, `stream_remove` and the deleting `seq_box_release` take the same lock once
before they delete. The primitive is destroyed in order, and then the block's panic leaves - or,
for a block that ended while the primitive was referenced, the panic
`synch primitive deleted while being used (ref=N)`, N the references it ended with. Nothing
throws from a destructor, so an exceptions-on build keeps the same order.

The wait is bounded by the `with_job_que` drain timeout (3000 ms). A reference still held at the
deadline - a job blocked on input the block would have sent, a `new_thread` that captured the
primitive, an `add_ref` never released - cannot be outlived, and destroying the primitive under
it is the corruption above. So the process prints the block's panic, or that the block ended,
and how many references are held, and exits with `DAS_PANIC_EXIT_CODE` without teardown, as
`#jobque-panic-teardown` does.

For `with_job_status`, the group's own recorded job panic is dropped with the block's panic, as the
queue-level record is at the end of a `with_job_que` block, and dropped too when a block that ended
while referenced raises `synch primitive deleted while being used`. Every other group's record - an
outer group's job, another thread's group - belongs to that group and is raised at that group's end.

### A team dispatch its caller works beside is begun and ended by that caller {#jobque-team-split}

`team_parallel_for_indexed_begin` publishes a dispatch's chunks to the workers and returns, so
the calling thread does other work while they run; `team_parallel_for_indexed_end` with the handle it
returned has that thread claim the chunks still left, waits for the ones in flight, and raises a
chunk's panic as any team dispatch does (`#jobque-team-panic`). Between the two the calling
thread holds the queue's team dispatch (`JobQue::teamParallelBegin` to `teamParallelEnd`): no
other thread's team dispatch starts, and one the calling thread makes runs inline on it. The
split's state is written under that hold. Where the queue publishes nothing - one chunk, no
workers, team mode off, or a split of the same thread already open - begin answers false and
the end runs every chunk on the caller, which the handle carries (`TeamSplitState::published`).
A panic of the caller's own code between the two skips the end and would leave the dispatch
held, so that code runs under a `try` whose `recover` ends the dispatch before the panic goes
on.

### A word another party writes is waited on in two spins {#spin-wait-word}

`spin_wait_word(word, was, limit_usec)` returns true once the 32-bit word at `word` differs
from `was`. The writer is outside the program's sight - a device storing through page-locked
memory mapped into its address space, or another thread - so every read is an atomic load: the
word is loaded again every pass, where a plain read in a daslang loop is one the optimizer may
lift out of the loop, and another thread's store is seen in order. The wait is two
spins, the spin window's shape (`src/misc/ARCHITECTURE.md#spin-window-clock-stride`). The first is
`SPIN_WAIT_WORD_FREE_PASSES` passes of one CPU spin hint and one read, with no clock: a wait
that ends inside it, the common one, costs no clock read. The second reads the clock once
every `SPIN_WAIT_WORD_CLOCK_STRIDE` passes and returns false at `limit_usec`, counted from the
second spin's start; a limit of zero or less ends the wait after the first. The caller owns
what a false means - its own blocking wait, or an error. The function never parks the thread,
so it belongs where the answer is microseconds away. A daslang thread that writes the word
stores it with `store_word(word, value)`, an atomic release store: a plain store against the
atomic loads is a data race, which ThreadSanitizer reports. Both functions access the raw word
as `std::atomic<uint32_t>`. The C++17 object model does not define that access - the defined
form is C++20's `std::atomic_ref` - so it is an implementation constraint, not portable C++17:
`static_assert`s in `src/misc/job_que.cpp` hold the type to the size and alignment of
`uint32_t` and to lock-free, which makes a toolchain where the access would not be a plain word
access fail to build.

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
