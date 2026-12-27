options gen2
options stack = 1048576
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama_llm/dasllama_llm
require qwen35/qwen35_card
require qwen35/qwen35_file
require qwen35/qwen35_tower
require qwen35/qwen35_tower_cpu
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_cpu_mul
require _made_tower
require ?cuda dasllama/dasllama_cuda_common
require ?cuda dasllama/dasllama_cuda_mul
require ?cuda dasllama/dasllama_cuda_weight_image
require ?cuda qwen35/qwen35_tower_cuda
require ?das_metal dasllama/dasllama_metal_memory
require ?das_metal dasllama/dasllama_metal_mul
require ?das_metal qwen35/qwen35_tower_metal
require ?vulkan dasllama/dasllama_vulkan_common
require ?vulkan dasllama/dasllama_vulkan_mul
require ?vulkan dasllama/dasllama_vulkan_weight_image
require ?vulkan qwen35/qwen35_tower_vulkan
require daslib/fio
require strings
require math

// The part that sees, over files made up here: what it reads, where a picture's rows stand in the trunk, and on each home that has it the
// rows it makes. No model file.

def private in_a_folder(t : T?; body : block<(path : string) : void>) {
    var err = ""
    let dir_ = create_temp_directory("qwen35_tower", err)
    t |> equal(err, "")
    body |> invoke(path_join(dir_, "made_mmproj.gguf"))
    rmdir_rec(dir_)
}

//! `blk` with the file of each shape every home is asked, and of `more`; `large` = the shape to ask the larger pictures of
def private each_made_tower(t : T?; more : array<TowerShape>; blk : block<(path : string; s : TowerShape; large : bool) : void>) {
    var inscope shapes <- [made_tower_shape(128l, 2l, 200l, 192l), made_tower_shape(320l, 4l, 320l, 128l), made_tower_shape(128l, 2l, 64l, 192l)]
    shapes |> push_from(more)
    for (s, i in shapes, count()) {
        in_a_folder(t) $(path) {
            write_tower(t, path, s)
            invoke(blk, path, s, i == 1)
        }
    }
}

def private each_made_tower(t : T?; blk : block<(path : string; s : TowerShape; large : bool) : void>) {
    each_made_tower(t, array<TowerShape>(), blk)
}

