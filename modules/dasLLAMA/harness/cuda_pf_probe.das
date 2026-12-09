options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// A prompt's prefill on the CUDA home's whole-model driver, kernel by kernel: the wall of one prefill of --tokens tokens
// on a fresh session (the plain reading), then the same prefill again under the launch-timing rail, where every launch is
// waited, so each kernel's wall is its own and the rest of the wall is the host's - the expert stacks' copies to the
// card, the host's share of a streamed layer, the staging. The plan is the server's for one plain stream: the context
// asked whole, no speculation. The prompt is a paragraph of prose repeated to the asked length.
//
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 bin/daslang -jit modules/dasLLAMA/harness/cuda_pf_probe.das -- -m <gguf> [--tokens 4090] [--ctx 32768] [--floor 0.5]
//   DASLLAMA_GPU_PROF=1 DAS_LOG_LEVEL=info adds the streamed layers' lines (experts streamed a window, their bytes)

require dasllama/dasllama
require dasllama/dasllama_common            // make_run_state, eval_, encode
require dasllama/dasllama_math              // with_dasllama_jobque
require dasllama/dasllama_dflash            // set_gpu_resident_speculation_: the plan holds no verify rows
require dasllama/dasllama_gpu_resident      // gpu_resident_host_layers
require dasllama/dasllama_cuda_common       // cud_launch_timing, cud_sync
require dasllama/dasllama_gpu_knee          // set_cud_mmq_split_tgs
require _cuda_time                          // cuda_times_drop, cuda_times_report
require daslib/clargs
require daslib/fio                          // base_name
require math

[CommandLineArgs]
struct Args {
    @clarg_short = "m"
    @clarg_doc = "the model's GGUF (its first shard)"
    model : string
    @clarg_doc = "the prompt's length in tokens"
    tokens : int = 4090
    @clarg_doc = "the context asked of the driver, whole"
    ctx : int = 32768
    @clarg_doc = "kernels under this share of the timed sum, in percent, are left out of the report"
    floor : float = 0.5
    @clarg_doc = "the Q8_0 MMQ leaf's split grid (`cud_mmq_split_tgs`) in place of the box's raced one: 0 = no site splits"
    mmq_split : int = -1
    @clarg_doc = "print this help"
    help : bool
}

let PROSE = "The lighthouse keeper had kept a careful log for thirty years, noting the wind, the tide and every ship that passed the point. On the morning the supply boat failed to come he wrote the date, drew a line under it, and began to count what was left in the store room: flour, lamp oil, two tins of tea, a crate of apples going soft. "

//! `n` tokens of the prose, its ids repeated behind the model's opening token
def private prompt_of(m : Model; n : int64) : array<int64> {
    var body <- encode(m, PROSE, true)
    var ids : array<int64>
    ids |> reserve(n)
    var i = 0l
    let nb = long_length(body)
    while (long_length(ids) < n) {
        ids |> push(body[i == 0l ? 0l : 1l + (i - 1l) % (nb - 1l)])
        i++
    }
    delete body
    return <- ids
}

var private g_top = ""   //! the last prefill's three best logits, id and value: two runs of the probe agree where this line does

def private prefill_ms(m : Model; ids : array<int64>) : double {
    let kv = gpu_device_session_dtype()   // the armed mirror's codec: the driver serves no other session
    var s <- make_run_state(m.config, kv, kv)
    let t0 = ref_time_ticks()
    eval_(m, s, ids)
    cud_sync()
    let ms = double(get_time_usec(t0)) / 1000.0lf
    var best = fixed_array(-1, -1, -1)
    for (b in range(3)) {
        for (i in range(length(s.logits))) {
            continue if (i == best[0] || i == best[1])
            if (best[b] < 0 || s.logits[i] > s.logits[best[b]]) {
                best[b] = i
            }
        }
    }
    g_top = "{best[0]} {fmt(":.4f", s.logits[best[0]])}, {best[1]} {fmt(":.4f", s.logits[best[1]])}, {best[2]} {fmt(":.4f", s.logits[best[2]])}"
    delete s
    return ms
}

[export]
def main : int {
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help || empty(a.model)) {
        print_help(get_command_info(type<Args>), "cuda_pf_probe")
        return a.help ? 0 : 2
    }
    set_metal_mode(MetalMode.off)
    set_gpu_resident_regions(1l)
    if (a.mmq_split >= 0) {
        set_cud_mmq_split_tgs(int64(a.mmq_split))
    }
    set_gpu_ctx_max(int64(a.ctx))
    set_gpu_ctx_strict(true)
    set_gpu_resident_speculation_(false)
    with_dasllama_jobque() {
        var m <- load_model(a.model, QuantMode.q8)
        m.config.seq_len = min(m.config.seq_len, int64(a.ctx))
        let n = int64(a.tokens)
        var ids <- prompt_of(m, n)
        print("{base_name(a.model)}: {n} prompt tokens, {gpu_resident_host_layers()} routed layers' experts on the host\n")
        let warm = prefill_ms(m, ids)
        let plain = prefill_ms(m, ids)
        print("LOGITS the last row's three best, id and value: {g_top}\n")
        print("PLAIN prefill {fmt(":.1f", plain)} ms = {fmt(":.1f", double(n) * 1000.0lf / plain)} tok/s (the first, warming prefill {fmt(":.1f", warm)} ms)\n")
        cud_launch_timing(true)
        let timed_first = prefill_ms(m, ids)   // the rail's first prefill pays what a plain launch pays once and a replayed graph never did
        cuda_times_report("the rail's first prefill", 1l, 5.0lf, "ms in the timed launches of the rail's first prefill, whose wall was {fmt(":.1f", timed_first)} ms")
        let timed = prefill_ms(m, ids)
        cud_launch_timing(false)
        cuda_times_report("the prefill", 1l, double(a.floor), "ms in the timed launches of a prefill whose wall was {fmt(":.1f", timed)} ms")
        delete ids
        delete m
    }
    return 0
}
