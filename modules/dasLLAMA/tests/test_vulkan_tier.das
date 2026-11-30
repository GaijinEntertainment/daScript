options gen2
options _function_length = 0   // one flat gate per kernel arm: fixture build, hook install, dispatch, CPU-reference compare
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_math
require ?vulkan dasllama/dasllama_rope   // build_rope_row_packed: the rope cells' cos|sin row
require ?vulkan dasllama/dasllama_math_vulkan  // the MoE GPU tier under test; the test installs its hooks explicitly (no env gate)
require ?vulkan dasllama/dasllama_vulkan_seams  // the single-op seams (vk_add_rms / rope_kv / decode_attn) on the class rail
require ?vulkan vulkan   // VkCommandBuffer: the one-shot cell's block argument
require ?vulkan dasllama/dasllama_vulkan_common   // batch_cmd_one_shot: the shared one-shot command the drop cell holds
require math
require _vk_kq_fixtures   // the synthetic kq stacks + pow2 scale sets (shared with test_vulkan_moe_cm2)
require _kq_fixtures
require _kernel_oracles
require _compares   // check: every compare's rel_of_max bar, largest-difference log and poisoned-element control
require ?vulkan _attn_oracle   // attn_row_oracle: the attention cells' softmax rows

// The Vulkan MoE GPU tier (dasllama_math_vulkan) vs a hand-rolled CPU reference of the same
// fused FFN contract: region-triple gate+up GEMMs -> silu(g)*u -> requant -> down GEMM,
// on synthetic stacks uploaded through the public hook surface (install_moe_gpu_tier /
// moe_gpu_upload_stack / matmul_moe_gpu_ffn). Q8 arms run both dispatch shapes: decode GEMV
// (nrows < 32) and the tiled prefill batch (nrows >= 32, deliberately unpadded). The kq arms
// (native K-quant stacks — k4 gate/up with a k5 and a k6 down, the 35B Q4_K_M shapes) drive
// both shapes too: the per-format GEMV kernels + the Q8_K requant mid-chain at decode row
// counts, the per-format batch tiles at 40 rows. Weight scales are powers of two
// (f16-exact), so the only drift left is the GPU's exp() in silu and round-halfway splits in
// the requant — the compare is relative-tolerance, not bit-exact.
// The gate/up scale planes are SMALL pow2 (2^-7..2^-9) on purpose: they keep |gate| in the
// sane silu regime (~±25). Full-size scales drive |gate| to ~3e5, where CPU exp() and GPU
// exp() saturate DIFFERENTLY (probe-verified 60%+ output divergence) — a regime no real
// model's activations enter. The gelu arm stays untested until a gelu-MoE q8 fixture exists.
// A check skips without dasVulkan in the build, with no Vulkan device, or on an upload the
// probe or budget refused. The cells that need a seat only the Vulkan home installs - the
// streamed stacks' pinned memory (streamed prefill, heat cache, the dense rail's stream mirror),
// the deltanet state flush, the whole-model drop and the VRAM report (one-shot command, drop,
// arena slabs) - skip where the run armed the CUDA home.

// The CPU-reference arms' tolerances were derived against the sdot4 reference kernels: every
// test pins that mode before its first device use. Never an [init]: a batch runs it in every
// batch-mate's context too, and their cm2 cells would then skip (the coopmat kernels' numeric
// envelope is the drift-class model gates' business, not this file's).
def private pin_reference_gemm_mode {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        vk_force_coopmat_mode(0)
    }
}

let N = 96l         // model dim (x row length), %32
let NFE = 64l       // expert FFN dim, %32
let NE = 3l         // experts in each synthetic stack
let WOFF1 = 1000000l   // gate / up / down stack base element offsets (arbitrary distinct keys —
let WOFF3 = 2000000l   // the tier resolves regions by [base, base+elems) containment)
let WOFF2 = 3000000l
let REL_TOL = 1e-3
// the q8 arena is process-global and shared by every arena arm — reserve once, generously
let ARENA_BLOCKS = 4096l

//! `nrows` activation rows `width` wide: quants (i * mul + add) % 255 - 127, a `pow2_small` scale per `blk` from `sseed`
def private fill_acts_of(var xq : array<int8>; var xs : array<float>; nrows, width, blk, mul, add, sseed : int64) {
    xq |> resize(nrows * width)
    xs |> resize(nrows * (width / blk))
    for (i in range64(nrows * width)) {
        xq[i] = int8((i * mul + add) % 255l - 127l)
    }
    for (i in range64(nrows * (width / blk))) {
        xs[i] = pow2_small(i + sseed)
    }
}

def private fill_acts(var xq : array<int8>; var xs : array<float>; nrows : int64) {
    fill_acts_of(xq, xs, nrows, N, 32l, 11l, 3l, 2l)
}

//! a stack triple's base element offsets: gate, up, down
struct private Bases {
    gate : int64
    up : int64
    down : int64
}

