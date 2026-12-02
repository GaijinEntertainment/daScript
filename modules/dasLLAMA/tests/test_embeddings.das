options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget: the past-the-context cell prefills 2048 rows
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama   // nolint:STYLE030,LINT019 - the facade's embed / encode, inside the model-gated cells
require dasllama/dasllama_common   // POOLING_* and the Model the cells read
require dasllama/dasllama_blocks   // embed_batch_ and EMBED_WINDOW_ROWS: the batch cells' window split
require dasllama/dasllama_gpu_tier   // moe_gpu_bake_tag: the device cell's armed-tier gate
require dasllama/dasllama_gpu_resident   // moe_gpu_resident_active / gpu_resident_prefills_: the device cell's served witness
require dasllama/dasllama_image   // load_model_uncached: the product's load with no image
require daslib/fio   // nolint:STYLE030,LINT019 - path_join, inside the model-gated cells
require daslib/rtti   // this_context: the logits asks' panic text
require _model_tier
require _cpu_gpu_model   // own_load: the fresh-session cell's loads
require _embedding_cells   // the embedding cells on a loaded model, and the card's example they share

// The embedding rules no model file carries, and the one cell that holds several models at once. An embedding file names its
// pooling (`{arch}.pooling_type`) and ends every text with EOS (`add_eos_token`); a chat model names neither and is read by the
// mean. Each model file's embedding cells run on its block's forms (`_embedding_cells.das`, the Qwen3-Embedding Metal cell
// among them in `test_gpu_resident_qwen3.das`); the fresh-session cell's loads are its own. It skips off the JIT and without
// its carriers; the no-output-layer cell, the CPU and Metal homes' loads, skips where a discrete home is armed.

[test(description = "`session_keeps_rows_only` is false exactly for recurrent state, a NextN head and the per-layer n-gram ring")]
def test_embeddings_session_rules(t : T?) {
    t |> run("session_keeps_rows_only reads the session state a forward from 0 does not rewrite - recurrent state, a NextN head, the n-gram ring - and nothing else") @(tt : T?) {
        tt |> success(session_keeps_rows_only(Config()), "a plain decoder keeps only its rows")
        tt |> success(!session_keeps_rows_only(Config(recr_mask = 1ul)), "recurrent state outlives the rows")
        tt |> success(!session_keeps_rows_only(Config(n_layer_nextn = 1l)), "so does a NextN head's row")
        tt |> success(!session_keeps_rows_only(Config(ple_layer = 0l)), "so does the per-layer-embedding n-gram ring")
        tt |> success(session_keeps_rows_only(Config(n_embd_per_layer = 256l)), "per-layer embeddings alone are per row")
        tt |> success(session_keeps_rows_only(Config(hyper_conn = true)), "hyper-connection streams are per row")
    }
}

[test(description = "`embed_pool_key` tells two same-geometry models with empty fblobs apart while one model reads one key")]
def test_embeddings_pool_key(t : T?) {
    t |> run("the embed pool's key tells two loaded models apart by their planes - a mapped or trimmed model's empty fblob included") @(tt : T?) {
        var a = Model()
        var b = Model()
        a.qblob |> resize(64)
        b.qblob |> resize(64)
        tt |> success(embed_pool_key(a, KVDtype.f32, false) != embed_pool_key(b, KVDtype.f32, false), "two models of one geometry, no fblob: two keys")
        tt |> equal(embed_pool_key(a, KVDtype.f32, false), embed_pool_key(a, KVDtype.f32, false), "the control: one model reads one key")
        delete a
        delete b
    }
}

[test(description = "A Qwen3.5 deltanet batch takes fresh sessions without rebuilding the embed pool and matches its singles, and a pooled model of another geometry rebuilds the pool once while the embedding model's next read returns its earlier vector")]
def test_embeddings_batch_fresh_sessions(t : T?) {
    own_load("the cell holds several models loaded at once: the embedding model stays loaded across a Qwen3.5 load and a tinyllama load, its pool keyed to it, so its second read checks the pool rebuilt for another geometry")
    t |> run("a model whose session carries state past its rows (Qwen3.5 deltanet) takes fresh sessions: batch matches single; a pooled model of another geometry between two reads leaves the second read right (Qwen3.5 0.8B, tinyllama, 0.6B Q8_0)") <| @(tt : T?) {
        let path = path_join(models_dir(), "Qwen3.5-0.8B-Q8_0.gguf")
        let emb_path = path_join(models_dir(), "Qwen3-Embedding-0.6B-Q8_0.gguf")
        let other_path = path_join(models_dir(), "tinyllama-1.1b-chat-v1.0.Q8_0.gguf")
        return if (!jit_model_available(tt, path) || !jit_model_available(tt, emb_path) || !jit_model_available(tt, other_path))
        with_cpu_home_() {   //! the pool and the reads are the CPU rails': every load is the CPU home's, asked by name
            var emb <- load_model_(emb_path, QuantMode.q8)
            var inscope before <- embed(emb, EMB_DOCS[0])
            var m <- load_model_uncached(path, QuantMode.q8)
            tt |> success(!session_keeps_rows_only(m.config), "the carrier keeps recurrent state past its rows - the fresh-session arm")
            var texts <- batch_texts()
            let fresh_builds = embed_pool_builds()
            let worst = batch_vs_single(m, texts, POOLING_MEAN, 0l, EMBED_WINDOW_ROWS)
            tt |> equal(embed_pool_builds(), fresh_builds, "the recurrent model's batch and singles took no pooled session - the pool, keyed to the embedding model, was never rebuilt")
            tt |> success(worst > 0.9999, "the recurrent model's batch against its singles: least cosine {worst}")
            let shifted = batch_vs_single(m, texts, POOLING_MEAN, 0l, EMBED_WINDOW_ROWS, 1)
            tt |> success(shifted < 0.9999, "the control: against another text's single the bar misses ({shifted})")
            var other <- load_model_uncached(other_path, QuantMode.q8)
            let builds = embed_pool_builds()
            var inscope other_v <- embed(other, EMB_DOCS[0])
            tt |> equal(builds + 1, embed_pool_builds(), "another pooled model's geometry rebuilds the pool")
            var inscope other_again <- embed(other, EMB_DOCS[1])
            tt |> equal(builds + 1, embed_pool_builds(), "the control: the same model's next call keeps the pool")
            tt |> equal(other.config.dim, long_length(other_v), "tinyllama reads its own width")
            delete other
            var inscope after <- embed(emb, EMB_DOCS[0])
            tt |> equal(builds + 2, embed_pool_builds(), "... and the embedding model's next call rebuilds it back")
            tt |> success(cosine(before, after) > 0.99999, "the embedding model's pooled session reads the same vector after another model ran ({cosine(before, after)})")
            var inscope after_other <- embed(emb, EMB_DOCS[1])
            tt |> success(cosine(before, after_other) < 0.99999, "the control: another text's read misses the bar ({cosine(before, after_other)})")
            delete texts
            delete m
            delete emb
        }
    }
}

