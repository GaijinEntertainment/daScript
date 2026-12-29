options gen2
options stack = 1048576
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama/dasllama_gguf
require dasllama/dasllama_gpu_rail   // RailBuf
require dasllama/dasllama_weight_file
require dasllama_llm/dasllama_context_file
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_slots   // nolint:STYLE030,LINT019 - held, in the halves of a build with a device
require qwen35/qwen35
require qwen35/qwen35_card
require qwen35/qwen35_dflash
require _made_dflash
require _made_tower
require qwen35/qwen35_file   // set_draft_ids_
require ?das_metal dasllama/dasllama_metal_mul
require ?das_metal dasllama/dasllama_metal_memory
require ?das_metal qwen35/qwen35_dflash_metal
require ?das_metal qwen35/qwen35_metal
require ?cuda dasllama/dasllama_cuda_common
require ?cuda dasllama/dasllama_cuda_mul   // the forms of a window's rows
require ?cuda dasllama/dasllama_gpu_planes   // dev_image_bytes
require ?cuda qwen35/qwen35_cuda
require ?cuda qwen35/qwen35_dflash_cuda
require ?vulkan dasllama/dasllama_vulkan_common
require ?vulkan dasllama/dasllama_vulkan_mul   // put_bytes
require ?vulkan qwen35/qwen35_dflash_vulkan
require ?vulkan qwen35/qwen35_vulkan
require ?vulkan vulkan
require daslib/f16_cvt   // f16_to_f32
require daslib/fio
require daslib/linq   // sequence_equal
require daslib/math_bits
require strings
require daslib/jobque_boost
require math

// Qwen3.5 0.8B with a drafting head of its own, on each home that drafts and this box has. A stream asked for one token a call takes
// plain steps, and asked for more it takes rounds: what it says is the same, on CUDA and Vulkan all but a few near ties. Runs when this family's folder changes; a box without the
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

//! the descriptor sets a model on Vulkan has made, 0 elsewhere: those that bind the same places are one, whatever regions they name
def private sets_made(m : LlmModel?) : int64 {
    var inscope bound : table<string>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (m->info().home == "vulkan") {
            for (made in values(unsafe(reinterpret<Qwen35Vulkan?>(m)).k.own.sets)) {
                bound |> insert("{made.layout} {made.bufs} {made.sizes} {made.offs}")
            }
        }
    }
    return long_length(bound)
}

def private with_model(t : T?; path : string; how : LlmSettings; blk : block<(var m : LlmModel?; words : ModelText) : void>) {
    if (!stat(path).is_valid) {
        t |> skip("needs {base_name(path)} in {MODELS}")
        return
    }
    return if (!keeps_rows(how.home, how.kv))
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
            let made = sets_made(m)
            invoke(blk, m, *(m->text()->words()))
            t |> equal(sets_made(m), made, "{how.home}: every descriptor set is made at load")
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
    under : float               //! the farthest a token of `forced` lay under the step's own pick, where the host has the logits
}

//! the driver's own record of stream `id`, null where the home has none
def private slot_of(m : LlmModel?; id : int64) : Slot? {
    unsafe {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (m->info().home == "metal") {
                var own = reinterpret<Qwen35Metal?>(m)
                return addr<Slot?>(own.book.slots[held(own.book, id)])
            }
        }
        static_if (typeinfo builtin_module_exists(cuda)) {
            if (m->info().home == "cuda") {
                var own = reinterpret<Qwen35Cuda?>(m)
                return addr<Slot?>(own.book.slots[held(own.book, id)])
            }
        }
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (m->info().home == "vulkan") {
                var own = reinterpret<Qwen35Vulkan?>(m)
                return addr<Slot?>(own.book.slots[held(own.book, id)])
            }
        }
    }
    return null
}

//! what stream `id` says next, `n` tokens of it or up to a refusal, `feed` its last token (-1 = its prompt was all) and `a_call` the
//! most asked for at once; stream `twin` (-1 = none) goes along with it. Steps go on from the tokens of `forced` where it has any, in
//! place of the stream's own
def private says(var m : LlmModel?; id, feed, n, a_call : int64; twin : int64 = -1l; forced : array<int64> = array<int64>()) : Said {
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
        if (!empty(forced) && got.toks[0] != forced[long_length(said.toks) - 1l]) {
            let row & = unsafe(slot_of(m, id).s.logits)
            said.under = max(said.under, row[got.toks[0]] - row[forced[long_length(said.toks) - 1l]])
        }
        if (!empty(said.toks)) {
            for (ask in asks) {
                ask.feed = empty(forced) ? said.toks |> back() : forced[long_length(said.toks) - 1l]
            }
        }
    }
    let slot = slot_of(m, id)
    said.rng = slot != null ? slot.s.rng : int4()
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

//! What a stream says in steps (`a_call` 1) or in rounds. On CUDA one row takes kernels that round otherwise than those of several:
//! there the steps are of two streams that say the same
def private alone(var m : LlmModel?; prompt : array<int64>; n, a_call : int64; how : SamplingParams = SamplingParams(); mark : int64 = 0l; forced : array<int64> = array<int64>()) : Said {
    let twin = a_call == 1l && m->info().home == "cuda" && m->info().max_streams > 1l ? 1l : -1l
    m->cache_clear()
    opens(m, 0l, prompt, how, mark)
    if (twin >= 0l) {
        opens(m, twin, prompt, how, mark)
    }
    var said <- says(m, 0l, -1l, n, a_call, twin, forced)
    m->end(0l, StreamEnd())
    if (twin >= 0l) {
        m->end(twin, StreamEnd())
    }
    return <- said
}

let private NEAR_TIE = 0.25             //! two tokens whose logits lie no farther apart are told from each other by how a card rounds
let private NEAR_TIE_4 = 1.0            //! ... with a cache of 4 bits, where a last bit that rounds the other way is another of sixteen codes
let private EDGE_ONE_IN = 12l           //! ... and of a reply that is drawn one token in so many may be another, at the edge between two tokens

def private in_4_bits(m : LlmModel?) : bool {
    let kept = m->stats().kept
    return starts_with(kept, "{KVDtype.tq4} ") || starts_with(kept, "{KVDtype.nvfp4} ")
}

//! `said`, a reply to `prompt` drafted in rounds, is what steps say, `plain`. A card's rounds scan a deltanet's rows together, which rounds
//! otherwise than a step does: there, and with a cache of 4 bits, it is token by token what a step says after the tokens ahead of it, near ties aside
def private as_steps_say(t : T?; var m : LlmModel?; prompt, said, plain : array<int64>; what : string; how : SamplingParams = SamplingParams()) {
    let coarse = in_4_bits(m)
    if ((m->info().home == "metal" && !coarse) || sequence_equal(said, plain)) {
        t |> equal(said, plain, what)
        return
    }
    t |> equal(long_length(said), long_length(plain), what)
    let best = sampler_is_argmax(how)
    let by_host = SamplingParams(presence_penalty = 1.0e-6)     // too small to change a word: the host has the logits then
    var inscope steps <- alone(m, prompt, long_length(said), 1l, best ? by_host : how, 0l, said)
    var differ = long_length(said) - long_length(steps.toks)
    t |> equal(best ? differ : 0l, 0l, what)
    for (tok, step in said, steps.toks) {
        differ += tok == step ? 0l : 1l
    }
    if (best) {
        t |> success(steps.under < (coarse ? NEAR_TIE_4 : NEAR_TIE), "{what}: {differ} of {long_length(said)} tokens are others than a step says, one {steps.under} under its pick")
    } else {
        t |> success(differ * EDGE_ONE_IN <= long_length(said), "{what}: {differ} of {long_length(said)} tokens are others than a step draws")
    }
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
        t |> success(how.drafts != 0l || cut_of(m).drafter == 0l, "a conversation saved with no drafts names no head")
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
                as_steps_say(t, m, prompt, rounds.toks, plain.toks, "{home}, {base_name(path)}")
                t |> success(rounds.accepted * 3l > rounds.drafted * 2l, "{home}, {base_name(path)}, '{drafter}': {rounds.accepted} of {rounds.drafted} accepted")
                if (keeps_context_files(m)) {
                    var inscope f <- open_qwen35(path, false, true, drafter)
                    t |> equal(cut_of(m).drafter, context_weights_mark(f32_at(f.weights, f.drafter.row_norm), f.shape.dim), "{home}, '{drafter}': a saved conversation names the head")
                    unmap(f.weights)
                }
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

[test(description = "a stream says with drafts what it says with none, on CUDA and Vulkan all but a few near ties, greedy and sampled, its next tokens drawn from the largest logits, from whole rows and under penalties", timeout = 60)]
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
            var longest = 0l            // of the three replies: one alone may never have two drafts stand
            for (text in [STORY, CODE, DAYS]) {
                var inscope prompt <- encode(words, text)
                longest = max(longest, both_say(t, m, words, prompt, 60l, how, "what was said counts against a token", 2l))
            }
            t |> success(longest >= 3l, "what was said counts against a token: {longest} at most in an answer")
        }
    }
}

//! `prompt` answered in steps and in rounds, `n` tokens as `as_steps_say` holds them to; `fewest` drafts are to stand (-1 = more than one token in six), the longest
//! answer is to have `most` tokens or more, and none more than `cap`; the tokens of the longest
def private both_say(t : T?; var m : LlmModel?; words : ModelText; prompt : array<int64>; n : int64; how : SamplingParams; what : string; most : int64 = 4l; cap : int64 = 4l; fewest : int64 = -1l) : int64 {
    var inscope plain <- alone(m, prompt, n, 1l, how)
    var inscope rounds <- alone(m, prompt, n, 16l, how)
    as_steps_say(t, m, prompt, rounds.toks, plain.toks, "{what}: '{decode(words, rounds.toks)}'", how)
    t |> equal(rounds.rng, plain.rng, "{what}: a random number a token drawn")
    t |> equal([plain.drafted, plain.most], [0l, 1l], "{what}: one token a call drafts nothing")
    let enough = fewest < 0l ? rounds.accepted > n / 6l : rounds.accepted >= fewest
    t |> success(enough && rounds.drafted > 0l && rounds.accepted <= rounds.drafted && rounds.most >= most && rounds.most <= cap, "{what}: {rounds.accepted} of {rounds.drafted} accepted, {rounds.most} at most in an answer")
    return rounds.most
}

[test(description = "behind a picture the drafting head's rounds say what plain steps say, and as many of their drafts stand as behind words; what steps said, read as a prompt, goes on the same; on Vulkan no picture, a large one before it among them, makes a descriptor set", timeout = 60)]
def test_qwen35_drafts_behind_a_picture(t : T?) {
    let tower = path_join(MODELS, "mmproj-Qwen3.5-0.8B-F16.gguf")
    let homes <- homes_here()
    return if (!can_see(t, tower, homes))
    for (home in homes) {
        with_model(t, path_join(MODELS, DRAFTING), LlmSettings(home = home, ctx = 2048l, streams = 2l, tower = tower)) $(var m; words) {
            var large <- ask_of_picture(m, 0l, words, uint3(230u, 20u, 20u), uint3(20u, 200u, 40u), array<int64>(), true, true)
            var inscope whole <- [PrefillAsk(id = 0l, rows = long_length(large.prompt))]
            t |> equal(m->begin(large).state, BeginState.ok)        // one of more windows than the next: its sets are made at the load too
            m->prefill(whole)
            m->end(0l, StreamEnd())
            var inscope heard : array<Said>
            for (a_call, read in [1l, 16l, 1l], [0, 0, 30]) {
                var ask <- ask_of_picture(m, 0l, words, uint3(230u, 20u, 20u), uint3(20u, 200u, 40u), array<int64>())
                ask.prompt |> push_from(encode(words, SURE[0]), [for (i in range(read)); heard[0].toks[i]])
                let rows = long_length(ask.prompt)
                m->cache_clear()
                t |> equal(m->begin(ask).state, BeginState.ok)
                var inscope asks <- [PrefillAsk(id = 0l, rows = rows)]
                m->prefill(asks)
                heard |> emplace(says(m, 0l, -1l, 60l - int64(read), a_call))
                m->end(0l, StreamEnd())
            }
            t |> equal(heard[1].toks, heard[0].toks, "'{decode(words, heard[1].toks)}'")
            t |> success(heard[1].accepted * 2l > heard[1].drafted, "{heard[1].accepted} of {heard[1].drafted} stood")
            t |> equal(heard[2].toks, [for (i in range(30, 60)); heard[0].toks[i]], "thirty of them read: '{decode(words, heard[2].toks)}'")
        }
    }
}

