options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require dasllama/dasllama_pocket
require dasllama/dasllama_tts_types
require dasllama/dasllama_math
require dasllama/dasllama_metal_tower   // metal_tower_declines: a declined pass's reasons
require dasllama/dasllama_gpu_tier   // with_cpu_home_: the CPU turn loads the CPU image
require ../performance/profile_common.das   // tune_gate + apply_box_profile_runtime, the standing pre-measure stack
require daslib/clargs
require daslib/jobque_boost
require ../tests/_model_tier.das   // rel_l2: the codec compare's distance

// The Pocket TTS stage probe: one chunk's frame loop alone and the codec alone over that
// chunk's latents, each `--reps` passes on the CPU home (its image loaded in a turn of its own)
// and then on the Metal tower (the first tower pass pays the pipeline library), one row an arm a
// pass and a best-of row an arm at the end. Both codec arms decode the CPU frame loop's latents,
// the tower's samples compared against the CPU chain's within `--bar`; the frame loop's arms are
// timing-only - the parity cells of tests/test_tts_pocket.das hold that loop's latents.
// ATTRIBUTION SWEEP: the frames arms attribute a chunk's wall between the loop and the codec.
//
//   bin/daslang -jit modules/dasLLAMA/harness/pocket_stage_probe.das -- \
//       -m ~/Work/llama.cpp/models/pocket-tts-en-q8.gguf \
//       -t "The quick brown fox jumps over the lazy dog." --voice alba

[CommandLineArgs]
struct ProbeArgs {
    @clarg_required
    @clarg_short = "m"
    @clarg_doc = "Pocket TTS GGUF"
    model : string

    @clarg_required
    @clarg_short = "t"
    @clarg_doc = "The chunk the frame loop speaks and the codec decodes"
    text : string

    @clarg_doc = "The roster voice the frames arm speaks with (default alba)"
    voice : string

    @clarg_short = "r"
    @clarg_doc = "Passes each way (default 3)"
    reps : int

    @clarg_doc = "The codec compare's rel-l2 bar (default 5e-2, the served-lane bar; the f32 lane reads under 1e-6)"
    bar : float

    @clarg_doc = "Pin the Q8_0 lane (set_pocket_q8(true)); the default lane is the file's"
    q8 : bool

    @clarg_doc = "Pin the f32 lane (set_pocket_q8(false)) - the reference lane"
    f32 : bool

    @clarg_short = "h"
    @clarg_doc = "Show this help"
    help : bool
}

//! One home's turn over the chunk: `cfg.reps` frame-loop passes (timing-only) and as many codec passes over `lat` (the CPU
//! turn's latents, its own where `lat` is empty); `tower` asserts every pass served on the Metal seats
struct HomeTurn {
    frame_ms : double   //! best frame-loop ms a frame
    codec_us : int      //! best codec pass, us
    frames : int64      //! the frames the last pass made
    lat : array<float>  //! the last frame-loop pass's latents
    wave : array<float> //! the last codec pass's samples
    served : bool       //! every tower pass served (true on the CPU turn)
}

