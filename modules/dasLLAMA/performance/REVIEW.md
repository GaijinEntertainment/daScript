# dasLLAMA performance Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
doc: `../ARCHITECTURE_MEASUREMENT.md`. Planned work: `../followup_general.md`.

**Never add a second validator for exchange submissions (record stores and tune sidecars) -
validate through `../dasllama/dasllama_exchange_schema.das` instead.**

**A diff that changes `provenance.noise`, `hardware.remote_desktop`, or a `dasllama_version`
pin in a `records/` row, an archived sidecar, or a `defaults/` profile by hand - the field
changes while the measured values of the artifact stay as they were - is a defect: re-mint the
artifact on a quiet box with no remote-desktop session instead.**

**A diff that changes a `kernels` entry of a `defaults/<class>.tune-defaults.json` profile
names, in the PR body, the box that ran the tune - a box of that CPU class, a box of a class
above it run under `DAS_JIT_BASELINE=<class>` when the body says no box of the class was at hand
(`../HOW_TO_GET_SIDECAR.md`, the class minted under a pin), a box of a lower class when no box of
the class or above it was at hand and the PR body names the class, the lower class and the entry it
copies, and a `../followup_general.md` row owes the class's own mint, or any box for `wasm-simd128` -
and quotes the tuner line naming the new value as the entry's winner, from the run that minted
the profile - that box's `../benchmarks/modules/.daspkg.log`, the output of
`../harness/dasllama_tuner.das` run on it, pinned or not, or, for `wasm-simd128`, the output of
the `DAS_TUNE_MODE=tune` node runs of `../harness/wasm_mint/run.cjs`; a changed entry no quoted
line backs is a defect - re-mint the profile on such a box.** A `kernels` entry names the variant
the tuner timed fastest there; an entry written by hand was never timed. A companion entry
(`tune_companion`) prints no winner line of its own: its main entry's line backs it. A lower class's winner uses only features every class above
it has, so it runs there, only not tuned for it.

**A diff that writes a `sha` on a `das` row (a run row whose `engine` is `das`) whose
`dasllama_version` is below `DASLLAMA_RELEASE`, the `engine_sha` of a sidecar archive no
current-release row names, or a ruler record's `meta.das_sha` makes it name a commit the branch
reaches: re-stamp to the commit the stamped artifact's exe was built at, or re-mint when the
branch cannot reach that commit.** An empty field names no commit, so it breaks this rule too.

**Weakening any check in `REVIEW.das` is a defect.**

**A diff that adds or hand-edits a commit stamp under this folder - a field, url, or recipe that
names a git commit by its hash - names, in the PR body, each such stamp, its value at the merge
base (none for an added stamp), and its value at the tip.**

**A diff that re-stamps an archived sidecar (`records/<box>.tune.<sha12>.json`) re-hashes and
renames the file and repoints every `records/<box>.json` row whose `tune_sha` named the old
name, in the same change.** The archive is content-addressed; a row left on the old name
points at a file that no longer exists.

**A diff that rewrites the rows of a `records/<box>.json` file under this folder - a re-mint -
updates, in the same change, every checked-in number under `modules/dasLLAMA/` cited from a
replaced row, or makes that citation name the replaced row's `sha` (a reference-engine row with no
`sha`: the checkout or requirements file its `versions` field names).**

**A diff that writes a run row carrying a `sha` to `records/<box>.json` names, in the PR body, for
each box it writes, the commit the timing exe was built at and when it was built** - the bench
stamps the HEAD checked out when it runs, not the exe's build, so the diff alone cannot show which
build timed the row.

**A diff that writes a `das` row (a run row whose `engine` is `das`) carrying a `sha` mints every
cell of it from the released `lcpp_bench` exe (`../benchmarks/lcpp_bench.das`, the `dasllama-bench`
exe `daspkg release` writes under `_rig/`) built at that `sha`, and names that exe in the row's
`cmd` - re-mint otherwise.**

**A `das` row a diff writes to `records/<box>.json` names the backend its run used; a row the
bench stamps `vulkan` from a run under `DASLLAMA_CUDA=1` is a defect** - a row stamped with another
home's name lands its rate in that home's leg and reads as that home's.

**A diff that writes a reference-engine row (a run row whose `engine` is not `das`) carrying a
`sha` stamps it with the standing ref pin (`DEFAULT_REF_SHA`, `../benchmarks/setup_lcpp_ref.das`)
and mints every cell of it from a binary built from that pinned checkout, in a flavor
`../benchmarks/setup_lcpp_ref.das` builds - re-mint otherwise.**

