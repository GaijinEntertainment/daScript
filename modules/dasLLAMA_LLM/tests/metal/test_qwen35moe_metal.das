options gen2
options stack = 1048576
options persistent_heap   // a model's memory goes before the next one loads
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_folder.das
require ../_made_qwen35.das
require ../_qwen35_chats.das
require ../_qwen35_drafts.das
require ../../../dasLLAMA/tests/_metal_boxes.das
require _metal_few_rows
require dasllama/dasllama_common   // apply_box_profile_runtime
require dasllama/dasllama_env   // g_env_metal
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_memory
require dasllama/dasllama_metal_mul
require dasllama/dasllama_metal_routed
require dasllama/dasllama_metal_weight_image
require dasllama/dasllama_weight_file
require dasllama/dasllama_weight_image
require qwen35/qwen35_dflash_metal
require qwen35/qwen35_file
require qwen35/qwen35moe_metal
require daslib/f16_cvt   // f16_to_f32
require daslib/linq   // all

// Qwen3.5 with routed experts on Metal: the checks every home answers to, of the full model. No other driver is compiled here.

//! a row whose last bits round the other way may go through another expert, and then all its logits move: steps of one, two and four rows are apart so
let private NEAR_TIE_EXPERTS = 2.0

class private OnMetal : Qwen35Home {
    def override const name : string => "metal"
    def override const away : string => ""
    def override const repeats : string => " a b c d e f g"         // at a sentence's end this model likes a line of its own as much as the tale
    def override const near_tie(_in_4_bits : bool) : float => NEAR_TIE_EXPERTS
    // with no matrix unit several streams draft only where the settings say how many
    def override const drafts(blocks : bool) : int64 => g_env_metal.tensor ? -1l : blocks ? 7l : 3l
    def override const refuses(path : string; how : LlmSettings) : string => refuses_qwen35moe_metal(path, how)
    def override const image_name(path : string; how : LlmSettings) : string => qwen35moe_metal_image(path, how)
    def override const image_ready(path : string; how : LlmSettings) : bool => qwen35moe_metal_image_ready(path, how)
    def override const bake(path : string; how : LlmSettings) : string => bake_qwen35moe_metal(path, how)
    def override const load(path : string; how : LlmSettings; var why : string&) : LlmModel? => load_qwen35moe_metal(path, how, why)
    def override const slot_of(m : LlmModel?; id : int64) : Slot? {
        var own = unsafe(reinterpret<Qwen35MoeMetal?>(m))
        return unsafe(addr<Slot?>(own.book.slots[held(own.book, id)]))
    }
    def override const cut_of(m : LlmModel?) : ContextCut => unsafe(reinterpret<Qwen35MoeMetal?>(m))->context_cut()
    def override const drafter_rows(m : LlmModel?; id : int64) : range64 {
        let own = unsafe(reinterpret<Qwen35MoeMetal?>(m))
        let span = own.block_drafter.seen[held(own.book, id)]
        return range64(span.lo, span.to)
    }
    def override const weight_bytes(m : LlmModel?) : uint64 => unsafe(reinterpret<Qwen35MoeMetal?>(m)).weights.bytes
    def override const goes_on_from(m : LlmModel?; id, save : int64) : array<array<float>> {
        var all : array<array<float>>
        var own = unsafe(reinterpret<Qwen35MoeMetal?>(m))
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
        var own = unsafe(reinterpret<Qwen35MoeMetal?>(m))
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

[test(description = "eight streams of the model with routed experts say what each says alone, near ties aside, in any windows, far into a context, after a step nobody takes and from whatever is kept of others", timeout = 300)]
def test_routed_eight_streams(t : T?) {
    eight_streams(t, [path = MODEL_ROUTED])
}

[test(description = "with one slot and an extra cache, in each format of the cache, a conversation with the model with routed experts that lost the slot comes back and says what it says fresh, near ties aside", timeout = 300)]
def test_routed_extra_cache(t : T?) {
    extra_cache(t, MODEL_ROUTED)
}

[test(description = "the model with routed experts says what is in a picture its tower reads, however windows cut it, and asks for a picture only where its rows are gone", timeout = 300)]
def test_routed_pictures(t : T?) {
    pictures(t, [path = MODEL_ROUTED, tower = TOWER_ROUTED])
}

[test(description = "two streams whose drafting head has experts too say what steps say, near ties aside, beside a neighbour, up to a stop token and from the checkpoints one window leaves", timeout = 300)]
def test_routed_two_draft(t : T?) {
    two_draft(t, [path = DRAFTING_ROUTED])
}

[test(description = "up to four streams of the model with routed experts draft together, each saying what it says alone, near ties aside", timeout = 300)]
def test_routed_four_draft(t : T?) {
    four_draft(t, DRAFTING_ROUTED)
}

[test(description = "a conversation with the model with routed experts that went on in rounds is taken up in place, from a copy, from the extra cache and from its file as if read afresh, near ties aside", timeout = 300)]
def test_routed_drafts_and_the_cache(t : T?) {
    drafts_and_the_cache(t, DRAFTING_ROUTED)
}

[test(description = "what a block drafter drafts for the model with routed experts is what it says with none, near ties aside, and is taken up in place, from the extra cache and from its file with the drafter's rows", timeout = 300)]
def test_routed_two_with_blocks(t : T?) {
    two_with_blocks(t, MODEL_ROUTED, DRAFTING_ROUTED)
}

[test(description = "up to four streams of the model with routed experts have blocks drafted one after another and together, each saying what it says alone, near ties aside", timeout = 300)]
def test_routed_four_with_blocks(t : T?) {
    four_with_blocks(t, [path = MODEL_ROUTED])
}

[test(description = "far into a context and up to its end the model with routed experts says in rounds what it says in steps, near ties aside", timeout = 300)]
def test_routed_far_rounds(t : T?) {
    far_rounds(t, DRAFTING_ROUTED)
}

//! the routed model's driver, which has no other in this program
def private own_of(m : LlmModel?) : Qwen35MoeMetal? => unsafe(reinterpret<Qwen35MoeMetal?>(m))

let private EIGHT_SHORT = LlmSettings(ctx = 1024l, streams = 8l, checkpoints = 1l)

def private by_these_tiles(t : T?; var m : LlmModel?; words : ModelText) {
    let own = own_of(m)
    let f = own.kinds[0].experts.gate
    let race = "moe_mulmm_{f}"
    t |> success(!g_env_metal.tensor || metal_tensor_raced(race), "{race} has been run, by the load where no file names it")
    let raced = metal_tensor_crowned(race) ? ExpertTiles.unit : ExpertTiles.unit_few
    t |> equal(own.box.experts[int(f)], own.k.half_tiles ? raced : ExpertTiles.plain, "the tiles of experts in {f}")
    in_any_windows(t, m, words)
}

[test(description = "with the kernels an M4 Pro's and an M1 Max's races chose, and where the box's races of its experts' tiles were lost, won or left to the load, the model with routed experts says what each of eight streams says alone", timeout = 300)]
def test_routed_other_macs(t : T?) {
    for (crowns in OTHER_MACS) {
        with_crowns(crowns) {
            ask_model(t, MODEL_ROUTED, EIGHT_SHORT, [("no race of its experts' tiles on file", @@by_these_tiles)])
        }
    }
    apply_box_profile_runtime()
    for (won in [false, true]) {
        with_crowns(get_metal_tensor_crowns()) {
            hold_metal_tensor_race("moe_mulmm_iq2xxs", won)
            ask_model(t, MODEL_ROUTED, EIGHT_SHORT, [("the race {won ? "won" : "lost"}", @@by_these_tiles)])
        }
    }
}

def private thirty_five_as_eight(t : T?; var m : LlmModel?; words : ModelText) {
    many_as_eight(t, m, words, 35)
}

[test(description = "twenty streams of the model with routed experts in one step and thirty-five, more than a step takes, say what each says among eight", timeout = 300)]
def test_routed_many_streams(t : T?) {
    ask_model(t, MODEL_ROUTED, LlmSettings(ctx = 512l, streams = 35l, checkpoints = 1l), [("twenty", @@twenty_as_eight), ("thirty-five", @@thirty_five_as_eight)])
}

let private NO_QUERY = 12345.0

//! a stream of rounds past eight thousand tokens reads the keys once a round where the race's floor is met, and not where it is not
def private rounds_by_floor(t : T?; var m : LlmModel?; words : ModelText) {
    var own = own_of(m)
    t |> equal(own.all_queries, g_env_metal.attn_all > 0 && own.k.rows8, "on a GPU whose lanes these kernels take, as the eight-row ones do")
    return if (!own.all_queries)
    t |> equal(own.all_queries_floor, max(metal_shared_walk_rows(KVDtype.f16), int64(g_env_metal.attn_all)))
    var inscope tale <- encode_(words, g_home->repeats())
    var inscope prompt <- told(tale, 0l, 8300l)
    let raced = own.all_queries_floor
    for (floor in [1l, SHARED_WALK_NEVER]) {
        own.all_queries_floor = floor
        unsafe(host_at(own.d.queries)[0]) = NO_QUERY
        t |> success(alone(m, prompt, 30l, 16l).drafted > 0l, "from {floor} rows on")
        t |> equal(unsafe(host_at(own.d.queries)[0]) != NO_QUERY, floor == 1l, "from {floor} rows on, a round's queries were laid out for the walk they share")
    }
    own.all_queries_floor = raced
}

[test(description = "the attention of a prompt of the model with routed experts goes by the kernels the box's race of them names, and a round reads its keys once from as many rows as another race says", timeout = 300)]
def test_routed_raced_attention(t : T?) {
    let race = attn_flash_crown(KVDtype.f16, 256l)
    apply_box_profile_runtime()
    let unit = box_has_matrix_unit()
    for (won in [false, true]) {
        continue if (won && !unit)        // such a GPU does not compile the winner
        with_crowns("{unit ? "" : "-"}mulmm_q8,{won ? "" : "-"}{race}") {
            with_model(t, DRAFTING_ROUTED, LlmSettings(ctx = 8600l, streams = 1l)) $(var m; words) {
                let back = won && own_of(m).k.flash ? AttnSplitBackEnd.matrix_unit : AttnSplitBackEnd.simdgroup
                t |> equal(own_of(m).tiles.back, back)
                if (!won) {
                    rounds_by_floor(t, m, words)
                }
            }
        }
    }
}

//! `share` = eight rows of a round cost well under eight steps on this box: two streams draft then, else one alone
def private lone_drafts(t : T?; share : bool) {
    for ((drafts, most, two_draft) in [(-1l, share ? 8l : 4l, share), (7l, 8l, true)]) {
        var own = g_home
        g_home = new AsItIs()
        with_made_drafter(t, MODEL_ROUTED, made_shape(1024l, 0l), MadeWrong(), 0l, false, LlmSettings(ctx = 512l, streams = 2l, drafts = drafts)) $(var m; words; _drafter) {
            var inscope prompts <- [for (_ in range(2)); encode_(words, OVER_AND_OVER)]
            t |> equal(alone(m, prompts[0], 40l, 16l).most, most, "one stream, {drafts} in the settings")
            var inscope said <- together_as_steps(t, m, prompts, [40l, 40l], [16l, 16l], "two streams, {drafts} in the settings")
            t |> equal(said[0].drafted > 0l, two_draft, "two streams: {said[0].drafted} drafts, {drafts} in the settings")
        }
        unsafe {
            delete g_home
        }
        g_home = own
    }
}

//! this home, where the checks leave it to the driver how much is drafted
class private AsItIs : OnMetal {
    def override const drafts(_blocks : bool) : int64 => -1l
}

[test(description = "where each row of a round costs the GPU near a step, one stream of the model with routed experts alone has drafts and three at most, unless the settings say how many", timeout = 300)]
def test_routed_lone_drafts(t : T?) {
    apply_box_profile_runtime()
    var inscope kit <- make_kit()
    with_crowns(get_metal_tensor_crowns()) {
        for (f in metal_formats()) {
            hold_metal_tensor_race(kq_half_crown(f), false)
            for (rows in range64(3l, ROWS_A_PASS + 1l)) {
                hold_metal_tensor_race(step_tile_crown(f, rows), false)
                hold_metal_tensor_race(step_tile_crown(f, StepRace(rows = rows, window = true)), false)
            }
        }
        lone_drafts(t, kit.rows8 || metal_tensor_crowned("kq_mulmm_k4"))
    }
    few_in_window_tiles(false) {
        lone_drafts(t, true)
    }
}

//! four layers of the model with routed experts, in MLX's 4 bits
let private ROUTED_MLX = path_join(MODELS, "Qwen3.6-35B-A3B-4L-MLX-4bit-local")

[test(description = "of a stream alone whose experts' weights are in MLX's 4 bits the drafts past the first are left out once the drafter is less sure of them than it is to be: fewer are fed, and the stream says what it says in steps, near ties aside", timeout = 120)]
def test_routed_unsure_drafts(t : T?) {
    with_made_drafter(t, ROUTED_MLX, made_shape(1024l, 0l), MadeWrong(), 0l, false, LlmSettings(ctx = 1024l, streams = 1l, drafts = 7l)) $(var m; words; _drafter) {
        var own = own_of(m)
        t |> equal([own.unsure, own.block_drafter.least], [0.25, 0.25], "what it is to be sure of with no setting")
        t |> success(all(own.kinds) $(y) => routed_keeps(own.moe, y.experts, 8l), "the kernels leave experts out")
        let word = encode_(words, " auto", false)       // one of the few that so few layers say over and over
        var inscope prompt <- told(word, 0l, 64l)
        var inscope plain <- alone(m, prompt, 100l, 1l)
        // the drafter is 0.3 sure of each draft here, and goes by the product of a draft's and those ahead of it
        for ((least, most) in [(0.0, 8l), (0.014, 4l), (0.048, 3l), (0.16, 2l), (1.5, 2l)]) {
            own.unsure = least
            own.block_drafter.least = least
            var inscope rounds <- alone(m, prompt, 100l, 16l)
            as_steps_say(t, m, prompt, rounds.toks, plain.toks, "as sure as {least}")
            t |> equal(rounds.most, most, "as sure as {least}: the most tokens of an answer, {rounds.accepted} of {rounds.drafted} drafts stood")
        }
    }
}

[test(description = "in MLX's 4 bits a round of one draft and a step of two streams say by the fused kernels what they say by separate ones, near ties aside, and the box goes by what it raced", timeout = 240)]
def test_routed_fused_rows(t : T?) {
    with_made_drafter(t, ROUTED_MLX, made_shape(1024l, 0l), MadeWrong(), 0l, false, LlmSettings(ctx = 1024l, streams = 2l, drafts = 1l)) $(var m; words; _drafter) {
        var own = own_of(m)
        for (rows in range64(1l, 3l)) {
            let name = fused_race_name("qwen35moe_mlx4b_2048x4", rows)
            t |> success(metal_tensor_raced(name), "{name} has been run")
            t |> equal(own->fuses(rows), !metal_tensor_crowned(name), "{name} is gone by")
        }
        let raced = own.fused
        for (by_fused in [true, false]) {
            own->raced_step(1l, by_fused)
            t |> equal(own->fuses(1l), by_fused, "a raced step goes the way it is told")
            land(own.gpu.sent)
        }
        own.fused = raced
        var inscope prompts <- [told(encode_(words, " auto", false), 0l, 64l), encode_(words, g_home->repeats())]
        by_each_side(t, m, prompts, ["no row fused", "one row fused", "two rows fused"]) $(nth) {
            own.fused = [0u, 1u, 3u][nth]
        }
    }
}

//! ... with its drafting head, whose experts are in a format with no fused kernels
let private DRAFTING_MLX = path_join(MODELS, "Qwen3.6-35B-A3B-4L-MTP-MLX-4bit-local")

[test(description = "a drafting head whose formats have no fused kernels runs the separate ones, and drafts the same tokens behind a trunk that fuses two rows as behind one that fuses none", timeout = 120)]
def test_routed_head_behind_fused(t : T?) {
    with_model(t, DRAFTING_MLX, LlmSettings(ctx = 1024l, streams = 1l, drafts = 1l)) $(var m; words) {
        var own = own_of(m)
        t |> equal(own.head_fused, 0u)
        let prompt <- encode_(words, g_home->repeats())
        var drafted : array<array<uint>>
        for (bits in [0u, 3u]) {
            own.fused = bits
            drafted |> emplace([for (n in range64(3l, 11l)); last_draft(m, prompt, n)])
        }
        t |> equal(drafted[0], drafted[1], "the drafts")
        t |> success(any(drafted[0]) $(id) => id != drafted[0][0], "the control: they are not all one token")
    }
}

//! the token the head drafted last, of `n` the stream says in rounds
def private last_draft(var m : LlmModel?; prompt : array<int64>; n : int64) : uint {
    alone(m, prompt, n, 2l)
    unsafe {
        return reinterpret<uint?>(host_at(own_of(m).h.tok))[1]
    }
}

[test(description = "a file the reader takes and Metal's kernels for experts do not is refused for what they lack: a factor an expert, a format, its drafting head's experts' too, so many experts or picks, a width")]
def test_routed_files_refused(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope all <- made_routed()
        var inscope f <- opened(t, path, all, [arch = ARCH_ROUTED])
        f.shape.head = 256l
        f.shape.state = 128l
        f.shape.dim = 256l
        f.shape.ffn = 256l
        f.shape.expert_ffn = 256l
        f.shape.experts = 64l
        let fine = refuse_qwen35moe_metal(f)       // the last thing it asks: the made file's rows are of 32
        t |> success(find(fine, "no Metal kernel multiplies") >= 0, "the control: '{fine}'")
        let s = f.shape
        for (say, experts, picked, ffn in ["100 experts a layer: only whole 64s", "1024 experts a layer", "goes through 0 of 64", "goes through 100 experts", "experts of 96 by 256"], [100l, 1024l, 64l, 128l, 64l],
                [2l, 2l, 0l, 100l, 2l], [256l, 256l, 256l, 256l, 96l]) {
            f.shape.experts = experts
            f.shape.picked = picked
            f.shape.expert_ffn = ffn
            t |> success(find(refuse_qwen35moe_metal(f), say) >= 0, "{say}: '{refuse_qwen35moe_metal(f)}'")
            f.shape = s
        }
        let up = f.layers[1].expert_up
        let was = f.weights.planes[up].fmt
        f.weights.planes[up].fmt = KqFmt.mlx6b
        t |> success(find(refuse_qwen35moe_metal(f), "through the up weights of experts in {format_name(KqFmt.mlx6b)}") >= 0, "'{refuse_qwen35moe_metal(f)}'")
        f.weights.planes[up].fmt = was
        f.layers[1].expert_down_scales = f.layers[1].k_norm
        t |> success(find(refuse_qwen35moe_metal(f), "a factor each") >= 0, "'{refuse_qwen35moe_metal(f)}'")
        unmap(f.weights)
        var inscope head <- made_head()
        add_experts(head, [2])
        all |> push_clone_from(head)
        place(all)
        write_made(t, path, all, [drafts = 1l, arch = ARCH_ROUTED])
        var inscope headed <- open_routed_to_draft(path, LlmSettings(), false) $(_f) => ""
        headed.shape = s
        headed.shape.drafts = true
        t |> success(find(refuse_qwen35moe_metal(headed), "no Metal kernel multiplies") >= 0, "the control: '{refuse_qwen35moe_metal(headed)}'")
        headed.weights.planes[headed.drafter.layer.expert_down].fmt = KqFmt.mlx6b
        t |> success(find(refuse_qwen35moe_metal(headed), "through the down weights of experts in") >= 0, "the drafting head's experts: '{refuse_qwen35moe_metal(headed)}'")
        unmap(headed.weights)
    }
}

[test(description = "a file with routed experts is baked in Q8_0 too, which a dense file is served from as it lies")]
def test_routed_file_is_baked(t : T?) {
    with_a_made_path(t) $(path) {
        var inscope all <- made_routed()
        var inscope f <- opened(t, path, all, [arch = ARCH_ROUTED])
        t |> success(needs_image(f.weights))
        unmap(f.weights)
        var inscope plain <- made_tensors()
        var inscope dense <- opened(t, path, plain)
        t |> success(!needs_image(dense.weights), "the control: a dense one")
        unmap(dense.weights)
    }
}

[test(description = "a folder's image on Metal has a layer's router and the shared expert's gate, which the folder has in 8 bits or 6, as half floats up to whole 64s of rows")]
def test_routed_folder_image(t : T?) {
    in_a_made_folder(t) $(path) {
        write_folder(t, path, FolderKind.affine, FolderWrong(), true)
        var inscope f <- open_qwen35(path, false, false, "", false, ARCH_ROUTED)
        let own = ImageKind(family = "made", home = "metal", version = 1ul)
        t |> equal(bake_image(f.weights, path, own), "")
        t |> equal(serve_image(f.weights, path, own), "")
        var inscope there <- folder_tensors(FolderKind.affine, true)
        for (y, l in f.layers, count()) {
            for (at, name in [y.router, y.shared_gate], ["gate", "shared_expert_gate"]) {
                let p = f.weights.planes[at]
                let x & = unsafe(there[find_index_if(there) $(x) => ends_with(x.name, "layers.{l}.mlp.{name}")])
                let halves = unsafe(reinterpret<uint16 const?>(f32_at(f.weights, at)))
                var far = 0.0
                for (i in range64(wide_of(p.values / p.n) * stored_row(p))) {
                    let want = i < p.values ? folder_value(x, FolderKind.affine, i) : 0.0
                    let half = unsafe(halves[i])
                    far = max(far, abs(f16_to_f32(uint(half)) - want))
                }
                t |> success(far <= 0.004, "layer {l}, {name}: {far} off at the most")      // half floats of up to 16
            }
        }
        unmap(f.weights)
    }
}
