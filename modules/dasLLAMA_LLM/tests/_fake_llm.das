options gen2
options _dasllama_internal = true
module _fake_llm shared public

require dasllama_llm/dasllama_llm public
require dasllama/dasllama_chat_template   // ModelText: the words the prompt renderers read
require dasllama/dasllama_tokenizer
require daslib/fio
require math

// Token = hash of everything the stream was fed. A lost, repeated, crossed or badly resumed token changes the output.

struct FakeStream {
    ask : StreamAsk = StreamAsk()
    fed : array<int64>
    marks : array<int64>
}

struct FakeKept {
    toks : array<int64>
    marks : array<int64>
}

def fake_next(fed : array<int64>; from : int64 = 0l) : int64 {
    var h = 1469598103934665603ul
    for (t in fed) {
        h = (h ^ uint64(t)) * 1099511628211ul
    }
    return from + int64((h >> 20ul) % uint64(1000l - from))
}

//! `n` tokens the fake says after `prompt`, `forced` standing in for its own from reply position `at`
def lone(prompt : array<int64>; n : int64; at : int64 = 0l; forced : array<int64> = array<int64>(); from : int64 = 0l) : array<int64> {
    var fed := prompt
    var out : array<int64>
    out |> reserve(n)
    fed |> reserve(long_length(fed) + n)
    for (i in range64(n)) {
        let tok = i >= at && i < at + long_length(forced) ? forced[i - at] : fake_next(fed, from)
        out |> push(tok)
        fed |> push(tok)
    }
    return <- out
}

let FAKE_ENCODE_US = 7000l   //! what the fake says a stream's pictures took
let FAKE_WORDS = 349l   //! the first of the vocabulary's words: a token from here on reads " t<its number>" and encodes back to itself

//! a SentencePiece vocabulary of 1000 with a zephyr template, or, where a picture has to stand in a chat, with Gemma's and its marks
def fake_words(sees : bool = false) : ModelText {
    var m = ModelText(arch = sees ? "gemma3" : "llama")
    m.tok.kind = TokKind.spm
    var tk & = unsafe(m.tok.spm)
    tk.add_space_prefix = false
    tk.vocab |> reserve(1000)
    tk.vocab |> push_from(["<unk>", "<s>", "</s>"], [for (b in range(256)); byte_token_name(b)], [" ", "t"], [for (d in range(10)); "{d}"])
    tk.vocab |> push(" t")
    tk.vocab |> push_from([for (d in range(3, 10)); " t{d}"], [for (d in range(30, 100)); " t{d}"], [for (d in range64(FAKE_WORDS, 1000l)); " t{d}"])
    if (sees) {
        tk.vocab |> push_from(["<start_of_turn>", "<end_of_turn>", "<start_of_image>", "<end_of_image>"])
    }
    tk.scores <- [for (v in tk.vocab); float(length(v))]
    tk.lookup <- { for (v, i in tk.vocab, count()); v => int64(i) }
    tk.max_token_length = 6
    build_spm_derived(tk)
    return <- m
}

class FakeText : LlmText {
    said : ModelText = ModelText()
    def FakeText(sees : bool = false) {
        said <- fake_words(sees)
    }
    def override const words : ModelText const? => unsafe(addr(said))
    def override const piece(tok : int64) : string => " t{tok}"
}

