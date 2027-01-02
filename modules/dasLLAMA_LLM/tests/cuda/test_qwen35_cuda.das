options gen2
options stack = 1048576
options persistent_heap   // what one test maps goes before the next maps its own
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_qwen35.das
require ../_made_tower.das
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
require daslib/jobque_boost
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_slots
require strings

// Qwen3.5's driver on an NVIDIA card, with no model: what it refuses, what it makes of numbers, and its tower on a made file. No other driver is compiled here.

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
        var inscope layer := f.layers[0]
        while (layers_of(f, true) < 64l) {
            f.layers |> push_clone(layer)
        }
        t |> equal(find(refuse_qwen35_cuda(f, 7l), "deltanets"), -1)
        f.layers |> push_clone(layer)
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
