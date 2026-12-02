options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_transformer   // the umbrella fires each arch [init] registration (qwen35) and the CUDA home's; no symbol of its own is read
require dasllama/dasllama_image   // image_lane_name, dlim_file_lane: the lane's names
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_env   // g_env_gpu.gpu_vram_mb: the environment's VRAM pin, which shadows the want
require ?cuda dasllama/dasllama_cuda_common   // cud_init, g_cud.cc: the card whose total memory the lane's identity reads
require daslib/fio   // base_name
require strings
require daslib/rtti   // this_context().last_exception: the refused load's text
require _resident_feed   // cuda_home_asked, with_gpu_kv_dtype
require _vulkan_lane   // the lane cells both homes run, the mint's frame
require _model_form
require dasllama/dasllama_core   // moe_gpu_drop_model: a load the refusal test did not refuse leaves no device state
require dasllama/dasllama_gpu_resident   // moe_gpu_resident_active: the lane's driver
require _model_tier   // hf_snapshot_dir: the MLX snapshot's directory in the Hugging Face cache

// The CUDA home's lane (`DASLLAMA_GPU=1 DASLLAMA_CUDA=1`), the Vulkan mint file's cells on this home: a cold load mints the `cuda`
// lane and no other - the walk the Vulkan home mints by, under this home's dry flag - the trimmed lane serves the same greedy
// tokens off the same device twin and the same CPU embed rows off the device-layout token table, and maps back warm to the same tokens;
// the K-quant twin's lane mints off its native planes; and a trimmed lane minted under one K/V mirror codec maps under the others
// and serves each codec's own tokens; every lane cell pins the f16 mirror for its loads (`with_gpu_kv_dtype`). The identity cell
// holds the lane's budget word to the card's total memory less the headroom, and to the pinned figure under a VRAM pin. Skips
// when interpreted, without DASLLAMA_CUDA=1, without the model, with the image rail off (DASLLAMA_IMAGE=0), without the armed
// home, when the whole-model driver declines the model on this box, and where DASLLAMA_VK_KV32=1 arms an f32 mirror over the
// f16 the lane cells ask; the identity cell skips without a CUDA device and where DASLLAMA_GPU_VRAM_MB in the environment
// shadows the pin it sets.

//! the lane the home mints is its own, by the engine's names: the tag's lane name and the file's lane segment both read the
//! armed backend's name (`moe_gpu_backend_name`, `cuda` under the CUDA ask)
def private cuda_lane_named(t : T?; img : string) {
    t |> equal(image_lane_name(moe_gpu_bake_tag()), moe_gpu_backend_name(), "the home's bake tag names the armed backend's lane ({moe_gpu_bake_tag()})")
    t |> equal(dlim_file_lane(img), moe_gpu_backend_name(), "the lane file is the armed backend's lane ({base_name(img)})")
}

[test(description = "A cold CUDA-armed load of Qwen3.5-0.8B-MTP mints the cuda lane alone, and the trimmed lane serves the device twin greedy tokens and CPU embed rows cold and maps back warm to the same tokens")]
def test_cuda_mint_lanes(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the cold mint, loaded back warm")
    tst |> run("Qwen3.5-0.8B-MTP: a cold CUDA-armed load mints the cuda lane alone; the trimmed lane serves the same tokens and embed rows, cold and warm") @(t : T?) {
        return if (!cuda_home_asked(t))
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            with_gpu_kv_dtype(t, KVDtype.f16) {
                lanes_cell(t, path) $(img) {
                    cuda_lane_named(t, img)
                }
            }
        }
    }
}

