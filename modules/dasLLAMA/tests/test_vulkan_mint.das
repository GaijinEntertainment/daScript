options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_transformer   // umbrella fires each arch [init] registration (qwen35)
require dasllama/dasllama
require dasllama/dasllama_common
require dasllama/dasllama_image
require dasllama/dasllama_math
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_gpu_resident
require dasllama/dasllama_blocks
require daslib/jobque_boost
require daslib/fio
require daslib/rtti   // this_context().last_exception: the refused load's text
require strings   // find: the refusal names the lane and the decline
require _model_tier
require _compares
require _resident_feed
require _moe_resident   // MOE_LOGIT_BAR_REL: the routed block's bar the MoE lanes' rows hold
require _vulkan_lane
require _model_form

// The vulkan lane's streaming mint on a LIVE tier (the dry twin is test_model_image_vulkan.das): a cold vulkan-armed
// load of the 0.8B-MTP mints the vulkan lane and no other, the trimmed lane under the lever serves the same greedy
// tokens off the same device twin and the same CPU embed rows off the device-layout token table, and the trimmed lane maps
// back warm to the same tokens; the K-quant twin's lane mints off its native planes and maps back to the same tokens;
// and a trimmed lane minted under one K/V mirror codec maps under the others and serves each codec's own tokens; the trim
// admits what the whole-model driver serves: under a foreign prefill override both decline with one text, and a trimmed
// lane on disk maps under it as a lane minted again with its planar families.
// Skips when interpreted, without the model, with the image rail off (DASLLAMA_IMAGE=0), without a live armed tier,
// and when the whole-model driver declines the model on this box; the K/V codecs cell also skips where DASLLAMA_VK_KV32=1
// arms an f32 mirror over the codec it asks.

let private MOE_FILE = "Qwen1.5-MoE-A2.7B-4L-Q4_K_M-local.gguf"   //! the Q4_K_M mint's four-block cut

//! the forced-feed form a routed carrier's lanes are held to: the prompt's row and `MINT_STEPS` fed steps' rows on a session
//! of `tr`, the same tokens fed on every lane, so two lanes compare row by row at the routed block's bar with the row one
//! step off the control, where a greedy token can flip on a near-tie expert
def private feed_rows(tr : Model) : array<array<float>> {
    var out : array<array<float>>
    with_dasllama_jobque_() {
        var s <- create_session(tr, KVDtype.f16)
        var prompt <- [for (i in range64(int64(MINT_PROMPT))); 1000l + i * 7l]
        var toks <- [for (i in range64(int64(MINT_STEPS))); 2000l + i * 11l]
        out <- feed_logits(tr, s, prompt, toks) // nolint:PERF030 - fresh; queue runs once
        delete s
        delete prompt
        delete toks
    }
    return <- out
}

def private hold_feed_rows(t : T?; what : string; got, want : array<array<float>>) {
    rows_within_control(t, what, got, want, MOE_LOGIT_BAR_REL, 1l, 1.0, $(r) => r == 0l ? "the prompt's row" : "step {r}")
}

[test(description = "A cold Vulkan-armed load of Qwen3.5-0.8B-MTP mints the Vulkan lane alone, with no planar family on the host and the token table in device layout; warm - read off the lane file, re-armed, copied out of the mapping - it serves the cold mint's greedy tokens exactly and its CPU embed row bit for bit")]
def test_vulkan_mint_lanes(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the cold mint, loaded back warm")
    tst |> run("Qwen3.5-0.8B-MTP: a cold vulkan-armed load mints the vulkan lane alone, and the warm lane serves the cold mint's tokens and embed row") @(t : T?) {
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            lanes_cell(t, path) $(_img) {}
        }
    }
}

