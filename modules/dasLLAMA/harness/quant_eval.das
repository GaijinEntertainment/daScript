options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require dasllama/dasllama_transformer   // umbrella fires each arch [init] registration; requiring dasllama_common directly would drop them
require dasllama/dasllama_spm
require dasllama/dasllama_convert
require dasllama/dasllama_math   // with_dasllama_jobque_
require daslib/jobque_boost
require math

// Quant-quality detector (curriculum step 6, position 0: measure before optimizing).
// Q8 is lossy, so "looks fine" is not a metric. Three numbers:
//   1. reconstruction error  — how far dequant(quant(w)) drifts from w (per weight)
//   2. divergence step        — first token where the real Q8 forward leaves fp32's output
//   3. coherence              — both stories printed, eyeball that Q8 still reads
let MODEL_PATH = "/Users/borisbatkin/Work/llama2.c/stories15M.bin"
let TOKENIZER_PATH = "/Users/borisbatkin/Work/llama2.c/tokenizer.bin"
let N_TOKENS = 64

def story(tk : SpmTokenizer; ids : array<int64>) {
    var prev = 1l
    for (id in ids) {
        print(decode(tk, prev, id))
        prev = id
    }
    print("\n")
}

[export]
def main {
    var t <- load_checkpoint(MODEL_PATH, QuantMode.fp32)
    let c = t.config
    let n = long_length(t.wblob)   // the big 2D weights — the part Q8 actually quantizes
    let tk <- load_tokenizer(TOKENIZER_PATH, c.vocab_size)

    // 1) reconstruction error over the quantized weights (per-weight Q8 round-trip)
    let qt <- quantize_q8_0(t.wblob, n)
    var deq : array<float>
    deq |> resize(n)
    dequantize_q8_0(qt, deq)
    let st = quant_error_stats(t.wblob, deq, n)
    let fp32_bytes = n * 4l
    let q8_bytes = long_length(qt.q) + long_length(qt.scales) * 4l
    print("=== Q8_0 reconstruction ({n} weights) ===\n")
    print("  mean |err|   {st.mean_abs_err}\n")
    print("  max  |err|   {st.max_abs_err}\n")
    print("  SNR          {st.snr_db} dB\n")
    print("  footprint    {fp32_bytes} -> {q8_bytes} bytes ({double(fp32_bytes) / double(q8_bytes)}x)\n")

    // 2) divergence: fp32 greedy vs the REAL Q8 forward, both from BOS, each form loaded in its own turn
    with_dasllama_jobque_() {
        var sref <- make_run_state(c)
        let ref_ids <- generate(t, sref, [1l], N_TOKENS)
        delete t
        var tq <- load_checkpoint(MODEL_PATH, QuantMode.q8)
        var sq <- make_run_state(tq.config)
        let q_ids <- generate(tq, sq, [1l], N_TOKENS)
        delete tq

        let m = min(length(ref_ids), length(q_ids))
        var diverge = -1
        for (i in range(m)) {
            if (ref_ids[i] != q_ids[i]) {
                diverge = i
                break
            }
        }
        print("=== divergence (greedy, {N_TOKENS} steps) ===\n")
        print("  fp32 emitted {length(ref_ids)}, Q8 emitted {length(q_ids)}\n")
        if (diverge < 0 && length(ref_ids) == length(q_ids)) {
            print("  Q8 matches fp32 token-for-token\n")
        } elif (diverge < 0) {
            print("  agree on first {m} tokens, then lengths differ\n")
        } else {
            print("  first divergence at token {diverge}\n")
        }

        // 3) coherence: print both stories
        print("=== fp32 ===\n")
        story(tk, ref_ids)
        print("=== Q8 ===\n")
        story(tk, q_ids)
    }
}
