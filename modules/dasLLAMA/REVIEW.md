# dasLLAMA Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
docs: `ARCHITECTURE.md`, `ARCHITECTURE_ENGINE.md`, `ARCHITECTURE_ENGINE_SUPPORT.md`, `ARCHITECTURE_MEASUREMENT.md`.
Planned work: `followup_general.md`, `followup_vulkan.md`, `followup_metal.md`, `followup_cuda.md`. `tests/`, `benchmarks/`,
`performance/` and `harness/` carry their own `REVIEW.md`.

**A change to the tokenizer - `dasllama/dasllama_tokenizer.das`, `dasllama/dasllama_spm.das`,
`dasllama/dasllama_bpe.das` or `dasllama/dasllama_pretok.das` - or to a string any `special_id` overload
receives, wherever that string is written, applies `REVIEW_TOKENIZER.md` (beside this file) too.**

**A diff that touches a `followup_*.md`, an `ARCHITECTURE*.md` or a `HOW_TO_*.md` under this folder,
removes or rewrites the problem a `followup_*.md` row states, renames, moves or deletes an identifier
or a file a `followup_*.md` row names, adds a file under `dasllama/`, or adds a STYLE037/STYLE038
suppression anywhere under this folder applies `REVIEW_DOCS.md` (beside this file) too.**

**A diff that adds, changes or drops a check in a `REVIEW.das` under this folder or in a module one requires (`KERNEL_CENSUS.das`), adds or removes a
name in a check's licensed set - the names a check does not flag - or changes a literal a check
compares the tree against, applies `REVIEW_GATES.md` (beside this file) too.**

**A diff that cites a timing as the reason it picks one candidate over another, adds a race,
changes which candidates a race times, or picks a numeric threshold by a race applies
`REVIEW_RACE_PICKS.md` (beside this file) too.**