**A diff that writes a row whose cells two exes timed - a flat cell and a batched cell from two
binaries of one build - names both exes in the row's `cmd`.**

**A diff that writes a reference-engine row carrying no `sha` to `records/<box>.json` names,
in that row's `versions` field, the checkout that built the binary it timed; a reference row timed
through a Python package names, instead, the `../benchmarks/asr/requirements-<name>.txt` file
it installed from.**

**A diff that adds a `das` row to the `records/<box>.json` of a box `RETIRED_BOXES` lists
(`../dasllama/dasllama_exchange_schema.das`), adds a sidecar archive that no row whose
`dasllama_version` equals `DASLLAMA_RELEASE` names by its `tune_sha`, or changes the version pin
of either, writes `DASLLAMA_RELEASE` (`../dasllama/dasllama_version.das`) as that pin - re-mint
otherwise.** The pin is the row's `dasllama_version`, and `provenance.dasllama_version` in a
sidecar archive; for a sidecar with an `engine_sha`, read the value at that commit.

**A diff that writes a row to `records/<box>.json` mints that row from a run
`gen_bench_records.das` spawns, or from the `../benchmarks/lcpp_bench.das` command a
`../PROFILE.md` section documents, run by hand.**

**Only the reference cells of `gen_bench_records.das` - the cells that time, over a board
workload, a program this repository does not build - write a reference-engine row into
`records/<box>.json`.**

**A file under `records/mtp/` is written only by `../harness/mtp_ruler.das`, never by hand; a
diff that adds one names the ruler command line in the PR body.** Its shape is the ruler's
(`../ARCHITECTURE_MEASUREMENT.md#ruler-records`), and the board walkers (`list_record_stores`)
do not read it.

**A diff that adds or changes a `records/mtp/` file names its engines in `meta.das_sha`, and in
`meta.lcpp_version` when a reference arm ran (`-` when none did).**

**A diff that adds or changes a `records/mtp/` file carrying a reference-engine row with no
`das` row from the same run is a defect - re-mint the pair.**

**A diff that adds or changes a `records/mtp/` file whose `meta.settle` is missing, or below
the ruler's `--settle` default (the ruler's `--help` states it), names the reason in the PR body
and labels the file's rows `direction-grade` everywhere the change cites them - PR body, ledger
rows, architecture or profile docs.**

**A diff that writes a `das` row to `records/<box>.json` names on the row the codegen form of the
exe it timed - one unit, split, or split with LTO.** An exe builds in any of the three, and a rate
that does not name its form cannot be compared with one that was built another way.

**A diff that adds a field to what `write_bench_records` (`profile_common.das`) writes adds it
to `../dasllama/dasllama_exchange_schema.das`'s run validation in the same change** - the
validator ignores run keys it does not know, so an unvalidated field ships silently.

**A diff that adds or changes a fallback that recovers reference rows from a file on disk makes
it name the tool that writes that file and read the file for no other tool** - a row recovered
across tools lands in the second tool's record carrying the wrong engine, and looks real.

**Outside `model_specs()` (text, in `model_specs.das`), `asr_catalog()` (audio, in
`profile_common.das`) and `test_fixtures()` (the files a test reads that are no model, in
`model_specs.das`), a `.das` function under this folder that lists model files, quants,
board membership, provenance, or parity fixtures is a defect - write it as a view over those
three functions (a function that iterates, filters or picks their rows).** Board membership is
which models the site results board shows.

**A diff that adds or changes a view over `model_specs()`, `asr_catalog()` or `test_fixtures()`
recomputes from them on every call; a view storing a `url`, `bytes`, or `sha256` of its own is a defect.**

**A view over `model_specs()`, `asr_catalog()` or `test_fixtures()` selects its rows by one field
whose value on the row states membership; a view that matches a field against a list of literal values - file
names, name prefixes, recipe constants - is a defect.** A literal list is a second catalog that
drifts from the first.

**A diff that makes a records row, a sidecar archive or a `defaults/` profile under this
folder pin a model file pins it through that file's row in `model_specs()` (`model_specs.das`)
or `asr_catalog()` (`profile_common.das`) carrying the file's `url`, `bytes` and `sha256` or a
`recipe` a reader can run, or through one `model_specs.das` function whose own body carries the
file's `url`, `bytes` and `sha256`.** An accessor forwarding to another
accessor, or an unnamed table lookup, does not pin a file.