let WOFFS = Bases(gate = WOFF1, up = WOFF3, down = WOFF2)

// one region-triple list over experts[], rows partitioning [0, nrows)
def private make_offs(experts : array<int64>; row0s : array<int64>; cnts : array<int64>; woff : int64; ege : int64) : array<int64> {
    var offs : array<int64>
    offs |> reserve(length(experts) * 3)
    for (e, r0, cn in experts, row0s, cnts) {
        offs |> push(woff + e * ege)
        offs |> push(r0)
        offs |> push(cn)
    }
    return <- offs
}

struct private OffsTriple {
    gate : array<int64>
    up : array<int64>
    down : array<int64>
}

//! the gate, up and down region lists of one expert / row partition over `woffs`' stacks (gate and up nfe x n, down n x nfe)
def private offs_triple(experts, row0s, cnts : array<int64>; woffs : Bases; n, nfe : int64) : OffsTriple {
    return <- OffsTriple(gate <- make_offs(experts, row0s, cnts, woffs.gate, nfe * n), up <- make_offs(experts, row0s, cnts, woffs.up, nfe * n),
        down <- make_offs(experts, row0s, cnts, woffs.down, n * nfe))
}

//! the CPU reference of the tier's fused-FFN contract; a region's expert row is its offset past its stack's base in `bases`
def private ref_ffn(offs1, offs3, offs2 : array<int64>; bases : Bases; nreg : int;
                    wq1 : array<int8>; ws1 : array<float>; wq3 : array<int8>; ws3 : array<float>;
                    wq2 : array<int8>; ws2 : array<float>;
                    xq : array<int8>; xs : array<float>; nrows : int64; var gout : array<float>) {
    var w1, w3, w2, x : array<float>
    dequant_q8_rows(wq1, ws1, long_length(wq1) / N, N, w1)
    dequant_q8_rows(wq3, ws3, long_length(wq3) / N, N, w3)
    dequant_q8_rows(wq2, ws2, long_length(wq2) / NFE, NFE, w2)
    dequant_q8_rows(xq, xs, nrows, N, x)
    ffn_regions_ref(offs1, offs3, offs2, bases, nreg, w1, w3, w2, x, int(N), int(NFE), gout) $(var h) {
        q8_round_deq(h, false)
    }
    delete w1
    delete w3
    delete w2
    delete x
}

//! `ffn_expert_ref` over each of `nreg` regions' rows of the dequantized feed `x` into `gout` (`nrows` of `n`, sized here): a
//! region's expert row is its offset past its stack's base in `bases`, `round_h` the hidden row's rounding
def private ffn_regions_ref(offs1, offs3, offs2 : array<int64>; bases : Bases; nreg : int; w1, w3, w2, x : array<float>; n, nfe : int;
                            var gout : array<float>; round_h : block<(var h : array<float>) : void>) {
    gout |> resize(length(x))
    for (r in range(nreg)) {
        let row0 = int(offs1[r * 3 + 1])
        let cnt = int(offs1[r * 3 + 2])
        var inscope y <- ffn_expert_ref(w1, w3, w2, copy_span(x, row0 * n, cnt * n), cnt, n, nfe, int((offs1[r * 3] - bases.gate) / int64(n)),
            int((offs3[r * 3] - bases.up) / int64(n)), int((offs2[r * 3] - bases.down) / int64(nfe)), round_h)
        for (i in range(cnt * n)) {
            gout[row0 * n + i] = y[i]
        }
        delete y
    }
}

//! `got` within `rel` of `want`'s largest magnitude, plus `abs_add` absolute where a site's bar carries one, its largest
//! difference logged by row (`row_width` wide); the control moves the last expected element by 1 + 2 x that magnitude. The count off.
def private held(t : T?; tag : string; got, want : array<float>; rel : float; row_width : int64; abs_add : float = 0.0) : int {
    let bar = (abs_add == 0.0 ? Bar(kind = BarKind.rel_of_max, rel = rel, poison = 2.0, poison_of_max = true, poison_abs = 1.0)
        : Bar(kind = BarKind.rel_of_max, abs_floor = rel * logits_maxabs(want) + abs_add, poison = 2.0, poison_of_max = true, poison_abs = 1.0))
    return check(t, tag, got, want, bar, Shape(row_width = int(row_width)))
}

