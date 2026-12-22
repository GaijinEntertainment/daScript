options gen2
options _dasllama_internal = true
module _fake_llm shared public

require dasllama/dasllama_llm public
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

def fake_next(fed : array<int64>) : int64 {
    var h = 1469598103934665603ul
    for (t in fed) {
        h = (h ^ uint64(t)) * 1099511628211ul
    }
    return int64((h >> 20ul) % 1000ul)
}

//! a token's piece is its number and a space
class FakeText : LlmText {
    def override const piece(tok : int64) : string => "{tok} "
}

class FakeModel : LlmModel {
    words : FakeText? = new FakeText()
    streams : table<int64; FakeStream>
    cache : array<FakeKept>
    recurrent : bool            //! resumes only where a checkpoint stands
    chunk : int64 = 16l
    depth : int64 = 1l
    max_streams : int64 = 4l
    seats : int64 = 4l          //! streams it takes at once, its own business: `max_streams` is what it says
    passes : int64
    def override const info : LlmInfo =>
        LlmInfo(family = "fake", home = "cpu", ctx = 4096l, max_streams = max_streams, prefill_rows = chunk, prefill_joint = true, dim = 8l,
            media_width = 8l, audio_width = 8l, speculates = depth > 1l, chunk = chunk, chunk_idle = chunk, keep_inside = 4l)
    def override const stats : LlmStats => LlmStats()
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
            return BeginAnswer(state = BeginState.need_media) if (empty(sp.rows) && sp.at + sp.n > hit)
        }
        var st = FakeStream()
        st.fed <- [for (i in range64(hit)); ask.prompt[i]]
        let id = ask.id
        st.ask <- ask
        streams[id] <- st
        return BeginAnswer(cached = hit, keeps = recurrent ? 4l : 0l)
    }
    def override prefill(asks : array<PrefillAsk>) : void {
        passes++
        for (a in asks) {
            streams |> get(a.id) $(var st) {
                let have = long_length(st.fed)
                if (a.rows <= 0l || have + a.rows > long_length(st.ask.prompt)) {
                    panic("fake: {a.rows} rows asked at {have} of a {length(st.ask.prompt)}-token prompt")
                }
                for (sp in st.ask.spans) {
                    if ((have > sp.at && have < sp.at + sp.n) || (have + a.rows > sp.at && have + a.rows < sp.at + sp.n)) {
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
                    let tok = fake_next(st.fed)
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
