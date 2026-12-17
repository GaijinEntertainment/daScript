options gen2
options _dasllama_internal = true

module _metal_blob_twin shared public

require dastest/testing_boost public
require dasllama/dasllama   // load_model_ - the engine load (a tokenizer rides it; load_gguf has none)
require dasllama/dasllama_image   // load_model_metal_memory - the Metal image minted into memory
require dasllama/dasllama_gemm_schema   // Q8_QPB, Q8_SPB, Q8_BLOCK_ELEMS - the blob block's shape
require daslib/f16_cvt   // f32_to_f16 - a float scale plane's halfword
require dasllama/dasllama_kv_dtype   // KVDtype: a K/V stamp's kernel name by region codec
require dasllama/dasllama_common   // get_metal_mode / set_metal_mode: the home's mode a Metal form puts back
require dasllama/dasllama_math   // kernel_backend_seat: the backend pin a Metal mode leaves
require dasllama/dasllama_env   // g_env_metal.kq_fat: the fused chain's knob a pick reads
require dasllama/dasllama_gpu_tier   // gpu_kv_regions_ask: the K/V regions a cell's live sessions hold
require ?das_metal dasllama/dasllama_metal_common   // metal_kernel_coverage_of - the dispatch census
require ?das_metal dasllama/dasllama_metal_decode   // the fused attention's knob
require ?das_metal dasllama/dasllama_metal_prefill   // metal_prefill_segment_windows, metal_prefill_stats - the segmented window's witnesses
require ?das_metal dasllama/dasllama_metal_kernels   // b32_moe_wide_index, moe_aff_pair_on - the routed stamps a member's steps take
require ?das_metal dasllama/dasllama_metal_tower   // metal_tower_shutdown: a form's close
require ?das_metal dasllama/dasllama_metal_dflash   // metal_dflash_shutdown: a form's close
require ?das_metal metal/das_metal_boost   // metal_live_object_count: a form's leak check
require math
require strings
require daslib/strings_boost   // split / join: the crown list a cell narrows
require _compares   // argmax_of: a batched row's greedy pick

//! the comma list `crowns` with `drop`'s names left out - the box profile's crowns less the family a leg wants on its base form
def crowns_without(crowns : string; drop : array<string>) : string {
    var inscope parts <- split(crowns, ",")
    var inscope kept <- [for (c in parts); c; where find_index(drop, c) < 0]
    return join(kept, ",")
}

//! one Metal kernel's dispatch count since the census reset - 0 for a compiled kernel that never ran, a panic for a name no
//! compiled kernel carries (`metal_kernel_coverage_of`), and 0 on a build without das_metal
def metal_kernel_count(name : string) : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return metal_kernel_coverage_of(name)
    } else {
        return 0l
    }
}

//! the same count for a kernel a lever may never have compiled (a tensor twin under the dev-W panel lever): 0 where no
//! compiled kernel carries the name, never a panic
def metal_kernel_count_compiled(name : string) : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope cov <- metal_kernel_coverage()
        return cov?[name] ?? 0l
    } else {
        return 0l
    }
}

//! the dispatches since the census reset of every compiled kernel whose name opens with `prefix` - a template's every
//! stamp at once (the base tile, its split and tensor arms), 0 where none is compiled
def metal_kernel_count_prefix(prefix : string) : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope cov <- metal_kernel_coverage()
        var n = 0l
        for (name, cnt in keys(cov), values(cov)) {
            if (starts_with(name, prefix)) {
                n += cnt
            }
        }
        return n
    } else {
        return 0l
    }
}

//! the suffix a Metal K/V stamp's kernel name carries for region codec `kdt`: "_q8", "_tq4", "_nv4", none on a float region
def metal_kv_stamp_suffix(kdt : KVDtype) : string => kdt == KVDtype.q8_0 ? "_q8" : (kdt == KVDtype.tq4 ? "_tq4" : (kdt == KVDtype.nvfp4 ? "_nv4" : ""))

