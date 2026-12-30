options gen2
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_gguf
require dasllama/dasllama_safetensors
require dasllama/dasllama_kqformat
require dasllama/dasllama_convert   // kq_transcode_units: the nv4 codec over a reference disk form
require daslib/fio
require strings
require daslib/rtti   // this_context().last_exception: a refusal's words
require math
require _gguf_writer   // write_safetensors, half_bytes, le_bytes: the synthetic files, their half planes and their scalar tensors
require _compares   // nan_wide_diff: the head router's worst difference
require _kq_fixtures   // e4m3_value, mx4_val: an NVFP4 weight by the formats' definitions

// gguf_shard_paths: GGUF split-name expansion ("<prefix>-NNNNN-of-NNNNN.gguf"), the
// non-split passthrough arms, the missing_ok presence gate model_available rides (incomplete
// split yields [] instead of the loader's panic), and the split NextN head sidecar that rides the
// same walk as its LAST shard (mtp-<trunk> sibling, or DASLLAMA_MTP_HEAD). Name/filesystem only.

[test(description = "`gguf_shard_paths` returns the path unchanged and alone for a plain name and for every malformed split spelling: short digits, index 0, index past the count, non-digits, a non-gguf extension")]
def test_shard_name_passthrough(t : T?) {
    t |> run("non-split shapes yield just [path]") @(t : T?) {
        for (p in ["model.gguf", "m-1-of-3.gguf", "m-00000-of-00003.gguf",
                   "m-00004-of-00003.gguf", "m-abcde-of-00003.gguf", "m-00001-of-00003.bin"]) {
            var inscope shards <- gguf_shard_paths(p)
            t |> equal(length(shards), 1, "single path for '{p}'")
            t |> equal(shards[0], p, "path unchanged for '{p}'")
            delete shards
        }
    }
}

[test(description = "`gguf_shard_paths` expands a complete three-shard split from any shard index into every shard in order, and with missing_ok an incomplete split yields an empty list instead of a panic")]
def test_shard_split_expansion(t : T?) {
    var terr = ""
    let dir = temp_directory(terr)
    t |> success(terr == "", "temp_directory resolves")
    let names <- [for (i in range(1, 4)); "dasllama_shard_toy-0000{i}-of-00003.gguf"]
    let paths <- [for (n in names); path_join(dir, n)]
    for (p in paths) {
        t |> success(fwrite(p, "x"), "shard written: {base_name(p)}")
    }
    // complete split: expands from ANY shard index, normalized and in order
    var shards <- gguf_shard_paths(paths[1])
    t |> equal(length(shards), 3, "3 shards from the shard-2 path")
    for (i in range(3)) {
        t |> equal(base_name(shards[i]), names[i], "shard {i + 1} in order")
        t |> success(fexist(shards[i]), "shard {i + 1} exists")
    }
    delete shards
    // incomplete split (partial download): the presence-gate arm yields [] instead of a panic
    remove(paths[2])
    var missing <- gguf_shard_paths(paths[0], [missing_ok = true])
    t |> equal(length(missing), 0, "missing sibling with missing_ok yields empty")
    delete missing
    panics_saying(t, "{names[2]}'", "the file that is not there is named") {
        var none <- gguf_shard_paths(paths[0])
        delete none
    }
    remove(paths[0])
    remove(paths[1])
}

[test(description = "`model_tier_skip_reason` names a missing file, an incomplete split and a model over the ceiling, and answers nothing for a model under the ceiling or a full run")]
def test_model_tier_skip_reason(t : T?) {
    let whole = path_join(test_temp_dir(), "dasllama_tier_whole.gguf")
    let lone = path_join(test_temp_dir(), "dasllama_tier_lone-00001-of-00002.gguf")
    t |> success(fwrite(whole, "0123456789") && fwrite(lone, "x"), "the files are written")
    t |> success(find(model_tier_skip_reason(path_join(test_temp_dir(), "dasllama_tier_absent.gguf"), false), "not present") >= 0, "a missing file")
    t |> success(find(model_tier_skip_reason(lone, false), "split is incomplete") >= 0, "a split with a shard missing")
    t |> equal(model_tier_skip_reason(whole, false), "", "ten bytes sit under the tier's ceiling")
    t |> equal(model_tier_skip_reason(whole, false, 10ul), "", "a model of exactly the ceiling is not over it")
    t |> success(find(model_tier_skip_reason(whole, false, 9ul), "large-tier") >= 0, "ten bytes over a ceiling of nine")
    t |> equal(model_tier_skip_reason(whole, true, 9ul), "", "a full run takes the large tier")
}

[test(description = "`gguf_file_int` reads an integer key off a GGUF's header alone, and answers its default for a missing key, a string-typed key, a file that is not a GGUF, a missing file and a directory; any part of a split model answers by its first")]
def test_gguf_file_int(t : T?) {
    var b : array<uint8>
    gguf_header(b, 0ul, 2ul)
    gguf_kv_str(b, "general.architecture", "llama")
    gguf_kv_u32(b, "llama.context_length", 4096ul)
    let path = path_join(test_temp_dir(), "dasllama_file_int.gguf")
    let junk = path_join(test_temp_dir(), "dasllama_file_int_junk.gguf")
    fopen(path, "wb") $(f) {
        if (f != null) {
            fwrite(f, b)
        }
    }
    let first = path_join(test_temp_dir(), "dasllama_file_int-00001-of-00002.gguf")
    let second = path_join(test_temp_dir(), "dasllama_file_int-00002-of-00002.gguf")
    var why = ""
    t |> success(copy_file(path, first, true, why) && fwrite(second, "a part with no keys"), "a split model's parts")
    t |> equal(gguf_file_int(second, "{gguf_file_arch(second)}.context_length", 0l), 4096l, "a later part answers by the first")
    delete b
    t |> success(stat(path).size > 0ul && fwrite(junk, "not a gguf header at all"), "the files are written")
    t |> equal(gguf_file_int(path, "{gguf_file_arch(path)}.context_length", 0l), 4096l, "the u32 key, widened")
    t |> equal(gguf_file_int(path, "llama.block_count", -1l), -1l, "a missing key answers the default")
    t |> equal(gguf_file_int(path, "general.architecture", -2l), -2l, "a string key answers the default")
    t |> equal(gguf_file_int(junk, "llama.context_length", -3l), -3l, "a file that is not a GGUF")
    t |> equal(gguf_file_int(path_join(test_temp_dir(), "absent.gguf"), "llama.context_length", -4l), -4l,
        "a missing file")
    t |> equal(gguf_file_int(test_temp_dir(), "llama.context_length", -5l), -5l, "a directory: a snapshot folder is no GGUF")
    t |> equal(gguf_file_arch(test_temp_dir()), "", "... and names no architecture")
}

[test(description = "`gguf_shard_paths` appends the NextN head as the last shard: the same-named mtp sibling, else the stem Q8_0 head (also for a -UD trunk), or the override exclusively; a missing override attaches nothing and a head never recurses")]
def test_shard_mtp_head_sidecar(t : T?) {
    var terr = ""
    let dir = temp_directory(terr)
    t |> success(terr == "", "temp_directory resolves")
    let trunk = path_join(dir, "dasllama_sidecar_toy-Q4_K_M.gguf")
    let head = path_join(dir, "mtp-dasllama_sidecar_toy-Q4_K_M.gguf")
    let other = path_join(dir, "mtp-dasllama_sidecar_toy-Q8_0.gguf")
    t |> success(fwrite(trunk, "x") && fwrite(head, "x") && fwrite(other, "x"), "toy trunk + two heads written")
    set_mtp_head_path("")   // pin the override empty: the box env must not leak into the arms
    t |> run("adjacency: the mtp-<trunk basename> sibling rides as the last shard") @(t : T?) {
        var sh <- gguf_shard_paths(trunk)
        t |> equal(length(sh), 2, "trunk + head")
        t |> equal(sh[0], trunk, "trunk first")
        t |> equal(base_name(sh[1]), base_name(head), "the same-named head last")
        delete sh
    }
    t |> run("override: DASLLAMA_MTP_HEAD names the head regardless of its name") @(t : T?) {
        set_mtp_head_path(other)
        var sh <- gguf_shard_paths(trunk)
        t |> equal(length(sh), 2, "trunk + override head")
        t |> equal(base_name(sh[1]), base_name(other), "the override head, not the sibling")
        set_mtp_head_path(path_join(dir, "does-not-exist.gguf"))
        var none <- gguf_shard_paths(trunk)
        t |> equal(length(none), 1, "a missing override attaches nothing (the sibling is NOT a fallback)")
        set_mtp_head_path("")
        delete sh
        delete none
    }
    t |> run("a head file loaded on its own never recurses onto itself") @(t : T?) {
        var sh <- gguf_shard_paths(head)
        t |> equal(length(sh), 1, "just the head")
        delete sh
    }
    t |> run("no same-named sibling: the quant stem's Q8_0 head rides as the last shard") @(t : T?) {
        remove(head)
        var sh <- gguf_shard_paths(trunk)
        t |> equal(length(sh), 2, "trunk + the stem head")
        t |> equal(base_name(sh[1]), base_name(other), "mtp-<stem>-Q8_0.gguf, the upstream head named after the plain trunk")
        delete sh
    }
    t |> run("no sibling, no override: the plain single path") @(t : T?) {
        remove(other)
        var sh <- gguf_shard_paths(trunk)
        t |> equal(length(sh), 1, "trunk alone")
        delete sh
    }
    t |> run("a -UD trunk: the stem head without -UD rides as the last shard") @(t : T?) {
        let ud_trunk = path_join(dir, "dasllama_sidecar_ud_toy-UD-Q4_K_M.gguf")
        let plain_head = path_join(dir, "mtp-dasllama_sidecar_ud_toy-Q8_0.gguf")
        t |> success(fwrite(ud_trunk, "x") && fwrite(plain_head, "x"), "toy -UD trunk + plain-stem head written")
        var sh <- gguf_shard_paths(ud_trunk)
        t |> equal(length(sh), 2, "trunk + the plain-stem head")
        t |> equal(base_name(sh[length(sh) - 1]), base_name(plain_head), "mtp-<stem minus -UD>-Q8_0.gguf, one head beside several trunk quants")
        delete sh
        remove(plain_head)
        remove(ud_trunk)
    }
    clear_mtp_head_path()
    remove(trunk)
}

