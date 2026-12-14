# dasLLVM architecture - template stamps

Companion to `ARCHITECTURE.md`: how a `[tune]` family whose permutations are a `def template`
body is stamped, and the check that keeps a stamped kernel one straight body. The user surface
is `skills/tune.md`; a template clone under a CPU class is
`ARCHITECTURE_CPU_CLASSES.md#fat-class-copies`.

## A template stamp is the template's body with the perm's values {#tune-template-stamp}

`[tune]` and `[tune_companion]` take the body of a stamp from one of two places: `gen=`, the key
of an `[llvm_code]` generator, or `src=`, the name of a `def template` function - a function the
compiler never compiles by itself (`tune_body_key`, `daslib/llvm_tune.das`). `find_tune_template`
looks for the name in the compiling module first, then in every module of the program. A `src=`
that names no `def template` fails the annotation.

`bind = "name=value;name=value"` gives values the perm rows do not carry. The key of a template
stamp is the template's name, then a space and the `bind=` text, so two binds of one template
are two keys. A `bind=` name that is not one of the template's parameters after the function's
own fails the annotation (`tune_unknown_bind`): a misspelt name would otherwise set nothing and
still make a second key, a family stamped with the defaults.

A template stands for the tuned function when its leading parameters are the function's own, by
name and in order, and every parameter after them has a default (`tune_template_mismatch`).
`tune_apply` checks this for the function and for each companion before it stamps anything. The
leading parameters keep their names, so the body reads the function's arguments as they are.
`tune_template_body` clones the template's body and replaces each later parameter by the first
of three values:

- the perm row's argument of that name - an int, a bool, a float or a string constant;
- the `bind=` value of that name - an enumerator's name where the default is an enumerator,
  else a string constant;
- the parameter's default.

The stamp is still an `[llvm_code]` annotation, with one more argument, `tune_template = true`
(`llvm_code_is_template`, `daslib/llvm_jit_code.das`). The emitter reads it and compiles the
function's body as it compiles any function, instead of calling a generator. The stamped body
is part of the AST, so the function's AOT hash covers it, and the annotation's arguments fold
into the cache keys as every `[llvm_code]` argument does (`ARCHITECTURE_JIT_ENTRY.md#hint-folds`).

Only the LLVM JIT compiles a stamped body. On a program whose `jit_enabled` policy is off,
`stamp_llvm_code` adds no annotation and the function keeps its reference body.

A generator receives the target when the JIT calls it, and declines a row the target cannot run.
A template body has no such step: it compiles on any target, with each verb whose row the target
lacks falling to its portable loop. Such a row would race as a slow body under the row's name.
So in the tune and test grids a template row whose `requires=` this box fails keeps the reference
body (`stamp_grid_row`).

## A stamped kernel makes no call {#stamped-kernel-calls}

A stamp exists to be one straight body for its perm. A helper that did not inline, or a builtin
with no intrinsic row - a C++ call per element - leaves a kernel that still answers right and
only runs slow, so nothing else would show it. The emitter makes it a compile failure.

`try_llvm_code_function` (`daslib/llvm_jit.das`) gives a template stamp's impl and wrapper the
string attribute `das-stamped-kernel` (`STAMPED_KERNEL_ATTR`, `daslib/llvm_jit_common.das`). A
stamp whose `[hint]` says `cold` gets none: it is a family's witness, which asks the system a
question, not a kernel. After the optimizer runs, `stamped_kernel_calls` walks every marked
function and lists each call it still makes, by kernel and callee, with a count. Four calls are
allowed:

- an LLVM intrinsic (`llvm.*`), which is an instruction;
- `jit_get_shared_mnh`, a shared global's address;
- `jit_exception`, a thrown exception;
- a wrapper's call of its own implementation - the optimizer leaves the body in either one.

Any other call fails the compile with the list (`stamped_kernel_call_error`). The one-module rail
panics in `run_pass_pipeline` (`daslib/llvm_jit.das`); a split partition returns the list as its
error (`run_split_emit_job`, `daslib/llvm_jit_run.das`).
