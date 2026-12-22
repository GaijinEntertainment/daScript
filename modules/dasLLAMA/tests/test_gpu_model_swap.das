options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap   // + explicit deletes below: each turn frees its model before the next loads
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama/dasllama_transformer   // umbrella fires each arch [init] registration
require dasllama/dasllama_math
require dasllama/dasllama_gpu_tier   // GpuTierWant: the slot swap's want
require dasllama/dasllama_gpu_resident   // moe_gpu_resident_active: did the whole-model driver take it; arm / hydrate / drop: the slot swap's residency rail
require daslib/jobque_boost
require daslib/fio
require math
require strings
require daslib/rtti   // this_context().last_exception: the dropped model's refusal
require _model_tier
require _model_form   // own_load: the swap's loads are the claim
require _resident_feed   // nolint:STYLE030,LINT019 - fails_by_name, used only inside the vulkan static_if arm

// Two models through one process on the armed GPU tier: each model, loaded behind the other,
// decodes its own weights. The witness is the second model's greedy tokens after a swap
// against its own first-in-process tokens: same box, same kernels, so equality is exact.

let SWAP_MODEL_A = path_join(models_dir(), "Qwen3-0.6B-Q8_0.gguf")
let SWAP_MODEL_B = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")

def private greedy_turn(tag : string; path : string; n_tokens : int64) : array<int64> {
    var ids : array<int64>
    var pieces : array<string>
    var m <- load_model_(path, QuantMode.q8)
    m.config.seq_len = min(m.config.seq_len, 256l)
    with_dasllama_jobque() {
        var s <- make_run_state(m.config, mirror_kv_dtype(), mirror_kv_dtype())   //! the armed mirror's codec: an armed model's session the driver serves
        var prompt <- encode(m, "Once upon a time, in a small village", true, false)
        generate(m, s, prompt, SamplingParams(), n_tokens) $(id, piece) {
            ids |> push(id)
            pieces |> push(piece)
            return true
        }
        delete prompt
        delete s
    }
    delete m
    let text = build_string() $(var w) {
        for (p in pieces) {
            w |> write(p)
        }
    }
    to_log(LOG_INFO, "{tag}: \"{text}\" {ids}\n")
    delete pieces
    return <- ids
}

// Model-free: the marks save/restore pair carries the per-layer-embedding projection arm, so a
// model whose pre-step sits on the device does not take the CPU form as well after a slot switch.
[test(description = "Saving the GPU model marks turns the per-layer-embedding projection arm off and restoring them turns it back on")]
def test_gpu_marks_carry_ple_projection(t : T?) {
    t |> run("the marks swap carries the PLE projection arm: off across the save, back on the restore") @(t : T?) {
        var st <- gpu_model_marks_init()
        rdec_ple_proj_set(true)
        moe_gpu_model_marks_save(st)
        t |> success(!rdec_ple_proj_on(), "the save leaves the projection arm reading as no-model")
        moe_gpu_model_marks_restore(st)
        t |> success(rdec_ple_proj_on(), "the restore puts the projection arm back")
        rdec_ple_proj_set(false)
    }
}

[test(description = "On the armed GPU tier, Qwen3-0.6B and SmolLM2-135M loaded alternately in one process each reproduce their own first-in-process 8 greedy token ids exactly, with model A arming the same driver both times")]
def test_gpu_model_swap(t : T?) {
    own_load("reloads the model: two models loaded in turn in one process, each dropped before the other reloads - the drop and the reload are the claim")
    t |> run("a second model loaded after the first is deleted decodes its own weights (needs Qwen3-0.6B + SmolLM2-135M, DASLLAMA_GPU=1)") @(t : T?) {
        return if (!jit_model_available(t, SWAP_MODEL_A) || !model_available(t, SWAP_MODEL_B))
        var a_first <- greedy_turn("A first", SWAP_MODEL_A, 8l)
        let armed = moe_gpu_resident_active()
        if (!gpu_want_auto()) {
            t |> skip("the GPU tier is not armed - needs DASLLAMA_GPU=1 on a device that serves the model")
            delete a_first
            return
        }
        t |> success(armed, "DASLLAMA_GPU=1: the whole-model driver took model A")
        let a_resident_first = moe_gpu_resident_active()
        var b_first <- greedy_turn("B first", SWAP_MODEL_B, 8l)
        var a_after_b <- greedy_turn("A behind B", SWAP_MODEL_A, 8l)
        t |> equal(moe_gpu_resident_active(), a_resident_first, "model A's second load armed the same driver as its first: one code path")
        var b_after_a <- greedy_turn("B behind A", SWAP_MODEL_B, 8l)
        t |> success(ids_equal(a_after_b, a_first), "model A decodes its own weights after model B was loaded in between ({a_after_b} vs {a_first})")
        t |> success(ids_equal(b_after_a, b_first), "model B decodes its own weights after model A was loaded in between ({b_after_a} vs {b_first})")
        delete a_first
        delete b_first
        delete a_after_b
        delete b_after_a
    }
}

