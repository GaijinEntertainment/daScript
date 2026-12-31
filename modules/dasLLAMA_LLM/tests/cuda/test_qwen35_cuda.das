options gen2
options stack = 1048576
options persistent_heap   // a model's memory goes before the next one loads
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_qwen35.das
require ../_made_tower.das
require ../_qwen35_chats.das
require ../_qwen35_drafts.das
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_mul   // the forms of a window's rows
require dasllama/dasllama_cuda_weight_image   // land_cud_image
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_gpu_planes   // dev_image_bytes
require dasllama/dasllama_gpu_knee
require dasllama/dasllama_kqformat
require dasllama/dasllama_lever   // with_put_back
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama_weight_file
require qwen35/qwen35_card
require qwen35/qwen35_cuda
require qwen35/qwen35_dflash_cuda
require qwen35/qwen35_file
require qwen35/qwen35_tower
require qwen35/qwen35_tower_cuda
require daslib/f16_cvt   // f16_to_f32
require daslib/jobque_boost
require math

// Qwen3.5 on an NVIDIA card: the checks every home answers to, and what this driver alone has. No other driver is compiled here.

//! `n` values of the card's memory
def private cuda_values(from : uint64; n : int64; elem : auto(TT)) : array<TT -const> {
    var words : array<TT -const>
    words |> resize(n)
    cud_bind()
    verify(cuda_memcpy_dtoh(unsafe(addr<void?>(words[0])), from, uint64(n * int64(typeinfo sizeof(elem))), g_cud.stream) && cud_sync(), "the card's memory did not reach the host")
    return <- words
}

class private OnCuda : Qwen35Home {
    def override const name : string => "cuda"
    def override const away : string => cud_init() ? "" : "no CUDA card here"
    def override const refuses(path : string; how : LlmSettings) : string => refuses_qwen35_cuda(path, how)
    def override const image_name(path : string; how : LlmSettings) : string => qwen35_cuda_image(path, how)
    def override const image_ready(path : string; how : LlmSettings) : bool => qwen35_cuda_image_ready(path, how)
    def override const bake(path : string; how : LlmSettings) : string => bake_qwen35_cuda(path, how)
    def override const load(path : string; how : LlmSettings; var why : string&) : LlmModel? => load_qwen35_cuda(path, how, why)
    def override const keeps(kv : KVDtype) : bool => kv != KVDtype.nvfp4 || g_cud.sm >= FP4_RUNG_SM
    //! a short window's multiplies are cut in more ways or fewer by the rows in it: up to 0.31 on an RTX 5060 Ti
    def override const near_tie : float => 0.4
    def override const slot_of(m : LlmModel?; id : int64) : Slot? {
        var own = unsafe(reinterpret<Qwen35Cuda?>(m))
        return unsafe(addr<Slot?>(own.book.slots[held(own.book, id)]))
    }
    def override const cut_of(m : LlmModel?) : ContextCut => unsafe(reinterpret<Qwen35Cuda?>(m))->context_cut()
    def override const drafter_rows(m : LlmModel?; id : int64) : range64 {
        let own = unsafe(reinterpret<Qwen35Cuda?>(m))
        let span = own.block_drafter.seen[held(own.book, id)]
        return range64(span.lo, span.to)
    }
    def override const weight_bytes(m : LlmModel?) : uint64 => dev_image_bytes(unsafe(reinterpret<Qwen35Cuda?>(m)).file.weights)
    def override const bytes_beside_cache(m : LlmModel?; kv : KVDtype) : uint64 {       // one allocation, spare rows behind the last attention's
        let own = unsafe(reinterpret<Qwen35Cuda?>(m))
        return own.plan.gpu_bytes - own.plan.streams_bytes - 16ul * row_bytes(own.shape, kv)
    }
    def override const extra_off_card(m : LlmModel?) : bool {
        let own = unsafe(reinterpret<Qwen35Cuda?>(m))
        return own.extra != 0ul && own.extra_mem.host != null && own.extra == own.extra_mem.dev
    }
    def override const goes_on_from(m : LlmModel?; id, save : int64) : array<array<float>> {
        var all : array<array<float>>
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
        if (own.head) {
            all |> emplace(cuda_values(own->last_at(place), own.shape.dim, type<float>))
        }
        return <- all
    }
    def override const ring_rows(m : LlmModel?; id, rows : int64) : array<uint> {
        var all : array<uint>
        let own = unsafe(reinterpret<Qwen35Cuda?>(m))
        let d = own.block_drafter
        for (at in [0ul, d->layer_bytes()]) {
            all |> push_from(cuda_values(d->keys_at(held(own.book, id), 0l) + at, rows * kv_dim(d.shape) / 2l, type<uint>))
        }
        return <- all
    }
}

