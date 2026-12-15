options gen2
options stack = 524288   // a ModelSlot local carries a whole Model and Scheduler: three of them outgrow the 16K default
options persistent_heap

require dastest/testing_boost public
require main                                            // the program root: vulkan_serving_want (sibling by bare name)
require openai_server                                   // ModelSlot + the served strings (sibling by bare name)
require serving_knobs                                   // gpu_ctx_asked_whole, region_clamped_ctx: the clamp the server and the CLI share
require dasllama/dasllama                               // the pins the residency ask sets
require strings

// Model-free unit coverage for how a slot says it is served: every arm of `served` and `served_note`,
// the device-mode predicate's five terms, the context clamp to a K/V region, the want the
// vulkan backend asks for, and the home a slot takes. Hand-built slots - no GGUF, no GPU, no JIT.

def private gpu_slot(effective : string) : ModelSlot {
    var s <- ModelSlot(name = "m")
    s.opts.backend = "gpu"
    s.backend_effective = effective
    s.sched.max_streams = 4l
    s.gpu_regions = 4l
    return <- s
}

def private drop(var s : ModelSlot) {
    unsafe {
        delete s
    }
}

[test(description = "served and served_note give one sentence per way a slot is served and per reason one is held back")]
def test_slot_served(t : T?) {
    t |> run("served: one sentence per way a slot is served") @(t : T?) {
        var cpu <- gpu_slot("cpu")
        t |> equal(slot_served(cpu, false, false), "CPU")
        drop(cpu)
        var whole <- gpu_slot("gpu:resident")
        let on_card = slot_served(whole, true, true)
        let on_host = slot_served(whole, false, true)
        t |> success(find(on_card, "every stream's cache on the card") >= 0, "the whole model with the caches on the card: {on_card}")
        t |> success(find(on_host, "streams refused") >= 0, "the whole model on the card with its streams refused: {on_host}")
        let waiting = slot_served(whole, true, false)
        t |> success(find(waiting, "another model holds it") >= 0, "a GPU slot that does not hold the card says so: {waiting}")
        t |> equal(slot_served_note(whole, true, false), "", "and carries no note: nothing of its own holds it back")
        drop(whole)
    }
    t |> run("served_note: what holds the slot back, each reason its own sentence") @(t : T?) {
        var asked_cpu <- gpu_slot("cpu")
        asked_cpu.opts.backend = "cpu"
        asked_cpu.resident_decline = "anything"
        t |> equal(slot_served_note(asked_cpu, false, false), "", "a slot that asked for the CPU has nothing holding it back")
        drop(asked_cpu)
        var declined <- gpu_slot("cpu")
        t |> equal(slot_served_note(declined, false, false), "", "no decline recorded: no note")
        declined.resident_decline = "THE-ENGINE-TEXT"
        let note = slot_served_note(declined, false, false)
        t |> success(find(note, "THE-ENGINE-TEXT") > 0 && find(note, "The engine's reason") > 0, "the engine's decline rides after a plain lead: {note}")
        t |> success(find(note, "serves nothing") >= 0, "a slot the GPU serves nothing of says so: {note}")
        drop(declined)
        var whole <- gpu_slot("gpu:resident")
        t |> equal(slot_served_note(whole, true, true), "", "caches on the card: nothing to say")
        whole.audio_armed = true
        let media = slot_served_note(whole, false, true)
        t |> success(find(media, "refuses") >= 0 && find(media, "audio projector") >= 0, "a media tower refuses the streams, naming it: {media}")
        t |> success(find(media, "CPU") < 0, "and claims no CPU step: {media}")
        drop(whole)
    }
}

[test(description = "the reason a slot's streams cannot all live on the card names the term that failed: the driver, a media projector, self-speculation, fewer regions than streams; none when every term holds, and none on a Metal slot")]
def test_slot_device_kv_why(t : T?) {
    t |> run("each failed term is its own reason, and every term holding is none") @(t : T?) {
        var s <- gpu_slot("gpu:resident")
        t |> equal(slot_device_kv_why(s), "", "control: every term holds, no reason")
        s.backend_effective = "cpu"
        s.resident_decline = "THE-DECLINE"
        let off = slot_device_kv_why(s)
        t |> success(find(off, "not armed") >= 0 && find(off, "THE-DECLINE") >= 0, "the driver not armed, with the engine's decline: {off}")
        s.backend_effective = "gpu:resident"
        s.audio_armed = true
        t |> success(find(slot_device_kv_why(s), "projector") >= 0, "a media projector: {slot_device_kv_why(s)}")
        s.audio_armed = false
        s.sched.mtp = true
        t |> success(find(slot_device_kv_why(s), "self-speculation") >= 0, "self-speculation off the card: {slot_device_kv_why(s)}")
        s.sched.mtp = false
        s.gpu_regions = 2l
        let short = slot_device_kv_why(s)
        t |> success(find(short, "4 streams") >= 0 && find(short, "2 regions") >= 0, "fewer regions than streams names both counts: {short}")
        s.backend_effective = "cpu"
        s.audio_armed = true
        s.sched.mtp = true
        s.model.metal_blob = true
        t |> equal(slot_device_kv_why(s), "", "a Metal slot's streams hold a region each whatever the tier reads, a media projector and self-speculation with them")
        s.model.metal_blob = false
        t |> success(!empty(slot_device_kv_why(s)), "control: the same slot off the Metal image is refused")
        drop(s)
    }
}