[test(description = "With no lane to write, a Vulkan-armed load of Qwen3.5-0.8B-MTP streams the gguf onto the device and keeps no planar plane on the host; it serves the lane tokens, re-arms off the gguf, and refuses a CPU call by name")]
def test_vulkan_live_load(tst : T?) {
    own_load("reloads the model: the gguf streamed onto the device, re-armed, loaded again")
    tst |> run("Qwen3.5-0.8B-MTP: the gguf streamed onto the device with no host planes serves the lane's tokens, re-arms, and refuses the CPU by name; the host-planes ask keeps the planes") @(t : T?) {
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            live_cell(t, path)
        }
    }
}

[test(description = "With no lane to write, a Vulkan-armed load of the routed Qwen1.5-MoE-A2.7B-4L streams the gguf onto the device and keeps no router row on the host; re-armed, it reads the router rows off the gguf again and serves the lane tokens")]
def test_vulkan_live_load_moe(tst : T?) {
    own_load("reloads the model: the gguf streamed onto the device, re-armed, loaded again")
    tst |> run("Qwen1.5-MoE-A2.7B-4L Q4_K_M: the gguf streamed onto the device keeps no router row on the host, and its re-arm lends the router's halves off the gguf") @(t : T?) {
        with_mint_file(t, "qwen2moe", MOE_FILE) $(path) {
            live_cell(t, path)
        }
    }
}

[test(description = "With the CPU lane of Qwen3.5-0.8B-MTP already on disk, a Vulkan-armed load under the trim mints the trimmed Vulkan lane off the gguf and serves it with no planar family on the host, the CPU lane left as minted")]
def test_vulkan_mint_beside_cpu_lane(tst : T?) {
    own_load("writes `.dlim` images beside the file: the CPU lane, then the trimmed lane")
    tst |> run("Qwen3.5-0.8B-MTP: with the CPU lane on disk the armed load mints the trimmed vulkan lane off the gguf and serves it, the CPU lane left as minted") @(t : T?) {
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            beside_cpu_lane_cell(t, path)
        }
    }
}

//! the families whose trimmed lane the whole-model driver serves beside the dense q8 one: biased routed experts over an untied
//! q8 token table, per-layer embeddings, the gemma-4 routed block with its dense shared expert, and K-quant routed stacks
//! under an untied K-quant token table - a test a family:
//! its trimmed lane minted with no planar family on the host, then served cold, warm and re-armed
def private family_lane_test(tst : T?; family, file : string) {
    own_load("writes a `.dlim` image beside the file: the trimmed lane, cold, warm and re-armed")
    tst |> run("{file}: the trimmed lane serves the live load's tokens cold, warm and re-armed, the token rows gathered where the staged load's are") @(t : T?) {
        with_mint_file(t, family, file) $(path) {
            family_lane_cell(t, path)
        }
    }
}

[test(description = "gpt-oss-4L mints a trimmed Vulkan lane with no planar family on the host, and the lane - cold, warm and re-armed - serves the live load's greedy tokens exactly with the token rows gathered on the device wherever a load with its planes on the host gathers them")]
def test_vulkan_mint_family_lane_gptoss(tst : T?) {
    family_lane_test(tst, "gptoss", "gpt-oss-4L-mxfp4-local.gguf")
}

[test(description = "TinyLlama-1.1B, a dense model over an untied q8 token table, mints a trimmed Vulkan lane with no planar family on the host, and the lane - cold, warm and re-armed - serves the live load's greedy tokens exactly, its CPU embed row off the lane's device-layout table the staged load's planar row bit for bit")]
def test_vulkan_mint_family_lane_tinyllama(tst : T?) {
    family_lane_test(tst, "llama", "tinyllama-1.1b-chat-v1.0.Q8_0.gguf")
}

[test(description = "gemma-4-E2B, with its per-layer embeddings, mints a trimmed Vulkan lane with no planar family on the host, and the lane - cold, warm and re-armed - serves the live load's greedy tokens exactly")]
def test_vulkan_mint_family_lane_gemma4e(tst : T?) {
    family_lane_test(tst, "gemma4e", "gemma-4-E2B-it-Q8_0.gguf")
}