[test(description = "drafts picked from the lowest 256 token ids alone: none past them stands, those among them do, and what is said is the same, near ties on CUDA and Vulkan aside, by one stream and by four together; so it is with drafts picked from every id", timeout = 60)]
def test_qwen35_drafts_of_low_ids(t : T?) {
    for (ids in [256l, 0l]) {
        set_draft_ids_(ids)
        with_drafting(t, LlmSettings(ctx = 512l, streams = 4l)) $(var m; words) {
            for (text in [STORY, SURE[0]]) {
                var inscope prompt <- encode(words, text)
                var inscope plain <- alone(m, prompt, 40l, 1l)
                var inscope rounds <- alone(m, prompt, 40l, 16l)
                t |> equal(rounds.toks, plain.toks)
                t |> success(rounds.accepted > 0l && (text != STORY || (rounds.highest < 256l) == (ids > 0l)), "of {ids}: {rounds.accepted} of {rounds.drafted} accepted, {rounds.highest} the highest")
            }
            var inscope four <- [for (text in [STORY, SURE[0], DAYS, CODE]); encode(words, text)]
            var inscope said <- together_as_steps(t, m, four, [40l, 31l, 40l, 25l], [16l, 16l, 16l, 16l], "of {ids}, four streams")
            t |> success(!any(said) $(own) => own.drafted == 0l, "of {ids}, all draft: {[for (own in said); own.drafted]}")
        }
        set_draft_ids_(-1l)
    }
}

//! as many chats as a home's rounds take, of 20, 600 and 2740 tokens: all draft, and each says what it says in steps
def private short_beside_long(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope tale <- encode(words, STORY)
    let streams = m->info().home == "cuda" ? 8 : 4
    var inscope many <- [for (s in range(streams)); [for (i in range64([20l, 600l, 2740l][s % 3])); tale[i % long_length(tale)]]]
    let lens <- [for (_ in many); 24l]
    let a_call <- [for (_ in many); 16l]
    var inscope said <- together_as_steps(t, m, many, lens, a_call, "short ones beside long ones")
    t |> success(!any(said) $(own) => own.drafted == 0l, "all draft: {[for (own in said); own.drafted]}")
}

[test(description = "a stream that goes on in rounds past eight thousand tokens, where another attention reads them, says what it says in steps, and the last token its context has room for is its last; so do a short and a long one together", timeout = 60)]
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
        var inscope both <- [for (n in [600l, 2740l]); [for (i in range64(n)); tale[i % long_length(tale)]]]
        var inscope said <- together_as_steps(t, m, both, [40l, 40l], [16l, 16l], "a short one beside a long one")
        t |> success(said[0].drafted > 0l && said[1].drafted > 0l, "both draft: {said[0].drafted}, {said[1].drafted}")
    }
    with_drafting(t, LlmSettings(ctx = 4096l, streams = 8l)) $(var m; words) {
        short_beside_long(t, m, words)
    }
}

[test(description = "on CUDA and Vulkan each round, of one stream and of two, leaves on the card what steps leave after the same tokens, to a tenth: the states of a deltanet, the rows ahead of its next convolution and the model's last row", timeout = 60)]
def test_qwen35_rounds_leave_what_steps_do(t : T?) {
    let homes <- homes_here()
    if (find_index(homes, "cuda") < 0 && find_index(homes, "vulkan") < 0) {
        t |> skip("a box with no card whose rounds scan their rows together")
        return
    }
    for (home in homes) {
        continue if (home != "cuda" && home != "vulkan")
        var how := TWO
        how.home = home
        with_model(t, path_join(MODELS, DRAFTING), how) $(var m; words) {
            var inscope prompt <- encode(words, STORY)
            for (streams in range64(1l, 3l)) {
                var inscope said, ends : array<int64>           // the first stream's tokens, and how many of them there were after each round
                var inscope left : array<array<array<float>>>
                var none, some = 0l                             // the rounds no draft of its stood in, and the others
                rounds_leave(m, prompt, streams, said, ends, left, none, some)
                t |> success(none > 0l && some > 0l, "{home}, {streams}: {none} rounds without a draft that stood, {some} with")
                steps_leave(t, m, prompt, said, ends, left)
            }
        }
    }
}

//! `prompt` answered in rounds of `streams`: the first one's tokens, how many there were after each round, and what each left of it on the card
def private rounds_leave(var m : LlmModel?; prompt : array<int64>; streams : int64; var said, ends : array<int64>; var left : array<array<array<float>>>; var none, some : int64&) {
    var inscope answers : array<DecodeAnswer>
    var inscope asks <- [for (id in range64(streams)); DecodeAsk(id = id, feed = -1l, max_tokens = 16l)]
    m->cache_clear()
    for (ask in asks) {
        var inscope own <- [for (i in range64(long_length(prompt) - ask.id)); prompt[i]]      // the second a token shorter: it says something else
        opens(m, ask.id, own, SamplingParams(temp = 1.2))       // greedy, some draft of every round stands
    }
    while (long_length(said) < 60l) {
        m->decode(asks, answers)
        none += answers[0].drafted > 0l && answers[0].accepted == 0l ? 1l : 0l
        some += answers[0].accepted > 0l ? 1l : 0l
        said |> push_from(answers[0].toks)
        ends |> push(long_length(said))
        left |> emplace(goes_on_from(m, 0l))
        for (ask, answer in asks, answers) {
            ask.feed = answer.toks |> back()
        }
    }
    for (ask in asks) {
        m->end(ask.id, StreamEnd())
    }
}

//! ... and the same tokens fed to two streams in steps, a step of one row rounding otherwise: each round is to have left the same
def private steps_leave(t : T?; var m : LlmModel?; prompt, said, ends : array<int64>; left : array<array<array<float>>>) {
    var inscope answers : array<DecodeAnswer>
    var inscope asks <- [for (id in range64(2l)); DecodeAsk(id = id, feed = -1l)]
    m->cache_clear()
    for (ask in asks) {
        opens(m, ask.id, prompt)
    }
    var nth = 0
    for (tok, i in said, count(1)) {
        m->decode(asks, answers)
        if (int64(i) == ends[nth]) {
            var inscope want <- goes_on_from(m, 0l)
            for (had, stands, what in left[nth], want, GOES_ON) {
                let off = apart(had, stands)
                t |> success(off < 0.1, "round {nth}, {what}: {off} apart")
            }
            nth++
        }
        for (ask in asks) {
            ask.feed = tok
        }
    }
    t |> equal(nth, length(ends))
    for (ask in asks) {
        m->end(ask.id, StreamEnd())
    }
}

[test(description = "a stream another one joins and leaves goes from rounds to steps and back and says what it says alone, near ties on CUDA and Vulkan aside, as does the one that joined", timeout = 60)]
def test_qwen35_rounds_and_neighbours(t : T?) {
    with_drafting(t, TWO) $(var m; words) {
        var inscope first <- encode(words, STORY)
        var inscope second <- encode(words, CODE)
        var inscope want <- alone(m, first, 150l, 1l)
        var inscope want_second <- alone(m, second, 60l, 1l)
        opens(m, 1l, first)
        var inscope said <- says(m, 1l, -1l, 30l, 16l)
        var inscope joined_replies : array<array<int64>>
        for (_ in range(2)) {
            opens(m, 2l, second)            // the first stream's last round is not folded yet
            var inscope joined <- says(m, 2l, -1l, 1l, 1l)
            var inscope asks <- [DecodeAsk(id = 1l, feed = said.toks |> back()), DecodeAsk(id = 2l, feed = joined.toks |> back())]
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
            joined_replies |> push_clone(joined.toks)
            m->end(2l, StreamEnd())
        }
        m->end(1l, StreamEnd())
        for (joined in joined_replies) {
            as_steps_say(t, m, second, joined, subarray(want_second.toks, range64(long_length(joined))), "the one that joined")
        }
        as_steps_say(t, m, first, said.toks, subarray(want.toks, range64(long_length(said.toks))), "the one that was there")
    }
}

//! opens a stream on each of `prompts`, their ids in order, drawn from as `hows` says where it does, and reads them all in one window
def private opens_all(var m : LlmModel?; prompts : array<array<int64>>; hows : array<SamplingParams> = array<SamplingParams>()) {
    m->cache_clear()
    var inscope asks : array<PrefillAsk>
    for (prompt, i in prompts, count()) {
        var ask = StreamAsk(id = int64(i), sampler = i < length(hows) ? hows[i] : SamplingParams(), seed = 7)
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

[test(description = "streams whose prompts were read in one window, one of a single token among them, begin as each does alone, go on in rounds one after another and say what they do in steps, near ties on CUDA and Vulkan aside, and as many of their drafts stand", timeout = 60)]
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
        var inscope in_rounds : array<array<int64>>
        for (want, had, i in steps, lone, count()) {
            var inscope said <- says(m, int64(i), -1l, 40l, 16l)
            in_rounds |> push_clone(said.toks)
            t |> equal(want[0], had.toks[0], "stream {i} begins")
            stood += said.accepted
            stood_alone += had.accepted
        }
        ends_all(m, prompts)
        for (prompt, said, want, i in prompts, in_rounds, steps, count()) {
            as_steps_say(t, m, prompt, said, want, "stream {i}")
        }
        t |> success(stood_alone > 0l && stood * 4l >= stood_alone * 3l, "{stood} drafts stood, {stood_alone} where each was alone")
    }
}

//! What streams 0, 1, .. say in calls that ask for all of them at once: `lens` tokens each, `a_call` at most in a call. One that has
//! all of its own is asked for no more
def private say_together(var m : LlmModel?; lens, a_call : array<int64>) : array<Said> {
    var said : array<Said>
    said |> resize(length(lens))
    var inscope answers : array<DecodeAnswer>
    while (true) {
        var inscope asks <- [for (own, n, cap, i in said, lens, a_call, count());
            DecodeAsk(id = int64(i), feed = empty(own.toks) ? -1l : own.toks |> back(), max_tokens = min(cap, n - long_length(own.toks)));
            where empty(own.why) && long_length(own.toks) < n]
        break if (empty(asks))
        m->decode(asks, answers)
        for (ans in answers) {
            var own & = unsafe(said[ans.id])
            own.toks |> push_from(ans.toks)
            own.why = ans.why
            own.most = max(own.most, long_length(ans.toks))
            own.drafted += ans.drafted
            own.accepted += ans.accepted
        }
    }
    return <- said
}

//! `prompts` read in one window and answered together in steps, then in rounds of several streams, `a_call` tokens at most of each in
//! a call: they are to say the same, and to go on the same alone
def private together_as_steps(t : T?; var m : LlmModel?; prompts : array<array<int64>>; lens, a_call : array<int64>; what : string; hows : array<SamplingParams> = array<SamplingParams>()) : array<Said> {
    opens_all(m, prompts, hows)
    var inscope ones <- [for (_ in lens); 1l]
    var inscope more <- [for (n in lens); n + 12l]
    var inscope want <- say_together(m, more, ones)
    ends_all(m, prompts)
    opens_all(m, prompts, hows)
    var said <- say_together(m, lens, a_call)
    var inscope whole : array<array<int64>>
    for (own, i in said, count()) {
        var inscope on <- says(m, int64(i), own.toks |> back(), 12l, 16l)
        var inscope all := own.toks
        all |> push_from(on.toks)
        whole |> emplace(all)
    }
    ends_all(m, prompts)
    for (all, plain, prompt, i in whole, want, prompts, count()) {
        let how = i < length(hows) ? hows[i] : SamplingParams()
        as_steps_say(t, m, prompt, all, plain.toks, "{what}: stream {i} of {length(prompts)}", how)
    }
    return <- said
}