//! the indexer's pick-list stamp of region codec `kdt` at a head of `hs`, by its kernel name
def metal_qsa_gather_kernel(kdt : KVDtype; hs : int64) : string => "metal_sq_attn_gather{hs == 128l ? "128" : ""}{metal_kv_stamp_suffix(kdt)}"

//! whether the single row's fused chain serves `m`'s steps: `DASLLAMA_METAL_KQ_FAT` read off the environment at its chain level,
//! and the loaded model's shape and plane formats the chain's (`metal_fat_chain_why`); its dense planes then ride the fat
//! stamps, three or four planes a dispatch, and no plain GEMV of their format
def fat_chain_serves(m : Model) : bool {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return g_env_metal.kq_fat >= 2 && empty(metal_fat_chain_why(m))
    } else {
        return false
    }
}

//! the knob `fat_chain_serves` picks by and its value, for an assert's text
def kq_fat_say() : string => "DASLLAMA_METAL_KQ_FAT={g_env_metal.kq_fat}"

//! whether the steps since the census reset read `m`'s dense planes: `plain` dispatches of their format's GEMVs for `nplanes`
//! planes a step, or - on a model the fused chain serves - at least three fat dispatches a layer a step, every member's stamps
//! counted
def dense_planes_read(m : Model; plain, steps, nplanes : int64) : bool {
    return plain >= steps * nplanes if (!fat_chain_serves(m))
    return metal_kernel_count_prefix("MetalKqFat") + metal_kernel_count_prefix("MetalQ8Fat") >= steps * 3l * m.config.n_layers
}

//! a per-32 member's expert-indexed decode dispatches since the census reset, counted in routed stacks served, `cls` its
//! class stem (`Q51`, `Mlx4b`): the two-row routed GEMV and, where the member has it (`B32_MOE_WIDE_FMTS`), its wide stamp
//! a stack each; where the routed pair's affine arms serve the member (`moe_aff_pair_on`), the fused gate-and-up stamp two
//! stacks and the down stamp one
def routed_gemv_dispatches(f : KqFmt; cls : string) : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let wide = b32_moe_wide_index(f) >= 0 ? metal_kernel_count("MetalMoeGemv{cls}W_metal_moe_gemv_w") : 0l
        var n = metal_kernel_count("metal_moe_gemv_{f}") + wide
        if (moe_aff_pair_on(f)) {
            n += 2l * metal_kernel_count_prefix("MetalMoeGu{cls}_") + metal_kernel_count_prefix("metal_moe_down2_{f}")
        }
        return n
    } else {
        return 0l
    }
}

//! the steps' routed form held by the census: under the routed pair's affine arms every step's gate-and-up rode the fused
//! stamp, else - the member on the wide stamp's list and the knob on - every step's expert rows rode the wide form
def routed_steps_form_cell(t : T?; f : KqFmt; cls : string; tag : string; steps : int64; n_layers : int64) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (moe_aff_pair_on(f)) {
            let gp = metal_kernel_count_prefix("MetalMoeGu{cls}_")
            t |> success(gp >= steps * n_layers, "{tag}: every step's routed gate and up rode the fused affine pair ({gp} dispatches, {steps * n_layers} layers x steps)")
        } else {
            let gw = metal_kernel_count("MetalMoeGemv{cls}W_metal_moe_gemv_w")
            t |> success(gw >= steps * 3l * n_layers || !get_metal_b32_moe_wide(), "{tag}: every step's expert rows rode the wide form ({gw} dispatches)")
        }
    }
}

//! `body` under a knob moved to `to` through `set`, the knob put back to `prev` after
def private under_knob(prev, to : auto(TT); set : function<(v : TT -const) : void>; body : block<void>) {
    invoke(set, to)
    invoke(body)
    invoke(set, prev)
}

//! `body` under the fused single-pass attention's knob pinned to `on`, the knob put back after: a census that reads the
//! fused form pins the knob, never inherits it. The body may move the knob itself (the knob-off control leg).
def with_metal_attn_d(on : bool; body : block<void>) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        under_knob(get_metal_attn_d(), on, @@set_metal_attn_d, body)
    } else {
        invoke(body)
    }
}

