options gen2
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_tokenizer
require daslib/fio
require daslib/strings_boost
require _model_tier
require _tokenizer_corpus
require dasllama/dasllama_gguf          // GGUFMeta, gguf_kv_put_*: a tokenizer's keys built in memory
require dasllama/dasllama_bpe           // bpe_tokenizer_of_meta
require dasllama/dasllama_safetensors   // hf_bpe_pre

// Tokenizer regression gates against the upstream test-tokenizer-0 corpora (the .inp/.out files
// shipped next to each ggml-vocab-*.gguf), through the production facade (load_tokenizer_auto ->
// encode/decode) so BOTH backends are covered: byte-level BPE (llama-bpe, qwen2, qwen35, gpt-2),
// SPM-style BPE (gemma-4), and SentencePiece (phi-3, llama-spm). The vocab fixtures are
// machine-local (gitignored model dir), so each case skips cleanly when absent - the file rides
// the runner's model-free suite and reports SKIPPED where the vocab fixtures are not stocked. A
// snapshot twin case also skips where its snapshot tokenizer fixture (`hf-tokenizers/<name>/`) or
// its GGUF twin is not stocked, and where the twin is a category's (the Qwen3.8-27B one,
// qwen35-27b) the run does not name. The
// Mistral v0.3 byte-piece cell's file is the mistral-7b category's: it runs under
// `--category mistral-7b` alone.

// Run the .inp/.out corpus for one vocab: every input must encode to the reference ids, and
// decode(encode(x)) must round-trip losslessly. The first divergence of each kind is carried in
// the assertion message so a red is readable without rerunning.
def private corpus_gate(t : T?; vocab_path : string) {
    var tk <- load_tokenizer_auto(vocab_path)
    var inputs <- split(fread(vocab_path + ".inp"), "\n__ggml_vocab_test__\n")
    var outlines <- split(fread(vocab_path + ".out"), "\n")
    drop_trailing_empty(inputs)
    drop_trailing_empty(outlines)
    // fread returns "" for a missing file — without this check a present .gguf with absent
    // .inp/.out corpora would run 0 vectors and pass trivially
    t |> success(!empty(inputs), "corpus files present and non-empty: {vocab_path}.inp/.out")
    t |> equal(length(inputs), length(outlines))
    var npass = 0
    var rt_ok = 0
    var first_bad = ""
    var first_rt = ""
    for (inp, outl in inputs, outlines) {
        var inscope got <- encode(tk, inp, false)
        if (ids_equal(got, parse_out_ids(outl))) {
            npass++
        } elif (empty(first_bad)) {
            first_bad = "first id mismatch on '{inp}': got {got}, want [{outl}]"
        }
        let dec = decode(tk, got)
        if (dec == inp) {
            rt_ok++
        } elif (empty(first_rt)) {
            first_rt = "first round-trip break on '{inp}': decoded '{dec}'"
        }
        delete got
    }
    t |> equal(npass, length(inputs), first_bad)
    t |> equal(rt_ok, length(inputs), first_rt)
    delete tk
    delete inputs
    delete outlines
}

def private corpus_case(t : T?; title, gguf : string) {
    t |> run(title) @(t : T?) {
        let path = path_join(models_dir(), gguf)
        if (!stat(path).is_valid) {
            t |> skip("{path} not present")
            return
        }
        corpus_gate(t, path)
    }
}

[test(description = "The gemma-4 SPM-style BPE tokenizer encodes every input of the llama.cpp corpus to the reference ids exactly and decodes each back to its input losslessly")]
def test_tokenizer_gemma4(t : T?) {
    corpus_case(t, "gemma4 SPM-style BPE vs the llama.cpp corpus", "ggml-vocab-gemma-4.gguf")
}

[test(description = "The llama3 byte-level BPE tokenizer encodes every input of the llama.cpp corpus to the reference ids exactly and decodes each back to its input losslessly")]
def test_tokenizer_llama_bpe(t : T?) {
    corpus_case(t, "llama3 byte-level BPE vs the llama.cpp corpus", "ggml-vocab-llama-bpe.gguf")
}

