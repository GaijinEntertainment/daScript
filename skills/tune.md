# Kernel tuning - `[tune]` and the per-app tune sidecar

`daslib/tune` turns **one reference function into a tuned kernel family**: a
grid of code-generation permutations, a per-app record of which one wins, and
a small policy rail that keeps an application honest about whether it is
running tuned code. A permutation's body comes from an `[llvm_code]` generator
(the JIT-time external code generator, `gen=`) or from a `def template`
function (`src=`), so the family only *generates* under the LLVM JIT; on every
other tier the reference body runs verbatim.

`daslib/tune` registers all six annotations - `[tune]`, `[tune_perm]`,
`[tune_companion]`, `[tune_scope]`, `[tune_policy]`, `[llvm_code]` - and the
default-policy pass; the framework behind them is `llvm/daslib/llvm_tune`,
which `daslib/tune` reaches as a member of the `tune_framework` group (dasLLVM joins it exactly when the build is configured with it) and re-exports; a direct `require llvm/daslib/llvm_tune` marks a program as framework-only - without dasLLVM its files still compile, but the shells are inert and no `<name>_variants()` registry exists. **Any program
that reaches the framework through `daslib/tune` alone can spell the annotations and compile whether or not dasLLVM is configured.**
Without dasLLVM every one of them does nothing at all - no sidecar read, no
stamp, no `<name>_variants()` registry, no tuner spawn - and the reference
body IS the function.

The design goal is that a shipped application reaches *its own box's* floor
with **defaults that are data** - a small JSON sidecar - rather than a fork
of the kernels per machine. The winners are compile-time stamps: the front
end reads the sidecar - or the library's shipped defaults profile - and
stamps the winning permutation onto the function before codegen.

The sidecar is **per-app**: `<app>.tune.json` beside the app - the root
script this process runs (the first `.das` on the command line), or the
binary itself when there is none (standalone exe, embedded host).
`DAS_TUNE_FORCE`, then `DAS_TUNE_MANIFEST`, override the location
(*Sidecar location and staleness*); an in-process
`set_tune_manifest_runtime_path` outranks both. A sidecar **older than
the running binary is stale** and its `"kernels"` winners read as absent
everywhere - a rebuilt binary invalidates every measured winner, so
copied-around stale files can never resurrect dead measurements. The
framework never reads `"runtime"`: that section describes the box, not the
binary, so the library that reads it decides per verdict (*Sidecar location
and staleness*) - dasLLAMA serves its knobs off a `stale_binary` sidecar and
applies nothing on `foreign_box` or `unreadable`.

```{note}

This is the `[tune]` framework (a grid of generated or template bodies). An
application's own loop-hint profile (e.g. dasLLAMA's `[tuned]` macro)
tunes a different thing, but shares the same sidecar file - perm winners
under `"kernels"`, library runtime knobs under `"runtime"`.
```

## Overview

```das

options gen2
require daslib/tune

// one reference function, a grid of [llvm_code] generator permutations,
// and a per-ISA fallback for an app with no sidecar yet.
[tune_perm(kstep = 1), tune_perm(kstep = 2), tune_perm(kstep = 4),
 tune(gen = "mylib::gemm_gen", fallback = "kstep2")]
def gemm(a, b, c : float?; n : int) : void {
    // reference implementation - runs on the interpreter, AOT, and any
    // target the generator declines. Never edited per box.
}
```

At compile time exactly one winner is stamped onto `gemm`:

* the sidecar entry for `gemm` when one exists (this app has been tuned on
  this box, and the sidecar is not stale),
* else this box's CPU-class entry in the library's shipped defaults profile
  (*Shipped defaults profiles* below) - a covered box is tuned by its first
  compile and never restarts,
* else the `fallback=` permutation (a generic per-ISA default),
* else the reference body.

A harness discovers the winner by benching the whole grid, then records it in
the sidecar. The next compile picks it up. Nothing about `gemm`'s callers
changes - the annotated function *is* the real symbol.

## The annotations

### `[tune_perm(...)]`

One grid row. Its arguments are passed verbatim to the `[llvm_code]`
generator, or replace the template's parameters of the same names for a
`src=` family (*Template families* below); either way they fold into the JIT
DLL cache key. `suffix="..."` overrides the auto-derived variant name;
`requires="feat"` is a fallback-eligibility hint (a comma-separated AND of
`|`-separated OR alternatives, matched against the host CPU features plus the
`DAS_JIT_*_FORCE_FEATURES` overrides; `!feat` passes where the feature is
absent, which is how a row serves a class and none above it - `f16c,!avx2`). `tune_requires_ok(expr, target)` evaluates
such an expression on its own, and `tune_pick_fallback(chain, target)` runs the same
rule over a `;`-chain of `suffix` / `suffix:requires` entries - that is how a
library whose permutations are *generated*, with no row to hang `requires=`
on, still gets a per-ISA default.

### `[tune(gen="key", fallback="suffix")]`

Closes a bracket of `[tune_perm]` rows (annotations apply in declaration
order; `tune` consumes the rows banked before it). `gen=` is the
`[llvm_code]` generator key; `src="template"` in its place names a
`def template` function, and one of the two is required. Beside `src=`,
`bind="name=value;name=value"` sets template parameters the rows do not
carry (*Template families* below). `fallback=` is a `;`-separated chain tried in
declaration order - the first permutation whose `requires=` hint passes on
this box is the manifest-less default; `reference` forces the original body.
The tuned function needs an **explicit return type**.

