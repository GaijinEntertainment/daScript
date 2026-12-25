options gen2
options stack = 1048576
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama/dasllama_gguf
require dasllama/dasllama_weight_file
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_slots   // nolint:STYLE030,LINT019 - held, in the halves of a build with a device
require qwen35/qwen35
require qwen35/qwen35_file   // set_draft_ids_
require ?das_metal qwen35/qwen35_metal
require ?cuda dasllama/dasllama_cuda_common
require ?cuda dasllama/dasllama_gpu_planes   // dev_image_bytes
require ?cuda qwen35/qwen35_cuda
require ?vulkan dasllama/dasllama_vulkan_common
require ?vulkan qwen35/qwen35_vulkan
require daslib/fio
require strings
require daslib/jobque_boost
require math

// Qwen3.5 0.8B with a drafting head of its own, on each home that drafts and this box has. A stream asked for one token a call takes
// plain steps, and asked for more it takes rounds: what it says is the same. Runs when this family's folder changes; a box without the
// file skips it.

let private MODELS = empty(get_env_variable("DASLLAMA_MODELS_DIR")) ? "/Users/borisbatkin/Work/llama.cpp/models" : get_env_variable("DASLLAMA_MODELS_DIR")
let private DRAFTING = "Qwen3.5-0.8B-MTP-Q8_0.gguf"
let private HEADLESS = "Qwen3.5-0.8B-Q8_0.gguf"
let private HEADLESS_K = "Qwen3.5-0.8B-Q4_K_M.gguf"
let private STORY = "Mira kept seven goats on a hill above the harbour, and each goat wore a bell of a different metal. The smith Oren had cast them in the winter the lake froze, trading them for cheese and for one old map. "
let private CODE = "def quicksort(a):\n    \"\"\"sorts a list\"\"\"\n"
// each goes on in one way alone: no kernel's rounding changes what is drawn
let private SURE = ["1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,", "a b c d e f g a b c d e f g a b c d e f g a b c", "100, 99, 98, 97, 96, 95, 94, 93,"]
let private DAYS = "Monday, Tuesday, Wednesday, Thursday, Friday, Saturday, Sunday, Monday, Tuesday, Wednesday,"

//! the homes of this build that draft and this box can serve
def private homes_here : array<string> {
    var all : array<string>
    static_if (typeinfo builtin_module_exists(das_metal)) {
        all |> push("metal")
    }
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (cud_init()) {
            all |> push("cuda")
        }
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (vk_moe_init()) {
            all |> push("vulkan")
        }
    }
    return <- all
}

//! `blk` with the drafting file on each of its homes
def private with_drafting(t : T?; asked : LlmSettings; blk : block<(var m : LlmModel?; words : ModelText) : void>) {
    let homes <- homes_here()
    if (empty(homes)) {
        t |> skip("a box with no home that drafts")
    }
    for (home in homes) {
        var how := asked
        how.home = home
        with_model(t, path_join(MODELS, DRAFTING), how, blk)
    }
}

def private with_model(t : T?; path : string; how : LlmSettings; blk : block<(var m : LlmModel?; words : ModelText) : void>) {
    if (!stat(path).is_valid) {
        t |> skip("needs {base_name(path)} in {MODELS}")
        return
    }
    var family = find_llm_family("qwen35")
    with_job_que() {
        setup_dasllama_jobque()
        if (!family->image_ready(path, how)) {
            t |> equal(family->bake(path, how), "", "{base_name(path)} is baked for {how.home}")
        }
        var why = ""
        var m = family->load(path, how, why)
        t |> equal(why, "", "served on {how.home}")
        if (m != null) {
            invoke(blk, m, *(m->text()->words()))
            unsafe {
                delete m
            }
        }
    }
}

struct private Said {
    toks : array<int64>
    why : string
    most : int64                //! the tokens of the longest answer
    drafted : int64
    accepted : int64
    highest : int64             //! the highest id of a draft that stood
    rng : int4                  //! where its random numbers stand after the last
}

