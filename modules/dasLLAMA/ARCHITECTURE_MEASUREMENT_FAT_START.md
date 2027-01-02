# dasLLAMA Architecture - a fat exe's first start

Companion to `ARCHITECTURE_MEASUREMENT.md`; a section is cited by its anchor. This document
carries three sections: `ARCHITECTURE_MEASUREMENT_FAT_START.md#fat-first-start`, how a fat exe,
which ships no tuner, mints its sidecar's runtime section on its first start, and where that
sidecar lives; `ARCHITECTURE_MEASUREMENT_FAT_START.md#box-runtime-file`, the per-box file a
run with no sidecar of its own races the same section into; and
`ARCHITECTURE_MEASUREMENT_FAT_START.md#gpu-knees-mint`, the mint of the GPU knees alone. The benchmark rig, the tune gate and
the instrumentation rails stay in `ARCHITECTURE_MEASUREMENT.md`.

### A fat exe races its runtime section at first start {#fat-first-start}

A fat exe (`DAS_TUNE_MODE=fat`, the fat mode of `daslib/ARCHITECTURE_CPU_CLASSES.md`, repo root) ships
its kernels baked per CPU class and carries no tuner and no policy rail, so nothing would ever
mint the sidecar's `"runtime"` section - the Metal twin crowns among its knobs, a 2-4x
kernel-form gain of a tensor twin over its simdgroup kernel per twin-race row on the M5 Max
(`harness/tune_kernels.das`, the metal_crowns family) - and a shipped Mac exe would run
uncrowned forever. The section needs no rebuild, so the exe mints it itself:
`dasllama_fat_start` registers `dasllama_fat_first_start` with the box-profile apply
(`set_runtime_race_hook`) from its `[init]`, and the engine umbrella (`dasllama_transformer`)
requires the module so every engine program carries the registration - the shipped bench
requires the umbrella, never the facade; `apply_box_profile_runtime_checked` fires the hook when
the sidecar is absent, another box's, or carries no runtime section, then reads the file the
hook wrote. The hook answers false outside a fat exe (`tune_fat_built()`) and inside a library
(`tune_library_built()`): a library's host owns the process and its files, and a CPU-only library
has nothing to race, so it runs the default knobs and writes nothing; the default apply answers
`library` there before it looks for any file (`box_profile_in_library`). Inside a fat exe it runs
`dasllama_race_runtime_section`: the Metal twin races (`dasllama_metal_crown_race` - both halves,
synthetic, no model) under the tune progress display, then `dasllama_write_runtime_section` - the
snapshot (`dasllama_runtime_snapshot`, the same writer the mint's kernel half ends with) merged
into the app sidecar with the kernels section untouched. The race and the write are two functions:
the write takes the crown list, so it runs without a race. The next start reads it and races
nothing but what a load finds missing (`#box-runtime-file`). A box without a Metal device records the knob defaults, so the file still documents the
box. An unwritable location keeps the crowns for the process and says so.

The sidecar of a fat exe lives per user, `~/.dasllama/tune/<exe>.tune.json` (`USERPROFILE` on
Windows), never beside the exe: a packaged exe sits in a directory its user cannot write or an
upgrade replaces whole (`/opt`, a Homebrew keg, a scoop version directory, site-packages, a
`.app` in `/Applications`). The same `[init]` registers a second hook
(`set_sidecar_place_hook`), which the default apply runs before it reads the path: it points the
tune framework there (`set_tune_manifest_runtime_path`), so the exchange files beside the sidecar
follow it, unless the location was chosen already - `DAS_TUNE_MANIFEST` still moves the file. It
runs at the apply rather than in the `[init]` because the exe's own `[init]` is what makes
`tune_fat_built()` true, and two `[init]`s run in no fixed order. A sidecar an
earlier version wrote beside the exe is copied over once, so an upgrade does not race again.

What a first start never does: load a model, spawn a child, or race a kernel. The tuner's
confirms - the generator half's end-to-end prefill A/B, the kernel half's serving and MTP depth
confirms - each spawn a daslang child on a harness script and a vehicle model, and they are the
harness's alone; under `harness/dasllama_tuner.das` on the M5 Max the confirms take 147 s of the
metal_crowns family's 161 s, the twin race itself 14 s.

### A run with no sidecar of its own races into the box's file {#box-runtime-file}

A `-jit` script, the server run from the tree, a probe, a test child: each keeps its sidecar
beside its own root script (`<script>.tune.json`), so a program that was never minted has no
runtime section and, before this file existed, served Metal uncrowned with a warning nobody read.
Such a run now reads the box's file instead: `~/.dasllama/tune/box-<key>.tune.json`
(`dasllama_box_runtime_path`), the key this box's identity folded as the sidecar staleness rule
folds it (`box_match_key`), one file for every program on the box. The default apply
(`apply_box_profile_runtime_checked` with `box_fallback` on, the form `apply_box_profile_runtime`
runs for the program's own manifest) asks for it through the box-runtime hook
(`set_box_runtime_hook`, registered by the `[init]` of `dasllama_box_runtime`: the engine requires
that module, and so does each GPU driver of `modules/dasLLAMA_LLM`, which so needs no engine
for its races) wherever that manifest holds no section of this box's own - absent, another box's, unreadable, or a kernels-only mint;
an apply a caller points at a path of its own never falls back, since the path is the caller's
choice. The hook (`dasllama_box_runtime_file`) answers "" for a process that keeps its manifest - a
fat exe (its per-user sidecar above), an explicit `DAS_TUNE_MANIFEST`, a standalone exe with its
sidecar beside it - and for a run on the `reference` or `fallback` kernel policy
(`tune_policy_env`), the portable tier's arm, which runs crownless by its own contract
(`tune_policy_keeps_crowns`, `dasllama_env.das`, which the suite runner's BOXRACE gate reads too). The rig and
the records cells set the manifest, and the suite runner sets it on a box whose
`performance/<box>.tune.json` is committed; a runner on a box with no committed manifest reaches
the file like any other script.

The file holds the runtime section alone - the Metal twin races, won and lost, and the Metal knees the races
picked (`metal_knee_rows`), no knob that was not raced - beside the box identity and `kernel_library`, the digest of the
Metal driver sources this process compiles its kernels from (`dasllama_kernel_sources_digest`: the
name and content hash of every `dasllama_metal*.das`, `dasllama_gpu_kernels_common.das` and
`dasllama_gpu_math.das` beside the engine's own source, located through `get_this_module_dir`,
and of the MSL emitter under `modules/dasMetal/metal/`, whose edits move every kernel's text). The
content hash is FNV-1a, which costs 3.6-4.0 ms a process on an M5 Max where SHA-256 costs
9.3-13.5 ms, against a 10 ms budget. A file whose identity or digest
differs is not valid for this run (`dasllama_box_runtime_valid`), and the hook races again
(`dasllama_box_runtime_race`: the synthetic twin and knee races the fat exe runs, no model, no child)
and writes it anew through `dasllama_box_runtime_write` - the identity, the
digest and the section in one rename; a shared binary's mtime is no key here, since every script
on a box shares one binary and a kernel edit moves the verdict without rebuilding it. These races run
at most once per process, so an unwritable home keeps the crowns for the process and says so. No
kernels section is ever written to this file, so the tune framework's stale-sidecar merge cannot
drop one from it.

**A discrete card's races run at a load too, and the same file keeps them.** A `modules/dasLLAMA_LLM` load on CUDA or
Vulkan races the card's shared picks where none on record hold for it, and the short window's knee of each format it
multiplies a prompt's window by. It puts them beside the file's other rows (`keep_cuda_races`, `keep_vulkan_races`),
so the next process on the card races nothing. Each home's rows name what they were raced on (`cud_raced_on` and
`cud_split_on`, `vk_raced_on` and `vk_split_on`): the card, its driver, CUDA's compiler
and the digest of the sources that home compiles its kernels from (`cud_card`, `vk_card`), or the program's own
file where its kernels are inside it. With any of those another, they read as unraced: the defaults serve until the
card's own races have run. The file's own `kernel_library` covers the Metal sources alone, and an edit of those drops the discrete homes' rows with
the file. Under `DASLLAMA_VK_ALT_STAMPS` the alternates are the user's and no race's: a load keeps the formats' knees
and no pick, and says so. A setting that swaps the kernels a race times, as `DASLLAMA_COOPMAT` does (`vk_kernel_settings`),
has every load run the races it needs, and the file keeps none of their results.

**A model's own race stands beside them.** Up to how many rows of a window go through the weights as a decode step's do
(`vk_few_rows`) turns on the model's shape and formats, so its driver races it on the loaded model and files it under a
name of its own making. It holds for the card `vk_split_on` names. The model's name holds its cache's format, how its windows are cut and its
driver's sources too, so a format's knee raced since, or an edit of the driver, has the number raced again. Under a setting that names the multiply's kernels
(`vul_multiply_settings`), or in a context of under thirty-two tokens, every load races it and the file does not keep it.

**The races of a step's rows run at a load, for the loaded model's formats alone** (`settle_step_tiles`): on
an M5 Max the races of one format take one to eight seconds and those of all formats 82-87, about what the
other races of a first start take together. They are kept in the tune file the process read its runtime
section from, the box's or a program's own sidecar (`keep_held_races`), whose own results and date stand,
since the date tells the age of its kernel winners: the first load of a format on a box races, and later ones
read. A mint runs them for every format (`with_step_races`). They hold for the process alone where that file
was chosen (`DAS_TUNE_MANIFEST`, `DAS_TUNE_FORCE`), has another build's `kernel_library` by then or cannot be
written; under pinned crowns; and under `DASLLAMA_METAL_TENSOR=0`, where the same names stand for races of the
plain tiles. A file that another process changes meanwhile is left as it is, and the next load runs the races
again.

**A Qwen3.5 model on Metal also races its own step there**, of one row and of each further count the fused kernels take
(`settle_fused`): once by them, once by separate ones. What fusing saves is the fences between a layer's parts, so the race
sends the driver's own passes on the loaded model. The race's name holds the model's formats, width and layers and the settings that
change either side, and its result is kept as a format's is. A race whose step fails has no result: the load serves the
side that ran, and the next one races again.

Routed experts' tiles whose race the file does not name run at a load too (`settle_expert_races`).

### A mint of the GPU knees alone {#gpu-knees-mint}

The runtime section's raced GPU knobs - every home's knees: the Metal split-K, dev-W and attention threadgroup counts and the rows that share one reading of the keys,
the Vulkan short window's knee and alternate stamps, the CUDA knee, attention waves, masked tile form and MMQ split - race on synthetic planes in a minute or two, where
a full mint races every CPU kernel family for twenty. So the knees are a `--tune-only` family of their own, `gpu_knees`
(`DAS_TUNE_ONLY=gpu_knees` on `dasllama_tuner`; `GPU_KNEES_FAMILY` in `harness/tune_kernels.das`): the kernel half runs
`dasllama_knee_races` - the four races, and the runtime keys of the ones that ran - and merges those keys into the
sidecar's runtime section. Every other runtime knob, the Metal twin crowns and every kernel winner stay as the
sidecar holds them, since a filtered mint writes no snapshot; the generator half matches no family and writes
nothing. The races of a step's rows timed the cuts the old knees chose, so they leave the crown list
(`crowns_without_step_races`) and the next load of a format runs them again. A change to a knee's race or to
its pick re-mints this way.