//! `body` under the tile attention's far count pinned to `far` (0 = every depth, negative = never), the count put back after
def with_metal_attn_tile_far(far : int64; body : block<void>) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        under_knob(get_metal_attn_tile_far(), far, @@set_metal_attn_tile_far, body)
    } else {
        invoke(body)
    }
}

//! `body` under the all-queries attention's row floor pinned to `rows` (0 = never, negative = the knob's), the floor put back after
def with_metal_attn_all_rows(rows : int64; body : block<void>) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        under_knob(get_metal_attn_all_rows(), rows, @@set_metal_attn_all_rows, body)
    } else {
        invoke(body)
    }
}

//! `body` under the single row's fused chain pinned to `level` (`set_metal_kq_fat`; negative = the box's level, untouched), the
//! level put back after
def with_metal_kq_fat(level : int; body : block<void>) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (level < 0) {
            invoke(body)
            return
        }
        under_knob(metal_kq_fat_mode(), level, @@set_metal_kq_fat, body)
    } else {
        invoke(body)
    }
}

//! `body` under the speculative draft's classifier row cut pinned to `rows` (0 = every row), the cut put back after
def with_metal_draft_rows(rows : int64; body : block<void>) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        under_knob(get_metal_draft_rows_(), rows, @@set_metal_draft_rows_, body)
    } else {
        invoke(body)
    }
}

//! the overrides a Metal cell selects, as the process held them before the cell's first write: `metal_overrides_seat` reads
//! them, `restore_metal_overrides` puts them back
struct MetalOverridesSeat {
    prefill : string
    decode : string
}

def metal_overrides_seat() : MetalOverridesSeat => MetalOverridesSeat(prefill = active_prefill_override(), decode = active_decode_override())

def restore_metal_overrides(seat : MetalOverridesSeat) {
    select_decode_override(seat.decode)
    select_prefill_override(seat.prefill)
}

//! which overrides a Metal cell selects, and to which rail
struct MetalRails {
    prefill : bool = true
    decode : bool = true
    rail : string = "metal"
}

//! what the selects of `select_rails` answered
struct private RailsSelected {
    prefill : bool
    decode : bool
}

def private select_rails(rails : MetalRails) : RailsSelected {
    var got = RailsSelected(prefill = true, decode = true)
    let both = rails.rail == "metal" && (rails.prefill || rails.decode)   // a Metal session's K/V lives on the device: the home's two drivers serve it together
    if (rails.prefill || both) {
        let ok = select_prefill_override(rails.rail)
        got.prefill = !rails.prefill || ok
    }
    if (rails.decode || both) {
        let ok = select_decode_override(rails.rail)
        got.decode = !rails.decode || ok
    }
    return got
}

//! a Metal-image model's session's rows [0, n) off its device region
//! into its host cache: what a CPU replay of a kept session reads -
//! the session was made with a host cache (`make_run_state`)
[unused_argument(m, s, n)]
def metal_rows_to_host(m : Model; var s : Session; n : int64) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return if (!m.metal_blob || empty(s.key_cache))
        let c = m.config
        for (l in range64(c.n_layers + c.n_layer_nextn)) {
            let kv_dim = layer_kv_dim(c, l)
            continue if (kv_dim == 0l || kv_shared_layer(m, l))
            let rk = kv_row_bytes(s.kv_dtype_k, kv_dim)
            let rv = kv_row_bytes(s.kv_dtype_v, kv_dim)
            for (pos in range64(n)) {
                let dev = metal_kv_row_(m, s, l, pos)
                unsafe {
                    memcpy(addr(s.key_cache[kv_base_k(s, l, c.seq_len) + pos * rk]), dev.k, rk)
                    memcpy(addr(s.value_cache[kv_base_v(s, l, c.seq_len) + pos * rv]), dev.v, rv)
                }
            }
        }
    }
}

