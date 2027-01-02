options gen2
options stack = 1048576
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_gpu_knee   // the draft cut's setting
require dasllama/dasllama_chat_template
require dasllama/dasllama_gguf
require dasllama/dasllama_gpu_planes   // dev_image_bytes
require dasllama/dasllama_kqformat
require dasllama/dasllama_mint_only
require dasllama/dasllama_weight_file
require dasllama/dasllama_weight_image
require dasllama_llm/dasllama_llm
require _made_dflash
require _made_folder
require _made_qwen35
require qwen35/qwen35_dflash
require qwen35/qwen35_file
require qwen35/qwen35_card
require daslib/fio
require strings
require math

[test(description = "a Qwen3.5 file reads as its deltanets and its attentions, the two small gates as one plane whichever comes first, a drafting block left out")]
def test_qwen35_file_reads(t : T?) {
    with_a_made_path(t) $(path) {
        for (last, kind in ["ssm_beta", "ssm_alpha", "ssm_beta"], [GGML_TYPE_Q8_0, GGML_TYPE_Q8_0, GGML_TYPE_F32]) {
            var inscope all <- made_tensors(kind, last)
            var inscope f <- opened(t, path, all)
            t |> equal(f.why, "")
            t |> equal([for (y in f.layers); y.deltanet], [true, false])
            t |> equal([for (y in f.layers); y.nth], [0l, 0l])
            let gates = f.weights.planes[f.layers[0].v]
            t |> equal(f.layers[0].decay_first, last == "ssm_beta")
            t |> equal(gates.values, 64l * DIM, "both gates, and rows nobody reads up to the kernels' 64")
            t |> equal(gates.norm, kind == GGML_TYPE_F32)
            t |> equal(f.head, f.embed, "one table for the words in and out")
        }
        var inscope more <- made_tensors()
        more |> emplace(MadeTensor(name = "blk.2.nextn.eh_proj.weight", dims <- [DIM, DIM], kind = GGML_TYPE_Q8_0))
        place(more)
        var inscope drafting <- opened(t, path, more, 0l, 1l)
        t |> equal(drafting.why, "")
        t |> success(drafting.shape.drafts && length(drafting.layers) == 2)
        unmap(drafting.weights)     // Windows does not rewrite a file that is mapped
        var inscope plain <- opened(t, path, more)
        t |> success(find(plain.why, "does not run: blk.2.nextn") >= 0, "the same tensor in a file that says nothing of drafting")
    }
}

[test(description = "a drafting head reads the same from the model's own file and from one beside it, and is refused where a part of it is missing, where its layer is a deltanet and where the file beside has none")]
def test_qwen35_file_heads(t : T?) {
    with_a_made_path(t) $(path) {
        let beside = path_join(dir_name(path), "mtp-made_qwen35.gguf")
        var inscope head <- made_head()
        var inscope whole <- made_tensors()
        whole |> push_clone_from(head)
        place(whole)
        var inscope trunk <- made_tensors()
        for (own in [true, false]) {
            write_made(t, path, own ? whole : trunk, 0l, own ? 1l : 0l)
            write_made(t, beside, head, 0l, 1l)
            var inscope f <- open_qwen35(path, false, true, own ? "" : beside)
            t |> equal(f.why, "")
            t |> equal([f.shape.layers, long_length(f.layers)], [2l, 2l], "the head is none of the layers")
            t |> success(f.shape.drafts && !f.drafter.layer.deltanet)
            t |> equal(f.drafter.layer.nth, 1l, "its keys lie behind the one attention's")
            t |> equal([f.weights.planes[f.drafter.join].values, f.weights.planes[f.drafter.out_norm].values], [2l * DIM * DIM, DIM])
            t |> equal(f.weights.planes[f.drafter.join].shard, own ? 0 : 1)
            unmap(f.weights)
        }
        head |> emplace(MadeTensor(name = "output.weight", dims <- [DIM, DIM], kind = GGML_TYPE_Q8_0))
        place(head)
        write_made(t, beside, head, 0l, 1l)
        write_made(t, path, trunk, 0l, 0l, 8l, "nextn_predict_layers", 0l)
        var inscope counted <- open_qwen35(path, false, true, beside)
        t |> equal(counted.why, "", "a file that counts no heads of its own")
        t |> success(counted.shape.drafts)
        unmap(counted.weights)
        var inscope tied <- open_after(t, path, trunk, 0l, beside)
        t |> equal(tied.why, "")
        t |> equal(tied.head, tied.embed, "the table in the head's file is not this model's")
        unmap(tied.weights)
        var inscope twice <- open_after(t, path, whole, 1l, beside)
        t |> equal(twice.why, "the file has a drafting head of its own")
        unmap(twice.weights)
        write_made(t, beside, trunk)
        var inscope none <- open_after(t, path, trunk, 0l, beside)
        t |> equal(none.why, "mtp-made_qwen35.gguf has no drafting head")
        unmap(none.weights)
        var inscope gone <- open_after(t, path, trunk, 0l, path_join(dir_name(path), "nowhere.gguf"))
        t |> success(find(gone.why, "nowhere.gguf") >= 0, "'{gone.why}'")
        unmap(gone.weights)
        whole |> pop()
        var inscope part <- open_after(t, path, whole, 1l, "")
        t |> equal(part.why, "the file has no blk.2.nextn.eh_proj.weight")
        unmap(part.weights)
        var inscope recurrent <- made_tensors()
        recurrent |> push_clone_from(made_head("blk.0."))
        place(recurrent)
        var inscope wrong <- open_after(t, path, recurrent, 1l, "")
        t |> equal(wrong.why, "the drafting head's layer is a deltanet")
        unmap(wrong.weights)
    }
}

def private write_bytes(t : T?; path : string; b : array<uint8>) {
    fopen(path, "wb") $(f) {
        t |> equal(long_fwrite(f, b), long_length(b), "wrote {base_name(path)}")
    }
}

[test(description = "a driver that drafts finds the head published beside a model, whose planes come after the model's, its gates apart among them; one short of a part is left out of a model nobody asked drafts of and refused where somebody did")]
def test_qwen35_file_to_draft(t : T?) {
    with_a_made_path(t) $(path) {
        let beside = path_join(dir_name(path), "mtp-made_qwen35.gguf")
        var inscope trunk <- made_tensors()
        write_made(t, path, trunk)
        var inscope head <- made_head()
        write_made(t, beside, head, 0l, 1l)
        var inscope good <- open_to_draft(path, LlmSettings(), false, true) $(_f) => ""
        t |> equal(good.why, "")
        t |> success(good.shape.drafts, "a published head is found")
        let gate = good.layers[0].later
        t |> success(gate > 0 && int64(gate) < good.weights.apart, "gate {gate}, the head from {good.weights.apart} on")
        drop_head(good)
        t |> equal(long_length(good.weights.planes), good.weights.apart)
        unmap(good.weights)
        let drafter = path_join(dir_name(path), "block.gguf")
        write_dflash(t, drafter, made_shape(256l, 64l), [0l], [for (_ in range(256)); 1.0])
        var inscope unused <- open_to_draft(path, LlmSettings(drafter = drafter, drafts = 0l), false, true) $(_f) => ""
        t |> equal(unused.why, "")
        t |> equal(unused.beside, beside, "a block drafter nobody drafts with leaves the model the image it has with none named")
        unmap(unused.weights)
        head |> pop()
        place(head)
        write_made(t, beside, head, 0l, 1l)
        for (how, served in [LlmSettings(), LlmSettings(must_draft = true), LlmSettings(drafter = beside), LlmSettings(drafter = beside, drafts = 0l)], [true, false, false, true]) {
            var inscope f <- open_to_draft(path, how, false, true) $(_f) => ""
            t |> equal(empty(f.why), served, "'{f.why}', left out for '{f.headless}'")
            t |> success(!served || !f.shape.drafts)
            t |> equal(empty(f.headless), !served || how.drafts == 0l)
            unmap(f.weights)
        }
    }
}