//! how many drafts stood of how many, of streams in rounds together and of the same replies alone
struct private Stood {
    stood : int64
    drafted : int64
    alone : int64
    drafted_alone : int64
}

//! each stream that may draft does; what stood of its drafts is added to `sums`, beside what stood in `lone`, the same replies alone
def private count_stood(t : T?; var sums : Stood; said, lone : array<Said>; a_call : array<int64>; what : string) {
    for (own, one, cap, i in said, lone, a_call, count()) {
        t |> equal(own.drafted > 0l, cap > 1l, "{what}: stream {i} drafts, {own.drafted}")
        continue if (cap <= 1l)
        sums.stood += own.accepted
        sums.drafted += own.drafted
        sums.alone += one.accepted
        sums.drafted_alone += one.drafted
    }
}

//! one reply is too short to tell by: a near tie in a draft moves every round behind it
def private stood_as_alone(t : T?; sums : Stood; home : string) {
    t |> success(sums.stood * sums.drafted_alone * 10l >= sums.alone * sums.drafted * 8l, "{home}: {sums.stood} of {sums.drafted} stood, {sums.alone} of {sums.drafted_alone} alone")
}

[test(description = "two to four streams asked together for more than a token each all draft, one that is asked for a token beside them does not, and they say what they say in steps, near ties on CUDA and Vulkan aside, drawn from alike or each in its own way; their drafts stand as they do alone", timeout = 60)]
def test_qwen35_rounds_together(t : T?) {
    with_drafting(t, LlmSettings(ctx = 512l, streams = 4l)) $(var m; words) {
        var inscope prompts <- [for (text in [STORY, CODE, DAYS, "The"]); encode(words, text)]
        prompts[3] |> resize(1)
        let long = [28l, 17l, 28l, 23l]
        var inscope lone <- [for (prompt, len in prompts, long); alone(m, prompt, len, 16l)]        // as long as beside others: a text can be drafted better further on
        var sums : Stood
        for (streams in range(2, 5)) {
            let stood = sums.stood
            var inscope some <- [for (i in range(streams)); clone_to_move(prompts[i])]
            for (single in range(-1, streams)) {
                var inscope a_call <- [for (i in range(streams)); i == single ? 1l : 16l]
                var inscope lens <- [for (i in range(streams)); long[i]]
                var inscope said <- together_as_steps(t, m, some, lens, a_call, "stream {single} takes steps")
                count_stood(t, sums, said, lone, a_call, "{streams} streams, {single} in steps")
            }
            t |> success(sums.stood > stood, "some drafts stand in rounds of {streams}")
        }
        stood_as_alone(t, sums, m->info().home)
        var inscope sure <- [for (i in range(4)); encode(words, SURE[i % 3])]
        let hows = [SamplingParams(), SamplingParams(temp = 0.5), SamplingParams(temp = 1.2, top_k = 20l, top_p = 0.95, min_p = 0.3), SamplingParams(temp = 0.7, min_p = 0.05, presence_penalty = 0.01)]
        for (first in range(4)) {       // each way to draw at each place of the round
            var inscope turned <- [for (i in range(4)); hows[(first + i) % 4]]
            var inscope said <- together_as_steps(t, m, sure, [28l, 28l, 28l, 28l], [16l, 16l, 16l, 16l], "way {first} first", turned)
            t |> success(!any(said) $(own) => own.accepted == 0l, "all draft: {[for (own in said); own.accepted]} accepted")
        }
    }
}

//! rounds of so many `streams` draft for all of them up to `most` and for none past it, and each says what it says in steps; the tokens the best round
//! of each count kept
def private who_drafts(t : T?; var m : LlmModel?; words : ModelText; streams : array<int>; most : int) : array<int64> {
    var kept : array<int64>
    kept |> reserve(length(streams))
    for (n in streams) {
        var inscope prompts <- [for (i in range(n)); encode(words, [STORY, CODE, DAYS][i % 3])]
        var inscope lens <- [for (_ in range(n)); 24l]        // steps end them all in one call, so none is left to draft alone
        var inscope a_call <- [for (_ in lens); 16l]
        var inscope said <- together_as_steps(t, m, prompts, lens, a_call, "{n} together")
        t |> equal([for (own in said); own.drafted > 0l], [for (_ in said); n <= most], "who of {n} drafts")
        kept |> push(0l)
        for (own in said) {
            kept |> back() = max(kept |> back(), own.most)
        }
    }
    return <- kept
}

//! streams 0, 1, .. on `prompts`, read in calls that end at each of a stream's `marks`, or whole in one call, with a checkpoint at each: what
//! each checkpoint is gone on from
def private leaves_at(var m : LlmModel?; prompts, marks : array<array<int64>>; at_each : bool) : array<array<array<float>>> {
    var left : array<array<array<float>>>
    m->cache_clear()
    for (prompt, id in prompts, range64(long_length(prompts))) {
        var ask = StreamAsk(id = id, no_cache = true)
        ask.prompt := prompt
        m->begin(ask)
    }
    if (at_each) {
        for (own, id in marks, range64(long_length(marks))) {
            var from = 0l
            for (at in own) {
                var inscope part <- [PrefillAsk(id = id, rows = at - from, keep_at <- [KeepAt(at = at)])]
                m->prefill(part)
                from = at
            }
        }
    } else {
        var inscope whole <- [for (prompt, own, id in prompts, marks, range64(long_length(marks))); PrefillAsk(id = id, rows = long_length(prompt), keep_at <- [for (at in own); KeepAt(at = at)])]
        m->prefill(whole)
    }
    for (own, id in marks, range64(long_length(marks))) {
        left |> reserve(length(left) + length(own))
        for (at in own) {
            left |> emplace(goes_on_from(m, id, at))
        }
    }
    ends_all(m, prompts)
    return <- left
}

[test(description = "the checkpoints two streams leave on the way through one window, some closer together than a convolution reaches back, have on every card what calls that end at each leave, to a tenth: the states, the rows ahead of the next convolutions and the model's last row", timeout = 60)]
def test_qwen35_checkpoints_in_one_window(t : T?) {
    with_drafting(t, LlmSettings(ctx = 256l, streams = 2l, checkpoints = 4l)) $(var m; words) {
        var inscope prompts <- [encode(words, STORY), encode(words, "{CODE}{DAYS}")]
        let marks <- [[11l, 13l, 40l], [20l]]
        var inscope want <- leaves_at(m, prompts, marks, true)
        var inscope others <- [clone_to_move(prompts[1]), clone_to_move(prompts[0])]
        leaves_at(m, others, [[5l, 9l, 12l, 15l], [6l, 10l, 14l, 18l]], true)        // over every place the first ones took
        var inscope left <- leaves_at(m, prompts, marks, false)
        for (had, stands, mark in left, want, count()) {
            for (x, y, other, what in had, stands, want[(mark + 1) % length(want)], GOES_ON) {
                let off = apart(x, y)
                t |> success(off < 0.1 && off < apart(x, other) * 0.5, "checkpoint {mark}, {what}: {off} apart, {apart(x, other)} from the next one's")
            }
        }
    }
}

[test(description = "of four, five and eight streams asked together all draft on CUDA and the four alone on the other homes, and each says what it says in steps, near ties on CUDA and Vulkan aside; on CUDA some round of each count keeps more than a draft", timeout = 60)]
def test_qwen35_rounds_wide(t : T?) {
    with_drafting(t, LlmSettings(ctx = 256l, streams = 8l)) $(var m; words) {
        let wide = m->info().home == "cuda"
        let kept <- who_drafts(t, m, words, [4, 5, 8], wide ? 8 : 4)
        t |> success(!wide || (kept[0] > 2l && kept[1] > 2l && kept[2] > 2l), "the most kept by a round: {kept}")
    }
}

[test(description = "a block drafter drafts for four, five and eight streams asked together on CUDA and for the four alone on the other homes, and each says what it says in steps, near ties on CUDA and Vulkan aside", timeout = 60)]
def test_qwen35_blocks_wide(t : T?) {
    with_block_drafter(t, LlmSettings(ctx = 256l, streams = 8l)) $(var m; words) {
        who_drafts(t, m, words, [4, 5, 8], m->info().home == "cuda" ? 8 : 4)
    }
}

[test(description = "a block drafter drafts for short chats beside chats of thousands of tokens, eight on CUDA and four elsewhere, and each says what it says in steps, near ties on CUDA and Vulkan aside", timeout = 60)]
def test_qwen35_blocks_far(t : T?) {
    with_block_drafter(t, LlmSettings(ctx = 4096l, streams = 8l)) $(var m; words) {
        short_beside_long(t, m, words)
    }
}

[test(description = "of nine streams that all may draft the ones that are left as the others end draft together, and on Metal, whose pass has eight rows, the ninth does from the start; each says what it says in steps, near ties on CUDA and Vulkan aside", timeout = 60)]
def test_qwen35_nine_draft(t : T?) {
    with_drafting(t, LlmSettings(ctx = 256l, streams = 9l)) $(var m; words) {
        var inscope prompts <- [for (i in range(9)); encode(words, [STORY, CODE, DAYS][i % 3])]
        var inscope lens <- [for (i in range64(9l)); 40l - 3l * i]
        var inscope a_call <- [for (_ in lens); 16l]
        var inscope said <- together_as_steps(t, m, prompts, lens, a_call, "nine that draft")
        t |> success(said[3].drafted > 0l, "the fourth ends while three go on: {[for (own in said); own.drafted]}")
        t |> equal(said[8].drafted > 0l, m->info().home == "metal", "the ninth: {said[8].drafted}")
    }
}

[test(description = "of nineteen streams that all may draft the three past a card's sixteen draft together while those take a step, and each says what it says in steps", timeout = 60)]
def test_qwen35_nineteen_draft(t : T?) {
    with_drafting(t, LlmSettings(ctx = 256l, streams = 19l)) $(var m; words) {
        var inscope prompts <- [for (i in range(19)); encode(words, [STORY, CODE, DAYS][i % 3])]
        var inscope lens <- [for (_ in prompts); 20l]
        var inscope a_call <- [for (_ in lens); 16l]
        var inscope said <- together_as_steps(t, m, prompts, lens, a_call, "nineteen that draft")
        t |> equal([for (own in said); own.drafted > 0l], [for (i in range(19)); i >= 16], "who drafts")
    }
}

[test(description = "a conversation that went on in rounds is taken up by its next turn, by a stream that shares its opening while it runs, and from the extra cache, and says what it says fresh, near ties on Vulkan aside where it was copied while it ran", timeout = 60)]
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
        if (m->info().home == "vulkan") {
            as_steps_say(t, m, other, said_other.toks, want_other.toks, "over a copied opening")
        } else {
            t |> equal(said_other.toks, want_other.toks, "over a copied opening")
        }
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

//! what one conversation takes in a file of this home: nothing where a home keeps no such files
def private cut_of(var m : LlmModel?) : ContextCut {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return unsafe(reinterpret<Qwen35Metal?>(m))->context_cut() if (m->info().home == "metal")
    }
    static_if (typeinfo builtin_module_exists(cuda)) {
        return unsafe(reinterpret<Qwen35Cuda?>(m))->context_cut() if (m->info().home == "cuda")
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return unsafe(reinterpret<Qwen35Vulkan?>(m))->context_cut() if (m->info().home == "vulkan")
    }
    return ContextCut()
}

def private keeps_context_files(var m : LlmModel?) : bool => cut_of(m).planes != 0l

def private bytes_of(path : string) : array<uint8> {
    var bytes <- [for (_ in range64(int64(stat(path).size))); 0u8]
    fopen(path, "rb") $(f) {
        long_fread(f, bytes)
    }
    return <- bytes
}