[test(description = "The qwen35 BPE tokenizer with mark-absorbing letter runs encodes every llama.cpp corpus input to the reference ids exactly and round-trips each through decode losslessly")]
def test_tokenizer_qwen35(t : T?) {
    corpus_case(t, "qwen35 BPE (mark-absorbing letter runs) vs the llama.cpp corpus", "ggml-vocab-qwen35.gguf")
}

//! a snapshot tokenizer's files (`fixture`, the three `test_fixtures` pins under the models directory) against its GGUF
//! twin's tokenizer: the same ids over the corpus `corpus` (a vocab fixture's .inp beside the models), the same specials
//! and the same token table
def private snapshot_twin_case(t : T?; title, twin, corpus : string; fixture : string[3]) {
    t |> run(title) @(t : T?) {
        let twin_path = path_join(models_dir(), twin)
        return if (!model_available(t, twin_path))
        for (name in fixed_array(corpus, fixture[0], fixture[1], fixture[2])) {
            let p = path_join(models_dir(), name)
            if (!fexist(p)) {
                t |> skip("{p} not present")
                return
            }
        }
        let inp = path_join(models_dir(), corpus)
        var a <- load_tokenizer_auto(dir_name(path_join(models_dir(), fixture[0])))
        var b <- load_tokenizer_auto(twin_path)
        t |> equal(a.bpe.pre, b.bpe.pre, "the split regex names the twin's pre-tokenizer")
        t |> equal(a.bpe.bos_id, b.bpe.bos_id, "bos")
        t |> equal(a.bpe.eos_id, b.bpe.eos_id, "eos")
        t |> equal(a.bpe.add_bos, b.bpe.add_bos, "add_bos")
        t |> equal(length(a.bpe.vocab), length(b.bpe.vocab), "the token table's rows")
        var piece_diff = -1
        for (pa, pb, i in a.bpe.vocab, b.bpe.vocab, count()) {
            if (pa != pb) {
                piece_diff = i
                break
            }
        }
        t |> equal(piece_diff, -1, "the token table's pieces (first differing row)")
        t |> success(ids_equal(a.bpe.token_type, b.bpe.token_type), "the token types")
        t |> equal(length(a.bpe.merge_rank), length(b.bpe.merge_rank), "the merges")
        var inputs <- split(fread(inp), "\n__ggml_vocab_test__\n")
        drop_trailing_empty(inputs)
        var npass = 0
        var first_bad = ""
        for (s in inputs) {
            var inscope x <- encode(a, s, true)
            var inscope y <- encode(b, s, true)
            if (ids_equal(x, y)) {
                npass++
            } elif (empty(first_bad)) {
                first_bad = "first mismatch on '{s}': snapshot {x}, twin {y}"
            }
        }
        t |> success(!empty(inputs), "the corpus is present")
        t |> equal(npass, length(inputs), first_bad)
        delete inputs
        delete a
        delete b
    }
}

[test(description = "A HF snapshot's tokenizer.json loads to the same pre-tokenizer, specials, token table, types and merge count as its GGUF twin and encodes every corpus input to identical ids, for Llama-3.2 and Qwen3.8")]
def test_tokenizer_snapshot_twins(t : T?) {
    snapshot_twin_case(t, "Llama-3.2 tokenizer.json vs its GGUF twin over the llama-bpe corpus", "Llama-3.2-1B-Instruct-Q8_0.gguf",
        "ggml-vocab-llama-bpe.gguf.inp", fixed_array("hf-tokenizers/Llama-3.2-1B-Instruct-8bit/config.json",
            "hf-tokenizers/Llama-3.2-1B-Instruct-8bit/tokenizer.json", "hf-tokenizers/Llama-3.2-1B-Instruct-8bit/tokenizer_config.json"))
    snapshot_twin_case(t, "Qwen3.8 tokenizer.json vs its GGUF twin over the qwen35 corpus", "Qwen3.8-27B-Q4_K_M.gguf",
        "ggml-vocab-qwen35.gguf.inp", fixed_array("hf-tokenizers/Qwen3.8-27B-4bit/config.json",
            "hf-tokenizers/Qwen3.8-27B-4bit/tokenizer.json", "hf-tokenizers/Qwen3.8-27B-4bit/tokenizer_config.json"))
}