[test(description = "a file whose keys end mid-way or hold another type is refused by name, the model's own and a drafting head's beside it alike")]
def test_qwen35_file_does_not_read(t : T?) {
    with_a_made_path(t) $(path) {
        let beside = path_join(dir_name(path), "mtp-made_qwen35.gguf")
        var inscope trunk <- made_tensors()
        var inscope odd : array<uint8>
        gguf_header(odd, 0ul, 2ul)
        gguf_kv_str(odd, "general.architecture", "qwen35")
        gguf_kv_str(odd, "qwen35.nextn_predict_layers", "one")
        gguf_pad_data(odd)
        for (keep, want in [long_length(odd), 70l], ["is not an integer", "damaged: "]) {
            odd |> resize(keep)
            write_bytes(t, beside, odd)
            var inscope f <- open_after(t, path, trunk, 0l, beside)
            t |> success(f.why |> starts_with("made_qwen35.gguf with mtp-made_qwen35.gguf cannot be read, ") && find(f.why, want) >= 0, "'{f.why}'")
            unmap(f.weights)
            var inscope own <- open_qwen35(beside, false)
            t |> success(!empty(own.why), "nor served as a model")
            unmap(own.weights)
        }
    }
}

def private open_after(t : T?; path : string; all : array<MadeTensor>; drafts : int64; beside : string) : Qwen35File {
    write_made(t, path, all, 0l, drafts)
    return <- open_qwen35(path, false, true, beside)
}

[test(description = "a Qwen3.5 file this family cannot run is refused by the name of the tensor or the key: cut short, gates in two formats, a number of the layers' own not in F32, a tensor missing, a rope, a scaling, sizes or layers that do not fit")]
def test_qwen35_file_refused(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope all <- made_tensors()
        var inscope cut <- opened(t, path, all, 1l)
        t |> success(find(cut.why, "blk.1.ffn_down.weight runs past") >= 0, cut.why)
        unmap(cut.weights)
        var inscope mixed := all
        mixed[1].kind = GGML_TYPE_Q4_0
        var inscope gates <- opened(t, path, mixed)
        t |> success(find(gates.why, "are not in one format") >= 0, gates.why)
        unmap(gates.weights)
        var inscope halves := all
        for (x in halves) {
            x.kind = x.name == "blk.0.ssm_a" ? GGML_TYPE_BF16 : x.kind
        }
        var inscope bf16 <- opened(t, path, halves)
        t |> success(find(bf16.why, "blk.0.ssm_a is stored as") >= 0, bf16.why)
        unmap(bf16.weights)
        var inscope less := all
        less |> pop()
        var inscope short <- opened(t, path, less)
        t |> equal(short.why, "the file has no blk.1.ffn_down.weight")
        unmap(short.weights)
        for (rope in [DIM + 2l, 7l]) {
            var inscope wide <- opened(t, path, all, 0l, 0l, rope)
            t |> success(find(wide.why, "a rope over {rope} of a head's {DIM}") >= 0, wide.why)
            unmap(wide.weights)
        }
        for (key, said, scaling, want in ["", "ssm.inner_size", "nextn_predict_layers", "ssm.conv_kernel"], [0l, 100l, 2l, 0l], ["yarn", "none", "none", "none"],
                ["yarn rope scaling is not served", "do not make the file's inner size", "2 of the file's 2 layers are for drafting", "qwen35.ssm.conv_kernel is 0"]) {
            var inscope odd <- opened(t, path, all, 0l, 0l, 8l, key, said, scaling)
            t |> success(find(odd.why, want) >= 0, "'{odd.why}', '{want}' expected")
            unmap(odd.weights)
        }
    }
}

[test(description = "a weight's own scale is read with it, the activations' beside it left alone; a scale on a format that has no place for one is refused, and weights in floats are read as such")]
def test_qwen35_file_scales(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope pairs <- made_tensors()
        pairs |> emplace(MadeTensor(name = "blk.1.ffn_up.scale", dims <- [2l], kind = GGML_TYPE_F32))
        place(pairs)
        var inscope paired <- opened(t, path, pairs)
        t |> equal(paired.why, "blk.1.ffn_up.scale is not one F32 value")
        unmap(paired.weights)
        for (kind in [GGML_TYPE_NVFP4, GGML_TYPE_Q8_0]) {
            var inscope all <- made_tensors(GGML_TYPE_BF16)
            for (x in all) {
                x.kind = x.name == "blk.1.ffn_up.weight" ? kind : x.kind
            }
            all |> emplace(MadeTensor(name = "blk.1.ffn_up.scale", dims <- [1l], kind = GGML_TYPE_F32, value = 0.25))
            all |> emplace(MadeTensor(name = "blk.1.ffn_up.input_scale", dims <- [1l], kind = GGML_TYPE_F32, value = 3.0))
            place(all)
            var inscope f <- opened(t, path, all)
            if (kind == GGML_TYPE_NVFP4) {
                t |> equal(f.why, "")
                t |> equal(f.weights.planes[f.layers[1].up].scale, 0.25)
                t |> equal(f.weights.planes[f.layers[1].gate].scale, 1.0)
                let gates = f.weights.planes[f.layers[0].v]
                t |> equal(gates.floats, GGML_TYPE_BF16)
                t |> equal(gates.fmt, KqFmt.q8)
                t |> equal(f.weights.planes[f.layers[0].q].floats, -1)
            } else {
                t |> success(find(f.why, "blk.1.ffn_up.weight has a scale of its own") >= 0, f.why)
            }
            unmap(f.weights)
        }
    }
}