// The safetensors snapshot reader on a synthetic two-file snapshot the cells write: the index's files sorted, a header whose
// data section starts off a 4-byte boundary, the checkpoint names renamed to the GGUF ones, an affine triplet read as one
// logical tensor, an unread vision tensor dropped, and the config's geometry as the KVs the GGUF loader reads.

def private ramp(n : int; scale : float) : array<float> => <- [for (i in range(n)); float(i) * scale]

let private CONFIG = "\{\"model_type\":\"llama\",\"hidden_size\":64,\"num_hidden_layers\":1,\"num_attention_heads\":4,\"num_key_value_heads\":2,\"head_dim\":16,\"intermediate_size\":128,\"max_position_embeddings\":1024,\"rms_norm_eps\":1e-05,\"rope_theta\":500000.0,\"rope_scaling\":\{\"factor\":32.0,\"high_freq_factor\":4.0,\"low_freq_factor\":1.0,\"original_max_position_embeddings\":8192,\"rope_type\":\"llama3\"\},\"tie_word_embeddings\":true,\"quantization\":\{\"group_size\":64,\"bits\":8\}\}"

let private INDEX = "\{\"metadata\":\{\},\"weight_map\":\{\"model.norm.weight\":\"model-00002-of-00002.safetensors\",\"model.embed_tokens.weight\":\"model-00001-of-00002.safetensors\"\}\}"

//! the synthetic snapshot written under a fresh temp directory; "" where a write failed
def private write_snapshot() : string {
    var err = ""
    let dir = create_temp_directory("dasllama_st_", err)
    return "" if (!empty(err))
    var codes <- [for (i in range(4 * 64)); uint8(i & 255)]
    let a <- [(name = "model.embed_tokens.weight", dtype = "U32", shape = "[4,16]", data <- codes),
        (name = "model.embed_tokens.scales", dtype = "F16", shape = "[4,1]", data <- half_bytes([0.5, 0.25, 1.0, 2.0], false)),
        (name = "model.embed_tokens.biases", dtype = "F16", shape = "[4,1]", data <- half_bytes([-1.0, 0.0, 1.0, -2.0], false)),
        (name = "vision_tower.patch.weight", dtype = "F16", shape = "[2]", data <- half_bytes([7.0, 8.0], false)),
        (name = "model.layers.0.mlp.down_proj.weight", dtype = "U32", shape = "[2,32]", data <- [for (i in range(2 * 128)); uint8((i * 7) & 255)]),
        (name = "model.layers.0.mlp.down_proj.scales", dtype = "F16", shape = "[2,2]", data <- half_bytes([0.5, -0.25, 2.0, 0.125], false)),
        (name = "model.layers.0.mlp.down_proj.biases", dtype = "F16", shape = "[2,2]", data <- half_bytes([1.0, -3.0, 0.5, 4.0], false))]
    let b <- [(name = "model.norm.weight", dtype = "F16", shape = "[64]", data <- half_bytes(ramp(64, 0.125), false)),
        (name = "model.layers.0.input_layernorm.weight", dtype = "F16", shape = "[64]", data <- half_bytes(ramp(64, -0.5), false))]
    let ok = (write_safetensors(path_join(dir, "model-00001-of-00002.safetensors"), a, 2)
        && write_safetensors(path_join(dir, "model-00002-of-00002.safetensors"), b, 1)
        && fwrite(path_join(dir, "config.json"), CONFIG) && fwrite(path_join(dir, "model.safetensors.index.json"), INDEX))
    return ok ? dir : ""
}

[test(description = "A synthetic two-file safetensors snapshot reads with sorted shards, an unaligned data start, GGUF-renamed tensors, an 8-bit affine triplet as one tensor, the vision tower dropped, config KVs and llama3 rope factors")]
def test_safetensors_snapshot(t : T?) {
    let dir = write_snapshot()
    t |> success(!empty(dir), "the synthetic snapshot is written")
    return if (empty(dir))
    t |> success(hf_snapshot(dir), "a directory with config.json is a snapshot")
    t |> success(!hf_snapshot(path_join(dir, "config.json")), "a file is not")
    var files <- hf_shard_files(dir)
    t |> equal(length(files), 2, "two weight files off the index")
    t |> equal(base_name(files[0]), "model-00001-of-00002.safetensors", "the index's files sorted")
    delete files
    t |> run("the header's offsets read off an unaligned data start") @(t : T?) {
        fopen(path_join(dir, "model-00001-of-00002.safetensors"), "rb") $(f) {
            fmap(f) $(bytes) {
                var inscope st <- parse_safetensors(bytes)
                t |> equal(st.data_off % 4l, 2l, "the data section starts two bytes off a word")
                t |> equal(length(st.tensors), 7, "seven tensors")
            }
        }
    }
    with_hf_snapshot(dir) $(m, bytes) {
        let emb = gguf_find_tensor(m, "token_embd.weight")
        t |> success(emb >= 0, "embed_tokens -> token_embd")
        if (emb >= 0) {
            t |> equal(m.tensors[emb].ggml_type, GGML_TYPE_MLX8, "8-bit codes under F16 scales")
            t |> equal(m.tensors[emb].dims[0], 64l, "the logical row is the unpacked width")
            t |> equal(m.tensors[emb].dims[1], 4l, "four rows")
            t |> equal(m.tensors[emb].n_elem, 256l, "n_elem counts weights, not words")
        }
        t |> equal(gguf_tensor_type(m, "token_embd.scales"), GGML_TYPE_F16, "the scale plane beside it")
        t |> equal(gguf_find_tensor(m, "vision_tower.patch.weight"), -1, "the vision tower is not read")
        t |> success(gguf_find_tensor(m, "blk.0.attn_norm.weight") >= 0, "input_layernorm -> attn_norm")
        var inscope v <- gguf_read_f32_arr(m, bytes, "output_norm.weight", "test")
        t |> equal(length(v), 64, "the second file's F16 tensor: 64 values")
        t |> equal(v[63], 63.0 * 0.125, "... read back exactly")
        var inscope w <- gguf_read_f32_arr(m, bytes, "blk.0.attn_norm.weight", "test")
        t |> equal(w[5], -2.5, "the layer norm's value")
        t |> equal(gguf_str(m, bytes, "general.architecture"), "llama", "arch")
        t |> equal(gguf_int(m, bytes, "llama.embedding_length"), 64l, "hidden_size")
        t |> equal(gguf_int(m, bytes, "llama.attention.head_count_kv"), 2l, "num_key_value_heads")
        t |> equal(gguf_int(m, bytes, "llama.rope.dimension_count"), 16l, "head_dim")
        t |> equal(gguf_f32(m, bytes, "llama.rope.freq_base"), 500000.0, "rope_theta")
        t |> success(m.hf_rope_halves, "the llama checkpoint's q/k rows pair i and i + head/2")
        var inscope rf <- gguf_read_f32_arr(m, bytes, "rope_freqs.weight", "test")
        t |> equal(length(rf), 8, "head_dim / 2 rotary factors")
        t |> equal(rf[0], 1.0, "the high-frequency end is unscaled")
        t |> equal(rf[7], 32.0, "the low-frequency end takes the factor")
        t |> equal(rf[3], 1.0, "the last wavelength under original_ctx / high_freq_factor is unscaled")
        t |> equal(rf[5], 32.0, "the first wavelength over original_ctx / low_freq_factor takes the factor")
        let wave4 = 2.0lf * 3.141592653589793lf * sqrt(500000.0lf)
        let smooth4 = (8192.0lf / wave4 - 1.0lf) / (4.0lf - 1.0lf)
        let blend4 = float(1.0lf / ((1.0lf - smooth4) / 32.0lf + smooth4))
        t |> success(abs(rf[4] - blend4) < 1e-5 * blend4, "the wavelength between the bounds blends: got {rf[4]}, want {blend4}")
        var mp := m
        mlx_transcode_cells(t, mp, bytes)
        delete mp
    }
    rmdir_rec(dir)
}

let private MOE_CONFIG = "\{\"model_type\":\"qwen3_5_moe\",\"quantization\":\{\"group_size\":64,\"bits\":8\},\"text_config\":\{\"hidden_size\":64,\"num_hidden_layers\":1,\"num_attention_heads\":4,\"num_key_value_heads\":2,\"head_dim\":16,\"max_position_embeddings\":1024,\"rms_norm_eps\":1e-06,\"rope_parameters\":\{\"rope_theta\":10000000,\"partial_rotary_factor\":0.25,\"mrope_section\":[1,1,0]\},\"full_attention_interval\":4,\"linear_conv_kernel_dim\":4,\"linear_key_head_dim\":16,\"linear_num_key_heads\":2,\"linear_num_value_heads\":4,\"linear_value_head_dim\":16,\"num_experts\":2,\"num_experts_per_tok\":1,\"moe_intermediate_size\":3,\"shared_expert_intermediate_size\":5\}\}"

//! an 8-bit triplet a spec (base, experts, rows): `rows` rows (`lead` experts of them where it is not 0) of 64 codes, byte k
//! of row r = r * 64 + k, the row's (scale, bias) = (0.5 + r, r - 1)
def private moe_triplets(specs : array<tuple<base : string; lead : int; rows : int>>) : array<tuple<name : string; dtype : string; shape : string; data : array<uint8>>> {
    var out : array<tuple<name : string; dtype : string; shape : string; data : array<uint8>>>
    out |> reserve(3 * length(specs))
    for (sp in specs) {
        let n = sp.lead > 0 ? sp.lead * sp.rows : sp.rows
        let pre = sp.lead > 0 ? "{sp.lead}," : ""
        out |> emplace((name = "{sp.base}.weight", dtype = "U32", shape = "[{pre}{sp.rows},16]", data <- [for (i in range(n * 64)); uint8(i & 255)]))
        out |> emplace((name = "{sp.base}.scales", dtype = "F16", shape = "[{pre}{sp.rows},1]", data <- half_bytes([for (r in range(n)); 0.5 + float(r)], false)))
        out |> emplace((name = "{sp.base}.biases", dtype = "F16", shape = "[{pre}{sp.rows},1]", data <- half_bytes([for (r in range(n)); float(r) - 1.0], false)))
    }
    return <- out
}

