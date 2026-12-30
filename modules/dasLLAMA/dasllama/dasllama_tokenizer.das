options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_tokenizer shared public

require dasllama/dasllama_lint public
require daslib/fio
require dasllama/dasllama_gguf
require dasllama/dasllama_safetensors   // a snapshot directory's tokenizer.json through its synthesized meta
require dasllama/dasllama_spm public
require dasllama/dasllama_bpe public
require strings

// ===== Unified tokenizer facade (SentencePiece + byte-level BPE behind one type) =====

enum TokKind {
    unset
    spm
    bpe
}

//! A tokenizer over either backend. A model owns one; `load_tokenizer_auto` picks the backend
//! from the GGUF's tokenizer.ggml.model ("gpt2" -> BPE, else SentencePiece).
struct Tokenizer {
    kind : TokKind = TokKind.unset
    spm : SpmTokenizer = SpmTokenizer()
    bpe : BpeTokenizer = BpeTokenizer()
}

//! Load the tokenizer from a GGUF, auto-selecting the backend: "gpt2" -> byte-level BPE (Llama-3,
//! Qwen2), "gemma4" -> SPM-style BPE (raw-UTF-8 ranked merges over '▁'-escaped text), anything
//! else -> SentencePiece (Llama-2, Phi-3, Gemma). `path` may be any part of a split model.
def load_tokenizer_auto(path : string) : Tokenizer {
    var tk = Tokenizer()
    if (hf_snapshot(path)) {
        let ts_snap = ref_time_ticks()
        with_hf_tokenizer(path) $(m, bytes) {
            tk.kind = TokKind.bpe
            tk.bpe <- bpe_tokenizer_of_meta(m, bytes)
        }
        to_log(LOG_INFO, "dasLLAMA: snapshot tokenizer build {get_time_usec(ts_snap) / 1000} ms\n")
        return <- tk
    }
    let ts_sniff = ref_time_ticks()
    let head = gguf_head_part(path)
    let f = fopen(head, "rb")
    if (f == null) {
        panic("dasLLAMA: cannot open gguf '{head}'")
    }
    var model_kind = ""
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        if (gguf_has(m, "tokenizer.ggml.model")) {
            model_kind = gguf_str(m, bytes, "tokenizer.ggml.model")
        }
    }
    fclose(f)
    let sniff_ms = get_time_usec(ts_sniff) / 1000
    let ts_build = ref_time_ticks()
    if (model_kind == "gpt2" || model_kind == "gemma4") {
        tk.kind = TokKind.bpe
        tk.bpe <- load_bpe_tokenizer_gguf(head)
    } else {
        tk.kind = TokKind.spm
        tk.spm <- load_tokenizer_gguf(head)
    }
    to_log(LOG_INFO, "dasLLAMA: tokenizer sniff {sniff_ms} ms, build {get_time_usec(ts_build) / 1000} ms\n")
    return <- tk
}

//! Encode text to token ids. `add_special` prepends the model's BOS (SPM also adds its dummy-space prefix) and, where
//! the file's `add_eos_token` asks (an embedding model), appends its EOS. `parse_special` (interpret control-token
//! spellings in the text) is reserved for the chat layer and not yet honored.
def encode(tk : Tokenizer; text : string; add_special = true; parse_special = false) : array<int64> {
    if (tk.kind == TokKind.bpe) {
        let bos = add_special && tk.bpe.add_bos && tk.bpe.bos_id >= 0l
        let eos = add_special && tk.bpe.add_eos && tk.bpe.eos_id >= 0l
        if (!bos && !eos) {
            return <- bpe_encode(tk.bpe, text)
        }
        var ids : array<int64>
        if (bos) {
            ids |> push(tk.bpe.bos_id)
        }
        ids |> push_from(bpe_encode(tk.bpe, text))
        if (eos) {
            ids |> push(tk.bpe.eos_id)
        }
        return <- ids
    }
    return <- encode(tk.spm, text, add_special, add_special && tk.spm.add_eos)
}

//! Decode a full id sequence back to text.
def decode(tk : Tokenizer; ids : array<int64>) : string {
    if (tk.kind == TokKind.bpe) {
        return bpe_decode_ids(tk.bpe, ids)
    }
    return build_string() $(var wr) {
        var prev = tk.spm.bos_id   // BOS as the initial prev, so a leading space right after BOS is stripped
        for (id in ids) {
            write(wr, decode(tk.spm, prev, id))
            prev = id
        }
    }
}

//! Decode a single token to text — for streaming. Stateless (SPM keeps the piece's own leading space).
def piece(tk : Tokenizer; id : int64) : string {
    if (tk.kind == TokKind.bpe) {
        return bpe_decode(tk.bpe, id)
    }
    return decode(tk.spm, 0l, id)
}

//! Resolve a special-token id through the facade (SPM vocab lookup / BPE added-token lookup).
def special_id(tk : Tokenizer; name : string) : int64 {
    if (tk.kind == TokKind.bpe) {
        return special_id(tk.bpe, name)
    }
    return special_id(tk.spm, name)
}

//! The tokenizer's end token, of either backend.
def eos_id(tk : Tokenizer) : int64 => tk.kind == TokKind.bpe ? tk.bpe.eos_id : tk.spm.eos_id

//! The tokenizer's BOS id (SPM per-model metadata / BPE bos_token_id) — for the chat-template add_bos.
def bos_id(tk : Tokenizer) : int64 {
    if (tk.kind == TokKind.bpe) {
        return tk.bpe.bos_id
    }
    return tk.spm.bos_id
}