[test(description = "for a home that bakes the gates apart quantized ones are a plane each, each with its own scale, whichever the file has first, and F32 ones stay one run")]
def test_qwen35_file_split_gates(t : T?) {
    with_a_made_path(t) $(path) {
        for (last, kind in ["ssm_beta", "ssm_alpha", "ssm_beta"], [GGML_TYPE_NVFP4, GGML_TYPE_NVFP4, GGML_TYPE_F32]) {
            var inscope all <- made_tensors(kind, last)
            let scaled = kind == GGML_TYPE_NVFP4
            if (scaled) {
                all |> emplace(MadeTensor(name = "blk.0.ssm_alpha.scale", dims <- [1l], kind = GGML_TYPE_F32, value = 0.5))
                all |> emplace(MadeTensor(name = "blk.0.ssm_beta.scale", dims <- [1l], kind = GGML_TYPE_F32, value = 0.25))
                place(all)
            }
            var inscope f <- opened(t, path, all)
            t |> equal(f.why, "")
            let planes = length(f.weights.planes)
            split_gates(f)
            let y = f.layers[0]
            let first = f.weights.planes[y.v]
            if (scaled) {
                t |> equal(length(f.weights.planes), planes + 1)
                let later = f.weights.planes[y.later]
                t |> equal(first.values, HEADS * DIM)
                t |> equal(later.values, HEADS * DIM)
                t |> equal(later.off - first.off, uint64(all[1].off - all[0].off), "where the file has it")
                t |> equal(first.scale, last == "ssm_beta" ? 0.5 : 0.25)
                t |> equal(later.scale, last == "ssm_beta" ? 0.25 : 0.5)
            } else {
                t |> equal(length(f.weights.planes), planes)
                t |> equal(first.values, 2l * HEADS * DIM, "both gates")
            }
            unmap(f.weights)
        }
    }
}

//! the bytes of `values` values of plane `i`, from value `at` on
def private plane_bytes(f : WeightFile; i : int; at, values : int64) : array<uint8> {
    let p = f.planes[i]
    var out : array<uint8>
    out |> resize(int64(disk_bytes(p, values)))
    unsafe {
        memcpy(addr(out[0]), reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off + disk_bytes(p, at)), long_length(out))
    }
    return <- out
}

//! layer 0's decay gate, or its write gate, wherever the file's planes have it
def private gate_bytes(f : Qwen35File; decay : bool) : array<uint8> {
    let one = HEADS * DIM
    let y = f.layers[0]
    let first = decay == y.decay_first
    return <- y.later > 0 ? plane_bytes(f.weights, first ? y.v : y.later, 0l, one) : plane_bytes(f.weights, y.v, first ? 0l : one, one)
}

[test(description = "a model in two parts has the weights of the whole one wherever it is cut: its two gates as one run, or a plane each for a home that takes them apart, and a layer's head norms in one part")]
def test_qwen35_file_cut(t : T?) {
    with_a_made_path(t) $(path) {
        let first = path_join(dir_name(path), "cut-00001-of-00002.gguf")
        let second = path_join(dir_name(path), "cut-00002-of-00002.gguf")
        for (kind, last, split in [GGML_TYPE_Q8_0, GGML_TYPE_Q8_0, GGML_TYPE_F32], ["ssm_beta", "ssm_alpha", "ssm_beta"], [false, true, true]) {
            var inscope all <- made_tensors(kind, last)
            for (x, i in all, count(1)) {
                x.value = float(i)
            }
            write_made(t, path, all)
            var inscope whole <- open_qwen35(path, false, false, "", split)
            t |> equal(whole.why, "")
            for (at in range(1, length(all))) {
                for (part, from, to in [first, second], [0, at], [at, length(all)]) {
                    var inscope some <- [for (i in range(from, to)); clone_to_move(all[i])]
                    place(some)
                    write_made(t, part, some)
                }
                var inscope f <- open_qwen35(first, false, false, "", split)
                t |> equal(f.why, "", "cut ahead of {all[at].name}")
                let y = f.layers[0]
                t |> equal(gate_bytes(f, true), gate_bytes(whole, true), "the decay gate, cut ahead of {all[at].name}")
                t |> equal(gate_bytes(f, false), gate_bytes(whole, false), "the write gate, cut ahead of {all[at].name}")
                t |> equal(f.weights.planes[f.layers[1].q_norm].shard, f.weights.planes[f.layers[1].k_norm].shard, "the head norms, cut ahead of {all[at].name}")
                for (p, i in whole.weights.planes, count()) {
                    continue if (i == y.v || y.later > 0 && i == y.later)
                    t |> equal(plane_bytes(f.weights, i, 0l, p.values), plane_bytes(whole.weights, i, 0l, p.values), "plane {i}, cut ahead of {all[at].name}")
                }
                unmap(f.weights)     // Windows does not rewrite a file that is mapped
            }
            unmap(whole.weights)
        }
    }
}

[test(description = "a file with something between a layer's two gates, or with the gates last in it, has the weights of one that has them side by side")]
def test_qwen35_file_gates_apart(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope plain <- made_tensors()
        for (x, i in plain, count(1)) {
            x.value = float(i)
        }
        write_made(t, path, plain)
        var inscope whole <- open_qwen35(path, false, false)
        t |> equal(whole.why, "")
        let decay <- gate_bytes(whole, true)
        let write <- gate_bytes(whole, false)
        unmap(whole.weights)
        let n = length(plain)
        for (what, order in ["a tensor between them", "both last"], [[for(i in range(n)); i == 1 ? 2 : i == 2 ? 1 : i], [for (i in range(n)); (i + 2) % n]]) {
            var inscope all <- [for (i in order); clone_to_move(plain[i])]
            place(all)
            write_made(t, path, all)
            var inscope f <- open_qwen35(path, false, false)
            t |> equal(f.why, "", what)
            t |> equal(gate_bytes(f, true), decay, "the decay gate, {what}")
            t |> equal(gate_bytes(f, false), write, "the write gate, {what}")
            unmap(f.weights)
        }
    }
}

[test(description = "a file whose every layer is an attention is refused by name: the drivers lay out the deltanets' states")]
def test_qwen35_file_attentions_alone(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope all <- [for (x in made_tensors()); clone_to_move(x); where !(x.name |> starts_with("blk.0."))]
        var inscope first <- [for (x in all); clone_to_move(x); where x.name |> starts_with("blk.1.")]
        for (x in first) {
            x.name = "blk.0.{x.name |> slice(6)}"
        }
        all |> emplace_from(first)
        place(all)
        var inscope f <- opened(t, path, all)
        t |> success(find(f.why, "no deltanet") >= 0, "'{f.why}'")
        unmap(f.weights)
    }
}

[test(description = "a file the reader takes and a card's kernels do not is refused for what the kernels lack: a head, a state, taps, value heads, the last layer, a growing state, a format")]
def test_qwen35_card_refuses(t : T?) {
    refused_by(t, false, @(f : Qwen35File) => refuse_qwen35_card(f, "home"))
}

[test(description = "the check the cards share does not refuse rows of 32 values")]
def test_qwen35_card_rows(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope f <- opened(t, path, made_tensors())
        f.shape.head = 256l
        f.shape.state = 128l
        t |> equal(refuse_qwen35_card(f, "Vulkan"), "")
        unmap(f.weights)
    }
}

