options gen2

module serving_knobs

//! The serving spellings dasllama-server and dasllama-cli both accept, and what each maps to:
//! the weight quant, the KV codec, the Metal mode, the TTS lane and file set, and the `--gpu`
//! backend pick with the Vulkan want it derives. One copy, so the two programs cannot read the
//! same flag differently on the same box.

require dasllama/dasllama       // QuantMode / KVDtype / MetalMode / GpuTierWant / the backend probes and setters
require model_catalog           // gpu_env_master_off — the env rail's GPU master switch
require daslib/fio
require strings
require daslib/strings_boost   // split: a spelling list's words
require math   // min: the K/V region clamp

//! The rope-scaling override both programs spell alike: an empty kind and zero numbers leave the env-seeded
//! override alone, else each set flag replaces its field (the betas stay the env's); the loader checks the kind
def apply_rope_scaling(kind : string; scale : float; orig_ctx : int64) {
    if (empty(kind) && scale <= 0.0 && orig_ctx <= 0l) {
        return
    }
    var o = rope_scaling_override()
    if (!empty(kind)) {
        o.kind = kind
    }
    if (scale > 0.0) {
        o.scale = scale
    }
    if (orig_ctx > 0l) {
        o.orig_ctx = orig_ctx
    }
    set_rope_scaling_override(o)
}

//! True when ``s`` is a quant spelling ``pick_quant`` maps deliberately (any case): the serving
//! modes fp32/f32 | q8, plus the gguf FILE formats that serve under the kq tier —
//! q8_0 / q4_0 / q4_k / q5_k / q6_k (_M/_S suffixes fine), mxfp4, f16 / bf16.
def quant_spelling_known(s : string) : bool {
    let l = to_lower(s)
    return (l == "fp32" || l == "f32" || l == "q8" || l == "q8_0" || l == "q4_0"
        || l == "mxfp4" || l == "f16" || l == "bf16"
        || starts_with(l, "q4_k") || starts_with(l, "q5_k") || starts_with(l, "q6_k"))
}

//! The known spellings of each serving flag, as a refusal names them.
let QUANT_SPELLINGS = "fp32 | q8 | q8_0 | q4_0 | q4_k | q5_k | q6_k | mxfp4 | f16 | bf16"
let KV_DTYPE_SPELLINGS = "auto | f32 | f16 | q8_0 | tq4 | nvfp4"
let METAL_SPELLINGS = "off | required"
let TTS_LANE_SPELLINGS = "default | q8 | f32"
let GPU_SPELLINGS = "auto | off | metal | metal-required | vulkan | cuda"
let RECURRENT_STATE_SPELLINGS = "auto | f32 | f16"
let QSA_INDEXER_SPELLINGS = "off | on"

def private spelling_refusal(flag, s, valid : string) : string => "unknown {flag} '{s}' (valid: {valid})"

//! "" when `s` is empty or one of the words `spellings` lists (any case), else the refusal naming the flag, the value and the spellings.
def private word_set_refusal(flag, s, spellings : string) : string {
    let l = to_lower(s)
    return "" if (empty(l))
    for (word in split(spellings, " | ")) {
        return "" if (l == word)
    }
    return spelling_refusal(flag, s, spellings)
}

//! "" when `s` is empty or a `--quant` spelling, else the refusal naming the flag, the value and the known spellings.
def quant_refusal(s : string) : string
    => empty(s) || quant_spelling_known(s) ? "" : spelling_refusal("--quant", s, QUANT_SPELLINGS)

//! "" when `s` is empty or a `--kv-dtype` spelling, else the refusal naming the flag, the value and the known spellings.
def kv_dtype_refusal(s : string) : string
    => empty(s) || kv_dtype_named(s).known ? "" : spelling_refusal("--kv-dtype", s, KV_DTYPE_SPELLINGS)

//! "" when `s` is empty, `auto`, `f32` or `f16` (any case), else the refusal naming the flag, the value and the known spellings.
//! Whether the home and the model serve an `f16` asked by name is the load's to answer: it fails by name where they do not.
def recurrent_state_refusal(s : string) : string => word_set_refusal("--recurrent-state", s, RECURRENT_STATE_SPELLINGS)

//! "" when `s` is empty, `off` or `on` (any case), else the refusal naming the flag, the value and the known spellings.
def qsa_indexer_refusal(s : string) : string => word_set_refusal("--qsa-indexer", s, QSA_INDEXER_SPELLINGS)

