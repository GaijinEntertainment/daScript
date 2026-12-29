options gen2
options stack = 1048576
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama_llm/dasllama_llm
require qwen35/qwen35_card
require qwen35/qwen35_file
require qwen35/qwen35_tower
require _made_tower
require strings

// The part that sees, over files made up here: what it reads, and where a picture's rows stand in the trunk. No home and no model file: the rows
// it makes are tested with each home.

[test(description = "a tower's file reads as its shape and its layers, and is refused by name where it is of another kind, sees for another model, has a tensor too few, too many or of a type not read here, or is cut short")]
def test_tower_file(t : T?) {
    with_a_made_tower(t) $(path) {
        let trunk = Qwen35Shape(dim = 192l, rope = 64l)
        let s = made_tower_shape(128l, 2l, 200l, 192l)
        write_tower(t, path, s)
        var inscope f <- open_tower(path, trunk)
        t |> equal(f.why, "")
        t |> equal([f.shape.layers, f.shape.dim, f.shape.ffn, f.shape.heads, f.shape.out, f.shape.places_a_side], [2l, 128l, 200l, 2l, 192l, 5l])
        t |> equal(f.shape.eps, 1.0e-6)
        t |> equal([length(f.layers), length(f.weights.planes)], [2, 34], "twelve planes a layer, ten beside them")
        unmap(f.weights)            // Windows does not rewrite a file that is mapped
        for (other, want in [Qwen35Shape(dim = 256l, rope = 64l), Qwen35Shape(dim = 192l, rope = 32l)], ["sees for a model of 192 values a row, and this one has 256", "this one's turns 32"]) {
            var inscope bad <- open_tower(path, other)
            t |> success(find(bad.why, want) >= 0 && starts_with(bad.why, "made_mmproj.gguf: "), "'{bad.why}'")
            unmap(bad.weights)
        }
        for (wrong, want in [MadeTowerWrong(sort = "gemma3"), MadeTowerWrong(key = "patch_size", said = 14l), MadeTowerWrong(key = "spatial_merge_size", said = 1l), MadeTowerWrong(key = "block_count"),
                MadeTowerWrong(key = "attention.head_count", said = 3l), MadeTowerWrong(mean = 0.48), MadeTowerWrong(not_gelu = true), MadeTowerWrong(without = "v.blk.1.ffn_up.bias"),
                MadeTowerWrong(more = "v.deepstack.5.norm.weight"), MadeTowerWrong(key = "embedding_length", said = 256l), MadeTowerWrong(key = "projection_dim", said = 200l),
                MadeTowerWrong(typed = "mm.0.weight", ggml = GGML_TYPE_Q8_0), MadeTowerWrong(typed = "v.blk.0.ln1.bias", ggml = GGML_TYPE_F16), MadeTowerWrong(cut = 64l)],
                ["a gemma3, not a qwen3vl_merger", "patches of 14 pixels", "blocks of 1 by 1", "block_count is 0", "3 heads in a row of 128", "image_mean is 0.48", "not GELU", "no v.blk.1.ffn_up.bias",
                "does not run: v.deepstack.5.norm.weight", "is not 768 by 256", "multiples of 64 are served",
                "mm.0.weight is stored as Q8_0, and this family reads floats", "v.blk.0.ln1.bias is stored as F16, and this family reads F32", "the file is cut short: v.blk.1.ffn_down.bias"]) {
            write_tower(t, path, s, wrong)
            var inscope bad <- open_tower(path, trunk)
            t |> success(find(bad.why, want) >= 0, "'{bad.why}'")
            unmap(bad.weights)
        }
    }
}

[test(description = "a picture takes a row for each 32 by 32 pixels, eight at least and the cap at the most, in its own shape; one of no size takes none")]
def test_picture_grid(t : T?) {
    t |> equal([for (w, h in [640l, 32l, 2048l, 4096l, 3000l], [480l, 32l, 2048l, 4096l, 200l]); picture_grid(w, h, TOWER_CAP)], [int2(20, 15), int2(3, 3), int2(64, 64), int2(64, 64), int2(94, 6)])
    let tight = picture_grid(3000l, 1500l, 256l)
    t |> success(rows_of(tight) <= 256l && rows_of(tight) > 200l && tight.x > tight.y, "a cap of 256: {tight}")
    let least = rows_of(picture_grid(640l, 480l, 4l))
    t |> success(least >= 1l && least <= 4l, "a cap under the least: {least}")
    t |> equal(picture_grid(0l, 480l, TOWER_CAP), int2(0))
}