//! `f`, which a card serves, and then not: a table whose rows are no whole blocks, one no kernel looks up, a plane none multiplies
def private card_drafter_refused(t : T?; var f : DflashFile) {
    t |> equal(refuse_dflash_card(f, "Vulkan"), "")
    var table_ & = unsafe(f.weights.planes[f.after])
    table_.fmt = KqFmt.k4
    t |> equal(refuse_dflash_card(f, "Vulkan"), "a selector's table in rows of 64 values: whole blocks of 256 are served")
    f.shape.rank = 256l
    t |> equal(refuse_dflash_card(f, "Vulkan"), "")
    table_.fmt = KqFmt.q40
    t |> equal(refuse_dflash_card(f, "Vulkan"), "no Vulkan kernel looks rows up in a codebook of q40 weights")
    table_.fmt = KqFmt.q8
    f.weights.planes[f.join].fmt = KqFmt.mx4
    t |> equal(refuse_dflash_card(f, "Vulkan"), "no Vulkan kernels multiply mx4 weights")
    f.weights.planes[f.join].fmt = KqFmt.q8
    f.shape.rank = 64l
    let head = f.shape.head
    f.shape.head = 114l
    t |> equal(refuse_dflash_card(f, "Vulkan"), "a head of 114 values: multiples of 4 up to 256 are served")
    f.shape.head = head
    let window = f.shape.window
    f.shape.window = 4096l
    let refused = refuse_dflash_card(f, "Vulkan")
    t |> success(find(refused, "a window of 4096 positions") >= 0 && find(refused, "up to 2304 keys") >= 0, refused)
    f.shape.window = window
}

[test(description = "weights that would fill a card are refused ahead of their bake, those with a byte to spare are not; what goes beside them is counted, a drafting head that is not to draft, or a drafter does in its place, is not")]
def test_qwen35_unbaked_refused(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope trunk <- made_tensors()
        write_made(t, path, trunk)
        var inscope head <- made_head()
        write_made(t, path_join(dir_name(path), "mtp-made_qwen35.gguf"), head, 0l, 1l)
        for (drafts, blocks in [-1l, 0l, -1l], [false, false, true]) {
            var inscope f <- open_to_draft(path, LlmSettings(), false, true) $(_f) => ""
            t |> equal(f.why, "")
            let whole = dev_image_bytes(f.weights)
            let how = LlmSettings(drafts = drafts, drafter = "a head's file, or a block drafter's")
            t |> equal(refuse_unbaked(f, how, blocks, 0ul, ~0ul, whole + 1ul), "")
            t |> success(!empty(refuse_unbaked(f, how, blocks, whole, ~0ul, whole + 1ul)), "with as much again beside it")
            t |> equal(empty(refuse_unbaked(f, how, blocks, 0ul, ~0ul, whole)), drafts == 0l || blocks, "{drafts} drafts, a block drafter: {blocks}, the whole file's bytes")
            t |> success(find(refuse_unbaked(f, how, blocks, 0ul, ~0ul, 1ul), "the card has 0 MB to give") >= 0, "a byte")
            unmap(f.weights)
        }
    }
}

[test(description = "a card's plan has room for a block drafter's ring a stream, and for neither the rows nor the place a drafting head would have")]
def test_qwen35_ring_planned(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope f <- opened(t, path, made_tensors())
        t |> equal(f.why, "")
        let how = LlmSettings(ctx = 64l, streams = 3l, checkpoints = 0l)
        let plain = plan_card(f, how, 1ul << 30ul, 0ul)
        let ringed = plan_card(f, how, 1ul << 30ul, 0ul, false, 4096ul, 8l)
        let headed = plan_card(f, how, 1ul << 30ul, 0ul, true, 0ul, 8l)
        t |> equal([plain.why, ringed.why, headed.why], ["", "", ""])
        t |> equal(ringed.streams_bytes, plain.streams_bytes + 3ul * 4096ul)
        t |> equal(headed.streams_bytes, plain.streams_bytes + 3ul * (64ul * 2ul * row_bytes(f.shape, KVDtype.f16) + uint64(f.shape.dim) * 4ul), "a head has rows of its own and the model's last one")
        t |> equal(ringed.gpu_bytes - ringed.streams_bytes, headed.gpu_bytes - headed.streams_bytes, "the rows of a round have a state each, whatever drafts them")
        t |> equal(ringed.gpu_bytes - ringed.streams_bytes, plain.gpu_bytes - plain.streams_bytes + 8ul * (state_bytes(f.shape, f) + history_bytes(f.shape, f)), "... on a card that asks for them")
        t |> equal(plan_card(f, how, ringed.gpu_bytes, 0ul, false, 4096ul, 8l).why, "", "room for no more")
        t |> success(!empty(plan_card(f, how, ringed.gpu_bytes - 1ul, 0ul, false, 4096ul, 8l).why), "a byte short")
        var roomy := how
        roomy.extra_tokens = int64((1ul << 30ul) / row_bytes(f.shape, KVDtype.f16))      // two planes of them: twice the card
        roomy.extra_checkpoints = 1l
        t |> success(find(plan_card(f, roomy, 1ul << 30ul, 0ul).why, "gpu memory holds") >= 0, "an extra cache larger than the card, on it")
        roomy.extra_host = true
        t |> equal(plan_card(f, roomy, 1ul << 30ul, 0ul).why, "", "... and in main memory")
        roomy.extra_tokens = 1l << 50l
        t |> success(find(plan_card(f, roomy, 1ul << 30ul, 0ul).why, "host memory holds") >= 0, "one no machine has room for")
        t |> success(find(plan_card(f, how, 1ul << 60ul, 0ul, false, 0ul, 1l << 30l).why, "states are more than a step's kernel reaches") >= 0, "a round's rows among them")
        roomy.extra_host = false
        roomy.extra_tokens = 256l
        roomy.extra_checkpoints = 1l << 30l
        t |> equal(plan_card(f, roomy, 1ul << 60ul, 0ul, false, 0ul, 8l).why, "", "the extra cache's states are no part of what it reaches")
        unmap(f.weights)
    }
}

[test(description = "a card that loads keys 16 rows at a time has contexts of whole sixteens, typed or not, inside a model's limit that is none, and refuses one past it by the model's own number")]
def test_qwen35_fragments_planned(t : T?) {
    with_a_made_path(t) $(path) {
        write_made(t, path, made_tensors(), [key = "context_length", said = 1000l])
        var inscope f <- open_qwen35(path, false)
        t |> equal(f.why, "")
        for (typed, whole, plain in [0l, 195l, 208l, 996l, 1000l], [992l, 208l, 208l, 992l, 992l], [1000l, 195l, 208l, 996l, 1000l]) {
            let how = LlmSettings(ctx = typed, streams = 2l, checkpoints = 0l)
            t |> equal(plan_card(f, how, 1ul << 30ul, 0ul, [fragment = 16l]).ctx, whole, "{typed} on such a card")
            t |> equal(plan_card(f, how, 1ul << 30ul, 0ul).ctx, plain, "{typed} on any other")
        }
        t |> success(find(plan_card(f, LlmSettings(ctx = 1001l), 1ul << 30ul, 0ul, [fragment = 16l]).why, "1001 is past the model's 1000") >= 0)
        unmap(f.weights)
    }
}