[init]
def private this_home {
    g_home = new OnCuda()
}

//! as if a format of the file had no kernel for a step of 32 rows
def private in_narrow_steps(t : T?; var m : LlmModel?; words : ModelText; most : int) {
    var own = unsafe(reinterpret<Qwen35Cuda?>(m))
    t |> success(own.wide_steps, "every format of the file has such a kernel")
    own.wide_steps = false
    who_drafts(t, m, words, [most, most + 1], most)
    own.wide_steps = true
}

def private four_in_narrow_steps(t : T?; var m : LlmModel?; words : ModelText) {
    in_narrow_steps(t, m, words, 4)
}

def private two_in_narrow_steps(t : T?; var m : LlmModel?; words : ModelText) {
    in_narrow_steps(t, m, words, 2)
}

def private cut_picture(t : T?; var m : LlmModel?; words : ModelText) {
    let own = unsafe(reinterpret<Qwen35Cuda?>(m))
    let none : array<int64>
    var ask <- ask_of_picture(m, 1l, words, uint3(230u, 20u, 20u), uint3(20u, 200u, 40u), none)
    ask.spans[0].picture <- made_picture(320, 256)
    let rows = long_length(ask.prompt)
    let first = ask.spans[0].at
    let dim = own.shape.dim
    t |> equal(m->begin(ask).state, BeginState.ok)
    var laid, made : array<float>
    var checked, at = 0l
    while (at < rows) {
        let n = min(33l, rows - at)
        var inscope asks <- [PrefillAsk(id = 1l, rows = n)]
        m->prefill(asks)
        for (r in own.seen_at) {
            laid |> resize((r.y - r.x) * dim)
            made |> resize((r.y - r.x) * dim)
            unsafe {
                t |> success(cuda_memcpy_dtoh(addr<void?>(laid[0]), own.seen + uint64(r.x * dim) * 4ul, uint64(long_length(laid)) * 4ul, own.s)
                    && cuda_memcpy_dtoh(addr<void?>(made[0]), own.tower.made + uint64((at + r.x - first) * dim) * 4ul, uint64(long_length(made)) * 4ul, own.s) && cud_sync())
            }
            var off = 0
            for (a, b in laid, made) {
                off += a == b ? 0 : 1
            }
            t |> equal(off, 0, "rows {at + r.x} on")
            checked += r.y - r.x
        }
        at += n
    }
    t |> equal(checked, 80l, "every row of the picture was looked at")
}

//! `rows` rows at `wide`, the first at position `start`, into the ring of slot `slot` of a CUDA model, a window at a time
def private windows_kept(var m : LlmModel?; wide : array<float>; start, rows, slot : int64) {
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

def private drafts_behind(t : T?; f : DflashFile; var m : LlmModel?; wide : array<float>; start, fed, feed, n : int64; want : DflashSays) : array<int64> {
    var own = unsafe(reinterpret<Qwen35Cuda?>(m))
    var d = own.block_drafter
    let row = wide_dim(d.file)
    let rows = long_length(wide) / row - fed
    cud_bind()
    d.seen[0] = DflashSeen(lo = start, to = start)
    windows_kept(m, wide, start, rows, 0l)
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
            windows_kept(m, back, at, blocks_rows, 1l)
        }, $(var some; lens) {
            own->draft_blocks(some)
            return <- [for (g, len in some, lens); [for (r in range64(len)); unsafe(own->guesses(g)[r + 1l])]]
        })
    }
    d.blocks_a_pass = most
    return <- picks
}

//! opens stream `id` afresh on `had + rows` tokens of `tale` and feeds it the first `had`
def private opened_behind(var m : LlmModel?; tale : array<int64>; id, had, rows : int64) {
    var inscope prompt <- told(tale, 0l, had + rows)
    opens(m, id, prompt, true)
    if (had > 0l) {
        var inscope first <- [PrefillAsk(id = id, rows = had)]
        m->prefill(first)
    }
}