[test(description = "a conversation saved right after a round comes back with every token that round kept, and goes on as if read afresh", timeout = 60)]
def test_qwen35_rounds_saved(t : T?) {
    var err = ""
    let dir = create_temp_directory("qwen35_rounds_saved", err)
    let path = path_join(dir, "a.ctx")
    let later = path_join(dir, "b.ctx")
    with_drafting(t, LlmSettings(ctx = 1024l, streams = 2l)) $(var m; words) {
        return if (!keeps_context_files(m))
        var inscope turn <- encode(words, STORY)
        m->cache_clear()
        opens(m, 1l, turn)
        var inscope said <- says(m, 1l, -1l, 30l, 16l)
        t |> success(said.accepted > 0l)
        m->end(1l, StreamEnd(keep = true, head = "tale"))
        var inscope saved <- m->context_save(path)
        t |> equal(saved.why, "")
        opens(m, 3l, [for (i in range64(300l)); 1000l + i % 50l])       // a pass of another's folds in what a round leaves owed
        var inscope again <- m->context_save(later)
        t |> equal(again.why, "")
        t |> success(sequence_equal(bytes_of(path), bytes_of(later)), "the file is the same as once another stream was read")
        m->end(3l, StreamEnd())
        m->cache_clear()
        var inscope back <- m->context_restore(path)
        t |> equal(back.why, "")
        turn |> push_from(said.toks)
        let fed = long_length(turn) - 1l
        turn |> push_from(encode(words, " Nobody knew why the road stopped", false))
        t |> equal(opens(m, 2l, turn), fed, "all that was fed")
        var inscope on <- says(m, 2l, -1l, 40l, 16l)
        m->end(2l, StreamEnd())
        var inscope want <- alone(m, turn, 40l, 1l)
        t |> equal(on.toks, want.toks)
    }
    rmdir_rec(dir)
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

// ===== a block drafter in place of the head =====

let private OVER_AND_OVER = "ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha"

//! `blk` with a made block drafter beside `name`: of shape `s`, `s.dim` and `s.vocab` the model's own, going by the model's layer `back` ahead of its last; the other layer it reads is to be ignored: layer 6, or the last where `back` > 0
def private with_made_drafter(t : T?; name : string; s : DflashShape; wrong : MadeWrong; back : int64; hashed : bool; asked : LlmSettings; blk : block<(var m : LlmModel?; words : ModelText; trunk, drafter : string) : void>) {
    let trunk = path_join(MODELS, name)
    let homes <- homes_here()
    if (empty(homes)) {
        t |> skip("a box with no home that runs a block drafter")
        return
    }
    if (!stat(trunk).is_valid) {
        t |> skip("needs {name} in {MODELS}")
        return
    }
    var inscope f <- open_qwen35(trunk, false)
    t |> equal(f.why, "")
    var err = ""
    let dir_ = create_temp_directory("block_drafter", err)
    t |> equal(err, "")
    let path = path_join(dir_, "made.gguf")
    var shape = s
    shape.dim = f.shape.dim
    shape.vocab = f.shape.vocab
    var inscope norm <- f32_values(f.weights, f.out_norm)
    if (hashed) {
        norm |> clear()
    }
    let last = f.shape.layers - 1l
    let by_last = back == 0l
    write_dflash(t, path, shape, by_last ? [6l, last] : [last - back, last], norm, wrong, by_last ? 1l : 0l)
    for (home in homes) {
        var how := asked
        how.home = home
        how.extra_host &&= home != "metal"
        how.drafter = path
        with_model(t, trunk, how) $(var m; words) {
            invoke(blk, m, words, trunk, path)
        }
    }
    rmdir_rec(dir_)
}

//! `blk` with a drafter of tokens said over and over, for a model with no drafting head and for one whose own head it takes the place of
def private with_block_drafter(t : T?; asked : LlmSettings; blk : block<(var m : LlmModel?; words : ModelText) : void>) {
    for (name, back in [HEADLESS, DRAFTING], [0l, 1l]) {
        var how := asked
        how.must_draft = asked.drafts != 0l
        with_made_drafter(t, name, made_shape(1024l, 0l), MadeWrong(), back, false, how) $(var m; words; _trunk, _drafter) {
            invoke(blk, m, words)
        }
    }
}

[test(description = "a stream a block drafter drafts for says what it says with none, greedy, drawn and under a penalty, over a window of keys that goes round, up to the end of its context", timeout = 60)]
def test_qwen35_blocks_say_the_same(t : T?) {
    with_block_drafter(t, LlmSettings(ctx = 700l, streams = 2l)) $(var m; words) {
        t |> success(m->info().speculates)
        for (text, stand in [OVER_AND_OVER, STORY, DAYS], [100l, 0l, 0l]) {
            both_say(t, m, words, encode(words, text), 150l, SamplingParams(), "greedy", 1l, 8l, stand)      // CODE has two tokens near a tie
        }
        for (how in [SamplingParams(temp = 0.5), SamplingParams(temp = 0.7, min_p = 0.05, presence_penalty = 0.01)]) {
            for (text in SURE) {
                both_say(t, m, words, encode(words, text), 40l, how, "drawn", 1l, 8l, 0l)
            }
        }
        var inscope tale <- encode(words, STORY)
        var inscope over <- encode(words, OVER_AND_OVER)
        for (n in [1l, 500l]) {
            var inscope prompt <- [for (i in range64(n)); tale[i % long_length(tale)]]
            prompt |> push_from(over)
            var inscope plain <- alone(m, prompt, 250l, 1l)
            var inscope rounds <- alone(m, prompt, 250l, 16l)
            t |> equal(rounds.toks, plain.toks, "past {n} tokens")
            t |> equal(rounds.why, plain.why)
            t |> equal(long_length(rounds.toks), min(250l, m->info().ctx - long_length(prompt) + 1l))
            t |> success(rounds.accepted > 40l, "past {n} tokens: {rounds.accepted} of {rounds.drafted} accepted")
        }
    }
}

[test(description = "with the cache as q8_0, tq4 or nvfp4 the file's own head and a block drafter have drafts stand, and the replies are what steps say, near ties aside", timeout = 120)]
def test_qwen35_drafts_in_cache_formats(t : T?) {
    for (kv in [KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4]) {
        with_drafting(t, LlmSettings(ctx = 1024l, streams = 2l, kv = kv)) $(var m; words) {
            t |> success(starts_with(m->stats().kept, "{kv} rows"), "{m->stats().kept}")
            for (text in [STORY, DAYS]) {
                both_say(t, m, words, encode(words, text), 60l, SamplingParams(), "{kv}")
            }
        }
        with_block_drafter(t, LlmSettings(ctx = 700l, streams = 2l, kv = kv)) $(var m; words) {
            both_say(t, m, words, encode(words, OVER_AND_OVER), 100l, SamplingParams(), "{kv}", 1l, 8l, 60l)
        }
    }
}

[test(description = "with the cache as q8_0, tq4 or nvfp4 a stream goes on in rounds past eight thousand tokens, where another attention reads them, as steps say, near ties aside", timeout = 240)]
def test_qwen35_rounds_far_in_cache_formats(t : T?) {
    for (kv in [KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4]) {
        with_drafting(t, LlmSettings(ctx = 8600l, streams = 2l, kv = kv)) $(var m; words) {
            var inscope tale <- encode(words, STORY)
            var inscope prompt <- [for (i in range64(m->info().ctx - 60l)); tale[i % long_length(tale)]]
            both_say(t, m, words, prompt, 60l, SamplingParams(), "{kv}, far")
        }
    }
}

[test(description = "streams read in one window go on through a block drafter one after another and in steps together, each as it does alone", timeout = 60)]
def test_qwen35_blocks_and_neighbours(t : T?) {
    with_block_drafter(t, LlmSettings(ctx = 512l, streams = 4l)) $(var m; words) {
        var inscope prompts <- [for (text in [STORY, OVER_AND_OVER, DAYS, "SELECT"]); encode(words, text)]      // the last goes on with no two tokens near a tie
        prompts[3] |> resize(1)
        var inscope want <- [for (prompt in prompts); alone(m, prompt, 60l, 1l)]
        opens_all(m, prompts)
        var inscope said : array<array<int64>>
        said |> resize(length(prompts))
        var stood = 0l
        for (turn in range(3)) {
            for (own, i in said, count()) {
                var inscope on <- says(m, int64(i), turn == 0 ? -1l : own |> back(), 12l, 16l)
                own |> push_from(on.toks)
                stood += i == 1 ? on.accepted : 0l
            }
            var inscope asks <- [for (own, i in said, count()); DecodeAsk(id = int64(i), feed = own |> back())]
            var inscope answers : array<DecodeAnswer>
            for (_ in range(5)) {
                m->decode(asks, answers)
                for (ask, ans, own in asks, answers, said) {
                    own |> push_from(ans.toks)
                    ask.feed = ans.toks |> back()
                }
            }
        }
        ends_all(m, prompts)
        for (own, alone_, i in said, want, count()) {
            t |> equal(own, [for (x, _i in alone_.toks, range64(long_length(own))); x], "stream {i}")
        }
        t |> success(stood >= 24l, "{stood} drafts of the second stood")
    }
}

[test(description = "two to four streams asked together for more than a token each all get blocks drafted, one that is asked for a token beside them does not, and they say what they say in steps, near ties on CUDA and Vulkan aside; the drafts stand as they do alone", timeout = 60)]
def test_qwen35_blocks_together(t : T?) {
    with_block_drafter(t, LlmSettings(ctx = 512l, streams = 4l)) $(var m; words) {
        var inscope prompts <- [for (text in [OVER_AND_OVER, STORY, DAYS, "SELECT"]); encode(words, text)]
        prompts[3] |> resize(1)
        let long = [40l, 31l, 40l, 25l]
        var inscope lone <- [for (prompt, len in prompts, long); alone(m, prompt, len, 16l)]
        var sums : Stood
        for (streams in range(2, 5)) {
            let stood = sums.stood
            var inscope some <- [for (i in range(streams)); clone_to_move(prompts[i])]
            for (single in [-1, 1]) {
                var inscope a_call <- [for (i in range(streams)); i == single ? 1l : 16l]
                var inscope lens <- [for (i in range(streams)); long[i]]
                var inscope said <- together_as_steps(t, m, some, lens, a_call, "stream {single} takes steps")
                count_stood(t, sums, said, lone, a_call, "{streams} streams, {single} in steps")
            }
            t |> success(sums.stood > stood, "some drafts stand in rounds of {streams}")
        }
        stood_as_alone(t, sums, m->info().home)
    }
}

[test(description = "a block drafter with weights of a format that takes eight rows at a time is served to four streams, on Metal in rounds of eight rows and a block at a time", timeout = 60)]
def test_qwen35_blocks_in_eights(t : T?) {
    let narrow = MadeWrong(in_q4 = "blk.0.attn_k.weight")
    with_made_drafter(t, HEADLESS, made_shape(1024l, 0l), narrow, 0l, false, LlmSettings(ctx = 512l, streams = 4l, must_draft = true)) $(var m; words; _trunk, _drafter) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (m->info().home == "metal") {
                let own = unsafe(reinterpret<Qwen35Metal?>(m))
                t |> equal([own.pass_rows, own.block_drafter.blocks], [8l, 1l], "rows of a round, blocks at once")
            }
        }
        var inscope prompts <- [for (text in [OVER_AND_OVER, STORY, DAYS, OVER_AND_OVER]); encode(words, text)]
        let a_call <- [16l, 16l, 16l, 16l]
        var inscope said <- together_as_steps(t, m, prompts, [40l, 31l, 40l, 25l], a_call, "all draft")
        t |> success(said[0].accepted > 0l, "{said[0].accepted} of {said[0].drafted} accepted")
    }
}

[test(description = "on CUDA, where a format has no kernel for a step of 32 rows, a block drafter drafts for two streams and not for three, and the file's head for four and not for five; all say what they say in steps", timeout = 60)]
def test_qwen35_drafts_in_narrow_steps(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        let narrow = $(var m : LlmModel?; words : ModelText; most : int) {
            return if (m->info().home != "cuda")
            var own = unsafe(reinterpret<Qwen35Cuda?>(m))
            t |> success(own.wide_steps, "every format of the file has such a kernel")
            own.wide_steps = false
            who_drafts(t, m, words, [most, most + 1], most)
            own.wide_steps = true
        }
        with_block_drafter(t, LlmSettings(ctx = 256l, streams = 4l)) $(var m; words) {
            invoke(narrow, m, words, 2)
        }
        with_drafting(t, LlmSettings(ctx = 256l, streams = 5l)) $(var m; words) {
            invoke(narrow, m, words, 4)
        }
    }
}