### `[tune_companion(fn="sibling", gen="key")]`

Listed between the `[tune_perm]` rows and `tune(...)`. Stamps a sibling
function with the **same** permutation from the same manifest entry - the
two-function stamp, so a kernel and (say) its repack-layout query can never
desync, JIT-time declines included. The sibling is a plain function declared
earlier in the same module, with an explicit return type. `src=` and `bind=`
take the place of `gen=` here exactly as on `tune`.

A companion may carry its **own** manifest entry, keyed by its function name:
when that entry names a permutation of the same grid that this box can run,
the companion stamps it instead of the main entry's. The harness writes one
only where it measured a different winner for the sibling - the dasLLAMA tuner
gives the kq gemv its own seat among the rows sharing the tile winner's plane
layout - and never for a companion whose choice must follow the main (the
layout query). No entry = the companion follows the main entry.

### Template families - `src=` and `bind=`

A family can be written in daslang instead of a generator. `src=` names a
`def template` function - one the compiler never compiles by itself - declared
before the tuned function, in its module or in a module the program requires.
Each stamp is the template's body with the perm's values in it:

```das

options gen2
require daslib/tune

def template scale_template(var dst : float?; src : float const?; n : int64;
                            width : int = 4) : void {
    static_if (width == 8) {
        // the eight-lane body
    } else {
        // the four-lane body
    }
}

[tune_perm(width = 4), tune_perm(width = 8, requires = "avx2"),
 tune(src = "scale_template", fallback = "width8;width4")]
def scale(var dst : float?; src : float const?; n : int64) : void {
    // reference implementation
}
```

* **The parameter rule.** The template's leading parameters are the tuned
  function's own, by name and in order, and every parameter after them has a
  default. The body reads the function's arguments through the leading ones.
  A template that breaks the rule, or a `src=` that names no `def template`,
  fails the compile at the annotation. The rule holds for each companion too.
* **The values.** Each parameter after the leading ones becomes the perm row's
  argument of that name; else its `bind=` value; else its default.
  `bind = "name=value;name=value"` gives values the rows do not carry: an
  enumerator's name where the parameter's default is an enumerator, else a
  string. A `bind=` name that is not one of those parameters fails the
  compile at the annotation. Two binds of one template are two separate
  families.
* **Other tiers.** Only the LLVM JIT compiles a stamp. Under the interpreter
  and AOT the function keeps its reference body.
* **`requires=` in the grid.** A generator declines a row its target cannot
  run; a template body compiles anywhere, its verbs falling to their portable
  loops. So in the `tune` and `test` grids a template row whose `requires=`
  this box fails keeps the reference body instead of racing a slow stand-in.
* **A stamped kernel makes no call.** After the optimizer runs, a template
  stamp may call only LLVM intrinsics, the runtime's shared-global lookup and
  exception throw, and its own implementation. A helper that did not inline,
  or a builtin with no JIT intrinsic, fails the compile with a list of each
  kernel, callee and count. Mark the body's helpers `[hint(alwaysinline)]`. A
  stamp whose function says `[hint(cold)]` is not checked: it is a witness that
  asks the system a question, not a kernel. Under `DAS_TUNE_MODE=fat` each
  class's clone gets its own copy of every always-inline helper it calls,
  compiled for that class.

## The mode contract

The `DAS_TUNE_MODE` environment variable selects the compile-time behavior:

`normal` (default)
    Stamp exactly one winner onto the function (manifest > `fallback=` >
    reference). No variant stubs are emitted; a reference-row-only
    `<name>_variants()` registry still exists so harness code compiles in
    every mode.

`tune` / `test`
    Stamp the full grid as `<name>__<suffix>` clones plus the
    `<name>_variants()` registry (name -> function-pointer rows). A harness
    benches them and records the winner (`tune`), or bit-exact-gates every
    variant against the reference row (`test`). A build for a CPU class - a
    cross triple's, or the one `DAS_JIT_BASELINE` names - stamps only the
    rows whose `requires=` the class passes: a mint under a class races what
    the class can run, and a family with no such row keeps a one-row registry.

`fat`
    A standalone exe (`-exe`) or library (`-lib`) under
    `DAS_JIT_BASELINE=<class>` that carries one `<name>__fat_<class>` clone per
    CPU class a `[tune_scope(defaults=)]` ships a profile for, and picks the
    clone from cpuid at startup - for a library, when the host creates its
    context (*The fat build* below). Refused outside `-exe` and `-lib`, and
    without the baseline.

```{note}

A sidecar with **no entry** for a function falls through to its
`fallback=` - a sidecar written before a kernel family landed must not
silently drop that family to the reference tier. An explicit `"reference"`
entry forces the original body.
```

## Tuner wiring - `[tune_scope]`

A library that owns tuned kernels declares one scope:

```das

[tune_scope(name = "mylib", tuner = "../harness/tune_mylib.das")]
struct private MyLibTuneScope {}
```