[test(description = "gemma-4-26B-A4B-6L, with its routed block and dense shared expert, mints a trimmed Vulkan lane with no planar family on the host, and the lane - cold, warm and re-armed - serves the live load's greedy tokens exactly")]
def test_vulkan_mint_family_lane_gemma4moe(tst : T?) {
    family_lane_test(tst, "gemma4moe", "gemma-4-26B-A4B-6L-Q4_K_M-local.gguf")
}

[test(description = "Qwen3-30B-A3B Q4_K_M, with its K-quant routed stacks under an untied K-quant token table, mints a trimmed Vulkan lane with no planar family on the host, and the lane - cold, warm and re-armed - serves the live load's greedy tokens exactly")]
def test_vulkan_mint_family_lane_qwen3moe(tst : T?) {
    family_lane_test(tst, "qwen3moe", "Qwen3-30B-A3B-Instruct-2507-Q4_K_M.gguf")
}

let private MOE_BLOCKS = 4l
let private MOE_HOST_LAYERS = 2l   //! routed layers asked onto the host, of the cut's four: their stacks stream, the plan's room arms the unasked pool beside the mirror
let private MOE_OTHER_SPLITS = fixed_array(1l, 3l, 0l)   //! the splits the same lane maps under after the mint: fewer host layers, more, none

[test(description = "Qwen1.5-MoE-A2.7B-4L with two of its four routed layers streamed to the host mints the home's one lane, with no planar family on the host, and the same lane maps under one, three and no host layers within the routed bar of the mint's rows; its host picks read the mirrors through the rare rail, and the warm lane's fed logit rows hold the routed-block bar against the cold mint's")]
def test_vulkan_mint_moe_streamed(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the home's one lane, mapped back warm and under other splits")
    tst |> run("Qwen1.5-MoE-A2.7B-4L Q4_K_M with two of its four routed layers streamed: one lane for every split, no planar family on the host, the host picks off the mirrors, cold and warm") @(t : T?) {
        return if (!family_on(t, "qwen2moe"))
        let path = path_join(models_dir(), MOE_FILE)
        return if (mint_skip(t, path))
        let hl = gpu_host_layers_pin_()
        let pf0 = gpu_want_pf_stream_pin()
        set_gpu_host_layers_(MOE_HOST_LAYERS)
        set_gpu_want_pf_stream(1)
        with_cold_lane(t, path, "the MoE") $(var cold; img_v) {
            t |> success(cold.planes_trimmed && long_length(cold.qblob) == 0l && long_length(cold.embq) > 0l && long_length(cold.vkplan) > 0l,
                "the lane serves with no planar family on the host, the token table in device layout")
            cut_within(t, "", cold, MOE_BLOCKS)
            t |> equal(gpu_resident_host_layers(), MOE_HOST_LAYERS, "the first {MOE_HOST_LAYERS} routed layers' experts serve on the host")
            t |> success(find(base_name(img_v), "-h{MOE_HOST_LAYERS}") < 0, "the lane's name carries no host-layer split ({base_name(img_v)})")
            let r0 = g_rare_dec_rows
            var a <- witness_steps(t, cold, "the cold lane")
            var a_rows <- feed_rows(cold)
            t |> success(g_rare_dec_rows > r0, "the host picks read {g_rare_dec_rows - r0} pairs off the mirrors through the rail")
            delete cold
            moe_gpu_drop_model()
            var warm <- load_cached_q8(path)
            t |> success(moe_gpu_resident_active() && warm.image_map != null && warm.planes_trimmed, "the lane maps back warm onto the driver")
            t |> equal(gpu_resident_host_layers(), MOE_HOST_LAYERS, "... with the same routed layers on the host")
            var c <- witness_steps(t, warm, "the warm lane")
            var c_rows <- feed_rows(warm)
            log_gen_texts(warm, "cold lane / warm lane", a.ids, c.ids)
            hold_feed_rows(t, "the warm lane's rows against the cold mint's", c_rows, a_rows)
            t |> equal(mismatch_exact(a.row, c.row), 0, "the CPU embed row off the device-layout table is the cold mint's, bit for bit")
            delete warm
            moe_gpu_drop_model()
            let stamp = stat(img_v).mtime
            for (other in MOE_OTHER_SPLITS) {
                set_gpu_host_layers_(other)
                var moved <- load_cached_q8(path)
                t |> success(moe_gpu_resident_active() && moved.image_map != null && moved.planes_trimmed, "the lane minted at {MOE_HOST_LAYERS} host layers maps under {other}")
                t |> equal(gpu_resident_host_layers(), other, "... with {other} routed layers' experts on the host")
                t |> success(stat(img_v).mtime == stamp, "... and no lane is minted for it")
                var m_rows <- feed_rows(moved)
                to_log(LOG_INFO, "the MoE lane's last fed row: {pick_text(moved, a_rows[length(a_rows) - 1])} minted at {MOE_HOST_LAYERS} host layers, {pick_text(moved, m_rows[length(m_rows) - 1])} mapped under {other}\n")
                hold_feed_rows(t, "the lane's rows under {other} host layers against the mint's under {MOE_HOST_LAYERS}", m_rows, a_rows)
                delete moved
                moe_gpu_drop_model()
                delete m_rows
            }
            set_gpu_host_layers_(MOE_HOST_LAYERS)
            delete a
            delete c
            delete a_rows
            delete c_rows
        }
        set_gpu_want_pf_stream(pf0)
        set_gpu_host_layers_(hl)
    }
}