// The multi-model switch cycle on a REAL model + the resident driver: prefill + decode on
// device, hydrate + whole-model drop, CPU continuation over the hydrated host KV, re-arm, a
// fresh device trajectory — every leg must stay token-for-token on the control trajectory.
// Runs only where tinyllama + a Vulkan device are present (loud skip otherwise); the
// synthetic model-free teardown coverage is test_vulkan_tier's drop-model cycles.

def private synth_id(i : int64) : int64 => 1000l + ((i * 17l + 131l) % 5000l)

def private run_ids(tr : Model; var s : Session; plen, ngen : int64) : array<int64> {
    let prompt <- [for (i in range64(plen)); synth_id(i)]
    forward_prefill(tr, s, prompt, plen, 0l)
    return <- greedy_from(tr, s, plen, ngen)
}

struct private SwapResult {
    armed0 : bool       // the resident driver armed at load (false = skip the rest, no device)
    dropped_off : bool  // moe_gpu_drop_model_ deactivated it
    rearm_on : bool     // re-arm re-activated it
    a_par : bool        // hydrate + drop + re-arm: the stream resumed on the device on the control trajectory
    a_on_device : bool  // the resumed stream stepped on the re-armed driver
    paused_why : string // what a step asked of the dropped model panicked with
    paused_passes : int64   // calls passed to the CPU rails between the drop and the re-arm
    control_passes : int64  // the calls an f32 session's step passed to the CPU rails on the armed driver
    gap_why : string        //! what a step past the rows the driver holds for its session panicked with
    b_par : bool        // post-re-arm fresh trajectory matches token-for-token
    d_par : bool        // second drop/re-arm cycle matches token-for-token
    rearm_us : int64
    ple_f16 : bool          //! an E-series model's projection in the discrete home's f16 form
    ple_host_halves : int64 //! the projection's halfwords the host held after the arm (`ple16blob` + `bf16blob`)
    ple_seated : bool       //! the projection seated on the device after the last re-arm
}

//! the calls the resident driver passed to the CPU rails since the process began, over every reason
def private cpu_pass_total() : int64 {
    var n = 0l
    for (p in gpu_cpu_passes()) {
        n += p.count
    }
    return n
}

//! what one greedy step of `s` at `pos` on `tr` panics with, "" where it stepped
def private step_refusal(tr : Model; var s : Session; pos : int64) : string {
    var why = ""
    try {
        var ids <- greedy_from(tr, s, pos, 1l)
        delete ids
    } recover {
        why = clone_string(this_context().last_exception)
    }
    return why
}

//! what the swap's load armed, and what of an E-series projection the host held after the arm
def private slot_load_facts(var r : SwapResult; tr : Model) {
    r.armed0 = moe_gpu_resident_active()
    r.ple_f16 = tr.ple_model_f16
    r.ple_host_halves = long_length(tr.ple16blob) + long_length(tr.bf16blob)
}

//! true, the ask withdrawn, on a box with no discrete home: the asked load would fail by name before the claim
def private no_discrete_home() : bool {
    return false if (moe_gpu_tier_installed())
    let unasked : dasllama_gpu_tier::GpuTierWant
    set_gpu_tier_want_(unasked)
    return true
}