[test(description = "a card's plan counts a cache of blocks at their bytes, 34 or 18 a 32 values, and once on the GPU one attention's rows of one stream as halves")]
def test_qwen35_cache_planned(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope f <- opened(t, path, made_tensors())
        t |> equal(f.why, "")
        var how = LlmSettings(ctx = 64l, streams = 3l, checkpoints = 0l)
        let halves = plan_card(f, how, 1ul << 30ul, 0ul)
        let values = 2ul * uint64(attentions_of(f, false) * kv_dim(f.shape))      // a token's
        for (kv, bytes in [KVDtype.f16, KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4], [64ul, 34ul, 18ul, 18ul]) {
            how.kv = kv
            for (unpacks in [false, true]) {
                let p = plan_card(f, how, 1ul << 30ul, 0ul, false, 0ul, 0l, unpacks)
                t |> equal(p.why, "")
                t |> equal(halves.streams_bytes - p.streams_bytes, 3ul * 64ul * values / 32ul * (64ul - bytes), "{kv}: the streams' rows")
                let beside = unpacks && kv != KVDtype.f16 ? 64ul * 2ul * row_bytes(f.shape, KVDtype.f16) : 0ul
                t |> equal(p.gpu_bytes - p.streams_bytes, halves.gpu_bytes - halves.streams_bytes + beside, "{kv}, a card that unpacks {unpacks}: beside them")
            }
        }
        unmap(f.weights)
    }
}

[test(description = "a block drafter's file reads as its layers, its tables as codebooks, and is refused by name where it is another model's or this family has no kernels for it")]
def test_dflash_file(t : T?) {
    with_a_made_path(t) $(path) {
        let trunk = Qwen35Shape(layers = 6l, dim = 256l, vocab = 64l)
        let s = made_shape(256l, 64l)
        var inscope norm <- [for (_ in range(256)); 1.0]
        write_dflash(t, path, s, [1l, 5l], norm)
        t |> success(is_dflash(path))
        var inscope f <- open_dflash(path, trunk)
        t |> equal(f.why, "")
        t |> equal(f.reads, [1l, 5l])
        t |> equal([f.shape.rows, f.shape.window, f.shape.rank, f.shape.top, f.shape.mask, mix_dim(f.shape)], [8l, 256l, 64l, 4l, 3l, 16l])
        t |> equal(length(f.layers), 1)
        t |> equal([for (p, i in f.weights.planes, count()); i; where p.book], [f.before, f.after], "the tables are codebooks")
        t |> equal(f.weights.planes[f.join].n, 512l, "a row of each layer read, side by side")
        card_drafter_refused(t, f)
        unmap(f.weights)            // Windows does not rewrite a file that is mapped
        for (wrong, want in [MadeWrong(key = "conv_kernel_size", said = 3l), MadeWrong(key = "block_size", said = 1l), MadeWrong(key = "selector_top_k"), MadeWrong(key = "mask", said = 64l),
                MadeWrong(key = "attention.head_count_kv", said = 3l), MadeWrong(without = "blk.0.ffn_conv_proj.weight"), MadeWrong(without = "selector_successor.weight"), MadeWrong(more = "blk.0.attn_bias"),
                MadeWrong(also = "scaling"), MadeWrong(also = "whole")],
                ["a mix of 3 rows", "a block of 1 rows", "selector_top_k is 0", "no token stands", "2 heads over 3", "ffn_conv_proj", "selector_successor", "attn_bias",
                "yarn rope scaling", "over the whole context"]) {
            write_dflash(t, path, s, [1l, 5l], norm, wrong)
            var inscope bad <- open_dflash(path, trunk)
            t |> success(find(bad.why, want) >= 0, "'{bad.why}'")
        }
        for (reads, want in [[1l, 6l], [5l, 1l]], ["reads layer 7 of a model of 6", "reads layer 2"]) {
            write_dflash(t, path, s, reads, norm)
            var inscope bad <- open_dflash(path, trunk)
            t |> success(find(bad.why, want) >= 0, "'{bad.why}'")
        }
        write_dflash(t, path, s, [1l], norm)
        var inscope other <- open_dflash(path, Qwen35Shape(layers = 6l, dim = 128l, vocab = 64l))
        t |> success(find(other.why, "drafts for a model of 256") >= 0, "'{other.why}'")
        let how = without_dflash(LlmSettings(drafter = path, must_draft = true))
        t |> success(empty(how.drafter) && how.drafts == 0l && !how.must_draft, "the model itself is opened as with no drafter")
        t |> equal(without_dflash(LlmSettings(drafter = "head.gguf", drafts = 2l)).drafter, "head.gguf", "a head is left named")
    }
}

[test(description = "a draft is picked from as many of the lowest ids as DASLLAMA_DRAFT_ROWS says, from every one at all or past the vocabulary, and from the family's own number at auto")]
def test_qwen35_file_draft_ids(t : T?) {
    let shape = Qwen35Shape(vocab = 248320l)
    for (said, want in ["4096", "all", "300000", "auto"], [4096l, 248320l, 248320l, 98304l]) {
        with_draft_rows_said(said) {
            t |> equal(draft_ids(shape), want, "asked for {said}")
        }
    }
}

[test(description = "of a block's drafts a round scores the first and those behind it while the odds that all so far stand are 0.15 or more")]
def test_qwen35_drafts_scored(t : T?) {
    var sure : float[int(STEP_ROWS)]
    for (s in sure) {
        s = 1.0
    }
    t |> equal([drafts_to_score(sure, 7l), drafts_to_score(sure, 1l)], [7l, 1l], "a drafter that is sure of all")
    sure[3] = 0.5
    sure[4] = 0.32
    sure[5] = 0.9
    t |> equal([drafts_to_score(sure, 7l), drafts_to_score(sure, 4l)], [5l, 4l], "the fifth brings the odds to 0.16, the sixth to 0.144")
    sure[0] = 0.01
    t |> equal(drafts_to_score(sure, 7l), 1l, "the first is scored however unsure")
}

[test(description = "a drafter's rows that still stand after a stream went back, and past a gap")]
def test_dflash_rows_seen(t : T?) {
    let s = made_shape(256l, 64l)
    var seen = DflashSeen()
    for (pos, rows, lo, first in [0l, 100l, 90l, 300l, 296l, 0l, 50l], [100l, 8l, 210l, 8l, 1l, 20l, 10l], [0l, 0l, 0l, 44l, 52l, 0l, 50l], [0l, 0l, 0l, 52l, 52l, 0l, 50l]) {
        go_on(seen, pos, s.window)
        t |> equal([seen.lo, seen.to], [lo, pos], "on from {pos}")
        t |> equal(first_seen(seen, s, pos), first, "a block from {pos}")
        seen.to = pos + rows
    }
}

