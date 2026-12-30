options gen2
options _comment_hygiene = true
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

// Pins the K-quant format taxonomy (dasllama_kqformat): enum int values, the stride truth
// against LITERAL byte counts (not read back through the table), the predicates, and the
// one enum<->kernel-id bridge — so the two-id-space footgun ("6 means Q6_K in the kernel-id
// space and KqFmt value 6 in the enum") can never silently return. The radix guard (every id
// under the Vulkan decode block's layer-key radix) skips in a build without the vulkan module.

require dastest/testing_boost public
require dasllama/dasllama_kqformat
require dasllama/dasllama_common   // kq_fmt_row_ok - the dense-row demotion
require dasllama/dasllama_math_default   // k4_sc_mn_words - the k4 dot's whole-superblock decode
require dasllama/dasllama_blocks   // kq_bytes_per_weight - the split estimate's per-format price
require dasllama/dasllama_gguf   // ggml_type_bytes - the disk-byte oracle of the descriptor rows; gguf_need_tensor's refusal
require dasllama/dasllama_load   // conv_row_name - the load report row a converted plane reads under
require dasllama/dasllama_layout   // metal_kq_scale_form - the scale plane's device form and its size
require strings
require dasllama/dasllama_gemm_schema   // the int-id delegation under test
require dasllama/dasllama_gpu_math   // ue4m3_half_f32 - the word the nv4 dot's scale decode answers to
require daslib/math_bits
require ?vulkan dasllama/dasllama_vulkan_common   // DAT_KEY_FMTS, the decode block's layer-key radix
require daslib/enum_trait   // the radix guard walks the whole KqFmt enum
require daslib/rtti   // this_context().last_exception: a refusal read as text

[test(description = "With dasVulkan, every `KqFmt` member's int id sits strictly under `DAT_KEY_FMTS`, so the decode block's layer key never hands one layer another layer's mirror")]
def test_kqfmt_under_dat_key_radix(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        t |> run("every KqFmt id sits under the decode block's layer-key radix") @(t : T?) {
            for (f in type<KqFmt>) {   //! a radix at or below a member's id hands one layer another layer's mirror and sets
                t |> success(int64(int(f)) < DAT_KEY_FMTS, "KqFmt.{f} ({int(f)}) is under DAT_KEY_FMTS ({DAT_KEY_FMTS})")
            }
        }
    } else {
        t |> skip("no vulkan module")
    }
}

[test(description = "Every `KqFmt` member's int value is pinned to a literal 0 through 31, the ids device tags and stream codes key off")]
def test_kqfmt_enum_values(t : T?) {
    t |> run("int(KqFmt.*) values are pinned - device tags and stream codes key off them") @(t : T?) {
        t |> equal(int(KqFmt.q8), 0)
        t |> equal(int(KqFmt.k4), 1)
        t |> equal(int(KqFmt.k5), 2)
        t |> equal(int(KqFmt.k6), 3)
        t |> equal(int(KqFmt.q40), 4)
        t |> equal(int(KqFmt.q51), 5)
        t |> equal(int(KqFmt.iq4xs), 6)
        t |> equal(int(KqFmt.k3), 7)
        t |> equal(int(KqFmt.iq3s), 8)
        t |> equal(int(KqFmt.iq3xxs), 9)
        t |> equal(int(KqFmt.iq4nl), 10)
        t |> equal(int(KqFmt.k2), 11)
        t |> equal(int(KqFmt.iq2s), 12)
        t |> equal(int(KqFmt.iq2xs), 13)
        t |> equal(int(KqFmt.iq2xxs), 14)
        t |> equal(int(KqFmt.mx4), 15)
        t |> equal(int(KqFmt.iq4nl32), 16)
        t |> equal(int(KqFmt.iq3s4), 17)
        t |> equal(int(KqFmt.q4032), 18)
        t |> equal(int(KqFmt.q5032), 19)
        t |> equal(int(KqFmt.nv4), 20)
        t |> equal(int(KqFmt.mlx4), 21)
        t |> equal(int(KqFmt.mlx8), 22)
        t |> equal(int(KqFmt.mlx4b), 23)
        t |> equal(int(KqFmt.mlx8b), 24)
        t |> equal(int(KqFmt.mlx6b), 25)
        t |> equal(int(KqFmt.q20), 26)
        t |> equal(int(KqFmt.q10), 27)
        t |> equal(int(KqFmt.iq1s), 28)
        t |> equal(int(KqFmt.iq1m), 29)
        t |> equal(int(KqFmt.tq2), 30)
        t |> equal(int(KqFmt.tq1), 31)
    }
}

[test(description = "The iq1s and iq1m members are superblock planes both discrete homes stamp off the same bytes the CPU reads: IQ1_S 48 quant bytes and a 2-byte f16 d, IQ1_M 48 quant bytes and its 8 scale bytes, ggml types 19 and 29, kernel and stream ids 13 and 16, their device rows the planes themselves (12 quant words, IQ1_M's two scale words), read at interleave 1")]
def test_kqfmt_iq1_rows(t : T?) {
    t |> run("the 1-bit rows: strides, disk bytes, ids and the device form both discrete homes read") @(t : T?) {
        for (f, qsb, ssb, disk, gt, id in [KqFmt.iq1s, KqFmt.iq1m], [48l, 48l], [2l, 8l], [50l, 56l], [19, 29], [13, 16]) {
            let d = kq_desc(f)
            t |> success(kq_sb(f) && !kq_dense_b32(f), "{f}: a superblock member")
            t |> equal(d.qsb, qsb, "{f}: quant bytes a superblock")
            t |> equal(d.ssb, ssb, "{f}: scale bytes a superblock")
            t |> equal(d.disk_bytes, disk, "{f}: the disk block")
            t |> equal(d.qsb + d.ssb, d.disk_bytes, "{f}: the planes store the disk bytes and nothing more")
            t |> equal(d.ggml_type, gt, "{f}: ggml type")
            t |> equal(d.schema_id, id, "{f}: kernel id")
            t |> equal(d.stream_code, id, "{f}: stream code")
            t |> equal(kq_dev_qsb(f), qsb, "{f}: the device quant row is the plane's")
            t |> equal(kq_dev_ssb(f), ssb, "{f}: the device scale row is the plane's")
            t |> success(kq_dev_is_plane(f) && !kq_discrete_unstamped(f), "{f}: read in place, stamped on the discrete homes")
            t |> equal(int64(IQ1_QWORDS) * 4l, kq_dev_qsb(f), "{f}: IQ1_QWORDS is the device quant row in words")
            t |> equal(int64(IQ1_QH_WORD) * 4l, IQ1_QS_BYTES, "{f}: IQ1_QH_WORD is the word its qh bytes start at")
            t |> success(kq_is_grid1(id) && !kq_reads_packed_planes(int64(id)), "{f}: a 1-bit grid id whose tile reads a decoded panel")
            t |> equal(gguf_kq_fmt_of_type(gt), f, "{f}: the ggml type maps to the member")
        }
        t |> equal(int64(IQ1M_SWORDS) * 4l, kq_dev_ssb(KqFmt.iq1m), "iq1m: IQ1M_SWORDS is its device scale row in words")
    }
}

[test(description = "The mlx affine members are per-32, unstamped on the discrete homes and id-less, with literal quant bytes, 2-byte scale unit, ggml types and disk bytes, and `mlx_affine_ggml_type` maps only real bit and group pairs")]
def test_kqfmt_affine_rows(t : T?) {
    t |> run("the affine members' rows: per-32 planes, the codes verbatim, a 2-byte scale unit a block (a 64-group pair a block pair)") @(t : T?) {
        for (f in [KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b, KqFmt.mlx6b]) {
            t |> success(!kq_sb(f) && kq_block32(f) && kq_dense_b32(f) && kq_dense_b32(int(f)) && kq_mlx_affine(f), "{f} is a per-32 affine member")
            t |> equal(kq_ssb(f), 2l, "{f}: half of the group's 4-byte (scale, bias) pair a block")
            t |> equal(kq_elems(f), 32l)
            t |> equal(kq_desc(f).schema_id, -1, "{f}: no kq kernel takes it by id")
            t |> success(kq_discrete_unstamped(f), "{f}: the Vulkan and CUDA homes stamp none of it")
            t |> equal(kq_fmt_row_ok(f, 2048l), f, "{f} keeps its tag on a whole-group row")
        }
        t |> equal(kq_qsb(KqFmt.mlx4), 16l)
        t |> equal(kq_qsb(KqFmt.mlx8), 32l)
        t |> equal(kq_qsb(KqFmt.mlx4b), 16l)
        t |> equal(kq_qsb(KqFmt.mlx8b), 32l)
        t |> equal(kq_qsb(KqFmt.mlx6b), 24l)
        t |> equal(kq_ggml_type(KqFmt.mlx6b), GGML_TYPE_MLX6B)
        t |> equal(kq_desc(KqFmt.mlx6b).disk_bytes, 24l)
        t |> equal(mlx_affine_bits(GGML_TYPE_MLX6B), 6l)
        t |> equal(mlx_affine_ggml_type(6, 64, true), GGML_TYPE_MLX6B)
        t |> equal(mlx_affine_ggml_type(6, 64, false), -1, "6-bit codes under F16 scales have no member")
        t |> equal(kq_ggml_type(KqFmt.mlx4), GGML_TYPE_MLX4)
        t |> equal(kq_ggml_type(KqFmt.mlx8), GGML_TYPE_MLX8)
        t |> equal(kq_ggml_type(KqFmt.mlx4b), GGML_TYPE_MLX4B)
        t |> equal(kq_ggml_type(KqFmt.mlx8b), GGML_TYPE_MLX8B)
        t |> equal(kq_desc(KqFmt.mlx4).disk_bytes, 16l)
        t |> equal(kq_desc(KqFmt.mlx8).disk_bytes, 32l)
        t |> equal(MLX_PAIR_BYTES, 4l)
        t |> equal(mlx_affine_ggml_type(4, 64, false), GGML_TYPE_MLX4)
        t |> equal(mlx_affine_ggml_type(8, 64, true), GGML_TYPE_MLX8B)
        t |> equal(mlx_affine_ggml_type(4, 32, false), -1, "a 32-group has no member")
        t |> equal(mlx_affine_ggml_type(3, 64, false), -1, "3-bit codes have no member")
        t |> success(!kq_discrete_unstamped(KqFmt.q5032), "a stamped per-32 member is not on the unstamped list (the control)")
    }
}

