options gen2
options _dasllama_internal = true

module _ppl shared public

//! The perplexity instruments' shared halves: a text file's ids through a model's tokenizer, and two arms' scores over
//! the same tokens read as a paired difference.

require dasllama/dasllama_common   // Model, encode_
require dasllama/dasllama_tokenizer   // Tokenizer, TokKind: the tokenizer's mark
require daslib/fio
require daslib/strings_boost   // split, join, fnv1a: the text tokenized a run of lines at a time
require math

//! the text cut at line ends into runs of at least 8192 bytes, the last one shorter (the whole file as one string takes the tokenizer past the box's memory)
def private text_runs(text : string) : array<string> {
    var runs, run : array<string>
    var run_bytes = 0
    let lines <- split(text, "\n")
    let last = length(lines) - 1
    for (line, i in lines, count()) {
        run |> push(line)
        run_bytes += length(line) + 1
        if (run_bytes >= 8192 || i == last) {
            runs |> push(join(run, "\n"))
            run |> clear()
            run_bytes = 0
        }
    }
    return <- runs
}

//! the first run alone carries the BOS
def private runs_ids(tr : Model; runs : array<string>) : array<int64> {
    var ids : array<int64>
    for (run, i in runs, count()) {
        var inscope part <- encode_(tr, run, i == 0, false)
        ids |> push_from(part)
    }
    return <- ids
}

//! the text's ids, tokenized a run of lines at a time
def text_ids(tr : Model; text : string) : array<int64> {
    var inscope runs <- text_runs(text)
    return <- runs_ids(tr, runs)
}

def private vocab_hash(vocab : array<string>; seed : uint64) : uint64 {
    var h = seed
    for (piece in vocab) {
        h = fnv1a("\n", fnv1a(piece, h))
    }
    return h
}

//! a stable 64-bit hash of the tokenizer's backend, pre-tokenizer, special ids and every vocab piece
def private tokenizer_mark(tk : Tokenizer) : uint64 {
    let h = fnv1a("{tk.kind} {tk.bpe.pre} {bos_id(tk)} {eos_id(tk)} {tk.bpe.add_bos} {tk.bpe.add_eos} {tk.spm.add_eos}")
    return tk.kind == TokKind.bpe ? vocab_hash(tk.bpe.vocab, h) : vocab_hash(tk.spm.vocab, h)
}

let private IDS_CACHE_MAGIC = 0x5344494c4c534144ul   //! "DASLLIDS" read as a little-endian word
let private IDS_CACHE_VERSION = 1ul

struct private IdsCacheHeader {
    magic : uint64
    version : uint64
    text_bytes : int64
    text_hash : uint64
    tok_mark : uint64
    count : int64
    ids_hash : uint64
}

def private hash_ids(ids : array<int64>) : uint64 {
    var h = 0ul
    for (id in ids) {
        h = hash_combine64(h, uint64(id))
    }
    return h
}

//! `ids` empty and `why` the reason where the cache file is absent or fails a check
struct private CachedIds {
    ids : array<int64>
    why : string
}

def private read_ids_cache(cache : string; want : IdsCacheHeader) : CachedIds {
    var res = CachedIds(why = "no cache file")
    fopen(cache, "rb") $(f) {
        return if (f == null)
        var hdr : IdsCacheHeader
        if (fread(f, hdr) != typeinfo sizeof(hdr)) {
            res.why = "a short header"
        } elif (hdr.magic != want.magic || hdr.version != want.version) {
            res.why = "another format"
        } elif (hdr.text_bytes != want.text_bytes || hdr.text_hash != want.text_hash) {
            res.why = "another text"
        } elif (hdr.tok_mark != want.tok_mark) {
            res.why = "another tokenizer"
        } elif (hdr.count < 0l || hdr.count > want.text_bytes + 2l) {
            res.why = "an id count of {hdr.count}"
        } else {
            res.ids |> resize(hdr.count)
            if (long_fread(f, res.ids) != hdr.count * 8l) {
                res.ids |> clear()
                res.why = "short ids"
            } elif (hash_ids(res.ids) != hdr.ids_hash) {
                res.ids |> clear()
                res.why = "torn ids"
            } else {
                res.why = ""
            }
        }
    }
    return <- res
}

def private write_ids_cache(cache : string; hdr : IdsCacheHeader; ids : array<int64>) : bool {
    var ok = false
    fopen(cache, "wb") $(f) {
        return if (f == null)
        ok = fwrite(f, hdr) == typeinfo sizeof(hdr) && long_fwrite(f, ids) == long_length(ids) * 8l
    }
    to_log(LOG_WARNING, "can't write the id cache {cache}\n") if (!ok)
    return ok
}

def private ids_start_with(ids, head : array<int64>) : bool {
    return false if (length(head) > length(ids))
    for (a, b in ids, head) {
        return false if (a != b)
    }
    return true
}

//! the ids of the text file at `path`, kept beside it in `<name>.<pre>-<tokenizer mark>.ids` and reused while the text's length and hash, the tokenizer's mark and its ids of the first run all match
def text_file_ids(tr : Model; path : string) : array<int64> {
    var text : string
    fopen(path, "rb") $(f) {
        if (f == null) {
            panic("can't open {path}")
        }
        text = clone_string(fread(f))
    }
    let mark = tokenizer_mark(tr.tok)
    let pre = tr.tok.kind == TokKind.bpe ? tr.tok.bpe.pre : "spm"
    let cache = path_join(dir_name(path), "{base_name(path)}.{pre}-{fmt(":016x", mark)}.ids")
    var want = IdsCacheHeader(magic = IDS_CACHE_MAGIC, version = IDS_CACHE_VERSION, text_bytes = long_length(text),
        text_hash = fnv1a(text), tok_mark = mark)
    var inscope runs <- text_runs(text)
    var inscope cached <- read_ids_cache(cache, want)
    if (empty(cached.why)) {
        var inscope head <- encode_(tr, runs[0], true, false)
        if (ids_start_with(cached.ids, head)) {
            print("{path}: {long_length(cached.ids)} ids from the cache {cache}\n")
            return <- cached.ids
        }
        cached.why = "the first run tokenizes differently"
    }
    let t0 = ref_time_ticks()
    var ids <- runs_ids(tr, runs)
    let sec = double(get_time_usec(t0)) / 1000000.0lf
    want.count = long_length(ids)
    want.ids_hash = hash_ids(ids)
    let kept = write_ids_cache(cache, want, ids) ? "cached at" : "not cached at"
    print("{path}: {long_length(ids)} ids tokenized in {sec:.2f} s ({cached.why}), {kept} {cache}\n")
    return <- ids
}

def mean_of(v : array<float>) : double {
    var acc = 0.0lf
    for (x in v) {
        acc += double(x)
    }
    return acc / double(length(v))
}

//! two arms' scores of the same tokens, read token by token: the mean of `a - b` and its standard error
struct PairedDelta {
    mean : double
    se : double
}

def paired_delta(a, b : array<float>) : PairedDelta {
    var dsum = 0.0lf
    var dsq = 0.0lf
    for (x, y in a, b) {
        let d = double(x) - double(y)
        dsum += d
        dsq += d * d
    }
    let n = double(length(a))
    let dmean = dsum / n
    return PairedDelta(mean = dmean, se = sqrt(max(dsq / n - dmean * dmean, 0.0lf) / n))
}