//! ends a stream that read its whole prompt: the states it would go on from, and the logits of its last row
def private stands_on(var m : LlmModel?; id : int64) : array<array<float>> {
    let own = unsafe(reinterpret<Qwen35Cuda?>(m))
    var all <- g_home->goes_on_from(m, id, -1l)
    all |> push_clone(own.book.slots[held(own.book, id)].s.logits)
    m->end(id, StreamEnd())
    return <- all
}

def private stand_alike(t : T?; a, b : array<array<float>>; most : float; what : string) {
    for (x, y, nth in a, b, count()) {
        let off = apart(x, y)
        t |> success(off < most, "{what}, {nth < 4 ? GOES_ON[nth] : "the logits"}: {off} apart")
    }
}

//! the end of a prompt as a decode step's rows, and as a window, which a checkpoint inside it makes it
def private short_ends(t : T?; var m : LlmModel?; words : ModelText) {
    let own = unsafe(reinterpret<Qwen35Cuda?>(m))
    var inscope tale <- encode_(words, TALE)
    for (had in [0l, 40l, 3000l]) {
        for (rows in [2l, 9l, 16l]) {
            opened_behind(m, tale, 1l, had, rows)
            var inscope asks <- [PrefillAsk(id = 1l, rows = rows)]
            t |> success(own->fits_a_step(asks), "{rows} rows behind {had} go as a step's")
            m->prefill(asks)
            var inscope step <- stands_on(m, 1l)
            opened_behind(m, tale, 1l, had, rows)
            asks[0].keep_at |> push(KeepAt(at = had + 1l))
            t |> success(!own->fits_a_step(asks), "... and not with a checkpoint inside")
            m->prefill(asks)
            var inscope window <- stands_on(m, 1l)
            stand_alike(t, step, window, 0.05, "{rows} rows behind {had}")
        }
    }
    var inscope last <- [PrefillAsk(id = 1l, rows = 1l)]        // one row goes by a kernel of its own there
    opened_behind(m, tale, 1l, 3000l, 1l)
    t |> success(own->fits_a_step(last), "one row behind 3000 is a step's")
    m->prefill(last)
    var inscope one_row <- stands_on(m, 1l)
    last[0].rows = 3001l
    opened_behind(m, tale, 1l, 0l, 3001l)
    m->prefill(last)
    var inscope whole <- stands_on(m, 1l)
    stand_alike(t, one_row, whole, 0.05, "one row behind 3000")
    opened_behind(m, tale, 1l, 40l, 5l)         // two streams' ends in one step, each as alone
    opened_behind(m, tale, 2l, 700l, 9l)
    var inscope both <- [PrefillAsk(id = 1l, rows = 5l), PrefillAsk(id = 2l, rows = 9l)]
    t |> success(own->fits_a_step(both), "two streams' ends go as one step's rows")
    m->prefill(both)
    for (id, had, rows in [1l, 2l], [40l, 700l], [5l, 9l]) {
        var inscope together <- stands_on(m, id)
        opened_behind(m, tale, 3l, had, rows)
        var inscope one <- [PrefillAsk(id = 3l, rows = rows)]
        m->prefill(one)
        var inscope alone <- stands_on(m, 3l)
        stand_alike(t, together, alone, 0.01, "stream {id} beside another")
    }
    opened_behind(m, tale, 1l, 0l, 17l)
    var inscope more <- [PrefillAsk(id = 1l, rows = 17l)]
    t |> success(!own->fits_a_step(more), "seventeen rows are a window's")
    m->end(1l, StreamEnd())
}

//! a picture's rows are no tokens a step could look up
def private not_a_picture(t : T?; var m : LlmModel?; words : ModelText) {
    let own = unsafe(reinterpret<Qwen35Cuda?>(m))
    var ask <- ask_of_picture(m, 1l, words, uint3(230u, 20u, 20u), uint3(230u, 20u, 20u), array<int64>())
    t |> success(ask.prompt[9] < 0l, "the picture has begun by the tenth row")
    m->begin(ask)
    var inscope asks <- [PrefillAsk(id = 1l, rows = 10l)]
    t |> success(!own->fits_a_step(asks), "ten rows, some a picture's, are a window's")
    m->end(1l, StreamEnd())
}