//! The shared one-shot command (the decode's cold uploads and readbacks, the prefill batch tier's chains) serves before the
//! prefill batch tier engages and again after a whole-model drop freed it: a server whose prefill runs on the CPU rails
//! reaches the decode's cold upload with the tier never engaged, and one that drops and re-arms with it engaged once.
//! Declared first on purpose: nothing has engaged the tier when it runs.
[test(description = "The shared one-shot command submits and retires an empty chain on a tier nothing engaged, and again after `moe_gpu_drop_model_state` freed every model-owned command, leaving zero VRAM held")]
def test_vulkan_one_shot_command(t : T?) {
    pin_reference_gemm_mode()
    t |> run("vulkan shared one-shot command - serves before the prefill batch tier engages and after a whole-model drop") @(tt : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            return if (vulkan_home_skipped(tt, "vulkan shared one-shot command"))
            install_vk_moe_hooks()
            if (!vk_device_ready()) {
                tt |> skip("no Vulkan device")
                return
            }
            batch_cmd_one_shot() $(_raw : VkCommandBuffer) {}
            tt |> equal(0l, gpu_tier_status_().vram_bytes, "an empty one-shot on a tier nothing engaged submitted and retired")
            var inscope wq : array<int8>
            var inscope ws : array<float>
            fill_q8_quants(wq, ws, DMROWS, N, 5l, false)
            tt |> success(q8_upload(wq, ws, DMWOFF, N, DMROWS), "a stack uploaded")
            moe_gpu_drop_model_state()   //! every model-owned command freed: the one-shot's buffer among them
            batch_cmd_one_shot() $(_raw : VkCommandBuffer) {}
            tt |> equal(0l, gpu_tier_status_().vram_bytes, "an empty one-shot after the drop submitted and retired on a bare tier")
        } else {
            tt |> skip("dasVulkan not installed; the one-shot command is untestable here")
        }
    }
}

// ===== streamed-prefill arm (pinned mirrors + slot rotation) =====

// three q8 "layers" uploaded stream=true in loader order (descending layers => group 0 is the
// runtime-LAST layer), dispatched in runtime order 2,1,0 then 2 again — covers the cold copy,
// the unfenced prefetch hit, slot rotation, and an eviction reload, each vs the CPU reference
let SWOFF = 20000000l
let SSTRIDE = 100000l   // per-stack offset stride inside the streamed fixture (%32 == 0)

// ===== heat-cache arm (slot pools, eviction, async split dispatch) =====

// one q8 "layer" mirrored stream=true; advise pins a subset, a mixed top-k query splits, the
// hits ride the async begin/join chain vs the CPU reference; a re-advise then flips the pinned
// set (eviction + slice re-upload into freed slots) and the new hits re-verify
let HWOFF = 40000000l
let HSTRIDE = 100000l
let HLAYER = 7l

// ===== native K-quant arms =====

let KN = 512l        // kq model dim (TWO superblocks per row — nsb = 1 hides stride bugs)
let KNFE = 512l      // kq expert FFN dim (two superblocks; the requant/down walk crosses one)
let KWOFF1 = 5000000l
let KWOFF3 = 6000000l
let KWOFF2 = 7000000l

// ===== q40 arms (native Q4_0 stacks — the all-q40 triple a Q4_0 file ships) =====

let QWOFF1 = 41000000l
let QWOFF3 = 42000000l
let QWOFF2 = 43000000l

// ===== dense-GEMM rail arms (one-region ride on the batch tiles) =====

let DWOFF = 30000000l   // q8 dense plane base (q8 offset space, clear of WOFF*/SWOFF)
let KDWOFF = 31000000l  // k4 dense plane base (kq offset space, clear of KWOFF*)
let DROP_WOFF = 32000000l   // drop-arm scratch plane (q8 space)
let DD = 160l           // dense output dim (%32)
let DNR = 40l           // batch rows — one full 32-tile plus an unpadded remainder

// the Q4_K_M MoE recipe bumps ffn_down_exps to Q5_0/Q8_0 while gate/up stay Q4_K, so
// k4/k4/q8 is the shape real files ship (glm4moe, gemma). gate/up must agree (one activation
// image); down is free — the chain requants the intermediate in the DOWN stack's form.
let MXOFF1 = 210000000l
let MXOFF3 = 220000000l
let MXOFF2 = 230000000l

// ===== the deltanet chain arm =====
// The whole recurrent-attention chain (qkv/z GEMMs -> conv+SiLU+L2-norm -> chunked delta-rule
// scan -> gated out-norm -> Q8_0 requant -> out projection) vs a CPU mirror of the same math.
// Two fixtures: npos = 70 crosses the 64-chunk boundary; npos = 1100 crosses the 1024-row
// window (device-side tail chaining + state carry across submits). Random-ish L2-normed k rows
// keep |k_i . k_j| ~ 0.1, so the unit-lower solve stays conditioned (the real-model regime).
// The recurrence compounds GPU-vs-CPU exp/f32-accumulation drift, so the bar is wider than the
// GEMM arms' 1e-3.

let DND = 64l          // model dim
let DNDS = 128l        // d_state
let DNKH = 1l          // k-heads
let DNVH = 2l          // v-heads
let DNKD = DNKH * DNDS
let DNDI = DNVH * DNDS
let DNCD = 2l * DNKD + DNDI
let DNCONV = 4l
let DNTAPS = DNCONV - 1l
let DN_EPS = 1e-6
let DNQKV_WOFF = 7000000l
let DNZ_WOFF = 8000000l
let DNO_WOFF = 9000000l
let DN_REL_TOL = 3e-3