`tuner=` (resolved against the declaring file) names the harness that
regenerates this library's winners; the policy rail and `--tune` run it with
`DAS_TUNE_MANIFEST` pointed at the app sidecar. `covers=` (optional,
`;`-joined module names) extends the scope's *demand* beyond its declaring
module: the completeness check requires a sidecar entry for every `[tune]`
function AND every non-`perm=`-pinned `[tuned]` loop-hint kernel across
the declaring + covered modules (dasLLAMA covers its math/quant modules, so
first-start auto-tune sweeps loop hints too). A `[tune]` family whose every
`[tune_perm]` row carries a `requires=` the build target fails - the class
`DAS_JIT_BASELINE` or a cross triple names, else this box's CPU features -
is not demanded: no row of it can run here, so it stamps its reference body
and owes no entry. The demand is AST-derived; a
tuner that misses a demanded kernel re-tunes every start, and the startup
warning **names the missing kernels**. `version_of=` (optional,
`"module/CONST"`) pins the scope to a library version: the sidecar's
provenance must record that int constant's current value (under the
lowercased constant name; `version_key=` overrides), so bumping the constant
on kernel work invalidates every box's winners. The annotation names that
module by string only, so the declaring module must `require` it as well
(suppress the unused-require lint), and the scope's tuner must stamp the
value with `tune_provenance_note` - an unstamped pin re-tunes on every
start. The pin rides the same
completeness check everywhere it runs - the policy rail, `daspkg release
--quick`'s inherit gate, resolver adoption. The winners themselves live in the ONE
per-app file - every library's tuner **upserts its own keys** and preserves
everyone else's (that upsert is the isolation contract; "is this scope tuned"
is per-key completeness, not file existence). Reading winners needs no scope
at all - every `[tune]` resolves against the app sidecar. `defaults=` (optional,
resolved against the declaring file) names the directory of shipped defaults
profiles (the *Shipped defaults profiles* section): an untuned box stamps its
CPU class's profile at compile time instead of racing.

```{warning}

The default-`auto` policy fires only for app roots that **see**
`daslib/tune` - a library owning scopes must re-export it
(`require daslib/tune public`), or its apps silently get no default
policy. Re-export `daslib/tune` alone, not your module's whole public
surface (a blanket `public` on a module that also re-exports
`jobque_boost` floods requirers with name ambiguities).
```

## Shipped defaults profiles - `[tune_scope(defaults = "dir")]`

Kernel winners follow **instruction sets, not boxes**: within one CPU feature
class the same permutation wins on every box - what differs from box to box
inside a class sits in the noise band - so one minted answer serves them all.
(A seat is the permutation slot one kernel family's winner occupies.) A
library ships those answers as checked-in profile files -
`<dir>/<class>.tune-defaults.json`, each the `"kernels"` section of the
minting box's full mint plus a provenance recording that box's `features`
fingerprint (and any `version_of=` pin value). Runtime knobs, race tables and
box identity never travel - all three are properties of the box that measured
them, not of its class.

The class names follow the features `requires=` can gate: `x86-amx` (AMX-INT8 +
AMX-TILE over the 512-bit VNNI gate) / `x86-vnni512` / `x86-vnni256` / `x86-avx2` /
`x86-avx` (AVX and F16C with no AVX2) / `x86-base`, `arm-sve` / `arm-i8mm` / `arm-neon`, and `wasm-simd128` for a
wasm64 cross build (*Cross builds* below); any other
architecture gets no class, so no shipped profile matches and such a box always races (`tune_process_target().klass` is the class this
compile builds for - this box's, unless `--jit-target-arch`, `DAS_JIT_BASELINE`
or a cross triple names one - and `tune_class_chain(target)` its adoption
ladder). The profile is read at **compile time**: with no sidecar entry, a
`[tune]` or `[tuned]` kernel walks the ladder from that class downward and
stamps its entry from the first profile
that exists and matches the scope's version pin (`tune_status` reports the
source as `profile`). The auto/restart guard then walks the same ladder at
startup and races only what the profile could not answer:

* families the profile has no entry for (it predates them), and
* families with an ISA-gated seat this box unlocks that the profile's minting
  box could not race - decided by comparing each `requires=` against the
  profile's recorded `features`.

A box the profile covers completely is **done at its first compile**: nothing
is raced, no sidecar is written (a sidecar means something was *measured* on
this box), and the process does not restart. A box the profile covers only
partly adopts the profile's entries into the app sidecar (a normal local write
- staleness, box identity and the JIT DLL cache re-key all behave as for a
mint), races the residue through the ordinary tuner spawn with the
`--tune-only` filter armed, and re-execs (under `restart`, exits asking for a
manual restart) - so a box whose own class is `x86-vnni512`, adopting an
`x86-avx2` profile, races only the families whose `requires=` names an AVX-512
VNNI feature.
Adoption is skipped entirely under `--tune` - a forced re-race stays a full
local mint. A profile whose pinned version differs is skipped and the walk
continues to the next class down; when nothing in the ladder both exists and
matches, the box races the full grid.

Because a kernel reads the profile at its own compile, the `[tune_scope]` that
names `defaults=` must already be on the AST: declare it in a module every
covered module `require`s. A `covers=` module that compiled before a
`defaults=` scope is a compile error - its kernels would have stamped fallbacks
while the startup guard read the same box as covered and never restarted.

A maintainer produces a profile on the minting box after a full `--tune` mint
with `tune_profile_export(path, klass)` - it refuses an empty or stale
sidecar. Every sidecar save also stamps the box's `features` fingerprint into
provenance - that is what later lets an adopting box tell the seats the
profile's minting box already raced from the ones its own ISA unlocks.