[test(description = "the last sixteen rows of a prompt or fewer go as one decode step's, and leave a stream where a window does, alone and beside another's, of four streams or of seventeen; a picture's do not", timeout = 120)]
def test_short_ends(t : T?) {
    for (streams in [4l, 17l]) {
        ask_model(t, MODEL, LlmSettings(ctx = 4096l, streams = streams, drafts = 0l), [("a step's rows and a window's, {streams} streams", @@short_ends)])
    }
    ask_model(t, MODEL, LlmSettings(ctx = 512l, streams = 1l, drafts = 0l, tower = TOWER, picture_cap = 256l), [("a picture's rows", @@not_a_picture)])
}

[test(description = "eight streams of 4096 tokens say what each says alone, in any windows, far into a context, after a step nobody takes and from whatever is kept of others", timeout = 240)]
def test_eight_streams(t : T?) {
    eight_streams(t)
}

[test(description = "a file in Q4_K_M says what each of eight streams says alone, whatever the windows", timeout = 120)]
def test_another_format(t : T?) {
    eight_of_q4_k(t)
}

def private thirty_five_as_eight(t : T?; var m : LlmModel?; words : ModelText) {
    many_as_eight(t, m, words, 35)
}

def private thirty_five_drawn(t : T?; var m : LlmModel?; words : ModelText) {
    many_drawn(t, m, words, 35)
}

//! thirty-one prompts end in one window, and each leaves its stream where a window of its own does
def private a_window_of_many(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope tale <- encode_(words, TALE, false)
    var inscope asks <- [for (id in range64(31l)); PrefillAsk(id = id, rows = 30l)]
    for (id in range64(31l)) {
        opens(m, id, told(tale, id, 30l), true)
    }
    m->prefill(asks)
    t |> equal(length(unsafe(reinterpret<Qwen35Cuda?>(m)).segs), 31, "every prompt ends in one window")
    var inscope many <- [for (id in range64(31l)); stands_on(m, id)]
    for (all, id in many, range64(31l)) {
        opens(m, id, told(tale, id, 30l), true)
        var inscope one <- [PrefillAsk(id = id, rows = 30l)]
        m->prefill(one)
        var inscope alone <- stands_on(m, id)
        stand_alike(t, all, alone, 0.05, "prompt {id}")
    }
}

[test(description = "twenty streams in one step and thirty-five, more than a step takes, say what each says among eight, and thirty-one prompts that end in one window leave each stream where a window of its own does", timeout = 120)]
def test_many_streams(t : T?) {
    ask_model(t, MODEL, LlmSettings(ctx = 512l, streams = 35l, checkpoints = 1l), [("twenty", @@twenty_as_eight), ("thirty-five", @@thirty_five_as_eight),
        ("thirty-five drawn by a sampler", @@thirty_five_drawn), ("thirty-one prompts in one window", @@a_window_of_many)])
    ask_model(t, MODEL_K, LlmSettings(ctx = 256l, streams = 35l, checkpoints = 1l), [("thirty-five in Q4_K_M", @@thirty_five_as_eight)])
}

[test(description = "with its cache as q8_0, tq4 or nvfp4 the model says what it should, near and far into a context, the bytes are as planned, and a conversation kept in one format is refused by another", timeout = 240)]
def test_cache_formats(t : T?) {
    cache_formats(t)
}

[test(description = "with one slot and an extra cache, in each format of the cache, a conversation that lost the slot comes back and says what it says fresh", timeout = 240)]
def test_extra_cache(t : T?) {
    extra_cache(t)
}

[test(description = "a model with its tower says what is in a picture, however windows cut it, and asks for a picture only where its rows are gone", timeout = 240)]
def test_pictures(t : T?) {
    pictures(t, [("a prompt cut inside a picture goes on from the picture's next row: each window's rows are the tower's own, bit for bit", @@cut_picture)])
}

[test(description = "a tower's file with no image is what is still to bake; the driver bakes it, and refuses the model for a tower that sees for another", timeout = 60)]
def test_tower_image(t : T?) {
    tower_image(t, "cuda")
}

[test(description = "a file, a tower and a drafter that are not there are refused by name", timeout = 60)]
def test_refusals(t : T?) {
    refusals(t, [drafts = true])
}

[test(description = "of more checkpoints than one buffer of a card holds each is the state of its own row, in the slots and in the extra cache", timeout = 120)]
def test_many_checkpoints(t : T?) {
    many_checkpoints(t)
}