//! a snapshot tokenizer written to `dir`: config.json, a three-piece byte-level BPE tokenizer.json on llama3's split
//! regex with one merge and one added token, and tokenizer_config.json spelling BOS - no weight file

//! a tiny BPE vocab under the pre-tokenizer `pre`: one letter, then the think and tool markers and a turn end, every special typed as a control token
def private marker_vocab(pre : string) : BpeTokenizer {
    var m : GGUFMeta
    var buf : array<uint8>
    let toks <- ["a", "<think>", "</think>", "<tool_call>", "</tool_call>", "<tool_response>", "</tool_response>", "<|im_end|>"]
    let types <- [1l, 3l, 3l, 3l, 3l, 3l, 3l, 3l]
    let merges : array<string>
    gguf_kv_put_str(m, buf, "tokenizer.ggml.model", "gpt2")
    gguf_kv_put_str(m, buf, "tokenizer.ggml.pre", pre)
    gguf_kv_put_str_array(m, buf, "tokenizer.ggml.tokens", toks)
    gguf_kv_put_str_array(m, buf, "tokenizer.ggml.merges", merges)
    gguf_kv_put_i32_array(m, buf, "tokenizer.ggml.token_type", types)
    gguf_kv_put_int(m, buf, "tokenizer.ggml.eos_token_id", 7l)
    var tk <- bpe_tokenizer_of_meta(m, buf)
    delete m
    return <- tk
}

[test(description = "A Qwen4 vocab's think and tool markers, typed as control tokens in the file, load as rendered tokens while its turn end stays a control token; a qwen35 vocab keeps the file's types; a tokenizer.json split with marks in its letter runs names qwen4 only where its model ignores merges")]
def test_tokenizer_qwen4_markers(t : T?) {
    t |> run("the six markers render on a qwen4 vocab alone (model-free)") @(t : T?) {
        var q4 <- marker_vocab("qwen4")
        for (id in range(1, 7)) {
            t |> equal(q4.token_type[id], 4l, "{q4.vocab[id]} renders")
        }
        t |> equal(q4.token_type[7], 3l, "the turn end stays a control token")
        delete q4
        var q35 <- marker_vocab("qwen35")
        for (id in range(1, 8)) {
            t |> equal(q35.token_type[id], 3l, "control: a qwen35 vocab keeps {q35.vocab[id]} as the file types it")
        }
        delete q35
    }
    t |> run("a tokenizer.json names qwen4 by its model's ignore_merges (model-free)") @(t : T?) {
        let marks = "[^\\r\\n\\p\{L\}\\p\{N\}]?[\\p\{L\}\\p\{M\}]+|\\p\{N\}"
        t |> equal(hf_bpe_pre(marks, true), "qwen4")
        t |> equal(hf_bpe_pre(marks, false), "qwen35")
        t |> equal(hf_bpe_pre(marks), "qwen35", "the flag defaults off")
        t |> equal(hf_bpe_pre("\\p\{N\}\{1,3\}", true), "llama-bpe", "a llama3 split is no Qwen4 vocab whatever its merges")
    }
}

[test(description = "Without an add_bos_token key, BOS defaults on only for the llama-bpe and tekken pre-tokenizers, so the qwen35 vocab encodes Once upon a time to four ids with no BOS")]
def test_tokenizer_bos_default(t : T?) {
    t |> run("a BPE vocab without add_bos_token prepends BOS only for upstream's BOS families") @(t : T?) {
        t |> success(bpe_pre_adds_bos("llama-bpe") && bpe_pre_adds_bos("tekken"), "the llama3 family and tekken default to a BOS")
        t |> success(!bpe_pre_adds_bos("qwen35") && !bpe_pre_adds_bos("qwen2") && !bpe_pre_adds_bos("gpt-4o"), "qwen and gpt-4o default to none")
        //! the upstream vocab fixture carries bos_token_id and no add_bos_token key - the unsloth Qwen3.8 shape
        let path = path_join(models_dir(), "ggml-vocab-qwen35.gguf")
        if (!stat(path).is_valid) {
            t |> skip("{path} not present")
            return
        }
        var tk <- load_tokenizer_auto(path)
        t |> success(!tk.bpe.add_bos, "qwen35 without the key adds no BOS")
        var ids <- encode(tk, "Once upon a time", true)
        t |> equal(4, length(ids), "four BPE ids and no BOS in front: {ids}")
        delete ids
        delete tk
    }
}