[test(description = "on CUDA a decode pass has room for 32 rows where several streams may draft, and for 16 where one does or nothing is drafted", timeout = 60)]
def test_qwen35_cuda_pass_room(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (!cud_init()) {
            t |> skip("no CUDA card")
            return
        }
        for (streams, drafts, rows, pieces in [4l, 1l, 4l], [-1l, -1l, 0l], [32l, 16l, 16l], [2048l, 512l, 128l]) {
            with_model(t, path_join(MODELS, DRAFTING), LlmSettings(home = "cuda", ctx = 256l, streams = streams, drafts = drafts)) $(var m; _words) {
                let own = unsafe(reinterpret<Qwen35Cuda?>(m))
                t |> equal([own.pass_rows, own.pass_pieces], [rows, pieces], "{streams} streams, {drafts == 0l ? "no drafts" : "drafts"}")
            }
        }
    } else {
        t |> skip("built without CUDA")
    }
}

//! a stretch of a Vulkan card's memory, once it is done with everything sent
def private card_words(from : RailBuf) : array<uint> {
    var words : array<uint>
    words |> resize(from.bytes / 4l)
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let host = make_host_buf(from.bytes, false, true)
        cmd_one_shot() $(raw : VkCommandBuffer; var _h : VkHaz) {
            cmd_full_barrier(raw)
            cmd_copy_range(raw, from.dev, from.off, host.buf, 0l, from.bytes)
        }
        host_buf_read(host, unsafe(addr<void?>(words[0])), from.bytes)
        destroy_host_buf(host)
    }
    return <- words
}

//! ... and of an NVIDIA card's, `n` values of it
def private cuda_values(from : uint64; n : int64; elem : auto(TT)) : array<TT -const> {
    var words : array<TT -const>
    words |> resize(n)
    static_if (typeinfo builtin_module_exists(cuda)) {
        cud_bind()
        verify(cuda_memcpy_dtoh(unsafe(addr<void?>(words[0])), from, uint64(n * int64(typeinfo sizeof(elem))), g_cud.stream) && cud_sync(), "the card's memory did not reach the host")
    }
    return <- words
}

//! the half floats two of which are in each of `words`
def private halves_in(words : array<uint>) : array<float> => <- [for (i in range64(2l * long_length(words))); f16_to_f32((words[i / 2l] >> uint(i % 2l * 16l)) & 0xffffu)]

let private GOES_ON = ["the first state", "the rows ahead of it", "the last state", "the rows ahead of the last", "the last row"]

//! what a stream on a card, or its checkpoint after `at` tokens, goes on from: the states of its first deltanet and its last, the rows ahead of
//! their next convolutions, and the model's last row
def private goes_on_from(m : LlmModel?; id : int64; at : int64 = -1l) : array<array<float>> {
    var all : array<array<float>>
    var save = -1l
    for (c, i in slot_of(m, id).saves, range64(long_length(slot_of(m, id).saves))) {
        save = c.at == at ? i : save
    }
    verify(at < 0l || save >= 0l, "no checkpoint there")
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (m->info().home == "metal") {
            var own = unsafe(reinterpret<Qwen35Metal?>(m))
            land(own.gpu.sent)
            let base = own->state_of(held(own.book, id), save)
            let state = state_floats(own.shape)
            let ahead = history_floats(own.shape)
            all |> reserve(5)
            unsafe {
                let halves = reinterpret<uint16 const?>(host_at(MetalSpan(buf = own.arena, off = base)))
                let floats = reinterpret<float const?>(host_at(MetalSpan(buf = own.arena, off = base + own.sizes.matrices)))
                let last = reinterpret<float const?>(host_at(MetalSpan(buf = own.arena, off = base + own.sizes.carry)))
                for (nth in [0l, layers_of(own.file, true) - 1l]) {
                    all |> emplace([for (i in range64(nth * state, (nth + 1l) * state)); f16_to_f32(uint(halves[i]))])
                    all |> emplace([for (i in range64(nth * ahead, (nth + 1l) * ahead)); floats[i]])
                }
                all |> emplace([for (i in range64(own.shape.dim)); last[i]])
            }
            return <- all
        }
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (m->info().home == "vulkan") {
            let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
            let slot = held(own.book, id)
            let place = state_place(own.plan, slot, save)
            let bytes = int64(layer_state_bytes(own.shape))
            let ahead = history_floats(own.shape) * 4l
            all |> reserve(5)
            for (nth in [0l, layers_of(own.file, true) - 1l]) {
                let states = own->state_at(place)
                all |> emplace(halves_in(card_words(RailBuf(dev = states.dev, bytes = bytes, off = states.off + nth * bytes))))
                let rows = RailBuf(dev = own.floats, bytes = ahead, off = int64(history_float(own.shape, own.file, place, nth, own.image[place])) * 4l)
                all |> emplace([for (w in card_words(rows)); uint_bits_to_float(w)])
            }
            let r = save < 0l ? find_index(own.owed, slot) : -1     // a step leaves its rows in the scratch until they are read
            all |> emplace([for (w in card_words(r >= 0 ? own->row_last(int64(r)) : own->last_at(place))); uint_bits_to_float(w)])
            return <- all
        }
    }
    static_if (typeinfo builtin_module_exists(cuda)) {
        let own = unsafe(reinterpret<Qwen35Cuda?>(m))
        all |> reserve(5)
        let place = state_place(own.plan, held(own.book, id), save)
        let ahead = history_floats(own.shape)
        for (nth in [0l, layers_of(own.file, true) - 1l]) {
            var inscope halves <- cuda_values(own->state_at(place, nth), int64(layer_state_bytes(own.shape) / 2ul), type<uint16>)
            all |> emplace([for (h in halves); f16_to_f32(uint(h))])
            let rows = history_float(own.shape, own.file, place, nth, own.image[place])
            all |> emplace(cuda_values(own.floats + uint64(rows) * 4ul, ahead, type<float>))
        }
        all |> emplace(cuda_values(own->last_at(place), own.shape.dim, type<float>))
    }
    return <- all
}

//! how far `a` is from `b`, as a part of `b`'s length
def private apart(a, b : array<float>) : float {
    var off, whole = 0.0lf
    for (x, y in a, b) {
        off += double(x - y) * double(x - y)
        whole += double(y) * double(y)
    }
    return float(sqrt(off / whole))
}

//! the first `rows` rows of stream `id`'s ring, a made drafter's one layer: keys, then values
def private ring_rows(var m : LlmModel?; id, rows : int64) : array<uint> {
    var all : array<uint>
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (m->info().home == "metal") {
            var own = unsafe(reinterpret<Qwen35Metal?>(m))
            land(own.gpu.sent)
            let ring = own.ring_of(held(own.book, id))
            let words = rows * kv_dim(own.block_drafter.shape) / 2l
            for (at in [0ul, own.block_drafter.ring_half()]) {
                let from = unsafe(reinterpret<uint const?>(host_at(ring + at)))
                all |> push_from([for (i in range64(words)); unsafe(from[i])])
            }
        }
    }
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (m->info().home == "cuda") {
            let own = unsafe(reinterpret<Qwen35Cuda?>(m))
            let d = own.block_drafter
            for (at in [0ul, d->layer_bytes()]) {
                all |> push_from(cuda_values(d->keys_at(held(own.book, id), 0l) + at, rows * kv_dim(d.shape) / 2l, type<uint>))
            }
        }
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (m->info().home == "vulkan") {
            let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
            let d = own.block_drafter
            for (ring in [d.keys, d.values]) {
                all |> push_from(card_words(RailBuf(dev = ring, bytes = rows * kv_dim(d.shape) * 2l, off = held(own.book, id) * d->ring_numbers() * 2l)))
            }
        }
    }
    return <- all
}

def private extra_in_main_memory(m : LlmModel?) : bool {
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (m->info().home == "cuda") {
            let own = unsafe(reinterpret<Qwen35Cuda?>(m))
            return own.extra != 0ul && own.extra_mem.host != null && own.extra == own.extra_mem.dev
        }
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (m->info().home == "vulkan") {
            let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
            var inscope bufs := own.extra_kv
            bufs |> push_from(own.extra_kept)
            return !empty(own.extra_kept) && !any(bufs) $(buf) => !key_exists(own.k.own.host_mem, buf)
        }
    }
    return false
}

[test(description = "a conversation a block drafter drafted for is taken up by its next turn and by a stream that shares its opening with the drafts standing as before, and from the extra cache, in main memory where the home keeps one there, which keeps the drafter's rows too, with the same words", timeout = 60)]
def test_qwen35_blocks_and_the_cache(t : T?) {
    with_block_drafter(t, LlmSettings(ctx = 700l, streams = 2l, extra_tokens = 1400l, extra_host = true)) $(var m; words) {
        t |> success(m->info().home == "metal" || extra_in_main_memory(m), "{m->info().home}: the extra cache is off the card")
        var inscope opening <- encode(words, OVER_AND_OVER)
        let common = long_length(opening)
        var inscope want <- alone(m, opening, 80l, 1l)
        m->cache_clear()
        opens(m, 1l, opening, SamplingParams(), common - 2l)
        var inscope said <- says(m, 1l, -1l, 40l, 16l)
        t |> equal(opens(m, 2l, opening), common - 2l, "the shared rows")
        t |> equal(ring_rows(m, 1l, common - 2l), ring_rows(m, 2l, common - 2l), "the drafter's rows of them")
        var inscope other <- says(m, 2l, -1l, 40l, 16l)
        t |> success(other.accepted >= 30l, "over a copied opening: {other.accepted} of {other.drafted} accepted")
        var inscope rest <- says(m, 1l, said.toks |> back(), 40l, 16l)
        said.toks |> push_from(rest.toks)
        t |> equal(said.toks, want.toks, "the stream it was copied off")
        m->end(1l, StreamEnd(keep = true, head = "first"))
        m->end(2l, StreamEnd())
        var inscope turn := opening
        turn |> push_from(want.toks)
        let fed = long_length(turn) - 1l
        t |> equal(opens(m, 3l, turn), fed)
        var inscope on <- says(m, 3l, -1l, 40l, 16l)
        t |> success(on.accepted >= 30l, "the next turn: {on.accepted} of {on.drafted} accepted")
        turn |> push_from(on.toks)
        var inscope ring <- ring_rows(m, 3l, long_length(turn) - 1l)
        m->end(3l, StreamEnd(keep = true, head = "turn"))
        for (id in [4l, 5l]) {      // longer than the conversation: a row left over from one of these would lie at a position the conversation has too
            opens(m, id, [for (i in range64(long_length(turn) + 60l)); 1000l + id * 100l + i % 50l])
        }
        for (id in [4l, 5l]) {
            m->end(id, StreamEnd())
        }
        let far = m->cached_len(turn)
        t |> equal(far, long_length(turn) - 1l, "out there with all that was fed")
        t |> equal(opens(m, 6l, turn), far)
        t |> equal(rows_seen(m, 6l), far + 1l, "the drafter has every row there was, and the one read since")
        t |> equal(ring_rows(m, 6l, far), ring, "... as they were")
        var inscope back_again <- says(m, 6l, -1l, 40l, 16l)
        m->end(6l, StreamEnd())
        var inscope want_back <- alone(m, turn, 40l, 1l)
        t |> equal(back_again.toks, want_back.toks, "back from the extra cache")
        t |> success(back_again.accepted >= 20l, "{back_again.accepted} of {back_again.drafted} accepted")
    }
}

[test(description = "a conversation a block drafter drafted for, shorter than the drafter's window and longer, comes back from a file with the drafter's rows: its next turn drafts and says what it does in place", timeout = 120)]
def test_qwen35_blocks_saved(t : T?) {
    var err = ""
    let dir = create_temp_directory("qwen35_drafts_saved", err)
    let path = path_join(dir, "a.ctx")
    with_block_drafter(t, LlmSettings(ctx = 700l, streams = 2l)) $(var m; words) {
        return if (!keeps_context_files(m))
        let over <- encode(words, OVER_AND_OVER)
        for (rows in [long_length(over), 400l]) {
            m->cache_clear()
            comes_back(t, m, [for (i in range64(rows)); over[i % long_length(over)]], path)
        }
    }
    rmdir_rec(dir)
}