//! a per-32 low-bit member's literal row: code bytes a 32-block, the scale group, ggml type and stream code, the named and device
//! constants, the scale offsets of `blks`, block 7's device scale offset, `odd` blocks ending inside a group, and `ragged` rows on
//! the 32 lattice whose last group is not whole
struct private LowbitB32Row {
    f : KqFmt
    qsb : int64
    sgroup : int64
    gt : int
    gtc : int
    code : int
    qb : int64
    sb : int64
    sg : int64
    qwords : uint
    sbytes : uint
    dsg : uint
    blks : int64[7]
    soff : int64[7]
    dev7 : int64
    odd : int64
    ragged : int64[2]
}

def private lowbit_b32_rows() : array<LowbitB32Row> {
    return <- [LowbitB32Row(f = KqFmt.q20, qsb = 8l, sgroup = 2l, gt = 42, gtc = GGML_TYPE_Q2_0, code = 55, qb = Q20_QB, sb = Q20_SB, sg = Q20_SGROUP,
            qwords = KQ_Q20_QWORDS, sbytes = KQ_Q20_SBYTES, dsg = KQ_Q20_SGROUP, blks = fixed_array(0l, 1l, 2l, 3l, 7l, 64l, 1001l),
            soff = fixed_array(0l, 0l, 2l, 2l, 6l, 64l, 1000l), dev7 = 6l, odd = 3l, ragged = fixed_array(1376l, 2016l)),
        LowbitB32Row(f = KqFmt.q10, qsb = 4l, sgroup = 4l, gt = 41, gtc = GGML_TYPE_Q1_0, code = 56, qb = Q10_QB, sb = Q10_SB, sg = Q10_SGROUP,
            qwords = KQ_Q10_QWORDS, sbytes = KQ_Q10_SBYTES, dsg = KQ_Q10_SGROUP, blks = fixed_array(0l, 1l, 3l, 4l, 7l, 64l, 1001l),
            soff = fixed_array(0l, 0l, 0l, 2l, 2l, 32l, 500l), dev7 = 2l, odd = 6l, ragged = fixed_array(1344l, 2016l))]
}

//! row `r`'s descriptor, device block constants and ids
def private lowbit_b32_desc_cell(t : T?; r : LowbitB32Row) {
    let f = r.f
    t |> success(!kq_sb(f) && kq_block32(f) && kq_block32(int(f)) && kq_dense_b32(f) && kq_dense_b32(int(f)), "{f} is a per-32 member on both predicates")
    t |> success(!kq_mlx_affine(f) && kq_grouped_b32(f), "{f} is a grouped member, no affine one")
    t |> success(!kq_discrete_unstamped(f), "the Vulkan and CUDA homes stamp {f}")
    t |> equal(kq_qsb(f), r.qsb, "{f}: its code bytes a 32-block")
    t |> equal(kq_desc(f).ssb, 2l, "{f}: one f16 d a scale unit")
    t |> equal(kq_desc(f).sgroup, r.sgroup, "{f}: a scale unit serves {r.sgroup} 32-blocks")
    t |> equal(kq_sgroup(f), r.sgroup)
    t |> equal(kq_group_elems(f), 32l * r.sgroup, "{f}: the disk block's weights")
    t |> equal(kq_elems(f), 32l)
    t |> equal(kq_desc(f).disk_bytes, 18l, "{f}: the disk block is the f16 d and 16 code bytes, one scale unit's 32-blocks")
    t |> equal(kq_desc(f).schema_id, -1, "{f}: no kq kernel takes it by id")
    t |> equal(kq_ggml_type(f), r.gt, "{f}: ggml type {r.gt}")
    t |> equal(r.gtc, r.gt, "{f}: its ggml type constant")
    t |> equal(kq_stream_code(f), r.code)
    t |> equal(ggml_type_bytes(r.gt, 32l * r.sgroup), 18l)
    t |> equal(ggml_type_bytes(r.gt, 2048l), 18l * 2048l / (32l * r.sgroup), "{f}: a 2048-wide row's blocks of 18 bytes")
    t |> equal(gguf_kq_fmt_of_type(r.gt), f, "the type map names {f}")
    t |> equal(kq_fmt_of(r.gt), f)
    t |> equal(r.qb, r.qsb, "{f}: its quant-bytes constant")
    t |> equal(r.sb, 2l, "{f}: its scale-bytes constant")
    t |> equal(r.sg, r.sgroup, "{f}: its group constant")
    t |> equal(int64(r.qwords) * 4l, kq_qsb(f), "{f}: the device block's code words a 32-block")
    t |> equal(int64(r.sbytes), kq_desc(f).ssb, "{f}: the device block's f16 d")
    t |> equal(int64(r.dsg), kq_sgroup(f), "{f}: the device block's group")
}

//! row `r`'s scale unit serving a group: `kq_soff` and `kq_sbytes` address the group, `kq_ssb` refuses
def private lowbit_b32_group_cell(t : T?; r : LowbitB32Row) {
    let f = r.f
    for (blk, off in r.blks, r.soff) {
        t |> equal(kq_soff(f, blk), off, "block {blk}'s scale unit sits at its group's")
    }
    t |> equal(kq_sbytes(f, r.sgroup), 2l)
    t |> equal(kq_sbytes(f, 64l), 2l * 64l / r.sgroup, "{f}: {64l / r.sgroup} groups of one d")
    let b = dev_block_bytes(f)
    t |> equal(b.sgroup, r.sgroup, "the device row carries the group")
    t |> equal(dev_scale_off(b, 7l), r.dev7)
    t |> equal(dev_scale_bytes(b, 64l), 2l * 64l / r.sgroup)
    let why = panic_text() ${
        let s = kq_ssb(f)
        t |> success(false, "unreachable: {s}")
    }
    t |> success(find(why, "{f}") >= 0, "kq_ssb refuses {f} by name: {why}")
    let odd = panic_text() ${
        let s = kq_sbytes(f, r.odd)
        t |> success(false, "unreachable: {s}")
    }
    t |> success(find(odd, "{f}") >= 0, "{r.odd} blocks end inside a group: {odd}")
}

//! row `r`'s row rule: its tag kept on whole groups, off the superblock lattice too; any other row takes q8
def private lowbit_b32_row_rule_cell(t : T?; r : LowbitB32Row) {
    let f = r.f
    t |> equal(kq_fmt_row_ok(f, 2048l), f)
    t |> equal(kq_fmt_row_ok(f, 1408l), f, "Qwen1.5-MoE's expert down: {1408l / (32l * r.sgroup)} groups, off 256")
    t |> equal(kq_fmt_expert_ok(f, 1408l), f)
    for (n in r.ragged) {
        t |> equal(kq_fmt_row_ok(f, n), KqFmt.q8, "{n / 32l} 32-blocks: the last group is not whole")
    }
    t |> equal(kq_fmt_row_ok(f, 650l), KqFmt.q8, "off the 32 lattice")
}

[test(description = "The q20 and q10 members are per-32 plane pairs stamped on the discrete homes and id-less: q20 8 code bytes a 32-block under one 2-byte f16 d a 2-block scale unit (Q2_0's 18-byte 64-weight disk block, ggml type 42, stream code 55), q10 4 sign bytes under one d a 4-block unit (Q1_0's 18-byte 128-weight block, ggml type 41, stream code 56); each scale unit addressed by its group, `kq_ssb` refusing either, and each tag kept only on rows of whole groups; q10's sign levels")]
def test_kqfmt_lowbit_b32_rows(t : T?) {
    var inscope rows <- lowbit_b32_rows()
    for (r in rows) {
        t |> run("{r.f}'s descriptor row, its device block constants and its ids") @(t : T?) {
            lowbit_b32_desc_cell(t, r)
        }
        t |> run("{r.f}'s scale unit serves a {r.sgroup}-block group: kq_soff and kq_sbytes address the group, kq_ssb refuses") @(t : T?) {
            lowbit_b32_group_cell(t, r)
        }
        t |> run("a {r.f} plane keeps its tag on whole {32l * r.sgroup}-weight groups, off the superblock lattice too; any other row takes q8") @(t : T?) {
            lowbit_b32_row_rule_cell(t, r)
        }
    }
    t |> run("q10's sign levels: +1 where the bit is set, -1 where it is clear, element j at bit j % 8 of byte j / 8") @(t : T?) {
        for (k in range(8)) {
            t |> equal(q10_level(uint8(1 << k), k), 1, "bit {k} set")
            t |> equal(q10_level(uint8(255 - (1 << k)), k), -1, "bit {k} clear")
            t |> equal(lowbit_level(uint8(1 << k), k, KqTag_q10()), 1)
        }
        t |> equal(lowbit_codes_a_byte(KqTag_q10()), 8l)
        t |> equal(lowbit_codes_a_byte(KqTag_q20()), 4l)
        t |> equal(Q10_BITS_A_BYTE, 8l)
    }
}

