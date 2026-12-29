options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap
options _dasllama_internal = true   // the K/V room seam the ctx-clamp cell doubles is the engine's, not the facade's

require dastest/testing_boost public
require main                                            // the program root: cli_has_flag, mtp_setting, mtp_default_resolved (sibling by bare name)
require openai_server                                   // mtp_auto_arms, clamp_ctx_to_device_room, and serving_knobs' Metal-mode pair through it
require serving_knobs                                   // gpu_auto_pick, detected_gpu: the auto pick's table and its probe
require model_catalog                                   // gpu_env_master_off: the probe's opt-out
require dasllama/dasllama_gguf                          // gguf_header: a file that is a header alone
require dasllama/dasllama                               // MetalMode through the facade
require dasllama/dasllama_gpu_tier                      // the K/V room seam a cell doubles
require daslib/clargs                                   // get_user_args / flag_present: the match cli_has_flag rests on
require strings
require daslib/fio                                      // the roster cell writes its config
require daslib/json_boost                               // the translate cell reads the config surface
require math
require _server_rig
require ../../modules/dasLLAMA_LLM/tests/_made_qwen35.das
require dasllama/dasllama_gpu_resident
require dasllama_llm/dasllama_mem_plan                  // AUTO
require dasllama/dasllama_llm_adapter
require dasllama/dasllama_tokenizer   // TokKind: the marks cell's model is a vocabulary alone
require dasllama/dasllama_image   // load_model_uncached: the product's load with no image

// Model-free unit coverage for the flag-presence test behind the config surface's provenance:
// a flag the process was given reads present, in both spellings, and an absent one reads absent;
// and for the self-speculation default's rule, as the slot and the config surface read it.
// Every cell but the speculating slot's runs in CI with no GGUF and no JIT; that one needs a NextN-headed
// model and an armed Vulkan tier, and skips without them.
//! the process-argument cell skips when the test process was given no `--` flag

[test(description = "a flag matches bare and as flag=value, never as a prefix of another flag")]
def test_flag_match(t : T?) {
    t |> run("a flag matches bare and as flag=value, never as a prefix of another flag") @(t : T?) {
        let args <- ["-m", "model.gguf", "--flat", "--mtp=false", "--streams", "1"]
        t |> success(flag_present(args, "--flat"), "a bare flag")
        t |> success(flag_present(args, "--mtp"), "the flag=value spelling")
        t |> success(flag_present(args, "--streams"), "a flag whose value is the next argument")
        t |> success(flag_present(args, "-m"), "a short flag")
        t |> success(!flag_present(args, "--fla"), "a prefix of a given flag is absent")
        t |> success(!flag_present(args, "--mtp=true"), "a flag=value the list does not hold is absent")
        t |> success(!flag_present(args, "--gpu-dn"), "a flag the list does not hold is absent")
        let none : array<string>
        t |> success(!flag_present(none, "--flat"), "an empty list holds no flag")
    }
}

//! the `auto` pick's table (`gpu_auto_pick`, README.md#gpu-key): Metal first; then the home the environment spells where its
//! witness answers; then Vulkan wherever a Vulkan device answers (the fully served home); then the CUDA home; else off. The
//! probe under the environment's CUDA ask (DASLLAMA_CUDA=1 on a card) lands `cuda`
[test(description = "the auto GPU pick chooses metal, the environment's home, vulkan, cuda or off in that order")]
def test_gpu_auto_pick(t : T?) {
    t |> run("the auto pick: metal, the environment's home, vulkan, cuda, off") @(t : T?) {
        t |> equal(gpu_auto_pick(true, true, true, "vulkan"), "metal", "Metal wins over both discrete homes")
        t |> equal(gpu_auto_pick(true, false, false, "vulkan"), "metal", "Metal alone")
        t |> equal(gpu_auto_pick(false, true, true, "vulkan"), "vulkan", "both discrete homes answer: Vulkan, the fully served home")
        t |> equal(gpu_auto_pick(false, true, true, "cuda"), "cuda", "both answer and the environment spells cuda: the CUDA home")
        t |> equal(gpu_auto_pick(false, true, false, "cuda"), "vulkan", "the environment spells cuda but no CUDA device: Vulkan")
        t |> equal(gpu_auto_pick(false, false, true, "vulkan"), "cuda", "the CUDA home alone")
        t |> equal(gpu_auto_pick(false, false, false, "vulkan"), "off", "no backend: off")
        if (gpu_home() == "cuda" && kernel_backend_available("cuda") && !metal_device_available() && !gpu_env_master_off()) {
            t |> equal(detected_gpu(), "cuda", "the environment's CUDA ask on a card: the probe lands cuda")
        } else {
            to_log(LOG_INFO, "test_gpu_auto_pick: the probe's CUDA arm needs DASLLAMA_CUDA=1 on a card (home {gpu_home()}, metal {metal_device_available()}, cuda {kernel_backend_available("cuda")})\n")
        }
    }
}

[test(description = "the exact lane takes the CPU home over an automatic GPU pick, and a GPU home the user named is still asked")]
def test_exact_takes_cpu_home(t : T?) {
    t |> run("--exact under no --gpu and under --gpu auto takes the CPU home; a named home, off, or a legacy --metal does not") @(t : T?) {
        t |> success(exact_takes_cpu_home(true, GpuKnobs()), "no --gpu: the pick is automatic")
        t |> success(exact_takes_cpu_home(true, GpuKnobs(gpu = "auto")), "--gpu auto")
        t |> success(exact_takes_cpu_home(true, GpuKnobs(gpu = "AUTO", metal = "required")), "--gpu auto wins over a legacy --metal")
        for (named in ["metal", "metal-required", "vulkan", "cuda", "off"]) {
            t |> success(!exact_takes_cpu_home(true, GpuKnobs(gpu = named)), "--gpu {named} is the user's ask")
        }
        t |> success(!exact_takes_cpu_home(true, GpuKnobs(metal = "required")), "a legacy --metal with no --gpu is the user's ask")
        t |> success(!exact_takes_cpu_home(false, GpuKnobs()), "no --exact: nothing to step aside for")
    }
}

[test(description = "a GPU home serves where the pick names a discrete home or the Metal mode is on; with neither every model is the CPU home's")]
def test_gpu_home_picked(t : T?) {
    t |> run("a discrete home or the Metal mode is a GPU home; gpu = off and a box with no GPU are the CPU home") @(t : T?) {
        for (gpu in ["vulkan", "cuda"]) {
            t |> success(gpu_home_picked(gpu, MetalMode.off), "gpu = {gpu}")
        }
        t |> success(gpu_home_picked("metal", MetalMode.required), "gpu = metal, its mode on")
        t |> success(gpu_home_picked("", MetalMode.required), "a legacy --metal required with no gpu key")
        t |> success(!gpu_home_picked("", MetalMode.off), "gpu = off, or a box with no GPU: the CPU home")
        t |> success(!gpu_home_picked("metal", MetalMode.off), "a Metal pick whose mode resolved off serves no GPU home")
    }
}

[test(description = "the CPU home is taken for gpu = off, named or the automatic pick's on a box with no GPU; a named home, an automatic pick that found one, and a legacy --metal with no gpu key are not")]
def test_takes_cpu_home(t : T?) {
    t |> run("off takes the CPU home; a GPU home, or the legacy path's empty pick, does not") @(t : T?) {
        t |> success(takes_cpu_home(effective_gpu(GpuKnobs(gpu = "off"))), "gpu = off")
        t |> success(takes_cpu_home("off"), "the automatic pick on a box with no GPU answers off")
        for (home in ["metal", "metal-required", "vulkan", "cuda"]) {
            t |> success(!takes_cpu_home(home), "{home}: named, or the automatic pick's on a box that has it")
        }
        t |> equal(effective_gpu(GpuKnobs(metal = "off")), "", "a legacy --metal with no gpu key resolves to no pick")
        t |> success(!takes_cpu_home(effective_gpu(GpuKnobs(metal = "off"))), "and leaves the environment to decide")
        let picked = effective_gpu(GpuKnobs())
        t |> equal(takes_cpu_home(picked), picked == "off", "the automatic pick on this box ({picked})")
    }
}

[test(description = "a family serves on the home the start picked: a discrete card, Metal where its mode is on, else the CPU, a legacy --metal=off with no gpu key included")]
def test_family_home(t : T?) {
    t |> equal([for (gpu, mode in ["cuda", "vulkan", "metal", "metal-required", "", "off", ""],
                                  [MetalMode.off, MetalMode.off, MetalMode.required, MetalMode.required, MetalMode.required, MetalMode.off, MetalMode.off]); family_home(gpu, mode)],
        ["cuda", "vulkan", "metal", "metal", "metal", "cpu", "cpu"])
}

[test(description = "a roster entry that asks backend = gpu is refused, naming it and why, on a start that serves on the CPU home, and passes on one with a GPU home")]
def test_roster_gpu_refusal(t : T?) {
    t |> run("backend = gpu with no GPU home is refused by name; cpu and auto entries, or a GPU home, are not") @(t : T?) {
        var inscope entries <- [ModelEntry(name = "chat", path = "a.gguf"), ModelEntry(path = "/m/b.gguf", backend = "gpu")]
        let refusal = roster_gpu_refusal(entries, "gpu = off")
        t |> success(find(refusal, "'b.gguf' asks backend = \"gpu\"") >= 0 && find(refusal, "gpu = off") >= 0, refusal)
        t |> equal(roster_gpu_refusal(entries, ""), "", "a start with a GPU home serves the gpu entry")
        entries[1].backend = "cpu"
        t |> equal(roster_gpu_refusal(entries, "gpu = off"), "", "cpu and auto entries serve on the CPU home")
    }
}

[test(description = "a started server refuses a stray argument with exit 1, the refusal and its help, and a backend = gpu entry under gpu = off with exit 2, before any model opens", timeout = 1200)]
def test_server_start_refusals(t : T?) {
    if (!jit_enabled()) {
        t |> skip("interpreted (the spawned server runs under the JIT)")
        return
    }
    var out = ""
    let stray = spawned_boot_exit(["--port", "18238", "--gpu metal"], "streams = 1\n", out)
    t |> equal(stray, 1, "a stray argument exits 1: {tail_of(out)}")
    t |> success(find(out, "unknown argument '--gpu metal'") >= 0 && find(out, "--show-help") >= 0, "naming it, with the help: {tail_of(out)}")
    out = ""
    let gpu = spawned_boot_exit(["--port", "18239", "--gpu", "off"], "[[models]]\nname = \"g\"\npath = \"/no/such/model.gguf\"\nbackend = \"gpu\"\n", out)
    t |> equal(gpu, 2, "a gpu entry under gpu = off exits 2: {tail_of(out)}")
    t |> success(find(out, "'g' asks backend = \"gpu\"") >= 0 && find(out, "(gpu = off)") >= 0, "naming the entry and why: {tail_of(out)}")
}

[test(description = "the server refuses an argument no flag of it claims, naming it, and passes declared flags and their values")]
def test_server_unknown_argument(t : T?) {
    t |> run("a flag and its value in one argument, or a flag the server does not have, is refused by name") @(t : T?) {
        for (stray in ["--gpu metal", "--frobnicate", "--asr-lane=q8"]) {
            let refusal = server_unknown_argument(["--port", "8080", stray])
            t |> success(find(refusal, "unknown argument '{stray}'") >= 0, "{stray}: {refusal}")
        }
        t |> equal(server_unknown_argument(["--gpu", "metal", "-m", "x.gguf", "--ctx=4096", "--flat", "--tts", "a.gguf", "--tts", "b.gguf"]), "",
            "declared flags in both spellings, a repeated one, and their values")
    }
}

[test(description = "a flag the process was given reads present and one it was not given reads absent")]
def test_cli_has_flag(t : T?) {
    t |> run("a flag this process was given reads present, one it was not given reads absent") @(t : T?) {
        var given = ""
        var args <- get_user_args()
        for (a in args) {
            if (empty(given) && a |> starts_with("--") && find(a, "=") < 0) {
                given = a
            }
        }
        delete args
        if (empty(given)) {
            t |> skip("the test process was given no -- flag")
            return
        }
        t |> success(cli_has_flag(given), "{given} is present")
        t |> success(!cli_has_flag("{given}-never-given"), "{given}-never-given is absent")
    }
}

[test(description = "the acceptance a process starts with is rejection sampling")]
def test_mtp_accept_default(t : T?) {
    t |> run("the acceptance a process starts with is rejection sampling - the lossless walk over the head's whole distribution; this file never sets it") @(t : T?) {
        t |> equal(int(get_mtp_accept()), int(MtpAccept.rejection), "the default acceptance ({get_mtp_accept()})")
    }
}