//! a home's turn (`HomeTurn`) on the loaded `m`, `name` its rows' tag
def private home_turn(var m : PocketModel; cfg : ProbeArgs; lat : array<float>; tower : bool; name : string) : HomeTurn {
    var h = HomeTurn(frame_ms = 1.0e30lf, served = true)
    var inscope sc = PocketScratch()
    let voice = empty(cfg.voice) ? "alba" : cfg.voice
    for (rep in range(cfg.reps)) {
        let s0 = pocket_gpu_stats("frames")
        var tm = TtsTimings()
        let fc = pocket_speak(m, cfg.text, voice, 0.7, 0x5eedul, tm, sc)
        let s1 = pocket_gpu_stats("frames")
        let served = !tower || s1.served - s0.served == 1
        h.served = h.served && served
        let frame = double(tm.backbone_us + tm.head_us) / 1000.0lf / double(max(fc, 1l))
        let declined = served ? "" : " (declines {metal_tower_declines()})"
        print("frames pass {rep} {name} timing-only: {fc} frames, {frame} ms a frame, served {s1.served - s0.served}/{s1.calls - s0.calls} ({timings_line(tm, m.sample_rate)}){declined}\n")
        h.frame_ms = min(h.frame_ms, frame)
        h.frames = fc
    }
    h.lat |> resize(h.frames * m.latent_dim)
    for (i in range64(h.frames * m.latent_dim)) {
        h.lat[i] = sc.latents[i]
    }
    let frames = empty(lat) ? h.frames : long_length(lat) / m.latent_dim
    for (rep in range(cfg.reps)) {
        let s0 = pocket_gpu_stats("codec")
        var inscope a : array<float>
        let t0 = ref_time_ticks()
        pocket_decode_latents(m, empty(lat) ? h.lat : lat, frames, sc, a)
        let us = get_time_usec(t0)
        let s1 = pocket_gpu_stats("codec")
        let served = !tower || s1.served - s0.served == 1
        h.served = h.served && served
        let declined = served ? "" : " (declines {metal_tower_declines()})"
        print("codec pass {rep} {name}: {frames} frames, {length(a)} samples, {us} us, served {s1.served - s0.served}/{s1.calls - s0.calls}{declined}\n")
        h.codec_us = rep == 0 ? us : min(h.codec_us, us)
        h.wave <- a
    }
    print("frames best-of {name} timing-only: {h.frame_ms} ms a frame over {cfg.reps} passes\n")
    print("codec best-of {name}: {h.codec_us} us over {cfg.reps} passes\n")
    return <- h
}

//! the CPU home's turn: the CPU image loaded inside `with_cpu_home_`, released before the tower's load
def private cpu_turn(cfg : ProbeArgs) : HomeTurn {
    var h = HomeTurn()
    with_cpu_home_() {
        var inscope m <- load_pocket(cfg.model)
        var inscope none : array<float>
        delete h
        h <- home_turn(m, cfg, none, false, "cpu")
    }
    return <- h
}

[export, cold_path]
def main() : int {
    var r <- parse_args(type<ProbeArgs>)
    if (r |> is_err) {
        print("error: {r |> unwrap_err}\n\n")
        print_help(get_command_info(type<ProbeArgs>), "pocket_stage_probe")
        return 1
    }
    var cfg <- r |> move_unwrap
    if (cfg.help) {
        print_help(get_command_info(type<ProbeArgs>), "pocket_stage_probe")
        return 0
    }
    if (cfg.reps <= 0) {
        cfg.reps = 3
    }
    if (cfg.bar <= 0.0) {
        cfg.bar = 5e-2
    }
    if (cfg.q8 || cfg.f32) {
        set_pocket_q8(cfg.q8)
    }
    apply_box_profile_runtime()
    if (!tune_gate()) {   // never measure on fallback winners
        panic("pocket_stage_probe: tune_gate refused - point DAS_TUNE_MANIFEST at a complete sidecar")
    }
    var rc = 0
    with_dasllama_jobque_() {
        var inscope cpu <- cpu_turn(cfg)
        var inscope m <- load_pocket(cfg.model)
        var inscope gpu <- home_turn(m, cfg, cpu.lat, true, "tower")
        if (!gpu.served) {
            print("a tower pass declined\n")
            rc = 2
        }
        let d = length(cpu.wave) == length(gpu.wave) ? rel_l2(gpu.wave, cpu.wave) : 1.0e30
        let hit = d <= cfg.bar
        print("codec tower against the CPU chain over the CPU latents: rel-l2 {d}, bar {cfg.bar}: {hit ? "PASS" : "FAIL"}\n")
        if (!hit) {
            rc = 2
        }
    }
    return rc
}