//! weight (r, k) of a `moe_triplet` - r counts rows across the experts
def private moe_w(r, k : int) : float => (0.5 + float(r)) * float((r * 64 + k) & 255) + (float(r) - 1.0)

//! a one-layer routed snapshot: the 8-bit router, the shared expert's gate vector and its down projection, a two-expert gate
//! stack; with `stray` one more layer tensor no GGUF name maps
//! `stray` adds a layer tensor no GGUF name maps; `short` halves the first tensor's bytes under its declared shape
def private write_moe_snapshot(stray, short : bool) : string {
    var err = ""
    let dir = create_temp_directory("dasllama_st_moe_", err)
    return "" if (!empty(err))
    let lp = "language_model.model.layers.0.mlp"
    var specs <- [(base = "{lp}.gate", lead = 0, rows = 2), (base = "{lp}.shared_expert_gate", lead = 0, rows = 1),
        (base = "{lp}.switch_mlp.gate_proj", lead = 2, rows = 3), (base = "{lp}.shared_expert.up_proj", lead = 0, rows = 5)]
    if (stray) {
        specs |> push((base = "{lp}.unknown_proj", lead = 0, rows = 1))
    }
    var ts <- moe_triplets(specs)
    if (short) {
        ts[0].data |> resize(length(ts[0].data) / 2)
    }
    let ok = write_safetensors(path_join(dir, "model.safetensors"), ts, 0) && fwrite(path_join(dir, "config.json"), MOE_CONFIG)
    return ok ? dir : ""
}

[test(description = "A synthetic qwen3_5_moe snapshot loads as qwen35moe with its expert KVs, an exact 8-bit router and expert-major stack transcode, and a stray unmapped layer tensor or a short tensor span refuses the snapshot")]
def test_safetensors_moe_snapshot(t : T?) {
    let dir = write_moe_snapshot(false, false)
    t |> success(!empty(dir), "the synthetic routed snapshot is written")
    return if (empty(dir))
    with_hf_snapshot(dir) $(m, bytes) {
        t |> equal(gguf_str(m, bytes, "general.architecture"), "qwen35moe", "model_type qwen3_5_moe loads as qwen35moe")
        t |> equal(gguf_int(m, bytes, "qwen35moe.expert_count"), 2l, "num_experts")
        t |> equal(gguf_int(m, bytes, "qwen35moe.expert_used_count"), 1l, "num_experts_per_tok")
        t |> equal(gguf_int(m, bytes, "qwen35moe.expert_feed_forward_length"), 3l, "moe_intermediate_size")
        t |> equal(gguf_int(m, bytes, "qwen35moe.expert_shared_feed_forward_length"), 5l, "shared_expert_intermediate_size")
        t |> success(!gguf_has(m, "qwen35moe.feed_forward_length"), "no dense width: the config carries no intermediate_size")
        let st = gguf_find_tensor(m, "blk.0.ffn_gate_exps.weight")
        t |> success(st >= 0, "switch_mlp.gate_proj -> ffn_gate_exps")
        if (st >= 0) {
            t |> equal(m.tensors[st].ggml_type, GGML_TYPE_MLX8, "the stack is an 8-bit triplet")
            t |> equal(m.tensors[st].dims[0], 64l, "an expert row is the unpacked width")
            t |> equal(m.tensors[st].dims[1], 3l, "three rows an expert")
            t |> equal(m.tensors[st].dims[2], 2l, "two experts, the outermost dim")
            t |> equal(m.tensors[st].n_elem, 384l, "n_elem counts every expert's weights")
        }
        for (want in ["blk.0.ffn_gate_inp.weight", "blk.0.ffn_gate_inp_shexp.weight", "blk.0.ffn_up_shexp.weight"]) {
            t |> success(gguf_find_tensor(m, want) >= 0, "the routed block's '{want}'")
        }
        var inscope router <- gguf_read_f32_arr(m, bytes, "blk.0.ffn_gate_inp.weight", "test")
        var exact = 0
        for (i in range(128)) {
            exact += router[i] == moe_w(i / 64, i % 64) ? 1 : 0
        }
        t |> equal(exact, 128, "the 8-bit router reads as f32 off its own codes and pairs, every weight scale x q + bias")
        var q, s : array<uint8>
        q |> resize(384)
        s |> resize(6 * 4)
        gguf_transcode_mlx(m, bytes, "blk.0.ffn_gate_exps.weight", KqFmt.mlx8, q, s, 0l, 384l, 0l)
        var w <- [for (_i in range(384)); 0.0]
        for (b in range64(12l)) {
            dequant_b32_plane_block(KqFmt.mlx8, q, s, b, w, b * 32l)
        }
        var stacked = 0
        for (i in range(384)) {
            stacked += w[i] == moe_w(i / 64, i % 64) ? 1 : 0
        }
        t |> equal(stacked, 384, "the expert-major stack transcodes row after row across its experts")
        delete q
        delete s
        delete w
    }
    rmdir_rec(dir)
    let stray = write_moe_snapshot(true, false)
    t |> success(!empty(stray), "the snapshot with a stray layer tensor is written")
    return if (empty(stray))
    var refused = false
    try {
        with_hf_snapshot(stray) $(_m, _bytes) {
            t |> failure("a snapshot with an unmapped layer tensor built a meta")
        }
    } recover {
        refused = true
    }
    t |> success(refused, "a layer tensor no GGUF name maps refuses the snapshot")
    rmdir_rec(stray)
    //! a header entry whose byte span is not its shape's: the meta never builds (a short span would read past the
    //! mapped file at load, a long one would hand the tensor another's bytes)
    let short = write_moe_snapshot(false, true)
    t |> success(!empty(short), "the snapshot with a short tensor span is written")
    return if (empty(short))
    var span_refused = false
    try {
        with_hf_snapshot(short) $(_m, _bytes) {
            t |> failure("a snapshot whose tensor spans half its shape's bytes built a meta")
        }
    } recover {
        span_refused = true
    }
    t |> success(span_refused, "a tensor whose data span is not its shape's bytes refuses the snapshot")
    rmdir_rec(short)
}

//! weight (r, k) of the fixture's down projection: its code byte under its 64-group's (scale, bias)
def private down_w(r, k : int) : float {
    let s = fixed_array(0.5, -0.25, 2.0, 0.125)
    let b = fixed_array(1.0, -3.0, 0.5, 4.0)
    let g = r * 2 + k / 64
    return s[g] * float(((r * 128 + k) * 7) & 255) + b[g]
}

//! the down projection's rows dequantized off planes `gguf_transcode_mlx` filled under the meta's permutes
def private down_planes(t : T?; m : GGUFMeta; bytes : array<uint8>) : array<float> {
    var q, s : array<uint8>
    q |> resize(2 * 128)
    s |> resize(2 * 4 * 2)
    gguf_transcode_mlx(m, bytes, "blk.0.ffn_down.weight", KqFmt.mlx8, q, s, 0l, 256l, 0l)
    var w <- [for (_i in range(256)); 0.0]
    for (b in range64(8l)) {
        dequant_b32_plane_block(KqFmt.mlx8, q, s, b, w, b * 32l)
    }
    t |> equal(length(q), 256, "the code plane holds the row's bytes verbatim")
    delete q
    delete s
    return <- w
}

//! the triplet transcode: the plane dequant equals the hand-computed weights, a row permute reads each logical row off its
//! stored row, and a 64-group segment permute swaps whole column groups with their pairs
def private mlx_transcode_cells(t : T?; var m : GGUFMeta; bytes : array<uint8>) {
    t |> equal(gguf_tensor_type(m, "blk.0.ffn_down.weight"), GGML_TYPE_MLX8, "the down projection is an 8-bit triplet")
    var inscope w <- down_planes(t, m, bytes)
    var exact = 0
    for (i in range(256)) {
        exact += w[i] == down_w(i / 128, i % 128) ? 1 : 0
    }
    t |> equal(exact, 256, "every weight is scale x q + bias of its own group")
    m.permutes |> emplace("blk.0.ffn_down.weight", GGUFRowPermute(rows <- [1l, 0l]))
    var inscope wr <- down_planes(t, m, bytes)
    var rowed = 0
    for (i in range(256)) {
        rowed += wr[i] == down_w(1 - i / 128, i % 128) ? 1 : 0
    }
    t |> equal(rowed, 256, "logical row r reads stored row rows[r]")
    m.permutes |> erase("blk.0.ffn_down.weight")
    m.permutes |> emplace("blk.0.ffn_down.weight", GGUFRowPermute(seg_cols = 64l, segs <- [1l, 0l]))
    var inscope ws <- down_planes(t, m, bytes)
    var segged = 0
    for (i in range(256)) {
        let k = i % 128
        segged += ws[i] == down_w(i / 128, k < 64 ? k + 64 : k - 64) ? 1 : 0
    }
    t |> equal(segged, 256, "segment s reads stored segment segs[s], its group pairs with it")
}

//! code j of group g of row r of an expert-major head plane (4-bit): every position its own value, so a block read in another
//! order misses
def private head_code(r, g, j : int) : int => (r * 5 + g * 3 + j * 7 + 1) & 15

//! the (scale, bias) of group g of row r: halves a bf16 and an IEEE half both hold
def private head_pair(r, g : int) : float2 => float2(0.25 * float(1 + ((r + g) & 7)), 0.5 * float(g) - float(r & 3))