[test(description = "an mtp key set by TOML or flag pins 0 or 1, unset is -1, and the unset default resolves on only where the catalog row lists the GPU")]
def test_mtp_setting_tri_state(t : T?) {
    t |> run("a key the TOML or --mtp set pins 0 / 1; unset is -1 and each slot decides") @(t : T?) {
        t |> equal(mtp_setting(true, true), 1, "mtp = true")
        t |> equal(mtp_setting(true, false), 0, "mtp = false")
        t |> equal(mtp_setting(false, false), -1, "unset: the slot decides")
        t |> equal(mtp_setting(false, true), -1, "an unsourced true is still unset")
    }
    t |> run("the unset default resolves on for one stream on a GPU the model's catalog row lists, off otherwise") @(t : T?) {
        t |> success(mtp_default_resolved(1, "metal", "", "metal"), "one stream on Metal, the row lists metal")
        t |> success(mtp_default_resolved(1, "metal-required", "", "metal") && mtp_default_resolved(1, "vulkan", "", "vulkan"), "one stream on required Metal; one on a Vulkan device whose row lists vulkan")
        t |> success(mtp_default_resolved(1, "vulkan", "", "metal, vulkan"), "a row listing both platforms")
        t |> success(mtp_default_resolved(1, "", "required", "metal"), "one stream on the legacy --metal required")
        t |> success(!mtp_default_resolved(1, "metal", ""), "one stream on Metal, no catalog row: plain")
        t |> success(!mtp_default_resolved(1, "metal", "", "vulkan"), "one stream on Metal, the row lists vulkan alone: plain")
        t |> success(!mtp_default_resolved(1, "vulkan", "", "metal"), "one stream on a Vulkan device, the row lists metal alone: plain")
        t |> success(!mtp_default_resolved(1, "", "", "metal"), "one stream, no device")
        t |> success(!mtp_default_resolved(1, "off", "required", "metal"), "one stream on the CPU, whatever --metal says")
        t |> success(!mtp_default_resolved(4, "metal", "", "metal"), "four streams on Metal")
        t |> success(!mtp_default_resolved(4, "vulkan", "", "vulkan"), "four streams on a Vulkan device")
    }
    t |> run("an unset chunk resolves to one window where a GPU prefills, the short chunk on the CPU") @(t : T?) {
        t |> equal(chunk_default_resolved("metal", ""), 4096, "Metal: a whole window")
        t |> equal(chunk_default_resolved("vulkan", ""), 4096, "a Vulkan device: the wide window")
        t |> equal(chunk_default_resolved("", "required"), 4096, "the legacy --metal required")
        t |> equal(chunk_default_resolved("", ""), 64, "no device")
        t |> equal(chunk_default_resolved("off", "required"), 64, "the CPU, whatever --metal says")
    }
    t |> run("a slot's default chunk reads its own arm outcome, not the box's GPU tier") @(t : T?) {
        t |> success(prefills_on_gpu(true, "cpu"), "the Metal flavor - its tier word reads cpu")
        t |> success(prefills_on_gpu(false, "gpu:resident"), "the whole model resident on a Vulkan device")
        t |> success(!prefills_on_gpu(false, "cpu"), "a CPU slot beside another slot's armed model")
    }
}

[test(description = "an unset prefill chunk resolves from the slot's own arm outcome, not from the box's GPU tier")]
def test_slot_chunk_defaults(t : T?) {
    t |> run("a slot's chunk defaults read its own arm outcome: the CPU's short chunk and one-window idle chunk, a GPU's one-window chunk and the idle floor, the resident driver's idle chunk at its prompt window or wider") @(t : T?) {
        let cpu = slot_chunk_defaults(false, "cpu")
        t |> equal(cpu.chunk, 64l, "a CPU slot's chunk is the short one")
        t |> equal(cpu.idle, DEFAULT_CHUNK_TOKENS, "a CPU slot's idle chunk is one window")
        let metal = slot_chunk_defaults(true, "cpu")
        t |> equal(metal.chunk, METAL_IDLE_CHUNK_TOKENS, "the Metal flavor's chunk is its whole 4096-row window, a stream decoding or none")
        t |> equal(metal.idle, METAL_IDLE_CHUNK_TOKENS, "the Metal flavor's idle chunk is its 4096-row window")
        let resident = slot_chunk_defaults(false, "gpu:resident")
        t |> equal(resident.chunk, GPU_CHUNK_TOKENS, "the resident driver's chunk is the wide window")
        t |> success(resident.idle >= GPU_IDLE_CHUNK_TOKENS, "the resident driver's idle chunk is the floor or the driver's wider prompt window ({resident.idle})")
    }
}

[test(description = "a slot arms on one stream decoding on a listed GPU, and the ASR dispatch and Metal modes resolve from the slots")]
def test_slot_arm_rules(t : T?) {
    t |> run("a slot arms on one stream whose decode runs on a GPU the model's row lists") @(t : T?) {
        t |> success(mtp_auto_arms(1l, true, "cpu", "metal"), "the Metal flavor - its tier word reads cpu")
        t |> success(mtp_auto_arms(1l, false, "gpu:resident", "vulkan"), "the whole-model driver on a Vulkan device - the experts on the card or summed on the host alike, the round wins at the NextN depth on both")
        t |> success(!mtp_auto_arms(1l, true, "cpu") && !mtp_auto_arms(1l, false, "gpu:resident", "metal"), "a row listing no platform, or Metal alone on a Vulkan device: plain")
        t |> success(!mtp_auto_arms(1l, false, "cpu", "metal, vulkan"), "the CPU")
        t |> success(!mtp_auto_arms(4l, true, "cpu", "metal") && !mtp_auto_arms(4l, false, "gpu:resident", "vulkan"), "four streams on Metal or on a Vulkan device")
    }
    t |> run("an unset ASR dispatch joins the team when every LLM slot decodes on a GPU") @(t : T?) {
        t |> success(decodes_on_gpu(true, "cpu"), "the Metal flavor - its tier word reads cpu")
        t |> success(decodes_on_gpu(false, "gpu:resident"), "the whole model resident on a Vulkan device")
        t |> success(!decodes_on_gpu(false, "gpu:resident", true), "... but not where its routed experts sum on the host")
        t |> success(!decodes_on_gpu(false, "cpu"), "the CPU")
        t |> success(asr_auto_team(1, 1), "one slot, on a GPU")
        t |> success(asr_auto_team(2, 2), "two slots, both on a GPU")
        t |> success(!asr_auto_team(2, 1), "one slot of two decodes on the CPU: the team is its")
        t |> success(!asr_auto_team(1, 0), "one slot on the CPU")
        t |> success(asr_auto_team(0, 0), "a speech-only server: nothing else publishes to the team")
    }
    t |> run("the dispatch mode decides which speech workers publish to the team") @(t : T?) {
        let hybrid_gpu = speech_team_dispatch(true, -1, 1, 1)
        t |> success(hybrid_gpu.asr && !hybrid_gpu.tts, "hybrid, every slot on a GPU: ASR on the team, TTS inline")
        let hybrid_cpu = speech_team_dispatch(true, -1, 1, 0)
        t |> success(!hybrid_cpu.asr && !hybrid_cpu.tts, "hybrid beside a CPU slot: both inline")
        let team = speech_team_dispatch(true, 1, 1, 0)
        t |> success(team.asr && team.tts, "team: both publish, whatever the slots decode on")
        let asr_inline = speech_team_dispatch(true, 0, 1, 1)
        t |> success(!asr_inline.asr && !asr_inline.tts, "ASR pinned inline beside GPU slots")
        let inline_mode = speech_team_dispatch(false, 1, 1, 1)
        t |> success(!inline_mode.asr && !inline_mode.tts, "inline: nobody publishes")
    }
    t |> run("the Metal mode: the --gpu pick when there is one, else the legacy --metal mode") @(t : T?) {
        t |> success(resolved_metal_mode(MetalMode.required, "vulkan") == MetalMode.off, "a --gpu pick wins over --metal")
        t |> success(resolved_metal_mode(MetalMode.required, "off") == MetalMode.off, "gpu = off keeps Metal out")
        t |> success(resolved_metal_mode(MetalMode.off, "metal") == MetalMode.required, "gpu = metal")
        t |> success(resolved_metal_mode(MetalMode.off, "metal-required") == MetalMode.required, "gpu = metal-required")
        t |> success(resolved_metal_mode(MetalMode.required, "") == MetalMode.required, "no --gpu pick: the legacy mode stands")
    }
    t |> run("a --metal spelling names its mode in any case, and an unknown one names none") @(t : T?) {
        t |> success(metal_mode_of("Required").mode == MetalMode.required && metal_mode_of("Required").known)
        t |> success(metal_mode_of("auto").mode == MetalMode.off && !metal_mode_of("when_available").known, "no mode falls back: auto names none")
        t |> success(metal_mode_of("").mode == MetalMode.off && metal_mode_of("").known && metal_mode_of("off").known)
        t |> success(metal_mode_of("fast").mode == MetalMode.off && !metal_mode_of("fast").known)
    }
}

def private room_of_a_megabyte(row_bytes : int64) : int64 => 1000000l / row_bytes

//! The context clamp a blob-only model gets: its `seq_len` cut to the rows the device's KV room holds, a planar model and a
//! context under the room left alone.
[test(description = "a blob-only model is cut to the rows the device has room for, while a planar model or a context already under the room keeps its length")]
def test_ctx_clamp_to_device_room(t : T?) {
    var m = Model()
    m.config.n_layers = 3l
    m.config.head_size = 128l
    m.config.n_kv_heads = 2l
    m.kv_src <- [0l, 1l, 2l]
    let prior = gpu_kv_room_hook()
    set_gpu_kv_room_hook(@@room_of_a_megabyte)   // f16 K and V over three layers of 256: 3072 bytes a row, 325 rows in the megabyte
    m.config.seq_len = 1000l
    clamp_ctx_to_device_room(m, "planar", KVDtype.f16)
    t |> equal(1000l, m.config.seq_len, "a planar model keeps its context: it falls to the CPU stack")
    m.metal_blob = true
    clamp_ctx_to_device_room(m, "blob", KVDtype.f16)
    t |> equal(325l, m.config.seq_len, "a blob-only model is cut to the device's rows")
    clamp_ctx_to_device_room(m, "blob", KVDtype.f16)
    t |> equal(325l, m.config.seq_len, "a context already under the room stands")
    set_gpu_kv_room_hook(prior)
    delete m
}

//! The interface the front binds: unset reads loopback (this machine alone), a configured one stands as given.
[test(description = "an unset bind host binds loopback and a configured host binds as given")]
def test_bind_host_defaults_to_loopback(t : T?) {
    t |> equal("127.0.0.1", DEFAULT_BIND_HOST, "the default is loopback")
    t |> equal(DEFAULT_BIND_HOST, bind_host(""), "an unset host binds loopback")
    t |> equal("0.0.0.0", bind_host("0.0.0.0"), "a configured host binds as given")
    t |> equal("192.168.1.20", bind_host("192.168.1.20"), "... whatever address it names")
}

[test(description = "--quant fp32 and f32 serve the fp32 mode, q8 and the file spellings serve q8, and q4 is no spelling the server knows")]
def test_quant_spellings(t : T?) {
    t |> success(pick_quant("fp32") == QuantMode.fp32 && pick_quant("F32") == QuantMode.fp32, "fp32 in either spelling")
    t |> success(pick_quant("q8") == QuantMode.q8 && pick_quant("q4_0") == QuantMode.q8, "q8 and a file spelling serve q8")
    t |> success(quant_spelling_known("q4_0") && quant_spelling_known("q4_k_m"), "the file spellings are known")
    t |> success(!quant_spelling_known("q4"), "q4 names no serving mode")
}

//! The K/V codec a slot runs on, which the live-load clamp reads too: a slot that asked for none inherits the server default
//! (never SlotOpts' f16 seed), one that asked keeps its own.
[test(description = "a slot that asked for no K/V codec inherits the server default and one that asked keeps its own")]
def test_slot_kv_dtype(t : T?) {
    let plain = SlotOpts()
    t |> success(slot_kv_dtype(plain) == sched_default_kv_dtype(), "an unset slot inherits the server default")
    let asked = SlotOpts(kv_dtype = KVDtype.q8_0, kv_dtype_set = true)
    t |> success(slot_kv_dtype(asked) == KVDtype.q8_0, "a slot that asked keeps its own codec")
    let seeded = SlotOpts(kv_dtype = KVDtype.q8_0)   // the seed alone, not asked: the server default still rules
    t |> success(slot_kv_dtype(seeded) == sched_default_kv_dtype(), "a codec written without the ask is the seed, not a choice")
}

