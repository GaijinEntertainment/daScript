options gen2
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_kqformat
require llama/llama_file
require daslib/fio
require math
require strings
require _made_llama

//! what `open_llama` says of it
def private opened(t : T?; path : string; all : array<MadeTensor>; cut : int64 = 0l; keys : MadeKeys = MadeKeys()) : string {
    write_file(t, path, all, keys, cut)
    var inscope f <- open_llama(path, false)
    return clone_string(f.why)
}

[test(description = "A Llama file with a tensor past the end of what is mapped is refused naming the tensor, and the whole file is not")]
def test_llama_file_cut_short(t : T?) {
    var err = ""
    let dir_ = create_temp_directory("llama_file", err)
    t |> equal(err, "")
    let path = path_join(dir_, "made_llama.gguf")
    var inscope all <- made_tensors()
    t |> equal(opened(t, path, all), "", "control: the whole file")
    t |> success(find(opened(t, path, all, 1l), "rope_freqs.weight runs past") >= 0, "a byte short: the last tensor")
    t |> success(find(opened(t, path, all, ROPE * 4l + 1l), "output_norm.weight runs past") >= 0, "short of the tensor before it")
    for (off in [1000000l, -64l, 9223372036854775800l]) {
        var inscope moved := all
        moved[0].off = off
        t |> success(find(opened(t, path, moved), "blk.0.attn_q.weight runs past") >= 0, "a tensor at {off}")
    }
    var inscope short := all
    short[length(short) - 1].dims[0] = ROPE / 2l
    t |> success(find(opened(t, path, short), "rope_freqs.weight is not") >= 0, "rope factors of another head")
    rmdir_rec(dir_)
}

[test(description = "The rope's rows turn by each frequency over its factor where the file has factors, and by the frequency alone where it has none")]
def test_llama_file_rope(t : T?) {
    let path = path_join(test_temp_dir(), "made_rope.gguf")
    var inscope all <- made_tensors()
    let factors <- [1.0, 1.0, 1.5, 2.0, 4.0, 8.0, 16.0, 32.0]
    all[length(all) - 1].values := factors
    for (scaled in [true, false]) {
        if (!scaled) {
            all |> pop()
        }
        write_file(t, path, all, MadeKeys(scaling = scaled ? "llama3" : ""))
        var inscope f <- open_llama(path, false)
        t |> equal(f.why, "")
        var inscope cosines, sines : array<float>
        rope_rows(f, 64l, cosines, sines)
        var worst = 0.0
        for (at in [1l, 60l]) {
            for (j in range64(ROPE)) {
                let angle = double(at) / (pow(10000.0lf, double(j) / double(ROPE)) * (scaled ? double(factors[j]) : 1.0lf))
                worst = max(worst, max(abs(cosines[at * ROPE + j] - float(cos(angle))), abs(sines[at * ROPE + j] - float(sin(angle)))))
            }
        }
        t |> success(worst < 1.0e-4, "{scaled ? "with" : "without"} factors: off by {worst}")
        unmap(f.weights)
    }
}

[test(description = "A file of another architecture, without a key, or with a rope or a tensor nobody runs is refused for that")]
def test_llama_file_refused(t : T?) {
    let path = path_join(test_temp_dir(), "made_refused.gguf")
    var inscope all <- made_tensors()
    var inscope plain := all
    plain |> pop()
    for (keys, want in [MadeKeys(arch = "phi3"), MadeKeys(without = "block_count"), MadeKeys(scaling = "linear"), MadeKeys(rope = 8l)],
            ["the file is a phi3, not a llama", "the file has no llama.block_count", "linear rope scaling is not served", "a rope over part of a head"]) {
        let why = opened(t, path, plain, 0l, keys)
        t |> success(find(why, want) >= 0, "'{why}', '{want}' expected")
    }
    var inscope biased := plain
    biased |> emplace(MadeTensor(name = "blk.0.attn_q.bias", dims <- [DIM], kind = GGML_TYPE_F32, off = plain[length(plain) - 1].off + DIM * 4l))
    t |> success(find(opened(t, path, biased), "does not run: blk.0.attn_q.bias") >= 0)
}