def private rng_of(m : LlmModel?; id : int64) : int4 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (m->info().home == "metal") {
            let own = unsafe(reinterpret<Qwen35Metal?>(m))
            return own.book.slots[held(own.book, id)].s.rng
        }
    }
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (m->info().home == "cuda") {
            let own = unsafe(reinterpret<Qwen35Cuda?>(m))
            return own.book.slots[held(own.book, id)].s.rng
        }
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (m->info().home == "vulkan") {
            let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
            return own.book.slots[held(own.book, id)].s.rng
        }
    }
    return int4()
}

//! what stream `id` says next, `n` tokens of it or up to a refusal, `feed` its last token (-1 = its prompt was all) and `a_call` the
//! most asked for at once; stream `twin` (-1 = none) goes along with it
def private says(var m : LlmModel?; id, feed, n, a_call : int64; twin : int64 = -1l) : Said {
    var said = Said()
    var inscope asks <- [DecodeAsk(id = id, feed = feed)]
    if (twin >= 0l) {
        asks |> push(DecodeAsk(id = twin, feed = feed))
    }
    var inscope answers : array<DecodeAnswer>
    while (empty(said.why) && long_length(said.toks) < n) {
        asks[0].max_tokens = min(a_call, n - long_length(said.toks))
        m->decode(asks, answers)
        let got & = unsafe(answers[0])
        break if (empty(got.toks) && empty(got.why))        // the constraint admits none
        said.toks |> push_from(got.toks)
        said.why = got.why
        said.most = max(said.most, long_length(got.toks))
        said.drafted += got.drafted
        said.accepted += got.accepted
        for (r in range64(got.accepted)) {
            said.highest = max(said.highest, got.toks[r])
        }
        if (!empty(said.toks)) {
            for (ask in asks) {
                ask.feed = said.toks |> back()
            }
        }
    }
    said.rng = rng_of(m, id)
    return <- said
}

//! opens stream `id` on `prompt` and reads what the cache has none of, `mark` a checkpoint's row where that is above 0; how many rows it had
def private opens(var m : LlmModel?; id : int64; prompt : array<int64>; how : SamplingParams = SamplingParams(); mark : int64 = 0l) : int64 {
    var ask = StreamAsk(id = id, sampler = how, seed = 7)
    ask.prompt := prompt
    let had = m->begin(ask).cached
    var at = had
    if (mark > had) {
        var inscope kept <- [PrefillAsk(id = id, rows = mark - had, keep_at <- [KeepAt(at = mark, opening = true)])]
        m->prefill(kept)
        at = mark
    }
    var inscope rows <- [PrefillAsk(id = id, rows = long_length(prompt) - at)]
    m->prefill(rows)
    return had
}

//! What a stream says in steps (`a_call` 1) or in rounds. On CUDA one row takes kernels that round otherwise than those of several, a
//! round's: there the steps are of two streams that say the same
def private alone(var m : LlmModel?; prompt : array<int64>; n, a_call : int64; how : SamplingParams = SamplingParams(); mark : int64 = 0l) : Said {
    let twin = a_call == 1l && m->info().home == "cuda" && m->info().max_streams > 1l ? 1l : -1l
    m->cache_clear()
    opens(m, 0l, prompt, how, mark)
    if (twin >= 0l) {
        opens(m, twin, prompt, how, mark)
    }
    var said <- says(m, 0l, -1l, n, a_call, twin)
    m->end(0l, StreamEnd())
    if (twin >= 0l) {
        m->end(twin, StreamEnd())
    }
    return <- said
}