[test(description = "The qwen2 byte-level BPE tokenizer encodes every input of the llama.cpp corpus to the reference ids exactly and decodes each back to its input losslessly")]
def test_tokenizer_qwen2(t : T?) {
    corpus_case(t, "qwen2 byte-level BPE vs the llama.cpp corpus", "ggml-vocab-qwen2.gguf")
}

[test(description = "The gpt-2 byte-level BPE tokenizer encodes every input of the llama.cpp corpus to the reference ids exactly and decodes each back to its input losslessly")]
def test_tokenizer_gpt2(t : T?) {
    corpus_case(t, "gpt-2 byte-level BPE vs the llama.cpp corpus", "ggml-vocab-gpt-2.gguf")
}

[test(description = "The phi-3 SentencePiece tokenizer encodes every input of the llama.cpp corpus to the reference ids exactly and decodes each back to its input losslessly")]
def test_tokenizer_phi3(t : T?) {
    corpus_case(t, "phi-3 SentencePiece vs the llama.cpp corpus", "ggml-vocab-phi-3.gguf")
}

[test(description = "The llama-2 SentencePiece tokenizer encodes every input of the llama.cpp corpus to the reference ids exactly and decodes each back to its input losslessly")]
def test_tokenizer_llama_spm(t : T?) {
    corpus_case(t, "llama-2 SentencePiece vs the llama.cpp corpus", "ggml-vocab-llama-spm.gguf")
}

//! a hand-built SentencePiece tokenizer over `pieces`, every score 0,
//! its derived tables built
def private spm_vocab(var pieces : array<string>) : SpmTokenizer {
    var tk = SpmTokenizer()
    tk.vocab <- pieces
    for (id, piece in count(), tk.vocab) {
        tk.scores |> push(0.0)
        tk.lookup[piece] = int64(id)
    }
    build_spm_derived(tk)
    return <- tk
}

//! unk, bos, eos, `n_control` control tokens, the 256 byte pieces,
//! then the text pieces
def private spm_vocab_with_bytes(n_control : int) : SpmTokenizer {
    var pieces <- ["<unk>", "<s>", "</s>"]
    pieces |> reserve(3 + n_control + 256 + 3)
    for (i in range(n_control)) {
        pieces |> push("[control_{i}]")
    }
    for (b in range(256)) {
        pieces |> push("<0x{b:02X}>")
    }
    pieces |> push_from([" ", "a", "b"])
    return <- spm_vocab(pieces)
}

def private pieces_of(tk : SpmTokenizer; ids : array<int64>) : array<string> =>
    <- [for (id in ids); tk.vocab[id]]

