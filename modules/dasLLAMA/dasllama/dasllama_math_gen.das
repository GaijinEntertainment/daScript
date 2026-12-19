options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_math
require dasllama/dasllama_kqformat  // standalone_context_build: a -ctx build registers no generated family
require dasllama/dasllama_math_aarch64_neon
require dasllama/dasllama_math_default
require dasllama/dasllama_tune
require daslib/enum_trait  // for (kf in type<KqFmt>) - the family census walk
require daslib/tune public  // [tune]/[tune_perm]/[tune_companion]; PUBLIC so the auto-policy infer pass reaches app roots that require this module
require daslib/jobque_boost public
require dasllama/dasllama_par
require dasllama/dasllama_env  // DASLLAMA_ALLOW_UNTUNED wires tune_suppress_mint at [init]
require dasllama/dasllama_math_gen_base public
require dasllama/dasllama_math_gen_kq_ref public
require dasllama/dasllama_math_gen_q8 public
require dasllama/dasllama_math_gen_kq_k public
require dasllama/dasllama_math_gen_kq_nibble public
require dasllama/dasllama_math_gen_kq_grid public
require dasllama/dasllama_math_gen_rows public
require dasllama/dasllama_math_gen_rows_kq public
require dasllama/dasllama_math_gen_b32 public
require dasllama/dasllama_math_gen_x16 public
require dasllama/dasllama_math_gen_kq_walk public

// The stamped GEMM tier's registration: two backends over the same slot traversals, "arm64-gen" and
// "x64-gen" (witness-gated: selectable only where the family stamped), and the registries the harness
// walks. The [tune] families are in the dasllama_math_gen_* siblings. dasllama_common requires this
// module, so any Q8/mx4 model load on a JIT box runs the stamped tier.

typedef KqTileGenFn = function<(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; d : int64; g : int64; t0 : int64) : void>
typedef KqPanelGenFn = function<(kqg : uint8 const?; ksg : uint8 const?; mr : int64; nsb : int64; n : int64; ngr : int64; var dst : uint16?) : void>
typedef KqRmTile4GenFn = function<(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n : int64; d : int64) : void>

//! One kq format's [tune] family registries - each `<fn>_variants()`, the reference row first, one row per stamped perm
//! under DAS_TUNE_MODE=tune/test. A tile walk covers the formats whose tile rows are non-empty (q8, the per-32 formats and
//! mx4 carry their own tile families); the rm gemv and tile4 rows are stamped for every format but q8 (its own rows type).
struct KqRegistries {
    tile : array<tuple<string; KqTileGenFn>>
    tile4 : array<tuple<string; KqTileGenFn>>
    gemv : array<tuple<string; MatmulKqRowsFn>>
    layout : array<tuple<string; function<() : int>>>
    tileform : array<tuple<string; function<() : int>>>
    amx_cfg : array<tuple<string; function<() : void>>>
    witness : array<tuple<string; function<() : bool>>>
    panel : array<tuple<string; KqPanelGenFn>>
    rm_gemv : array<tuple<string; MatmulKqRowsFn>>
    rm_tile4 : array<tuple<string; KqRmTile4GenFn>>
    rm_witness : array<tuple<string; function<() : bool>>>
}

//! a format's registries by its member: the stamp resolves the member's `kq_registries` overload at compile time
def kq_registries_of(kf : KqFmt) : KqRegistries {   // nolint:STYLE037 - kq_fmt_stamp's generated arms, one a format
    var regs : KqRegistries
    kq_fmt_stamp(kf) $(F) {
        regs <- kq_registries(F) // nolint:PERF030 - fresh; one format arm
    }
    return <- regs
}

//! the members whose registries pass `keep`, in KqFmt order - the one walk every family census reads
def kq_family_fmts(keep : block<(regs : KqRegistries) : bool>) : array<KqFmt> {
    var fmts : array<KqFmt>
    for (kf in type<KqFmt>) {
        var regs <- kq_registries_of(kf)
        if (invoke(keep, regs)) {
            fmts |> push(kf)
        }
        delete regs
    }
    return <- fmts
}

//! the formats with a row-major [tune] family: every member with rm rows, then q8 (its rows ride `q8q8_rm_gemv_gen_variants`)
def rm_family_fmts() : array<KqFmt> {
    var fmts <- kq_family_fmts() $(regs : KqRegistries) => !empty(regs.rm_gemv)
    fmts |> push(KqFmt.q8)
    return <- fmts
}