//! the drafting head of the file at `from` as a file of its own at `to`, but for its tensors named as `without`
def private cut_head(t : T?; from, to, without : string) {
    var inscope b : array<uint8>
    var inscope f : WeightFile
    let why = read_gguf(f, from) $(var r, _head) {
        var inscope own <- [for (x in r.meta.tensors); clone_to_move(x); where x.name |> starts_with("blk.24.") && (empty(without) || find(x.name, without) < 0)]
        gguf_header(b, uint64(long_length(own)), 2ul)
        gguf_kv_str(b, "general.architecture", "qwen35")
        gguf_kv_u32(b, "qwen35.nextn_predict_layers", 1ul)
        var end = 0l
        for (x in own) {
            var inscope dims <- [for (d in x.dims); uint64(d)]
            gguf_tensor_info(b, x.name, dims, x.ggml_type, uint64(end))
            end += (ggml_type_bytes(x.ggml_type, x.n_elem) + 31l) / 32l * 32l
        }
        gguf_pad_data(b)
        var at = long_length(b)
        b |> resize(at + end)
        for (x in own) {
            let bytes = ggml_type_bytes(x.ggml_type, x.n_elem)
            unsafe {
                memcpy(addr(b[at]), reinterpret<uint8 const?>(f.shards[0].base) + r.meta.shard_data_off[0] + x.offset, bytes)
            }
            at += (bytes + 31l) / 32l * 32l
        }
    }
    t |> equal(why, "")
    fopen(to, "wb") $(file) {
        t |> equal(long_fwrite(file, b), long_length(b), "wrote the head")
    }
}

//! the bytes of weights a load has the GPU hold
def private weights_kept(t : T?; path : string; how : LlmSettings) : uint64 {
    var bytes = 0ul
    with_model(t, path, how) $(var m; words) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (how.home == "metal") {
                bytes = unsafe(reinterpret<Qwen35Metal?>(m)).weights.bytes
            }
        }
        static_if (typeinfo builtin_module_exists(cuda)) {
            if (how.home == "cuda") {
                bytes = dev_image_bytes(unsafe(reinterpret<Qwen35Cuda?>(m)).file.weights)
            }
        }
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (how.home == "vulkan") {
                bytes = unsafe(reinterpret<Qwen35Vulkan?>(m)).weights.ends |> back()
            }
        }
        var inscope prompt <- encode(words, STORY)
        let said <- alone(m, prompt, 8l, 16l)
        t |> equal(said.drafted > 0l, how.drafts != 0l)
    }
    return bytes
}

[test(description = "a drafting head in a file beside the model's drafts as one in the file does, off the prompt's own rows; one that lacks a part is refused where drafts are wanted and left alone where they are not", timeout = 60)]
def test_qwen35_head_beside(t : T?) {
    let drafting = path_join(MODELS, DRAFTING)
    let headless = path_join(MODELS, HEADLESS)
    let headless_k = path_join(MODELS, HEADLESS_K)
    if (!stat(drafting).is_valid || !stat(headless).is_valid || !stat(headless_k).is_valid) {
        t |> skip("needs {DRAFTING}, {HEADLESS} and {HEADLESS_K} in {MODELS}")
        return
    }
    var err = ""
    let dir_ = create_temp_directory("qwen35_head", err)
    t |> equal(err, "")
    let good = path_join(dir_, "mtp-good.gguf")
    let part = path_join(dir_, "mtp-part.gguf")
    cut_head(t, drafting, good, "")
    cut_head(t, drafting, part, "shared_head_norm")
    let homes <- homes_here()
    var family = find_llm_family("qwen35")
    for (home in homes) {
        for (path, drafter in [drafting, headless, headless_k], ["", good, good]) {
            with_model(t, path, LlmSettings(home = home, ctx = 512l, streams = 2l, drafter = drafter)) $(var m; words) {
                var inscope prompt <- encode(words, STORY)
                var inscope plain <- alone(m, prompt, 60l, 1l)
                var inscope rounds <- alone(m, prompt, 60l, 16l)
                t |> equal(rounds.toks, plain.toks)
                t |> success(rounds.accepted * 3l > rounds.drafted * 2l, "{home}, {base_name(path)}, '{drafter}': {rounds.accepted} of {rounds.drafted} accepted")
            }
        }
        for (path, drafter in [drafting, headless], ["", good]) {
            let kept = weights_kept(t, path, LlmSettings(home = home, ctx = 512l, streams = 1l, drafter = drafter))
            let none = weights_kept(t, path, LlmSettings(home = home, ctx = 512l, streams = 1l, drafter = drafter, drafts = 0l))
            t |> success(none + stat(good).size * 9ul / 10ul < kept, "{home}, '{drafter}': {none} bytes of weights with no drafts, {kept} with")
        }
        for (path in [headless, headless_k]) {
            let image = family->image_name(path, LlmSettings(home = home, drafter = good))
            if (!empty(image)) {
                remove(image)
            }
        }
        t |> success(find(family->refuses(headless, LlmSettings(home = home, drafter = part)), "shared_head_norm") >= 0, "{home}: a head short of a norm")
        t |> equal(family->refuses(headless, LlmSettings(home = home, drafter = part, drafts = 0l)), "", "... and nothing to draft")
    }
    fopen(part, "wb") $(file) {
        var inscope b : array<uint8>
        gguf_header(b, 14ul, 2ul)
        fwrite(file, b)
    }
    for (home in homes) {
        t |> success(find(family->refuses(headless, LlmSettings(home = home, drafter = part)), "cannot be read") >= 0, "{home}: a head cut short in its keys")
        t |> equal(family->refuses(headless, LlmSettings(home = home, drafter = part, drafts = 0l)), "", "... and nothing to draft")
    }
    rmdir_rec(dir_)
}

