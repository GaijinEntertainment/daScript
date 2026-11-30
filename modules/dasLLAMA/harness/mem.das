options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require dasllama/dasllama_transformer   // umbrella fires each arch [init] registration; requiring dasllama_common directly would drop them

// Memory detector: loads a GGUF as fp32, then as q8, each in its own turn, and reports both the logical footprint (array
// bytes we hold) and the real context-heap high-water mark (heap_bytes_allocated) after each load.
//
//   bin/daslang -jit modules/dasLLAMA/dasllama_mem.das -- <model.gguf>

let DEFAULT_MODEL = "/Users/borisbatkin/Work/llama.cpp/models/tinyllama-1.1b-chat-v1.0.Q8_0.gguf"

def mb(b : int64) : double => double(b) / 1048576.0lf

def heap_mb() : double => double(int64(heap_bytes_allocated())) / 1048576.0lf

def report(tag : string; t : Model) {
    let f = footprint(t)
    print("  {tag}: heap {heap_mb()} MB | footprint {mb(f.total)} MB"
        + " (aux-fp32 {mb(f.aux_fp32_bytes)} | weight-fp32 {mb(f.weight_fp32_bytes)}"
        + " | q8 {mb(f.q8_bytes + f.q8_scale_bytes)}"
        + " | mx4 {mb(f.mx4_bytes + f.mx4_scale_bytes)})\n")
}

[export]
def main {
    var path = DEFAULT_MODEL
    let args = get_command_line_arguments()
    if (!empty(args)) {
        path = args[length(args) - 1]
    }
    print("model: {path}\n")
    print("heap at start: {heap_mb()} MB\n")

    print("--- load_gguf(.., QuantMode.fp32) ---\n")
    var t <- load_gguf(path, QuantMode.fp32)
    let c = t.config
    print("config: dim={c.dim} layers={c.n_layers} vocab={c.vocab_size} shared={c.shared_weights}\n")
    report("after fp32 load", t)
    delete t

    print("--- load_gguf(.., QuantMode.q8) ---\n")
    var tq <- load_gguf(path, QuantMode.q8)
    report("loaded as Q8", tq)
    delete tq
}