// q8 image GEMM mirror (int block dots, double-accumulated): y [nrows x d] = X . W^T
def private ref_q8_gemm(wq : array<int8>; ws : array<float>; xq : array<int8>; xs : array<float>;
                        n, d, nrows : int64; var y : array<float>) {
    y |> resize(nrows * d)
    for (r in range64(nrows)) {
        for (c in range64(d)) {
            y[r * d + c] = float(ref_dot_q8_f64(wq, ws, c * n, xq, xs, r * n, n).dot)
        }
    }
}

let DN2_DIM = 256l   //! the two-forms cell's model dim: one Q8_K superblock
let DN2Q_WOFF = 26000000l   //! the two-forms cell's stacks, clear of every other cell's offsets
let DN2Z_WOFF = 27000000l
let DN2O_WOFF = 28000000l

// ===== the deltanet decode-step arm =====
// npos == 1 through the same MoeGpuDnFn: per-token submits with DEVICE-resident state and conv
// ring, vs the same CPU mirror run once over all tokens (chunking is an algebraic identity —
// only f32 drift separates cl = 1 steps from one cl = T chunk). The flush at token 4 exercises
// the whole residency seam: device -> CPU sync, then a cold re-upload from the flushed state,
// and the final outputs must still match the straight-through reference.

let DNSQ_WOFF = 17000000l
let DNSZ_WOFF = 18000000l
let DNSO_WOFF = 19000000l
let DNSTEPS = 8l

// ===== attention chain arms =====
// The whole full-attention chain (q|gate/k/v GEMMs -> per-head qk-rms -> partial NEOX rope ->
// flash-style causal attention with the sigmoid out-gate -> requant -> wo GEMM) vs a CPU mirror
// of the same math (straight softmax — the online reorder is fp-equivalent within tolerance).
// Arms: gated partial-rope, ungated full-rope, a k4 wo (the mixed-class Q8_K requant path), and
// npos = 1100 (multi-window: absolute-position K/V accumulation + cross-window attention).

let ATD = 64l          // model dim
let ATHS = 128l        // head size (the kernel's dpl=4 shape)
let ATNH = 4l          // q heads
let ATNKV = 2l         // kv heads (GQA kv_mul = 2)
let ATQD = ATNH * ATHS
let ATKVD = ATNKV * ATHS
let AT_EPS = 1e-6
let ATQ_WOFF = 21000000l
let ATK_WOFF = 22000000l
let ATV_WOFF = 23000000l
let ATO_WOFF = 24000000l
let ATO4_WOFF = 25000000l
//! of the chain's max |out|: the cm2 flash tile accumulates O in f16 under the row-max bias (every P at an eighth or under, the
//! row a convex combination of f16-rounded V rows), so its rounding rides the running sum's magnitude - 2^-11 relative a step,
//! a few steps a row - and the wo GEMM then quantizes that out through Q8 blocks; the bias arm reads 3.4e-3 (RTX 5060 Ti,
//! maxref 9641) where the f32 accumulator read under 3e-3. The tile itself is held to 2e-3 by test_vulkan_kernels.das's fa cells.
let AT_REL_TOL = 5e-3