//! ... of a plane in floats, each row read by itself, as a bake reads the pieces of a large one
[mint_only(root = true, description = "a test reads what a bake makes of a folder")]
def private row_by_row(f : WeightFile; at : int) : array<float> {
    let p = f.planes[at]
    var out : array<float>
    out |> reserve(p.values)
    var inscope @exact_size row : array<float>
    for (r in range64(p.values / p.n)) {
        plane_rows(f, p, r, 1l, row)
        out |> push_from(row)
    }
    return <- out
}

//! plane `at` is the folder's tensors `names` end to end, zeros behind them: row `r` is a tensor's row `rows[r]`, piece `s` of a row its piece `pieces[s]`;
//! plane `factors` has one over each tensor
def private from_folder(t : T?; f : WeightFile; kind : FolderKind; at : int; names : array<string>; rows, pieces : array<int64>; factors : int = -1) {
    var inscope have <- plane_values(f, at)
    if (f.planes[at].floats >= 0) {
        t |> equal(row_by_row(f, at), have, "{kind}, {names[0]}: a row at a time")
    }
    var inscope all <- folder_tensors(kind)
    var inscope routed <- folder_tensors(kind, true)
    all |> push_from(routed)
    var inscope over <- factors >= 0 ? f32_values(f, factors) : [for (_x in names); 1.0]
    let n = f.planes[at].n
    let piece = empty(pieces) ? n : n / long_length(pieces)
    var wrong, seen = 0l
    for (name, factor in names, over) {
        let x = all[find_index_if(all) $(x) => x.name == name]
        for (r in range64(x.cols == 0l ? 1l : x.rows)) {
            let row = r < long_length(rows) ? rows[r] : r
            for (c in range64(n)) {
                let col = empty(pieces) ? c : pieces[c / piece] * piece + c % piece
                let v = have[seen + c] * factor
                wrong += abs(v - folder_value(x, kind, row * n + col)) > 1.0e-6 * abs(v) ? 1l : 0l
            }
            seen += n
        }
    }
    t |> equal(wrong, 0l, "{kind}, {names[0]}: weights that are not the folder's, of {seen}")
    var behind = 0.0
    for (i in range64(seen, long_length(have))) {
        behind += abs(have[i])
    }
    t |> equal(behind, 0.0, "{kind}, {names[0]}: zeros behind them")
}

[test(description = "a safetensors folder reads as a file of the same model does, its value heads put in our order, in halves, in NVFP4 with FP8 and in MLX's 4 bits; its drafting head is its own, whatever file lies beside it, and its two gates are one plane or two")]
def test_qwen35_file_folder(t : T?) {
    let heads <- [0l, 2l, 1l, 3l]           // of two groups of two, first the first of each
    let value_rows <- [for (r in range64(FOLDER_VALUES)); heads[r / 64l] * 64l + r % 64l]
    let mixed_rows <- [for (r in range64(FOLDER_MIXED)); r < 256l ? r : 256l + value_rows[r - 256l]]
    let kept : array<int64>
    in_a_made_folder(t) $(path) {
        t |> equal(weights_arch(path), "", "no folder of a model yet")
        fwrite(path_join(dir_name(path), "mtp-made-Q8_0.gguf"), "x")
        t |> success(!empty(mtp_head_sidecar(path)), "a head's file beside it, which a model in a file would take")
        for (kind in [FolderKind.halves, FolderKind.nvfp4, FolderKind.affine]) {
            write_folder(t, path, kind)
            t |> equal(weights_arch(path), "qwen35")
            t |> success(!is_dflash(path))
            let p = kind == FolderKind.affine ? "language_model.model." : "model.language_model."
            for (split in [false, true]) {
                var inscope f <- open_to_draft(path, LlmSettings(), false, split) $(_f) => ""
                t |> equal(f.why, "")
                return if (!empty(f.why))
                t |> success(f.shape.drafts && empty(f.beside), "its own drafting head")
                t |> equal([f.shape.layers, f.shape.dim, f.shape.value_heads, f.shape.key_heads, f.shape.rope], [2l, 64l, 4l, 2l, 16l])
                let w & = unsafe(f.weights)
                let y = f.layers[0]
                let net = "{p}layers.0.linear_attn."
                from_folder(t, w, kind, y.q, ["{net}in_proj_qkv"], mixed_rows, kept)
                from_folder(t, w, kind, y.k, ["{net}in_proj_z"], value_rows, kept)
                from_folder(t, w, kind, y.o, ["{net}out_proj"], kept, heads)
                from_folder(t, w, kind, y.conv, ["{net}conv1d"], mixed_rows, kept)
                t |> success(y.decay_first)
                if (split) {
                    from_folder(t, w, kind, y.v, ["{net}in_proj_a"], heads, kept)
                    from_folder(t, w, kind, y.later, ["{net}in_proj_b"], heads, kept)
                } else {
                    t |> equal(w.planes[y.v].values, 64l * FOLDER_DIM)
                    from_folder(t, w, kind, y.v, ["{net}in_proj_a", "{net}in_proj_b"], heads, kept)
                }
                t |> equal([for (v in plane_values(w, y.decay_bias)); v], [for (h in heads); folder_decay(h)])
                for (at, name in [f.embed, f.out_norm, y.attn_norm, y.up, f.layers[1].q, f.layers[1].q_norm, f.layers[1].down],
                        ["embed_tokens", "norm", "layers.0.input_layernorm", "layers.0.mlp.up_proj", "layers.1.self_attn.q_proj", "layers.1.self_attn.q_norm", "layers.1.mlp.down_proj"]) {
                    from_folder(t, w, kind, at, ["{p}{name}"], kept, kept)
                }
                for (at, name in [f.drafter.join, f.drafter.layer.k, f.drafter.token_norm, f.drafter.out_norm], ["fc", "layers.0.self_attn.k_proj", "pre_fc_norm_embedding", "norm"]) {
                    from_folder(t, w, kind, at, ["mtp.{name}"], kept, kept)
                }
                unmap(f.weights)
            }
        }
    }
}

