options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// The W4A4 instrument: the same windows of a text through the CUDA home's FP4 tensor leaf (the window's activations
// quantized to e2m1 per token) and through the f16 tiles over the same nv4 weights, each window's next token scored off
// its last row - the perplexity of each arm, and the paired difference with its standard error: the activation
// quantization's own cost, the weights held equal. Needs DASLLAMA_GPU=1 DASLLAMA_CUDA=1 and an nv4 carrier the
// whole-model driver serves.
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 daslang -jit modules/dasLLAMA/harness/w4a4_ppl.das -- -m <nv4.gguf> --text wiki.test.raw

require dasllama/dasllama_transformer   // the umbrella's [init] registrations arm the llama arch and the CUDA home
require dasllama/dasllama_common
require dasllama/dasllama_core   // create_session, forward_prefill
require dasllama/dasllama_math
require dasllama/dasllama_gpu_resident
require dasllama/dasllama_cuda_decode   // set_cuda_mmq_pin - the two arms' knob
require ../tests/_resident_feed.das   // load_resident
require ../tests/_model_tier.das      // mirror_kv_dtype, target_logp
require ../tests/_compares.das        // argmax_of
require _ppl   // text_file_ids, mean_of, paired_delta
require daslib/clargs
require math

[CommandLineArgs]
struct Args {
    @clarg_short = "m"
    @clarg_doc = "GGUF model path: an nv4 carrier the CUDA whole-model driver serves"
    model : string

    @clarg_doc = "The text scored (wikitext-2's wiki.test.raw)"
    text : string

    @clarg_doc = "Windows scored, window w's prompt starting at token w x stride"
    windows : int = 400

    @clarg_doc = "A window's prompt length in tokens"
    ctx : int = 512

    @clarg_doc = "The token stride between windows"
    stride : int = 256

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

struct ArmScore {
    nll : array<float>   //! a window's negative log-likelihood of the token after its prompt
    hits : int64         //! the windows whose argmax was that token
}

//! every window's score under the MMQ knob at `pin`: `CUDA_MMQ_WINNERS` the FP4 leaf (W4A4), `CUDA_MMQ_OFF` the f16 tiles (weight-only)
def arm_score(tr : Model; ids : array<int64>; windows, ctx, stride, pin : int64) : ArmScore {
    set_cuda_mmq_pin(pin)
    let windows0 = cud_rdec_stats().windows
    var sc : ArmScore
    sc.nll |> reserve(windows)
    with_dasllama_jobque_() {
        for (w in range64(windows)) {
            let start = w * stride
            var prompt <- [for (i in range64(start, start + ctx)); ids[i]]
            var s <- create_session(tr, mirror_kv_dtype())
            forward_prefill(tr, s, prompt, ctx, 0l)
            let target = ids[start + ctx]
            sc.nll |> push(-target_logp(s.logits, target))
            if (argmax_of(s.logits) == target) {
                sc.hits++
            }
            delete s
            delete prompt
        }
    }
    verify(cud_rdec_stats().windows >= windows0 + windows, "w4a4_ppl: the CUDA window chain served fewer windows than scored - an arm ran on the CPU")
    set_cuda_mmq_pin(CUDA_MMQ_UNPINNED)
    return <- sc
}

[export, cold_path]
def main() : int {
    if (!jit_enabled()) {
        print("This instrument is JIT-only - run with: daslang -jit <file>\n")
        return 1
    }
    var r <- parse_args(type<Args>)
    if (r |> is_err) {
        print("error: {r |> unwrap_err}\n\n")
        print_help(get_command_info(type<Args>), "w4a4_ppl")
        return 1
    }
    let cfg <- r |> move_unwrap
    if (cfg.help || empty(cfg.model) || empty(cfg.text)) {
        print_help(get_command_info(type<Args>), "w4a4_ppl")
        return cfg.help ? 0 : 1
    }
    var tr <- load_resident(cfg.model, 1l, int64(cfg.ctx) + 8l)   // the context capped at a window: a session's K/V at the file's full context is gigabytes a window
    if (!moe_gpu_resident_active()) {
        print("the whole-model driver declined {cfg.model} (the load log names why)\n")
        return 1
    }
    var ids <- text_file_ids(tr, cfg.text)
    let ctx = int64(cfg.ctx)
    let stride = int64(cfg.stride)
    let windows = int64(cfg.windows)
    let need = (windows - 1l) * stride + ctx + 1l
    if (long_length(ids) < need) {
        panic("{cfg.text} tokenizes to {long_length(ids)} ids, under the {need} the windows need")
    }
    var w4a4 <- arm_score(tr, ids, windows, ctx, stride, CUDA_MMQ_WINNERS)
    var weight_only <- arm_score(tr, ids, windows, ctx, stride, CUDA_MMQ_OFF)
    let m_w4a4 = mean_of(w4a4.nll)
    let m_weight_only = mean_of(weight_only.nll)
    let d = paired_delta(w4a4.nll, weight_only.nll)
    print("W4A4 against weight-only on {cfg.model}: {cfg.windows} windows of {cfg.ctx} tokens, stride {cfg.stride}, the window's next token scored\n")
    print("  ppl  W4A4 (FP4 leaf) {exp(m_w4a4)}  weight-only (f16 tiles) {exp(m_weight_only)}  argmax hits {w4a4.hits} / {weight_only.hits}\n")
    print("  paired nll delta (W4A4 - weight-only) {d.mean} +- {d.se} = a ppl ratio of {exp(d.mean)}\n")
    delete w4a4
    delete weight_only
    delete ids
    delete tr
    return 0
}