[test(description = "A SentencePiece byte fallback finds the <0xXX> piece by name, not at 3 + byte, so control-first and bytes-first vocabs both encode a newline as its byte piece, and a vocab with no byte pieces panics instead of inventing an id")]
def test_tokenizer_spm_byte_pieces_by_name(t : T?) {
    t |> run("a byte with no piece encodes as its <0xXX> piece in either layout") @(t : T?) {
        // Mistral v0.3's layout: control tokens ahead of the byte
        // pieces, so 3 + the byte is a control token
        var control_first <- spm_vocab_with_bytes(16)
        t |> equal("[control_10]", control_first.vocab[13],
                   "3 + the newline byte is a control token in this layout")
        t |> equal(control_first.lookup["<0x0A>"], control_first.byte_piece_id[10],
                   "the byte table finds the newline's piece by name")
        var ids <- encode(control_first, "a\nb", false, false)
        t |> equal([" ", "a", "<0x0A>", "b"], pieces_of(control_first, ids),
                   "the dummy prefix, a, the newline's byte piece, b")
        t |> success(find_index(ids, 13l) < 0, "no control token among the ids ({ids})")
        // the Llama-2 layout, byte pieces right after eos: the same pieces
        var bytes_first <- spm_vocab_with_bytes(0)
        t |> equal(13l, bytes_first.byte_piece_id[10],
                   "the byte table reads 3 + the byte where the layout puts it there")
        var ids2 <- encode(bytes_first, "a\nb", false, false)
        t |> equal([" ", "a", "<0x0A>", "b"], pieces_of(bytes_first, ids2))
        delete ids2
        delete bytes_first
        delete ids
        delete control_first
    }
    t |> run("a vocabulary without the byte pieces panics on a byte it cannot spell") @(t : T?) {
        var pieces <- ["<unk>", "<s>", "</s>", " ", "a"]
        var tk <- spm_vocab(pieces)
        t |> equal(-1l, tk.byte_piece_id[10], "no <0x0A> piece")
        var ids <- encode(tk, "a", false, false)
        t |> equal([3l, 4l], ids, "a text the pieces spell encodes")
        var panicked = false
        try {
            var bad <- encode(tk, "a\n", false, false)
            delete bad
        } recover {
            panicked = true
        }
        t |> success(panicked,
                     "a byte with no piece and no byte piece is a panic, never a made-up id")
        delete ids
        delete tk
    }
}

[test(description = "A unigram encode leaves no string behind: the lattice frees each candidate piece it looks up, so twenty encodes of a sentence keep the string heap where one left it")]
def test_tokenizer_unigram_encode_no_garbage(t : T?) {
    var pieces <- ["<unk>", "<s>", "</s>", " ", "a", "b", " a", "ab", " ab"]
    var tk <- spm_vocab(pieces)
    tk.max_token_length = 3
    tk.add_space_prefix = true
    let reserved : array<int64>
    let text = "ab ab ba ab ab ba ab ab ba ab ab ba"
    var warm <- unigram_encode(tk, text, 0l, false, reserved)
    delete warm
    let before = string_heap_bytes_allocated()
    for (_ in range(20)) {
        var ids <- unigram_encode(tk, text, 0l, false, reserved)
        delete ids
    }
    t |> equal(before, string_heap_bytes_allocated(), "the string heap after twenty encodes")
    delete tk
}

[test(description = "On the Mistral v0.3 vocab, newline and tab byte pieces resolve to 781 and 780 past the control tokens, and sample texts encode to the exact ids llama-tokenize gives and decode back")]
def test_tokenizer_mistral_v03_byte_pieces(t : T?) {
    t |> run("Mistral v0.3: byte pieces past 768 control tokens, llama-tokenize's ids") @(t : T?) {
        let path = path_join(models_dir(), "Mistral-7B-Instruct-v0.3-Q8_0.gguf")
        return if (!model_available(t, path))   //! the mistral-7b category's
        var tk <- load_tokenizer_auto(path)
        t |> equal(781l, tk.spm.byte_piece_id[10], "<0x0A> is piece 781 in this vocabulary")
        t |> equal("[control_11]", tk.spm.vocab[13],
                   "... and 13, the Llama-2 layout's newline, is a control token")
        // llama-tokenize --no-bos --ids on the same file
        var ids <- encode(tk, "Newlines\nand\r\nmixed\n\n\nruns\n", false)
        t |> success(ids_equal(ids, [2218l, 8831l, 781l, 1159l, 29569l, 781l, 29487l, 3930l,
                                     781l, 781l, 781l, 3988l, 29481l, 781l]),
                     "the newline sample as llama-tokenize reads it: got {ids}")
        var tabs <- encode(tk, "Tabs\tand", false)
        t |> success(ids_equal(tabs, [1088l, 5505l, 780l, 1159l]),
                     "a tab is <0x09> at 780: got {tabs}")
        t |> equal("Tabs\tand", decode(tk, tabs), "and decodes back")
        delete tabs
        delete ids
        delete tk
    }
}