[test(description = "the tower's rows go block by block, the four patches of a block one after another")]
def test_patch_order(t : T?) {
    let grid = int2(4, 3)
    let at <- patches_of(grid)
    t |> equal([for (r in range64(rows_of(grid) * 4l)); patch_at(r, grid)], at)
}

[test(description = "text behind a picture goes on from its longer side, a run of a window is all text or one picture's, and a picture's rows turn by the place, the way down and the way across, a pair of each in turn")]
def test_picture_places(t : T?) {
    var inscope spans <- [MediaSpan(at = 5l, n = 12l, grid = int2(4, 3), non_causal = true), MediaSpan(at = 20l, n = 10l, grid = int2(2, 5), non_causal = true)]
    t |> equal([for (row in [0l, 5l, 17l, 19l, 20l, 30l, 31l]); text_place(spans, row)], [0l, 5l, 9l, 11l, 12l, 17l, 18l])
    for (from, rows, want in [0l, 7l, 5l, 18l, 31l], [40l, 4l, 12l, 12l, 3l],
            ["-1:0+5 0:5+12 -1:17+3 1:20+10 -1:30+10 ", "0:7+4 ", "0:5+12 ", "-1:18+2 1:20+10 ", "-1:31+3 "]) {
        var said = ""
        each_run(spans, from, rows) $(span, at, n) {
            said += "{span}:{at}+{n} "
        }
        t |> equal(said, want, "rows {from} to {from + rows}")
    }
    let half = 4l
    let cosines <- [for (i in range(32 * 4)); float(i)]
    let sines <- [for (i in range(32 * 4)); -float(i)]
    var c, s : float[4]
    unsafe {
        picture_rope(addr(c[0]), addr(s[0]), addr(cosines[0]), addr(sines[0]), half, half, 12l, int2(4, 3), 6l)     // the third of the second row
    }
    t |> equal([for (v in c); v], [12.0 * 4.0, 13.0 * 4.0 + 1.0, 14.0 * 4.0 + 2.0, 12.0 * 4.0 + 3.0])
    t |> equal([for (v in s); v], [-48.0, -53.0, -58.0, -51.0])
    // the rows a card takes whole, from the fourth of the prompt to its twenty-fifth
    let table_ <- [for (i in range(32 * 8)); i % 8 < 4 ? float(i / 8 * 4 + i % 8) : -float(i / 8 * 4 + i % 8 - 4)]
    var inscope rows <- [for (_ in range(22 * 8)); 0.0]
    prompt_rope(unsafe(addr(rows[0])), table_, 8l, spans, 3l, 22l)
    for (row, turns in [3, 11, 18, 23], [int3(3), int3(5, 6, 7), int3(10), int3(12, 13, 13)]) {
        var inscope want <- [for (j in range(4)); float(turns[j % 3] * 4 + j)]
        t |> equal([for (j in range(4)); rows[(row - 3) * 8 + j]], want, "row {row}")
        t |> equal([for (j in range(4)); -rows[(row - 3) * 8 + 4 + j]], want, "row {row}'s sines")
    }
}

[test(description = "a tower whose heads are wider than a home's attention takes, or a cap past the family's, is refused with the reason")]
def test_tower_refusals(t : T?) {
    with_a_made_tower(t) $(path) {
        let trunk = Qwen35Shape(dim = 192l, rope = 64l)
        for (widest in [96l, 128l]) {
            write_tower(t, path, made_tower_shape(widest * 4l, 2l, 200l, 192l))
            var inscope wide <- open_tower_as_asked(LlmSettings(tower = path), trunk, widest)
            t |> success(find(wide.why, "a head of {widest * 2l} values: {widest} at the most") >= 0, "'{wide.why}'")
            unmap(wide.weights)
            write_tower(t, path, made_tower_shape(widest * 2l, 2l, 200l, 192l))
            for (cap, want in [4096l, 5000l], ["", "pictures of 5000 tokens: 4096 at the most are served"]) {
                var inscope f <- open_tower_as_asked(LlmSettings(tower = path, picture_cap = cap), trunk, widest)
                t |> equal(f.why, want)
                unmap(f.weights)
            }
        }
    }
}
