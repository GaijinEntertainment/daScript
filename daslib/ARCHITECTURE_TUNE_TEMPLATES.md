# daslib architecture - tune stamps and the sidecar

Companion of `ARCHITECTURE.md` (contract: `../ARCHITECTURE_COMMON.md`): how `tune` stamps a
`[tune]` family whose permutations are a `def template` body, and why the sidecar it stamps from
is a module-cache dependency. The user surface is `skills/tune.md`; the JIT's check on a stamped
kernel is `modules/dasLLVM/ARCHITECTURE_STAMPED_KERNELS.md` (repo root).

## A template stamp is the template's body with the perm's values {#tune-template-stamp}

`[tune]` and `[tune_companion]` take the body of a stamp from one of two places: `gen=`, the key
of an `[llvm_code]` generator, or `src=`, the name of a `def template` function - a function the
compiler never compiles by itself (`tune_body_key`, `daslib/tune.das`). `find_tune_template`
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
(`llvm_code_is_template`, `modules/dasLLVM/daslib/llvm_jit_code.das`). The emitter reads it and compiles the
function's body as it compiles any function, instead of calling a generator. The stamped body
is part of the AST, so the function's AOT hash covers it, and the annotation's arguments fold
into the cache keys as every `[llvm_code]` argument does (`modules/dasLLVM/ARCHITECTURE_JIT_ENTRY.md`, repo root).

The LLVM JIT and the dasAsm JIT compile a stamped body. Under dasAsm only a `src=` family is
stamped: `stamp_llvm_code` adds no annotation for a `gen=` row there, whose generator emits LLVM
IR, and the function keeps its reference body (`ARCHITECTURE_CPU_CLASSES.md#cpu-classes`). On a
program whose `jit_enabled` policy is off, `stamp_llvm_code` adds no annotation either.

A generator receives the target when the JIT calls it, and declines a row the target cannot run.
A template body has no such step: it compiles on any target, with each verb whose row the target
lacks falling to its portable loop. Such a row would race as a slow body under the row's name.
So in the tune and test grids a template row whose `requires=` this box fails keeps the reference
body (`stamp_grid_row`).

## The tune sidecar is a module-cache dependency {#tune-sidecar-cache-pin}

`[tuned]` and `[tune_policy]` stamp a function's hints at macro time out of the tune sidecar,
and the module cache stores the stamped AST. A re-mint therefore has to invalidate the cached
record, or a later run serves stamps minted against the old sidecar until some source file
changes. The stamping paths (`tune_apply`, `tune_kernel_pick`) register the sidecar path with
`add_module_cache_dependency` through `pin_module_cache_dependency` before they read it; the
record carries the path with the file's byte size and content hash, and the reader re-validates both
before it trusts the payload. Content, not mtime: an app that rewrites its sidecar byte-identically on exit must not churn the cache.

`tune_view` also pins the argument `--jit-target-arch`: it picks the class whose profile is
stamped, and the module cache's path folds no argument after `--` but `--jit-target`.

The registration runs before the staleness gate, and for a path that does not exist yet,
because the mints that matter most produce no successful read - the first mint has no sidecar,
and a re-mint replaces one the gate rejected. An absent file registers as size -1 and hash 0,
which the next run's re-validation sees change. The pin sits beside the read, not inside
`read_manifest`: the runtime shares that reader (the box-profile pin at load, `tune_status`),
and a standalone exe binds every extern its functions name at startup, so a reader carrying the
`ast_core` extern would drag the compiler module into every exe - and a wasm cross-link, which
sees only the compiler-free runtime archive, has nothing to bind it to.

The shipped defaults profiles are the same kind of input: with no sidecar entry a kernel
stamps its class entry out of `<defaults>/<class>.tune-defaults.json`, so `pin_profile_chain`
registers every candidate on the class ladder it tries, existing or not - a profile that
appears, or is re-exported after a re-mint, must invalidate the stamps minted without it. The
staleness gate itself compares the sidecar's mtime with the running binary's, which no content
hash sees; the host closes that hole by keying its default module cache on the binary's
mtime and size, so a rebuild is a fresh cache rather than a hit on pre-rebuild stamps.

