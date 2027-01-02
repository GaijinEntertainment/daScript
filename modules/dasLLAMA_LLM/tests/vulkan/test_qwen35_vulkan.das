options gen2
options stack = 1048576
options persistent_heap   // a model's memory goes before the next one loads
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_tower.das
require ../_qwen35_chats.das
require ../_qwen35_drafts.das
require ../../../dasLLAMA/tests/_compares.das   // mismatch_exact
require dasllama/dasllama_common   // the box's file
require dasllama/dasllama_gpu_knee   // vk_few_rows
require dasllama/dasllama_gpu_rail   // RailBuf
require dasllama/dasllama_lever   // with_put_back
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama_vulkan_common
require dasllama/dasllama_vulkan_mul   // put_bytes
require dasllama/dasllama_vulkan_weight_image   // land_vul_image
require qwen35/qwen35_card
require qwen35/qwen35_dflash_vulkan
require qwen35/qwen35_file
require qwen35/qwen35_tower
require qwen35/qwen35_tower_vulkan
require qwen35/qwen35_vulkan
require vulkan
require daslib/f16_cvt   // f16_to_f32
require daslib/fio
require daslib/jobque_boost
require daslib/linq   // any
require daslib/math_bits
require math

// Qwen3.5 on a Vulkan card: the checks every home answers to, and what this driver alone has. No other driver is compiled here.

//! a stretch of the card's memory, once it is done with everything sent
def private card_words(from : RailBuf) : array<uint> {
    var words : array<uint>
    words |> resize(from.bytes / 4l)
    let host = make_host_buf(from.bytes, false, true)
    cmd_one_shot() $(raw : VkCommandBuffer; var _h : VkHaz) {
        cmd_full_barrier(raw)
        cmd_copy_range(raw, from.dev, from.off, host.buf, 0l, from.bytes)
    }
    host_buf_read(host, unsafe(addr<void?>(words[0])), from.bytes)
    destroy_host_buf(host)
    return <- words
}

//! the half floats two of which are in each of `words`
def private halves_in(words : array<uint>) : array<float> => <- [for (i in range64(2l * long_length(words))); f16_to_f32((words[i / 2l] >> uint(i % 2l * 16l)) & 0xffffu)]