let private TWO = LlmSettings(ctx = 4096l, streams = 2l)

[test(description = "a stream says with drafts what it says with none, greedy and sampled, its next tokens drawn from the largest logits, from whole rows and under penalties", timeout = 60)]
def test_qwen35_rounds_say_the_same(t : T?) {
    with_drafting(t, TWO) $(var m; words) {
        t |> success(m->info().speculates)
        for (text in [STORY, CODE, DAYS]) {
            var inscope prompt <- encode(words, text)
            both_say(t, m, words, prompt, 120l, SamplingParams(), "greedy")
        }
        for (how, what in [SamplingParams(temp = 1.2, top_k = 20l, top_p = 0.95, min_p = 0.3), SamplingParams(temp = 0.5), SamplingParams(temp = 0.7, min_p = 0.05, presence_penalty = 0.01)],
                ["the largest logits", "a whole row", "a penalty"]) {
            for (text in SURE) {
                var inscope prompt <- encode(words, text)
                both_say(t, m, words, prompt, 40l, how, what)
            }
        }
        for (how in [SamplingParams(penalty = 1.3), SamplingParams(presence_penalty = 1.5, frequency_penalty = 0.5)]) {
            for (text in [STORY, CODE, DAYS]) {
                var inscope prompt <- encode(words, text)
                both_say(t, m, words, prompt, 60l, how, "what was said counts against a token", 3l)
            }
        }
    }
}

def private both_say(t : T?; var m : LlmModel?; words : ModelText; prompt : array<int64>; n : int64; how : SamplingParams; what : string; most : int64 = 4l) {
    var inscope plain <- alone(m, prompt, n, 1l, how)
    var inscope rounds <- alone(m, prompt, n, 16l, how)
    t |> equal(rounds.toks, plain.toks, "{what}: '{decode(words, rounds.toks)}'")
    t |> equal(rounds.rng, plain.rng, "{what}: a random number a token drawn")
    t |> equal([plain.drafted, plain.most], [0l, 1l], "{what}: one token a call drafts nothing")
    t |> success(rounds.accepted > n / 6l && rounds.accepted <= rounds.drafted && rounds.most >= most && rounds.most <= 4l, "{what}: {rounds.accepted} of {rounds.drafted} accepted, {rounds.most} at most in an answer")
}

[test(description = "drafts picked from the lowest 256 token ids alone: none past them stands, those among them do, and what is said is the same", timeout = 60)]
def test_qwen35_drafts_of_low_ids(t : T?) {
    for (ids in [256l, 0l]) {
        set_draft_ids_(ids)
        with_drafting(t, LlmSettings(ctx = 512l, streams = 2l)) $(var m; words) {
            for (text in [STORY, SURE[0]]) {
                var inscope prompt <- encode(words, text)
                var inscope plain <- alone(m, prompt, 40l, 1l)
                var inscope rounds <- alone(m, prompt, 40l, 16l)
                t |> equal(rounds.toks, plain.toks)
                t |> success(rounds.accepted > 0l && (text != STORY || (rounds.highest < 256l) == (ids > 0l)), "of {ids}: {rounds.accepted} of {rounds.drafted} accepted, {rounds.highest} the highest")
            }
        }
        set_draft_ids_(-1l)
    }
}