//! An [[asr]] / [[tts]] roster in the config: every table is a served model in file order, the flat keys read as the
//! first one, and a one-path `asr` / `tts` key is a roster of one.
[test(description = "the TOML [[asr]] and [[tts]] tables are rosters whose first entry is the default and a flag overrides a non-authoritative config")]
def test_speech_roster_from_toml(t : T?) {
    let path = "_test_speech_roster.toml"
    t |> run("the tables are the roster, the first is the default") @(t : T?) {
        fopen(path, "wb") $(f) {
            f |> fwrite("tts = \"k.gguf\"\ntts_lane = \"f32\"\n\n[[asr]]\npath = \"a.gguf\"\nmmproj = \"mm.gguf\"\nworkers = 2\n\n[[asr]]\nid = \"big\"\npath = \"b.gguf\"\n\n[[asr]]\nid = \"lost\"\n")
        }
        var cfg = ServerArgs(config = path)
        t |> success(apply_config(cfg), "the config reads")
        t |> equal(cfg.asr, "a.gguf", "the flat key reads as the first table")
        t |> equal(cfg.mmproj, "mm.gguf")
        t |> equal(cfg.asr_workers, 2)
        t |> equal(cfg.tts, "k.gguf", "a one-path key stays a path")
        var asr <- speech_roster_ids(false)
        t |> success(length(asr) == 2 && asr[0] == "a.gguf" && asr[1] == "big", "a table with no path is skipped: {asr}")
        delete asr
    }
    t |> run("the [[tts]] tables are a roster too, and a flag overrides the first table of a config that is not authoritative") @(t : T?) {
        fopen(path, "wb") $(f) {
            f |> fwrite("[[asr]]\npath = \"a.gguf\"\nworkers = 2\n\n[[tts]]\npath = \"k.gguf\"\nlane = \"f32\"\n\n[[tts]]\nid = \"second\"\npath = \"p.gguf\"\n")
        }
        var cfg = ServerArgs(config = path, asr_workers = 4)
        set_cli_source("asr_workers", true)
        t |> success(apply_config(cfg), "the config reads")
        set_cli_source("asr_workers", false)
        t |> equal(cfg.asr_workers, 4, "--asr-workers is the first ASR table's, over the table's own 2")
        t |> equal(cfg.tts, "k.gguf")
        t |> equal(cfg.tts_lane, "f32", "a flag not given leaves the first table's lane")
        var tts <- speech_roster_ids(true)
        t |> success(length(tts) == 2 && tts[0] == "k.gguf" && tts[1] == "second", "both TTS tables, in file order: {tts}")
        delete tts
        fopen(path, "wb") $(f) {
            f |> fwrite("authoritative = true\n\n[[asr]]\npath = \"a.gguf\"\nworkers = 2\n")
        }
        var saved = ServerArgs(config = path, asr_workers = 4)
        set_cli_source("asr_workers", true)
        t |> success(apply_config(saved), "the authoritative config reads")
        set_cli_source("asr_workers", false)
        t |> equal(saved.asr_workers, 2, "an authoritative config wins over the flag")
    }
    remove(path)
}

//! A string config key's precedence against its flag: with no flag the key is the arm, a flag wins over a config that is
//! not authoritative, an authoritative config wins over the flag. `flag` sets the field as the command line would, `read`
//! reads it back.
def private string_key_precedence(t : T?; key : string; flag : block<(var a : ServerArgs) : void>; read : block<(a : ServerArgs) : string>) {
    let path = path_join(test_temp_dir(), "{key}.toml")
    t |> success(fwrite(path, "{key} = \"toml.gguf\"\n"), "wrote the config")
    var plain = ServerArgs(config = path)
    t |> success(apply_config(plain), "the config reads")
    t |> equal(invoke(read, plain), "toml.gguf", "no flag: the key is the arm")
    var flagged = ServerArgs(config = path)
    invoke(flag, flagged)
    set_cli_source(key, true)
    t |> success(apply_config(flagged), "the config reads")
    set_cli_source(key, false)
    t |> equal(invoke(read, flagged), "cli.gguf", "the flag wins over a config that is not authoritative")
    t |> success(fwrite(path, "authoritative = true\n{key} = \"toml.gguf\"\n"), "wrote the authoritative config")
    var saved = ServerArgs(config = path)
    invoke(flag, saved)
    set_cli_source(key, true)
    t |> success(apply_config(saved), "the authoritative config reads")
    set_cli_source(key, false)
    t |> equal(invoke(read, saved), "toml.gguf", "an authoritative config wins over the flag")
    remove(path)
}

//! The block drafter's two spellings: `--drafter` on the command line and `drafter` in the config, and a roster entry's own
//! path reaching its slot's options.
[test(description = "--drafter and --draft-confidence parse onto the server arguments (the cut 0 with no flag), the drafter's config key lands with no flag and under a flag only when the config is authoritative, a roster entry's drafter reaches its slot options, a slot that names a drafter or asks mtp off loads with no NextN head, and both keys read back on the config surface")]
def test_drafter_flag_and_key(t : T?) {
    t |> run("--drafter parses onto the server's arguments") @(t : T?) {
        let r <- parse_args(type<ServerArgs>, ["--drafter", "df.gguf", "--audio-mmproj", "au.gguf"])
        t |> success(r |> is_ok, "the flags parse")
        if (r |> is_ok) {
            let cfg = r |> unwrap
            t |> equal(cfg.drafter, "df.gguf")
            t |> equal(cfg.audio_mmproj, "au.gguf", "and stays apart from the tower flag")
            t |> equal(cfg.draft_confidence, 0.0, "with no --draft-confidence the server sets no cut: a trunk runs its own default")
        }
    }
    t |> run("--draft-confidence parses onto the server's arguments") @(t : T?) {
        let r <- parse_args(type<ServerArgs>, ["--drafter", "df.gguf", "--draft-confidence", "0.5"])
        t |> success(r |> is_ok, "the flags parse")
        if (r |> is_ok) {
            let cfg = r |> unwrap
            t |> equal(cfg.draft_confidence, 0.5)
        }
    }
    t |> run("the config's drafter lands, under a flag only when the config is authoritative") @(t : T?) {
        string_key_precedence(t, "drafter", $(var a : ServerArgs) {
            a.drafter = "cli.gguf"
        }, $(a : ServerArgs) => a.drafter)
    }
    t |> run("a roster entry's drafter reaches its slot options, an entry without one carries none") @(t : T?) {
        t |> equal(boot_slot_opts(ModelEntry(path = "m.gguf", drafter = "df.gguf")).drafter, "df.gguf")
        t |> equal(boot_slot_opts(ModelEntry(path = "m.gguf")).drafter, "", "no key: no drafter (the control)")
    }
    t |> run("a slot's boot drafter is its entry's, else the flag's on the default model alone") @(t : T?) {
        t |> equal(boot_slot_drafter(ModelEntry(path = "m.gguf", drafter = "df.gguf"), true, "cli.gguf"), "df.gguf", "the entry's own wins")
        t |> equal(boot_slot_drafter(ModelEntry(path = "m.gguf"), true, "cli.gguf"), "cli.gguf", "the default model takes the flag's")
        t |> equal(boot_slot_drafter(ModelEntry(path = "m.gguf"), false, "cli.gguf"), "", "another model takes none")
        t |> equal([for (own, is_default in ["df.gguf", "", "", "none"], [true, true, false, true]); family_drafter(ModelEntry(path = "m.gguf", drafter = own), is_default, "cli.gguf")],
            ["df.gguf", "cli.gguf", "", ""], "a family is handed the same ones")
    }
    t |> run("a slot's load takes the NextN head unless its mtp ask is off or it names a block drafter") @(t : T?) {
        t |> success(slot_takes_head(-1, "") && slot_takes_head(1, ""), "unset or on, no drafter: the head rides the load")
        t |> success(!slot_takes_head(0, ""), "mtp = 0 leaves the head out")
        t |> success(!slot_takes_head(-1, "df.gguf") && !slot_takes_head(1, "df.gguf"), "a block drafter is the slot's speculator: no head beside it")
        t |> success(!slot_takes_head(0, "df.gguf"), "nor under mtp = 0")
    }
    t |> run("with no drafter named a slot takes its model folder's own dflash2; `none` takes none") @(t : T?) {
        let pack = path_join(test_temp_dir(), "drafter_pack")
        let own = path_join(pack, "dflash2")
        mkdir(pack)
        mkdir(own)
        t |> success(fwrite(path_join(pack, "config.json"), "\{\}") && fwrite(path_join(own, "config.json"), "\{\}"), "wrote a model folder holding a drafter folder")
        t |> equal(boot_slot_drafter(ModelEntry(path = pack), true, ""), own, "the folder's own drafter")
        t |> equal(family_drafter(ModelEntry(path = pack), true, ""), "", "a family is handed none")
        t |> equal([for (flag in ["", "none", "cli.gguf"]); empty(engine_setting(ModelEntry(path = pack), true, "metal", ServerArgs(drafter = flag)))], [false, true, true], "so with none named the folder stays on the engine")
        t |> equal(boot_slot_drafter(ModelEntry(path = pack), false, "cli.gguf"), own, "... on a model the flag does not reach too")
        t |> equal(boot_slot_drafter(ModelEntry(path = pack), true, "cli.gguf"), "cli.gguf", "a named drafter wins")
        t |> equal(boot_slot_drafter(ModelEntry(path = pack), true, "none"), "", "`none` on the flag takes none")
        t |> equal(boot_slot_drafter(ModelEntry(path = pack, drafter = "none"), true, "cli.gguf"), "", "`none` on the entry takes none, over the flag")
        remove(path_join(own, "config.json"))
        t |> equal(boot_slot_drafter(ModelEntry(path = pack), true, ""), "", "control: a dflash2 folder with no config.json is no drafter")
        rmdir(own)
        remove(path_join(pack, "config.json"))
        rmdir(pack)
    }
    t |> run("a [[models]] table's drafter key and the flat key both read back on the config surface") @(t : T?) {
        let path = path_join(test_temp_dir(), "drafter_roster.toml")
        t |> success(fwrite(path, "drafter = \"flat.gguf\"\n\n[[models]]\npath = \"a.gguf\"\ndrafter = \"df.gguf\"\n\n[[models]]\npath = \"b.gguf\"\n"), "wrote the roster")
        var cfg = ServerArgs(config = path)
        t |> success(apply_config(cfg), "the roster reads")
        var err = ""
        var js = read_json(build_config_surface(cfg, ""), err)
        t |> equal(js?["config"]?["drafter"] ?? "", "flat.gguf", "the flat key is on the surface")
        t |> equal(js?["sources"]?["drafter"] ?? "", "toml", "its source is the config")
        t |> equal(js?["models"]?[0]?["drafter"] ?? "?", "df.gguf", "the first entry carries its own drafter")
        t |> equal(js?["models"]?[1]?["drafter"] ?? "?", "", "an entry with no key carries none (the control)")
        unsafe {
            delete js
        }
        remove(path)
    }
}

[test(description = "a config that still carries the retired `lcpp_bin` key reads, the key beside it lands, and the config surface names no `lcpp_bin`")]
def test_retired_lcpp_bin_key(t : T?) {
    let path = path_join(test_temp_dir(), "retired_key.toml")
    t |> success(fwrite(path, "lcpp_bin = \"/opt/reference/bench\"\nmodels_dir = \"m\"\n"), "wrote the config")
    var cfg = ServerArgs(config = path)
    t |> success(apply_config(cfg), "a config with the retired key reads")
    var err = ""
    var js = read_json(build_config_surface(cfg, ""), err)
    t |> equal(js?["config"]?["models_dir"] ?? "", "m", "the key beside it lands")
    t |> equal(js?["sources"]?["models_dir"] ?? "", "toml", "... from the config")
    t |> success(!key_exists(js?["config"], "lcpp_bin"), "the surface carries no lcpp_bin")
    t |> success(!key_exists(js?["sources"], "lcpp_bin"), "... and no source for it")
    t |> success(key_exists(js?["config"], "models_dir"), "control: a served key is found")
    unsafe {
        delete js
    }
    remove(path)
}

//! The audio tower's two spellings: `--audio-mmproj` on the command line and `audio_mmproj` in the config, the flag
//! winning over a config that is not authoritative.
[test(description = "--audio-mmproj parses onto the server arguments and the config key lands only when the config is authoritative")]
def test_audio_mmproj_flag_and_key(t : T?) {
    t |> run("--audio-mmproj parses onto the server's arguments") @(t : T?) {
        let r <- parse_args(type<ServerArgs>, ["--audio-mmproj", "au.gguf", "--image-mmproj", "v.gguf"])
        t |> success(r |> is_ok, "the flags parse")
        if (r |> is_ok) {
            let cfg = r |> unwrap
            t |> equal(cfg.audio_mmproj, "au.gguf")
            t |> equal(cfg.image_mmproj, "v.gguf", "and stays apart from the vision flag")
        }
    }
    t |> run("the config's audio_mmproj lands, under a flag only when the config is authoritative") @(t : T?) {
        string_key_precedence(t, "audio_mmproj", $(var a : ServerArgs) {
            a.audio_mmproj = "cli.gguf"
        }, $(a : ServerArgs) => a.audio_mmproj)
    }
}

[test(description = "each flag a family's model alone reads marks the config key of its own name as the command line's, and no other")]
def test_family_flags_mark_their_keys(t : T?) {
    for (named in FAMILY_KEYS) {
        let flag = "--{replace(named, "_", "-")}"
        t |> equal(server_unknown_argument([flag]), "", "the server has {flag}")
        mark_family_sources([flag])
        var err = ""
        var js = read_json(build_config_surface(ServerArgs(), ""), err)
        for (key in FAMILY_KEYS) {
            t |> equal(js?["sources"]?[key] ?? "", key == named ? "cli" : "default", "{key} after {flag}")
        }
        unsafe {
            delete js
        }
        set_cli_source(named, false)
    }
}