[test(description = "`kq_sb` holds exactly for the superblock lattice on both enum and int ids, and the per-32, nv4 and iq3s4 members' strides, ggml types, schema ids and the Q4_0 codebook match literals")]
def test_kqfmt_predicates(t : T?) {
    t |> run("kq_sb truth table: exactly the superblock lattice") @(t : T?) {
        t |> success(!kq_sb(KqFmt.q8), "q8 is not superblock")
        t |> success(kq_sb(KqFmt.k4), "k4 is superblock")
        t |> success(kq_sb(KqFmt.k5), "k5 is superblock")
        t |> success(kq_sb(KqFmt.k6), "k6 is superblock")
        t |> success(kq_sb(KqFmt.q40), "q40 is superblock")
        t |> success(!kq_sb(KqFmt.q51), "q51 rides per-32 planes")
        t |> success(kq_sb(KqFmt.iq4xs), "iq4xs is superblock")
        t |> success(kq_sb(int(KqFmt.iq4xs)), "the int-id predicate agrees for iq4xs")
        t |> success(kq_sb(KqFmt.k3), "k3 is superblock")
        t |> success(kq_sb(int(KqFmt.k3)), "the int-id predicate agrees for k3")
        t |> success(kq_sb(KqFmt.iq3s), "iq3s is superblock")
        t |> success(kq_sb(KqFmt.iq3xxs), "iq3xxs is superblock")
        t |> success(kq_sb(KqFmt.iq4nl), "iq4nl is superblock")
        t |> success(kq_sb(KqFmt.k2), "k2 is superblock")
        t |> success(kq_sb(int(KqFmt.iq3s)), "the int-id predicate agrees for iq3s")
        t |> success(kq_sb(int(KqFmt.iq3xxs)), "the int-id predicate agrees for iq3xxs")
        t |> success(kq_sb(int(KqFmt.iq4nl)), "the int-id predicate agrees for iq4nl")
        t |> success(kq_sb(int(KqFmt.k2)), "the int-id predicate agrees for k2")
        t |> success(kq_sb(KqFmt.iq2s), "iq2s is superblock")
        t |> success(kq_sb(int(KqFmt.iq2s)), "the int-id predicate agrees for iq2s")
        t |> success(kq_sb(KqFmt.iq2xs), "iq2xs is superblock")
        t |> success(kq_sb(int(KqFmt.iq2xs)), "the int-id predicate agrees for iq2xs")
        t |> success(kq_sb(KqFmt.iq2xxs), "iq2xxs is superblock")
        t |> success(kq_sb(int(KqFmt.iq2xxs)), "the int-id predicate agrees for iq2xxs")
        t |> success(!kq_sb(KqFmt.mx4), "mx4 rides per-32 planes")
        t |> success(kq_block32(KqFmt.mx4) && kq_block32(int(KqFmt.mx4)), "mx4 is a per-32 format on both predicates")
        t |> equal(kq_qsb(KqFmt.mx4), 16l)   // 16 nibble bytes a block
        t |> equal(kq_ssb(KqFmt.mx4), 1l)    // one E8M0 byte a block
        t |> equal(kq_elems(KqFmt.mx4), 32l)
        t |> success(!kq_sb(KqFmt.iq4nl32) && kq_block32(KqFmt.iq4nl32) && kq_block32(int(KqFmt.iq4nl32)), "iq4nl32 is a per-32 format on both predicates")
        t |> equal(kq_qsb(KqFmt.iq4nl32), 16l)   // per 32-BLOCK: the 16 nibble bytes
        t |> equal(kq_ssb(KqFmt.iq4nl32), 2l)    // per 32-BLOCK: f16 d
        t |> equal(kq_elems(KqFmt.iq4nl32), 32l)
        t |> equal(kq_ggml_type(KqFmt.iq4nl32), GGML_TYPE_IQ4_NL)   // iq4nl's disk blocks, q51's plane form
        t |> success(!kq_sb(KqFmt.q4032) && kq_block32(KqFmt.q4032) && kq_block32(int(KqFmt.q4032)), "q4032 is a per-32 format on both predicates")
        t |> equal(kq_qsb(KqFmt.q4032), 16l)   // per 32-BLOCK: the 16 nibble bytes
        t |> equal(kq_ssb(KqFmt.q4032), 2l)    // per 32-BLOCK: f16 d
        t |> equal(kq_elems(KqFmt.q4032), 32l)
        t |> equal(kq_ggml_type(KqFmt.q4032), GGML_TYPE_Q4_0)
        t |> equal(kq_desc(KqFmt.q4032).schema_id, -1)          // no kq kernel takes it by id
        t |> success(!kq_sb(KqFmt.q5032) && kq_block32(KqFmt.q5032) && kq_block32(int(KqFmt.q5032)), "q5032 is a per-32 format on both predicates")
        t |> equal(kq_qsb(KqFmt.q5032), 20l)   // per 32-BLOCK: the 16 nibble bytes and the qh word
        t |> equal(kq_ssb(KqFmt.q5032), 2l)    // per 32-BLOCK: f16 d
        t |> equal(kq_elems(KqFmt.q5032), 32l)
        t |> equal(kq_ggml_type(KqFmt.q5032), GGML_TYPE_Q5_0)
        t |> success(kq_sb(KqFmt.nv4) && kq_sb(int(KqFmt.nv4)), "nv4 is superblock on both predicates")
        t |> equal(kq_qsb(KqFmt.nv4), 128l)   // 128 nibble bytes a superblock, the k4 tiling
        t |> equal(kq_ssb(KqFmt.nv4), 16l)    // sixteen UE4M3 sub-block scales a superblock
        t |> equal(kq_elems(KqFmt.nv4), 256l)
        t |> equal(kq_ggml_type(KqFmt.nv4), GGML_TYPE_NVFP4)
        t |> equal(GGML_TYPE_NVFP4, 40)
        t |> equal(kq_desc(KqFmt.nv4).schema_id, 49)
        t |> equal(kq_desc(KqFmt.nv4).disk_bytes, 144l)   // four 36-byte disk blocks
        t |> equal(kq_desc(KqFmt.q5032).schema_id, -1)          // no kq kernel takes it by id
        for (q in range(16)) {
            t |> equal(int(Q40_LUT[q]), q - 8, "the linear codebook's level {q}")
        }
        t |> success(kq_sb(KqFmt.iq3s4) && kq_sb(int(KqFmt.iq3s4)), "iq3s4 is a superblock format on both predicates")
        t |> equal(kq_qsb(KqFmt.iq3s4), IQ4XS_QSB)   // the k4 nibble tiling: 128 codebook-index bytes
        t |> equal(kq_ssb(KqFmt.iq3s4), IQ3S_SSB)    // iq3s's own scale row: f16 d + 8 x (1 + 2s)
        t |> equal(kq_elems(KqFmt.iq3s4), 256l)
        t |> equal(kq_ggml_type(KqFmt.iq3s4), GGML_TYPE_IQ3_S)   // IQ3_S disk blocks, the iq4xs plane shape
    }
}

[test(description = "The tq2 and tq1 rows: superblock members whose planes take their disk blocks' bytes and no more - TQ2_0's 66 (64 quant bytes and the f16 d) under ggml type 35 and kernel id 22, TQ1_0's 54 (the 48 qs and 4 qh bytes and the f16 d) under type 34 and id 21 - both discrete homes stamping them off the same bytes (tq1's 13 quant words and the f16 d a superblock), each tile reading the packed planes")]
def test_kqfmt_ternary_rows(t : T?) {
    t |> run("the ternary rows: strides, disk bytes, ggml types, schema ids and the device form match literals") @(t : T?) {
        for (f, qsb, named, disk, gt, id in [KqFmt.tq2, KqFmt.tq1], [64l, 52l], [TQ2_QSB, TQ1_QSB], [66l, 54l], [35, 34], [22, 21]) {
            t |> success(kq_sb(f) && kq_sb(int(f)), "{f} is superblock on both predicates")
            t |> equal(kq_qsb(f), qsb, "{f}: quant bytes a superblock")
            t |> equal(named, qsb, "{f}: its quant-bytes constant")
            t |> equal(kq_ssb(f), 2l, "{f}: the f16 d alone")
            t |> equal(kq_elems(f), 256l)
            t |> equal(kq_ggml_type(f), gt, "{f}: ggml type {gt}")
            t |> equal(kq_desc(f).schema_id, id, "{f}: kernel id")
            t |> equal(kq_desc(f).disk_bytes, disk, "{f}: the disk block")
            t |> equal(kq_qsb(f) + kq_ssb(f), kq_desc(f).disk_bytes, "the {f} planes take the disk block's bytes, no more")
            t |> success(!kq_discrete_unstamped(f), "{f}: the Vulkan and CUDA homes stamp it")
            t |> equal(kq_dev_qsb(f) + kq_dev_ssb(f), kq_desc(f).disk_bytes, "{f}'s device planes take the disk block's bytes, no more")
            t |> success(kq_reads_packed_planes(int64(kq_schema_id(f))), "{f}'s tile reads the packed planes, k2's way")
        }
        t |> equal(TQ2_SSB, 2l)
        t |> equal(TQ1_SSB, 2l)
        t |> equal(GGML_TYPE_TQ2_0, 35)
        t |> equal(GGML_TYPE_TQ1_0, 34)
        t |> equal(TQ1_DWORDS, 64)
        t |> equal(int64(TQ1_QWORDS) * 4l, kq_dev_qsb(KqFmt.tq1), "TQ1_QWORDS is tq1's device quant row in words")
    }
}