//! a turn on `prompt`, drafted for in blocks and saved to `path`: the next one in place, and off the file
def private comes_back(t : T?; var m : LlmModel?; prompt : array<int64>; path : string) {
    var inscope turn := prompt
    opens(m, 1l, turn)
    var inscope said <- says(m, 1l, -1l, 40l, 16l)
    m->end(1l, StreamEnd(keep = true, head = "first"))
    turn |> push_from(said.toks)
    var inscope saved <- m->context_save(path)
    t |> equal(saved.why, "")
    var inscope replies : array<array<int64>>
    replies |> reserve(2)
    for (from_file in [false, true]) {
        if (from_file) {
            m->cache_clear()
            for (id in [4l, 5l]) {      // the slots' rings get rows of others
                opens(m, id, [for (i in range64(300l)); 1000l + id * 100l + i % 50l])
            }
            for (id in [4l, 5l]) {
                m->end(id, StreamEnd())
            }
            var inscope back <- m->context_restore(path)
            t |> equal(back.why, "")
        }
        let fed = opens(m, 2l, turn)
        t |> equal(fed, long_length(turn) - 1l)
        t |> equal(rows_seen(m, 2l), min(fed, 256l) + 1l, "the drafter has every row its window reaches, and the one read since")
        var inscope on <- says(m, 2l, -1l, 40l, 16l)
        t |> success(on.accepted >= 30l, "{on.accepted} of {on.drafted} accepted")
        replies |> emplace(on.toks)
        m->end(2l, StreamEnd())
    }
    t |> equal(replies[1], replies[0], "in place, and from the file")
}

[test(description = "a conversation that ends on a round some of whose block was turned down is saved, and comes back with as many of the drafter's rows as it has tokens", timeout = 90)]
def test_qwen35_blocks_saved_past_a_refusal(t : T?) {
    var err = ""
    let dir = create_temp_directory("qwen35_refusal_saved", err)
    let path = path_join(dir, "a.ctx")
    with_block_drafter(t, LlmSettings(ctx = 700l, streams = 1l)) $(var m; words) {
        return if (!keeps_context_files(m))
        let prompt <- encode(words, STORY)
        var past = 0
        var refused = 0l
        for (n in range64(2l, 10l)) {
            m->cache_clear()
            opens(m, 1l, prompt)
            var inscope said <- says(m, 1l, -1l, n, 16l)
            let fed = long_length(prompt) + long_length(said.toks) - 1l
            past += rows_seen(m, 1l) > fed ? 1 : 0
            refused += said.drafted - said.accepted
            m->end(1l, StreamEnd(keep = true, head = "tale"))
            var inscope saved <- m->context_save(path)
            t |> equal(saved.why, "")
            m->cache_clear()
            var inscope back <- m->context_restore(path)
            t |> equal(back.why, "", "after {n} tokens")
            t |> equal(back.tokens, fed)
            var inscope turn := prompt
            turn |> push_from(said.toks)
            t |> equal(opens(m, 2l, turn), fed)
            t |> equal(rows_seen(m, 2l), fed + 1l, "the drafter's rows after {n} tokens: those saved, and the one read since")
            m->end(2l, StreamEnd())
        }
        t |> success(refused > 0l, "drafts that were turned down: {refused}")
        t |> equal(past > 0, m->info().home == "metal", "{past} of them ended with rows of refused drafts: the others' drafter is given the rows that stand alone")
    }
    rmdir_rec(dir)
}

[test(description = "the file of a conversation is the same whatever another one left in its slot, with a block drafter and with the file's own head: nothing of that one is in it", timeout = 60)]
def test_qwen35_blocks_saved_alone(t : T?) {
    var err = ""
    let dir = create_temp_directory("qwen35_alone_saved", err)
    with_block_drafter(t, LlmSettings(ctx = 700l, streams = 1l)) $(var m; words) {
        saved_alone(t, m, encode(words, OVER_AND_OVER), dir)
    }
    with_drafting(t, LlmSettings(ctx = 700l, streams = 1l)) $(var m; words) {
        saved_alone(t, m, encode(words, OVER_AND_OVER), dir)
    }
    rmdir_rec(dir)
}

def private saved_alone(t : T?; var m : LlmModel?; prompt : array<int64>; dir : string) {
    return if (!keeps_context_files(m))
    for (name in ["fresh", "behind"]) {
        if (name == "behind") {
            m->cache_clear()
            opens(m, 2l, [for (i in range64(600l)); 1000l + i % 50l])
            says(m, 2l, -1l, 20l, 16l)
            m->end(2l, StreamEnd())
            m->cache_clear()
        }
        opens(m, 1l, prompt)        // no reply: its rounds are as long as the drafts of the one before stood, and their sums round otherwise
        m->end(1l, StreamEnd(keep = true, head = "short"))
        var inscope saved <- m->context_save(path_join(dir, name))
        t |> equal(saved.why, "")
        m->cache_clear()
    }
    var inscope fresh <- bytes_of(path_join(dir, "fresh"))
    var inscope behind <- bytes_of(path_join(dir, "behind"))
    t |> equal(long_length(fresh), long_length(behind))
    var other = 0l
    for (a, b in fresh, behind) {
        other += a != b ? 1l : 0l
    }
    t |> equal(other, 0l, "bytes that differ, of {long_length(fresh)}")
}

[test(description = "a conversation whose rounds another stream shared is saved with zeros where the drafting head's rows of its last token would lie, and with rows of its own ahead of them", timeout = 60)]
def test_qwen35_rounds_saved_alone(t : T?) {
    var err = ""
    let dir = create_temp_directory("qwen35_rounds_alone", err)
    let path = path_join(dir, "a.ctx")
    with_drafting(t, LlmSettings(ctx = 1024l, streams = 2l)) $(var m; words) {
        return if (!keeps_context_files(m))
        var inscope prompts <- [encode(words, OVER_AND_OVER), encode(words, STORY)]
        opens_all(m, prompts)
        var inscope asks <- [for (id in range64(2l)); DecodeAsk(id = id, feed = -1l, max_tokens = 16l)]
        var inscope answers : array<DecodeAnswer>
        var drafted = 0l
        for (_ in range(4)) {
            m->decode(asks, answers)
            for (ask, answer in asks, answers) {
                ask.feed = answer.toks |> back()
                drafted += answer.drafted
            }
        }
        t |> success(drafted > 0l, "{drafted} drafts")
        m->end(0l, StreamEnd(keep = true, head = "first"))
        var inscope saved <- m->context_save(path)
        t |> equal(saved.why, "")
        m->end(1l, StreamEnd())
        let cut = cut_of(m)
        fopen(path, "rb") $(f) {
            var inscope kept : KeptContext
            t |> equal(read_context_header(f, path, cut, 1024l, 1l << 40l, kept), "")
            let rows = long_length(kept.rows)
            var inscope planes <- [for (_ in range64(cut.planes * rows * cut.row_bytes)); 0u8]
            long_fread(f, planes)
            for (nth in [cut.planes / 2l - 1l, cut.planes - 1l]) {      // the head's keys lie last of the keys, its values last of the values
                let last = ((nth + 1l) * rows - 1l) * cut.row_bytes
                var here, ahead = 0l
                for (i in range64(cut.row_bytes)) {
                    here += planes[last + i] != 0u8 ? 1l : 0l
                    ahead += planes[last - cut.row_bytes + i] != 0u8 ? 1l : 0l
                }
                t |> equal(here, 0l, "plane {nth}: bytes that are not zero")
                t |> success(ahead > 0l, "plane {nth}: the row ahead is the conversation's")
            }
        }
        m->cache_clear()
    }
    rmdir_rec(dir)
}

//! the length of the span of rows the block drafter has for stream `id`
def private rows_seen(m : LlmModel?; id : int64) : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (m->info().home == "metal") {
            let own = unsafe(reinterpret<Qwen35Metal?>(m))
            let seen = own.block_drafter.seen[held(own.book, id)]
            return seen.to - seen.lo
        }
    }
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (m->info().home == "cuda") {
            let own = unsafe(reinterpret<Qwen35Cuda?>(m))
            let seen = own.block_drafter.seen[held(own.book, id)]
            return seen.to - seen.lo
        }
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (m->info().home == "vulkan") {
            let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
            let seen = own.block_drafter.seen[held(own.book, id)]
            return seen.to - seen.lo
        }
    }
    return -1l
}

[test(description = "a prompt read part of the way, none of it within a block drafter's reach yet, leaves the drafter none of the rows the slot had from another conversation; read to its end it leaves a window of its own", timeout = 60)]
def test_qwen35_blocks_cut_short(t : T?) {
    with_block_drafter(t, LlmSettings(ctx = 700l, streams = 1l)) $(var m; _words) {
        opens(m, 1l, [for (i in range64(400l)); 1000l + i % 50l])
        t |> equal(rows_seen(m, 1l), 256l, "the conversation before")
        m->end(1l, StreamEnd())
        var ask = StreamAsk(id = 2l, seed = 7)
        ask.prompt <- [for (i in range64(650l)); 2000l + i % 50l]
        t |> equal(m->begin(ask).cached, 0l)
        for (rows, seen in [300l, 350l], [0l, 256l]) {
            var inscope asks <- [PrefillAsk(id = 2l, rows = rows)]
            m->prefill(asks)
            t |> equal(rows_seen(m, 2l), seen, "{rows} more rows of a prompt of 650")
        }
        m->end(2l, StreamEnd())
    }
}

let private FLOATS_OUT = 0.01       //! the most kernels that multiply floats are off the same math in plain ones: a logit by this much, a row by this part of its length
let private BYTES_OUT = 0.1         //! ... and those that multiply rows of 8-bit values

//! `picks` are those of a walk over the card's own shortlist, `ids` with their logits, and its own narrowed rows; and these are the book's,
//! `want`, where it has any, but for `most`. The picks are not held to it: they swing on the last digits
def private by_its_own(t : T?; f : DflashFile; picks : array<int64>; want : DflashSays; most : float; ids : uint const?; vals, by : float const?; feed : int64) {
    let n = long_length(picks)
    let s & = unsafe(f.shape)
    unsafe {
        let logits = [for (i in range64(n * s.top)); vals[i]]
        let narrowed = [for (i in range64(n * s.rank)); by[i]]
        t |> equal(picks, walked(f, [for (i in range64(n * s.top)); int64(ids[i])], logits, narrowed, feed), "a walk over the card's own shortlist")
        for (x, y, id, i in want.vals, logits, want.ids, range64(long_length(want.ids))) {
            t |> success(abs(x - y) < most, "logit {i} of the shortlists: {y}, the book has {x}")
            let row = range64(i / s.top * s.top, (i / s.top + 1l) * s.top)
            if (x > want.vals[row.y - 1l] + 2.0 * most) {       // too far above the least of its shortlist to be crowded out
                t |> success(any([for (c in row); int64(ids[c])]) $(own) => own == id, "token {id} is on shortlist {i / s.top}")
            }
        }
        for (r in range64(long_length(want.narrowed) / s.rank)) {
            let row = range64(r * s.rank, (r + 1l) * s.rank)
            let off = apart([for (i in row); narrowed[i]], [for (i in row); want.narrowed[i]])
            t |> success(off < most, "row {r} in the selector's width is out by {off} of its length")
        }
    }
}

let private PAST = 5l         //! how far behind the first slot's rows the second's start in the test below