// Fused rope + KV-row store, BOTH rope arms — llama's NORM (adjacent pairs) and qwen/gemma's NEOX
// (half-offset). This is the family-ledger kernel: llama is non-NEOX, which the attention rail's
// existing rope arm does not cover. Verifies roped q + the stored K row (roped) + V row (raw).
[test(description = "`vk_rope_kv_store` ropes q and the stored K row like the engine's table rope within 1e-3 of max plus 1e-6, and stores V unchanged, in both the NORM (llama) and NEOX pair layouts")]
def test_vulkan_rope_kv_store(t : T?) {
    pin_reference_gemm_mode()
    t |> run("vulkan rope+kv-store == CPU reference (NORM + NEOX arms)") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let HS = 64l        // llama-family head size (the closed-rail case)
            let NH = 4l
            let NKV = 2l
            let QD = NH * HS
            let KVD = NKV * HS
            let half = HS / 2l
            let POS = 7l
            if (!vk_device_ready()) {
                t |> skip("no Vulkan device; rope_kv_store untestable here")
                return
            }
            var no_freqs : array<float>
            for (arm in range(2)) {
                let neox = arm == 1
                var inscope qkv : array<float>
                qkv |> resize(int(QD + 2l * KVD))
                for (i in range(int(QD + 2l * KVD))) {
                    qkv[i] = float((i % 23) - 11) * 0.1
                }
                var inscope cossin : array<float>
                cossin |> resize(int(HS))
                build_rope_row_packed(cossin, 0l, POS, HS, 10000.0, 1.0, 1.0, no_freqs)
                var inscope qout, krow, vrow : array<float>
                qout |> resize(int(QD))
                krow |> resize(int(KVD))
                vrow |> resize(int(KVD))
                vk_rope_kv_store(qkv, qout, krow, vrow, cossin, QD, KVD, HS, POS, neox)
                // CPU reference
                var inscope rq, rk, rv : array<float>
                rq |> resize(int(QD))
                rk |> resize(int(KVD))
                rv |> resize(int(KVD))
                for (i in range(int(QD))) { rq[i] = qkv[i] }
                for (i in range(int(KVD))) {
                    rk[i] = qkv[int(QD) + i]
                    rv[i] = qkv[int(QD + KVD) + i]
                }
                // rope rq (NH heads) and rk (NKV heads) in place through the engine's table rope
                rope_tab_ref(rq, 0, int(HS), 0, int(QD), neox, cossin, cossin, 0, int(half))
                rope_tab_ref(rk, 0, int(HS), 0, int(KVD), neox, cossin, cossin, 0, int(half))
                let tag = neox ? "NEOX" : "NORM"
                held(t, "rope_kv {tag} q roped", qout, rq, REL_TOL, HS, 1e-6)
                held(t, "rope_kv {tag} K stored roped", krow, rk, REL_TOL, HS, 1e-6)
                held(t, "rope_kv {tag} V stored raw", vrow, rv, 0.0, HS, 1e-6)
                delete qkv
                delete cossin
                delete qout
                delete krow
                delete vrow
                delete rq
                delete rk
                delete rv
            }
        } else {
            t |> skip("dasVulkan not installed; rope_kv_store untestable here")
        }
    }
}

// Decode attention over the device K/V mirror. Populates the mirror through vk_rope_kv_store (the
// real producer), capturing each stored row for the CPU reference, then attends with a fresh query
// and checks GQA + online softmax against a plain CPU attention over the captured cache.
[test(description = "`vk_decode_attn` over a device KV mirror filled by five `vk_rope_kv_store` steps matches a CPU GQA softmax attention over the captured rows within 1e-3 of max plus 1e-5")]
def test_vulkan_decode_attn(t : T?) {
    pin_reference_gemm_mode()
    t |> run("vulkan decode attention == CPU reference (GQA over the device KV mirror)") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let HS = 64l
            let NH = 4l
            let NKV = 2l
            let QD = NH * HS
            let KVD = NKV * HS
            let CNT = 5l
            let SCALE = 1.0 / sqrt(float(HS))
            let kv_mul = NH / NKV
            if (!vk_device_ready()) {
                t |> skip("no Vulkan device; decode_attn untestable here")
                return
            }
            var no_freqs, cpuK, cpuV : array<float>
            cpuK |> resize(int(CNT * KVD))
            cpuV |> resize(int(CNT * KVD))
            // build the cache one position at a time via the real rope_kv_store producer
            for (p in range(int(CNT))) {
                var inscope qkv : array<float>
                qkv |> resize(int(QD + 2l * KVD))
                for (i in range(int(QD + 2l * KVD))) {
                    qkv[i] = float(((i + p * 13) % 19) - 9) * 0.1
                }
                var inscope cossin : array<float>
                cossin |> resize(int(HS))
                build_rope_row_packed(cossin, 0l, int64(p), HS, 10000.0, 1.0, 1.0, no_freqs)
                var inscope qout, krow, vrow : array<float>
                qout |> resize(int(QD))
                krow |> resize(int(KVD))
                vrow |> resize(int(KVD))
                vk_rope_kv_store(qkv, qout, krow, vrow, cossin, QD, KVD, HS, int64(p), false)
                for (i in range(int(KVD))) {
                    cpuK[p * int(KVD) + i] = krow[i]
                    cpuV[p * int(KVD) + i] = vrow[i]
                }
                delete qkv
                delete cossin
                delete qout
                delete krow
                delete vrow
            }
            // a fresh query, then decode attention over the cnt cached rows
            var q : array<float>
            q |> resize(int(QD))
            for (i in range(int(QD))) {
                q[i] = float((i % 7) - 3) * 0.2
            }
            var out : array<float>
            out |> resize(int(QD))
            vk_decode_attn(q, out, CNT, QD, KVD, HS, kv_mul, SCALE)
            // CPU reference: per head, softmax(q.k*scale) then weighted V
            var refo : array<float>
            refo |> resize(int(QD))
            attn_heads_oracle(q, 0, cpuK, 0, cpuV, 0, int(KVD), int(NH), int(HS), int(kv_mul), int(CNT), SCALE, refo, 0)
            held(t, "decode attention", out, refo, REL_TOL, HS, 1e-5)
            delete cpuK
            delete cpuV
            delete q
            delete out
            delete refo
        } else {
            t |> skip("dasVulkan not installed; decode_attn untestable here")
        }
    }
}