class private OnVulkan : Qwen35Home {
    def override const name : string => "vulkan"
    def override const away : string => vk_moe_init() ? "" : "no Vulkan card here"
    def override const refuses(path : string; how : LlmSettings) : string => refuses_qwen35_vulkan(path, how)
    def override const image_name(path : string; how : LlmSettings) : string => qwen35_vulkan_image(path, how)
    def override const image_ready(path : string; how : LlmSettings) : bool => qwen35_vulkan_image_ready(path, how)
    def override const bake(path : string; how : LlmSettings) : string => bake_qwen35_vulkan(path, how)
    def override const load(path : string; how : LlmSettings; var why : string&) : LlmModel? => load_qwen35_vulkan(path, how, why)
    //! on the vendor's own matrix cores a short window's multiplies are cut as each format's race found and a step's are not: up to 0.28 on an RTX PRO 4500
    def override const near_tie(in_4_bits : bool) : float => in_4_bits ? NEAR_TIE_WIDE : g_gpu.coopmat_mode == COOPMAT_CM2 ? 0.4 : NEAR_TIE
    def override const slot_of(m : LlmModel?; id : int64) : Slot? {
        var own = unsafe(reinterpret<Qwen35Vulkan?>(m))
        return unsafe(addr<Slot?>(own.book.slots[held(own.book, id)]))
    }
    def override const cut_of(m : LlmModel?) : ContextCut => unsafe(reinterpret<Qwen35Vulkan?>(m))->context_cut()
    def override const drafter_rows(m : LlmModel?; id : int64) : range64 {
        let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
        let span = own.block_drafter.seen[held(own.book, id)]
        return range64(span.lo, span.to)
    }
    def override const sets_made(m : LlmModel?) : int64 {
        var inscope bound : table<string>
        for (made in values(unsafe(reinterpret<Qwen35Vulkan?>(m)).k.own.sets)) {
            bound |> insert("{made.layout} {made.bufs} {made.sizes} {made.offs}")
        }
        return long_length(bound)
    }
    def override const weight_bytes(m : LlmModel?) : uint64 => unsafe(reinterpret<Qwen35Vulkan?>(m)).weights.ends |> back()
    def override const bytes_beside_cache(m : LlmModel?; kv : KVDtype) : uint64 {       // spare rows behind the keys and behind the values of each attention
        let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
        return own.plan.gpu_bytes - own.plan.streams_bytes - 2ul * uint64(own.attentions) * 16ul * row_bytes(own.shape, kv)
    }
    def override const extra_off_card(m : LlmModel?) : bool {
        let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
        var inscope bufs := own.extra_kv
        bufs |> push_from(own.extra_kept)
        return !empty(own.extra_kept) && !any(bufs) $(buf) => !key_exists(own.k.own.host_mem, buf)
    }
    def override const goes_on_from(m : LlmModel?; id, save : int64) : array<array<float>> {
        var all : array<array<float>>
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
        if (own.head) {
            let r = save < 0l ? find_index(own.owed, slot) : -1     // a step leaves its rows in the scratch until they are read
            all |> emplace([for (w in card_words(r >= 0 ? own->row_last(int64(r)) : own->last_at(place))); uint_bits_to_float(w)])
        }
        return <- all
    }
    def override const ring_rows(m : LlmModel?; id, rows : int64) : array<uint> {
        var all : array<uint>
        let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
        let d = own.block_drafter
        for (ring in [d.keys, d.values]) {
            all |> push_from(card_words(RailBuf(dev = ring, bytes = rows * kv_dim(d.shape) * 2l, off = held(own.book, id) * d->ring_numbers() * 2l)))
        }
        return <- all
    }
}

[init]
def private this_home {
    g_home = new OnVulkan()
}

def private cancelled(t : T?; var m : LlmModel?; words : ModelText) {
    let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
    var inscope prompt <- encode_(words, PROMPTS[0])
    let commands = length(own.idle) + length(own.spent)
    for (i in range64(50l)) {
        var ask = StreamAsk(id = i)
        ask.prompt := prompt
        t |> success(m->begin(ask).state == BeginState.ok, "stream {i} begins")
        m->end(i, StreamEnd())
    }
    t |> equal(length(own.idle) + length(own.spent), commands, "commands after fifty cancelled streams")
}

//! what the card holds of stream `id`'s state behind the rows it read
def private state_words(m : LlmModel?; id : int64) : array<uint> {
    let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
    let states = own->state_at(state_place(own.plan, held(own.book, id), -1l))
    return <- card_words(RailBuf(dev = states.dev, bytes = layers_of(own.file, true) * int64(layer_state_bytes(own.shape)), off = states.off))
}

//! `n` tokens of a tale told over and over, every third from the `from`th on
def private of_the_tale(words : ModelText; from, n : int64) : array<int64> {
    let tale <- encode_(words, TALE)
    return <- [for (i in range64(n)); tale[(from + i * 3l) % long_length(tale)]]
}

//! what stream `id` leaves of its state in slot `slot`, `prompt` read in windows of so many tokens
def private left_in(t : T?; var m : LlmModel?; id, slot : int64; prompt, windows : array<int64>) : array<uint> {
    opens(m, id, prompt, true)
    t |> equal(held(unsafe(reinterpret<Qwen35Vulkan?>(m)).book, id), slot, "stream {id}'s slot")
    for (rows in windows) {
        var inscope window <- [PrefillAsk(id = id, rows = rows)]
        m->prefill(window)
    }
    var inscope state <- state_words(m, id)
    m->end(id, StreamEnd())
    m->cache_clear()
    return <- state
}