//! `body` with `n` K/V regions asked of the GPU home - a Metal
//! session's K/V is a region of its own - the ask put back after
def with_kv_regions(n : int64; body : block<void>) {
    let was = gpu_kv_regions_asked()
    gpu_kv_regions_ask(n)
    invoke(body)
    gpu_kv_regions_ask(was)
}

//! `body` with the window's one-pass flash knob pinned on (`set_metal_prefill_attn_flash`) - the key-split flash and the
//! region-fed form route by it - the knob put back after
def with_flash_pinned(body : block<void>) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let was = get_metal_prefill_attn_flash()
        set_metal_prefill_attn_flash(true)
        invoke(body)
        set_metal_prefill_attn_flash(was)
    } else {
        invoke(body)
    }
}

//! the census name of the key-split flash's stamp at head `hs` on the box's back end (`metal_prefill_attn_back_end`) - ask it after a window ran
def attn_split_stamp(hs : int64) : string {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return metal_prefill_attn_back_end() == AttnSplitBackEnd.simdgroup ? "metal_attn_flash_sg{hs}" : "metal_attn_flash_split{hs}"
    } else {
        return "metal_attn_flash_split{hs}"
    }
}

//! true, the cell skipped under `tag`, where the box's probe of the one-pass flash missed the matrix unit's lane layout
//! (`metal_prefill_attn_flash_on`) - asked after a window ran, which runs the probe
def flash_probe_missed(t : T?; tag : string) : bool {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (!metal_prefill_attn_flash_on()) {
            t |> skip("{tag}: the one-pass flash's probe misses this box's lane layout - the key-split flash and the region-fed form stand down")
            return true
        }
    }
    return false
}

//! `body` under `rails`: both overrides put back from the seat after,
//! whichever `rails` wrote
def with_metal_rails(rails : MetalRails; body : block<void>) {
    let seat = metal_overrides_seat()
    select_rails(rails)
    invoke(body)
    restore_metal_overrides(seat)
}

//! the same, each select `rails` makes asserted under `tag`
def with_metal_rails(t : T?; tag : string; rails : MetalRails; body : block<void>) {
    let seat = metal_overrides_seat()
    let got = select_rails(rails)
    t |> success(got.prefill, "{tag}: prefill override registered")
    t |> success(got.decode, "{tag}: decode override registered")
    invoke(body)
    restore_metal_overrides(seat)
}

//! `prompt` through `s` on the Metal prefill: the prefill override
//! put back, the decode override never written; nothing off das_metal
[unused_argument(m, s, prompt)]
def metal_prefill_eval(m : Model; var s : Session; prompt : array<int64>) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let prefill0 = active_prefill_override()
        select_prefill_override("metal")
        eval_(m, s, prompt)
        select_prefill_override(prefill0)
    }
}

//! the Metal decodes served so far, 0 off das_metal
def metal_decode_count() : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return metal_decode_stats().decodes
    } else {
        return 0l
    }
}

//! the Metal batched driver's steps so far, 0 off das_metal
def metal_batch_step_count() : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return metal_batch_decode_stats().steps
    } else {
        return 0l
    }
}

//! the Metal prefills served so far, 0 off das_metal
def metal_prefill_count() : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return metal_prefill_stats().prefills
    } else {
        return 0l
    }
}

//! the Metal prefill's declines for `why` so far, 0 off das_metal
[unused_argument(why)]
def metal_prefill_decline_count(why : string) : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope d <- metal_prefill_declines()
        return d?[why] ?? 0l
    } else {
        return 0l
    }
}

//! the Metal batch rail's declines for `why` so far, 0 off das_metal
[unused_argument(why)]
def metal_batch_decline_count(why : string) : int64 {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope d <- metal_batch_decode_declines()
        return d?[why] ?? 0l
    } else {
        return 0l
    }
}

//! the per-32 dense formats, `kq_dense_b32`'s members
let PER32_FMTS = fixed_array(KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032, KqFmt.mlx4,
    KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b, KqFmt.mlx6b, KqFmt.q20, KqFmt.q10)