//! one head expert's projection as a 4-bit group-32 triplet of `rows` rows over `cols` weights, its rows counted from `row0`
//! across the stack; `group` 64 writes the scale planes a 64-group wide (the refused layout)
def private head_expert(base : string; row0, rows, cols, group : int) : array<tuple<name : string; dtype : string; shape : string; data : array<uint8>>> {
    var codes : array<uint8>
    codes |> resize(rows * cols / 2)
    for (i in range(rows * cols)) {
        let c = head_code(row0 + i / cols, (i % cols) / 32, i % 32)
        codes[i / 2] = uint8(int(codes[i / 2]) | (c << ((i & 1) * 4)))
    }
    let groups = cols / group
    var out : array<tuple<name : string; dtype : string; shape : string; data : array<uint8>>>
    out |> reserve(3)
    out |> emplace((name = "{base}.weight", dtype = "U32", shape = "[{rows},{cols / 8}]", data <- codes))
    out |> emplace((name = "{base}.scales", dtype = "BF16", shape = "[{rows},{groups}]",
        data <- half_bytes([for (i in range(rows * groups)); head_pair(row0 + i / groups, i % groups).x], true)))
    out |> emplace((name = "{base}.biases", dtype = "BF16", shape = "[{rows},{groups}]",
        data <- half_bytes([for (i in range(rows * groups)); head_pair(row0 + i / groups, i % groups).y], true)))
    return <- out
}

//! router weight (r, k) of the head: a ramp whose every 64-group spans both signs
def private head_router_w(r, k : int) : float => 0.03125 * float(((r * 37 + k * 11) % 96) - 40)

let private HEAD_FFE = 32   //! the head fixture's expert width: its down planes' one 32-group a row

//! `write_moe_snapshot`'s folder at an expert width of whole 32-groups, a draft head's own file and a runtime record naming
//! the pre-norm hidden beside it: float input projection, norms and router, two experts a module of 4-bit group-32 triplets -
//! group 64 where `wide`
def private write_moe_head_snapshot(wide : bool) : string {
    let dir = write_moe_snapshot(false, false)
    return "" if (empty(dir))
    let cfg = replace(replace(MOE_CONFIG, "\"moe_intermediate_size\":3", "\"moe_intermediate_size\":{HEAD_FFE}"),
        "\"num_experts\":2", "\"num_experts\":2,\"mtp_num_hidden_layers\":1")
    let hp = "mtp.layers.0.mlp"
    var ts <- [(name = "mtp.fc.weight", dtype = "BF16", shape = "[64,128]", data <- half_bytes(ramp(64 * 128, 0.0078125), true)),
        (name = "mtp.norm.weight", dtype = "BF16", shape = "[64]", data <- half_bytes(ramp(64, 0.25), true)),
        (name = "mtp.pre_fc_norm_embedding.weight", dtype = "BF16", shape = "[64]", data <- half_bytes(ramp(64, 0.5), true)),
        (name = "mtp.pre_fc_norm_hidden.weight", dtype = "BF16", shape = "[64]", data <- half_bytes(ramp(64, -0.5), true)),
        (name = "{hp}.gate.weight", dtype = "BF16", shape = "[2,64]", data <- half_bytes([for (i in range(128)); head_router_w(i / 64, i % 64)], true)),
        (name = "{hp}.shared_expert_gate.weight", dtype = "BF16", shape = "[1,64]", data <- half_bytes([for (k in range(64)); head_router_w(2, k)], true))]
    ts |> reserve(length(ts) + 18)
    for (e in range(2)) {
        for (kind in fixed_array("gate", "up", "down")) {
            let rows = kind == "down" ? 64 : HEAD_FFE
            let cols = kind == "down" ? HEAD_FFE : 64
            var tri <- head_expert("{hp}.experts.{e}.{kind}_proj", e * rows, rows, cols, (wide && kind == "gate") ? 64 : 32)
            for (x in tri) {
                ts |> emplace(x)
            }
            delete tri
        }
    }
    let record = "\{\"forge_provenance\":\{\"mtp_contract\":\{\"base_hidden_variant\":\"pre_norm\"\}\}\}"
    let ok = (write_safetensors(path_join(dir, HF_HEAD_FILE), ts, 0) && fwrite(path_join(dir, "config.json"), cfg)
        && fwrite(path_join(dir, HF_HEAD_RECORD), record))
    return ok ? dir : ""
}

//! the head's stacked expert plane `kind` read back as floats: every weight its own group's scale x code + bias, in the
//! stack's expert-major row order
def private head_stack_exact(m : GGUFMeta; bytes : array<uint8>; kind : string; rows, cols : int) : int {
    var inscope w <- gguf_read_f32_arr(m, bytes, "blk.1.ffn_{kind}_exps.weight", "test")
    var exact = 0
    for (i in range(length(w))) {
        let r = i / cols
        let g = (i % cols) / 32
        let pair = head_pair(r, g)
        exact += w[i] == pair.x * float(head_code(r, g, i % 32)) + pair.y ? 1 : 0
    }
    return length(w) == 2 * rows * cols ? exact : -1
}

[test(description = "A qwen3_5_moe snapshot with a draft head's own file maps that file last on a load that takes a head: the head's count, its input projection and norms under their NextN names, its two experts a module as one exact Q5_1 stack a kind, its float input projection and router in the trunk router's 8-bit member, the router within a code step; the pack record's pre-norm hidden as the meta's key and absent without the record; a load that takes none maps no head file, and a head whose expert planes are 64-groups refuses the snapshot")]
def test_safetensors_moe_head_file(t : T?) {
    let dir = write_moe_head_snapshot(false)
    t |> success(!empty(dir), "the synthetic routed snapshot with a head file is written")
    return if (empty(dir))
    var files <- hf_shard_files(dir)
    t |> equal(length(files), 2, "the head's file rides the weight files")
    t |> equal(base_name(files[length(files) - 1]), HF_HEAD_FILE, "... as the last of them")
    delete files
    with_hf_snapshot(dir) $(m, bytes) {
        t |> equal(m.nextn_sidecar, 1l, "the head's layer count")
        t |> equal(gguf_int_or(m, bytes, "qwen35moe.nextn_hidden_pre_norm", 0l), 1l, "the runtime record's pre-norm hidden is the meta's key")
        t |> equal(gguf_tensor_type(m, "blk.1.nextn.eh_proj.weight"), GGML_TYPE_MLX8, "fc -> nextn.eh_proj, a float linear in the trunk router's member")
        t |> equal(gguf_tensor_type(m, "blk.1.nextn.enorm.weight"), GGML_TYPE_BF16, "control: a head norm stays as stored")
        for (want in ["blk.1.nextn.shared_head_norm.weight", "blk.1.nextn.enorm.weight", "blk.1.nextn.hnorm.weight"]) {
            t |> success(gguf_find_tensor(m, want) >= 0, "the head's '{want}'")
        }
        for (kind in fixed_array("gate", "up", "down")) {
            let rows = kind == "down" ? 64 : HEAD_FFE
            let cols = kind == "down" ? HEAD_FFE : 64
            let st = gguf_find_tensor(m, "blk.1.ffn_{kind}_exps.weight")
            t |> success(st >= 0, "the head's {kind} experts are one stack")
            continue if (st < 0)
            t |> equal(m.tensors[st].ggml_type, GGML_TYPE_Q5_1, "... of Q5_1 blocks")
            t |> equal(m.tensors[st].dims[0], int64(cols), "... {cols} weights a row")
            t |> equal(m.tensors[st].dims[1], int64(rows), "... {rows} rows an expert")
            t |> equal(m.tensors[st].dims[2], 2l, "... two experts, the outermost dim")
            t |> equal(head_stack_exact(m, bytes, kind, rows, cols), 2 * rows * cols, "every {kind} weight is its group's scale x code + bias, expert after expert")
        }
        for (name, row0, rows in ["blk.1.ffn_gate_inp", "blk.1.ffn_gate_inp_shexp"], [0, 2], [2, 1]) {
            t |> equal(gguf_tensor_type(m, "{name}.weight"), GGML_TYPE_MLX8, "the head's {name} is in the trunk router's member")
            t |> equal(gguf_tensor_type(m, "{name}.scales"), GGML_TYPE_F16, "... its scales the trunk's halves")
            var inscope w <- gguf_read_f32_arr(m, bytes, "{name}.weight", "test")
            t |> equal(length(w), rows * 64, "... {rows} rows of 64")
            var worst = 0.0
            var apart = 0.0
            for (i in range(length(w))) {
                worst = max(worst, nan_wide_diff(w[i], head_router_w(row0 + i / 64, i % 64)))
                apart = max(apart, nan_wide_diff(w[i], head_router_w(row0 + i / 64, (i + 1) % 64)))
            }
            //! a 64-group of the ramp spans under 3, an 8-bit step of it under 0.012: the grid's zero-side end sits on a whole
            //! code, so the far end's weights round up to a step off
            t |> success(worst < 0.012, "{name}: every weight within a code step of the head's float ({worst})")
            t |> success(apart > 0.1, "control: the same plane against the floats one column on is outside the step ({apart})")
        }
    }
    t |> success(remove(path_join(dir, HF_HEAD_RECORD)), "the runtime record is removed")
    with_hf_snapshot(dir) $(m, _bytes) {
        t |> success(!gguf_has(m, "qwen35moe.nextn_hidden_pre_norm"), "control: a head with no record reads the normed hidden")
    }
    with_nextn_head_(false) {
        var trunk <- hf_shard_files(dir)
        t |> equal(length(trunk), 1, "a load that takes no head maps no head file")
        delete trunk
        with_hf_snapshot(dir) $(m, _bytes) {
            t |> equal(m.nextn_sidecar, 0l, "... counts no head")
            t |> equal(gguf_find_tensor(m, "blk.1.ffn_gate_exps.weight"), -1, "... and builds no head plane")
        }
    }
    rmdir_rec(dir)
    let wide = write_moe_head_snapshot(true)
    t |> success(!empty(wide), "the snapshot whose head gate experts are 64-groups is written")
    return if (empty(wide))
    var refused = false
    try {
        with_hf_snapshot(wide) $(_m, _bytes) {
            t |> failure("a head with 64-group expert planes built a meta")
        }
    } recover {
        refused = true
    }
    t |> success(refused, "a head expert plane off the 4-bit 32-group layout refuses the snapshot")
    rmdir_rec(wide)
}

// A `qwen4_moe` transformers checkpoint through the safetensors meta: one layer, QM_EXPERTS experts of QM_FFE x QM_DIM
// projections, an n-gram table of two shards of QM_NG_ROWS rows.