[test(description = "Every K-quant format's quant and scale strides and their named constants equal the literal byte layouts, the IQ4_NL codebook is upstream's monotonic table, and the iq3s4 codebook steps odd magnitudes by 2")]
def test_kqfmt_strides(t : T?) {
    t |> run("typed strides match the literal byte layouts") @(t : T?) {
        t |> equal(kq_qsb(KqFmt.k4), 128l)    // 128 nibble bytes
        t |> equal(kq_ssb(KqFmt.k4), 20l)     // 16B disk block + 4B pad
        t |> equal(kq_qsb(KqFmt.k5), 160l)    // 128 nibbles + 32 qh
        t |> equal(kq_ssb(KqFmt.k5), 20l)
        t |> equal(kq_qsb(KqFmt.k6), 192l)    // 128 ql + 64 qh
        t |> equal(kq_ssb(KqFmt.k6), 18l)     // 16 sub-scales + f16 d
        t |> equal(kq_qsb(KqFmt.q40), 128l)   // k4 tiling
        t |> equal(kq_ssb(KqFmt.q40), 16l)    // 8 x f16 d
        t |> equal(kq_qsb(KqFmt.q51), 20l)    // per 32-BLOCK: 16 nibbles + 4 qh
        t |> equal(kq_ssb(KqFmt.q51), 4l)     // per 32-BLOCK: f16 d + f16 m
        t |> equal(kq_qsb(KqFmt.iq4xs), 128l) // the q40 tiling (disk k/k+16 pairing)
        t |> equal(kq_ssb(KqFmt.iq4xs), 20l)  // f16 d + 8 int8 sub-scales in the k4 row shape
        t |> equal(kq_qsb(KqFmt.k3), 96l)     // 64 qs + 32 hmask, verbatim
        t |> equal(kq_ssb(KqFmt.k3), 18l)     // the k6 row: 16 int8 sub-scales + f16 d
        t |> equal(kq_qsb(KqFmt.iq3s), 104l)  // [64 qs][8 qh][32 signs], verbatim
        t |> equal(kq_qsb(KqFmt.iq3xxs), 96l)  // [64 qs][32 aux], verbatim
        t |> equal(kq_qsb(KqFmt.iq4nl), 128l)  // q40's nibble plane, verbatim
        t |> equal(kq_ssb(KqFmt.iq3s), 20l)   // the k4 row: f16 d + 8 int8 (1 + 2s)
        t |> equal(kq_ssb(KqFmt.iq3xxs), 20l) // the same row: f16 d halved + 8 x (2ls + 1)
        t |> equal(kq_ssb(KqFmt.iq4nl), 16l)  // q40's row: 8 x f16 d
        t |> equal(kq_qsb(KqFmt.k2), 64l)     // 64 qs bytes, verbatim
        t |> equal(kq_ssb(KqFmt.k2), 20l)     // [f16 d][f16 dmin][16 sc/min bytes]
        t |> equal(kq_qsb(KqFmt.iq2s), 72l)   // [32 idx][32 signs][8 qh], verbatim
        t |> equal(kq_ssb(KqFmt.iq2s), 20l)   // f16 d/8 + 16 x (1 + 2s) strips
        t |> equal(kq_qsb(KqFmt.iq2xs), 64l)  // 32 u16 [9-bit grid idx][7-bit ksigns idx] words, verbatim
        t |> equal(kq_ssb(KqFmt.iq2xs), 20l)  // the iq2s row exactly - f16 d/8 + 16 x (1 + 2s)
        t |> equal(kq_qsb(KqFmt.iq2xxs), 64l)  // 8 blocks x [4 grid bytes][aux32 signs + ls], verbatim
        t |> equal(kq_ssb(KqFmt.iq2xxs), 20l)  // the iq2s row exactly - f16 d/8 + 16 x (1 + 2s)
    }
    t |> run("named constants agree with the literals") @(t : T?) {
        t |> equal(K4_QSB, 128l)
        t |> equal(K4_SSB, 20l)
        t |> equal(K5_QSB, 160l)
        t |> equal(K5_SSB, 20l)
        t |> equal(K6_QSB, 192l)
        t |> equal(K6_SSB, 18l)
        t |> equal(Q40_QSB, 128l)
        t |> equal(Q40_SSB, 16l)
        t |> equal(Q51_QB, 20l)
        t |> equal(Q51_SB, 4l)
        t |> equal(IQ4XS_QSB, 128l)
        t |> equal(IQ4XS_SSB, 20l)
        t |> equal(K3_QSB, 96l)
        t |> equal(K3_SSB, 18l)
        t |> equal(K2_QSB, 64l)
        t |> equal(K2_SSB, 20l)
        t |> equal(IQ2S_QSB, 72l)
        t |> equal(IQ2S_SSB, 20l)
        t |> equal(IQ2XS_QSB, 64l)
        t |> equal(IQ2XS_SSB, 20l)
        t |> equal(IQ2XXS_QSB, 64l)
        t |> equal(IQ2XXS_SSB, 20l)
        t |> equal(IQ3S_QSB, 104l)
        t |> equal(IQ3S_SSB, 20l)
    }
    t |> run("the IQ4_NL codebook is upstream's kvalues_iq4nl") @(t : T?) {
        t |> equal(int(IQ4NL_LUT[0]), -127)
        t |> equal(int(IQ4NL_LUT[7]), -10)
        t |> equal(int(IQ4NL_LUT[8]), 1)
        t |> equal(int(IQ4NL_LUT[15]), 113)
        for (i in range(15)) {
            t |> success(int(IQ4NL_LUT[i]) < int(IQ4NL_LUT[i + 1]), "the codebook is monotonic")
        }
    }
    t |> run("the iq3s4 codebook is the signed odd magnitudes of the IQ3_S grid") @(t : T?) {
        t |> equal(int(IQ3S4_LUT[0]), -15)
        t |> equal(int(IQ3S4_LUT[7]), -1)
        t |> equal(int(IQ3S4_LUT[8]), 1)
        t |> equal(int(IQ3S4_LUT[15]), 15)
        for (i in range(16)) {
            t |> equal(iq3s4_index(int(IQ3S4_LUT[i])), i, "the index inverts the codebook")
        }
        for (i in range(15)) {
            t |> equal(int(IQ3S4_LUT[i + 1]) - int(IQ3S4_LUT[i]), 2, "the codebook steps by 2")
        }
    }
}

[test(description = "`IQ3S_GRID` matches upstream's iq3s_grid at its first and last entries, and the worker-safe `iq3s_grid` local agrees with it at sampled entries")]
def test_kqfmt_grid(t : T?) {
    t |> run("the IQ3_S grid is upstream's iq3s_grid, and the worker-safe local agrees") @(t : T?) {
        t |> equal(IQ3S_GRID[0], 0x01010101u)
        t |> equal(IQ3S_GRID[511], 0x0f0f0101u)
        let lut = iq3s_grid()
        t |> equal(IQ3S_GRID[256], lut[256])
        t |> equal(IQ3S_GRID[303], lut[303])
    }
    t |> run("the packed 1-bit grid is upstream's iq1s_grid two bits a weight, and the worker-safe local agrees") @(t : T?) {
        let grid = iq1s_grid()
        t |> equal(iq1_grid_entry(IQ1S_GRID, 0), 0x0000u, "entry 0: all -1")
        t |> equal(iq1_grid_entry(IQ1S_GRID, 1), 0x0002u, "entry 1: +1 then seven -1")
        t |> equal(iq1_grid_entry(IQ1S_GRID, 2), 0x0005u, "entry 2: 0, 0, then six -1")
        t |> equal(iq1_grid_entry(IQ1S_GRID, 601), 0x2985u, "entry 601: upstream's 0xff01010001ff0000")
        t |> equal(iq1_grid_entry(IQ1S_GRID, 2047), 0xAAAAu, "entry 2047: all +1")
        for (e in [3, 600, 1024, 1500, 2046]) {
            t |> equal(iq1_grid_entry(grid, e), iq1_grid_entry(IQ1S_GRID, e), "the local agrees at entry {e}")
        }
        var fnv = 0xcbf29ce484222325ul
        var agree = 0
        for (e in range(2048)) {
            let v = iq1_grid_entry(grid, e)
            for (j in range(8)) {
                t |> success(((v >> uint(2 * j)) & 3u) != 3u, "entry {e}: weight {j} is a ternary code")
            }
            fnv = (fnv ^ uint64(v & 0xFFu)) * 0x100000001b3ul
            fnv = (fnv ^ uint64(v >> 8u)) * 0x100000001b3ul
            agree += v == iq1_grid_entry(IQ1S_GRID, e) ? 1 : 0
        }
        t |> equal(agree, 2048, "the local agrees at every entry")
        t |> equal(fnv, 0x03f1880817eeffa4ul,
            "all 2048 entries: FNV-1a 64 of upstream's table packed two bits a weight, low byte first")
    }
}

[test(description = "`kq_schema_id` maps each lattice format to its pinned kernel id, and the int-id stride forms answer the same strides as the enum forms for every one")]
def test_kqfmt_id_bridge(t : T?) {
    t |> run("kq_schema_id is the one enum->kernel-id bridge (3/4/5/6/40/44/33)") @(t : T?) {
        t |> equal(kq_schema_id(KqFmt.k4), 4)
        t |> equal(kq_schema_id(KqFmt.k5), 5)
        t |> equal(kq_schema_id(KqFmt.k6), 6)
        t |> equal(kq_schema_id(KqFmt.q40), 40)
        t |> equal(kq_schema_id(KqFmt.iq4xs), 44)
        t |> equal(kq_schema_id(KqFmt.k3), 3)
        t |> equal(kq_schema_id(KqFmt.iq3s), 33)
        t |> equal(kq_schema_id(KqFmt.iq3xxs), 34)
        t |> equal(kq_schema_id(KqFmt.iq4nl), 45)
        t |> equal(kq_schema_id(KqFmt.k2), 2)
        t |> equal(kq_schema_id(KqFmt.iq2s), 23)
        t |> equal(kq_schema_id(KqFmt.iq2xs), 24)
        t |> equal(kq_schema_id(KqFmt.iq2xxs), 25)
        t |> equal(kq_schema_id(KqFmt.iq3s4), 35)
        t |> equal(kq_schema_id(KqFmt.iq1s), 13)
        t |> equal(kq_schema_id(KqFmt.iq1m), 16)
        t |> equal(kq_schema_id(KqFmt.tq2), 22)
        t |> equal(kq_schema_id(KqFmt.tq1), 21)
    }
    t |> run("gemm_schema's int-id forms delegate to the same truth") @(t : T?) {
        for (f in [KqFmt.k4, KqFmt.k5, KqFmt.k6, KqFmt.q40, KqFmt.iq4xs, KqFmt.k3, KqFmt.iq3s, KqFmt.iq3xxs, KqFmt.iq4nl, KqFmt.k2, KqFmt.iq2s, KqFmt.iq2xs, KqFmt.iq2xxs, KqFmt.iq3s4, KqFmt.iq1s, KqFmt.iq1m, KqFmt.tq2, KqFmt.tq1]) {
            t |> equal(kq_qsb(kq_schema_id(f)), kq_qsb(f))
            t |> equal(kq_ssb(kq_schema_id(f)), kq_ssb(f))
        }
    }
}

[test(description = "Every `KqFmt` member but q20 and q10 keeps a scale unit a stride unit (`sgroup` 1, on the device row too), q20 one a 2-block group, q10 a 4-block one, so on every other per-32 member `kq_soff` / `kq_sbytes` and `dev_scale_off` / `dev_scale_bytes` are the per-block stride's products, and q8's planeless scale refuses them")]
def test_kqfmt_scale_group(t : T?) {
    t |> run("every member but q20 and q10 keeps a scale unit a stride unit") @(t : T?) {
        for (f in type<KqFmt>) {
            let sg = f == KqFmt.q20 ? 2l : (f == KqFmt.q10 ? 4l : 1l)
            t |> equal(kq_desc(f).sgroup, sg, "{f}: its scale unit's stride units")
            t |> equal(kq_sgroup(f), sg, "{f}: kq_sgroup reads the row")
            t |> equal(dev_block_bytes(f).sgroup, sg, "{f}: the device row carries the same group")
        }
    }
    t |> run("a per-32 member's scale offset and byte count are blk x ssb where its unit serves one block") @(t : T?) {
        for (f in type<KqFmt>) {
            continue if (kq_sb(f) || f == KqFmt.q8 || kq_sgroup(f) != 1l)
            let ssb = kq_ssb(f)
            let b = dev_block_bytes(f)
            for (blk in [0l, 1l, 2l, 7l, 64l, 1001l]) {
                t |> equal(kq_soff(f, blk), blk * ssb, "{f}: block {blk}'s scale offset")
                t |> equal(kq_sbytes(f, blk), blk * ssb, "{f}: {blk} blocks' scale bytes")
                t |> equal(dev_scale_off(b, blk), blk * b.ssb, "{f}: block {blk}'s device scale offset")
                t |> equal(dev_scale_bytes(b, blk), blk * b.ssb, "{f}: {blk} blocks' device scale bytes")
            }
        }
    }
    t |> run("q8 keeps no stride-walked scale plane: the group helpers refuse it as kq_ssb does") @(t : T?) {
        let why = panic_text() ${
            let o = kq_soff(KqFmt.q8, 1l)
            t |> success(false, "unreachable: {o}")
        }
        t |> success(!empty(why), "kq_soff refuses q8: {why}")
    }
}

