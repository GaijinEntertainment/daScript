options gen2
options _dasllama_internal = true

module _child_resident_load shared

require dasllama/dasllama
require dasllama/dasllama_gpu_tier   // the resident route and the context pins
require dasllama/dasllama_gpu_resident   // moe_gpu_resident_active, gpu_resident_host_layers: what the load armed
require dasllama/dasllama_math   // with_dasllama_jobque_, parallel_argmax
require dasllama/dasllama_common
require dasllama/dasllama_image   // load_model_cached: the `lane` word's load through the image rail
require strings
require daslib/strings_convert

// The verb the resident cells spawn to read the whole-model driver's load log, which to_log prints and no in-process
// cell reads: one resident load of the gguf it is handed (`<path> <ctx> [lane] [step]`, `ctx` the context asked whole, 0
// none) under the knobs the cell passes in its environment, then the driver's state on one line; with `lane` the load goes
// through the image rail - the home's lane mapped, else minted off the gguf and mapped - and with `step` it also prefills a
// short prompt and decodes one token through the armed driver, for a knob whose path runs past the load. Ahead of the load
// it prints the plan room the tier reads (`RESIDENT_ROOM pin_mb=`, 0 with none pinned) and whether the asked home's device
// armed at the process's start (`RESIDENT_HOME armed=`), and after a step the two picks decoded (`RESIDENT_TEXT`).

let private STEP_PROMPT = 8l

[cold_path]
def child_resident_load(args : array<string>) {
    var words = length(args)   //! the arguments ahead of the trailing `lane` / `step` words
    var step = false
    var lane = false
    while (words > 2) {
        let word = args[words - 1]
        break if (word != "step" && word != "lane")
        step = step || word == "step"
        lane = lane || word == "lane"
        words--
    }
    let at = words
    let path = at >= 2 ? args[at - 2] : ""
    if (!ends_with(path, ".gguf")) {
        print("RESIDENT_LOAD_SKIP no model\n")
        return
    }
    let ctx_r = try_to_int64(args[at - 1])
    let ctx = ctx_r |> is_err ? 0l : ctx_r |> unwrap
    allow_cpu_prefill()   // the tripwire is disarmed so a declined load still reports its plan; the RESIDENT_LOAD line's `active` is the witness that the driver served a `step` run's prefill
    if (ctx > 0l) {
        set_gpu_ctx_max(ctx)
    }
    set_gpu_ctx_strict(ctx > 0l)
    print("RESIDENT_ROOM pin_mb={gpu_want_vram_mb()}\n")
    print("RESIDENT_HOME armed={moe_gpu_tier_installed()}\n")
    with_dasllama_jobque_() {
        var m <- lane ? load_model_cached(path, QuantMode.q8) : load_model_(path, QuantMode.q8)
        print("RESIDENT_LOAD active={moe_gpu_resident_active()} host_layers={gpu_resident_host_layers()}\n")
        if (step && moe_gpu_resident_active()) {
            var prompt <- [for (i in range64(STEP_PROMPT)); 1000l + (i * 37l) % 5000l]   //! the resident cells' ramp ids
            var s <- create_session(m, gpu_device_session_dtype_())
            forward_prefill(m, s, prompt, STEP_PROMPT, 0l)
            s.n_past = STEP_PROMPT
            let tok = parallel_argmax(s.logits, long_length(s.logits))
            forward(m, s, tok, STEP_PROMPT)
            let next = parallel_argmax(s.logits, long_length(s.logits))
            print("RESIDENT_STEP prefill={STEP_PROMPT} token={tok} next={next}\n")
            var inscope picks <- [tok, next]
            print("RESIDENT_TEXT {replace(decode(m, picks), "\n", " ")}\n")
            delete s
            delete prompt
        }
        moe_gpu_drop_model()
        delete m
    }
    print("ROOT_DONE\n")
}