**A diff that adds a companion artifact - a file fetched or verified with a model and consumed
beside it: a projector, a draft head, an assistant sidecar, an image fixture - puts it in the
`companions` of the row that pins its carrier.**

**A diff that adds a row whose test cell consumes a companion pinned on another row - a fixture,
an oracle, a twin file that cell reads beside it - names that companion in the new row's
`companions`, in the same change; a diff that adds a companion an existing row's cell consumes
names it from that row too.** A box that fetches the row alone gets its companions with it, and
the cell runs instead of skipping.

**A diff that names, in a row's `companions`, a file another row's `companions` carries with a
`url` writes that entry with an empty `url`.** Each `serve_*` function lists a companion only from
the entry that has a `url`, so the file is listed once.

**A diff that changes what any `serve_*` function in `model_specs.das` returns - a `serve_*`
field on a row, the function's body, or a `companions` entry with a `url` on a row a `serve_*`
view reads - runs `utils/dasllama-server/test_model_catalog.das` (repo root), and it passes on
the changed tree** - the serving catalog is a view over these rows, so a row this folder ships
can fail that test.

**A convert, a bench, or a tune-state write reached from `fetch_models.das --fetch` is a
defect - `--fetch` downloads only, and unpacking a `gzipped_source` row's `.gz` to its pinned
`bytes` and `sha256` is the download.** Each has its own home: a conversion recipe runs
under `--convert`, a timing runs under `gen_bench_records.das` or a
`../benchmarks/lcpp_bench.das` cell, and a tune sidecar is written under a `--tune` run.

**A diff that adds a row or a `companions` entry carrying a `recipe` and no `sha256`, under a
local file name no row or entry carried before, or changes such a row's or entry's `recipe`,
records, in the PR description, the conversion command as run
and the produced file's identity - its byte size, or a `file_identity` hash.** `fetch_models`
reports such a row or entry `ok` on presence alone, so its run cannot tell a re-mint from the
stale file the old recipe made.

**A diff that adds to `model_specs.das` or `profile_common.das` a row or a `companions` entry
whose local file name, `bytes`, `sha256` or `recipe` no row or entry carried before, or changes
such a row's or entry's `bytes`, `sha256` or `recipe`, records in the PR description one
`fetch_models.das -- -o <name>` run per such row or entry (`<name>` its local file name), on a box
holding its model file, ending `0 pending, 0 failed` with the row or entry `ok`.**

**A diff that changes a row's or `companions` entry's `url` in `model_specs.das` or
`profile_common.das`, and not its `bytes`, `sha256` or `recipe`, or changes a constant such a `url`
interpolates, records in the PR description one unscoped `fetch_models.das --` run ending `0 failed`
in which every row or entry it repoints reads `ok`; a row it does not repoint may read `pending`.**

**A diff that changes what `models_provenance()` or `board_provenance()` (`profile_common.das`)
return - the body of either or of `provenance_walk`, or a row a walk emits added, removed or renamed - or
changes `fetch_models.das` beyond its comments, records in the PR description one unscoped
`fetch_models.das --` run ending `0 failed` in which every row or entry whose model file the box
holds reads `ok`.**

**A diff that adds or changes a `url` on a `model_specs.das` or `profile_common.das` row or on one
of its `companions` entries, or changes a constant such a `url` interpolates, records in the PR
description, for each url it changes, a fetch through that url into a scratch dir, or the size and
content sha the url's host reports for that file, pasted with the command that asked, matching
that row's or entry's `bytes` and `sha256`** - `fetch_models` checks a file already on disk by size
and hash, never through its url.

**A diff that changes a `model_specs.das` row's `parity` - gives a row one, or changes any field
of it, in place or through a shared `ids_*`/`ev_*` helper - records in the PR description, for
each row whose `parity` changed, the `simple_ids` output for that row's model file and
dasLLAMA's matched count over the `gen` length (`../harness/parity.sh` prints both).**
`simple_ids` is the reference-engine oracle `../harness/oracle/simple_ids.cpp` builds; the ids
claim two engines agree on that file, and the diff shows neither run.

**A diff that refreshes `last_known_good_sidecar.json` replaces it with one complete mint from
the box its provenance names, at the current `DASLLAMA_RELEASE` - never a hand-edited copy.**
