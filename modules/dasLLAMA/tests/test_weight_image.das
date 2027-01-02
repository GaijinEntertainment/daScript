options gen2
options persistent_heap
options _dasllama_internal = true

require dastest/testing_boost public
require _compares   // mismatch_exact
require _mul_planes   // with_plane
require dasllama/dasllama
require dasllama/dasllama_gguf
require dasllama/dasllama_gpu_planes
require dasllama/dasllama_weight_file
require dasllama/dasllama_weight_image
require daslib/f16_cvt
require daslib/fio
require daslib/math_bits
require math
require strings
require ?das_metal _weight_image_cells
require ?cuda _cuda_image_cells
require ?vulkan _vulkan_image_cells

// The images a file's weights are served from, and the planes they are baked of: no model. A home's cells skip on a build without the
// home; on a box without its device the file's half of a home's cells runs, and then says it skipped the landing.

[test(description = "a baked image holds every plane where its layout says, and one of another file, of a later layout, cut short, or no image at all, is not served; a plane or a part no Metal kernel or buffer takes is refused")]
def test_weight_image(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        image_round(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "a baked CUDA image holds every plane as the card reads it where its layout says, and the card holds the same once it is landed")]
def test_cuda_image(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        cuda_image_round(t)
    } else {
        t->skip("a build with no CUDA")
    }
}

[test(description = "a baked Vulkan image holds every plane as the card reads it where its layout says, and the card holds the same once it is landed")]
def test_vulkan_image(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        vulkan_image_round(t)
    } else {
        t->skip("a build with no Vulkan")
    }
}

[test(description = "spans laid out with no buffer take the bytes and the places the same calls take with one, a line each")]
def test_buffer_lines(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        buffer_lines(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "weights a file has in floats go into an image as Q8_0 blocks, the same from each kind of float, every value within half a step")]
def test_float_planes(t : T?) {
    float_plane(t, 4096l, [GGML_TYPE_F32, GGML_TYPE_F16, GGML_TYPE_BF16])
    float_plane(t, FLOATS_AT_ONCE + 64l, [GGML_TYPE_BF16])
}

[test(description = "a plane whose rows and row count an image makes whole, more than is read at once, goes into a card's image as one the file has whole")]
def test_float_rows_made_whole(t : T?) {
    let rows = 1000l
    let n = 4304l
    let d = wide_of(rows)
    let whole_n = wide_of(n)
    t |> success(rows * whole_n > FLOATS_AT_ONCE, "more than are read at once")
    var inscope made <- rows_made_whole(rows, n, d, whole_n)
    var inscope quants, scales, whole_quants, whole_scales : array<uint8>
    with_plane(bytes_of(made.file), FilePlane(floats = GGML_TYPE_F32, values = rows * n, n = n, wide = true)) $(f) {
        bake_dev_floats(f, f.planes[0], quants, scales)
    }
    with_plane(bytes_of(made.whole), FilePlane(floats = GGML_TYPE_F32, values = d * whole_n, n = whole_n)) $(f) {
        bake_dev_floats(f, f.planes[0], whole_quants, whole_scales)
    }
    t |> equal(mismatch_exact(quants, whole_quants), 0, "the quants")
    t |> equal(mismatch_exact(scales, whole_scales), 0, "their scales")
}