[test(description = "With no lane to write, a CUDA-armed load of Qwen3.5-0.8B-MTP streams the gguf onto the device and keeps no planar plane on the host; it serves the lane tokens, re-arms off the gguf, and refuses a CPU call by name")]
def test_cuda_live_load(tst : T?) {
    own_load("reloads the model: the gguf streamed onto the device, re-armed, loaded again")
    tst |> run("Qwen3.5-0.8B-MTP: the gguf streamed onto the CUDA home with no host planes serves the lane's tokens, re-arms, and refuses the CPU by name; the host-planes ask keeps the planes") @(t : T?) {
        return if (!cuda_home_asked(t))
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            with_gpu_kv_dtype(t, KVDtype.f16) {
                live_cell(t, path)
            }
        }
    }
}

[test(description = "With no lane to write, a CUDA-armed load of the routed Qwen1.5-MoE-A2.7B-4L streams the gguf onto the device and keeps no router row on the host; re-armed, it reads the router rows off the gguf again and serves the lane tokens")]
def test_cuda_live_load_moe(tst : T?) {
    own_load("reloads the model: the gguf streamed onto the device, re-armed, loaded again")
    tst |> run("Qwen1.5-MoE-A2.7B-4L Q4_K_M: the gguf streamed onto the CUDA home keeps no router row on the host, and its re-arm lends the router's halves off the gguf") @(t : T?) {
        return if (!cuda_home_asked(t))
        with_mint_file(t, "qwen2moe", "Qwen1.5-MoE-A2.7B-4L-Q4_K_M-local.gguf") $(path) {
            with_gpu_kv_dtype(t, KVDtype.f16) {
                live_cell(t, path)
            }
        }
    }
}

[test(description = "With the CPU lane of Qwen3.5-0.8B-MTP already on disk, a CUDA-armed load under the trim mints the trimmed cuda lane off the gguf and serves it with no planar family on the host, the CPU lane left as minted")]
def test_cuda_mint_beside_cpu_lane(tst : T?) {
    own_load("writes `.dlim` images beside the file: the CPU lane, then the trimmed lane")
    tst |> run("Qwen3.5-0.8B-MTP: with the CPU lane on disk the armed load mints the trimmed cuda lane off the gguf and serves it, the CPU lane left as minted") @(t : T?) {
        return if (!cuda_home_asked(t))
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            with_gpu_kv_dtype(t, KVDtype.f16) {
                beside_cpu_lane_cell(t, path)
            }
        }
    }
}

//! the families whose trimmed lane the whole-model driver serves beside the dense q8 one: biased routed experts over an untied
//! q8 token table, per-layer embeddings, the gemma-4 routed block with its dense shared expert, and K-quant routed stacks
//! under an untied K-quant token table - a test a family:
//! its trimmed cuda lane minted with no planar family on the host, then served cold, warm and re-armed
def private family_lane_test(tst : T?; family, file : string) {
    own_load("writes a `.dlim` image beside the file: the trimmed lane, cold, warm and re-armed")
    tst |> run("{file}: the trimmed cuda lane serves the live load's tokens cold, warm and re-armed, every load's token rows gathered on the device") @(t : T?) {
        return if (!cuda_home_asked(t))
        with_mint_file(t, family, file) $(path) {
            with_gpu_kv_dtype(t, KVDtype.f16) {
                family_lane_cell(t, path)
            }
        }
    }
}

[test(description = "gpt-oss-4L mints a trimmed cuda lane with no planar family on the host, and the lane - cold, warm and re-armed - serves the live load's greedy tokens exactly with the token rows gathered on the device wherever a load with its planes on the host gathers them")]
def test_cuda_mint_family_lane_gptoss(tst : T?) {
    family_lane_test(tst, "gptoss", "gpt-oss-4L-mxfp4-local.gguf")
}

let private MLX_SNAPSHOT = "mlx-community/Llama-3.2-1B-Instruct-8bit"

//! the text a CUDA-armed cached load of `snap` panics with, "" where it loaded; a model it loaded is dropped
def private load_refusal(snap : string) : string {
    var why = ""
    try {
        var m <- load_cached_q8(snap)
        delete m
        moe_gpu_drop_model()
    } recover {
        why = this_context().last_exception
    }
    return why
}