[test(description = "a stream that goes on in rounds past eight thousand tokens, where another attention reads them, says what it says in steps, and the last token its context has room for is its last", timeout = 60)]
def test_qwen35_rounds_far(t : T?) {
    with_drafting(t, LlmSettings(ctx = 8600l, streams = 2l)) $(var m; words) {
        var inscope tale <- encode(words, STORY)
        let ctx = m->info().ctx
        for (n in [600l, 2740l, ctx - 60l]) {
            var inscope prompt <- [for (i in range64(n)); tale[i % long_length(tale)]]
            var inscope plain <- alone(m, prompt, 100l, 1l)
            var inscope rounds <- alone(m, prompt, 100l, 16l)
            t |> equal(rounds.toks, plain.toks, "past {n} tokens")
            t |> equal(rounds.why, plain.why)
            t |> equal(long_length(rounds.toks), min(100l, ctx - n + 1l))
            t |> success(rounds.accepted > 20l, "past {n} tokens: {rounds.accepted} of {rounds.drafted} accepted")
        }
    }
}

[test(description = "a stream another one joins and leaves goes from rounds to steps and back and says what it says alone, as does the one that joined", timeout = 60)]
def test_qwen35_rounds_and_neighbours(t : T?) {
    with_drafting(t, TWO) $(var m; words) {
        var inscope first <- encode(words, STORY)
        var inscope second <- encode(words, CODE)
        var inscope want <- alone(m, first, 150l, 1l)
        var inscope want_second <- alone(m, second, 60l, 1l)
        opens(m, 1l, first)
        var inscope said <- says(m, 1l, -1l, 30l, 16l)
        for (_ in range(2)) {
            opens(m, 2l, second)            // the first stream's last round is not folded yet
            var inscope joined <- says(m, 2l, -1l, 1l, 1l)
            var inscope asks <- [DecodeAsk(id = 1l, feed = said.toks |> back(), max_tokens = 8l), DecodeAsk(id = 2l, feed = joined.toks |> back(), max_tokens = 8l)]
            var inscope answers : array<DecodeAnswer>
            for (_step in range(9)) {
                m->decode(asks, answers)
                t |> equal([for (a in answers); long_length(a.toks) + a.drafted], [1l, 1l], "two streams take a step")
                said.toks |> push_from(answers[0].toks)
                joined.toks |> push_from(answers[1].toks)
                asks[0].feed = said.toks |> back()
                asks[1].feed = joined.toks |> back()
            }
            // each has a round while the other waits
            var inscope more <- says(m, 2l, joined.toks |> back(), 20l, 16l)
            joined.toks |> push_from(more.toks)
            t |> success(more.accepted > 0l)
            var inscope on <- says(m, 1l, said.toks |> back(), 20l, 16l)
            said.toks |> push_from(on.toks)
            t |> success(on.accepted > 0l)
            t |> equal(joined.toks, [for (x, _i in want_second.toks, range64(long_length(joined.toks))); x], "the one that joined")
            m->end(2l, StreamEnd())
        }
        m->end(1l, StreamEnd())
        t |> equal(said.toks, [for (x, _i in want.toks, range64(long_length(said.toks))); x], "the one that was there")
    }
}

//! opens a stream on each of `prompts`, their ids in order, and reads them all in one window
def private opens_all(var m : LlmModel?; prompts : array<array<int64>>) {
    m->cache_clear()
    var inscope asks : array<PrefillAsk>
    for (prompt, i in prompts, count()) {
        var ask = StreamAsk(id = int64(i), seed = 7)
        ask.prompt := prompt
        m->begin(ask)
        asks |> emplace(PrefillAsk(id = int64(i), rows = long_length(prompt)))
    }
    m->prefill(asks)
}