//! what `prompt`, its last window `last` tokens, leaves in a slot that held `before`
def private left_behind(t : T?; var m : LlmModel?; before, prompt : array<int64>; last : int64) : array<uint> {
    opens(m, 0l, before, true)
    let slot = held(unsafe(reinterpret<Qwen35Vulkan?>(m)).book, 0l)
    var inscope all <- [PrefillAsk(id = 0l, rows = long_length(before))]
    m->prefill(all)
    m->end(0l, StreamEnd())
    m->cache_clear()
    return <- left_in(t, m, 1l, slot, prompt, [long_length(prompt) - last, last])
}

//! The attention loads value rows past a prompt's end, sixteen at a time, and a matrix core rounds a row by the one beside it: of all lengths and
//! windows these two are where a Radeon 8060S rounds a state otherwise when they are not cleared
def private nothing_of_the_slot_before(t : T?; var m : LlmModel?; words : ModelText) {
    for (rows, last in [194l, 220l], [7l, 33l]) {
        var inscope prompt <- of_the_tale(words, 1l, rows)
        var inscope one <- left_behind(t, m, of_the_tale(words, 0l, rows + 40l), prompt, last)
        var inscope other <- left_behind(t, m, of_the_tale(words, 40l, rows + 40l), prompt, last)
        t |> equal(mismatch_exact(one, other), 0, "{rows} rows: words of {long_length(one)} that turn on what the slot held")
    }
}

let private EDGE = 195l         //! a context whose last value rows the attention would load together with the next slot's first

//! what `prompt` leaves in the first slot with the values of the next one's first rows all `half`, a half float's bits
def private left_beside(t : T?; var m : LlmModel?; prompt : array<int64>; half : uint16) : array<uint> {
    let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
    for (nth in range64(own.attentions)) {
        let first = own->slot_rows(own.attentions + nth, 1l, 0l, 16l)
        var inscope halves <- [for (_ in range64(first.bytes / 2l)); half]
        put_bytes(first, unsafe(addr<uint8 const?>(halves[0])))
    }
    return <- left_in(t, m, 0l, 0l, prompt, [long_length(prompt)])
}

def private nothing_of_the_slot_beside(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompt <- of_the_tale(words, 1l, EDGE - 1l)
    var inscope zeros <- left_beside(t, m, prompt, uint16(0))
    var inscope nans <- left_beside(t, m, prompt, uint16(0x7e00))
    t |> equal(mismatch_exact(zeros, nans), 0, "words of {long_length(zeros)} that turn on the next slot's rows")
}

//! the first `rows` rows of `wide` kept for `slot` as a prompt's windows leave them, by the card's own passes
def private windows_kept(var m : LlmModel?; wide : array<float>; start, rows : int64; slot : int64 = 0l) {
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

def private drafts_behind(t : T?; f : DflashFile; var m : LlmModel?; wide : array<float>; start, fed, feed, n : int64; want : DflashSays) : array<int64> {
    var own = unsafe(reinterpret<Qwen35Vulkan?>(m))
    var d = own.block_drafter
    let row = wide_dim(d.file)
    let rows = long_length(wide) / row - fed
    d.seen[0] = DflashSeen(lo = start, to = start)
    windows_kept(m, wide, start, rows)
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
        windows_kept(m, back, at, blocks_rows, 1l)
    }, $(var some; lens) {
        own->draft_blocks(some)
        return <- [for (i, len in count(), lens); [for (r in range64(len)); own.guess[int64(i) * 2l * STEP_ROWS + r]]]
    })
    own.idle |> push_from(own.spent)        // the reading waited for them
    own.spent |> clear()
    return <- picks
}

[test(description = "eight streams of 4096 tokens say what each says alone, near ties aside, in any windows, far into a context, after a step nobody takes and from whatever is kept of others", timeout = 240)]
def test_eight_streams(t : T?) {
    eight_streams(t, [("streams begun and ended with no prompt read take no more commands than the streams there are", @@cancelled)])
}

