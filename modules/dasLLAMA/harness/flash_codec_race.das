options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0
options disable_forward

// The prefill window's key-split flash over a codec's region - the engine's q8_0, tq4, nvfp4 and f32 stamps, which decode
// the rows as they stage them - against the engine's f16 stamps reading halves in place, on the simdgroup back end or, under
// `mu`, the matrix unit's. A codec a pair of arms: the f16 stamp over the codec's rows decoded to halves on the host - the
// bar and the reference - and the codec's stamp over its bytes. Every arm of a shape races in one race: the arms in turn, `BURN` untimed rounds of each,
// then the best of `REPS` timed ones. A missed bar or a failed chain exits nonzero.
// Run alone: bin/daslang -jit modules/dasLLAMA/harness/flash_codec_race.das [-- mu] [-- hs <n>]

require math
require strings
require daslib/f16_cvt
require daslib/math_bits
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_gpu_math
require _metal_race_fixture
require ../tests/_vk_kq_fixtures.das   // put_f16: a block's scale
require dasllama/dasllama_metal_lens

let REPS = 3
let BURN = 2
let BAR = 1.0e-2
let CODECS = fixed_array("q8_0", "tq4", "nvfp4", "f32")

struct CodecStamp {
    pso : MetalComputePipeline?
    tgmem : uint64
}

struct CodecHead {
    name : string
    hsi : int
    heads : int
    kvmul : int
    tile_rows : int
    tg_threads : int
    engine : MetalComputePipeline?
    engine_tgmem : uint64
    engine_rows : int     //! the engine stamp's rows and threads where they differ from the staged ones'
    engine_threads : int
    staged : array<CodecStamp>
}

//! a codec's rows: the bytes the region holds and their values decoded to halves
struct CodecRows {
    bytes : array<uint8>
    halves : array<uint16>
}

//! `rows` rows of `kvd` elements in codec `c`, off a fixed generator; values within [-1, 1]
def private codec_rows(c : int; rows : int64; kvd : int; seed : uint) : CodecRows {
    var r : CodecRows
    var s = seed
    let next = @(var st : uint&) : uint {
        st = st * 1664525u + 1013904223u
        return st >> 8u
    }
    r.halves |> reserve(rows * int64(kvd))
    r.halves |> resize(rows * int64(kvd))
    if (c == 0) {
        let rowb = int64(kvd / 32) * 34l
        r.bytes |> reserve(rows * rowb)
        r.bytes |> resize(rows * rowb)
        for (row in range64(rows)) {
            for (blk in range(kvd / 32)) {
                let b0 = row * rowb + int64(blk) * 34l
                put_f16(r.bytes, b0, 1.0 / 128.0)
                for (j in range(32)) {
                    let q = int(invoke(next, s) & 255u) - 128
                    r.bytes[b0 + 2l + int64(j)] = uint8(q & 255)
                    r.halves[row * int64(kvd) + int64(blk * 32 + j)] = uint16(f32_to_f16(float(q) / 128.0))
                }
            }
        }
    } elif (c == 1) {
        let rowb = int64(kvd / 32) * 18l
        r.bytes |> reserve(rows * rowb)
        r.bytes |> resize(rows * rowb)
        for (row in range64(rows)) {
            for (blk in range(kvd / 32)) {
                let b0 = row * rowb + int64(blk) * 18l
                put_f16(r.bytes, b0, 0.125)
                for (j in range(16)) {
                    let byte = invoke(next, s) & 255u
                    r.bytes[b0 + 2l + int64(j)] = uint8(byte)
                    let e = row * int64(kvd) + int64(blk * 32 + 2 * j)
                    r.halves[e] = uint16(f32_to_f16(0.125 * float(int(byte & 15u) - 8)))
                    r.halves[e + 1l] = uint16(f32_to_f16(0.125 * float(int(byte >> 4u) - 8)))
                }
            }
        }
    } elif (c == 2) {
        let rowb = int64(kvd / 64) * 36l
        r.bytes |> reserve(rows * rowb)
        r.bytes |> resize(rows * rowb)
        let codes = fixed_array(nvfp4kv_scale_code(0.5), nvfp4kv_scale_code(1.0), nvfp4kv_scale_code(0.25), nvfp4kv_scale_code(0.75))
        for (row in range64(rows)) {
            for (grp in range(kvd / 64)) {
                let g0 = row * rowb + int64(grp) * 36l
                for (sb in range(4)) {
                    r.bytes[g0 + 32l + int64(sb)] = uint8(codes[int(invoke(next, s) & 3u)])
                }
                for (j in range(32)) {
                    let byte = invoke(next, s) & 255u
                    r.bytes[g0 + int64(j)] = uint8(byte)
                    let sc = nvfp4kv_scale_half(uint(r.bytes[g0 + 32l + int64((2 * j) / 16)]))
                    let e = row * int64(kvd) + int64(grp * 64 + 2 * j)
                    r.halves[e] = uint16(f32_to_f16(sc * nvfp4kv_quant2(byte & 15u)))
                    r.halves[e + 1l] = uint16(f32_to_f16(sc * nvfp4kv_quant2(byte >> 4u)))
                }
            }
        }
    } else {
        r.bytes |> reserve(rows * int64(kvd) * 4l)
        r.bytes |> resize(rows * int64(kvd) * 4l)
        for (i in range64(rows * int64(kvd))) {
            let u = float(invoke(next, s) & 1023u) / 512.0 - 1.0
            let x = floor(u * 64.0) / 64.0
            r.halves[i] = uint16(f32_to_f16(x))
            let bits = float_bits_to_uint(x)
            for (k in range(4)) {
                r.bytes[i * 4l + int64(k)] = uint8((bits >> uint(8 * k)) & 255u)
            }
        }
    }
    return <- r
}