class FakeModel : LlmModel {
    words : FakeText? = new FakeText()
    streams : table<int64; FakeStream>
    cache : array<FakeKept>
    recurrent : bool            //! resumes only where a checkpoint stands
    chunk : int64 = 16l
    ctx : int64 = 4096l
    depth : int64 = 1l
    max_streams : int64 = 4l
    seats : int64 = 4l          //! streams it takes at once, its own business: `max_streams` is what it says
    from : int64                //! the least token it says
    pause_ms : uint             //! how long a decode call takes: clients on threads of their own overlap only where it is above 0
    begin_ms : uint             //! how long a `begin` takes
    holds_all : bool            //! breaks the contract: says each prompt is in place whole
    sees : bool                 //! takes pictures as they are, a row for each 10 by 10 pixels
    cuts : bool                 //! ... and media spans in pieces
    widest : int64              //! the most rows a prefill call had
    passes : int64
    def override const info : LlmInfo =>
        LlmInfo(family = "fake", home = "cpu", ctx = ctx, max_streams = max_streams, prefill_rows = chunk, prefill_joint = true, cuts_media = cuts, dim = 8l,
            media_width = 8l, audio_width = 8l, speculates = depth > 1l, chunk = chunk, chunk_idle = chunk, keep_inside = 4l)
    def override const stats : LlmStats => LlmStats(cache_pages = long_length(cache), kept = "a list")
    def override const picture_grid(width, height : int64) : int2 => sees ? int2(int(width + 9l), int(height + 9l)) / 10 : int2(0)
    def override const encode_us(_id : int64) : int64 => FAKE_ENCODE_US
    def override cache_clear : CacheDropped {
        let gone = CacheDropped(pages = long_length(cache))
        delete cache
        return gone
    }
    def override const cached_len(prompt : array<int64>) : int64 {
        var best = 0l
        for (c in cache) {
            var n = 0l
            while (n < long_length(c.toks) && n < long_length(prompt) - 1l && c.toks[n] == prompt[n]) {
                n++
            }
            if (recurrent) {
                var at = 0l
                for (m in c.marks) {
                    at = m <= n ? max(at, m) : at
                }
                n = at
            }
            best = max(best, n)
        }
        return best
    }
    def override begin(var ask : StreamAsk) : BeginAnswer {
        return BeginAnswer(state = BeginState.wait) if (long_length(streams) >= min(seats, max_streams))
        if (long_length(ask.prompt) >= info().ctx) {
            return BeginAnswer(state = BeginState.refused, why = "a {length(ask.prompt)}-token prompt does not fit {info().ctx}")
        }
        let hit = ask.no_cache ? 0l : cached_len(ask.prompt)
        for (sp in ask.spans) {
            return BeginAnswer(state = BeginState.need_media) if (empty(sp.rows) && empty(sp.picture.rgb) && sp.at + sp.n > hit)
        }
        if (begin_ms > 0u) {
            sleep(begin_ms)
        }
        var st = FakeStream()
        let n = long_length(ask.prompt)
        st.fed <- [for (i in range64(hit)); ask.prompt[i]]
        let id = ask.id
        st.ask <- ask
        streams[id] <- st
        return BeginAnswer(cached = holds_all ? n : hit, keeps = recurrent ? 4l : 0l)
    }
    def override prefill(asks : array<PrefillAsk>) : void {
        passes++
        for (a in asks) {
            streams |> get(a.id) $(var st) {
                let have = long_length(st.fed)
                if (a.rows <= 0l || have + a.rows > long_length(st.ask.prompt)) {
                    panic("fake: {a.rows} rows asked at {have} of a {length(st.ask.prompt)}-token prompt")
                }
                widest = max(widest, a.rows)
                for (sp in st.ask.spans) {
                    if (!cuts && ((have > sp.at && have < sp.at + sp.n) || (have + a.rows > sp.at && have + a.rows < sp.at + sp.n))) {
                        panic("fake: a prefill call cuts a media span")
                    }
                }
                for (i in range64(have, have + a.rows)) {
                    st.fed |> push(st.ask.prompt[i])
                }
                for (keep in a.keep_at) {
                    st.marks |> push(keep.at)
                }
            }
        }
    }
    def override decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void {
        passes++
        if (pause_ms > 0u) {
            sleep(pause_ms)
        }
        delete out
        out |> reserve(length(asks))
        for (a in asks) {
            var ans = DecodeAnswer(id = a.id)
            streams |> get(a.id) $(var st) {
                if (long_length(st.fed) < long_length(st.ask.prompt)) {
                    panic("fake: a decode call on a stream still on its prompt")
                }
                if (a.feed >= 0l) {
                    st.fed |> push(a.feed)
                }
                var left = a.feed >= 0l ? min(depth, a.max_tokens) : 1l
                while (left > 0l) {
                    let tok = fake_next(st.fed, from)
                    ans.toks |> push(tok)
                    left--
                    if (left > 0l) {
                        st.fed |> push(tok)
                        left = find_index(st.ask.stop_ids, tok) >= 0 ? 1l : left   // a round ends behind the stop it fed
                    }
                }
            }
            out |> emplace(ans)
        }
    }
    def override end(id : int64; how : StreamEnd) : void {
        if (how.keep) {
            var kept = FakeKept()
            streams |> get(id) $(var st) {
                kept.toks := st.fed
                kept.marks := st.marks
            }
            kept.toks |> push_from(how.feed)
            kept.marks |> push(long_length(kept.toks))
            cache |> emplace(kept)
        }
        streams |> get(id) $(var st) {   // erase drops the slot without freeing what it holds
            delete st
        }
        streams |> erase(id)
    }
    def override drop_all : void {
        delete streams
    }
    def override const text : LlmText const? => words
    def finalize {
        unsafe {
            delete words
        }
    }
}