def private ends_all(var m : LlmModel?; prompts : array<array<int64>>) {
    for (i in range64(long_length(prompts))) {
        m->end(i, StreamEnd())
    }
}

[test(description = "streams whose prompts were read in one window, one of a single token among them, begin as each does alone, go on in rounds one after another and say what they do in steps, and as many of their drafts stand", timeout = 60)]
def test_qwen35_rounds_after_one_window(t : T?) {
    with_drafting(t, LlmSettings(ctx = 512l, streams = 4l)) $(var m; words) {
        var inscope prompts <- [for (text in [STORY, CODE, DAYS, "The"]); encode(words, text)]
        prompts[3] |> resize(1)
        var inscope lone <- [for (prompt in prompts); alone(m, prompt, 40l, 16l)]
        opens_all(m, prompts)
        var inscope steps : array<array<int64>>
        steps |> resize(length(prompts))
        var inscope asks <- [for (i in range64(4l)); DecodeAsk(id = i, feed = -1l)]
        var inscope answers : array<DecodeAnswer>
        for (_ in range(40)) {
            m->decode(asks, answers)
            for (ask, ans, said in asks, answers, steps) {
                said |> push_from(ans.toks)
                ask.feed = ans.toks |> back()
            }
        }
        ends_all(m, prompts)
        opens_all(m, prompts)
        var stood, stood_alone = 0l
        for (want, had, i in steps, lone, count()) {
            var inscope said <- says(m, int64(i), -1l, 40l, 16l)
            t |> equal(said.toks, want, "stream {i}")
            t |> equal(want[0], had.toks[0], "stream {i} begins")
            stood += said.accepted
            stood_alone += had.accepted
        }
        ends_all(m, prompts)
        t |> success(stood_alone > 0l && stood * 4l >= stood_alone * 3l, "{stood} drafts stood, {stood_alone} where each was alone")
    }
}

[test(description = "a conversation that went on in rounds is taken up by its next turn, by a stream that shares its opening while it runs, and from the extra cache, and says what it says fresh", timeout = 60)]
def test_qwen35_rounds_and_the_cache(t : T?) {
    with_drafting(t, LlmSettings(ctx = 1024l, streams = 2l, extra_tokens = 2048l)) $(var m; words) {
        var inscope opening <- encode(words, STORY)
        let common = long_length(opening)
        var inscope first := opening
        first |> push_from(encode(words, "One evening Mira", false))
        var inscope other := opening
        other |> push_from(encode(words, "The smith Oren told her that", false))
        // read in the same two pieces: a prompt read in one rounds otherwise
        var inscope want <- alone(m, first, 60l, 1l, SamplingParams(), common)
        var inscope want_other <- alone(m, other, 40l, 1l, SamplingParams(), common)
        var inscope turn := first
        turn |> push_from(want.toks, encode(words, " Nobody knew why the road stopped", false))
        var inscope want_turn <- alone(m, turn, 40l, 1l)
        m->cache_clear()
        opens(m, 1l, first, SamplingParams(), common)
        var inscope said <- says(m, 1l, -1l, 30l, 16l)
        t |> equal(opens(m, 2l, other), common, "the shared rows")
        var inscope said_other <- says(m, 2l, -1l, 40l, 16l)
        t |> equal(said_other.toks, want_other.toks, "over a copied opening")
        var inscope rest <- says(m, 1l, said.toks |> back(), 30l, 16l)
        said.toks |> push_from(rest.toks)
        t |> equal(said.toks, want.toks, "the stream it was copied off")
        t |> success(said.accepted > 0l && said_other.accepted > 0l && rest.accepted > 0l)
        m->end(1l, StreamEnd(keep = true, head = "first"))
        m->end(2l, StreamEnd())
        let held = long_length(first) + 59l
        t |> equal(m->cached_len(turn), held, "the prompt and all of the reply that was fed")
        t |> equal(opens(m, 3l, turn), held)
        var inscope said_turn <- says(m, 3l, -1l, 40l, 16l)
        t |> equal(said_turn.toks, want_turn.toks, "the next turn")
        m->end(3l, StreamEnd(keep = true, head = "turn"))
        // two long prompts take both slots, and the conversation goes out to the extra cache
        for (id in [4l, 5l]) {
            var inscope filler <- [for (i in range64(900l)); 1000l + id * 100l + i % 50l]
            opens(m, id, filler)
        }
        for (id in [4l, 5l]) {
            m->end(id, StreamEnd())
        }
        turn |> push_from(want_turn.toks)
        let far = m->cached_len(turn)
        t |> equal(far, long_length(turn) - 1l, "out there with all that was fed")
        turn |> push_from(encode(words, " And so", false))
        t |> equal(opens(m, 6l, turn), far)
        var inscope back_again <- says(m, 6l, -1l, 30l, 16l)
        m->end(6l, StreamEnd())
        var inscope want_back <- alone(m, turn, 30l, 1l)
        t |> equal(back_again.toks, want_back.toks, "back from the extra cache")
        t |> success(back_again.accepted > 0l)
    }
}