[test(description = "Every descriptor row's disk bytes equal ggml's block bytes and its schema id round-trips or is -1 off the lattice, bytes per weight follow the stride table, and every stream code is pinned")]
def test_kqfmt_elems_and_stream(t : T?) {   // nolint:STYLE038 - one pin per KqFmt member
    t |> run("elems per stride unit: 256 for the lattice, 32 elsewhere") @(t : T?) {
        t |> equal(kq_elems(KqFmt.k4), 256l)
        t |> equal(kq_elems(KqFmt.k5), 256l)
        t |> equal(kq_elems(KqFmt.k6), 256l)
        t |> equal(kq_elems(KqFmt.q40), 256l)
        t |> equal(kq_elems(KqFmt.iq4xs), 256l)
        t |> equal(kq_elems(KqFmt.k3), 256l)
        t |> equal(kq_elems(KqFmt.iq3s), 256l)
        t |> equal(kq_elems(KqFmt.iq3xxs), 256l)
        t |> equal(kq_elems(KqFmt.iq4nl), 256l)
        t |> equal(kq_elems(KqFmt.k2), 256l)
        t |> equal(kq_elems(KqFmt.iq2s), 256l)
        t |> equal(kq_elems(KqFmt.iq2xs), 256l)
        t |> equal(kq_elems(KqFmt.iq2xxs), 256l)
        t |> equal(kq_elems(KqFmt.iq3s4), 256l)
        t |> equal(kq_elems(KqFmt.iq1s), 256l)
        t |> equal(kq_elems(KqFmt.iq1m), 256l)
        t |> equal(kq_elems(KqFmt.q8), 32l)
        t |> equal(kq_elems(KqFmt.q51), 32l)
    }
    t |> run("a ModelOpt NVFP4 codes tensor counts two codes a byte, is the nv4 member's, and its superblock is the descriptor's") @(t : T?) {
        t |> equal(ggml_type_bytes(GGML_TYPE_FP4_CODES, KQ_SB_ELEMS), 128l, "a superblock's codes are 128 bytes")
        t |> equal(ggml_type_bytes(GGML_TYPE_FP4_CODES, KQ_SB_ELEMS), FP4_SB_CODES, "... the count the transcode strides its codes by")
        t |> equal(gguf_kq_fmt_of_type(GGML_TYPE_FP4_CODES), KqFmt.nv4, "the type map names nv4")
        t |> equal(ggml_type_bytes(GGML_TYPE_A4G32_CODES, KQ_B32_ELEMS), 16l, "a 32-group's 4-bit codes are 16 bytes")
        t |> equal(gguf_kq_fmt_of_type(GGML_TYPE_A4G32_CODES), KqFmt.q51, "... and the q51 member's")
        t |> equal(FP4_SB_SCALES, NV4_SSB, "a block scale a sub-block, as the scale plane holds them")
        t |> equal(NV4_BLOCK_ELEMS, 64l, "a disk block's weights")
        t |> equal(NV4_BLOCK_BYTES, 36l, "a disk block's bytes: four scales and 32 nibble bytes")
        t |> equal(NV4_DISK_SB, kq_desc(KqFmt.nv4).disk_bytes, "the disk superblock the codes are rebuilt into is the descriptor's")
    }
    t |> run("every descriptor row's disk bytes are the ggml block bytes of its type, and its ids round-trip") @(t : T?) {
        for (f in type<KqFmt>) {
            let d = kq_desc(f)
            t |> equal(d.fmt, f, "row {f} names itself")
            t |> equal(d.disk_bytes, ggml_type_bytes(d.ggml_type, d.elems * d.sgroup), "{f}: disk bytes per scale unit's stride units")
            t |> equal(d.elems, kq_sb(f) ? 256l : 32l, "{f}: stride unit")
            if (kq_sb(f)) {
                var back = KqFmt.q8
                t |> success(kq_fmt_of_id(d.schema_id, back) && back == f, "{f}: the schema id names the row back")
                t |> success(d.qsb > 0l && d.ssb > 0l, "{f}: a lattice format has a plane pair")
            } else {
                t |> equal(d.schema_id, -1, "{f}: no kernel id off the lattice")
            }
        }
        var none = KqFmt.q8
        t |> success(!kq_fmt_of_id(99, none), "an id no format carries")
        none = KqFmt.k4
        t |> success(!kq_fmt_of_id(-1, none), "the off-lattice rows' -1 names no format")
        t |> equal(none, KqFmt.k4, "a refused id leaves the out slot alone")
        t |> success(!kq_sb(-1) && !kq_sb(KQ_FMT_COUNT) && !kq_sb(99), "an int off the enum is not a lattice format")
        var tripped = false
        try {
            let f = kq_fmt_of_id(99, "test")
            t |> success(false, "unreachable: {f}")
        } recover {
            tripped = true
        }
        t |> success(tripped, "the panicking overload refuses an id no row carries")
    }
    t |> run("kq_bytes_per_weight is the stride table's arithmetic on every superblock format") @(t : T?) {
        for (f in type<KqFmt>) {
            if (kq_sb(f)) {
                let want = float(kq_qsb(f) + kq_ssb(f)) / float(kq_elems(f))
                t |> equal(kq_bytes_per_weight(f), want, "bytes per weight of {f}")
            }
        }
        t |> equal(kq_bytes_per_weight(KqFmt.q8), 34.0 / 32.0, "q8: 32 quants + an f16 scale per block")
    }
    t |> run("stream/repack region codes are pinned") @(t : T?) {
        t |> equal(kq_stream_code(KqFmt.q8), 0)
        t |> equal(kq_stream_code(KqFmt.q51), 2)
        t |> equal(kq_stream_code(KqFmt.k4), 4)
        t |> equal(kq_stream_code(KqFmt.k5), 5)
        t |> equal(kq_stream_code(KqFmt.k6), 6)
        t |> equal(kq_stream_code(KqFmt.q40), 40)
        t |> equal(kq_stream_code(KqFmt.iq4xs), 44)
        t |> equal(kq_stream_code(KqFmt.k3), 3)
        t |> equal(kq_stream_code(KqFmt.iq3s), 33)
        t |> equal(kq_stream_code(KqFmt.iq3xxs), 34)
        t |> equal(kq_stream_code(KqFmt.iq4nl), 45)
        t |> equal(kq_stream_code(KqFmt.k2), 20)   // kernel id 2 = q51's stream tag
        t |> equal(kq_stream_code(KqFmt.iq2s), 23)
        t |> equal(kq_stream_code(KqFmt.iq2xs), 24)
        t |> equal(kq_stream_code(KqFmt.iq2xxs), 25)
        t |> equal(kq_stream_code(KqFmt.mx4), 39)
        t |> equal(kq_stream_code(KqFmt.iq4nl32), 46)
        t |> equal(kq_stream_code(KqFmt.iq3s4), 35)
        t |> equal(kq_stream_code(KqFmt.q4032), 47)
        t |> equal(kq_stream_code(KqFmt.q5032), 48)
        t |> equal(kq_stream_code(KqFmt.nv4), 49)
        t |> equal(kq_stream_code(KqFmt.mlx4), 50)
        t |> equal(kq_stream_code(KqFmt.mlx8), 51)
        t |> equal(kq_stream_code(KqFmt.mlx4b), 52)
        t |> equal(kq_stream_code(KqFmt.mlx8b), 53)
        t |> equal(kq_stream_code(KqFmt.mlx6b), 54)
        t |> equal(kq_stream_code(KqFmt.q20), 55)
        t |> equal(kq_stream_code(KqFmt.q10), 56)
        t |> equal(kq_stream_code(KqFmt.iq1s), 13)
        t |> equal(kq_stream_code(KqFmt.iq1m), 16)
        t |> equal(kq_stream_code(KqFmt.tq2), 22)
        t |> equal(kq_stream_code(KqFmt.tq1), 21)
    }
}

[test(description = "The halved IQ3_XXS grid matches its local with every byte even in 2..30 or 31, ksigns carry even parity in bit 7, and `f16_half_bits` halves normal, negative and edge-subnormal f16 exactly")]
def test_iq3xxs_tables(t : T?) {
    t |> run("the halved IQ3_XXS grid, ksigns and the f16 halver hold their contracts") @(t : T?) {
        let lut = iq3xxs_grid()
        for (i in range(256)) {
            t |> equal(IQ3XXS_GRID[i], lut[i])
            for (b in range(4)) {
                let v = int((lut[i] >> uint(8 * b)) & 0xFFu)
                // the disk levels 4..62 halved: even 2..30 plus 31 (the 62 top level)
                t |> success(v == 31 || (v >= 2 && v <= 30 && v % 2 == 0), "halved grid byte in range")
            }
        }
        let ks = ksigns_iq2xs()
        for (i in range(128)) {
            t |> equal(int(KSIGNS_IQ2XS[i]), int(ks[i]))
            var parity = 0
            for (b in range(7)) {
                parity ^= (i >> b) & 1
            }
            t |> equal(int(ks[i]), i | (parity << 7))   // bit 7 = even parity of the 7-bit index
        }
        // exact halving: a normal f16 halves by exponent decrement (0x3400 = 0.25 -> 0x3000 =
        // 0.125), the sign rides along, and the exp==1 edge shifts into the subnormal space
        t |> equal(f16_half_bits(0x3400u), 0x3000u)
        t |> equal(f16_half_bits(0xB400u), 0xB000u)
        t |> equal(f16_half_bits(0x0400u), 0x0200u)
    }
}