**Wherever it lives, each of these answers to this folder's `benchmarks/REVIEW.md` beside its own
folder's checklist: code whose result - a file printing it, or a function returning it to its caller -
is a wall or rate it timed on its own clock (not a spawned child's), not a time it reports beside the
work it does; a kernel race - a run timing two kernel variants (arms) against each other in one
process; a file `benchmarks/lcpp_bench.das` requires directly.**

**A diff that edits `PERF_LEDGER.md`, writes a measured number (not one file's size or hash) - into a
checked-in doc outside `site*/` (repo root), a code comment, checked-in data a run produced, a commit
message, or a PR body - or adds a serving path or moves an existing one onto other code, or changes what a
measured or served run with no flags and no environment variables set computes (a change only to when, or
in what order, it does the same work does not route), applies `REVIEW_MEASUREMENT.md`.** A serving path is
the end-to-end route a run takes from prompt to tokens; its compile tier (interpreted, JIT, AOT) and its
cross target (a build for another platform) are part of it.

**A diff that does any of these, wherever it puts it, applies `REVIEW_HOT_PATH.md` (beside this
file) together with this list: adds a kernel, loop or call path the runtime re-enters once per
generated token, prefill batch, image, video frame, audio chunk, or speech chunk or frame; adds,
moves, renames or removes a `[hot_path]`, `[cold_path]`, `[no_alloc]`, `[no_env]` or `[no_io]`
annotation; adds or changes a test, harness, benchmark or performance-rig function that reaches a
function carrying `[hot_path]`, `[no_alloc]`, `[no_env]` or `[no_io]`.**

**A diff that adds an allocation, changes an allocation's size formula, or adds, changes or drops
a `resize` or an `@exact_size` on a buffer, wherever it puts it, applies `REVIEW_MEMORY.md` too.**

**A diff that adds or changes a module global (not an `[EnvConfig]` field), a call to a
function-typed one, its `[init]`, code a forked-context job runs, or code a `team_parallel_*` or
`maybe_parallel_for*` body reaches, wherever it puts it, applies `REVIEW_MEMORY.md` too.**

**A diff that adds or changes a model family's arm of an engine load function, a file mapping, or
what a load or a session keeps on the host, or changes which load, mint or convert function a
`utils/dasllama-convert/` file calls, wherever it puts it, applies `REVIEW_MEMORY.md` too.**

**A change to what enters `performance/records/`, to a model file's provenance - its source url,
byte size, sha256 or conversion recipe, wherever it is declared - or to WHICH model file a recorded
row or a provenance declaration pins, answers to `performance/REVIEW.md`.** A model file here is a
`.gguf`, a `.dlim`, an mmproj (a multimodal projector weight file), or a picture or audio fixture
file. A test or tool merely opening by name a model file the catalog already stocks does not route.

**A change to the sidecar-exchange client (`dasllama/dasllama_exchange.das`, which downloads tune
winners to a box and submits that box's winners back), to a validator it calls (`validate_sidecar`,
`validate_sidecar_submission`, `validate_record_submission`), or to a tune-boot path (a startup path
that loads a tune sidecar) reaching it, applies `performance/REVIEW.md` and `REVIEW_EXCHANGE.md`.**

**A diff that adds a module under `dasllama/` whose code only some of `tests/run.das`'s areas run
gives it a `MODULE_AREAS` row naming those areas and, where those areas include `llm`, a
`MODULE_WITNESSES` row naming every `model-free` or `stocked` `llm` test file that runs its code,
in the same change.** A module with no row runs every standing area; one with `llm` and no witness
row runs every model-free `llm` file and the `LLM_CORE_WITNESSES` list: safe, and slower each PR.

**A diff after which a test file of a standing area (every `tests/run.das` area but `examples`) runs an
existing module's code, where the `--changed` plan for a change to that module does not hold the file,
adds the file's area to the module's `MODULE_AREAS` row, or, for an `llm` file where that row holds
`llm`, the file to its `MODULE_WITNESSES` row (adding the row where none exists), in the same
change.** Any change counts - code added to or moved into the module, or
an edit to the test file or a module it requires; `tests/run.das -- --changed` plans no unlisted file. A
test file that starts loading an LLM GGUF runs the `dasllama/dasllama_arch_*.das` file registering that
GGUF's `general.architecture`.

**A `[test]` file with a `require dasllama/...` line of its own, wherever the diff puts it, and
every `dasllama/` change answer to this folder's `tests/REVIEW.md`; every PR touching this module
applies `tests/REVIEW_RUNS.md` too.**

**A diff that adds a CPU kernel, or changes the body, parameters or return type of one or the code
`dasllama/dasllama_gemm_gen*.das` emits for one - a function in `dasllama/dasllama_math*.das` that runs
on the CPU and writes an output buffer from operand buffers - applies `tests/REVIEW_KERNEL_CELLS.md`.**

**A diff that adds, moves or removes a `[test]` file outside this folder's `tests/` with a
`require dasllama/...` line of its own adds, corrects or drops its row, with the reason it lives
there, in `tests/CLAUDE.md`'s "Out-of-folder test files" ledger in the same change.** A file
reaching an engine module through another module's public require owes no row.

**A new pre-tokenizer family, or a new tokenizer backend, behind the LLM `Tokenizer` facade ships a
`corpus_case(...)` call for it in `tests/test_tokenizer.das`, naming its `ggml-vocab-*.gguf` fixture.**

**A diff that adds an ASR family ships a test comparing its transcript token for token against a
reference - another backend's run, an external dump, or the CPU path.**

**A family that gains a thinking or tool-call format the server parses ships, in the same change,
tests asserting the format's exact wire text, its rendered template output, and a server case gated
on the family's smallest GGUF at or under `MODEL_TIER_CEILING_BYTES` (`dasllama/dasllama_gguf.das`).**

**A change to a GPU kernel, a dispatch class (a class any `[*_dispatch]` annotation declares), a K/V
mirror (the device copy of the K/V cache a GPU decode reads and writes), a GPU driver file - a
`dasllama/dasllama_{gpu,metal}*.das` or `dasllama/dasllama_*{vulkan,cuda}*.das` file, or any other
`dasllama/` file whose code serves only GPU backends, one or several: kernel bodies, code that records,
launches or dispatches their work, its shape and size math - or a `kv_*` function such a file calls,
wherever the diff puts it, applies `REVIEW_GPU.md`.**

**A call that creates, enables or tears down device-home serving (`create_device_session`,
`set_device_kv`, `moe_gpu_drop_model`), or a call or definition of a `set_*` / `reset_*` function
or an `install_moe_gpu_resident_*` declaration in `dasllama/dasllama_core.das` or
`dasllama/dasllama_env.das`, wherever the diff puts it, applies `REVIEW_GPU.md`.**

**A GPU kernel timing race (two kernels timed against each other to pick one - not a data race), a
knockout (an arm that skips a stage to measure that stage's cost) or a hand-binding arm (one that
writes buffer or kernel-argument (kargs) binding numbers as literals), wherever the diff puts it,
applies `REVIEW_GPU.md`.**

**A cell or probe that fills or binds a `TokMeta` block, a read of `g_env_gpu.cuda` (`DASLLAMA_CUDA`)
or `g_env_vulkan.cuda_mmq` (`DASLLAMA_CUDA_MMQ`), or a call of `gpu_want_cuda` or `vk_moe_init`,
wherever the diff puts it, applies `REVIEW_GPU.md`.**

**A branch whose true arm directly calls a `moe_gpu_*`, `vk_*`, `cud_*` or `rdec_*` function that
records, submits or waits on GPU work, or allocates, uploads to or frees device memory, wherever the
diff puts it, applies `REVIEW_GPU.md`.**

**A change to `dasllama/dasllama_image.das`, or, wherever the diff puts it, to a `.dlim` mint
(building a `.dlim` from a gguf), a `.dlim` load, an image identity, a flavor (the
backend-and-layout variant an image is baked for, one part of its identity), or which prepared
image (its tag, lane or flavor) a load requests or mints, applies `REVIEW_IMAGE.md`.**

**A change to what `resident_would_serve` answers, or to an environment variable or setter it or
any function it calls reads, applies `REVIEW_IMAGE.md`.** A trimmed image's mint - one written
without the weight planes the GPU driver holds - reads that answer.

**A change to `dasllama/dasllama_audio.das`, `dasllama_audio_io.das`,
`dasllama_audio_embedder.das`, `dasllama_asr.das`, `dasllama_asr_types.das`, `dasllama_vad.das`
or `dasllama_rnnt.das` (all under `dasllama/`), or to an ASR family file - a `dasllama/` file
holding one speech-recognition family's CPU model - applies `REVIEW_AUDIO.md`.**

**A change to `dasllama/dasllama_vision.das`, `dasllama/dasllama_vision_io.das`,
`dasllama/dasllama_vision_embedder.das`, or a vision family file - one `dasllama/dasllama_<family>.das`
holding a single vision projector family - applies `REVIEW_VISION.md`.**

**A change to an in-process path (one that runs inside the program under review, not a spawned
child process) that splices a stream carrying decoded media - pixels or audio samples - into a
prompt or schedules such a stream applies `REVIEW_VISION.md`.**

**A change to how a prefill driver serves, declines, or passes to the CPU a media span - the rows
of one image or audio turn inside a single model call - applies `REVIEW_VISION.md`.**

**A change to a file `dasllama/dasllama_tower*.das` matches whose code serves an audio or vision
encoder applies `REVIEW_AUDIO.md` and `REVIEW_VISION.md`.**

**A change to a `dasllama/` file that `dasllama/dasllama_*tts*.das` matches, to
`dasllama/dasllama_styletts2.das`, to a TTS family file (a `dasllama/dasllama_<family>.das` holding
one voice model's code) or to a text front-end file - one `dasllama/dasllama_{textnorm,postag,g2p,textscan}*.das`
matches, or any other `dasllama/` file holding one stage, in any language, of the pass that turns
text into phonemes, or the codepoint scanning or pack file layout those stages share - applies
`REVIEW_TTS.md`; so does a change to a script that writes a front-end pack (the data file a stage
loads), a TTS fixture or a TTS GGUF, or to a call that pins a TTS weight lane (`set_tts_q8` /
`set_styletts2_q8` / `set_pocket_q8` / `set_styletts2_recipe`), wherever the diff puts it.**

**A diff that adds a file under `dasllama/`, or adds or moves a top-level declaration (a `require`
among them) in a file under `dasllama/`, applies `REVIEW_PLACEMENT.md`.**

**A diff that adds or changes a def in a file `REVIEW.das`'s `FACADE_FILES` lists, or adds `public`
to a require, new or existing, in `dasllama/dasllama.das` or in a file it reaches through `public`
requires alone, or adds an `[EnvConfig]` area struct, applies `REVIEW_FACADE.md` too.**

**A diff that does any of these, wherever it sits, applies `REVIEW_KQ_FORMATS.md`: adds a weight
plane a backend's serving call reads, or changes which `KqFmt` members such a plane is served in,
or makes the load accept a `.scale` tensor beside such a plane; makes a backend's serving call read
a weight format in a form other than its disk bytes; or states, in checked-in text, a commit
message or the PR body, that a backend serves a weight format.**

**A diff that does any of these, wherever it sits, applies `REVIEW_KQ_FORMATS.md` too: turns a
weight-format id (a `KqFmt` member, a GGUF type number, or the int a generated kernel takes as its
format parameter) into plane strides; reads a per-block or per-element byte count of one weight
format; writes as a literal a number fixed by one weight format (its kernel format id, its element
or word count per block, a plane stride); or adds or changes a `stamp = "<family>:<fmt>:<form>"`
kernel class, a `kq_mulmm_<fmt>` or `moe_mulmm_<fmt>` race, a dev-W dequant pass (the pass that
dequantizes weights into an f16 panel on the device) or a format's twin pick.**

**A diff that bumps `DASLLAMA_RELEASE` (`dasllama/dasllama_version.das`) cites in the PR body the
maintainer's ruling that rows measured before it can no longer be compared with rows after it.**
Every recorded row, tune sidecar and exchange entry carries the release, so a bump voids them all.

**A change that invalidates only images never bumps `DASLLAMA_RELEASE` - it applies `REVIEW_IMAGE.md`.**

**A diff that does any of these applies `REVIEW_OVERRIDES.md` (beside this file) too: adds or
changes a `dasllama/` function that reaches, or reports on, another module's hook (a function-typed
global another module's `[init]` sets); moves a `dasllama/` stage's work onto a GPU hook (a hook a
GPU driver file's `[init]` sets), or registers a GPU backend's version of an existing hook; calls a
`set_*_q8` lane setter under `dasllama/` or `harness/`.**

**A diff that adds or changes an environment knob or code reading one, or an override - a non-private
`dasllama/` setter a file outside `tests/` calls, or an on-disk state file (one whose only job is to
persist a setting; model data is not one) a run writes or a user places, either moving a gate, policy or
threshold off its default - or an override's announce, an environment knob's included (the line a run
prints where it changes the outcome) applies `REVIEW_OVERRIDES.md` too.**

**A call site a diff adds - not a call it moved from another site - of a CPU or GPU matrix
multiply whose weight operand is an f32 plane, outside a correctness-comparison path (one only
producing a reference result) or a timing race's reference arm, where the same backend already
serves the same weights and shape on the run's weight lane (the precision a `set_*_q8` setter or
its knob picks) through a kernel on a non-f32 form, is a defect - call that kernel instead.** A
site that must stay f32 for another reason is ledgered on its file's charter line (the line, in
the companion `ARCHITECTURE.md#file-charters` routes to, saying what the file holds); a call-site
comment does not discharge this.

**One decision - the result of a predicate, a lookup or a parse - computed twice anywhere along a call
chain under this folder, in a caller, a helper it calls or a callee, is a defect: compute it once and
pass it; a guard that a `[cold_path]` callee repeats from every one of its callers stays in the callers
and leaves the callee.** An edit to one copy leaves the other answering by the rule the edit replaced.

**Logic or a named constant that two definitions in one folder, in one file or two, both use and that
neither the language nor the test contract forces them to restate (a test's CPU reference copy of the
arithmetic it checks is forced; one predicate written over an enum and again over its int value is not),
lands once - in the file they share, a file both already require, or a new file both require when they
require no common file - never as a second copy.** Two spellings drift apart on the first edit to one.

**A piece that two folders both need, neither containing the other, lands in the folder that owns
the concern, and the other folder requires it - never a copy in each.**

**A boot-path prompt (code that runs at startup, before the first request) that reads stdin
without first proving both stdin and stdout are terminals is a defect - emit the question as
a `@sidecar` event instead.** A supervised or piped boot must never block on input.

**A print or log of an elapsed interval in an engine file (`dasllama/`) outside the profiling rails
(`profile_tag` / `profile_marker`, `prof_add`, `asr_prof_add`, or a log `DASLLAMA_GPU_PROF` gates;
`ARCHITECTURE_MEASUREMENT.md#sanctioned-instrumentation-rails`) that can fire more than once per
model load, or more than once per daslang `Context` (one script execution context) where it runs
outside any load, is a defect - route it through a rail.**

**In an engine file (`dasllama/`), a clock value that changes what the program DOES - control
flow, eviction, a generated name; not a reported wall-clock time or a best-of reduction over
reported wall-clock times - is marked `// clock: control`** - unmarked, it cannot be told
apart from the ad-hoc profiling an engine file may not carry.

**A tutorial source, `.rst` page, docstring, help string, `README.md`, recorded server response
fixture (`utils/dasllama-server/tests/fixtures/`), or any other checked-in document, all outside
this folder, left showing the old call, flag, default, response or stated behaviour after a change
to user-facing API is the change's defect.** User-facing is anything a consumer outside this repo
can depend on - what it calls, types, requires or parses (facade functions, CLI flags, environment
knobs, file formats, defaults, what the installed SDK lets a program `require`) - plus the in-repo
rig and tool surface: any output another tool parses. A console-only diagnostic is not user-facing.

**A diff that falsifies a statement of what the tree holds or does now in checked-in text under this
folder - docs, `//!` docstrings, `//` comments, or string data, any language - or in a document
outside this folder whose own checklist routed this diff here, updates that text in the same change**;
no lint reads text no `[arch]` cites. A record naming its run by a date or a commit is no such statement.

**Weakening `dasllama_lint` (`dasllama/dasllama_lint.das`) - the compile-time check that a
consumer requires only this module's public entry modules, matched by the resolved file's
path under `modules/dasLLAMA/` - is a defect:** the path match dropped or narrowed, an error
text that no longer names the facade to require instead, or a module added to its allowed set
without both halves of the pair that makes it an entry module - the `ARCHITECTURE_ENGINE_SUPPORT.md`
charter line naming it a sanctioned public entry point, and the DASLLAMA001 error text
naming it beside the facade. The allowed set is the table in the lint.

**`options _dasllama_internal` belongs only in a file whose job is to reach engine internals: an
engine file under `dasllama/`, a test, harness, benchmark, or rig this module owns, or a consumer
`ARCHITECTURE_ENGINE_SUPPORT.md#instrumentation-and-support` names as ruled** - a symbol the facade lacks is
added to `dasllama/dasllama.das`, not obtained by adding this option to the consumer.

**A file whose entry under `ARCHITECTURE_ENGINE_SUPPORT.md#instrumentation-and-support` rules its
`options _dasllama_internal` re-exports an engine module with `require ... public` only where
that entry names the re-export; any other re-export is a defect - the file's own requirers reach
the symbol through `dasllama/dasllama.das` instead.**

**Checked-in text - docs, comments, or string data, any language - that describes a mechanism of
the reference build (any third-party engine, library or runtime whose measured numbers any
checked-in text of this module compares with this module's own; an output-parity fixture alone
does not make it one), or names that build, its binaries or symbols, wherever the diff puts it -
and the commit message or PR body of such a diff - applies `REVIEW_UPSTREAM.md`.**

**A diff that adds a step, a file to touch, a table, fixture or probe entry, or a gate to the work a
`HOW_TO_*.md` covers, where that HOW_TO does not name it, names it there in the same change.** A how-to
is the next author's whole brief: a step missing there is a step the next author skips without knowing.

**Legal attribution - a third party's copyright line, licence name, or licence text - lives in
a model card (the provenance-and-licence page or `.LICENSE` file beside a released model or pack)
or the string a script writes into one, this folder's `THIRD_PARTY_NOTICES.md`, the `LICENSE.*`
files, or a ledger row naming a licence as a reason to adopt or reject a model, a dataset, or a
dependency; anywhere else in checked-in text - docs, comments, or string data - it is a defect.**

**A diff that writes a CPU feature name in a `[tune_perm]` `requires=` argument that
the `CpuFeatures` bitfield (`modules/dasLLVM/daslib/llvm_cpu_class.das`, repo root) does not
carry adds its bit there in the same change.** A sidecar's `features` fingerprint records the box's
pass/fail over that bitfield alone, so a box adopting a shipped profile re-runs the tuning the profile carries.

**A diff that names a `[tune]` family's generated `<fn>_variants()` registry in a file under `dasllama/`
puts that reference inside a `static_if (typeinfo module_exists(llvm_tune))` branch whose other branch
compiles without it.** The tune framework generates those registries only when dasLLVM is built, so a
build without it - the doc lane - fails to compile the engine module.