[test(description = "The Qwen3.5-0.8B Q4_K_M lane mints off its native K-quant planes with the plan, and its warm map onto the whole-model driver serves the cold mint tokens exactly and the same embed row bit for bit")]
def test_vulkan_mint_kquant(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the K-quant lane, mapped back warm")
    tst |> run("Qwen3.5-0.8B-Q4_K_M: the K-quant twin's lane mints off its native planes and maps back warm to the same tokens") @(t : T?) {
        with_mint_file(t, "qwen35", KQ_FILE) $(path) {
            kquant_cell(t, path) $(_img) {}
        }
    }
}

let private TRIM_PROBE = "trim-probe"

//! the prefill override the trim cell selects to keep the whole-model driver off a load: it passes every call to the CPU layer loop
[unused_argument(tr, s, npos, start_pos)]
def private pass_prefill(tr : Model; var s : Session; npos : int64; start_pos : int64) : bool => false

[test(description = "The lane serves exactly what the whole-model driver serves: under a foreign prefill override the driver declines, the lane on disk is refused at its load naming the override and stays as minted, a cold load under it fails naming the override and writes no lane, and lifting the override mints and serves the lane")]
def test_vulkan_mint_trim_follows_the_driver(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the lane, its loads refused under the override, minted again")
    tst |> run("Qwen3.5-0.8B-MTP: a foreign prefill override refuses the lane and the cold load by name, writes no lane, and the load after it lifts mints the lane") @(t : T?) {
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            with_cold_lane(t, path, "the model") $(var lane; img_v) {
                t |> success(resident_would_serve(lane) && empty(resident_decline_reason(lane)), "the lane admits the model the driver serves")
                delete lane
                moe_gpu_drop_model()
                let lane_size = stat(img_v).size
                let override_found = active_prefill_override()
                register_prefill_override(TRIM_PROBE, @@pass_prefill)
                select_prefill_override(TRIM_PROBE)
                let named = "the '{TRIM_PROBE}' prefill override is active"
                let mapped_why = load_refusal(path)
                moe_gpu_drop_model()
                t |> success(find(mapped_why, img_v) >= 0 && find(mapped_why, named) >= 0, "the lane on disk is refused at its load, naming the lane and the override: {mapped_why}")
                t |> success(stat(img_v).is_valid && stat(img_v).size == lane_size, "the refused lane stays on disk as the mint left it")
                remove(img_v)
                let cold_why = load_refusal(path)
                moe_gpu_drop_model()
                t |> success(find(cold_why, named) >= 0, "the cold load under the override fails naming it: {cold_why}")
                t |> success(!stat(img_v).is_valid && !stat(image_path_for(path, "", "q8")).is_valid, "... and writes no lane and no CPU image")
                select_prefill_override(override_found)
                t |> equal(load_refusal(path), "", "control: with the override lifted the load mints the lane and serves it")
                t |> success(stat(img_v).is_valid && moe_gpu_resident_active(), "... on the whole-model driver")
                moe_gpu_drop_model()
            }
        }
    }
}

