options gen2
options indenting = 4

module _shared_base shared public

//! The shared-base pass's text rules (`model_bench.das --shared-base`), with no engine module behind them: the base
//! every stream of a server opens on, cut into numbered sections, the section a stream is asked to quote, and whether
//! a reply quotes it.

require strings
require daslib/strings_boost
require daslib/fio
require math

let SECTION_CHARS = 4096      //! a section's text, to the line: where one section ends and the next starts is the first line start past it
let QUOTE_CHARS = 48          //! the opening of a section a quote is held to, its white space dropped
let QUOTE_MIN_CHARS = 24      //! a reply with less text than this quotes nothing
let QUOTE_LINES = 5           //! the lines of its section a stream is asked for: the opening a quote is held to, and no reply's length
let SECTION_RULE = "====="    //! what opens and closes a section's head line
let RULER_MIN_SAMPLES = 8     //! the fewest places along a long text a server counts the tokens of
let RULER_MAX_SAMPLES = 64    //! ... and the most
let RULER_ROUNDS = 2          //! the rounds a ruler takes: the first spans a guess of the text's length, the next the length the first gave
let BASE_READY = "Reply with the one word: ready."   //! what the turn that prefills a shared base asks

//! the samples a text of `units` takes, a sample `sample` units long. A text the fewest samples cover is read whole,
//! a sample a tile; a longer one a quarter sampled, inside the two bounds. No two samples overlap: an overlap counts
//! its units twice, and the text's densest part with them
def ruler_samples(units, sample : int) : int
    => units <= RULER_MIN_SAMPLES * sample ? max((units + sample - 1) / sample, 1) : clamp(units / (4 * sample), RULER_MIN_SAMPLES, RULER_MAX_SAMPLES)

//! where sample `j` of `samples` starts in a text of `units`: tile `j` where the samples cover the text, else the
//! first at its start and the last at its end
def sample_start(j, samples, units, sample : int) : int
    => samples * sample >= units ? j * sample : j * (units - sample) / (samples - 1)

//! the units sample `j` holds: `sample`, or what the text has left for its last tile
def sample_units(j, samples, units, sample : int) : int => min(sample, units - sample_start(j, samples, units, sample))

//! the characters a token of a long text, over `samples` samples spread along it - a source file's comments and its
//! code are not one density, so no one place is the ruler, and a span the text does not reach measures another text.
//! `read` gives sample `j`'s characters and the tokens the server counted for them; 0 where a sample counted none
def sampled_chars_per_token(samples : int; read : block<(j : int) : tuple<chars : int; tokens : int64>>) : float {
    var chars = 0
    var tokens = 0l
    for (j in range(samples)) {
        let got = invoke(read, j)
        return 0.0 if (got.tokens <= 0l)
        chars += got.chars
        tokens += got.tokens
    }
    return float(chars) / float(tokens)
}

//! section `k`'s head line
def section_head(k : int) : string => "{SECTION_RULE} SECTION {k} {SECTION_RULE}"

//! the files at `paths`, in order, as one text, a blank line between two; "" where one of them does not read
def joined_files(paths : array<string>) : string {
    var inscope texts <- [for (p in paths); fread(p)]
    for (text in texts) {
        return "" if (empty(text))
    }
    return join(texts, "\n\n")
}

//! where section `k` starts in the bytes `d`: the first line start at or past `k` times `SECTION_CHARS` - a section
//! opens on a whole line, so a reply can quote its opening as it is written
def private section_at(d : array<uint8> const implicit; k : int) : int {
    var at = min(k * SECTION_CHARS, length(d))
    return at if (k == 0)
    while (at < length(d) && int(d[at - 1]) != '\n') {
        at++
    }
    return at
}

//! where section `k` starts in `text` (`section_at`)
def section_start(text : string; k : int) : int {
    var at = 0
    peek_data(text) $(d) {
        at = section_at(d, k)
    }
    return at
}

//! `count` sections of `text` from section `first`, each under its numbered head, then `tail` characters of one more: a
//! base's length is its text's, not a whole number of sections
def sectioned(text : string; first, count : int; tail : int = 0) : string {
    return build_string() $(var w) {
        peek_data(text) $(d) {
            for (k in range(first, first + count + (tail > 0 ? 1 : 0))) {
                let from = section_at(d, k)
                w |> write(section_head(k))
                w |> write("\n")
                w |> write_string(d, from, k < first + count ? section_at(d, k + 1) : min(from + tail, length(d)))
                w |> write("\n\n")
            }
        }
    }
}

//! section `k`'s text in `text`
def section_text(text : string; k : int) : string {
    var body = ""
    peek_data(text) $(d) {
        body = slice(d, section_at(d, k), section_at(d, k + 1))
    }
    return body
}

//! the section stream `stream` of a wave of `width` quotes at rep `rep`: the streams spread over the base's depth, a rep
//! one section on
def quoted_section(stream, width, rep, sections : int) : int
    => int((int64(2 * stream + 1) * int64(sections) / int64(2 * width) + int64(rep)) % int64(sections))

//! what asks a stream for section `k`'s opening, and then for `then` - a long piece of work, so the reply runs to its
//! length: a model ends a quote where it likes
def quote_task(k : int; then : string) : string
    => "Do two things. First, find the line `{section_head(k)}` in the code base of the system message and write out the {QUOTE_LINES} lines under it exactly as they are written there - no introduction, no code fence. Then, right after them, write {then}: at least 600 lines, and do not stop early."

//! `text` with its white space dropped
def squeezed(text : string) : string {
    return build_string() $(var w) {
        peek_data(text) $(d) {
            for (c in d) {
                if (!is_white_space(int(c))) {
                    w |> write_char(int(c))
                }
            }
        }
    }
}

//! `text` past its first line; "" for one line alone
def private past_first_line(text : string) : string {
    let nl = find(text, '\n')
    return nl < 0 ? "" : slice(text, nl + 1)
}

//! whether `text` opens on `want`, a section's text with its white space dropped: white space apart, over `text`'s
//! first `QUOTE_CHARS` characters
def private opens_on(text, want : string) : bool {
    let got = squeezed(text)
    return length(got) >= QUOTE_MIN_CHARS && starts_with(want, slice(got, 0, min(length(got), QUOTE_CHARS)))
}

//! whether `reply` opens on `section`'s text: as it stands, or with a code fence's line, the section's head, or both
//! ahead of the quote dropped - a section may itself open on a fence line, so the reply as it stands is read first
def quotes_section(reply, section : string) : bool {
    let want = squeezed(section)
    let body = strip(reply)
    let unfenced = starts_with(body, "```") ? strip(past_first_line(body)) : body
    let unheaded = starts_with(unfenced, SECTION_RULE) ? past_first_line(unfenced) : unfenced
    let headless = starts_with(body, SECTION_RULE) ? past_first_line(body) : body
    return opens_on(body, want) || opens_on(unfenced, want) || opens_on(unheaded, want) || opens_on(headless, want)
}