[test(description = "a folder with routed experts reads as a file does, in NVFP4 with a tensor an expert and in MLX's 4 bits with one for all, its routers in codes: one plane of every expert's rows, a row of the factors they have, and the router's floats. A drafting head's experts, a tensor an expert in 4 bits by 32s, read alike, and opening converts none of them")]
def test_qwen35_file_folder_routed(t : T?) {
    let kept : array<int64>
    in_a_made_folder(t) $(path) {
        for (kind in [FolderKind.nvfp4, FolderKind.affine]) {
            write_folder(t, path, kind, FolderWrong(), true)
            t |> equal(weights_arch(path), "qwen35moe")
            let headed = kind == FolderKind.affine
            var inscope f <- open_qwen35(path, false, headed, "", false, ARCH_ROUTED)
            t |> equal(f.why, "")
            return if (!empty(f.why))
            t |> equal([f.shape.layers, f.shape.experts, f.shape.picked, f.shape.expert_ffn], [2l, FOLDER_EXPERTS, FOLDER_PICKED, FOLDER_EXPERT])
            if (headed) {
                let own = f.drafter.layer
                for (at, name in [own.expert_gate, own.expert_up, own.expert_down], ["gate_proj", "up_proj", "down_proj"]) {
                    let q & = unsafe(f.weights.planes[at])
                    t |> equal(q.fmt, KqFmt.q51)
                    t |> success(!f.weights.shards[q.shard].made, "{name}: where the folder has it")
                    from_folder(t, f.weights, kind, at, [for (e in range64(FOLDER_EXPERTS)); "mtp.layers.0.mlp.experts.{e}.{name}"], kept, kept)
                }
            }
            for (y, l in f.layers, count()) {
                let p = "{kind == FolderKind.affine ? "language_model.model." : "model.language_model."}layers.{l}.mlp."
                t |> equal([for (at in [y.router, y.shared_gate]); f.weights.planes[at].exact], [true, true], "whole floats where a home has them so")
                from_folder(t, f.weights, kind, y.router, ["{p}gate"], kept, kept)
                from_folder(t, f.weights, kind, y.shared_gate, ["{p}shared_expert_gate"], kept, kept)
                from_folder(t, f.weights, kind, y.up, ["{p}shared_expert.up_proj"], kept, kept)
                for (at, factors, name in [y.expert_gate, y.expert_up, y.expert_down], [y.expert_gate_scales, y.expert_up_scales, y.expert_down_scales], ["gate_proj", "up_proj", "down_proj"]) {
                    t |> equal(factors >= 0, kind == FolderKind.nvfp4)
                    var inscope names <- kind == FolderKind.affine ? ["{p}switch_mlp.{name}"] : [for (e in range64(FOLDER_EXPERTS)); "{p}experts.{e}.{name}"]
                    from_folder(t, f.weights, kind, at, names, kept, kept, factors)
                }
            }
            unmap(f.weights)
        }
    }
}

[test(description = "a block drafter's folder reads as its file does: it is told from a model's, its small tables come as floats, its weights as the folder has them")]
def test_qwen35_file_folder_drafter(t : T?) {
    in_a_made_folder(t) $(path) {
        write_drafter_folder(t, path)
        t |> success(is_dflash(path))
        var inscope f <- open_dflash(path, Qwen35Shape(layers = 2l, dim = DRAFTER_DIM, vocab = 64l))
        t |> equal(f.why, "")
        return if (!empty(f.why))
        t |> equal(f.reads, [0l, 1l])
        t |> equal([f.shape.rows, f.shape.window, f.shape.rank, f.shape.mask], [8l, 256l, 64l, 3l])
        for (at, name in [f.layers[0].attn_base, f.layers[0].ffn_mix, f.join, f.after, f.out_norm],
                ["layers.0.attention_conv.base_kernel", "layers.0.mlp_conv.kernel_projection.weight", "fc.weight", "candidate_selector.successor_codebook", "norm.weight"]) {
            var wrong = 0
            for (v, i in plane_values(f.weights, at), count()) {
                wrong += v != drafter_value(name, int64(i)) ? 1 : 0
            }
            t |> equal(wrong, 0, name)
        }
        unmap(f.weights)
    }
}

[test(description = "a folder this family cannot run is refused by the name of what is wrong, as is a drafting head beside one")]
def test_qwen35_file_folder_refused(t : T?) {
    in_a_made_folder(t) $(path) {
        write_folder(t, path, FolderKind.nvfp4, FolderWrong(mixed_fp4 = true))
        var inscope mixed <- open_qwen35(path, false)
        t |> success(find(mixed.why, "blk.0.attn_qkv.weight is stored as NVFP4 (codes and block scales apart), and its heads are in an order") >= 0, "'{mixed.why}'")
        unmap(mixed.weights)
        write_folder(t, path, FolderKind.halves, FolderWrong(without = "model.language_model.layers.1.mlp.up_proj"))
        var inscope short <- open_qwen35(path, false)
        t |> equal(short.why, "the file has no blk.1.ffn_up.weight")
        unmap(short.weights)
        var inscope beside <- open_qwen35(path, false, true, "mtp-other.gguf")
        t |> equal(beside.why, "made is a folder, and takes no drafting head from mtp-other.gguf")
        fopen(path_join(path, "config.json"), "wb") $(f) {
            fwrite(f, "\{\"model_type\": \"other\"\}")
        }
        var inscope other <- open_qwen35(path, false)
        t |> success(other.why |> starts_with("made cannot be read: ") && find(other.why, "model_type 'other'") >= 0, "'{other.why}'")
        unmap(other.weights)
        t |> equal(weights_arch(path), "", "nor is it one of any we know")
    }
}

[test(description = "a file with routed experts reads as the dense one does, with every expert's rows as one plane and the shared expert's where a dense layer has its feed-forward; neither kind is opened as the other, and a drafting head's layer is not counted as the model's")]
def test_qwen35_file_routed(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope all <- made_routed()
        var inscope f <- opened(t, path, all, [arch = ARCH_ROUTED])
        t |> equal(f.why, "")
        t |> equal([f.shape.experts, f.shape.picked, f.shape.expert_ffn, f.shape.ffn], [MADE_EXPERTS, MADE_PICKED, MADE_EXPERT_FFN, DIM])
        t |> equal([for (y in f.layers); y.deltanet], [true, false])
        t |> success(is_qwen35moe(path) && !is_qwen35(path))
        for (y in f.layers) {
            let p & = unsafe(f.weights.planes)
            t |> equal([p[y.gate].values, p[y.down].n, p[y.router].values, p[y.shared_gate].values], [DIM * DIM, DIM, MADE_EXPERTS * DIM, DIM])
            t |> equal([p[y.expert_gate].values, p[y.expert_up].n, p[y.expert_down].values, p[y.expert_down].n], [MADE_EXPERTS * MADE_EXPERT_FFN * DIM, DIM, MADE_EXPERTS * MADE_EXPERT_FFN * DIM, MADE_EXPERT_FFN])
            t |> equal([p[y.router].floats, p[y.shared_gate].floats], [GGML_TYPE_F32, GGML_TYPE_F32])
            t |> success(p[y.router].exact && p[y.shared_gate].exact)
            t |> equal([y.expert_gate_scales, y.expert_up_scales, y.expert_down_scales], [-1, -1, -1])
        }
        unmap(f.weights)
        var inscope as_dense <- open_qwen35(path, false)
        t |> equal(as_dense.why, "the file is a qwen35moe, not a qwen35")
        unmap(as_dense.weights)
        var inscope plain <- made_tensors()
        write_made(t, path, plain)
        var inscope as_routed <- open_qwen35moe(path, false)
        t |> equal(as_routed.why, "the file is a qwen35, not a qwen35moe")
        unmap(as_routed.weights)
        var inscope drafts <- opened(t, path, all, [drafts = 1l, arch = ARCH_ROUTED])
        t |> equal(drafts.why, "")
        t |> equal([drafts.shape.layers, long_length(drafts.layers)], [2l, 2l], "the layer of the drafting head is none of the model's")
        unmap(drafts.weights)
        var inscope head <- made_head()
        add_experts(head, [2])
        all |> push_clone_from(head)
        place(all)
        write_made(t, path, all, [drafts = 1l, arch = ARCH_ROUTED])
        var inscope headed <- open_routed_to_draft(path, LlmSettings(), false) $(_f) => ""
        t |> equal(headed.why, "")
        t |> success(headed.shape.drafts && headed.weights.planes[headed.drafter.layer.router].floats >= 0, "a head with experts of its own: '{headed.headless}'")
        write_made(t, path_join(dir_name(path), "mtp-{base_name(path)}"), head, 0l, 1l)
        var inscope own <- open_routed_to_draft(path, LlmSettings(), false) $(_f) => ""
        t |> success(own.shape.drafts && empty(own.beside), "... is the one that drafts, whatever lies beside the file: '{own.headless}'")
        unmap(own.weights)
        unmap(headed.weights)
    }
}