struct private ArenaQ8 {
    wq : array<int8>
    ws : array<float>
    blk : int64
}

//! a [rows x n] q8 tensor at `seed` placed in the resident arena, its quants and scales kept for the reference; blk < 0 = refused
def private arena_place_q8(rows, n, seed : int64; small_scales : bool = false) : ArenaQ8 {
    var a : ArenaQ8
    static_if (typeinfo builtin_module_exists(vulkan)) {
        fill_q8_quants(a.wq, a.ws, rows, n, seed, small_scales)
        var pq, ps : array<uint8>
        pack_q8_wire(a.wq, a.ws, pq, ps)
        a.blk = vk_arena_place(pq, ps, n, rows, 0)
        delete pq
        delete ps
    }
    return <- a
}

//! the arena GEMV (`npos` 1) or batch GEMM over `a`'s block against the CPU q8 reference on the same activations
def private arena_serves(t : T?; tag : string; a : ArenaQ8; rows, npos : int64; xq : array<int8>; xs : array<float>) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        var y : array<float>
        y |> resize(npos * rows)
        if (npos == 1l) {
            vk_arena_gemv(y, a.blk, N, rows, 0, xq, xs)
        } else {
            vk_arena_gemm(y, a.blk, N, rows, npos, 0, xq, xs)
        }
        var refy : array<float>
        ref_q8_gemm(a.wq, a.ws, xq, xs, N, rows, npos, refy)
        held(t, tag, y, refy, REL_TOL, rows)
        delete y
        delete refy
    }
}

// Arena batch GEMM (prefill twin of the arena GEMV): npos rows through q8_moe_batch against an
// arena-resident plane, vs a CPU reference. Two tensors again so the block offset must be honored.
[test(description = "The arena batch GEMM over 40 rows matches the double-accumulated CPU q8 GEMM within 1e-3 of max for two arena-resident tensors, so the second tensor's block offset is honored")]
def test_vulkan_arena_gemm(t : T?) {
    pin_reference_gemm_mode()
    t |> run("vulkan arena batch GEMM == CPU reference (npos rows, distinct blocks)") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let GROWS = 64l
            let GNP = 40l    // npos, matches the existing batch arms (>= BATCH_TILE, unpadded)
            if (!vk_arena_reserve(0, ARENA_BLOCKS)) {
                t |> skip("no Vulkan device; arena batch GEMM untestable here")
                return
            }
            var ta <- arena_place_q8(GROWS, N, 41l)
            var tb <- arena_place_q8(GROWS, N, 67l)
            var xq : array<int8>
            var xs : array<float>
            fill_acts(xq, xs, GNP)
            arena_serves(t, "arena GEMM arm 0", ta, GROWS, GNP, xq, xs)
            arena_serves(t, "arena GEMM arm 1", tb, GROWS, GNP, xq, xs)
            delete ta
            delete tb
            delete xq
            delete xs
        } else {
            t |> skip("dasVulkan not installed; arena batch GEMM untestable here")
        }
    }
}

// The whole dense FFN against arena-resident planes: gate GEMV -> up GEMV -> fused act+requant ->
// down GEMV, ONE submit. No new kernels — q8_moe_actrq is already region-free, so this is the
// per-op chain with the weight base coming from an arena block index instead of a stack.
[test(description = "The one-submit arena dense FFN (gate and up GEMV, fused silu requant, down GEMV) over an arena-placed q8 triple matches the CPU fused-FFN reference within 1e-3 of max")]
def test_vulkan_arena_ffn(t : T?) {
    pin_reference_gemm_mode()
    t |> run("vulkan arena FFN chain == CPU reference (dense gate/up/down triple)") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_arena_reserve(0, ARENA_BLOCKS)) {
                t |> skip("no Vulkan device (or the arena reserve was refused)")
                return
            }
            var t1 <- arena_place_q8(NFE, N, 11l, true)    // gate/up small scales — the sane silu regime
            var t3 <- arena_place_q8(NFE, N, 23l, true)
            var t2 <- arena_place_q8(N, NFE, 37l)
            t |> success(t1.blk >= 0l && t3.blk >= 0l && t2.blk >= 0l, "arena admitted the FFN triple (blocks {t1.blk}/{t3.blk}/{t2.blk})")
            var xq : array<int8>
            var xs : array<float>
            fill_acts(xq, xs, 1l)
            var y : array<float>
            y |> resize(int(N))
            vk_arena_ffn(y, t1.blk, t3.blk, t2.blk, N, NFE, 0, 0, 0, xq, xs, false)
            // CPU mirror: the fused-FFN reference over one region, the triple's only expert
            var ro <- offs_triple([0l], [0l], [1l], WOFFS, N, NFE)
            var refy : array<float>
            ref_ffn(ro.gate, ro.up, ro.down, WOFFS, 1, t1.wq, t1.ws, t3.wq, t3.ws, t2.wq, t2.ws, xq, xs, 1l, refy)
            held(t, "arena FFN", y, refy, REL_TOL, N)
            delete t1
            delete t3
            delete t2
            delete xq
            delete xs
            delete y
            delete ro
            delete refy
        } else {
            t |> skip("dasVulkan not installed; arena FFN untestable here")
        }
    }
}