//! The `translate` key and flag: the flag's comma list and the config's string or array of paths read as one spec, its
//! row and source on the /config surface, and a boot with a present translation model alone is a serving one.
[test(description = "--translate is the config surface's translate row, takes one path or an array, and a present model file makes a serving boot")]
def test_translate_key_and_flag(t : T?) {
    let path = path_join(test_temp_dir(), "translate.toml")
    t |> run("--translate is the config surface's translate row, sourced cli") @(t : T?) {
        let r <- parse_args(type<ServerArgs>, ["--translate", "a.bin, b.gguf"])
        t |> success(r |> is_ok, "the flag parses")
        if (r |> is_ok) {
            let cfg = r |> unwrap
            mark_cli_sources(cfg)
            let surface = build_config_surface(cfg, "")
            set_cli_source("translate", false)
            var err = ""
            var js = read_json(surface, err)
            t |> equal(js?["config"]?["translate"] ?? "", "a.bin, b.gguf", "the spec as given: {surface}")
            t |> equal(js?["sources"]?["translate"] ?? "", "cli", "sourced from the command line")
            unsafe {
                delete js
            }
        }
    }
    t |> run("the config key takes a string or an array of paths, and a flag wins over a config that is not authoritative") @(t : T?) {
        t |> success(fwrite(path, "translate = \"x.bin, y.gguf\"\n"), "wrote the string form")
        var plain = ServerArgs(config = path)
        t |> success(apply_config(plain), "the string form reads")
        t |> equal(plain.translate, "x.bin, y.gguf", "the string is the spec")
        t |> success(fwrite(path, "translate = [\"x.bin\", \"y.gguf\"]\n"), "wrote the array form")
        var listed = ServerArgs(config = path)
        t |> success(apply_config(listed), "the array form reads")
        t |> equal(listed.translate, "x.bin,y.gguf", "the array joins into the comma spec")
        var inscope paths <- translate_paths(listed.translate)
        t |> success(length(paths) == 2 && paths[0] == "x.bin" && paths[1] == "y.gguf", "and splits back into its paths: {paths}")
        var err = ""
        var js = read_json(build_config_surface(listed, ""), err)
        t |> equal(js?["sources"]?["translate"] ?? "", "toml", "the array's source is the config")
        unsafe {
            delete js
        }
        var flagged = ServerArgs(config = path, translate = "cli.bin")
        set_cli_source("translate", true)
        t |> success(apply_config(flagged), "the array form reads under a flag")
        set_cli_source("translate", false)
        t |> equal(flagged.translate, "cli.bin", "the flag wins over a config that is not authoritative")
        t |> success(fwrite(path, "authoritative = true\ntranslate = [\"x.bin\"]\n"), "wrote the authoritative config")
        var saved = ServerArgs(config = path, translate = "cli.bin")
        set_cli_source("translate", true)
        t |> success(apply_config(saved), "the authoritative config reads")
        set_cli_source("translate", false)
        t |> equal(saved.translate, "x.bin", "an authoritative config wins over the flag")
    }
    t |> run("a translation model whose file is present makes a serving boot, a missing one does not") @(t : T?) {
        let model = path_join(test_temp_dir(), "model.ruen.intgemm.alphas.bin")
        t |> success(fwrite(model, "x"), "planted the model file")
        t |> success(any_speech_present(ServerArgs(translate = "{model}")), "a present file serves")
        t |> success(!any_speech_present(ServerArgs(translate = "{model}.missing")), "a missing file does not")
        remove(model)
    }
    remove(path)
}

//! The roster a kind's flags make: the flat key's model first, with its own keys, then every other path named; a
//! repeated flag's first value is the default, whatever clargs kept.
[test(description = "one flag is a roster of one, several keep their order and a config's flat key takes no flag's paths")]
def test_roster_from_flags(t : T?) {
    t |> run("one flag is a roster of one, several keep their order, and a config's flat key takes no flag's paths") @(t : T?) {
        var none : array<string>
        var one <- ["a.gguf"]
        var two <- ["a.gguf", "b.gguf"]
        var empty_roster <- roster_from_flags(SpeechEntry(), none, false)
        t |> success(empty(empty_roster), "no model, no roster")
        var single <- roster_from_flags(SpeechEntry(path = "a.gguf", mmproj = "mm.gguf", workers = 2), one, true)
        t |> success(length(single) == 1 && single[0].mmproj == "mm.gguf" && single[0].workers == 2, "the one model keeps the flat keys")
        var both <- roster_from_flags(SpeechEntry(path = "b.gguf", mmproj = "mm.gguf"), two, true)   // clargs kept the LAST value
        t |> success(length(both) == 2 && both[0].path == "a.gguf" && both[0].mmproj == "mm.gguf" && both[1].path == "b.gguf" && empty(both[1].mmproj),
            "the first path named is the default and carries the flat keys: {[for (e in both); e.path]}")
        var from_toml <- roster_from_flags(SpeechEntry(path = "t.gguf"), two, false)
        t |> success(length(from_toml) == 1 && from_toml[0].path == "t.gguf", "a key the config set is a roster of one: the flags' paths are not its")
        delete none
        delete one
        delete two
        delete empty_roster
        delete single
        delete both
        delete from_toml
    }
}

let private SLOT_PAGE_ROWS = 64l   //! the server's default paged sessions (`--flat` off): the slot's scheduler as `main.das` builds it

//! the slot's auto-arm over a modeled catalog row that lists vulkan:
//! Qwen3.5-0.8B-MTP has no catalog row of its own
def private slot_mtp_device_home(t : T?; file : string) {
    let path = path_join(models_dir(), file)
    return if (model_missing(t, path))
    if (!moe_gpu_tier_installed() || !gpu_want_auto()) {
        t |> skip("the GPU tier is not armed - needs DASLLAMA_GPU=1 on a device that serves the whole-model driver")
        return
    }
    if (resident_mirror_dtype() != KVDtype.f16) {
        t |> skip("the slot's sessions are f16; under DASLLAMA_VK_KV32=1 the mirror is f32 and every call passes as codec")
        return
    }
    with_dasllama_jobque() {
        var s = ModelSlot()
        s.model <- load_model_uncached(path, QuantMode.q8)
        s.model.config.seq_len = min(s.model.config.seq_len, 512l)
        t |> success(moe_gpu_resident_active(), "the whole-model driver armed on the NextN-headed model (the load log names any decline)")
        s.experts_host = gpu_resident_experts_host()
        if (s.experts_host) {
            s.backend_effective = gpu_slot_capture(s.gpu_marks)
            t |> equal(s.backend_effective, "gpu:resident", "the capture names the resident driver")
            t |> success(!gpu_resident_experts_host(), "with the slot's marks parked the live predicate reads false - the trap the slot's field exists for")
            t |> success(mtp_auto_arms(1l, false, s.backend_effective, "vulkan"), "the auto-arm arms the round where the routed experts sum on the host: the NextN depth wins there")
            t |> success(!decodes_on_gpu(false, s.backend_effective, s.experts_host), "the worker team stays with a slot whose experts sum on the host")
            moe_gpu_model_marks_restore(s.gpu_marks)
            t |> success(gpu_resident_experts_host(), "the marks restored, the live predicate reads the host experts again")
            delete s.model
            return
        }
        s.backend_effective = "gpu:resident"
        s.gpu_regions = gpu_device_sessions()
        let spec = mtp_auto_arms(1l, false, s.backend_effective, "vulkan")
        t |> success(spec, "the unset mtp arms one stream whose decode the whole-model driver serves, on a catalog row listing vulkan")
        s.sched <- create_scheduler(s.model, 1l, 4l, 64l, SLOT_PAGE_ROWS, (s.model.config.seq_len + SLOT_PAGE_ROWS - 1l) / SLOT_PAGE_ROWS,
                                    KVDtype.f16, spec)
        t |> success(s.sched.mtp && s.sched.eng.paged, "the slot speculates on the server's paged sessions")
        t |> success(slot_wants_device_kv(s), "the speculating slot homes its stream on the device: the draft head, its verify and its rollback run there")
        t |> success(set_device_kv(s.sched, slot_wants_device_kv(s)), "the scheduler admits device-home sessions")
        t |> equal(slot_served(s, s.sched.eng.device_kv, true), "GPU: the whole model and every stream's cache on the card", "the model card names where the stream's cache lives")
        let prev = get_mtp_spec()
        set_mtp_spec(true)
        let drafts0 = moe_gpu_resident_drafts()
        let verifies0 = moe_gpu_resident_verifies()
        var req <- PendingReq(id = 1l, params = SamplingParams(), max_new = 24l)
        req.prompt <- encode(s.model, "Count from one to twenty: one, two, three,", true, false)
        t |> success(submit(s.model, s.sched, req), "the stream queued")
        var events : array<SchedEvent>
        var steps = 0
        while (scheduler_step(s.model, s.sched, events) && steps < 4096) {
            steps++
        }
        set_mtp_spec(prev)
        t |> success(s.sched.mtp_drafted > 0l, "the slot's ticks drafted ({s.sched.mtp_drafted} drafts, {s.sched.mtp_accepted} accepted)")
        t |> equal(moe_gpu_resident_drafts() - drafts0, s.sched.mtp_drafted, "every drafted step's draft ran on the device's NextN head")
        let verifies = moe_gpu_resident_verifies() - verifies0
        let depth = mtp_depth_nextn_discrete()
        t |> success(verifies > 0l && verifies <= s.sched.mtp_drafted && s.sched.mtp_drafted <= verifies * depth,
            "every round's verify ran on the device: {verifies} verifies over {s.sched.mtp_drafted} drafts, at most {depth} a round")
        var passes <- gpu_cpu_passes_()
        t |> equal(length(passes), 0, "no call passed off the device: {passes}")
        delete passes
        set_device_kv(s.sched, false)
        delete events
        delete s.sched
        delete s.model
    }
}

[test(description = "a Qwen3.5-0.8B-MTP slot whose catalog row lists vulkan speculates device-home")]
def test_slot_mtp_device_home(t : T?) {
    t |> run("Qwen3.5-0.8B-MTP, a row listing vulkan modeled: speculates device-home") @(t : T?) {
        slot_mtp_device_home(t, "Qwen3.5-0.8B-MTP-Q8_0.gguf")
    }
}

[test(description = "a routed NextN head on the 35B MoE drafts and verifies on the device")]
def test_slot_mtp_device_home_moe(t : T?) {
    t |> run("the same over Qwen3.6-35B-A3B-MTP-IQ4_XS-pure: the routed NextN head drafts and verifies on the device") @(t : T?) {
        slot_mtp_device_home(t, "Qwen3.6-35B-A3B-MTP-IQ4_XS-pure.gguf")
    }
}

[test(description = "the catalog's serve_mtp platforms are read off the model file's base name and a file with no row lists none")]
def test_mtp_catalog_platforms(t : T?) {
    t |> run("the catalog's serve_mtp is read off the model file's base name; a file with no row lists none") @(t : T?) {
        t |> equal(catalog_mtp_platforms("/models/Qwen3.8-27B-UD-Q4_K_M.gguf"), "metal, vulkan", "the Qwen3.8-27B row lists both platforms: whole on either, the round measured a win on both")
        t |> equal(catalog_mtp_platforms("Qwen3.6-35B-A3B-MTP-UD-Q4_K_M.gguf"), "metal, vulkan", "the Qwen3.6-35B MTP row lists both platforms")
        t |> equal(catalog_mtp_platforms("Qwen3.6-35B-A3B-UD-Q4_K_M.gguf"), "", "the head-less Qwen3.6-35B file has nothing to draft with")
        t |> equal(catalog_mtp_platforms("/models/no-such-model.gguf"), "", "no row, no platform")
        t |> success(mtp_platform_listed("metal, vulkan", "vulkan") && !mtp_platform_listed("metal", "vulkan") && !mtp_platform_listed("", "metal"), "the comma list reads its members and nothing else")
    }
}

[test(description = "GET /config's unset mtp reads the configured model's catalog row")]
def test_config_mtp_catalog(t : T?) {
    t |> run("GET /config's unset mtp reads the configured model's catalog row") @(t : T?) {
        let listed = "/models/Qwen3.6-35B-A3B-MTP-UD-Q4_K_M.gguf"
        let one = ServerArgs(model = listed, streams = 1)
        t |> success(config_mtp_resolved(one, "vulkan"), "one stream on the device the row lists")
        t |> success(config_mtp_resolved(one, "metal"), "one stream on the other device the row lists")
        let no_row = ServerArgs(model = "/models/no-such-model.gguf", streams = 1)
        t |> success(!config_mtp_resolved(no_row, "vulkan"), "no catalog row: plain")
        let wide = ServerArgs(model = listed)
        t |> success(!config_mtp_resolved(wide, "vulkan"), "the four-stream default: plain")
    }
}