## Application policy - `[tune_policy]` and `--tune`

**Untuned does not start.** Any application whose program root has a `main`
and whose libraries declare tune scopes gets the `auto` policy **by
default** - no annotation needed: an incomplete or stale sidecar with no
shipped profile to answer it tunes at startup and re-execs, so one launch
already serves tuned kernels. The
`[tune_policy]` annotation on `main` overrides the flavor (the `auto` /
`restart` flavors prepend a runtime guard to its body):

```das

[export, tune_policy(missing = "error")]   // dev mode: fail the compile instead
def main {
    // ...
}
```

```{list-table}
:header-rows: 1
:widths: 12 88

* - `missing`
  - behavior when a scope's sidecar entries are absent or stale
* - `fallback`
  - stamp `fallback=` silently (also what `DAS_TUNE_POLICY=fallback` - the
    CI kill switch - forces everywhere; it kills the rail, not the stamps - a
    shipped profile still stamps, and only `DAS_TUNE_POLICY=reference` clears
    stamps outright)
* - `warn`
  - loud compile-time banner with the exact tuner command
* - `error`
  - fail the compile with the same message - the dev mode
* - `auto`
  - **the default, declared or not**: tune at startup (a guard runs each
    incomplete scope's tuner), then **re-exec** the process; the fresh compile
    stamps the winners. One launch, then it runs. A box its class profile
    covers never reaches the tuner or the re-exec - its first compile already
    stamped the profile.
* - `restart`
  - like `auto` but no re-exec - tune at startup, then exit asking for a
    manual restart.
```

Programs whose root has no `main` never get the default - dastest-driven
test files run `[test]` functions, so the test suite never tunes-on-start.

`DAS_TUNE_POLICY=reference` is the A/B truth tier: it serves the ORIGINAL
bodies - no stamps at all, for `[tune]` families and loop-hint `[tuned]`
kernels alike - on a fully tuned box too, and announces itself once per
compile. `fallback` is not it, because a chain's first viable perm can be the
very stamp under test. It is environment-only: `[tune_policy(missing =
"reference")]` is a compile error, because the `[tune]` stamps in required
libraries compile before the root that would declare it.

`--tune` after `--` on the application's command line forces the tune path
even when the sidecar is complete (a re-tune; the flag is stripped from the
re-exec so the child converges). The guard reads it at **runtime**, not at
macro time: the AST module cache (on by default) can serve a warm compile
whose macros never ran for this process, so a macro-time read of argv would
miss `--tune`. `DAS_TUNE_POLICY` overrides the declared value -
`DAS_TUNE_POLICY=fallback` is the CI kill switch.

The re-exec arms `DAS_TUNE_RELAUNCH` for its child, and a relaunched process
that still reads a scope as untuned neither tunes nor relaunches again: it
reports that the tune did not converge and runs the stamps it has. Each link
of a relaunch chain is a live process holding a JIT context, so a defect that
flips completeness between the guard and the compile costs one restart instead
of stacking processes until the box runs out of memory.

`--tune-only <tokens>` (comma-separated; implies `--tune`) re-tunes only the
kernel families whose name contains one of the tokens - after landing one
family's kernels, `--tune-only gemm` re-mints that family in seconds instead
of walking every family the app owns. A skipped family races nothing and
writes nothing, so its sidecar entry survives the upsert. The filter rides
the tuner process chain as `DAS_TUNE_ONLY`, and a harness consults
`tune_family_selected(name)` at each family boundary. On a box with no
complete sidecar a filtered mint leaves the scope incomplete (the startup
warning names the missing kernels) - the first full mint still has to happen.

Two further escapes exist for a run that must not mint. `--jit-opt-level=0`
flips the *injected default* to `fallback`, because winners raced under O3
codegen mean nothing at O0; a declared `[tune_policy]` is left alone, and
`DAS_TUNE_POLICY` still overrides either way. `tune_suppress_mint("KNOB")`
is the runtime twin, called from a library `[init]`: it suppresses the
`auto` / `restart` mint process-wide, so untuned scopes keep their fallback
stamps and the process runs. The name passed is the override the caller acts
for, and it is printed verbatim in the suppression line. An explicit `--tune`
outranks both.

```{note}

Tuning cannot happen mid-compile: the tuner is a separate daslang process,
and adopting its winners means new compile-time stamps regardless. That is
why `auto` tunes at runtime and re-execs into a fresh compile rather than
stamping in place - which also keeps the winners cross-module-safe (a
required library's kernels are stamped at their own `[tune]` time, not
mutated after the fact). A shipped profile needs no tuner, so unlike a mint
it can be picked up by the very compile that needs it. Re-exec is why an
`auto` application's `main` must return `void` or `int`.
```

## Standalone builds

A frozen artifact must not demand or run tuning:

* **Cross-box artifacts** (`policies.tune_frozen` - set by the `-aot` C++
  generator and by dastest's AST serializer) are fully tune-free - every tune
  annotation is inert, only the reference-row registries are emitted. Per-box
  stamps would otherwise desync the artifact against the box that consumes it.
* **AOT-consuming runs** (`policies.aot`) are tune-free only when the JIT is
  off: a stamp changes the function's semantic hash, so a stamped function
  would fail the AOT link. Under `-jit` the JIT supersedes AOT bodies and
  tuned stamps stay live.
* **A native standalone exe or library** (`daslang -exe`, `daslang -lib`; a cross build: *Cross builds* below) still *stamps* - an exe built beside a
  sidecar ships those winners (a local-use artifact by definition), and one
  built without ships the class-profile stamps of the build box's class - or
  of the `DAS_JIT_BASELINE` class - or the generic `fallback=` stamps when no
  profile covers it - but the policy rail is dead (no `[tune_policy]`, no
  `--tune`). The exe DOES get the status `[init]`, so the artifact
  self-reports its baked stamps (`tune_status()` / `log_tune_status` work
  inside a standalone exe). A native exe carrying any `[llvm_code]` kernel
  also *targets the build box* (CPU **and** feature gates, decided before the
  target-flag pass) so the stamped generators actually emit instead of
  declining to their reference bodies on the generic-CPU rail; under
  `DAS_JIT_BASELINE` it targets the class instead, and a kernel-free exe stays
  generic/redistributable.

### Cross builds

A cross build (`--jit-target=<triple>`) is tuned by its target, never by the
box that builds it. A wasm64 triple builds for the class `wasm-simd128`: the
`requires=` gates are checked against that class's feature set (`simd128`),
and each `[tune]` function stamps the class profile's winner, else the first
`fallback=` entry the class passes, else the reference body. The sidecar
beside the app is not read - the build box measured it for its own CPU - and
only `DAS_TUNE_FORCE` names a file that stamps. Any other triple gets its
class from `DAS_JIT_BASELINE=<class>` - the way to build for a target whose
hardware is fixed, a console - and is tuned the same way. A triple with
neither has no class, and its tune annotations are inert: the artifact
carries reference bodies, and only a `--jit-compile-only` dump keeps them
live, for inspection.

One more compile is inert for a different reason: under the host's
`-documentation` policy - a documentation or reflection root - every tune
annotation and the policy rail are off. Ask with `is_building_documentation()`.

`daspkg release` applies "untuned does not start" to artifacts at **build
time**: the `-exe` build's release-deps JSON reports every scope with
per-key completeness (`tune_scopes_status`), and every scope that declares a
tuner **re-mints on every release** - a frozen exe never tunes, so an
unmeasured winner would ship forever. `--quick` is the only mode that
inherits an existing sidecar, and only a complete, fresh one; an incomplete
or stale sidecar mints even under `--quick`. A tuner that *refuses* (the
noise probe's hard ceiling, a supervisor interrupt) fails the release rather
than shipping fallbacks quietly. daspkg then rebuilds so the exe bakes the
measured winners, and ships the sidecar beside the exe as
`<bundle>.tune.json` (touched newer than the exe - the `"runtime"` knob
section travels with the artifact, and the file documents the baked
winners). The sidecar it measures against is the source-side one beside the
app script; the bundle gets a byte-identical copy.

## The fat build - `DAS_TUNE_MODE=fat` under a baseline class

One exe or library that runs on every box of a CPU class and still serves each
faster class its own kernels:

```text

DAS_JIT_BASELINE=x86-avx2 DAS_TUNE_MODE=fat daslang -exe -output myapp myapp.das
```

`DAS_JIT_BASELINE` names the class the exe's plain code targets - `x86-base`,
`x86-avx2`, `x86-vnni256`, `x86-vnni512`, `x86-amx`, `arm-neon` (M1),
`arm-i8mm` (M2 and later) or `arm-sve` (Graviton3+); a class is a feature set, never a box model, and
every profile is keyed by one. Under `fat`, every `[tune]` function gets one
clone per class of its arch's ladder that a `[tune_scope(defaults=)]` ships a
profile for, at or above the baseline, plus the baseline itself - adding a
profile file to the defaults directory grows the exe. Each clone stamps its
class profile's winner (else the `fallback=` chain resolved against the class's
feature set, else the reference body), is lowered by the backend for its class
alone, and never inlines into the baseline code around it. Companions clone
per class alongside. A grid clone and a fat clone keep the function's own
`[never_fast_math]` and `hint(...)` and no other of its annotations. The function's own body becomes the dispatch: a chain of
direct calls over a runtime mask, most capable class first, the baseline last.
The mask is one LLVM-side word of process memory, so a job context forked
with its init script skipped dispatches like the main context.

At startup the exe reads cpuid, refuses a box that lacks any feature of the
baseline class, and sets the mask to every class of the ladder the box is in.
`DAS_TUNE_FAT_CLASS=<class>` pins one class instead - the A/B lever for the
clones an exe carries - and refuses a class the box is not in. `tune_status()`
lists one row per clone with its `klass`, and `log_tune_status` marks the
classes this box runs.

Kernels are baked: a fat exe carries no grid, no tuner and no policy rail, and
a re-tune is a new profile and a rebuild. A per-box sidecar beside the exe
keeps its `"runtime"` section's role (the library reads those knobs at load);
its `"kernels"` section says nothing to a fat exe. `daspkg release --fat
<class>` builds one: no mint, no shipped sidecar, and a kernel whose
baseline-class clone came from no profile refuses the release (the deps JSON's
`fat_unprofiled` list names it). `[tuned]` loop-hint kernels do not clone:
they take the baseline class's profile, so a fat exe's hinted loops run the
baseline's hints on every class. dasLLAMA's fat exe races its runtime section
at first start on the box it runs on and keeps it in a per-user file
(`~/.dasllama/tune/<exe>.tune.json`), never beside the exe.

A standalone library builds the same way - `daslang -lib` in place of `-exe` -
and carries the same clones. The class pick runs in the same generated `[init]`
as in an exe, and a library runs its `[init]`s when the host creates its
context (`<lib>_create`, where `<lib>` is the C function prefix of the
library); a box that lacks any feature of the baseline class fails that create,
and `<lib>_last_error(NULL)` names the class. `tune_library_built()` is true
inside any `-lib` build, fat or not, that has a `[tune_scope]` and a `[tune]`
function, once the generated tune-status `[init]` has run - it runs in no fixed
order with the program's other `[init]`s, so ask from code that runs after
`<lib>_create` returns, never from an `[init]`. Code that would write a
per-user file for an exe - a sidecar beside the binary, a file under the home
directory of the user - checks it first and skips the write, because the host
owns the process and its files.
The dasLLAMA library reads no sidecar, skips the first-start race, and runs the
default runtime knobs.

## Sidecar location and staleness

The sidecar is `<app>.tune.json` beside the app: `utils/myapp/main.das`
reads and writes `utils/myapp/main.tune.json`; a standalone exe (or an
embedded host with no `.das` on its command line) uses the binary's own stem.
The app identity is the first `.das` argument before `--` on the process
command line - the AST module cache keys on the root script and the `DAS*`
environment, so a warm compile stamped this run's file too; a bare `--tune`
after `--` is not in the key, which is why the policy guard reads it at
runtime. No declaration is needed; `DAS_TUNE_FORCE`, then `DAS_TUNE_MANIFEST`,
override the location, and
`set_tune_manifest_runtime_path` points the get/set APIs at a file of the
process's own choosing - a self-managed harness, a test - and outranks both,
so a test redirecting its sidecar in-process never writes the box
manifest a runner pinned for it.

A sidecar whose mtime **predates the running binary's** is stale: its
`"kernels"` read as absent (stamps fall back, the policy rail re-tunes), and
the first `tune_manifest_set` resets the document - every section but this
box's own `"runtime"`, whose knobs and crowns are facts of the box, not of the
binary. Measurements never outlive the binary that made them. A sidecar carrying another box's
identity is stale too - measurements are a property of the box - unless
`provenance.applied_box` names this box, which is how a scope resolver (below)
adopts a compatible sibling box's mint deliberately. That identity is the
five-field `platform|arch|model_id|os_build|cpu` string `tune_box_identity()`
builds, and the compare runs through `box_match_key`, which folds the volatile
Windows `os_build` UBR, so a monthly cumulative update does not re-tune while a
real OS-version change does.
A scope declaring `version_of=` adds a third axis: a sidecar minted at another
library version reads incomplete for that scope alone.

`DAS_TUNE_FORCE=<file>` builds against one tune file, whichever box made it and
whenever - a box sidecar or a class profile, which carry the same `"kernels"`
map. The file takes the place of the sidecar: it outranks `DAS_TUNE_MANIFEST`
and the file beside the app, and only `set_tune_manifest_runtime_path` outranks
it. The file is never judged stale or foreign - the identity of another box and
a date before the binary are both accepted - and the compile prints one line
naming the knob. Nothing writes it: a save into the forced file refuses, prints
that the file is for building from, and returns false. In every other way it
acts like a `DAS_TUNE_MANIFEST` file: the policy rail is off; a kernel the file
has no entry for falls to its class profile, then to `fallback=`; a scope the
file leaves incomplete gets the loud warning. The file sets no class, so set
`DAS_JIT_BASELINE` beside `DAS_TUNE_FORCE` to the class the file was minted
for: that is the class the code is built for, and each winner's `requires=` is
checked against its feature set. Without the baseline that check runs against the building box, and a
winner the box cannot run drops to the `fallback=` chain with a printed line. A
fat build does not read the file: each clone stamps its own class profile. The
knob is for an artifact built for hardware the build box is not - a console,
the lowest class of a fleet.

Every "untuned" refusal **names its reason** via `tune_sidecar_verdict`
(`TuneSidecarReason`) - `absent` (no sidecar at the path), `stale_binary`
(both dates), `foreign_box` (both identities; checked before the date, so a sidecar another box minted whose
`provenance.applied_box` does not name this box reports `foreign_box` whatever its mtime),
`unreadable` (not a tune
sidecar), `version` (both values), `missing` (the kernel names), so a bare
"untuned" never leaves the operator to diff provenance by hand. And when `DAS_TUNE_MANIFEST`
or `DAS_TUNE_FORCE` names a file that reads untuned, the compile prints one loud warning per
scope instead of silently stamping fallbacks - an explicit manifest disables
the policy rail, so nothing else would say so, and a measurement run believing
its winners are live while stamping fallbacks is the exact hazard the sidecar
model exists to prevent.

Two seams let a supervisor or a network service participate:

- `tune_set_scope_resolver(fn)` - registered from an `[init]` (which must run
  before the guard at the top of `main`), consulted by
  the auto/restart policy guards before spawning a scope's tuner - and after
  the *Shipped defaults profiles* section's adoption, which outranks it: a
  partial adoption, one that still owes a race, skips the resolver entirely
  and races the residue instead. A resolver
  that can satisfy the scope another way (dasLLAMA's exchange client downloads
  a matching per-box sidecar from dasllama.io) returns true; completeness is
  re-checked, never trusted, and `--tune` never consults it.
- `tune_interrupt_requested()` - true while the file named by
  `DAS_TUNE_CONTROL` exists. Tuners poll it between kernel families and abort
  without minting; the measurement in flight always completes. (A tuner that
  spans multiple processes end-gates each process's own write, so an interrupt
  in a later process leaves earlier processes' mints on disk.)

## Runtime status - `tune_status()`

`tune_status()` returns one row per `[tune]` function - its winning suffix,
the source (`manifest` / `profile` / `fallback` / `reference`), the scope, and
the file the stamp came from (the sidecar, or the profile). It is populated
when the application declares `[tune_policy]`. `log_tune_status("myapp")` is
the ready-made "am I tuned?" surface - it logs the table at `LOG_INFO`
(`<n>/<total> kernels tuned for this box`, one line per function, plus a
`--tune` hint when any kernel is on the `fallback` or `reference` tier), and
is a no-op when the table is empty. Call it at startup:

```das

log_tune_status("myapp")   // or iterate tune_status() yourself
```

## What a tune shows

A tune is minutes of work spread over a chain of child processes, so before
the wait the framework says both that it is tuning and that the process will
restart afterwards. During the wait it shows a progress display:

```text

[#####-------------]  9/25   dot_q8q8   finalists 47/80   4 live   1m12s
```

Outer counter (kernels done), the kernel being tuned, the screening pass and
its round counter, how many grid rows are still in contention, and observed
elapsed. **Nothing there is predicted** - the segments are far too uneven for
an ETA to mean anything, so none is offered.

Three verbosity levels, selected by `--tune-quiet` / `--tune-verbose` on the
application (or `DAS_TUNE_VERBOSITY` directly):

`silent`
    Nothing at all.

`normal` (default)
    The display, and the closing summary.

`verbose`
    Every line the tuner prints, and no display.

### Progress events

The display is driven by events the tuner emits as prefixed lines on stdout -
a pipe is the only channel that spans the process chain:

```text

@tune plan scope=dasllama_kernels total=25
@tune begin name=dot total=20
@tune step i=5 phase=narrowing live=12
@tune end name=dot winner=vec8_u2 verdict=holds ms=4180
```

`ms` on the end event is the family's wall time since its begin, so what
each family costs - and what shipping a profile buys - is answerable from
any mint's log. A harness may also stamp its own mint walls into the
sidecar's provenance, as dasLLAMA's does.

A process **renders** the display when its own stdout is a terminal, and
otherwise **forwards** the events untouched, so whatever is capturing it (a
supervisor, a parent tuner) can render instead. Forwarding is unconditional;
verbosity gates only what a human sees. That is what lets `silent` mean
literally nothing on a terminal while a supervised run still records the full
event stream.

Raw tuner output is muted only while a display is actually live, so a tuner
that emits no events keeps printing exactly as it always did.

A harness emits events with `tune_progress_plan` / `_kernel_begin` /
`_kernel_step` / `_kernel_end`. A different front end (a GUI, a status page)
consumes them with `tune_progress_feed` and renders `tune_progress_line`.

## Measurement: windows, margins, the noise probe

A tuner decides with a stopwatch, and the stopwatch is the same one
llama-bench uses (`ref_time_ticks`: QPC / `CLOCK_MONOTONIC`); what differs is
what sits between two reads. The rule: **one timed window is tens of
milliseconds** - a window the size of an OS timer tick reads scheduler jitter
as a verdict - and **a winner is decided by margin, not by ranking**: a row
takes the seat only when its median beats the shipped fallback by the win
margin - 3% in the dasLLAMA harness, or the highest probe cv seen so far in
the run, whichever is larger, so a noisier box demands a wider win - and keeps
it only when it still does in a validation re-race against that fallback
alone. Everything inside the margin is the same measurement, and the fallback
holds - deterministic beats lottery. A winner that loses its margin in the
re-race, or whose margin sits under the closing probe's floor, is **demoted**
to the fallback, per kernel; the mint still lands. Neither the race nor the
re-race ever refuses a sidecar; the only refusal is the probe's hard ceiling,
below.

The race shape that follows from this, per kernel family: a warm pass sizes
each row's reps so its window lands near the target; a short screen races the
whole grid; the finalists are the best candidate and its twins (every row
within the margin band of it, the whole tie set, capped) plus the fallback; the
seat is decided on the finalists' medians; among tied finalists the
**incumbent** - the previous sidecar's winner - keeps the seat, else the
fallback, else the first in grid order, so a re-mint moves a kernel only when
the box actually changed. A family with no candidate after the screen is done
in seconds: its fallback holds.

The noise probe is a **witness, not a gate**: a harness times one fixed kernel
in the same tens-of-ms windows at the start, mid-run, and at the end, and
stamps what it saw (`noise: ok` / `noisy`, `noise_probes`, the measured
`noise_floor_cv_pct`). Only a **busy** box - cv past a hard ceiling (10% in
the dasLLAMA harness; the note threshold is 2%) - refuses, with
`DAS_TUNE_NOISE_OVERRIDE=1` turning that refusal into a pass stamped
`noise: overridden`. A probe over the note threshold gets one settle-and-retry
before its cv is stamped (a transient the run itself caused fades in seconds;
outside noise does not).

The framework carries the policy and the math; the harness carries the probe:

- `tune_noise_threshold_pct(paranoid)` - the note threshold: 2%;
  `DAS_TUNE_NOISE_CV=<pct>` overrides for calibration (and a value above the
  hard ceiling raises the ceiling with it). The `paranoid` argument is
  ignored.
- `tune_noise_override()` - `DAS_TUNE_NOISE_OVERRIDE=1` turns the hard-ceiling
  refusal into a pass, stamped `noise: overridden`; the escape always leaves a
  mark.
- `tune_median(samples)` / `tune_cv_pct(samples)` - rank by the median over
  every measured round a row ran (print best-of alongside); a best-of far
  under its own median is a per-kernel noise flag.
- `tune_provenance_note(key, value)` - attach the noise verdict, the
  validation outcome (`validation: ok`, `validation_demoted`,
  `validation_max_drift_pct`) and any other measurement condition to the
  `"provenance"` section of every subsequent sidecar save in the process.

Two placement rules from the dasLLAMA harness (the worked consumer): every
sidecar `race` row carries the winner's `margin_pct` over the fallback and,
after a demotion, the `demoted` row's name - "how much did it win by" and "what
lost its seat" must be answerable from the file; and the closing probe runs
**before** any GPU race in the same process, so the bracket covers exactly the
window that produced the winners. (GPU races block the thread, and a thread
that blocked wakes cold - the same E-core transient a sleep causes.)

Level drift between the race and the re-race (`validation_max_drift_pct`) is
stamped and noted, never judged: a row's absolute level moves with the
interleave it ran in and the box's clock state, while same-window margins
hold, so cross-window medians prove nothing. There is one protocol - no
paranoid budget, no fast race: `--tune-paranoid` is accepted and runs the
same protocol; the debugging concession is accepting an existing sidecar.

## Adding a kernel family

1. Write the reference `def` with an **explicit return type**. Then either
   write a `def template` for the bodies (*Template families* above), or
   register a generator key under `[llvm_code]` (`llvm/daslib/llvm_jit_code.das`).
2. Add the `[tune_perm]` grid, then `tune(src=, fallback=)` or
   `tune(gen=, fallback=)`; any `[tune_companion]` rows go between the two.
3. A library that already declares a `[tune_scope]` absorbs the new family
   automatically - same sidecar, same tuner. Otherwise declare one scope on a
   dummy struct in that module.
4. Teach the harness to bench `<name>_variants()` and record the winner with
   `tune_manifest_set("<name>", winner)`. A demanded kernel with no sidecar
   entry re-tunes the whole scope on every start, so a family the harness does
   not sweep yet still needs its shipped fallback recorded.

## Writing a harness

A tuner is an ordinary `[export] def main` compiled with
`DAS_TUNE_MODE=tune`, so the `<name>_variants()` registry holds the full
grid as function pointers - under a build for a class (a cross build, or
`DAS_JIT_BASELINE`), the rows the class can run. It benches them (see the Measurement section
above and `modules/dasLLAMA/tune_for_this_box.md`), then records the winner:

```das

let ok = tune_manifest_set("gemm", winning_suffix)
```

`tune_manifest_set` writes to the `DAS_TUNE_MANIFEST` the policy rail sets
when it spawns the harness, so the winner lands in the app's sidecar. It
UPSERTS: other functions' entries and other sections survive. A following
`normal` compile stamps it.

## Sidecar format

A sectioned JSON object - perm winners under `"kernels"`, library runtime
knobs under `"runtime"` (owned by the library that reads them), the race
tables behind each multi-variant winner under `"race"`, and `"provenance"`
(who wrote it) refreshed on every write:

```json

{
    "kernels" : { "gemm" : "kstep4", "gemm_gemv" : "reference" },
    "provenance" : { "binary" : "...", "platform" : "windows", "arch" : "x86_64",
                     "features" : "avx2;f16c;fma;sse4.2",
                     "noise" : "ok", "noise_probes" : "start cv 0.40%; mid1 cv 0.14%; end cv 0.28%" }
}
```

`features` is the box's fingerprint over the known `requires=` feature names,
stamped on every save - it is what a shipped defaults profile exported from
this sidecar uses to tell covered seats from unlocked ones.

It is a per-app, per-box artifact - gitignored (`*.tune.json`), and any
change re-keys the JIT DLL cache automatically (the winning permutation's args
fold into the DLL basename).

Every mint is also archived to `<home>/.tune-history/<box>/` (or
`DAS_TUNE_HISTORY`): successful mints copy the whole sidecar - provenance and
race tables ride inside, so each archive is self-contained - and failed mints
leave a marked `.FAILED.json` stub. Nothing in the history is ever deleted;
it is the box's longitudinal health record, and `tune_history_archive` is the
framework call a mint wrapper makes. A re-mint also snapshots the previous
sidecar to `<sidecar>.bak` and prints the diff - winner changes with their
margins from the new race tables, plus the median time shift over shared
rows. Uniform shift = box state; scattered past-floor flips = a noisy mint;
same-direction twin flips = an estimator change.

```{seealso}

`modules/dasLLAMA/tune_for_this_box.md` - a worked application of this
framework (the dasLLAMA gen GEMM family), including the measurement
discipline that separates a real win from a benchmark artifact, and the
`dasllama-server` / `dasllama-cli` pair sharing one box's winners.
```