//! the class stem a format's Metal stamps carry (`Q51`, `Mlx4b`)
def kq_stem(f : KqFmt) : string => capitalize("{f}")

//! `f`'s one-row GEMV planes read since the census reset: the
//! two-row and K-split stamps, the wide one, and twice each fused
//! gate|up dispatch - it reads two planes
def kq_gemv_dispatches(f : KqFmt) : int64 {
    let s = kq_stem(f)
    return (metal_kernel_count("metal_kq_gemv_{f}") + metal_kernel_count("metal_kq_gemv_{f}_ks")
        + metal_kernel_count("MetalKqGemv{s}W_metal_b32_gemv_w")
        + 2l * metal_kernel_count("MetalKqGemv{s}Glu_metal_b32_gemv_w"))
}

//! `f`'s small-batch dispatches since the census reset: the B2, B4
//! and B8 stamps, plain and K-split
def kq_mvb_dispatches(f : KqFmt) : int64 {
    let s = kq_stem(f)
    var n = 0l
    for (ks in ["", "Ks"]) {
        for (w in [2, 4, 8]) {
            n += metal_kernel_count("MetalB32MvB{w}{s}{ks}_metal_b32_mvb")
        }
    }
    return n
}

//! `f`'s dequant pass, tensor twins and double-buffered and split-K
//! GEMM stamps since the census reset; under `compiled` a twin or
//! GEMM stamp never compiled reads 0, else it panics
def kq_twin_dispatches(f : KqFmt; compiled : bool) : int64 {
    let s = kq_stem(f)
    var n = metal_kernel_count("MetalKqDequant{s}_metal_kq_dequant")
    for (v in ["T", "TH", "TH128"]) {
        let name = "MetalKqMulMm{s}{v}_metal_kq_mulmm_b32_t"
        n += compiled ? metal_kernel_count_compiled(name) : metal_kernel_count(name)
    }
    for (v in ["THDb", "THDb128", "THSk", "TSk", "THSk16", "TSk16"]) {
        let name = "MetalKqMulMm{s}{v}_metal_kq_mulmm_db"
        n += compiled ? metal_kernel_count_compiled(name) : metal_kernel_count(name)
    }
    return n
}

//! every per-32 dispatch a window of `f` takes since the census
//! reset: the base GEMM, its split stamp (0 uncompiled), the twins
//! and dequant (a panic uncompiled where the box profile crowns the member's
//! tensor form, 0 where it does not - the twins compile under the crown),
//! the small-batch forms, the GEMV
def kq_window_dispatches(f : KqFmt) : int64 {
    let s = kq_stem(f)
    return (metal_kernel_count("MetalKqMulMm{s}_metal_kq_mulmm")
        + metal_kernel_count_compiled("MetalKqMulMm{s}Sk_metal_kq_mulmm")
        + kq_twin_dispatches(f, !metal_tensor_crowned("kq_mulmm_{f}")) + kq_mvb_dispatches(f) + kq_gemv_dispatches(f))
}

//! `f`'s routed tensor twins (`T`, `TH`, `TH128`, `THR`) on the
//! stamp body `body` since the census reset; under `compiled` a twin
//! never compiled reads 0, else it panics
def routed_twin_dispatches(f : KqFmt; body : string; compiled : bool) : int64 {
    var n = 0l
    for (v in ["T", "TH", "TH128", "THR"]) {
        let name = "MetalMoeMulMm{kq_stem(f)}{v}_{body}"
        n += compiled ? metal_kernel_count_compiled(name) : metal_kernel_count(name)
    }
    return n
}

def private prefill_driver_down(m : Model) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (m.metal_blob) {
            metal_prefill_shutdown()
        }
    }
}