// The resident driver's fused residual-add + RMSNorm — the kernel that collapses the layer
// boundary to one dispatch. ascale != 1 and a non-zero addend on purpose: with ascale = 1 or a = 0
// a dropped term would still land inside tolerance.
// The in-place residual check is NOT redundant with the y check and must not be dropped: RMSNorm
// is SCALE-INVARIANT, so a lost uniform factor (ascale) divides straight back out of y and is
// invisible there — mutation-probed, y stayed in tolerance while x was off by 1.125 on a 0.003 bar.
[test(description = "`vk_add_rms` matches a double CPU RMSNorm within 1e-3 of max on the fused add arm (ascale 0.75, non-zero addend) and the norm-only arm, and writes the scaled residual back into x, which y alone cannot show")]
def test_vulkan_add_rms(t : T?) {
    pin_reference_gemm_mode()
    t |> run("vulkan add+rms == CPU reference (fused arm + norm-only arm)") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_device_ready()) {
                t |> skip("no Vulkan device")
                return
            }
            let AD = 512l
            let EPS = 1e-5
            let ASCALE = 0.75
            for (arm in range(2)) {
                let add_on = arm == 0
                var inscope x, a, w, y : array<float>
                x |> resize(int(AD))
                a |> resize(int(AD))
                w |> resize(int(AD))
                y |> resize(int(AD))
                for (i in range(int(AD))) {
                    x[i] = float((i % 17) - 8) * 0.25
                    a[i] = float((i % 11) - 5) * 0.5
                    w[i] = 1.0 + float(i % 7) * 0.125
                }
                // CPU reference over the pre-call x
                var inscope vv : array<float>
                vv |> resize(int(AD))
                var ss = 0.0lf
                for (i in range(int(AD))) {
                    vv[i] = add_on ? (x[i] + a[i]) * ASCALE : x[i]
                    ss += double(vv[i]) * double(vv[i])
                }
                let inv = 1.0lf / sqrt(ss / double(AD) + double(EPS))
                var inscope refy : array<float>
                refy |> resize(int(AD))
                for (i in range(int(AD))) {
                    refy[i] = float(double(w[i]) * double(vv[i]) * inv)
                }
                vk_add_rms(x, a, w, y, AD, EPS, ASCALE, add_on)
                held(t, "add_rms arm {arm} y", y, refy, REL_TOL, AD)
                // x IS the residual stream — the kernel must have updated it in place
                held(t, "add_rms arm {arm} residual updated in place", x, vv, REL_TOL, AD)
                delete x
                delete a
                delete w
                delete y
                delete vv
                delete refy
            }
        } else {
            t |> skip("dasVulkan not installed; add_rms untestable here")
        }
    }
}

// The resident driver's weight arena: many tensors in ONE buffer pair per format, addressed by
// block index, so a whole dense model costs one descriptor set per format instead of one per plane
// (the MAX_STACKS cap). TWO tensors on purpose — a single one lands at block 0 and would pass even
// if the arena base were ignored entirely; the second only matches if its offset is honored.
[test(description = "The resident arena packs two q8 tensors back to back by block count, and the arena GEMV over each matches the CPU q8 reference within 1e-3 of max, so the block offset is honored")]
def test_vulkan_arena(t : T?) {
    pin_reference_gemm_mode()
    t |> run("vulkan resident arena == CPU reference (two q8 tensors, distinct block offsets)") @(tt : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let AROWS = 64l
            let ABLK = AROWS * (N / 32l)   // blocks one [AROWS x N] q8 tensor occupies
            if (!vk_arena_reserve(0, ARENA_BLOCKS)) {
                tt |> skip("no Vulkan device (or the arena reserve was refused)")
                return
            }
            var ta <- arena_place_q8(AROWS, N, 31l)
            var tb <- arena_place_q8(AROWS, N, 57l)   // different seed => different content
            // relative, not absolute: the arena is process-global, so another arm may have placed
            // into it first. Back-to-back is the actual invariant.
            tt |> success(ta.blk >= 0l && tb.blk == ta.blk + ABLK,
                "arena bump cursor packs tensors back to back (a={ta.blk}, b={tb.blk}, delta expected {ABLK})")
            var xq : array<int8>
            var xs : array<float>
            fill_acts(xq, xs, 1l)
            arena_serves(tt, "arena tensor 0", ta, AROWS, 1l, xq, xs)
            arena_serves(tt, "arena tensor 1", tb, AROWS, 1l, xq, xs)
            delete ta
            delete tb
            delete xq
            delete xs
        } else {
            tt |> skip("dasVulkan not installed; resident arena untestable here")
        }
    }
}