[test(description = "Each per-32 format's quant words and scale bytes - a scale unit's blocks' - sum to its descriptor's disk bytes, and every per-32 and mlx block fits the one-block scratch")]
def test_b32_plane_words(t : T?) {
    t |> run("a per-32 block's quant words and scale bytes are its disk bytes") @(t : T?) {
        t |> equal(int64(KQ_Q51_QWORDS * 4u + KQ_Q51_SBYTES), kq_desc(KqFmt.q51).disk_bytes, "q51: five quant words (the nibbles, the qh word) and the d | m halves")
        t |> equal(int64(KQ_B32_QWORDS * 4u + KQ_IQ4NL32_SBYTES), kq_desc(KqFmt.iq4nl32).disk_bytes, "iq4nl32: four nibble words and the d half")
        t |> equal(int64(KQ_B32_QWORDS * 4u + KQ_MX4_SBYTES), kq_desc(KqFmt.mx4).disk_bytes, "mx4: four nibble words and the E8M0 byte")
        t |> equal(int64(KQ_B32_QWORDS * 4u + KQ_Q4032_SBYTES), kq_desc(KqFmt.q4032).disk_bytes, "q4032: four nibble words and the d half")
        t |> equal(int64(KQ_Q5032_QWORDS * 4u + KQ_Q5032_SBYTES), kq_desc(KqFmt.q5032).disk_bytes, "q5032: five quant words (the nibbles, the qh word) and the d half")
        t |> equal(int64(KQ_Q20_QWORDS * 4u * KQ_Q20_SGROUP + KQ_Q20_SBYTES), kq_desc(KqFmt.q20).disk_bytes, "q20: two code words a block, two blocks, and the group's d half")
        t |> success(kq_qsb(KqFmt.q20) <= int64(B32_MAX_QB) && kq_desc(KqFmt.q20).ssb <= int64(B32_MAX_SB), "q20: one block fits the one-block scratch")
        t |> equal(int64(KQ_Q10_QWORDS * 4u * KQ_Q10_SGROUP + KQ_Q10_SBYTES), kq_desc(KqFmt.q10).disk_bytes, "q10: one sign word a block, four blocks, and the group's d half")
        t |> success(kq_qsb(KqFmt.q10) <= int64(B32_MAX_QB) && kq_desc(KqFmt.q10).ssb <= int64(B32_MAX_SB), "q10: one block fits the one-block scratch")
        t |> equal(B32_NIB_BYTES, 16l, "the 16 nibble bytes of a per-32 block")
        t |> equal(B5_QH_BYTES, 4l, "the qh word after them")
        t |> equal(B32_NIB_BYTES + B5_QH_BYTES, kq_qsb(KqFmt.q51), "q51's quant block")
        t |> equal(B32_NIB_BYTES + B5_QH_BYTES, kq_qsb(KqFmt.q5032), "q5032's quant block")
        for (f in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032, KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b, KqFmt.mlx6b]) {
            t |> success(kq_qsb(f) <= int64(B32_MAX_QB) && kq_ssb(f) <= int64(B32_MAX_SB),
                "{f}: one block fits the one-block scratch")
        }
    }
}

[test(description = "`kq_fmt_row_ok` and `kq_fmt_expert_ok` move Q4_0 and IQ4_NL rows off the superblock lattice to their per-32 planes, other formats off it to q8, keep q51 and q5032 on 32-multiples, and send rows off 32 to q8")]
def test_kq_fmt_row_demotion(t : T?) {
    t |> run("the 32-block disk formats take their per-32 planes on rows the superblock walkers cannot tile") <| @(t : T?) {
        // 704 = 22 blocks of 32, not a 256-multiple: q40 and iq4nl to their per-32 planes, k5 to q8
        t |> equal(kq_fmt_row_ok(KqFmt.q40, 704l), KqFmt.q4032)
        t |> equal(kq_fmt_row_ok(KqFmt.q40, 650l), KqFmt.q8)              // off the 32 lattice too: the q8 rail
        t |> equal(kq_fmt_row_ok(KqFmt.iq4nl, 704l), KqFmt.iq4nl32)
        t |> equal(kq_fmt_row_ok(KqFmt.k5, 704l), KqFmt.q8)
        t |> equal(kq_fmt_row_ok(KqFmt.nv4, 1408l), KqFmt.q8)    // NVFP4's 64-weight disk block fills a 1408 row the nv4 superblock cannot: the q8 rail
        t |> equal(kq_fmt_row_ok(KqFmt.nv4, 1536l), KqFmt.nv4)
        t |> equal(kq_fmt_row_ok(KqFmt.iq4nl, 768l), KqFmt.iq4nl)
        t |> equal(kq_fmt_row_ok(KqFmt.q40, 768l), KqFmt.q40)
        // the two other gemma widths off the superblock lattice: 1152 (gemma-3-1b dim), 2112 (gemma-4 26B dense down)
        for (w in [1152l, 2112l]) {
            t |> equal(kq_fmt_row_ok(KqFmt.q40, w), KqFmt.q4032, "q40 at {w}")
            t |> equal(kq_fmt_row_ok(KqFmt.iq4nl, w), KqFmt.iq4nl32, "iq4nl at {w}")
            t |> equal(kq_fmt_row_ok(KqFmt.k5, w), KqFmt.q8, "k5 at {w}")
            t |> equal(kq_fmt_row_ok(KqFmt.q51, w), KqFmt.q51, "q51 at {w}")
            t |> equal(kq_fmt_row_ok(KqFmt.q5032, w), KqFmt.q5032, "q5032 at {w}")
        }
        // the 256-superblock disk formats never see a non-multiple row (the file cannot hold one)
        t |> equal(kq_fmt_row_ok(KqFmt.iq2xxs, 768l), KqFmt.iq2xxs)
    }
    t |> run("an IQ4_NL or Q4_0 plane off the superblock lattice takes the per-32 planes, dense, expert or table") <| @(t : T?) {
        t |> equal(kq_fmt_expert_ok(KqFmt.iq4nl, 640l), KqFmt.iq4nl32)   // Qwen3.8-Flash-Next's down stacks: 20 blocks of 32
        t |> equal(kq_fmt_expert_ok(KqFmt.iq4nl, 768l), KqFmt.iq4nl)     // a superblock multiple keeps the lattice form
        t |> equal(kq_fmt_expert_ok(KqFmt.iq4nl, 650l), KqFmt.q8)        // off the 32 lattice too: the q8 rail
        t |> equal(kq_fmt_expert_ok(KqFmt.q40, 640l), KqFmt.q4032)       // a Q4_0 stack off the lattice: the per-32 Q4_0 planes
        t |> equal(kq_fmt_expert_ok(KqFmt.q40, 1408l), KqFmt.q4032)      // Qwen1.5-MoE's expert downs: 44 blocks of 32
        t |> equal(kq_fmt_row_ok(KqFmt.iq4nl, 896l), KqFmt.iq4nl32)      // Qwen2.5-0.5B's dense rows and table: 28 blocks of 32
        t |> equal(kq_fmt_row_ok(KqFmt.q40, 896l), KqFmt.q4032)
        t |> equal(kq_fmt_row_ok(KqFmt.q51, 2048l), KqFmt.q51)           // a q51 plane - dense or table - serves off its per-32 planes
        t |> equal(kq_fmt_row_ok(KqFmt.q51, 650l), KqFmt.q8)
    }
    t |> run("a Q5_0 plane keeps its q5032 tag on any 32-multiple row, on or off the superblock lattice") <| @(t : T?) {
        t |> equal(kq_fmt_row_ok(KqFmt.q5032, 896l), KqFmt.q5032)        // Qwen2.5-0.5B's dense rows and table
        t |> equal(kq_fmt_row_ok(KqFmt.q5032, 4864l), KqFmt.q5032)       // its FFN down: 19 superblocks, no k5 re-encode
        t |> equal(kq_fmt_expert_ok(KqFmt.q5032, 1408l), KqFmt.q5032)    // Qwen1.5-MoE's expert downs
        t |> equal(kq_fmt_row_ok(KqFmt.q5032, 650l), KqFmt.q8)           // off the 32 lattice: the q8 rail
    }
}

def private stamp_family(_f : KqTag_k4) : string => "k4"
def private stamp_family(_f : KqTag_q51) : string => "q51"
def private stamp_family(_f : auto(TT)) : string => "other:{typeinfo typename(type<TT>)}"

def private stamped_family(fmt : KqFmt) : string {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    var r = ""
    kq_fmt_stamp(fmt) <| $(F) {
        r = stamp_family(F)
    }
    return r
}

[test(description = "`kq_fmt_stamp` binds each `KqFmt` member to its own tag type, so a per-format overload family resolves k4 and q51 to their overloads and every other member to its named tag")]
def test_kq_fmt_stamp(t : T?) {
    t |> run("kq_fmt_stamp binds every member's tag, so a per-format overload family resolves at compile time") <| @(t : T?) {
        t |> equal("k4", stamped_family(KqFmt.k4))
        t |> equal("q51", stamped_family(KqFmt.q51))
        for (f in type<KqFmt>) {
            if (f != KqFmt.k4 && f != KqFmt.q51) {
                t |> equal("other:dasllama_kqformat::KqTag_{f} const", stamped_family(f), "{f}")
            }
        }
    }
}

[test(description = "`gguf_need_tensor` on a tensor absent from the file panics with text naming both the family and the tensor")]
def test_gguf_need_tensor_refuses(t : T?) {
    t |> run("gguf_need_tensor: a tensor the file lacks panics naming the family and the tensor") @(t : T?) {
        let m : GGUFMeta
        let why = panic_text() ${
            gguf_need_tensor(m, "absent.weight", "probe")
        }
        t |> success(find(why, "probe") >= 0 && find(why, "absent.weight") >= 0, "the refusal names both: {why}")
    }
}