let private QM_DIM = 64
let private QM_FFE = 16
let private QM_EXPERTS = 2
let private QM_NG_ROWS = 3
let private QM_QK_ROWS = 64    //! the deltanet's q and k rows: 2 x key heads x key head dim
let private QM_V_HEADS = 4
let private QM_V_DIM = 16

let private QM_CONFIG = "\{\"model_type\":\"qwen4_moe\",\"image_token_id\":77,\"text_config\":\{\"hidden_size\":64,\"num_hidden_layers\":1,\"num_attention_heads\":4,\"num_key_value_heads\":2,\"head_dim\":16,\"max_position_embeddings\":1024,\"rms_norm_eps\":1e-06,\"rope_parameters\":\{\"rope_theta\":10000000,\"partial_rotary_factor\":0.25,\"mrope_section\":[1,1,0]\},\"full_attention_interval\":1,\"linear_conv_kernel_dim\":4,\"linear_key_head_dim\":16,\"linear_num_key_heads\":2,\"linear_num_value_heads\":4,\"linear_value_head_dim\":16,\"num_experts\":2,\"num_experts_per_tok\":1,\"moe_intermediate_size\":16,\"output_gate_type\":\"sigmoid\",\"hc_count\":4,\"hc_lowrank\":32,\"indexer_n_heads\":2,\"indexer_head_dim\":2,\"indexer_kv_heads\":1,\"indexer_budget\":8,\"indexer_compress_ratio\":4,\"layer_types\":[\"full_attention\"],\"ple_layer_ids\":[1],\"ngram_size\":3,\"heads_per_ngram\":2,\"ple_embed_dim\":64,\"ple_conv_kernel_size\":4,\"eos_token_id\":5,\"mtp_num_hidden_layers\":1\}\}"

enum private ExpertKind {
    gate
    up
    down
}

//! what a written checkpoint gets wrong
enum private QmDefect {
    none
    no_block_scales      //! expert 1's gate projection carries no block scales
    float_experts        //! expert 0's gate codes are BF16
    scales_dtype         //! expert 1's up block scales are U8
    head_stack_shape     //! the draft head's down stack is half as wide
    expert_geometry      //! every expert's gate projection is twice the config's rows
    head_geometry        //! the draft head's stacks agree with each other at twice the config's ffe
    ngram_shard_dtype    //! n-gram shard 1 is U8
    ngram_shard_short    //! n-gram shard 1 holds a byte less than its shape
    eh_dtypes            //! the head's hidden projection is F16 beside a BF16 embedding projection
    indexer_width        //! the indexer's projection is twice the config's hidden size wide
    eh_width             //! the head's embedding projection is twice the config's hidden size wide
    deltanet_width       //! the deltanet's qkv plane holds its elements as twice the rows of half the width
    scale_dtype          //! expert 0's gate scale is a U32 holding 1.0's bytes
    scale_pair           //! expert 1's down scale holds two floats
    ngram_scale_dtype    //! the n-gram table's scale is a U32 holding 1.0's bytes
}

typedef QmTensors = array<tuple<name : string; dtype : string; shape : string; data : array<uint8>>>

let private QM_KINDS = fixed_array(ExpertKind.gate, ExpertKind.up, ExpertKind.down)

def private kind_rows(kind : ExpertKind) : int => kind == ExpertKind.down ? QM_DIM : QM_FFE
def private kind_cols(kind : ExpertKind) : int => kind == ExpertKind.down ? QM_FFE : QM_DIM

//! code byte j of expert e's `kind` projection: two e2m1 codes, the even element's in the low nibble
def private fp4_code(e : int; kind : ExpertKind; j : int) : int => (e * 53 + int(kind) * 17 + j * 7 + 5) & 255

//! block scale byte g of the same projection: an E4M3 byte near 1, every fifth with the sign bit a converter drops
def private fp4_scale(e : int; kind : ExpertKind; g : int) : int => (48 + ((e * 3 + int(kind) * 5 + g) & 31)) | (g % 5 == 0 ? 128 : 0)

def private fp4_elem(e : int; kind : ExpertKind; i : int) : int => (fp4_code(e, kind, i / 2) >> ((i & 1) * 4)) & 15

//! weight i of the projection by the formats' definitions: its e2m1 value times its 16-weight block's scale
def private fp4_weight(e : int; kind : ExpertKind; i : int) : float
    => float(mx4_val(fp4_elem(e, kind, i))) * e4m3_value(fp4_scale(e, kind, i / 16) & 127)

enum private NibblePairing {
    gguf          //! a sub-block's byte j holds its elements j and j + 8
    checkpoint    //! ... its elements 2j and 2j + 1, as the checkpoint's own bytes do
}

//! experts [e0, e0 + n) of `kind` as NVFP4 disk blocks: four scales, then each sub-block's eight bytes under `pairing`
def private fp4_ref_disk(e0, n : int; kind : ExpertKind; pairing : NibblePairing) : array<uint8> {
    var d : array<uint8>
    d |> reserve(n * QM_DIM * QM_FFE / 64 * 36)
    for (e in range(e0, e0 + n)) {
        for (blk in range(QM_DIM * QM_FFE / 64)) {
            for (s in range(4)) {
                d |> push(uint8(fp4_scale(e, kind, blk * 4 + s) & 127))
            }
            for (sub in range(4)) {
                let at = blk * 64 + sub * 16
                for (j in range(8)) {
                    let lo = pairing == NibblePairing.gguf ? fp4_elem(e, kind, at + j) : fp4_elem(e, kind, at + 2 * j)
                    let hi = pairing == NibblePairing.gguf ? fp4_elem(e, kind, at + j + 8) : fp4_elem(e, kind, at + 2 * j + 1)
                    d |> push(uint8(lo | (hi << 4)))
                }
            }
        }
    }
    return <- d
}

//! the nv4 planes of `disk` (whole 144-byte superblocks) through the format's codec
def private nv4_planes(disk : array<uint8>) : tuple<kq : array<uint8>; ks : array<uint8>> {
    let nsb = long_length(disk) / 144l
    var kq, ks : array<uint8>
    kq |> resize(nsb * NV4_QSB)
    ks |> resize(nsb * NV4_SSB)
    unsafe {
        kq_transcode_units(KqFmt.nv4, addr<uint8 const?>(disk[0]), addr(kq[0]), addr(ks[0]), 0l, nsb, 144l, NV4_QSB, NV4_SSB)
    }
    return <- (kq <- kq, ks <- ks)
}

def private same_bytes(a, b : array<uint8>) : bool {
    return false if (length(a) != length(b))
    for (x, y in a, b) {
        return false if (x != y)
    }
    return true
}

//! the elements of `a` that equal `ref` at their index
def private matching(a : array<float>; ref : block<(i : int) : float>) : int {
    var n = 0
    for (x, i in a, count()) {
        n += x == invoke(ref, i) ? 1 : 0
    }
    return n
}

//! the head's fused gate|up stack (experts, 2 x ffe rows, dim) and its down stack (experts, dim rows, ffe): integers BF16 holds exactly
def private head_gate_up_value(e, r, k : int) : float => float(((e * 41 + r * 7 + k * 3) & 127) - 64)
def private head_down_value(e, r, k : int) : float => float(((e * 29 + r * 3 + k * 11) & 127) - 64)

//! the deltanet's stored planes: the qkv rows, the alpha rows and the out projection
def private qkv_value(r, k : int) : float => float(((r * 3 + k * 5) & 127) - 64)
def private alpha_value(r, k : int) : float => float((r * 17 + k) & 63)
def private out_value(r, k : int) : float => float(((r * 7 + k * 9) & 127) - 64)

//! the stored value head of tiled value head `vt`: two key heads, two value heads a key head
def private stored_head(vt : int) : int => (vt % 2) * 2 + vt / 2

//! the stored row of the qkv plane's tiled row `r`: the q and k rows as stored, the value rows a tiled head at a time
def private qkv_stored_row(r : int) : int
    => r < QM_QK_ROWS ? r : QM_QK_ROWS + stored_head((r - QM_QK_ROWS) / QM_V_DIM) * QM_V_DIM + (r - QM_QK_ROWS) % QM_V_DIM

//! the head's two input projections, [dim, dim] each: integers BF16 holds exactly
def private eh_embed_value(r, k : int) : float => float((r * 37 + k * 5) & 127)
def private eh_hidden_value(r, k : int) : float => -float((r * 29 + k * 3) & 127) - 1.0

//! the indexer's fused q|k projection: four query rows, then two key rows
def private indexer_value(r, k : int) : float => float(((r * 9 + k * 5) & 127) - 64)

def private f8_code(s, r, j : int) : int => (s * 91 + r * 13 + j * 3 + 1) & 255

def private qm_expert_tensors(var ts : QmTensors; base : string; defect : QmDefect) {
    ts |> reserve(length(ts) + QM_EXPERTS * 12)
    for (e in range(QM_EXPERTS)) {
        for (kind in QM_KINDS) {
            let rows = kind_rows(kind) * (defect == QmDefect.expert_geometry && kind == ExpertKind.gate ? 2 : 1)
            let cols = kind_cols(kind)
            let mod = "{base}.{e}.{kind}_proj"
            let floats = defect == QmDefect.float_experts && e == 0 && kind == ExpertKind.gate
            ts |> emplace((name = "{mod}.weight", dtype = floats ? "BF16" : "U8", shape = "[{rows},{floats ? cols / 4 : cols / 2}]",
                data <- [for (j in range(rows * cols / 2)); uint8(fp4_code(e, kind, j))]))
            if (!(defect == QmDefect.no_block_scales && e == 1 && kind == ExpertKind.gate)) {
                ts |> emplace((name = "{mod}.weight_scale", dtype = defect == QmDefect.scales_dtype && e == 1 && kind == ExpertKind.up ? "U8" : "F8_E4M3",
                    shape = "[{rows},{cols / 16}]", data <- [for (g in range(rows * cols / 16)); uint8(fp4_scale(e, kind, g))]))
            }
            let pair = defect == QmDefect.scale_pair && e == 1 && kind == ExpertKind.down
            ts |> emplace((name = "{mod}.weight_scale_2", dtype = defect == QmDefect.scale_dtype && e == 0 && kind == ExpertKind.gate ? "U32" : "F32",
                shape = pair ? "[2]" : "[1]", data <- le_bytes(pair ? [1.0, 1.0] : [0.25 * float(1 + e + 2 * int(kind))])))
            ts |> emplace((name = "{mod}.input_scale", dtype = "F32", shape = "[1]", data <- le_bytes([7.0])))
        }
    }
}