// ===== whole-model drop/re-arm (the multi-model switch primitive) =====

// vk_drop_model_state (via the math-side hook) destroys EVERY model-owned object — stacks,
// arenas, lazy dispatch families, their descriptor sets and command buffers — while the device
// survives. Two full cycles re-upload the SAME offsets with DIFFERENT content: a stale stack
// registry or arena would resolve the old plane and fail the cycle's own reference. Declared
// after every stack-serving test on purpose: the drop nukes every stack earlier tests uploaded
// (the slab test below shares that property).
let DMWOFF = 50000000l
let DMROWS = 64l

[test(description = "Two drop and re-arm cycles placing different content in the arena each serve their own cycle's CPU reference within 1e-3 of max, and each whole-model drop leaves zero resident VRAM")]
def test_vulkan_drop_model(t : T?) {
    pin_reference_gemm_mode()
    t |> run("vulkan whole-model drop - the arena rebuilds and serves across two cycles") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            return if (vulkan_home_skipped(t, "vulkan whole-model drop"))
            install_vk_moe_hooks()
            for (cycle in range(2)) {
                // arena rail: reserve (fresh after a drop) -> place -> GEMV -> parity
                t |> success(vk_arena_reserve(0, ARENA_BLOCKS / 2l), "cycle {cycle} arena reserve")
                var at <- arena_place_q8(DMROWS, N, 91l + int64(cycle) * 13l)
                t |> success(at.blk >= 0l, "cycle {cycle} arena placement (block {at.blk})")
                var inscope axq : array<int8>
                var inscope axs : array<float>
                fill_acts(axq, axs, 1l)
                arena_serves(t, "cycle {cycle} arena serves its own content", at, DMROWS, 1l, axq, axs)
                // the whole-model drop: every stack (this file's earlier tests included), the
                // arena, and all lazy dispatch state die; cycle 1 re-runs the ladder from bare
                moe_gpu_drop_model_state()
                t |> equal(0l, gpu_tier_status_().vram_bytes, "cycle {cycle} drop left zero resident bytes")
                delete at
                delete axq
                delete axs
            }
        } else {
            t |> skip("dasVulkan not installed; whole-model drop untestable here")
        }
    }
}

// The arena's slab split: maxStorageBufferRange caps one binding, so a format's arena carries
// multiple plane pairs and the encoded block index picks the slab (tensors never straddle a
// boundary). A forced tiny slab cap stands in for an over-4GiB dense model (the 8B-class
// shape). Drops the whole model state first for a FRESH arena — the reserve must not reuse a
// default-cap one — so it sits with the drop test, after every stack-serving test.
[test(description = "Under a forced 2.5-tensor slab cap, the third arena placement starts slab 1 at local block 0 (block 1 shl 32) after two in slab 0, and the GEMV over all three matches the CPU q8 reference")]
def test_vulkan_arena_slabs(t : T?) {
    pin_reference_gemm_mode()
    t |> run("vulkan arena slabs - placement crosses the slab boundary, both slabs serve gemv") @(tt : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let SROWS = 64l
            let SBLK = SROWS * (N / 32l)   // blocks one [SROWS x N] q8 tensor occupies
            return if (vulkan_home_skipped(tt, "vulkan arena slabs"))
            moe_gpu_drop_model_state()
            vk_arena_test_slab_cap(SBLK * 5l / 2l)   // 2.5 tensors per slab: the third place crosses
            {
                if (!vk_arena_reserve(0, 4l * SBLK)) {
                    tt |> skip("no Vulkan device (or the arena reserve was refused)")
                    return
                }
                var ts <- [for (arm in range64(3l)); arena_place_q8(SROWS, N, 7l + arm * 29l)]
                // A and B pack into slab 0 (B at a nonzero local base); C crosses into slab 1 at local 0
                tt |> equal(0l, ts[0].blk, "tensor A at slab 0, local 0")
                tt |> equal(SBLK, ts[1].blk, "tensor B at slab 0, local {SBLK}")
                tt |> equal(1l << 32l, ts[2].blk, "tensor C crosses into slab 1, local 0")
                var xq : array<int8>
                var xs : array<float>
                fill_acts(xq, xs, 1l)
                for (ta, arm in ts, count()) {
                    arena_serves(tt, "slab tensor {arm}", ta, SROWS, 1l, xq, xs)
                }
                delete ts
                delete xq
                delete xs
            } finally {
                vk_arena_test_slab_cap(0l)   // later reserves must not inherit the tiny cap
                moe_gpu_drop_model_state()   // nor the tiny-slab arena itself
            }
        } else {
            tt |> skip("dasVulkan not installed; arena slabs untestable here")
        }
    }
}