[test(description = "a file in Q4_K_M says what each of eight streams says alone, whatever the windows", timeout = 120)]
def test_another_format(t : T?) {
    eight_of_q4_k(t)
}

//! ends a stream that read its whole prompt: the states it would go on from, and the logits of its last row
def private stands_on(var m : LlmModel?; id : int64) : array<array<float>> {
    let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
    var all <- g_home->goes_on_from(m, id, -1l)
    all |> push_clone(own.book.slots[held(own.book, id)].s.logits)
    m->end(id, StreamEnd())
    return <- all
}

//! one short of the prompts a full window has: the driver forgets a full one's as it goes
def private a_window_of_many(t : T?; var m : LlmModel?; words : ModelText) {
    prompts_of_one_window(t, m, words, 15l, $ => length(unsafe(reinterpret<Qwen35Vulkan?>(m)).segs)) $(id : int64) => <- stands_on(m, id)
}

[test(description = "twenty streams, more than a step's kernels or a window's take, say what each says among eight, and fifteen prompts that end in one window leave each stream where a window of its own does", timeout = 120)]
def test_twenty_streams(t : T?) {
    ask_model(t, MODEL, LlmSettings(ctx = 512l, streams = 20l, checkpoints = 1l), [("each says what it says among eight", @@twenty_as_eight),
        ("fifteen prompts in one window", @@a_window_of_many)])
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
    pictures(t)
}

[test(description = "a tower's file with no image is what is still to bake; the driver bakes it, and refuses the model for a tower that sees for another", timeout = 60)]
def test_tower_image(t : T?) {
    tower_image(t, "vulkan")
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

[test(description = "up to four streams draft together, each saying what it says alone, near ties aside, with drafts of the lowest ids and of every id", timeout = 240)]
def test_four_draft(t : T?) {
    four_draft(t)
}

[test(description = "four streams draft together, short ones beside long ones, five and eight take steps, and each says what it says in steps", timeout = 240)]
def test_eight_draft(t : T?) {
    eight_draft(t, [("a prompt leaves the same state to the bit whoever had its slot before", @@nothing_of_the_slot_before)])
}

[test(description = "a prompt that fills a context of no whole sixteens leaves the same state to the bit whatever the next slot holds", timeout = 120)]
def test_edge_of_a_slot(t : T?) {
    ask_model(t, DRAFTING, LlmSettings(ctx = EDGE, streams = 2l, drafts = 0l), [("... in the first of two slots", @@nothing_of_the_slot_beside)])
}

[test(description = "of nineteen streams the three past a step draft together, of nine those left as the others end, and each says what it says in steps", timeout = 120)]
def test_nineteen_draft(t : T?) {
    nineteen_draft(t)
}

[test(description = "a conversation that went on in rounds is taken up in place, from a copy, from the extra cache and from its file as if read afresh, near ties aside", timeout = 120)]
def test_drafts_and_the_cache(t : T?) {
    drafts_and_the_cache(t)
}

[test(description = "with one slot a conversation in rounds comes back from the extra cache, a constraint is fed each token once, and a file has nothing of the one before", timeout = 120)]
def test_one_slot_drafts(t : T?) {
    one_slot_drafts(t)
}

[test(description = "rounds past eight thousand tokens say what steps say, near ties aside, in each format of the cache", timeout = 240)]
def test_far_rounds(t : T?) {
    far_rounds(t)
    far_rounds_in_blocks(t)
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
    four_with_blocks(t)
}

[test(description = "four streams have blocks drafted, short ones beside long ones, and five and eight take steps", timeout = 240)]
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
    blocks_asked_for(t, [most_of_16 = 8l, unserved_head = 512l, unserved_window = 4096l, unserved_rows = 32l])
}

[test(description = "what a start bakes is named: the model's image, its block drafter's, or the one of the two that is missing", timeout = 120)]
def test_blocks_images(t : T?) {
    blocks_images(t, [mapped = false])
}