def private qm_deltanet_tensors(var ts : QmTensors; base : string; defect : QmDefect) {
    let rows = QM_QK_ROWS + QM_V_HEADS * QM_V_DIM
    let qkv_shape = defect == QmDefect.deltanet_width ? "[{2 * rows},{QM_DIM / 2}]" : "[{rows},{QM_DIM}]"
    ts |> emplace((name = "{base}.A_log", dtype = "F32", shape = "[{QM_V_HEADS}]", data <- le_bytes([0.0, 0.5, 1.0, 1.5])))
    ts |> emplace((name = "{base}.dt_bias", dtype = "F32", shape = "[{QM_V_HEADS}]", data <- le_bytes([1.0, 2.0, 3.0, 4.0])))
    ts |> emplace((name = "{base}.conv1d.weight", dtype = "BF16", shape = "[{rows},1,4]", data <- half_bytes([for (i in range(rows * 4)); float(i & 127)], true)))
    ts |> emplace((name = "{base}.in_proj_qkv.weight", dtype = "BF16", shape = qkv_shape,
        data <- half_bytes([for (i in range(rows * QM_DIM)); qkv_value(i / QM_DIM, i % QM_DIM)], true)))
    ts |> emplace((name = "{base}.in_proj_a.weight", dtype = "BF16", shape = "[{QM_V_HEADS},{QM_DIM}]",
        data <- half_bytes([for (i in range(QM_V_HEADS * QM_DIM)); alpha_value(i / QM_DIM, i % QM_DIM)], true)))
    ts |> emplace((name = "{base}.out_proj.weight", dtype = "BF16", shape = "[{QM_DIM},{QM_V_HEADS * QM_V_DIM}]",
        data <- half_bytes([for (i in range(QM_DIM * QM_V_HEADS * QM_V_DIM)); out_value(i / (QM_V_HEADS * QM_V_DIM), i % (QM_V_HEADS * QM_V_DIM))], true)))
}

//! the draft head's tensors: its two input projections and its fused gate|up and down expert stacks
def private qm_head_tensors(var ts : QmTensors; defect : QmDefect) {
    let head_ffe = defect == QmDefect.head_geometry ? 2 * QM_FFE : QM_FFE
    let eh_cols = defect == QmDefect.eh_width ? 2 * QM_DIM : QM_DIM
    let down_cols = defect == QmDefect.head_stack_shape ? QM_FFE / 2 : head_ffe
    ts |> reserve(length(ts) + 4)
    ts |> emplace((name = "mtp.fc_embedding.weight", dtype = "BF16", shape = "[{QM_DIM},{eh_cols}]", data <- half_bytes([for (i in range(QM_DIM * eh_cols)); eh_embed_value(i / eh_cols, i % eh_cols)], true)))
    ts |> emplace((name = "mtp.fc_hidden.weight", dtype = defect == QmDefect.eh_dtypes ? "F16" : "BF16", shape = "[{QM_DIM},{QM_DIM}]", data <- half_bytes([for (i in range(QM_DIM * QM_DIM)); eh_hidden_value(i / QM_DIM, i % QM_DIM)], true)))
    ts |> emplace((name = "mtp.layers.0.mlp.experts.gate_up_proj", dtype = "BF16", shape = "[{QM_EXPERTS},{2 * head_ffe},{QM_DIM}]",
            data <- half_bytes([for (i in range(QM_EXPERTS * 2 * head_ffe * QM_DIM)); head_gate_up_value(i / (2 * head_ffe * QM_DIM), i / QM_DIM % (2 * head_ffe), i % QM_DIM)], true)))
    ts |> emplace((name = "mtp.layers.0.mlp.experts.down_proj", dtype = "BF16", shape = "[{QM_EXPERTS},{QM_DIM},{down_cols}]",
            data <- half_bytes([for (i in range(QM_EXPERTS * QM_DIM * down_cols)); head_down_value(i / (QM_DIM * down_cols), i / down_cols % QM_DIM, i % down_cols)], true)))
}

//! a `qwen4_moe` checkpoint folder with `defect`, its Jinja template under `tokenizer-compat/`; "" where a write failed
def private write_qm_checkpoint(defect : QmDefect) : string {
    var err = ""
    let dir = create_temp_directory("dasllama_st_qm_", err)
    return "" if (!empty(err))
    let lp = "model.language_model.layers.0"
    let ng = "{lp}.ple.ple_embedding.ngram_embedding"
    let qk_cols = defect == QmDefect.indexer_width ? 2 * QM_DIM : QM_DIM
    var ng1 <- [for (i in range(QM_NG_ROWS * QM_DIM)); uint8(f8_code(1, i / QM_DIM, i % QM_DIM))]
    if (defect == QmDefect.ngram_shard_short) {
        ng1 |> pop()
    }
    var ts <- [(name = "model.language_model.embed_tokens.weight", dtype = "BF16", shape = "[2,{QM_DIM}]", data <- half_bytes([for (i in range(2 * QM_DIM)); float(i & 63)], true)),
        (name = "lm_head.weight", dtype = "BF16", shape = "[2,{QM_DIM}]", data <- half_bytes([for (i in range(2 * QM_DIM)); float(100 - i)], true)),
        (name = "{lp}.self_attn.q_norm.weight", dtype = "BF16", shape = "[4]", data <- half_bytes([0.25, -0.5, 0.125, 0.0], true)),
        (name = "{lp}.ple.ple_embedding.layer_multipliers", dtype = "I64", shape = "[3]", data <- le_bytes([23703573157769l, 20109073645365l, 8052911324071l])),
        (name = "{lp}.ple.ple_embedding.ngram_heads_offsets", dtype = "I64", shape = "[4]", data <- le_bytes([0l, 7l, 14l, 21l])),
        (name = "{lp}.ple.ple_embedding.ngram_heads_vocab_sizes", dtype = "I64", shape = "[4]", data <- le_bytes([7l, 7l, 7l, 7l])),
        (name = "{lp}.ple.conv1d.weight", dtype = "BF16", shape = "[8,1,4]", data <- half_bytes([for (i in range(32)); float(i)], true)),
        (name = "{lp}.self_attn.indexer.index_qk_proj.weight", dtype = "BF16", shape = "[6,{qk_cols}]", data <- half_bytes([for (i in range(6 * qk_cols)); indexer_value(i / qk_cols, i % qk_cols)], true)),
        (name = "{ng}.shard_1.weight", dtype = defect == QmDefect.ngram_shard_dtype ? "U8" : "F8_E4M3", shape = "[{QM_NG_ROWS},{QM_DIM}]", data <- ng1),
        (name = "{ng}.weight_scale", dtype = defect == QmDefect.ngram_scale_dtype ? "U32" : "F32", shape = "[1]", data <- le_bytes([0.5])),
        (name = "{ng}.shard_0.weight", dtype = "F8_E4M3", shape = "[{QM_NG_ROWS},{QM_DIM}]", data <- [for (i in range(QM_NG_ROWS * QM_DIM)); uint8(f8_code(0, i / QM_DIM, i % QM_DIM))])]
    qm_expert_tensors(ts, "{lp}.mlp.experts", defect)
    qm_deltanet_tensors(ts, "{lp}.linear_attn", defect)
    qm_head_tensors(ts, defect)
    let compat = path_join(dir, "tokenizer-compat")
    mkdir(compat)
    let ok = (write_safetensors(path_join(dir, "model.safetensors"), ts) && fwrite(path_join(dir, "config.json"), QM_CONFIG)
        && fwrite(path_join(compat, "tokenizer.json"), "\{\}") && fwrite(path_join(compat, "chat_template.jinja"), QM_TEMPLATE))
    return ok ? dir : ""
}

let private QM_TEMPLATE = "qm-template \{\{ messages \}\}"

//! `blk` panics, and its message holds `says`
def private panics_saying(t : T?; says, what : string; blk : block<void>) {
    var why = ""
    try {
        invoke(blk)
    } recover {
        why = this_context().last_exception
    }
    t |> success(find(why, says) >= 0, "{what}: '{why}'")
}