[test(description = "a conversation of more rows than a card's desk takes at once comes back whole from its file, and one with more checkpoints than the next model has places for", timeout = 120)]
def test_saved(t : T?) {
    saved_long_and_into_fewer(t)
}

[test(description = "two streams that draft say what steps say, near ties aside, beside a neighbour, up to a stop token and from the checkpoints one window leaves", timeout = 240)]
def test_two_draft(t : T?) {
    two_draft(t, [("a round leaves on the card what steps leave after the same tokens, to a tenth", @@leave_what_steps_do)])
}

[test(description = "up to four streams draft together, each saying what it says alone, with drafts of the lowest ids and of every id", timeout = 240)]
def test_four_draft(t : T?) {
    four_draft(t)
}

[test(description = "of eight streams as many draft as the home's rounds take, short ones beside long ones, and each says what it says in steps", timeout = 240)]
def test_eight_draft(t : T?) {
    eight_draft(t, [("where a format has no kernel for a step of 32 rows the file's head drafts for four streams and not for five", @@four_in_narrow_steps)])
}

[test(description = "of thirty-five streams the three past a step draft together, of nine those left as the others end, and each says what it says in steps", timeout = 120)]
def test_thirty_five_draft(t : T?) {
    thirty_five_draft(t)
}

[test(description = "a conversation that went on in rounds is taken up in place, from a copy, from the extra cache and from its file as if read afresh", timeout = 120)]
def test_drafts_and_the_cache(t : T?) {
    drafts_and_the_cache(t)
}

[test(description = "with one slot a conversation in rounds comes back from the extra cache, a constraint is fed each token once, and a file has nothing of the one before", timeout = 120)]
def test_one_slot_drafts(t : T?) {
    one_slot_drafts(t)
}

[test(description = "rounds past eight thousand tokens say what steps say, in each format of the cache", timeout = 240)]
def test_far_rounds(t : T?) {
    far_rounds(t)
}

[test(description = "behind a picture the head's rounds say what steps say, and their drafts stand", timeout = 120)]
def test_drafts_behind_a_picture(t : T?) {
    drafts_behind_a_picture(t)
}

[test(description = "a round drafts as many as the settings say and seven at most, and a file with no head is refused where drafts are asked for", timeout = 120)]
def test_drafts_asked_for(t : T?) {
    drafts_asked_for(t)
}

[test(description = "a drafting head in a file beside the model's drafts as one in the file does, one that lacks a part is refused, and with no drafts its weights stay off the card", timeout = 120)]
def test_head_beside(t : T?) {
    head_beside(t)
}

[test(description = "what a block drafter drafts for says what it says with none, and is taken up in place, from the extra cache and from its file with the drafter's rows", timeout = 240)]
def test_two_with_blocks(t : T?) {
    two_with_blocks(t)
}

[test(description = "up to four streams have blocks drafted one after another and together, and each says what it says alone", timeout = 240)]
def test_four_with_blocks(t : T?) {
    four_with_blocks(t, [("where a format has no kernel for a step of 32 rows a block drafter drafts for two streams and not for three", @@two_in_narrow_steps)])
}

[test(description = "of eight streams as many have blocks drafted as the home's rounds take, short ones beside long ones", timeout = 240)]
def test_eight_with_blocks(t : T?) {
    eight_with_blocks(t)
}

[test(description = "with one slot a conversation that ends on a refused draft comes back from its file with the drafter's rows, and a prompt cut short leaves none of another's", timeout = 120)]
def test_one_with_blocks(t : T?) {
    one_with_blocks(t)
}

[test(description = "a block drafter's drafts stand beside a cache in blocks, and with weights of a format that takes eight rows at a time", timeout = 120)]
def test_blocks_and_formats(t : T?) {
    blocks_and_formats(t)
}

[test(description = "a block drafter drafts as many as the settings say, is not loaded where they say none, and is refused where the home has no kernels for it", timeout = 120)]
def test_blocks_asked_for(t : T?) {
    blocks_asked_for(t, [most_of_16 = 16l, unserved_head = 512l, unserved_window = 4096l, unserved_rows = 32l])
}

[test(description = "what a start bakes is named: the model's image, its block drafter's, or the one of the two that is missing", timeout = 120)]
def test_blocks_images(t : T?) {
    blocks_images(t, [mapped = false])
}

[test(description = "a block drafter of hashed weights drafts by the numbers the same math in plain floats has, alone and beside other streams' blocks", timeout = 120)]
def test_blocks_by_the_book(t : T?) {
    blocks_by_the_book(t, @@drafts_behind)
}