//! The serving modes are QuantMode fp32/q8, CLI spellings "fp32" | "q8" - fp32 is the exactness
//! instrument: the CPU home, weights widened to f32 at each load, no image. The FILE formats the gguf loader
//! reads are first-class spellings too — all of those serve under QuantMode.q8 (K-quant, mx4,
//! and Q4_0 planes run NATIVELY on the kq tier). An unknown spelling panics naming the spellings.
def pick_quant(s : string; tool : string = "dasllama-server") : QuantMode {
    let refusal = quant_refusal(s)
    if (!empty(refusal)) {
        panic("{tool}: {refusal}")
    }
    let l = to_lower(s)
    return QuantMode.fp32 if (l == "fp32" || l == "f32")
    return QuantMode.q8
}

//! The KV codec a `--kv-dtype` spelling names; empty and ``auto`` are `automatic`, which each model resolves, an unknown spelling panics.
def pick_kv_dtype(s : string; tool : string = "dasllama-server") : KVDtype {
    let refusal = kv_dtype_refusal(s)
    if (!empty(refusal)) {
        panic("{tool}: {refusal}")
    }
    let named = kv_dtype_named(s)
    return empty(s) ? KVDtype.automatic : named.dt
}

//! The Metal mode a `--metal` spelling names; `known` is false on a spelling that names none, and the mode is then off.
def metal_mode_of(s : string) : tuple<mode : MetalMode; known : bool> {
    let l = to_lower(s)
    return (mode = MetalMode.required, known = true) if (l == "required")
    return (mode = MetalMode.off, known = empty(l) || l == "off")
}

//! "" when `s` names a Metal mode (empty is off), else the refusal naming the flag, the value and the known spellings.
def metal_refusal(s : string) : string
    => metal_mode_of(s).known ? "" : spelling_refusal("--metal", s, METAL_SPELLINGS)

def pick_metal_mode(s : string; tool : string = "dasllama-server") : MetalMode {
    let refusal = metal_refusal(s)
    if (!empty(refusal)) {
        panic("{tool}: {refusal}")
    }
    return metal_mode_of(s).mode
}

//! The Metal mode a run serves under: a `--gpu` pick (`effective_gpu`'s answer) wins, and only an empty one leaves the legacy `--metal` mode standing.
def resolved_metal_mode(legacy : MetalMode; gpu : string) : MetalMode {
    return MetalMode.required if (gpu == "metal" || gpu == "metal-required")
    return empty(gpu) ? legacy : MetalMode.off
}

let TTS_LANE_DEFAULT = "default"

//! "" when `s` is empty or a TTS lane (any case), else the refusal naming the flag, the value and the known spellings.
def tts_lane_refusal(s : string) : string {
    let l = to_lower(s)
    return "" if (empty(l) || l == TTS_LANE_DEFAULT || l == "q8" || l == "f32")
    return spelling_refusal("--tts-lane", s, TTS_LANE_SPELLINGS)
}

//! The TTS weight lane a spelling selects: ``default`` (no pin - the model serves the formats its file stores, an f32
//! KittenTTS or Kokoro file as Q8_0; also the empty spelling) | ``q8`` | ``f32`` (pins); anything else panics.
def pick_tts_lane(s : string; tool : string = "dasllama-server") : string {
    let refusal = tts_lane_refusal(s)
    if (!empty(refusal)) {
        panic("{tool}: {refusal}")
    }
    return empty(s) ? TTS_LANE_DEFAULT : to_lower(s)
}

//! Pin the next TTS loads of this context to the lane `pick_tts_lane` answered: ``q8`` and ``f32`` pin, ``default`` drops
//! any pin so the file's own formats serve.
def pin_tts_lane(lane : string) {
    if (lane == TTS_LANE_DEFAULT) {
        reset_tts_q8()
    } else {
        set_tts_q8(lane == "q8")
    }
}

//! The first file of a TTS model's set that is absent — the GGUF at `path`, then each front-end pack
//! its voices' languages read beside it (``tts_pack_names``: ``tts_g2p.bin`` and ``tts_postag.bin`` for
//! English, ``tts_g2p_ru.bin`` for Russian; a Pocket TTS GGUF reads text and needs none). "" when the
//! set is complete, for an empty `path` (no TTS configured), and for a directory that holds a pack - a
//! front end with no voice, whose load reads the packs it finds; a directory with no pack names
//! ``tts_g2p_ru.bin`` in it. This is the file ``configure_tts``
//! drops the route over.
def tts_missing_file(path : string) : string {
    if (empty(path)) {
        return ""
    }
    if (!stat(path).is_valid) {
        return path
    }
    var inscope packs <- tts_pack_names(path)
    if (stat(path).is_dir) {   // a front end with no voice: complete with any pack, and with none the Russian pack is the one named
        return empty(packs) ? path_join(path, "tts_g2p_ru.bin") : ""
    }
    let dir = dir_name(path)
    for (pack in packs) {
        let pack_path = path_join(dir, pack)
        if (!stat(pack_path).is_valid) {
            return pack_path
        }
    }
    return ""
}