def kq_registries(_f : KqTag_q8) : KqRegistries => <- KqRegistries()

def kq_registries(_f : KqTag_q51) : KqRegistries =>
    <- KqRegistries(rm_gemv <- q51q8_rm_gemv_gen_variants(), rm_tile4 <- q51q8_rm_tile4_gen_variants(), rm_witness <- q51q8_rm_witness_gen_variants())

def kq_registries(_f : KqTag_iq4nl32) : KqRegistries =>
    <- KqRegistries(rm_gemv <- iq4nl32q8_rm_gemv_gen_variants(), rm_tile4 <- iq4nl32q8_rm_tile4_gen_variants(), rm_witness <- iq4nl32q8_rm_witness_gen_variants())

def kq_registries(_f : KqTag_q4032) : KqRegistries =>
    <- KqRegistries(rm_gemv <- q4032q8_rm_gemv_gen_variants(), rm_tile4 <- q4032q8_rm_tile4_gen_variants(), rm_witness <- q4032q8_rm_witness_gen_variants())

//! the affine members' registries: the row-major family alone - their dense planes serve on the portable per-32 kernels,
//! and no kq-lattice or panel stamp exists for them
def kq_registries(_f : KqTag_mlx4) : KqRegistries =>
    <- KqRegistries(rm_gemv <- mlx4q8_rm_gemv_gen_variants(), rm_tile4 <- mlx4q8_rm_tile4_gen_variants(), rm_witness <- mlx4q8_rm_witness_gen_variants())

def kq_registries(_f : KqTag_mlx8) : KqRegistries =>
    <- KqRegistries(rm_gemv <- mlx8q8_rm_gemv_gen_variants(), rm_tile4 <- mlx8q8_rm_tile4_gen_variants(), rm_witness <- mlx8q8_rm_witness_gen_variants())

def kq_registries(_f : KqTag_mlx4b) : KqRegistries =>
    <- KqRegistries(rm_gemv <- mlx4bq8_rm_gemv_gen_variants(), rm_tile4 <- mlx4bq8_rm_tile4_gen_variants(), rm_witness <- mlx4bq8_rm_witness_gen_variants())

def kq_registries(_f : KqTag_mlx8b) : KqRegistries =>
    <- KqRegistries(rm_gemv <- mlx8bq8_rm_gemv_gen_variants(), rm_tile4 <- mlx8bq8_rm_tile4_gen_variants(), rm_witness <- mlx8bq8_rm_witness_gen_variants())

def kq_registries(_f : KqTag_mlx6b) : KqRegistries =>
    <- KqRegistries(rm_gemv <- mlx6bq8_rm_gemv_gen_variants(), rm_tile4 <- mlx6bq8_rm_tile4_gen_variants(), rm_witness <- mlx6bq8_rm_witness_gen_variants())

//! q20's registries: the row-major family alone, as the affine members' - its planes serve on the portable per-32 kernels
def kq_registries(_f : KqTag_q20) : KqRegistries =>
    <- KqRegistries(rm_gemv <- q20q8_rm_gemv_gen_variants(), rm_tile4 <- q20q8_rm_tile4_gen_variants(), rm_witness <- q20q8_rm_witness_gen_variants())

//! q10's registries: the row-major family alone, as q20's
def kq_registries(_f : KqTag_q10) : KqRegistries =>
    <- KqRegistries(rm_gemv <- q10q8_rm_gemv_gen_variants(), rm_tile4 <- q10q8_rm_tile4_gen_variants(), rm_witness <- q10q8_rm_witness_gen_variants())