//! Two to four blocks of two slots, the second one's rows those of the first back to front, draft in one round what each does alone. `keeps`
//! takes the second slot's rows of the drafter's ring, `drafts` has a card draft and reads back each block's `lens` tokens
def private blocks_alike(t : T?; wide : array<float>; row, start, feed, n : int64;
                         keeps : block<(back : array<float>; at, rows : int64) : void>; drafts : block<(var team : array<Drafting>; lens : array<int64>) : array<array<uint>>>) {
    let rows = long_length(wide) / row
    var inscope back <- [for (i in range64(rows * row)); wide[(rows - 1l - i / row) * row + i % row]]
    invoke(keeps, back, start + PAST, rows)
    let asks = [for (i in range64(4l)); Drafting(slot = i % 2l, feed = feed + i, at = start + rows + i % 2l * PAST, n = n - i)]
    var inscope lone : array<array<uint>>
    for (blocks in [1, 1, 1, 1, 2, 3, 4]) {
        let nth = length(lone)
        var inscope team <- [for (i in range(blocks)); asks[blocks == 1 ? nth : i]]
        var inscope lens <- [for (g in team); g.n]
        var inscope said <- invoke(drafts, team, lens)
        if (blocks == 1) {
            lone |> emplace(said[0])
        } else {
            for (block_said, alone_said, i in said, lone, count()) {
                t |> equal(block_said, alone_said, "block {i} of {blocks} in a round, against itself alone")
            }
        }
    }
}

//! the first `rows` rows of `wide` kept for `slot` as a prompt's windows leave them, by a Vulkan card's own passes
def private windows_kept_vulkan(var m : LlmModel?; wide : array<float>; start, rows : int64; slot : int64 = 0l) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        var own = unsafe(reinterpret<Qwen35Vulkan?>(m))
        var d = own.block_drafter
        let row = wide_dim(d.file)
        for (at in range64((rows + WINDOW - 1l) / WINDOW)) {        // no pass reads more rows
            let from = at * WINDOW
            let run = own->run_of(min(rows - from, WINDOW))
            if (run.step || !d.halves) {
                let to = run.step ? d.step.wide.floats : d.window.wide.floats
                put_bytes(RailBuf(dev = to.dev, bytes = run.rows * row * 4l, off = to.off), unsafe(addr<uint8 const?>(wide[from * row])))
            } else {
                let stride = d.window.wide.half_stride
                var inscope halves <- [for (i in range64(run.rows * stride)); float16(i % stride < row ? wide[(from + i / stride) * row + i % stride] / 16.0 : 0.0)]
                let to = d.window.wide.half
                put_bytes(RailBuf(dev = to.dev, bytes = run.rows * stride * 2l, off = to.off), unsafe(addr<uint8 const?>(halves[0])))
            }
            vk_as(own.k.own) $ {
                own->open_cmd()
                var inscope read <- [DflashRows(slot = slot, rows = run.rows, pos = start + from)]
                d->keep(own.s, own.k, read, run)
                own->send_cmd(true)
            }
            own->await_card()
        }
    }
}

//! the odds of `n` drafts, which stand in `toks` past its `rows` tokens; each is checked to be over 0 and at most 1
def private odds_of(t : T?; toks : array<uint>; rows, n : int64) : float[int(STEP_ROWS)] {
    var sure : float[int(STEP_ROWS)]
    for (r in range64(n)) {
        sure[r] = uint_bits_to_float(toks[rows + r])
        t |> success(sure[r] > 0.0 && sure[r] <= 1.0, "draft {r}: odds of {sure[r]}")
    }
    return sure
}

//! what a Metal card drafts in one round, a block for each of `team`: its slot, the token fed, that one's position and how many are to follow it
def private team_drafts(var m : LlmModel?; team : array<int4>) : array<array<int64>> {
    var said : array<array<int64>>
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var own = unsafe(reinterpret<Qwen35Metal?>(m))
        var inscope asks <- [for (b, i in team, count());
            BlockAsk(slot = int64(b.x), ring = own.ring_of(int64(b.x)), feed = int64(b.y), pos = int64(b.z), n = int64(b.w), to = own.h.tok + uint64(i * 4) * 4ul)]
        own.enc = open_pass(own.gpu, own.k)
        own.block_drafter.draft(own.enc, asks, own.table_in, own.table_out)
        await_pass(own.gpu)
        let toks = unsafe(reinterpret<uint const?>(host_at(own.h.tok)))
        said <- [for (b, i in team, count()); [for (r in range(1, b.w + 1)); int64(unsafe(toks[i * 4 + r]))]]
    }
    return <- said
}

def private drafts_of(var m : LlmModel?; one : int4) : array<int64> {
    var inscope said <- team_drafts(m, [one])
    return clone_to_move(said[0])
}

//! the rows a Metal card's last pass over blocks left of its block `nth`, past every layer
def private block_rows(m : LlmModel?; nth : int64) : array<float> {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let d = unsafe(reinterpret<Qwen35Metal?>(m)).block_drafter
        let at = host_at(d->block_of(d.b.x, nth, d.shape.dim))
        return <- [for (i in range64(d.shape.rows * d.shape.dim)); unsafe(at[i])]
    } else {
        return <- array<float>()
    }
}

//! a Metal card's drafter keeps `wide` for a slot, the last `fed` rows of it out of a step and those before out of a window, the first at position `start`
def private read_metal(var m : LlmModel?; slot : int64; wide : array<float>; start, fed : int64) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var own = unsafe(reinterpret<Qwen35Metal?>(m))
        var d = own.block_drafter
        let row = wide_dim(d.file)
        let rows = long_length(wide) / row - fed
        d.seen[slot] = DflashSeen(lo = start, to = start)
        unsafe {
            var halves = reinterpret<float16?>(host_at(d.window.wide.half))
            for (i in range64(rows * row)) {
                halves[i] = float16(wide[i])
            }
            memcpy(host_at(d.step.wide.f32), addr(wide[rows * row]), fed * row * 4l)
        }
        d.rope_into(0l, start, rows, false)
        own.enc = open_pass(own.gpu, own.k)
        var inscope read <- [DflashRun(ring = own.ring_of(slot), rows = rows, pos = start)]
        d.keep_window(own.enc, read)
        d.next_turn()
        for (r in range64(fed)) {
            d.rope_into(r, start + rows + r, 1l, true)
        }
        var inscope stepped <- [DflashRun(ring = own.ring_of(slot), rows = fed, pos = start + rows)]
        d.keep_step(own.enc, stepped, fed)
        d.next_turn()
        await_pass(own.gpu)
    }
}

//! ... and slot 1 the same rows back to front, `PAST` positions further on: two to four blocks of the two slots draft in one round what each does alone
def private drafts_behind_metal(t : T?; f : DflashFile; var m : LlmModel?; wide : array<float>; start, fed, feed, n : int64; want : DflashSays) : array<int64> {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let PAST = 5l
        let own = unsafe(reinterpret<Qwen35Metal?>(m))
        let d = own.block_drafter
        let row = wide_dim(d.file)
        let all = long_length(wide) / row
        t |> equal(d.blocks, f.shape.rank == 256l ? 4l : 1l, "the blocks that go through the layers at once: one where a plane is in Q4_0")
        read_metal(m, 0l, wide, start, fed)
        var inscope back <- [for (i in range64(all * row)); wide[(all - 1l - i / row) * row + i % row]]
        read_metal(m, 1l, back, start + PAST, fed)
        let asks = [for (i in range(2)); int4(i, int(feed) + i, int(start + all + int64(i) * PAST), 3 - i)]
        var inscope rows_alone : array<array<float>>
        rows_alone |> reserve(length(asks))
        var inscope lone_drafts : array<array<int64>>
        lone_drafts |> reserve(length(asks))
        for (one in asks) {
            lone_drafts |> emplace(drafts_of(m, one))
            rows_alone |> emplace(block_rows(m, 0l))
        }
        var inscope picks <- drafts_of(m, int4(0, int(feed), int(start + all), int(n)))
        unsafe {
            by_its_own(t, f, picks, want, FLOATS_OUT, reinterpret<uint const?>(host_at(d.b.ids)), reinterpret<float const?>(host_at(d.b.vals)), reinterpret<float const?>(host_at(d.b.narrowed)), feed)
        }
        for (blocks in range(2, int(own.pass_rows / 4l) + 1)) {
            var inscope said <- team_drafts(m, [for (i in range(blocks)); asks[i % 2]])
            for (block_said, i in said, count()) {
                t |> equal(block_said, lone_drafts[i % 2], "block {i} of {blocks} in a round, against itself alone")
                continue if (d.blocks == 1l)
                var inscope rows <- block_rows(m, int64(i))
                var apart = 0.0
                for (own_row, alone_row in rows, rows_alone[i % 2]) {
                    apart = max(apart, abs(own_row - alone_row))
                }
                t |> equal(apart, 0.0, "block {i} of {blocks} in a round, its rows against its own alone")
            }
        }
        return <- picks
    } else {
        return <- array<int64>()
    }
}

//! `rows` rows at `wide`, the first at position `start`, into the ring of slot `slot` of a CUDA model, a window at a time
def private windows_kept_cuda(var m : LlmModel?; wide : array<float>; start, rows, slot : int64) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        var own = unsafe(reinterpret<Qwen35Cuda?>(m))
        var d = own.block_drafter
        let row = wide_dim(d.file)
        for (at in range64((rows + WINDOW - 1l) / WINDOW)) {        // no pass reads more rows
            let from = at * WINDOW
            let run = window_rows(min(rows - from, WINDOW))
            if (mul_forms(own.k, d.join, run) == CudForms.half) {
                var inscope halves <- [for (i in range64(run.rows * row)); float16(wide[from * row + i] / 16.0)]
                cuda_memcpy_htod(d.window.wide.half, unsafe(addr<void?>(halves[0])), uint64(run.rows * row) * 2ul, own.s)
                cud_sync()
            } else {
                cuda_memcpy_htod(d.window.wide.floats, unsafe(addr<void?>(wide[from * row])), uint64(run.rows * row) * 4ul, own.s)
            }
            var inscope read <- [DflashRows(slot = slot, rows = run.rows, pos = start + from)]
            d->keep(own.s, own.k, read, run)
            own->await_card()
        }
    }
}

def private drafts_behind_cuda(t : T?; f : DflashFile; var m : LlmModel?; wide : array<float>; start, fed, feed, n : int64; want : DflashSays) : array<int64> {
    static_if (typeinfo builtin_module_exists(cuda)) {
        var own = unsafe(reinterpret<Qwen35Cuda?>(m))
        var d = own.block_drafter
        let row = wide_dim(d.file)
        let rows = long_length(wide) / row - fed
        cud_bind()
        d.seen[0] = DflashSeen(lo = start, to = start)
        windows_kept_cuda(m, wide, start, rows, 0l)
        cuda_memcpy_htod(d.step.wide.floats, unsafe(addr<void?>(wide[rows * row])), uint64(fed * row) * 4ul, own.s)
        var inscope stepped <- [DflashRows(rows = fed, pos = start + rows)]
        d->keep(own.s, own.k, stepped, step_rows(fed))
        var inscope team <- [Drafting(feed = feed, at = start + rows + fed, n = n)]
        own->draft_blocks(team)
        let scored = team[0].n
        var inscope toks <- cuda_values(d.b.picked, d.shape.rows + n, type<uint>)
        t |> equal(scored, drafts_to_score(odds_of(t, toks, d.shape.rows, n), n), "the drafts scored")
        var picks <- [for (r in range64(1l, n + 1l)); int64(toks[r])]
        var inscope ids <- cuda_values(d.b.ids, n * d.shape.top, type<uint>)
        var inscope vals <- cuda_values(d.b.vals, n * d.shape.top, type<float>)
        var inscope by <- cuda_values(d.b.narrowed, n * d.shape.rank, type<float>)
        unsafe {
            by_its_own(t, f, picks, want, BYTES_OUT, addr<uint const?>(ids[0]), addr<float const?>(vals[0]), addr<float const?>(by[0]), feed)
        }
        let most = d.blocks_a_pass
        for (blocks in [most, 2l]) {        // all of a round in one pass, then no more than two
            d.blocks_a_pass = blocks
            blocks_alike(t, wide, row, start, feed, n, $(back; at, blocks_rows) {
                d.seen[1] = DflashSeen(lo = at, to = at)
                windows_kept_cuda(m, back, at, blocks_rows, 1l)
            }, $(var some; lens) {
                own->draft_blocks(some)
                return <- [for (g, len in some, lens); [for (r in range64(len)); unsafe(own->guesses(g)[r + 1l])]]
            })
        }
        d.blocks_a_pass = most
        return <- picks
    } else {
        return <- array<int64>()
    }
}