[test(description = "the streams' caches go to the card only when every term holds, and the residency ask pins context and K/V codec")]
def test_slot_wants_device_kv(t : T?) {
    t |> run("the streams' caches go to the card only when every term holds") @(t : T?) {
        var s <- gpu_slot("gpu:resident")
        t |> success(slot_wants_device_kv(s), "the whole model on the card, a cache slot per stream, text only")
        s.backend_effective = "cpu"
        t |> success(!slot_wants_device_kv(s), "not on the CPU")
        s.backend_effective = "gpu:resident"
        s.audio_armed = true
        t |> success(!slot_wants_device_kv(s), "not with an audio tower")
        s.audio_armed = false
        s.sched.mtp = true
        t |> success(!slot_wants_device_kv(s), "not under self-speculation")
        s.sched.mtp = false
        s.gpu_regions = 3l
        t |> success(!slot_wants_device_kv(s), "not with fewer cache slots than streams")
        s.gpu_regions = 4l
        t |> success(slot_wants_device_kv(s), "and again once every term holds")
        drop(s)
    }
    t |> run("a stream's context is its cache slot's - the server's slots' and the CLI's model's") @(t : T?) {
        t |> equal(region_clamped_ctx(131072l, 4l, 49926l), 49926l, "a model context past the slot is clamped to it")
        t |> equal(region_clamped_ctx(2048l, 4l, 49926l), 2048l, "a shorter one is kept")
        t |> equal(region_clamped_ctx(131072l, 0l, 0l), 131072l, "no slots armed: the model's own context stands")
    }
    t |> run("an explicit context is asked whole of the whole-model driver; none asked leaves the plan to shorten the model's own") @(t : T?) {
        t |> success(gpu_ctx_asked_whole(131072l), "--ctx 131072 is the shape the operator asked for: the driver holds it a stream or declines")
        t |> success(gpu_ctx_asked_whole(2048l), "a short one as much as a long one")
        t |> success(!gpu_ctx_asked_whole(0l), "no --ctx: the model's own context, shortened to the card's room")
    }
    t |> run("the residency ask pins the context, its strictness and the streams' K/V codec for the loads that follow") @(t : T?) {
        let pins0 = gpu_ctx_pins()
        let kv_pin0 = gpu_kv_dtype_pin()
        gpu_residency_ask(4l, 131072l)
        t |> equal(gpu_ctx_pins().ctx_max, 131072l, "the context asked")
        t |> success(gpu_ctx_pins().strict, "asked whole")
        t |> success(gpu_kv_dtype_pin().pinned && gpu_kv_dtype_pin().dt == KVDtype.automatic, "no codec named: the mirror is asked at auto, as the streams are, so a model's own default serves both")
        gpu_residency_ask(1l, 0l, KVDtype.q8_0)
        t |> equal(gpu_ctx_pins().ctx_max, 0l, "no context asked: no pin")
        t |> success(!gpu_ctx_pins().strict, "nothing to hold whole")
        t |> success(gpu_kv_dtype_pin().pinned && gpu_kv_dtype_pin().dt == KVDtype.q8_0, "the streams' codec is the mirror asked")
        gpu_residency_ask(1l, pins0.ctx_max)   //! one region, the file's own ask (no cell of this file loads a model)
        set_gpu_ctx_strict(pins0.strict)
        if (kv_pin0.pinned) {
            set_gpu_kv_dtype(kv_pin0.dt)
        } else {
            reset_gpu_kv_dtype()
        }
    }
    t |> run("a --kv-dtype spelling picks the streams' codec, none or auto asks `auto`, which each model resolves") @(t : T?) {
        t |> equal(pick_kv_dtype("tq4"), KVDtype.tq4, "tq4")
        t |> equal(pick_kv_dtype("Q8_0"), KVDtype.q8_0, "any case")
        t |> equal(pick_kv_dtype(""), KVDtype.automatic, "no flag: auto, which each model resolves")
        t |> equal(pick_kv_dtype("auto"), KVDtype.automatic, "auto by name: the same")
    }
}

[test(description = "the vulkan backend asks for the whole-model driver on every GPU slot")]
def test_vulkan_serving_want(t : T?) {
    t |> run("the vulkan backend asks for the whole-model driver on every GPU slot") @(t : T?) {
        let cfg = ServerArgs()
        let want = vulkan_serving_want(cfg)
        t |> success(want.auto_tier, "the want asks for the discrete home: the whole-model driver, hybrid for a MoE the card does not hold whole")
        t |> equal(want.moe_stream, -1l, "an unset stream count is the auto pick")
    }
}

[test(description = "a cpu slot, and every slot of a server on the CPU home, takes the CPU home with its arms; any other slot of a server with a GPU home does not")]
def test_slot_on_cpu_home(t : T?) {
    t |> run("the slot's own backend = cpu, or the server's CPU home, puts the slot and its arms on the CPU home") @(t : T?) {
        var s <- gpu_slot("gpu:resident")
        for (backend in ["gpu", "auto", ""]) {
            s.opts.backend = backend
            t |> success(!slot_on_cpu_home(s), "backend = '{backend}' on a server with a GPU home asks it")
        }
        s.opts.backend = "cpu"
        t |> success(slot_on_cpu_home(s), "backend = cpu: the CPU home on every box")
        s.opts.backend = "gpu"
        set_server_cpu_home(true)
        t |> success(slot_on_cpu_home(s), "a server on the CPU home: every slot is the CPU home's")
        set_server_cpu_home(false)
        drop(s)
    }
}