//! `m`'s decode step and its prefill with logits, each asked once: the panic text each raised, "" where it ran
def private logits_asks(m : Model) : tuple<step : string; prefill : string> {
    var step = ""
    var prefill = ""
    with_dasllama_jobque() {
        var s <- make_run_state(m.config)
        try {
            forward(m, s, 1l, 0l)
        } recover {
            step = this_context().last_exception
        }
        try {
            eval_(m, s, [1l, 2l, 3l, 4l])
        } recover {
            prefill = this_context().last_exception
        }
        delete s
    }
    return (step = step, prefill = prefill)
}

//! one table, held once in the form the embed reads: the exact fp32 rows of a float table, the q8 rows of a Q8_0 one
def private table_held_once(m : Model; q8 : bool) : bool {
    let rows = q8 ? m.emb_q8 && m.tok_emb_off < 0l : !m.emb_q8 && m.tok_emb_off >= 0l
    return no_output_layer(m) && !m.cls_q8 && rows
}

//! the no-output-layer cells of the embedding file `file`'s load `m` on `home` (`q8`: its table is Q8_0, `logits`: ask for them)
def private no_output_layer_cells(t : T?; m : Model; file, home : string; q8, logits : bool) {
    t |> success(table_held_once(m, q8), "{file}: the {home} load holds no classifier plane, the table once")
    var cm <- cosine_matrix(m, -1l)
    t |> equal(card_misses(cm), 0, "{file}: the {home} embed reads the card's matrix ({cm})")
    delete cm
    return if (!logits)
    let asks = logits_asks(m)
    t |> success(find(asks.step, NO_OUTPUT_LAYER) >= 0, "{file}: a decode step fails naming the missing output layer: '{asks.step}'")
    t |> success(find(asks.prefill, NO_OUTPUT_LAYER) >= 0, "{file}: a prefill with logits fails naming it: '{asks.prefill}'")
}

[test(description = "Qwen3-Embedding-0.6B f16 and Q8_0, files that declare an embedding model over a tied table, load with no output layer and the table held once - the f16 file's as its exact fp32 rows, the Q8_0 file's as its q8 rows - on the CPU home and on the Metal home, read the card's cosine matrix within EMB_BAR on both, and a decode step or a prefill asking either for logits fails naming the missing output layer")]
def test_embedding_model_has_no_output_layer(t : T?) {
    own_load("asserts on the load itself - the staged planes it lands on: no classifier plane on either home")
    if (!empty(asked_image_tag())) {
        t |> skip("the CPU and Metal homes' loads: a discrete home is armed")
        return
    }
    let f16 = path_join(models_dir(), "Qwen3-Embedding-0.6B-f16.gguf")
    let q8 = path_join(models_dir(), "Qwen3-Embedding-0.6B-Q8_0.gguf")
    return if (!jit_model_available(t, f16) || !jit_model_available(t, q8))
    var m <- load_model_(f16, QuantMode.q8)
    no_output_layer_cells(t, m, "f16", "CPU", false, true)
    delete m
    var mq <- load_model_(q8, QuantMode.q8)
    no_output_layer_cells(t, mq, "Q8_0", "CPU", true, true)
    delete mq
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prior = get_metal_mode()
        set_metal_mode(MetalMode.required)
        var g <- load_model_metal_memory(f16)
        t |> success(g.metal_blob, "the f16 file's Metal load is the blob image")
        no_output_layer_cells(t, g, "f16", "Metal", false, false)
        delete g
        var gq <- load_model_metal_memory(q8)
        t |> success(gq.metal_blob, "the Q8_0 file's Metal load is the blob image")
        no_output_layer_cells(t, gq, "Q8_0", "Metal", true, false)
        delete gq
        set_metal_mode(prior)
    }
}