//! `path`'s cached load, "" where it served, else the text it panicked with
def private load_refusal(path : string) : string {
    var why = ""
    try {
        var m <- load_cached_q8(path)
        delete m
    } recover {
        why = this_context().last_exception
    }
    return why
}

[test(description = "Under an injected resident upload fault a trimmed lane is refused at load with a panic naming the lane file and the decline, the file left as minted, while the same load with the driver armed serves")]
def test_vulkan_mint_trim_refused_unarmed(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the trimmed lane, its load then refused")
    tst |> run("Qwen3.5-0.8B-MTP: a trimmed lane the whole-model driver does not arm for after the trim admitted it is refused at its load, naming the lane and the decline - never at a CPU forward; the same load with the driver armed serves") @(t : T?) {
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            with_cold_lane(t, path, "the model") $(var plain; img_v) {
                delete plain
                moe_gpu_drop_model()
                remove(img_v)
                var trimmed <- load_cached_q8(path)
                t |> success(trimmed.planes_trimmed && moe_gpu_resident_active(), "the trimmed lane mints, and the driver serves it")
                delete trimmed
                moe_gpu_drop_model()
                let lane_size = stat(img_v).size
                let fault_was = resident_upload_fault()
                set_resident_upload_fault(true)
                let why = load_refusal(path)
                set_resident_upload_fault(fault_was)
                moe_gpu_drop_model()
                t |> success(find(why, img_v) >= 0 && find(why, RESIDENT_UPLOAD_FAULT) >= 0 && find(why, "planes-trimmed") >= 0,
                    "the load refuses the unarmed trimmed lane by name, with the driver's decline: {why}")
                t |> success(stat(img_v).is_valid && stat(img_v).size == lane_size, "the refused lane stays on disk as the mint left it")
                t |> equal(load_refusal(path), "", "control: the same load with the driver armed serves the lane")
                t |> success(moe_gpu_resident_active(), "... on the whole-model driver")
                moe_gpu_drop_model()
            }
        }
    }
}