//! the slot options both load paths build carry the catalog row's
//! platforms, so an unset `mtp` arms a listed model's slot alike at
//! boot and at a runtime POST load
[test(description = "boot and runtime-load options resolve mtp from the slot, then the server, then the catalog")]
def test_slot_mtp_platforms(t : T?) {
    let listed = "/models/Qwen3.6-35B-A3B-MTP-UD-Q4_K_M.gguf"
    let no_row = "/models/no-such-model.gguf"
    t |> run("a [[models]] entry's boot options") @(t : T?) {
        let opts = boot_slot_opts(ModelEntry(path = listed))
        t |> equal(opts.mtp, -1, "the entry leaves mtp unset")
        t |> equal(opts.mtp_platforms, "metal, vulkan", "the catalog row's platforms")
        t |> success(slot_mtp_arms(opts, -1, 1l, false, "gpu:resident"),
            "one resident stream on the listed device arms")
        let plain = boot_slot_opts(ModelEntry(path = no_row))
        t |> success(!slot_mtp_arms(plain, -1, 1l, false, "gpu:resident"),
            "no catalog row: plain")
    }
    t |> run("a runtime POST load's options") @(t : T?) {
        let opts = runtime_slot_opts(listed, false)
        t |> equal(opts.backend, "auto")
        t |> equal(opts.mtp, -1, "the load leaves mtp unset")
        t |> equal(opts.mtp_platforms, "metal, vulkan", "the catalog row's platforms")
        t |> success(slot_mtp_arms(opts, -1, 1l, false, "gpu:resident"),
            "one resident stream on the listed device arms")
        t |> equal(runtime_slot_opts(listed, true).backend, "cpu")
        let plain = runtime_slot_opts(no_row, false)
        t |> success(!slot_mtp_arms(plain, -1, 1l, false, "gpu:resident"),
            "no catalog row: plain")
    }
    t |> run("the slot's own mtp, then the server's, outranks the catalog") @(t : T?) {
        var opts = runtime_slot_opts(listed, false)
        t |> success(!slot_mtp_arms(opts, 0, 1l, false, "gpu:resident"),
            "the server's mtp = false")
        opts.mtp = 0
        t |> success(!slot_mtp_arms(opts, 1, 1l, false, "gpu:resident"),
            "the slot's mtp = false over the server's true")
        let on = runtime_slot_opts(no_row, false)
        t |> success(slot_mtp_arms(on, 1, 4l, false, "cpu"), "an ask on arms anywhere")
    }
}

[test(description = "the residency ask tells the driver's plan what speculates on the slot - a block drafter where the slot names one, the model's NextN head where its load takes it, nothing where it takes neither - and a re-arm asks again what the slot's load asked")]
def test_residency_ask_speculation(t : T?) {
    let pins0 = gpu_ctx_pins()
    let kv_pin0 = gpu_kv_dtype_pin()
    let regions0 = gpu_resident_regions_want()
    let spec0 = rdec_spec_plan()
    let need0 = rdec_drafter_need()
    let drafter = "no-such-drafter.gguf"   // the plan's kind is the ask's; no file, so no size
    gpu_residency_ask(1l, 0l, KVDtype.f16, false, drafter)
    t |> equal(rdec_spec_plan(), RdecSpec.drafter, "a slot with a block drafter: the next load is planned for the drafter's round")
    t |> success(gpu_resident_block_rounds_want(), "... which is the block-rounds ask's own state")
    gpu_residency_ask(1l, 0l)
    t |> equal(rdec_spec_plan(), RdecSpec.nextn, "a slot whose load takes the head: planned for the head's rounds")
    gpu_residency_ask(1l, 0l, KVDtype.f16, false)
    t |> equal(rdec_spec_plan(), RdecSpec.none, "a slot that takes neither: planned for no speculation")
    var slot = ModelSlot(gpu_ask_streams = 1l, gpu_ask_nextn = false, gpu_ask_drafter = drafter)
    slot_residency_ask(slot)
    t |> equal(rdec_spec_plan(), RdecSpec.drafter, "a re-arm asks again what the slot's load asked")
    slot.gpu_ask_drafter = ""
    slot_residency_ask(slot)
    t |> equal(rdec_spec_plan(), RdecSpec.none, "and a plain slot's re-arm asks plain")
    unsafe {
        delete slot
    }
    gpu_residency_ask(regions0, pins0.ctx_max)
    set_rdec_spec_plan(spec0, need0)
    set_gpu_ctx_strict(pins0.strict)
    if (kv_pin0.pinned) {
        set_gpu_kv_dtype(kv_pin0.dt)
    } else {
        reset_gpu_kv_dtype()
    }
}

[test(description = "sched_queue_depth answers the depth asked, and twice the streams where that is more")]
def test_sched_queue_depth(t : T?) {
    t |> equal(sched_queue_depth(4l, 32l), 32l, "four streams keep the depth asked")
    t |> equal(sched_queue_depth(16l, 32l), 32l, "sixteen streams: two waves are the depth asked")
    t |> equal(sched_queue_depth(48l, 32l), 96l, "forty-eight streams: two waves of them, past the depth asked")
    t |> equal(sched_queue_depth(64l, 256l), 256l, "a deeper depth asked stands")
}

[test(description = "the checkpoint budget is the MB asked, else a quarter of RAM, else 4 GB, and the count follows that byte budget")]
def test_prefix_state_budget(t : T?) {
    t |> run("the checkpoint budget: the MB asked, else a quarter of RAM, else 4 GB") @(t : T?) {
        t |> equal(16384l, prefix_state_budget_mb(0l, 64l), "a 64 GB box")
        t |> equal(4096l, prefix_state_budget_mb(0l, 16l), "a 16 GB box")
        t |> equal(4096l, prefix_state_budget_mb(0l, 0l), "RAM unknown")
        t |> equal(512l, prefix_state_budget_mb(512l, 64l), "an explicit budget stands")
    }
    t |> run("the checkpoint count follows the byte budget over one checkpoint, 256 to 1024, the cap where nothing bounds it") @(t : T?) {
        let c = Config(n_layers = 2l, recr_mask = 1ul, ssm_n_group = 1l, ssm_d_state = 16l, ssm_d_inner = 32l, ssm_d_conv = 4l, ssm_dt_rank = 2l)
        t |> equal(dn_state_floats(c), 704l, "one recurrent layer: 3 x 64 conv floats and 2 x 16 x 16 state floats")
        let one = 35584l   // 4 x 704 bytes of state and the 32768-byte token list
        t |> equal(slot_prefix_states(c, 0l), 1024l, "an unbounded budget takes the cap")
        t |> equal(slot_prefix_states(c, -1l), 1024l, "as does a budget under zero")
        t |> equal(slot_prefix_states(c, 1000000l), 256l, "a budget under 256 checkpoints keeps the floor")
        t |> equal(slot_prefix_states(c, 500l * one + one - 1l), 500l, "between them, the whole checkpoints the budget holds")
        t |> equal(slot_prefix_states(c, 2000l * one), 1024l, "a budget past 1024 checkpoints keeps the cap")
    }
}

//! One serving flag's unknown value through both ways in: as the flag and as the config key, each refused at the boot
//! naming the flag, the value and the known spellings; the known spelling `good`, both ways, is no refusal.
def private boot_refuses_spelling(t : T?; flag, key, bad, good : string) {
    for (value in [bad, good]) {
        var r <- parse_args(type<ServerArgs>, ["--{flag}", value])
        t |> success(r |> is_ok, "--{flag} {value} parses")
        let cli = boot_spellings_refusal(r |> move_unwrap)
        let path = path_join(test_temp_dir(), "{key}.toml")
        t |> success(fwrite(path, "{key} = \"{value}\"\n"), "wrote the config")
        var cfg = ServerArgs(config = path)
        t |> success(apply_config(cfg), "the config reads")
        let toml = boot_spellings_refusal(cfg)
        remove(path)
        for (refusal in [cli, toml]) {
            if (value == good) {
                t |> equal(refusal, "", "a known spelling '{good}' is no refusal")
            } else {
                t |> success(find(refusal, "--{flag}") >= 0 && find(refusal, "'{bad}'") >= 0 && find(refusal, "valid:") >= 0
                    && find(refusal, good) >= 0, "the refusal names the flag, the value and the spellings: {refusal}")
            }
        }
    }
}

//! True when `pick` panics.
def private panics(pick : block<() : void>) : bool {
    var hit = false
    try {
        invoke(pick)
    } recover {
        hit = true
    }
    return hit
}

[test(description = "an unknown --quant fails the boot naming the value and the spellings, flag or config key or a roster entry's, and its pick panics")]
def test_quant_spelling_refused(t : T?) {
    t |> run("the boot refuses it, a known spelling parses") @(t : T?) {
        boot_refuses_spelling(t, "quant", "quant", "q3_x", "q4_k")
    }
    t |> run("a roster entry's unknown quant is refused naming the entry") @(t : T?) {
        let path = path_join(test_temp_dir(), "roster.toml")
        t |> success(fwrite(path, "[[models]]\npath = \"a.gguf\"\nquant = \"q3_x\"\n"), "wrote the roster")
        var cfg = ServerArgs(config = path)
        t |> success(apply_config(cfg), "the config reads")
        let refusal = boot_spellings_refusal(cfg)
        t |> success(find(refusal, "a.gguf") >= 0 && find(refusal, "'q3_x'") >= 0, "the entry and the value: {refusal}")
        t |> success(fwrite(path, "[[models]]\npath = \"a.gguf\"\nquant = \"q6_k\"\n"), "wrote the control roster")
        var good = ServerArgs(config = path)
        t |> success(apply_config(good), "the config reads")
        t |> equal(boot_spellings_refusal(good), "", "a known entry quant is no refusal")
        remove(path)
    }
    t |> run("the pick panics on an unknown spelling and maps a known one") @(t : T?) {
        t |> success(panics() $ { t |> success(pick_quant("q3_x") == QuantMode.q8) }, "no default stands in")
        t |> success(panics() $ { t |> success(pick_quant("q4") == QuantMode.q8) }, "the retired q4 mode is an unknown spelling")
        t |> equal(pick_quant("fp32"), QuantMode.fp32)
        t |> equal(pick_quant(""), QuantMode.q8, "no flag: q8")
    }
}

[test(description = "an unknown --kv-dtype fails the boot naming the value and the codecs, and its pick panics")]
def test_kv_dtype_spelling_refused(t : T?) {
    t |> run("the boot refuses it, a known codec parses") @(t : T?) {
        boot_refuses_spelling(t, "kv-dtype", "kv_dtype", "bogus", "tq4")
    }
    t |> run("the pick panics on an unknown codec and maps a known one") @(t : T?) {
        t |> success(panics() $ { t |> success(pick_kv_dtype("bogus") == KVDtype.f16) }, "no default stands in")
        t |> equal(pick_kv_dtype("Q8_0"), KVDtype.q8_0)
    }
}

[test(description = "an unknown --metal fails the boot naming the value and the modes, and its pick panics")]
def test_metal_spelling_refused(t : T?) {
    t |> run("the boot refuses it, a known mode parses") @(t : T?) {
        boot_refuses_spelling(t, "metal", "metal", "when_available", "required")
    }
    t |> run("the pick panics on an unknown mode and maps a known one") @(t : T?) {
        t |> success(panics() $ { t |> success(pick_metal_mode("fast") == MetalMode.off) }, "no default stands in")
        t |> equal(pick_metal_mode("Required"), MetalMode.required)
    }
}

[test(description = "an unknown --tts-lane fails the boot naming the value and the lanes, a [[tts]] entry's too, and its pick panics")]
def test_tts_lane_spelling_refused(t : T?) {
    t |> run("the boot refuses it, a known lane parses") @(t : T?) {
        boot_refuses_spelling(t, "tts-lane", "tts_lane", "int4", "f32")
    }
    t |> run("a [[tts]] entry's unknown lane is refused naming the entry") @(t : T?) {
        let path = path_join(test_temp_dir(), "tts_roster.toml")
        t |> success(fwrite(path, "[[tts]]\npath = \"k.gguf\"\n\n[[tts]]\npath = \"p.gguf\"\nlane = \"int4\"\n"), "wrote the roster")
        var cfg = ServerArgs(config = path)
        t |> success(apply_config(cfg), "the config reads")
        let refusal = boot_spellings_refusal(cfg)
        t |> success(find(refusal, "p.gguf") >= 0 && find(refusal, "'int4'") >= 0, "the entry and the value: {refusal}")
        t |> success(fwrite(path, "[[tts]]\npath = \"k.gguf\"\n"), "wrote the control roster")
        var good = ServerArgs(config = path)
        t |> success(apply_config(good), "the config reads")
        t |> equal(boot_spellings_refusal(good), "", "a roster with known lanes is no refusal")
        remove(path)
    }
    t |> run("the pick panics on an unknown lane and maps a known one") @(t : T?) {
        t |> success(panics() $ { t |> equal(pick_tts_lane("int4"), "default") }, "no default stands in")
        t |> equal(pick_tts_lane("Q8"), "q8")
        t |> equal(pick_tts_lane(""), "default", "no flag: the default lane")
    }
}