[test(description = "a block drafter of hashed weights drafts by the numbers the same math in plain floats has, alone and beside other streams' blocks", timeout = 120)]
def test_blocks_by_the_book(t : T?) {
    blocks_by_the_book(t, @@drafts_behind)
}

//! `blk` with the model's file baked for the card, where the box has both
def private with_image(t : T?; blk : block<(path : string) : void>) {
    return if (lacks(t, [MODEL]))
    with_dasllama_jobque_() {
        if (!qwen35_vulkan_image_ready(MODEL, EIGHT)) {
            t |> equal(bake_qwen35_vulkan(MODEL, EIGHT), "", "{MODEL} is baked")
        }
        invoke(blk, MODEL)
    }
}

[test(description = "beside a model whose cache is q8_0 a card refuses one of nvfp4 and takes one of halves and one of q8_0; the first then says what it said, and with both gone nvfp4 is taken", timeout = 120)]
def test_two_formats(t : T?) {
    with_image(t) $(path) {
        var how = LlmSettings(home = "vulkan", ctx = 512l, streams = 1l, kv = KVDtype.q8_0)
        var why = ""
        var first = g_home->load(path, how, why)
        t |> equal(why, "")
        return if (first == null)
        var inscope prompt <- encode_(*(first->text()->words()), PROMPTS[6])
        var inscope alone <- fresh(first, prompt, 24l)
        how.kv = KVDtype.nvfp4
        t |> success(g_home->load(path, how, why) == null)
        t |> success(find(why, "another format") >= 0, "'{why}'")
        for (kv in [KVDtype.f16, KVDtype.q8_0]) {
            how.kv = kv
            why = ""
            var second = g_home->load(path, how, why)
            t |> equal(why, "", "{kv} beside q8_0")
            t |> equal(fresh(first, prompt, 24l), alone, "beside {kv}")
            unsafe {
                delete second
            }
        }
        unsafe {
            delete first
        }
        how.kv = KVDtype.nvfp4
        why = ""
        var last = g_home->load(path, how, why)
        t |> equal(why, "", "nvfp4 on a card no other cache is on")
        unsafe {
            delete last
        }
    }
}

[test(description = "a deleted model leaves nothing on the card, however often it is loaded", timeout = 120)]
def test_reloads(t : T?) {
    with_image(t) $(path) {
        let pools = length(g_gpu.desc_pools)
        let bytes = vk_shared_device_bytes(0l)
        for (i in range(4)) {
            var why = ""
            var m = load_qwen35_vulkan(path, EIGHT, why)
            t |> equal(why, "", "load {i}")
            unsafe {
                delete m
            }
            t |> equal(length(g_gpu.desc_pools), pools, "pools of descriptor sets after load {i}")
            t |> equal(vk_shared_device_bytes(0l), bytes, "bytes on the card after load {i}")
        }
    }
}

//! a prompt of few rows leaves its stream alike whether they are multiplied as a step's or as a prompt's
def private few_either_way(t : T?; var m : LlmModel?; words : ModelText) {
    var own = unsafe(reinterpret<Qwen35Vulkan?>(m))
    let raced = own.few_rows
    t |> success(raced >= 0l && raced <= 32l, "{raced} rows go as a step's")
    var inscope tale <- encode_(words, TALE, false)
    for (rows in [1l, 2l, 9l, 16l, 31l, 32l]) {
        var inscope ways <- [for (few in [0l, 32l]); one_window(t, m, own, told(tale, rows, rows), few)]
        stand_alike(t, ways[1], ways[0], 0.05, "{rows} rows")
    }
    own.few_rows = raced
}

def private one_window(t : T?; var m : LlmModel?; var own : Qwen35Vulkan?; prompt : array<int64>; few : int64) : array<array<float>> {
    own.few_rows = few
    let rows = long_length(prompt)
    t |> equal(own->run_of(rows).step, rows <= few, "{rows} rows, up to {few} as a step's")
    opens(m, 0l, prompt, true)
    var inscope one <- [PrefillAsk(id = 0l, rows = rows)]
    m->prefill(one)
    return <- stands_on(m, 0l)
}