[export]
def main {   // nolint:STYLE037,STYLE038 — one-shot race harness
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var pso_comb = race_pso(dev, metal_attn_flash_comb_msl, metal_attn_flash_comb_msl_entry, metal_attn_flash_comb_msl_fastmath)
        let mu = has_value(get_command_line_arguments(), "mu")   //! the matrix unit's stamps, else the simdgroup ones
        var heads_list <- (mu ? [
            CodecHead(name = "head 64, 32 q / 8 kv (Llama-3.2-1B)", hsi = 64, heads = 32, kvmul = 4, tile_rows = 64, tg_threads = 128,
                engine = race_pso(dev, metal_attn_flash_split64_msl, metal_attn_flash_split64_msl_entry, metal_attn_flash_split64_msl_fastmath), engine_tgmem = metal_attn_flash_split64_msl_tgmem, engine_rows = 32, engine_threads = 64,
                staged <- [CodecStamp(pso = race_pso(dev, metal_attn_flash_q864_msl, metal_attn_flash_q864_msl_entry, metal_attn_flash_q864_msl_fastmath), tgmem = metal_attn_flash_q864_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_tq464_msl, metal_attn_flash_tq464_msl_entry, metal_attn_flash_tq464_msl_fastmath), tgmem = metal_attn_flash_tq464_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_nv464_msl, metal_attn_flash_nv464_msl_entry, metal_attn_flash_nv464_msl_fastmath), tgmem = metal_attn_flash_nv464_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_f3264_msl, metal_attn_flash_f3264_msl_entry, metal_attn_flash_f3264_msl_fastmath), tgmem = metal_attn_flash_f3264_msl_tgmem)]),
            CodecHead(name = "head 96, 32 q / 32 kv (Phi-3)", hsi = 96, heads = 32, kvmul = 1, tile_rows = 64, tg_threads = 128,
                engine = race_pso(dev, metal_attn_flash_split96_msl, metal_attn_flash_split96_msl_entry, metal_attn_flash_split96_msl_fastmath), engine_tgmem = metal_attn_flash_split96_msl_tgmem, engine_rows = 32, engine_threads = 64,
                staged <- [CodecStamp(pso = race_pso(dev, metal_attn_flash_q896_msl, metal_attn_flash_q896_msl_entry, metal_attn_flash_q896_msl_fastmath), tgmem = metal_attn_flash_q896_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_tq496_msl, metal_attn_flash_tq496_msl_entry, metal_attn_flash_tq496_msl_fastmath), tgmem = metal_attn_flash_tq496_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_nv496_msl, metal_attn_flash_nv496_msl_entry, metal_attn_flash_nv496_msl_fastmath), tgmem = metal_attn_flash_nv496_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_f3296_msl, metal_attn_flash_f3296_msl_entry, metal_attn_flash_f3296_msl_fastmath), tgmem = metal_attn_flash_f3296_msl_tgmem)]),
            CodecHead(name = "head 128, 32 q / 8 kv (Llama-3.1-8B)", hsi = 128, heads = 32, kvmul = 4, tile_rows = 64, tg_threads = 128,
                engine = race_pso(dev, metal_attn_flash_split128_msl, metal_attn_flash_split128_msl_entry, metal_attn_flash_split128_msl_fastmath), engine_tgmem = metal_attn_flash_split128_msl_tgmem, engine_rows = 32, engine_threads = 64,
                staged <- [CodecStamp(pso = race_pso(dev, metal_attn_flash_q8128_msl, metal_attn_flash_q8128_msl_entry, metal_attn_flash_q8128_msl_fastmath), tgmem = metal_attn_flash_q8128_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_tq4128_msl, metal_attn_flash_tq4128_msl_entry, metal_attn_flash_tq4128_msl_fastmath), tgmem = metal_attn_flash_tq4128_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_nv4128_msl, metal_attn_flash_nv4128_msl_entry, metal_attn_flash_nv4128_msl_fastmath), tgmem = metal_attn_flash_nv4128_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_f32128_msl, metal_attn_flash_f32128_msl_entry, metal_attn_flash_f32128_msl_fastmath), tgmem = metal_attn_flash_f32128_msl_tgmem)]),
            CodecHead(name = "head 256, 16 q / 2 kv (Qwen4-35B)", hsi = 256, heads = 16, kvmul = 8, tile_rows = 64, tg_threads = 256,
                engine = race_pso(dev, metal_attn_flash_split256_msl, metal_attn_flash_split256_msl_entry, metal_attn_flash_split256_msl_fastmath), engine_tgmem = metal_attn_flash_split256_msl_tgmem, engine_rows = 32, engine_threads = 128,
                staged <- [CodecStamp(pso = race_pso(dev, metal_attn_flash_q8256_msl, metal_attn_flash_q8256_msl_entry, metal_attn_flash_q8256_msl_fastmath), tgmem = metal_attn_flash_q8256_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_tq4256_msl, metal_attn_flash_tq4256_msl_entry, metal_attn_flash_tq4256_msl_fastmath), tgmem = metal_attn_flash_tq4256_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_nv4256_msl, metal_attn_flash_nv4256_msl_entry, metal_attn_flash_nv4256_msl_fastmath), tgmem = metal_attn_flash_nv4256_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_f32256_msl, metal_attn_flash_f32256_msl_entry, metal_attn_flash_f32256_msl_fastmath), tgmem = metal_attn_flash_f32256_msl_tgmem)]),
            CodecHead(name = "head 512, 16 q / 2 kv (gemma-4 full layers)", hsi = 512, heads = 16, kvmul = 8, tile_rows = 32, tg_threads = 256,
                engine = race_pso(dev, metal_attn_flash_split512_msl, metal_attn_flash_split512_msl_entry, metal_attn_flash_split512_msl_fastmath), engine_tgmem = metal_attn_flash_split512_msl_tgmem, engine_rows = 16, engine_threads = 128,
                staged <- [CodecStamp(pso = race_pso(dev, metal_attn_flash_q8512_msl, metal_attn_flash_q8512_msl_entry, metal_attn_flash_q8512_msl_fastmath), tgmem = metal_attn_flash_q8512_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_tq4512_msl, metal_attn_flash_tq4512_msl_entry, metal_attn_flash_tq4512_msl_fastmath), tgmem = metal_attn_flash_tq4512_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_nv4512_msl, metal_attn_flash_nv4512_msl_entry, metal_attn_flash_nv4512_msl_fastmath), tgmem = metal_attn_flash_nv4512_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_f32512_msl, metal_attn_flash_f32512_msl_entry, metal_attn_flash_f32512_msl_fastmath), tgmem = metal_attn_flash_f32512_msl_tgmem)])] : [
            CodecHead(name = "head 64, 32 q / 8 kv (Llama-3.2-1B)", hsi = 64, heads = 32, kvmul = 4, tile_rows = 32, tg_threads = 128,
                engine = race_pso(dev, metal_attn_flash_sg64_msl, metal_attn_flash_sg64_msl_entry, metal_attn_flash_sg64_msl_fastmath), engine_tgmem = metal_attn_flash_sg64_msl_tgmem,
                staged <- [CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_q864_msl, metal_attn_flash_sg_q864_msl_entry, metal_attn_flash_sg_q864_msl_fastmath), tgmem = metal_attn_flash_sg_q864_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_tq464_msl, metal_attn_flash_sg_tq464_msl_entry, metal_attn_flash_sg_tq464_msl_fastmath), tgmem = metal_attn_flash_sg_tq464_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_nv464_msl, metal_attn_flash_sg_nv464_msl_entry, metal_attn_flash_sg_nv464_msl_fastmath), tgmem = metal_attn_flash_sg_nv464_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_f3264_msl, metal_attn_flash_sg_f3264_msl_entry, metal_attn_flash_sg_f3264_msl_fastmath), tgmem = metal_attn_flash_sg_f3264_msl_tgmem)]),
            CodecHead(name = "head 96, 32 q / 32 kv (Phi-3)", hsi = 96, heads = 32, kvmul = 1, tile_rows = 32, tg_threads = 128,
                engine = race_pso(dev, metal_attn_flash_sg96_msl, metal_attn_flash_sg96_msl_entry, metal_attn_flash_sg96_msl_fastmath), engine_tgmem = metal_attn_flash_sg96_msl_tgmem,
                staged <- [CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_q896_msl, metal_attn_flash_sg_q896_msl_entry, metal_attn_flash_sg_q896_msl_fastmath), tgmem = metal_attn_flash_sg_q896_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_tq496_msl, metal_attn_flash_sg_tq496_msl_entry, metal_attn_flash_sg_tq496_msl_fastmath), tgmem = metal_attn_flash_sg_tq496_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_nv496_msl, metal_attn_flash_sg_nv496_msl_entry, metal_attn_flash_sg_nv496_msl_fastmath), tgmem = metal_attn_flash_sg_nv496_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_f3296_msl, metal_attn_flash_sg_f3296_msl_entry, metal_attn_flash_sg_f3296_msl_fastmath), tgmem = metal_attn_flash_sg_f3296_msl_tgmem)]),
            CodecHead(name = "head 128, 32 q / 8 kv (Llama-3.1-8B)", hsi = 128, heads = 32, kvmul = 4, tile_rows = 32, tg_threads = 128,
                engine = race_pso(dev, metal_attn_flash_sg128_msl, metal_attn_flash_sg128_msl_entry, metal_attn_flash_sg128_msl_fastmath), engine_tgmem = metal_attn_flash_sg128_msl_tgmem,
                staged <- [CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_q8128_msl, metal_attn_flash_sg_q8128_msl_entry, metal_attn_flash_sg_q8128_msl_fastmath), tgmem = metal_attn_flash_sg_q8128_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_tq4128_msl, metal_attn_flash_sg_tq4128_msl_entry, metal_attn_flash_sg_tq4128_msl_fastmath), tgmem = metal_attn_flash_sg_tq4128_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_nv4128_msl, metal_attn_flash_sg_nv4128_msl_entry, metal_attn_flash_sg_nv4128_msl_fastmath), tgmem = metal_attn_flash_sg_nv4128_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_f32128_msl, metal_attn_flash_sg_f32128_msl_entry, metal_attn_flash_sg_f32128_msl_fastmath), tgmem = metal_attn_flash_sg_f32128_msl_tgmem)]),
            CodecHead(name = "head 256, 16 q / 2 kv (Qwen4-35B)", hsi = 256, heads = 16, kvmul = 8, tile_rows = 32, tg_threads = 128,
                engine = race_pso(dev, metal_attn_flash_sg256_msl, metal_attn_flash_sg256_msl_entry, metal_attn_flash_sg256_msl_fastmath), engine_tgmem = metal_attn_flash_sg256_msl_tgmem,
                staged <- [CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_q8256_msl, metal_attn_flash_sg_q8256_msl_entry, metal_attn_flash_sg_q8256_msl_fastmath), tgmem = metal_attn_flash_sg_q8256_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_tq4256_msl, metal_attn_flash_sg_tq4256_msl_entry, metal_attn_flash_sg_tq4256_msl_fastmath), tgmem = metal_attn_flash_sg_tq4256_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_nv4256_msl, metal_attn_flash_sg_nv4256_msl_entry, metal_attn_flash_sg_nv4256_msl_fastmath), tgmem = metal_attn_flash_sg_nv4256_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_f32256_msl, metal_attn_flash_sg_f32256_msl_entry, metal_attn_flash_sg_f32256_msl_fastmath), tgmem = metal_attn_flash_sg_f32256_msl_tgmem)]),
            CodecHead(name = "head 512, 16 q / 2 kv (gemma-4 full layers)", hsi = 512, heads = 16, kvmul = 8, tile_rows = 16, tg_threads = 256,
                engine = race_pso(dev, metal_attn_flash_sg512_msl, metal_attn_flash_sg512_msl_entry, metal_attn_flash_sg512_msl_fastmath), engine_tgmem = metal_attn_flash_sg512_msl_tgmem,
                staged <- [CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_q8512_msl, metal_attn_flash_sg_q8512_msl_entry, metal_attn_flash_sg_q8512_msl_fastmath), tgmem = metal_attn_flash_sg_q8512_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_tq4512_msl, metal_attn_flash_sg_tq4512_msl_entry, metal_attn_flash_sg_tq4512_msl_fastmath), tgmem = metal_attn_flash_sg_tq4512_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_nv4512_msl, metal_attn_flash_sg_nv4512_msl_entry, metal_attn_flash_sg_nv4512_msl_fastmath), tgmem = metal_attn_flash_sg_nv4512_msl_tgmem), CodecStamp(pso = race_pso(dev, metal_attn_flash_sg_f32512_msl, metal_attn_flash_sg_f32512_msl_entry, metal_attn_flash_sg_f32512_msl_fastmath), tgmem = metal_attn_flash_sg_f32512_msl_tgmem)])])
        for (hd in heads_list) {
            if (hd.engine == null || pso_comb == null) {
                panic("flash_codec_race: a pipeline did not build")
            }
            for (st in hd.staged) {
                if (st.pso == null) {
                    panic("flash_codec_race: a staged pipeline did not build")
                }
            }
        }
        let args = get_command_line_arguments()
        let only_hs = to_int(args |> find_value_after("hs"))
        var inscope rows_list <- [64, 256, 1024, 4096]
        var inscope qoffs <- [0, 8192, 122880]
        var bad = 0
        var lines = 0
        for (hd in heads_list) {
            continue if (only_hs != 0 && hd.hsi != only_hs)
            let qd = hd.heads * hd.hsi
            let kvd = (hd.heads / hd.kvmul) * hd.hsi
            let scale = 1.0 / sqrt(float(hd.hsi))
            let part_dims = min(hd.hsi, 128)
            let head_parts = hd.hsi / part_dims
            print("{hd.name}: window rows / keys behind, then a codec a line: f16 ms | staged ms | staged over f16 | largest difference over the peak (bar {BAR}) [splits]\n")
            for (mp in rows_list) {
                for (qoff in qoffs) {
                    let nk = qoff + mp
                    let nk64 = (nk + 63) / 64 * 64
                    let ka = AttnArgs(qd = uint(qd), kv_dim = uint(kvd), head_size = uint(hd.hsi), kv_mul = uint(hd.kvmul), npos = uint(nk),
                        np32 = uint(nk64), scale = 1.0, qoff = uint(qoff), qrows = uint(mp), window = 0u, softcap = 0.0, hass = 0u, uend = 0u,
                        ulo = 0u, ring = 0u)
                    let be = mu ? AttnSplitBackEnd.matrix_unit : AttnSplitBackEnd.simdgroup
                    let plan_f = attn_flash_split_plan(be, KVDtype.f16, int64(hd.hsi), int64(hd.heads), int64(mp), int64(nk), 0l)
                    let plan_c = attn_flash_split_plan(be, KVDtype.q8_0, int64(hd.hsi), int64(hd.heads), int64(mp), int64(nk), 0l)   //! every codec's tile
                    let nsplit = int(max(plan_f.nsplit, plan_c.nsplit))   //! the partial plane holds either arm's splits
                    var ea_f = attn_flash_split_args(ka, uint(plan_f.split_keys), uint(plan_f.nsplit))
                    var ea_c = attn_flash_split_args(ka, uint(plan_c.split_keys), uint(plan_c.nsplit))
                    let tiles = (mp + hd.tile_rows - 1) / hd.tile_rows
                    let erows = hd.engine_rows > 0 ? hd.engine_rows : hd.tile_rows
                    let etiles = (mp + erows - 1) / erows
                    var qh <- race_halves(int64(mp) * int64(qd), 0x1234567u, scale)
                    var bq = metal_buffer_from(dev, uint64(mp * qd * 2), unsafe(addr<void?>(qh[0])))
                    let kvrows = int64(nk64 + 64)
                    var bk, bv, bkh, bvh, bouts, bparts : array<MetalBuffer?>
                    bk |> reserve(4)
                    bv |> reserve(4)
                    bkh |> reserve(4)
                    bvh |> reserve(4)
                    bouts |> reserve(8)
                    bparts |> reserve(8)
                    for (c in range(4)) {
                        var kr <- codec_rows(c, kvrows, kvd, 0x89abcdeu + uint(c))
                        var vr <- codec_rows(c, kvrows, kvd, 0x3141592u + uint(c))
                        bk |> push(metal_buffer_from(dev, uint64(long_length(kr.bytes)), unsafe(addr<void?>(kr.bytes[0]))))
                        bv |> push(metal_buffer_from(dev, uint64(long_length(vr.bytes)), unsafe(addr<void?>(vr.bytes[0]))))
                        bkh |> push(metal_buffer_from(dev, uint64(long_length(kr.halves)) * 2ul, unsafe(addr<void?>(kr.halves[0]))))
                        bvh |> push(metal_buffer_from(dev, uint64(long_length(vr.halves)) * 2ul, unsafe(addr<void?>(vr.halves[0]))))
                        delete kr
                        delete vr
                    }
                    for (_a in range(8)) {
                        bouts |> push(metal_buffer_from(dev, uint64(mp * qd * 4), null))
                        bparts |> push(metal_buffer_from(dev, uint64(int64(mp) * int64(hd.heads * head_parts) * int64(nsplit) * int64(part_dims + 4) * 4l), null))
                    }
                    var ones <- [for (_h in range(hd.heads)); 1.0]
                    var bsink = metal_buffer_from(dev, uint64(hd.heads * 4), unsafe(addr<void?>(ones[0])))
                    var inscope us <- rounds_in_turn(queue, RaceClock(sites = 1, rounds = REPS, burn = BURN), 8) $(enc; a, _i) {
                        let c = a / 2
                        let staged = a % 2 == 1
                        kn_pipeline(enc, staged ? hd.staged[c].pso : hd.engine)
                        kn_tgmem(enc, staged ? hd.staged[c].tgmem : hd.engine_tgmem, 0)
                        kn_buffer(enc, bq, 0ul, 0)
                        kn_buffer(enc, staged ? bk[c] : bkh[c], 0ul, 1)
                        kn_buffer(enc, staged ? bv[c] : bvh[c], 0ul, 2)
                        let arm_splits = int(staged ? plan_c.nsplit : plan_f.nsplit)
                        let writes_rows = arm_splits == 1
                        kn_buffer(enc, writes_rows ? bouts[a] : bparts[a], 0ul, 3)
                        if (staged) {
                            kn_kargs(enc, ea_c, 4)
                        } else {
                            kn_kargs(enc, ea_f, 4)
                        }
                        if (staged) {
                            kn_buffer(enc, bk[c], 0ul, mu ? 6 : 5)   //! the matrix unit's flash holds 5 for its mask
                            kn_buffer(enc, bv[c], 0ul, mu ? 7 : 6)
                        }
                        let ethreads = hd.engine_threads > 0 ? hd.engine_threads : hd.tg_threads
                        kn_dispatch(enc, uint3(uint(staged ? tiles : etiles), uint(hd.heads), uint(arm_splits)), uint3(uint(staged ? hd.tg_threads : ethreads), 1u, 1u))
                        if (!writes_rows) {
                            var ca = SqAttnCombDArgs(nchmax = uint(arm_splits), nheads = uint(hd.heads * head_parts), hs = uint(part_dims), hass = 0u,
                                hdiv = uint(head_parts))
                            enc_attn_flash_comb_c_pso(enc, pso_comb, bparts[a], bouts[a], 0ul, ca, bsink, int64(hd.heads * head_parts), int64(mp))
                        }
                    }
                    print("  {mp} / {qoff} [{plan_f.nsplit} | {plan_c.nsplit}]\n")
                    for (c in range(4)) {
                        let f_us = best_us(us[2 * c])
                        let s_us = best_us(us[2 * c + 1])
                        let rel = ptr_peak_rel(floats_of(bouts[2 * c + 1]), floats_of(bouts[2 * c]), int64(mp) * int64(qd))
                        lines++
                        if (f_us < 0.0lf || s_us < 0.0lf) {
                            print("    {CODECS[c]}: a chain failed\n")
                            bad++
                        } elif (!(rel <= BAR)) {
                            print("    {CODECS[c]}: WRONG - largest difference {rel} of the peak\n")
                            bad++
                        } else {
                            print("    {CODECS[c]} | {fmt(":.3f", f_us / 1000.0lf)} | {fmt(":.3f", s_us / 1000.0lf)} | {fmt(":.2f", s_us / f_us)} | {rel}\n")
                        }
                    }
                    for (b in bk) {
                        metal_release(b)
                    }
                    for (b in bv) {
                        metal_release(b)
                    }
                    for (b in bkh) {
                        metal_release(b)
                    }
                    for (b in bvh) {
                        metal_release(b)
                    }
                    for (b in bouts) {
                        metal_release(b)
                    }
                    for (b in bparts) {
                        metal_release(b)
                    }
                    bk |> clear()
                    bv |> clear()
                    bkh |> clear()
                    bvh |> clear()
                    bouts |> clear()
                    bparts |> clear()
                    metal_release(bq)
                    metal_release(bsink)
                    delete qh
                    delete ones
                }
            }
        }
        heads_list |> clear()
        if (bad > 0 || lines == 0) {
            panic("flash_codec_race: {bad} line(s) missed the bar or failed a chain, {lines} printed")
        }
    } else {
        print("no das_metal on this build\n")
    }
}

//! the best of an arm's timed rounds in us, -1 where a round's chain failed