[test(description = "an unknown --gpu fails the boot naming the value and the homes, as does a [[models]] backend, and the pick panics")]
def test_gpu_spelling_refused(t : T?) {
    t |> run("the boot refuses it, a known home parses") @(t : T?) {
        boot_refuses_spelling(t, "gpu", "gpu", "vulcan", "metal-required")
    }
    t |> run("a [[models]] entry's unknown backend is refused naming the entry") @(t : T?) {
        let path = path_join(test_temp_dir(), "backend.toml")
        t |> success(fwrite(path, "[[models]]\npath = \"a.gguf\"\nbackend = \"device\"\n"), "wrote the roster")
        var cfg = ServerArgs(config = path)
        t |> success(apply_config(cfg), "the config reads")
        let refusal = boot_spellings_refusal(cfg)
        t |> success(find(refusal, "a.gguf") >= 0 && find(refusal, "'device'") >= 0 && find(refusal, "auto | cpu | gpu") >= 0,
            "the entry, the value and the spellings: {refusal}")
        t |> success(fwrite(path, "[[models]]\npath = \"a.gguf\"\nbackend = \"cpu\"\n"), "wrote the control roster")
        var good = ServerArgs(config = path)
        t |> success(apply_config(good), "the config reads")
        t |> equal(boot_spellings_refusal(good), "", "a known backend is no refusal")
        remove(path)
    }
    t |> run("the pick panics on an unknown home and keeps a known one") @(t : T?) {
        t |> success(panics() $ { t |> equal(effective_gpu(GpuKnobs(gpu = "vulcan")), "") }, "no auto pick stands in")
        t |> equal(effective_gpu(GpuKnobs(gpu = "OFF")), "off")
    }
}

[test(description = "`recurrent_state` is a config key: `f16` reads off the TOML into the server's arguments and shows on the GET /config surface with the config as its source, a config that names none shows `auto` from the default, `--recurrent-state` is the server's own flag, the boot's check passes none, `auto`, `f32` and `f16` in either case - whether a home and a model serve an `f16` asked by name is the load's answer - and refuses an unknown word naming the flag, the word and the three spellings.")]
def test_recurrent_state_config_key(t : T?) {
    let path = path_join(test_temp_dir(), "recurrent_state_key.toml")
    t |> success(fwrite(path, "recurrent_state = \"f16\"\n"), "wrote the config")
    var cfg = ServerArgs(config = path)
    t |> success(apply_config(cfg), "the config reads")
    t |> equal(cfg.recurrent_state, "f16", "the state's precision is the config's")
    var err = ""
    var js = read_json(build_config_surface(cfg, ""), err)
    t |> equal(js?["config"]?["recurrent_state"] ?? "", "f16", "the precision is on the surface")
    t |> equal(js?["sources"]?["recurrent_state"] ?? "", "toml", "its source is the config")
    unsafe {
        delete js
    }
    t |> success(fwrite(path, "port = 8099\n"), "wrote a config that names no precision")
    set_cli_source("recurrent_state", false)   // the sources are a process's own: the next config is another life's
    var bare = ServerArgs(config = path)
    t |> success(apply_config(bare), "the bare config reads")
    t |> success(empty(bare.recurrent_state), "control: no config names the precision")
    var bjs = read_json(build_config_surface(bare, ""), err)
    t |> equal(bjs?["config"]?["recurrent_state"] ?? "", "auto", "the surface shows `auto` where no config names one")
    t |> equal(bjs?["sources"]?["recurrent_state"] ?? "", "default", "unnamed, its source is the default")
    unsafe {
        delete bjs
    }
    t |> equal(server_unknown_argument(["-m", "x.gguf", "--recurrent-state", "f32"]), "", "the flag is the server's own")
    t |> equal(recurrent_state_refusal(""), "", "no word passes the boot's check")
    t |> equal(recurrent_state_refusal("auto"), "", "... and so does auto")
    t |> equal(recurrent_state_refusal("f32"), "", "... and f32")
    t |> equal(recurrent_state_refusal("f16"), "", "... and f16")
    t |> equal(recurrent_state_refusal("F16"), "", "... in upper case too")
    let odd = recurrent_state_refusal("bf16")
    t |> success(find(odd, "bf16") >= 0 && find(odd, "--recurrent-state") >= 0 && find(odd, RECURRENT_STATE_SPELLINGS) >= 0, "an unknown word is refused naming the flag, the word and the three spellings: {odd}")
    remove(path)
}

[test(description = "`extra_host` reads off the TOML, flat and in a [[models]] entry whose own false wins over the flat true, and a family flag on the command line wins over the config's key")]
def test_extra_host_config_key(t : T?) {
    let path = path_join(test_temp_dir(), "extra_host_key.toml")
    t |> success(fwrite(path, "extra_host = true\ncheckpoints = 9\n[[models]]\npath = \"a.gguf\"\n[[models]]\npath = \"b.gguf\"\nextra_host = false\n"), "wrote the config")
    var cfg = ServerArgs(config = path)
    t |> success(apply_config(cfg), "the config reads")
    t |> equal(cfg.extra_host, true, "the flat key")
    var err = ""
    var js = read_json(build_config_surface(cfg, ""), err)
    for (other in [true, false]) {
        t |> equal(js?["models"]?[0]?["extra_host"] ?? other, other, "an entry that names none answers none, and takes the flat key")
    }
    t |> equal(js?["models"]?[1]?["extra_host"] ?? true, false, "one that does answers its own")
    unsafe {
        delete js
    }
    for (key in FAMILY_KEYS) {
        set_cli_source(key, false)   // the sources are a process's own: the next config is another life's
    }
    mark_family_sources(["--checkpoints", "3"])
    var flagged = ServerArgs(config = path, checkpoints = 3)
    t |> success(apply_config(flagged), "the config reads beside the flag")
    t |> equal(flagged.checkpoints, 3, "the flag's own key keeps the command line's value")
    t |> equal(flagged.extra_host, true, "the other keys are the config's")
    for (key in FAMILY_KEYS) {
        set_cli_source(key, false)
    }
    remove(path)
}

[test(description = "A setting no family takes is refused by name, off the entry or the flat key; the spellings of the default are none")]
def test_family_setting_refusal(t : T?) {
    let m = ModelEntry(path = "m.gguf")
    let env = RopeScalingOverride()
    t |> equal(family_setting_refusal(m, ServerArgs(), env), "", "nothing set")
    t |> equal(family_setting_refusal(ModelEntry(path = "m.gguf", quant = "q8", kv_dtype = "auto", mtp = 0), ServerArgs(), env), "", "the defaults spelled out")
    t |> equal(family_setting_refusal(ModelEntry(path = "m.gguf", quant = "q8"), ServerArgs(quant = "fp32"), env), "", "the entry's own wins over the flat key")
    for (ent, word in [ModelEntry(quant = "fp32"), ModelEntry(rope_scaling = "yarn"),
                       ModelEntry(rope_scale = 2.0), ModelEntry(yarn_orig_ctx = 8192)],
                      ["quant = fp32", "rope_scaling", "rope_scale", "yarn_orig_ctx"]) {
        t |> success(find(family_setting_refusal(ent, ServerArgs(), env), word) >= 0, "an entry's {word}")
    }
    for (cfg, word in [ServerArgs(quant = "fp32"), ServerArgs(rope_scaling = "linear")], ["quant = fp32", "rope_scaling"]) {
        t |> success(find(family_setting_refusal(m, cfg, env), word) >= 0, "the flat {word}")
    }
    for (ent, word in [ModelEntry(page_rows = 64), ModelEntry(prefix = 0)], ["page_rows", "prefix"]) {
        t |> success(find(family_setting_refusal(ent, ServerArgs(), env), "{word} is set") >= 0, "an entry's {word}: the engine's cache")
    }
    for (key in ["prefix_states", "prefix_state_mb", "page_rows", "prefix"]) {
        set_cli_source(key, true)
        t |> success(find(family_setting_refusal(m, ServerArgs(), env), "{key} is set") >= 0, "the flat {key}")
        set_cli_source(key, false)
    }
    t |> success(find(family_setting_refusal(m, ServerArgs(flat = true), env), "flat is on") >= 0, "the flat flat")
    for (cfg in [ServerArgs(rope_scale = 2.0), ServerArgs(yarn_orig_ctx = 8192)]) {
        t |> success(find(family_setting_refusal(m, cfg, env), "rope_scale") >= 0, "the flat rope scale {cfg.rope_scale}, original context {cfg.yarn_orig_ctx}")
    }
    for (mtp in [-1, 0, 1]) {
        let why = family_setting_refusal(ModelEntry(path = "m.gguf", mtp = mtp), ServerArgs(mtp_accept = "rejection"), env)
        t |> equal(find(why, "mtp_accept = rejection") >= 0, mtp == 1, "another model's mtp_accept beside an entry whose mtp is {mtp}: '{why}'")
    }
    t |> equal(family_setting_refusal(m, ServerArgs(mtp_accept = "exact"), env), "", "exact is what a family does")
    for (roped in [RopeScalingOverride(kind = "yarn"), RopeScalingOverride(scale = 2.0), RopeScalingOverride(orig_ctx = 8192l)]) {
        t |> success(find(family_setting_refusal(m, ServerArgs(), roped), "rope_scaling") >= 0, "the environment's {roped.kind} {roped.scale} {roped.orig_ctx}")
    }
}

[test(description = "What a family is asked for: the entry's own streams, cache and checkpoints over the flat ones, and a context nobody typed is its choice")]
def test_family_settings(t : T?) {
    let flat = ServerArgs(extra_cache = 9000, extra_checkpoints = 12, checkpoints = 3)
    let a = family_settings(ModelEntry(path = "m.gguf"), flat, "cuda", 0l, 4l, "d.gguf")
    t |> equal([a.ctx, a.streams, a.extra_tokens, a.extra_checkpoints, a.checkpoints], [AUTO, 4l, 9000l, 12l, 3l], "the flat keys")
    t |> equal([a.home, a.drafter], ["cuda", "d.gguf"])
    t |> success(empty(a.tower) && a.picture_cap == 0l, "no tower, and a picture takes what the family picks")
    let own = ModelEntry(path = "m.gguf", streams = 2, extra_cache = 0, extra_checkpoints = 0, checkpoints = 1)
    let b = family_settings(own, flat, "metal", 8192l, 4l, "")
    t |> equal([b.ctx, b.streams, b.extra_tokens, b.extra_checkpoints, b.checkpoints], [8192l, 2l, 0l, 0l, 1l], "the entry's own, a zero among them")
    t |> equal([for (n in [-1, 0, 1]); family_settings(ModelEntry(path = "m.gguf", extra_host = n), ServerArgs(extra_host = true), "vulkan", 0l, 1l, "").extra_host], [true, false, true], "where the extra cache lies")
    t |> success(!family_settings(ModelEntry(path = "m.gguf"), ServerArgs(), "vulkan", 0l, 1l, "").extra_host, "on the card where nobody said")
    let capped = ServerArgs(image_tokens = 1024)
    t |> equal([for (n in [-1, 0, 256]); family_settings(ModelEntry(path = "m.gguf", image_tokens = n), capped, "metal", 0l, 1l, "", "eye.gguf").picture_cap], [1024l, 0l, 256l], "the most tokens a picture takes")
    t |> equal(family_settings(own, capped, "metal", 0l, 1l, "", "eye.gguf").tower, "eye.gguf")
    t |> equal([for (kv in ["", "auto", "tq4"]); family_settings(ModelEntry(path = "m.gguf", kv_dtype = kv), ServerArgs(kv_dtype = "q8_0"), "cuda", 0l, 1l, "").kv],
        [KVDtype.q8_0, KVDtype.automatic, KVDtype.tq4], "what the cache is kept as")
    t |> equal(a.kv, KVDtype.automatic, "... the family's pick where nobody said")
    let deep = ServerArgs(mtp_depth = 2)
    t |> equal([for (mtp in [-1, 0, 1]); family_settings(ModelEntry(path = "m.gguf", mtp = mtp), deep, "metal", 0l, 1l, "").drafts], [2l, 0l, 2l], "drafts: the depth asked for, none with mtp off")
    t |> equal([for (mtp in [-1, 0, 1]); family_settings(ModelEntry(path = "m.gguf", mtp = mtp), deep, "metal", 0l, 1l, "").must_draft], [false, false, true], "a depth alone asks for no more than there is")
    t |> equal(family_settings(ModelEntry(path = "m.gguf", mtp = 1), ServerArgs(), "metal", 0l, 1l, "").drafts, -1l, "on with no depth is the family's pick")
    set_cli_source("mtp", true)
    t |> equal([for (on in [false, true]); family_settings(ModelEntry(path = "m.gguf"), ServerArgs(mtp = on, mtp_depth = 3), "metal", 0l, 1l, "").drafts], [0l, 3l], "the flat mtp")
    set_cli_source("mtp", false)
}

[test(description = "A [[models]] entry's chunk and chunk_idle are its scheduler's, each by itself, and one it does not name is the server's")]
def test_slot_chunks(t : T?) {
    let flat = slot_chunks(SlotOpts())
    for (ent, want in [ModelEntry(chunk = 24, chunk_idle = 48), ModelEntry(chunk = 24), ModelEntry(chunk_idle = 48)], [(24l, 48l), (24l, flat.idle), (flat.chunk, 48l)]) {
        let got = slot_chunks(boot_slot_opts(ent))
        t |> equal([got.chunk, got.idle], [want._0, want._1], "chunk {ent.chunk}, chunk_idle {ent.chunk_idle}")
    }
    t |> success(flat.chunk != 24l && flat.idle != 48l, "the control: the server's own are others")
}