//! True when `path` names a TTS model with its front-end packs beside it — the outcome
//! ``configure_tts`` will reach, answerable BEFORE the call (an empty path reads false: nothing
//! to serve). A boot that decides setup mode ahead of ``configure_tts`` reads this.
def tts_files_present(path : string) : bool => !empty(path) && empty(tts_missing_file(path))

// ===== The --gpu backend pick =====

//! The backend knobs as one program read them off its flags and config: the `--gpu` spelling
//! (auto | off | metal | metal-required | vulkan; "" = unset), the legacy `--metal` spelling,
//! and the Vulkan detail knobs with whether each was set explicitly (an unset detail takes the
//! blessed serving shape under gpu = vulkan).
struct GpuKnobs {
    gpu : string
    metal : string
    stream : int
    stream_set : bool
    vram_mb : int
}

//! the two discrete homes' keys: the whole-model driver on the Vulkan or the CUDA home
def gpu_is_discrete(gpu : string) : bool => gpu == "vulkan" || gpu == "cuda"

//! the `auto` pick: Metal first; then the home the environment spells (`DASLLAMA_CUDA=1` = `env_home` "cuda") where its
//! witness answers; then Vulkan, the fully served home, wherever a Vulkan device answers; then the CUDA home; else off
[arch(at = "README.md#gpu-key")]
def gpu_auto_pick(metal_ok, vulkan_ok, cuda_ok : bool; env_home : string) : string {
    if (metal_ok) {
        return "metal"
    }
    if (env_home == "cuda" && cuda_ok) {
        return "cuda"
    }
    if (vulkan_ok) {
        return "vulkan"
    }
    return cuda_ok ? "cuda" : "off"
}

var private g_gpu_detected = ""   // cached auto-pick ("" = not probed yet; the probes cache too)

def detected_gpu() : string {
    if (empty(g_gpu_detected)) {
        // an explicit DASLLAMA_GPU=0 stays the opt-out: the env master only overrides the
        // auto_tier field of an explicit want, so arming the blessed shape would out-vote it
        if (gpu_env_master_off()) {
            g_gpu_detected = "off"
        } else {
            let metal_ok = metal_device_available()
            let vulkan_ok = !metal_ok && kernel_backend_available("vulkan")
            //! the CUDA witness brings the driver up: asked only where the pick can land on it
            let cuda_ok = !metal_ok && (gpu_home() == "cuda" || !vulkan_ok) && kernel_backend_available("cuda")
            g_gpu_detected = gpu_auto_pick(metal_ok, vulkan_ok, cuda_ok, gpu_home())
        }
    }
    return g_gpu_detected
}

//! the `--gpu` key's spellings; "" and "auto" fall to the detected backend
def private gpu_key_named(l : string) : bool => l == "off" || l == "metal" || l == "metal-required" || gpu_is_discrete(l)

// the ONE derivation of "does the pick fall to auto-detection" — effective_gpu and the boot
// announce both read it, so the log can never disagree with the pick
def gpu_pick_is_auto(k : GpuKnobs) : bool {
    let l = to_lower(k.gpu)
    if (gpu_key_named(l)) {
        return false
    }
    return l == "auto" || empty(k.metal)
}

//! "" when `s` is empty, ``auto`` or a `--gpu` key (any case), else the refusal naming the flag, the value and the known
//! spellings.
def gpu_refusal(s : string) : string {
    let l = to_lower(s)
    return "" if (empty(l) || l == "auto" || gpu_key_named(l))
    return spelling_refusal("--gpu", s, GPU_SPELLINGS)
}

//! The five serving spellings a boot is asked with, checked before any model opens: "" when each names its form, else
//! the first refusal.
def serving_spellings_refusal(quant, kv_dtype, metal, gpu, tts_lane : string) : string {
    for (refusal in [quant_refusal(quant), kv_dtype_refusal(kv_dtype), metal_refusal(metal), gpu_refusal(gpu),
                     tts_lane_refusal(tts_lane)]) {
        return refusal if (!empty(refusal))
    }
    return ""
}

//! Whether a GPU home serves: the pick `gpu` names a discrete home, or the Metal mode it resolved to is on (the chunk
//! defaults read it)
def gpu_home_picked(gpu : string; metal : MetalMode) : bool => gpu_is_discrete(gpu) || metal != MetalMode.off