// Kept free of T? so the whole engine chain stays JIT-served (the dastest class would pin it
// to the interpreter stack).
def private slot_swap_cycle(path : string; seq_cap : int64 = 0l) : SwapResult {
    var r = SwapResult()
    // the facade's alias and the struct both answer the bare name here, so the type is spelled
    var want : dasllama_gpu_tier::GpuTierWant
    want.auto_tier = true
    set_gpu_tier_want_(want)
    moe_gpu_tier_arm_()
    return r if (no_discrete_home())
    with_dasllama_jobque_() {
        var tr <- load_model_(path, QuantMode.q8)
        tr.config.seq_len = seq_cap > 0l ? min(tr.config.seq_len, seq_cap) : tr.config.seq_len   //! the host K/V the sessions size
        slot_load_facts(r, tr)
        if (r.armed0) {
            let plen = 64l
            // CTRL: the truth trajectory, straight through on the resident driver
            var sc = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            var ctrl <- run_ids(tr, sc, plen, 32l)
            // A: 16 resident tokens, the K/V saved to the host and the model dropped: a step asked of the dropped model
            // fails naming the re-arm and passes nothing to the CPU rails; re-armed, the stream resumes on the device
            var sa = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            var a1 <- run_ids(tr, sa, plen, 16l)
            moe_gpu_hydrate_session_(tr, sa)
            moe_gpu_drop_model_()
            r.dropped_off = !moe_gpu_resident_active()
            let passes0 = cpu_pass_total()
            r.paused_why = step_refusal(tr, sa, plen + 16l)
            r.paused_passes = cpu_pass_total() - passes0
            set_gpu_tier_want_(want)
            moe_gpu_tier_arm_()
            gpu_slot_rearm(want, tr)   //! the switch-in path: a lane re-slices, a live load streams its gguf again
            var a2 <- greedy_from(tr, sa, plen + 16l, 16l)
            r.a_on_device = moe_gpu_resident_active()
            r.a_par = ids_equal(copy_span(ctrl, 0, 16), a1) && ids_equal(copy_span(ctrl, 16, 16), a2)
            var sf = create_session(tr, KVDtype.f32)   //! the control: a session outside the armed codec passes its step
            let passes1 = cpu_pass_total()
            try {
                var p4 <- [for (i in range64(4l)); synth_id(i)]
                forward_prefill(tr, sf, p4, 4l, 0l)
                delete p4
            } recover {
                to_log(LOG_INFO, "the f32 session's prefill refused: {this_context().last_exception}\n")
            }
            r.control_passes = cpu_pass_total() - passes1
            delete sf
            // B: re-arm (the switch-in path) + a fresh trajectory
            let t0 = ref_time_ticks()
            set_gpu_tier_want_(want)
            moe_gpu_tier_arm_()
            gpu_slot_rearm(want, tr)   //! the switch-in path: a lane re-slices, a live load streams its gguf again
            r.rearm_us = get_time_nsec(t0) / 1000l
            r.rearm_on = moe_gpu_resident_active()
            var sb = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            var b <- run_ids(tr, sb, plen, 32l)
            r.b_par = ids_equal(copy_span(ctrl, 0, 32), b)
            r.gap_why = step_refusal(tr, sb, plen + 40l)   //! eight positions past the session's rows: the driver passes the call
            // D: a second full drop/re-arm cycle (registry regrowth smoke)
            moe_gpu_drop_model_()
            gpu_slot_rearm(want, tr)   //! the switch-in path: a lane re-slices, a live load streams its gguf again
            var sd = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
            var d <- run_ids(tr, sd, plen, 32l)
            r.d_par = ids_equal(copy_span(ctrl, 0, 32), d) && moe_gpu_resident_active()
            r.ple_seated = rdec_ple_proj_on()
            delete sc
            delete sa
            delete sb
            delete sd
            delete ctrl
            delete a1
            delete a2
            delete b
            delete d
        }
        // leave the device bare + the process-global want clear for later tests in the sweep
        moe_gpu_drop_model_()
        let no_want : dasllama_gpu_tier::GpuTierWant
        set_gpu_tier_want_(no_want)
        delete tr
    }
    return r
}

[test(description = "On TinyLlama Q8_0 a resident run whose model is dropped mid-stream pauses - a step asked of the dropped model fails naming the re-arm and passes nothing to the CPU rails, where an f32 session's step on the armed driver passes - and resumes on the re-armed device on the control trajectory; a step past the rows the driver holds fails at the call naming the pass, no host plane to serve it; two drop and re-arm cycles each emit the straight-through resident control trajectory token for token")]
def test_gpu_slot_swap(t : T?) {
    own_load("drops the model before its last step: the resident model dropped mid-stream and re-armed, two cycles on one load - the drop and the re-arm are the claim")
    t |> run("resident drop/re-arm slot swap - IDS parity across two cycles (needs tinyllama q8 + vulkan)") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let path = path_join(models_dir(), "tinyllama-1.1b-chat-v1.0.Q8_0.gguf")
            if (!model_available(t, path)) {
                return
            }
            let r = slot_swap_cycle(path)
            if (!r.armed0) {
                t |> skip("resident driver did not arm (no vulkan device, or budget refused)")
                return
            }
            t |> success(r.dropped_off, "drop deactivates the resident driver")
            t |> success(find(r.paused_why, "re-armed first") >= 0, "a step asked of the dropped model fails naming the re-arm: '{r.paused_why}'")
            t |> equal(r.paused_passes, 0l, "no call passed to the CPU rails between the drop and the re-arm")
            t |> success(r.control_passes > 0l, "control: the armed driver passes an f32 session's step, counted and then refused for the missing host plane ({r.control_passes}), so the count moves")
            t |> success(r.a_on_device && r.a_par, "re-armed, the stream resumes on the device from its saved K/V on the control trajectory")
            t |> success(r.rearm_on, "re-arm re-activates the resident driver ({r.rearm_us / 1000l}ms)")
            t |> success(r.b_par, "post-re-arm trajectory matches token-for-token")
            t |> success(fails_by_name(r.gap_why, "past the mirror's"),
                "a step past the rows the driver holds fails at the call naming the pass, the model holding no host plane: '{r.gap_why}'")
            t |> success(r.d_par, "second drop/re-arm cycle matches token-for-token")
        } else {
            feint("dasVulkan not installed; slot swap untestable here\n")
        }
    }
}