def private float_plane(t : T?; n : int64; kinds : array<int>) {
    var inscope want <- [for (i in range64(n)); float((i * 37l) % 255l - 127l) * (i % 64l < 32l ? 0.5 : 0.125)]     // whole in every kind
    var inscope first : array<uint8>
    for (kind in kinds) {
        var inscope file : array<uint8>
        file |> reserve(n * 4l)
        for (v in want) {
            let bits = kind == GGML_TYPE_F16 ? f32_to_f16(v) : kind == GGML_TYPE_BF16 ? float_bits_to_uint(v) >> 16u : float_bits_to_uint(v)
            for (b in range(kind == GGML_TYPE_F32 ? 4 : 2)) {
                file |> push(uint8((bits >> uint(8 * b)) & 255u))
            }
        }
        var inscope room, blocks : array<uint8>
        blocks |> resize(n / 32l * 34l)
        with_plane(file, FilePlane(fmt = KqFmt.q8, floats = kind, values = n, n = 64l)) $(f) {
            unsafe {
                memcpy(addr(blocks[0]), plane_blocks(f, f.planes[0], room), long_length(blocks))
            }
        }
        var off, off_beside = 0
        for (v, i in want, count()) {
            let b = i / 32 * 34
            let step = f16_to_f32(uint(blocks[b]) | (uint(blocks[b + 1]) << 8u))
            let q = int(blocks[b + 2 + i % 32])
            let got = float(q > 127 ? q - 256 : q) * step
            off += abs(got - v) <= step * 0.51 ? 0 : 1
            off_beside += abs(got - want[i ^ 1]) <= step * 0.51 ? 0 : 1
        }
        t |> equal(off, 0, "{ggml_type_name(kind)}: values out by more than half a step")
        t |> success(int64(off_beside) > n / 2l, "the control: {off_beside} of {n} are out against the value beside")
        if (empty(first)) {
            first := blocks
        }
        t |> equal(blocks, first, "the blocks of the same floats")
    }
}

let private GGML_I32 = 26           //!< a kind no family has weights in

//! two tensors in a file: `w`, 2 rows of 32 at `off`, and `n`, 4 floats of `value` after it
def private put_gguf(path : string; off : uint64; cut : int64; kind : int = GGML_TYPE_Q8_0; w : string = "w"; n : string = "n"; value : float = 0.0) {
    var inscope b : array<uint8>
    var inscope wide <- [32ul, 2ul]
    var inscope norm <- [4ul]
    gguf_header(b, 2ul, 1ul)
    gguf_kv_str(b, "general.architecture", "made")
    gguf_tensor_info(b, w, wide, kind, off)
    gguf_tensor_info(b, n, norm, GGML_TYPE_F32, 96ul)
    gguf_pad_data(b)
    b |> resize(long_length(b) + 96l)
    for (_ in range(4)) {
        gguf_put_le(b, uint64(float_bits_to_uint(value)), 4)
    }
    b |> resize(long_length(b) - cut)
    fopen(path, "wb") $(f) {
        fwrite(f, b)
    }
}