//! the model's record names all that its race turns on
def private few_rows_named(t : T?; var m : LlmModel?; _words : ModelText) {
    var own = unsafe(reinterpret<Qwen35Vulkan?>(m))
    let key = few_rows_key(*own)
    let fmt = own.layers[0].out.planes[0].fmt
    own.layers[0].out.planes[0].fmt = fmt == KqFmt.k2 ? KqFmt.k3 : KqFmt.k2
    t |> success(few_rows_key(*own) != key, "another quant of the model has a record of its own")
    own.layers[0].out.planes[0].fmt = fmt
    own.k.knees[int(KqFmt.q8)]++
    t |> success(few_rows_key(*own) != key, "... and the model with a prompt's rows cut otherwise")
    own.k.knees[int(KqFmt.q8)]--
    g_gpu.weights_host = !g_gpu.weights_host
    t |> success(few_rows_key(*own) != key, "... and one whose weights stand in the card's other heap")
    g_gpu.weights_host = !g_gpu.weights_host
    if (own.head) {
        own.join.planes[0].n++
        t |> success(few_rows_key(*own) != key, "... and one whose drafting head has other weights")
        own.join.planes[0].n--
    }
    t |> equal(few_rows_key(*own), key)
}

//! a load goes by the card's record where it has one, races and files the number where it has none, and under a setting that names kernels
//! races and leaves the record alone
def private few_rows_on_record(t : T?; var m : LlmModel?; _words : ModelText) {
    if (!empty(vul_multiply_settings())) {
        t |> skip("{vul_multiply_settings()} is set: no load goes by a record")
        return
    }
    var own = unsafe(reinterpret<Qwen35Vulkan?>(m))
    let key = few_rows_key(*own)
    let raced = own.few_rows
    t |> equal(vk_few_rows(key), raced, "what the load goes by is on record")
    let path = path_join(test_temp_dir(), "few_rows_on_record.json")
    let pinned = g_cm2_splitk
    var races <- take_vk_splits()
    with_put_back(${ g_cm2_splitk = pinned; own.few_rows = raced; put_vk_splits(races); }) {
        t |> success(fwrite(path, "\{\"kernel_library\":\"\",\"runtime\":\{\"metal_tensor\":\"\"\}\}"), "a box's file with no race")
        apply_box_profile_runtime_at(path)
        own.few_rows = 77l
        settle_few_rows(*own)
        t |> success(own.few_rows >= 0l && own.few_rows <= 32l, "raced where there is no record: {own.few_rows}")
        t |> equal(vk_few_rows(key), own.few_rows, "... and put on it")
        t |> success(find(fread(path), "{key}-{own.few_rows}") >= 0, "... and into the box's file")
        let other = own.few_rows == 5l ? 6l : 5l
        set_vk_few_rows(key, other)
        settle_few_rows(*own)
        t |> equal(own.few_rows, other, "what is on record is not raced again")
        g_cm2_splitk = 1l
        settle_few_rows(*own)
        t |> equal(vk_few_rows(key), other, "a race under DASLLAMA_CM2_SPLITK is not the card's")
        apply_box_profile_runtime(path)
    }
    remove(path)
}

[test(description = "a prompt of up to thirty-two rows leaves its stream alike multiplied as a step's rows and as a window's, with a drafting head and without; up to how many rows go as a step's is taken off the card's record of the model, or raced and put there", timeout = 120)]
def test_few_rows(t : T?) {
    for (path, drafts in [MODEL, DRAFTING], [0l, 3l]) {
        ask_model(t, path, LlmSettings(ctx = 512l, streams = 1l, drafts = drafts), [("few rows on record", @@few_rows_on_record),
            ("what the record names", @@few_rows_named), ("few rows either way", @@few_either_way)])
    }
}