[test(description = "a decode pass has room for 32 rows where several streams may draft, and for 16 where one does or nothing is drafted", timeout = 60)]
def test_pass_room(t : T?) {
    for (streams, drafts, rows, pieces in [4l, 1l, 4l], [-1l, -1l, 0l], [32l, 16l, 16l], [2048l, 512l, 1024l]) {
        with_model(t, DRAFTING, LlmSettings(ctx = 256l, streams = streams, drafts = drafts)) $(var m; _words) {
            let own = unsafe(reinterpret<Qwen35Cuda?>(m))
            t |> equal([own.pass_rows, own.pass_pieces], [rows, pieces], "{streams} streams, {drafts == 0l ? "no drafts" : "drafts"}")
        }
    }
    for (drafts in [-1l, 0l]) {
        with_model(t, DRAFTING, LlmSettings(ctx = 256l, streams = 4l, drafts = drafts, kv = KVDtype.q8_0)) $(var m; _words) {
            t |> equal(unsafe(reinterpret<Qwen35Cuda?>(m)).pass_pieces, 0l, "a cache of blocks is never walked by the tile")
        }
    }
}

[test(description = "a decode pass has room for 32 rows where more than 16 streams step, and a round's scratch only where a round is so wide", timeout = 60)]
def test_pass_room_of_many(t : T?) {
    for (streams, drafts, rows, room in [0l, 17l, 4l], [0l, 0l, -1l], [16l, 32l, 32l], [16l, 16l, 32l]) {
        with_model(t, DRAFTING, LlmSettings(ctx = 256l, streams = streams, drafts = drafts)) $(var m; _words) {
            let own = unsafe(reinterpret<Qwen35Cuda?>(m))
            t |> equal([own.pass_rows, own.round_room], [rows, room], "{streams} streams, {drafts == 0l ? "no drafts" : "drafts"}")
        }
    }
}

[test(description = "a cache of halves and one of blocks are each walked in the pieces its own race's wave gives; no card is asked")]
def test_pieces_by_the_wave(t : T?) {
    let picks = cud_box_picks()
    var m = new Qwen35Cuda(shape = Qwen35Shape(heads = 32l, kv_heads = 8l, head = HEAD))
    with_put_back(${ put_cud_box_picks(picks); }) {
        put_cud_box_picks(CudBoxPicks(wave = 16l, wave_blk = 64l))
        let row = da_attn_row_wgs(32l, 4l, 1l)
        for (kept, wave in [KVDtype.f16, KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4], [16l, 64l, 64l, 64l]) {
            m.kept_as = kept
            t |> equal(m->key_pieces(2l, 4096l).count, attn_wave_nsplit(wave, row, DA_NSPLIT_MAX), "{kept}")
        }
        t |> success(attn_wave_nsplit(16l, row, DA_NSPLIT_MAX) != attn_wave_nsplit(64l, row, DA_NSPLIT_MAX), "the two waves give other pieces")
    }
    unsafe {
        delete m
    }
}

//! `blk` with the driver's own settings for a model and its tower, baked, where the box has the card and the files
def private with_tower(t : T?; blk : block<(path : string; how : LlmSettings) : void>) {
    let how = LlmSettings(home = "cuda", ctx = 512l, streams = 1l, tower = TOWER, picture_cap = 256l)
    return if (lacks(t, [MODEL, TOWER]))
    with_dasllama_jobque_() {
        if (!qwen35_cuda_image_ready(MODEL, how)) {
            t |> equal(bake_qwen35_cuda(MODEL, how), "", "{MODEL} is baked")
        }
        invoke(blk, MODEL, how)
    }
}

[test(description = "a file whose weights another allocation leaves no room for is refused by their size, and served once the room is back", timeout = 60)]
def test_full_card(t : T?) {
    with_tower(t) $(path, how) {
        let LEFT = 1536ul << 20ul       // of it the plan keeps a gigabyte back
        let free = cuda_device_unclaimed_memory()
        if (free <= LEFT) {
            t |> not_run("{free >> 20ul} MB of the card are free")
            return
        }
        let held = cuda_mem_alloc(free - LEFT)
        t |> success(cuda_memset_d8(held, 0u8, free - LEFT) && cuda_stream_synchronize(null), "a block is taken: {cuda_last_error()}")
        let full = refuses_qwen35_cuda(path, how)
        cuda_mem_free(held)
        t |> success(find(full, "the weights take") >= 0, "beside the block: '{full}'")
        t |> equal(refuses_qwen35_cuda(path, how), "", "without it")
    }
}