[test(description = "A lane mint whose write the fault seam fails - a megabyte in, and half way through the lane - publishes no lane, leaves no temp file, and the load streams the gguf onto the device and serves the lane tokens; with the seam off the next load mints the lane")]
def test_vulkan_mint_failed_write_leaves_nothing(tst : T?) {
    own_load("writes a `.dlim` image beside the file: failed mints, then one that lands")
    tst |> run("Qwen3.5-0.8B-MTP: a mint whose write fails early or late writes no lane, leaves no temp file and serves live off the gguf; the next load mints") @(t : T?) {
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            with_cold_lane(t, path, "the model") $(var plain; img_v) {
                let lane_bytes = stat(img_v).size
                var a <- witness_steps(t, plain, "the lane")
                delete plain
                moe_gpu_drop_model()
                let fault_found = get_image_write_fault()
                for (after, when in [1ul << 20ul, lane_bytes / 2ul], ["a megabyte in", "half way through the lane"]) {
                    remove(img_v)
                    let hits_found = image_write_fault_hits()
                    let tmps_found = image_tmp_count(img_v)
                    let live_found = gguf_live_loads()
                    set_image_write_fault(after)
                    var held <- load_cached_q8(path)
                    set_image_write_fault(0ul)
                    t |> success(image_write_fault_hits() != hits_found, "{when}: the seam failed a write of this load's mint")
                    t |> success(!stat(img_v).is_valid, "{when}: the mint whose write failed published no lane")
                    t |> equal(image_tmp_count(img_v), tmps_found, "{when}: ... and left no temp file of its own beside it")
                    t |> success(gguf_live_loads() == live_found + 1l && held.image_map == null && moe_gpu_resident_active()
                        && !stat(image_path_for(path, "", "q8")).is_valid,
                        "{when}: the load streams the gguf onto the device - no image in hand, neither lane's file on disk")
                    var b <- witness_steps(t, held, "the load after the failed write")
                    log_gen_texts(held, "lane / after the failed write, {when}", a.ids, b.ids)
                    t |> equal(mismatch_exact(a.ids, b.ids), 0, "{when}: ... and serves the lane's tokens (both streams decoded above)")
                    delete b
                    delete held
                    moe_gpu_drop_model()
                }
                remove(image_path_for(path, "", "q8"))
                var again <- load_cached_q8(path)
                t |> success(stat(img_v).is_valid && moe_gpu_resident_active(), "control: with the seam off the next load mints the lane and the driver serves it")
                delete again
                moe_gpu_drop_model()
                set_image_write_fault(fault_found)
                delete a
            }
        }
    }
}

[test(description = "A trimmed lane minted under a q8_0 K/V mirror maps unchanged under tq4 and f16 and serves at each codec the staged load greedy tokens exactly, the codecs shown to move the tokens apart")]
def test_vulkan_mint_kv_codecs(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the q8_0 mint, mapped under each codec")
    tst |> run("Qwen3.5-0.8B-MTP: the trimmed lane minted under a q8_0 mirror maps under tq4 and f16 with no re-mint, and serves at each codec the tokens the staged load serves there") @(t : T?) {
        with_mint_file(t, "qwen35", MINT_FILE) $(path) {
            kv_codecs_cell(t, path) $(_img) {}
        }
    }
}

let private MLX_SNAPSHOT = "mlx-community/Llama-3.2-1B-Instruct-8bit"

[test(description = "A Vulkan-armed load of the MLX 8-bit snapshot of Llama-3.2-1B fails naming the mlx8 format the Vulkan home stamps no kernels for, with no driver left armed and no lane left beside the snapshot")]
def test_vulkan_mint_mlx_snapshot(tst : T?) {
    own_load("writes a `.dlim` image beside the snapshot directory: a lane the refused load must not leave")
    tst |> run("{MLX_SNAPSHOT}: the Vulkan-armed load refuses the mlx8 planes by name") @(t : T?) {
        return if (!family_on(t, "llama") || !jit_only(t))
        if (gpu_want_cuda() || empty(moe_gpu_bake_tag())) {
            t |> skip("the Vulkan home is not the one asked")
            return
        }
        let snap = hf_snapshot_dir(MLX_SNAPSHOT)
        if (empty(snap)) {
            t |> skip("{MLX_SNAPSHOT}: the snapshot is not in the Hugging Face cache")
            return
        }
        return if (mint_skip(t, snap))
        let img = image_path_for(snap, moe_gpu_bake_tag())
        remove(img)
        let why = load_refusal(snap)
        moe_gpu_drop_model()
        t |> success(find(why, "mlx8") >= 0, "the Vulkan-armed load fails naming the format it has no kernels for: '{why}'")
        t |> success(!moe_gpu_resident_active(), "no driver is left armed")
        t |> success(!stat(img).is_valid, "no vulkan lane is left beside the snapshot")
        remove(img)
    }
}