[test(description = "a model split in parts is known for what it is, and opens with its words and its own drafting head, by the path of a part that has no keys")]
def test_qwen35_file_later_part(t : T?) {
    with_a_made_path(t) $(path) {
        let first = path_join(dir_name(path), "made-00001-of-00002.gguf")
        let second = path_join(dir_name(path), "made-00002-of-00002.gguf")
        var inscope bare : array<uint8>
        gguf_header(bare, 0ul, 0ul)
        gguf_pad_data(bare)
        fopen(second, "wb") $(w) {
            t |> equal(long_fwrite(w, bare), long_length(bare), "a part with neither keys nor tensors")
        }
        var inscope head <- made_head()
        write_made(t, path_join(dir_name(path), "mtp-made-00002-of-00002.gguf"), head, 0l, 1l)
        for (arch in [ARCH_DENSE, ARCH_ROUTED]) {
            var inscope all <- arch == ARCH_ROUTED ? made_routed() : made_tensors()
            write_made(t, first, all, [arch = arch, words = true])
            t |> equal(weights_arch(second), arch)
            var inscope f <- open_qwen35(second, true, false, "", false, arch)
            t |> equal(f.why, "")
            t |> equal(vocab_len(f.words), DIM)
            unmap(f.weights)
        }
        var inscope whole <- made_tensors()
        whole |> push_clone_from(head)
        place(whole)
        write_made(t, first, whole, [drafts = 1l])
        var inscope drafts <- open_to_draft(second, LlmSettings(), false, false) $(_f) => ""
        t |> equal(drafts.why, "")
        t |> success(drafts.shape.drafts && empty(drafts.beside), "its own head is in the first part: '{drafts.headless}'")
        unmap(drafts.weights)
        let beside = path_join(dir_name(path), "mtp-made-00001-of-00002.gguf")
        write_made(t, beside, head, 0l, 1l)
        var inscope none <- made_tensors()
        write_made(t, first, none)
        var inscope apart <- open_to_draft(second, LlmSettings(), false, false) $(_f) => ""
        t |> equal(apart.why, "")
        t |> equal(apart.beside, beside, "a head of its own file goes by the first part's name")
        t |> success(apart.shape.drafts, "'{apart.headless}'")
        unmap(apart.weights)
    }
}

[test(description = "a file with routed experts is refused with what it lacks or has otherwise: their number, more picked than there are, the shared one's width, a router of another size, weights of fewer experts, each larger, and a router's settings the drivers do not go by; those they go by are served")]
def test_qwen35_file_routed_refusals(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope all <- made_routed()
        for (key, said, want in ["expert_count", "expert_used_count", "expert_shared_feed_forward_length", "expert_count", "expert_gating_func", "expert_weights_norm", "expert_weights_scale",
                    "expert_gating_func", "expert_weights_norm", "expert_weights_scale"],
                [LEFT_OUT, 9l, LEFT_OUT, 4l, 2l, 0l, 2l, 1l, 1l, 1l],
                ["the file has no qwen35moe.expert_count", "a row goes to 9 of 8 experts", "the file has no qwen35moe.expert_shared_feed_forward_length", "blk.0.ffn_gate_inp.weight is not",
                    "gating function 2", "weights stay as they are", "multiplied by 2", "", "", ""]) {
            var inscope odd <- opened(t, path, all, [key = key, said = said, arch = ARCH_ROUTED])
            t |> success(empty(want) ? empty(odd.why) : find(odd.why, want) >= 0, "{key} {said}: '{odd.why}', '{want}' expected")
            unmap(odd.weights)
        }
        let up = find_index_if(all) $(x) => x.name == "blk.1.ffn_up_exps.weight"
        all[up].dims <- [DIM, 2l * MADE_EXPERT_FFN, MADE_EXPERTS / 2l]
        var inscope halved <- opened(t, path, all, [arch = ARCH_ROUTED])
        t |> equal(halved.why, "blk.1.ffn_up_exps.weight is not of {MADE_EXPERTS} parts")
        unmap(halved.weights)
    }
}

[test(description = "the scales a routed file has, one an expert, are read as rows of their own, the gate's, the up's and the down's each, an only expert's too; one for several experts is refused, and so are scales beside weights that are not multiplied by any")]
def test_qwen35_file_expert_scales(t : T?) {
    with_a_made_path(t) $(path) {
        for (kind, experts, scales, want in [GGML_TYPE_NVFP4, GGML_TYPE_NVFP4, GGML_TYPE_NVFP4, GGML_TYPE_Q8_0], [MADE_EXPERTS, 1l, MADE_EXPERTS, MADE_EXPERTS],
                [MADE_EXPERTS, 1l, 1l, MADE_EXPERTS], ["", "", "blk.1.ffn_gate_exps.scale is not 8 by 1", "blk.1.ffn_gate_exps.weight, in q8, has scales of its own"]) {
            var inscope all <- made_routed(kind, experts)
            for (stack, scale in ["ffn_gate_exps", "ffn_up_exps", "ffn_down_exps"], [0.25, 0.5, 0.75]) {
                all |> emplace(MadeTensor(name = "blk.1.{stack}.scale", dims <- [scales], kind = GGML_TYPE_F32, value = scale))
                all |> emplace(MadeTensor(name = "blk.1.{stack}.input_scale", dims <- [scales], kind = GGML_TYPE_F32, value = 3.0))
            }
            place(all)
            var inscope f <- opened(t, path, all, [arch = ARCH_ROUTED])
            t |> success(empty(want) ? empty(f.why) : find(f.why, want) >= 0, "'{f.why}', '{want}' expected")
            if (empty(want)) {
                let y = f.layers[1]
                for (stack, row, scale in [y.expert_gate, y.expert_up, y.expert_down], [y.expert_gate_scales, y.expert_up_scales, y.expert_down_scales], [0.25, 0.5, 0.75]) {
                    t |> equal(f.weights.planes[stack].scale, 1.0)
                    t |> equal([for (v in f32_values(f.weights, row)); v], [for (e in range64(experts)); e == 0l ? scale : 0.0])
                }
                let bare = f.layers[0]
                t |> equal([bare.expert_gate_scales, bare.expert_up_scales, bare.expert_down_scales], [-1, -1, -1])
            }
            unmap(f.weights)
        }
    }
}