[test(description = "a card short of compute capability 12.0 is refused a cache kept as nvfp4, by the question and by the load alike, and not one kept as tq4", timeout = 60)]
def test_older_card(t : T?) {
    with_tower(t) $(path, how) {
        var fours := how
        fours.kv = KVDtype.nvfp4
        var turned := how
        turned.kv = KVDtype.tq4
        let had = g_cud.sm
        g_cud.sm = 89
        let left_out = !g_home->keeps(KVDtype.nvfp4) && g_home->keeps(KVDtype.tq4)
        let asked = refuses_qwen35_cuda(path, fours)
        let other = refuses_qwen35_cuda(path, turned)
        var why = ""
        let m = load_qwen35_cuda(path, fours, why)
        g_cud.sm = had
        t |> success(left_out, "the tests of formats leave out that one alone")
        t |> success(find(asked, "compute capability 12.0, this one has 8.9") >= 0, "'{asked}'")
        t |> equal(other, "")
        t |> success(m == null)
        t |> equal(why, asked)
    }
}

[test(description = "behind the last stream's rows lie sixteen of zeros, whatever the memory held before", timeout = 60)]
def test_rows_behind(t : T?) {
    with_tower(t) $(path, how) {
        for (kv in [KVDtype.f16, KVDtype.q8_0]) {
            let held = cuda_mem_alloc(1ul << 30ul)
            t |> success(cuda_memset_d8(held, 0xFFu8, 1ul << 30ul))
            cuda_mem_free(held)
            var asked := how
            asked.kv = kv
            var why = ""
            var m = load_qwen35_cuda(path, asked, why)
            t |> equal(why, "", "{kv}")
            return if (m == null)
            var inscope behind : array<uint8>
            behind |> resize(16l * int64(row_bytes(m.shape, kv)))
            t |> success(cuda_memcpy_dtoh(unsafe(addr<void?>(behind[0])), m->row_at(0l, 2l * m.attentions, 0l), uint64(long_length(behind))), cuda_last_error())
            var inscope dirt <- [for (b in behind); b; where b != 0u8]
            t |> equal(length(dirt), 0, "{kv}: bytes that are not zero")
            unsafe {
                delete m
            }
        }
    }
}

[test(description = "a deleted model, its extra cache and its tower leave nothing on the card, nor does the copy a prompt's keys are unpacked to, however often they are loaded", timeout = 120)]
def test_reloads(t : T?) {
    with_tower(t) $(path, how) {
        var cached := how
        cached.kv = KVDtype.tq4             // a prompt's keys are unpacked to a copy in halves
        cached.ctx = 65536l
        cached.extra_tokens = 65536l        // over 100 MB of them, and as much of that copy: one load's left behind would show
        var free = 0l
        for (i in range(4)) {
            var why = ""
            var m = load_qwen35_cuda(path, cached, why)
            t |> equal(why, "", "load {i}")
            unsafe {
                delete m
            }
            free = i == 0 ? int64(cuda_device_free_memory()) : free         // the first one's kernels stay
        }
        t |> success(free - int64(cuda_device_free_memory()) < 64l << 20l, "three more loads keep less than 64 MB of the card")
    }
}

[test(description = "a step gives its kernel the whole address of a stream's rows, counted in two-byte units, where that takes more than 32 bits; no card is asked")]
def test_made_far_rows(t : T?) {
    var m = new Qwen35Cuda()
    m.shape = Qwen35Shape(heads = 32l, kv_heads = 8l, head = HEAD, rope = 64l)
    m.file.layers |> resize(8)
    m.attentions = long_length(m.file.layers)
    m.plan.ctx = 262144l
    m.plan.streams = 10l
    m.book.slots |> resize(10)
    m.image |> resize(10)
    m.cossin |> resize(64)
    var inscope desk : array<uint>
    desk |> resize(STEP_ROWS * (TOK_WORDS + 1l + 64l))
    m.desk_in.host = unsafe(addr<void?>(desk[0]))
    for (slot in [0l, 9l]) {
        m->row_in(0l, slot, 0l, 7l)
        var row : TokMeta
        unsafe {
            memcpy(addr(row), addr(desk[0]), typeinfo sizeof(row))
        }
        t |> equal(((uint64(row.mirhi) << 32ul) | uint64(row.mirbase)) * 2ul, m->row_at(slot, 0l, 0l), "slot {slot}")
    }
    t |> success(m->row_at(9l, 0l, 0l) > (1ul << 33ul), "the control: the last slot starts past 2^32 two-byte units")
    m.desk_in.host = null       // the array's memory, not the card's to free
    unsafe {
        delete m
    }
}

