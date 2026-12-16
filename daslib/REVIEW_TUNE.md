# daslib Tune Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
docs: `ARCHITECTURE_CPU_CLASSES.md`, `ARCHITECTURE_TUNE_TEMPLATES.md`.

**Routed from `REVIEW.md`: a diff it routes here applies this list together with it.**

**A change to `tune.das`, or to `cpu_features_pass` or `any_row_runs` in `cpu_class.das`, is
reviewed with `skills/internal/tune_internals.md` (repo root).**

**A diff that changes which body `tune.das` emits for a `[tune]` family, which permutation it
picks, or how it treats a tune sidecar (`<app>.tune.json`, the file `tune.das` writes its tuning
results to) that is stale or that another machine wrote is reviewed with `skills/tune.md` (repo
root).**

**A diff that changes the text of a line `tune.das` prints updates, in the same change, every
test and tool that matches that line.** A matcher left on the old text passes or fails without
testing anything.

**A compile-time file read a diff adds to `tune.das` registers the file with
`add_module_cache_dependency` before any early return, in the same change**
(`ARCHITECTURE_TUNE_TEMPLATES.md#tune-sidecar-cache-pin`). An unregistered compile-time file
read serves stale macro output from the module cache until an unrelated source file changes.

**A diff that adds a top-level section to the tune sidecar updates
`modules/dasLLAMA/dasllama/dasllama_exchange_schema.das` (repo root) in the same change** - that
schema accepts only the sections it lists, so it rejects every sidecar written after the diff
when one is uploaded to the dasLLAMA exchange, and the checked-in sidecars its test sweeps were
all written before the diff, so the test cannot show it.

**A host path a diff writes into the tune sidecar goes through `tilde_home` (`fio.das`); a host
path it passes to a filesystem call stays raw.** No filesystem call resolves `~`, and a recorded
path is read by other people, so it must not name the user whose run wrote it.

**A feature name a diff adds to the `CpuFeatures` bitfield, to a `JIT_CPU_CLASSES` row's
`features`, or to an `x64_tiers` tier gate in `cpu_class.das` has its cpuid line in
`das_cpu_supports` (`src/builtin/module_builtin_runtime.cpp`, repo root) in the same diff.** A
name the cpuid table does not know answers false on every box, so every permutation that
requires it falls back to its fallback body and no error names the cause.
