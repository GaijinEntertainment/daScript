# dasLLVM architecture - stamped kernels

Companion to `ARCHITECTURE.md`: what the JIT does with a clone `daslib/tune` stamped - the check
that keeps a stamped kernel one straight body, and a class clone's callees compiled for its class.
The stamping itself is `daslib/ARCHITECTURE_TUNE_TEMPLATES.md`; the CPU classes are
`daslib/ARCHITECTURE_CPU_CLASSES.md`.

## A stamped kernel makes no call {#stamped-kernel-calls}

A stamp exists to be one straight body for its perm. A helper that did not inline, or a builtin
with no intrinsic row - a C++ call per element - leaves a kernel that still answers right and
only runs slow, so nothing else would show it. The emitter makes it a compile failure.

`try_llvm_code_function` (`daslib/llvm_jit.das`) gives a template stamp's impl and wrapper the
string attribute `das-stamped-kernel` (`STAMPED_KERNEL_ATTR`, `daslib/llvm_jit_common.das`). A
stamp whose `[hint]` says `cold` gets none: it is a family's witness, which asks the system a
question, not a kernel. After the optimizer runs, `stamped_kernel_calls` walks every marked
function and lists each call it still makes, by kernel and callee, with a count. Five calls are
allowed:

- an LLVM intrinsic (`llvm.*`), which is an instruction;
- `jit_get_shared_mnh`, a shared global's address;
- `jit_exception`, a thrown exception;
- `jit_keep_alive`, which calls the host's hook; under the `keep_alive` policy a loop reaches it
  once in 256 rounds;
- a wrapper's call of its own implementation - the optimizer leaves the body in either one.

Any other call fails the compile with the list (`stamped_kernel_call_error`). The one-module rail
panics in `run_pass_pipeline` (`daslib/llvm_jit.das`); a split partition returns the list as its
error (`run_split_emit_job`, `daslib/llvm_jit_run.das`).
## A template clone compiles its always-inline callees for its class {#fat-class-copies}

A clone stamped from a `def template` (`skills/tune.md`, `src=`) has no generator: the emitter
compiles its daslang body. `try_llvm_code_function` still reads `tune_class` and gives the impl
the class's `target-cpu`, `target-features` and `noinline`, and it sets the visitor's own
`jit_target` to the class's copy (`class_target`), so every intrinsic row and target gate in the
body picks the class's form (`ARCHITECTURE_TARGET_FEATURES.md`).

A kernel body leans on helpers marked `[hint(alwaysinline)]`. The emitter picks a helper's
intrinsic forms when it builds the helper's IR, once, for the module's target - the baseline. An
inlined baseline helper carries the baseline's forms into the clone, and the clone lowers for
its class in vain. So a clone above the baseline compiles each always-inline callee again for its
class:

- `callee_symbol` names, for a direct call from such a clone, the callee's class copy: its
  symbol with `` `<class>`` appended (`class_copy_symbol`). On the first reference in the module
  it declares the copy's impl and wrapper, gives the impl the class's target attributes and the
  marks the original carries (`[never_fast_math]`, strict aliasing), and queues the callee and
  the class on `g_class_copy_queue` (`daslib/llvm_jit_common.das`).
- `generate_class_copies`, called at the end of `irgen_functions` (`daslib/llvm_jit_run.das`),
  drains the queue. Each copy is `generate_llvm` again under the class's target, with
  `copy_klass` set: it defines the body under the copy's symbol (`defined_symbol`), publishes no
  hash global and runs no generator. A copy's own always-inline callees queue copies in turn.
- The block symbols of a copy are salted by the class (`block_name_salt`), so a block literal in
  the copy and the same one in the original are two symbols.

A clone at the baseline class makes no copies: its callees are already compiled for that
target. A callee without `alwaysinline` is not copied - a stamped kernel that still calls it
fails the compile (`ARCHITECTURE_STAMPED_KERNELS.md#stamped-kernel-calls`).