[test(description = "a conversation whose one slot another takes right after a round comes back from the extra cache and goes on as if read afresh", timeout = 60)]
def test_qwen35_rounds_one_slot(t : T?) {
    with_drafting(t, LlmSettings(ctx = 1024l, streams = 1l, extra_tokens = 2048l)) $(var m; words) {
        var inscope turn <- encode(words, STORY)
        m->cache_clear()
        opens(m, 1l, turn)
        var inscope said <- says(m, 1l, -1l, 30l, 16l)
        t |> success(said.accepted > 0l)
        m->end(1l, StreamEnd(keep = true, head = "tale"))
        opens(m, 2l, [for (i in range64(900l)); 1000l + i % 50l])
        m->end(2l, StreamEnd())
        turn |> push_from(said.toks)
        let fed = long_length(turn) - 1l
        turn |> push_from(encode(words, " Nobody knew why the road stopped", false))
        t |> equal(opens(m, 3l, turn), fed, "all that was fed")
        var inscope on <- says(m, 3l, -1l, 40l, 16l)
        m->end(3l, StreamEnd())
        var inscope want <- alone(m, turn, 40l, 1l)
        t |> equal(on.toks, want.toks)
    }
}

//! takes `left` tokens, whichever, and none after them
class private Few : TokenConstraint {
    left : int64
    def override admits(_tok : int64) : bool => left > 0l
    def override commit(_tok : int64) : void {
        left--
    }
}

[test(description = "a stream under a constraint takes steps however many tokens a call may bring, and where the constraint takes no more each token it said was fed once: the next turn goes on from the last", timeout = 60)]
def test_qwen35_rounds_and_a_constraint(t : T?) {
    with_drafting(t, LlmSettings(ctx = 512l, streams = 1l)) $(var m; words) {
        for (left in [9l, 10l, 11l]) {
            var inscope turn <- encode(words, DAYS)
            m->cache_clear()
            var inscope few = TokenConstraintBox(constraint = new Few(left = left))
            var ask = StreamAsk(id = 0l, constraint = few.constraint)
            ask.prompt := turn
            m->begin(ask)
            var inscope rows <- [PrefillAsk(id = 0l, rows = long_length(turn))]
            m->prefill(rows)
            var inscope said <- says(m, 0l, -1l, 40l, 16l)
            m->end(0l, StreamEnd(keep = true, head = "few"))
            t |> equal([long_length(said.toks), said.drafted], [left, 0l], "tokens said and drafted")
            turn |> push_from(said.toks)
            let fed = long_length(turn)
            turn |> push_from(encode(words, " and so on", false))
            t |> equal(opens(m, 1l, turn), fed, "all that was said, once")
            m->end(1l, StreamEnd())
        }
    }
}