//! the trunk's ModelOpt stacks: one tensor a kind, its values and its nv4 planes against the definitions
def private qm_fp4_cells(t : T?; m : GGUFMeta; bytes : array<uint8>) {
    let per = QM_DIM * QM_FFE
    for (kind in QM_KINDS) {
        let name = "blk.0.ffn_{kind}_exps.weight"
        let ti = gguf_find_tensor(m, name)
        t |> success(ti >= 0, "{name}: the experts' modules present one stack")
        continue if (ti < 0)
        t |> equal(m.tensors[ti].ggml_type, GGML_TYPE_FP4_CODES, "{name}: codes apart from their block scales")
        t |> equal(m.tensors[ti].dims, [int64(kind_cols(kind)), int64(kind_rows(kind)), int64(QM_EXPERTS)], "{name}: [cols, rows, experts]")
        t |> equal(length(gguf_runs_of(m, name)), QM_EXPERTS, "{name}: a run an expert")
        var inscope sc <- gguf_read_f32_arr(m, bytes, "blk.0.ffn_{kind}_exps.scale", "test")
        t |> success(length(sc) == QM_EXPERTS && sc[0] == 0.25 * float(1 + 2 * int(kind)) && sc[1] == 0.25 * float(2 + 2 * int(kind)) && sc[0] != sc[1],
            "{name}: each expert's weight_scale_2 is its entry of the stack's .scale, the two apart")
        var inscope w <- gguf_read_f32_arr(m, bytes, name, "test")
        t |> equal(matching(w, $(i) => fp4_weight(i / per, kind, i % per)), QM_EXPERTS * per, "{name}: every weight its e2m1 code times its block's E4M3 scale, the sign bit dropped")
        t |> success(matching(w, $(i) => fp4_weight(1 - i / per, kind, i % per)) < QM_EXPERTS * per, "{name}: the experts swapped miss (the control)")
        var inscope raw : array<uint8>
        t |> equal(gguf_read_tensor_raw(m, bytes, name, raw), int64(QM_EXPERTS * per / 2), "{name}: its bytes are two codes each")
        var codes <- [for (j in range(QM_EXPERTS * per / 2)); uint8(fp4_code(j / (per / 2), kind, j % (per / 2)))]
        t |> success(same_bytes(raw, codes), "{name}: read raw, the experts' code bytes end to end")
        var kq, ks, lq, ls, pq, ps : array<uint8>
        kq |> resize(QM_EXPERTS * per / 256 * int(NV4_QSB))
        ks |> resize(QM_EXPERTS * per / 256 * int(NV4_SSB))
        gguf_transcode_kq(m, bytes, name, KqFmt.nv4, kq, ks, 0l, int64(QM_EXPERTS * per))
        var gdisk <- fp4_ref_disk(0, QM_EXPERTS, kind, NibblePairing.gguf)
        var ref <- nv4_planes(gdisk)
        t |> success(same_bytes(kq, ref.kq) && same_bytes(ks, ref.ks), "{name}: the nv4 planes are the ones the GGUF's disk blocks give")
        var sdisk <- fp4_ref_disk(0, QM_EXPERTS, kind, NibblePairing.checkpoint)
        var stored <- nv4_planes(sdisk)
        t |> success(!same_bytes(kq, stored.kq), "{name}: the checkpoint's own nibble pairing gives other planes (the control)")
        lq |> resize(per / 256 * int(NV4_QSB))
        ls |> resize(per / 256 * int(NV4_SSB))
        gguf_transcode_kq(m, bytes, name, KqFmt.nv4, lq, ls, 0l, int64(per), int64(per))
        var ldisk <- fp4_ref_disk(1, 1, kind, NibblePairing.gguf)
        var last <- nv4_planes(ldisk)
        t |> success(same_bytes(lq, last.kq) && same_bytes(ls, last.ks), "{name}: the second expert alone reads its own run under its own block scales")
        pq |> resize(per / 256 * int(NV4_QSB))
        ps |> resize(per / 256 * int(NV4_SSB))
        gguf_transcode_kq(m, bytes, "blk.0.ffn_{kind}_exps.0.weight", KqFmt.nv4, pq, ps, 0l, int64(per))
        var fdisk <- fp4_ref_disk(0, 1, kind, NibblePairing.gguf)
        var first <- nv4_planes(fdisk)
        t |> success(same_bytes(pq, first.kq) && same_bytes(ps, first.ks) && !same_bytes(pq, last.kq), "{name}: an expert's own codes tensor, stored whole, gives its planes and not the other expert's")
        panics_saying(t, "not superblock-aligned", "{name}: a plane offset inside a superblock is refused") {
            gguf_transcode_kq(m, bytes, name, KqFmt.nv4, kq, ks, 64l, int64(per))
        }
        panics_saying(t, "no whole superblocks under its block scales", "{name}: an f32 read inside a superblock is refused") {
            var inscope part : array<float>
            part |> resize(256)
            gguf_read_tensor_f32(m, bytes, "blk.0.ffn_{kind}_exps.0.weight", part, 0l, 256l, 16l)
        }
        delete codes
        delete kq
        delete ks
        delete lq
        delete ls
        delete pq
        delete ps
        delete gdisk
        delete sdisk
        delete ldisk
        delete fdisk
        delete ref
        delete stored
        delete last
        delete first
    }
}

//! the draft head's planes: its stacks off the fused gate|up tensor, a slice across two experts, the joined input projection
def private qm_head_cells(t : T?; m : GGUFMeta; bytes : array<uint8>) {
    let per = QM_DIM * QM_FFE
    for (kind, half in ["gate", "up"], [0, 1]) {
        let name = "blk.1.ffn_{kind}_exps.weight"
        t |> equal(gguf_tensor_type(m, name), GGML_TYPE_BF16, "{name}: the head's float stack keeps its dtype")
        t |> equal(m.tensors[gguf_need_tensor(m, name, "test")].dims, [int64(QM_DIM), int64(QM_FFE), int64(QM_EXPERTS)], "{name}: [dim, ffe, experts]")
        var inscope w <- gguf_read_f32_arr(m, bytes, name, "test")
        t |> equal(matching(w, $(i) => head_gate_up_value(i / per, half * QM_FFE + i % per / QM_DIM, i % QM_DIM)), QM_EXPERTS * per, "{name}: an expert's {kind} rows off the fused stack")
        t |> success(matching(w, $(i) => head_gate_up_value(i / per, (1 - half) * QM_FFE + i % per / QM_DIM, i % QM_DIM)) < QM_EXPERTS * per, "{name}: the other half's rows miss (the control)")
    }
    var inscope across : array<float>
    across |> resize(2 * QM_DIM)
    gguf_read_tensor_f32(m, bytes, "blk.1.ffn_gate_exps.weight", across, 0l, int64(2 * QM_DIM), int64(per - QM_DIM))
    t |> equal(matching(across, $(i) => (i < QM_DIM ? head_gate_up_value(0, QM_FFE - 1, i) : head_gate_up_value(1, 0, i - QM_DIM))), 2 * QM_DIM,
        "a slice across two experts: the first's last gate row, then the second's first")
    t |> success(matching(across, $(i) => head_gate_up_value(0, QM_FFE - 1 + i / QM_DIM, i % QM_DIM)) < 2 * QM_DIM, "... and not the first expert's next stored row, an up row (the control)")
    var inscope dn <- gguf_read_f32_arr(m, bytes, "blk.1.ffn_down_exps.weight", "test")
    t |> equal(matching(dn, $(i) => head_down_value(i / per, i % per / QM_FFE, i % QM_FFE)), QM_EXPERTS * per, "the head's down stack reads as stored")
    t |> success(matching(dn, $(i) => head_down_value(1 - i / per, i % per / QM_FFE, i % QM_FFE)) < QM_EXPERTS * per, "... the experts swapped miss (the control)")
    panics_saying(t, "stored as runs of other tensors", "a reader that takes a tensor whole refuses a stack of runs") {
        var inscope halves : array<uint16>
        halves |> resize(QM_EXPERTS * per)
        gguf_transcode_bf16(m, bytes, "blk.1.ffn_gate_exps.weight", halves, 0l, int64(QM_EXPERTS * per))
    }
    let ei = gguf_find_tensor(m, "blk.1.nextn.eh_proj.weight")
    t |> success(ei >= 0, "float fc_embedding | fc_hidden -> nextn.eh_proj")
    return if (ei < 0)
    t |> equal(m.tensors[ei].ggml_type, GGML_TYPE_BF16, "the joined projection keeps the checkpoint's dtype")
    t |> equal(m.tensors[ei].dims, [int64(2 * QM_DIM), int64(QM_DIM)], "the two halves' columns end to end")
    var inscope eh <- gguf_read_f32_arr(m, bytes, "blk.1.nextn.eh_proj.weight", "test")
    let wide = 2 * QM_DIM
    t |> equal(matching(eh, $(i) => (i % wide < QM_DIM ? eh_embed_value(i / wide, i % wide) : eh_hidden_value(i / wide, i % wide - QM_DIM))),
        QM_DIM * wide, "every row its embedding half, then its hidden half")
    t |> success(matching(eh, $(i) => (i % wide < QM_DIM ? eh_hidden_value(i / wide, i % wide) : eh_embed_value(i / wide, i % wide - QM_DIM))) < QM_DIM * wide,
        "... the halves swapped miss (the control)")
}

//! the layer's planes: the classifier, a zero-centred gain, the indexer's row windows, the conv's dims, the deltanet in the
//! kernels' tiled order
def private qm_layer_cells(t : T?; m : GGUFMeta; bytes : array<uint8>) {
    t |> equal(m.tensors[gguf_need_tensor(m, "output.weight", "test")].dims, [int64(QM_DIM), 2l], "the top-level lm_head is the classifier")
    var inscope qn <- gguf_read_f32_arr(m, bytes, "blk.0.attn_q_norm.weight", "test")
    t |> equal(qn, [1.25, 0.5, 1.125, 1.0], "a zero-centred q_norm under model.language_model. reads 1 + w, not the stored w")
    var inscope q <- gguf_read_f32_arr(m, bytes, "blk.0.indexer.q_proj.weight", "test")
    var inscope k <- gguf_read_f32_arr(m, bytes, "blk.0.indexer.k_proj.weight", "test")
    t |> success(length(q) == 4 * QM_DIM && length(k) == 2 * QM_DIM, "a float index_qk_proj is two row windows: four query rows, two key rows")
    t |> equal(matching(k, $(i) => indexer_value(4 + i / QM_DIM, i % QM_DIM)), 2 * QM_DIM, "the key rows start four rows in")
    t |> success(matching(k, $(i) => indexer_value(i / QM_DIM, i % QM_DIM)) < 2 * QM_DIM, "... and are not the first rows (the control)")
    t |> equal(m.tensors[gguf_need_tensor(m, "blk.0.ple_conv1d.weight", "test")].dims, [4l, 8l], "a torch depthwise conv [channels, 1, taps] drops its unit dim")
    var inscope qkv <- gguf_read_f32_arr(m, bytes, "blk.0.attn_qkv.weight", "test")
    t |> equal(matching(qkv, $(i) => qkv_value(qkv_stored_row(i / QM_DIM), i % QM_DIM)), length(qkv), "the float qkv plane's value rows read in the tiled head order")
    t |> success(matching(qkv, $(i) => qkv_value(i / QM_DIM, i % QM_DIM)) < length(qkv), "... not in the stored order (the control)")
    var inscope al <- gguf_read_f32_arr(m, bytes, "blk.0.ssm_alpha.weight", "test")
    t |> equal(matching(al, $(i) => alpha_value(stored_head(i / QM_DIM), i % QM_DIM)), length(al), "the alpha rows read a row a tiled head")
    t |> success(matching(al, $(i) => alpha_value(i / QM_DIM, i % QM_DIM)) < length(al), "... not in the stored order (the control)")
    let vcols = QM_V_HEADS * QM_V_DIM
    var inscope ou <- gguf_read_f32_arr(m, bytes, "blk.0.ssm_out.weight", "test")
    t |> equal(matching(ou, $(i) => out_value(i / vcols, stored_head(i % vcols / QM_V_DIM) * QM_V_DIM + i % QM_V_DIM)), length(ou), "the out projection reads its columns a tiled head's segment at a time")
    t |> success(matching(ou, $(i) => out_value(i / vcols, i % vcols)) < length(ou), "... not in the stored order (the control)")
    panics_saying(t, "is not whole", "a permuted float read inside a row is refused") {
        var inscope part : array<float>
        part |> resize(QM_DIM)
        gguf_read_tensor_f32(m, bytes, "blk.0.attn_qkv.weight", part, 0l, int64(QM_DIM), 1l)
    }
    var inscope sa <- gguf_read_f32_arr(m, bytes, "blk.0.ssm_a", "test")
    t |> equal(sa, [-exp(0.0), -exp(1.0), -exp(0.5), -exp(1.5)], "the deltanet's smalls under model.language_model. read in the tiled head order")
}

