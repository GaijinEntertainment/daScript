options gen2
options stack = 1048576
options persistent_heap   // what one test maps goes before the next maps its own
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_folder.das
require ../_made_qwen35.das
require ../_made_tower.das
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
require dasllama/dasllama_env   // g_env_metal
require dasllama_llm/dasllama_llm
require daslib/fio
require strings

// Qwen3.5's driver on Metal, with no model: what it refuses, its image, and its tower on a made file. No other driver is compiled here.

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
