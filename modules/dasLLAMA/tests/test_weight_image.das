options gen2
options persistent_heap
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama/dasllama_gguf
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
// home; on a box without its card the file's half of the CUDA and Vulkan cells runs, and then says it skipped the landing.

[test(description = "a baked image holds every plane where its layout says, and one of another file, or no image at all, is not served")]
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
    let n = 4096l
    var inscope want <- [for (i in range64(n)); float((i * 37l) % 255l - 127l) * (i % 64l < 32l ? 0.5 : 0.125)]     // whole in every kind
    var inscope first : array<uint8>
    for (kind in [GGML_TYPE_F32, GGML_TYPE_F16, GGML_TYPE_BF16]) {
        var inscope file : array<uint8>
        file |> reserve(n * 4l)
        for (v in want) {
            let bits = kind == GGML_TYPE_F16 ? f32_to_f16(v) : kind == GGML_TYPE_BF16 ? float_bits_to_uint(v) >> 16u : float_bits_to_uint(v)
            for (b in range(kind == GGML_TYPE_F32 ? 4 : 2)) {
                file |> push(uint8((bits >> uint(8 * b)) & 255u))
            }
        }
        var f = WeightFile()
        f.shards |> push(MappedShard(base = unsafe(addr<void?>(file[0])), bytes = uint64(long_length(file))))
        f.planes |> push(FilePlane(fmt = KqFmt.q8, floats = kind, values = n, n = 64l))
        var inscope room, blocks : array<uint8>
        let at = plane_blocks(f, f.planes[0], room)
        blocks |> resize(n / 32l * 34l)
        unsafe {
            memcpy(addr(blocks[0]), at, long_length(blocks))
        }
        var off = 0
        for (v, i in want, count()) {
            let b = i / 32 * 34
            let step = f16_to_f32(uint(blocks[b]) | (uint(blocks[b + 1]) << 8u))
            let q = int(blocks[b + 2 + i % 32])
            off += abs(float(q > 127 ? q - 256 : q) * step - v) <= step * 0.51 ? 0 : 1
        }
        t |> equal(off, 0, "{ggml_type_name(kind)}: values out by more than half a step")
        if (empty(first)) {
            first := blocks
        }
        t |> equal(blocks, first, "the blocks of the same floats")
        f.shards |> clear()     // not mapped: nothing to close
        delete f
    }
}

//! two tensors in a file: a Q8_0 of 2 rows of 32 at `off`, 4 floats after it
def private put_gguf(path : string; off : uint64; cut : int64) {
    var inscope b : array<uint8>
    var inscope wide <- [32ul, 2ul]
    var inscope norm <- [4ul]
    gguf_header(b, 2ul, 1ul)
    gguf_kv_str(b, "general.architecture", "made")
    gguf_tensor_info(b, "w", wide, GGML_TYPE_Q8_0, off)
    gguf_tensor_info(b, "n", norm, GGML_TYPE_F32, 96ul)
    gguf_pad_data(b)
    b |> resize(long_length(b) + 112l - cut)
    fopen(path, "wb") $(f) {
        fwrite(f, b)
    }
}

[test(description = "a tensor is taken by name, shape, kind and place in the file, and the first refusal names it; one that nobody took is refused too")]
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
    rmdir_rec(dir_)
}
