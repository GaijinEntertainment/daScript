options gen2
options _dasllama_internal = true

module _ppl shared public

//! The perplexity instruments' shared halves: a text file's ids through a model's tokenizer, and two arms' scores over
//! the same tokens read as a paired difference.

require dasllama/dasllama_common   // Model, encode_
require daslib/fio
require daslib/strings_boost   // split, join: the text tokenized a run of lines at a time
require math

//! the text's ids, tokenized a run of lines at a time (the whole file as one string takes the tokenizer past the box's memory); the first run alone carries the BOS
def text_ids(tr : Model; text : string) : array<int64> {
    var ids : array<int64>
    var run : array<string>
    var run_bytes = 0
    var first = true
    let lines <- split(text, "\n")
    let last = length(lines) - 1
    for (line, i in lines, count()) {
        run |> push(line)
        run_bytes += length(line) + 1
        if (run_bytes >= 8192 || i == last) {
            var part <- encode_(tr, join(run, "\n"), first, false)
            ids |> push_from(part)
            delete part
            first = false
            run |> clear()
            run_bytes = 0
        }
    }
    return <- ids
}

//! the ids of the text file at `path`
def text_file_ids(tr : Model; path : string) : array<int64> {
    var text : string
    fopen(path, "rb") $(f) {
        if (f == null) {
            panic("can't open {path}")
        }
        text = clone_string(fread(f))
    }
    return <- text_ids(tr, text)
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