[test(description = "A tensor of an unread ggml type declines the load naming the tensor, its type and the served type to requantize to, Q8_0 for a type with no row, while a file of served types loads")]
def test_gguf_decline_unread_types(t : T?) {
    t |> run("a tensor of a type the reader has no arm for declines the load, naming the tensor, the type and the served type to requantize to") @(t : T?) {
        for (gt, name, target in [GGML_TYPE_Q4_1],
                ["Q4_1"], ["Q5_1"]) {
            var m <- GGUFMeta(tensors <- [GGUFTensorInfo(name = "blk.0.ffn_up.weight", ggml_type = GGML_TYPE_Q8_0, n_elem = 256l),
                GGUFTensorInfo(name = "blk.0.ffn_down.weight", ggml_type = gt, n_elem = 256l)])
            let why = panic_text() ${
                gguf_decline_unread_types(m)
            }
            t |> success(find(why, "blk.0.ffn_down.weight") >= 0 && find(why, "{name} on disk") >= 0 && find(why, "requantize it to {target}") >= 0,
                "{name}: the decline names the tensor, the type and the served type {target}: {why}")
            delete m
        }
        let q8_1 = 9   //! ggml's Q8_1: the reader carries no arm for it, the nearest-type table no row
        var unrowed <- GGUFMeta(tensors <- [GGUFTensorInfo(name = "blk.0.ffn_gate.weight", ggml_type = q8_1, n_elem = 256l)])
        let why = panic_text() ${
            gguf_decline_unread_types(unrowed)
        }
        t |> success(find(why, "blk.0.ffn_gate.weight") >= 0 && find(why, "type 9 on disk") >= 0 && find(why, "requantize it to a served type (Q8_0)") >= 0,
            "a type with no nearest-type row names the tensor, its type id and the Q8_0 fallback: {why}")
        delete unrowed
        var served <- GGUFMeta(tensors <- [for (gt in [GGML_TYPE_F32, GGML_TYPE_BF16, GGML_TYPE_Q8_0, GGML_TYPE_Q4_K, GGML_TYPE_IQ2_XXS, GGML_TYPE_MXFP4, GGML_TYPE_Q2_0, GGML_TYPE_Q1_0, GGML_TYPE_IQ1_S, GGML_TYPE_IQ1_M, GGML_TYPE_TQ2_0, GGML_TYPE_TQ1_0]);
            GGUFTensorInfo(name = "t{gt}", ggml_type = gt, n_elem = 256l)])
        let none = panic_text() ${
            gguf_decline_unread_types(served)
        }
        t |> equal(none, "", "a file of served types loads on")
        delete served
    }
}

//! the Metal per-32 GEMV family's block constants (`MetalBlk32GemvT`'s `BE`, `QW`, `SH`: the template's defaults and the q5_1
//! stamps' overrides, spelled as literals in the kernel class) against the descriptor rows
[test(description = "The literal block constants of the Metal per-32 GEMV, tile and embed classes (BE, QW, SH, B32W, B32S, B32E) equal the per-32 descriptor rows' elements, quant bytes and scale bytes")]
def test_metal_b32_block_constants(t : T?) {
    t |> run("BE, QW and SH are the per-32 rows' block width, quant words and scale halves") @(t : T?) {
        t |> equal(kq_elems(KqFmt.q51), 32l, "BE: 32 weights a block")
        t |> equal(kq_elems(KqFmt.iq4nl32), 32l, "BE on iq4nl32")
        t |> equal(kq_qsb(KqFmt.iq4nl32), 4l * 4l, "QW = 4: iq4nl32's 16 nibble bytes")
        t |> equal(kq_qsb(KqFmt.q51), 5l * 4l, "QW = 5 on q51: the nibble words and the qh word")
        t |> equal(kq_ssb(KqFmt.iq4nl32), 1l * 2l, "SH = 1: iq4nl32's f16 d")
        t |> equal(kq_ssb(KqFmt.q51), 2l * 2l, "SH = 2 on q51: f16 d then f16 m")
        t |> equal(kq_qsb(KqFmt.q4032), 4l * 4l, "QW = 4 on q4032: iq4nl32's 16 nibble bytes")
        t |> equal(kq_ssb(KqFmt.q4032), 1l * 2l, "SH = 1 on q4032: its f16 d")
        t |> equal(kq_qsb(KqFmt.q5032), 5l * 4l, "B32W = 5 (MetalKqTileDecodeT's q5032 stamps) and QW = 5 (MetalEmbedB32Q5032, MetalMoeMulMmQ51TensorT): KQ_Q5032_QWORDS words a block")
        t |> equal(kq_ssb(KqFmt.q5032), 1l * 2l, "SH = 1 on q5032: its f16 d")
        t |> equal(kq_qsb(KqFmt.q51), int64(5u * 4u),
            "B32W = 5 on the q51 tile stamps, QW = 5 on MetalEmbedB32Q51")
        t |> equal(kq_ssb(KqFmt.q51), int64(2u * 2u),
            "B32S = 2 on the q51 tile stamps, SH = 2 on MetalEmbedB32Q51")
        t |> equal(kq_ssb(KqFmt.iq4nl32), int64(1u * 2u), "B32S = 1 and SH = 1: one d")
        t |> equal(kq_elems(KqFmt.q51), int64(32u), "B32E = 32 on MetalKqMulMmB32TensorT: a per-32 block's elements")
        for (f in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032]) {
            t |> equal(kq_elems(f), 32l, "{f}: BE = 32 on MetalEmbedB32T (a row's blocks are dim / BE), and its four stamps' requires = \"ka.dim % 32\"")
        }
        t |> equal(kq_group_elems(KqFmt.q20), 64l, "q20: a scale group's elements, MetalEmbedB32Q20's requires = \"ka.dim % 64\"")
        t |> equal(kq_group_elems(KqFmt.q10), 128l, "q10: a scale group's elements, MetalEmbedB32Q10's requires = \"ka.dim % 128\"")
        for (f in [KqFmt.tq2, KqFmt.tq1, KqFmt.iq1s, KqFmt.iq1m]) {
            t |> equal(kq_elems(f), 256l, "{f}: a superblock's elements, the row-batch stamps' requires = \"ka.ndim % 256\"")
        }
    }
}

//! the Metal K-quant token-table gathers' superblock constants
//! (`MetalEmbedKqT`'s `SB_UINTS`, `MetalEmbedK45T`'s `QH0`) against
//! the descriptor rows
[test(description = "The Metal K-quant token-table gathers' literal SB_UINTS and QH0 equal the k4, k5 and codebook formats' superblock quant words and k5's qh strip start")]
def test_metal_kq_table_constants(t : T?) {
    t |> run("SB_UINTS and QH0 are a superblock's quant words and k5's qh strip start") @(t : T?) {
        t |> equal(kq_qsb(KqFmt.k4), int64(32u * 4u), "SB_UINTS = 32: k4's 128 nibble bytes")
        t |> equal(kq_qsb(KqFmt.k5), int64(40u * 4u), "SB_UINTS = 40 on k5: nibbles, then qh")
        t |> equal(kq_qsb(KqFmt.k4) / 4l, int64(32u), "QH0 = 32: k5's qh past k4's nibble words")
        for (f in [KqFmt.iq4xs, KqFmt.iq4nl, KqFmt.q40, KqFmt.iq3s4]) {
            t |> equal(kq_qsb(f), int64(32u * 4u), "SB_UINTS = 32 on the codebook tables: {f}")
        }
    }
}

//! a load report row names the plane's site beside its disk type and the form it serves in: a kq plane by its `KqFmt` member
[test(description = "`gguf_tensor_role` reads the role off a tensor name, `kq_site_words` turns it into site words, and `conv_row_name` renders exact rows naming site, disk type and served plane or conversion")]
def test_load_report_row_names_site(t : T?) {
    t |> run("the GGUF role reads off a tensor name, and the site words off the role") @(t : T?) {
        t |> equal(gguf_tensor_role("blk.12.attn_q.weight"), "attn_q")
        t |> equal(gguf_tensor_role("token_embd.weight"), "token_embd")
        t |> equal(gguf_tensor_role("blk.3.nextn.eh_proj.weight"), "nextn.eh_proj")
        t |> equal(kq_site_words("ffn_down_exps"), "expert stack down")
        t |> equal(kq_site_words("per_layer_token_embd"), "PLE table")
        t |> equal(kq_site_words("nextn.eh_proj"), "nextn.eh_proj", "a role with no words is named as itself")
    }
    t |> run("a row names the site, the disk type and the served form") @(t : T?) {
        t |> equal(conv_row_name("blk.3.attn_q.weight", GGML_TYPE_Q5_K, "kq transcode", ConvServed.kq, KqFmt.k5),
            "attention q: Q5_K -> k5 plane", "a kq plane by its KqFmt member")
        t |> equal(conv_row_name("token_embd.weight", GGML_TYPE_BF16, "q8 REQUANT (dequant+quant)", ConvServed.q8, KqFmt.q8),
            "token table: BF16 -> q8 REQUANT (dequant+quant)", "a converted copy by the conversion that made it")
        t |> equal(conv_row_name("blk.0.ffn_gate_exps.weight", GGML_TYPE_Q4_K, "kq transcode", ConvServed.kq, KqFmt.k4),
            "expert stack gate: Q4_K -> k4 plane")
    }
}

let private STAMPED_SKIP = "q8/b k4 !b32"
let private STAMPED_TAILS = "a b"

//! `kq_tile_stamped` answers the pairs a `kq_tile_stamp` over the same words arms: a pair word drops one tail of a member, a member
//! word every tail, `!b32` every member but the per-32 ones; the same words without `!b32` keep a superblock member (the control)
[test(description = "`kq_tile_stamped` drops a member word's every tail, a pair word's one tail and with `!b32` every non-per-32 member, keeping the superblock member once `!b32` is gone")]
def test_kq_tile_stamped(t : T?) {
    let q51 = int(KqFmt.q51)
    let q5032 = int(KqFmt.q5032)
    let q8 = int(KqFmt.q8)
    let k4 = int(KqFmt.k4)
    let k6 = int(KqFmt.k6)
    let a = 0
    let b = 1
    t |> success(kq_tile_stamped(q51, STAMPED_SKIP, a, STAMPED_TAILS), "a per-32 member keeps its first tail")
    t |> success(kq_tile_stamped(q5032, STAMPED_SKIP, b, STAMPED_TAILS), "... and its second")
    t |> success(!kq_tile_stamped(k6, STAMPED_SKIP, a, STAMPED_TAILS), "`!b32` drops a superblock member")
    t |> success(!kq_tile_stamped(k4, STAMPED_SKIP, b, STAMPED_TAILS), "a member word drops every tail")
    t |> success(!kq_tile_stamped(q8, STAMPED_SKIP, b, STAMPED_TAILS), "a pair word drops its tail")
    t |> success(kq_tile_stamped(k6, "q8/b k4", a, STAMPED_TAILS), "without `!b32` the superblock member keeps its tails (the control)")
    t |> success(kq_tile_stamped(q8, "q8/b k4", a, STAMPED_TAILS), "a pair word keeps the member's other tail")
    t |> success(!kq_tile_stamped(k4, "q8/b k4", a, STAMPED_TAILS), "... and the member word still drops it")
}