//! each prompt's greedy picks over `nsteps` `eval_batch_` steps, a
//! row per prompt: row 1 retired after step `shrink_at`, every
//! `single_every`-th step one-row forwards in its place, the prefill
//! driver shut after the prompts under `pf_down`, and each row's
//! pick off its prompt first under `with_first`. Takes no job queue
def batch_greedy_rows(m : Model; prompts : array<array<int64>>; nsteps : int;
                      kdt : KVDtype = KVDtype.f16; shrink_at : int = -1;
                      single_every : int = 0; pf_down : bool = false;
                      with_first : bool = false) : array<array<int64>> {
    let c = m.config
    let vocab = c.vocab_size
    let nb = length(prompts)
    var got : array<array<int64>>
    got |> resize(nb)
    for (row in got) {
        row |> reserve(nsteps + 1)
    }
    var ss : array<Session>
    ss |> reserve(nb)
    for (i in range(nb)) {
        ss |> emplace <| make_run_state(c, kdt, kdt)
        eval_(m, ss[i], prompts[i])
    }
    if (pf_down) {
        prefill_driver_down(m)
    }
    var ws <- create_batch_workspace_(m)
    var sess : array<Session?>
    var cur : array<int64>
    var live : array<int>
    sess |> reserve(nb)
    cur |> reserve(nb)
    live |> reserve(nb)
    for (i in range(nb)) {
        sess |> push(unsafe(addr(ss[i])))
        cur |> push(argmax_of(ss[i].logits, vocab))
        live |> push(i)
        if (with_first) {
            got[i] |> push(cur[i])
        }
    }
    for (st in range(nsteps)) {
        if (single_every > 0 && (st + 1) % single_every == 0) {
            for (sp, pick in sess, cur) {
                forward(m, *sp, pick, sp.n_past)
                sp.n_past++
                pick = argmax_of(sp.logits, vocab)
            }
        } else {
            eval_batch_(m, ws, sess, cur)
            for (sp, pick in sess, cur) {
                pick = argmax_of(sp.logits, vocab)
            }
        }
        for (r, pick in live, cur) {
            got[r] |> push(pick)   // nolint:PERF006 - every row reserved above
        }
        if (st == shrink_at && length(sess) > 1) {
            sess |> erase(1)
            cur |> erase(1)
            live |> erase(1)
        }
    }
    sess |> clear()   //! borrowed: delete of array<T?> frees pointees
    unsafe {
        delete ws
        delete sess
    }
    delete cur
    delete live
    delete ss
    return <- got
}

//! two long prose prompts the Metal decode and MTP cells continue
let PROSE_LIGHTHOUSE = ("The old lighthouse keeper watched the storm roll in from the west, " +
    "counting the seconds between each flash and the thunder that followed. By midnight the " +
    "waves were breaking over the jetty and")
let PROSE_RIVER = ("In the spring of that year the river rose higher than anyone in the " +
    "valley could remember, and the farmers along the lower fields moved their animals to the " +
    "ridge while")

//! the Metal home as a block's Metal form found it: the mode, the overrides and the prefill floor a mode or a cell selects, and
//! the kernel backend with its pin - a Metal mode pins "portable", and the mode going back off leaves that pin standing
struct MetalHomeSeat {
    mode : MetalMode
    overrides : MetalOverridesSeat
    backend : KernelBackendSeat
}

def metal_home_seat() : MetalHomeSeat =>
    MetalHomeSeat(mode = get_metal_mode(), overrides = metal_overrides_seat(), backend = kernel_backend_seat())

//! the Metal home put back as `seat` recorded it: the mode first (it writes the overrides), then the overrides, then the backend
def restore_metal_home(seat : MetalHomeSeat) {
    set_metal_mode(seat.mode)
    restore_metal_overrides(seat.overrides)
    restore_kernel_backend(seat.backend)
}

//! FNV-1a over `n` bytes at `p`, continuing from `h`
def private fnv_bytes(h : uint64; p : uint8 const?; n : int64) : uint64 {
    var r = h
    for (i in range64(n)) {
        r = (r ^ uint64(unsafe(p[i]))) * 0x100000001b3ul
    }
    return r
}

let private FNV_SEED = 0xcbf29ce484222325ul

