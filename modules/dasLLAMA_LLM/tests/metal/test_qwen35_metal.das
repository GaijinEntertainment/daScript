options gen2
options stack = 1048576
options persistent_heap   // a model's memory goes before the next one loads
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_folder.das
require ../_made_qwen35.das
require ../_made_tower.das
require ../_qwen35_chats.das
require ../_qwen35_drafts.das
require ../../../dasLLAMA/tests/_metal_boxes.das
require dasllama/dasllama_common   // apply_box_profile_runtime
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama_metal_memory
require dasllama/dasllama_metal_mul
require dasllama/dasllama_metal_weight_image
require dasllama/dasllama_weight_file
require dasllama/dasllama_weight_image
require qwen35/qwen35_dflash_metal
require qwen35/qwen35_file
require qwen35/qwen35_metal
require qwen35/qwen35_tower
require qwen35/qwen35_tower_metal
require daslib/enum_trait   // a loop over KernelRole
require daslib/f16_cvt   // f16_to_f32
require daslib/strings_boost
require math

// Qwen3.5 on Metal: the checks every home answers to, and what this driver alone has. No other driver is compiled here.

class private OnMetal : Qwen35Home {
    def override const name : string => "metal"
    def override const away : string => ""
    def override const refuses(path : string; how : LlmSettings) : string => refuses_qwen35_metal(path, how)
    def override const image_name(path : string; how : LlmSettings) : string => qwen35_metal_image(path, how)
    def override const image_ready(path : string; how : LlmSettings) : bool => qwen35_metal_image_ready(path, how)
    def override const bake(path : string; how : LlmSettings) : string => bake_qwen35_metal(path, how)
    def override const load(path : string; how : LlmSettings; var why : string&) : LlmModel? => load_qwen35_metal(path, how, why)
    def override const slot_of(m : LlmModel?; id : int64) : Slot? {
        var own = unsafe(reinterpret<Qwen35Metal?>(m))
        return unsafe(addr<Slot?>(own.book.slots[held(own.book, id)]))
    }
    def override const cut_of(m : LlmModel?) : ContextCut => unsafe(reinterpret<Qwen35Metal?>(m))->context_cut()
    def override const drafter_rows(m : LlmModel?; id : int64) : range64 {
        let own = unsafe(reinterpret<Qwen35Metal?>(m))
        let span = own.block_drafter.seen[held(own.book, id)]
        return range64(span.lo, span.to)
    }
    def override const weight_bytes(m : LlmModel?) : uint64 => unsafe(reinterpret<Qwen35Metal?>(m)).weights.bytes
    def override const goes_on_from(m : LlmModel?; id, save : int64) : array<array<float>> {
        var all : array<array<float>>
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
    def override const ring_rows(m : LlmModel?; id, rows : int64) : array<uint> {
        var all : array<uint>
        var own = unsafe(reinterpret<Qwen35Metal?>(m))
        land(own.gpu.sent)
        let ring = own.ring_of(held(own.book, id))
        let words = rows * kv_dim(own.block_drafter.shape) / 2l
        for (at in [0ul, own.block_drafter.ring_half()]) {
            let from = unsafe(reinterpret<uint const?>(host_at(ring + at)))
            all |> push_from([for (i in range64(words)); unsafe(from[i])])
        }
        return <- all
    }
}

[init]
def private this_home {
    g_home = new OnMetal()
}

var private g_tiles_won = false

def private one_block_a_pass(t : T?; var m : LlmModel?; _words : ModelText) {
    let own = unsafe(reinterpret<Qwen35Metal?>(m))
    t |> equal([own.round_rows, own.block_drafter.blocks, own.step_rows], g_tiles_won ? [16l, 4l, 32l] : [8l, 1l, 8l], "rows of a round, blocks at once, a step's room")
}

//! `blk` with the crowns a list has, and every load inside it
def private with_pins(crowns : string; blk : block<void>) {
    let own = get_metal_tensor_crowns()
    pin_metal_tensor_crowns(crowns)
    invoke(blk)
    unpin_metal_tensor_crowns()
    set_metal_tensor_crowns(own)
}

//! `blk` on a box whose races of a step's rows one tile won in every format, and on one where it lost them all. Up to eight rows that tile is the matrix
//! unit's, which a GPU without one does not compile: there it loses them, and a window's tile wins
def private either_step_race(blk : block<void>) {
    apply_box_profile_runtime()
    let unit = box_has_matrix_unit()
    for (won in [false, true]) {
        with_pins(get_metal_tensor_crowns()) {
            for (f in metal_formats()) {
                for (rows in range64(3l, METAL_STEP_ROWS + 1l)) {
                    hold_metal_tensor_race(step_tile_crown(f, rows), won && (unit || rows > ROWS_A_PASS))
                    hold_metal_tensor_race(step_tile_crown(f, StepRace(rows = rows, window = true)), won && !unit)
                }
            }
            g_tiles_won = won
            invoke(blk)
        }
    }
}

//! what a Metal card drafts in one round, a block for each of `team`: its slot, the token fed, that one's position and how many are to follow it
def private team_drafts(var m : LlmModel?; team : array<int4>) : array<array<int64>> {
    var own = unsafe(reinterpret<Qwen35Metal?>(m))
    var inscope asks <- [for (b, i in team, count());
        BlockAsk(slot = int64(b.x), ring = own.ring_of(int64(b.x)), feed = int64(b.y), pos = int64(b.z), n = int64(b.w), to = own.h.tok + uint64(i * 4) * 4ul)]
    own.enc = open_pass(own.gpu, own.k)
    own.block_drafter.draft(own.enc, asks, own.table_in, own.table_out)
    await_pass(own.gpu)
    let toks = unsafe(reinterpret<uint const?>(host_at(own.h.tok)))
    return <- [for (b, i in team, count()); [for (r in range(1, b.w + 1)); int64(unsafe(toks[i * 4 + r]))]]
}

def private drafts_of(var m : LlmModel?; one : int4) : array<int64> {
    var inscope said <- team_drafts(m, [one])
    return clone_to_move(said[0])
}

//! the rows a Metal card's last pass over blocks left of its block `nth`, past every layer
def private block_rows(m : LlmModel?; nth : int64) : array<float> {
    let d = unsafe(reinterpret<Qwen35Metal?>(m)).block_drafter
    let at = host_at(d->block_of(d.b.x, nth, d.shape.dim))
    return <- [for (i in range64(d.shape.rows * d.shape.dim)); unsafe(at[i])]
}

//! a Metal card's drafter keeps `sides`, slot 0's wide rows and slot 1's: the last `fed` of each out of a step, those before out of one window, slot
//! 0's behind the other's and `between` rows that go into no ring. The first are at positions `start` and `start + PAST`
def private read_metal(var m : LlmModel?; sides : array<array<float>>; start, fed, between : int64) {
    var own = unsafe(reinterpret<Qwen35Metal?>(m))
    var d = own.block_drafter
    let row = wide_dim(d.file)
    let rows = long_length(sides[0]) / row - fed
    var inscope read <- [for (slot in [1l, 0l]);
        DflashRun(slot = slot, ring = own.ring_of(slot), row0 = (1l - slot) * (rows + between), rows = rows, pos = start + slot * PAST)]
    for (r in read) {
        let wide & = unsafe(sides[r.slot])
        d.seen[r.slot] = DflashSeen(lo = r.pos, to = r.pos)
        d.rope_into(r.row0, r.pos, rows, false)
        var halves = unsafe(reinterpret<float16?>(host_at(d.window.wide.half + uint64(r.row0 * row) * 2ul)))
        for (i in range64(rows * row)) {
            unsafe(halves[i]) = float16(wide[i])
        }
    }
    own.enc = open_pass(own.gpu, own.k)
    d.keep_window(own.enc, read)
    await_pass(own.gpu)
    for (r in read) {
        let wide & = unsafe(sides[r.slot])
        d.next_turn()
        for (i in range64(fed)) {
            d.rope_into(i, r.pos + rows + i, 1l, true)
        }
        unsafe {
            memcpy(host_at(d.step.wide.f32), addr(wide[rows * row]), fed * row * 4l)
        }
        var inscope stepped <- [DflashRun(slot = r.slot, ring = own.ring_of(r.slot), rows = fed, pos = r.pos + rows)]
        own.enc = open_pass(own.gpu, own.k)
        d.keep_step(own.enc, stepped, fed)
        await_pass(own.gpu)
    }
    d.next_turn()
}

//! what the last walk over one block of `n` drafts had: their shortlists with the logits, and the rows in the selector's width
def private walk_says(d : Qwen35DflashMetal?; n : int64) : DflashSays {
    unsafe {
        let ids = reinterpret<uint const?>(host_at(d.b.ids))
        let vals = reinterpret<float const?>(host_at(d.b.vals))
        let narrowed = reinterpret<float const?>(host_at(d.b.narrowed))
        return <- DflashSays(ids <- [for (i in range64(n * d.shape.top)); int64(ids[i])], vals <- [for (i in range64(n * d.shape.top)); vals[i]],
            narrowed <- [for (i in range64(n * d.shape.rank)); narrowed[i]])
    }
}

//! the picks of the block whose drafts stand from row `row0` of the last walk's on follow from its own shortlists, and those are `want`'s
def private by_its_walk(t : T?; f : DflashFile; d : Qwen35DflashMetal?; picks : array<int64>; want : DflashSays; row0, feed : int64) {
    unsafe {
        by_its_own(t, f, picks, want, FLOATS_OUT, reinterpret<uint const?>(host_at(d.b.ids)) + row0 * d.shape.top,
            reinterpret<float const?>(host_at(d.b.vals)) + row0 * d.shape.top, reinterpret<float const?>(host_at(d.b.narrowed)) + row0 * d.shape.rank, feed)
    }
}

//! a block's rows are within `bar` of the largest of `want`
def private near_rows(t : T?; rows, want : array<float>; bar : float; what : string) {
    var apart, most = 0.0
    for (x, y in rows, want) {
        apart = max(apart, abs(x - y))
        most = max(most, abs(y))
    }
    t |> success(most > 0.0 && apart <= bar * most, "{what}: {apart} apart of {most}")
}

//! slot 0 has `wide`, slot 1 the same rows back to front, `PAST` positions further on: two to four blocks of the two slots draft in one round,
//! each what it drafts alone, or by shortlists and rows near its own alone where several go through the layers at once
def private drafts_behind(t : T?; f : DflashFile; var m : LlmModel?; wide : array<float>; start, fed, feed, n : int64; want : DflashSays) : array<int64> {
    let own = unsafe(reinterpret<Qwen35Metal?>(m))
    let d = own.block_drafter
    let row = wide_dim(d.file)
    let all = long_length(wide) / row
    t |> equal(d.blocks, g_tiles_won || (own.k.rows8 && f.shape.rank == 256l) ? 4l : 1l, "the blocks that go through the layers at once: one where a reading of the weights takes no more than eight rows")
    var inscope sides <- [clone_to_move(wide), [for (i in range64(all * row)); wide[(all - 1l - i / row) * row + i % row]]]
    let asks = [for (i in range(2)); int4(i, int(feed) + i, int(start + all + int64(i) * PAST), 3 - i)]
    read_metal(m, sides, start, fed, 0l)
    var inscope rows_adjoining : array<array<float>>
    rows_adjoining |> reserve(length(asks))
    for (one in asks) {
        var inscope _ <- drafts_of(m, one)
        rows_adjoining |> emplace(block_rows(m, 0l))
    }
    read_metal(m, sides, start, fed, 5l)
    var inscope rows_alone : array<array<float>>
    rows_alone |> reserve(length(asks))
    var inscope alone : array<DflashSays>
    alone |> reserve(length(asks))
    var inscope lone_drafts : array<array<int64>>
    lone_drafts |> reserve(length(asks))
    for (one in asks) {
        lone_drafts |> emplace(drafts_of(m, one))
        rows_alone |> emplace(block_rows(m, 0l))
        alone |> emplace(walk_says(d, int64(one.w)))
    }
    for (i in range(2)) {
        near_rows(t, rows_adjoining[i], rows_alone[i], 5.0e-3, "slot {i}, the two streams' rows in a window adjoining, against rows between them")
    }
    var inscope picks <- drafts_of(m, int4(0, int(feed), int(start + all), int(n)))
    by_its_walk(t, f, d, picks, want, 0l, feed)
    var bar = g_tiles_won ? 5.0e-3 : 0.0
    if (step_room(ROWS_A_PASS, own.box) > ROWS_A_PASS) {
        bar = 5.0e-3        // one block's rows go in a window's tile, and four blocks' by eights
    }
    for (blocks in range(2, int(own.round_rows / 4l) + 1)) {
        var inscope said <- team_drafts(m, [for (i in range(blocks)); asks[i % 2]])
        var row0 = 0l
        for (block_said, i in said, count()) {
            if (d.blocks == 1l) {
                t |> equal(block_said, lone_drafts[i % 2], "block {i} of {blocks} in a round, against itself alone")
                continue
            }
            by_its_walk(t, f, d, block_said, alone[i % 2], row0, int64(asks[i % 2].y))      // the scores come of another kernel there, and a pick swings on their last digits
            row0 += long_length(block_said)
            var inscope rows <- block_rows(m, int64(i))
            near_rows(t, rows, rows_alone[i % 2], bar, "block {i} of {blocks} in a round, its rows against its own alone")
        }
    }
    return <- picks
}

[test(description = "eight streams of 4096 tokens say what each says alone, in any windows, far into a context, after a step nobody takes and from whatever is kept of others", timeout = 240)]
def test_eight_streams(t : T?) {
    eight_streams(t)
}

[test(description = "a file in Q4_K_M says what each of eight streams says alone, whatever the windows", timeout = 120)]
def test_another_format(t : T?) {
    eight_of_q4_k(t)
}

//! out of two Macs' records in `modules/dasLLAMA/performance/records`, some of the races each crowned: an M4 Pro's, and an M1 Max's, where the walks over
//! half floats won. The records are older than the attention's race: its loss is put in here
let private OTHER_MACS = fixed_array("mulmm_bf16,kq_mvb2_k4_r2,kq_rows_k6,kq_rows_iq4xs,kq_rows_iq4nl,kq_rows_q40,-attn_flash_f16_256",
    "hmm_tall,attn_dev,kq_mvb2_k4_r2,kq_rows_iq4xs,kq_rows_half_k4,kq_rows_half_k6,-attn_flash_f16_256")

//! `blk` on a box whose races of three to eight rows a window's tile won in every format; the other races of a step's rows ended as they did, or `alone` =
//! one tile lost them all
def private few_in_window_tiles(alone : bool; blk : block<void>) {
    apply_box_profile_runtime()
    with_pins(get_metal_tensor_crowns()) {
        for (f in metal_formats()) {
            for (rows in range64(3l, METAL_STEP_ROWS + 1l)) {
                if (alone) {
                    hold_metal_tensor_race(step_tile_crown(f, rows), false)
                }
                if (rows <= ROWS_A_PASS) {
                    hold_metal_tensor_race(step_tile_crown(f, StepRace(rows = rows, window = true)), true)
                }
            }
        }
        invoke(blk)
    }
}

//! eight rows go in a window's tile, and a step has room for the thirty-two it writes
def private eight_in_a_window_tile(t : T?; var m : LlmModel?; words : ModelText) {
    var own = unsafe(reinterpret<Qwen35Metal?>(m))
    t |> equal(own.step_rows, 32l, "room for the rows of a window's tile")
    var inscope plans <- own.pass_plans(8l, true, true)
    t |> equal(plans[0].gate_up[0].parts[0].rows, 32l, forms(plans[0].gate_up[0]))
    in_any_windows(t, m, words)
}

[test(description = "with the kernels an M4 Pro's and an M1 Max's races chose, and where a window's tile won a step's few rows, a file in Q4_K_M says what each of eight streams says alone", timeout = 240)]
def test_other_macs(t : T?) {
    for (own in OTHER_MACS) {
        with_pins(own) {
            t |> success(!box_has_matrix_unit())
            eight_of_q4_k(t)
        }
    }
    few_in_window_tiles(false) {
        ask_model(t, MODEL_K, EIGHT, [("few rows in a window's tile", @@eight_in_a_window_tile)])
    }
}

//! a stream of rounds past eight thousand tokens reads the keys once a round where the race's floor is met, and not where it is not
def private rounds_by_floor(t : T?; var m : LlmModel?; words : ModelText) {
    var own = unsafe(reinterpret<Qwen35Metal?>(m))
    t |> equal(own.all_queries, g_env_metal.attn_all > 0 && own.k.rows8, "on a GPU whose lanes these kernels take, as the eight-row ones do")
    return if (!own.all_queries)
    t |> equal(own.all_queries_floor, max(metal_shared_walk_rows(KVDtype.f16), int64(g_env_metal.attn_all)))
    var inscope tale <- encode_(words, STORY)
    var inscope prompt <- [for (i in range64(8300l)); tale[i % long_length(tale)]]
    let raced = own.all_queries_floor
    for (floor, other in [1l, SHARED_WALK_NEVER], ["metal_sq_attn_tile_pk", "metal_sq_attn_all_q"]) {
        own.all_queries_floor = floor
        var away = own.k.kernels?[other] ?? MetalKernel()
        t |> success(away.pso != null, other)
        own.k.kernels |> erase(other)       // a round that asks for it panics
        t |> success(alone(m, prompt, 30l, 16l).drafted > 0l, "from {floor} rows on, without {other}")
        own.k.kernels[other] = away
    }
    own.all_queries_floor = raced
}

[test(description = "a prompt's attention goes by the kernels the box's race of them names, a round reads its keys once from as many rows as another race says, and a load runs the races of a step's rows the tune file lacks", timeout = 120)]
def test_raced_attention(t : T?) {
    let race = attn_flash_crown(KVDtype.f16, 256l)
    apply_box_profile_runtime()
    let unit_tiles_won = box_has_matrix_unit()
    for (won in [false, true]) {
        continue if (won && !unit_tiles_won)        // such a GPU does not compile the winner
        with_pins("{unit_tiles_won ? "" : "-"}mulmm_q8,{won ? "" : "-"}{race}") {
            with_model(t, DRAFTING, LlmSettings(ctx = 8600l, streams = 1l)) $(var m; words) {
                let own = unsafe(reinterpret<Qwen35Metal?>(m))
                let unit = won && own.k.flash
                t |> equal(own.tiles.back, unit ? AttnSplitBackEnd.matrix_unit : AttnSplitBackEnd.simdgroup)
                t |> equal(own.tiles.entry, unit ? "metal_attn_flash_split256" : "metal_attn_flash_sg256")
                t |> equal(own.k.flash_asked, won, "a race that was lost asks for no probe")
                none_of_the_unit(t, own.k)
                t |> equal(metal_tensor_raced(step_tile_crown(KqFmt.q8, 32l)), tune_policy_keeps_crowns(tune_policy_env()), "a load runs the races of a step's rows the tune file lacks")
                if (!won) {
                    rounds_by_floor(t, m, words)
                }
            }
        }
    }
}

[test(description = "under the settings of a GPU with no matrix unit no race's winner and no probe names one of the unit's kernels")]
def test_the_unit_off(t : T?) {
    apply_box_profile_runtime()
    var inscope kit <- make_kit()
    let box = box_picks(kit)
    let unit = [for (f in metal_formats()); f; where unit_tiles(f, box)]
    if (g_env_metal.tensor) {
        t |> equal(has_value(unit, KqFmt.q8), metal_tensor_crowned("mulmm_q8"), "the GPU as it is, by its races")
    } else {
        t |> equal(length(unit), 0)
        t |> success(!kit.rows8, "DASLLAMA_METAL_ROWS_MT=0 goes with it")
        t |> equal(attn_back_end(kit, KVDtype.f16, 256l), AttnSplitBackEnd.simdgroup)
        t |> equal(g_env_metal.attn_all, 0, "DASLLAMA_METAL_ATTN_ALL=0 goes with it")
    }
}

def private thirty_five_as_eight(t : T?; var m : LlmModel?; words : ModelText) {
    many_as_eight(t, m, words, 35)
}

//! `prompts` end in one pass, and each says what `want` has
def private read_in_one_pass(t : T?; var m : LlmModel?; prompts, want : array<array<int64>>; what : string) {
    var inscope said <- greedy(m, prompts, 12l, 128l)
    t |> equal(length(unsafe(reinterpret<Qwen35Metal?>(m)).segs), length(prompts), "every prompt ends in one pass")
    for (x, y, i in said, want, count()) {
        t |> equal(x, y, "prompt {i}, {what}")
    }
}

//! a pass that ends thirty-one prompts, whose attention goes all at once or, with room for no more partial sums, five streams at a time: each says what it
//! says among eight
def private thirty_one_prompts(t : T?; var m : LlmModel?; words : ModelText) {
    var own = unsafe(reinterpret<Qwen35Metal?>(m))
    var inscope tale <- encode_(words, TALE, false)
    var inscope prompts <- [for (i in range64(31l)); told(tale, i, 280l)]
    var inscope want : array<array<int64>>
    want |> reserve(31)
    for (first in [0, 8, 16, 24]) {
        var inscope eight <- [for (i in range(first, min(first + 8, 31))); clone_to_move(prompts[i])]
        var inscope said <- greedy(m, eight, 12l, 128l)
        want |> push_clone_from(said)
    }
    read_in_one_pass(t, m, prompts, want, "all at once")
    let room = own.w.part_bytes
    let part = own.partial_bytes(own.segs[0])
    t |> success(part > 0ul && 31ul * part <= room, "each has partial sums, {part} bytes, and there is room for all")
    own.w.part_bytes = 5ul * part
    read_in_one_pass(t, m, prompts, want, "five at a time")
    own.w.part_bytes = room
}

//! a load compiles no multiply of the matrix unit where the box's races and the probe of the eight-row kernels gave it none
def private none_of_the_unit(t : T?; k : MetalKit) {
    return if (box_has_matrix_unit() || k.rows8)
    for (r in type<KernelRole>) {
        let c = kernel_cell(KqFmt.q8, r)
        t |> success(!key_exists(k.kernels, c.entry) || find(c.source, "mpp::tensor_ops") < 0, "{r} is a kernel of the matrix unit")
    }
}

//! a step of twenty rows goes the way its race ended
def private twenty_by_the_race(t : T?; var m : LlmModel?; words : ModelText) {
    var own = unsafe(reinterpret<Qwen35Metal?>(m))
    none_of_the_unit(t, own.k)
    let tiles = unit_tiles(KqFmt.q8, own.box) ? fixed_array(MulForm.tile, MulForm.split) : fixed_array(MulForm.plain, MulForm.plain_split)
    var inscope plans <- own.pass_plans(20l, true, true)
    t |> equal(has_value(tiles, plans[0].gate_up[0].parts[0].form), g_tiles_won, forms(plans[0].gate_up[0]))
    twenty_as_eight(t, m, words)
}

[test(description = "twenty streams in one step and thirty-five, more than a step takes, say what each says among eight, and so do thirty-one whose prompts end in one pass, twenty by whichever form won the box's race of so many rows, with no kernel of a matrix unit where the box has none, and twenty drawn by a sampler what they say drawn from whole rows, their steps sent ahead of the asking", timeout = 240)]
def test_many_streams(t : T?) {
    ask_model(t, MODEL, LlmSettings(ctx = 512l, streams = 35l, checkpoints = 1l), [("twenty", @@twenty_as_eight), ("thirty-five", @@thirty_five_as_eight), ("twenty drawn by a sampler", @@twenty_drawn),
        ("thirty-one prompts read in one pass, their attention at once and in turns", @@thirty_one_prompts)])
    either_step_race() {
        ask_model(t, MODEL, LlmSettings(ctx = 512l, streams = 20l, checkpoints = 1l), [(g_tiles_won ? "twenty in one tile" : "twenty by eights", @@twenty_by_the_race)])
    }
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
    tower_image(t, "metal")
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

//! the smallest model as MLX publishes it (`mlx-community`), whose format two rows have fused kernels in
let private MODEL_MLX = path_join(MODELS, "Qwen3.5-0.8B-4bit")

//! the race of a step of `DRAFTING`, one row by the fused kernels and by separate ones
let private STEP_RACE = fused_race_name("qwen35_q8_1024x24", 1l)

[test(description = "steps, rounds and steps of two streams say by the fused kernels what they say by separate ones, the drafting head's too, and the box goes by what it raced", timeout = 240)]
def test_fused_rows(t : T?) {
    with_model(t, DRAFTING, LlmSettings(ctx = 1024l, streams = 2l)) $(var m; words) {
        var own = unsafe(reinterpret<Qwen35Metal?>(m))
        t |> success(metal_tensor_raced(STEP_RACE), "{STEP_RACE} has been run")
        t |> equal([own->fuses(1l), own.head_fused == 1u], [!metal_tensor_crowned(STEP_RACE), !metal_tensor_crowned(STEP_RACE)], "{STEP_RACE} is gone by, by the head too")
        for (by_fused in [true, false]) {
            own->raced_step(1l, by_fused)
            t |> equal(own->fuses(1l), by_fused, "a raced step goes the way it is told")
            land(own.gpu.sent)
        }
        by_each_side(t, m, [encode_(words, STORY), encode_(words, DAYS)], ["no row fused", "one row fused"]) $(nth) {
            own.fused = [0u, 1u][nth]
            own.head_fused = own.fused
        }
    }
    with_made_drafter(t, MODEL_MLX, made_shape(1024l, 0l), MadeWrong(), 0l, false, LlmSettings(ctx = 1024l, streams = 2l, drafts = 1l)) $(var m; words; _drafter) {
        var own = unsafe(reinterpret<Qwen35Metal?>(m))
        by_each_side(t, m, [encode_(words, OVER_AND_OVER), encode_(words, STORY)], ["no row fused", "one row fused", "two rows fused"]) $(nth) {
            own.fused = [0u, 1u, 3u][nth]
        }
    }
}

[test(description = "a model steps by the fused kernels where the box's race of its step went for them and by separate ones where it went against them", timeout = 60)]
def test_fused_race_obeyed(t : T?) {
    apply_box_profile_runtime()
    for (apart_won in [false, true]) {
        with_crowns(get_metal_tensor_crowns()) {
            hold_metal_tensor_race(STEP_RACE, apart_won)
            with_model(t, DRAFTING, LlmSettings(ctx = 1024l, streams = 1l)) $(var m; _words) {
                t |> equal(unsafe(reinterpret<Qwen35Metal?>(m))->fuses(1l), !apart_won)
            }
        }
    }
}

[test(description = "two streams that draft say what steps say, near ties aside, beside a neighbour, up to a stop token and from the checkpoints one window leaves", timeout = 240)]
def test_two_draft(t : T?) {
    two_draft(t)
}

[test(description = "up to four streams draft together, each saying what it says alone, with drafts of the lowest ids and of every id, by the box's own kernels and with a window's tile for a step's few rows", timeout = 240)]
def test_four_draft(t : T?) {
    four_draft(t)
    few_in_window_tiles(false) {
        four_draft(t)
    }
}

[test(description = "four streams draft together, short ones beside long ones, five and eight take steps, and each says what it says in steps", timeout = 240)]
def test_eight_draft(t : T?) {
    eight_draft(t)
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

[test(description = "rounds past eight thousand tokens say what steps say, near ties aside, in each format of the cache", timeout = 240)]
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

[test(description = "a block drafter's drafts stand beside a cache in blocks, and with weights that take eight rows a reading, or thirty-two where the box's races have it so", timeout = 120)]
def test_blocks_and_formats(t : T?) {
    either_step_race() {
        blocks_and_formats(t, [("the rows of a round and the blocks that go through at a time are what one reading of the weights takes", @@one_block_a_pass)])
    }
}

//! `share` = eight rows of a round cost well under eight steps on this box: two streams draft then, else one alone
def private lone_drafts(t : T?; share : bool) {
    for ((drafts, most, two_draft) in [(-1l, share ? 8l : 4l, share), (7l, 8l, true)]) {
        with_made_drafter(t, MODEL_K, made_shape(1024l, 0l), MadeWrong(), 0l, false, LlmSettings(ctx = 512l, streams = 2l, drafts = drafts)) $(var m; words; drafter) {
            var inscope f <- open_dflash_metal(LlmSettings(drafter = drafter), unsafe(reinterpret<Qwen35Metal?>(m)).shape)
            with_crowns("") {
                let refusal = refuse_join(f, box_picks(false, false))
                t |> success(find(refusal, "macOS 26") >= 0, "'{refusal}'")
            }
            var inscope prompts <- [for (_ in range(2)); encode_(words, OVER_AND_OVER)]
            t |> equal(alone(m, prompts[0], 40l, 16l).most, most, "one stream, {drafts} in the settings")
            var inscope said <- together_as_steps(t, m, prompts, [40l, 40l], [16l, 16l], "two streams, {drafts} in the settings")
            t |> equal(said[0].drafted > 0l, two_draft, "two streams: {said[0].drafted} drafts, {drafts} in the settings")
        }
    }
}

[test(description = "where each row of a round costs the GPU near a step, one stream alone has drafts and three at most, unless the settings say how many; on a system that multiplies no half floats a block drafter is refused, and told why", timeout = 120)]
def test_lone_drafts(t : T?) {
    apply_box_profile_runtime()         // the races' winners
    var inscope kit <- make_kit()
    with_pins(get_metal_tensor_crowns()) {
        for (f in metal_formats()) {
            for (rows in range64(3l, ROWS_A_PASS + 1l)) {
                hold_metal_tensor_race(step_tile_crown(f, StepRace(rows = rows, window = true)), false)
            }
        }
        lone_drafts(t, kit.rows8 || metal_tensor_crowned("kq_mulmm_k4") || metal_tensor_crowned("kq_rows_half_k4"))
    }
    few_in_window_tiles(false) {
        lone_drafts(t, true)
    }
}

[test(description = "a block drafter drafts as many as the settings say, is not loaded where they say none, and is refused where the home has no kernels for it", timeout = 120)]
def test_blocks_asked_for(t : T?) {
    blocks_asked_for(t, [most_of_16 = 0l, unserved_head = 64l, unserved_window = 100l, unserved_rows = 16l])
}

[test(description = "what a start bakes is named: the model's image, its block drafter's, or the one of the two that is missing", timeout = 120)]
def test_blocks_images(t : T?) {
    blocks_images(t, [mapped = true])
}

[test(description = "a block drafter of hashed weights drafts by the numbers the same math in plain floats has, alone and beside other streams' blocks", timeout = 120)]
def test_blocks_by_the_book(t : T?) {
    either_step_race() {
        blocks_by_the_book(t, @@drafts_behind)
    }
    g_tiles_won = false
    few_in_window_tiles(true) {
        blocks_by_the_book(t, @@drafts_behind)
    }
}

[test(description = "an extra cache in main memory is refused with the reason: there is one memory for it all", timeout = 60)]
def test_extra_host_refused(t : T?) {
    extra_host_refused(t)
}

[test(description = "a file the reader takes and Metal's kernels do not is refused for what the kernels lack: a head, a state, taps, key heads, the last layer, a growing state, a gate's own scale, a format")]
def test_made_files_refused(t : T?) {
    refused_by(t, true, @(f : Qwen35File) => refuse_qwen35_metal(f))
}

//! what plane `at` of a served Metal image holds, as values
def private image_values(f : WeightFile; at : int) : array<float> {
    let p = f.planes[at]
    let base = unsafe(reinterpret<uint8 const?>(f.shards[0].base))
    var out : array<float>
    out |> resize(p.values)
    unsafe {
        if (p.fmt == KqFmt.q8) {
            for (i in range64(p.values)) {
                let blk = base + int64(p.off) + i / 32l * 34l
                out[i] = float(*reinterpret<int8 const?>(blk + 2l + i % 32l)) * f16_to_f32(uint(*reinterpret<uint16 const?>(blk)))
            }
            return <- out
        }
        let b = metal_plane_bytes(p.fmt, p.values)
        var inscope quants, scales : array<uint8>
        quants |> resize(b.quants)
        scales |> resize(b.scales)
        memcpy(addr(quants[0]), base + int64(p.off), b.quants)
        memcpy(addr(scales[0]), base + int64(p.scales), b.scales)
        coded_values(p, quants, scales, out)
    }
    return <- out
}

//! the made tower on the card against the same math in floats; `unit_attention` = the attention's race went to the matrix unit's kernel, which this GPU has to run
def private run_metal_tower(t : T?; path : string; s : TowerShape; large, unit_attention : bool) {
    let how = LlmSettings(home = "metal", tower = path, picture_cap = 512l)
    var inscope f <- open_tower_metal(how, Qwen35Shape(dim = s.out, rope = 64l))
    t |> equal(f.why, "")
    var inscope own <- open_tower(path, Qwen35Shape(dim = s.out, rope = 64l))        // the file's own floats: once served `f` is the image's
    t |> equal(qwen35_tower_metal::bake_tower(f), "", "baked")
    t |> equal(qwen35_tower_metal::serve_tower(f), "", "served")
    var k <- make_kit()
    add_tower_kernels(k, f)
    if (!empty(k.err)) {
        t |> not_run("no Metal device whose kernels these are: {k.err}")
        return
    }
    var w : MetalWeights
    t |> equal(map_weights(w, k.dev, f.weights), "")
    var tower = new Qwen35TowerMetal(shape = f.shape, cap = cap_of(how), k = unsafe(addr(k)), box = box_picks(k))
    tower.file <- f
    tower.lay_weights(w, 0)
    t |> equal(tower.back, unit_attention ? AttnSplitBackEnd.matrix_unit : AttnSplitBackEnd.simdgroup, "the race's winner")
    var most = 0ul
    tower.each_plans() $(plans) {
        most = max(most, muls_scratch(plans))
        if (!muls_served(plans)) {
            t |> failure("a multiply with no kernel")
        }
    }
    var size = MetalBump()
    tower.lay_scratch(size)
    var b = MetalBump(buf = metal_new_buffer(k.dev, size.top + most + 512ul + uint64(tower.cap * s.out) * 4ul))
    tower.lay_scratch(b)
    b.at = b.top
    tower.muls = take(b, most)
    tower.rows = take_floats(b, tower.cap, s.out)
    var gpu : MetalPass
    gpu.wired = wire_buffers(k.dev, w, b.buf, b.buf)
    check_pictures(t, own, tower.cap, large) $(picture : VisionImage; grid : int2) : float const? {
        tower->encode(gpu, picture, grid)
        return unsafe(reinterpret<float const?>(host_at(tower.rows)))
    }
    unmap(own.weights)
    unsafe {
        delete tower
    }
}

[test(description = "on Metal a picture's rows are those plain floats make of the same file, for a head the attention's kernel takes as it is and for one it takes with zeros behind it, a feed-forward narrower than a row, small pictures, larger ones, and one that is no whole blocks", timeout = 120)]
def test_made_tower_rows(t : T?) {
    apply_box_profile_runtime()         // the races' winners
    with_dasllama_jobque_() {
        each_made_tower(t) $(path; s; large) {
            let unit = box_has_matrix_unit()
            let races = [attn_flash_crown(KVDtype.f16, 64l), attn_flash_crown(KVDtype.f16, 96l)]
            with_crowns(join([for (r in races); "-{r}"], ",")) {
                run_metal_tower(t, path, s, large, false)
            }
            if (unit) {
                with_crowns(join(races, ",")) {
                    run_metal_tower(t, path, s, large, true)
                }
            }
        }
    }
}

[test(description = "a folder's image on Metal holds its weights as the kernels read them, and is all that is mapped once it is served: halves as Q8_0, NVFP4 as such, MLX's own 4 bits as they are")]
def test_made_folder_image(t : T?) {
    in_a_made_folder(t) $(path) {
        for (kind, fmt in [FolderKind.halves, FolderKind.nvfp4, FolderKind.affine], [KqFmt.q8, KqFmt.nv4, KqFmt.mlx4b]) {
            write_folder(t, path, kind)
            var inscope f <- open_qwen35(path, false, true)
            let own = ImageKind(family = "made", home = "metal", version = 1ul)
            t |> success(needs_image(f.weights) && !image_stands(f.weights, path, own))
            let up = f.layers[1].up
            var inscope want <- plane_values(f.weights, up)
            t |> equal(bake_image(f.weights, path, own), "")
            t |> equal(base_name(image_path("{path}/", own)), "made.made-metal.dlim", "beside the folder, not in it")
            t |> equal(serve_image(f.weights, path, own), "")
            t |> equal(length(f.weights.shards), 1, "the folder is let go")
            let p = f.weights.planes[up]
            t |> equal(p.fmt, fmt)
            var inscope have <- image_values(f.weights, up)
            var far = 0.0
            for (h, w in have, want) {
                far = max(far, abs(h - w))
            }
            t |> success(far <= (kind == FolderKind.halves ? 0.0025 : 1.0e-6), "{kind}: {far} off at the most")
            t |> equal(f32_values(f.weights, f.out_norm)[3], folder_value(folder_tensors(kind)[1], kind, 3l))
            unmap(f.weights)
        }
    }
}