//! the members a fixture stamp arms: Q8_0 and Q4_K, and with tails Q8_0's `a` alone
let private FX_STAMP_SKIP = "k5 k6 q40 q51 iq4xs k3 iq3s iq3xxs iq4nl k2 tq2 tq1 iq2s iq2xs iq2xxs iq1s iq1m mx4 iq4nl32 iq3s4 q4032 q5032 nv4 q20 q10 q8/b"

def private note_q8_fx_cls(var hit : int&) {
    hit = int(KqFmt.q8)
}

def private note_kq_fx_k4_cls(var hit : int&) {
    hit = int(KqFmt.k4)
}

def private note_q8_fx_a(var hit : int&) {
    hit = int(KqFmt.q8) * 10
}

def private note_kq_fx_k4_a(var hit : int&) {
    hit = int(KqFmt.k4) * 10
}

def private note_kq_fx_k4_b(var hit : int&) {
    hit = int(KqFmt.k4) * 10 + 1
}

//! the member arm a fixture `kq_tile_stamp` over `FX_STAMP_SKIP` runs for format slot `fmt`
def private fx_stamp_arm(fmt : int) : int {
    var hit = -1
    kq_tile_stamp(fmt, FX_STAMP_SKIP, "fx") <| $() {
        tile_note_cls(hit)
    }
    return hit
}

//! ... and the (member, tail) arm of the tailed form
def private fx_stamp_tail_arm(fmt, tail : int) : int {
    var hit = -1
    kq_tile_stamp(fmt, FX_STAMP_SKIP, "fx", tail, STAMPED_TAILS) <| $() {
        tile_note(hit)
    }
    return hit
}

//! what `arm` panics with, "" where it returns
def private stamp_refusal(arm : block<() : int>) : string {
    var why = ""
    try {
        invoke(arm)
    } recover {
        why = this_context().last_exception |> rtrim
    }
    return why
}

[test(description = "`kq_tile_stamp` runs the arm of the format slot it is handed, and of the tail under the tailed form, and panics naming the slot on a member its skip words drop and naming the tail and the member on a pair its words drop")]
def test_kq_tile_stamp_refuses_an_unarmed_slot(t : T?) {
    let q8 = int(KqFmt.q8)
    let k4 = int(KqFmt.k4)
    let k5 = int(KqFmt.k5)
    t |> equal(fx_stamp_arm(q8), q8, "the Q8_0 slot runs the Q8_0 arm")
    t |> equal(fx_stamp_arm(k4), k4, "the Q4_K slot runs the Q4_K arm")
    let slot = stamp_refusal() <| $ => fx_stamp_arm(k5)
    t |> success(find(slot, "format slot {k5} has no tile arm") >= 0, "a slot the words drop panics naming it: '{slot}'")
    t |> equal(stamp_refusal() <| $ => fx_stamp_arm(k4), "", "an armed slot panics nothing (the control)")
    t |> equal(fx_stamp_tail_arm(q8, 0), q8 * 10, "Q8_0's first tail runs")
    t |> equal(fx_stamp_tail_arm(k4, 1), k4 * 10 + 1, "Q4_K's second tail runs")
    let pair = stamp_refusal() <| $ => fx_stamp_tail_arm(q8, 1)
    t |> success(find(pair, "tail 1 has no tile arm for q8") >= 0, "a pair the words drop panics naming the tail and the member: '{pair}'")
    t |> equal(stamp_refusal() <| $ => fx_stamp_tail_arm(k4, 0), "", "an armed pair panics nothing (the control)")
}

[test(description = "`metal_kq_scale_form_bytes` names the bytes `metal_kq_scale_form` leaves of a scale plane, for every superblock format: the 16-byte strip of k4 and k5, the split form of the others that move, and the plane as it is for the ones that serve as they are")]
def test_metal_kq_scale_form_bytes(t : T?) {
    let nsb = 5l
    var moved = 0
    for (f in type<KqFmt>) {
        continue if (!kq_sb(f))
        let n = nsb * kq_ssb(f)
        var ks : array<uint8>
        ks |> resize(n)
        metal_kq_scale_form(f, ks)
        t |> equal(metal_kq_scale_form_bytes(f, n), long_length(ks), "{f}: the size of the device form of {nsb} superblocks ({n} bytes at the engine's stride)")
        t |> equal(long_length(ks) != n, metal_kq_scale_moves(f) && kq_split_scale_bytes(f, nsb) != n || f == KqFmt.k4 || f == KqFmt.k5, "{f}: the plane changes size where its form does")
        moved += long_length(ks) != n ? 1 : 0
        delete ks
    }
    t |> success(moved >= 2, "the walk met formats whose device form is another size ({moved}) - the equalities are no accident of an identity")
    t |> equal(metal_kq_scale_form_bytes(KqFmt.k4, nsb * 20l), nsb * 16l, "k4: twenty bytes a superblock down to sixteen")
    t |> equal(metal_kq_scale_form_bytes(KqFmt.k6, 0l), 0l, "an empty plane stays empty")
    t |> equal(metal_kq_scale_form_bytes(KqFmt.q8, 640l), 640l, "a format off the superblock lattice has no scale plane to move")
}

[test(description = "On Model shells, a tied q8 table's classifier reads q8, a tied K-quant table serves as its own classifier plane, and a tied table's plane offset is the classifier's")]
def test_metal_tied_classifier_reads(t : T?) {
    t |> run("a tied table's classifier reads the table's own format, and a tied table's plane offset is the classifier's") @(t : T?) {
        var inscope m <- Model()
        m.config.shared_weights = true
        m.cls_q8 = true
        t |> equal(cls_fmt_of(m), KqFmt.q8, "a tied q8 table: the classifier reads q8")
        m.cls_q8 = false
        m.kquant_native = true
        m.emb_fmt = KqFmt.k6
        t |> success(emb_kq(m) && cls_fmt_of(m) == KqFmt.k6, "a K-quant table: the classifier is the table's own plane")
        m.config.shared_weights = false
        m.wcls_off = 64l
        m.emb_kq_off = 4096l
        t |> equal(emb_kq_plane_off(m), 4096l, "untied, the table keeps a plane of its own")
        m.config.shared_weights = true
        t |> equal(emb_kq_plane_off(m), 64l, "tied, the table is the classifier's plane")
    }
}

[test(description = "`k4_sc_mn_words` decodes the scale and the min of all eight sub-blocks as `k4_sc_mn` decodes each, over 256 packed 12-byte blocks that take every bit of every byte both ways, at four starts one byte apart")]
def test_k4_sc_mn_words(t : T?) {
    t |> run("the two-word decode equals the one-sub-block decode") @(t : T?) {
        var packed : uint8[15]
        var ones, zeros : int[12]
        for (salt in range(256)) {
            let start = salt & 3
            for (one, zero, i in ones, zeros, count()) {
                let v = (salt * 73 + i * 41 + i * salt * 6) & 255
                packed[start + i] = uint8(v)
                one |= v
                zero |= 255 - v
            }
            let sp = unsafe(addr<uint8 const?>(packed[start]))
            let words = k4_sc_mn_words(sp)
            for (j in range64(8l)) {
                let sh = uint64(j) * 8ul
                let got = int2(int((words.sc >> sh) & 0xFFul), int((words.mn >> sh) & 0xFFul))
                t |> equal(got, k4_sc_mn(sp, j), "block {salt}, sub-block {j}")
            }
        }
        for (one, zero in ones, zeros) {
            t |> success(one == 255 && zero == 255, "the blocks take each bit both ways")
        }
    }
}

//! runs every UE4M3 code in each of the sixteen sub-block scales through the disk-order nv4 dot: `count` results are not
//! the word of code + `shift`, `first` is the first such (sub-block, code). Only the tested sub-block has nonzero weights
//! (12 doubled), x is all 127 and the other scales hold the next code: the dot is ue4m3_half_f32(code) x 12 x 16 x 127
def private nv4_dot_ue4m3_code_misses(shift : int) : tuple<count : int; first : int2> {
    let n = 256l
    var xq : int8[256]
    for (v in xq) {
        v = int8(127)
    }
    var xs = fixed_array(1.0)
    var xbs : int[16]
    var miss = (count = 0, first = int2(-1))
    for (sub in range(16)) {
        var kq : uint8[128]
        for (i in range(16)) {
            kq[sub / 2 * 16 + i] = uint8(sub % 2 == 0 ? 0x07 : 0x70)
        }
        for (r in range(128)) {
            var ks : uint8[16]
            for (s, at in ks, count()) {
                s = uint8(at == sub ? r : (r + 1) & 127)
            }
            var got : float
            unsafe {
                got = dot_kq(addr(kq[0]), addr(ks[0]), addr(xq[0]), addr(xs[0]), addr(xbs[0]), n, KqTag_nv4())
            }
            let want = ue4m3_half_f32(uint((r + shift) & 127)) * (12.0 * 16.0 * 127.0)
            if (float_bits_to_uint(got) != float_bits_to_uint(want)) {
                miss.first = miss.count == 0 ? int2(sub, r) : miss.first
                miss.count++
            }
        }
    }
    return miss
}

[test(description = "The disk-order nv4 row dot decodes each of the 128 UE4M3 scale codes, subnormals and the NaN code included, to `ue4m3_half_f32`'s exact float word under each of a superblock's sixteen sub-blocks. Compared with the next code's word instead, every pair fails except the NaN code's: it reads as zero, and so does code 0, which follows it")]
def test_nv4_dot_ue4m3_codes(t : T?) {
    t |> run("dot_kq on nv4: every UE4M3 scale code under every sub-block decodes to ue4m3_half_f32's word") @(t : T?) {
        let miss = nv4_dot_ue4m3_code_misses(0)
        t |> equal(miss.count, 0, "16 sub-blocks x 128 codes off the word; the first (sub-block, code) is {miss.first}")
    }
    t |> run("the compare reds on the word of the next code") @(t : T?) {
        t |> equal(nv4_dot_ue4m3_code_misses(1).count, 16 * 127, "every code but the NaN code, which reads code 0's zero")
    }
}