[test(description = "With the CUDA home asked, the Llama-3.2-1B MLX 8-bit snapshot - its planes mlx8, a format the home stamps no kernels for - fails the load naming the format, and no lane is left beside it")]
def test_cuda_mint_mlx_snapshot(tst : T?) {
    own_load("writes a `.dlim` image beside the snapshot directory: a lane the refused load must not leave")
    tst |> run("{MLX_SNAPSHOT}: the CUDA-armed load refuses the mlx8 planes by name") @(t : T?) {
        return if (!cuda_home_asked(t) || !family_on(t, "llama") || !jit_only(t))
        let snap = hf_snapshot_dir(MLX_SNAPSHOT)
        if (empty(snap)) {
            t |> skip("{MLX_SNAPSHOT}: the snapshot is not in the Hugging Face cache")
            return
        }
        return if (mint_skip(t, snap))
        let img = image_path_for(snap, moe_gpu_bake_tag())
        remove(img)
        let why = load_refusal(snap)
        t |> success(find(why, "mlx8") >= 0, "the CUDA-armed load fails naming the format it has no kernels for: '{why}'")
        t |> success(!moe_gpu_resident_active(), "no driver is left armed")
        t |> success(!stat(img).is_valid, "no cuda lane is left beside the snapshot")
        remove(img)
    }
}

[test(description = "TinyLlama-1.1B, a dense model over an untied q8 token table, mints a trimmed cuda lane with no planar family on the host, and the lane - cold, warm and re-armed - serves the live load's greedy tokens exactly, its CPU embed row off the lane's device-layout table the staged load's planar row bit for bit")]
def test_cuda_mint_family_lane_tinyllama(tst : T?) {
    family_lane_test(tst, "llama", "tinyllama-1.1b-chat-v1.0.Q8_0.gguf")
}

[test(description = "gemma-4-E2B, with its per-layer embeddings, mints a trimmed cuda lane with no planar family on the host, and the lane - cold, warm and re-armed - serves the live load's greedy tokens exactly")]
def test_cuda_mint_family_lane_gemma4e(tst : T?) {
    family_lane_test(tst, "gemma4e", "gemma-4-E2B-it-Q8_0.gguf")
}

[test(description = "gemma-4-26B-A4B-6L, with its routed block and dense shared expert, mints a trimmed cuda lane with no planar family on the host, and the lane - cold, warm and re-armed - serves the live load's greedy tokens exactly")]
def test_cuda_mint_family_lane_gemma4moe(tst : T?) {
    family_lane_test(tst, "gemma4moe", "gemma-4-26B-A4B-6L-Q4_K_M-local.gguf")
}

[test(description = "Qwen3-30B-A3B Q4_K_M, with its K-quant routed stacks under an untied K-quant token table, mints a trimmed cuda lane with no planar family on the host, and the lane - cold, warm and re-armed - serves the live load's greedy tokens exactly")]
def test_cuda_mint_family_lane_qwen3moe(tst : T?) {
    family_lane_test(tst, "qwen3moe", "Qwen3-30B-A3B-Instruct-2507-Q4_K_M.gguf")
}

[test(description = "The Qwen3.5-0.8B Q4_K_M twin mints its cuda lane off its native K-quant planes, named for the armed backend, and maps back warm to the same greedy tokens")]
def test_cuda_mint_kquant(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the K-quant lane, mapped back warm")
    tst |> run("Qwen3.5-0.8B-Q4_K_M: the K-quant twin's cuda lane mints off its native planes and maps back warm to the same tokens") @(t : T?) {
        return if (!cuda_home_asked(t))
        with_mint_file(t, "qwen35", KQ_FILE) $(path) {
            with_gpu_kv_dtype(t, KVDtype.f16) {
                kquant_cell(t, path) $(img) {
                    cuda_lane_named(t, img)
                }
            }
        }
    }
}