[test(description = "`family` is a config key and a [[models]] key: both read off the TOML and show on the GET /config surface, `none` is a name too, and one this build has no family for is refused by name")]
def test_family_config_key(t : T?) {
    let path = path_join(test_temp_dir(), "family_key.toml")
    t |> success(fwrite(path, "family = \"llama\"\nimage_tokens = 512\n[[models]]\npath = \"a.gguf\"\nfamily = \"nobody\"\nimage_tokens = 256\n"), "wrote the config")
    var cfg = ServerArgs(config = path)
    t |> success(apply_config(cfg), "the config reads")
    t |> equal(cfg.family, "llama", "the default model's family is the config's")
    var err = ""
    var js = read_json(build_config_surface(cfg, ""), err)
    t |> equal(js?["config"]?["family"] ?? "", "llama", "the family is on the surface")
    t |> equal(js?["sources"]?["family"] ?? "", "toml", "its source is the config")
    t |> equal([js?["config"]?["image_tokens"] ?? 0l, js?["models"]?[0]?["image_tokens"] ?? 0l], [512l, 256l], "the pictures' cap, and the entry's own")
    unsafe {
        delete js
    }
    t |> success(find(boot_spellings_refusal(ServerArgs()), "a.gguf") >= 0, "the entry's unknown family fails the boot naming the entry")
    t |> equal(server_unknown_argument(["-m", "x.gguf", "--family", "llama"]), "", "the flag is the server's own")
    t |> equal(family_refusal(""), "", "no family passes the boot's check")
    t |> success(find(family_refusal("nobody"), "nobody") >= 0, "an unknown one is refused by name")
    t |> equal(family_refusal("none"), "", "the engine of dasLLAMA, by name")
    t |> success(fwrite(path, "[[models]]\npath = \"a.gguf\"\n"), "wrote the control roster")
    var bare = ServerArgs(config = path)
    t |> success(apply_config(bare), "the control reads")
    t |> equal(boot_spellings_refusal(bare), "", "control: an entry that names no family is no refusal")
    set_cli_source("family", false)   // the sources are a process's own: the next config is another life's
    set_cli_source("image_tokens", false)
    remove(path)
}

[test(description = "A dense Qwen file the start serves alone is the qwen35 family's with nobody naming one; `none`, another model or a name of its own decide otherwise. A name or a key only a family reads asks for the family, and a setting the engine of dasLLAMA alone goes by keeps the file there")]
def test_family_by_the_file(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope tensors <- made_tensors()
        write_made(t, path, tensors)
        let bare = ModelEntry(path = path)
        let kept = ModelEntry(path = path, family = "none")
        t |> equal(boot_slot_family(bare, true, true, ""), "qwen35", "by its file")
        t |> equal(boot_slot_family(bare, true, false, ""), "", "beside another model")
        t |> equal(boot_slot_family(bare, true, true, "none"), "", "the flag's none")
        t |> equal(boot_slot_family(kept, true, true, "qwen35"), "", "the entry's none over the flag")
        t |> equal(boot_slot_family(ModelEntry(path = path, family = "llama"), true, false, ""), "llama", "a name is taken as it stands")
        t |> equal(boot_slot_family(ModelEntry(path = "{path}.none"), true, true, ""), "", "a file that says nothing")
        var inscope head : array<uint8>
        gguf_header(head, 0ul, 1ul)
        gguf_kv_str(head, "general.architecture", "qwen35moe")
        fopen("{path}.moe", "wb") $(f) {
            t |> equal(long_fwrite(f, head), long_length(head), "wrote the other file")
        }
        t |> equal(boot_slot_family(ModelEntry(path = "{path}.moe"), true, true, ""), "", "a file of another architecture")
        t |> equal([for (e in [bare, kept, ModelEntry(path = path, extra_cache = 4096)]); family_must_serve(e, true, ServerArgs())], [false, true, true], "asked for: a name, or a key only a family reads")
        t |> success(family_must_serve(bare, true, ServerArgs(family = "qwen35")) && !family_must_serve(bare, false, ServerArgs(family = "qwen35")), "the flag asks for the default model's alone")
        t |> equal([for (c in [ServerArgs(), ServerArgs(mtp_accept = "Exact", recurrent_state = "auto", token_table = "card")]); engine_setting(bare, true, "metal", c)], ["", ""], "what a family does anyway keeps nobody off it")
        for (c, key in [ServerArgs(draft_confidence = 0.5), ServerArgs(gpu_vram_mb = 8000), ServerArgs(mtp_accept = "typical"), ServerArgs(recurrent_state = "f16"), ServerArgs(token_table = "host")],
                ["draft_confidence", "gpu_vram_mb", "mtp_accept", "recurrent_state", "token_table"]) {
            t |> success(starts_with(engine_setting(bare, true, "metal", c), key), "the engine's own {key}")
        }
        set_cli_source("kv_fixed", true)
        t |> success(starts_with(engine_setting(bare, true, "metal", ServerArgs(kv_fixed = false)), "kv_fixed") && empty(engine_setting(bare, true, "metal", ServerArgs(kv_fixed = true))), "a cache that grows")
        set_cli_source("kv_fixed", false)
        t |> equal([for (home in ["cpu", "metal", "cuda"]); empty(engine_setting(bare, true, home, ServerArgs(slot_save_path = "d")))], [false, true, true], "the CPU home saves no conversation to a file")
        t |> equal(engine_setting(bare, true, "metal", ServerArgs(family = "qwen35", gpu_vram_mb = 8000)), "", "a named family serves whatever is set")
        let drafting = ModelEntry(path = path, drafter = "block.gguf")
        t |> equal([for (mtp in [-1, 0, 1]); starts_with(engine_setting(ModelEntry(path = path, drafter = "block.gguf", mtp = mtp), true, "metal", ServerArgs()), "drafter")], [false, true, false], "a drafter there attaches with mtp off too")
        set_cli_source("mtp", true)
        t |> equal([for (e in [drafting, bare, ModelEntry(path = path, drafter = "none")]); empty(engine_setting(e, true, "metal", ServerArgs()))], [false, true, true], "and with the flat key off")
        t |> success(starts_with(engine_setting(bare, true, "metal", ServerArgs(drafter = "block.gguf")), "drafter"), "the flat drafter too")
        t |> equal(engine_setting(drafting, true, "metal", ServerArgs(family = "qwen35")), "", "a family named leaves the drafter unused")
        set_cli_source("mtp", false)
        let cached = ServerArgs(extra_cache = 4096)
        set_cli_source("extra_cache", true)
        t |> success(family_must_serve(bare, true, cached), "a flat key asks too")
        t |> equal(family_key_refusal([bare], [false], 0, cached), "", "and the file's own family reads it")
        t |> success(find(family_key_refusal([bare, bare], [false, false], 0, cached), "extra_cache is set") >= 0, "of two models neither does")
        t |> success(find(family_key_refusal([bare], [false], 0, ServerArgs(extra_cache = 4096, translate = path)), "extra_cache is set") >= 0, "nor beside a translation model")
        set_cli_source("extra_cache", false)
    }
}

[test(description = "Where a setting asks for the engine of dasLLAMA a start hands it the dense Qwen it serves alone, with the reason as a warning, and ends with the family's reason where the family is named", timeout = 1200)]
def test_family_start(t : T?) {
    if (!jit_enabled()) {
        t |> skip("interpreted (the spawned server runs under the JIT)")
        return
    }
    with_a_made_path(t) $(path) {
        var inscope tensors <- made_tensors()
        write_made(t, path, tensors)
        let asked = ["--port", "18241", "--gpu", "off", "--gpu-vram-mb", "8000", "--kv-dtype", "f32", "--model", path]
        var out = ""
        spawned_boot_exit(asked, "streams = 1\n", out)
        t |> success(find(out, "served on the engine of dasLLAMA") >= 0 && find(out, "gpu_vram_mb = 8000") >= 0, "the warning and its reason: {tail_of(out)}")
        out = ""
        t |> success(spawned_boot_exit([for (flag in asked); flag], "streams = 1\nfamily = \"qwen35\"\n", out) != 0, "a named family ends the start")
        t |> success(find(out, "the qwen35 family does not take it") >= 0 && find(out, "f32") >= 0, "with its own reason: {tail_of(out)}")
    }
}

[test(description = "A family's setting nothing would read is refused naming the model or the key: an entry the engine or an embedder serves, a flat key with no family anywhere, a cap on pictures with no tower")]
def test_family_key_refusal(t : T?) {
    let engine = ModelEntry(path = "old.gguf")
    let family = ModelEntry(path = "new.gguf", family = "llama", extra_cache = 4096)
    let mine = ModelEntry(path = "mine.gguf", extra_cache = 4096)
    let states = ModelEntry(path = "states.gguf", checkpoints = 0)
    let host = ModelEntry(path = "host.gguf", extra_host = 0)
    let flag = ServerArgs(family = "llama")
    t |> equal(family_key_refusal([engine, family], [false, false], 0, ServerArgs()), "", "an entry's own family takes it")
    t |> equal(family_key_refusal([mine, engine], [false, false], 0, flag), "", "the flat family serves the default model")
    t |> success(find(family_key_refusal([engine, mine], [false, false], 0, flag), "mine.gguf") >= 0, "and no other: the engine serves the second")
    t |> success(find(family_key_refusal([states], [false], 0, ServerArgs()), "states.gguf") >= 0, "no family, and 0 is a setting too")
    t |> success(find(family_key_refusal([host], [false], 0, ServerArgs()), "host.gguf") >= 0, "and so is the card, by name")
    t |> success(find(family_key_refusal([family], [true], -1, flag), "new.gguf") >= 0, "an embedder")
    set_cli_source("extra_cache", true)
    t |> success(find(family_key_refusal([engine], [false], 0, ServerArgs(extra_cache = 4096)), "extra_cache is set") >= 0, "a flat key no model takes")
    t |> equal(family_key_refusal([engine, family], [false, false], 0, ServerArgs(extra_cache = 4096)), "", "one that some model takes")
    t |> equal(family_key_refusal(array<ModelEntry>(), array<bool>(), -1, ServerArgs(extra_cache = 4096)), "", "a server of speech alone")
    set_cli_source("extra_cache", false)
    let sees = ModelEntry(path = "sees.gguf", family = "qwen35", image_mmproj = "eye.gguf", image_tokens = 256)
    let blind = ModelEntry(path = "blind.gguf", family = "qwen35", image_tokens = 256)
    t |> equal(family_key_refusal([engine, sees], [false, false], 0, ServerArgs()), "", "a cap on what a model sees")
    t |> success(find(family_key_refusal([sees, blind], [false, false], 0, ServerArgs(image_mmproj = "eye.gguf")), "blind.gguf") >= 0, "a cap on one that sees nothing: the flat tower is the default model's")
    t |> success(find(family_key_refusal([ModelEntry(path = "old.gguf", image_tokens = 256)], [false], 0, ServerArgs(image_mmproj = "eye.gguf")), "old.gguf") >= 0, "the engine takes no cap")
    set_cli_source("image_tokens", true)
    t |> success(find(family_key_refusal([family], [false], 0, ServerArgs(image_tokens = 256)), "there is none") >= 0, "a flat cap and no tower")
    t |> equal(family_key_refusal([family], [false], 0, ServerArgs(image_tokens = 256, image_mmproj = "eye.gguf")), "", "and with one")
    set_cli_source("image_tokens", false)
}

[test(description = "The save endpoint takes every config key the server reads: the control page sends back the ones it has no field for")]
def test_config_keys_are_savable(t : T?) {
    t |> equal([for (k in CONFIG_KEYS); k; where !config_key_savable(k)], array<string>())
    t |> equal(config_key_savable("no_such_key"), false)
}

[test(description = "an unknown --qsa-indexer fails the boot naming the flag, the word and the two seats, flag or config key, and `off` and `on` pass in any case")]
def test_qsa_indexer_spelling_refused(t : T?) {
    t |> run("the boot refuses it, a known seat parses") @(t : T?) {
        boot_refuses_spelling(t, "qsa-indexer", "qsa_indexer", "maybe", "on")
    }
    t |> run("the check passes no word and both seats in either case, and names the seats on a refusal") @(t : T?) {
        for (word in fixed_array("", "off", "on", "Off", "ON")) {
            t |> equal(qsa_indexer_refusal(word), "", "'{word}' passes the boot's check")
        }
        let odd = qsa_indexer_refusal("auto")
        t |> success(find(odd, "--qsa-indexer") >= 0 && find(odd, "'auto'") >= 0 && find(odd, QSA_INDEXER_SPELLINGS) >= 0,
            "an unknown word is refused naming the flag, the word and the two seats: {odd}")
    }
}