//! Whether the program takes the CPU home for every model it opens (`with_cpu_home`): `gpu` - `effective_gpu`'s answer -
//! is `off`, named so or the automatic pick's on a box with no GPU. A named home is asked, and an empty answer (a legacy
//! `--metal` with no `--gpu`) leaves the environment to decide, as it always did.
def takes_cpu_home(gpu : string) : bool => gpu == "off"

//! a stream's context where a discrete home armed K/V regions: the region's rows when the model's own is longer, so a
//! request never runs past the rows the card holds for it; the model's own where no region is armed
def region_clamped_ctx(seq_len, regions, region_ctx : int64) : int64 => regions > 0l ? min(seq_len, region_ctx) : seq_len

//! Whether a command asking the exact f32 lane takes the CPU home: the lane is the CPU home's, and a GPU home the pick
//! chose for the user steps aside for it. A home the user named is asked, and refuses the lane by name.
def exact_takes_cpu_home(exact : bool; k : GpuKnobs) : bool => exact && gpu_pick_is_auto(k)

// --gpu selector: one knob over the metal mode and the discrete homes' tier. Defaults-first: unset
// (with no legacy --metal flag) and the explicit "auto" spelling both serve on the detected
// backend — `gpu = off` is the opt-out. A set --metal keeps the legacy env-driven path.
def effective_gpu(k : GpuKnobs; tool : string = "dasllama-server") : string {
    let refusal = gpu_refusal(k.gpu)
    if (!empty(refusal)) {
        panic("{tool}: {refusal}")
    }
    let l = to_lower(k.gpu)
    return l if (gpu_key_named(l))
    return gpu_pick_is_auto(k) ? detected_gpu() : ""
}

//! the discrete home's streamed prefill layers: an explicit config/CLI value pins it; 0 / unset = auto (-1)
def gpu_detail_stream(k : GpuKnobs) : int64
    => int64(k.stream_set && k.stream > 0 ? k.stream : -1)

//! an explicit context - the server's --ctx, a load body's ctx, the CLI's --ctx - is asked whole of the whole-model driver; none leaves the plan to shorten the model's own
[arch(at = "README.md#gpu-key")]
def gpu_ctx_asked_whole(ctx : int64) : bool => ctx > 0l

[arch(at = "README.md#gpu-key")]
def vulkan_serving_want(k : GpuKnobs) : GpuTierWant
    => GpuTierWant(auto_tier = true, moe_stream = gpu_detail_stream(k), vram_mb = int64(k.vram_mb))

//! Land the picked backend on the engine before any load: the Metal mode pins the row-major
//! backend the GPU kernels read, and a discrete home's tier want must be armed before the load walk
//! uploads stacks - the key names the home (`set_gpu_home`), then the want arms it. `gpu` is
//! ``effective_gpu``'s answer; true when the discrete tier armed (a discrete pick that cannot arm panics).
def apply_gpu_backend(k : GpuKnobs; gpu : string; tool : string = "dasllama-server") : bool {
    let metal_mode = resolved_metal_mode(pick_metal_mode(k.metal, tool), gpu)
    set_metal_mode(metal_mode)
    if (metal_mode == MetalMode.off) {
        // the Metal-build CPU-prefill guard is a profiling tripwire; its panic would drop every
        // live stream, and serving on the CPU arm is a legitimate configuration
        allow_cpu_prefill()
        if (!gpu_is_discrete(gpu)) {
            to_log(LOG_INFO, "{tool}: prefill runs on the CPU arm - pass --gpu metal for the Metal rails\n")
        }
    }
    to_log(LOG_INFO, "{tool}: metal mode {get_metal_mode()}\n")
    if (!gpu_is_discrete(gpu)) {
        return false
    }
    if (!set_gpu_home(gpu)) {
        panic("{tool}: gpu = {gpu} asked, but the engine kept the {gpu_home()} home (the line above says why) - a GPU ask never serves another home or the CPU")
    }
    set_gpu_tier_want(vulkan_serving_want(k))
    if (moe_gpu_tier_arm()) {
        let stag = gpu_detail_stream(k) < 0l ? "auto" : "{gpu_detail_stream(k)}"
        to_log(LOG_INFO, "{tool}: {gpu} GPU tier armed (S={stag})\n")
        return true
    }
    panic("{tool}: gpu = {gpu} asked, but the tier did not arm (no {gpu} device, or this build lacks its module) - a GPU ask never serves the CPU")
}
