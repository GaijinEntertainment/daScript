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

class FakeModel : LlmModel {
    streams : table<int64; FakeStream>
    cache : array<FakeKept>
    recurrent : bool            //! resumes only where a checkpoint stands
    chunk : int64 = 16l
    depth : int64 = 1l
    max_streams : int64 = 4l
    passes : int64
    def override info : LlmInfo =>
        LlmInfo(family = "fake", home = "cpu", ctx = 4096l, max_streams = max_streams, prefill_rows = chunk, dim = 8l)
    def override stats : LlmStats => LlmStats()
    def override cached_len(prompt : array<int64>) : int64 {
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
        return BeginAnswer(state = BeginState.wait) if (long_length(streams) >= max_streams)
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
        return BeginAnswer(cached = hit)
    }
    def override prefill(asks : array<PrefillAsk>) : void {
        passes++
        for (a in asks) {
            streams |> get(a.id) $(var st) {
                let have = long_length(st.fed)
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
                if (a.feed >= 0l) {
                    st.fed |> push(a.feed)
                }
                let n = a.feed >= 0l ? min(depth, a.max_tokens) : 1l
                for (k in range64(n)) {
                    let tok = fake_next(st.fed)
                    ans.toks |> push(tok)
                    if (k + 1l < n) {
                        st.fed |> push(tok)
                    }
                }
            }
            out |> emplace(ans)
        }
    }
    def override end(id : int64; rows : int64; close : array<int64>) : void {
        if (rows > 0l) {
            var kept = FakeKept()
            streams |> get(id) $(var st) {
                kept.toks := st.fed
                kept.marks := st.marks
            }
            kept.toks |> resize(rows)
            kept.toks |> push_from(close)
            kept.marks |> push(long_length(kept.toks))
            cache |> emplace(kept)
        }
        streams |> erase(id)
    }
}