def private qm_ngram_cells(t : T?; m : GGUFMeta; bytes : array<uint8>) {
    let ni = gguf_find_tensor(m, "per_layer_token_embd.weight")
    t |> success(ni >= 0, "the F8_E4M3 shards present one per_layer_token_embd")
    return if (ni < 0)
    t |> equal(m.tensors[ni].ggml_type, GGML_TYPE_F8_E4M3, "the table keeps its F8_E4M3 bytes")
    t |> equal(m.tensors[ni].dims, [int64(QM_DIM), int64(2 * QM_NG_ROWS)], "[row width, every shard's rows]")
    var inscope raw : array<uint8>
    let shard = QM_NG_ROWS * QM_DIM
    t |> equal(gguf_read_tensor_raw(m, bytes, "per_layer_token_embd.weight", raw), int64(2 * shard), "a byte a weight")
    var index_order <- [for (i in range(2 * shard)); uint8(f8_code(i / shard, i % shard / QM_DIM, i % QM_DIM))]
    var file_order <- [for (i in range(2 * shard)); uint8(f8_code(1 - i / shard, i % shard / QM_DIM, i % QM_DIM))]
    t |> success(same_bytes(raw, index_order) && !same_bytes(raw, file_order), "the shards' bytes in index order, not the order the file holds them in")
    var inscope ns <- gguf_read_f32_arr(m, bytes, "per_layer_token_embd.scale", "test")
    t |> equal(ns, [0.5], "the table's weight_scale is its .scale")
    delete index_order
    delete file_order
}

//! the readers' refusals of a meta no checkpoint gives: codes with no block scales, a permute on a plane that is no float,
//! runs longer than their tensor
def private qm_meta_tripwires(t : T?; m : GGUFMeta; bytes : array<uint8>) {
    let per = QM_DIM * QM_FFE
    var broken := m
    broken.fp4_block_scales |> erase(gguf_find_tensor(broken, "blk.0.ffn_gate_exps.0.weight"))
    var order = GGUFRowPermute()
    broken.permutes |> emplace("blk.0.ffn_up_exps.0.weight", order)
    broken.tensors[gguf_find_tensor(broken, "per_layer_token_embd.weight")].n_elem = int64(QM_DIM)
    panics_saying(t, "is no whole superblocks of FP4 codes under block scales", "codes whose block scales the meta does not name are refused") {
        var kq, ks : array<uint8>
        kq |> resize(QM_EXPERTS * per / 256 * int(NV4_QSB))
        ks |> resize(QM_EXPERTS * per / 256 * int(NV4_SSB))
        gguf_transcode_kq(broken, bytes, "blk.0.ffn_gate_exps.weight", KqFmt.nv4, kq, ks, 0l, int64(QM_EXPERTS * per))
    }
    panics_saying(t, "is stored in another row order", "a permute on an expert's FP4 codes, neither a float nor a triplet, is refused") {
        var part : array<float>
        part |> resize(per)
        gguf_read_tensor_f32(broken, bytes, "blk.0.ffn_up_exps.0.weight", part, 0l, int64(per))
    }
    panics_saying(t, "hold more than its", "runs longer than their tensor are refused") {
        var raw : array<uint8>
        gguf_read_tensor_raw(broken, bytes, "per_layer_token_embd.weight", raw)
    }
    broken.shard_base |> clear()
    delete broken
}

//! the checkpoint with `defect` builds no meta, and the refusal holds `says`
def private qm_refusal(t : T?; defect : QmDefect; says : string) {
    let dir = write_qm_checkpoint(defect)
    t |> success(!empty(dir), "{defect}: the checkpoint is written")
    return if (empty(dir))
    with_nextn_head_(true) {
        panics_saying(t, says, "{defect} refuses the checkpoint by name") {
            with_hf_snapshot(dir) $(_m, _bytes) {
                t |> failure("{defect}: the checkpoint built a meta")
            }
        }
    }
    rmdir_rec(dir)
}

[test(description = "A synthetic one-layer qwen4_moe transformers checkpoint maps its ModelOpt NVFP4 expert modules to one stack a kind whose values and nv4 planes are the GGUF form's, its fused float head stacks, float indexer, joined head projection, torch conv, deltanet planes in the tiled head order and out-of-order F8_E4M3 n-gram shards to the GGUF names, each plane's value read beside a control that misses, and its template off tokenizer-compat")]
def test_safetensors_qwen4_moe_checkpoint(t : T?) {
    let dir = write_qm_checkpoint(QmDefect.none)
    t |> success(!empty(dir), "the synthetic qwen4_moe checkpoint is written")
    return if (empty(dir))
    with_nextn_head_(true) {
        with_hf_snapshot(dir) $(m, bytes) {
            t |> equal(gguf_str(m, bytes, "general.architecture"), "qwen4exp", "model_type qwen4_moe loads as qwen4exp")
            t |> equal(gguf_str_or(m, bytes, "general.name", ""), "Qwen4", "a qwen4_moe checkpoint carries the name the K/V codec's default reads")
            t |> equal(gguf_int(m, bytes, "qwen4exp.block_count"), 1l, "one trunk layer")
            t |> equal(gguf_str_or(m, bytes, "tokenizer.chat_template", ""), QM_TEMPLATE, "the Jinja template under tokenizer-compat/")
            t |> success(gguf_find_tensor(m, "token_embd.weight") >= 0, "the text model under model.language_model. maps")
            qm_fp4_cells(t, m, bytes)
            qm_head_cells(t, m, bytes)
            qm_layer_cells(t, m, bytes)
            qm_ngram_cells(t, m, bytes)
            qm_meta_tripwires(t, m, bytes)
        }
    }
    rmdir_rec(dir)
}

[test(description = "A qwen4_moe checkpoint is refused by name for an expert projection with no block scales, float per-expert codes, block scales of another dtype, a draft-head down stack of another shape, expert projections and head stacks that agree among themselves at another geometry than the config's, an n-gram shard of another dtype or of a byte less than its shape, head projections of two dtypes, an indexer projection or a head projection half of another width than the config's hidden size, a float deltanet plane of another shape than the config's, a scale that is no float tensor and a scale of two values")]
def test_safetensors_qwen4_moe_refusals(t : T?) {
    qm_refusal(t, QmDefect.no_block_scales, "carries no codes (.weight) with their block scales (.weight_scale)")
    qm_refusal(t, QmDefect.float_experts, "load as ModelOpt NVFP4 codes (U8) alone")
    qm_refusal(t, QmDefect.scales_dtype, "is not whole superblocks of U8 FP4 codes")
    qm_refusal(t, QmDefect.head_stack_shape, "are not [experts, 2 x ffe, dim] and [experts, dim, ffe]")
    qm_refusal(t, QmDefect.expert_geometry, "of the config's 16 x 64 projection")
    qm_refusal(t, QmDefect.head_geometry, "at the config's 2 experts, ffe 16, dim 64")
    qm_refusal(t, QmDefect.ngram_shard_dtype, "is not F8_E4M3 rows")
    qm_refusal(t, QmDefect.ngram_shard_short, "spans 191 bytes, its shape 192")
    qm_refusal(t, QmDefect.eh_dtypes, "are no two float planes of one dtype")
    qm_refusal(t, QmDefect.indexer_width, "is not 6 rows of the config's hidden size 64")
    qm_refusal(t, QmDefect.eh_width, "are not [64, 64] each, the config's hidden size")
    qm_refusal(t, QmDefect.deltanet_width, "is not 128 rows of 64, the deltanet plane of the config's geometry")
    qm_refusal(t, QmDefect.scale_dtype, "weight_scale_2' is U32 - a tensor read as floats is F32, F16 or BF16")
    qm_refusal(t, QmDefect.scale_pair, "weight_scale_2' holds 2 values - a scale is one float")
    qm_refusal(t, QmDefect.ngram_scale_dtype, "ngram_embedding.weight_scale' is U32 - a tensor read as floats is F32, F16 or BF16")
}

[test(description = "tensors a synthesized meta carries itself lie one behind the other, each from a place that divides by four, with the values they were given, past what an array grows to unasked too")]
def test_synth_tensors(t : T?) {
    let many = 9l << 20l          // floats: twice as many are past 64 MB
    var inscope m = GGUFMeta()
    var inscope buf <- [1u8]
    var inscope @exact_size v : array<float>
    v |> reserve(many)
    v |> resize(many)
    for (name, x in ["a", "b"], [1.5, 2.5]) {
        v[0] = x
        v[many - 1l] = -x
        gguf_synth_tensor_f32(m, buf, 0, name, [many], v)
    }
    t |> equal([for (i in m.tensors); i.offset], [4l, 4l + many * 4l])
    t |> equal(long_length(buf), 4l + many * 8l)
    for (i, x in m.tensors, [1.5, 2.5]) {
        unsafe {
            let at = addr<float const?>(buf[i.offset])
            t |> equal([at[0], at[1], at[many - 1l]], [x, 0.0, -x], i.name)
        }
    }
}