//! the 1-bit members' registries: the grp tile family over a decoded panel and the row-major family over the device planes
def kq_registries(_f : KqTag_iq1s) : KqRegistries {
    return <- KqRegistries(tile <- iq1sq8_tile_gen_variants(), tile4 <- iq1sq8_tile4_gen_variants(), gemv <- iq1sq8_gemv_gen_variants(),
        layout <- iq1sq8_layout_gen_variants(), tileform <- iq1sq8_tileform_gen_variants(), amx_cfg <- iq1sq8_amx_cfg_gen_variants(),
        witness <- iq1sq8_witness_gen_variants(), panel <- iq1sq8_panel_gen_variants(),
        rm_gemv <- iq1sq8_rm_gemv_gen_variants(), rm_tile4 <- iq1sq8_rm_tile4_gen_variants(), rm_witness <- iq1sq8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_iq1m) : KqRegistries {
    return <- KqRegistries(tile <- iq1mq8_tile_gen_variants(), tile4 <- iq1mq8_tile4_gen_variants(), gemv <- iq1mq8_gemv_gen_variants(),
        layout <- iq1mq8_layout_gen_variants(), tileform <- iq1mq8_tileform_gen_variants(), amx_cfg <- iq1mq8_amx_cfg_gen_variants(),
        witness <- iq1mq8_witness_gen_variants(), panel <- iq1mq8_panel_gen_variants(),
        rm_gemv <- iq1mq8_rm_gemv_gen_variants(), rm_tile4 <- iq1mq8_rm_tile4_gen_variants(), rm_witness <- iq1mq8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_q5032) : KqRegistries =>
    <- KqRegistries(rm_gemv <- q5032q8_rm_gemv_gen_variants(), rm_tile4 <- q5032q8_rm_tile4_gen_variants(), rm_witness <- q5032q8_rm_witness_gen_variants())

def kq_registries(_f : KqTag_mx4) : KqRegistries =>
    <- KqRegistries(rm_gemv <- mx4q8_rm_gemv_gen_variants(), rm_tile4 <- mx4q8_rm_tile4_gen_variants(), rm_witness <- mx4q8_rm_witness_gen_variants())

def kq_registries(_f : KqTag_k4) : KqRegistries {
    return <- KqRegistries(tile <- k4q8_tile_gen_variants(), tile4 <- k4q8_tile4_gen_variants(), gemv <- k4q8_gemv_gen_variants(),
        layout <- k4q8_layout_gen_variants(), tileform <- k4q8_tileform_gen_variants(), amx_cfg <- k4q8_amx_cfg_gen_variants(),
        witness <- k4q8_witness_gen_variants(), panel <- k4q8_panel_gen_variants(),
        rm_gemv <- k4q8_rm_gemv_gen_variants(), rm_tile4 <- k4q8_rm_tile4_gen_variants(), rm_witness <- k4q8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_k5) : KqRegistries {
    return <- KqRegistries(tile <- k5q8_tile_gen_variants(), tile4 <- k5q8_tile4_gen_variants(), gemv <- k5q8_gemv_gen_variants(),
        layout <- k5q8_layout_gen_variants(), tileform <- k5q8_tileform_gen_variants(), amx_cfg <- k5q8_amx_cfg_gen_variants(),
        witness <- k5q8_witness_gen_variants(), panel <- k5q8_panel_gen_variants(),
        rm_gemv <- k5q8_rm_gemv_gen_variants(), rm_tile4 <- k5q8_rm_tile4_gen_variants(), rm_witness <- k5q8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_k6) : KqRegistries {
    return <- KqRegistries(tile <- k6q8_tile_gen_variants(), tile4 <- k6q8_tile4_gen_variants(), gemv <- k6q8_gemv_gen_variants(),
        layout <- k6q8_layout_gen_variants(), tileform <- k6q8_tileform_gen_variants(), amx_cfg <- k6q8_amx_cfg_gen_variants(),
        witness <- k6q8_witness_gen_variants(), panel <- k6q8_panel_gen_variants(),
        rm_gemv <- k6q8_rm_gemv_gen_variants(), rm_tile4 <- k6q8_rm_tile4_gen_variants(), rm_witness <- k6q8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_q40) : KqRegistries {
    return <- KqRegistries(tile <- q40q8_tile_gen_variants(), tile4 <- q40q8_tile4_gen_variants(), gemv <- q40q8_gemv_gen_variants(),
        layout <- q40q8_layout_gen_variants(), tileform <- q40q8_tileform_gen_variants(), amx_cfg <- q40q8_amx_cfg_gen_variants(),
        witness <- q40q8_witness_gen_variants(), panel <- q40q8_panel_gen_variants(),
        rm_gemv <- q40q8_rm_gemv_gen_variants(), rm_tile4 <- q40q8_rm_tile4_gen_variants(), rm_witness <- q40q8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_iq4xs) : KqRegistries {
    return <- KqRegistries(tile <- iq4xsq8_tile_gen_variants(), tile4 <- iq4xsq8_tile4_gen_variants(), gemv <- iq4xsq8_gemv_gen_variants(),
        layout <- iq4xsq8_layout_gen_variants(), tileform <- iq4xsq8_tileform_gen_variants(), amx_cfg <- iq4xsq8_amx_cfg_gen_variants(),
        witness <- iq4xsq8_witness_gen_variants(), panel <- iq4xsq8_panel_gen_variants(),
        rm_gemv <- iq4xsq8_rm_gemv_gen_variants(), rm_tile4 <- iq4xsq8_rm_tile4_gen_variants(), rm_witness <- iq4xsq8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_iq3s4) : KqRegistries {
    return <- KqRegistries(tile <- iq3s4q8_tile_gen_variants(), tile4 <- iq3s4q8_tile4_gen_variants(), gemv <- iq3s4q8_gemv_gen_variants(),
        layout <- iq3s4q8_layout_gen_variants(), tileform <- iq3s4q8_tileform_gen_variants(), amx_cfg <- iq3s4q8_amx_cfg_gen_variants(),
        witness <- iq3s4q8_witness_gen_variants(), panel <- iq3s4q8_panel_gen_variants(),
        rm_gemv <- iq3s4q8_rm_gemv_gen_variants(), rm_tile4 <- iq3s4q8_rm_tile4_gen_variants(), rm_witness <- iq3s4q8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_nv4) : KqRegistries {
    return <- KqRegistries(tile <- nv4q8_tile_gen_variants(), tile4 <- nv4q8_tile4_gen_variants(), gemv <- nv4q8_gemv_gen_variants(),
        layout <- nv4q8_layout_gen_variants(), tileform <- nv4q8_tileform_gen_variants(), amx_cfg <- nv4q8_amx_cfg_gen_variants(),
        witness <- nv4q8_witness_gen_variants(), panel <- nv4q8_panel_gen_variants(),
        rm_gemv <- nv4q8_rm_gemv_gen_variants(), rm_tile4 <- nv4q8_rm_tile4_gen_variants(), rm_witness <- nv4q8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_k3) : KqRegistries {
    return <- KqRegistries(tile <- k3q8_tile_gen_variants(), tile4 <- k3q8_tile4_gen_variants(), gemv <- k3q8_gemv_gen_variants(),
        layout <- k3q8_layout_gen_variants(), tileform <- k3q8_tileform_gen_variants(), amx_cfg <- k3q8_amx_cfg_gen_variants(),
        witness <- k3q8_witness_gen_variants(), panel <- k3q8_panel_gen_variants(),
        rm_gemv <- k3q8_rm_gemv_gen_variants(), rm_tile4 <- k3q8_rm_tile4_gen_variants(), rm_witness <- k3q8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_iq3s) : KqRegistries {
    return <- KqRegistries(tile <- iq3sq8_tile_gen_variants(), tile4 <- iq3sq8_tile4_gen_variants(), gemv <- iq3sq8_gemv_gen_variants(),
        layout <- iq3sq8_layout_gen_variants(), tileform <- iq3sq8_tileform_gen_variants(), amx_cfg <- iq3sq8_amx_cfg_gen_variants(),
        witness <- iq3sq8_witness_gen_variants(), panel <- iq3sq8_panel_gen_variants(),
        rm_gemv <- iq3sq8_rm_gemv_gen_variants(), rm_tile4 <- iq3sq8_rm_tile4_gen_variants(), rm_witness <- iq3sq8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_iq3xxs) : KqRegistries {
    return <- KqRegistries(tile <- iq3xxsq8_tile_gen_variants(), tile4 <- iq3xxsq8_tile4_gen_variants(), gemv <- iq3xxsq8_gemv_gen_variants(),
        layout <- iq3xxsq8_layout_gen_variants(), tileform <- iq3xxsq8_tileform_gen_variants(), amx_cfg <- iq3xxsq8_amx_cfg_gen_variants(),
        witness <- iq3xxsq8_witness_gen_variants(), panel <- iq3xxsq8_panel_gen_variants(),
        rm_gemv <- iq3xxsq8_rm_gemv_gen_variants(), rm_tile4 <- iq3xxsq8_rm_tile4_gen_variants(), rm_witness <- iq3xxsq8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_iq4nl) : KqRegistries {
    return <- KqRegistries(tile <- iq4nlq8_tile_gen_variants(), tile4 <- iq4nlq8_tile4_gen_variants(), gemv <- iq4nlq8_gemv_gen_variants(),
        layout <- iq4nlq8_layout_gen_variants(), tileform <- iq4nlq8_tileform_gen_variants(), amx_cfg <- iq4nlq8_amx_cfg_gen_variants(),
        witness <- iq4nlq8_witness_gen_variants(), panel <- iq4nlq8_panel_gen_variants(),
        rm_gemv <- iq4nlq8_rm_gemv_gen_variants(), rm_tile4 <- iq4nlq8_rm_tile4_gen_variants(), rm_witness <- iq4nlq8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_k2) : KqRegistries {
    return <- KqRegistries(tile <- k2q8_tile_gen_variants(), tile4 <- k2q8_tile4_gen_variants(), gemv <- k2q8_gemv_gen_variants(),
        layout <- k2q8_layout_gen_variants(), tileform <- k2q8_tileform_gen_variants(), amx_cfg <- k2q8_amx_cfg_gen_variants(),
        witness <- k2q8_witness_gen_variants(), panel <- k2q8_panel_gen_variants(),
        rm_gemv <- k2q8_rm_gemv_gen_variants(), rm_tile4 <- k2q8_rm_tile4_gen_variants(), rm_witness <- k2q8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_tq2) : KqRegistries {
    return <- KqRegistries(tile <- tq2q8_tile_gen_variants(), tile4 <- tq2q8_tile4_gen_variants(), gemv <- tq2q8_gemv_gen_variants(),
        layout <- tq2q8_layout_gen_variants(), tileform <- tq2q8_tileform_gen_variants(), amx_cfg <- tq2q8_amx_cfg_gen_variants(),
        witness <- tq2q8_witness_gen_variants(), panel <- tq2q8_panel_gen_variants(),
        rm_gemv <- tq2q8_rm_gemv_gen_variants(), rm_tile4 <- tq2q8_rm_tile4_gen_variants(), rm_witness <- tq2q8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_tq1) : KqRegistries {
    return <- KqRegistries(tile <- tq1q8_tile_gen_variants(), tile4 <- tq1q8_tile4_gen_variants(), gemv <- tq1q8_gemv_gen_variants(),
        layout <- tq1q8_layout_gen_variants(), tileform <- tq1q8_tileform_gen_variants(), amx_cfg <- tq1q8_amx_cfg_gen_variants(),
        witness <- tq1q8_witness_gen_variants(), panel <- tq1q8_panel_gen_variants(),
        rm_gemv <- tq1q8_rm_gemv_gen_variants(), rm_tile4 <- tq1q8_rm_tile4_gen_variants(), rm_witness <- tq1q8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_iq2s) : KqRegistries {
    return <- KqRegistries(tile <- iq2sq8_tile_gen_variants(), tile4 <- iq2sq8_tile4_gen_variants(), gemv <- iq2sq8_gemv_gen_variants(),
        layout <- iq2sq8_layout_gen_variants(), tileform <- iq2sq8_tileform_gen_variants(), amx_cfg <- iq2sq8_amx_cfg_gen_variants(),
        witness <- iq2sq8_witness_gen_variants(), panel <- iq2sq8_panel_gen_variants(),
        rm_gemv <- iq2sq8_rm_gemv_gen_variants(), rm_tile4 <- iq2sq8_rm_tile4_gen_variants(), rm_witness <- iq2sq8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_iq2xs) : KqRegistries {
    return <- KqRegistries(tile <- iq2xsq8_tile_gen_variants(), tile4 <- iq2xsq8_tile4_gen_variants(), gemv <- iq2xsq8_gemv_gen_variants(),
        layout <- iq2xsq8_layout_gen_variants(), tileform <- iq2xsq8_tileform_gen_variants(), amx_cfg <- iq2xsq8_amx_cfg_gen_variants(),
        witness <- iq2xsq8_witness_gen_variants(), panel <- iq2xsq8_panel_gen_variants(),
        rm_gemv <- iq2xsq8_rm_gemv_gen_variants(), rm_tile4 <- iq2xsq8_rm_tile4_gen_variants(), rm_witness <- iq2xsq8_rm_witness_gen_variants())
}

def kq_registries(_f : KqTag_iq2xxs) : KqRegistries {
    return <- KqRegistries(tile <- iq2xxsq8_tile_gen_variants(), tile4 <- iq2xxsq8_tile4_gen_variants(), gemv <- iq2xxsq8_gemv_gen_variants(),
        layout <- iq2xxsq8_layout_gen_variants(), tileform <- iq2xxsq8_tileform_gen_variants(), amx_cfg <- iq2xxsq8_amx_cfg_gen_variants(),
        witness <- iq2xxsq8_witness_gen_variants(), panel <- iq2xxsq8_panel_gen_variants(),
        rm_gemv <- iq2xxsq8_rm_gemv_gen_variants(), rm_tile4 <- iq2xxsq8_rm_tile4_gen_variants(), rm_witness <- iq2xxsq8_rm_witness_gen_variants())
}

[init]
def dasllama_math_gen_register() {
    // the dev-run escape must skip the MINT, not just the measurement gate: without this an
    // untuned box still pays the minutes-long auto-tune before the gate ever runs. The log
    // line is unconditional-when-set — active overrides announce themselves
    if (g_env_bench.allow_untuned) {
        to_log(LOG_WARNING, "dasLLAMA: DASLLAMA_ALLOW_UNTUNED=1 - tune mint suppressed; untuned kernels run fallback, numbers are not publishable\n")
        tune_suppress_mint("DASLLAMA_ALLOW_UNTUNED=1")
    }
    // a standalone context runs the portable kernels: the generated families are not emitted
    static_if (!standalone_context_build()) {
        // the cross-box override's q51 reach: x64-gen keeps disk-order q51 slots, so the generic
        // grp<mr> q51 repack registers here for bakes whose TARGET has grp q51 planes
        set_bake_b32_repack(KqFmt.q51, @@repack_q51_bake)
        set_bake_b32_repack(KqFmt.iq4nl32, @@repack_iq4nl32_bake)
        set_bake_b32_repack(KqFmt.q4032, @@repack_q4032_bake)
        set_bake_b32_repack(KqFmt.q5032, @@repack_q5032_bake)
        set_bake_q8q8_repack(@@repack_q8q8_bake)
        set_bf16_batch_gen(@@bf16w_batch)
        set_kq_gemm_gen(@@kqx16_batch)
        set_q8_batch_gen(@@q8x16_batch, @@q8x16_batch_s16)
        set_bake_mx4_repack(@@repack_mx4_bake)
        set_bake_kq_repack(@@repack_kq_bake)
        // needs_repack keeps this out of auto-select (direct callers stay on arm64-sdot). q8_layout
        // must be evaluated at selection time, not [init] — [init]s run before the JIT installs
        // stamped code; arm64 needs no availability predicate.
        if (get_target_architecture_name() == "arm64" && jit_enabled()) {
            register_kernel_backend(gen_backend("arm64-gen"))
        }
        // x64 twin: the ONLY x64-specific wiring is the availability predicate — the witness must
        // be true only if the family stamped (a perm whose `requires=` fails falls back to slow NEON
        // scalar bodies here). avx2 is the family's minimum tier.
        if (get_target_architecture_name() == "x86_64" && jit_enabled() && cpu_supports("avx2")) {
            var x64 = gen_backend("x64-gen")
            x64.available = @@q8q8_family_live
            register_kernel_backend(x64)
        }
    }
}

//! the stamped tier's per-32 slots by int(KqFmt): the `[tune]` sets
def private gen_b32_slots() : B32Slots[KQ_FMT_COUNT] {
    var slots : B32Slots[KQ_FMT_COUNT]
    slots[int(KqFmt.q51)] = B32Slots(batch = @@q51q8_batch_kernel_gen,
        groupn = @@q51q8_groupn_gen, batch_groupn = @@q51q8_batch_groupn_gen,
        repack = @@repack_q51_gen, layout = @@q51q8_layout_gen, rows = @@q51q8_rows_gen)
    slots[int(KqFmt.iq4nl32)] = B32Slots(batch = @@iq4nl32q8_batch_kernel_gen,
        groupn = @@iq4nl32q8_groupn_gen, batch_groupn = @@iq4nl32q8_batch_groupn_gen,
        repack = @@repack_iq4nl32_gen, layout = @@iq4nl32q8_layout_gen, rows = @@iq4nl32q8_rows_gen)
    slots[int(KqFmt.q4032)] = B32Slots(batch = @@q4032q8_batch_kernel_gen,
        groupn = @@q4032q8_groupn_gen, batch_groupn = @@q4032q8_batch_groupn_gen,
        repack = @@repack_q4032_gen, layout = @@q4032q8_layout_gen, rows = @@q4032q8_rows_gen)
    slots[int(KqFmt.q5032)] = B32Slots(batch = @@q5032q8_batch_kernel_gen,
        groupn = @@q5032q8_groupn_gen, batch_groupn = @@q5032q8_batch_groupn_gen,
        repack = @@repack_q5032_gen, layout = @@q5032q8_layout_gen, rows = @@q5032q8_rows_gen)
    slots[int(KqFmt.q20)] = B32Slots(batch = @@q20q8_batch_kernel_gen,
        groupn = @@q20q8_groupn_gen, batch_groupn = @@q20q8_batch_groupn_gen, live = @@q20q8_rm_witness_gen, rows = @@q20q8_rows_gen)
    slots[int(KqFmt.q10)] = B32Slots(batch = @@q10q8_batch_kernel_gen,
        groupn = @@q10q8_groupn_gen, batch_groupn = @@q10q8_batch_groupn_gen, live = @@q10q8_rm_witness_gen, rows = @@q10q8_rows_gen)
    return slots
}

//! The stamped tier's slot set, one literal for both ISA registrations (arm64-gen, x64-gen).
def private gen_backend(name : string) : KernelBackend {
    return KernelBackend(name = name, mm = @@q8q8_kernel_gen,
            batch = @@q8q8_batch_kernel_neon_laneq_gen, group3 = @@q8q8_group3_gen,
            repack = @@repack_q8q8_gen,
            mm_mx4 = @@mx4q8_kernel_gen, repack_mx4 = @@repack_mx4_gen,
            mx4_batch = @@mx4q8_batch_kernel_gen, mx4_batch_groupn = @@mx4q8_batch_groupn_gen,
            mx4_native_batch = true,
            groupn = @@q8q8_groupn_gen, groupn_mx4 = @@mx4q8_groupn_gen,
            mm_rows = @@q8q8_gemv_gen, mx4_rows = @@mx4q8_gemv_gen,
            mm_s16 = @@q8q8_kernel_s16_gen, batch_s16 = @@q8q8_batch_kernel_s16_gen,
            group3_s16 = @@q8q8_group3_s16_gen, groupn_s16 = @@q8q8_groupn_s16_gen,
            mm_rows_s16 = @@q8q8_gemv_s16_gen,
            // kq family: it stamps wherever the q8 family stamps, so arm64-gen's no-witness stance covers kq too
            mm_kq = @@kq_kernel_gen, repack_kq = @@repack_kq_gen,
            kq_rows_k4 = @@k4q8_gemv_gen, kq_rows_k5 = @@k5q8_gemv_gen,
            kq_rows_k6 = @@k6q8_gemv_gen, kq_rows_q40 = @@q40q8_gemv_gen, kq_rows_iq4xs = @@iq4xsq8_gemv_gen, kq_rows_k3 = @@k3q8_gemv_gen, kq_rows_iq3s = @@iq3sq8_gemv_gen, kq_rows_iq3xxs = @@iq3xxsq8_gemv_gen, kq_rows_iq4nl = @@iq4nlq8_gemv_gen, kq_rows_k2 = @@k2q8_gemv_gen, kq_rows_tq2 = @@tq2q8_gemv_gen, kq_rows_tq1 = @@tq1q8_gemv_gen, kq_rows_iq2s = @@iq2sq8_gemv_gen, kq_rows_iq2xs = @@iq2xsq8_gemv_gen, kq_rows_iq2xxs = @@iq2xxsq8_gemv_gen,
            kq_rows_iq3s4 = @@iq3s4q8_gemv_gen, kq_rows_nv4 = @@nv4q8_gemv_gen,
            kq_rows_iq1s = @@iq1sq8_rm_gemv_gen, kq_rows_iq1m = @@iq1mq8_rm_gemv_gen,
            kq_batch = @@kq_batch_kernel_gen,
            kq_groupn = @@kq_groupn_gen, kq_batch_groupn = @@kq_batch_groupn_gen,
            b32 = gen_b32_slots(),
            needs_repack = true, mx4_expand_interleaved = true, priority = 25,
            q8_layout = @@q8q8_layout_gen, kq_layout = @@kq_layout_fmt_gen, q8_wbias = @@q8q8_wbias_gen,
            q8_kgroup = @@q8q8_kgroup_gen)
}