//! what stream 0 says to `prompt` up to `stop`, in rounds; it stays open
def private says_to(var m : LlmModel?; prompt : array<int64>; stop : int64) : array<int64> {
    m->cache_clear()
    var ask = StreamAsk(id = 0l, stop_ids <- [stop])
    ask.prompt := prompt
    m->begin(ask)
    var inscope rows <- [PrefillAsk(id = 0l, rows = long_length(prompt))]
    m->prefill(rows)
    var said : array<int64>
    var inscope asks <- [DecodeAsk(id = 0l, max_tokens = 16l)]
    var inscope answers : array<DecodeAnswer>
    while (!has_value(said, stop) && long_length(said) < 40l) {
        m->decode(asks, answers)
        said |> push_from(answers[0].toks)
        asks[0].feed = said |> back()
    }
    return <- said
}

[test(description = "a round past a stop token gives no more than the one behind it and the next turn goes on from there, a round drafts as many as the settings say and seven at most, a file with no head and settings with no drafts take steps alone, and drafts asked of such a file are refused", timeout = 60)]
def test_qwen35_rounds_end(t : T?) {
    with_drafting(t, TWO) $(var m; words) {
        var inscope prompt <- encode(words, CODE)
        var inscope plain <- alone(m, prompt, 40l, 1l)
        var stopped = false
        for (stop, stop_at in plain.toks, range64(long_length(plain.toks))) {
            continue if (stopped || stop_at < 6l || find_index(plain.toks, stop) < int(stop_at))
            var inscope said <- says_to(m, prompt, stop)
            t |> success(long_length(said) <= stop_at + 2l, "{long_length(said)} tokens, {stop_at} ahead of the stop")
            t |> equal(said, [for (x, _i in plain.toks, range64(long_length(said))); x])
            stopped = long_length(said) == stop_at + 2l     // the stop was a draft that stood
            m->end(0l, StreamEnd(keep = true, head = "stopped"))
            continue if (!stopped)
            var inscope turn := prompt
            turn |> push_from([for (x, _i in said, range64(stop_at + 1l)); x])
            let fed = long_length(turn)
            turn |> push_from(encode(words, "\n\nassert quicksort([3, 1, 2]) ==", false))
            t |> equal(opens(m, 1l, turn), fed, "the next turn has the stop and nothing past it")
            var inscope on <- says(m, 1l, -1l, 30l, 16l)
            m->end(1l, StreamEnd())
            var inscope want <- alone(m, turn, 30l, 1l)
            t |> equal(on.toks, want.toks, "the next turn")
        }
        t |> success(stopped, "a stop among a round's drafts")
    }
    with_drafting(t, LlmSettings(ctx = 512l, streams = 1l, drafts = 0l)) $(var m; words) {
        var inscope said <- alone(m, encode(words, DAYS), 20l, 16l)
        t |> success(!m->info().speculates && said.drafted == 0l && said.most == 1l, "no drafts")
    }
    for (drafts, most in [1l, 9l], [2l, 8l]) {
        with_drafting(t, LlmSettings(ctx = 512l, streams = 2l, drafts = drafts)) $(var m; words) {
            var inscope prompt <- encode(words, DAYS)
            var inscope plain <- alone(m, prompt, 80l, 1l)
            var inscope rounds <- alone(m, prompt, 80l, 16l)
            t |> equal(rounds.toks, plain.toks, "up to {drafts} drafts")
            t |> equal(rounds.most, most, "the longest answer of up to {drafts} drafts")
        }
    }
    let headless = path_join(MODELS, HEADLESS)
    return if (!stat(headless).is_valid)
    var family = find_llm_family("qwen35")
    let homes <- homes_here()
    for (home in homes) {
        t |> equal(family->refuses(headless, LlmSettings(home = home, drafts = 2l)), "", "{home}: two at the most is no more than there is")
        t |> success(find(family->refuses(headless, LlmSettings(home = home, must_draft = true)), "no drafting head") >= 0, "{home}: drafts asked for")
        t |> success(find(family->refuses(headless, LlmSettings(home = home, drafter = headless)), "{HEADLESS} has no drafting head") >= 0, "{home}: a file with no head named as one")
    }
    t |> success(find(family->refuses(headless, LlmSettings(home = "cpu", must_draft = true)), "not on cpu") >= 0, "a home that does not draft")
}