[test(description = "a file with rows no kernel here multiplies is refused before its image is baked, as one with more deltanets than its rounds have scratch for is")]
def test_made_files_refused(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope f <- opened(t, path, made_tensors())
        f.shape.head = 256l
        f.shape.state = 128l
        t |> equal(refuse_qwen35_cuda(f), "no CUDA kernel multiplies rows of 32 values by q8 weights: they go by whole 64s")
        while (layers_of(f, true) < 64l) {
            f.layers |> push_clone(f.layers[0])
        }
        t |> equal(find(refuse_qwen35_cuda(f, 7l), "deltanets"), -1)
        f.layers |> push_clone(f.layers[0])
        t |> equal(refuse_qwen35_cuda(f, 7l), "65 deltanets: up to 64 are served where tokens are drafted")
        t |> equal(find(refuse_qwen35_cuda(f), "deltanets"), -1, "without drafts there is no round")
        unmap(f.weights)
    }
}

//! the made tower on an NVIDIA card against the same math in floats
def private run_cuda_tower(t : T?; path : string; s : TowerShape; large : bool) {
    let how = LlmSettings(home = "cuda", tower = path, picture_cap = 512l)
    let trunk = Qwen35Shape(dim = s.out, rope = 64l)
    var inscope own <- open_tower(path, trunk)
    var inscope f <- open_tower_cuda(how, trunk)
    t |> equal(f.why, "")
    t |> equal(qwen35_tower_cuda::bake_tower(f), "", "baked")
    t |> equal(qwen35_tower_cuda::serve_tower(f), "", "served")
    let bytes = qwen35_tower_cuda::tower_image_bytes(f)
    var tower = tower_on_card(f, cap_of(how), 256l)
    tower.weights = cuda_mem_alloc(bytes)
    tower.lay_weights()
    t |> equal(tower.refuse_kernels(), "")
    var count = CudBump()
    tower.lay_scratch(count)
    let scratch = cuda_mem_alloc(count.bytes + uint64(padded_rows(tower.cap) * s.out) * 4ul + 256ul)
    var b = CudBump(base = scratch)
    tower.lay_scratch(b)
    tower.made = take_floats(b, padded_rows(tower.cap), s.out)
    t |> equal(tower.take_desk(), "")
    t |> equal(land_cud_kit(tower.kit), "")
    t |> success(land_cud_image(tower.file.weights, tower.weights, tower.kit.stream))
    t |> success(tower.kit.box.tower, "its windows are cut as a picture's")
    var rows : array<float>
    check_pictures(t, own, tower.cap, large) $(picture : VisionImage; grid : int2) : float const? {
        rows |> resize(rows_of(grid) * s.out)
        t |> success(tower->encode(tower.kit.stream, tower.to_desk(picture, grid)) && cud_sync(), "the card is through")
        t |> success(cuda_memcpy_dtoh(unsafe(addr<void?>(rows[0])), tower.made, uint64(long_length(rows)) * 4ul, tower.kit.stream) && cud_sync(), "its rows are here")
        return unsafe(addr(rows[0]))
    }
    cuda_mem_free(scratch)
    unmap(own.weights)
    unsafe {
        delete tower
    }
}

[test(description = "on an NVIDIA card a picture's rows are those plain floats make of the same file: heads the attention's kernel takes as they are and heads with zeros behind them, rows of no whole 64s, rows the int8 kernel takes, a feed-forward narrower than a row, pictures of a few slices, one joined in two", timeout = 120)]
def test_made_tower_rows(t : T?) {
    if (!cud_init()) {
        t |> not_run("no CUDA card")
        return
    }
    with_dasllama_jobque_() {
        each_made_tower(t, [made_tower_shape(256l, 4l, 512l, 256l)]) $(path; s; large) {
            run_cuda_tower(t, path, s, large)
        }
    }
}