[test(description = "a tensor is taken by name, shape, kind and place in the file, and the first refusal names it; one that nobody took, and a file that is no GGUF, are refused too")]
def test_planes_taken(t : T?) {
    var err = ""
    let dir_ = create_temp_directory("weight_file", err)
    t |> equal(err, "")
    let path = path_join(dir_, "made.gguf")
    for (name, d, norm, both, off, cut, want in ["w", "w", "w", "x", "w", "w", "w"], [2l, 3l, 2l, 2l, 2l, 2l, 2l], [false, false, true, false, false, false, false],
            [true, true, true, true, false, true, true], [0ul, 0ul, 0ul, 0ul, 0ul, 1000000ul, 0ul], [0l, 0l, 0l, 0l, 0l, 0l, 1l],
            ["", "w is not 32 by 3", "reads F32 there", "the file has no x", "does not run: n", "w runs past its end", "n runs past its end"]) {
        put_gguf(path, off, cut)
        var inscope f = WeightFile()
        let why = read_gguf(f, path) $(var r, head) {
            t |> success(long_length(head) > 112l)
            plane(f, r, name, d, 32l, norm)
            if (both) {
                plane(f, r, "n", 1l, 4l, true)
            }
            refuse_leftovers(r) $(_name) => false
        }
        t |> success(empty(want) ? empty(why) : find(why, want) >= 0, "'{why}', '{want}' expected")
        if (empty(why)) {
            t |> equal(f32_values(f, 1), [0.0, 0.0, 0.0, 0.0])
            t |> equal(f.planes[1].off - f.planes[0].off, 96ul)
        }
    }
    put_gguf(path, 0ul, 0l)
    var inscope short = WeightFile()
    let why = read_gguf(short, path) $(var r, _head) {
        plane(short, r, "n", 1l, 4l)
    }
    t |> success(find(why, "n is floats in rows of 4") >= 0, why)
    var inscope none = WeightFile()
    t |> success(find(read_gguf(none, path_join(dir_, "nowhere.gguf")) $(var _r, _head) {}, "cannot map") >= 0)
    for (kind, d, n, as_floats, want in [GGML_TYPE_Q8_0, GGML_I32, GGML_TYPE_F8_E4M3, GGML_TYPE_F8_E4M3], [32l, 2l, 2l, 2l], [2l, 32l, 32l, 32l],
            [false, false, false, true], ["w is not 2 by 32", "w is stored as", "w is stored as F8_E4M3", "w is stored as F8_E4M3"]) {
        unmap(short)
        put_gguf(path, 0ul, 0l, kind)
        let refused = read_gguf(short, path) $(var r, _head) {
            if (as_floats) {
                wide_plane(short, r, "w", d, n)
            } else {
                plane(short, r, "w", d, n)
            }
        }
        t |> success(find(refused, want) >= 0, "'{refused}', '{want}' expected")
    }
    unmap(short)
    for (name, words in ["text.gguf", "stub.gguf"], ["this is a page of text, long enough to have a header's length", "GGUF"]) {
        fopen(path_join(dir_, name), "wb") $(f) {
            fprint(f, words)
        }
        var inscope text = WeightFile()
        t |> equal(read_gguf(text, path_join(dir_, name)) $(var _r, _head) {}, "{name} is not a GGUF file")
        unmap(text)
    }
    rmdir_rec(dir_)
}

[test(description = "a model in two files is read from both, one with a part missing is refused, and a drafting head that lies beside a model is none of its parts")]
def test_split_files(t : T?) {
    let dir_ = test_temp_dir()
    let first = path_join(dir_, "made-00001-of-00002.gguf")
    put_gguf(first, 0ul, 0l, GGML_TYPE_Q8_0, "w", "n", 1.5)
    let second = path_join(dir_, "made-00002-of-00002.gguf")
    var inscope part = WeightFile()
    t |> equal(read_gguf(part, first) $(var _r, _head) {}, "made-00001-of-00002.gguf is one part of several, and {second} is missing")
    put_gguf(second, 0ul, 0l, GGML_TYPE_Q8_0, "w2", "n2", 2.5)
    put_gguf(path_join(dir_, "mtp-made.gguf"), 0ul, 0l, GGML_TYPE_Q8_0, "blk.9.w", "blk.9.n")
    var inscope f = WeightFile()
    let why = read_gguf(f, first) $(var r, _head) {
        for (w, n in ["w", "w2"], ["n", "n2"]) {
            plane(f, r, w, 2l, 32l)
            plane(f, r, n, 1l, 4l, true)
        }
        refuse_leftovers(r) $(_name) => false
    }
    t |> equal(why, "")
    t |> equal([for (p in f.planes); p.shard], [0, 0, 1, 1])
    t |> equal([f32_values(f, 1)[0], f32_values(f, 3)[3]], [1.5, 2.5], "each from its own file")
    unmap(f)
    let whole = path_join(dir_, "made.gguf")
    put_gguf(whole, 0ul, 0l)
    var inscope alone = WeightFile()
    let said = read_gguf(alone, whole) $(var r, _head) {
        plane(alone, r, "w", 2l, 32l)
        plane(alone, r, "n", 1l, 4l, true)
        refuse_leftovers(r) $(_name) => false
    }
    t |> equal(said, "", "the head beside it is not looked at")
    unmap(alone)
}