[test(description = "A trimmed cuda lane minted under a q8_0 K/V mirror maps under tq4 and f16 with no re-mint and serves at each codec the tokens the staged load serves there")]
def test_cuda_mint_kv_codecs(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the q8_0 mint, mapped under each codec")
    tst |> run("Qwen3.5-0.8B-MTP: the trimmed cuda lane minted under a q8_0 mirror maps under tq4 and f16 with no re-mint, and serves at each codec the tokens the staged load serves there") @(t : T?) {
        return if (!cuda_home_asked(t))
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            kv_codecs_cell(t, path) $(img) {
                cuda_lane_named(t, img)
            }
        }
    }
}

let private VRAM_PIN_MB = 4096l   //! the identity cell's VRAM pin: a figure no card's total less the headroom reads

//! the budget word of a bake tag (`dlim_vulkan_tag`'s ` b<mb>`), -1 where the tag has none
def private tag_budget_mb(tag : string) : int64 {
    let at = find(tag, " b")
    return -1l if (at < 0)
    let rest = slice(tag, at + 2, length(tag))
    let sp = find(rest, " ")
    return to_int64(sp < 0 ? rest : slice(rest, 0, sp), false)
}

//! the lane's identity carries the card's weight cap: unpinned, the total memory less the headroom (`cud_identity_cap`); under
//! a VRAM pin (`set_gpu_tier_want_`'s `vram_mb`), the pinned figure
[test(description = "The cuda bake tag budget word reads the card total memory less at most 1 GB of headroom unpinned, and exactly the pinned figure under a 4096 MB VRAM pin; the plan's weight budget reads the card's free memory unpinned and the pin less the streamed carve pinned")]
def test_cuda_mint_identity_cap(tst : T?) {
    tst |> run("the cuda bake tag's budget word reads the card's total memory less the headroom unpinned, and the pinned figure under a VRAM pin of {VRAM_PIN_MB} MB") @(t : T?) {
        return if (!cuda_home_asked(t))
        static_if (typeinfo builtin_module_exists(cuda)) {
            if (!cud_init()) {
                t |> skip("no CUDA device the home arms (the cuda tier's log names why)")
                return
            }
            let env_pin = g_env_gpu.gpu_vram_mb ?? 0l
            if (env_pin != 0l) {
                t |> skip("DASLLAMA_GPU_VRAM_MB={env_pin} in the environment shadows the pin the cell sets")
                return
            }
            let total_mb = int64(cuda_device_total_memory(g_cud.cc)) / 1_000_000l
            let want0 = g_gpu_want
            var want = want0
            want.vram_mb = 0l
            set_gpu_tier_want_(want)
            let unpinned = tag_budget_mb(moe_gpu_bake_tag())
            let budget_free = moe_gpu_weight_budget_()
            to_log(LOG_INFO, "cuda identity: the card's total {total_mb} MB, the unpinned tag {moe_gpu_bake_tag()}\n")
            t |> success(unpinned > 0l && unpinned < total_mb && unpinned >= total_mb - 1024l, "unpinned, the budget word reads the card's total memory ({total_mb} MB) less the headroom ({unpinned} MB)")
            want.vram_mb = VRAM_PIN_MB
            set_gpu_tier_want_(want)
            let pinned = tag_budget_mb(moe_gpu_bake_tag())
            let budget_pin = moe_gpu_weight_budget_()
            let carve = moe_gpu_weight_carve_()
            set_gpu_tier_want_(want0)
            t |> equal(budget_pin, VRAM_PIN_MB * 1_000_000l - carve, "under the VRAM pin the plan's weight budget is the pinned figure less the streamed slots' carve ({carve} bytes)")
            t |> success(budget_free > budget_pin, "control: unpinned the budget is the card's free memory ({budget_free >> 20l} MB), above the pin")
            t |> equal(pinned, VRAM_PIN_MB, "under the VRAM pin the budget word reads the pinned figure ({moe_gpu_bake_tag()})")
            t |> success(pinned != unpinned, "control: the pin moved the identity off the card's figure ({unpinned} MB)")
        } else {
            t |> skip("no dasCUDA module on this build")
        }
    }
}