[test(description = "a tower's file reads as its shape and its layers, and is refused by name where it is of another kind, sees for another model, has a tensor too few, too many or of a type not read here, or is cut short")]
def test_tower_file(t : T?) {
    in_a_folder(t) $(path) {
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

//! how far `got` is from `want` over all, in parts of the size of `want`
def private off_by(got : float const?; want : array<float>) : float {
    var miss, size = 0.0lf
    for (w, i in want, count()) {
        let d = double(unsafe(got[i]) - w)
        miss += d * d
        size += double(w) * double(w)
    }
    return float(sqrt(miss / size))
}

//! pictures of a few sizes as a card makes them into rows, against the same math in floats over `own`, the file's. That math is nearly all the
//! time this takes, and it grows as the square of a picture's: the largest is for one tower alone, the control for the smallest picture
def private check_pictures(t : T?; own : TowerFile; cap : int64; large : bool; rows_on_card : block<(picture : VisionImage; grid : int2) : float const?>) {
    for (px in [int2(128, 96), int2(96, 160), int2(384, 320), int2(544, 512), int2(100, 70)]) {
        continue if (px.x == 544 && !large)
        let picture <- made_picture(px.x, px.y)
        let grid = picture_grid(int64(px.x), int64(px.y), cap)
        t |> success(px.x == 100 || grid == px / 32, "a picture of whole blocks is taken as it is, {px} on {grid}")
        let got = invoke(rows_on_card, picture, grid)
        var inscope whole <- vision_letterbox(picture, grid * 32)
        var inscope want <- reference_rows(own, whole)
        let off = off_by(got, want)
        t |> success(off < 0.02, "heads of {head_of(own.shape)}, {grid}: off by {off}")
        continue if (px.x != 128)
        var inscope other <- reference_rows(own, made_picture(px.x, px.y, 1))
        t |> success(off_by(got, other) > 0.1, "the control: another picture's rows, {off_by(got, other)}")
    }
}

//! the made tower on the card against the same math in floats
def private run_metal_tower(t : T?; path : string; s : TowerShape; large : bool) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let how = LlmSettings(home = "metal", tower = path, picture_cap = 512l)
        var inscope f <- open_tower_metal(how, Qwen35Shape(dim = s.out, rope = 64l))
        t |> equal(f.why, "")
        var inscope own <- open_tower(path, Qwen35Shape(dim = s.out, rope = 64l))        // the file's own floats: once served `f` is the image's
        t |> equal(qwen35_tower_metal::bake_tower(f), "", "baked")
        t |> equal(qwen35_tower_metal::serve_tower(f), "", "served")
        var k <- make_kit()
        add_tower_kernels(k, f)
        if (!empty(k.err)) {
            t |> skip("no Metal device whose kernels these are: {k.err}")
            return
        }
        var w : MetalWeights
        t |> equal(map_weights(w, k.dev, f.weights), "")
        var tower = new Qwen35TowerMetal(shape = f.shape, cap = cap_of(how), k = unsafe(addr(k)), box = box_picks())
        tower.file <- f
        tower.lay_weights(w, 0)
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
}

[test(description = "a tower whose heads are wider than a home's attention takes, or a cap past the family's, is refused with the reason")]
def test_tower_refusals(t : T?) {
    in_a_folder(t) $(path) {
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

[test(description = "on Metal a picture's rows are those plain floats make of the same file, for a head the attention's kernel takes as it is and for one it takes with zeros behind it, a feed-forward narrower than a row, small pictures, larger ones, and one that is no whole blocks", timeout = 120)]
def test_tower_metal_rows(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_dasllama_jobque() {
            each_made_tower(t) $(path; s; large) {
                run_metal_tower(t, path, s, large)
            }
        }
    } else {
        t |> skip("a build with no Metal")
    }
}

//! the made tower on the CPU against the same math in floats
def private run_cpu_tower(t : T?; path : string; s : TowerShape; large : bool) {
    let how = LlmSettings(home = "cpu", tower = path, picture_cap = 512l)
    let trunk = Qwen35Shape(dim = s.out, rope = 64l)
    let box = cpu_box()
    var inscope own <- open_tower(path, trunk)
    var inscope f <- open_tower_cpu(how, trunk)
    t |> equal(f.why, "")
    t |> success(!qwen35_tower_cpu::tower_image_ready(box, f), "nothing baked yet")
    t |> equal(qwen35_tower_cpu::bake_tower(box, f), "", "baked")
    t |> success(qwen35_tower_cpu::tower_image_ready(box, f), "its image stands")
    t |> equal(qwen35_tower_cpu::serve_tower(box, f), "", "served")
    var tower = new Qwen35TowerCpu(shape = f.shape, cap = cap_of(how), slice = 256l)
    tower.file <- f
    tower->lay(box)
    let room = tower->room_bytes()
    check_pictures(t, own, tower.cap, large) $(picture : VisionImage; grid : int2) : float const? {
        tower->encode(picture, grid)
        t |> equal(tower->room_bytes(), room, "a picture works in what the load made")
        return unsafe(addr(tower.made[0]))
    }
    unmap(own.weights)
    unsafe {
        delete tower
    }
}

[test(description = "on the CPU a picture's rows are those plain floats make of the same file, for heads of two widths, a feed-forward narrower than a row and one of no whole blocks, small pictures, larger ones, and one that is no whole blocks", timeout = 120)]
def test_tower_cpu_rows(t : T?) {
    with_dasllama_jobque() {
        apply_box_profile_runtime()
        each_made_tower(t) $(path; s; large) {
            run_cpu_tower(t, path, s, large)
        }
    }
}

//! the made tower on an NVIDIA card against the same math in floats
def private run_cuda_tower(t : T?; path : string; s : TowerShape; large : bool) {
    static_if (typeinfo builtin_module_exists(cuda)) {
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
}

[test(description = "on an NVIDIA card a picture's rows are those plain floats make of the same file: heads the attention's kernel takes as they are and heads with zeros behind them, rows of no whole 64s, rows the int8 kernel takes, a feed-forward narrower than a row, pictures of a few slices, one joined in two", timeout = 120)]
def test_tower_cuda_rows(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (!cud_init()) {
            t |> skip("no CUDA card")
            return
        }
        with_dasllama_jobque() {
            each_made_tower(t, [made_tower_shape(256l, 4l, 512l, 256l)]) $(path; s; large) {
                run_cuda_tower(t, path, s, large)
            }
        }
    } else {
        t |> skip("a build with no CUDA")
    }
}

//! the made tower on a Vulkan card against the same math in floats, a picture all in one command
def private run_vulkan_tower(t : T?; path : string; s : TowerShape; large : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let how = LlmSettings(home = "vulkan", tower = path, picture_cap = 512l)
        let trunk = Qwen35Shape(dim = s.out, rope = 64l)
        var inscope k <- make_vul_kit(WINDOW)
        if (!empty(k.err)) {
            t |> skip(k.err)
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
                t |> skip("no Vulkan card whose matrix cores these are")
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
}

[test(description = "on a Vulkan card a picture's rows are those plain floats make of the same file: heads the attention's kernel takes as they are and heads with zeros behind them, rows of no whole 64s, a feed-forward narrower than a row, pictures inside one slice of the tower's rows and one of two", timeout = 120)]
def test_tower_vulkan_rows(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        with_dasllama_jobque() {
            each_made_tower(t) $(path; s; large) {
                run_vulkan_tower(t, path, s, large)
            }
        }
    } else {
        t |> skip("a build with no Vulkan")
    }
}