[test(description = "On gemma-4-E2B Q8_0 loaded live onto the discrete home the per-layer projection is the home's f16 form, the host keeps none of it once the card holds it, and two drop and re-arm cycles - each re-arm reading the projection off the gguf again - seat it on the device and emit the straight-through resident control trajectory token for token")]
def test_gpu_slot_swap_eseries(t : T?) {
    own_load("drops and re-arms an E-series live load: the re-arm reads the projection off the gguf again - the drop and the re-arm are the claim")
    t |> run("E-series live load drop/re-arm: the projection off the host, re-read at the re-arm (needs gemma-4-E2B Q8_0 + a discrete home)") @(t : T?) {
        let path = path_join(models_dir(), "gemma-4-E2B-it-Q8_0.gguf")
        return if (!model_available(t, path))
        let r = slot_swap_cycle(path, 1024l)
        if (!r.armed0) {
            t |> skip("the resident driver did not arm (no discrete home on this box)")
            return
        }
        t |> success(r.ple_f16, "the live load holds the projection in the discrete home's f16 form")
        t |> equal(r.ple_host_halves, 0l, "the host keeps none of the projection once the card holds it")
        t |> success(r.a_on_device && r.a_par, "re-armed, the stream resumes on the device from its saved K/V on the control trajectory")
        t |> success(r.rearm_on && r.b_par, "the second re-arm serves the control trajectory token for token")
        t |> success(r.d_par && r.ple_seated, "the last re-arm seats the projection on the device and matches token for token")
    }
}

//! a device-home session's prefill on `tr`: "" where it stepped, else the panic text
def private device_prefill_refusal(tr : Model; var s : Session) : string {
    var why = ""
    try {
        var p4 <- [for (i in range64(4l)); synth_id(i)]
        forward_prefill(tr, s, p4, 4l, 0l)
        delete p4
    } recover {
        why = clone_string(this_context().last_exception)
    }
    return why
}

//! a device-home session stepped while the driver holds its model (the control) and after the drop (the fault), on one load
def private device_unheld_cycle(path : string) : tuple<armed : bool; held_why : string; unheld_why : string> {
    var r : tuple<armed : bool; held_why : string; unheld_why : string>
    var want : dasllama_gpu_tier::GpuTierWant
    want.auto_tier = true
    set_gpu_tier_want_(want)
    moe_gpu_tier_arm_()
    return r if (no_discrete_home())
    with_dasllama_jobque_() {
        var tr <- load_model_(path, QuantMode.q8)
        r.armed = moe_gpu_resident_active()
        if (r.armed) {
            var held <- create_device_session(tr, KVDtype.f16)
            r.held_why = device_prefill_refusal(tr, held)
            delete held
            moe_gpu_drop_model_()
            var unheld <- create_device_session(tr, KVDtype.f16)
            r.unheld_why = device_prefill_refusal(tr, unheld)
            delete unheld
        }
        moe_gpu_drop_model_()
        let no_want : dasllama_gpu_tier::GpuTierWant
        set_gpu_tier_want_(no_want)
        delete tr
    }
    return r
}

[test(description = "On TinyLlama Q8_0 a device-home session's prefill on the model the whole-model driver holds serves (the control), and the same step after the model is dropped from the card fails at the call naming the device-home session, the model and the re-arm - a panic, no host row touched")]
def test_gpu_device_session_unheld(t : T?) {
    own_load("drops the model before its last step: the device-home session's step after the drop is the claim")
    t |> run("a device-home session on a dropped model fails by name (needs tinyllama q8 + a discrete GPU home)") @(t : T?) {
        let path = path_join(models_dir(), "tinyllama-1.1b-chat-v1.0.Q8_0.gguf")
        if (!model_available(t, path)) {
            return
        }
        let r = device_unheld_cycle(path)
        if (!r.armed) {
            t |> skip("resident driver did not arm (no discrete GPU device, or budget refused)")
            return
        }
        t |> success(empty(r.held_why), "the control: the held model's device-home prefill serves: '{r.held_why}'")
        t |> success(find(r.unheld_why, "of a device-home session") >= 0 && find(r.unheld_why, "does not hold") >= 0 && find(r.unheld_why, "gpu_slot_rearm") >= 0,
            "the dropped model's device-home step fails naming the session, the model and the re-arm: '{r.unheld_why}'")
    }
}