def private drafts_behind_vulkan(t : T?; f : DflashFile; var m : LlmModel?; wide : array<float>; start, fed, feed, n : int64; want : DflashSays) : array<int64> {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        var own = unsafe(reinterpret<Qwen35Vulkan?>(m))
        var d = own.block_drafter
        let row = wide_dim(d.file)
        let rows = long_length(wide) / row - fed
        d.seen[0] = DflashSeen(lo = start, to = start)
        windows_kept_vulkan(m, wide, start, rows)
        let to = d.step.wide.floats
        put_bytes(RailBuf(dev = to.dev, bytes = fed * row * 4l, off = to.off), unsafe(addr<uint8 const?>(wide[rows * row])))
        var inscope stepped <- [DflashRows(rows = fed, pos = start + rows)]
        own->block_keeps(stepped, rows_of(stepped))
        var inscope team <- [Drafting(feed = feed, at = start + rows + fed, n = n)]
        own->draft_blocks(team)
        let scored = team[0].n
        let picked = d.b.picked
        var inscope toks <- card_words(RailBuf(dev = picked.dev, bytes = (d.shape.rows + n) * 4l, off = picked.off))
        t |> equal(scored, drafts_to_score(odds_of(t, toks, d.shape.rows, n), n), "the drafts scored")
        own.idle |> push_from(own.spent)        // the reading waited for them
        own.spent |> clear()
        var picks <- [for (r in range64(1l, n + 1l)); int64(toks[r])]
        var inscope ids <- card_words(RailBuf(dev = d.b.ids.dev, bytes = n * d.shape.top * 4l, off = d.b.ids.off))
        var inscope vals <- card_words(RailBuf(dev = d.b.vals.dev, bytes = n * d.shape.top * 4l, off = d.b.vals.off))
        var inscope by <- card_words(RailBuf(dev = d.b.narrowed.dev, bytes = n * d.shape.rank * 4l, off = d.b.narrowed.off))
        unsafe {
            by_its_own(t, f, picks, want, BYTES_OUT, addr<uint const?>(ids[0]), addr<float const?>(vals[0]), addr<float const?>(by[0]), feed)
        }
        blocks_alike(t, wide, row, start, feed, n, $(back; at, blocks_rows) {
            d.seen[1] = DflashSeen(lo = at, to = at)
            windows_kept_vulkan(m, back, at, blocks_rows, 1l)
        }, $(var some; lens) {
            own->draft_blocks(some)
            return <- [for (i, len in count(), lens); [for (r in range64(len)); own.guess[int64(i) * 2l * STEP_ROWS + r]]]
        })
        own.idle |> push_from(own.spent)        // the reading waited for them
        own.spent |> clear()
        return <- picks
    } else {
        return <- array<int64>()
    }
}

//! the tokens the driver drafts behind `feed` where it read `wide`, the last `fed` rows of it in a step and those before in a window, the first at position `start`
def private drafts_behind(t : T?; f : DflashFile; var m : LlmModel?; wide : array<float>; start, fed, feed, n : int64; want : DflashSays = DflashSays()) : array<int64> {
    let home = m->info().home
    return <- drafts_behind_metal(t, f, m, wide, start, fed, feed, n, want) if (home == "metal")
    return <- drafts_behind_cuda(t, f, m, wide, start, fed, feed, n, want) if (home == "cuda")
    return <- drafts_behind_vulkan(t, f, m, wide, start, fed, feed, n, want)
}

[test(description = "a block drafter with weights of every kind of its own drafts by the numbers the same math in plain floats has, a tenth off at the most: two layers with fewer K/V heads than heads, keys in several pieces and in one, a ring that goes round, a window past one share, and planes out of an image; blocks of several streams in one round are what each is alone, and on Metal weights in Q4_0 take one block at a time", timeout = 60)]
def test_qwen35_blocks_by_the_book(t : T?) {
    var shape = made_shape(1024l, 0l, 1024l)
    shape.layers = 2l
    shape.kv_heads = 4l
    with_made_drafter(t, HEADLESS, shape, MadeWrong(), 0l, true, LlmSettings(ctx = 2048l, streams = 2l)) $(var m; _words; trunk, drafter) {
        var inscope model <- open_qwen35(trunk, false)
        var inscope f <- open_dflash(drafter, model.shape)
        t |> equal(f.why, "")
        for (start, rows, fed in [0l, 1000l], [1100l, 60l], [3l, 1l]) {
            var inscope wide <- [for (i in range64((rows + fed) * 2048l)); float(int(uint(i + start) * 2654435761u >> 25u) - 64) / 64.0]
            var inscope want <- dflash_says(f, model, wide, start, draft_ids(model.shape), 1000l, 7l)
            t |> equal(long_length(drafts_behind(t, f, m, wide, start, fed, 1000l, 7l, want)), 7l, "{rows} rows from {start} on, then {fed}")
        }
    }
    // tables in superblocks, whose scores swing so far that a rounding at the end of a shortlist shows: only the walk is held to the book
    shape.rank = 256l
    for (block_rows in [8l, 7l]) {      // four blocks of seven end inside a tile of eight rows
        shape.rows = block_rows
        with_made_drafter(t, HEADLESS, shape, MadeWrong(), 0l, true, LlmSettings(ctx = 2048l, streams = 4l)) $(var m; _words; trunk, drafter) {
            var inscope model <- open_qwen35(trunk, false)
            var inscope f <- open_dflash(drafter, model.shape)
            t |> equal(f.why, "")
            for (rows in [1l, 60l, 1000l]) {
                var inscope wide <- [for (i in range64((rows + 1l) * 2048l)); float(int(uint(i) * 2654435761u >> 25u) - 64) / 64.0]
                t |> equal(long_length(drafts_behind(t, f, m, wide, 0l, 1l, 1000l, block_rows - 1l)), block_rows - 1l)
            }
        }
    }
}

[test(description = "what a start bakes is named for the log: the model's image and its block drafter's, the one of the two that is missing, and with none missing the model's", timeout = 60)]
def test_qwen35_blocks_images_named(t : T?) {
    let k_quant = path_join(MODELS, HEADLESS_K)
    let homes <- homes_here()
    if (empty(homes) || !stat(k_quant).is_valid) {
        t |> skip("needs a home that runs a block drafter, and {HEADLESS_K} in {MODELS}")
        return
    }
    var err = ""
    let dir_ = create_temp_directory("block_images", err)
    t |> equal(err, "")
    let trunk = path_join(dir_, "trunk.gguf")
    let drafter = path_join(dir_, "made.gguf")
    let copied = copy_file(k_quant, trunk, true, err)
    t |> success(copied, err)
    var inscope f <- open_qwen35(trunk, false)
    write_dflash(t, drafter, made_shape(f.shape.dim, f.shape.vocab), [0l], array<float>())
    unmap(f.weights)
    for (home in homes) {
        let how = LlmSettings(home = home, drafter = drafter)
        let own = path_join(dir_, "trunk.qwen35-{home}.dlim")
        let its = path_join(dir_, "made.qwen35-dflash-{home}.dlim")
        var family = find_llm_family("qwen35")
        t |> equal(family->image_name(trunk, how), "{own}, {its}")
        with_job_que() {
            setup_dasllama_jobque()
            t |> equal(family->bake(trunk, how), "")
        }
        t |> success(stat(own).is_valid && stat(its).is_valid && family->image_ready(trunk, how), "a bake writes what was named")
        t |> equal(family->image_name(trunk, how), own)
        rename(own, "{own}.away")
        var why = ""
        let unserved = family->load(trunk, how, why)
        t |> success(unserved == null && !empty(why), "{home}: a load without the model's image fails: {why}")
        rename("{own}.away", own)
        t |> success(fwrite(its, "no image"), "{home}: ... and lets go of the drafter's, which Windows does not rewrite while it is mapped")
        remove(its)
        t |> equal(family->image_name(trunk, how), its)
        why = ""
        let undrafted = family->load(trunk, how, why)
        t |> success(undrafted == null && !empty(why), "{home}: a load without the drafter's image fails: {why}")
        let whole = path_join(MODELS, HEADLESS)
        if (home == "metal" && stat(whole).is_valid) {
            t |> equal(family->image_name(whole, how), its, "a model read where it is mapped")
        }
    }
    rmdir_rec(dir_)
}

[test(description = "a block drafter drafts as many as the settings say and is not loaded where they say none; a block of sixteen drafts too, on Vulkan the seven a round has rows for; one of another model's size is refused", timeout = 90)]
def test_qwen35_blocks_asked_for(t : T?) {
    var inscope plain, ringed : array<int64>
    for (drafts, most in [0l, 2l, 20l, -1l], [1l, 3l, 8l, 8l]) {      // a block of eight has seven to give
        with_block_drafter(t, LlmSettings(ctx = 512l, streams = 1l, drafts = drafts)) $(var m; words) {
            if (drafts == 0l) {
                plain |> push(m->stats().kv_bytes)
            } elif (drafts < 0l) {
                ringed |> push(m->stats().kv_bytes)
            }
            var inscope rounds <- alone(m, encode(words, OVER_AND_OVER), 40l, 16l)
            t |> equal(rounds.most, most, "up to {drafts} drafts")
            t |> equal(m->info().speculates, drafts != 0l)
        }
    }
    let ring = int64(dflash_ring_bytes(made_shape(1024l, 0l)))
    for (without, bytes in plain, ringed) {
        t |> success(bytes - without >= ring && bytes - without < 2l * ring, "a stream's plan is {without} bytes, {bytes} with a ring of {ring}")
    }
    let trunk = path_join(MODELS, HEADLESS)
    return if (!stat(trunk).is_valid)
    var err = ""
    let dir_ = create_temp_directory("block_drafter", err)
    let path = path_join(dir_, "small.gguf")
    write_dflash(t, path, made_shape(256l, 64l), [0l], [for (_ in range(256)); 1.0])
    var family = find_llm_family("qwen35")
    let homes <- homes_here()
    for (home in homes) {
        let why = family->refuses(trunk, LlmSettings(home = home, drafter = path))
        t |> success(find(why, "drafts for a model of 256") >= 0, "{home}: '{why}'")
        t |> equal(family->refuses(trunk, LlmSettings(home = home, drafter = path, drafts = 0l)), "", "{home}: nothing to draft")
    }
    var inscope f <- open_qwen35(trunk, false)
    let good = made_shape(f.shape.dim, f.shape.vocab)
    var longer = good
    longer.rows = 16l
    write_dflash(t, path, longer, [6l, f.shape.layers - 1l], f32_values(f.weights, f.out_norm), MadeWrong(), 1l)
    for (home in homes) {
        continue if (home == "metal")       // it serves blocks of eight
        with_model(t, trunk, LlmSettings(home = home, ctx = 512l, streams = 1l, drafter = path, must_draft = true)) $(var m; words) {
            var inscope prompt <- encode(words, OVER_AND_OVER)
            var inscope steps <- alone(m, prompt, 40l, 1l)
            var inscope rounds <- alone(m, prompt, 40l, 16l)
            as_steps_say(t, m, prompt, rounds.toks, steps.toks, "{home}: a block of sixteen")
            t |> success(rounds.accepted > 0l && (home != "vulkan" || rounds.most == 8l), "{home}: {rounds.accepted} accepted, {rounds.most} tokens at most")
        }
    }
    for (home in homes) {
        let head = home == "metal" ? 64l : 512l
        let window = home == "metal" ? 100l : 4096l
        let rows = home == "metal" ? 16l : 32l
        var other = good
        other.head = head
        other.heads = good.heads * good.head / head
        other.kv_heads = other.heads
        for (shape, wrong, what in [other, good, good, good],
                [MadeWrong(), MadeWrong(key = "attention.sliding_window", said = window), MadeWrong(key = "block_size", said = rows), MadeWrong(key = "selector_top_k", said = 64l)],
                ["a head of {head}", "a window of {window}", "a block of {rows}", "a selector of 64"]) {
            write_dflash(t, path, shape, [0l], [for (_ in range64(f.shape.dim)); 1.0], wrong)
            let why = family->refuses(trunk, LlmSettings(home = home, drafter = path))
            t |> success(find(why, what) >= 0, "{home}, {what}: '{why}'")
        }
    }
    rmdir_rec(dir_)
}