[test(description = "The speculation knobs, the stream interval, the n-gram and token tables' homes and the QSA indexer's seat are config keys: `mtp_accept`, `draft_confidence`, `mtp_depth`, `mtp_calls_only`, `stream_interval`, `ngram_table`, `token_table` and `qsa_indexer` read off the TOML into the server's arguments, show on the GET /config surface with the config as their source, and a config that names none leaves them at their defaults, the default their source - the surface showing `auto` for the tables, `off` for the seat and the default stream interval; the tables', the seat's and the interval's flags are the server's own")]
def test_speculation_config_keys(t : T?) {
    let path = path_join(test_temp_dir(), "speculation_keys.toml")
    t |> success(fwrite(path, "mtp_accept = \"exact\"\ndraft_confidence = 0.5\nmtp_depth = 4\nmtp_calls_only = true\nstream_interval = 9\nngram_table = \"card\"\ntoken_table = \"card\"\nqsa_indexer = \"on\"\n"), "wrote the config")
    var cfg = ServerArgs(config = path)
    t |> success(apply_config(cfg), "the config reads")
    t |> success(cfg.mtp_calls_only, "the rounds are kept to tool calls by the config")
    t |> equal(cfg.mtp_accept, "exact", "the acceptance is the config's")
    t |> equal(cfg.draft_confidence, 0.5, "the confidence cut is the config's")
    t |> equal(cfg.mtp_depth, 4, "the depth is the config's")
    t |> equal(cfg.stream_interval, 9, "the stream interval is the config's")
    t |> equal(cfg.ngram_table, "card", "the n-gram table's home is the config's")
    t |> equal(cfg.token_table, "card", "the token table's home is the config's")
    t |> equal(cfg.qsa_indexer, "on", "the indexer's seat is the config's")
    var err = ""
    var js = read_json(build_config_surface(cfg, ""), err)
    t |> equal(js?["config"]?["mtp_accept"] ?? "", "exact", "the acceptance is on the surface")
    t |> equal(js?["config"]?["draft_confidence"] ?? 0.0lf, 0.5lf, "the cut is on the surface")
    t |> equal(js?["config"]?["mtp_depth"] ?? 0, 4, "the depth is on the surface")
    t |> equal(js?["config"]?["mtp_calls_only"] ?? false, true, "the tool-call policy is on the surface")
    t |> equal(js?["config"]?["stream_interval"] ?? 0, 9, "the stream interval is on the surface")
    t |> equal(js?["config"]?["ngram_table"] ?? "", "card", "the table's home is on the surface")
    t |> equal(js?["config"]?["token_table"] ?? "", "card", "the token table's home is on the surface")
    t |> equal(js?["config"]?["qsa_indexer"] ?? "", "on", "the indexer's seat is on the surface")
    for (key in fixed_array("mtp_accept", "draft_confidence", "mtp_depth", "mtp_calls_only", "stream_interval", "ngram_table", "token_table", "qsa_indexer")) {
        t |> equal(js?["sources"]?[key] ?? "", "toml", "{key}: its source is the config")
    }
    unsafe {
        delete js
    }
    t |> success(fwrite(path, "port = 8099\n"), "wrote a config that names none of them")
    for (key in fixed_array("mtp_accept", "draft_confidence", "mtp_depth", "mtp_calls_only", "stream_interval", "ngram_table", "token_table", "qsa_indexer")) {
        set_cli_source(key, false)   // the sources are a process's own: the next config is another life's
    }
    var bare = ServerArgs(config = path)
    t |> success(apply_config(bare), "the bare config reads")
    t |> success(empty(bare.mtp_accept) && bare.draft_confidence == 0.0 && bare.mtp_depth == 0 && !bare.mtp_calls_only, "control: the knobs stay at their defaults")
    t |> equal(bare.stream_interval, STREAM_INTERVAL_DEFAULT, "control: the stream interval stays at its default")
    t |> success(empty(bare.ngram_table), "control: no config names the table's home")
    var bjs = read_json(build_config_surface(bare, ""), err)
    t |> equal(bjs?["config"]?["stream_interval"] ?? 0, STREAM_INTERVAL_DEFAULT, "the surface shows the default stream interval where no config names one")
    t |> equal(bjs?["config"]?["ngram_table"] ?? "", "auto", "the surface shows `auto` where no config names a home")
    t |> success(empty(bare.token_table), "control: no config names the token table's home")
    t |> equal(bjs?["config"]?["token_table"] ?? "", "auto", "the surface shows `auto` where no config names the token table's home")
    t |> success(empty(bare.qsa_indexer), "control: no config names the indexer's seat")
    t |> equal(bjs?["config"]?["qsa_indexer"] ?? "", "off", "the surface shows `off` where no config names a seat")
    t |> equal(server_unknown_argument(["-m", "x.gguf", "--qsa-indexer", "on"]), "", "the seat's flag is the server's own")
    t |> equal(server_unknown_argument(["-m", "x.gguf", "--ngram-table", "pinned"]), "", "the flag is the server's own")
    t |> equal(server_unknown_argument(["-m", "x.gguf", "--token-table", "card"]), "", "the token table's flag is the server's own")
    t |> equal(server_unknown_argument(["-m", "x.gguf", "--stream-interval", "4"]), "", "the stream interval's flag is the server's own")
    for (key in fixed_array("mtp_accept", "draft_confidence", "mtp_depth", "mtp_calls_only", "stream_interval", "ngram_table", "token_table", "qsa_indexer")) {
        t |> equal(bjs?["sources"]?[key] ?? "", "default", "{key}: unnamed, its source is the default")
    }
    unsafe {
        delete bjs
    }
    set_cli_source("port", false)
    remove(path)
}

[test(description = "The tool-call marks of a request are the template's two markers as tokens where each is one piece of the vocabulary, and none where a marker is empty or absent from it; the slot policy carries the calls-only flag the server was started with")]
def test_mtp_calls_only_marks(t : T?) {
    var m = Model()
    m.tok.kind = TokKind.bpe
    m.tok.bpe.lookup["<tool_call>"] = 7l
    m.tok.bpe.lookup["</tool_call>"] = 8l
    let marks = tool_call_marks(m, "<tool_call>", "</tool_call>")
    t |> equal(marks.open, 7l, "the open marker's token")
    t |> equal(marks.close, 8l, "the close marker's token")
    let no_close = tool_call_marks(m, "<tool_call>", "")
    t |> success(no_close.open == -1l && no_close.close == -1l, "a family with no close marker has no marks")
    let no_open = tool_call_marks(m, "", "</tool_call>")
    t |> success(no_open.open == -1l && no_open.close == -1l, "nor one with no open marker")
    let absent = tool_call_marks(m, "<tool_call>", "<tool_call|>")
    t |> success(absent.open == -1l && absent.close == -1l, "a marker that is no piece of the vocabulary leaves no marks")
    let was = slot_policies()
    t |> success(!was.mtp_calls_only, "control: a process that was given no flag keeps its rounds on every step")
    var asked = was
    asked.mtp_calls_only = true
    set_slot_policies(asked)
    t |> success(slot_policies().mtp_calls_only, "the slot policy carries the flag")
    set_slot_policies(was)
}

[test(description = "`prefill_decode_steps` is a config key and a flag: unset it is 0, prefill first, with the default as its source; the TOML's value reads into the server's arguments and shows on the GET /config surface with the config as its source; the flag wins over a config that is not authoritative; a number under 0 shows as 0; and the slot policy carries the number")]
def test_prefill_decode_steps_key(t : T?) {
    let path = path_join(test_temp_dir(), "prefill_decode_steps.toml")
    t |> success(fwrite(path, "port = 8099\n"), "wrote a config that does not name the key")
    var bare = ServerArgs(config = path)
    t |> success(apply_config(bare), "the bare config reads")
    var err = ""
    var bjs = read_json(build_config_surface(bare, ""), err)
    t |> equal(bjs?["config"]?["prefill_decode_steps"] ?? -1, 0, "unset, the server prefills first")
    t |> equal(bjs?["sources"]?["prefill_decode_steps"] ?? "", "default", "and the source is the default")
    t |> success(fwrite(path, "prefill_decode_steps = 4\n"), "wrote the key")
    var cfg = ServerArgs(config = path)
    t |> success(apply_config(cfg), "the config reads")
    t |> equal(cfg.prefill_decode_steps, 4, "the steps are the config's")
    var js = read_json(build_config_surface(cfg, ""), err)
    t |> equal(js?["config"]?["prefill_decode_steps"] ?? -1, 4, "the steps are on the surface")
    t |> equal(js?["sources"]?["prefill_decode_steps"] ?? "", "toml", "their source is the config")
    let r <- parse_args(type<ServerArgs>, ["--config", path, "--prefill-decode-steps", "1"])
    t |> success(r |> is_ok, "the flag parses")
    if (r |> is_ok) {
        var flagged = r |> unwrap
        mark_cli_sources(flagged)
        t |> success(apply_config(flagged), "the config reads beside the flag")
        t |> equal(flagged.prefill_decode_steps, 1, "the steps are the flag's")
        var fjs = read_json(build_config_surface(flagged, ""), err)
        t |> equal(fjs?["sources"]?["prefill_decode_steps"] ?? "", "cli", "their source is the command line")
        unsafe {
            delete fjs
        }
        set_cli_source("prefill_decode_steps", false)
    }
    unsafe {
        delete js
        delete bjs
    }
    t |> success(fwrite(path, "prefill_decode_steps = -2\n"), "wrote a number under 0")
    var under = ServerArgs(config = path)
    t |> success(apply_config(under), "it reads")
    var ujs = read_json(build_config_surface(under, ""), err)
    t |> equal(ujs?["config"]?["prefill_decode_steps"] ?? -1, 0, "a number under 0 shows as 0, prefill first")
    unsafe {
        delete ujs
    }
    let was = slot_policies()
    t |> equal(was.prefill_decode_steps, 0, "control: a process that was given no number prefills first")
    var asked = was
    asked.prefill_decode_steps = 4
    set_slot_policies(asked)
    t |> equal(slot_policies().prefill_decode_steps, 4, "the slot policy carries the number")
    set_slot_policies(was)
    set_cli_source("port", false)
    remove(path)
}

[test(description = "A speculation flag on the command line wins over the same key of a config file that is not authoritative, and the surface says its source is the command line")]
def test_speculation_flags_over_config(t : T?) {
    let path = path_join(test_temp_dir(), "speculation_flags.toml")
    t |> success(fwrite(path, "mtp_accept = \"exact\"\ndraft_confidence = 0.5\nmtp_depth = 4\n"), "wrote the config")
    let r <- parse_args(type<ServerArgs>, ["--config", path, "--mtp-accept", "typical", "--draft-confidence", "0.25", "--mtp-depth", "2", "--mtp-calls-only"])
    t |> success(r |> is_ok, "the flags parse")
    if (r |> is_ok) {
        var cfg = r |> unwrap
        mark_cli_sources(cfg)
        t |> success(apply_config(cfg), "the config reads beside the flags")
        t |> equal(cfg.mtp_accept, "typical", "the acceptance is the flag's")
        t |> equal(cfg.draft_confidence, 0.25, "the confidence cut is the flag's")
        t |> equal(cfg.mtp_depth, 2, "the depth is the flag's")
        t |> success(cfg.mtp_calls_only, "--mtp-calls-only, which the config does not name, is the flag's")
        var err = ""
        var js = read_json(build_config_surface(cfg, ""), err)
        for (key in fixed_array("mtp_accept", "draft_confidence", "mtp_depth", "mtp_calls_only")) {
            t |> equal(js?["sources"]?[key] ?? "", "cli", "{key}: its source is the command line")
            set_cli_source(key, false)
        }
        unsafe {
            delete js
        }
    }
    remove(path)
}

[test(description = "The slot policies prewarm and kv_fixed are on where the config names none, turn_close unnamed is the slot kind's own - off on a discrete GPU slot, on elsewhere - and each takes the config file's value where it names one: the surface carries each value, and the source of a named key")]
def test_slot_policy_keys(t : T?) {
    let path = path_join(test_temp_dir(), "slot_policies.toml")
    t |> success(fwrite(path, "model = \"a.gguf\"\nturn_close = true\nprewarm = false\n"), "wrote the config")
    var cfg = ServerArgs(config = path)
    t |> success(apply_config(cfg), "the config reads")
    var err = ""
    var js = read_json(build_config_surface(cfg, ""), err)
    t |> equal(js?["config"]?["turn_close"] ?? false, true, "turn_close on, as the file says")
    t |> equal(js?["config"]?["prewarm"] ?? true, false, "prewarm off, as the file says")
    t |> equal(js?["config"]?["kv_fixed"] ?? false, true, "kv_fixed, which the file does not name, is on (the control)")
    t |> equal(js?["sources"]?["turn_close"] ?? "", "toml", "a named key's source is the config")
    t |> equal(js?["sources"]?["kv_fixed"] ?? "", "default", "an unnamed key reads as the default")
    t |> equal(server_unknown_argument(["-m", "x.gguf", "--prewarm=false", "--turn-close=false", "--kv-fixed=false"]), "", "the three flags are the server's own")
    unsafe {
        delete js
    }
    for (gpu, closes in ["vulkan", "off"], [false, true]) {
        set_cli_source("turn_close", false)   // the sources are the process's: the first config's naming would stand
        t |> success(fwrite(path, "model = \"a.gguf\"\ngpu = \"{gpu}\"\n"), "wrote a config that names no slot policy")
        var bare = ServerArgs(config = path)
        t |> success(apply_config(bare), "the bare config reads")
        var bjs = read_json(build_config_surface(bare, ""), err)
        t |> equal(bjs?["config"]?["turn_close"] ?? !closes, closes, "turn_close, unnamed, on a `{gpu}` slot")
        unsafe {
            delete bjs
        }
    }
    remove(path)
}