//! the Metal blob plane the q8 planes of `planar` (a row-major CPU load) lay - a halfword scale, then its 32 quants, a
//! block - hashed as `blob_hash` hashes the minted plane: the CPU turn's side of the compare, its load deleted after
def planar_blob_hash(planar : Model) : uint64 {
    let blocks = long_length(planar.qblob) / Q8_BLOCK_ELEMS
    var h = FNV_SEED
    for (b in range64(blocks)) {
        let sc = (empty(planar.qscales16) ? f32_to_f16(clamp(planar.qscales[b], -65504.0, 65504.0))
            : uint(planar.qscales16[b]))
        var half = fixed_array<uint8>(uint8(sc & 0xffu), uint8((sc >> 8u) & 0xffu))
        unsafe {
            h = fnv_bytes(h, addr<uint8 const?>(half[0]), 2l)
            h = fnv_bytes(h, addr<uint8 const?>(planar.qblob[b * Q8_BLOCK_ELEMS]), Q8_QPB)
        }
    }
    return h
}

//! a minted Metal blob plane hashed byte for byte (`planar_blob_hash`'s order)
def blob_hash(blob : array<uint8>) : uint64 => blob_hash(blob, long_length(blob))

//! the first `n` bytes of a plane hashed as `blob_hash` hashes the whole
def blob_hash(blob : array<uint8>; n : int64) : uint64 {
    return FNV_SEED if (empty(blob) || n <= 0l)
    return fnv_bytes(FNV_SEED, unsafe(addr<uint8 const?>(blob[0])), min(n, long_length(blob)))
}

//! the blob-flavor twin of a model file, its context capped: what every Metal parity and serving
//! cell loads as the device arm
def blob_twin(t : T?; path : string; seq_cap : int64) : Model {
    var tg <- load_model_metal_memory(path)
    t |> success(tg.metal_blob, "the in-memory Metal mint serves the blob flavor")
    tg.config.seq_len = min(tg.config.seq_len, seq_cap)
    return <- tg
}

//! a Metal form's model `m` closed: the decode, prefill and tower
//! drivers shut down, no Metal object live with `m` still loaded,
//! then `m` deleted and still none live, `what` naming the form
[unused_argument(t, what)]   // without das_metal the leak check is empty
def metal_form_close(t : T?; var m : Model; what : string) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_tower_shutdown()
        metal_dflash_shutdown()
        metal_decode_shutdown()
        metal_prefill_shutdown()
        t |> equal(metal_live_object_count(), 0l,
            ("{what}: no Metal object left live after the drivers' shutdown, " +
            "the model still loaded: {metal_live_object_report()}"))
    }
    delete m
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> equal(metal_live_object_count(), 0l,
            ("{what}: no Metal object left live after the model's delete: " +
            "{metal_live_object_report()}"))
    }
}

//! Two sessions' chunks `ta` and `tb` as ONE prefill window: the segmented window's witness rises by one and the
//! prefill count by one, both asserted under `tag`.
def segments_window(t : T?; tr : Model; var sa, sb : Session; ta, tb : array<int64>; tag : string) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var sess <- [unsafe(addr(sa)), unsafe(addr(sb))]
        var toks : array<array<int64>>
        toks |> resize(2)
        toks[0] := ta
        toks[1] := tb
        let sw0 = metal_prefill_segment_windows()
        let pf0 = metal_prefill_stats().prefills
        eval_segments(tr, sess, toks)
        t |> equal(metal_prefill_segment_windows() - sw0, 1l, "{tag}: both chunks rode one window")
        t |> equal(metal_prefill_stats().prefills - pf0, 1l, "{tag}: the window was one prefill the device served")
        sess |> clear()   //! borrowed pointers: the caller owns the sessions
        delete toks
    }
}

//! "1, 2, ..., n, " - the confident counting prompt, long enough that a window's sites ride the tiles
def counting_text(n : int) : string {
    return build_string() $(var w) {
        for (i in range(1, n + 1)) {
            w |> write(i)
            w |> write(", ")
        }
    }
}