//! the mint's span holds the home dry once: an arm inside the span (the walk re-arms the home) leaves the flag the span found,
//! which the span's end puts back
[test(description = "A CUDA mint's dry span walks the armed home dry, an arm inside the span keeps it dry, and the span's end gives the home back the dry flag the span found")]
def test_cuda_mint_dry_span(tst : T?) {
    tst |> run("the cuda home walks dry inside a mint's span, re-armed inside it, and is live again after it") @(t : T?) {
        return if (!cuda_home_asked(t))
        static_if (typeinfo builtin_module_exists(cuda)) {
            if (!moe_gpu_tier_arm_()) {
                t |> skip("no CUDA home armed (the cuda tier's log names why)")
                return
            }
            let found = g_cud.dry
            t |> success(!found, "control: the armed home walks live before the span")
            moe_gpu_mint_dry(true)
            t |> success(g_cud.dry, "inside the span the home walks dry")
            t |> success(moe_gpu_tier_arm_(), "the home re-arms inside the span")
            t |> success(g_cud.dry, "re-armed inside the span the home still walks dry")
            moe_gpu_mint_dry(false)
            t |> equal(g_cud.dry, found, "the span's end gives the home back the flag it found, not the dry one the re-arm saw")
        } else {
            t |> skip("no dasCUDA module on this build")
        }
    }
}

//! `m` dropped and re-armed as a slot switch does it: the re-arm's answer, or the text it panicked with
def private rearm_or_why(var m : Model) : string {
    var why = ""
    try {
        var slot = gpu_model_marks_init()
        gpu_slot_capture(slot)
        moe_gpu_drop_model()
        moe_gpu_model_marks_restore(slot)
        why = gpu_slot_rearm(g_gpu_want, m)
    } recover {
        why = clone_string(this_context().last_exception)
    }
    return why
}

[test(description = "On the CUDA home a gguf-streamed Qwen3.5-0.8B-MTP whose re-arm source is gone fails the re-arm naming the file, never answering cpu, where its own source re-arms it onto the driver; an fp32 load with the home asked fails naming the q8 rule")]
def test_cuda_live_rearm_fails_by_name(tst : T?) {
    own_load("reloads the model: the gguf streamed onto the device, re-armed off a missing source and off its own, then an fp32 load refused")
    tst |> run("Qwen3.5-0.8B-MTP: a re-arm off a missing gguf fails by name, its own gguf re-arms; an fp32 load on the CUDA home fails by name") @(t : T?) {
        return if (!cuda_home_asked(t))
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            with_gpu_kv_dtype(t, KVDtype.f16) {
                let save_pin = image_save_pin()
                set_image_save(false)
                var live <- load_cached_q8(path)
                t |> success(live.planes_trimmed && moe_gpu_resident_active(), "the gguf streamed onto the card")
                let key = model_planes_key(live)
                let src = rearm_source(key)
                rearm_source_set(key, "{path}.absent", 0l, 0l)
                let why = rearm_or_why(live)
                t |> success(find(why, "did not stream onto the cuda home again") >= 0 && find(why, ".absent") >= 0, "a re-arm off a missing gguf fails naming it: '{why}'")
                rearm_source_set(key, src.path, src.off, src.bytes)
                t |> equal(rearm_or_why(live), "gpu:resident", "control: its own gguf re-arms it")
                delete live
                moe_gpu_drop_model()
                restore_image_save(save_pin)
                var mode_why = ""
                try {
                    var m <- load_model_(path, QuantMode.fp32)
                    delete m
                    moe_gpu_drop_model()
                } recover {
                    mode_why = clone_string(this_context().last_exception)
                }
                t |> success(find(mode_why, "serves the q8 load alone") >= 0, "an fp32 load with the home asked fails naming the q8 rule: '{mode_why}'")
            }
        }
    }
}
