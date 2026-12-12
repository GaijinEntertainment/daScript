options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gemm_gen shared private

require dasllama/dasllama_lint public
require llvm/daslib/llvm_boost
require llvm/daslib/llvm_jit_code
require llvm/daslib/llvm_jit_common
require daslib/ast_boost
require daslib/enum_trait
require strings
require dasllama/dasllama_gemm_schema
require llvm/daslib/llvm_tune

// The perm-parameterized Q8 GEMM tile generator (generalizing
// the M2 hand perm): emits the mr-row x 4-token register tile as LLVM IR — the loop nest,
// interleaved loads, accumulators, scale folds and stores are generic IR (proven to lower
// hand-shaped on arm64, M1 experiment); only the dot primitive is per-ISA. Layout is
// repack=grp<mr> (f32 scales, strides derived from q8q8_repack_type so kernel and repack
// cannot desync), acc=i32reg, scale=block_fold, load=bcast_x. Knobs read from the [llvm_code]
// annotation args (stamped by the [tune] macro; defaults = the M2 perm, kstep=2 nrsplit=4):
//   kstep   blocks per main-loop iteration (1|2|4); the remainder is a chain of conditional
//           single blocks, so kstep=2 reproduces the M2 CFG exactly
//   nrsplit tokens per accumulator slice (4|2); the 4-token call contract is fixed — nrsplit=2
//           runs the k-loop twice over half the tokens (halves live accumulators)
//   mr      rows per interleave group; must be a multiple of the dot width's rows-per-vector
//           (4 on NEON q-regs, 8 on ymm, 16 on zmm) inside the vreg budget; the layout
//           companion (q8q8_layout below) reports the same mr to the runtime repack
//   gkstep  the GEMV companion's blocks per K-iteration (1|2|4) — fresh int accumulators per
//           block give the single-token loop the independent dot chains a serial laneq
//           chain lacks; the tile ignores it (its K knob is kstep)
//   dot     the per-ISA dot primitive: "sdot" (NEON indexed sdot — the arm64 leg),
//           "maddubs" (x64 VPMADDUBSW+VPMADDWD sign-trick pair), "vpdpbusd" (x64 VNNI,
//           sign trick, one dot op), "vpdpbssd" (x64 AVX-VNNI-INT8, native s8·s8),
//           "smmla" (NEON i8mm 2×2 MMA, slice J — implies the kg8 plane; tile only, the
//           gemv/mx4 companions ride the sdot lattice), "amx_int8" (x64 TMUL TDPBSSD
//           macro-tile over the plain grp16/kg4 plane, slice I — tile only; nrsplit ≙
//           tiles per macro side, kstep pinned 1; the gemv/mx4 companions ride the
//           sign-trick busd512 lattice)
//   width   vector width in bits: 128 (NEON, implied by sdot), 256 (ymm), 512 (zmm)
//   bias    128 = bias128 (vpdpbusd only): the repack bakes w^0x80 into the grp<mr> plane,
//           dots run plain vpdpbusd(acc, w_biased, x) — no abs/sign ops — and the exactness
//           correction −128·Σx(block) becomes the accumulator init (slice H)
// Illegal perms decline (return false) and the reference body compiles instead — the decline
// path is the fallback tier; every companion declines in LOCKSTEP (the one shared
// perm_declines), so repacks and kernels fall back to the grp4 reference family together.
// Runs in the llvm-jit context; wired via llvm_user_modules.das. The stubs it generates for
// are dasllama/dasllama_math_gen.das::q8q8_tile_gen, ::q8q8_layout_gen, ::q8q8_wbias_gen,
// ::q8q8_kgroup_gen, ::q8q8_tokstep_gen, ::q8q8_gemv_gen, ::mx4q8_gemv_gen, ::mx4q8_tile_gen,
// ::q8q8_family_live (the witness), the wscale_f16 twins ::q8q8_tile_s16_gen /
// ::q8q8_gemv_s16_gen (same perm, same fold order — only the scale-fold load widens f16), the
// 4-token vector tiles ::q8q8_tile4_gen / ::q8q8_tile4_s16_gen (an amx perm's tile4 companion), and
// the K-quant rows cores ::k4q8_gemv_gen / ::k5q8_gemv_gen / ::k6q8_gemv_gen (unsigned-quant
// superblock GEMVs over the grp<mr> kq planes — kq stage 4).

// dot-primitive kinds (TilePerm.dotPrim, parsed once into TileEmit.dotKind)
let DOT_SDOT = 0
let DOT_MADDUBS = 1
let DOT_VPDPBUSD = 2
let DOT_VPDPBSSD = 3
let DOT_SMMLA = 4
let DOT_AMX = 5
let DOT_AMX_BF16 = 6

def private dot_kind(prim : string) : int {
    if (prim == "maddubs") return DOT_MADDUBS
    if (prim == "vpdpbusd") return DOT_VPDPBUSD
    if (prim == "vpdpbssd") return DOT_VPDPBSSD
    if (prim == "smmla") return DOT_SMMLA
    if (prim == "amx_int8") return DOT_AMX
    if (prim == "amx_bf16") return DOT_AMX_BF16
    return DOT_SDOT
}

def private is_amx_kind(k : int) : bool => k == DOT_AMX || k == DOT_AMX_BF16

// Under an amx stamp the VECTOR companions (gemv/mx4) ride the busd lattice over the same
// grp16/kg4 plane: plain sign-trick for unbiased rows, the BIASED busd lattice for bias=128
// rows. Everything downstream then treats the perm exactly like the matching vpdpbusd row.
def private companion_perm(p : TilePerm) : TilePerm {
    var cp = p
    if (cp.dotPrim == "amx_int8" || cp.dotPrim == "amx_bf16") { cp.dotPrim = "vpdpbusd" }
    return cp
}

// The perm's plane kgroup (k-bytes per row per interleave group): smmla reads row-pair × 8-k
// MMA operands off a kg8 plane; every vector-dot perm reads the dword-group kg4 plane. Feeds
// q8q8_repack_type so kernel strides and the runtime repack derive from the one schema.
def private kgroup_of(p : TilePerm) : int => p.dotPrim == "smmla" ? 8 : 4

// the perm vector both generators read off the [llvm_code] annotation args
struct private TilePerm {
    kstep : int = 2
    nrsplit : int = 4
    mr : int = GEMM_REFERENCE_MR()
    gkstep : int = 1
    dotPrim : string = "sdot"
    width : int = 128
    bias : int = 0        // 128 = bias128: grp<mr> bytes baked as w^0x80, plain vpdpbusd dots
    pipe : int = 0        // 1 = software-pipelined amx fold (slice K I4): double-buffered C
                          // scratch, block i−1's scale fold interleaved with block i's TMUL ops
    latch : int = 0       // 1 = raw immediate-tmm amx ops (slice K I1): no per-call
                          // ldtilecfg/tilerelease — the cfg companion owns per-chunk config
    grid : string = ""    // "vbmi": the grid formats' gemv decodes through the VBMI symbol lattice
                          // (the row form; the tile and the planes are the plain row's)
    pf : int = 0          // software prefetch distance in bytes along the gemv's weight stream (0 = none):
                          // one llvm.prefetch per weight line, pf bytes ahead - memory-level parallelism at
                          // many lanes, where the hardware prefetcher alone leaves DRAM bandwidth unused
    accs : int = 0        // the row-major block loop's accumulator sets abreast (0 = the shipped pick: four in the
                          // GEMV, two in the x64 tile, one in the NEON tile); the tile takes at most two
    lev : string = ""     //! q20's levels: "u" the unsigned codes under the activation-sum term, "s" the signed q - 1 lanes ("" = "u"); q10's: "u" the set bits as 0/1 under the sum term, "s" the activation flipped where a bit is clear
    spread : string = ""  //! q20's 2-bit code spread: "shift", "shuf" or "mshift" (`q20_spread`; "" = "shuf"); q10's sign test: "shuf" or "mask" (`q10_signs`); NEON's q20 and q10 GEMV "plane" (`rm_emit_xplanes`)
    trit : string = ""    //! the x64 tq1 digit extraction: "" the rounding halving adds, "mulhi" the 16-bit multiply-high, "shuf" the nibble tables
}

def private parse_perm(gc : LlvmCodeCtx) : TilePerm {
    var p = TilePerm()
    let kv = find_arg(gc.ann.arguments, "kstep")
    if (kv is tInt) { p.kstep = kv as tInt }
    let nv = find_arg(gc.ann.arguments, "nrsplit")
    if (nv is tInt) { p.nrsplit = nv as tInt }
    let mv = find_arg(gc.ann.arguments, "mr")
    if (mv is tInt) { p.mr = mv as tInt }
    let gv = find_arg(gc.ann.arguments, "gkstep")
    if (gv is tInt) { p.gkstep = gv as tInt }
    let dv = find_arg(gc.ann.arguments, "dot")
    if (dv is tString) { p.dotPrim = dv as tString }
    let wv = find_arg(gc.ann.arguments, "width")
    if (wv is tInt) { p.width = wv as tInt }
    let bv = find_arg(gc.ann.arguments, "bias")
    if (bv is tInt) { p.bias = bv as tInt }
    let pv = find_arg(gc.ann.arguments, "pipe")
    if (pv is tInt) { p.pipe = pv as tInt }
    let lv = find_arg(gc.ann.arguments, "latch")
    if (lv is tInt) { p.latch = lv as tInt }
    let grv = find_arg(gc.ann.arguments, "grid")
    if (grv is tString) { p.grid = grv as tString }
    let av = find_arg(gc.ann.arguments, "accs")
    if (av is tInt) { p.accs = av as tInt }
    let pfv = find_arg(gc.ann.arguments, "pf")
    if (pfv is tInt) { p.pf = pfv as tInt }
    let lev = find_arg(gc.ann.arguments, "lev")
    if (lev is tString) { p.lev = lev as tString }
    let spv = find_arg(gc.ann.arguments, "spread")
    if (spv is tString) { p.spread = spv as tString }
    let tv = find_arg(gc.ann.arguments, "trit")
    if (tv is tString) { p.trit = tv as tString }
    return p
}

//! the schema id of the kq format a `<fmt>q8_<kind>_gen` stub belongs to, -1 for every other stub: a name that is no KqFmt member, or a member with no schema id (q8, mx4 and the per-32 families, which have emitters of their own)
def private kq_stub_fmt(gc : LlvmCodeCtx) : int {
    let nm = "{gc.fn.name}"
    let cut = find(nm, "q8_")
    return -1 if (cut <= 0)
    var f = KqFmt.q8
    return kq_fmt_of_name(slice(nm, 0, cut), f) ? kq_desc(f).schema_id : -1
}

// The ONE decline predicate all four generators share — the tile and its companions must
// fall back together on every rail, or repack and kernel desync (the two-function-stamp
// contract). Rails: the format's emitter arm, knob validity, schema, per-ISA leg, geometry, vreg budget, dot availability.
def private perm_declines(var gc : LlvmCodeCtx; p : TilePerm) : bool { // nolint:STYLE037,STYLE038 — the flat decline ladder IS the perm contract; splitting hides which leg refused
    let tiers = x64_tiers(gc.jit.target.features)
    let sf = kq_stub_fmt(gc)
    if (sf >= 0 && !kq_has_emitter(sf) || p.trit != "" && (sf != 21 || (p.trit != "mulhi" && p.trit != "shuf") || !target_x64(gc.jit.target)
        || (p.dotPrim != "maddubs" && p.dotPrim != "vpdpbusd"))) return true
    if (p.dotPrim == "amx_bf16") {
        if ((p.kstep != 1)
            || (p.nrsplit != 1 && p.nrsplit != 2)
            || (p.gkstep != 1 && p.gkstep != 2 && p.gkstep != 4)
            || (p.mr != 16) || (p.width != 512)
            || (p.bias != 0) || (p.pipe != 0) || (p.latch != 0)
            || (p.grid != "") || (p.pf != 0)
            || (!target_x64(gc.jit.target)) || (!tiers.amx_bf16)
            || (!tiers.avx512vnni)
            || (!gc.jit.target.os_linux)) return true
        let rt = q8q8_repack_type(p.mr, p.bias, kgroup_of(p))
        if (rt.interleave != p.mr || !rt.f32_scales) return true
        let mod = LLVMGetGlobalParent(gc.impl)
        var noTypes : array<LLVMOpaqueType?>
        for (nm in fixed_array("llvm.x86.tileloadd64", "llvm.x86.tdpbf16ps", "llvm.x86.tilestored64",
                               "llvm.x86.tilezero", "llvm.x86.ldtilecfg",
                               "llvm.x86.avx512.vpdpbusd.512", "llvm.x86.avx512.pshuf.b.512")) {
            let id = LLVMLookupIntrinsicID(nm)
            if (LLVMGetIntrinsicDeclaration(mod, id, noTypes) == null) return true
        }
        var v64i8 = LLVMVectorType(gc.jit.types.t_int8, 64u)
        let absId = LLVMLookupIntrinsicID("llvm.abs")
        var absTypes <- [v64i8]
        return LLVMGetIntrinsicDeclaration(mod, absId, absTypes) == null
    }
    if (p.dotPrim == "amx_int8") {
        // the TMUL leg: 2×2 TDPBSSD macro over the grp16/kg4 plane; kstep pinned 1 (Q8's per-block scale boundary); Linux-only (arch_prctl enable)
        if ((p.kstep != 1)
            || (p.nrsplit != 1 && p.nrsplit != 2)
            || (p.gkstep != 1 && p.gkstep != 2 && p.gkstep != 4)
            || (p.mr != 16) || (p.width != 512)
            || (p.bias != 0 && p.bias != 128)
            || (p.pipe != 0 && p.pipe != 1)
            || (p.latch != 0 && p.latch != 1)
            || (p.grid != "") || (p.pf != 0)
            || (!target_x64(gc.jit.target)) || (!tiers.amx)
            || (!tiers.avx512vnni)     // the companions' busd512 lattice + zmm fold
            || (!gc.jit.target.os_linux)) return true
        let rt = q8q8_repack_type(p.mr, p.bias, kgroup_of(p))
        if (rt.interleave != p.mr || !rt.f32_scales) return true
        // tile + companion machinery availability (belt — shared, so the family stays lockstep)
        let mod = LLVMGetGlobalParent(gc.impl)
        var noTypes : array<LLVMOpaqueType?>
        for (nm in fixed_array("llvm.x86.tileloadd64.internal", "llvm.x86.tdpbssd.internal",
                               "llvm.x86.tilestored64.internal", "llvm.x86.tilezero.internal",
                               "llvm.x86.avx512.vpdpbusd.512", "llvm.x86.avx512.pshuf.b.512")) {
            let id = LLVMLookupIntrinsicID(nm)
            if (LLVMGetIntrinsicDeclaration(mod, id, noTypes) == null) return true
        }
        if (p.latch != 0) {
            // the raw immediate-tmm leg (slice K I1) + the cfg companion's LDTILECFG
            for (nm in fixed_array("llvm.x86.tileloadd64", "llvm.x86.tdpbssd", "llvm.x86.tdpbsud",
                                   "llvm.x86.tilestored64", "llvm.x86.tilezero", "llvm.x86.ldtilecfg")) {
                let id = LLVMLookupIntrinsicID(nm)
                if (LLVMGetIntrinsicDeclaration(mod, id, noTypes) == null) return true
            }
        }
        if (p.bias != 0 && LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.tdpbsud.internal"), noTypes) == null) {
            return true       // the biased leg's signed×unsigned TMUL dot
        }
        var v64i8 = LLVMVectorType(gc.jit.types.t_int8, 64u)
        let absId = LLVMLookupIntrinsicID("llvm.abs")
        var absTypes <- [v64i8]
        return LLVMGetIntrinsicDeclaration(mod, absId, absTypes) == null
    }
    // bias128 is a vpdpbusd-only knob; pipe/latch are TMUL-only — vector dots have no tile spill or config
    if ((p.kstep != 1 && p.kstep != 2 && p.kstep != 4)
        || (p.nrsplit != 2 && p.nrsplit != 4)
        || (p.gkstep != 1 && p.gkstep != 2 && p.gkstep != 4)
        || (p.mr < 4) || (p.pipe != 0) || (p.latch != 0)
        || (p.grid != "" && p.grid != "vbmi")
        || (p.pf != 0 && p.pf != 1024 && p.pf != 2048 && p.pf != 4096)
        || (p.lev != "" && p.lev != "u" && p.lev != "s")
        || (p.spread != "" && p.spread != "shift" && p.spread != "shuf" && p.spread != "mshift" && p.spread != "mask" && p.spread != "plane")
        || (p.bias != 0 && (p.bias != 128 || p.dotPrim != "vpdpbusd"))) return true
    let rt = q8q8_repack_type(p.mr, p.bias, kgroup_of(p))
    if (rt.interleave != p.mr || !rt.f32_scales) return true
    if (p.dotPrim == "smmla") {
        // the i8mm MMA leg: NEON widths, row-quad geometry, same q-reg budget as sdot, and the i8mm tier flag (M1 is dotprod-only)
        if ((!target_aarch64(gc.jit.target)) || (!gc.jit.target.features.i8mm) || (p.width != 128) || (p.grid != "") || (p.pf != 0)
            || (p.spread == "mshift") || (p.spread == "mask") || (p.spread == "plane") || (p.mr % 4 != 0)
            || (2 * p.mr + p.nrsplit * p.mr / 4 + 2 * p.nrsplit + 2 > 32)) return true
        let mod = LLVMGetGlobalParent(gc.impl)
        var v16i8 = LLVMVectorType(gc.jit.types.t_int8, 16u)
        let mmId = LLVMLookupIntrinsicID("llvm.aarch64.neon.smmla")
        var mmTypes <- [gc.jit.types->LLVMInt4Type(), v16i8]
        if (LLVMGetIntrinsicDeclaration(mod, mmId, mmTypes) == null) return true
        // the gemv/mx4 companions ride the sdot lattice over the kg8 plane — both rails
        let id = LLVMLookupIntrinsicID("llvm.aarch64.neon.sdot")
        var declTypes <- [gc.jit.types->LLVMInt4Type(), v16i8]
        if (LLVMGetIntrinsicDeclaration(mod, id, declTypes) == null) return true
        let tblId = LLVMLookupIntrinsicID("llvm.aarch64.neon.tbl1")
        var tblTypes <- [v16i8]
        return LLVMGetIntrinsicDeclaration(mod, tblId, tblTypes) == null
    }
    if (p.dotPrim == "sdot") {
        // the NEON leg (M2 shape): 128-bit q-regs, 4-row sdot lanes; mr>=8 budgets the FUSED-acc shape (kq shares one lo+hi acc there — half the mr4 formula's int-acc bank)
        if ((!target_aarch64(gc.jit.target)) || (p.width != 128) || (p.grid != "") || (p.pf != 0)
            || (p.spread == "mshift") || (p.spread == "mask") || (p.mr % 4 != 0)
            || (p.mr >= 8 ? (p.mr + p.nrsplit * p.mr / 4 + 2 * p.nrsplit + 2 > 32)
                          : (2 * p.mr + p.nrsplit * p.mr / 4 + 2 * p.nrsplit + 2 > 32))) return true
        let mod = LLVMGetGlobalParent(gc.impl)
        var v16i8 = LLVMVectorType(gc.jit.types.t_int8, 16u)
        let id = LLVMLookupIntrinsicID("llvm.aarch64.neon.sdot")
        var declTypes <- [gc.jit.types->LLVMInt4Type(), v16i8]
        if (LLVMGetIntrinsicDeclaration(mod, id, declTypes) == null) return true
        // the mx4 companion's dequant primitive — shared so mx4 gemv and layout never desync on mr
        let tblId = LLVMLookupIntrinsicID("llvm.aarch64.neon.tbl1")
        var tblTypes <- [v16i8]
        return LLVMGetIntrinsicDeclaration(mod, tblId, tblTypes) == null
    }
    // the x64 legs — the mx4 companion's pshufb dequant is implied by the tiers below, so no separate rail
    if ((p.dotPrim != "maddubs" && p.dotPrim != "vpdpbusd" && p.dotPrim != "vpdpbssd")
        || (!target_x64(gc.jit.target))
        || (p.width != 256 && p.width != 512)
        || (p.grid == "vbmi" && (p.width != 512 || p.dotPrim == "vpdpbssd" || !tiers.avx512vbmi))   // the lattice is zmm VBMI
        || (p.spread == "mshift" && (p.width != 512 || !tiers.avx512vbmi))
        || (p.spread == "mask" && (!tiers.avx512bw || (p.width == 256 && !gc.jit.target.features.avx512vl)))
        || (p.spread == "plane")
        || (p.dotPrim == "vpdpbssd" && p.width != 256)) return true    // 512-bit bssd is AVX10 — unproven
    if (p.width == 256) {
        if ((p.dotPrim == "maddubs" && !gc.jit.target.features.avx2)
            || (p.dotPrim == "vpdpbusd" && !tiers.vnni256)
            || (p.dotPrim == "vpdpbssd" && !tiers.vnniint8)) return true
    } else {
        if ((p.dotPrim == "maddubs" && !tiers.avx512bw)
            || (p.dotPrim == "vpdpbusd" && !tiers.avx512vnni)) return true
    }
    let rv = p.width / 32                         // rows per vector = i32 acc lanes
    if (p.mr % rv != 0) return true
    let vq = p.mr / rv
    if ((vq > 2)                                  // the weight bank is 8 dword-groups x vq
        || (p.nrsplit * vq > 8)) return true      // accumulator bank (emit_slice phi arrays)
    // vreg budget: float + int acc tiles + x splat/sign scratch + weight/|weight| in flight; EVEX targets have 32 ymm too
    return 2 * p.nrsplit * vq + 6 > (p.width == 512 || tiers.avx512bw ? 32 : 16)
}

// emission context threaded through the helpers: builder/types + the per-function value handles
struct private TileEmit {
    builder : LLVMOpaqueBuilder?
    types : PrimitiveTypes?
    v16i8 : LLVMOpaqueType?              // one 16-byte activation chunk (fixed at any width)
    v4i32 : LLVMOpaqueType?              // the chunk's dword view (lane-splat source)
    vwi8 : LLVMOpaqueType?               // weight vector at the perm's width (v16i8/v32i8/v64i8)
    vni32 : LLVMOpaqueType?              // int accumulator (v4i32/v8i32/v16i32)
    vnf32 : LLVMOpaqueType?              // float accumulator (v4f32/v8f32/v16f32)
    width : int                          // vector bits (128 NEON / 256 ymm / 512 zmm)
    rv : int                             // rows per weight vector = i32 acc lanes
    dotKind : int                        // DOT_*
    sdot_decl : LLVMOpaqueValue?         // NEON
    sdot_ty : LLVMOpaqueType?
    abs_decl : LLVMOpaqueValue?          // x64 sign trick: llvm.abs (VPABSB)
    abs_ty : LLVMOpaqueType?
    psign_decl : LLVMOpaqueValue?        // x64 width-256 sign apply (VPSIGNB)
    gridPanel : LLVMOpaqueValue?        // iq3s/iq3xxs gemv: the per-superblock alloca panel (null = tile mode, the caller unpacked)
    gridGlobal : LLVMOpaqueValue?       // iq3s gemv: the [512 x i32] grid global (iq3xxs: its [256 x i32] halved grid)
    ksigns_g : LLVMOpaqueValue?         // the row-major grid kernels: ksigns_iq2xs as [128 x i8], a 7-bit code's sign byte
    rm_wg : LLVMOpaqueValue? [4]        // the row-lane form: the rows' quant plane bases (row i of the vector)
    rm_sg : LLVMOpaqueValue? [4]        // ... and their scale plane bases
    rm_rpv : int                        // ... rows a vector (2 at width 256, 4 at 512; 0 = the form is off)
    rm_acc_sets : int                   // the perm's accumulator sets abreast in the row-major block loop (0 = the shipped pick)
    rm_row_jam : bool                   // the row-major row loop may unroll-and-jam
    rm_planes : int                     //! the walk hands the body the activation row as this many byte planes a span and its quarter-span sums (`rm_emit_xplanes`); 0 = as it came
    sign_code_pm1_g : LLVMOpaqueValue?   // the row-group grid decode: ksigns code -> eight +-1 bytes, [128 x i64], parity bit folded in
    gridRows : bool                      // set while the row-group grid decode emits: the column dword read (a panel-form win) reverts to byte loads
    vbmi : bool                          // grid = "vbmi": the grid gemv decodes through the VBMI symbol lattice (row form)
    target_features : CpuFeatures
    pf : int                             // software prefetch distance along the weight stream (bytes; 0 = none)
    prefetch_decl : LLVMOpaqueValue?     // llvm.prefetch.p0
    prefetch_ty : LLVMOpaqueType?
    vb_plane : LLVMOpaqueValue? [2]      // the grid's compact code planes, [256 x i8] each: the entry's low / high symbols
    vb_alpha : LLVMOpaqueValue?          // the symbol alphabet as a vpshufb table (16 bytes per lane, [64 x i8])
    vb_ksigns : LLVMOpaqueValue?         // ksigns_iq2xs as [128 x i8] - one VPERMI2B turns 7-bit codes into sign bytes, parity in
    permi2b_decl : LLVMOpaqueValue?      // llvm.x86.avx512.vpermi2var.qi.512
    permi2b_ty : LLVMOpaqueType?
    mshift_decl : LLVMOpaqueValue?       // llvm.x86.avx512.pmultishift.qb.512
    mshift_ty : LLVMOpaqueType?
    shufb_decl : LLVMOpaqueValue?        // llvm.x86.avx512.pshuf.b.512 (the lattice's alphabet lookup)
    shufb_ty : LLVMOpaqueType?
    gfn : LLVMOpaqueValue?               // the function under emit (block creation for emitted inner loops)
    gctx : LLVMOpaqueContext?
    psign_ty : LLVMOpaqueType?
    madd_decl : LLVMOpaqueValue?         // x64 maddubs pair (VPMADDUBSW)
    madd_ty : LLVMOpaqueType?
    maddwd_decl : LLVMOpaqueValue?       // (VPMADDWD)
    maddwd_ty : LLVMOpaqueType?
    dp_decl : LLVMOpaqueValue?           // x64 one-op dot (VPDPBUSD / VPDPBSSD)
    dp_ty : LLVMOpaqueType?
    interleave : int                     // rows per group (q8q8_repack_type(mr).interleave)
    rq : int                             // weight VECTORS per group (mr / rv; NEON: row quads)
    kgroup : int                         // k-bytes per row per group (4; 8 = the smmla plane)
    bias : int                           // 128 = bias128 dots (weight plane is w^0x80); 0 = sign trick
    smmla_decl : LLVMOpaqueValue?        // NEON i8mm 2x2 MMA (the smmla tile lattice)
    smmla_ty : LLVMOpaqueType?
    reduce_decl : LLVMOpaqueValue?       // llvm.vector.reduce.add at vni32 (the gemv inline bsum)
    reduce_ty : LLVMOpaqueType?
    wg : LLVMOpaqueValue?                // interleaved mr-row weight group base (mx4: nibble plane)
    sg : LLVMOpaqueValue?                // group scales (float x interleave per block; mx4: E8M0 bytes)
    x : LLVMOpaqueValue? [4]             // per-token activation base pointers
    xs : LLVMOpaqueValue? [4]            // per-token activation scale base pointers
    xbs : LLVMOpaqueValue? [4]           // per-token bsum bases (−128·Σx i32 per block) — the tile's
                                         // bias128 correction plane; null = compute inline (gemv)
    mx4 : bool                           // block emitter: mx4 LUT-dequant instead of Q8 loads
    q51 : bool                           // block emitter: q51 nibble+qh unpack (32-weight blocks,
                                         // per-block f16 d/m scale pairs + xbs min-term)
    iq4nl32 : bool                       // block emitter: the mx4 LUT-dequant over the per-32 IQ4_NL
                                         // planes (16 nibble bytes, one f16 d a block, the iq4nl codebook)
    q40 : bool                           // with iq4nl32: q4032's linear q - 8 code over the same planes
    q5032 : bool                         // block emitter: q51's nibble+qh planes re-centred to q - 16 under
                                         // one f16 d a block (the signed lattice, no min term)
    q20 : bool                           //! block emitter: q20's 2-bit codes, eight bytes a block in the disk order, one f16 d a two-block group
    q20Signed : bool                     //! ... read as the signed lanes q - 1 (the perm's lev "s"), else unsigned under the activation-sum term
    q20Spread : int                      //! ... spread into bytes by Q20_SHIFT, Q20_SHUF or Q20_MSHIFT (`q20_spread`)
    q10 : bool                           //! block emitter: q10's sign bits, one word a block in the disk order, one f16 d a four-block group
    q10Flip : bool                       //! ... dotted as the activation negated where a bit is clear (the perm's lev "s"), else as 0/1 under the sum term
    q10Mask : bool                       //! ... tested into lanes as a mask register straight off the words (the perm's spread "mask"), else by a byte replicate
    mlxBits : int
    mlxBf16 : bool
    kq : int                           // the gemm_schema kq id (0 = not kq): the
                                         // block unit is a 256-weight superblock over the grp<mr>
                                         // kq planes; dots run unsigned-q (kq_dot_lane)
    kqBytes : bool                       // kq weights are a BYTE-EXPANDED panel (the tile's
                                         // per-token-block scratch — see unpack_kq_panel_grp):
                                         // wlo/whi load verbatim, no 5/6-bit unpack. k5/k6
                                         // tiles only; gemv and k4 read the packed planes
    t_amx : LLVMOpaqueType?              // x86_amx — virtual tile values (the TMUL tile, slice I)
    tload_decl : LLVMOpaqueValue?        // llvm.x86.tileloadd64.internal (latch: raw tileloadd64)
    tload_ty : LLVMOpaqueType?
    tdp_decl : LLVMOpaqueValue?          // llvm.x86.tdpbssd.internal (latch: raw tdpbssd)
    tdp_ty : LLVMOpaqueType?
    tstore_decl : LLVMOpaqueValue?       // llvm.x86.tilestored64.internal (latch: raw tilestored64)
    tstore_ty : LLVMOpaqueType?
    tzero_decl : LLVMOpaqueValue?        // llvm.x86.tilezero.internal (latch: raw tilezero)
    tzero_ty : LLVMOpaqueType?
    rawTiles : bool                      // latch=1: immediate-tmm ops, void results, no backend
                                         // ldtilecfg/tilerelease (the cfg companion owns config)
    tbl_decl : LLVMOpaqueValue?          // llvm.aarch64.neon.tbl1 (NEON mx4)
    tbl_ty : LLVMOpaqueType?
    pshuf_decl : LLVMOpaqueValue?        // llvm.x86.avx2.pshuf.b / avx512.pshuf.b.512 (x64 mx4)
    pshuf_ty : LLVMOpaqueType?
    lut : LLVMOpaqueValue?               // the doubled-e2m1 LUT: v16i8 on NEON; broadcast per
                                         // 16-byte lane to vwi8 on x64 (pshufb is per-lane)
    sgF16 : bool                         // the wscale_f16 rail: the group-scale plane is raw
                                         // binary16 halfwords — scale loads widen via fpext
    vni16 : LLVMOpaqueType?              // <rv x i16> — the halfword scale-load type (sgF16)
    vnf16 : LLVMOpaqueType?              // <rv x half> — its bitcast view, the fpext source
    trit : string                        //! the perm's x64 tq1 digit extraction (`TilePerm.trit`)
    pavg_decl : LLVMOpaqueValue?         //! x64 tq1: the byte rounding halving add (VPAVGB), opaque to the combiner
    usat_decl : LLVMOpaqueValue?         //! x64 tq1: the byte saturating subtract (VPSUBUSB)
    pmulhu_decl : LLVMOpaqueValue?       //! x64 tq1 "mulhi": the word multiply-high (VPMULHUW)
    uhadd_decl : LLVMOpaqueValue?        //! NEON tq1: the byte halving add (UHADD), opaque to the combiner
    trit_ty : LLVMOpaqueType?            //! the byte two-operand signature the pavg / usat / pshufb / uhadd rails share
    pmulhu_ty : LLVMOpaqueType?          //! the word two-operand signature of VPMULHUW
}

// one indexed sdot: acc += w · (dword-group `lane` of x, splatted). The bitcast-to-v4i32 lane
// shuffle is what the AArch64 backend folds into the `sdot v,v,v[lane]` encoding (M1 experiment:
// the generic partial.reduce form leaves a dup per sdot instead).
def private sdot_lane(var te : TileEmit; var acc, wv, xv : LLVMOpaqueValue?; lane : int) : LLVMOpaqueValue? {
    var xi32 = LLVMBuildBitCast(te.builder, xv, te.v4i32, "")
    var xspl = LLVMBuildShuffleVector(te.builder, te.types, xi32, xi32, [lane, lane, lane, lane], "xlane")
    var xb = LLVMBuildBitCast(te.builder, xspl, te.v16i8, "")
    var args <- [acc, wv, xb]
    return LLVMBuildCall2(te.builder, te.sdot_ty, te.sdot_decl, args, "sdot")
}

//! a constant vector of `lanes` copies of the integer `v`
def private const_splat(elemTy : LLVMOpaqueType?; lanes : int; v : uint64) : LLVMOpaqueValue? {
    var elems <- [for (_i in range(lanes)); LLVMConstInt(elemTy, v, 0)]
    return LLVMConstVector(array_data_ptr(elems), uint(lanes))
}

//! scalar `v` broadcast to every lane of `vecTy` (insert into lane 0, zero-mask shuffle)
def private splat_to(var te : TileEmit; vecTy : LLVMOpaqueType?; var v : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    var one = LLVMBuildInsertElement(te.builder, LLVMGetUndef(vecTy), v, te.types->ConstI32(0ul), "")
    let mask <- [for (_i in range(te.rv)); 0]
    return LLVMBuildShuffleVector(te.builder, te.types, one, one, mask, name)
}

// all-ones v(width/16)i16 — the VPMADDWD pair-sum operand of the maddubs chain
def private ones_i16(te : TileEmit) : LLVMOpaqueValue? => const_splat(te.types.t_int16, te.width / 16, 1ul)

// One lane-dot: acc += w · (dword-group `lane` of the 16-byte x chunk, splatted). NEON: the
// indexed sdot above. x64: a lane-splat shuffle then the per-ISA chain — vpdpbssd native
// s8·s8; vpdpbusd/maddubs run the sign-trick chain (x in [-127,127], w may be -128).
def private dot_lane(var te : TileEmit; var acc, wv, uwv, xv : LLVMOpaqueValue?; lane : int) : LLVMOpaqueValue? {
    if (te.dotKind == DOT_SDOT || te.dotKind == DOT_SMMLA) {
        // SMMLA reaches here only off the MMA lattice's fallbacks — those ride the sdot lattice instead
        return sdot_lane(te, acc, wv, xv, lane)
    }
    var xb = lane_splat(te, xv, lane)
    if (te.dotKind == DOT_VPDPBSSD || te.bias != 0) {
        return kq_dot_mem(te, acc, wv, xb)
    }
    return kq_dot_mem(te, acc, uwv, sign_apply(te, xb, wv))
}

//! dword-group `lane` of the 16-byte chunk xv, splatted across the weight width
def private lane_splat(var te : TileEmit; var xv : LLVMOpaqueValue?; lane : int) : LLVMOpaqueValue? {
    let b = te.builder
    var xi32 = LLVMBuildBitCast(b, xv, te.v4i32, "")
    let mask <- [for (_i in range(te.rv)); lane]
    var xspl = LLVMBuildShuffleVector(b, te.types, xi32, xi32, mask, "xlane")
    return LLVMBuildBitCast(b, xspl, te.vwi8, "")
}

//! x negated where s is negative - the sign trick's activation side (VPSIGNB at 256; compare + select at 512)
def private sign_apply(var te : TileEmit; var x, s : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    if (te.width == 256) {
        var pargs <- [x, s]
        return LLVMBuildCall2(b, te.psign_ty, te.psign_decl, pargs, "signx")
    }
    var neg = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, s, LLVMConstNull(te.vwi8), "sneg")
    var xneg = LLVMBuildSub(b, LLVMConstNull(te.vwi8), x, "negx")
    return LLVMBuildSelect(b, neg, xneg, x, "signx")
}

// |w| for the u8 side of the x64 sign trick (generic llvm.abs -> VPABSB; is_int_min_poison =
// false keeps -128 defined), hoisted once per weight vector. Null for dot kinds without it
// (bias128 included — the plane bytes are already the unsigned side).
def private abs_w(var te : TileEmit; var wv : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    if (te.bias != 0 || (te.dotKind != DOT_MADDUBS && te.dotKind != DOT_VPDPBUSD)) return null
    var args <- [wv, LLVMConstInt(te.types.t_int1, 0ul, 0)]
    return LLVMBuildCall2(te.builder, te.abs_ty, te.abs_decl, args, name)
}

def private load_vec(var te : TileEmit; ty : LLVMOpaqueType?; var base, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    var p = LLVMBuildGEP2(te.builder, te.types.t_int8, base, off, name)
    return LLVMBuildLoad2Aligned(te.builder, ty, p, 1u, name)
}

def private load_v16i8(var te : TileEmit; var base, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? =>
    load_vec(te, te.v16i8, base, off, name)

def private splat_f32(var te : TileEmit; var v : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? => splat_to(te, te.vnf32, v, name)

def private splat_i32(var te : TileEmit; var v : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? => splat_to(te, te.vni32, v, name)

// The bias128 accumulator init: −128·Σx(block) for one token — the exactness correction
// (init + Σ(w+128)·x = Σw·x). Tile: one load off the bsums plane. GEMV (no plane): concat
// the block's two chunks, one vpdpbusd(0, splat(128u), x), reduce, negate, splat.
def private bias_acc_init(var te : TileEmit; var bi, xlo, xhi : LLVMOpaqueValue?; tk : int) : LLVMOpaqueValue? {
    let b = te.builder
    var s : LLVMOpaqueValue?
    if (te.xbs[tk] != null) {
        var bp = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[tk], bi, "bp{tk}")
        s = LLVMBuildLoad2Aligned(b, te.types.t_int32, bp, 4u, "bsum{tk}")
    } else {
        let cat <- [for (i in range(32)); i]
        var x32 = LLVMBuildShuffleVector(b, te.types, xlo, xhi, cat, "xcat")
        var xw = x32
        if (te.width == 512) {
            let pad <- [for (i in range(64)); i]     // lanes 32..63 read the zero vector
            xw = LLVMBuildShuffleVector(b, te.types, x32, LLVMConstNull(LLVMVectorType(te.types.t_int8, 32u)), pad, "xpad")
        }
        var dargs <- [LLVMConstNull(te.vni32), splat_i8w(te, 128), xw]
        var pdot = LLVMBuildCall2(b, te.dp_ty, te.dp_decl, dargs, "bdot")
        var rargs <- [pdot]
        var r = LLVMBuildCall2(b, te.reduce_ty, te.reduce_decl, rargs, "bsum")
        s = LLVMBuildSub(b, te.types->ConstI32(0ul), r, "nbsum")
    }
    return splat_i32(te, s, "binit{tk}")
}

//! llvm.prefetch(read, high locality, data) of the weight plane at byte offset `off`
def private prefetch_wg(var te : TileEmit; var off : LLVMOpaqueValue?) {
    let b = te.builder
    var p = LLVMBuildGEP2(b, te.types.t_int8, te.wg, off, "", false)   // the look-ahead runs past the plane's end by design - inbounds would be poison
    var args <- [p, te.types->ConstI32(0ul), te.types->ConstI32(3ul), te.types->ConstI32(1ul)]
    LLVMBuildCall2(b, te.prefetch_ty, te.prefetch_decl, args, "")
}

let private CACHE_LINE = 64

def private prefetch_block(var te : TileEmit; var wb : LLVMOpaqueValue?; bytes : int) {
    for (line in range(bytes / CACHE_LINE)) {
        prefetch_wg(te, LLVMBuildAdd(te.builder, wb, te.types->ConstI64(uint64(te.pf + line * CACHE_LINE)), ""))
    }
}

// One 32-k block for tokens [tokBase, tokBase+tokCount): 8*rq shared weight vectors x tokens
// lane-dots at full width, then the per-block scale fold — the exact op order of
// dot_q8q8_laneq4x4_template, so fast-math contraction sees the same input across emitters.
def private emit_block(var te : TileEmit; var bi : LLVMOpaqueValue?; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) {
    let b = te.builder
    let rq = te.rq
    var wb = LLVMBuildMul(b, bi, te.types->ConstI64(uint64(te.interleave * 0x20)), "wb")
    var xb = LLVMBuildMul(b, bi, te.types->ConstI64(0x20ul), "xb")
    var wv, uw : LLVMOpaqueValue? [16]
    if (te.kgroup == 8) {
        // kg8 plane under the sdot lattice: two row-pair loads + uzp1/uzp2.4s reassemble the kg4-shaped weight vectors
        for (g in range(4)) {
            for (qd in range(rq)) {
                let boff = g * 8 * te.interleave + (2 * qd) * 16
                var off0 = boff == 0 ? wb : LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(boff)), "")
                var p0 = load_v16i8(te, te.wg, off0, "wp{g * rq + qd}a")
                var off1 = LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(boff + 16)), "")
                var p1 = load_v16i8(te, te.wg, off1, "wp{g * rq + qd}b")
                var p0i = LLVMBuildBitCast(b, p0, te.v4i32, "")
                var p1i = LLVMBuildBitCast(b, p1, te.v4i32, "")
                var lo = LLVMBuildShuffleVector(b, te.types, p0i, p1i, [0, 2, 4, 6], "wlo{g * rq + qd}")
                var hi = LLVMBuildShuffleVector(b, te.types, p0i, p1i, [1, 3, 5, 7], "whi{g * rq + qd}")
                wv[(2 * g) * rq + qd] = LLVMBuildBitCast(b, lo, te.vwi8, "wv{(2 * g) * rq + qd}")
                wv[(2 * g + 1) * rq + qd] = LLVMBuildBitCast(b, hi, te.vwi8, "wv{(2 * g + 1) * rq + qd}")
                uw[(2 * g) * rq + qd] = abs_w(te, wv[(2 * g) * rq + qd], "uw{(2 * g) * rq + qd}")
                uw[(2 * g + 1) * rq + qd] = abs_w(te, wv[(2 * g + 1) * rq + qd], "uw{(2 * g + 1) * rq + qd}")
            }
        }
    } else {
        for (kg in range(8)) {
            for (qd in range(rq)) {
                let boff = kg * 4 * te.interleave + qd * (te.width / 8)
                var off = boff == 0 ? wb : LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(boff)), "")
                wv[kg * rq + qd] = load_vec(te, te.vwi8, te.wg, off, "wv{kg * rq + qd}")
                uw[kg * rq + qd] = abs_w(te, wv[kg * rq + qd], "uw{kg * rq + qd}")
                if (te.pf != 0 && tokBase == 0) {
                    prefetch_wg(te, LLVMBuildAdd(b, off, te.types->ConstI64(uint64(te.pf)), ""))
                }
            }
        }
    }
    var xv0, xv1 : LLVMOpaqueValue? [4]
    var xb1 = LLVMBuildAdd(b, xb, te.types->ConstI64(16ul), "")
    for (i in range(tokCount)) {
        xv0[i] = load_v16i8(te, te.x[tokBase + i], xb, "x{tokBase + i}lo")
        xv1[i] = load_v16i8(te, te.x[tokBase + i], xb1, "x{tokBase + i}hi")
    }
    var a : LLVMOpaqueValue? [8]
    if (te.bias == 0) {
        for (i in range(tokCount * rq)) {
            a[i] = LLVMConstNull(te.vni32)
        }
    } else {
        for (i in range(tokCount)) {    // one init per token, shared across the qd accumulators
            var init = bias_acc_init(te, bi, xv0[i], xv1[i], tokBase + i)
            for (qd in range(rq)) {
                a[i * rq + qd] = init
            }
        }
    }
    for (l in range(4)) {           // chunk 0 (k 0..15): lane l of each token vs shared weight vectors
        for (i in range(tokCount)) {
            for (qd in range(rq)) {
                a[i * rq + qd] = dot_lane(te, a[i * rq + qd], wv[l * rq + qd], uw[l * rq + qd], xv0[i], l)
            }
        }
    }
    for (l in range(4)) {           // chunk 1 (k 16..31)
        for (i in range(tokCount)) {
            for (qd in range(rq)) {
                a[i * rq + qd] = dot_lane(te, a[i * rq + qd], wv[(4 + l) * rq + qd], uw[(4 + l) * rq + qd], xv1[i], l)
            }
        }
    }
    emit_scale_fold(te, bi, a, f, tokBase, tokCount)
}

// the fold's a·b+c as @llvm.fmuladd — the SAME intrinsic daslang's mad() lowers to
// (intrinsic_mad in llvm_jit_intrin): generated IR never passes das-level lowering, so the
// generator must license the fusion itself. Falls back to fmul+fadd when unresolvable.
def private fold_fma(var te : TileEmit; var a, b, c : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let bld = te.builder
    let id = LLVMLookupIntrinsicID("llvm.fmuladd")
    if (id != 0u) {
        var mod = LLVMGetGlobalParent(LLVMGetBasicBlockParent(LLVMGetInsertBlock(bld)))
        var tys <- [te.vnf32]
        var decl = LLVMGetIntrinsicDeclaration(mod, id, tys)
        if (decl != null) {
            var fty = LLVMFunctionType(te.vnf32, [te.vnf32, te.vnf32, te.vnf32])
            var args <- [a, b, c]
            return LLVMBuildCall2(bld, fty, decl, args, name)
        }
    }
    return LLVMBuildFAdd(bld, LLVMBuildFMul(bld, a, b, ""), c, name)
}

// One vnf32 group-scale vector at element index `idx` off `base` — the f32-plane load, or
// (sgF16) the raw-binary16 plane widened via bitcast-to-half + fpext. Every weight-scale
// load in the family goes through here, so the two planes differ ONLY in this load.
def private load_scale_vec(var te : TileEmit; var base, idx : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    if (!te.sgF16) {
        var sgp = LLVMBuildGEP2(b, te.types.t_float, base, idx, name)
        return LLVMBuildLoad2Aligned(b, te.vnf32, sgp, 4u, name)
    }
    var sgp = LLVMBuildGEP2(b, te.types.t_int16, base, idx, name)
    var hv = LLVMBuildLoad2Aligned(b, te.vni16, sgp, 2u, name)
    return LLVMBuildFPExt(b, LLVMBuildBitCast(b, hv, te.vnf16, ""), te.vnf32, name)
}

// The per-block Q8 scale fold shared by every lattice: f[acc] += float(a[acc]) * s[qd] *
// splat(q[i]) — the exact op order of dot_q8q8_laneq4x4_template, so every emitter's
// fast-math contraction sees the same input. `a` is token-major (token * rq + row-vector).
def private emit_scale_fold(var te : TileEmit; var bi : LLVMOpaqueValue?; a : LLVMOpaqueValue? [8]; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) {
    let b = te.builder
    let rq = te.rq
    var s4 : LLVMOpaqueValue? [4]
    var sgIdx0 = LLVMBuildMul(b, bi, te.types->ConstI64(uint64(te.interleave)), "")
    for (qd in range(rq)) {
        var idx = qd == 0 ? sgIdx0 : LLVMBuildAdd(b, sgIdx0, te.types->ConstI64(uint64(qd * te.rv)), "")
        s4[qd] = load_scale_vec(te, te.sg, idx, qd == 0 ? "s4" : "s4{qd}")
    }
    emit_block_fold(te, bi, s4, a, f, tokBase, tokCount)
}

// One 32-k block, SMMLA form (the kg8 plane): B operands are row-pair × 8-k loads off the
// plane; A operands pair tokens via zip1/zip2.2d shuffles. The MMA lattice accumulates 2×2
// patches, then transposes to token-major and hands off to the SAME per-block scale fold.
def private emit_block_smmla(var te : TileEmit; var bi : LLVMOpaqueValue?; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) {
    let b = te.builder
    let rq = te.rq                    // row quads — the transpose/fold granularity
    let nrp = te.interleave / 2       // row pairs — the MMA granularity
    let ntp = tokCount / 2            // token pairs
    var wb = LLVMBuildMul(b, bi, te.types->ConstI64(uint64(te.interleave * 0x20)), "wb")
    var xb = LLVMBuildMul(b, bi, te.types->ConstI64(0x20ul), "xb")
    var wv : LLVMOpaqueValue? [16]    // [g * nrp + rp]; 4 * nrp <= 16 under the budget rail
    for (g in range(4)) {
        for (rp in range(nrp)) {
            let boff = g * 8 * te.interleave + rp * 16
            var off = boff == 0 ? wb : LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(boff)), "")
            wv[g * nrp + rp] = load_v16i8(te, te.wg, off, "wv{g * nrp + rp}")
        }
    }
    var xv0, xv1 : LLVMOpaqueValue? [4]
    var xb1 = LLVMBuildAdd(b, xb, te.types->ConstI64(16ul), "")
    for (i in range(tokCount)) {
        xv0[i] = load_v16i8(te, te.x[tokBase + i], xb, "x{tokBase + i}lo")
        xv1[i] = load_v16i8(te, te.x[tokBase + i], xb1, "x{tokBase + i}hi")
    }
    // A[tp][g] = tokens (2tp, 2tp+1) k-bytes (8g..8g+7): zip1/zip2.2d byte-shuffle shapes
    let mlo <- [for (i in range(16)); i < 8 ? i : 8 + i]        // [0..7, 16..23]
    let mhi <- [for (i in range(16)); i < 8 ? 8 + i : 16 + i]   // [8..15, 24..31]
    var av : LLVMOpaqueValue? [8]     // [tp * 4 + g]; ntp * 4 <= 8
    for (tp in range(ntp)) {
        let i0 = 2 * tp
        av[tp * 4 + 0] = LLVMBuildShuffleVector(b, te.types, xv0[i0], xv0[i0 + 1], mlo, "a{tp}k0")
        av[tp * 4 + 1] = LLVMBuildShuffleVector(b, te.types, xv0[i0], xv0[i0 + 1], mhi, "a{tp}k1")
        av[tp * 4 + 2] = LLVMBuildShuffleVector(b, te.types, xv1[i0], xv1[i0 + 1], mlo, "a{tp}k2")
        av[tp * 4 + 3] = LLVMBuildShuffleVector(b, te.types, xv1[i0], xv1[i0 + 1], mhi, "a{tp}k3")
    }
    var m : LLVMOpaqueValue? [8]      // [tp * nrp + rp]; ntp * nrp <= 8 under the budget rail
    for (i in range(ntp * nrp)) {
        m[i] = LLVMConstNull(te.vni32)
    }
    for (g in range(4)) {
        for (tp in range(ntp)) {
            for (rp in range(nrp)) {
                var margs <- [m[tp * nrp + rp], av[tp * 4 + g], wv[g * nrp + rp]]
                m[tp * nrp + rp] = LLVMBuildCall2(b, te.smmla_ty, te.smmla_decl, margs, "mm")
            }
        }
    }
    // transpose the 2×2 patches to token-major row quads (uzp1.2d / uzp2.2d shapes)
    var a : LLVMOpaqueValue? [8]
    for (tp in range(ntp)) {
        for (q in range(rq)) {
            var mA = m[tp * nrp + 2 * q]
            var mB = m[tp * nrp + 2 * q + 1]
            a[(2 * tp) * rq + q] = LLVMBuildShuffleVector(b, te.types, mA, mB, [0, 1, 4, 5], "at{tokBase + 2 * tp}q{q}")
            a[(2 * tp + 1) * rq + q] = LLVMBuildShuffleVector(b, te.types, mA, mB, [2, 3, 6, 7], "at{tokBase + 2 * tp + 1}q{q}")
        }
    }
    emit_scale_fold(te, bi, a, f, tokBase, tokCount)
}

// constant i8 splat at the weight-vector width
def private splat_i8w(te : TileEmit; v : int) : LLVMOpaqueValue? => const_splat(te.types.t_int8, te.width / 8, uint64(v & 255))

//! the low and high nibble of every byte
def private nibbles(te : TileEmit; var v : LLVMOpaqueValue?; loName, hiName : string) : tuple<lo : LLVMOpaqueValue?; hi : LLVMOpaqueValue?> {
    var lo = LLVMBuildAnd(te.builder, v, splat_i8w(te, 15), loName)
    var hi = LLVMBuildLShr(te.builder, v, splat_i8w(te, 4), hiName)
    return (lo = lo, hi = hi)
}

//! the 2-bit field at bit `sh` of every byte - the k2 quant, the k3 quant's low bits
def private crumb_at(te : TileEmit; var v : LLVMOpaqueValue?; sh : int; name : string) : LLVMOpaqueValue? =>
    LLVMBuildAnd(te.builder, sh == 0 ? v : LLVMBuildLShr(te.builder, v, splat_i8w(te, sh), ""), splat_i8w(te, 3), name)

//! every byte times 9 as the x64 reference spells it: the word shift by 3 with the bytes masked apart, plus the byte
def private times9_u8(te : TileEmit; var v : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    let w8 = te.width / 8
    var v16 = LLVMVectorType(te.types.t_int16, uint(w8 / 2))
    var sh = LLVMBuildShl(b, LLVMBuildBitCast(b, v, v16, ""), const_splat(te.types.t_int16, w8 / 2, 3ul), "")
    return LLVMBuildAdd(b, LLVMBuildAnd(b, LLVMBuildBitCast(b, sh, te.vwi8, ""), splat_i8w(te, 248), ""), v, "")
}

//! trit `n` of every byte (`tq1_trit`): q = byte x 3^n, then (3 q) >> 8 as uhadd(q, q >> 1) >> 6 or pavgb(q', pavgb(q', 0)) >> 6
def private trit_at(te : TileEmit; var v : LLVMOpaqueValue?; n : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var q = v
    if (te.dotKind == DOT_SDOT) {
        if (n > 0) {
            q = LLVMBuildMul(b, v, splat_i8w(te, tq1_pow3(n)), "")
        }
        return LLVMBuildLShr(b, trit_call(te, te.uhadd_decl, q, LLVMBuildLShr(b, q, splat_i8w(te, 1), "")), splat_i8w(te, 6), name)
    }
    if (te.trit == "mulhi") return trit_mulhi(te, v, tq1_pow3(n), name)
    if (te.trit == "shuf") {
        q = n == 0 ? v : trit_shuf_pow(te, v, n)
    } else {
        if (n % 2 == 1) {
            q = LLVMBuildAdd(b, LLVMBuildAdd(b, q, q, ""), q, "")
        }
        for (_k in range(n / 2)) {
            q = times9_u8(te, q)
        }
    }
    var q1 = trit_call(te, te.usat_decl, q, splat_i8w(te, 1))
    var inner = trit_call(te, te.pavg_decl, q1, LLVMConstNull(te.vwi8))
    return LLVMBuildLShr(b, trit_call(te, te.pavg_decl, q1, inner), splat_i8w(te, 6), name)
}

//! one call of a byte two-operand rail (`trit_ty`): VPAVGB, VPSUBUSB, VPSHUFB or NEON's UHADD
def private trit_call(te : TileEmit; decl : LLVMOpaqueValue?; var a, c : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    var args <- [a, c]
    return LLVMBuildCall2(te.builder, te.trit_ty, decl, args, "")
}

//! every byte times 3^n mod 256 off two nibble tables: VPSHUFB of the low nibble's l x 3^n plus the high nibble's 16 h x 3^n
def private trit_shuf_pow(te : TileEmit; var v : LLVMOpaqueValue?; n : int) : LLVMOpaqueValue? {
    let b = te.builder
    let p3 = tq1_pow3(n)
    let w8 = te.width / 8
    var lo <- [for (i in range(w8)); LLVMConstInt(te.types.t_int8, uint64(((i % 16) * p3) & 255), 0)]
    var hi <- [for (i in range(w8)); LLVMConstInt(te.types.t_int8, uint64(((i % 16) * 16 * p3) & 255), 0)]
    var nlo = LLVMBuildAnd(b, v, splat_i8w(te, 15), "")
    var nhi = LLVMBuildAnd(b, LLVMBuildLShr(b, v, splat_i8w(te, 4), ""), splat_i8w(te, 15), "")
    var tlo = trit_call(te, te.pshuf_decl, LLVMConstVector(array_data_ptr(lo), uint(w8)), nlo)
    var thi = trit_call(te, te.pshuf_decl, LLVMConstVector(array_data_ptr(hi), uint(w8)), nhi)
    return LLVMBuildAdd(b, tlo, thi, "")
}

//! digit n of every byte in word lanes: (b << 8) x 3^n keeps b x 3^n mod 256 in the high byte, and VPMULHUW by 3 leaves (3 q) >> 8
def private trit_mulhi(te : TileEmit; var v : LLVMOpaqueValue?; p3 : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let w16 = te.width / 16
    var v16 = LLVMVectorType(te.types.t_int16, uint(w16))
    var x = LLVMBuildBitCast(b, v, v16, "")
    var ev = LLVMBuildShl(b, x, const_splat(te.types.t_int16, w16, 8ul), "")
    var od = LLVMBuildAnd(b, x, const_splat(te.types.t_int16, w16, 0xFF00ul), "")
    if (p3 != 1) {
        ev = LLVMBuildMul(b, ev, const_splat(te.types.t_int16, w16, uint64(p3)), "")
        od = LLVMBuildMul(b, od, const_splat(te.types.t_int16, w16, uint64(p3)), "")
    }
    var ea <- [ev, const_splat(te.types.t_int16, w16, 3ul)]
    var oa <- [od, const_splat(te.types.t_int16, w16, 3ul)]
    var de = LLVMBuildCall2(b, te.pmulhu_ty, te.pmulhu_decl, ea, "")
    var dd = LLVMBuildCall2(b, te.pmulhu_ty, te.pmulhu_decl, oa, "")
    var r = LLVMBuildOr(b, de, LLVMBuildShl(b, dd, const_splat(te.types.t_int16, w16, 8ul), ""), "")
    return LLVMBuildBitCast(b, r, te.vwi8, name)
}

//! the x64 tq1 rails (`TileEmit.trit`) over byte vectors of type `vec` (32 or 64 lanes): VPAVGB and VPSUBUSB for every
//! spelling, VPMULHUW for "mulhi", VPSHUFB for "shuf"
def private setup_trit_rails(var te : TileEmit; mod : LLVMOpaqueModule?; p : TilePerm; var vec : LLVMOpaqueType?) : bool {
    var noTypes : array<LLVMOpaqueType?>
    var b2Types <- [vec, vec]
    let w256 = LLVMGetVectorSize(vec) == 32u
    te.trit = p.trit
    te.trit_ty = LLVMFunctionType(vec, b2Types)
    te.pavg_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID(w256 ? "llvm.x86.avx2.pavg.b" : "llvm.x86.avx512.pavg.b.512"), noTypes)
    var satTypes <- [vec]
    te.usat_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.usub.sat"), satTypes)
    if (te.pavg_decl == null || te.usat_decl == null) return false
    if (te.trit == "mulhi") {
        var v16 = LLVMVectorType(te.types.t_int16, uint(te.width / 16))
        var w2Types <- [v16, v16]
        te.pmulhu_ty = LLVMFunctionType(v16, w2Types)
        te.pmulhu_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID(w256 ? "llvm.x86.avx2.pmulhu.w" : "llvm.x86.avx512.pmulhu.w.512"), noTypes)
        return te.pmulhu_decl != null
    }
    if (te.trit == "shuf") {
        te.pshuf_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID(w256 ? "llvm.x86.avx2.pshuf.b" : "llvm.x86.avx512.pshuf.b.512"), noTypes)
        return te.pshuf_decl != null
    }
    return true
}

//! bit `sh` of every byte moved to bit 2 - the k3 quant's high bit
def private k3_high_bit(te : TileEmit; var h : LLVMOpaqueValue?; sh : int) : LLVMOpaqueValue? {
    let b = te.builder
    return LLVMBuildShl(b, LLVMBuildAnd(b, sh == 0 ? h : LLVMBuildLShr(b, h, splat_i8w(te, sh), ""), splat_i8w(te, 1), ""), splat_i8w(te, 2), "")
}

// constant i32 splat at the accumulator width
def private splat_i32n(te : TileEmit; v : int) : LLVMOpaqueValue? => const_splat(te.types.t_int32, te.rv, uint64(v))

// the LUT dequant of one nibble-index vector: NEON tbl1 (v16i8 LUT), x64 pshufb (the LUT
// broadcast per 16-byte lane — indices are 0..15 with bit 7 clear, so pshufb's zeroing path
// never fires and its per-lane semantics match the broadcast exactly)
def private lut_lookup(var te : TileEmit; var idx : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    if (te.dotKind == DOT_SDOT) {
        var targs <- [te.lut, idx]
        return LLVMBuildCall2(te.builder, te.tbl_ty, te.tbl_decl, targs, name)
    }
    var pargs <- [te.lut, idx]
    return LLVMBuildCall2(te.builder, te.pshuf_ty, te.pshuf_decl, pargs, name)
}

// One 32-k block, MXFP4 form: per (row vector, dword-group j), ONE nibble load feeds LUT-lo
// and LUT-hi — 4*rq loads + 8*rq lookups replace the Q8 block's 8*rq weight loads; lane-dot
// lattice and fold are the Q8 emitter's. Scale computed in-register from E8M0 bytes (e8m0_half's bit trick).
def private emit_block_mx4(var te : TileEmit; var bi : LLVMOpaqueValue?; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) {
    let b = te.builder
    let rq = te.rq
    var a : LLVMOpaqueValue? [8]
    emit_lut_nibble_dots(te, bi, tokBase, tokCount, a)
    var vri8 = LLVMVectorType(te.types.t_int8, uint(te.rv))
    var s4 : LLVMOpaqueValue? [4]
    var sgIdx0 = LLVMBuildMul(b, bi, te.types->ConstI64(uint64(te.interleave)), "")
    for (qd in range(rq)) {
        var idx = qd == 0 ? sgIdx0 : LLVMBuildAdd(b, sgIdx0, te.types->ConstI64(uint64(qd * te.rv)), "")
        var egp = LLVMBuildGEP2(b, te.types.t_int8, te.sg, idx, qd == 0 ? "egp" : "egp{qd}")
        var ev = LLVMBuildLoad2Aligned(b, vri8, egp, 1u, qd == 0 ? "e4" : "e4{qd}")
        var e32 = LLVMBuildZExt(b, ev, te.vni32, "")
        var lt2 = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntULT, e32, splat_i32n(te, 2), "")
        var loBits = LLVMBuildShl(b, splat_i32n(te, int(0x00200000)), e32, "")
        var hiBits = LLVMBuildShl(b, LLVMBuildSub(b, e32, splat_i32n(te, 1), ""), splat_i32n(te, 23), "")
        var bits = LLVMBuildSelect(b, lt2, loBits, hiBits, "")
        s4[qd] = LLVMBuildBitCast(b, bits, te.vnf32, qd == 0 ? "s4" : "s4{qd}")
    }
    emit_block_fold(te, bi, s4, a, f, tokBase, tokCount)
}

// One 32-k block, iq4nl32 form: the mx4 nibble+LUT dots over the codebook planes, folded by the
// block's f16 d per row (the grp scale plane: mr halfwords a block) - dot_iq4nl32q8_scalar's op order
def private emit_block_iq4nl32(var te : TileEmit; var bi : LLVMOpaqueValue?; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) {
    var a : LLVMOpaqueValue? [8]
    emit_lut_nibble_dots(te, bi, tokBase, tokCount, a)
    var d4 : LLVMOpaqueValue? [4]
    load_d16_rows(te, bi, d4)
    emit_block_fold(te, bi, d4, a, f, tokBase, tokCount)
}

//! one block's f16 d per row vector off the grp scale plane
//! (mr halfwords a block)
def private load_d16_rows(var te : TileEmit; var bi : LLVMOpaqueValue?;
                          var d4 : LLVMOpaqueValue? [4]) {
    let b = te.builder
    var sIdx0 = LLVMBuildMul(b, bi, te.types->ConstI64(uint64(2 * te.interleave)), "")
    for (qd in range(te.rq)) {
        let step = te.types->ConstI64(uint64(qd * te.rv * 2))
        var sIdx = qd == 0 ? sIdx0 : LLVMBuildAdd(b, sIdx0, step, "")
        d4[qd] = load_f16_vec_at(te, te.sg, sIdx, "d{qd}")
    }
}

//! a 32-k block's activation halves a token: k 0..15, then k 16..31
def private load_x_halves(var te : TileEmit; var bi : LLVMOpaqueValue?; tokBase, tokCount : int;
                          var xv0, xv1 : LLVMOpaqueValue? [4]) {
    let b = te.builder
    var xb = LLVMBuildMul(b, bi, te.types->ConstI64(0x20ul), "xb")
    var xb1 = LLVMBuildAdd(b, xb, te.types->ConstI64(16ul), "")
    for (i in range(tokCount)) {
        xv0[i] = load_v16i8(te, te.x[tokBase + i], xb, "x{tokBase + i}lo")
        xv1[i] = load_v16i8(te, te.x[tokBase + i], xb1, "x{tokBase + i}hi")
    }
}

//! a 32-k block's lane dots into `a` [token * rq + qd], low weights
//! on k 0..15, high on k 16..31: the signed lattice (`dot_lane` over
//! |w| in `ulo` / `uhi`) or the unsigned one (`kq_dot_lane`)
def private emit_block_dots(var te : TileEmit; var wlo, whi, ulo, uhi : LLVMOpaqueValue? [8];
                            var xv0, xv1 : LLVMOpaqueValue? [4]; tokCount : int; signed : bool;
                            var a : LLVMOpaqueValue? [8]) {
    let rq = te.rq
    for (i in range(tokCount * rq)) {
        a[i] = LLVMConstNull(te.vni32)
    }
    for (l in range(4)) {           // chunk 0 (k 0..15): low-nibble weights
        for (i in range(tokCount)) {
            for (qd in range(rq)) {
                let k = i * rq + qd
                let w = l * rq + qd
                a[k] = (signed ? dot_lane(te, a[k], wlo[w], ulo[w], xv0[i], l)
                    : kq_dot_lane(te, a[k], wlo[w], xv0[i], l))
            }
        }
    }
    for (l in range(4)) {           // chunk 1 (k 16..31): high-nibble weights
        for (i in range(tokCount)) {
            for (qd in range(rq)) {
                let k = i * rq + qd
                let w = l * rq + qd
                a[k] = (signed ? dot_lane(te, a[k], whi[w], uhi[w], xv1[i], l)
                    : kq_dot_lane(te, a[k], whi[w], xv1[i], l))
            }
        }
    }
}

//! a 32-k block's 5-bit codes off q51's quant interleave (nibble
//! dwords, qh at 16·mr): each nibble load ORs its qh bits in
//! register, unsigned 0..31, low and high halves
def private load_b5_codes(var te : TileEmit; var bi : LLVMOpaqueValue?;
                          var wlo, whi : LLVMOpaqueValue? [8]) {
    let b = te.builder
    let rq = te.rq
    let wbytes = te.width / 8
    var wb = LLVMBuildMul(b, bi, te.types->ConstI64(uint64(te.interleave * 20)), "wb")
    var qh : LLVMOpaqueValue? [2]
    for (qd in range(rq)) {
        let hstep = te.types->ConstI64(uint64(16 * te.interleave + qd * wbytes))
        qh[qd] = load_vec(te, te.vwi8, te.wg, LLVMBuildAdd(b, wb, hstep, ""), "qh{qd}")
    }
    for (j in range(4)) {
        for (qd in range(rq)) {
            let w = j * rq + qd
            let boff = j * 4 * te.interleave + qd * wbytes
            var off = boff == 0 ? wb : LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(boff)), "")
            var nib = nibbles(te, load_vec(te, te.vwi8, te.wg, off, "nv{w}"), "", "")
            wlo[w] = LLVMBuildOr(b, nib.lo, qh_bits(te, qh[qd], j, 0, "hl{w}"), "wlo{w}")
            whi[w] = LLVMBuildOr(b, nib.hi, qh_bits(te, qh[qd], j, 1, "hh{w}"), "whi{w}")
        }
    }
}

//! the per-block fold shared by the Q8 lattices and the LUT-decoded per-32 forms: f += float(isum) * (scale * xs) per token per row vector
def private emit_block_fold(var te : TileEmit; var bi : LLVMOpaqueValue?; s4 : LLVMOpaqueValue? [4]; a : LLVMOpaqueValue? [8]; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) {
    let b = te.builder
    for (i in range(tokCount)) {
        let tk = tokBase + i
        var qp = LLVMBuildGEP2(b, te.types.t_float, te.xs[tk], bi, "qp{tk}")
        var q = LLVMBuildLoad2Aligned(b, te.types.t_float, qp, 4u, "q{tk}")
        for (qd in range(te.rq)) {
            var af = LLVMBuildSIToFP(b, a[i * te.rq + qd], te.vnf32, "af{tk}")
            var sq = LLVMBuildFMul(b, s4[qd], splat_f32(te, q, "qs{tk}"), "")
            f[i * te.rq + qd] = fold_fma(te, af, sq, f[i * te.rq + qd], "f{tk}")
        }
    }
}

// The nibble-plane LUT dots of one 32-k block (mx4 and iq4nl32 share the 16-byte block and the
// k/k+16 pairing): per (row vector, dword-group j), ONE nibble load feeds LUT-lo and LUT-hi -
// 4*rq loads + 8*rq lookups; the signed lane-dot lattice accumulates into `a` [token * rq + qd].
def private emit_lut_nibble_dots(var te : TileEmit; var bi : LLVMOpaqueValue?; tokBase, tokCount : int; var a : LLVMOpaqueValue? [8]) {
    let b = te.builder
    let rq = te.rq
    var wb = LLVMBuildMul(b, bi, te.types->ConstI64(uint64(te.interleave * 16)), "wb")
    var wlo, whi, ulo, uhi : LLVMOpaqueValue? [8]
    for (j in range(4)) {
        for (qd in range(rq)) {
            let boff = j * 4 * te.interleave + qd * (te.width / 8)
            var off = boff == 0 ? wb : LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(boff)), "")
            var nib = nibbles(te, load_vec(te, te.vwi8, te.wg, off, "nv{j * rq + qd}"), "nib.lo", "nib.hi")
            wlo[j * rq + qd] = lut_lookup(te, nib.lo, "wlo{j * rq + qd}")
            whi[j * rq + qd] = lut_lookup(te, nib.hi, "whi{j * rq + qd}")
            ulo[j * rq + qd] = abs_w(te, wlo[j * rq + qd], "ulo{j * rq + qd}")
            uhi[j * rq + qd] = abs_w(te, whi[j * rq + qd], "uhi{j * rq + qd}")
        }
    }
    var xv0, xv1 : LLVMOpaqueValue? [4]
    load_x_halves(te, bi, tokBase, tokCount, xv0, xv1)
    emit_block_dots(te, wlo, whi, ulo, uhi, xv0, xv1, tokCount, true, a)
}

// The qh bit-plane of one width-sized row-group qh vector as 0x10-or-0 bytes for k-group j
// (half 0 = bits 4j..4j+3 per row, half 1 = the +16 chunk): constant-shuffle byte pick +
// and/cmpeq/sext. Width-generic: rv rows per vector, 4 qh bytes per row.
def private qh_bits(var te : TileEmit; var qhv : LLVMOpaqueValue?; j, half : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let wbytes = te.width / 8
    let byteIdx = half * 2 + j / 2
    let shufMask <- [for (lane in range(wbytes)); (lane / 4) * 4 + byteIdx]
    var picked = LLVMBuildShuffleVector(b, te.types, qhv, qhv, shufMask, "{name}p")
    var bitElems <- [for (lane in range(wbytes)); LLVMConstInt(te.types.t_int8, uint64(1 << ((j % 2) * 4 + lane % 4)), 0)]
    var bmask = LLVMConstVector(array_data_ptr(bitElems), uint(wbytes))
    var got = LLVMBuildAnd(b, picked, bmask, "")
    var isSet = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, got, bmask, "")
    var sx = LLVMBuildSExt(b, isSet, te.vwi8, "")
    return LLVMBuildAnd(b, sx, splat_i8w(te, 16), name)
}

// One 32-k block, q51 form: nibble load ORs qh bits in register, unsigned-lattice dots, fold
// (d·isum + m·asum)·xs in q51_grp_row_dot's op order; width-generic (activations stay 16B)
def private emit_block_q51(var te : TileEmit; var bi : LLVMOpaqueValue?; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) {
    let b = te.builder
    let rq = te.rq
    var wlo, whi : LLVMOpaqueValue? [8]
    load_b5_codes(te, bi, wlo, whi)
    var xv0, xv1 : LLVMOpaqueValue? [4]
    load_x_halves(te, bi, tokBase, tokCount, xv0, xv1)
    var a : LLVMOpaqueValue? [8]
    emit_block_dots(te, wlo, whi, wlo, whi, xv0, xv1, tokCount, false, a)
    // fold: f += (d4·isum4 + m4·asum)·xs — d/m interleaved f16 pairs, 2·rv-lane i16 load
    var vdm16 = LLVMVectorType(te.types.t_int16, uint(te.rv * 2))
    var d4, m4 : LLVMOpaqueValue? [2]
    var sIdx0 = LLVMBuildMul(b, bi, te.types->ConstI64(uint64(4 * te.interleave)), "")
    for (qd in range(rq)) {
        var sIdx = qd == 0 ? sIdx0 : LLVMBuildAdd(b, sIdx0, te.types->ConstI64(uint64(qd * te.rv * 4)), "")
        var sp = LLVMBuildGEP2(b, te.types.t_int8, te.sg, sIdx, "sp{qd}")
        var dm = LLVMBuildLoad2Aligned(b, vdm16, sp, 1u, "dm{qd}")
        var dh = LLVMBuildShuffleVector(b, te.types, dm, dm, [for (lane in range(te.rv)); lane * 2], "")
        var mh = LLVMBuildShuffleVector(b, te.types, dm, dm, [for (lane in range(te.rv)); lane * 2 + 1], "")
        d4[qd] = LLVMBuildFPExt(b, LLVMBuildBitCast(b, dh, te.vnf16, ""), te.vnf32, "d4{qd}")
        m4[qd] = LLVMBuildFPExt(b, LLVMBuildBitCast(b, mh, te.vnf16, ""), te.vnf32, "m4{qd}")
    }
    for (i in range(tokCount)) {
        let tk = tokBase + i
        var bsPtr = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[tk], bi, "bsp{tk}")
        var bsv = LLVMBuildLoad2Aligned(b, te.types.t_int32, bsPtr, 4u, "bs{tk}")
        var asum = splat_f32(te, LLVMBuildSIToFP(b, bsv, te.types.t_float, ""), "as{tk}")
        var qp = LLVMBuildGEP2(b, te.types.t_float, te.xs[tk], bi, "qp{tk}")
        var q = LLVMBuildLoad2Aligned(b, te.types.t_float, qp, 4u, "q{tk}")
        var xsv = splat_f32(te, q, "qs{tk}")
        for (qd in range(rq)) {
            var isumf = LLVMBuildSIToFP(b, a[i * rq + qd], te.vnf32, "af{tk}")
            var mm = LLVMBuildFMul(b, m4[qd], asum, "")
            var s = fold_fma(te, d4[qd], isumf, mm, "s{tk}")
            f[i * rq + qd] = fold_fma(te, s, xsv, f[i * rq + qd], "f{tk}")
        }
    }
}

//! One 32-k block, q5032 form: emit_block_q51's nibble load with the qh bits OR-ed in register, re-centred to the signed
//! q - 16 levels, the signed lane-dot lattice (the iq4nl32 dots' sign trick), then emit_block_fold under the block's f16 d -
//! dot_q5032q8_scalar's op order, no activation sum
def private emit_block_q5032(var te : TileEmit; var bi : LLVMOpaqueValue?; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) {
    let b = te.builder
    var wlo, whi, ulo, uhi : LLVMOpaqueValue? [8]
    load_b5_codes(te, bi, wlo, whi)
    var sixteen = splat_i8w(te, 16)
    for (w in range(4 * te.rq)) {
        wlo[w] = LLVMBuildSub(b, wlo[w], sixteen, "wlo{w}")
        whi[w] = LLVMBuildSub(b, whi[w], sixteen, "whi{w}")
        ulo[w] = abs_w(te, wlo[w], "ulo{w}")
        uhi[w] = abs_w(te, whi[w], "uhi{w}")
    }
    var xv0, xv1 : LLVMOpaqueValue? [4]
    load_x_halves(te, bi, tokBase, tokCount, xv0, xv1)
    var a : LLVMOpaqueValue? [8]
    emit_block_dots(te, wlo, whi, ulo, uhi, xv0, xv1, tokCount, true, a)
    var d4 : LLVMOpaqueValue? [4]
    load_d16_rows(te, bi, d4)
    emit_block_fold(te, bi, d4, a, f, tokBase, tokCount)
}

// One K-quant lane-dot: acc += q · (dword-group `lane` of x, splatted). Quants are UNSIGNED
// (0..15/31/63) — they ARE the u8 side of vpdpbusd/maddubs, and fit s8 non-negatively for
// bssd/sdot, so no |w|/sign-apply/bias plane on any leg. maddubs pair-sums stay exact (2·63·127 < 32767).
def private kq_dot_lane(var te : TileEmit; var acc, qv, xv : LLVMOpaqueValue?; lane : int) : LLVMOpaqueValue? {
    if (te.dotKind == DOT_SDOT || te.dotKind == DOT_SMMLA) {
        return sdot_lane(te, acc, qv, xv, lane)
    }
    return kq_dot_mem(te, acc, qv, lane_splat(te, xv, lane))
}

// Activation dword BROADCAST FROM MEMORY at BYTE offset (x64 legs): the register-splat form
// costs a shuffle uop competing with pmaddubsw on FP1 (Zen2); vpbroadcastd m32 folds the
// splat into the load port instead — bit-identical results, only the port mix changes.
def private bcast_dword(var te : TileEmit; var xp, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var p = LLVMBuildGEP2(b, te.types.t_int8, xp, off, name)
    var s = LLVMBuildLoad2Aligned(b, te.types.t_int32, p, 1u, name)
    return LLVMBuildBitCast(b, splat_i32(te, s, name), te.vwi8, "")
}

// one K-quant lane-dot over a memory-broadcast activation dword (the non-maddubs x64 legs —
// vpdpbusd/bssd are already one dot uop per 32B; maddubs rides the i16 lattice below instead)
def private kq_dot_mem(var te : TileEmit; var acc, qv, xb : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    if (te.dotKind == DOT_MADDUBS) {
        var margs <- [qv, xb]
        var pairs = LLVMBuildCall2(b, te.madd_ty, te.madd_decl, margs, "pairs")
        var wargs <- [pairs, ones_i16(te)]
        var quads = LLVMBuildCall2(b, te.maddwd_ty, te.maddwd_decl, wargs, "quads")
        return LLVMBuildAdd(b, acc, quads, "dot")
    }
    var dargs <- [acc, qv, xb]
    return LLVMBuildCall2(b, te.dp_ty, te.dp_decl, dargs, "dot")
}

// One pmaddubsw into an i16 pair-sum chain (null head = first madd). UNSIGNED-quant pair-sums
// are bounded (k4 ±3810, k5 ±7874, k6 ±16002), so several 32B dots accumulate EXACTLY in i16
// before ONE pmaddwd widens — cuts the maddubs lattice from 3 uops/32B to ~2.1 (k4).
def private madd16_acc(var te : TileEmit; var chain, qv, xb : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var margs <- [qv, xb]
    var pairs = LLVMBuildCall2(b, te.madd_ty, te.madd_decl, margs, "pairs")
    if (chain == null) return pairs
    return LLVMBuildAdd(b, chain, pairs, "p16")
}

// widen an i16 chain into the i32 accumulator (pmaddwd against ones) — the chain flush
def private madd16_flush(var te : TileEmit; var acc, chain : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var wargs <- [chain, ones_i16(te)]
    var quads = LLVMBuildCall2(b, te.maddwd_ty, te.maddwd_decl, wargs, "quads")
    return LLVMBuildAdd(b, acc, quads, "a32")
}

//! the rows' sub-scales (k6/k3 int8, k4/k5 unsigned 6-bit) as an i16 pair splat (lanes 2r, 2r + 1 = row r): pmaddwd against a chain widens AND scales in one op
def private scale16_dup(var te : TileEmit; var off : LLVMOpaqueValue?; signed : bool; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var vri8 = LLVMVectorType(te.types.t_int8, uint(te.rv))
    var p = LLVMBuildGEP2(b, te.types.t_int8, te.sg, off, "")
    var s8 = LLVMBuildLoad2Aligned(b, vri8, p, 1u, "")
    var s16 = signed ? LLVMBuildSExt(b, s8, te.vni16, "") : LLVMBuildZExt(b, s8, te.vni16, "")
    let dup <- [for (i in range(2 * te.rv)); i / 2]
    return LLVMBuildShuffleVector(b, te.types, s16, s16, dup, name)
}

//! the chain flush with the sub-scale folded in - exact in i32 (|chain| <= 32004, |scale| <= 128, 16 flushes per superblock)
def private madd16_flush_scaled(var te : TileEmit; var acc, chain, s16 : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var wargs <- [chain, s16]
    var quads = LLVMBuildCall2(b, te.maddwd_ty, te.maddwd_decl, wargs, "squads")
    return LLVMBuildAdd(b, acc, quads, "a32s")
}

// one <rv x i8> row-byte load at BYTE offset, each byte splatted across its row's 4 lanes to
// vwi8 (constant shufflevector — the backend picks tbl/pshufb itself; no intrinsic needed)
def private load_row_bytes_x4(var te : TileEmit; var base, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    var vri8 = LLVMVectorType(te.types.t_int8, uint(te.rv))
    var p = LLVMBuildGEP2(te.builder, te.types.t_int8, base, off, name)
    var v = LLVMBuildLoad2Aligned(te.builder, vri8, p, 1u, name)
    let mask <- [for (i in range(te.width / 8)); i / 4]
    return LLVMBuildShuffleVector(te.builder, te.types, v, v, mask, name)
}

// one <rv x i16> binary16 load at BYTE offset off, widened to vnf32 (the kq scale planes are
// byte-addressed; fcvtl / vcvtph2ps lowering, same as load_scale_vec's sgF16 arm)
def private load_f16_vec_at(var te : TileEmit; var base, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var p = LLVMBuildGEP2(b, te.types.t_int8, base, off, name)
    var hv = LLVMBuildLoad2Aligned(b, te.vni16, p, 2u, name)
    return LLVMBuildFPExt(b, LLVMBuildBitCast(b, hv, te.vnf16, ""), te.vnf32, name)
}

// pairwise i32 fold of two bsum quads into one v4 of per-32 sums (even+odd shuffle + add —
// the backend lowers the pair to a single addp)
//! token `tk`'s sixteen per-16 activation sums of superblock `sbi` added, splat to the accumulator lanes: tq1's one bsum term a superblock
def private bsum16_splat(var te : TileEmit; tk : int; var sbi : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v16 = LLVMVectorType(te.types.t_int32, 16u)
    var p = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[tk], LLVMBuildShl(b, sbi, te.types->ConstI64(4ul), ""), "")
    var s = LLVMBuildLoad2Aligned(b, v16, p, 4u, "")
    var mod = LLVMGetGlobalParent(LLVMGetBasicBlockParent(LLVMGetInsertBlock(b)))
    var tys <- [v16]
    var decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.vector.reduce.add"), tys)
    var args <- [s]
    return splat_i32(te, LLVMBuildCall2(b, LLVMFunctionType(te.types.t_int32, tys), decl, args, ""), name)
}

def private pairwise_add_i32(var te : TileEmit; var av, bv : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let evens <- [for (i in range(te.rv)); 2 * i]
    let odds <- [for (i in range(te.rv)); 2 * i + 1]
    var e = LLVMBuildShuffleVector(b, te.types, av, bv, evens, "")
    var o = LLVMBuildShuffleVector(b, te.types, av, bv, odds, "")
    return LLVMBuildAdd(b, e, o, name)
}

// splat one lane of a v4i32 across the accumulator width (dup .4s[lane] after lowering)
def private splat_lane_i32(var te : TileEmit; var v : LLVMOpaqueValue?; lane : int; name : string) : LLVMOpaqueValue? {
    let mask <- [for (_i in range(te.rv)); lane]
    return LLVMBuildShuffleVector(te.builder, te.types, v, v, mask, name)
}

// or-in of a masked bit test as the nibble's 0x10: w |= (bytes & mask) != 0 ? 0x10 : 0
// (pcmpeqb+pand shape after lowering — the k5 high-bit deposit). NEON shifts bytes per lane, so the sdot
// lattice moves bit t (lo) / 4 + t (hi) straight onto bit 4: one ushl / ushr and one and
def private or_bit_x10(te : TileEmit; var w, bytes, maskv : LLVMOpaqueValue?; hi : bool; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    if (te.dotKind == DOT_SDOT) {
        let w8 = te.width / 8
        var shifts <- [for (i in range(w8)); LLVMConstInt(te.types.t_int8, uint64(hi ? i % 4 : 4 - i % 4), 0)]
        var shv = LLVMConstVector(array_data_ptr(shifts), uint(w8))
        var moved = hi ? LLVMBuildLShr(b, bytes, shv, "") : LLVMBuildShl(b, bytes, shv, "")
        return LLVMBuildOr(b, w, LLVMBuildAnd(b, moved, splat_i8w(te, 16), ""), name)
    }
    var hit = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntNE, LLVMBuildAnd(b, bytes, maskv, ""), LLVMConstNull(te.vwi8), "")
    var sel = LLVMBuildSelect(b, hit, splat_i8w(te, 16), LLVMConstNull(te.vwi8), name)
    return LLVMBuildOr(b, w, sel, name)
}

// One 256-weight SUPERBLOCK, K-quant grp<mr> form (te.kq set): weight vectors unpacked
// ONCE per (sub-block, dword-group) and dotted against every token — weight-stationary,
// bit-exact vs per-token GEMVs (tokCount=1). kq v2 folds integer sub-scales/bsums against Q8_K-form activations.
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#kq-subblock-planes")]
def private emit_block_kqv2(var te : TileEmit; var sbi : LLVMOpaqueValue?; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) { // nolint:STYLE037,STYLE038 — one register-coupled superblock loop nest; the k-quant decode arms share live values
    let b = te.builder
    let rq = te.rq
    let mr = te.interleave
    let w8 = te.width / 8
    let k6 = te.kq == 6
    let k3 = te.kq == 3
    let tq2 = te.kq == 22
    let tq1 = te.kq == 21
    let tern = tq2 || tq1
    let k2 = te.kq == 2 || tern
    let k63 = k6 || k3          // k3 rides k6's scale row and fold; only the quant compose and the offset differ
    let per16 = k63 || k2       // per-16 scale granularity: split lo/hi accumulators, unsummed bs0/bs1
    let wholeSub = te.kq == 4 || te.kq == 40 || k3 || k2   // the i16 chains run the whole sub-block before one widen (k5: 4 madds, k6: 2)
    let bsum_off = tern ? TQ2_ZERO : (k3 ? 4 : 32)
    let q40 = te.kq == 40
    let qsb = (te.kq == 4 || q40) ? 128 : (k3 ? 96 : (tq1 ? int(TQ1_QSB) : (k2 ? 64 : (te.kqBytes ? 256 : (te.kq == 5 ? 160 : 192)))))
    var wb = LLVMBuildMul(b, sbi, te.types->ConstI64(uint64(mr * qsb)), "wb")
    if (te.pf != 0 && tokBase == 0 && !te.kqBytes) {
        prefetch_block(te, wb, mr * qsb)
    }
    var sb = LLVMBuildMul(b, sbi, te.types->ConstI64(uint64(mr * (k63 ? 18 : (q40 ? 16 : (tq2 ? int(TQ2_SSB) : (tq1 ? int(TQ1_SSB) : 20)))))), "sb")
    var xb = LLVMBuildMul(b, sbi, te.types->ConstI64(0x100ul), "xb")
    var gb = LLVMBuildShl(b, sbi, te.types->ConstI64(3ul), "gb")
    var maskLoElems <- [for (i in range(w8)); LLVMConstInt(te.types.t_int8, uint64(1 << (i % 4)), 0)]
    var maskHiElems <- [for (i in range(w8)); LLVMConstInt(te.types.t_int8, uint64(16 << (i % 4)), 0)]
    var maskLo = LLVMConstVector(array_data_ptr(maskLoElems), uint(w8))
    var maskHi = LLVMConstVector(array_data_ptr(maskHiElems), uint(w8))
    // x64 dot kinds take the activation dword straight from memory (vpbroadcastd, see kq_dot_mem); NEON keeps chunk loads
    let memBcast = te.dotKind != DOT_SDOT && te.dotKind != DOT_SMMLA
    let madd16 = memBcast && te.dotKind == DOT_MADDUBS
    let fuseScale = madd16 && (k63 || te.kq == 5)   // the sub-scale rides the chain flush (pmaddwd): no i32 multiply, no a0/a1; k4 stays unfused - one flush per sub-block loses more than the fold saves
    var vri8 = LLVMVectorType(te.types.t_int8, uint(te.rv))
    // weight-side superblock scale rows: k4/k5 f16 d/dmin; k6/k3 f16 d only; q40 has none (per-32 d loads live below)
    var dv, mv : LLVMOpaqueValue? [2]
    if (!q40) {
        for (qd in range(rq)) {
            if (tern) {
                dv[qd] = load_f16_vec_at(te, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(2 * (qd * te.rv))), ""), "d{qd}")
            } elif (k63 || k2) {
                dv[qd] = load_f16_vec_at(te, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(16 * mr + 2 * (qd * te.rv))), ""), "d{qd}")
                if (k2) {
                    mv[qd] = load_f16_vec_at(te, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(18 * mr + 2 * (qd * te.rv))), ""), "dm{qd}")
                }
            } else {
                dv[qd] = load_f16_vec_at(te, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(2 * (qd * te.rv))), ""), "d{qd}")
                mv[qd] = load_f16_vec_at(te, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(2 * mr + 2 * (qd * te.rv))), ""), "dm{qd}")
            }
        }
    }
    var iacc, bacc : LLVMOpaqueValue? [8]
    var facc : LLVMOpaqueValue? [8]   // q40: float superblock accumulators (per-block d fold)
    for (i in range(tokCount * rq)) {
        iacc[i] = LLVMConstNull(te.vni32)
        bacc[i] = LLVMConstNull(te.vni32)
        facc[i] = LLVMConstNull(te.vnf32)
    }
    // vector bsums: sdot leg only (x64's vpbroadcastd makes scalars free; k6 needs bs0/bs1 unsummed)
    let vecBsums = !memBcast && !per16
    // mr>=8 fuses lo+hi into ONE acc (i32-exact — the fold adds them anyway); mr4 keeps split accs for ILP
    let fuseAcc = !memBcast && mr >= 8 && !per16
    var a32v8 : LLVMOpaqueValue? [8]   // [tok * 2 + blk / 4], lane blk % 4
    if (vecBsums) {
        var xb16 = LLVMBuildShl(b, sbi, te.types->ConstI64(4ul), "xb16")
        for (i in range(tokCount)) {
            let tk = tokBase + i
            var q : LLVMOpaqueValue? [4]
            for (q4 in range(4)) {
                var bp = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[tk], LLVMBuildAdd(b, xb16, te.types->ConstI64(uint64(q4 * 4)), ""), "bsp{tk}_{q4}")
                q[q4] = LLVMBuildLoad2Aligned(b, te.vni32, bp, 4u, "bsv{tk}_{q4}")
            }
            a32v8[i * 2] = pairwise_add_i32(te, q[0], q[1], "a32lo{tk}")
            a32v8[i * 2 + 1] = pairwise_add_i32(te, q[2], q[3], "a32hi{tk}")
        }
    }
    let sbChain = madd16 && tq1
    var p16lo, p16hi : LLVMOpaqueValue? [8]
    for (blk in range(8)) {
        var xoff0 = LLVMBuildAdd(b, xb, te.types->ConstI64(uint64(blk * 32)), "")
        var xoff1 = LLVMBuildAdd(b, xb, te.types->ConstI64(uint64(blk * 32 + 16)), "")
        var xv0, xv1 : LLVMOpaqueValue? [4]
        if (!memBcast) {
            for (i in range(tokCount)) {
                xv0[i] = load_v16i8(te, te.x[tokBase + i], xoff0, "x{tokBase + i}_{blk}lo")
                xv1[i] = load_v16i8(te, te.x[tokBase + i], xoff1, "x{tokBase + i}_{blk}hi")
            }
        }
        var a0 : LLVMOpaqueValue? [8]     // [token * rq + qd]; tokCount*rq <= 8 (nrsplit*vq rail)
        var a1 : LLVMOpaqueValue? [8]
        for (i in range(tokCount * rq)) {
            a0[i] = LLVMConstNull(te.vni32)
            a1[i] = LLVMConstNull(te.vni32)
        }
        // the maddubs i16 lattice (see madd16_acc): k4/k5 combine lo+hi in one chain; k6 keeps them apart (per-16 scales)
        for (i in range(sbChain && blk > 0 ? 0 : tokCount * rq)) {
            p16lo[i] = null
            p16hi[i] = null
        }
        var s16lo : LLVMOpaqueValue? [2]   // fuseScale: this sub-block's two sub-scales as i16 pair splats
        var s16hi : LLVMOpaqueValue? [2]
        if (fuseScale && k63) {
            for (qd in range(rq)) {
                s16lo[qd] = scale16_dup(te, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(2 * blk * mr + qd * te.rv)), ""), true, "s16{blk}_{qd}a")
                s16hi[qd] = scale16_dup(te, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64((2 * blk + 1) * mr + qd * te.rv)), ""), true, "s16{blk}_{qd}b")
            }
        } elif (fuseScale) {   // k5: one 6-bit scale per sub-block, one chain
            for (qd in range(rq)) {
                s16lo[qd] = scale16_dup(te, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(4 * mr + blk * mr + qd * te.rv)), ""), false, "s16{blk}_{qd}")
            }
        }
        for (j in range(4)) {
            for (qd in range(rq)) {
                // weight vectors unpacked ONCE, dotted against every token below (kqBytes panel loads verbatim instead)
                var noff = LLVMBuildAdd(b, wb, te.types->ConstI64(uint64((blk * 16 + j * 4) * mr + qd * w8)), "")
                var wlo, whi : LLVMOpaqueValue?
                if (k3) {
                    var q3l = load_vec(te, te.vwi8, te.wg, LLVMBuildAdd(b, wb, te.types->ConstI64(uint64((blk * 2) * 4 * mr + qd * w8)), ""), "q3l{blk}_{qd}")
                    var q3h = load_vec(te, te.vwi8, te.wg, LLVMBuildAdd(b, wb, te.types->ConstI64(uint64((blk * 2 + 1) * 4 * mr + qd * w8)), ""), "q3h{blk}_{qd}")
                    var h3 = load_vec(te, te.vwi8, te.wg, LLVMBuildAdd(b, wb, te.types->ConstI64(uint64((64 + blk * 4) * mr + qd * w8)), ""), "h3{blk}_{qd}")
                    var lo2 = crumb_at(te, q3l, 2 * j, "")
                    var hi2 = crumb_at(te, q3h, 2 * j, "")
                    var lob = k3_high_bit(te, h3, j)
                    var hib = k3_high_bit(te, h3, 4 + j)
                    wlo = LLVMBuildOr(b, lo2, lob, "wlo3{blk}_{j * rq + qd}")
                    whi = LLVMBuildOr(b, hi2, hib, "whi3{blk}_{j * rq + qd}")
                } elif (tq1) {
                    let ctl = tq1_dword_trit(blk * 8 + j)
                    let cth = tq1_dword_trit(blk * 8 + 4 + j)
                    var t1l = load_vec(te, te.vwi8, te.wg, LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(ctl.x * 4 * mr + qd * w8)), ""), "t1l{blk}_{j * rq + qd}")
                    var t1h = load_vec(te, te.vwi8, te.wg, LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(cth.x * 4 * mr + qd * w8)), ""), "t1h{blk}_{j * rq + qd}")
                    wlo = trit_at(te, t1l, ctl.y, "wlo1{blk}_{j * rq + qd}")
                    whi = trit_at(te, t1h, cth.y, "whi1{blk}_{j * rq + qd}")
                } elif (k2) {
                    // k2: qs column (blk/4)*8 + j (lo 16) / + 4 (hi 16), 2-bit lane at shift 2*(blk%4) - k3's walk minus the hmask
                    let c0 = (blk / 4) * 8 + j
                    let sh = (blk % 4) * 2
                    var q2l = load_vec(te, te.vwi8, te.wg, LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(c0 * 4 * mr + qd * w8)), ""), "q2l{blk}_{j * rq + qd}")
                    var q2h = load_vec(te, te.vwi8, te.wg, LLVMBuildAdd(b, wb, te.types->ConstI64(uint64((c0 + 4) * 4 * mr + qd * w8)), ""), "q2h{blk}_{j * rq + qd}")
                    wlo = crumb_at(te, q2l, sh, "wlo2{blk}_{j * rq + qd}")
                    whi = crumb_at(te, q2h, sh, "whi2{blk}_{j * rq + qd}")
                } elif (te.kqBytes) {
                    var hoff2 = LLVMBuildAdd(b, noff, te.types->ConstI64(uint64(128 * mr)), "")
                    wlo = load_vec(te, te.vwi8, te.wg, noff, "wlo{blk}_{j * rq + qd}")
                    whi = load_vec(te, te.vwi8, te.wg, hoff2, "whi{blk}_{j * rq + qd}")
                } else {
                    var nib = nibbles(te, load_vec(te, te.vwi8, te.wg, noff, "nv{blk}_{j * rq + qd}"), "wlo{blk}_{j * rq + qd}", "whi{blk}_{j * rq + qd}")
                    wlo = nib.lo
                    whi = nib.hi
                }
                if (te.kq == 5 && !te.kqBytes) {
                    var hoff = LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(128 * mr + (blk * 4 + j) * mr + qd * te.rv)), "")
                    var hb = load_row_bytes_x4(te, te.wg, hoff, "qh{blk}_{j * rq + qd}")
                    wlo = or_bit_x10(te, wlo, hb, maskLo, false, "wlo5{blk}_{j * rq + qd}")
                    whi = or_bit_x10(te, whi, hb, maskHi, true, "whi5{blk}_{j * rq + qd}")
                } elif (k6 && !te.kqBytes) {
                    let hbase = 128 * mr + blk * 2 * 4 * mr
                    var hloOff = LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(hbase + qd * w8)), "")
                    var hhiOff = LLVMBuildAdd(b, wb, te.types->ConstI64(uint64(hbase + 4 * mr + qd * w8)), "")
                    var qhlo = load_vec(te, te.vwi8, te.wg, hloOff, "qhl{blk}_{qd}")
                    var qhhi = load_vec(te, te.vwi8, te.wg, hhiOff, "qhh{blk}_{qd}")
                    var dlo = LLVMBuildAnd(b, LLVMBuildLShr(b, qhlo, splat_i8w(te, 2 * j), ""), splat_i8w(te, 3), "")
                    var dhi = LLVMBuildAnd(b, LLVMBuildLShr(b, qhhi, splat_i8w(te, 2 * j), ""), splat_i8w(te, 3), "")
                    wlo = LLVMBuildOr(b, wlo, LLVMBuildShl(b, dlo, splat_i8w(te, 4), ""), "wlo6{blk}_{j * rq + qd}")
                    whi = LLVMBuildOr(b, whi, LLVMBuildShl(b, dhi, splat_i8w(te, 4), ""), "whi6{blk}_{j * rq + qd}")
                }
                if (memBcast) {
                    var doff0 = LLVMBuildAdd(b, xb, te.types->ConstI64(uint64(blk * 32 + j * 4)), "")
                    var doff1 = LLVMBuildAdd(b, xb, te.types->ConstI64(uint64(blk * 32 + 16 + j * 4)), "")
                    for (i in range(tokCount)) {
                        var xlo = bcast_dword(te, te.x[tokBase + i], doff0, "xd{tokBase + i}_{blk}_{j}a")
                        var xhi = bcast_dword(te, te.x[tokBase + i], doff1, "xd{tokBase + i}_{blk}_{j}b")
                        if (madd16) {
                            let k = i * rq + qd
                            if (per16) {
                                p16lo[k] = madd16_acc(te, p16lo[k], wlo, xlo)
                                p16hi[k] = madd16_acc(te, p16hi[k], whi, xhi)
                            } else {
                                p16lo[k] = madd16_acc(te, madd16_acc(te, p16lo[k], wlo, xlo), whi, xhi)
                            }
                        } else {
                            a0[i * rq + qd] = kq_dot_mem(te, a0[i * rq + qd], wlo, xlo)
                            a1[i * rq + qd] = kq_dot_mem(te, a1[i * rq + qd], whi, xhi)
                        }
                    }
                } else {
                    for (i in range(tokCount)) {
                        if (fuseAcc) {
                            a0[i * rq + qd] = kq_dot_lane(te, kq_dot_lane(te, a0[i * rq + qd], wlo, xv0[i], j), whi, xv1[i], j)
                        } else {
                            a0[i * rq + qd] = kq_dot_lane(te, a0[i * rq + qd], wlo, xv0[i], j)
                            a1[i * rq + qd] = kq_dot_lane(te, a1[i * rq + qd], whi, xv1[i], j)
                        }
                    }
                }
            }
            // i16 chain flushes at the format's overflow bound: k5 after 4 madds, k6 after 2 (2 x 16002); wholeSub formats run the sub-block
            if (madd16 && (j == 1 || j == 3) && !wholeSub) {
                for (k in range(tokCount * rq)) {
                    if (fuseScale) {
                        iacc[k] = madd16_flush_scaled(te, iacc[k], p16lo[k], s16lo[k % rq])
                        if (per16) {
                            iacc[k] = madd16_flush_scaled(te, iacc[k], p16hi[k], s16hi[k % rq])
                            p16hi[k] = null
                        }
                    } else {
                        a0[k] = madd16_flush(te, a0[k], p16lo[k])
                        if (per16) {
                            a1[k] = madd16_flush(te, a1[k], p16hi[k])
                            p16hi[k] = null
                        }
                    }
                    p16lo[k] = null
                }
            }
        }
        if (madd16 && wholeSub && (!sbChain || blk == 7)) {
            for (k in range(tokCount * rq)) {
                if (fuseScale) {
                    iacc[k] = madd16_flush_scaled(te, iacc[k], p16lo[k], s16lo[k % rq])
                    if (per16) {
                        iacc[k] = madd16_flush_scaled(te, iacc[k], p16hi[k], s16hi[k % rq])
                        p16hi[k] = null
                    }
                } else {
                    a0[k] = madd16_flush(te, a0[k], p16lo[k])
                    if (per16) {
                        a1[k] = madd16_flush(te, a1[k], p16hi[k])
                        p16hi[k] = null
                    }
                }
                p16lo[k] = null
            }
        }
        // the integer fold — no float ops per block, except q40 (its per-32 f16 d admits no cross-block integer fold)
        var scv, mnv : LLVMOpaqueValue? [2]
        var mnlo : LLVMOpaqueValue? [2]   // k2: the two groups' min nibbles (scv/mnv carry their sc nibbles)
        var mnhi, dvb : LLVMOpaqueValue? [2]
        for (qd in range(rq)) {
            if (q40) {
                dvb[qd] = load_f16_vec_at(te, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(blk * 2 * mr + 2 * (qd * te.rv))), ""), "d{blk}_{qd}")
            } elif (k63) {
                var sc0p = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(2 * blk * mr + qd * te.rv)), ""), "scp{blk}_{qd}a")
                var sc1p = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64((2 * blk + 1) * mr + qd * te.rv)), ""), "scp{blk}_{qd}b")
                scv[qd] = LLVMBuildSExt(b, LLVMBuildLoad2Aligned(b, vri8, sc0p, 1u, ""), te.vni32, "sc{blk}_{qd}a")
                mnv[qd] = LLVMBuildSExt(b, LLVMBuildLoad2Aligned(b, vri8, sc1p, 1u, ""), te.vni32, "sc{blk}_{qd}b")
            } elif (tern) {
                scv[qd] = splat_i32n(te, TQ2_K2_PAIR & 15)
                mnv[qd] = scv[qd]
                mnlo[qd] = splat_i32n(te, TQ2_K2_PAIR >> 4)
                mnhi[qd] = mnlo[qd]
            } elif (k2) {
                // per-16 nibble pairs: byte 2blk = the lo group's sc|mn<<4, byte 2blk+1 = the hi group's
                var b0p = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(2 * blk * mr + qd * te.rv)), ""), "k2p{blk}_{qd}a")
                var b1p = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64((2 * blk + 1) * mr + qd * te.rv)), ""), "k2p{blk}_{qd}b")
                var z0 = LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, vri8, b0p, 1u, ""), te.vni32, "k2z{blk}_{qd}a")
                var z1 = LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, vri8, b1p, 1u, ""), te.vni32, "k2z{blk}_{qd}b")
                scv[qd] = LLVMBuildAnd(b, z0, splat_i32n(te, 15), "sc2{blk}_{qd}a")
                mnv[qd] = LLVMBuildAnd(b, z1, splat_i32n(te, 15), "sc2{blk}_{qd}b")
                mnlo[qd] = LLVMBuildLShr(b, z0, splat_i32n(te, 4), "mn2{blk}_{qd}a")
                mnhi[qd] = LLVMBuildLShr(b, z1, splat_i32n(te, 4), "mn2{blk}_{qd}b")
            } else {
                var scp = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(4 * mr + blk * mr + qd * te.rv)), ""), "scp{blk}_{qd}")
                scv[qd] = LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, vri8, scp, 1u, ""), te.vni32, "sc{blk}_{qd}")
                if (!vecBsums) {   // mins feed the inline bacc fold; the vector-bsum leg folds them in the epilogue instead
                    var mnp = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(12 * mr + blk * mr + qd * te.rv)), ""), "mnp{blk}_{qd}")
                    mnv[qd] = LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, vri8, mnp, 1u, ""), te.vni32, "mn{blk}_{qd}")
                }
            }
        }
        var bIdx = LLVMBuildAdd(b, gb, te.types->ConstI64(uint64(blk)), "b{blk}")
        var bi2 = LLVMBuildShl(b, bIdx, te.types->ConstI64(1ul), "")
        var bi2b = LLVMBuildAdd(b, bi2, te.types->ConstI64(1ul), "")
        for (i in range(tokCount)) {
            let tk = tokBase + i
            var bs0, bs1, a32v : LLVMOpaqueValue?
            if (vecBsums) {
                a32v = splat_lane_i32(te, a32v8[i * 2 + blk / 4], blk % 4, "a32v{tk}_{blk}")
            } else {
                var bp0 = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[tk], bi2, "bp{tk}_{blk}a")
                bs0 = LLVMBuildLoad2Aligned(b, te.types.t_int32, bp0, 4u, "bs{tk}_{blk}a")
                var bp1 = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[tk], bi2b, "bp{tk}_{blk}b")
                bs1 = LLVMBuildLoad2Aligned(b, te.types.t_int32, bp1, 4u, "bs{tk}_{blk}b")
                if (!per16) {
                    a32v = splat_i32(te, LLVMBuildAdd(b, bs0, bs1, "a32{tk}_{blk}"), "a32v{tk}_{blk}")
                }
            }
            if (q40) {
                for (qd in range(rq)) {
                    var acc = fuseAcc ? a0[i * rq + qd] : LLVMBuildAdd(b, a0[i * rq + qd], a1[i * rq + qd], "acc{tk}_{blk}_{qd}")
                    var isub = LLVMBuildSub(b, acc, LLVMBuildMul(b, a32v, splat_i32n(te, 8), ""), "is{tk}_{blk}_{qd}")
                    facc[i * rq + qd] = fold_fma(te, LLVMBuildSIToFP(b, isub, te.vnf32, ""), dvb[qd], facc[i * rq + qd], "fa{tk}_{blk}_{qd}")
                }
            } elif (k63) {
                var bs0v = splat_i32(te, bs0, "bs0v{tk}_{blk}")
                var bs1v = splat_i32(te, bs1, "bs1v{tk}_{blk}")
                for (qd in range(rq)) {
                    if (!fuseScale) {   // the fused flushes already scaled the dots into iacc
                        var ia = LLVMBuildAdd(b, LLVMBuildMul(b, scv[qd], a0[i * rq + qd], ""), LLVMBuildMul(b, mnv[qd], a1[i * rq + qd], ""), "ia6{tk}_{blk}_{qd}")
                        iacc[i * rq + qd] = LLVMBuildAdd(b, iacc[i * rq + qd], ia, "ia{tk}_{blk}_{qd}")
                    }
                    var ba = LLVMBuildAdd(b, LLVMBuildMul(b, scv[qd], bs0v, ""), LLVMBuildMul(b, mnv[qd], bs1v, ""), "ba6{tk}_{blk}_{qd}")
                    bacc[i * rq + qd] = LLVMBuildAdd(b, bacc[i * rq + qd], ba, "ba{tk}_{blk}_{qd}")
                }
            } elif (tq1) {
                for (qd in range(rq)) {
                    if (!sbChain || blk == 7) {
                        iacc[i * rq + qd] = LLVMBuildAdd(b, iacc[i * rq + qd], LLVMBuildAdd(b, a0[i * rq + qd], a1[i * rq + qd], ""), "ia{tk}_{blk}_{qd}t1")
                    }
                }
            } elif (k2) {
                // ia = sc_lo*dot_lo + sc_hi*dot_hi; ba = mn_lo*bs0 + mn_hi*bs1 - the k4/k5 epilogue folds bacc on dmin
                var bs0v = splat_i32(te, bs0, "bs0v{tk}_{blk}")
                var bs1v = splat_i32(te, bs1, "bs1v{tk}_{blk}")
                for (qd in range(rq)) {
                    var ia = LLVMBuildAdd(b, LLVMBuildMul(b, scv[qd], a0[i * rq + qd], ""), LLVMBuildMul(b, mnv[qd], a1[i * rq + qd], ""), "ia2{tk}_{blk}_{qd}")
                    var ba = LLVMBuildAdd(b, LLVMBuildMul(b, mnlo[qd], bs0v, ""), LLVMBuildMul(b, mnhi[qd], bs1v, ""), "ba2{tk}_{blk}_{qd}")
                    iacc[i * rq + qd] = LLVMBuildAdd(b, iacc[i * rq + qd], ia, "ia{tk}_{blk}_{qd}k2")
                    bacc[i * rq + qd] = LLVMBuildAdd(b, bacc[i * rq + qd], ba, "ba{tk}_{blk}_{qd}k2")
                }
            } else {
                for (qd in range(rq)) {
                    if (!fuseScale) {   // the fused flushes already scaled the dots into iacc
                        var acc = fuseAcc ? a0[i * rq + qd] : LLVMBuildAdd(b, a0[i * rq + qd], a1[i * rq + qd], "acc{tk}_{blk}_{qd}")
                        iacc[i * rq + qd] = LLVMBuildAdd(b, iacc[i * rq + qd], LLVMBuildMul(b, scv[qd], acc, ""), "ia{tk}_{blk}_{qd}")
                    }
                    if (!vecBsums) {
                        bacc[i * rq + qd] = LLVMBuildAdd(b, bacc[i * rq + qd], LLVMBuildMul(b, mnv[qd], a32v, ""), "ba{tk}_{blk}_{qd}")
                    }
                }
            }
        }
    }
    // epilogue min-bias fold (k4/k5 vector-bsum leg): bit-exact i32, keeps bacc out of the block loop's register set
    if (vecBsums && !q40) {
        for (blk in range(8)) {
            for (qd in range(rq)) {
                var mnp = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(12 * mr + blk * mr + qd * te.rv)), ""), "emnp{blk}_{qd}")
                var mnq = LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, vri8, mnp, 1u, ""), te.vni32, "emn{blk}_{qd}")
                for (i in range(tokCount)) {
                    var a32v = splat_lane_i32(te, a32v8[i * 2 + blk / 4], blk % 4, "ea32{tokBase + i}_{blk}")
                    bacc[i * rq + qd] = LLVMBuildAdd(b, bacc[i * rq + qd], LLVMBuildMul(b, mnq, a32v, ""), "eba{tokBase + i}_{blk}_{qd}")
                }
            }
        }
    }
    // superblock fold: k4/k5 iacc·d8 − bacc·dmin·d8; k6/k3 (iacc−off·bacc)·d·d8 exact int32 (off 32 / 4); q40 facc·d8
    for (i in range(tokCount)) {
        let tk = tokBase + i
        var qp = LLVMBuildGEP2(b, te.types.t_float, te.xs[tk], sbi, "qp{tk}")
        var d8 = LLVMBuildLoad2Aligned(b, te.types.t_float, qp, 4u, "d8{tk}")
        var d8v = splat_f32(te, d8, "d8v{tk}")
        var bt = tq1 ? bsum16_splat(te, tk, sbi, "bt{tk}") : null
        for (qd in range(rq)) {
            if (q40) {
                f[i * rq + qd] = fold_fma(te, facc[i * rq + qd], d8v, f[i * rq + qd], "f{tk}_{qd}s")
                continue
            }
            var ds = LLVMBuildFMul(b, dv[qd], d8v, "ds{tk}_{qd}")
            if (k63 || tern) {
                var isub = LLVMBuildSub(b, iacc[i * rq + qd], tq1 ? bt : LLVMBuildMul(b, bacc[i * rq + qd], splat_i32n(te, bsum_off), ""), "is{tk}_{qd}")
                f[i * rq + qd] = fold_fma(te, LLVMBuildSIToFP(b, isub, te.vnf32, ""), ds, f[i * rq + qd], "f{tk}_{qd}s")
            } else {
                var ms = LLVMBuildFNeg(b, LLVMBuildFMul(b, mv[qd], d8v, ""), "ms{tk}_{qd}")
                f[i * rq + qd] = fold_fma(te, LLVMBuildSIToFP(b, iacc[i * rq + qd], te.vnf32, ""), ds, f[i * rq + qd], "f{tk}_{qd}s")
                f[i * rq + qd] = fold_fma(te, LLVMBuildSIToFP(b, bacc[i * rq + qd], te.vnf32, ""), ms, f[i * rq + qd], "f{tk}_{qd}m")
            }
        }
    }
}

// The five grid formats' per-dword decode - the raw grid word of the row whose packed grp region
// starts at byte `base`, for block `blk`, sign group `l`, half `h`; loads shared across (blk, l, h) fold in LLVM's CSE.
def private wg_byte(var te : TileEmit; var base : LLVMOpaqueValue?; off : int) : LLVMOpaqueValue? {
    var p = LLVMBuildGEP2(te.builder, te.types.t_int8, te.wg, LLVMBuildAdd(te.builder, base, te.types->ConstI64(uint64(off)), ""), "")
    return LLVMBuildZExt(te.builder, LLVMBuildLoad2Aligned(te.builder, te.types.t_int8, p, 1u, ""), te.types.t_int32, "")
}

def private wg_i32(var te : TileEmit; var base : LLVMOpaqueValue?; off : int) : LLVMOpaqueValue? {
    var p = LLVMBuildGEP2(te.builder, te.types.t_int8, te.wg, LLVMBuildAdd(te.builder, base, te.types->ConstI64(uint64(off)), ""), "")
    return LLVMBuildLoad2Aligned(te.builder, te.types.t_int32, p, 4u, "")
}

//! a packed-plane byte position to its grp<mr> column offset (4-byte columns, mr rows each)
def private wg_col(mr, pos : int) : int => (pos / 4) * mr * 4 + pos % 4

//! the byte at packed position `pos`, read as one dword load of its column with the byte split off in
//! registers - the four positions of a column share the load through CSE
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#grid-decode-forms")]
def private wg_col_byte(var te : TileEmit; var base : LLVMOpaqueValue?; pos : int) : LLVMOpaqueValue? {
    if (te.gridRows) return wg_byte(te, base, wg_col(te.interleave, pos))
    let b = te.builder
    var col = wg_i32(te, base, (pos / 4) * te.interleave * 4)
    let sh = 8 * (pos % 4)
    var v = sh == 0 ? col : LLVMBuildLShr(b, col, LLVMConstInt(te.types.t_int32, uint64(sh), 0), "")
    return sh == 24 ? v : LLVMBuildAnd(b, v, LLVMConstInt(te.types.t_int32, 255ul, 0), "")
}

//! grid[gidx] - a raw magnitude word; the block emitter applies the signs per vector
def private grid_word(var te : TileEmit; var gidx : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    var gp = LLVMBuildGEP2(te.builder, te.types.t_int32, te.gridGlobal, gidx, "")
    return LLVMBuildLoad2Aligned(te.builder, te.types.t_int32, gp, 4u, "")
}

//! the u64 grid's word pair at even index `idx2`: one 8-byte load, half `h` split off in registers
//! (the h = 0 and h = 1 decodes share the load through CSE)
def private grid_pair_half(var te : TileEmit; var idx2 : LLVMOpaqueValue?; h : int) : LLVMOpaqueValue? {
    let b = te.builder
    var g64 = grid_pair_i64(te, idx2)
    return LLVMBuildTrunc(b, h == 0 ? g64 : LLVMBuildLShr(b, g64, LLVMConstInt(te.types.t_int64, 32ul, 0), ""), te.types.t_int32, "")
}

//! the u64 grid's word pair at even index `idx2` as one i64 - a row's 8 weights in one load
def private grid_pair_i64(var te : TileEmit; var idx2 : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var gp = LLVMBuildGEP2(b, te.types.t_int64, te.gridGlobal, LLVMBuildLShr(b, idx2, LLVMConstInt(te.types.t_int32, 1ul, 0), ""), "")
    return LLVMBuildLoad2Aligned(b, te.types.t_int64, gp, 4u, "")
}

//! iq3s: 8-bit qs byte + the block's qh bit = the 9-bit grid index
def private decode_iq3s_dword(var te : TileEmit; var base : LLVMOpaqueValue?; blk, l, h : int) : LLVMOpaqueValue? {
    let b = te.builder
    let mr = te.interleave
    var qh = wg_byte(te, base, wg_col(mr, 64 + blk))
    var qv = wg_byte(te, base, wg_col(mr, blk * 8 + 2 * l + h))
    var hb = LLVMBuildAnd(b, LLVMBuildShl(b, qh, LLVMConstInt(te.types.t_int32, uint64(8 - h - 2 * l), 0), ""), LLVMConstInt(te.types.t_int32, 256ul, 0), "")
    return grid_word(te, LLVMBuildOr(b, qv, hb, ""))
}

//! iq3xxs: an 8-bit index into the halved grid, read through its column dword
def private decode_iq3xxs_dword(var te : TileEmit; var base : LLVMOpaqueValue?; blk, l, h : int) : LLVMOpaqueValue? =>
    grid_word(te, wg_col_byte(te, base, blk * 8 + 2 * l + h))

//! iq2xs: row `base`'s u16 word for (blk, l) - low 9 bits the grid index, the top 7 the ksigns code,
//! read as its two column bytes
def private iq2xs_word16(var te : TileEmit; var base : LLVMOpaqueValue?; blk, l : int) : LLVMOpaqueValue? {
    let b = te.builder
    let lp = (blk * 4 + l) * 2
    var qlo = wg_col_byte(te, base, lp)
    var qhi = wg_col_byte(te, base, lp + 1)
    return LLVMBuildOr(b, qlo, LLVMBuildShl(b, qhi, LLVMConstInt(te.types.t_int32, 8ul, 0), ""), "")
}

//! iq1m's f16 d bits, i32, off its four scale words' top nibbles (`iq1m_d_bits`)
def private grid1_m_d_bits(var te : TileEmit; words : LLVMOpaqueValue? [4]) : LLVMOpaqueValue? {
    let b = te.builder
    var bits = te.types->ConstI32(0ul)
    for (w in range(4)) {
        var top = LLVMBuildAnd(b, words[w], te.types->ConstI32(0xF000ul), "")
        var placed = w == 3 ? top : LLVMBuildLShr(b, top, te.types->ConstI32(uint64(12 - 4 * w)), "")
        bits = LLVMBuildOr(b, bits, placed, "")
    }
    return bits
}

//! the iq2 formats' doubled index into the u64 grid's word pairs for row `base`, (blk, l): iq2s the qs byte
//! under the qh 0x300 window, iq2xs the u16 word's low 9 bits, iq2xxs block b's grid byte (column 2b)
def private iq2_idx2(var te : TileEmit; var base : LLVMOpaqueValue?; blk, l : int) : LLVMOpaqueValue? {
    let b = te.builder
    var idx : LLVMOpaqueValue?
    if (te.kq == 23) {
        let mr = te.interleave
        var qh = wg_byte(te, base, wg_col(mr, 64 + blk))
        var hb = LLVMBuildAnd(b, LLVMBuildShl(b, qh, LLVMConstInt(te.types.t_int32, uint64(8 - 2 * l), 0), ""), LLVMConstInt(te.types.t_int32, 0x300ul, 0), "")
        idx = LLVMBuildOr(b, wg_byte(te, base, wg_col(mr, blk * 4 + l)), hb, "")
    } elif (te.kq == 24) {
        idx = LLVMBuildAnd(b, iq2xs_word16(te, base, blk, l), LLVMConstInt(te.types.t_int32, 511ul, 0), "")
    } else {
        idx = wg_byte(te, base, 2 * blk * te.interleave * 4 + l)
    }
    return LLVMBuildShl(b, idx, LLVMConstInt(te.types.t_int32, 1ul, 0), "")
}

//! row `base`'s 7-bit ksigns code for (blk, l) - iq2xs the u16 word's top bits, iq2xxs/iq3xxs the aux32's 7-bit fields
def private kq_row_sign_code(var te : TileEmit; var base : LLVMOpaqueValue?; blk, l : int) : LLVMOpaqueValue? {
    let b = te.builder
    if (te.kq == 24) return LLVMBuildLShr(b, iq2xs_word16(te, base, blk, l), LLVMConstInt(te.types.t_int32, 9ul, 0), "")
    var aux = wg_i32(te, base, (te.kq == 34 ? 16 + blk : 2 * blk + 1) * te.interleave * 4)
    var sh = l == 0 ? aux : LLVMBuildLShr(b, aux, LLVMConstInt(te.types.t_int32, uint64(7 * l), 0), "")
    return LLVMBuildAnd(b, sh, LLVMConstInt(te.types.t_int32, 127ul, 0), "")
}

//! the eight +-1 bytes of a ksigns code: one table row (bit k of the expanded byte set = lane k negative)
def private sign_pm1_row(var te : TileEmit; var code : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var gp = LLVMBuildGEP2(b, te.types.t_int64, te.sign_code_pm1_g, code, "")
    return LLVMBuildBitCast(b, LLVMBuildLoad2Aligned(b, te.types.t_int64, gp, 8u, ""), LLVMVectorType(te.types.t_int8, 8u), "")
}

//! rows r0.. of a row group's +-1 sign bytes off the plane's sign column (iq3s/iq2s): byte r*4 + l
//! broadcast over the row's 8 lanes, bit k selects lane k, the mask | 1
def private sign_col_pm1(var te : TileEmit; var col : LLVMOpaqueValue?; r0, l : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let w8 = te.width / 8
    let idx <- [for (i in range(w8)); (r0 + i / 8) * 4 + l]
    var bytes = LLVMBuildShuffleVector(b, te.types, col, col, idx, "sgp")
    var bits <- [for (i in range(w8)); LLVMConstInt(te.types.t_int8, uint64(1 << (i % 8)), 0)]
    var bitsv = LLVMConstVector(array_data_ptr(bits), uint(w8))
    var m = LLVMBuildSExt(b, LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, LLVMBuildAnd(b, bytes, bitsv, ""), bitsv, ""), te.vwi8, "sgpm")
    return LLVMBuildOr(b, m, splat_i8w(te, 1), name)
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#grid-decode-forms")]
def private grid_rows_path(te : TileEmit) : bool {
    if (te.vbmi) return true
    if (te.dotKind == DOT_SDOT) return te.rv == 4
    if (te.dotKind != DOT_MADDUBS && te.dotKind != DOT_VPDPBUSD && te.dotKind != DOT_VPDPBSSD) return false
    let tiers = x64_tiers(te.target_features)
    return tiers.avx512vnni && (te.kq == 25 || (tiers.amx && te.kq == 34))
}

//! the row-pair decode's sign table: the 128 ksigns codes with the code's parity as the 8th bit
//! (ksigns[i] == i | parity(i) << 7), each as its eight +-1 bytes
def private sign_pm1_emit_globals(var te : TileEmit; mod : LLVMOpaqueModule?) {
    if (!grid_rows_path(te)) return     // only the row-group grid decode reads it
    te.sign_code_pm1_g = LLVMGetNamedGlobal(mod, "dasllama.sign.code_pm1")
    if (te.sign_code_pm1_g != null) return
    var codes <- [for (k in ksigns_iq2xs()); LLVMConstInt(te.types.t_int64, pm1_of(int(k)), 0)]
    te.sign_code_pm1_g = const_table_global(mod, "dasllama.sign.code_pm1", te.types.t_int64, codes)
}

//! block `blk`'s sign bytes for rows qd*rv.., byte (r, l) at r*4 + l - the plane's own column for
//! iq3s/iq2s, synthesized from the 7-bit ksigns codes for the other three (the 8th bit is the
//! code's parity, ksigns[i] == i | parity(i) << 7); one masked negate per weight vector applies them
def private kq_sign_bytes(var te : TileEmit; var wbP : LLVMOpaqueValue?; blk, qd : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let mr = te.interleave
    let w8 = te.width / 8
    let colBytes = uint64(mr * 4)
    if (te.kq == 33 || te.kq == 23) {   // the plane carries the sign bytes
        let col = (te.kq == 33 ? 18 : 8) + blk
        return load_vec(te, te.vwi8, te.wg, LLVMBuildAdd(b, wbP, te.types->ConstI64(uint64(col) * colBytes + uint64(qd * w8)), ""), name)
    }
    var codesCol : LLVMOpaqueValue? [2]   // iq2xs: columns 2blk (l = 0, 1) and 2blk+1 (l = 2, 3) of u16 words; else one aux32 column
    if (te.kq == 24) {
        for (c in range(2)) {
            codesCol[c] = load_vec(te, te.vni32, te.wg, LLVMBuildAdd(b, wbP, te.types->ConstI64(uint64(2 * blk + c) * colBytes + uint64(qd * w8)), ""), "sgw{blk}_{c}")
        }
    } else {
        let col = te.kq == 34 ? 16 + blk : 2 * blk + 1
        codesCol[0] = load_vec(te, te.vni32, te.wg, LLVMBuildAdd(b, wbP, te.types->ConstI64(uint64(col) * colBytes + uint64(qd * w8)), ""), "sga{blk}")
    }
    var bytes = LLVMConstNull(te.vni32)
    for (l in range(4)) {
        var code : LLVMOpaqueValue?
        if (te.kq == 24) {
            var word = l % 2 == 0 ? LLVMBuildAnd(b, codesCol[l / 2], splat_i32n(te, 65535), "") : LLVMBuildLShr(b, codesCol[l / 2], splat_i32n(te, 16), "")
            code = LLVMBuildLShr(b, word, splat_i32n(te, 9), "")
        } else {
            code = LLVMBuildAnd(b, l == 0 ? codesCol[0] : LLVMBuildLShr(b, codesCol[0], splat_i32n(te, 7 * l), ""), splat_i32n(te, 127), "")
        }
        var par = LLVMBuildXor(b, code, LLVMBuildLShr(b, code, splat_i32n(te, 4), ""), "")
        par = LLVMBuildXor(b, par, LLVMBuildLShr(b, par, splat_i32n(te, 2), ""), "")
        par = LLVMBuildXor(b, par, LLVMBuildLShr(b, par, splat_i32n(te, 1), ""), "")
        var sb = LLVMBuildOr(b, code, LLVMBuildShl(b, LLVMBuildAnd(b, par, splat_i32n(te, 1), ""), splat_i32n(te, 7), ""), "")
        bytes = LLVMBuildOr(b, bytes, l == 0 ? sb : LLVMBuildShl(b, sb, splat_i32n(te, 8 * l), ""), "")
    }
    return LLVMBuildBitCast(b, bytes, te.vwi8, name)
}

//! one masked negate per weight vector: byte (r, k) of the mask is 0xFF when bit (h*4 + k) of row r's
//! sign byte for group `l` is set - a constant shuffle broadcasts each row's byte to its four lanes
def private apply_sign_col(var te : TileEmit; var w, col : LLVMOpaqueValue?; l, h : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let w8 = te.width / 8
    let idx <- [for (i in range(w8)); (i / 4) * 4 + l]
    var bytes = LLVMBuildShuffleVector(b, te.types, col, col, idx, "sgb")
    var bits : array<LLVMOpaqueValue?>
    bits |> reserve(w8)
    for (i in range(w8)) {
        bits |> push(LLVMConstInt(te.types.t_int8, uint64(1 << (h * 4 + i % 4)), 0))
    }
    var bitsv = LLVMConstVector(array_data_ptr(bits), uint(w8))
    var m = LLVMBuildSExt(b, LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, LLVMBuildAnd(b, bytes, bitsv, ""), bitsv, ""), te.vwi8, "sgm")
    return LLVMBuildSub(b, LLVMBuildXor(b, w, m, ""), m, name)
}

def private decode_kq_dword(var te : TileEmit; var base : LLVMOpaqueValue?; blk, l, h : int) : LLVMOpaqueValue? {
    if (te.kq == 33) return decode_iq3s_dword(te, base, blk, l, h)
    if (te.kq == 34) return decode_iq3xxs_dword(te, base, blk, l, h)
    return grid_pair_half(te, iq2_idx2(te, base, blk, l), h)
}

//! byte offset of the (blk, l, h) dword group in the panel: two 32-group halves, mr dwords per group
def private panel_group_off(mr, blk, l, h : int) : int {
    let e = l * 8 + h * 4
    return (e < 16 ? 0 : 128 * mr) + (blk * 4 + (e % 16) / 4) * mr * 4
}

// gemv, gather="panel": superblock `sbi` off the PACKED grp planes into the alloca panel - one
// emitted loop over the mr rows (64 decoded dwords per iteration), a single straight-line loop
// block, so the phi's back edge is the block itself.
def private emit_kq_gather(var te : TileEmit; var sbi : LLVMOpaqueValue?) {
    let b = te.builder
    let mr = te.interleave
    var wbP = LLVMBuildMul(b, sbi, te.types->ConstI64(uint64(mr) * uint64(kq_qsb(te.kq))), "kq.wb")
    var pre = LLVMGetInsertBlock(b)
    var head = LLVMAppendBasicBlockInContext(te.gctx, te.gfn, "kq.gath")
    var cont = LLVMAppendBasicBlockInContext(te.gctx, te.gfn, "kq.cont")
    LLVMBuildBr(b, head)
    LLVMPositionBuilderAtEnd(b, head)
    var rPhi = LLVMBuildPhi(b, te.types.t_int64, "kq.r")
    var preVals <- [te.types->ConstI64(0ul)]
    var preBlocks <- [pre]
    LLVMAddIncoming(rPhi, preVals, preBlocks)
    var rT4 = LLVMBuildMul(b, rPhi, te.types->ConstI64(4ul), "kq.r4")
    var base = LLVMBuildAdd(b, wbP, rT4, "kq.base")
    for (blk in range(8)) {
        for (l in range(4)) {
            for (h in range(2)) {
                var w = decode_kq_dword(te, base, blk, l, h)
                var dp = LLVMBuildGEP2(b, te.types.t_int8, te.gridPanel, LLVMBuildAdd(b, rT4, te.types->ConstI64(uint64(panel_group_off(mr, blk, l, h))), ""), "")
                LLVMBuildStore(b, w, dp)
            }
        }
    }
    var rNext = LLVMBuildAdd(b, rPhi, te.types->ConstI64(1ul), "kq.rn")
    var more = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, rNext, te.types->ConstI64(uint64(mr)), "kq.more")
    LLVMBuildCondBr(b, more, head, cont)
    var loopVals <- [rNext]
    var loopBlocks <- [head]
    LLVMAddIncoming(rPhi, loopVals, loopBlocks)
    LLVMPositionBuilderAtEnd(b, cont)
}

//! a module-private constant table of `elems`, cache-line aligned
def private const_table_global(mod : LLVMOpaqueModule?; name : string; elemTy : LLVMOpaqueType?; var elems : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var g = LLVMAddGlobal(mod, LLVMArrayType(elemTy, uint(length(elems))), name)
    LLVMSetInitializer(g, LLVMConstArray(elemTy, array_data_ptr(elems), uint(length(elems))))
    LLVMSetGlobalConstant(g, 1)
    LLVMSetLinkage(g, LLVMLinkage.LLVMPrivateLinkage)
    LLVMSetAlignment(g, 64u)
    return g
}

//! the grid gemv gather's grid as a private i32 constant `dasllama.<fmt>.grid`, emitted once per module
//! (iq3xxs's halved grid; the iq2 formats' u64 grids as low/high word pairs)
def private grid_global(var te : TileEmit; mod : LLVMOpaqueModule?; fmt : string; g : auto) {
    let name = "dasllama.{fmt}.grid"
    te.gridGlobal = LLVMGetNamedGlobal(mod, name)
    if (te.gridGlobal == null) {
        var elems <- [for (w in g); LLVMConstInt(te.types.t_int32, uint64(w), 0)]
        te.gridGlobal = const_table_global(mod, name, te.types.t_int32, elems)
    }
}



//! the 8 activation bytes at byte offset `off` of token 0, replicated over every 64-bit lane of the
//! weight width (ld1r after lowering): the dot operand for a [row 8w | row 8w ...] weight vector
def private bcast_qword_x(var te : TileEmit; var off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let n = te.width / 64
    var p = LLVMBuildGEP2(b, te.types.t_int8, te.x[0], off, "")
    var q = LLVMBuildLoad2Aligned(b, te.types.t_int64, p, 1u, "")
    var vn = LLVMVectorType(te.types.t_int64, uint(n))
    var v = LLVMBuildInsertElement(b, LLVMGetUndef(vn), q, LLVMConstInt(te.types.t_int32, 0ul, 0), "")
    let zeros <- [for (_i in range(n)); 0]
    var spl = LLVMBuildShuffleVector(b, te.types, v, v, zeros, "")
    return LLVMBuildBitCast(b, spl, te.vwi8, name)
}

//! `rows` <8 x i8> vectors side by side as one weight-width vector (pairwise shuffles - ins after lowering)
def private concat_rows(var te : TileEmit; var rows : array<LLVMOpaqueValue?>; lanes : int = 8) : LLVMOpaqueValue? {
    if (length(rows) == 1) return rows[0]
    let b = te.builder
    let idx <- [for (i in range(2 * lanes)); i]
    var nxt <- [for (i in range(length(rows) / 2)); LLVMBuildShuffleVector(b, te.types, rows[2 * i], rows[2 * i + 1], idx, "")]
    return concat_rows(te, nxt, 2 * lanes)
}

//! one row group's dot with its +-1 sign bytes: the signed-weight lattices (sdot, vpdpbssd) multiply them
//! into the magnitudes; the unsigned-weight ones (maddubs, vpdpbusd) put them on the activation copy
def private grid_rows_dot(var te : TileEmit; var acc, w, sg, xv : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    if (te.dotKind == DOT_SDOT || te.dotKind == DOT_VPDPBSSD) {
        var args <- [acc, LLVMBuildMul(b, w, sg, "ws"), xv]
        return LLVMBuildCall2(b, te.dotKind == DOT_SDOT ? te.sdot_ty : te.dp_ty, te.dotKind == DOT_SDOT ? te.sdot_decl : te.dp_decl, args, "dot")
    }
    return kq_dot_mem(te, acc, w, sign_apply(te, xv, sg))
}

//! row `base`'s 8 raw grid weights for (blk, l) as <8 x i8>: the iq2 formats' u64 grid entry in one
//! load, iq3s/iq3xxs the two dword decodes side by side
def private row_weights8(var te : TileEmit; var base : LLVMOpaqueValue?; blk, l : int) : LLVMOpaqueValue? {
    let b = te.builder
    var v8i8 = LLVMVectorType(te.types.t_int8, 8u)
    if (te.kq != 33 && te.kq != 34) return LLVMBuildBitCast(b, grid_pair_i64(te, iq2_idx2(te, base, blk, l)), v8i8, "")
    var w0 = decode_kq_dword(te, base, blk, l, 0)
    var w1 = decode_kq_dword(te, base, blk, l, 1)
    var v2 = LLVMVectorType(te.types.t_int32, 2u)
    var v = LLVMBuildInsertElement(b, LLVMGetUndef(v2), w0, LLVMConstInt(te.types.t_int32, 0ul, 0), "")
    v = LLVMBuildInsertElement(b, v, w1, LLVMConstInt(te.types.t_int32, 1ul, 0), "")
    return LLVMBuildBitCast(b, v, v8i8, "")
}

//! the lattice's constant tables, emitted once per module: the grid's two compact code planes (entry e's
//! low / high half - four 2-bit symbols for the iq2 alphabet, two 3-bit symbols for iq3), the alphabet as a
//! per-lane vpshufb table, and ksigns_iq2xs whole (128 bytes: exactly the two registers one VPERMI2B indexes)
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#vbmi-lattice")]
def private vbmi_emit_globals(var te : TileEmit; mod : LLVMOpaqueModule?) {
    let fmt = kq_fmt_of_id(te.kq, "vbmi_emit_globals")
    let tag = "{fmt}"
    te.vb_plane[0] = LLVMGetNamedGlobal(mod, "dasllama.vbmi.{tag}.p0")
    te.vb_plane[1] = LLVMGetNamedGlobal(mod, "dasllama.vbmi.{tag}.p1")
    te.vb_alpha = LLVMGetNamedGlobal(mod, "dasllama.vbmi.{tag}.alpha")
    te.vb_ksigns = LLVMGetNamedGlobal(mod, "dasllama.vbmi.ksigns")
    if (te.vb_plane[0] != null && te.vb_plane[1] != null && te.vb_alpha != null && te.vb_ksigns != null) return
    let alpha <- vbmi_alphabet(te.kq)
    let entries = vbmi_entries(te.kq)
    var p0, p1 : array<LLVMOpaqueValue?>
    p0 |> reserve(entries)
    p1 |> reserve(entries)
    if (te.kq == 34) {
        vbmi_planes(te, p0, p1, alpha, iq3xxs_grid(), 1)
    } elif (te.kq == 33) {
        vbmi_planes(te, p0, p1, alpha, iq3s_grid(), 1)
    } elif (te.kq == 25) {
        vbmi_planes(te, p0, p1, alpha, iq2xxs_grid2(), 2)
    } elif (te.kq == 24) {
        vbmi_planes(te, p0, p1, alpha, iq2xs_grid2(), 2)
    } else {
        vbmi_planes(te, p0, p1, alpha, iq2s_grid2(), 2)
    }
    te.vb_plane[0] = vbmi_const_bytes(te, mod, "dasllama.vbmi.{tag}.p0", p0)
    te.vb_plane[1] = vbmi_const_bytes(te, mod, "dasllama.vbmi.{tag}.p1", p1)
    var al : array<LLVMOpaqueValue?>
    al |> reserve(64)
    for (k in range(64)) {
        al |> push(LLVMConstInt(te.types.t_int8, uint64(k % 16 < length(alpha) ? alpha[k % 16] : 0), 0))
    }
    te.vb_alpha = vbmi_const_bytes(te, mod, "dasllama.vbmi.{tag}.alpha", al)
    if (te.vb_ksigns == null) {
        let ks = ksigns_iq2xs()
        var kv : array<LLVMOpaqueValue?>
        kv |> reserve(128)
        for (k in range(128)) {
            kv |> push(LLVMConstInt(te.types.t_int8, uint64(ks[k]), 0))
        }
        te.vb_ksigns = vbmi_const_bytes(te, mod, "dasllama.vbmi.ksigns", kv)
    }
}

//! the grid's two code planes: an iq3 entry is one word of 4 weights (weights 0-1 and 2-3 per plane),
//! an iq2 entry two words (weights 0-3, 4-7 - one plane each)
def private vbmi_planes(te : TileEmit; var p0, p1 : array<LLVMOpaqueValue?>; alpha : array<int>; g : auto; wordsPerEntry : int) {
    for (e in range(length(g) / wordsPerEntry)) {
        if (wordsPerEntry == 1) {
            vbmi_push_iq3(te, p0, p1, g[e], alpha)
        } else {
            vbmi_push_iq2(te, p0, p1, g[2 * e], g[2 * e + 1], alpha)
        }
    }
}

def private vbmi_push_iq3(te : TileEmit; var p0, p1 : array<LLVMOpaqueValue?>; word : uint; alpha : array<int>) {
    p0 |> push(LLVMConstInt(te.types.t_int8, uint64(vbmi_pack_word(word, alpha, 3, 2)), 0))
    p1 |> push(LLVMConstInt(te.types.t_int8, uint64(vbmi_pack_word(word >> 16u, alpha, 3, 2)), 0))
}

def private vbmi_push_iq2(te : TileEmit; var p0, p1 : array<LLVMOpaqueValue?>; w0, w1 : uint; alpha : array<int>) {
    p0 |> push(LLVMConstInt(te.types.t_int8, uint64(vbmi_pack_word(w0, alpha, 2, 4)), 0))
    p1 |> push(LLVMConstInt(te.types.t_int8, uint64(vbmi_pack_word(w1, alpha, 2, 4)), 0))
}

//! the grid gemv's module-level tables: the format's grid, the ksigns +-1 table when the row form reads it, the lattice's
def private grid_emit_globals(var te : TileEmit; fmt : int; mod : LLVMOpaqueModule?) {
    if (fmt == 33) {
        grid_global(te, mod, "iq3s", iq3s_grid())
    } elif (fmt == 23) {
        grid_global(te, mod, "iq2s", iq2s_grid2())
    } elif (fmt == 24) {
        grid_global(te, mod, "iq2xs", iq2xs_grid2())
    } elif (fmt == 25) {
        grid_global(te, mod, "iq2xxs", iq2xxs_grid2())
    } else {
        grid_global(te, mod, "iq3xxs", iq3xxs_grid())
    }
    sign_pm1_emit_globals(te, mod)
    if (te.vbmi) {
        vbmi_emit_globals(te, mod)
    }
}

//! grid entries per format: the compact plane's byte count
def private vbmi_entries(kq : int) : int => (kq == 25 || kq == 34) ? 256 : (kq == 23 ? 1024 : 512)

def private vbmi_const_bytes(te : TileEmit; mod : LLVMOpaqueModule?; name : string; var elems : array<LLVMOpaqueValue?>) : LLVMOpaqueValue? =>
    const_table_global(mod, name, te.types.t_int8, elems)

//! one 64-byte slice of a constant byte table (the lattice's register operands; loop-invariant, LLVM hoists them)
def private vbmi_table_part(var te : TileEmit; var tbl : LLVMOpaqueValue?; part : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var p = LLVMBuildGEP2(b, te.types.t_int8, tbl, te.types->ConstI64(uint64(part * 64)), "")
    return LLVMBuildLoad2Aligned(b, te.vwi8, p, 64u, name)
}

def private vbmi_permi2b(var te : TileEmit; var lo, idx, hi : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    var args <- [lo, idx, hi]
    return LLVMBuildCall2(te.builder, te.permi2b_ty, te.permi2b_decl, args, name)
}

//! VPMULTISHIFTQB: byte k = the 8 bits of its qword of the source starting at bit ctrl[k % length(ctrl)] (eight bytes: one control every qword)
def private vbmi_mshift(var te : TileEmit; var v : LLVMOpaqueValue?; ctrl : array<int>; name : string) : LLVMOpaqueValue? {
    var cs : array<LLVMOpaqueValue?>
    cs |> reserve(64)
    for (k in range(64)) {
        cs |> push(LLVMConstInt(te.types.t_int8, uint64(ctrl[k % length(ctrl)]), 0))
    }
    var args <- [LLVMConstVector(array_data_ptr(cs), 64u), v]
    return LLVMBuildCall2(te.builder, te.mshift_ty, te.mshift_decl, args, name)
}

//! 64 indices through a byte table of `entries` (256 / 512 / 1024): VPERMI2B covers 128 entries per pair of
//! table registers, index bit 7 blends the pairs, and the caller's masks (the index's 9th and 10th bits, per
//! lane) blend the 256-entry halves above that
def private vbmi_lookup(var te : TileEmit; var tbl : LLVMOpaqueValue?; entries : int; var idx : LLVMOpaqueValue?; var masks : array<LLVMOpaqueValue?>; name : string) : LLVMOpaqueValue? { // nolint:LINT014 — var for non-const value handles: a const element cannot feed LLVMBuildSelect
    let b = te.builder
    var level <- [for (k in range(entries / 128)); vbmi_permi2b(te, vbmi_table_part(te, tbl, 2 * k, "{name}.t{2 * k}"), idx, vbmi_table_part(te, tbl, 2 * k + 1, "{name}.t{2 * k + 1}"), "{name}.l{k}")]
    var high = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, idx, LLVMConstNull(te.vwi8), "{name}.b7")
    var depth = 0
    while (length(level) > 1) {
        var sel = depth == 0 ? high : masks[depth - 1]
        var nxt <- [for (j in range(length(level) / 2)); LLVMBuildSelect(b, sel, level[2 * j + 1], level[2 * j], "{name}.s{depth}_{j}")]
        level |> clear()
        level |> push_from(nxt)
        depth++
    }
    return level[0]
}

//! the unsigned-weight dot with the signs as a byte mask on the activation copy: x' = (x ^ m) - m
def private rows_dot_masked(var te : TileEmit; var acc, w, m, xv : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    return kq_dot_mem(te, acc, w, LLVMBuildSub(b, LLVMBuildXor(b, xv, m, ""), m, "signx"))
}

//! the block's 64-byte column `col` for rows qd*rv.. (row r's four bytes at r*4)
def private vbmi_col(var te : TileEmit; var wbP : LLVMOpaqueValue?; col, qd : int; name : string) : LLVMOpaqueValue? {
    let off = uint64(col * te.interleave * 4 + qd * (te.width / 8))
    return load_vec(te, te.vwi8, te.wg, LLVMBuildAdd(te.builder, wbP, te.types->ConstI64(off), ""), name)
}

//! the row's qh byte for this block (packed byte position 64 + blk: column 16 + blk/4, byte blk%4) broadcast
//! over its four lanes, then bit `bit0 + stride * (lane % 4)` as a lane mask - the iq3s / iq2s index bits above the qs byte
def private vbmi_qh_mask(var te : TileEmit; var qhCol : LLVMOpaqueValue?; blk, bit0, stride : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let w8 = te.width / 8
    let idx <- [for (k in range(w8)); (k / 4) * 4 + blk % 4]
    var bytes = LLVMBuildShuffleVector(b, te.types, qhCol, qhCol, idx, "{name}.q")
    var bits <- [for (k in range(w8)); LLVMConstInt(te.types.t_int8, uint64(1 << (bit0 + stride * (k % 4))), 0)]
    var bitsv = LLVMConstVector(array_data_ptr(bits), uint(w8))
    return LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntNE, LLVMBuildAnd(b, bytes, bitsv, ""), LLVMConstNull(te.vwi8), name)
}

//! the row's sign bytes from its four 7-bit ksigns codes (lane r*4+l), parity included: one VPERMI2B over the table
def private vbmi_ksigns(var te : TileEmit; var codes : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    var ks0 = vbmi_table_part(te, te.vb_ksigns, 0, "ks0")
    var ks1 = vbmi_table_part(te, te.vb_ksigns, 1, "ks1")
    return vbmi_permi2b(te, ks0, LLVMBuildAnd(te.builder, codes, splat_i8w(te, 127), ""), ks1, name)
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#vbmi-lattice")]
def private emit_grid_rows_blk_vbmi(var te : TileEmit; var wbP, xb : LLVMOpaqueValue?; blk : int; var a, a1 : LLVMOpaqueValue? [8]; iq2 : bool) { // nolint:STYLE037,STYLE038 — one block's decode: the five formats' index assembly and the shared expansion
    let b = te.builder
    let n = te.width / 64
    let w8 = te.width / 8
    let iq3 = te.kq == 33 || te.kq == 34
    let entries = vbmi_entries(te.kq)
    var alpha = LLVMBuildLoad2Aligned(b, te.vwi8, te.vb_alpha, 64u, "alpha")
    for (qd in range(te.rq)) {
        let ncol = iq3 ? 2 : 1
        var plo, phi : LLVMOpaqueValue? [2]
        var sgn : LLVMOpaqueValue?
        for (c in range(ncol)) {
            var idx : LLVMOpaqueValue?
            var masks : array<LLVMOpaqueValue?>
            if (te.kq == 25 || te.kq == 34) {
                idx = vbmi_col(te, wbP, 2 * blk + c, qd, "gi{blk}_{c}")
            } elif (te.kq == 33) {
                idx = vbmi_col(te, wbP, 2 * blk + c, qd, "gi{blk}_{c}")
                var qh = vbmi_col(te, wbP, 16 + blk / 4, qd, "qh{blk}")
                masks |> push(vbmi_qh_mask(te, qh, blk, 4 * c, 1, "qm{blk}_{c}"))
            } elif (te.kq == 23) {
                idx = vbmi_col(te, wbP, blk, qd, "gi{blk}")
                var qh = vbmi_col(te, wbP, 16 + blk / 4, qd, "qh{blk}")
                masks |> push(vbmi_qh_mask(te, qh, blk, 0, 2, "qm{blk}_0"))
                masks |> push(vbmi_qh_mask(te, qh, blk, 1, 2, "qm{blk}_1"))
                sgn = vbmi_col(te, wbP, 8 + blk, qd, "sg{blk}")
            } else {   // 24: u16 words - columns 2blk (l 0, 1) and 2blk+1 (l 2, 3), lane r*4+l takes word l's low then high byte
                var ca = vbmi_col(te, wbP, 2 * blk, qd, "wa{blk}")
                var cb = vbmi_col(te, wbP, 2 * blk + 1, qd, "wb{blk}")
                var inscope lo <- [for (k in range(w8)); (k % 4 < 2 ? 0 : w8) + (k / 4) * 4 + 2 * (k % 2)]
                var inscope hi <- [for (k in range(w8)); (k % 4 < 2 ? 0 : w8) + (k / 4) * 4 + 2 * (k % 2) + 1]
                idx = LLVMBuildShuffleVector(b, te.types, ca, cb, lo, "gi{blk}")
                var hib = LLVMBuildShuffleVector(b, te.types, ca, cb, hi, "gh{blk}")
                masks |> push(LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntNE, LLVMBuildAnd(b, hib, splat_i8w(te, 1), ""), LLVMConstNull(te.vwi8), "qm{blk}"))
                sgn = vbmi_ksigns(te, LLVMBuildLShr(b, hib, splat_i8w(te, 1), ""), "sg{blk}")
            }
            plo[c] = vbmi_lookup(te, te.vb_plane[0], entries, idx, masks, "plo{blk}_{c}")
            phi[c] = vbmi_lookup(te, te.vb_plane[1], entries, idx, masks, "phi{blk}_{c}")
        }
        if (te.kq == 33) {
            sgn = vbmi_col(te, wbP, 18 + blk, qd, "sg{blk}")
        } elif (te.kq == 25 || te.kq == 34) {   // the aux32's four 7-bit codes per row, two rows per qword
            var aux = vbmi_col(te, wbP, te.kq == 34 ? 16 + blk : 2 * blk + 1, qd, "aux{blk}")
            sgn = vbmi_ksigns(te, vbmi_mshift(te, aux, [0, 7, 14, 21, 32, 39, 46, 53], "sc{blk}"), "sg{blk}")
        }
        var acc, acc1 : LLVMOpaqueValue? [2]
        for (g in range(2)) {
            acc[g] = LLVMConstNull(te.vni32)
            acc1[g] = LLVMConstNull(te.vni32)
        }
        for (l in range(4)) {
            var xv = bcast_qword_x(te, LLVMBuildAdd(b, xb, te.types->ConstI64(uint64(blk * 32 + l * 8)), ""), "x8{blk}_{l}")
            for (g in range(2)) {
                let r0 = g * n
                var q : LLVMOpaqueValue?
                if (!iq3) {   // qword i <- row r0+i's low-plane byte, high-plane byte (the rest don't care)
                    var inscope sel <- [for (k in range(w8)); (k % 8 == 1 ? w8 : 0) + (r0 + k / 8) * 4 + l]
                    q = LLVMBuildShuffleVector(b, te.types, plo[0], phi[0], sel, "wq{blk}_{l}_{g}")
                    q = LLVMBuildAnd(b, vbmi_mshift(te, q, [0, 2, 4, 6, 8, 10, 12, 14], "ws{blk}_{l}_{g}"), splat_i8w(te, 3), "")
                } else {      // qword i <- the two entries (h = 0, 1) of row r0+i, low then high plane each
                    let c = l / 2
                    let p0 = (2 * l) % 4
                    var inscope sel <- [for (k in range(w8)); (k % 8 == 1 || k % 8 == 3 ? w8 : 0) + (r0 + k / 8) * 4 + p0 + (k % 8 == 2 || k % 8 == 3 ? 1 : 0)]
                    q = LLVMBuildShuffleVector(b, te.types, plo[c], phi[c], sel, "wq{blk}_{l}_{g}")
                    q = LLVMBuildAnd(b, vbmi_mshift(te, q, [0, 3, 8, 11, 16, 19, 24, 27], "ws{blk}_{l}_{g}"), splat_i8w(te, 7), "")
                }
                var sargs <- [alpha, q]
                var w = LLVMBuildCall2(b, te.shufb_ty, te.shufb_decl, sargs, "w{blk}_{l}_{g}")
                var inscope ssel <- [for (k in range(w8)); (r0 + k / 8) * 4 + l]
                var sq = LLVMBuildShuffleVector(b, te.types, sgn, sgn, ssel, "sq{blk}_{l}_{g}")
                sq = LLVMBuildAnd(b, vbmi_mshift(te, sq, [0, 1, 2, 3, 4, 5, 6, 7], "sb{blk}_{l}_{g}"), splat_i8w(te, 1), "")
                var m = LLVMBuildSub(b, LLVMConstNull(te.vwi8), sq, "sm{blk}_{l}_{g}")
                let hi = iq2 && l >= 2
                var d = rows_dot_masked(te, hi ? acc1[g] : acc[g], w, m, xv)
                if (hi) {
                    acc1[g] = d
                } else {
                    acc[g] = d
                }
            }
        }
        a[qd] = LLVMBuildAdd(b, a[qd], pairwise_add_i32(te, acc[0], acc[1], "ap{blk}_{qd}"), "")
        if (iq2) {
            a1[qd] = LLVMBuildAdd(b, a1[qd], pairwise_add_i32(te, acc1[0], acc1[1], "ap1{blk}_{qd}"), "")
        }
    }
}

//! One block of a grid format's decode as ROW GROUPS: a weight-width vector is width/64 rows x 8 weights
//! straight from the grid words (one u64 grid entry per iq2 row), signed by +-1 bytes - the ksigns table row
//! per code or the plane's sign column (iq3s/iq2s); one pairwise add per group pair yields the fold's per-row lanes.
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#grid-decode-forms")]
def private emit_grid_rows_blk(var te : TileEmit; var wbP, xb : LLVMOpaqueValue?; blk : int; var signCol : LLVMOpaqueValue? [2]; var a, a1 : LLVMOpaqueValue? [8]; iq2 : bool) {
    let b = te.builder
    let n = te.width / 64
    let colSigns = te.kq == 33 || te.kq == 23 || te.dotKind != DOT_SDOT   // x86: the sign column's mask beats four table loads + three inserts per group; the sdot lattice keeps the table for the ksigns formats
    for (qd in range(te.rq)) {
        var acc : LLVMOpaqueValue? [2]    // per row group; the lo strip (l < 2) when iq2
        var acc1 : LLVMOpaqueValue? [2]   // iq2: the hi strip (l >= 2)
        for (g in range(2)) {
            acc[g] = LLVMConstNull(te.vni32)
            acc1[g] = LLVMConstNull(te.vni32)
        }
        for (l in range(4)) {
            var xv = bcast_qword_x(te, LLVMBuildAdd(b, xb, te.types->ConstI64(uint64(blk * 32 + l * 8)), ""), "x8{blk}_{l}")
            for (g in range(2)) {
                let r0 = g * n
                var rows, sgs : array<LLVMOpaqueValue?>
                rows |> reserve(n)
                sgs |> reserve(n)
                for (i in range(n)) {
                    var base = LLVMBuildAdd(b, wbP, te.types->ConstI64(uint64((qd * te.rv + r0 + i) * 4)), "")
                    rows |> push(row_weights8(te, base, blk, l))
                    if (!colSigns) {
                        sgs |> push(sign_pm1_row(te, kq_row_sign_code(te, base, blk, l)))
                    }
                }
                var w = concat_rows(te, rows)
                var sg = colSigns ? sign_col_pm1(te, signCol[qd], r0, l, "sp{blk}_{l}_{qd}_{g}") : concat_rows(te, sgs)
                let hi = iq2 && l >= 2
                var d = grid_rows_dot(te, hi ? acc1[g] : acc[g], w, sg, xv)
                if (hi) {
                    acc1[g] = d
                } else {
                    acc[g] = d
                }
            }
        }
        a[qd] = LLVMBuildAdd(b, a[qd], pairwise_add_i32(te, acc[0], acc[1], "ap{blk}_{qd}"), "")
        if (iq2) {
            a1[qd] = LLVMBuildAdd(b, a1[qd], pairwise_add_i32(te, acc1[0], acc1[1], "ap1{blk}_{qd}"), "")
        }
    }
}

// One 256-weight SUPERBLOCK, IQ4_XS/iq3s grp<mr> form (te.kq = 44/33): mx4's LUT decode (44)
// or the byte-expanded signed panel (33; the gemv gathers it per superblock, the tile gets the
// runtime unpack) — dot_lane's sign-trick lattice, k4's fold with no min term.
[arch(at = "../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-planes")]
def private emit_block_iq4xs(var te : TileEmit; var sbi : LLVMOpaqueValue?; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) {   // nolint:STYLE037,STYLE038 — one register-coupled superblock loop nest (the kqv2 emitters' shape)
    let b = te.builder
    let rq = te.rq
    let mr = te.interleave
    let w8 = te.width / 8
    let g1 = kq_is_grid1(te.kq)
    let panel = kq_is_grid(te.kq) || g1
    let iq2 = te.kq == 23 || te.kq == 24 || g1     // iq2s/iq2xs and the 1-bit members: per-16 UNSIGNED strips - lo/hi halves keep split accumulators
    let nl = te.kq == 45                     // iq4nl: the 44 LUT decode with q40's PER-BLOCK f16 d fold (no sub-scales, no min term)
    let nv4 = te.kq == 49
    let blockScale = nl || nv4
    let gather = panel && te.gridPanel != null   // gemv mode: gather this superblock off the packed planes first
    // the decode shape composes row GROUPS straight from the grid words (emit_grid_rows_blk) - no panel
    let pairs = gather && tokCount == 1 && grid_rows_path(te)
    var wbase = te.wg
    var wb, wbP : LLVMOpaqueValue?
    if (gather) {
        wbP = LLVMBuildMul(b, sbi, te.types->ConstI64(uint64(mr) * uint64(kq_qsb(te.kq))), "kq.wb")
        if (!pairs) {
            emit_kq_gather(te, sbi)
        }
        wbase = te.gridPanel
        wb = te.types->ConstI64(0ul)
    } else {
        wb = LLVMBuildMul(b, sbi, te.types->ConstI64(uint64(mr * (panel ? 256 : 128))), "wb")
        if (te.pf != 0 && tokBase == 0 && !panel) {
            prefetch_block(te, wb, mr * int(IQ4XS_QSB))
        }
    }
    var sb = LLVMBuildMul(b, sbi, te.types->ConstI64(uint64(mr * (blockScale ? 16 : 20))), "sb")
    var xb = LLVMBuildMul(b, sbi, te.types->ConstI64(0x100ul), "xb")
    var vri8 = LLVMVectorType(te.types.t_int8, uint(te.rv))
    var dv : LLVMOpaqueValue? [2]
    if (!blockScale) {
        for (qd in range(rq)) {
            dv[qd] = load_f16_vec_at(te, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(2 * (qd * te.rv))), ""), "d{qd}")
            if (g1) {
                dv[qd] = LLVMBuildFMul(b, dv[qd], splat_f32(te, LLVMConstReal(te.types.t_float, double(IQ1_DELTA)), ""), "d{qd}e")
            }
        }
    }
    var d8tok : LLVMOpaqueValue? [4]
    if (blockScale) {
        for (i in range(tokCount)) {
            let tk = tokBase + i
            var qp0 = LLVMBuildGEP2(b, te.types.t_float, te.xs[tk], sbi, "qp{tk}")
            d8tok[i] = splat_f32(te, LLVMBuildLoad2Aligned(b, te.types.t_float, qp0, 4u, "d8{tk}"), "d8v{tk}")
        }
    }
    var iacc, fsb : LLVMOpaqueValue? [8]
    for (i in range(tokCount * rq)) {
        iacc[i] = LLVMConstNull(te.vni32)
        fsb[i] = LLVMConstNull(te.vnf32)
    }
    for (blk in range(8)) {
        var xoff0 = LLVMBuildAdd(b, xb, te.types->ConstI64(uint64(blk * 32)), "")
        var xoff1 = LLVMBuildAdd(b, xb, te.types->ConstI64(uint64(blk * 32 + 16)), "")
        var xv0, xv1 : LLVMOpaqueValue? [4]
        for (i in range(tokCount)) {
            xv0[i] = load_v16i8(te, te.x[tokBase + i], xoff0, "x{tokBase + i}_{blk}lo")
            xv1[i] = load_v16i8(te, te.x[tokBase + i], xoff1, "x{tokBase + i}_{blk}hi")
        }
        var a : LLVMOpaqueValue? [8]     // [token * rq + qd]; tokCount*rq <= 8 (nrsplit*vq rail)
        var a1 : LLVMOpaqueValue? [8]    // iq2s: the hi-16 half's own accumulator (per-16 strips)
        for (i in range(tokCount * rq)) {
            a[i] = LLVMConstNull(te.vni32)
            a1[i] = LLVMConstNull(te.vni32)
        }
        var signCol : LLVMOpaqueValue? [2]   // this block's sign bytes, rows qd*rv.. at stride 4 - the gemv negates per vector, the tile's panel arrives signed
        if (gather && !(pairs && te.vbmi) && (!pairs || te.kq == 33 || te.kq == 23 || te.dotKind != DOT_SDOT)) {
            for (qd in range(rq)) {
                signCol[qd] = kq_sign_bytes(te, wbP, blk, qd, "sgc{blk}_{qd}")
            }
        }
        if (pairs && te.vbmi) {
            emit_grid_rows_blk_vbmi(te, wbP, xb, blk, a, a1, iq2)
        } elif (pairs) {
            te.gridRows = true
            emit_grid_rows_blk(te, wbP, xb, blk, signCol, a, a1, iq2)
            te.gridRows = false
        }
        for (j in range(pairs ? 0 : 4)) {
            for (qd in range(rq)) {
                var noff = LLVMBuildAdd(b, wb, te.types->ConstI64(uint64((blk * 16 + j * 4) * mr + qd * w8)), "")
                var wlo, whi : LLVMOpaqueValue?
                if (panel) {
                    var hoff = LLVMBuildAdd(b, noff, te.types->ConstI64(uint64(128 * mr)), "")
                    wlo = load_vec(te, te.vwi8, wbase, noff, "wlo{blk}_{j * rq + qd}")
                    whi = load_vec(te, te.vwi8, wbase, hoff, "whi{blk}_{j * rq + qd}")
                    if (signCol[qd] != null) {
                        wlo = apply_sign_col(te, wlo, signCol[qd], j / 2, j % 2, "wlo{blk}_{j * rq + qd}s")
                        whi = apply_sign_col(te, whi, signCol[qd], 2 + j / 2, j % 2, "whi{blk}_{j * rq + qd}s")
                    }
                } else {
                    var nib = nibbles(te, load_vec(te, te.vwi8, te.wg, noff, "nv{blk}_{j * rq + qd}"), "nib.lo", "nib.hi")
                    wlo = lut_lookup(te, nib.lo, "wlo{blk}_{j * rq + qd}")
                    whi = lut_lookup(te, nib.hi, "whi{blk}_{j * rq + qd}")
                }
                var ulo = abs_w(te, wlo, "ulo{blk}_{j * rq + qd}")
                var uhi = abs_w(te, whi, "uhi{blk}_{j * rq + qd}")
                for (i in range(tokCount)) {
                    if (iq2 || nv4) {
                        a[i * rq + qd] = dot_lane(te, a[i * rq + qd], wlo, ulo, xv0[i], j)
                        a1[i * rq + qd] = dot_lane(te, a1[i * rq + qd], whi, uhi, xv1[i], j)
                    } else {
                        a[i * rq + qd] = dot_lane(te, dot_lane(te, a[i * rq + qd], wlo, ulo, xv0[i], j), whi, uhi, xv1[i], j)
                    }
                }
            }
        }
        if (nl) {
            // per-block fold: f += sitofp(idot) * (d_blk * d8) - q40's shape, straight to float
            var dblk : LLVMOpaqueValue? [2]
            for (qd in range(rq)) {
                dblk[qd] = load_f16_vec_at(te, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(blk * 2 * mr + 2 * (qd * te.rv))), ""), "dnl{blk}_{qd}")
            }
            for (i in range(tokCount)) {
                for (qd in range(rq)) {
                    var dsn = LLVMBuildFMul(b, dblk[qd], d8tok[i], "dsn{tokBase + i}_{blk}_{qd}")
                    f[i * rq + qd] = fold_fma(te, LLVMBuildSIToFP(b, a[i * rq + qd], te.vnf32, ""), dsn, f[i * rq + qd], "f{tokBase + i}_{blk}_{qd}n")
                }
            }
        } elif (nv4) {
            var slo, shi : LLVMOpaqueValue? [2]
            for (qd in range(rq)) {
                var pp = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(blk * 2 * mr + 2 * (qd * te.rv))), ""), "")
                var pair = LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, te.vni16, pp, 2u, ""), te.vni32, "sp{blk}_{qd}")
                slo[qd] = ue4m3_half_ir(te, LLVMBuildAnd(b, pair, splat_i32n(te, 255), ""), "slo{blk}_{qd}")
                shi[qd] = ue4m3_half_ir(te, LLVMBuildLShr(b, pair, splat_i32n(te, 8), ""), "shi{blk}_{qd}")
            }
            for (i in range(tokCount)) {
                for (qd in range(rq)) {
                    fsb[i * rq + qd] = fold_fma(te, LLVMBuildSIToFP(b, a[i * rq + qd], te.vnf32, ""), slo[qd], fsb[i * rq + qd], "fsb{tokBase + i}_{blk}_{qd}lo")
                    fsb[i * rq + qd] = fold_fma(te, LLVMBuildSIToFP(b, a1[i * rq + qd], te.vnf32, ""), shi[qd], fsb[i * rq + qd], "fsb{tokBase + i}_{blk}_{qd}hi")
                }
            }
        } else {
            var scv : LLVMOpaqueValue? [2]
            var scv1 : LLVMOpaqueValue? [2]   // iq2s: the hi half's strip
            for (qd in range(rq)) {
                if (iq2) {
                    var s0p = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(4 * mr + 2 * blk * mr + qd * te.rv)), ""), "s0p{blk}_{qd}")
                    var s1p = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(4 * mr + (2 * blk + 1) * mr + qd * te.rv)), ""), "s1p{blk}_{qd}")
                    scv[qd] = LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, vri8, s0p, 1u, ""), te.vni32, "sc{blk}_{qd}a")
                    scv1[qd] = LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, vri8, s1p, 1u, ""), te.vni32, "sc{blk}_{qd}b")
                    continue
                }
                var scp = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, sb, te.types->ConstI64(uint64(4 * mr + blk * mr + qd * te.rv)), ""), "scp{blk}_{qd}")
                scv[qd] = LLVMBuildSExt(b, LLVMBuildLoad2Aligned(b, vri8, scp, 1u, ""), te.vni32, "sc{blk}_{qd}")
            }
            for (i in range(tokCount)) {
                for (qd in range(rq)) {
                    var ia = LLVMBuildMul(b, scv[qd], a[i * rq + qd], "")
                    if (iq2) {
                        ia = LLVMBuildAdd(b, ia, LLVMBuildMul(b, scv1[qd], a1[i * rq + qd], ""), "")
                    }
                    iacc[i * rq + qd] = LLVMBuildAdd(b, iacc[i * rq + qd], ia, "ia{tokBase + i}_{blk}_{qd}")
                }
            }
        }
    }
    if (nv4) {
        for (i in range(tokCount)) {
            for (qd in range(rq)) {
                f[i * rq + qd] = fold_fma(te, fsb[i * rq + qd], d8tok[i], f[i * rq + qd], "f{tokBase + i}_{qd}sb")
            }
        }
    }
    if (blockScale) {
        return
    }
    for (i in range(tokCount)) {
        let tk = tokBase + i
        var qp = LLVMBuildGEP2(b, te.types.t_float, te.xs[tk], sbi, "qp{tk}")
        var d8 = LLVMBuildLoad2Aligned(b, te.types.t_float, qp, 4u, "d8{tk}")
        var d8v = splat_f32(te, d8, "d8v{tk}")
        for (qd in range(rq)) {
            var ds = LLVMBuildFMul(b, dv[qd], d8v, "ds{tk}_{qd}")
            f[i * rq + qd] = fold_fma(te, LLVMBuildSIToFP(b, iacc[i * rq + qd], te.vnf32, ""), ds, f[i * rq + qd], "f{tk}_{qd}s")
        }
    }
}

// Block-emitter dispatch: the slice/loop machinery is quant-agnostic. The MMA form needs a
// token PAIR — single-token slices ride the sdot lattice instead. kq blocks are SUPERBLOCKS
// (the kq gemv/tile drive emit_slice with nb = n/256).
def private emit_one_block(var te : TileEmit; var bi : LLVMOpaqueValue?; var f : LLVMOpaqueValue? [8]; tokBase, tokCount : int) {
    if (kq_is_lut(te.kq) || kq_is_grid(te.kq) || kq_is_grid1(te.kq)) {
        emit_block_iq4xs(te, bi, f, tokBase, tokCount)
    } elif (te.kq != 0) {
        emit_block_kqv2(te, bi, f, tokBase, tokCount)
    } elif (te.q51) {
        emit_block_q51(te, bi, f, tokBase, tokCount)
    } elif (te.q5032) {
        emit_block_q5032(te, bi, f, tokBase, tokCount)
    } elif (te.iq4nl32) {
        emit_block_iq4nl32(te, bi, f, tokBase, tokCount)
    } elif (te.mx4) {
        emit_block_mx4(te, bi, f, tokBase, tokCount)
    } elif (te.dotKind == DOT_SMMLA && tokCount >= 2) {
        emit_block_smmla(te, bi, f, tokBase, tokCount)
    } else {
        emit_block(te, bi, f, tokBase, tokCount)
    }
}

//! a void generator stub taking `nptr` pointers, then `ni64` int64 arguments
def private ptrs_then_i64_signature(fn : Function const?; nptr, ni64 : int) : bool {
    if (length(fn.arguments) != nptr + ni64 || fn.result.baseType != Type.tVoid) return false
    for (i in range(nptr)) {
        if (fn.arguments[i]._type.baseType != Type.tPointer) return false
    }
    for (i in range(nptr, nptr + ni64)) {
        if (fn.arguments[i]._type.baseType != Type.tInt64) return false
    }
    return true
}

//! a companion stub: no arguments, returning `result`
def private nullary_signature(fn : Function const?; result : Type) : bool => empty(fn.arguments) && fn.result.baseType == result

def private is_tile_signature(fn : Function const?) : bool => ptrs_then_i64_signature(fn, 6, 4)

// slice parameters shared by emit_slice and its caller
struct private SliceArgs {
    gc_impl : LLVMOpaqueValue?
    ctx : LLVMOpaqueContext?
    nb : LLVMOpaqueValue?
    d : LLVMOpaqueValue?
    g : LLVMOpaqueValue?
    t0 : LLVMOpaqueValue?
    yp : LLVMOpaqueValue?
    kstep : int
}

// One accumulator slice: the whole k loop for tokens [tokBase, tokBase+tokCount), then the
// per-token float-vector stores. `pred` must be terminator-free; returns the slice's merge
// block (also terminator-free). Main loop runs kstep blocks/iteration; remainder is a kstep-1 conditional chain.
def private emit_slice(var te : TileEmit; var sa : SliceArgs; var pred : LLVMOpaqueBasicBlock?; tokBase, tokCount : int; sfx : string) : LLVMOpaqueBasicBlock? { // nolint:STYLE038 — the block/phi plumbing of one tile slice is a single control-flow unit
    let b = te.builder
    let K = sa.kstep
    let nacc = tokCount * te.rq
    var head = LLVMAppendBasicBlockInContext(sa.ctx, sa.gc_impl, "head{sfx}")
    var body = LLVMAppendBasicBlockInContext(sa.ctx, sa.gc_impl, "body{sfx}")
    var checks, tails : array<LLVMOpaqueBasicBlock?>
    checks |> reserve(K - 1)
    tails |> reserve(K - 1)
    for (j in range(K - 1)) {
        let jsfx = j == 0 ? "" : "{j}"
        checks |> push(LLVMAppendBasicBlockInContext(sa.ctx, sa.gc_impl, "tail_check{jsfx}{sfx}"))
        tails |> push(LLVMAppendBasicBlockInContext(sa.ctx, sa.gc_impl, "tail_body{jsfx}{sfx}"))
    }
    var after = LLVMAppendBasicBlockInContext(sa.ctx, sa.gc_impl, "after{sfx}")

    LLVMPositionBuilderAtEnd(b, pred)
    LLVMBuildBr(b, head)

    // head: bi/f phis (all phis first — verifier rule); run the K-block body while bi+K <= nb
    LLVMPositionBuilderAtEnd(b, head)
    var biPhi = LLVMBuildPhi(b, te.types.t_int64, "bi{sfx}")
    var fPhi : LLVMOpaqueValue? [8]
    for (i in range(nacc)) {
        fPhi[i] = LLVMBuildPhi(b, te.vnf32, "fphi{tokBase + i / te.rq}")
    }
    var entryValsBi <- [LLVMConstNull(te.types.t_int64)]
    var entryBlocks <- [pred]
    LLVMAddIncoming(biPhi, entryValsBi, entryBlocks)
    for (i in range(nacc)) {
        var zv <- [LLVMConstNull(te.vnf32)]
        var zb <- [pred]
        LLVMAddIncoming(fPhi[i], zv, zb)
    }
    var biPK = LLVMBuildAdd(b, biPhi, te.types->ConstI64(uint64(K)), "biP{K}")
    var stepCond = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLE, biPK, sa.nb, "pair")
    LLVMBuildCondBr(b, stepCond, body, K > 1 ? checks[0] : after)

    // body: K blocks per iteration
    LLVMPositionBuilderAtEnd(b, body)
    var fCur : LLVMOpaqueValue? [8]
    for (i in range(nacc)) {
        fCur[i] = fPhi[i]
    }
    emit_one_block(te, biPhi, fCur, tokBase, tokCount)
    for (j in range(1, K)) {
        var bij = LLVMBuildAdd(b, biPhi, te.types->ConstI64(uint64(j)), "")
        emit_one_block(te, bij, fCur, tokBase, tokCount)
    }
    // the back edge starts wherever the block emitters LEFT the builder (a splitting emitter ends in its continuation block)
    var bodyEnd = LLVMGetInsertBlock(b)
    LLVMBuildBr(b, head)
    var bodyValsBi <- [biPK]
    var bodyBlocks <- [bodyEnd]
    LLVMAddIncoming(biPhi, bodyValsBi, bodyBlocks)
    for (i in range(nacc)) {
        var bv <- [fCur[i]]
        var bb <- [bodyEnd]
        LLVMAddIncoming(fPhi[i], bv, bb)
    }

    // remainder chain: check j falls through to `after` when no blocks remain, else tail body runs one more
    var mergeBlocks : array<LLVMOpaqueBasicBlock?>
    var mergeF : array<LLVMOpaqueValue? [8]>
    mergeBlocks |> reserve(K)
    mergeF |> reserve(K)
    var chainF : LLVMOpaqueValue? [8]
    for (i in range(nacc)) {
        chainF[i] = fPhi[i]
    }
    var chainBi = biPhi
    if (K == 1) {
        mergeBlocks |> push(head)
        mergeF |> push(chainF)
    }
    for (j in range(K - 1)) {
        LLVMPositionBuilderAtEnd(b, checks[j])
        var oddCond = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, chainBi, sa.nb, "odd")
        LLVMBuildCondBr(b, oddCond, tails[j], after)
        mergeBlocks |> push(checks[j])
        mergeF |> push(chainF)
        LLVMPositionBuilderAtEnd(b, tails[j])
        emit_one_block(te, chainBi, chainF, tokBase, tokCount)
        if (j + 1 < K - 1) {
            chainBi = LLVMBuildAdd(b, chainBi, te.types->ConstI64(1ul), "")
            LLVMBuildBr(b, checks[j + 1])
        } else {
            var tailEnd = LLVMGetInsertBlock(b)   // same rule: the tail body may have split its block
            LLVMBuildBr(b, after)
            mergeBlocks |> push(tailEnd)
            mergeF |> push(chainF)
        }
    }

    // after: merge phis (grouped first — verifier rule), then one float-vector store per token per row vector
    LLVMPositionBuilderAtEnd(b, after)
    var fF : LLVMOpaqueValue? [8]
    for (i in range(nacc)) {
        fF[i] = LLVMBuildPhi(b, te.vnf32, "ff{tokBase + i / te.rq}")
        for (mb, mf in mergeBlocks, mergeF) {
            var iv <- [mf[i]]
            var ib <- [mb]
            LLVMAddIncoming(fF[i], iv, ib)
        }
    }
    var col = LLVMBuildMul(b, sa.g, te.types->ConstI64(uint64(te.interleave)), "col")
    for (i in range(tokCount)) {
        let tk = tokBase + i
        var tRow = LLVMBuildAdd(b, sa.t0, te.types->ConstI64(uint64(tk)), "")
        var yoffBase = LLVMBuildAdd(b, LLVMBuildMul(b, tRow, sa.d, ""), col, "")
        for (qd in range(te.rq)) {
            var yoff = qd == 0 ? yoffBase : LLVMBuildAdd(b, yoffBase, te.types->ConstI64(uint64(qd * te.rv)), "")
            var yptr = LLVMBuildGEP2(b, te.types.t_float, sa.yp, yoff, qd == 0 ? "y{tk}" : "y{tk}_{qd}")
            LLVMBuildStoreAligned(b, fF[i * te.rq + qd], yptr, 4u)
        }
    }
    return after
}

// width-derived types + the per-ISA dot machinery for one generator invocation; false =
// decline (belt — perm_declines already gated the same rails). needMx4 additionally wires the
// LUT-dequant primitive (tbl1 / pshufb) and bakes the doubled-e2m1 LUT constant.
def private setup_tile_emit(var te : TileEmit; var gc : LlvmCodeCtx; p : TilePerm; needMx4 : bool) : bool { // nolint:STYLE037,STYLE038 — per-perm type/width/plane setup is one coherent table
    let rt = q8q8_repack_type(p.mr, p.bias, kgroup_of(p))
    te.builder = gc.jit.builder
    te.types = gc.jit.types
    te.target_features = gc.jit.target.features
    te.interleave = rt.interleave
    te.dotKind = dot_kind(p.dotPrim)
    te.rm_acc_sets = p.accs
    // mx4/kq/q51/iq4nl32 planes are kgroup-independent — under an smmla perm they ride the plain sdot lattice
    let nibblePlane = te.mx4 || te.q51 || te.q5032 || te.iq4nl32 || te.kq != 0 || te.mlxBits != 0 || te.q20 || te.q10
    if (nibblePlane && te.dotKind == DOT_SMMLA) {
        te.dotKind = DOT_SDOT
    }
    te.kgroup = nibblePlane ? 4 : rt.kgroup
    // the perm's bias applies to the Q8 weight plane only — mx4/kq/q51/iq4nl32 planes never see the biased repack
    te.bias = nibblePlane ? 0 : p.bias
    te.width = (te.dotKind == DOT_SDOT || te.dotKind == DOT_SMMLA) ? 128 : p.width
    te.rv = te.width / 32
    te.rq = rt.interleave / te.rv
    te.v16i8 = LLVMVectorType(te.types.t_int8, 16u)
    te.v4i32 = te.types->LLVMInt4Type()
    te.vwi8 = LLVMVectorType(te.types.t_int8, uint(te.width / 8))
    te.vni32 = LLVMVectorType(te.types.t_int32, uint(te.rv))
    te.vnf32 = LLVMVectorType(te.types.t_float, uint(te.rv))
    te.vni16 = LLVMVectorType(te.types.t_int16, uint(te.rv))
    te.vnf16 = LLVMVectorType(LLVMHalfTypeInContext(gc.jit.ctx), uint(te.rv))
    let mod = LLVMGetGlobalParent(gc.impl)
    if (te.dotKind == DOT_SDOT || te.dotKind == DOT_SMMLA) {
        let id = LLVMLookupIntrinsicID("llvm.aarch64.neon.sdot")
        var declTypes <- [te.vni32, te.v16i8]
        te.sdot_decl = LLVMGetIntrinsicDeclaration(mod, id, declTypes)
        if (te.sdot_decl == null) return false      // no NEON dotprod on this target: decline
        var fnArgTypes <- [te.vni32, te.v16i8, te.v16i8]
        te.sdot_ty = LLVMFunctionType(te.vni32, fnArgTypes)
        if (te.dotKind == DOT_SMMLA) {
            let mmId = LLVMLookupIntrinsicID("llvm.aarch64.neon.smmla")
            var mmTypes <- [te.vni32, te.v16i8]
            te.smmla_decl = LLVMGetIntrinsicDeclaration(mod, mmId, mmTypes)
            if (te.smmla_decl == null) return false // lockstep with perm_declines' smmla rail
            var mmArgTypes <- [te.vni32, te.v16i8, te.v16i8]
            te.smmla_ty = LLVMFunctionType(te.vni32, mmArgTypes)
        }
        if (te.kq == 21) {
            var hTypes <- [te.v16i8]
            te.uhadd_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.aarch64.neon.uhadd"), hTypes)
            if (te.uhadd_decl == null) return false
            var h2Types <- [te.v16i8, te.v16i8]
            te.trit_ty = LLVMFunctionType(te.v16i8, h2Types)
        }
        if (needMx4) {
            let tblId = LLVMLookupIntrinsicID("llvm.aarch64.neon.tbl1")
            var tblDeclTypes <- [te.v16i8]
            te.tbl_decl = LLVMGetIntrinsicDeclaration(mod, tblId, tblDeclTypes)
            if (te.tbl_decl == null) return false   // lockstep with perm_declines' tbl rail
            var tblArgTypes <- [te.v16i8, te.v16i8]
            te.tbl_ty = LLVMFunctionType(te.v16i8, tblArgTypes)
        }
    } else {
        var noTypes : array<LLVMOpaqueType?>
        var b2Types <- [te.vwi8, te.vwi8]
        if (te.dotKind != DOT_VPDPBSSD && te.bias == 0) {
            // the sign-trick machinery (|w| via llvm.abs, sign apply via VPSIGNB) — bias128 needs neither
            let absId = LLVMLookupIntrinsicID("llvm.abs")
            var absTypes <- [te.vwi8]
            te.abs_decl = LLVMGetIntrinsicDeclaration(mod, absId, absTypes)
            if (te.abs_decl == null) return false
            var absArgTypes <- [te.vwi8, te.types.t_int1]
            te.abs_ty = LLVMFunctionType(te.vwi8, absArgTypes)
            if (te.width == 256) {
                let psId = LLVMLookupIntrinsicID("llvm.x86.avx2.psign.b")
                te.psign_decl = LLVMGetIntrinsicDeclaration(mod, psId, noTypes)
                if (te.psign_decl == null) return false
                te.psign_ty = LLVMFunctionType(te.vwi8, b2Types)
            }
        }
        if (te.bias != 0) {
            // the gemv inline-bsum reduce (the tile reads the bsums plane instead)
            let redId = LLVMLookupIntrinsicID("llvm.vector.reduce.add")
            var redTypes <- [te.vni32]
            te.reduce_decl = LLVMGetIntrinsicDeclaration(mod, redId, redTypes)
            if (te.reduce_decl == null) return false
            var redArgTypes <- [te.vni32]
            te.reduce_ty = LLVMFunctionType(te.types.t_int32, redArgTypes)
        }
        te.pf = p.pf
        if (te.pf != 0) {
            var pty = LLVMPointerType(te.types.t_int8, 0u)
            var pfTypes <- [pty]
            te.prefetch_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.prefetch"), pfTypes)
            if (te.prefetch_decl == null) return false
            var pfArgTypes <- [pty, te.types.t_int32, te.types.t_int32, te.types.t_int32]
            te.prefetch_ty = LLVMFunctionType(te.types.t_void, pfArgTypes)
        }
        te.vbmi = p.grid == "vbmi"
        if (te.vbmi) {
            var b3Types <- [te.vwi8, te.vwi8, te.vwi8]
            te.permi2b_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.avx512.vpermi2var.qi.512"), noTypes)
            te.mshift_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.avx512.pmultishift.qb.512"), noTypes)
            te.shufb_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.avx512.pshuf.b.512"), noTypes)
            if (te.permi2b_decl == null || te.mshift_decl == null || te.shufb_decl == null) return false
            te.permi2b_ty = LLVMFunctionType(te.vwi8, b3Types)
            te.mshift_ty = LLVMFunctionType(te.vwi8, b2Types)
            te.shufb_ty = LLVMFunctionType(te.vwi8, b2Types)
        } elif (te.q20Spread == Q20_MSHIFT) {
            te.mshift_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.avx512.pmultishift.qb.512"), noTypes)
            if (te.mshift_decl == null) return false
            te.mshift_ty = LLVMFunctionType(te.vwi8, b2Types)
        }
        if (te.dotKind == DOT_MADDUBS) {
            let maddId = LLVMLookupIntrinsicID(te.width == 256 ? "llvm.x86.avx2.pmadd.ub.sw" : "llvm.x86.avx512.pmaddubs.w.512")
            te.madd_decl = LLVMGetIntrinsicDeclaration(mod, maddId, noTypes)
            if (te.madd_decl == null) return false
            var vhi16 = LLVMVectorType(te.types.t_int16, uint(te.width / 16))
            te.madd_ty = LLVMFunctionType(vhi16, b2Types)
            let maddwdId = LLVMLookupIntrinsicID(te.width == 256 ? "llvm.x86.avx2.pmadd.wd" : "llvm.x86.avx512.pmaddw.d.512")
            te.maddwd_decl = LLVMGetIntrinsicDeclaration(mod, maddwdId, noTypes)
            if (te.maddwd_decl == null) return false
            var w2Types <- [vhi16, vhi16]
            te.maddwd_ty = LLVMFunctionType(te.vni32, w2Types)
        } else {
            let dpId = LLVMLookupIntrinsicID(te.dotKind == DOT_VPDPBSSD ? "llvm.x86.avx2.vpdpbssd.256"
                : (te.width == 256 ? "llvm.x86.avx512.vpdpbusd.256" : "llvm.x86.avx512.vpdpbusd.512"))
            te.dp_decl = LLVMGetIntrinsicDeclaration(mod, dpId, noTypes)
            if (te.dp_decl == null) return false
            var dpArgTypes <- [te.vni32, te.vwi8, te.vwi8]
            te.dp_ty = LLVMFunctionType(te.vni32, dpArgTypes)
        }
        if (needMx4) {
            let shId = LLVMLookupIntrinsicID(te.width == 256 ? "llvm.x86.avx2.pshuf.b" : "llvm.x86.avx512.pshuf.b.512")
            te.pshuf_decl = LLVMGetIntrinsicDeclaration(mod, shId, noTypes)
            if (te.pshuf_decl == null) return false
            te.pshuf_ty = LLVMFunctionType(te.vwi8, b2Types)
        }
        if (te.kq == 21 && !setup_trit_rails(te, mod, p, te.vwi8)) return false
    }
    if (needMx4) {
        // the nibble codebook as a constant vector (mx4: doubled e2m1; kq 44 / 45 / iq4nl32: kvalues_iq4nl; kq 35: the iq3s4 odd values) - no runtime table pointer; broadcast per 16-byte lane on x64
        let lut = te.q40 ? q40_lut() : (te.kq == 44 || te.kq == 45 || te.iq4nl32 ? iq4nl_lut() : (te.kq == 35 ? iq3s4_lut() : mx4_lut()))
        te.lut = codebook_lut(te, lut, te.dotKind == DOT_SDOT ? 1 : te.width / 128)
    }
    return true
}

//! a 16-entry codebook as a constant vector, repeated `lanes` times (pshufb looks up per 16-byte lane)
def private codebook_lut(te : TileEmit; lut : int8[16]; lanes : int) : LLVMOpaqueValue? {
    var elems : array<LLVMOpaqueValue?>
    elems |> reserve(16 * lanes)
    for (_lane in range(lanes)) {
        for (v in lut) {
            elems |> push(LLVMConstInt(te.types.t_int8, uint64(int(v) & 255), 0))
        }
    }
    return LLVMConstVector(array_data_ptr(elems), uint(16 * lanes))
}

// AMX machinery for the TMUL tile: virtual-tile x86_amx values via the .internal intrinsics
// (LLVM's codegen-prep materializes tmm allocation/ldtilecfg). A latch perm swaps in the
// RAW immediate-tmm intrinsics instead — fixed register plan, no backend config ops.
def private setup_amx_emit(var te : TileEmit; var gc : LlvmCodeCtx; p : TilePerm) : bool {
    let bf16 = dot_kind(p.dotPrim) == DOT_AMX_BF16
    let raw = p.latch != 0 || bf16
    te.builder = gc.jit.builder
    te.types = gc.jit.types
    te.target_features = gc.jit.target.features
    te.dotKind = bf16 ? DOT_AMX_BF16 : DOT_AMX
    te.interleave = 16
    te.rv = 16
    te.rawTiles = raw
    te.bias = p.bias
    te.vni32 = LLVMVectorType(te.types.t_int32, 16u)
    te.vnf32 = LLVMVectorType(te.types.t_float, 16u)
    te.vni16 = LLVMVectorType(te.types.t_int16, 16u)
    te.vnf16 = LLVMVectorType(LLVMHalfTypeInContext(gc.jit.ctx), 16u)
    let mod = LLVMGetGlobalParent(gc.impl)
    var noTypes : array<LLVMOpaqueType?>
    var ptrTy = te.types->LLVMVoidPtrType()
    if (raw) {
        te.tload_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.tileloadd64"), noTypes)
        te.tdp_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID(bf16 ? "llvm.x86.tdpbf16ps" : (p.bias != 0 ? "llvm.x86.tdpbsud" : "llvm.x86.tdpbssd")), noTypes)
        te.tstore_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.tilestored64"), noTypes)
        te.tzero_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.tilezero"), noTypes)
        if (te.tload_decl == null || te.tdp_decl == null || te.tstore_decl == null || te.tzero_decl == null) {
            return false      // belt — perm_declines already gated the same decls
        }
        var loadArgs <- [te.types.t_int8, ptrTy, te.types.t_int64]
        te.tload_ty = LLVMFunctionType(te.types.t_void, loadArgs)
        var dpArgs <- [te.types.t_int8, te.types.t_int8, te.types.t_int8]
        te.tdp_ty = LLVMFunctionType(te.types.t_void, dpArgs)
        var storeArgs <- [te.types.t_int8, ptrTy, te.types.t_int64]
        te.tstore_ty = LLVMFunctionType(te.types.t_void, storeArgs)
        var zeroArgs <- [te.types.t_int8]
        te.tzero_ty = LLVMFunctionType(te.types.t_void, zeroArgs)
        return true
    }
    te.t_amx = LLVMX86AMXTypeInContext(gc.jit.ctx)
    if (te.t_amx == null) return false
    te.tload_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.tileloadd64.internal"), noTypes)
    te.tdp_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID(p.bias != 0 ? "llvm.x86.tdpbsud.internal" : "llvm.x86.tdpbssd.internal"), noTypes)
    te.tstore_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.tilestored64.internal"), noTypes)
    te.tzero_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.tilezero.internal"), noTypes)
    if (te.tload_decl == null || te.tdp_decl == null || te.tstore_decl == null || te.tzero_decl == null) {
        return false      // belt — perm_declines already gated the same decls
    }
    var loadArgs <- [te.types.t_int16, te.types.t_int16, ptrTy, te.types.t_int64]
    te.tload_ty = LLVMFunctionType(te.t_amx, loadArgs)
    var dpArgs <- [te.types.t_int16, te.types.t_int16, te.types.t_int16, te.t_amx, te.t_amx, te.t_amx]
    te.tdp_ty = LLVMFunctionType(te.t_amx, dpArgs)
    var storeArgs <- [te.types.t_int16, te.types.t_int16, ptrTy, te.types.t_int64, te.t_amx]
    te.tstore_ty = LLVMFunctionType(te.types.t_void, storeArgs)
    var zeroArgs <- [te.types.t_int16, te.types.t_int16]
    te.tzero_ty = LLVMFunctionType(te.t_amx, zeroArgs)
    return true
}

// The raw register plan (latch perms): C tiles tmm0-3 by (r·nt+ts), A tiles tmm4+ts,
// B tiles tmm6+r; the cfg companion's palette sets exactly these shapes (C 16×64, A 16×32,
// B 8×64). Internal-SSA perms ignore the plan — the backend allocates tmm itself.
def private amx_tmm(te : TileEmit; v : int) : LLVMOpaqueValue? =>
    LLVMConstInt(te.types.t_int8, uint64(v), 0)

// one B-plane tile load: internal returns the virtual tile; raw loads into tmm6+r, null result
def private amx_load_b(var te : TileEmit; r : int; var wp : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    if (te.rawTiles) {
        var largs <- [amx_tmm(te, 6 + r), wp, te.types->ConstI64(64ul)]
        LLVMBuildCall2(b, te.tload_ty, te.tload_decl, largs, "")
        return null
    }
    var largs <- [te.types->ConstI16(int16(8)), te.types->ConstI16(int16(64)), wp, te.types->ConstI64(64ul)]
    return LLVMBuildCall2(b, te.tload_ty, te.tload_decl, largs, name)
}

// one A-activation tile load (stride = n): internal virtual tile; raw into tmm4+ts
def private amx_load_a(var te : TileEmit; ts : int; var xp, n : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    if (te.rawTiles) {
        var largs <- [amx_tmm(te, 4 + ts), xp, n]
        LLVMBuildCall2(b, te.tload_ty, te.tload_decl, largs, "")
        return null
    }
    var largs <- [te.types->ConstI16(int16(16)), te.types->ConstI16(int16(32)), xp, n]
    return LLVMBuildCall2(b, te.tload_ty, te.tload_decl, largs, name)
}

// one C chain head: zero + TDPBSSD. Internal returns the dotted virtual tile; raw runs on
// tmm(r·nt+ts) in place, null result
def private amx_dot(var te : TileEmit; nt, r, ts : int; var av, bv : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    if (te.rawTiles) {
        var zargs <- [amx_tmm(te, r * nt + ts)]
        LLVMBuildCall2(b, te.tzero_ty, te.tzero_decl, zargs, "")
        var dargs <- [amx_tmm(te, r * nt + ts), amx_tmm(te, 4 + ts), amx_tmm(te, 6 + r)]
        LLVMBuildCall2(b, te.tdp_ty, te.tdp_decl, dargs, "")
        return null
    }
    var zargs <- [te.types->ConstI16(int16(16)), te.types->ConstI16(int16(64))]
    var cz = LLVMBuildCall2(b, te.tzero_ty, te.tzero_decl, zargs, "cz")
    var dargs <- [te.types->ConstI16(int16(16)), te.types->ConstI16(int16(64)), te.types->ConstI16(int16(32)), cz, av, bv]
    return LLVMBuildCall2(b, te.tdp_ty, te.tdp_decl, dargs, "cd")
}

// spill one C tile to scratch (stride 64)
def private amx_store(var te : TileEmit; nt, r, ts : int; var cd, reg : LLVMOpaqueValue?) {
    let b = te.builder
    if (te.rawTiles) {
        var sargs <- [amx_tmm(te, r * nt + ts), reg, te.types->ConstI64(64ul)]
        LLVMBuildCall2(b, te.tstore_ty, te.tstore_decl, sargs, "")
        return
    }
    var sargs <- [te.types->ConstI16(int16(16)), te.types->ConstI16(int16(64)), reg, te.types->ConstI64(64ul), cd]
    LLVMBuildCall2(b, te.tstore_ty, te.tstore_decl, sargs, "")
}

// The TMUL batch tile: one call covers 16·nt tokens × nt grp16 row-groups (nt = nrsplit).
// Per 32-k block: nt B/A tile loads, nt² tilezero->TDPBSSD->tilestore-to-scratch, then the
// scale fold f32-accumulates INTO yp — yp IS the k-loop accumulator (no register holds 32×32 f32 across blocks).
def private emit_amx_tile(var gc : LlvmCodeCtx; p : TilePerm; f16s : bool) : bool { // nolint:STYLE038 — the AMX tile body is barrier-coupled; phases share tile registers
    var te = TileEmit(sgF16 = f16s)
    if (!setup_amx_emit(te, gc, p)) return false
    let b = gc.jit.builder
    let nt = p.nrsplit
    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    var head = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "head")
    var body = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "body")
    var after = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "after")

    LLVMPositionBuilderAtEnd(b, entry)
    var yp = LLVMGetParam(gc.impl, 0u)
    var wg = LLVMGetParam(gc.impl, 1u)
    var sg = LLVMGetParam(gc.impl, 2u)
    var xqp = LLVMGetParam(gc.impl, 3u)
    var xsp = LLVMGetParam(gc.impl, 4u)
    var xbsp = LLVMGetParam(gc.impl, 5u)
    var n = LLVMGetParam(gc.impl, 6u)
    var d = LLVMGetParam(gc.impl, 7u)
    var g = LLVMGetParam(gc.impl, 8u)
    var t0 = LLVMGetParam(gc.impl, 9u)
    var nb = LLVMBuildSDiv(b, n, te.types->ConstI64(32ul), "nb")
    var col = LLVMBuildMul(b, g, te.types->ConstI64(16ul), "col")
    // C spill: one 16×64 tile region, reused per (token tile, row group) fold
    var scratch = LLVMBuildArrayAlloca(b, te.types.t_int8, te.types->ConstI64(1024ul), "cspill")
    LLVMSetAlignment(scratch, 64u)
    var n16 = LLVMBuildMul(b, n, te.types->ConstI64(16ul), "n16")
    var nb16 = LLVMBuildMul(b, nb, te.types->ConstI64(16ul), "nb16")
    var wplane : LLVMOpaqueValue? [2]     // adjacent row-group planes (+16·n each)
    var sgoff : LLVMOpaqueValue? [2]      // their scale-region offsets (+16·nb floats)
    var xbase : LLVMOpaqueValue? [2]      // A tile activation bases (rows t0 + ts·16 ..)
    for (r in range(nt)) {
        wplane[r] = r == 0 ? wg : LLVMBuildGEP2(b, te.types.t_int8, wg, n16, "wplane{r}")
        sgoff[r] = r == 0 ? LLVMConstNull(te.types.t_int64) : nb16
    }
    for (ts in range(nt)) {
        var trow = ts == 0 ? t0 : LLVMBuildAdd(b, t0, te.types->ConstI64(uint64(ts * 16)), "")
        xbase[ts] = LLVMBuildGEP2(b, te.types.t_int8, xqp, LLVMBuildMul(b, trow, n, ""), "xbase{ts}")
    }
    // fold bases: y rows start at t0·d + col, xs/xbs rows at t0·nb, walked with running pointers (see amx_fold_tile)
    var ybase = LLVMBuildGEP2(b, te.types.t_float, yp, LLVMBuildAdd(b, LLVMBuildMul(b, t0, d, ""), col, ""), "ybase")
    var xsbase = LLVMBuildGEP2(b, te.types.t_float, xsp, LLVMBuildMul(b, t0, nb, ""), "xsbase")
    var xbsbase : LLVMOpaqueValue?
    if (te.bias != 0) {
        xbsbase = LLVMBuildGEP2(b, te.types.t_int32, xbsp, LLVMBuildMul(b, t0, nb, ""), "xbsbase")
    }
    var zrow = ybase
    for (t in range(16 * nt)) {
        if (t != 0) {
            zrow = LLVMBuildGEP2(b, te.types.t_float, zrow, d, "zr{t}")
        }
        for (r in range(nt)) {
            var zp = r == 0 ? zrow : LLVMBuildGEP2(b, te.types.t_float, zrow, te.types->ConstI64(uint64(r * 16)), "")
            LLVMBuildStoreAligned(b, LLVMConstNull(te.vnf32), zp, 4u)
        }
    }
    LLVMBuildBr(b, head)

    LLVMPositionBuilderAtEnd(b, head)
    var biPhi = LLVMBuildPhi(b, te.types.t_int64, "bi")
    var entryVals <- [LLVMConstNull(te.types.t_int64)]
    var entryBlocks <- [entry]
    LLVMAddIncoming(biPhi, entryVals, entryBlocks)
    var more = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, biPhi, nb, "more")
    LLVMBuildCondBr(b, more, body, after)

    LLVMPositionBuilderAtEnd(b, body)
    // B tiles: block bi is a contiguous 512-byte region per group plane (8 k-groups × 16×4)
    var wboff = LLVMBuildMul(b, biPhi, te.types->ConstI64(512ul), "wboff")
    var Bs : LLVMOpaqueValue? [2]
    for (r in range(nt)) {
        var wp2 = LLVMBuildGEP2(b, te.types.t_int8, wplane[r], wboff, "wb{r}")
        Bs[r] = amx_load_b(te, r, wp2, "bt{r}")
    }
    var xoff = LLVMBuildMul(b, biPhi, te.types->ConstI64(32ul), "xoff")
    var As : LLVMOpaqueValue? [2]
    for (ts in range(nt)) {
        var xp2 = LLVMBuildGEP2(b, te.types.t_int8, xbase[ts], xoff, "xa{ts}")
        As[ts] = amx_load_a(te, ts, xp2, n, "at{ts}")
    }
    var bi16 = LLVMBuildMul(b, biPhi, te.types->ConstI64(16ul), "bi16")
    for (r in range(nt)) {
        // ws_vec: the block's 16 group scales, mr-contiguous in the grp plane — one zmm
        var sidx = r == 0 ? bi16 : LLVMBuildAdd(b, bi16, sgoff[r], "")
        var ws = load_scale_vec(te, sg, sidx, "ws{r}")
        for (ts in range(nt)) {
            var cd = amx_dot(te, nt, r, ts, As[ts], Bs[r])
            amx_store(te, nt, r, ts, cd, scratch)
            amx_fold_tile(te, scratch, biPhi, ws, r, ts, ybase, d, xsbase, xbsbase, nb)
        }
    }
    var biNext = LLVMBuildAdd(b, biPhi, te.types->ConstI64(1ul), "binext")
    LLVMBuildBr(b, head)
    var bodyVals <- [biNext]
    var bodyBlocks <- [body]
    LLVMAddIncoming(biPhi, bodyVals, bodyBlocks)

    LLVMPositionBuilderAtEnd(b, after)
    LLVMBuildRetVoid(b)
    return true
}

// Fold ONE spilled C tile into yp: cvt(i32 row)·ws·splat(xs[t][bi]) accumulated (the serial
// tile's fold order). Addressing uses RUNNING POINTERS, not precomputed arrays — those spilled
// ~140 movq reloads/k-iteration, 28% of the steady loop (2026-07-09 census).
def private amx_fold_tile(var te : TileEmit; var region, bi, ws : LLVMOpaqueValue?; r, ts : int;
                          var ybase, d, xsbase, xbsbase, nb : LLVMOpaqueValue?) {
    let b = te.builder
    // tile row 0: y at (ts·16)·d + r·16, xs/xbs at (ts·16)·nb + bi — then step d / nb per row
    var yoff = LLVMBuildMul(b, d, te.types->ConstI64(uint64(ts * 16)), "")
    if (r != 0) {
        yoff = LLVMBuildAdd(b, yoff, te.types->ConstI64(uint64(r * 16)), "")
    }
    var yrow = LLVMBuildGEP2(b, te.types.t_float, ybase, yoff, "yr{ts}_{r}")
    var xoff = LLVMBuildAdd(b, LLVMBuildMul(b, nb, te.types->ConstI64(uint64(ts * 16)), ""), bi, "")
    var xsp = LLVMBuildGEP2(b, te.types.t_float, xsbase, xoff, "xr{ts}")
    var xbp : LLVMOpaqueValue?
    if (te.bias != 0) {
        xbp = LLVMBuildGEP2(b, te.types.t_int32, xbsbase, xoff, "br{ts}")
    }
    for (t16 in range(16)) {
        let t = ts * 16 + t16
        if (t16 != 0) {   // advance one token row: y by d floats, xs/xbs by nb elements
            yrow = LLVMBuildGEP2(b, te.types.t_float, yrow, d, "yr{t}_{r}")
            xsp = LLVMBuildGEP2(b, te.types.t_float, xsp, nb, "xr{t}")
            if (te.bias != 0) {
                xbp = LLVMBuildGEP2(b, te.types.t_int32, xbp, nb, "br{t}")
            }
        }
        var crp = t16 == 0 ? region : LLVMBuildGEP2(b, te.types.t_int8, region, te.types->ConstI64(uint64(t16 * 64)), "")
        var crow = LLVMBuildLoad2Aligned(b, te.vni32, crp, 64u, "c{t}_{r}")
        if (te.bias != 0) {
            var bsv = LLVMBuildLoad2Aligned(b, te.types.t_int32, xbp, 4u, "bsum{t}")
            crow = LLVMBuildAdd(b, crow, splat_i32(te, bsv, "bss{t}"), "cb{t}_{r}")
        }
        var cf = LLVMBuildSIToFP(b, crow, te.vnf32, "cf{t}_{r}")
        var q = LLVMBuildLoad2Aligned(b, te.types.t_float, xsp, 4u, "q{t}")
        var sq = LLVMBuildFMul(b, ws, splat_f32(te, q, "qs{t}"), "")
        var yv = LLVMBuildLoad2Aligned(b, te.vnf32, yrow, 4u, "")
        LLVMBuildStoreAligned(b, fold_fma(te, cf, sq, yv, "f{t}_{r}"), yrow, 4u)
    }
}

// The software-pipelined TMUL batch tile (double-buffered C): same contract as
// emit_amx_tile, but the per-block scale fold is deferred one k-iteration — block bi's
// TDPBSSD spills into C[cur] while block bi−1's fold reads C[pre], overlapping TMUL with the vector fold.
def private emit_amx_tile_pipelined(var gc : LlvmCodeCtx; p : TilePerm; f16s : bool) : bool { // nolint:STYLE037,STYLE038 — the software-pipelined AMX schedule is one register-coupled loop
    var te = TileEmit(sgF16 = f16s)
    if (!setup_amx_emit(te, gc, p)) return false
    let b = gc.jit.builder
    let nt = p.nrsplit
    let ntiles = nt * nt
    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    var head = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "head")
    var body = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "body")
    var after = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "after")

    LLVMPositionBuilderAtEnd(b, entry)
    var yp = LLVMGetParam(gc.impl, 0u)
    var wg = LLVMGetParam(gc.impl, 1u)
    var sg = LLVMGetParam(gc.impl, 2u)
    var xqp = LLVMGetParam(gc.impl, 3u)
    var xsp = LLVMGetParam(gc.impl, 4u)
    var xbsp = LLVMGetParam(gc.impl, 5u)
    var n = LLVMGetParam(gc.impl, 6u)
    var d = LLVMGetParam(gc.impl, 7u)
    var g = LLVMGetParam(gc.impl, 8u)
    var t0 = LLVMGetParam(gc.impl, 9u)
    var nb = LLVMBuildSDiv(b, n, te.types->ConstI64(32ul), "nb")
    var col = LLVMBuildMul(b, g, te.types->ConstI64(16ul), "col")
    // C spill: TWO ntiles-deep tile regions — the double buffer the fold deferral swaps over
    var scratch = LLVMBuildArrayAlloca(b, te.types.t_int8, te.types->ConstI64(uint64(2 * ntiles * 1024)), "cspill")
    LLVMSetAlignment(scratch, 64u)
    var buf1 = LLVMBuildGEP2(b, te.types.t_int8, scratch, te.types->ConstI64(uint64(ntiles * 1024)), "buf1")
    var n16 = LLVMBuildMul(b, n, te.types->ConstI64(16ul), "n16")
    var nb16 = LLVMBuildMul(b, nb, te.types->ConstI64(16ul), "nb16")
    var wplane : LLVMOpaqueValue? [2]     // adjacent row-group planes (+16·n each)
    var sgoff : LLVMOpaqueValue? [2]      // their scale-region offsets (+16·nb floats)
    var xbase : LLVMOpaqueValue? [2]      // A tile activation bases (rows t0 + ts·16 ..)
    for (r in range(nt)) {
        wplane[r] = r == 0 ? wg : LLVMBuildGEP2(b, te.types.t_int8, wg, n16, "wplane{r}")
        sgoff[r] = r == 0 ? LLVMConstNull(te.types.t_int64) : nb16
    }
    for (ts in range(nt)) {
        var trow = ts == 0 ? t0 : LLVMBuildAdd(b, t0, te.types->ConstI64(uint64(ts * 16)), "")
        xbase[ts] = LLVMBuildGEP2(b, te.types.t_int8, xqp, LLVMBuildMul(b, trow, n, ""), "xbase{ts}")
    }
    // fold bases: y rows start at t0·d + col, xs/xbs rows at t0·nb, walked with running pointers (see amx_fold_tile)
    var ybase = LLVMBuildGEP2(b, te.types.t_float, yp, LLVMBuildAdd(b, LLVMBuildMul(b, t0, d, ""), col, ""), "ybase")
    var xsbase = LLVMBuildGEP2(b, te.types.t_float, xsp, LLVMBuildMul(b, t0, nb, ""), "xsbase")
    var xbsbase : LLVMOpaqueValue?
    if (te.bias != 0) {
        xbsbase = LLVMBuildGEP2(b, te.types.t_int32, xbsp, LLVMBuildMul(b, t0, nb, ""), "xbsbase")
    }
    var zrow = ybase
    for (t in range(16 * nt)) {
        if (t != 0) {
            zrow = LLVMBuildGEP2(b, te.types.t_float, zrow, d, "zr{t}")
        }
        for (r in range(nt)) {
            var zp = r == 0 ? zrow : LLVMBuildGEP2(b, te.types.t_float, zrow, te.types->ConstI64(uint64(r * 16)), "")
            LLVMBuildStoreAligned(b, LLVMConstNull(te.vnf32), zp, 4u)
        }
    }
    // peel: block 0's TMUL chain into buf0 (its fold runs in the first loop iteration)
    var Bs, As : LLVMOpaqueValue? [2]
    for (r in range(nt)) {
        Bs[r] = amx_load_b(te, r, wplane[r], "bt0{r}")
    }
    for (ts in range(nt)) {
        As[ts] = amx_load_a(te, ts, xbase[ts], n, "at0{ts}")
    }
    for (r in range(nt)) {
        for (ts in range(nt)) {
            var cd = amx_dot(te, nt, r, ts, As[ts], Bs[r])
            let idx = r * nt + ts
            var reg = idx == 0 ? scratch : LLVMBuildGEP2(b, te.types.t_int8, scratch, te.types->ConstI64(uint64(idx * 1024)), "")
            amx_store(te, nt, r, ts, cd, reg)
        }
    }
    LLVMBuildBr(b, head)

    LLVMPositionBuilderAtEnd(b, head)
    var biPhi = LLVMBuildPhi(b, te.types.t_int64, "bi")
    var cPrePhi = LLVMBuildPhi(b, te.types->LLVMVoidPtrType(), "cpre")
    var cCurPhi = LLVMBuildPhi(b, te.types->LLVMVoidPtrType(), "ccur")
    var entryVals <- [te.types->ConstI64(1ul)]
    var entryBlocks <- [entry]
    LLVMAddIncoming(biPhi, entryVals, entryBlocks)
    var preEntryVals <- [scratch]
    LLVMAddIncoming(cPrePhi, preEntryVals, entryBlocks)
    var curEntryVals <- [buf1]
    LLVMAddIncoming(cCurPhi, curEntryVals, entryBlocks)
    var more = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, biPhi, nb, "more")
    LLVMBuildCondBr(b, more, body, after)

    LLVMPositionBuilderAtEnd(b, body)
    var ii = LLVMBuildSub(b, biPhi, te.types->ConstI64(1ul), "ii")
    var ii16 = LLVMBuildMul(b, ii, te.types->ConstI64(16ul), "ii16")
    // B tiles: block bi is a contiguous 512-byte region per group plane (8 k-groups × 16×4)
    var wboff = LLVMBuildMul(b, biPhi, te.types->ConstI64(512ul), "wboff")
    for (r in range(nt)) {
        var wp2 = LLVMBuildGEP2(b, te.types.t_int8, wplane[r], wboff, "wb{r}")
        Bs[r] = amx_load_b(te, r, wp2, "bt{r}")
    }
    var xoff = LLVMBuildMul(b, biPhi, te.types->ConstI64(32ul), "xoff")
    for (ts in range(nt)) {
        var xp2 = LLVMBuildGEP2(b, te.types.t_int8, xbase[ts], xoff, "xa{ts}")
        As[ts] = amx_load_a(te, ts, xp2, n, "at{ts}")
    }
    for (r in range(nt)) {
        // block bi−1's ws vector — the deferred fold's group scales (one zmm per r plane)
        var sidx = r == 0 ? ii16 : LLVMBuildAdd(b, ii16, sgoff[r], "")
        var ws = load_scale_vec(te, sg, sidx, "ws{r}")
        for (ts in range(nt)) {
            let idx = r * nt + ts
            // the deferral: fold block bi−1's tile from C[pre] while the TMUL chain owns block bi
            var preReg = idx == 0 ? cPrePhi : LLVMBuildGEP2(b, te.types.t_int8, cPrePhi, te.types->ConstI64(uint64(idx * 1024)), "")
            amx_fold_tile(te, preReg, ii, ws, r, ts, ybase, d, xsbase, xbsbase, nb)
            var cd = amx_dot(te, nt, r, ts, As[ts], Bs[r])
            var curReg = idx == 0 ? cCurPhi : LLVMBuildGEP2(b, te.types.t_int8, cCurPhi, te.types->ConstI64(uint64(idx * 1024)), "")
            amx_store(te, nt, r, ts, cd, curReg)
        }
    }
    var biNext = LLVMBuildAdd(b, biPhi, te.types->ConstI64(1ul), "binext")
    LLVMBuildBr(b, head)
    var bodyVals <- [biNext]
    var bodyBlocks <- [body]
    LLVMAddIncoming(biPhi, bodyVals, bodyBlocks)
    var preBodyVals <- [cCurPhi]      // the swap: last-written buffer becomes next pre
    LLVMAddIncoming(cPrePhi, preBodyVals, bodyBlocks)
    var curBodyVals <- [cPrePhi]
    LLVMAddIncoming(cCurPhi, curBodyVals, bodyBlocks)

    LLVMPositionBuilderAtEnd(b, after)
    // final fold: block nb−1's spill, post-swap — cPre holds the last-written buffer
    var iiF = LLVMBuildSub(b, nb, te.types->ConstI64(1ul), "iif")
    var iiF16 = LLVMBuildMul(b, iiF, te.types->ConstI64(16ul), "iif16")
    for (r in range(nt)) {
        var sidx = r == 0 ? iiF16 : LLVMBuildAdd(b, iiF16, sgoff[r], "")
        var ws = load_scale_vec(te, sg, sidx, "wsf{r}")
        for (ts in range(nt)) {
            let idx = r * nt + ts
            var preReg = idx == 0 ? cPrePhi : LLVMBuildGEP2(b, te.types.t_int8, cPrePhi, te.types->ConstI64(uint64(idx * 1024)), "")
            amx_fold_tile(te, preReg, iiF, ws, r, ts, ybase, d, xsbase, xbsbase, nb)
        }
    }
    LLVMBuildRetVoid(b)
    return true
}

// the tile emitter shared by the f32 and f16-scale entries: f16s swaps ONLY the scale-fold
// load (load_scale_vec) — same lattice, same fold order, same shared decline rails
def private tile_gen_impl(var gc : LlvmCodeCtx; f16s : bool) : bool {
    // decline on a foreign signature or any shared rail — the reference body compiles instead
    if (!is_tile_signature(gc.fn)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    if (dot_kind(p.dotPrim) == DOT_AMX) {
        return p.pipe != 0 ? emit_amx_tile_pipelined(gc, p, f16s) : emit_amx_tile(gc, p, f16s)
    }
    if (dot_kind(p.dotPrim) == DOT_AMX_BF16) return emit_amx_bf16_tile(gc, p)
    return emit_vector_tile(gc, p, f16s)
}

//! an amx perm's tile4: four blocks a K-step (a superblock family's step is its superblock), one accumulator slice, the weight stream prefetched - `harness/tile4_race.das` races the shape
[arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#amx-bf16-tile")]
def private tile4_perm(p : TilePerm) : TilePerm {
    var cp = companion_perm(p)
    if (is_amx_kind(dot_kind(p.dotPrim))) {
        cp.kstep = 4
        cp.nrsplit = 4
        cp.pf = 2048
    }
    return cp
}

def private tile4_gen_impl(var gc : LlvmCodeCtx; f16s : bool) : bool {
    if (!is_tile_signature(gc.fn)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    return emit_vector_tile(gc, tile4_perm(p), f16s)
}

def private emit_vector_tile(var gc : LlvmCodeCtx; p : TilePerm; f16s : bool) : bool {
    var te = TileEmit(sgF16 = f16s)
    if (!setup_tile_emit(te, gc, p, false)) return false
    // the bsums plane (−128·Σx i32 per token/block) — built by the wrapper for biased stamps only
    return emit_tile_walk(gc, te, p.nrsplit, p.kstep, 32, "nb", te.bias != 0 ? 32 : 0)
}

//! The 4-token walk every vector tile shares (the 10-argument tile contract): per-token
//! activation, scale and bsum bases in the entry block, then one k-loop slice per nrsplit
//! tokens; `xbsElems` = the weights one bsum covers (0 = no bsum plane).
def private emit_tile_walk(var gc : LlvmCodeCtx; var te : TileEmit; nrsplit, kstep, blockElems : int; nbName : string; xbsElems : int) : bool {
    let b = gc.jit.builder
    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    LLVMPositionBuilderAtEnd(b, entry)
    var sa = SliceArgs(gc_impl = gc.impl, ctx = gc.jit.ctx, kstep = kstep)
    sa.yp = LLVMGetParam(gc.impl, 0u)
    te.wg = LLVMGetParam(gc.impl, 1u)
    te.sg = LLVMGetParam(gc.impl, 2u)
    let xqp = LLVMGetParam(gc.impl, 3u)
    let xsp = LLVMGetParam(gc.impl, 4u)
    let xbsp = LLVMGetParam(gc.impl, 5u)
    let n = LLVMGetParam(gc.impl, 6u)
    sa.d = LLVMGetParam(gc.impl, 7u)
    sa.g = LLVMGetParam(gc.impl, 8u)
    sa.t0 = LLVMGetParam(gc.impl, 9u)
    sa.nb = LLVMBuildSDiv(b, n, te.types->ConstI64(uint64(blockElems)), nbName)
    var xbsStride = sa.nb
    if (xbsElems != 0 && xbsElems != blockElems) {
        xbsStride = LLVMBuildSDiv(b, n, te.types->ConstI64(uint64(xbsElems)), "nb{xbsElems}")
    }
    for (tk in range(4)) {
        var tRow = LLVMBuildAdd(b, sa.t0, te.types->ConstI64(uint64(tk)), "")
        te.x[tk] = LLVMBuildGEP2(b, te.types.t_int8, xqp, LLVMBuildMul(b, tRow, n, ""), "x{tk}")
        te.xs[tk] = LLVMBuildGEP2(b, te.types.t_float, xsp, LLVMBuildMul(b, tRow, sa.nb, ""), "xs{tk}")
        if (xbsElems != 0) {
            te.xbs[tk] = LLVMBuildGEP2(b, te.types.t_int32, xbsp, LLVMBuildMul(b, tRow, xbsStride, ""), "xbs{tk}")
        }
    }
    // one k-loop slice per nrsplit tokens (nrsplit=4: single slice, the M2 shape)
    var pred = entry
    var tokBase = 0
    while (tokBase < 4) {
        pred = emit_slice(te, sa, pred, tokBase, nrsplit, tokBase == 0 ? "" : "_{tokBase}")
        tokBase += nrsplit
    }
    LLVMPositionBuilderAtEnd(b, pred)
    LLVMBuildRetVoid(b)
    return true
}

def private tile_gen(var gc : LlvmCodeCtx) : bool => tile_gen_impl(gc, false)

// the wscale_f16 tile twin (stamped as a companion with the SAME perm): the binary16 group-
// scale plane, widened in the fold load — bit-identical over the plane the halfwords widen to
def private tile_s16_gen(var gc : LlvmCodeCtx) : bool => tile_gen_impl(gc, true)

def private tile4_gen(var gc : LlvmCodeCtx) : bool => tile4_gen_impl(gc, false)

def private tile4_s16_gen(var gc : LlvmCodeCtx) : bool => tile4_gen_impl(gc, true)

def private is_layout_signature(fn : Function const?) : bool => nullary_signature(fn, Type.tInt)

//! an `() : int` companion answering `value` of the perm; it declines via the SAME perm_declines
//! as the tile, so both sides fall back together
def private int_companion(var gc : LlvmCodeCtx; value : block<(p : TilePerm) : int>) : bool {
    if (!is_layout_signature(gc.fn)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    LLVMPositionBuilderAtEnd(gc.jit.builder, entry)
    LLVMBuildRet(gc.jit.builder, gc.jit.types->ConstI32(uint64(invoke(value, p))))
    return true
}

def private layout_gen(var gc : LlvmCodeCtx) : bool =>
    int_companion(gc) $(p) => q8q8_repack_type(p.mr).interleave

def private wbias_gen(var gc : LlvmCodeCtx) : bool => int_companion(gc) $(p) => p.bias

def private kgroup_gen(var gc : LlvmCodeCtx) : bool =>
    int_companion(gc) $(p) => q8q8_repack_type(p.mr, p.bias, kgroup_of(p)).kgroup

def private tokstep_gen(var gc : LlvmCodeCtx) : bool {
    return int_companion(gc) $(p) {
        let dk = dot_kind(p.dotPrim)
        return dk == DOT_AMX_BF16 ? 32 : (dk == DOT_AMX ? 16 * p.nrsplit : 4)
    }
}

def private tileform_gen(var gc : LlvmCodeCtx) : bool =>
    int_companion(gc) $(p) => dot_kind(p.dotPrim) == DOT_AMX_BF16 ? p.nrsplit : 0

//! The bf16-weight tile family: a native bf16 plane packed as the AMX B layout (k-pair rows of
//! sixteen rows, `bf16w_panel_build`) against a bf16 activation plane; the amx_bf16 perm is the
//! TMUL tile over them - the same emitter as the quant families' bf16 leg, the panel already bf16
[arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#amx-bf16-tile")]
def private bf16w_tile_gen(var gc : LlvmCodeCtx) : bool {
    if (!is_tile_signature(gc.fn)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p) || dot_kind(p.dotPrim) != DOT_AMX_BF16) return false
    return emit_amx_bf16_tile(gc, p)
}

def private is_witness_signature(fn : Function const?) : bool => nullary_signature(fn, Type.tBool)

// The witness: `() : bool` — did the stamped family actually EMIT on this target? Reference
// body returns false, generated body returns true, declining via the SAME perm_declines —
// backend selection reads it at SELECTION time (never [init]), never load-selecting a declined stamp.
def private witness_gen(var gc : LlvmCodeCtx) : bool {
    if (!is_witness_signature(gc.fn)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    let b = gc.jit.builder
    LLVMPositionBuilderAtEnd(b, entry)
    if (is_amx_kind(dot_kind(p.dotPrim))) {
        // TMUL executes only after the per-process XTILEDATA grant, so the arch_prctl syscall IS the witness
        let mod = LLVMGetGlobalParent(gc.impl)
        var scTy : LLVMOpaqueType?
        var argTypes <- [gc.jit.types.t_int64, gc.jit.types.t_int64, gc.jit.types.t_int64]
        scTy = LLVMFunctionType(gc.jit.types.t_int64, argTypes)
        var sc = LLVMGetNamedFunction(mod, "syscall")
        if (sc == null) {
            sc = LLVMAddFunction(mod, "syscall", scTy)
        }
        var cargs <- [gc.jit.types->ConstI64(158ul), gc.jit.types->ConstI64(0x1023ul), gc.jit.types->ConstI64(18ul)]
        var rc = LLVMBuildCall2(b, scTy, sc, cargs, "xtile")
        var ok = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, rc, LLVMConstNull(gc.jit.types.t_int64), "ok")
        LLVMBuildRet(b, ok)
    } else {
        LLVMBuildRet(b, LLVMConstInt(gc.jit.types.t_int1, 1ul, 0))
    }
    return true
}

def private is_cfg_signature(fn : Function const?) : bool => nullary_signature(fn, Type.tVoid)

// The tile-config companion: `() : void`. A raw-tmm stamp - an int8 latch=1 perm, every bf16
// perm - carries no per-call config/TILERELEASE, so the batch wrapper calls this once per
// dispatch chunk to LDTILECFG the stamp's static palette. Every other perm is a bare `ret void`.
def private cfg_gen(var gc : LlvmCodeCtx) : bool {
    if (!is_cfg_signature(gc.fn)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    let b = gc.jit.builder
    LLVMPositionBuilderAtEnd(b, entry)
    let dk = dot_kind(p.dotPrim)
    if ((dk == DOT_AMX && p.latch != 0) || dk == DOT_AMX_BF16) {
        let mod = LLVMGetGlobalParent(gc.impl)
        let allTiles16x64 = dk == DOT_AMX_BF16
        let gname = allTiles16x64 ? "dasllama.amx.tilecfg.bf16" : "dasllama.amx.tilecfg"
        var glob = LLVMGetNamedGlobal(mod, gname)
        if (glob == null) {
            // the 64-byte LDTILECFG image: palette 1, colsb u16 at [16+2i], rows u8 at [48+i]
            var cfgb : int[64]
            cfgb[0] = 1
            for (i in range(8)) {
                cfgb[16 + 2 * i] = !allTiles16x64 && (i == 4 || i == 5) ? 32 : 64
                cfgb[48 + i] = !allTiles16x64 && i >= 6 ? 8 : 16
            }
            var elems <- [for (v in cfgb); LLVMConstInt(gc.jit.types.t_int8, uint64(v), 0)]
            glob = const_table_global(mod, gname, gc.jit.types.t_int8, elems)
        }
        var noTypes : array<LLVMOpaqueType?>
        var cfgDecl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.ldtilecfg"), noTypes)
        var cfgArgs <- [gc.jit.types->LLVMVoidPtrType()]
        var cfgTy = LLVMFunctionType(gc.jit.types.t_void, cfgArgs)
        var cargs <- [glob]
        LLVMBuildCall2(b, cfgTy, cfgDecl, cargs, "")
    }
    LLVMBuildRetVoid(b)
    return true
}

def private is_gemv_signature(fn : Function const?) : bool => ptrs_then_i64_signature(fn, 5, 3)

// The GEMV rows-range core: rows [rb, re) of one region, rb/re multiples of the perm's mr,
// group loop INSIDE the function. Per group it's emit_slice with a single token and gkstep
// blocks per K-iteration. Declines via the SAME perm_declines as the tile.
def private gemv_gen_impl(var gc : LlvmCodeCtx; f16s : bool) : bool {
    if (!is_gemv_signature(gc.fn)) return false
    let p0 = parse_perm(gc)
    if (perm_declines(gc, p0)) return false
    let p = companion_perm(p0)

    var te = TileEmit(sgF16 = f16s)
    if (!setup_tile_emit(te, gc, p, false)) return false
    let sgTy = f16s ? gc.jit.types.t_int16 : gc.jit.types.t_float
    return emit_rows_gemv(gc, te, p.gkstep, 32, "nb", false, sgTy, "sg") $(n, nb) => (w = n, s = nb)
}

//! the per-row plane strides of a rows-range GEMV, in the units its GEPs index
typedef RowStrides = tuple<w : LLVMOpaqueValue?; s : LLVMOpaqueValue?>

//! The rows-range walk every GEMV family shares: rows [rb, re) of one region, rb/re multiples of
//! the perm's mr, the group loop inside the function, one single-token emit_slice a group; `xbs`
//! = the bsum-plane argument of the 9-argument contract, `rows` the strides off (n, block count).
def private emit_rows_gemv(var gc : LlvmCodeCtx; var te : TileEmit; kstep, blockElems : int; nbName : string; xbs : bool;
                           sgTy : LLVMOpaqueType?; sgName : string; rows : block<(n, nb : LLVMOpaqueValue?) : RowStrides>) : bool {
    let b = gc.jit.builder
    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    var ghead = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "ghead")
    var gexit = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "gexit")

    // entry: group range off the row range; d=0/t0=0 turn emit_slice's store offset into the absolute row g*mr
    LLVMPositionBuilderAtEnd(b, entry)
    if (kq_is_grid(te.kq)) {
        te.gfn = gc.impl
        te.gctx = gc.jit.ctx
        grid_emit_globals(te, te.kq, LLVMGetGlobalParent(gc.impl))
        te.gridPanel = LLVMBuildAlloca(b, LLVMArrayType(gc.jit.types.t_int8, uint(256 * te.interleave)), "grid.panel")
        LLVMSetAlignment(te.gridPanel, 64u)   // a cache line: at 32, half the width-512 panel loads straddle one
    }
    var sa = SliceArgs(gc_impl = gc.impl, ctx = gc.jit.ctx, kstep = kstep)
    sa.yp = LLVMGetParam(gc.impl, 0u)
    let wp = LLVMGetParam(gc.impl, 1u)
    let sp = LLVMGetParam(gc.impl, 2u)
    te.x[0] = LLVMGetParam(gc.impl, 3u)
    te.xs[0] = LLVMGetParam(gc.impl, 4u)
    let a0 = xbs ? 6u : 5u
    if (xbs) {
        te.xbs[0] = LLVMGetParam(gc.impl, 5u)
    }
    let n = LLVMGetParam(gc.impl, a0)
    let rbv = LLVMGetParam(gc.impl, a0 + 1u)
    let rev = LLVMGetParam(gc.impl, a0 + 2u)
    sa.nb = LLVMBuildSDiv(b, n, te.types->ConstI64(uint64(blockElems)), nbName)
    let strides = invoke(rows, n, sa.nb)
    sa.d = te.types->ConstI64(0ul)
    sa.t0 = te.types->ConstI64(0ul)
    let mrC = te.types->ConstI64(uint64(te.interleave))
    var g0 = LLVMBuildSDiv(b, rbv, mrC, "g0")
    var g1 = LLVMBuildSDiv(b, rev, mrC, "g1")
    var nonempty = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, g0, g1, "any")
    LLVMBuildCondBr(b, nonempty, ghead, gexit)

    // ghead: group phi + weight/scale bases; emit_slice re-enters with zeroed accumulators each group
    LLVMPositionBuilderAtEnd(b, ghead)
    var gPhi = LLVMBuildPhi(b, te.types.t_int64, "g")
    var gEntryVals <- [g0]
    var gEntryBlocks <- [entry]
    LLVMAddIncoming(gPhi, gEntryVals, gEntryBlocks)
    sa.g = gPhi
    var gRow = LLVMBuildMul(b, gPhi, mrC, "grow")
    te.wg = LLVMBuildGEP2(b, te.types.t_int8, wp, LLVMBuildMul(b, gRow, strides.w, ""), "wg")
    te.sg = LLVMBuildGEP2(b, sgTy, sp, LLVMBuildMul(b, gRow, strides.s, ""), sgName)

    var after = emit_slice(te, sa, ghead, 0, 1, "")
    LLVMPositionBuilderAtEnd(b, after)
    var gNext = LLVMBuildAdd(b, gPhi, te.types->ConstI64(1ul), "gnext")
    var more = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, gNext, g1, "more")
    LLVMBuildCondBr(b, more, ghead, gexit)
    var gLoopVals <- [gNext]
    var gLoopBlocks <- [after]
    LLVMAddIncoming(gPhi, gLoopVals, gLoopBlocks)

    LLVMPositionBuilderAtEnd(b, gexit)
    LLVMBuildRetVoid(b)
    return true
}

def private gemv_gen(var gc : LlvmCodeCtx) : bool => gemv_gen_impl(gc, false)

// the wscale_f16 rows-core twin (stamped as a companion with the SAME perm) — see tile_s16_gen
def private gemv_s16_gen(var gc : LlvmCodeCtx) : bool => gemv_gen_impl(gc, true)

//! one block's dot of a weight vector against the activation vector of the same k span, the lanes k chunks: the
//! per-ISA chain of dot_lane with no lane splat (vpdpbssd native s8.s8; vpdpbusd / maddubs the sign trick)
def private rm_dot_vec(var te : TileEmit; var wv, xv : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    var zero = LLVMConstNull(te.vni32)
    if (te.dotKind == DOT_VPDPBSSD || te.bias != 0) {
        return kq_dot_mem(te, zero, wv, xv)
    }
    var uw = abs_w(te, wv, "uw")
    var sx = sign_apply(te, xv, wv)
    return kq_dot_mem(te, zero, uw, sx)
}

//! a 32-byte block vector widened to the 64-byte width with zero in the upper half (the width-512 tail block)
def private rm_widen_block(var te : TileEmit; var v32 : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    var v32ty = LLVMVectorType(te.types.t_int8, 32u)
    let mask <- [for (i in range(64)); i]
    var z32 = LLVMConstNull(v32ty)
    return LLVMBuildShuffleVector(te.builder, te.types, v32, z32, mask, name)
}

//! the ordered float sum of a vector of type `vty`
def private rm_reduce_fadd_ty(var te : TileEmit; gc : LlvmCodeCtx; var vty : LLVMOpaqueType?; var v : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let id = LLVMLookupIntrinsicID("llvm.vector.reduce.fadd")
    var tys <- [vty]
    var mod = LLVMGetGlobalParent(gc.impl)
    var decl = LLVMGetIntrinsicDeclaration(mod, id, tys)
    var ftys <- [te.types.t_float, vty]
    var fty = LLVMFunctionType(te.types.t_float, ftys)
    var negz = LLVMConstReal(te.types.t_float, -0.0lf)
    var args <- [negz, v]
    return LLVMBuildCall2(b, fty, decl, args, name)
}

//! the ordered float sum of a row's accumulator lanes
def private rm_reduce_fadd(var te : TileEmit; gc : LlvmCodeCtx; var v : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? =>
    rm_reduce_fadd_ty(te, gc, te.vnf32, v, name)

//! the ordered float sum of lanes [lane0, lane0 + lanes) of an accumulator - one row of the row-lane form
def private rm_reduce_lanes(var te : TileEmit; gc : LlvmCodeCtx; var v : LLVMOpaqueValue?; lane0, lanes : int; name : string) : LLVMOpaqueValue? {
    let mask <- [for (i in range(lanes)); lane0 + i]
    var sub = LLVMBuildShuffleVector(te.builder, te.types, v, v, mask, "")
    var subty = LLVMVectorType(te.types.t_float, uint(lanes))
    return rm_reduce_fadd_ty(te, gc, subty, sub, name)
}

//! one f16 halfword at byte offset `off` of the row's scale plane, widened
def private rm_f16_at(var te : TileEmit; var base, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var hp = LLVMBuildGEP2(b, te.types.t_int8, base, off, "")
    var h = LLVMBuildLoad2Aligned(b, te.types.t_int16, hp, 1u, "")
    return LLVMBuildFPExt(b, LLVMBuildBitCast(b, h, LLVMHalfTypeInContext(te.gctx), ""), te.types.t_float, name)
}

//! the E8M0 byte at `off` of the row's scale plane as the halved power of two (e8m0_half's bit form)
def private rm_e8m0_at(var te : TileEmit; var base, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var ep = LLVMBuildGEP2(b, te.types.t_int8, base, off, "")
    var e8 = LLVMBuildLoad2Aligned(b, te.types.t_int8, ep, 1u, "")
    var e = LLVMBuildZExt(b, e8, te.types.t_int32, "")
    var lt2 = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntULT, e, te.types->ConstI32(2ul), "")
    var loBits = LLVMBuildShl(b, te.types->ConstI32(uint64(0x00200000)), e, "")
    var hiBits = LLVMBuildShl(b, LLVMBuildSub(b, e, te.types->ConstI32(1ul), ""), te.types->ConstI32(23ul), "")
    var bits = LLVMBuildSelect(b, lt2, loBits, hiBits, "")
    return LLVMBuildBitCast(b, bits, te.types.t_float, name)
}

//! `ue4m3_half_f32` in IR, byte for byte - a byte past 127 included: the value masks bit 7, the 0x7F test reads the raw byte as the reference does
def private ue4m3_half_ir(var te : TileEmit; var v : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v7 = LLVMBuildAnd(b, v, splat_i32n(te, 127), "")
    var norm = LLVMBuildBitCast(b, LLVMBuildAdd(b, LLVMBuildShl(b, v7, splat_i32n(te, 20), ""), splat_i32n(te, int(0x3B800000)), ""), te.vnf32, "")
    var two = splat_f32(te, LLVMConstReal(te.types.t_float, 2.0lf), "")
    var mhalf = splat_f32(te, LLVMConstReal(te.types.t_float, -0.0078125lf), "")
    var sub = fold_fma(te, norm, two, mhalf, "")
    var eZero = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntULT, v7, splat_i32n(te, 8), "")
    var val = LLVMBuildSelect(b, eZero, sub, norm, "")
    var isNan = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, v, splat_i32n(te, 127), "")
    return LLVMBuildSelect(b, isNan, LLVMConstNull(te.vnf32), val, name)
}

def private rm_xs_at(var te : TileEmit; var bi : LLVMOpaqueValue?; t : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var qp = LLVMBuildGEP2(b, te.types.t_float, te.xs[t], bi, "")
    return LLVMBuildLoad2Aligned(b, te.types.t_float, qp, 4u, name)
}

//! the lane vector of a vector's block scales: one block splat, or the two blocks' scalars over the two halves
def private rm_scale_lanes(var te : TileEmit; var s0, s1 : LLVMOpaqueValue?; nblk : int; name : string) : LLVMOpaqueValue? {
    var v0 = splat_to(te, te.vnf32, s0, name)
    return v0 if (nblk < 2)
    var v1 = splat_to(te, te.vnf32, s1, "")
    let half = te.rv / 2
    let mask <- [for (i in range(te.rv)); i < half ? 0 : te.rv]
    return LLVMBuildShuffleVector(te.builder, te.types, v0, v1, mask, name)
}

//! `nblk` blocks' activation bytes of token `t` from block `bi` as one weight-width vector (the tail block zero-widened)
def private rm_x_vec(var te : TileEmit; var bi : LLVMOpaqueValue?; nblk, t : int) : LLVMOpaqueValue? {
    let b = te.builder
    var xoff = LLVMBuildMul(b, bi, te.types->ConstI64(32ul), "xoff")
    if (nblk * 32 == te.width / 8) {
        return rm_x_order(te, load_vec(te, te.vwi8, te.x[t], xoff, "x{t}"), te.width / 8, "xo{t}")
    }
    var v32ty = LLVMVectorType(te.types.t_int8, 32u)
    var x32 = load_vec(te, v32ty, te.x[t], xoff, "xt{t}")
    return rm_x_order(te, rm_widen_block(te, x32, "x64_{t}"), te.width / 8, "xo{t}")
}

//! the q20 shift spread's code order a 16-byte group: byte 4s + t holds element 4t + s (its dword shifts' order)
def private q20_shift_pos(p : int) : int => 4 * (p % 4) + p / 4

//! activation bytes `v` (`lanes` of them) in the order the block's codes take: the shift spread's transposed 16-byte groups,
//! the k order under every other spread and format
def private rm_x_order(var te : TileEmit; var v : LLVMOpaqueValue?; lanes : int; name : string) : LLVMOpaqueValue? {
    return v if (te.q20Spread != Q20_SHIFT)
    let mask <- [for (i in range(lanes)); 16 * (i / 16) + q20_shift_pos(i % 16)]
    return LLVMBuildShuffleVector(te.builder, te.types, v, v, mask, name)
}

let private RM_GEMV_ACC_SETS = 4
let private RM_TILE_ACC_SETS = 2

struct private RmLoopExit {
    bi : LLVMOpaqueValue?
    f : LLVMOpaqueValue? [16]       //! the accumulator sets there, [set x nt + token]
}

//! blocks [bi0, biEnd), `copies` body copies an iteration, each on its own accumulator set - biEnd a multiple of `copies` x `bpv` past bi0; leaves the builder at the loop's exit block
def private rm_block_loop(gc : LlvmCodeCtx; var te : TileEmit; var bi0, biEnd : LLVMOpaqueValue?; bpv, copies, nt : int; paired : bool;
                          var fIn : LLVMOpaqueValue? [16]; tag : string;
                          body : block<(var bi : LLVMOpaqueValue?; nblk : int; paired : bool; var f : LLVMOpaqueValue? [4]) : void>) : RmLoopExit {
    let b = gc.jit.builder
    let i64 = te.types.t_int64
    var pre = LLVMGetInsertBlock(b)
    var head = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "{tag}head")
    var bbody = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "{tag}body")
    var exit = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "{tag}exit")
    LLVMBuildBr(b, head)
    LLVMPositionBuilderAtEnd(b, head)
    var biPhi = LLVMBuildPhi(b, i64, "{tag}bi")
    var biEntryVals <- [bi0]
    var biEntryBlocks <- [pre]
    LLVMAddIncoming(biPhi, biEntryVals, biEntryBlocks)
    var fPhi : LLVMOpaqueValue? [16]
    for (k in range(copies * nt)) {
        fPhi[k] = LLVMBuildPhi(b, te.vnf32, "{tag}f{k}")
        var fEntryVals <- [fIn[k]]
        var fEntryBlocks <- [pre]
        LLVMAddIncoming(fPhi[k], fEntryVals, fEntryBlocks)
    }
    var more = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, biPhi, biEnd, "{tag}more")
    LLVMBuildCondBr(b, more, bbody, exit)
    LLVMPositionBuilderAtEnd(b, bbody)
    var fNext : LLVMOpaqueValue? [16]
    for (u in range(copies)) {
        var fcur : LLVMOpaqueValue? [4]
        for (t in range(nt)) {
            fcur[t] = fPhi[u * nt + t]
        }
        var bu = u == 0 ? biPhi : LLVMBuildAdd(b, biPhi, te.types->ConstI64(uint64(u * bpv)), "")
        invoke(body, bu, bpv, paired, fcur)
        for (t in range(nt)) {
            fNext[u * nt + t] = fcur[t]
        }
    }
    var biNext = LLVMBuildAdd(b, biPhi, te.types->ConstI64(uint64(copies * bpv)), "{tag}binext")
    var bodyEnd = LLVMGetInsertBlock(b)
    LLVMBuildBr(b, head)
    var biLoopVals <- [biNext]
    var biLoopBlocks <- [bodyEnd]
    LLVMAddIncoming(biPhi, biLoopVals, biLoopBlocks)
    for (k in range(copies * nt)) {
        var fLoopVals <- [fNext[k]]
        var fLoopBlocks <- [bodyEnd]
        LLVMAddIncoming(fPhi[k], fLoopVals, fLoopBlocks)
    }
    LLVMPositionBuilderAtEnd(b, exit)
    var r = RmLoopExit(bi = biPhi)
    for (k in range(copies * nt)) {
        r.f[k] = fPhi[k]
    }
    return r
}


//! the row loop of the walk: rows [r0, r1) `rstep` a group - the row-lane form (`paired`: a 128-bit lane a row's half
//! block, the rows' plane bases in te.rm_wg / te.rm_sg) or a row alone (`bpv` blocks a vector) - the blocks under `body`,
//! one ordered sum a row and token; leaves the builder at the loop's exit block
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#row-major-walk")]
def private rm_rows_loop(var gc : LlvmCodeCtx; var te : TileEmit; var r0, r1 : LLVMOpaqueValue?; rstep, bpv, nt : int; tile : bool; // nolint:STYLE037,STYLE038 - the row loop, the block loops and their folds are one walk
                         var rev, yp, wp, sp, qrow, srowb, nb : LLVMOpaqueValue?; paired : bool;
                         body : block<(var bi : LLVMOpaqueValue?; nblk : int; paired : bool; var f : LLVMOpaqueValue? [4]) : void>) {
    let b = gc.jit.builder
    let i64 = te.types.t_int64
    let tag = paired ? "p" : "s"
    var rhead = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "{tag}rhead")
    var rbody = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "{tag}rbody")
    var rdone = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "{tag}rdone")
    var pre = LLVMGetInsertBlock(b)
    var any = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, r0, r1, "{tag}any")
    LLVMBuildCondBr(b, any, rhead, rdone)

    LLVMPositionBuilderAtEnd(b, rhead)
    var rPhi = LLVMBuildPhi(b, i64, "r")
    var rEntryVals <- [r0]
    var rEntryBlocks <- [pre]
    LLVMAddIncoming(rPhi, rEntryVals, rEntryBlocks)
    LLVMBuildBr(b, rbody)

    LLVMPositionBuilderAtEnd(b, rbody)
    te.wg = LLVMBuildGEP2(b, te.types.t_int8, wp, LLVMBuildMul(b, rPhi, qrow, ""), "wrow")
    te.sg = LLVMBuildGEP2(b, te.types.t_int8, sp, LLVMBuildMul(b, rPhi, srowb, ""), "srow")
    if (paired) {
        te.rm_wg[0] = te.wg
        te.rm_sg[0] = te.sg
        for (i in range(1, rstep)) {
            var ri = LLVMBuildAdd(b, rPhi, te.types->ConstI64(uint64(i)), "")
            te.rm_wg[i] = LLVMBuildGEP2(b, te.types.t_int8, wp, LLVMBuildMul(b, ri, qrow, ""), "wrow{i}")
            te.rm_sg[i] = LLVMBuildGEP2(b, te.types.t_int8, sp, LLVMBuildMul(b, ri, srowb, ""), "srow{i}")
        }
    }
    let picked = nt == 1 ? RM_GEMV_ACC_SETS : (te.dotKind == DOT_SDOT ? 1 : RM_TILE_ACC_SETS)
    let asked = te.rm_acc_sets
    let nacc = asked <= 0 ? picked : (nt == 1 || asked < RM_TILE_ACC_SETS ? asked : RM_TILE_ACC_SETS)
    var fZero : LLVMOpaqueValue? [16]
    for (k in range(nacc * nt)) {
        fZero[k] = LLVMConstNull(te.vnf32)
    }
    let ustep = bpv * nacc
    var nbU = ustep == 1 ? nb : LLVMBuildSub(b, nb, LLVMBuildSRem(b, nb, te.types->ConstI64(uint64(ustep)), ""), "nbu")
    var e1 = rm_block_loop(gc, te, LLVMConstNull(i64), nbU, bpv, nacc, nt, paired, fZero, "{tag}u", body)
    var fSets = e1.f
    var curBi = e1.bi
    if (nacc > 1) {
        var nbFull = bpv == 1 ? nb : LLVMBuildSub(b, nb, LLVMBuildSRem(b, nb, te.types->ConstI64(uint64(bpv)), ""), "nbfull")
        var fIn0 : LLVMOpaqueValue? [16]
        for (t in range(nt)) {
            fIn0[t] = e1.f[t]
        }
        var e2 = rm_block_loop(gc, te, e1.bi, nbFull, bpv, 1, nt, paired, fIn0, "{tag}r", body)
        for (t in range(nt)) {
            fSets[t] = e2.f[t]
        }
        curBi = e2.bi
    }
    var btail = LLVMGetInsertBlock(b)
    var bfold = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "{tag}bfold")
    var fTail : LLVMOpaqueValue? [4]
    for (t in range(nt)) {
        fTail[t] = fSets[t]
    }
    if (bpv == 2) {
        var tailOn = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, curBi, nb, "tail")
        var tbody = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "{tag}tbody")
        LLVMBuildCondBr(b, tailOn, tbody, bfold)
        LLVMPositionBuilderAtEnd(b, tbody)
        var fT : LLVMOpaqueValue? [4]
        for (t in range(nt)) {
            fT[t] = fSets[t]
        }
        invoke(body, curBi, 1, paired, fT)
        var tailEnd = LLVMGetInsertBlock(b)
        LLVMBuildBr(b, bfold)
        LLVMPositionBuilderAtEnd(b, bfold)
        for (t in range(nt)) {
            var fFold = LLVMBuildPhi(b, te.vnf32, "ffold{t}")
            var foldVals <- [fSets[t], fT[t]]
            var foldBlocks <- [btail, tailEnd]
            LLVMAddIncoming(fFold, foldVals, foldBlocks)
            fTail[t] = fFold
        }
    } else {
        LLVMBuildBr(b, bfold)
        LLVMPositionBuilderAtEnd(b, bfold)
    }
    for (u in range(1, nacc)) {
        for (t in range(nt)) {
            fTail[t] = LLVMBuildFAdd(b, fTail[t], fSets[u * nt + t], "fsum{t}_{u}")
        }
    }

    for (t in range(nt)) {
        var ybase : LLVMOpaqueValue?
        if (tile) {
            ybase = LLVMBuildMul(b, te.types->ConstI64(uint64(t)), rev, "")
        }
        if (paired) {   //! a row's lanes are one 128-bit group of the accumulator
            let g = te.rv / rstep
            for (i in range(rstep)) {
                var y = rm_reduce_lanes(te, gc, fTail[t], i * g, g, "y{t}_{i}")
                var ri = i == 0 ? rPhi : LLVMBuildAdd(b, rPhi, te.types->ConstI64(uint64(i)), "")
                var yi = tile ? LLVMBuildAdd(b, ybase, ri, "") : ri
                var ypr = LLVMBuildGEP2(b, te.types.t_float, yp, yi, "")
                LLVMBuildStore(b, y, ypr)
            }
        } else {
            var y = rm_reduce_fadd(te, gc, fTail[t], "y{t}")
            var yi = tile ? LLVMBuildAdd(b, ybase, rPhi, "") : rPhi
            var ypr = LLVMBuildGEP2(b, te.types.t_float, yp, yi, "")
            LLVMBuildStore(b, y, ypr)
        }
    }
    var rNext = LLVMBuildAdd(b, rPhi, te.types->ConstI64(uint64(rstep)), "rnext")
    var rMore = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, rNext, r1, "rmore")
    var foldEnd = LLVMGetInsertBlock(b)
    var rBack = LLVMBuildCondBr(b, rMore, rhead, rdone)
    if (!te.rm_row_jam) {
        attach_loop_flags(te.gctx, rBack, ["llvm.loop.unroll_and_jam.disable"])
    }
    var rLoopVals <- [rNext]
    var rLoopBlocks <- [foldEnd]
    LLVMAddIncoming(rPhi, rLoopVals, rLoopBlocks)
    LLVMPositionBuilderAtEnd(b, rdone)
}

//! the IR scale-plane byte offset of block count `blk` (`kq_soff`): the one multiply where a scale unit serves one block
def private emit_soff(b : LLVMOpaqueBuilder?; var te : TileEmit; var blk : LLVMOpaqueValue?; ssb, sgroup : int64; name : string) : LLVMOpaqueValue? {
    var unit = sgroup == 1l ? blk : LLVMBuildSDiv(b, blk, te.types->ConstI64(uint64(sgroup)), "")
    return LLVMBuildMul(b, unit, te.types->ConstI64(uint64(ssb)), name)
}

//! the activation row as `np` (4 or 8) byte planes in the kernel's frame, a span of 16 x np elements at a time:
//! plane k of a span its sixteen bytes np x j + k, so byte j of a span's sixteen plane bytes meets its element k in
//! plane k (te.x[0]); beside them a span's four sums, one a quarter span (te.xbs[0])
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#plane-gemv")]
def private rm_emit_xplanes(var gc : LlvmCodeCtx; var te : TileEmit; var xq, n : LLVMOpaqueValue?; np : int) {
    let b = gc.jit.builder
    var planes = LLVMBuildArrayAlloca(b, te.types.t_int8, n, "xplanes")
    LLVMSetAlignment(planes, 16u)
    var sums = LLVMBuildArrayAlloca(b, te.types.t_int32, LLVMBuildSDiv(b, n, te.types->ConstI64(uint64(4 * np)), ""), "xsums")
    LLVMSetAlignment(sums, 16u)
    var nspan = LLVMBuildSDiv(b, n, te.types->ConstI64(uint64(16 * np)), "nspan")
    let evens <- [for (i in range(16)); 2 * i]
    let odds <- [for (i in range(16)); 2 * i + 1]
    let half = np / 2
    var ones = const_splat(te.types.t_int8, 16, 1ul)
    emit_count_loop(gc, te, nspan, "xpi") $(var si) {
        var base = LLVMBuildMul(b, si, te.types->ConstI64(uint64(16 * np)), "xpoff")
        var v : LLVMOpaqueValue? [8]
        for (i in range(np)) {
            v[i] = load_v16i8(te, xq, LLVMBuildAdd(b, base, te.types->ConstI64(uint64(16 * i)), ""), "")
        }
        for (_round in range(np == 8 ? 3 : 2)) {   //! log2(np) even / odd byte splits of neighbours leave slot k holding plane k
            var nx : LLVMOpaqueValue? [8]
            for (i in range(half)) {
                nx[i] = LLVMBuildShuffleVector(b, te.types, v[2 * i], v[2 * i + 1], evens, "")
                nx[half + i] = LLVMBuildShuffleVector(b, te.types, v[2 * i], v[2 * i + 1], odds, "")
            }
            for (i in range(np)) {
                v[i] = nx[i]
            }
        }
        var acc = LLVMConstNull(te.vni32)
        for (k in range(np)) {
            var pp = LLVMBuildGEP2(b, te.types.t_int8, planes, LLVMBuildAdd(b, base, te.types->ConstI64(uint64(16 * k)), ""), "")
            LLVMBuildStore(b, v[k], pp)
            var args <- [acc, ones, v[k]]
            acc = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args, "")
        }
        LLVMBuildStore(b, acc, LLVMBuildGEP2(b, te.types.t_int32, sums, LLVMBuildShl(b, si, te.types->ConstI64(2ul), ""), ""))
    }
    te.x[0] = planes
    te.xbs[0] = sums
}

//! one 128-weight q10 span of a row against the activation's bit planes: plane k's sixteen bytes under the sign bytes' bit
//! k as a 0 / -1 lane, so a lane of the dot is minus a block's set-bit sum; the fold takes 2 x set - sum a block under its
//! activation scale and the span's d
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#q10-sign-tests")]
def private rm_q10_plane_span(var te : TileEmit; var bi : LLVMOpaqueValue?; var f : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var w = load_v16i8(te, te.wg, LLVMBuildShl(b, bi, te.types->ConstI64(4ul), ""), "signs")
    var xoff = LLVMBuildShl(b, bi, te.types->ConstI64(7ul), "xoff")
    var acc = LLVMConstNull(te.vni32)
    for (k in range(8)) {
        var bit = const_splat(te.types.t_int8, 16, uint64(1 << k))
        var set = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntNE, LLVMBuildAnd(b, w, bit, ""), LLVMConstNull(te.v16i8), "")
        var xk = load_v16i8(te, te.x[0], LLVMBuildAdd(b, xoff, te.types->ConstI64(uint64(16 * k)), ""), "xk{k}")
        var args <- [acc, LLVMBuildSExt(b, set, te.v16i8, "m{k}"), xk]
        acc = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args, "acc{k}")
    }
    var sp = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[0], LLVMBuildShl(b, bi, te.types->ConstI64(2ul), ""), "")
    var xsum = LLVMBuildLoad2Aligned(b, te.vni32, sp, 16u, "xsum")
    var minus = LLVMBuildAdd(b, LLVMBuildShl(b, acc, splat_i32n(te, 1), ""), xsum, "nisum")
    var qp = LLVMBuildGEP2(b, te.types.t_float, te.xs[0], LLVMBuildShl(b, bi, te.types->ConstI64(2ul), ""), "")
    var xsv = LLVMBuildLoad2Aligned(b, te.vnf32, qp, 4u, "xsv")
    var d = rm_f16_at(te, te.sg, LLVMBuildShl(b, bi, te.types->ConstI64(1ul), ""), "d")
    var dv = LLVMBuildFMul(b, xsv, splat_f32(te, d, ""), "dv")
    return fold_fma(te, LLVMBuildFNeg(b, LLVMBuildSIToFP(b, minus, te.vnf32, ""), ""), dv, f, "fnew")
}

//! one 64-weight q20 span of a row against the activation's four planes: plane k's sixteen bytes under the code bytes'
//! code k, dotted as 0..3; the fold takes the dot less the lane's activation sum (the level is the code less one) a
//! sixteen-weight lane under its block's activation scale and the span's d
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#plane-gemv")]
def private rm_q20_plane_span(var te : TileEmit; var bi : LLVMOpaqueValue?; var f : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var w = load_v16i8(te, te.wg, LLVMBuildShl(b, bi, te.types->ConstI64(4ul), ""), "codes")
    var xoff = LLVMBuildShl(b, bi, te.types->ConstI64(6ul), "xoff")
    var acc = LLVMConstNull(te.vni32)
    var three = const_splat(te.types.t_int8, 16, 3ul)
    for (k in range(4)) {
        var c = LLVMBuildAnd(b, k == 0 ? w : LLVMBuildLShr(b, w, const_splat(te.types.t_int8, 16, uint64(2 * k)), ""), three, "c{k}")
        var xk = load_v16i8(te, te.x[0], LLVMBuildAdd(b, xoff, te.types->ConstI64(uint64(16 * k)), ""), "xk{k}")
        var args <- [acc, c, xk]
        acc = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args, "acc{k}")
    }
    var sp = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[0], LLVMBuildShl(b, bi, te.types->ConstI64(2ul), ""), "")
    var isum = LLVMBuildSub(b, acc, LLVMBuildLoad2Aligned(b, te.vni32, sp, 16u, "xsum"), "isum")
    var qp = LLVMBuildGEP2(b, te.types.t_float, te.xs[0], LLVMBuildShl(b, bi, te.types->ConstI64(1ul), ""), "")
    var xs2 = LLVMBuildLoad2Aligned(b, LLVMVectorType(te.types.t_float, 2u), qp, 4u, "xs2")
    let twice <- [0, 0, 1, 1]
    var xsv = LLVMBuildShuffleVector(b, te.types, xs2, xs2, twice, "xsv")
    var d = rm_f16_at(te, te.sg, LLVMBuildShl(b, bi, te.types->ConstI64(1ul), ""), "d")
    var dv = LLVMBuildFMul(b, xsv, splat_f32(te, d, ""), "dv")
    return fold_fma(te, LLVMBuildSIToFP(b, isum, te.vnf32, ""), dv, f, "fnew")
}

//! the walk every row-major kernel shares: the GEMV (rows [rb, re) against one activation row) and the four-token tile
//! (every row against four rows at a row's stride); the rows `rpv` a vector in the row-lane form where the body has one
//! (a 128-bit lane a row's half block), the rest a row (two 32-blocks a vector at width 512, the odd tail alone)
def private rm_rows_walk(var gc : LlvmCodeCtx; var te : TileEmit; qsb, ssb, sgroup : int64; xbs : bool; belems, nt, rpv : int;
                         body : block<(var bi : LLVMOpaqueValue?; nblk : int; paired : bool; var f : LLVMOpaqueValue? [4]) : void>) : bool {
    let b = gc.jit.builder
    let i64 = te.types.t_int64
    let neon = te.dotKind == DOT_SDOT
    let bpv = (belems != 32 || neon) ? 1 : te.width / 256   //! 32-blocks a weight vector: NEON two half loads a block, x64 one or two; a superblock walks alone
    let tile = nt > 1
    te.rm_row_jam = !target_x64(gc.jit.target)   //! x64: the row loop stays unjammed, whatever the alias hints allow: on zen4 the jam reads slower on six rows it changes, faster on one
    let jamArg = find_arg(gc.ann.arguments, "row_jam")   //! `[llvm_code(..., row_jam = true|false)]` overrides that pick
    if (jamArg is tBool) {
        te.rm_row_jam = jamArg as tBool
    }
    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    LLVMPositionBuilderAtEnd(b, entry)
    var yp = LLVMGetParam(gc.impl, 0u)
    var wp = LLVMGetParam(gc.impl, 1u)
    var sp = LLVMGetParam(gc.impl, 2u)
    var xq = LLVMGetParam(gc.impl, 3u)
    var xsp = LLVMGetParam(gc.impl, 4u)
    let a0 = xbs ? 6u : 5u
    var xbsp : LLVMOpaqueValue?
    if (xbs) {
        xbsp = LLVMGetParam(gc.impl, 5u)
    }
    var n = LLVMGetParam(gc.impl, a0)
    var rbv = tile ? LLVMConstNull(i64) : LLVMGetParam(gc.impl, a0 + 1u)
    var rev = tile ? LLVMGetParam(gc.impl, a0 + 1u) : LLVMGetParam(gc.impl, a0 + 2u)
    var nb = LLVMBuildSDiv(b, n, te.types->ConstI64(uint64(belems)), "nb")
    var n16 = LLVMBuildSDiv(b, n, te.types->ConstI64(16ul), "n16")
    for (t in range(nt)) {
        var tt = te.types->ConstI64(uint64(t))
        te.x[t] = LLVMBuildGEP2(b, te.types.t_int8, xq, LLVMBuildMul(b, tt, n, ""), "xrow{t}")
        te.xs[t] = LLVMBuildGEP2(b, te.types.t_float, xsp, LLVMBuildMul(b, tt, nb, ""), "xsrow{t}")
        if (xbs) {
            te.xbs[t] = LLVMBuildGEP2(b, te.types.t_int32, xbsp, LLVMBuildMul(b, tt, n16, ""), "xbsrow{t}")
        }
    }
    if (te.rm_planes > 0) {
        rm_emit_xplanes(gc, te, xq, n, te.rm_planes)
    }
    var qrow = LLVMBuildMul(b, nb, te.types->ConstI64(uint64(qsb)), "qrowb")
    var srowb = emit_soff(b, te, nb, ssb, sgroup, "srowb")
    te.rm_rpv = rpv
    var nPaired = rbv
    if (rpv > 0) {
        var span = LLVMBuildSub(b, rev, rbv, "span")
        var rem = LLVMBuildSRem(b, span, te.types->ConstI64(uint64(rpv)), "")
        nPaired = LLVMBuildAdd(b, rbv, LLVMBuildSub(b, span, rem, ""), "npaired")
        rm_rows_loop(gc, te, rbv, nPaired, rpv, 1, nt, tile, rev, yp, wp, sp, qrow, srowb, nb, true, body)
    }
    rm_rows_loop(gc, te, nPaired, rev, 1, bpv, nt, tile, rev, yp, wp, sp, qrow, srowb, nb, false, body)
    LLVMBuildRetVoid(b)
    return true
}

//! the rows' 16-byte vectors `l` (te.rm_rpv of them) as one weight-width vector, a 128-bit lane a row
def private rm_cat16(var te : TileEmit; var l : LLVMOpaqueValue? [4]; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let cat32 <- [for (i in range(32)); i]
    var c01 = LLVMBuildShuffleVector(b, te.types, l[0], l[1], cat32, te.rm_rpv == 2 ? name : "")
    return c01 if (te.rm_rpv == 2)
    var c23 = LLVMBuildShuffleVector(b, te.types, l[2], l[3], cat32, "")
    let cat64 <- [for (i in range(64)); i]
    return LLVMBuildShuffleVector(b, te.types, c01, c23, cat64, name)
}

//! the rows' 16 quant bytes at `off` of their planes as one vector, a 128-bit lane a row
def private rm_rows_v16(var te : TileEmit; var off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    var l : LLVMOpaqueValue? [4]
    for (i in range(te.rm_rpv)) {
        l[i] = load_v16i8(te, te.rm_wg[i], off, "")
    }
    return rm_cat16(te, l, name)
}

//! the rows' qh bits of half `h` of a 5-bit block (the word at `off`) as 0x10-or-0 bytes, a 128-bit lane a row's 16 codes
def private rm_rows_qh16(var te : TileEmit; var off : LLVMOpaqueValue?; h : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v4ty = LLVMVectorType(te.types.t_int8, 4u)
    var v16ty = LLVMVectorType(te.types.t_int8, 16u)
    let spread <- [for (i in range(16)); 2 * h + i / 8]
    var bitElems <- [for (i in range(16)); LLVMConstInt(te.types.t_int8, uint64(1 << (i % 8)), 0)]
    var bmask = LLVMConstVector(array_data_ptr(bitElems), 16u)
    var l : LLVMOpaqueValue? [4]
    for (i in range(te.rm_rpv)) {
        var qp = LLVMBuildGEP2(b, te.types.t_int8, te.rm_wg[i], off, "")
        var w = LLVMBuildLoad2Aligned(b, te.types.t_int32, qp, 1u, "")
        var v4 = LLVMBuildBitCast(b, w, v4ty, "")
        var bytes = LLVMBuildShuffleVector(b, te.types, v4, v4, spread, "")
        var got = LLVMBuildAnd(b, bytes, bmask, "")
        var isSet = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, got, bmask, "")
        var sx = LLVMBuildSExt(b, isSet, v16ty, "")
        l[i] = LLVMBuildAnd(b, sx, const_splat(te.types.t_int8, 16, 16ul), "")
    }
    return rm_cat16(te, l, name)
}

//! token `t`'s 16 activation bytes at `off` broadcast over every 128-bit lane, in the block codes' order (`rm_x_order`)
def private rm_x_bcast(var te : TileEmit; var off : LLVMOpaqueValue?; t : int; name : string) : LLVMOpaqueValue? {
    var x16 = load_v16i8(te, te.x[t], off, "")
    let mask <- [for (i in range(te.width / 8)); te.q20Spread == Q20_SHIFT ? q20_shift_pos(i % 16) : i % 16]
    return LLVMBuildShuffleVector(te.builder, te.types, x16, x16, mask, name)
}

//! the rows' scalars over their 128-bit lanes' four float slots
def private rm_row_lanes(var te : TileEmit; var sc : LLVMOpaqueValue? [4]; name : string) : LLVMOpaqueValue? {
    return rm_scale_lanes(te, sc[0], sc[1], 2, name) if (te.rm_rpv == 2)
    return rm_quarters(te, te.vnf32, te.rv, sc[0], sc[1], sc[2], sc[3], name)
}

//! the rows' block dots: the low halves `wlo` against the low activation broadcast, the high `whi` against the high,
//! `signed` the sign trick for signed weights on the u8 x i8 lattices
def private rm_pair_dot(var te : TileEmit; var wlo, whi, xlo, xhi : LLVMOpaqueValue?; signed : bool) : LLVMOpaqueValue? {
    var zero = LLVMConstNull(te.vni32)
    if (signed && te.dotKind != DOT_VPDPBSSD) {
        var ulo = abs_w(te, wlo, "ulo")
        var slo = sign_apply(te, xlo, wlo)
        var a = kq_dot_mem(te, zero, ulo, slo)
        var uhi = abs_w(te, whi, "uhi")
        var shi = sign_apply(te, xhi, whi)
        return kq_dot_mem(te, a, uhi, shi)
    }
    var a = kq_dot_mem(te, zero, wlo, xlo)
    return kq_dot_mem(te, a, whi, xhi)
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#row-major-walk")]
def private rm_q8_gen(var gc : LlvmCodeCtx; nt : int) : bool { // nolint:STYLE038 - one register-coupled block body a format family
    if (!ptrs_then_i64_signature(gc.fn, 5, nt > 1 ? 2 : 3)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    var te = TileEmit(sgF16 = true)
    if (!setup_tile_emit(te, gc, p, false)) return false
    te.gctx = gc.jit.ctx
    let neon = te.dotKind == DOT_SDOT
    return rm_rows_walk(gc, te, 32l, 2l, kq_sgroup(KqFmt.q8), false, 32, nt, neon ? 0 : te.width / 128) $(bi, nblk, paired, f) {
        let b = te.builder
        var biv = bi
        var boff = LLVMBuildMul(b, biv, te.types->ConstI64(32ul), "boff")
        if (paired) {   //! the row-lane form: a 128-bit lane a row's 16 k, the rows' scales over the lanes
            var boff1 = LLVMBuildAdd(b, boff, te.types->ConstI64(16ul), "")
            var wlo = rm_rows_v16(te, boff, "wlo")
            var whi = rm_rows_v16(te, boff1, "whi")
            var soff = LLVMBuildMul(b, biv, te.types->ConstI64(2ul), "")
            var ds : LLVMOpaqueValue? [4]
            for (i in range(te.rm_rpv)) {
                ds[i] = rm_f16_at(te, te.rm_sg[i], soff, "d{i}")
            }
            var dsv = rm_row_lanes(te, ds, "dsv")
            for (t in range(nt)) {
                var xlo = rm_x_bcast(te, boff, t, "xlo{t}")
                var xhi = rm_x_bcast(te, boff1, t, "xhi{t}")
                var a = rm_pair_dot(te, wlo, whi, xlo, xhi, true)
                var q = rm_xs_at(te, biv, t, "q{t}")
                var sv = LLVMBuildFMul(b, dsv, splat_to(te, te.vnf32, q, ""), "s{t}")
                var af = LLVMBuildSIToFP(b, a, te.vnf32, "af")
                f[t] = fold_fma(te, af, sv, f[t], "fnew{t}")
            }
            return
        }
        var soff0 = LLVMBuildMul(b, biv, te.types->ConstI64(2ul), "")
        var d0 = rm_f16_at(te, te.sg, soff0, "d0")
        var d1 = d0
        var bi1 = biv
        if (nblk == 2) {
            bi1 = LLVMBuildAdd(b, biv, te.types->ConstI64(1ul), "")
            var soff1 = LLVMBuildMul(b, bi1, te.types->ConstI64(2ul), "")
            d1 = rm_f16_at(te, te.sg, soff1, "d1")
        }
        var w0, w1, wv : LLVMOpaqueValue?
        if (neon) {
            w0 = load_v16i8(te, te.wg, boff, "w0")
            var boff1 = LLVMBuildAdd(b, boff, te.types->ConstI64(16ul), "")
            w1 = load_v16i8(te, te.wg, boff1, "w1")
        } elif (nblk * 32 == te.width / 8) {
            wv = load_vec(te, te.vwi8, te.wg, boff, "w")
        } else {
            var v32ty = LLVMVectorType(te.types.t_int8, 32u)
            var w32 = load_vec(te, v32ty, te.wg, boff, "wt")
            wv = rm_widen_block(te, w32, "w64")
        }
        for (t in range(nt)) {
            var a : LLVMOpaqueValue?
            if (neon) {
                var x0 = load_v16i8(te, te.x[t], boff, "x0")
                var boff1 = LLVMBuildAdd(b, boff, te.types->ConstI64(16ul), "")
                var x1 = load_v16i8(te, te.x[t], boff1, "x1")
                var zero4 = LLVMConstNull(te.vni32)
                var args0 <- [zero4, w0, x0]
                var a0 = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args0, "a0")
                var args1 <- [a0, w1, x1]
                a = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args1, "a")
            } else {
                var xv = rm_x_vec(te, biv, nblk, t)
                a = rm_dot_vec(te, wv, xv)
            }
            var q0 = rm_xs_at(te, biv, t, "q0")
            var s0 = LLVMBuildFMul(b, d0, q0, "s0")
            var s1 = s0
            if (nblk == 2) {
                var q1 = rm_xs_at(te, bi1, t, "q1")
                s1 = LLVMBuildFMul(b, d1, q1, "s1")
            }
            var sv = rm_scale_lanes(te, s0, s1, nblk, "s")
            var af = LLVMBuildSIToFP(b, a, te.vnf32, "af")
            f[t] = fold_fma(te, af, sv, f[t], "fnew{t}")
        }
    }
}

def private rm_q8_gemv_gen(var gc : LlvmCodeCtx) : bool => rm_q8_gen(gc, 1)
def private rm_q8_tile4_gen(var gc : LlvmCodeCtx) : bool => rm_q8_gen(gc, 4)

//! a per-32 block's 16 nibble bytes at byte offset `off` of the row as its 32 codes in k order: the low nibbles k 0..15,
//! the high 16..31
def private rm_nib_codes(var te : TileEmit; var off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v16 = load_v16i8(te, te.wg, off, "nv")
    var lo = LLVMBuildAnd(b, v16, const_splat(te.types.t_int8, 16, 15ul), "nlo")   //! the width-sized `nibbles` masks do not fit a 16-byte load
    var hi = LLVMBuildLShr(b, v16, const_splat(te.types.t_int8, 16, 4ul), "nhi")
    let mask <- [for (i in range(32)); i]
    return LLVMBuildShuffleVector(b, te.types, lo, hi, mask, name)
}

//! the 32 bits of word `w` as all-ones-or-0 bytes in k order: byte k is bit k
def private rm_bits_set(var te : TileEmit; var w : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v4ty = LLVMVectorType(te.types.t_int8, 4u)
    var v4 = LLVMBuildBitCast(b, w, v4ty, "")
    let spread <- [for (i in range(32)); i / 8]
    var bytes = LLVMBuildShuffleVector(b, te.types, v4, v4, spread, "")
    var bitElems <- [for (i in range(32)); LLVMConstInt(te.types.t_int8, uint64(1 << (i % 8)), 0)]
    var bmask = LLVMConstVector(array_data_ptr(bitElems), 32u)
    var got = LLVMBuildAnd(b, bytes, bmask, "")
    var isSet = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, got, bmask, "")
    var v32ty = LLVMVectorType(te.types.t_int8, 32u)
    return LLVMBuildSExt(b, isSet, v32ty, name)
}

//! the qh word of a 5-bit block (four bytes at `off`) as 0x10-or-0 bytes in k order: bit k is the k-th code's fifth bit
def private rm_qh_codes(var te : TileEmit; var off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var qp = LLVMBuildGEP2(b, te.types.t_int8, te.wg, off, "")
    var w = LLVMBuildLoad2Aligned(b, te.types.t_int32, qp, 1u, "qh")
    var sx = rm_bits_set(te, w, "")
    return LLVMBuildAnd(b, sx, const_splat(te.types.t_int8, 32, 16ul), name)
}

//! four scalars over the four quarters of a vector's lanes: at width 256 a block's two 16-weight strips (two quarters
//! each), at 512 two blocks' four strips
def private rm_quarters(var te : TileEmit; vty : LLVMOpaqueType?; lanes : int; var q0, q1, q2, q3 : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v0 = LLVMBuildInsertElement(b, LLVMGetUndef(vty), q0, te.types->ConstI32(0ul), "")
    var v1 = LLVMBuildInsertElement(b, LLVMGetUndef(vty), q1, te.types->ConstI32(0ul), "")
    var v2 = LLVMBuildInsertElement(b, LLVMGetUndef(vty), q2, te.types->ConstI32(0ul), "")
    var v3 = LLVMBuildInsertElement(b, LLVMGetUndef(vty), q3, te.types->ConstI32(0ul), "")
    let qmask <- [for (i in range(lanes)); i < lanes / 4 ? 0 : lanes]
    var v01 = LLVMBuildShuffleVector(b, te.types, v0, v1, qmask, "")
    var v23 = LLVMBuildShuffleVector(b, te.types, v2, v3, qmask, "")
    let hmask <- [for (i in range(lanes)); i < lanes / 2 ? i : lanes + i - lanes / 2]
    return LLVMBuildShuffleVector(b, te.types, v01, v23, hmask, name)
}

//! one vector's dot under a sub-scale a quarter, into i32 lanes: the maddubs chain widens through the scales (one
//! pmaddwd over i16 lanes), the one-op dot scales its i32 lanes after; `signed` runs the sign trick for LUT weights
def private rm_dot_strips(var te : TileEmit; var wv, xv, q0, q1, q2, q3 : LLVMOpaqueValue?; signed : bool) : LLVMOpaqueValue? {
    let b = te.builder
    var uw = wv
    var sx = xv
    if (signed && te.dotKind != DOT_VPDPBSSD) {
        uw = abs_w(te, wv, "uw")
        sx = sign_apply(te, xv, wv)
    }
    if (te.dotKind == DOT_MADDUBS) {
        var margs <- [uw, sx]
        var pairs = LLVMBuildCall2(b, te.madd_ty, te.madd_decl, margs, "pairs")
        let lanes = te.width / 16
        var vty = LLVMVectorType(te.types.t_int16, uint(lanes))
        var t0 = LLVMBuildTrunc(b, q0, te.types.t_int16, "")
        var t1 = LLVMBuildTrunc(b, q1, te.types.t_int16, "")
        var t2 = LLVMBuildTrunc(b, q2, te.types.t_int16, "")
        var t3 = LLVMBuildTrunc(b, q3, te.types.t_int16, "")
        var s16 = rm_quarters(te, vty, lanes, t0, t1, t2, t3, "s16")
        var wargs <- [pairs, s16]
        return LLVMBuildCall2(b, te.maddwd_ty, te.maddwd_decl, wargs, "quads")
    }
    var zero = LLVMConstNull(te.vni32)
    var dargs <- [zero, uw, sx]
    var a = LLVMBuildCall2(b, te.dp_ty, te.dp_decl, dargs, "dot")
    var s32 = rm_quarters(te, te.vni32, te.rv, q0, q1, q2, q3, "s32")
    return LLVMBuildMul(b, a, s32, "scaled")
}

//! the NEON form: the block's two 16-weight halves each an sdot, scaled and summed into four lanes
def private rm_dot_strips_neon(var te : TileEmit; var wlo, whi, x0, x1, s0, s1 : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var zero4 = LLVMConstNull(te.vni32)
    var args0 <- [zero4, wlo, x0]
    var a0 = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args0, "a0")
    var args1 <- [zero4, whi, x1]
    var a1 = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args1, "a1")
    var v0 = splat_to(te, te.vni32, s0, "")
    var v1 = splat_to(te, te.vni32, s1, "")
    return LLVMBuildAdd(b, LLVMBuildMul(b, a0, v0, ""), LLVMBuildMul(b, a1, v1, ""), "scaled")
}

//! an unsigned byte at `off` of the row's scale plane, widened to i32
def private rm_u8_at(var te : TileEmit; var base, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var bp = LLVMBuildGEP2(b, te.types.t_int8, base, off, "")
    var v = LLVMBuildLoad2Aligned(b, te.types.t_int8, bp, 1u, "")
    return LLVMBuildZExt(b, v, te.types.t_int32, name)
}

//! a signed byte at `off` of the row's scale plane, widened to i32
def private rm_i8_at(var te : TileEmit; var base, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var bp = LLVMBuildGEP2(b, te.types.t_int8, base, off, "")
    var v = LLVMBuildLoad2Aligned(b, te.types.t_int8, bp, 1u, "")
    return LLVMBuildSExt(b, v, te.types.t_int32, name)
}

//! a word at byte offset `off` of the row's scale plane
def private rm_u32_at(var te : TileEmit; var base, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var wp = LLVMBuildGEP2(b, te.types.t_int8, base, off, "")
    return LLVMBuildLoad2Aligned(b, te.types.t_int32, wp, 1u, name)
}

//! the activation sum of 16-weight strip `si` of token `t`'s Q8_K plane
def private rm_xbs_at(var te : TileEmit; var si : LLVMOpaqueValue?; t : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var bp = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[t], si, "")
    return LLVMBuildLoad2Aligned(b, te.types.t_int32, bp, 4u, name)
}

//! a 32-byte vector at `off` of the row's quant plane
def private rm_load32(var te : TileEmit; var off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    var v32ty = LLVMVectorType(te.types.t_int8, 32u)
    return load_vec(te, v32ty, te.wg, off, name)
}

//! the fifth bits of a Q5_K block (its four qh bytes at `off`) as 0x10-or-0 bytes in k order: byte b's low nibble holds
//! weights 4b..4b+3 of the low half, its high nibble the same of the high half
def private rm_k5_qh(var te : TileEmit; var off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var qp = LLVMBuildGEP2(b, te.types.t_int8, te.wg, off, "")
    var w = LLVMBuildLoad2Aligned(b, te.types.t_int32, qp, 1u, "qh5")
    var v4ty = LLVMVectorType(te.types.t_int8, 4u)
    var v4 = LLVMBuildBitCast(b, w, v4ty, "")
    let spread <- [for (i in range(32)); (i % 16) / 4]
    var bytes = LLVMBuildShuffleVector(b, te.types, v4, v4, spread, "")
    var bitElems <- [for (i in range(32)); LLVMConstInt(te.types.t_int8, uint64(1 << ((i % 4) + (i < 16 ? 0 : 4))), 0)]
    var bmask = LLVMConstVector(array_data_ptr(bitElems), 32u)
    var got = LLVMBuildAnd(b, bytes, bmask, "")
    var isSet = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, got, bmask, "")
    var v32ty = LLVMVectorType(te.types.t_int8, 32u)
    var sx = LLVMBuildSExt(b, isSet, v32ty, "")
    return LLVMBuildAnd(b, sx, const_splat(te.types.t_int8, 32, 16ul), name)
}

//! the 2-bit field `sh` of 32 bytes at `off`: the Q2_K / Q3_K quant lanes, Q6_K's high bits
def private rm_crumbs(var te : TileEmit; var off : LLVMOpaqueValue?; sh : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v = rm_load32(te, off, "")
    var sv = sh == 0 ? v : LLVMBuildLShr(b, v, const_splat(te.types.t_int8, 32, uint64(sh)), "")
    return LLVMBuildAnd(b, sv, const_splat(te.types.t_int8, 32, 3ul), name)
}

//! block `jj`'s 32 codes off the tq1 superblock's quant bytes at `off` of the row: lane i the byte of dword jj x 8 + i / 4
//! (`tq1_dword_trit`) under its digit's 3^n, then (3 q) >> 8 - x64's rounding halving adds, NEON's word multiply
def private rm_tq1_block(var te : TileEmit; var off : LLVMOpaqueValue?; jj : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v32ty = LLVMVectorType(te.types.t_int8, 32u)
    var head = rm_load32(te, off, "t1a")
    var tail = load_vec(te, te.v16i8, te.wg, LLVMBuildAdd(b, off, te.types->ConstI64(32ul), ""), "t1b")
    var qh = LLVMBuildBitCast(b, rm_u32_at(te, te.wg, LLVMBuildAdd(b, off, te.types->ConstI64(48ul), ""), "t1c"), LLVMVectorType(te.types.t_int8, 4u), "")
    var qh16 = LLVMBuildShuffleVector(b, te.types, qh, qh, [for (i in range(16)); i % 4], "")
    var cat <- [for (_i in range(32)); 0]
    var p3 <- [for (_i in range(32)); 0]
    for (i in range(32)) {
        let ct = tq1_dword_trit(jj * 8 + i / 4)
        cat[i] = ct.x < TQ1_HEAD_COLS ? ct.x * 4 + i % 4 : (ct.x < TQ1_QH_COL ? TQ1_HEAD_COLS * 4 + (ct.x - TQ1_HEAD_COLS) * 4 + i % 4 : TQ1_QH_BYTE + i % 4)
        p3[i] = tq1_pow3(ct.y)
    }
    var src : LLVMOpaqueValue?
    if (jj < TQ1_HEAD_DWORDS / 8) {
        src = head
    } else {
        var tail2 = LLVMBuildShuffleVector(b, te.types, tail, qh16, [for (i in range(32)); i], "")
        src = LLVMBuildShuffleVector(b, te.types, tail2, tail2, [for (i in range(32)); cat[i] < TQ1_QH_BYTE ? cat[i] - 32 : 16 + cat[i] - TQ1_QH_BYTE], "")
    }
    var p3e <- [for (i in range(32)); LLVMConstInt(te.types.t_int8, uint64(p3[i]), 0)]
    var q = LLVMBuildMul(b, src, LLVMConstVector(array_data_ptr(p3e), 32u), "")
    if (te.dotKind == DOT_SDOT) {
        var w16 = LLVMVectorType(te.types.t_int16, 32u)
        var t3 = LLVMBuildMul(b, LLVMBuildZExt(b, q, w16, ""), const_splat(te.types.t_int16, 32, 3ul), "")
        return LLVMBuildTrunc(b, LLVMBuildLShr(b, t3, const_splat(te.types.t_int16, 32, 8ul), ""), v32ty, name)
    }
    var q1 = trit_call(te, te.usat_decl, q, const_splat(te.types.t_int8, 32, 1ul))
    var inner = trit_call(te, te.pavg_decl, q1, LLVMConstNull(v32ty))
    return LLVMBuildLShr(b, trit_call(te, te.pavg_decl, q1, inner), const_splat(te.types.t_int8, 32, 6ul), name)
}

//! an unsigned halfword at `off` of the row's quant plane, widened to i32
//! an unsigned halfword at `off` of a row plane, widened to i32
def private rm_u16_at(var te : TileEmit; var base, off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var hp = LLVMBuildGEP2(b, te.types.t_int8, base, off, "")
    var h = LLVMBuildLoad2Aligned(b, te.types.t_int16, hp, 1u, "")
    return LLVMBuildZExt(b, h, te.types.t_int32, name)
}

//! the sign byte of a 7-bit ksigns code off the module's ksigns table, widened to i32
def private rm_ksign_byte(var te : TileEmit; var code : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var kp = LLVMBuildGEP2(b, te.types.t_int8, te.ksigns_g, code, "")
    return LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, te.types.t_int8, kp, 1u, ""), te.types.t_int32, "")
}

//! the four 7-bit ksigns codes packed in `packed` (code m at bit 7m) as one 32-bit sign mask: bit i set = weight i negative
def private rm_ksigns_mask(var te : TileEmit; var packed : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var m = te.types->ConstI32(0ul)
    for (g in range(4)) {
        var sh = g == 0 ? packed : LLVMBuildLShr(b, packed, te.types->ConstI32(uint64(7 * g)), "")
        var code = LLVMBuildAnd(b, sh, te.types->ConstI32(127ul), "")
        var sb = rm_ksign_byte(te, code)
        var placed = g == 0 ? sb : LLVMBuildShl(b, sb, te.types->ConstI32(uint64(8 * g)), "")
        m = LLVMBuildOr(b, m, placed, "")
    }
    return m
}

//! the row-major grid kernels' module tables: the format's grid (`grid_emit_globals`), and the ksigns bytes for the
//! formats whose signs are 7-bit codes
def private rm_grid_globals(var te : TileEmit; fmt : KqFmt; mod : LLVMOpaqueModule?) {
    grid_emit_globals(te, te.kq, mod)
    if (fmt == KqFmt.iq3xxs || fmt == KqFmt.iq2xs || fmt == KqFmt.iq2xxs) {
        te.ksigns_g = LLVMGetNamedGlobal(mod, "dasllama.ksigns")
        if (te.ksigns_g == null) {
            var elems <- [for (k in ksigns_iq2xs()); LLVMConstInt(te.types.t_int8, uint64(k), 0)]
            te.ksigns_g = const_table_global(mod, "dasllama.ksigns", te.types.t_int8, elems)
        }
    }
}

//! a codebook-grid block's 32 signed weights off the module's grid table (the index bits above the byte off qh or the 9-bit word), its signs applied as one masked negate
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#row-major-walk")]
def private rm_grid_block(var te : TileEmit; fmt : KqFmt; var qoff : LLVMOpaqueValue?; jj : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v32ty = LLVMVectorType(te.types.t_int8, 32u)
    var mag, smask, qh : LLVMOpaqueValue?
    if (fmt == KqFmt.iq3s || fmt == KqFmt.iq2s) {
        var hoff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(64 + jj)), "")
        qh = rm_u8_at(te, te.wg, hoff, "qh{jj}")
    }
    if (fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs) {
        var v8 = LLVMGetUndef(LLVMVectorType(te.types.t_int32, 8u))
        for (l in range(8)) {
            var ioff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(8 * jj + l)), "")
            var idx = rm_u8_at(te, te.wg, ioff, "")
            if (fmt == KqFmt.iq3s) {
                var hb = LLVMBuildAnd(b, LLVMBuildShl(b, qh, te.types->ConstI32(uint64(8 - l)), ""), te.types->ConstI32(256ul), "")
                idx = LLVMBuildOr(b, idx, hb, "")
            }
            var gw = grid_word(te, idx)
            v8 = LLVMBuildInsertElement(b, v8, gw, te.types->ConstI32(uint64(l)), "")
        }
        mag = LLVMBuildBitCast(b, v8, v32ty, "mag{jj}")
        if (fmt == KqFmt.iq3s) {
            var soff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(72 + 4 * jj)), "")
            smask = rm_u32_at(te, te.wg, soff, "sg{jj}")
        } else {
            var aoff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(64 + 4 * jj)), "")
            var aux = rm_u32_at(te, te.wg, aoff, "aux{jj}")
            smask = rm_ksigns_mask(te, aux)
        }
    } else {
        var v4 = LLVMGetUndef(LLVMVectorType(te.types.t_int64, 4u))
        var ksm = te.types->ConstI32(0ul)
        for (l in range(4)) {
            var idx : LLVMOpaqueValue?
            if (fmt == KqFmt.iq2s) {
                var ioff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(4 * jj + l)), "")
                var hb = LLVMBuildAnd(b, LLVMBuildShl(b, qh, te.types->ConstI32(uint64(8 - 2 * l)), ""), te.types->ConstI32(0x300ul), "")
                var lo8 = rm_u8_at(te, te.wg, ioff, "")
                idx = LLVMBuildOr(b, lo8, hb, "")
            } elif (fmt == KqFmt.iq2xs) {
                var woff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(8 * jj + 2 * l)), "")
                var w16 = rm_u16_at(te, te.wg, woff, "w{jj}_{l}")
                idx = LLVMBuildAnd(b, w16, te.types->ConstI32(511ul), "")
                var code = LLVMBuildLShr(b, w16, te.types->ConstI32(9ul), "")
                var sb = rm_ksign_byte(te, code)
                var placed = l == 0 ? sb : LLVMBuildShl(b, sb, te.types->ConstI32(uint64(8 * l)), "")
                ksm = LLVMBuildOr(b, ksm, placed, "")
            } else {
                var ioff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(8 * jj + l)), "")
                idx = rm_u8_at(te, te.wg, ioff, "")
            }
            var gp = LLVMBuildGEP2(b, te.types.t_int64, te.gridGlobal, idx, "")
            var g64 = LLVMBuildLoad2Aligned(b, te.types.t_int64, gp, 4u, "")
            v4 = LLVMBuildInsertElement(b, v4, g64, te.types->ConstI32(uint64(l)), "")
        }
        mag = LLVMBuildBitCast(b, v4, v32ty, "mag{jj}")
        if (fmt == KqFmt.iq2s) {
            var soff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(32 + 4 * jj)), "")
            smask = rm_u32_at(te, te.wg, soff, "sg{jj}")
        } elif (fmt == KqFmt.iq2xs) {
            smask = ksm
        } else {
            var aoff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(8 * jj + 4)), "")
            var aux = rm_u32_at(te, te.wg, aoff, "aux{jj}")
            smask = rm_ksigns_mask(te, aux)
        }
    }
    var neg = rm_bits_set(te, smask, "neg{jj}")
    return LLVMBuildSub(b, LLVMBuildXor(b, mag, neg, ""), neg, name)
}

[arch(at = "../ARCHITECTURE_ENGINE_FORMATS_IQ1.md#iq1-grid")]
def private rm_grid1_global(var te : TileEmit; mod : LLVMOpaqueModule?) {
    let name = "dasllama.iq1.grid"
    te.gridGlobal = LLVMGetNamedGlobal(mod, name)
    if (te.gridGlobal != null) return
    let grid = iq1s_grid()
    var elems <- [for (e in range(4096)); LLVMConstInt(te.types.t_int64, grid1_entry_eighths(iq1_grid_entry(grid, e & 2047)) | (e < 2048 ? 0x0202020202020202ul : 0ul), 0)]
    te.gridGlobal = const_table_global(mod, name, te.types.t_int64, elems)
}

//! a packed 1-bit grid entry's eight codes as the bytes 8 x code, weight j's at byte j (`grid1_code_bytes`)
def private grid1_entry_eighths(entry : uint) : uint64 => uint64(grid1_code_bytes(entry & 0xFFu, 0u)) | (uint64(grid1_code_bytes(entry >> 8u, 0u)) << 32ul)

//! a 1-bit block's 32 weights as the unsigned bytes 8 x code + 1 + delta, 0 .. 18, off `rm_grid1_global`: iq1m's octet delta
//! sign as index bit 11 (its qh nibble in place), iq1s's block delta (qh bit 15) a byte ORed over the table's no-delta half
[arch(at = "../ARCHITECTURE_ENGINE_FORMATS_IQ1.md#iq1-delta-fold")]
def private rm_grid1_block(var te : TileEmit; fmt : KqFmt; var qoff : LLVMOpaqueValue?; jj : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v4 = LLVMGetUndef(LLVMVectorType(te.types.t_int64, 4u))
    var qhoff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(IQ1_QS_BYTES) + uint64(2 * jj)), "")
    var qh = rm_u16_at(te, te.wg, qhoff, "qh{jj}")   // iq1s: the block's word; iq1m: its two octet-pair bytes
    let iq1s = fmt == KqFmt.iq1s
    for (l in range(4)) {
        var lo8 = rm_u8_at(te, te.wg, LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(4 * jj + l)), ""), "")
        var hi = LLVMBuildAnd(b, LLVMBuildLShr(b, qh, te.types->ConstI32(uint64(iq1s ? 3 * l : 4 * l)), ""), te.types->ConstI32(iq1s ? 7ul : 15ul), "")
        var idx = LLVMBuildOr(b, lo8, LLVMBuildShl(b, hi, te.types->ConstI32(8ul), ""), "")
        if (iq1s) {   // the table's no-delta half: the block's one delta byte ORs in below
            idx = LLVMBuildOr(b, idx, te.types->ConstI32(0x800ul), "")
        }
        var gp = LLVMBuildGEP2(b, te.types.t_int64, te.gridGlobal, idx, "")
        v4 = LLVMBuildInsertElement(b, v4, LLVMBuildLoad2Aligned(b, te.types.t_int64, gp, 8u, ""), te.types->ConstI32(uint64(l)), "")
    }
    var v32ty = LLVMVectorType(te.types.t_int8, 32u)
    var mag = LLVMBuildBitCast(b, v4, v32ty, iq1s ? "" : name)
    return mag if (!iq1s)
    var neg = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntNE, LLVMBuildAnd(b, qh, te.types->ConstI32(0x8000ul), ""), te.types->ConstI32(0ul), "")
    var d8 = LLVMBuildSelect(b, neg, LLVMConstInt(te.types.t_int8, 0ul, 0), LLVMConstInt(te.types.t_int8, 2ul, 0), "")
    let bcast32 <- [for (_k in range(32)); 0]
    var d1 = LLVMBuildInsertElement(b, LLVMGetUndef(v32ty), d8, te.types->ConstI32(0ul), "")
    return LLVMBuildOr(b, mag, LLVMBuildShuffleVector(b, te.types, d1, d1, bcast32, ""), name)
}

//! an iq1s block's strip scale 2s + 1, i32, off its qh word bits 12-14 (both its strips)
def private rm_grid1_scales(var te : TileEmit; var qoff : LLVMOpaqueValue?; jj : int) : LLVMOpaqueValue? {
    let b = te.builder
    var qh = rm_u16_at(te, te.wg, LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(IQ1_QS_BYTES) + uint64(2 * jj)), ""), "")
    return grid1_strip_scale(te, qh, 12, "ls{jj}")
}

//! a 1-bit strip scale field (3 bits at `sh` of `w`) as the strip scale 2s + 1, i32
def private grid1_strip_scale(var te : TileEmit; var w : LLVMOpaqueValue?; sh : int; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var one = te.types->ConstI32(1ul)
    var s3 = LLVMBuildAnd(b, LLVMBuildLShr(b, w, te.types->ConstI32(uint64(sh)), ""), te.types->ConstI32(7ul), "")
    return LLVMBuildAdd(b, LLVMBuildShl(b, s3, one, ""), one, name)
}

//! an iq1m superblock's sixteen strip scales 2s + 1 as <16 x i32>, strip k in lane k: the half-block fields three bits apart
//! in its four scale words
def private rm_grid1_strips(var te : TileEmit; var soff : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var words = LLVMBuildLoad2Aligned(b, LLVMVectorType(te.types.t_int16, 4u), LLVMBuildGEP2(b, te.types.t_int8, te.sg, soff, ""), 1u, "g1w")
    let spread <- [for (k in range(16)); k / 4]
    var w16 = LLVMBuildZExt(b, LLVMBuildShuffleVector(b, te.types, words, words, spread, ""), LLVMVectorType(te.types.t_int32, 16u), "")
    var sh = const_lanes(te.types.t_int32, 16) $(k) => 3 * (k % 4)
    var s3 = LLVMBuildAnd(b, LLVMBuildLShr(b, w16, sh, ""), const_splat(te.types.t_int32, 16, 7ul), "")
    var one = const_splat(te.types.t_int32, 16, 1ul)
    return LLVMBuildAdd(b, LLVMBuildShl(b, s3, one, ""), one, "g1ls")
}

//! iq1m's f16 d bits, i32, off the four scale words at `soff` of the row's scale plane (`grid1_m_d_bits`)
def private rm_iq1m_d_bits(var te : TileEmit; var soff : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    var words : LLVMOpaqueValue? [4]
    for (w in range(4)) {
        words[w] = rm_u16_at(te, te.sg, LLVMBuildAdd(te.builder, soff, te.types->ConstI64(uint64(2 * w)), ""), "")
    }
    return grid1_m_d_bits(te, words)
}

//! a 1-bit superblock's d over eight, f32: iq1s's f16 d, iq1m's f16 off its four scale words' top nibbles (`iq1m_d_bits`)
def private rm_grid1_d8(var te : TileEmit; fmt : KqFmt; var soff : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var eighth = LLVMConstReal(te.types.t_float, double(IQ1_DELTA))
    if (fmt == KqFmt.iq1s) return LLVMBuildFMul(b, rm_f16_at(te, te.sg, soff, ""), eighth, "d8")
    var h = LLVMBuildTrunc(b, rm_iq1m_d_bits(te, soff), te.types.t_int16, "")
    var d = LLVMBuildFPExt(b, LLVMBuildBitCast(b, h, LLVMHalfTypeInContext(te.gctx), ""), te.types.t_float, "")
    return LLVMBuildFMul(b, d, eighth, "d8")
}

//! a counted loop `i` over [0, `n`) around `body`, which may leave the builder in a block of its own; `n` may be 0
def private emit_count_loop(gc : LlvmCodeCtx; var te : TileEmit; var n : LLVMOpaqueValue?; name : string; body : block<(var i : LLVMOpaqueValue?) : void>) {
    let b = gc.jit.builder
    var pre = LLVMGetInsertBlock(b)
    var head = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "{name}.head")
    var done = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "{name}.done")
    LLVMBuildCondBr(b, LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSGT, n, te.types->ConstI64(0ul), ""), head, done)
    LLVMPositionBuilderAtEnd(b, head)
    var iPhi = LLVMBuildPhi(b, te.types.t_int64, name)
    var preVals <- [te.types->ConstI64(0ul)]
    var preBlocks <- [pre]
    LLVMAddIncoming(iPhi, preVals, preBlocks)
    invoke(body, iPhi)
    var next = LLVMBuildAdd(b, iPhi, te.types->ConstI64(1ul), "")
    var tail = LLVMGetInsertBlock(b)
    LLVMBuildCondBr(b, LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, next, n, ""), head, done)
    var loopVals <- [next]
    var loopBlocks <- [tail]
    LLVMAddIncoming(iPhi, loopVals, loopBlocks)
    LLVMPositionBuilderAtEnd(b, done)
}

//! a store of `v` at byte `off` of `base`
def private emit_store_at(var te : TileEmit; var v, base, off : LLVMOpaqueValue?) {
    LLVMBuildStore(te.builder, v, LLVMBuildGEP2(te.builder, te.types.t_int8, base, off, ""))
}

//! the panel decode's values a group-of-four step reads: the panel and scale-row bases, the rows' plane bases and the strides
struct private Grid1Unpack {
    fmt : KqFmt
    dst : LLVMOpaqueValue?
    sdst : LLVMOpaqueValue?
    mr : LLVMOpaqueValue?
    mr4 : LLVMOpaqueValue?
    r0 : LLVMOpaqueValue?
    wgs : LLVMOpaqueValue? [4]
    sgs : LLVMOpaqueValue? [4]
}

//! four rows' strip vectors (iq1m) and f16 d bits of superblock `soff`
def private grid1_unpack_scales(var te : TileEmit; var u : Grid1Unpack; var soff : LLVMOpaqueValue?; var g1ls, dbits : LLVMOpaqueValue? [4]) {
    for (i in range(4)) {
        te.sg = u.sgs[i]
        if (u.fmt == KqFmt.iq1s) {
            dbits[i] = rm_u16_at(te, te.sg, soff, "d{i}")
            continue
        }
        g1ls[i] = rm_grid1_strips(te, soff)
        dbits[i] = rm_iq1m_d_bits(te, soff)
    }
}

//! block `jj` of four rows: each row's signed eighths (`rm_grid1_block` less 9) transposed a dword column at a time into the
//! panel - column 4jj + k % 4 of half k / 4, the rows' slots adjacent - and its two strip scales a byte a row
def private grid1_unpack_block(var te : TileEmit; var u : Grid1Unpack; var qoff, ob, so : LLVMOpaqueValue?; jj : int; var g1ls : LLVMOpaqueValue? [4]) { // nolint:LINT014 - var for the non-const value handles the LLVM builders take
    let b = te.builder
    let cat4 <- [0, 1, 2, 3]
    var w : LLVMOpaqueValue? [4]
    var ls : LLVMOpaqueValue? [8]
    for (i in range(4)) {
        te.wg = u.wgs[i]
        var g = LLVMBuildSub(b, rm_grid1_block(te, u.fmt, qoff, jj, ""), const_splat(te.types.t_int8, 32, uint64(IQ1_EIGHTHS_BIAS)), "")
        w[i] = LLVMBuildBitCast(b, g, LLVMVectorType(te.types.t_int32, 8u), "pw{jj}_{i}")
        for (h in range(2)) {
            ls[2 * i + h] = u.fmt == KqFmt.iq1s ? rm_grid1_scales(te, qoff, jj) : LLVMBuildExtractElement(b, g1ls[i], te.types->ConstI32(uint64(2 * jj + h)), "")
        }
    }
    for (k in range(8)) {
        var inscope pair <- [k, 8 + k]
        var v01 = LLVMBuildShuffleVector(b, te.types, w[0], w[1], pair, "")
        var v23 = LLVMBuildShuffleVector(b, te.types, w[2], w[3], pair, "")
        var off = LLVMBuildAdd(b, ob, LLVMBuildMul(b, u.mr4, te.types->ConstI64(uint64(4 * jj + k % 4)), ""), "")
        if (k >= 4) {
            off = LLVMBuildAdd(b, off, LLVMBuildMul(b, u.mr, te.types->ConstI64(128ul), ""), "")
        }
        emit_store_at(te, LLVMBuildShuffleVector(b, te.types, v01, v23, cat4, ""), u.dst, off)
    }
    for (h in range(2)) {
        var sv = LLVMGetUndef(LLVMVectorType(te.types.t_int8, 4u))
        for (i in range(4)) {
            sv = LLVMBuildInsertElement(b, sv, LLVMBuildTrunc(b, ls[2 * i + h], te.types.t_int8, ""), te.types->ConstI32(uint64(i)), "")
        }
        var soffs = LLVMBuildAdd(b, LLVMBuildAdd(b, so, LLVMBuildMul(b, u.mr, te.types->ConstI64(uint64(4 + 2 * jj + h)), ""), ""), u.r0, "")
        emit_store_at(te, sv, u.sdst, soffs)
    }
}

//! superblock `sbi` of four rows: the eight blocks, then the rows' d and pad words in the scale row
def private grid1_unpack_sb(var te : TileEmit; var u : Grid1Unpack; var sbi : LLVMOpaqueValue?) {
    let b = te.builder
    var qoff = LLVMBuildMul(b, sbi, te.types->ConstI64(uint64(kq_qsb(u.fmt))), "qoff")
    var soff = LLVMBuildMul(b, sbi, te.types->ConstI64(uint64(kq_ssb(u.fmt))), "soff")
    var smr = LLVMBuildMul(b, sbi, u.mr, "")
    var ob = LLVMBuildAdd(b, LLVMBuildMul(b, smr, te.types->ConstI64(uint64(KQ_SB_ELEMS)), ""), LLVMBuildMul(b, u.r0, te.types->ConstI64(4ul), ""), "ob")
    var so = LLVMBuildMul(b, smr, te.types->ConstI64(uint64(IQ2XS_SSB)), "so")
    var g1ls, dbits : LLVMOpaqueValue? [4]
    grid1_unpack_scales(te, u, soff, g1ls, dbits)
    for (jj in range(8)) {
        grid1_unpack_block(te, u, qoff, ob, so, jj, g1ls)
    }
    var dv = LLVMGetUndef(LLVMVectorType(te.types.t_int16, 4u))
    for (i in range(4)) {
        dv = LLVMBuildInsertElement(b, dv, LLVMBuildTrunc(b, dbits[i], te.types.t_int16, ""), te.types->ConstI32(uint64(i)), "")
    }
    var r2 = LLVMBuildMul(b, u.r0, te.types->ConstI64(2ul), "")
    emit_store_at(te, dv, u.sdst, LLVMBuildAdd(b, so, r2, ""))
    emit_store_at(te, LLVMConstNull(LLVMVectorType(te.types.t_int16, 4u)), u.sdst, LLVMBuildAdd(b, LLVMBuildAdd(b, so, LLVMBuildMul(b, u.mr, te.types->ConstI64(2ul), ""), ""), r2, ""))
}

//! The 1-bit tile panel decode, emitted four rows a step (`grid1_unpack_sb`): every layout mr is a multiple of 4
[arch(at = "../ARCHITECTURE_ENGINE_FORMATS_IQ1.md#iq1-grp-cpu")]
def private grid1_unpack_gen(var gc : LlvmCodeCtx) : bool {
    if (!ptrs_then_i64_signature(gc.fn, 3, 2)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    let key = find_arg(gc.ann.arguments, "name") as tString
    var u = Grid1Unpack(fmt = KqFmt.q8)
    return false if (!kq_fmt_of_name(slice(key, find(key, "::") + 2, rfind(key, "_")), u.fmt) || !kq_is_grid1(kq_desc(u.fmt).schema_id))
    var te = TileEmit(builder = gc.jit.builder, types = gc.jit.types, target_features = gc.jit.target.features)
    te.gctx = gc.jit.ctx
    te.gfn = gc.impl
    let b = gc.jit.builder
    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    LLVMPositionBuilderAtEnd(b, entry)
    rm_grid1_global(te, LLVMGetGlobalParent(gc.impl))
    var kqg = LLVMGetParam(gc.impl, 0u)
    var ksg = LLVMGetParam(gc.impl, 1u)
    u.dst = LLVMGetParam(gc.impl, 2u)
    u.mr = LLVMGetParam(gc.impl, 3u)
    var nsb = LLVMGetParam(gc.impl, 4u)
    u.mr4 = LLVMBuildMul(b, u.mr, te.types->ConstI64(4ul), "mr4")
    u.sdst = LLVMBuildGEP2(b, te.types.t_int8, u.dst, LLVMBuildMul(b, LLVMBuildMul(b, u.mr, nsb, ""), te.types->ConstI64(uint64(KQ_SB_ELEMS)), ""), "sdst")
    var qrow = LLVMBuildMul(b, nsb, te.types->ConstI64(uint64(kq_qsb(u.fmt))), "qrow")
    var srow = LLVMBuildMul(b, nsb, te.types->ConstI64(uint64(kq_ssb(u.fmt))), "srow")
    emit_count_loop(gc, te, LLVMBuildSDiv(b, u.mr, te.types->ConstI64(4ul), "mrq"), "rq") $(var rq) {
        u.r0 = LLVMBuildMul(b, rq, te.types->ConstI64(4ul), "r0")
        for (i in range(4)) {
            var ri = LLVMBuildAdd(b, u.r0, te.types->ConstI64(uint64(i)), "")
            u.wgs[i] = LLVMBuildGEP2(b, te.types.t_int8, kqg, LLVMBuildMul(b, ri, qrow, ""), "qrow{i}")
            u.sgs[i] = LLVMBuildGEP2(b, te.types.t_int8, ksg, LLVMBuildMul(b, ri, srow, ""), "srow{i}")
        }
        emit_count_loop(gc, te, nsb, "sb") $(var sbi) {
            grid1_unpack_sb(te, u, sbi)
        }
    }
    LLVMBuildRetVoid(b)
    return true
}

//! the key's format: "dasllama_gemm_gen::<fmt>_rm_gemv" or "..._rm_tile4"
def private rm_gen_fmt(gc : LlvmCodeCtx) : KqFmt {
    let key = find_arg(gc.ann.arguments, "name") as tString
    var f = KqFmt.q8
    kq_fmt_of_name(slice(key, find(key, "::") + 2, find(key, "_rm_")), f)
    return f
}

//! two consecutive 32-blocks of a k4 / k5 plane as the low-strip and high-strip code vectors: lanes 0..15 block `j`'s
//! weights, 16..31 block `j + 1`'s - the k / k+16 pairing puts a block's low strip in its 16 bytes' low nibbles, so one
//! 32-byte load serves both blocks; k5's fifth bits deposited block by block and re-split the same way
def private rm_pair_codes(var te : TileEmit; var qoff : LLVMOpaqueValue?; j : int; k5 : bool) : tuple<lo : LLVMOpaqueValue?; hi : LLVMOpaqueValue?> {
    let b = te.builder
    var noff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(B32_NIB_BYTES) * uint64(j)), "")
    var v = rm_load32(te, noff, "pair{j}")
    var lo = LLVMBuildAnd(b, v, const_splat(te.types.t_int8, 32, 15ul), "plo{j}")
    var hi = LLVMBuildLShr(b, v, const_splat(te.types.t_int8, 32, 4ul), "phi{j}")
    if (k5) {
        let qh = rm_pair_k5_qh(te, qoff, j)
        lo = LLVMBuildOr(b, lo, qh.lo, "plo5_{j}")
        hi = LLVMBuildOr(b, hi, qh.hi, "phi5_{j}")
    }
    return (lo = lo, hi = hi)
}

//! the fifth bits of blocks `j`, `j + 1` as 0x10-or-0 bytes over the pair's low-strip and high-strip lanes: the two blocks'
//! eight qh bytes in one load, each byte spread over its four weights' lanes, the strip's bit taken by one mask and compare
def private rm_pair_k5_qh(var te : TileEmit; var qoff : LLVMOpaqueValue?; j : int) : tuple<lo : LLVMOpaqueValue?; hi : LLVMOpaqueValue?> {
    let b = te.builder
    var v8ty = LLVMVectorType(te.types.t_int8, 8u)
    var v32ty = LLVMVectorType(te.types.t_int8, 32u)
    var qp = LLVMBuildGEP2(b, te.types.t_int8, te.wg, LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(K4_QSB + K5_QH_B32 * int64(j))), ""), "")
    var bytes8 = LLVMBuildLoad2Aligned(b, v8ty, qp, 1u, "qh8")
    let spread <- [for (i in range(32)); i / 4]
    var bytes = LLVMBuildShuffleVector(b, te.types, bytes8, bytes8, spread, "qhb{j}")
    var loElems <- [for (i in range(32)); LLVMConstInt(te.types.t_int8, uint64(1 << (i % 4)), 0)]
    var hiElems <- [for (i in range(32)); LLVMConstInt(te.types.t_int8, uint64(1 << (4 + i % 4)), 0)]
    var loMask = LLVMConstVector(array_data_ptr(loElems), 32u)
    var hiMask = LLVMConstVector(array_data_ptr(hiElems), 32u)
    var sixteen = const_splat(te.types.t_int8, 32, 16ul)
    var loSet = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, LLVMBuildAnd(b, bytes, loMask, ""), loMask, "")
    var hiSet = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, LLVMBuildAnd(b, bytes, hiMask, ""), hiMask, "")
    return (lo = LLVMBuildAnd(b, LLVMBuildSExt(b, loSet, v32ty, ""), sixteen, "qlo{j}"), hi = LLVMBuildAnd(b, LLVMBuildSExt(b, hiSet, v32ty, ""), sixteen, "qhi{j}"))
}

//! the shuffle masks that take two blocks' 32-byte vectors apart into their low strips and their high strips
def private rm_pair_lo_halves() : array<int> => <- [for (i in range(32)); i < 16 ? i : 16 + i]
def private rm_pair_hi_halves() : array<int> => <- [for (i in range(32)); i < 16 ? 16 + i : 32 + i]

//! token `t`'s activation bytes of blocks `j`, `j + 1` as the low-strip and high-strip vectors `rm_pair_codes` pairs with
def private rm_pair_x(var te : TileEmit; var xoff : LLVMOpaqueValue?; j, t : int) : tuple<lo : LLVMOpaqueValue?; hi : LLVMOpaqueValue?> {
    let b = te.builder
    var v32ty = LLVMVectorType(te.types.t_int8, 32u)
    var o0 = LLVMBuildAdd(b, xoff, te.types->ConstI64(uint64(KQ_B32_ELEMS * int64(j))), "")
    var o1 = LLVMBuildAdd(b, xoff, te.types->ConstI64(uint64(KQ_B32_ELEMS * int64(j + 1))), "")
    var x0 = load_vec(te, v32ty, te.x[t], o0, "xa{j}")
    var x1 = load_vec(te, v32ty, te.x[t], o1, "xb{j}")
    return (lo = LLVMBuildShuffleVector(b, te.types, x0, x1, rm_pair_lo_halves(), "xlo{j}"), hi = LLVMBuildShuffleVector(b, te.types, x0, x1, rm_pair_hi_halves(), "xhi{j}"))
}

//! the superblock's eight sub-scales (k4 / k5: the unsigned bytes at +4 of the row's scale record) widened to i16
def private rm_sb_scales16(var te : TileEmit; var soff : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let b = te.builder
    var v8ty = LLVMVectorType(te.types.t_int8, 8u)
    var sp = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(KQ_SREC_SCALES_OFF)), ""), "")
    var s8 = LLVMBuildLoad2Aligned(b, v8ty, sp, 1u, "sc8")
    return LLVMBuildZExt(b, s8, LLVMVectorType(te.types.t_int16, 8u), "sc16")
}

//! blocks `j`, `j + 1`'s sub-scales over the i16 lanes of their strips (eight a block): the pair chain's pmaddwd multiplier
def private rm_pair_scale16(var te : TileEmit; var sc16 : LLVMOpaqueValue?; j : int) : LLVMOpaqueValue? {
    let mask <- [for (i in range(16)); i < 8 ? j : j + 1]
    return LLVMBuildShuffleVector(te.builder, te.types, sc16, sc16, mask, "ps16_{j}")
}

//! the same over the i32 lanes (four a block): the dot-product kinds' multiplier
def private rm_pair_scale32(var te : TileEmit; var sc16 : LLVMOpaqueValue?; j : int) : LLVMOpaqueValue? {
    let b = te.builder
    let mask <- [for (i in range(8)); i < 4 ? j : j + 1]
    var s = LLVMBuildShuffleVector(b, te.types, sc16, sc16, mask, "")
    return LLVMBuildZExt(b, s, te.vni32, "ps32_{j}")
}

//! the superblock's min term as one vector: the eight mins (the bytes at +12 of the scale record) x the eight 32-blocks'
//! activation sums, each the sum of its two 16-strips off token `t`'s Q8_K block sums
def private rm_sb_min_vec(var te : TileEmit; var soff, sb16 : LLVMOpaqueValue?; t : int) : LLVMOpaqueValue? {
    let b = te.builder
    var v8ty = LLVMVectorType(te.types.t_int8, 8u)
    var v8i32 = LLVMVectorType(te.types.t_int32, 8u)
    var mp = LLVMBuildGEP2(b, te.types.t_int8, te.sg, LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(KQ_SREC_MINS_OFF)), ""), "")
    var mn = LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, v8ty, mp, 1u, "mn8"), v8i32, "mn32")
    var bp0 = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[t], sb16, "")
    var bp1 = LLVMBuildGEP2(b, te.types.t_int32, te.xbs[t], LLVMBuildAdd(b, sb16, te.types->ConstI64(8ul), ""), "")
    var s0 = LLVMBuildLoad2Aligned(b, v8i32, bp0, 4u, "bs0")
    var s1 = LLVMBuildLoad2Aligned(b, v8i32, bp1, 4u, "bs1")
    let even <- [for (i in range(8)); 2 * i]
    let odd <- [for (i in range(8)); 2 * i + 1]
    var e = LLVMBuildShuffleVector(b, te.types, s0, s1, even, "")
    var o = LLVMBuildShuffleVector(b, te.types, s0, s1, odd, "")
    return LLVMBuildMul(b, mn, LLVMBuildAdd(b, e, o, "bs32"), "minv{t}")
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#row-major-walk")]
def private rm_kq_gen(var gc : LlvmCodeCtx; nt : int) : bool => rm_kq_emit(gc, nt, rm_gen_fmt(gc))

//! the row-major kq body of `fmt` over its device planes - also the 1-bit members' grp GEMV, their planes the device's
def private rm_kq_emit(var gc : LlvmCodeCtx; nt : int; fmt : KqFmt) : bool { // nolint:STYLE038 - one register-coupled block body a format family
    if (!ptrs_then_i64_signature(gc.fn, 6, nt > 1 ? 2 : 3)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    let k4 = fmt == KqFmt.k4
    let k5 = fmt == KqFmt.k5
    let k6 = fmt == KqFmt.k6
    let k3 = fmt == KqFmt.k3
    let tq2 = fmt == KqFmt.tq2
    let tq1 = fmt == KqFmt.tq1
    let tern = tq2 || tq1
    let k2 = fmt == KqFmt.k2 || tern
    let q40 = fmt == KqFmt.q40
    let iq4nl = fmt == KqFmt.iq4nl
    let iq4xs = fmt == KqFmt.iq4xs
    let iq3s4 = fmt == KqFmt.iq3s4
    let nv4 = fmt == KqFmt.nv4
    let grid = fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs || fmt == KqFmt.iq2s || fmt == KqFmt.iq2xs || fmt == KqFmt.iq2xxs
    let grid1 = fmt == KqFmt.iq1s || fmt == KqFmt.iq1m
    return false if (!(k4 || k5 || k6 || k3 || k2 || q40 || iq4nl || iq4xs || iq3s4 || nv4 || grid || grid1))
    let lut = q40 || iq4nl || iq4xs || iq3s4 || nv4
    let signedW = lut || grid             //! LUT and grid weights are signed bytes: the sign trick on the u8 x i8 dots
    let perStripFloat = nv4
    let twoWord = iq4xs || iq3s4 || fmt == KqFmt.iq3s || fmt == KqFmt.iq3xxs || fmt == KqFmt.iq2xxs   //! the codebook row: f16 d, eight 4-bit fields
    let fieldSc = twoWord && !iq4xs       //! the field's sub-scale is 1 + 2 x field
    let strips16 = fmt == KqFmt.iq2s || fmt == KqFmt.iq2xs   //! sixteen per-16 strip scales after the f16 d
    let perBlockD = q40 || iq4nl          //! a per-block f16 d, no sub-scales
    let min_term = k4 || k5 || k2         //! the min term off the activation sums
    let offset = k6 ? 32 : (k3 ? 4 : (grid1 ? IQ1_EIGHTHS_BIAS : 0))   //! the code's offset, folded as sub-scale x activation-sum terms
    var te = TileEmit(q40 = q40, iq4nl32 = iq4nl || iq4xs, kq = iq3s4 ? 35 : (grid ? kq_desc(fmt).schema_id : 0))
    if (!setup_tile_emit(te, gc, p, lut)) return false
    te.gctx = gc.jit.ctx
    if (grid) {
        rm_grid_globals(te, fmt, LLVMGetGlobalParent(gc.impl))
    } elif (grid1) {
        rm_grid1_global(te, LLVMGetGlobalParent(gc.impl))
    }
    let neon = te.dotKind == DOT_SDOT
    if (tq1 && !neon && !setup_trit_rails(te, LLVMGetGlobalParent(gc.impl), p, LLVMVectorType(te.types.t_int8, 32u))) return false
    let qsb = kq_dev_qsb(fmt)
    let ssb = kq_dev_ssb(fmt)
    return rm_rows_walk(gc, te, qsb, ssb, kq_sgroup(fmt), true, 256, nt, 0) $(bi, _nblk, _paired, f) {   // nolint:STYLE037 - one register-coupled block body a format family
        let b = te.builder
        var sbv = bi
        var qoff = LLVMBuildMul(b, sbv, te.types->ConstI64(uint64(qsb)), "qoff")
        var soff = LLVMBuildMul(b, sbv, te.types->ConstI64(uint64(ssb)), "soff")
        var xoff = LLVMBuildMul(b, sbv, te.types->ConstI64(256ul), "xoff")
        var sb16 = LLVMBuildMul(b, sbv, te.types->ConstI64(16ul), "sb16")
        var xsv : LLVMOpaqueValue? [4]
        for (t in range(nt)) {
            xsv[t] = rm_xs_at(te, sbv, t, "xs{t}")
        }
        var dsc, dmn, w0, w1, site, g1ls : LLVMOpaqueValue?
        if (nv4) {
            site = LLVMBuildBitCast(b, rm_u32_at(te, te.sg, soff, ""), te.types.t_float, "site")
        } elif (twoWord) {
            w0 = rm_u32_at(te, te.sg, soff, "w0")
            var soff4 = LLVMBuildAdd(b, soff, te.types->ConstI64(4ul), "")
            w1 = rm_u32_at(te, te.sg, soff4, "w1")
            var h = LLVMBuildTrunc(b, w0, te.types.t_int16, "")
            dsc = LLVMBuildFPExt(b, LLVMBuildBitCast(b, h, LLVMHalfTypeInContext(te.gctx), ""), te.types.t_float, "d")
        } elif (strips16) {
            dsc = rm_f16_at(te, te.sg, soff, "d")
        } elif (grid1) {
            dsc = rm_grid1_d8(te, fmt, soff)
            g1ls = fmt == KqFmt.iq1m ? rm_grid1_strips(te, soff) : null
        } elif (k6 || k3) {
            var soff16 = LLVMBuildAdd(b, soff, te.types->ConstI64(16ul), "")
            dsc = rm_f16_at(te, te.sg, soff16, "d")
        } elif (tern) {
            dsc = rm_f16_at(te, te.sg, soff, "d")
            dmn = dsc
        } elif (!perBlockD) {
            dsc = rm_f16_at(te, te.sg, soff, "d")
            var soff2 = LLVMBuildAdd(b, soff, te.types->ConstI64(2ul), "")
            dmn = rm_f16_at(te, te.sg, soff2, "dmin")
        }
        var dot_sum, min_sum, offset_sum : LLVMOpaqueValue? [4]
        for (t in range(nt)) {
            dot_sum[t] = LLVMConstNull(te.vni32)
            min_sum[t] = te.types->ConstI32(0ul)
            offset_sum[t] = te.types->ConstI32(0ul)
        }
        var hmask : LLVMOpaqueValue?
        if (k3) {
            var hoff = LLVMBuildAdd(b, qoff, te.types->ConstI64(64ul), "")
            hmask = rm_load32(te, hoff, "hmask")
        }
        if ((k4 || k5) && !neon && te.width == 256) {   // the pair form: two blocks a weight load, their strips' i16 pair sums under one scaled pmaddwd, the min term a vector
            var sc16 = rm_sb_scales16(te, soff)
            var jp = 0
            while (jp < 8) {
                var codes2 = rm_pair_codes(te, qoff, jp, k5)
                for (t in range(nt)) {
                    var x2 = rm_pair_x(te, xoff, jp, t)
                    if (te.dotKind == DOT_MADDUBS) {
                        var chain = madd16_acc(te, null, codes2.lo, x2.lo)
                        chain = madd16_acc(te, chain, codes2.hi, x2.hi)
                        dot_sum[t] = madd16_flush_scaled(te, dot_sum[t], chain, rm_pair_scale16(te, sc16, jp))
                    } else {
                        var zero = LLVMConstNull(te.vni32)
                        var a0args <- [zero, codes2.lo, x2.lo]
                        var a0 = LLVMBuildCall2(b, te.dp_ty, te.dp_decl, a0args, "")
                        var a1args <- [a0, codes2.hi, x2.hi]
                        var a = LLVMBuildCall2(b, te.dp_ty, te.dp_decl, a1args, "pdot{jp}")
                        dot_sum[t] = LLVMBuildAdd(b, dot_sum[t], LLVMBuildMul(b, a, rm_pair_scale32(te, sc16, jp), ""), "isum{t}")
                    }
                }
                jp += 2
            }
            for (t in range(nt)) {
                var dq = LLVMBuildFMul(b, dsc, xsv[t], "dq")
                var af = LLVMBuildSIToFP(b, dot_sum[t], te.vnf32, "af")
                f[t] = fold_fma(te, af, splat_to(te, te.vnf32, dq, "dqv"), f[t], "fsb{t}")
                var ndmq = LLVMBuildFSub(b, LLVMConstNull(te.types.t_float), LLVMBuildFMul(b, dmn, xsv[t], ""), "ndmq")
                var mf = LLVMBuildSIToFP(b, rm_sb_min_vec(te, soff, sb16, t), te.vnf32, "mf")
                f[t] = fold_fma(te, mf, splat_to(te, te.vnf32, ndmq, "ndmqv"), f[t], "fm{t}")
            }
            return
        }
        let blocks_per_vec = neon ? 1 : te.width / 256
        let loMask <- [for (i in range(16)); i]
        let hiMask <- [for (i in range(16)); 16 + i]
        let cat <- [for (i in range(64)); i]
        var ssc : LLVMOpaqueValue? [16]   // nv4, [token x 4 + vector]: the sixteen strip scales at half x site x the token's scale, rv lanes a vector
        let nv4Korder <- [for (i in range(32)); (i / 8 == 1 || i / 8 == 2) ? i ^ 24 : i]   // the file's pairing: a block's low nibbles are elements 0-7 and 16-23, its high ones 8-15 and 24-31
        if (nv4) {
            var ue16 = load_vec(te, te.v16i8, te.wg, LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(NV4_QSB)), ""), "ue16")
            var siteXsv : LLVMOpaqueValue? [4]
            for (t in range(nt)) {
                siteXsv[t] = splat_f32(te, LLVMBuildFMul(b, site, xsv[t], ""), "sxs{t}")
            }
            for (k in range(16 / te.rv)) {
                var inscope sub_mask <- [for (i in range(te.rv)); k * te.rv + i]
                var sub = LLVMBuildShuffleVector(b, te.types, ue16, ue16, sub_mask, "")
                var sv = ue4m3_half_ir(te, LLVMBuildZExt(b, sub, te.vni32, ""), "ue{k}")
                for (t in range(nt)) {
                    ssc[t * 4 + k] = LLVMBuildFMul(b, sv, siteXsv[t], "ssc{t}_{k}")
                }
            }
        }
        var j = 0
        while (j < 8) {
            // the vector's blocks' codes in k order and their sub-scales (the low strip or whole block, and the high strip)
            var codes, sc0, sc1, mn0, mn1 : LLVMOpaqueValue? [2]
            for (tb in range(blocks_per_vec)) {
                let jj = j + tb
                var c : LLVMOpaqueValue?
                if (grid) {
                    c = rm_grid_block(te, fmt, qoff, jj, "gw{jj}")
                } elif (grid1) {
                    c = rm_grid1_block(te, fmt, qoff, jj, "g1w{jj}")
                } elif (k4 || k5 || q40 || iq4nl || iq4xs || iq3s4 || nv4) {
                    var noff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(16 * jj)), "")
                    c = rm_nib_codes(te, noff, "nib{jj}")
                    if (nv4) {
                        c = LLVMBuildShuffleVector(b, te.types, c, c, nv4Korder, "nibk{jj}")
                    }
                    if (k5) {
                        var hoff5 = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(128 + 4 * jj)), "")
                        var qh = rm_k5_qh(te, hoff5, "qh{jj}")
                        c = LLVMBuildOr(b, c, qh, "c5_{jj}")
                    }
                } elif (k6) {
                    var noff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(16 * jj)), "")
                    var nib = rm_nib_codes(te, noff, "nib{jj}")
                    var hoff6 = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64(128 + (jj / 4) * 32)), "")
                    var hi2 = rm_crumbs(te, hoff6, 2 * (jj % 4), "hi{jj}")
                    var hi4 = LLVMBuildShl(b, hi2, const_splat(te.types.t_int8, 32, 4ul), "")
                    c = LLVMBuildOr(b, nib, hi4, "c6_{jj}")
                } elif (tq1) {
                    c = rm_tq1_block(te, qoff, jj, "t1_{jj}")
                } else {   // k3, k2: the 2-bit lanes off the superblock's four 32-byte fields
                    var coff = LLVMBuildAdd(b, qoff, te.types->ConstI64(uint64((jj / 4) * 32)), "")
                    c = rm_crumbs(te, coff, 2 * (jj % 4), "c2_{jj}")
                    if (k3) {
                        var hb = jj == 0 ? hmask : LLVMBuildLShr(b, hmask, const_splat(te.types.t_int8, 32, uint64(jj)), "")
                        var h1 = LLVMBuildAnd(b, hb, const_splat(te.types.t_int8, 32, 1ul), "")
                        var h4 = LLVMBuildShl(b, h1, const_splat(te.types.t_int8, 32, 2ul), "")
                        c = LLVMBuildOr(b, c, h4, "c3_{jj}")
                    }
                }
                codes[tb] = c
                mn0[tb] = te.types->ConstI32(0ul)
                mn1[tb] = te.types->ConstI32(0ul)
                if (k4 || k5) {
                    var o = LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(4 + jj)), "")
                    sc0[tb] = rm_u8_at(te, te.sg, o, "sc{jj}")
                    sc1[tb] = sc0[tb]
                    var om = LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(12 + jj)), "")
                    mn0[tb] = rm_u8_at(te, te.sg, om, "mn{jj}")
                    mn1[tb] = mn0[tb]
                } elif (k6 || k3) {
                    var o0 = LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(2 * jj)), "")
                    var o1 = LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(2 * jj + 1)), "")
                    sc0[tb] = rm_i8_at(te, te.sg, o0, "sc{jj}a")
                    sc1[tb] = rm_i8_at(te, te.sg, o1, "sc{jj}b")
                } elif (tern) {
                    sc0[tb] = te.types->ConstI32(uint64(TQ2_K2_PAIR & 15))
                    sc1[tb] = sc0[tb]
                    mn0[tb] = te.types->ConstI32(uint64(TQ2_K2_PAIR >> 4))
                    mn1[tb] = mn0[tb]
                } elif (k2) {
                    var o0 = LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(4 + 2 * jj)), "")
                    var o1 = LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(4 + 2 * jj + 1)), "")
                    var p0 = rm_u8_at(te, te.sg, o0, "")
                    var p1 = rm_u8_at(te, te.sg, o1, "")
                    sc0[tb] = LLVMBuildAnd(b, p0, te.types->ConstI32(15ul), "sc{jj}a")
                    sc1[tb] = LLVMBuildAnd(b, p1, te.types->ConstI32(15ul), "sc{jj}b")
                    mn0[tb] = LLVMBuildLShr(b, p0, te.types->ConstI32(4ul), "mn{jj}a")
                    mn1[tb] = LLVMBuildLShr(b, p1, te.types->ConstI32(4ul), "mn{jj}b")
                } elif (iq4xs) {
                    var lo4 = LLVMBuildAnd(b, LLVMBuildLShr(b, w1, te.types->ConstI32(uint64(4 * jj)), ""), te.types->ConstI32(15ul), "")
                    var hi2 = LLVMBuildAnd(b, LLVMBuildLShr(b, w0, te.types->ConstI32(uint64(16 + 2 * jj)), ""), te.types->ConstI32(3ul), "")
                    var ls = LLVMBuildOr(b, lo4, LLVMBuildShl(b, hi2, te.types->ConstI32(4ul), ""), "")
                    sc0[tb] = LLVMBuildSub(b, ls, te.types->ConstI32(32ul), "ls{jj}")
                    sc1[tb] = sc0[tb]
                } elif (fieldSc) {
                    var lo4 = LLVMBuildAnd(b, LLVMBuildLShr(b, w1, te.types->ConstI32(uint64(4 * jj)), ""), te.types->ConstI32(15ul), "")
                    sc0[tb] = LLVMBuildAdd(b, LLVMBuildShl(b, lo4, te.types->ConstI32(1ul), ""), te.types->ConstI32(1ul), "gs{jj}")
                    sc1[tb] = sc0[tb]
                } elif (strips16) {
                    var o0 = LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(4 + 2 * jj)), "")
                    var o1 = LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(4 + 2 * jj + 1)), "")
                    sc0[tb] = rm_u8_at(te, te.sg, o0, "sc{jj}a")
                    sc1[tb] = rm_u8_at(te, te.sg, o1, "sc{jj}b")
                } elif (grid1 && g1ls != null) {   // iq1m: lanes off the superblock's strip vector, which the scale vectors fold to shuffles of
                    sc0[tb] = LLVMBuildExtractElement(b, g1ls, te.types->ConstI32(uint64(2 * jj)), "ls{2 * jj}")
                    sc1[tb] = LLVMBuildExtractElement(b, g1ls, te.types->ConstI32(uint64(2 * jj + 1)), "ls{2 * jj + 1}")
                } elif (grid1) {
                    var ls = rm_grid1_scales(te, qoff, jj)
                    sc0[tb] = ls
                    sc1[tb] = ls
                } elif (nv4) {
                    sc0[tb] = null
                    sc1[tb] = null
                } else {   // q40, iq4nl: the block's own f16 d
                    var o = LLVMBuildAdd(b, soff, te.types->ConstI64(uint64(2 * jj)), "")
                    sc0[tb] = rm_f16_at(te, te.sg, o, "bd{jj}")
                    sc1[tb] = sc0[tb]
                }
                // the min and offset terms, a token each: sub-scale (or min) x the strip's activation sums
                for (t in range(nt)) {
                    var i0 = LLVMBuildAdd(b, sb16, te.types->ConstI64(uint64(2 * jj)), "")
                    var i1 = LLVMBuildAdd(b, sb16, te.types->ConstI64(uint64(2 * jj + 1)), "")
                    if (min_term) {
                        var t0 = LLVMBuildMul(b, mn0[tb], rm_xbs_at(te, i0, t, ""), "")
                        var t1 = LLVMBuildMul(b, mn1[tb], rm_xbs_at(te, i1, t, ""), "")
                        min_sum[t] = LLVMBuildAdd(b, min_sum[t], LLVMBuildAdd(b, t0, t1, ""), "bsum{t}")
                    } elif (offset != 0) {
                        var t0 = LLVMBuildMul(b, sc0[tb], rm_xbs_at(te, i0, t, ""), "")
                        var t1 = LLVMBuildMul(b, sc1[tb], rm_xbs_at(te, i1, t, ""), "")
                        offset_sum[t] = LLVMBuildAdd(b, offset_sum[t], LLVMBuildAdd(b, t0, t1, ""), "osum{t}")
                    }
                }
            }
            var wlo, whi, wv : LLVMOpaqueValue?
            if (neon) {
                var c = codes[0]
                var clo = LLVMBuildShuffleVector(b, te.types, c, c, loMask, "clo")
                var chi = LLVMBuildShuffleVector(b, te.types, c, c, hiMask, "chi")
                wlo = clo
                whi = chi
                if (lut) {
                    wlo = lut_lookup(te, clo, "wlo")
                    whi = lut_lookup(te, chi, "whi")
                }
            } else {
                var cv : LLVMOpaqueValue?
                if (blocks_per_vec == 1) {
                    cv = codes[0]
                } else {
                    cv = LLVMBuildShuffleVector(b, te.types, codes[0], codes[1], cat, "codes64")
                }
                wv = cv
                if (lut) {
                    wv = lut_lookup(te, cv, "w")
                }
            }
            var bj = LLVMBuildAdd(b, LLVMBuildMul(b, sbv, te.types->ConstI64(8ul), ""), te.types->ConstI64(uint64(j)), "")
            var q0 = sc0[0]
            var q1 = blocks_per_vec == 2 ? sc1[0] : sc0[0]
            var q2 = blocks_per_vec == 2 ? sc0[1] : sc1[0]
            var q3 = blocks_per_vec == 2 ? sc1[1] : sc1[0]
            for (t in range(nt)) {
                if (neon) {
                    var boff = LLVMBuildAdd(b, xoff, te.types->ConstI64(uint64(32 * j)), "")
                    var x0 = load_v16i8(te, te.x[t], boff, "x0")
                    var boff1 = LLVMBuildAdd(b, boff, te.types->ConstI64(16ul), "")
                    var x1 = load_v16i8(te, te.x[t], boff1, "x1")
                    if (perBlockD) {
                        var zero4 = LLVMConstNull(te.vni32)
                        var args0 <- [zero4, wlo, x0]
                        var a0 = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args0, "a0")
                        var args1 <- [a0, whi, x1]
                        var a = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args1, "a")
                        var dq = LLVMBuildFMul(b, sc0[0], xsv[t], "")
                        var dqv = splat_to(te, te.vnf32, dq, "dq")
                        var af = LLVMBuildSIToFP(b, a, te.vnf32, "af")
                        f[t] = fold_fma(te, af, dqv, f[t], "fblk{t}")
                    } elif (perStripFloat) {
                        var zero4 = LLVMConstNull(te.vni32)
                        var args0 <- [zero4, wlo, x0]
                        var a0 = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args0, "a0")
                        var args1 <- [zero4, whi, x1]
                        var a1 = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args1, "a1")
                        var ssv = ssc[t * 4 + (2 * j) / te.rv]
                        var inscope m0 <- [for (_i in range(te.rv)); (2 * j) % te.rv]
                        var inscope m1 <- [for (_i in range(te.rv)); (2 * j) % te.rv + 1]
                        var dq0 = LLVMBuildShuffleVector(b, te.types, ssv, ssv, m0, "dq0")
                        var dq1 = LLVMBuildShuffleVector(b, te.types, ssv, ssv, m1, "dq1")
                        f[t] = fold_fma(te, LLVMBuildSIToFP(b, a0, te.vnf32, ""), dq0, f[t], "flo{t}")
                        f[t] = fold_fma(te, LLVMBuildSIToFP(b, a1, te.vnf32, ""), dq1, f[t], "fhi{t}")
                    } else {
                        var scaled = rm_dot_strips_neon(te, wlo, whi, x0, x1, sc0[0], sc1[0])
                        dot_sum[t] = LLVMBuildAdd(b, dot_sum[t], scaled, "isum{t}")
                    }
                } else {
                    var xv = rm_x_vec(te, bj, blocks_per_vec, t)
                    if (perBlockD) {
                        var a = rm_dot_vec(te, wv, xv)
                        var dq0 = LLVMBuildFMul(b, sc0[0], xsv[t], "")
                        var dq1 = blocks_per_vec == 2 ? LLVMBuildFMul(b, sc0[1], xsv[t], "") : dq0
                        var dqv = rm_scale_lanes(te, dq0, dq1, blocks_per_vec, "dq")
                        var af = LLVMBuildSIToFP(b, a, te.vnf32, "af")
                        f[t] = fold_fma(te, af, dqv, f[t], "fblk{t}")
                    } elif (perStripFloat) {
                        var a = rm_dot_vec(te, wv, xv)
                        var sidx : int [4]
                        for (q in range(4)) {
                            sidx[q] = blocks_per_vec == 2 ? 2 * j + q : 2 * j + q / 2
                        }
                        var inscope qmask <- [for (i in range(te.rv)); sidx[i / (te.rv / 4)] % te.rv]
                        var ssv = ssc[t * 4 + (2 * j) / te.rv]
                        var dqv = LLVMBuildShuffleVector(b, te.types, ssv, ssv, qmask, "dq")
                        var af = LLVMBuildSIToFP(b, a, te.vnf32, "af")
                        f[t] = fold_fma(te, af, dqv, f[t], "fblk{t}")
                    } else {
                        var scaled = rm_dot_strips(te, wv, xv, q0, q1, q2, q3, signedW)
                        dot_sum[t] = LLVMBuildAdd(b, dot_sum[t], scaled, "isum{t}")
                    }
                }
            }
            j += blocks_per_vec
        }
        if (!perBlockD && !perStripFloat) {
            for (t in range(nt)) {
                var dq = LLVMBuildFMul(b, dsc, xsv[t], "dq")
                var dqv = splat_to(te, te.vnf32, dq, "dqv")
                var af = LLVMBuildSIToFP(b, dot_sum[t], te.vnf32, "af")
                f[t] = fold_fma(te, af, dqv, f[t], "fsb{t}")
                if (offset != 0) {   //! the signed code's offset: f -= d x xs x offset x sum(sub-scale x strip sum)
                    var osf = LLVMBuildSIToFP(b, offset_sum[t], te.types.t_float, "")
                    var corr = LLVMBuildFMul(b, LLVMBuildFMul(b, osf, dq, ""), LLVMConstReal(te.types.t_float, double(offset)), "ocorr")
                    var cv0 = LLVMBuildInsertElement(b, LLVMConstNull(te.vnf32), corr, te.types->ConstI32(0ul), "")
                    f[t] = LLVMBuildFSub(b, f[t], cv0, "fo{t}")
                }
                if (min_term) {   //! the min term: f -= dmin x xs x sum(min x block sum)
                    var bsf = LLVMBuildSIToFP(b, min_sum[t], te.types.t_float, "")
                    var dmq = LLVMBuildFMul(b, dmn, xsv[t], "")
                    var corr = LLVMBuildFMul(b, bsf, dmq, "mcorr")
                    var cv0 = LLVMBuildInsertElement(b, LLVMConstNull(te.vnf32), corr, te.types->ConstI32(0ul), "")
                    f[t] = LLVMBuildFSub(b, f[t], cv0, "fm{t}")
                }
            }
        }
    }
}

def private rm_kq_gemv_gen(var gc : LlvmCodeCtx) : bool => rm_kq_gen(gc, 1)
def private rm_kq_tile4_gen(var gc : LlvmCodeCtx) : bool => rm_kq_gen(gc, 4)

let private Q20_SHIFT = 1    //! the dword shift-and-mask spread
let private Q20_SHUF = 2     //! the byte replicate under a word shift
let private Q20_MSHIFT = 3   //! the VBMI multishift

//! the q20 spread a perm's `spread` knob names, the replicate where it names none
def private q20_spread_of(p : TilePerm) : int => p.spread == "shift" ? Q20_SHIFT : (p.spread == "mshift" ? Q20_MSHIFT : Q20_SHUF)

//! one per-lane integer constant vector of `lanes` lanes of `elemTy`, lane k `v(k)`
def private const_lanes(elemTy : LLVMOpaqueType?; lanes : int; v : block<(k : int) : int>) : LLVMOpaqueValue? {
    var elems <- [for (k in range(lanes)); LLVMConstInt(elemTy, uint64(invoke(v, k)), 0)]
    return LLVMConstVector(array_data_ptr(elems), uint(lanes))
}

//! q20 2-bit codes off `words` (`nwords` block code words of eight bytes) as a byte vector of 16 x length(groups) lanes:
//! 16-byte group g the codes 16h .. 16h + 15 of word w, (w, h) = groups[g] - in the k order, the shift spread's in the
//! transposed order `rm_x_order` gives the activation
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#q20-code-spreads")]
def private q20_spread(var te : TileEmit; var words : LLVMOpaqueValue?; nwords : int; groups : array<int2>; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let lanes = 16 * length(groups)
    var bty = LLVMVectorType(te.types.t_int8, uint(lanes))
    if (te.q20Spread == Q20_MSHIFT) {
        let qsel <- [for (q in range(lanes / 8)); groups[q / 2].x]
        var w64 = LLVMBuildBitCast(b, words, LLVMVectorType(te.types.t_int64, uint(nwords)), "")
        var placed = LLVMBuildBitCast(b, LLVMBuildShuffleVector(b, te.types, w64, w64, qsel, ""), bty, "")
        let ctrl <- [for (o in range(lanes)); 2 * (16 * groups[o / 16].y + o % 16)]
        return LLVMBuildAnd(b, vbmi_mshift(te, placed, ctrl, ""), const_splat(te.types.t_int8, lanes, 3ul), name)
    }
    if (te.q20Spread == Q20_SHIFT) {
        let dsel <- [for (dw in range(lanes / 4)); 2 * groups[dw / 4].x + groups[dw / 4].y]
        var w32 = LLVMBuildBitCast(b, words, LLVMVectorType(te.types.t_int32, uint(2 * nwords)), "")
        var placed = LLVMBuildShuffleVector(b, te.types, w32, w32, dsel, "")
        var shamt = const_lanes(te.types.t_int32, lanes / 4) $(dw) => 2 * (dw % 4)
        var shifted = LLVMBuildLShr(b, placed, shamt, "")
        return LLVMBuildBitCast(b, LLVMBuildAnd(b, shifted, const_splat(te.types.t_int32, lanes / 4, 0x03030303ul), ""), bty, name)
    }
    let bsel <- [for (o in range(lanes)); 8 * groups[o / 16].x + 4 * groups[o / 16].y + (o % 16) / 4]
    var w8 = LLVMBuildBitCast(b, words, LLVMVectorType(te.types.t_int8, uint(8 * nwords)), "")
    var rep = LLVMBuildShuffleVector(b, te.types, w8, w8, bsel, "")
    var w16ty = LLVMVectorType(te.types.t_int16, uint(lanes / 2))
    var wshift = const_lanes(te.types.t_int16, lanes / 2) $(w) => w % 2 == 0 ? 0 : 4
    var a = LLVMBuildLShr(b, LLVMBuildBitCast(b, rep, w16ty, ""), wshift, "")
    var lo = LLVMBuildAnd(b, a, const_splat(te.types.t_int16, lanes / 2, 0x0003ul), "")
    var hi = LLVMBuildAnd(b, LLVMBuildLShr(b, a, const_splat(te.types.t_int16, lanes / 2, 2ul), ""), const_splat(te.types.t_int16, lanes / 2, 0x0300ul), "")
    return LLVMBuildBitCast(b, LLVMBuildOr(b, lo, hi, ""), bty, name)
}

//! spread codes `c` as the perm's levels: the signed lanes q - 1, or the codes themselves
def private q20_levels(te : TileEmit; var c : LLVMOpaqueValue?; lanes : int; name : string) : LLVMOpaqueValue? {
    return c if (!te.q20Signed)
    return LLVMBuildSub(te.builder, c, const_splat(te.types.t_int8, lanes, 1ul), name)
}

//! the half-block groups of `nblk` consecutive blocks over `lanes` lanes, 16 a group: (block, half), a lone block twice where the
//! vector holds two (the widened activation's zero half meets the copy)
def private rm_block_groups(nblk, lanes : int) : array<int2> =>
    <- [for (g in range(lanes / 16)); int2(g / 2 % nblk, g % 2)]

//! the levels of `nblk` consecutive q20 blocks at byte offset `off` of the row's quant plane over `lanes` lanes, 16 a block half
def private rm_q20_codes(var te : TileEmit; var off : LLVMOpaqueValue?; nblk, lanes : int; name : string) : LLVMOpaqueValue? {
    var words = load_vec(te, LLVMVectorType(te.types.t_int64, uint(nblk)), te.wg, off, "q20w")
    let groups <- rm_block_groups(nblk, lanes)
    return q20_levels(te, q20_spread(te, words, nblk, groups, ""), lanes, name)
}

//! the rows' quant words of type `wty` at byte offset `off` of each row's plane, one lane a row
def private rm_rows_words(var te : TileEmit; var off : LLVMOpaqueValue?; wty : LLVMOpaqueType?) : LLVMOpaqueValue? {
    let b = te.builder
    var words = LLVMGetUndef(LLVMVectorType(wty, uint(te.rm_rpv)))
    for (i in range(te.rm_rpv)) {
        var qp = LLVMBuildGEP2(b, te.types.t_int8, te.rm_wg[i], off, "")
        words = LLVMBuildInsertElement(b, words, LLVMBuildLoad2Aligned(b, wty, qp, 1u, ""), te.types->ConstI32(uint64(i)), "")
    }
    return words
}

//! the rows' levels of one q20 block (eight code bytes at `off` of each row's plane) over two weight-width vectors, a 128-bit
//! lane a row: the codes k 0..15, then 16..31
def private rm_rows_q20(var te : TileEmit; var off : LLVMOpaqueValue?) : tuple<lo : LLVMOpaqueValue?; hi : LLVMOpaqueValue?> {
    let b = te.builder
    var words = rm_rows_words(te, off, te.types.t_int64)
    let twice <- [for (q in range(2 * te.rm_rpv)); q / 2]
    var lanesWords = LLVMBuildShuffleVector(b, te.types, words, words, twice, "q20rw")
    let lanes = te.width / 8
    let loG <- [for (i in range(te.rm_rpv)); int2(2 * i, 0)]
    let hiG <- [for (i in range(te.rm_rpv)); int2(2 * i, 1)]
    return (lo = q20_levels(te, q20_spread(te, lanesWords, 2 * te.rm_rpv, loG, ""), lanes, "q20lo"),
            hi = q20_levels(te, q20_spread(te, lanesWords, 2 * te.rm_rpv, hiG, ""), lanes, "q20hi"))
}

//! q10 sign bits off `words` (`nwords` block sign words) as an i1 lane vector of 16 x length(groups) lanes, set where the weight
//! is +d: 16-lane group g the bits 16h .. 16h + 15 of word w, (w, h) = groups[g] - the words' halfwords picked and read as a
//! mask register (`q10Mask`), else each lane's byte replicated and tested against its bit
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#q10-sign-tests")]
def private q10_signs(var te : TileEmit; var words : LLVMOpaqueValue?; nwords : int; groups : array<int2>; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    let lanes = 16 * length(groups)
    if (te.q10Mask) {
        let hsel <- [for (g in range(length(groups))); 2 * groups[g].x + groups[g].y]
        var w16 = LLVMBuildBitCast(b, words, LLVMVectorType(te.types.t_int16, uint(2 * nwords)), "")
        var picked = LLVMBuildShuffleVector(b, te.types, w16, w16, hsel, "")
        return LLVMBuildBitCast(b, picked, LLVMVectorType(te.types.t_int1, uint(lanes)), name)
    }
    let bsel <- [for (o in range(lanes)); 4 * groups[o / 16].x + 2 * groups[o / 16].y + (o % 16) / 8]
    var w8 = LLVMBuildBitCast(b, words, LLVMVectorType(te.types.t_int8, uint(4 * nwords)), "")
    var rep = LLVMBuildShuffleVector(b, te.types, w8, w8, bsel, "")
    var bit = const_lanes(te.types.t_int8, lanes) $(o) => 1 << (o % 8)
    return LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntEQ, LLVMBuildAnd(b, rep, bit, ""), bit, name)
}

//! q10 sign lanes `m` as the weight bytes the dot reads: ones under the x64 flip (the activation carries the sign), +-1 under
//! NEON's signed "s" dot, the bit as 0/1 under the "u" levels
def private q10_weights(te : TileEmit; var m : LLVMOpaqueValue?; lanes : int; name : string) : LLVMOpaqueValue? {
    var one = const_splat(te.types.t_int8, lanes, 1ul)
    return one if (te.q10Flip && te.dotKind != DOT_SDOT)
    var clear = te.q10Flip ? const_splat(te.types.t_int8, lanes, 255ul) : LLVMConstNull(LLVMVectorType(te.types.t_int8, uint(lanes)))
    return LLVMBuildSelect(te.builder, m, one, clear, name)
}

//! activation bytes `x` (a weight-width vector) negated where q10 sign lane `m` is clear - the x64 flip's dot operand; `x`
//! itself under every other level, home and format
def private q10_flip(te : TileEmit; var m, x : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    return x if (!te.q10Flip || te.dotKind == DOT_SDOT)
    var neg = LLVMBuildSub(te.builder, LLVMConstNull(te.vwi8), x, "")
    return LLVMBuildSelect(te.builder, m, x, neg, name)
}

//! the sign lanes of `nblk` consecutive q10 blocks at byte offset `off` of the row's quant plane over `lanes` lanes, 16 a block half
def private rm_q10_signs(var te : TileEmit; var off : LLVMOpaqueValue?; nblk, lanes : int; name : string) : LLVMOpaqueValue? {
    var words = load_vec(te, LLVMVectorType(te.types.t_int32, uint(nblk)), te.wg, off, "q10w")
    let groups <- rm_block_groups(nblk, lanes)
    return q10_signs(te, words, nblk, groups, name)
}

//! the rows' sign lanes of one q10 block (the sign word at `off` of each row's plane) over two weight-width lane vectors, a
//! 128-bit lane a row: the bits k 0..15, then 16..31
def private rm_rows_q10(var te : TileEmit; var off : LLVMOpaqueValue?) : tuple<lo : LLVMOpaqueValue?; hi : LLVMOpaqueValue?> {
    var words = rm_rows_words(te, off, te.types.t_int32)
    let loG <- [for (i in range(te.rm_rpv)); int2(i, 0)]
    let hiG <- [for (i in range(te.rm_rpv)); int2(i, 1)]
    return (lo = q10_signs(te, words, te.rm_rpv, loG, "q10lo"), hi = q10_signs(te, words, te.rm_rpv, hiG, "q10hi"))
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#row-major-walk")]
def private rm_b32_gen(var gc : LlvmCodeCtx; nt : int) : bool { // nolint:STYLE038 - one register-coupled block body a format family
    if (!ptrs_then_i64_signature(gc.fn, 6, nt > 1 ? 2 : 3)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    let fmt = rm_gen_fmt(gc)
    let lut = fmt == KqFmt.iq4nl32 || fmt == KqFmt.q4032 || fmt == KqFmt.mx4
    let q5 = fmt == KqFmt.q51 || fmt == KqFmt.q5032
    let q20 = fmt == KqFmt.q20
    let q10 = fmt == KqFmt.q10
    return false if (!lut && !q5 && !q20 && !q10)
    var te = TileEmit(iq4nl32 = fmt == KqFmt.iq4nl32 || fmt == KqFmt.q4032, q40 = fmt == KqFmt.q4032, mx4 = fmt == KqFmt.mx4,
        q51 = fmt == KqFmt.q51, q5032 = fmt == KqFmt.q5032, q20 = q20, q20Signed = q20 && p.lev == "s", q20Spread = q20 ? q20_spread_of(p) : 0,
        q10 = q10, q10Flip = q10 && p.lev == "s", q10Mask = q10 && p.spread == "mask")
    if (!setup_tile_emit(te, gc, p, lut)) return false
    te.gctx = gc.jit.ctx
    let neon = te.dotKind == DOT_SDOT
    if (p.spread == "plane") {
        return false if ((!q10 && !q20) || !neon)
        if (nt == 1) {   //! the GEMV alone: its four-token tile keeps the block walk below
            te.rm_planes = q10 ? 8 : 4
            return rm_rows_walk(gc, te, 16l, 2l, 1l, true, 16 * te.rm_planes, 1, 0) $(bi, _nblk, _paired, f) {
                f[0] = q10 ? rm_q10_plane_span(te, bi, f[0]) : rm_q20_plane_span(te, bi, f[0])
            }
        }
    }
    let qsb = kq_qsb(fmt)
    let sgroup = kq_sgroup(fmt)
    let ssb = kq_sbytes(fmt, sgroup)
    let mx4 = fmt == KqFmt.mx4
    let q51 = fmt == KqFmt.q51
    let q5032 = fmt == KqFmt.q5032
    let signedW = lut || te.q20Signed
    let q20u = q20 && !te.q20Signed
    let q10u = q10 && !te.q10Flip
    let asum = q5 || q20u || q10u
    return rm_rows_walk(gc, te, qsb, ssb, sgroup, true, 32, nt, neon ? 0 : te.width / 128) $(bi, nblk, paired, f) {   // nolint:STYLE037 - one register-coupled block body a format family
        let b = te.builder
        var biv = bi
        if (paired) {   //! the row-lane form: a 128-bit lane a row's 16 nibble bytes (k and k+16), the rows' scales over the lanes
            var qoffp = LLVMBuildMul(b, biv, te.types->ConstI64(uint64(qsb)), "qoff")
            var clo, chi : LLVMOpaqueValue?
            if (q20) {
                var c = rm_rows_q20(te, qoffp)
                clo = c.lo
                chi = c.hi
            } elif (q10) {
                var s = rm_rows_q10(te, qoffp)
                clo = s.lo
                chi = s.hi
            } else {
                var nv = rm_rows_v16(te, qoffp, "nv")
                var nib = nibbles(te, nv, "clo", "chi")
                clo = nib.lo
                chi = nib.hi
            }
            if (q5) {
                var hoff = LLVMBuildAdd(b, qoffp, te.types->ConstI64(16ul), "")
                clo = LLVMBuildOr(b, clo, rm_rows_qh16(te, hoff, 0, "qhlo"), "c5lo")
                chi = LLVMBuildOr(b, chi, rm_rows_qh16(te, hoff, 1, "qhhi"), "c5hi")
            }
            var wlo = q10 ? q10_weights(te, clo, te.width / 8, "wlo") : (lut ? lut_lookup(te, clo, "wlo") : clo)
            var whi = q10 ? q10_weights(te, chi, te.width / 8, "whi") : (lut ? lut_lookup(te, chi, "whi") : chi)
            var soffp = emit_soff(b, te, biv, ssb, sgroup, "soff")
            var ds, ms : LLVMOpaqueValue? [4]
            for (i in range(te.rm_rpv)) {
                ds[i] = mx4 ? rm_e8m0_at(te, te.rm_sg[i], soffp, "e{i}") : rm_f16_at(te, te.rm_sg[i], soffp, "d{i}")
                if (q51) {
                    var moff = LLVMBuildAdd(b, soffp, te.types->ConstI64(2ul), "")
                    ms[i] = rm_f16_at(te, te.rm_sg[i], moff, "m{i}")
                }
            }
            var dsv = rm_row_lanes(te, ds, "dsv")   //! the rows' scales over the lanes once a block; a token's xs splat times them
            var msv : LLVMOpaqueValue?
            if (q51) {
                msv = rm_row_lanes(te, ms, "msv")
            }
            var xoff = LLVMBuildMul(b, biv, te.types->ConstI64(32ul), "xoff")
            var xoff1 = LLVMBuildAdd(b, xoff, te.types->ConstI64(16ul), "")
            for (t in range(nt)) {
                var xlo = rm_x_bcast(te, xoff, t, "xlo{t}")
                var xhi = rm_x_bcast(te, xoff1, t, "xhi{t}")
                var isum = rm_pair_dot(te, wlo, whi, q10 ? q10_flip(te, clo, xlo, "fxlo{t}") : xlo, q10 ? q10_flip(te, chi, xhi, "fxhi{t}") : xhi, signedW)
                var xsum : LLVMOpaqueValue?
                if (asum) {
                    var ones = splat_i8w(te, 1)
                    xsum = rm_pair_dot(te, ones, ones, xlo, xhi, false)
                }
                if (q5032) {
                    isum = LLVMBuildSub(b, isum, LLVMBuildShl(b, xsum, splat_i32n(te, 4), ""), "isum5")
                } elif (q20u) {
                    isum = LLVMBuildSub(b, isum, xsum, "isum2")
                } elif (q10u) {
                    isum = LLVMBuildSub(b, LLVMBuildShl(b, isum, splat_i32n(te, 1), ""), xsum, "isum1")
                }
                var q = rm_xs_at(te, biv, t, "q{t}")
                var qv = splat_to(te, te.vnf32, q, "qv{t}")
                var dv = LLVMBuildFMul(b, dsv, qv, "dv{t}")
                var af = LLVMBuildSIToFP(b, isum, te.vnf32, "af")
                f[t] = fold_fma(te, af, dv, f[t], "fnew{t}")
                if (q51) {
                    var mv = LLVMBuildFMul(b, msv, qv, "mv{t}")
                    var xf = LLVMBuildSIToFP(b, xsum, te.vnf32, "xf")
                    f[t] = fold_fma(te, xf, mv, f[t], "fnew5{t}")
                }
            }
            return
        }
        var codes, qoff, d, m : LLVMOpaqueValue? [2]
        for (j in range(nblk)) {
            var bij = j == 0 ? biv : LLVMBuildAdd(b, biv, te.types->ConstI64(1ul), "")
            qoff[j] = LLVMBuildMul(b, bij, te.types->ConstI64(uint64(qsb)), "qoff{j}")
            if (!q20 && !q10) {
                codes[j] = rm_nib_codes(te, qoff[j], "codes{j}")
            }
            if (q5) {
                var hoff = LLVMBuildAdd(b, qoff[j], te.types->ConstI64(16ul), "")
                var qh = rm_qh_codes(te, hoff, "qh{j}")
                codes[j] = LLVMBuildOr(b, codes[j], qh, "codes5{j}")
            }
            if (j == 1 && sgroup % 2l == 0l) {
                d[1] = d[0]
            } else {
                var soff = emit_soff(b, te, bij, ssb, sgroup, "soff{j}")
                d[j] = mx4 ? rm_e8m0_at(te, te.sg, soff, "e{j}") : rm_f16_at(te, te.sg, soff, "d{j}")
                if (q51) {
                    var moff = LLVMBuildAdd(b, soff, te.types->ConstI64(2ul), "")
                    m[j] = rm_f16_at(te, te.sg, moff, "m{j}")
                }
            }
        }
        var wlo, whi, wv, cv, signs : LLVMOpaqueValue?
        if (neon) {
            var c = q20 ? rm_q20_codes(te, qoff[0], 1, 32, "codes0") : (q10 ? q10_weights(te, rm_q10_signs(te, qoff[0], 1, 32, "signs0"), 32, "codes0") : codes[0])
            let loMask <- [for (i in range(16)); i]
            let hiMask <- [for (i in range(16)); 16 + i]
            var clo = LLVMBuildShuffleVector(b, te.types, c, c, loMask, "clo")
            var chi = LLVMBuildShuffleVector(b, te.types, c, c, hiMask, "chi")
            wlo = clo
            whi = chi
            if (lut) {
                wlo = lut_lookup(te, clo, "wlo")
                whi = lut_lookup(te, chi, "whi")
            }
        } else {
            if (q20) {
                cv = rm_q20_codes(te, qoff[0], nblk, te.width / 8, "codes")
            } elif (q10) {
                signs = rm_q10_signs(te, qoff[0], nblk, te.width / 8, "signs")
                cv = q10_weights(te, signs, te.width / 8, "codes")
            } elif (te.width == 256) {
                cv = codes[0]
            } elif (nblk == 2) {
                let cat <- [for (i in range(64)); i]
                cv = LLVMBuildShuffleVector(b, te.types, codes[0], codes[1], cat, "codes64")
            } else {
                cv = rm_widen_block(te, codes[0], "codes64")
            }
            wv = cv
            if (lut) {
                wv = lut_lookup(te, cv, "w")
            }
        }
        for (t in range(nt)) {
            var isum, xsum : LLVMOpaqueValue?
            if (neon) {
                var zero4 = LLVMConstNull(te.vni32)
                var boff = LLVMBuildMul(b, biv, te.types->ConstI64(32ul), "boff")
                var x0 = rm_x_order(te, load_v16i8(te, te.x[t], boff, "x0"), 16, "xo0")
                var boff1 = LLVMBuildAdd(b, boff, te.types->ConstI64(16ul), "")
                var x1 = rm_x_order(te, load_v16i8(te, te.x[t], boff1, "x1"), 16, "xo1")
                var args0 <- [zero4, wlo, x0]
                var a0 = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args0, "a0")
                var args1 <- [a0, whi, x1]
                isum = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args1, "isum")
                if (asum) {
                    var ones16 = const_splat(te.types.t_int8, 16, 1ul)
                    var sargs0 <- [zero4, ones16, x0]
                    var s0 = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, sargs0, "")
                    var sargs1 <- [s0, ones16, x1]
                    xsum = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, sargs1, "xsum")
                }
            } else {
                var xv = rm_x_vec(te, biv, nblk, t)
                if (q10) {
                    xv = q10_flip(te, signs, xv, "fx{t}")
                }
                if (signedW) {
                    isum = rm_dot_vec(te, wv, xv)
                } else {
                    var zero = LLVMConstNull(te.vni32)
                    isum = kq_dot_mem(te, zero, cv, xv)
                    var ones = const_splat(te.types.t_int8, te.width / 8, 1ul)
                    var zero2 = LLVMConstNull(te.vni32)
                    xsum = kq_dot_mem(te, zero2, ones, xv)
                }
            }
            if (q5032) {   //! the level is code - 16: sixteen activation sums off the code dot
                isum = LLVMBuildSub(b, isum, LLVMBuildShl(b, xsum, splat_i32n(te, 4), ""), "isum5")
            } elif (q20u) {
                isum = LLVMBuildSub(b, isum, xsum, "isum2")
            } elif (q10u) {
                isum = LLVMBuildSub(b, LLVMBuildShl(b, isum, splat_i32n(te, 1), ""), xsum, "isum1")
            }
            var dq0 = LLVMBuildFMul(b, d[0], rm_xs_at(te, biv, t, "q0"), "dq0")
            var dq1 = dq0
            if (nblk == 2) {
                var bi1 = LLVMBuildAdd(b, biv, te.types->ConstI64(1ul), "")
                dq1 = LLVMBuildFMul(b, d[1], rm_xs_at(te, bi1, t, "q1"), "dq1")
            }
            var dv = rm_scale_lanes(te, dq0, dq1, nblk, "dv")
            var af = LLVMBuildSIToFP(b, isum, te.vnf32, "af")
            f[t] = fold_fma(te, af, dv, f[t], "fnew{t}")
            if (q51) {
                var mq0 = LLVMBuildFMul(b, m[0], rm_xs_at(te, biv, t, "mq0x"), "mq0")
                var mq1 = mq0
                if (nblk == 2) {
                    var bi1 = LLVMBuildAdd(b, biv, te.types->ConstI64(1ul), "")
                    mq1 = LLVMBuildFMul(b, m[1], rm_xs_at(te, bi1, t, "mq1x"), "mq1")
                }
                var mv = rm_scale_lanes(te, mq0, mq1, nblk, "mv")
                var xf = LLVMBuildSIToFP(b, xsum, te.vnf32, "xf")
                f[t] = fold_fma(te, xf, mv, f[t], "fnew5{t}")
            }
        }
    }
}

def private rm_b32_gemv_gen(var gc : LlvmCodeCtx) : bool => rm_b32_gen(gc, 1)
def private rm_b32_tile4_gen(var gc : LlvmCodeCtx) : bool => rm_b32_gen(gc, 4)

//! an affine block's 32 codes at byte offset `off` of the row's quant plane as unsigned bytes in k order (`mlx_code`'s
//! layout): 4-bit codes a nibble pair a byte, the even k low; 6-bit codes four a 3-byte triple at bits 6k of its
//! little-endian 24 bits; 8-bit codes a byte each
def private rm_aff_codes(var te : TileEmit; var off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    return rm_load32(te, off, name) if (te.mlxBits == 8)
    if (te.mlxBits == 4) {
        var v16 = load_v16i8(te, te.wg, off, "av")
        var lo = LLVMBuildAnd(b, v16, const_splat(te.types.t_int8, 16, 15ul), "alo")
        var hi = LLVMBuildLShr(b, v16, const_splat(te.types.t_int8, 16, 4ul), "ahi")
        let zip <- [for (k in range(32)); (k & 1) == 0 ? k / 2 : 16 + k / 2]
        return LLVMBuildShuffleVector(b, te.types, lo, hi, zip, name)
    }
    //! code 4g + r of a triple (b0, b1, b2): r 0 = b0 & 63, 1 = b0 >> 6 | b1 << 2, 2 = b1 >> 4 | b2 << 4, 3 = b2 >> 2
    var v24 = load_vec(te, LLVMVectorType(te.types.t_int8, 24u), te.wg, off, "a6")
    let lowAt <- [for (k in range(32)); 3 * (k / 4) + (k % 4 == 0 ? 0 : k % 4 - 1)]
    let highAt <- [for (k in range(32)); 3 * (k / 4) + (k % 4 == 3 ? 2 : k % 4)]
    var pv = LLVMBuildShuffleVector(b, te.types, v24, v24, lowAt, "a6p")
    var qv = LLVMBuildShuffleVector(b, te.types, v24, v24, highAt, "a6q")
    var shr = const_lanes(te.types.t_int8, 32) $(k) => k % 4 == 0 ? 0 : 8 - 2 * (k % 4)
    var shl = const_lanes(te.types.t_int8, 32) $(k) => k % 4 == 1 || k % 4 == 2 ? 2 * (k % 4) : 0
    var keep = const_lanes(te.types.t_int8, 32) $(k) => k % 4 == 1 || k % 4 == 2 ? 63 : 0
    var lo = LLVMBuildLShr(b, pv, shr, "a6lo")
    var hi = LLVMBuildAnd(b, LLVMBuildShl(b, qv, shl, ""), keep, "a6hi")
    return LLVMBuildAnd(b, LLVMBuildOr(b, lo, hi, ""), const_splat(te.types.t_int8, 32, 63ul), name)
}

//! an affine pair's half at byte offset `off` of the row's scale plane, widened: F16, or BF16 under te.mlxBf16 (`mlx_half`)
def private rm_aff_half_at(var te : TileEmit; var off : LLVMOpaqueValue?; name : string) : LLVMOpaqueValue? {
    return rm_f16_at(te, te.sg, off, name) if (!te.mlxBf16)
    let b = te.builder
    var hp = LLVMBuildGEP2(b, te.types.t_int8, te.sg, off, "")
    var h = LLVMBuildLoad2Aligned(b, te.types.t_int16, hp, 1u, "")
    var w = LLVMBuildShl(b, LLVMBuildZExt(b, h, te.types.t_int32, ""), te.types->ConstI32(16ul), "")
    return LLVMBuildBitCast(b, w, te.types.t_float, name)
}

//! the affine members' row-major kernels over their disk-order planes: per 32-block (scale x isum + bias x asum) x xs,
//! `dot_mlxq8_scalar`'s integer terms - the 8-bit codes ride as signed levels (code - 128), + 128 x asum restoring the dot
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#row-major-walk")]
def private rm_aff_gen(var gc : LlvmCodeCtx; nt : int) : bool { // nolint:STYLE038 - one register-coupled block body a format family
    if (!ptrs_then_i64_signature(gc.fn, 6, nt > 1 ? 2 : 3)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    let fmt = rm_gen_fmt(gc)
    return false if (!kq_mlx_affine(fmt))
    var te = TileEmit(mlxBits = kq_mlx_bits(fmt), mlxBf16 = kq_mlx_bf16(fmt))
    if (!setup_tile_emit(te, gc, p, false)) return false
    te.gctx = gc.jit.ctx
    let neon = te.dotKind == DOT_SDOT
    let qsb = kq_qsb(fmt)
    let signedLevels = te.mlxBits == 8
    return rm_rows_walk(gc, te, qsb, kq_ssb(fmt), kq_sgroup(fmt), true, 32, nt, 0) $(bi, nblk, _paired, f) {
        let b = te.builder
        var biv = bi
        var codes, sc, bs, bij : LLVMOpaqueValue? [2]
        for (j in range(nblk)) {
            bij[j] = j == 0 ? biv : LLVMBuildAdd(b, biv, te.types->ConstI64(1ul), "")
            var qoff = LLVMBuildMul(b, bij[j], te.types->ConstI64(uint64(qsb)), "qoff{j}")
            codes[j] = rm_aff_codes(te, qoff, "codes{j}")
            if (signedLevels) {
                codes[j] = LLVMBuildXor(b, codes[j], const_splat(te.types.t_int8, 32, 0x80ul), "lev{j}")
            }
            var poff = LLVMBuildMul(b, LLVMBuildLShr(b, bij[j], te.types->ConstI64(1ul), ""), te.types->ConstI64(uint64(MLX_PAIR_BYTES)), "poff{j}")
            sc[j] = rm_aff_half_at(te, poff, "s{j}")
            bs[j] = rm_aff_half_at(te, LLVMBuildAdd(b, poff, te.types->ConstI64(2ul), ""), "b{j}")
        }
        var wlo, whi, wv : LLVMOpaqueValue?
        if (neon) {
            let loMask <- [for (i in range(16)); i]
            let hiMask <- [for (i in range(16)); 16 + i]
            wlo = LLVMBuildShuffleVector(b, te.types, codes[0], codes[0], loMask, "wlo")
            whi = LLVMBuildShuffleVector(b, te.types, codes[0], codes[0], hiMask, "whi")
        } elif (te.width == 256) {
            wv = codes[0]
        } elif (nblk == 2) {
            let cat <- [for (i in range(64)); i]
            wv = LLVMBuildShuffleVector(b, te.types, codes[0], codes[1], cat, "codes64")
        } else {
            wv = rm_widen_block(te, codes[0], "codes64")
        }
        for (t in range(nt)) {
            var isum, xsum : LLVMOpaqueValue?
            if (neon) {
                var zero4 = LLVMConstNull(te.vni32)
                var boff = LLVMBuildMul(b, biv, te.types->ConstI64(32ul), "boff")
                var x0 = load_v16i8(te, te.x[t], boff, "x0")
                var x1 = load_v16i8(te, te.x[t], LLVMBuildAdd(b, boff, te.types->ConstI64(16ul), ""), "x1")
                var args0 <- [zero4, wlo, x0]
                var a0 = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args0, "a0")
                var args1 <- [a0, whi, x1]
                isum = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, args1, "isum")
                var ones16 = const_splat(te.types.t_int8, 16, 1ul)
                var sargs0 <- [zero4, ones16, x0]
                var s0 = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, sargs0, "")
                var sargs1 <- [s0, ones16, x1]
                xsum = LLVMBuildCall2(b, te.sdot_ty, te.sdot_decl, sargs1, "xsum")
            } else {
                var xv = rm_x_vec(te, biv, nblk, t)
                isum = signedLevels ? rm_dot_vec(te, wv, xv) : kq_dot_mem(te, LLVMConstNull(te.vni32), wv, xv)
                var ones = const_splat(te.types.t_int8, te.width / 8, 1ul)
                xsum = kq_dot_mem(te, LLVMConstNull(te.vni32), ones, xv)
            }
            if (signedLevels) {
                isum = LLVMBuildAdd(b, isum, LLVMBuildShl(b, xsum, splat_i32n(te, 7), ""), "isum8")
            }
            var q0 = rm_xs_at(te, biv, t, "q0")
            var sq0 = LLVMBuildFMul(b, sc[0], q0, "sq0")
            var bq0 = LLVMBuildFMul(b, bs[0], q0, "bq0")
            var sq1 = sq0
            var bq1 = bq0
            if (nblk == 2) {
                var q1 = rm_xs_at(te, bij[1], t, "q1")
                sq1 = LLVMBuildFMul(b, sc[1], q1, "sq1")
                bq1 = LLVMBuildFMul(b, bs[1], q1, "bq1")
            }
            var sv = rm_scale_lanes(te, sq0, sq1, nblk, "sv")
            var bv = rm_scale_lanes(te, bq0, bq1, nblk, "bv")
            f[t] = fold_fma(te, LLVMBuildSIToFP(b, isum, te.vnf32, "af"), sv, f[t], "fs{t}")
            f[t] = fold_fma(te, LLVMBuildSIToFP(b, xsum, te.vnf32, "xf"), bv, f[t], "fb{t}")
        }
    }
}

def private rm_aff_gemv_gen(var gc : LlvmCodeCtx) : bool => rm_aff_gen(gc, 1)
def private rm_aff_tile4_gen(var gc : LlvmCodeCtx) : bool => rm_aff_gen(gc, 4)

// The MXFP4 GEMV: same rows-range walk as gemv_gen over grp<mr>-interleaved nibble/exponent
// planes — emit_block_mx4 swaps the weight load for LUT dequant (tbl1/pshufb) and the scale
// load for the in-register e8m0 fold; loop machinery, gkstep, and decline rails are shared.
def private mx4_gemv_gen(var gc : LlvmCodeCtx) : bool {
    if (!is_gemv_signature(gc.fn)) return false
    let p0 = parse_perm(gc)
    if (perm_declines(gc, p0)) return false
    let p = companion_perm(p0)

    var te = TileEmit(mx4 = true)
    if (!setup_tile_emit(te, gc, p, true)) return false
    let b = gc.jit.builder
    let types = gc.jit.types
    return emit_rows_gemv(gc, te, p.gkstep, 32, "nb", false, types.t_int8, "eg") $(n, nb) => (w = LLVMBuildSDiv(b, n, types->ConstI64(2ul), "nrow"), s = nb)
}

// The mx4 TILE: tile_gen's 4-token walk over the group-base nibble/exponent planes —
// emit_block_mx4 dequants each weight block-group ONCE (LUT + e8m0 fold) and reuses it
// across the 4 activation rows. amx winner perms ride the busd lattice via companion_perm.
def private mx4_tile_gen(var gc : LlvmCodeCtx) : bool {
    if (!is_tile_signature(gc.fn)) return false
    let p0 = parse_perm(gc)
    if (perm_declines(gc, p0)) return false
    let p = companion_perm(p0)

    var te = TileEmit(mx4 = true)
    if (!setup_tile_emit(te, gc, p, true)) return false
    return emit_tile_walk(gc, te, p.nrsplit, p.kstep, 32, "nb", 0)
}

def private is_kq_gemv_signature(fn : Function const?) : bool => ptrs_then_i64_signature(fn, 6, 3)

// The K-quant rows-range GEMV over the grp<mr> kq planes — same group walk as gemv_gen, but
// the block unit is a 256-weight SUPERBLOCK (nb = n/256, kstep pinned 1). Unpacks are generic
// IR riding kq_dot_lane, so it declines via the SAME perm_declines — no new rails.
def private kq_gemv_gen(var gc : LlvmCodeCtx) : bool {
    let fmt = kq_gen_fmt(gc)
    if (kq_is_grid1(fmt)) {
        return rm_kq_emit(gc, 1, kq_fmt_of_id(fmt, "kq_gemv_gen"))
    }
    if (!kq_has_emitter(fmt) || !is_kq_gemv_signature(gc.fn)) return false
    let p0 = parse_perm(gc)
    if (perm_declines(gc, p0)) return false
    let p = companion_perm(p0)

    var te = TileEmit(kq = fmt)
    if (!setup_tile_emit(te, gc, p, kq_is_lut(fmt))) return false
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    return emit_rows_gemv(gc, te, 1, 256, "nsb", true, gc.jit.types.t_int8, "sg") $(_n, nb) => plane_row_strides(gc, nb, qsb, ssb)
}

//! the row byte strides of a quant / scale plane pair carrying qbytes / sbytes a block
def private plane_row_strides(var gc : LlvmCodeCtx; nb : LLVMOpaqueValue?; qbytes, sbytes : int64) : RowStrides {
    var qrow = LLVMBuildMul(gc.jit.builder, nb, gc.jit.types->ConstI64(uint64(qbytes)), "qrow")
    var srow = LLVMBuildMul(gc.jit.builder, nb, gc.jit.types->ConstI64(uint64(sbytes)), "srow")
    return (w = qrow, s = srow)
}

// The per-32 rows-range GEMV over the grp<mr> planes — kq_gemv_gen's walk with the
// 32-weight block unit (nb = n/32; row strides qb quant / sb scale bytes per block: q51 20/4,
// iq4nl32 16/2). The block dots ride the lane lattices, so every leg (sdot/maddubs/vpdpbusd) emits.
def private q51_gemv_gen(var gc : LlvmCodeCtx) : bool => b32_gemv_gen_impl(gc, false)
def private iq4nl32_gemv_gen(var gc : LlvmCodeCtx) : bool => b32_gemv_gen_impl(gc, true)
def private q4032_gemv_gen(var gc : LlvmCodeCtx) : bool => b32_gemv_gen_impl(gc, true, true)
def private q5032_gemv_gen(var gc : LlvmCodeCtx) : bool => b32_gemv_gen_impl(gc, false, false, true)

def private b32_gemv_gen_impl(var gc : LlvmCodeCtx; iq4nl32 : bool; q40 : bool = false; q5032 : bool = false) : bool {
    if (!is_kq_gemv_signature(gc.fn)) return false
    let p0 = parse_perm(gc)
    if (perm_declines(gc, p0)) return false
    let p = companion_perm(p0)

    var te = TileEmit(q51 = !iq4nl32 && !q5032, iq4nl32 = iq4nl32, q40 = q40, q5032 = q5032)
    if (!setup_tile_emit(te, gc, p, iq4nl32)) return false
    let qbytes = iq4nl32 ? 16l : 20l
    let sbytes = iq4nl32 || q5032 ? 2l : 4l
    return emit_rows_gemv(gc, te, 1, 32, "nb", true, gc.jit.types.t_int8, "sg") $(_n, nb) => plane_row_strides(gc, nb, qbytes, sbytes)
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#amx-bf16-tile")]
def private emit_amx_bf16_tile(var gc : LlvmCodeCtx; p : TilePerm) : bool { // nolint:STYLE038 — the tile body is one register-coupled loop; its phases share tile registers
    var te : TileEmit
    if (!setup_amx_emit(te, gc, p)) return false
    let b = gc.jit.builder
    let nt = p.nrsplit

    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    var head = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "head")
    var body = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "body")
    var after = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "after")

    LLVMPositionBuilderAtEnd(b, entry)
    var yp = LLVMGetParam(gc.impl, 0u)
    var panel = LLVMGetParam(gc.impl, 1u)
    var xa = LLVMGetParam(gc.impl, 3u)
    var n = LLVMGetParam(gc.impl, 6u)
    var d = LLVMGetParam(gc.impl, 7u)
    var g = LLVMGetParam(gc.impl, 8u)
    var t0 = LLVMGetParam(gc.impl, 9u)
    var nks = LLVMBuildSDiv(b, n, te.types->ConstI64(32ul), "nks")
    var xRowBytes = LLVMBuildMul(b, n, te.types->ConstI64(2ul), "n2")
    var groupPanelBytes = LLVMBuildMul(b, n, te.types->ConstI64(32ul), "n32")
    var yRowBytes = LLVMBuildMul(b, d, te.types->ConstI64(4ul), "d4")
    var pbase : LLVMOpaqueValue? [2]
    for (r in range(nt)) {
        pbase[r] = r == 0 ? panel : LLVMBuildGEP2(b, te.types.t_int8, panel, groupPanelBytes, "panel{r}")
    }
    var xbase : LLVMOpaqueValue? [2]
    for (ts in range(2)) {
        var trow = ts == 0 ? t0 : LLVMBuildAdd(b, t0, te.types->ConstI64(16ul), "")
        xbase[ts] = LLVMBuildGEP2(b, te.types.t_int8, xa, LLVMBuildMul(b, trow, xRowBytes, ""), "xbase{ts}")
    }
    for (ts in range(2)) {
        for (r in range(nt)) {
            var zargs <- [amx_tmm(te, ts * nt + r)]
            LLVMBuildCall2(b, te.tzero_ty, te.tzero_decl, zargs, "")
        }
    }
    LLVMBuildBr(b, head)

    LLVMPositionBuilderAtEnd(b, head)
    var ksPhi = LLVMBuildPhi(b, te.types.t_int64, "ks")
    var entryVals <- [LLVMConstNull(te.types.t_int64)]
    var entryBlocks <- [entry]
    LLVMAddIncoming(ksPhi, entryVals, entryBlocks)
    var more = LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, ksPhi, nks, "more")
    LLVMBuildCondBr(b, more, body, after)

    LLVMPositionBuilderAtEnd(b, body)
    var poff = LLVMBuildMul(b, ksPhi, te.types->ConstI64(1024ul), "poff")
    var xoff = LLVMBuildMul(b, ksPhi, te.types->ConstI64(64ul), "xoff")
    for (ts in range(2)) {
        var xp2 = LLVMBuildGEP2(b, te.types.t_int8, xbase[ts], xoff, "xa{ts}")
        amx_load_a(te, ts, xp2, xRowBytes, "")
    }
    for (r in range(nt)) {
        var pp2 = LLVMBuildGEP2(b, te.types.t_int8, pbase[r], poff, "pb{r}")
        amx_load_b(te, r, pp2, "")
    }
    for (ts in range(2)) {
        for (r in range(nt)) {
            var dargs <- [amx_tmm(te, ts * nt + r), amx_tmm(te, 4 + ts), amx_tmm(te, 6 + r)]
            LLVMBuildCall2(b, te.tdp_ty, te.tdp_decl, dargs, "")
        }
    }
    var ksNext = LLVMBuildAdd(b, ksPhi, te.types->ConstI64(1ul), "ksnext")
    LLVMBuildBr(b, head)
    var bodyVals <- [ksNext]
    var bodyBlocks <- [body]
    LLVMAddIncoming(ksPhi, bodyVals, bodyBlocks)

    LLVMPositionBuilderAtEnd(b, after)
    var col = LLVMBuildMul(b, g, te.types->ConstI64(16ul), "col")
    for (ts in range(2)) {
        var trow = ts == 0 ? t0 : LLVMBuildAdd(b, t0, te.types->ConstI64(16ul), "")
        var yrow = LLVMBuildGEP2(b, te.types.t_float, yp, LLVMBuildAdd(b, LLVMBuildMul(b, trow, d, ""), col, ""), "yrow{ts}")
        for (r in range(nt)) {
            var ycol = r == 0 ? yrow : LLVMBuildGEP2(b, te.types.t_float, yrow, te.types->ConstI64(uint64(r * 16)), "")
            var sargs <- [amx_tmm(te, ts * nt + r), ycol, yRowBytes]
            LLVMBuildCall2(b, te.tstore_ty, te.tstore_decl, sargs, "")
        }
    }
    LLVMBuildRetVoid(b)
    return true
}

def private is_panel_signature(fn : Function const?) : bool =>
    length(fn.arguments) == 7 && fn.result.baseType == Type.tVoid

def private panel_pair_splat(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; var v : LLVMOpaqueValue?; half : int; name : string) : LLVMOpaqueValue? {
    var mask : array<int>
    mask |> reserve(16)
    for (r in range(8)) {
        mask |> push(half * 8 + r)
        mask |> push(half * 8 + r)
    }
    return LLVMBuildShuffleVector(builder, types, v, v, mask, name)
}

def private panel_emit_vec(te : TileEmit; var q8, k5FifthBit, s, o, p : LLVMOpaqueValue?; signed : bool; ioff : int; var v16bf, v16i16 : LLVMOpaqueType?; name : string) {
    let b = te.builder
    var qi = signed ? LLVMBuildSExt(b, q8, te.vni32, "") : LLVMBuildZExt(b, q8, te.vni32, "")
    if (k5FifthBit != null) {
        qi = LLVMBuildOr(b, qi, k5FifthBit, "")
    }
    if (ioff != 0) {
        qi = LLVMBuildSub(b, qi, splat_i32n(te, ioff), "")
    }
    var q = LLVMBuildSIToFP(b, qi, te.vnf32, name)
    var v = LLVMBuildFMul(b, q, s, "")
    if (o != null) {
        v = LLVMBuildFSub(b, v, o, name)
    }
    var h = LLVMBuildBitCast(b, LLVMBuildFPTrunc(b, v, v16bf, ""), v16i16, name)
    LLVMBuildStoreAligned(b, h, p, 2u)
}

def private panel_gep8(te : TileEmit; var base : LLVMOpaqueValue?; off : int) : LLVMOpaqueValue? => LLVMBuildGEP2(te.builder, te.types.t_int8, base, te.types->ConstI64(uint64(off)), "")

def private panel_unit(var te : TileEmit; var base : LLVMOpaqueValue?; off : int; name : string) : LLVMOpaqueValue? => load_vec(te, te.vwi8, base, te.types->ConstI64(uint64(off)), name)

def private splat_i16x32(te : TileEmit; v : int) : LLVMOpaqueValue? => const_splat(te.types.t_int16, 32, uint64(v))

def private panel_f16_row(var te : TileEmit; var base : LLVMOpaqueValue?; off : int; name : string) : LLVMOpaqueValue? => load_f16_vec_at(te, base, te.types->ConstI64(uint64(off)), name)

def private panel_i8_row(te : TileEmit; var p : LLVMOpaqueValue?; signed : bool; name : string) : LLVMOpaqueValue? {
    let b = te.builder
    var v16i8 = LLVMVectorType(te.types.t_int8, 16u)
    var raw = LLVMBuildLoad2Aligned(b, v16i8, p, 1u, "")
    var wide = signed ? LLVMBuildSExt(b, raw, te.vni32, "") : LLVMBuildZExt(b, raw, te.vni32, "")
    return LLVMBuildSIToFP(b, wide, te.vnf32, name)
}

//! the integer offset a format's code carries (w = s * (q - ioff)); the k4/k5 and k2 mins are a separate o term
def private panel_ioff(fmt : int) : int => fmt == 6 ? 32 : (fmt == 40 ? 8 : (fmt == 3 ? 4 : 0))

//! s[h], o[h]: block `blk`'s per-row scale and min for 16-weight half h; o[h] null = no min term
def private panel_scales(var te : TileEmit; fmt : int; var sb : LLVMOpaqueValue?; blk : int; var s, o : LLVMOpaqueValue? [2]) {
    let b = te.builder
    if (fmt == 4 || fmt == 5) {
        var dd = panel_f16_row(te, sb, 0, "dd")
        var dm = panel_f16_row(te, sb, 32, "dm")
        s[0] = LLVMBuildFMul(b, dd, panel_i8_row(te, panel_gep8(te, sb, 64 + blk * 16), false, "sc"), "s")
        s[1] = s[0]
        o[0] = LLVMBuildFMul(b, dm, panel_i8_row(te, panel_gep8(te, sb, 192 + blk * 16), false, "mn"), "o")
        o[1] = o[0]
    } elif (fmt == 6 || fmt == 3) {
        var dd = panel_f16_row(te, sb, 256, "dd")
        for (h in range(2)) {
            s[h] = LLVMBuildFMul(b, dd, panel_i8_row(te, panel_gep8(te, sb, blk * 32 + h * 16), true, "sc"), "s{h}")
            o[h] = null
        }
    } elif (fmt == 40 || fmt == 45) {
        var dd = panel_f16_row(te, sb, blk * 32, "dd")
        s[0] = dd
        s[1] = dd
        o[0] = null
        o[1] = null
    } elif (fmt == 49) {   //! the block's two UE4M3 strip codes a row, the rows' pairs interleaved: strip h of row r is byte 2r + h
        var v32i8 = LLVMVectorType(te.types.t_int8, 32u)
        var pairs = LLVMBuildLoad2Aligned(b, v32i8, panel_gep8(te, sb, blk * 32), 1u, "ue")
        for (h in range(2)) {
            var inscope mask <- [for (r in range(16)); 2 * r + h]
            var codes = LLVMBuildZExt(b, LLVMBuildShuffleVector(b, te.types, pairs, pairs, mask, ""), te.vni32, "")
            s[h] = ue4m3_half_ir(te, codes, "s{h}")
            o[h] = null
        }
    } elif (fmt == 22 || fmt == 21) {
        var dd = panel_f16_row(te, sb, 0, "dd")
        for (h in range(2)) {
            s[h] = dd
            o[h] = dd
        }
    } elif (fmt == 2) {
        var dd = panel_f16_row(te, sb, 256, "dd")
        var dm = panel_f16_row(te, sb, 288, "dm")
        var v16i8 = LLVMVectorType(te.types.t_int8, 16u)
        for (h in range(2)) {
            var sc = LLVMBuildZExt(b, LLVMBuildLoad2Aligned(b, v16i8, panel_gep8(te, sb, (2 * blk + h) * 16), 1u, ""), te.vni32, "")
            s[h] = LLVMBuildFMul(b, dd, LLVMBuildSIToFP(b, LLVMBuildAnd(b, sc, splat_i32n(te, 15), ""), te.vnf32, ""), "s{h}")
            o[h] = LLVMBuildFMul(b, dm, LLVMBuildSIToFP(b, LLVMBuildLShr(b, sc, splat_i32n(te, 4), ""), te.vnf32, ""), "o{h}")
        }
    } elif (fmt == 23 || fmt == 24) {
        var dd = panel_f16_row(te, sb, 0, "dd")
        for (h in range(2)) {
            s[h] = LLVMBuildFMul(b, dd, panel_i8_row(te, panel_gep8(te, sb, 64 + (2 * blk + h) * 16), false, "sc"), "s{h}")
            o[h] = null
        }
    } else {
        var dd = panel_f16_row(te, sb, 0, "dd")
        s[0] = LLVMBuildFMul(b, dd, panel_i8_row(te, panel_gep8(te, sb, 64 + blk * 16), fmt != 25, "sc"), "s")
        s[1] = s[0]
        o[0] = null
        o[1] = null
    }
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#amx-bf16-tile")]
def private panel_quads(var te : TileEmit; fmt : int; var qb, wbP : LLVMOpaqueValue?; blk : int; var quads : LLVMOpaqueValue? [8]) {
    let b = te.builder
    if (kq_is_grid(fmt)) {
        var col = kq_sign_bytes(te, wbP, blk, 0, "sg{blk}")
        for (q in range(8)) {
            var mag = panel_unit(te, te.gridPanel, (q < 4 ? 0 : 2048) + (blk * 4 + q % 4) * 64, "mag")
            quads[q] = apply_sign_col(te, mag, col, q / 2, q % 2, "q{q}")
        }
        return
    }
    if (fmt == 3) {
        var hunit = panel_unit(te, qb, 1024 + blk * 64, "hb")
        for (l4 in range(8)) {
            var unit = panel_unit(te, qb, (blk * 2 + l4 / 4) * 64, "unit")
            var q2 = crumb_at(te, unit, 2 * (l4 % 4), "")
            var hb = k3_high_bit(te, hunit, l4)
            quads[l4] = LLVMBuildOr(b, q2, hb, "q{l4}")
        }
        return
    }
    if (fmt == 21) {
        for (q in range(8)) {
            let ct = tq1_dword_trit(blk * 8 + q)
            quads[q] = trit_at(te, panel_unit(te, qb, ct.x * 64, "unit"), ct.y, "q{q}")
        }
        return
    }
    if (fmt == 2 || fmt == 22) {
        for (h in range(2)) {
            let g = 2 * blk + h
            let base = (g / 8) * 8 + (g % 2) * 4
            let sh = ((g % 8) / 2) * 2
            for (c4 in range(4)) {
                var unit = panel_unit(te, qb, (base + c4) * 64, "unit")
                quads[h * 4 + c4] = crumb_at(te, unit, sh, "q{h * 4 + c4}")
            }
        }
        return
    }
    var h0, h1 : LLVMOpaqueValue?
    if (fmt == 6) {
        h0 = panel_unit(te, qb, 2048 + blk * 128, "h0")
        h1 = panel_unit(te, qb, 2048 + blk * 128 + 64, "h1")
    }
    var v32i16 = LLVMVectorType(te.types.t_int16, 32u)
    for (j in range(4)) {
        var nib = nibbles(te, panel_unit(te, qb, (blk * 4 + j) * 64, "unit"), "lo", "hi")
        var lo = nib.lo
        var hi = nib.hi
        if (fmt == 6) {   // ((h >> 2j) & 3) << 4 per byte in 16-bit lanes: the 0x0303 / 0x3030 masks keep each byte to its own bits
            var vsj = splat_i16x32(te, 2 * j)
            var h0w = LLVMBuildAnd(b, LLVMBuildLShr(b, LLVMBuildBitCast(b, h0, v32i16, ""), vsj, ""), splat_i16x32(te, 771), "")
            var h1w = LLVMBuildAnd(b, LLVMBuildLShr(b, LLVMBuildBitCast(b, h1, v32i16, ""), vsj, ""), splat_i16x32(te, 771), "")
            var hb0 = LLVMBuildBitCast(b, LLVMBuildAnd(b, LLVMBuildShl(b, h0w, splat_i16x32(te, 4), ""), splat_i16x32(te, 12336), ""), te.vwi8, "hb0")
            var hb1 = LLVMBuildBitCast(b, LLVMBuildAnd(b, LLVMBuildShl(b, h1w, splat_i16x32(te, 4), ""), splat_i16x32(te, 12336), ""), te.vwi8, "hb1")
            lo = LLVMBuildOr(b, lo, hb0, "lo6")
            hi = LLVMBuildOr(b, hi, hb1, "hi6")
        }
        if (kq_is_lut(fmt)) {
            lo = lut_lookup(te, lo, "lol")
            hi = lut_lookup(te, hi, "hil")
        }
        quads[j] = lo
        quads[4 + j] = hi
    }
}

def private panel_emit_block(var te : TileEmit; var quads : LLVMOpaqueValue? [8]; var s, o : LLVMOpaqueValue? [2]; var kb : LLVMOpaqueValue?; signed : bool; ioff : int; var v16bf : LLVMOpaqueType?; var k5qb : LLVMOpaqueValue?; blk : int) {
    let b = te.builder
    var sh, oh : LLVMOpaqueValue? [4]
    for (blockHalf in range(2)) {
        for (rowHalf in range(2)) {
            sh[blockHalf * 2 + rowHalf] = panel_pair_splat(b, te.types, s[blockHalf], rowHalf, "s{blockHalf}{rowHalf}")
            oh[blockHalf * 2 + rowHalf] = o[blockHalf] != null ? panel_pair_splat(b, te.types, o[blockHalf], rowHalf, "o{blockHalf}{rowHalf}") : null
        }
    }
    let loMask <- [for (i in range(16)); i]
    let hiMask <- [for (i in range(16)); 16 + i]
    for (q in range(8)) {
        for (tp in range(2)) {
            var inscope selMask : array<int>
            selMask |> reserve(32)
            for (r in range(16)) {
                selMask |> push(4 * r + 2 * tp)
                selMask |> push(4 * r + 2 * tp + 1)
            }
            var sel = LLVMBuildShuffleVector(b, te.types, quads[q], quads[q], selMask, "sel")
            var pp = LLVMBuildGEP2(b, te.types.t_int16, kb, te.types->ConstI64(uint64((2 * q + tp) * 32)), "pp")
            for (rowHalf in range(2)) {
                var v16 = LLVMBuildShuffleVector(b, te.types, sel, sel, rowHalf == 0 ? loMask : hiMask, "")
                var k5FifthBit = k5qb != null ? panel_k5_extra(te, k5qb, blk, q, tp, rowHalf) : null
                var p2 = rowHalf == 0 ? pp : LLVMBuildGEP2(b, te.types.t_int16, pp, te.types->ConstI64(16ul), "")
                panel_emit_vec(te, v16, k5FifthBit, sh[(q / 4) * 2 + rowHalf], oh[(q / 4) * 2 + rowHalf], p2, signed, ioff, v16bf, te.vni16, "w")
            }
        }
    }
}

def private panel_k5_extra(var te : TileEmit; var qb : LLVMOpaqueValue?; blk, q, tp, half : int) : LLVMOpaqueValue? {
    let b = te.builder
    var v16i8 = LLVMVectorType(te.types.t_int8, 16u)
    var hb5 = LLVMBuildLoad2Aligned(b, v16i8, panel_gep8(te, qb, 2048 + (blk * 4 + q % 4) * 16), 1u, "hb5")
    var rowMask : array<int>
    rowMask |> reserve(16)
    var sh : array<LLVMOpaqueValue?>
    sh |> reserve(16)
    for (r in range(8)) {
        for (par in range(2)) {
            rowMask |> push(half * 8 + r)
            sh |> push(LLVMConstInt(te.types.t_int32, uint64((q < 4 ? 0 : 4) + 2 * tp + par), 0))
        }
    }
    var hbi = LLVMBuildZExt(b, LLVMBuildShuffleVector(b, te.types, hb5, hb5, rowMask, ""), te.vni32, "")
    return LLVMBuildShl(b, LLVMBuildAnd(b, LLVMBuildLShr(b, hbi, LLVMConstVector(array_data_ptr(sh), 16u), ""), splat_i32n(te, 1), ""), splat_i32n(te, 4), "x5")
}

//! one Q8 block's panel unit: 32 signed bytes a row under one scale per row
def private panel_q8_block(var te : TileEmit; q8ScaleBytes : int; var qb, sb, kb : LLVMOpaqueValue?; var v16bf : LLVMOpaqueType?) {
    var s, o : LLVMOpaqueValue? [2]
    te.sgF16 = q8ScaleBytes == int(Q8_SPB)
    s[0] = load_scale_vec(te, sb, te.types->ConstI64(0ul), "s")
    s[1] = s[0]
    var quads : LLVMOpaqueValue? [8]
    for (q in range(8)) {
        quads[q] = panel_unit(te, qb, q * 64, "q{q}")
    }
    panel_emit_block(te, quads, s, o, kb, true, 0, v16bf, null, 0)
}

def private kq_panel_gen(var gc : LlvmCodeCtx) : bool => panel_gen_impl(gc, kq_gen_fmt(gc), 0)
def private q8_panel_gen(var gc : LlvmCodeCtx) : bool => panel_gen_impl(gc, -1, 4)
def private q8_panel_s16_gen(var gc : LlvmCodeCtx) : bool => panel_gen_impl(gc, -1, int(Q8_SPB))

//! The bf16 panel companion: each row group's weights dequantized to bf16, one unit at a time - a
//! superblock of `fmt` through the format arms, or (q8ScaleBytes != 0) one 32-weight Q8 block over
//! its f32 (4) or binary16 (2) scale plane.
[arch(at = "../ARCHITECTURE_CPU_KERNELS_TILES.md#amx-bf16-tile")]
def private panel_gen_impl(var gc : LlvmCodeCtx; fmt, q8ScaleBytes : int) : bool { // nolint:STYLE038 — the panel body is one group x unit loop nest around the format arms
    let q8 = q8ScaleBytes != 0
    if (!is_panel_signature(gc.fn)) return false
    let p = parse_perm(gc)
    if (perm_declines(gc, p)) return false
    var te = TileEmit(builder = gc.jit.builder, types = gc.jit.types, rv = 16, target_features = gc.jit.target.features)
    let b = gc.jit.builder
    var entry = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry")
    LLVMPositionBuilderAtEnd(b, entry)
    if (dot_kind(p.dotPrim) != DOT_AMX_BF16 || p.mr != 16 || !(q8 || kq_has_emitter(fmt))) {
        LLVMBuildRetVoid(b)
        return true
    }
    te.vni32 = LLVMVectorType(te.types.t_int32, 16u)
    te.vnf32 = LLVMVectorType(te.types.t_float, 16u)
    te.vni16 = LLVMVectorType(te.types.t_int16, 16u)
    te.vnf16 = LLVMVectorType(LLVMHalfTypeInContext(gc.jit.ctx), 16u)
    te.vwi8 = LLVMVectorType(te.types.t_int8, 64u)
    te.width = 512
    te.interleave = 16
    te.kq = q8 ? 0 : fmt
    te.dotKind = DOT_AMX_BF16
    te.gfn = gc.impl
    te.gctx = gc.jit.ctx
    var v16bf = LLVMVectorType(LLVMBFloatTypeInContext(gc.jit.ctx), 16u)
    let mod = LLVMGetGlobalParent(gc.impl)
    if (kq_is_grid(fmt)) {
        grid_emit_globals(te, fmt, mod)
        te.gridPanel = LLVMBuildAlloca(b, LLVMArrayType(te.types.t_int8, 4096u), "grid.panel")
        LLVMSetAlignment(te.gridPanel, 64u)
    }
    if (kq_is_lut(fmt)) {
        var noTypes : array<LLVMOpaqueType?>
        te.pshuf_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.x86.avx512.pshuf.b.512"), noTypes)
        if (te.pshuf_decl == null) return false
        var b2Types <- [te.vwi8, te.vwi8]
        te.pshuf_ty = LLVMFunctionType(te.vwi8, b2Types)
        te.lut = codebook_lut(te, fmt == 35 ? iq3s4_lut() : (fmt == 49 ? mx4_lut() : iq4nl_lut()), 4)
    }
    let signed = q8 || kq_is_grid(fmt) || kq_is_lut(fmt)
    let ioff = panel_ioff(fmt)
    // a unit's quant and scale bytes a row, and its bf16 elements in a 16-row group's panel
    let qsb = q8 ? Q8_QPB : kq_qsb(fmt)
    let ssb = q8 ? int64(q8ScaleBytes) : kq_ssb(fmt)
    let unitElems = q8 ? 512ul : 4096ul
    var kqg = LLVMGetParam(gc.impl, 0u)
    var ksg = LLVMGetParam(gc.impl, 1u)
    var mr = LLVMGetParam(gc.impl, 2u)
    var nsb = LLVMGetParam(gc.impl, 3u)
    var n = LLVMGetParam(gc.impl, 4u)
    var ngr = LLVMGetParam(gc.impl, 5u)
    var dst = LLVMGetParam(gc.impl, 6u)
    var gstride_q = q8 ? LLVMBuildMul(b, mr, n, "gq") : LLVMBuildMul(b, LLVMBuildMul(b, mr, nsb, ""), te.types->ConstI64(uint64(qsb)), "gq")
    var gstride_s = LLVMBuildMul(b, LLVMBuildMul(b, mr, nsb, ""), te.types->ConstI64(uint64(ssb)), "gs")
    var gstride_p = LLVMBuildMul(b, n, te.types->ConstI64(16ul), "gp")
    var ghead = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "ghead")
    var gbody = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "gbody")
    var shead = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "shead")
    var sbody = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "sbody")
    var gnext = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "gnext")
    var gexit = LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "gexit")
    LLVMBuildBr(b, ghead)

    LLVMPositionBuilderAtEnd(b, ghead)
    var giPhi = LLVMBuildPhi(b, te.types.t_int64, "gi")
    var gEntryVals <- [LLVMConstNull(te.types.t_int64)]
    var gEntryBlocks <- [entry]
    LLVMAddIncoming(giPhi, gEntryVals, gEntryBlocks)
    LLVMBuildCondBr(b, LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, giPhi, ngr, ""), gbody, gexit)

    LLVMPositionBuilderAtEnd(b, gbody)
    var kqb = LLVMBuildGEP2(b, te.types.t_int8, kqg, LLVMBuildMul(b, giPhi, gstride_q, ""), "kqb")
    var ksb = LLVMBuildGEP2(b, te.types.t_int8, ksg, LLVMBuildMul(b, giPhi, gstride_s, ""), "ksb")
    var pg = LLVMBuildGEP2(b, te.types.t_int16, dst, LLVMBuildMul(b, giPhi, gstride_p, ""), "pg")
    LLVMBuildBr(b, shead)

    LLVMPositionBuilderAtEnd(b, shead)
    var sbPhi = LLVMBuildPhi(b, te.types.t_int64, "sbi")
    var sEntryVals <- [LLVMConstNull(te.types.t_int64)]
    var sEntryBlocks <- [gbody]
    LLVMAddIncoming(sbPhi, sEntryVals, sEntryBlocks)
    LLVMBuildCondBr(b, LLVMBuildICmp(b, LLVMIntPredicate.LLVMIntSLT, sbPhi, nsb, ""), sbody, gnext)

    LLVMPositionBuilderAtEnd(b, sbody)
    var qb = LLVMBuildGEP2(b, te.types.t_int8, kqb, LLVMBuildMul(b, sbPhi, te.types->ConstI64(uint64(qsb * 16l)), ""), "qb")
    var sb = LLVMBuildGEP2(b, te.types.t_int8, ksb, LLVMBuildMul(b, sbPhi, te.types->ConstI64(uint64(ssb * 16l)), ""), "sb")
    var kbase = LLVMBuildGEP2(b, te.types.t_int16, pg, LLVMBuildMul(b, sbPhi, te.types->ConstI64(unitElems), ""), "kbase")
    if (q8) {
        panel_q8_block(te, q8ScaleBytes, qb, sb, kbase, v16bf)
    } else {
        var wbP : LLVMOpaqueValue?
        if (kq_is_grid(fmt)) {   // the gather's loop leaves the builder in its own exit block: the back edge below reads the insert block
            te.wg = kqb
            wbP = LLVMBuildMul(b, sbPhi, te.types->ConstI64(16ul * uint64(kq_qsb(fmt))), "kq.wb")
            emit_kq_gather(te, sbPhi)
        }
        for (blk in range(8)) {
            var s, o : LLVMOpaqueValue? [2]
            panel_scales(te, fmt, sb, blk, s, o)
            var quads : LLVMOpaqueValue? [8]
            panel_quads(te, fmt, qb, wbP, blk, quads)
            var kb = LLVMBuildGEP2(b, te.types.t_int16, kbase, te.types->ConstI64(uint64(blk * 512)), "kb")
            panel_emit_block(te, quads, s, o, kb, signed, ioff, v16bf, fmt == 5 ? qb : null, blk)
        }
    }
    var sbNext = LLVMBuildAdd(b, sbPhi, te.types->ConstI64(1ul), "")
    var sTail = LLVMGetInsertBlock(b)
    LLVMBuildBr(b, shead)
    var sBodyVals <- [sbNext]
    var sBodyBlocks <- [sTail]
    LLVMAddIncoming(sbPhi, sBodyVals, sBodyBlocks)

    LLVMPositionBuilderAtEnd(b, gnext)
    var giNext = LLVMBuildAdd(b, giPhi, te.types->ConstI64(1ul), "")
    LLVMBuildBr(b, ghead)
    var gNextVals <- [giNext]
    var gNextBlocks <- [gnext]
    LLVMAddIncoming(giPhi, gNextVals, gNextBlocks)

    LLVMPositionBuilderAtEnd(b, gexit)
    LLVMBuildRetVoid(b)
    return true
}

// The K-quant 4-token TILE (weight-stationary prefill): same 10-arg contract as the q8 tile;
// emit_block_kqv2 unpacks each weight vector ONCE and dots it against every token, bit-exact
// vs 4 per-token GEMVs. Declines via the SAME perm_declines — no new rails.
def private kq_tile_gen(var gc : LlvmCodeCtx) : bool {
    let fmt = kq_gen_fmt(gc)
    if (!kq_has_emitter(fmt) || !is_tile_signature(gc.fn)) return false
    let p0 = parse_perm(gc)
    if (perm_declines(gc, p0)) return false
    if (dot_kind(p0.dotPrim) == DOT_AMX_BF16) {
        return emit_amx_bf16_tile(gc, p0)
    }
    return emit_kq_vector_tile(gc, companion_perm(p0), fmt)
}

def private kq_tile4_gen(var gc : LlvmCodeCtx) : bool {
    let fmt = kq_gen_fmt(gc)
    if (!kq_has_emitter(fmt) || !is_tile_signature(gc.fn)) return false
    let p0 = parse_perm(gc)
    if (perm_declines(gc, p0)) return false
    return emit_kq_vector_tile(gc, tile4_perm(p0), fmt)
}

def private emit_kq_vector_tile(var gc : LlvmCodeCtx; p : TilePerm; fmt : int) : bool {
    var te = TileEmit(kq = fmt, kqBytes = fmt == 5 || fmt == 6)   // only the k5/k6 tiles get the byte-expanded panel
    if (!setup_tile_emit(te, gc, p, kq_is_lut(fmt))) return false
    // kq v2 activations are Q8_K-form: scale plane per-superblock (n/256/token), bsums per-16
    return emit_tile_walk(gc, te, p.nrsplit, 1, 256, "nsb", 16)
}

// The per-32 4-token TILE: the kq tile walk with the 32-weight block unit and Q8_0-form
// activations (per-32 xs floats + per-32 asum ints — emit_block_q51's contract; the iq4nl32
// body reads no asum).
def private q51_tile_gen(var gc : LlvmCodeCtx) : bool => b32_tile_gen_impl(gc, false)
def private iq4nl32_tile_gen(var gc : LlvmCodeCtx) : bool => b32_tile_gen_impl(gc, true)
def private q4032_tile_gen(var gc : LlvmCodeCtx) : bool => b32_tile_gen_impl(gc, true, true)
def private q5032_tile_gen(var gc : LlvmCodeCtx) : bool => b32_tile_gen_impl(gc, false, false, true)

def private b32_tile_gen_impl(var gc : LlvmCodeCtx; iq4nl32 : bool; q40 : bool = false; q5032 : bool = false) : bool {
    if (!is_tile_signature(gc.fn)) return false
    let p0 = parse_perm(gc)
    if (perm_declines(gc, p0)) return false
    let p = companion_perm(p0)

    var te = TileEmit(q51 = !iq4nl32 && !q5032, iq4nl32 = iq4nl32, q40 = q40, q5032 = q5032)
    if (!setup_tile_emit(te, gc, p, iq4nl32)) return false
    return emit_tile_walk(gc, te, p.nrsplit, 1, 32, "nb", 32)
}

//! the emit state of the 16-bit rows kernel: the builder, its vector types and the two calls it stands on
struct private X16Emit {
    b : LLVMOpaqueBuilder?
    types : PrimitiveTypes?
    ctx : LLVMOpaqueContext?
    fn : LLVMOpaqueValue?
    v16i8 : LLVMOpaqueType?
    v8i16 : LLVMOpaqueType?
    v4i32 : LLVMOpaqueType?
    v4f32 : LLVMOpaqueType?
    dot_decl : LLVMOpaqueValue?
    dot_ty : LLVMOpaqueType?
    sum_decl : LLVMOpaqueValue?
    sum_ty : LLVMOpaqueType?
    nt : int    //! tokens abreast
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#x16-rows")]
def private x16_dot_intrinsic(gc : LlvmCodeCtx) : string {
    //! "" where the kernels do not emit
    let target = gc.jit.target
    return "llvm.wasm.dot" if (target_wasm(target))
    return "llvm.x86.sse2.pmadd.wd" if (target_x64(target) && target.features.f16c && !target.features.avx2)
    return ""
}

def private x16_target_serves(gc : LlvmCodeCtx) : bool {
    let dot = x16_dot_intrinsic(gc)
    return !empty(dot) && LLVMLookupIntrinsicID(dot) != 0u
}

//! the emit state of one 16-bit rows kernel, its builder at the function's entry block; `dot_decl` null where this LLVM lacks a call the kernels stand on
def private x16_emit_begin(var gc : LlvmCodeCtx) : X16Emit {
    let mod = LLVMGetGlobalParent(gc.impl)
    var e = X16Emit(b = gc.jit.builder, types = gc.jit.types, ctx = gc.jit.ctx, fn = gc.impl)
    e.v16i8 = LLVMVectorType(e.types.t_int8, 16u)
    e.v8i16 = LLVMVectorType(e.types.t_int16, 8u)
    e.v4i32 = e.types->LLVMInt4Type()
    e.v4f32 = LLVMVectorType(e.types.t_float, 4u)
    var noTypes : array<LLVMOpaqueType?>
    var sumTypes <- [e.v4i32]
    e.sum_decl = LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID("llvm.vector.reduce.add"), sumTypes)
    e.dot_decl = e.sum_decl == null ? null : LLVMGetIntrinsicDeclaration(mod, LLVMLookupIntrinsicID(x16_dot_intrinsic(gc)), noTypes)
    return e if (e.dot_decl == null)
    var dotArgs <- [e.v8i16, e.v8i16]
    e.dot_ty = LLVMFunctionType(e.v4i32, dotArgs)
    var sumArgs <- [e.v4i32]
    e.sum_ty = LLVMFunctionType(e.types.t_int32, sumArgs)
    LLVMPositionBuilderAtEnd(e.b, LLVMAppendBasicBlockInContext(e.ctx, e.fn, "entry"))
    return e
}

//! the `nt` argument of a 16-bit rows stamp: the tokens a walk of the row serves, 4 where the stamp names none; 0 for a count the kernels do not emit
def private x16_tokens_abreast(gc : LlvmCodeCtx) : int {
    let nv = find_arg(gc.ann.arguments, "nt")
    let nt = nv is tInt ? nv as tInt : 4
    return (nt == 1 || nt == 2 || nt == 4) ? nt : 0
}

//! the emit state of a rows kernel of `nargs` arguments; `dot_decl` null where the target, the
//! stub's shape or this LLVM does not serve it
def private x16_rows_begin(var gc : LlvmCodeCtx; nargs : int) : X16Emit {
    let nt = x16_tokens_abreast(gc)
    if (!x16_target_serves(gc) || length(gc.fn.arguments) != nargs || nt == 0) return X16Emit()
    var e = x16_emit_begin(gc)
    e.nt = nt
    return e
}

def private x16_const64(e : X16Emit; v : int64) : LLVMOpaqueValue? => e.types->ConstI64(uint64(v))

def private x16_at(var e : X16Emit; var base, off : LLVMOpaqueValue?) : LLVMOpaqueValue? =>
    LLVMBuildGEP2(e.b, e.types.t_int8, base, off, "")

def private x16_dot(var e : X16Emit; var w, x : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    var args <- [w, x]
    return LLVMBuildCall2(e.b, e.dot_ty, e.dot_decl, args, "dot16")
}

def private x16_lane_sum(var e : X16Emit; var v : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    var args <- [v]
    return LLVMBuildCall2(e.b, e.sum_ty, e.sum_decl, args, "")
}

//! a counted loop over [from, to) by `step`; leaves the builder at the loop's exit block
def private x16_loop(e : X16Emit; var from, to : LLVMOpaqueValue?; step : int64; tag : string; body : block<(var i : LLVMOpaqueValue?) : void>) {
    var pre = LLVMGetInsertBlock(e.b)
    var head = LLVMAppendBasicBlockInContext(e.ctx, e.fn, "{tag}head")
    var bbody = LLVMAppendBasicBlockInContext(e.ctx, e.fn, "{tag}body")
    var exit = LLVMAppendBasicBlockInContext(e.ctx, e.fn, "{tag}exit")
    LLVMBuildBr(e.b, head)
    LLVMPositionBuilderAtEnd(e.b, head)
    var iPhi = LLVMBuildPhi(e.b, e.types.t_int64, tag)
    var entryVals <- [from]
    var entryBlocks <- [pre]
    LLVMAddIncoming(iPhi, entryVals, entryBlocks)
    LLVMBuildCondBr(e.b, LLVMBuildICmp(e.b, LLVMIntPredicate.LLVMIntSLT, iPhi, to, ""), bbody, exit)
    LLVMPositionBuilderAtEnd(e.b, bbody)
    invoke(body, iPhi)
    var next = LLVMBuildAdd(e.b, iPhi, x16_const64(e, step), "")
    var loopVals <- [next]
    var loopBlocks <- [LLVMGetInsertBlock(e.b)]
    LLVMBuildBr(e.b, head)
    LLVMAddIncoming(iPhi, loopVals, loopBlocks)
    LLVMPositionBuilderAtEnd(e.b, exit)
}

//! the eight 6-bit (scale, min) pairs of a Q4_K scale block at `sp`, `k4_sc_mn`'s decode: the scales as i16 lane splats, the mins stored as i16 at `mdst`
def private x16_k4_scales(var e : X16Emit; var sp, mdst : LLVMOpaqueValue?) : LLVMOpaqueValue? [K45_SUBS] {
    let i32 = e.types.t_int32
    let half = K45_SUBS / 2
    var by : LLVMOpaqueValue? [K45_PACK_BYTES]
    for (k in range(K45_PACK_BYTES)) {
        by[k] = LLVMBuildZExt(e.b, LLVMBuildLoad2Aligned(e.b, e.types.t_int8, x16_at(e, sp, x16_const64(e, int64(k))), 1u, ""), i32, "")
    }
    var sc : LLVMOpaqueValue? [K45_SUBS]
    for (j in range(K45_SUBS)) {
        var s, m : LLVMOpaqueValue?
        if (j < half) {
            s = LLVMBuildAnd(e.b, by[j], e.types->ConstI32(63ul), "")
            m = LLVMBuildAnd(e.b, by[j + half], e.types->ConstI32(63ul), "")
        } else {
            let hiS = LLVMBuildShl(e.b, LLVMBuildLShr(e.b, by[j - half], e.types->ConstI32(6ul), ""), e.types->ConstI32(4ul), "")
            let hiM = LLVMBuildShl(e.b, LLVMBuildLShr(e.b, by[j], e.types->ConstI32(6ul), ""), e.types->ConstI32(4ul), "")
            s = LLVMBuildOr(e.b, LLVMBuildAnd(e.b, by[j + half], e.types->ConstI32(15ul), ""), hiS, "")
            m = LLVMBuildOr(e.b, LLVMBuildLShr(e.b, by[j + half], e.types->ConstI32(4ul), ""), hiM, "")
        }
        LLVMBuildStoreAligned(e.b, LLVMBuildTrunc(e.b, m, e.types.t_int16, ""), x16_at(e, mdst, x16_const64(e, int64(j * 2))), 2u)
        var one = LLVMBuildInsertElement(e.b, LLVMGetUndef(e.v8i16), LLVMBuildTrunc(e.b, s, e.types.t_int16, ""), e.types->ConstI32(0ul), "")
        sc[j] = LLVMBuildShuffleVector(e.b, e.types, one, one, [0, 0, 0, 0, 0, 0, 0, 0], "sc{j}")
    }
    return sc
}

//! one superblock of row weights as scaled i16 at `wdst`: quant q of sub-block j stored as q * scale j, weight order;
//! `high_bit` is Q5_K, whose quant is the nibble and bit j of the element's byte past the 128 nibble bytes
def private x16_k45_weights(var e : X16Emit; var qp, wdst : LLVMOpaqueValue?; sc : LLVMOpaqueValue? [K45_SUBS]; high_bit : bool) {
    let mask = const_splat(e.types.t_int8, 16, 15ul)
    let four = const_splat(e.types.t_int8, 16, 4ul)
    let one = const_splat(e.types.t_int8, 16, 1ul)
    for (h in range(2)) {
        var hb : LLVMOpaqueValue?
        if (high_bit) {
            hb = LLVMBuildLoad2Aligned(e.b, e.v16i8, x16_at(e, qp, x16_const64(e, K4_QSB + int64(h * 16))), 1u, "qh")
        }
        for (js in range(4)) {
            var q = LLVMBuildLoad2Aligned(e.b, e.v16i8, x16_at(e, qp, x16_const64(e, int64(js * 32 + h * 16))), 1u, "q")
            var nib : LLVMOpaqueValue? [2]
            nib[0] = LLVMBuildAnd(e.b, q, mask, "")
            nib[1] = LLVMBuildLShr(e.b, q, four, "")
            for (hi in range(2)) {
                if (high_bit) {
                    let bit = LLVMBuildAnd(e.b, LLVMBuildLShr(e.b, hb, const_splat(e.types.t_int8, 16, uint64(js * 2 + hi)), ""), one, "")
                    nib[hi] = LLVMBuildOr(e.b, nib[hi], LLVMBuildShl(e.b, bit, four, ""), "")
                }
                for (part in range(2)) {
                    var inscope lanes <- [for (i in range(8)); part * 8 + i]
                    var w = LLVMBuildZExt(e.b, LLVMBuildShuffleVector(e.b, e.types, nib[hi], nib[hi], lanes, ""), e.v8i16, "")
                    w = LLVMBuildMul(e.b, w, sc[js * 2 + hi], "w")
                    let at = ((js * 2 + hi) * 32 + h * 16 + part * 8) * 2
                    LLVMBuildStoreAligned(e.b, w, x16_at(e, wdst, x16_const64(e, int64(at))), 2u)
                }
            }
        }
    }
}

//! one Q6_K superblock of row weights as scaled i16 at `wdst`: quant q of 16-element sub-block j stored as
//! (q - 32) * scale j, weight order - `dot_kq`'s k6 quant walk, its -32 term folded into the weight
def private x16_k6_weights(var e : X16Emit; var qp, sp, wdst : LLVMOpaqueValue?) {
    let i8 = e.types.t_int8
    let mask = const_splat(i8, 16, 15ul)
    let four = const_splat(i8, 16, 4ul)
    let three = const_splat(i8, 16, 3ul)
    let bias = const_splat(i8, 16, 32ul)
    for (half in range(2)) {
        for (g in range(4)) {
            for (part in range(2)) {
                var ql = LLVMBuildLoad2Aligned(e.b, e.v16i8, x16_at(e, qp, x16_const64(e, int64(half * 64 + (g & 1) * 32 + part * 16))), 1u, "ql")
                var qh = LLVMBuildLoad2Aligned(e.b, e.v16i8, x16_at(e, qp, x16_const64(e, K6_QL_BYTES + int64(half) * (K6_QH_BYTES / 2l) + int64(part * 16))), 1u, "qh")
                let lo = g < 2 ? LLVMBuildAnd(e.b, ql, mask, "") : LLVMBuildLShr(e.b, ql, four, "")
                let hi = LLVMBuildShl(e.b, LLVMBuildAnd(e.b, LLVMBuildLShr(e.b, qh, const_splat(i8, 16, uint64(g * 2)), ""), three, ""), four, "")
                var q = LLVMBuildSub(e.b, LLVMBuildOr(e.b, lo, hi, ""), bias, "q")
                let s8 = LLVMBuildLoad2Aligned(e.b, i8, x16_at(e, sp, x16_const64(e, int64(half * 8 + g * 2 + part))), 1u, "")
                var one = LLVMBuildInsertElement(e.b, LLVMGetUndef(e.v8i16), LLVMBuildSExt(e.b, s8, e.types.t_int16, ""), e.types->ConstI32(0ul), "")
                let sc = LLVMBuildShuffleVector(e.b, e.types, one, one, [0, 0, 0, 0, 0, 0, 0, 0], "sc")
                for (lane in range(2)) {
                    var inscope lanes <- [for (i in range(8)); lane * 8 + i]
                    var w = LLVMBuildSExt(e.b, LLVMBuildShuffleVector(e.b, e.types, q, q, lanes, ""), e.v8i16, "")
                    w = LLVMBuildMul(e.b, w, sc, "w")
                    let at = ((half * 4 + g) * 32 + part * 16 + lane * 8) * 2
                    LLVMBuildStoreAligned(e.b, w, x16_at(e, wdst, x16_const64(e, int64(at))), 2u)
                }
            }
        }
    }
}

//! `ntk` tokens from token `t0` of row `row`: each superblock's dots against the scaled row, then the reference's float fold;
//! `mins` is the Q4_K scale block's second term, the mins against the 32-element sums
def private x16_tokens(var e : X16Emit; var t0, row : LLVMOpaqueValue?; ntk : int; mins : bool; var yp, x16, xsp, xb16, wrow, mrow, frow, n, d, nsb, nb : LLVMOpaqueValue?;
                       acc, facc : LLVMOpaqueValue? [4]) {
    let f32 = e.types.t_float
    var xt, xst, xbt, tk : LLVMOpaqueValue? [4]
    for (u in range(ntk)) {
        tk[u] = LLVMBuildAdd(e.b, t0, x16_const64(e, int64(u)), "")
        xt[u] = x16_at(e, x16, LLVMBuildShl(e.b, LLVMBuildMul(e.b, tk[u], n, ""), x16_const64(e, 1l), ""))
        xbt[u] = x16_at(e, xb16, LLVMBuildShl(e.b, LLVMBuildMul(e.b, tk[u], nb, ""), x16_const64(e, 1l), ""))
        xst[u] = x16_at(e, xsp, LLVMBuildShl(e.b, LLVMBuildMul(e.b, tk[u], nsb, ""), x16_const64(e, 2l), ""))
        LLVMBuildStoreAligned(e.b, LLVMConstNull(f32), facc[u], 4u)
    }
    x16_loop(e, LLVMConstNull(e.types.t_int64), nsb, 1l, "sb") $(var sb : LLVMOpaqueValue?) {
        for (u in range(ntk)) {
            LLVMBuildStoreAligned(e.b, LLVMConstNull(e.v4i32), acc[u], 16u)
        }
        var sbOff = LLVMBuildMul(e.b, sb, x16_const64(e, X16_SB_BYTES), "")
        x16_loop(e, LLVMConstNull(e.types.t_int64), x16_const64(e, X16_SB_BYTES), X16_DOT_BYTES, "k") $(var k : LLVMOpaqueValue?) {
            var off = LLVMBuildAdd(e.b, sbOff, k, "")
            var w = LLVMBuildLoad2Aligned(e.b, e.v8i16, x16_at(e, wrow, off), 2u, "w")
            for (u in range(ntk)) {
                var x = LLVMBuildLoad2Aligned(e.b, e.v8i16, x16_at(e, xt[u], off), 2u, "x")
                var a = LLVMBuildLoad2Aligned(e.b, e.v4i32, acc[u], 16u, "")
                LLVMBuildStoreAligned(e.b, LLVMBuildAdd(e.b, a, x16_dot(e, w, x), ""), acc[u], 16u)
            }
        }
        var mOff = LLVMBuildMul(e.b, sb, x16_const64(e, X16_ROW_MINS_SB), "")
        var fOff = LLVMBuildMul(e.b, sb, x16_const64(e, X16_ROW_SCALES_SB), "")
        var dd = LLVMBuildLoad2Aligned(e.b, f32, x16_at(e, frow, fOff), 4u, "dd")
        var minv, dm : LLVMOpaqueValue?
        if (mins) {
            minv = LLVMBuildLoad2Aligned(e.b, e.v8i16, x16_at(e, mrow, mOff), 2u, "mins")
            dm = LLVMBuildLoad2Aligned(e.b, f32, x16_at(e, frow, LLVMBuildAdd(e.b, fOff, x16_const64(e, X16_ROW_SCALE_BYTES), "")), 4u, "dm")
        }
        for (u in range(ntk)) {
            var isum = x16_lane_sum(e, LLVMBuildLoad2Aligned(e.b, e.v4i32, acc[u], 16u, ""))
            var d8 = LLVMBuildLoad2Aligned(e.b, f32, x16_at(e, xst[u], LLVMBuildShl(e.b, sb, x16_const64(e, 2l), "")), 4u, "d8")
            var f = LLVMBuildLoad2Aligned(e.b, f32, facc[u], 4u, "")
            f = LLVMBuildFAdd(e.b, f, LLVMBuildFMul(e.b, LLVMBuildSIToFP(e.b, isum, f32, ""), LLVMBuildFMul(e.b, dd, d8, ""), ""), "")
            if (mins) {
                var xb = LLVMBuildLoad2Aligned(e.b, e.v8i16, x16_at(e, xbt[u], mOff), 2u, "xb")
                var bsum = x16_lane_sum(e, x16_dot(e, minv, xb))
                f = LLVMBuildFSub(e.b, f, LLVMBuildFMul(e.b, LLVMBuildSIToFP(e.b, bsum, f32, ""), LLVMBuildFMul(e.b, dm, d8, ""), ""), "")
            }
            LLVMBuildStoreAligned(e.b, f, facc[u], 4u)
        }
    }
    for (u in range(ntk)) {
        var yoff = LLVMBuildShl(e.b, LLVMBuildAdd(e.b, LLVMBuildMul(e.b, tk[u], d, ""), row, ""), x16_const64(e, 2l), "")
        LLVMBuildStoreAligned(e.b, LLVMBuildLoad2Aligned(e.b, f32, facc[u], 4u, ""), x16_at(e, yp, yoff), 4u)
    }
}

//! the count of a row's tokens the `e.nt`-abreast steps cover
def private x16_whole_steps(e : X16Emit; var ntok : LLVMOpaqueValue?) : LLVMOpaqueValue? =>
    LLVMBuildSub(e.b, ntok, LLVMBuildSRem(e.b, ntok, x16_const64(e, int64(e.nt)), ""), "tmain")

//! one row's tokens: whole steps of `e.nt` abreast, then the rest one at a time
def private x16_token_walk(e : X16Emit; var tMain, ntok : LLVMOpaqueValue?;
                           tokens : block<(var t0 : LLVMOpaqueValue?; abreast : int) : void>) {
    x16_loop(e, LLVMConstNull(e.types.t_int64), tMain, int64(e.nt), "tok") $(var t0 : LLVMOpaqueValue?) {
        invoke(tokens, t0, e.nt)
    }
    if (e.nt > 1) {
        x16_loop(e, tMain, ntok, 1l, "tail") $(var t0 : LLVMOpaqueValue?) {
            invoke(tokens, t0, 1)
        }
    }
}

//! a format's scale block as its rows kernel reads it: the f16 d at `d_offset`, and dmin with eight mins after it where `keeps_mins`
struct private X16Form {
    d_offset : int64
    keeps_mins : bool
}

def private x16_form(_f : KqTag_k4 | KqTag_k5) : X16Form => X16Form(d_offset = 0l, keeps_mins = true)

def private x16_form(_f : KqTag_k6) : X16Form => X16Form(d_offset = K6_D_AT, keeps_mins = false)

def private x16_high_bit(_f : KqTag_k4) : bool => false

def private x16_high_bit(_f : KqTag_k5) : bool => true

//! one superblock of row weights as scaled int16 at `wdst`, a Q4_K / Q5_K block's mins at `mdst`
def private x16_row_weights(var e : X16Emit; var qsrc, sp, wdst, mdst : LLVMOpaqueValue?; f : KqTag_k4 | KqTag_k5) {
    let sc = x16_k4_scales(e, x16_at(e, sp, x16_const64(e, K45_HEAD_BYTES)), mdst)
    x16_k45_weights(e, qsrc, wdst, sc, x16_high_bit(f))
}

def private x16_row_weights(var e : X16Emit; var qsrc, sp, wdst, _mdst : LLVMOpaqueValue?; _f : KqTag_k6) {
    x16_k6_weights(e, qsrc, sp, wdst)
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#x16-rows")]
def private kqx16_rows_emit(var gc : LlvmCodeCtx; fmt : KqFmt; tag : KqTag_k4 | KqTag_k5 | KqTag_k6) : bool {
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let form = x16_form(tag)
    let scales = form.keeps_mins ? 2 : 1
    var e = x16_rows_begin(gc, 12)
    if (e.dot_decl == null) return false
    let i64 = e.types.t_int64
    var yp = LLVMGetParam(e.fn, 0u)
    var kqp = LLVMGetParam(e.fn, 1u)
    var ksp = LLVMGetParam(e.fn, 2u)
    var x16 = LLVMGetParam(e.fn, 3u)
    var xsp = LLVMGetParam(e.fn, 4u)
    var xb16 = LLVMGetParam(e.fn, 5u)
    var wrow = LLVMGetParam(e.fn, 6u)
    var n = LLVMGetParam(e.fn, 7u)
    var d = LLVMGetParam(e.fn, 8u)
    var ntok = LLVMGetParam(e.fn, 9u)
    var rb = LLVMGetParam(e.fn, 10u)
    var re = LLVMGetParam(e.fn, 11u)
    var acc, facc : LLVMOpaqueValue? [4]
    for (u in range(4)) {
        acc[u] = LLVMBuildAlloca(e.b, e.v4i32, "acc{u}")
        facc[u] = LLVMBuildAlloca(e.b, e.types.t_float, "facc{u}")
    }
    var nsb = LLVMBuildUDiv(e.b, n, x16_const64(e, KQ_SB_ELEMS), "nsb")
    var nb = LLVMBuildUDiv(e.b, n, x16_const64(e, KQ_B32_ELEMS), "nb")
    var mrow = x16_at(e, wrow, LLVMBuildShl(e.b, n, x16_const64(e, 1l), ""))
    var frow = x16_at(e, mrow, LLVMBuildMul(e.b, nsb, x16_const64(e, X16_ROW_MINS_SB), ""))
    var tMain = x16_whole_steps(e, ntok)
    x16_loop(e, rb, re, 1l, "row") $(var row : LLVMOpaqueValue?) {
        var kqrow = x16_at(e, kqp, LLVMBuildMul(e.b, LLVMBuildMul(e.b, row, nsb, ""), x16_const64(e, qsb), ""))
        var ksrow = x16_at(e, ksp, LLVMBuildMul(e.b, LLVMBuildMul(e.b, row, nsb, ""), x16_const64(e, ssb), ""))
        x16_loop(e, LLVMConstNull(i64), nsb, 1l, "dec") $(var sb : LLVMOpaqueValue?) {
            var sp = x16_at(e, ksrow, LLVMBuildMul(e.b, sb, x16_const64(e, ssb), ""))
            let half = LLVMHalfTypeInContext(e.ctx)
            var fdst = x16_at(e, frow, LLVMBuildMul(e.b, sb, x16_const64(e, X16_ROW_SCALES_SB), ""))
            for (k in range(scales)) {
                var h = LLVMBuildLoad2Aligned(e.b, e.types.t_int16, x16_at(e, sp, x16_const64(e, form.d_offset + int64(k * 2))), 1u, "")
                var f = LLVMBuildFPExt(e.b, LLVMBuildBitCast(e.b, h, half, ""), e.types.t_float, "")
                LLVMBuildStoreAligned(e.b, f, x16_at(e, fdst, x16_const64(e, int64(k) * X16_ROW_SCALE_BYTES)), 4u)
            }
            var qsrc = x16_at(e, kqrow, LLVMBuildMul(e.b, sb, x16_const64(e, qsb), ""))
            var wdst = x16_at(e, wrow, LLVMBuildMul(e.b, sb, x16_const64(e, X16_SB_BYTES), ""))
            var mdst = x16_at(e, mrow, LLVMBuildMul(e.b, sb, x16_const64(e, X16_ROW_MINS_SB), ""))
            x16_row_weights(e, qsrc, sp, wdst, mdst, tag)
        }
        x16_token_walk(e, tMain, ntok) $(var t0 : LLVMOpaqueValue?; abreast : int) {
            x16_tokens(e, t0, row, abreast, form.keeps_mins, yp, x16, xsp, xb16, wrow, mrow, frow, n, d, nsb, nb, acc, facc)
        }
    }
    LLVMBuildRetVoid(e.b)
    return true
}

//! a format with no 16-bit rows emitter
def private kqx16_rows_emit(var _gc : LlvmCodeCtx; _fmt : KqFmt; _f : auto(TT)) : bool => false

def private kqx16_rows_gen(var gc : LlvmCodeCtx) : bool {   // nolint:STYLE037 - kq_fmt_stamp's generated arms, one a format
    let fmt = kq_fmt_of_id(kq_gen_fmt(gc), "kqx16_rows_gen")
    var emitted = false
    kq_fmt_stamp(fmt) $(F) {
        emitted = kqx16_rows_emit(gc, fmt, F)
    }
    return emitted
}

//! `ntk` tokens from token `t0` of row `row` of a Q8_0 plane: each 32-block's four pair-sum lanes scaled into the token's four float lanes, the lanes summed in order at the row's end
def private x16_q8_tokens(var e : X16Emit; var t0, row : LLVMOpaqueValue?; ntk : int; s16 : bool; var yp, wrow, srow, x16, xsp, n, d, nb : LLVMOpaqueValue?;
                          facc : LLVMOpaqueValue? [4]) {
    let f32 = e.types.t_float
    let v8i8 = LLVMVectorType(e.types.t_int8, 8u)
    var xt, xst, tk : LLVMOpaqueValue? [4]
    for (u in range(ntk)) {
        tk[u] = LLVMBuildAdd(e.b, t0, x16_const64(e, int64(u)), "")
        xt[u] = x16_at(e, x16, LLVMBuildShl(e.b, LLVMBuildMul(e.b, tk[u], n, ""), x16_const64(e, 1l), ""))
        xst[u] = x16_at(e, xsp, LLVMBuildShl(e.b, LLVMBuildMul(e.b, tk[u], nb, ""), x16_const64(e, 2l), ""))
        LLVMBuildStoreAligned(e.b, LLVMConstNull(e.v4f32), facc[u], 16u)
    }
    x16_loop(e, LLVMConstNull(e.types.t_int64), nb, 1l, "blk") $(var bi : LLVMOpaqueValue?) {
        var wOff = LLVMBuildMul(e.b, bi, x16_const64(e, Q8_BLOCK_ELEMS), "")
        var xOff = LLVMBuildMul(e.b, bi, x16_const64(e, 2l * Q8_BLOCK_ELEMS), "")
        var sums : LLVMOpaqueValue? [4]
        for (s in range(4)) {
            var w8 = LLVMBuildLoad2Aligned(e.b, v8i8, x16_at(e, wrow, LLVMBuildAdd(e.b, wOff, x16_const64(e, int64(s * 8)), "")), 1u, "")
            var w = LLVMBuildSExt(e.b, w8, e.v8i16, "w")
            for (u in range(ntk)) {
                var x = LLVMBuildLoad2Aligned(e.b, e.v8i16, x16_at(e, xt[u], LLVMBuildAdd(e.b, xOff, x16_const64(e, int64(s * 16)), "")), 2u, "x")
                var dt = x16_dot(e, w, x)
                sums[u] = s == 0 ? dt : LLVMBuildAdd(e.b, sums[u], dt, "")
            }
        }
        var ws : LLVMOpaqueValue?
        if (s16) {
            var h = LLVMBuildLoad2Aligned(e.b, e.types.t_int16, x16_at(e, srow, LLVMBuildShl(e.b, bi, x16_const64(e, 1l), "")), 2u, "")
            ws = LLVMBuildFPExt(e.b, LLVMBuildBitCast(e.b, h, LLVMHalfTypeInContext(e.ctx), ""), f32, "ws")
        } else {
            ws = LLVMBuildLoad2Aligned(e.b, f32, x16_at(e, srow, LLVMBuildShl(e.b, bi, x16_const64(e, 2l), "")), 4u, "ws")
        }
        for (u in range(ntk)) {
            var xs = LLVMBuildLoad2Aligned(e.b, f32, x16_at(e, xst[u], LLVMBuildShl(e.b, bi, x16_const64(e, 2l), "")), 4u, "xs")
            var one = LLVMBuildInsertElement(e.b, LLVMGetUndef(e.v4f32), LLVMBuildFMul(e.b, ws, xs, ""), e.types->ConstI32(0ul), "")
            var scale = LLVMBuildShuffleVector(e.b, e.types, one, one, [0, 0, 0, 0], "")
            var f = LLVMBuildLoad2Aligned(e.b, e.v4f32, facc[u], 16u, "")
            f = LLVMBuildFAdd(e.b, f, LLVMBuildFMul(e.b, LLVMBuildSIToFP(e.b, sums[u], e.v4f32, ""), scale, ""), "")
            LLVMBuildStoreAligned(e.b, f, facc[u], 16u)
        }
    }
    for (u in range(ntk)) {
        var f = LLVMBuildLoad2Aligned(e.b, e.v4f32, facc[u], 16u, "")
        var y = LLVMBuildExtractElement(e.b, f, e.types->ConstI32(0ul), "")
        for (l in range(1, 4)) {
            y = LLVMBuildFAdd(e.b, y, LLVMBuildExtractElement(e.b, f, e.types->ConstI32(uint64(l)), ""), "")
        }
        var yoff = LLVMBuildShl(e.b, LLVMBuildAdd(e.b, LLVMBuildMul(e.b, tk[u], d, ""), row, ""), x16_const64(e, 2l), "")
        LLVMBuildStoreAligned(e.b, y, x16_at(e, yp, yoff), 4u)
    }
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#x16-rows")]
def private q8x16_rows_gen(var gc : LlvmCodeCtx) : bool {
    var e = x16_rows_begin(gc, 10)
    if (e.dot_decl == null) return false
    let scaleTy = gc.fn.arguments[2]._type.firstType
    let s16 = scaleTy != null && scaleTy.baseType == Type.tUInt16
    var yp = LLVMGetParam(e.fn, 0u)
    var wp = LLVMGetParam(e.fn, 1u)
    var sp = LLVMGetParam(e.fn, 2u)
    var x16 = LLVMGetParam(e.fn, 3u)
    var xsp = LLVMGetParam(e.fn, 4u)
    var n = LLVMGetParam(e.fn, 5u)
    var d = LLVMGetParam(e.fn, 6u)
    var ntok = LLVMGetParam(e.fn, 7u)
    var rb = LLVMGetParam(e.fn, 8u)
    var re = LLVMGetParam(e.fn, 9u)
    var facc : LLVMOpaqueValue? [4]
    for (u in range(4)) {
        facc[u] = LLVMBuildAlloca(e.b, e.v4f32, "facc{u}")
    }
    var nb = LLVMBuildUDiv(e.b, n, x16_const64(e, Q8_BLOCK_ELEMS), "nb")
    var tMain = x16_whole_steps(e, ntok)
    x16_loop(e, rb, re, 1l, "row") $(var row : LLVMOpaqueValue?) {
        var wrow = x16_at(e, wp, LLVMBuildMul(e.b, row, n, ""))
        var srow = x16_at(e, sp, LLVMBuildShl(e.b, LLVMBuildMul(e.b, row, nb, ""), x16_const64(e, s16 ? 1l : 2l), ""))
        x16_token_walk(e, tMain, ntok) $(var t0 : LLVMOpaqueValue?; abreast : int) {
            x16_q8_tokens(e, t0, row, abreast, s16, yp, wrow, srow, x16, xsp, n, d, nb, facc)
        }
    }
    LLVMBuildRetVoid(e.b)
    return true
}

//! the witness of the 16-bit rows kernels: true where they emit
def private x16_witness_gen(var gc : LlvmCodeCtx) : bool {
    if (!is_witness_signature(gc.fn) || !x16_target_serves(gc) || x16_tokens_abreast(gc) == 0) return false
    LLVMPositionBuilderAtEnd(gc.jit.builder, LLVMAppendBasicBlockInContext(gc.jit.ctx, gc.impl, "entry"))
    LLVMBuildRet(gc.jit.builder, LLVMConstInt(gc.jit.types.t_int1, 1ul, 0))
    return true
}

//! the schema id of the kq format a per-format generator is registered for: its key is
//! `dasllama_gemm_gen::<fmt>_<kind>`, `<fmt>` a KqFmt member's name; -1 for a key naming none
def private kq_gen_fmt(gc : LlvmCodeCtx) : int {
    let key = find_arg(gc.ann.arguments, "name") as tString
    var f = KqFmt.q8
    return kq_fmt_of_name(slice(key, find(key, "::") + 2, rfind(key, "_")), f) ? kq_desc(f).schema_id : -1
}

// Called from llvm_user_modules::register_user_llvm_code_generators — the JIT invokes that in the
// context that reads the registry, so the direct call lands in the right table copy.
[macro_function]
def public register_dasllama_gemm_generators {
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_tile", @@tile_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_layout", @@layout_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_wbias", @@wbias_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_kgroup", @@kgroup_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_tokstep", @@tokstep_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_amx_cfg", @@cfg_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_gemv", @@gemv_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_tile_s16", @@tile_s16_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_tile4", @@tile4_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_tile4_s16", @@tile4_s16_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_gemv_s16", @@gemv_s16_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_rm_gemv", @@rm_q8_gemv_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_rm_tile4", @@rm_q8_tile4_gen)
    for (f in [KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q51, KqFmt.q5032, KqFmt.mx4, KqFmt.q20, KqFmt.q10]) {
        register_llvm_code_generator("dasllama_gemm_gen::{f}_rm_gemv", @@rm_b32_gemv_gen)
        register_llvm_code_generator("dasllama_gemm_gen::{f}_rm_tile4", @@rm_b32_tile4_gen)
    }
    for (f in [KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b, KqFmt.mlx6b]) {
        register_llvm_code_generator("dasllama_gemm_gen::{f}_rm_gemv", @@rm_aff_gemv_gen)
        register_llvm_code_generator("dasllama_gemm_gen::{f}_rm_tile4", @@rm_aff_tile4_gen)
    }
    for (f in [KqFmt.k4, KqFmt.k5, KqFmt.k6, KqFmt.k3, KqFmt.k2, KqFmt.tq2, KqFmt.tq1, KqFmt.q40, KqFmt.iq4nl, KqFmt.iq4xs, KqFmt.iq3s4, KqFmt.nv4,
               KqFmt.iq3s, KqFmt.iq3xxs, KqFmt.iq2s, KqFmt.iq2xs, KqFmt.iq2xxs, KqFmt.iq1s, KqFmt.iq1m]) {
        register_llvm_code_generator("dasllama_gemm_gen::{f}_rm_gemv", @@rm_kq_gemv_gen)
        register_llvm_code_generator("dasllama_gemm_gen::{f}_rm_tile4", @@rm_kq_tile4_gen)
    }
    for (f in [KqFmt.iq1s, KqFmt.iq1m]) {
        register_llvm_code_generator("dasllama_gemm_gen::{f}_unpack", @@grid1_unpack_gen)
    }
    register_llvm_code_generator("dasllama_gemm_gen::mx4_gemv", @@mx4_gemv_gen)
    register_llvm_code_generator("dasllama_gemm_gen::mx4_tile", @@mx4_tile_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q51_gemv", @@q51_gemv_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q51_tile", @@q51_tile_gen)
    register_llvm_code_generator("dasllama_gemm_gen::iq4nl32_gemv", @@iq4nl32_gemv_gen)
    register_llvm_code_generator("dasllama_gemm_gen::iq4nl32_tile", @@iq4nl32_tile_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q4032_gemv", @@q4032_gemv_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q4032_tile", @@q4032_tile_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q5032_gemv", @@q5032_gemv_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q5032_tile", @@q5032_tile_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8q8_witness", @@witness_gen)
    register_llvm_code_generator("dasllama_gemm_gen::kq_amx_cfg", @@cfg_gen)
    register_llvm_code_generator("dasllama_gemm_gen::kq_witness", @@witness_gen)
    register_llvm_code_generator("dasllama_gemm_gen::kq_tileform", @@tileform_gen)
    register_llvm_code_generator("dasllama_gemm_gen::bf16w_tile", @@bf16w_tile_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8_panel", @@q8_panel_gen)
    register_llvm_code_generator("dasllama_gemm_gen::q8_panel_s16", @@q8_panel_s16_gen)
    for (f in [KqFmt.k4, KqFmt.k5, KqFmt.k6]) {
        register_llvm_code_generator("dasllama_gemm_gen::{f}_x16rows", @@kqx16_rows_gen)
    }
    register_llvm_code_generator("dasllama_gemm_gen::q8x16_rows", @@q8x16_rows_gen)
    register_llvm_code_generator("dasllama_gemm_gen::x16_witness", @@x16_witness_gen)
    for (f in type<KqFmt>) {
        continue if (kq_desc(f).schema_id < 0)
        register_llvm_code_generator("dasllama_gemm_gen::{f}_gemv", @@kq_gemv_gen)
        register_llvm_code_generator("dasllama_gemm_gen::{f}_tile", @@kq_tile_gen)
        register_llvm_code_generator("dasllama_gemm_gen::{f}_tile4", @@kq_tile4_gen)
        register_llvm_code_generator("dasllama_gemm_gen::{f}_panel", @@kq_panel_gen)
    }
}