//! the made tower on a Vulkan card against the same math in floats, a picture all in one command
def private run_vulkan_tower(t : T?; path : string; s : TowerShape; large : bool) {
    let how = LlmSettings(home = "vulkan", tower = path, picture_cap = 512l)
    let trunk = Qwen35Shape(dim = s.out, rope = 64l)
    var inscope k <- make_vul_kit(WINDOW)
    if (!empty(k.err)) {
        t |> not_run(k.err)
        return
    }
    var inscope own <- open_tower(path, trunk)
    var inscope f <- open_tower_vulkan(how, trunk)
    t |> equal(f.why, "")
    t |> equal(qwen35_tower_vulkan::bake_tower(f), "", "baked")
    t |> equal(qwen35_tower_vulkan::serve_tower(f), "", "served")
    var tower = new Qwen35TowerVulkan(shape = f.shape, cap = cap_of(how))
    tower.file <- f
    vk_as(k.own) $ {
        if (!tower_kernels_there(*tower)) {
            t |> not_run("no Vulkan card whose matrix cores these are")
            unsafe {
                delete tower
            }
            return
        }
        tower.weights <- qwen35_tower_vulkan::tower_image_room(tower.file)
        tower.lay_weights(k)
        var most = 0l
        tower.each_mul() $(what) {
            t |> equal(refuse_mul(k, what, STEP_ROWS), "")
            most = max(most, mul_scratch(k, what))
        }
        var count = VulBump()
        tower.lay_scratch(count)
        var b = VulBump(dev = make_device_buf(count.bytes + most + padded_rows(tower.cap) * s.out * 4l + 512l, [soft = true]))
        tower.lay_scratch(b)
        tower.muls = take(b, most)
        tower.made = take_floats(b, padded_rows(tower.cap), s.out)
        t |> equal(tower.take_desk(), "")
        t |> equal(land_vul_kit(k), "")
        land_vul_image(tower.file.weights, tower.weights)
        let host = make_host_buf(tower.made.bytes, false, [cached = true, soft = true])
        check_pictures(t, own, tower.cap, large) $(picture : VisionImage; grid : int2) : float const? {
            let n = tower.to_desk(picture, grid)
            var raw = alloc_transient_cmd()
            var cmd = VulCmd(raw = raw, h = cmd_open(raw, false))
            tower->encode(cmd, k, n) $ {
                cmd_full_barrier(raw)
            }
            cmd_full_barrier(raw)
            cmd_copy_range(raw, tower.made.dev, tower.made.off, host.buf, 0l, rows_of(grid) * s.out * 4l)
            cmd_close(raw)
            submit_wait(raw)
            free_transient_cmd(raw)
            t |> equal(length(cmd.gone), 0, "every kernel was there")
            return unsafe(reinterpret<float const?>(host.mapped))
        }
        destroy_host_buf(host)
        release_device_buf(b.dev)
        unsafe {                            // its buffers are the kit's owner's
            delete tower
        }
    }
    unmap(own.weights)
}

[test(description = "on a Vulkan card a picture's rows are those plain floats make of the same file: heads the attention's kernel takes as they are and heads with zeros behind them, rows of no whole 64s, a feed-forward narrower than a row, pictures inside one slice of the tower's rows and one of two", timeout = 120)]
def test_made_tower_rows(t : T?) {
    with_dasllama_jobque_() {
        each_made_tower(t) $(path; s; large) {
            run_vulkan_tower(t, path, s, large)
        }
    }
}

[test(description = "on KHR matrix cores, and on every card where the setting asks for it, a round's rows take the prompt's kernel from fewer keys than on NVIDIA's own; a setting of 0 or no kernel means never; no card is asked")]
def test_rounds_by_the_setting(t : T?) {
    for (there, khr, asked, past in [true, true, true, true, false], [true, false, false, true, true], [-1l, -1l, 1l, 0l, 1l], [RD_UNSPLIT_POS, RD_WIDE_POS, RD_UNSPLIT_POS, LONG_MAX, LONG_MAX]) {
        t |> equal(rounds_tile_past(there, khr, asked), past, "KHR {khr}, asked {asked}")
    }
}
