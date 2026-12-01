options gen2
options _comment_hygiene = true
options _dasllama_internal = true
options stack = 524288   // the K/V start cell makes sessions: every dasLLAMA program root that does takes this budget
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_common   // mtp_depth_pin / restore_mtp_depth, the decode-override registry
require dasllama/dasllama_lever   // [lever]: the probe levers below
require dasllama/dasllama_gguf   // the source_release lever
require dasllama/dasllama_image   // the image_save lever
require dasllama/dasllama_gpu_resident   // the lane_read and gpu_kv_want levers
require dasllama/dasllama_gpu_tier   // install_rdec_hc_whole / rdec_hc_whole: the tier's word on the chain's whole form
require _override_probes   // decode_declines: the fake override's step
require dasllama/dasllama_kv_codec   // cvt_q8kv_to_f32: a poisoned q8_0 row read back
require dasllama/dasllama_env   // g_env_engine: the cpu_prefill lever's unpinned knob
require dasllama/dasllama_blocks   // set_span_fuse / get_span_fuse
require daslib/linq   // all
require daslib/rtti   // this_context: the panic a lever's with re-raised
require strings
require ?das_metal dasllama/dasllama_metal_decode   // the decode rails' getters, metal_mtp_carry_pre
require ?das_metal dasllama/dasllama_metal_prefill   // the prefill knobs' getters
require ?das_metal dasllama/dasllama_metal_common   // get_metal_decode_skip
require ?das_metal dasllama/dasllama_metal_mtp_gemma   // gemma_trace, gemma_carry_pre_norm
require ?das_metal dasllama/dasllama_metal_dflash   // get_metal_dflash_soft_pick

// The driver knobs' getters and the registries' removal verbs, model-free and device-free: each setter's value read back through
// its getter, then the value found put back and read back as found - the form every cell that pins a knob restores through.
// The Metal knobs' cells skip on a build without das_metal.

let private PROBE = "knob-getters-probe"   //! a decode override name no backend registers
let private PROBE_OTHER = "knob-getters-probe-other"   //! a second override name no backend registers

[unused_argument(t, ws, sessions, nrows)]
def private probe_batch(t : Model; var ws : BatchWorkspace; var sessions : array<Session?>; nrows : int64) : bool => false

[test(description = "`mtp_depth_pin` reads back whether and at what depth `set_mtp_depth` pinned, and `restore_mtp_depth` puts back both a cleared and a pinned state exactly as found")]
def test_mtp_depth_pin(t : T?) {
    t |> run("mtp_depth_pin reads whether set_mtp_depth pinned a depth and the depth, restore_mtp_depth puts both back") @(t : T?) {
        let found = mtp_depth_pin()
        set_mtp_depth(3l)
        let pinned = mtp_depth_pin()
        t |> success(pinned.pinned && pinned.depth == 3l, "an explicit depth reads pinned at 3 ({pinned.pinned}, {pinned.depth})")
        t |> equal(get_mtp_depth(), 3l, "the explicit depth is the round's depth")
        clear_mtp_depth()
        let cleared = mtp_depth_pin()
        t |> success(!cleared.pinned, "a cleared depth reads unpinned")
        set_mtp_depth(5l)
        restore_mtp_depth(cleared)
        t |> success(!mtp_depth_pin().pinned, "restoring an unpinned depth leaves no explicit depth standing")
        restore_mtp_depth(pinned)
        t |> success(mtp_depth_pin().pinned && get_mtp_depth() == 3l, "restoring the pin brings the explicit depth back")
        restore_mtp_depth(found)
        let back = mtp_depth_pin()
        t |> success(back.pinned == found.pinned && back.depth == found.depth, "the depth found is put back ({back.pinned}, {back.depth})")
    }
}

[test(description = "`unregister_decode_override` removes a probe override and its batched step, deselects it only when active, and a re-registered single-stream name arms no batch twin while a re-registered batch step does")]
def test_unregister_decode_override(t : T?) {
    t |> run("unregister_decode_override drops the override and its batched step, deselecting it where it is active") @(t : T?) {
        let found = active_decode_override()
        t |> success(!has_decode_override(PROBE), "the probe is not registered before the cell")
        register_decode_override(PROBE, @@decode_declines)
        register_batch_decode_override(PROBE, @@probe_batch)
        t |> success(has_decode_override(PROBE), "the probe registered")
        t |> success(select_decode_override(PROBE), "the probe selects")
        unregister_decode_override(PROBE)
        t |> success(!has_decode_override(PROBE), "the probe is gone from the registry")
        t |> equal(active_decode_override(), "", "an active override unregistered is deselected")
        t |> success(!select_decode_override(PROBE), "an unregistered name no longer selects")
        register_decode_override(PROBE, @@decode_declines)
        select_decode_override(found)
        unregister_decode_override(PROBE)
        t |> equal(active_decode_override(), found, "an inactive override unregistered leaves the selection as found")
        register_decode_override(PROBE, @@decode_declines)
        select_decode_override(PROBE)
        t |> success(!batch_decode_override_armed(), "the batched step went with the override: the name re-registered single-stream arms no batch twin")
        register_batch_decode_override(PROBE, @@probe_batch)
        select_decode_override(PROBE)
        t |> success(batch_decode_override_armed(), "the control: a batched step registered under the name arms with it")
        select_decode_override(found)
        unregister_decode_override(PROBE)
        t |> equal(active_decode_override(), found, "the selection found is put back")
        t |> success(!has_decode_override(PROBE), "the probe is unregistered after the cell")
    }
}

def private tick_none : int64 => 0l

def private tick_one : int64 => 1l

def private tick_four : int64 => 4l

[test(description = "`mtp_tick_rounds` runs a tick's speculative rounds within the streams the active home answers (`register_mtp_tick_streams`): a lone stream always, a home with no word at any width, and an answer of zero is no word")]
def test_mtp_tick_streams(t : T?) {
    t |> run("a tick's rounds carry the streams the active home registered") @(t : T?) {
        let found = active_decode_override()
        var m <- Model()
        register_decode_override(PROBE, @@decode_declines)
        select_decode_override(PROBE)
        t |> success(mtp_tick_rounds(m, 1l, true) && mtp_tick_rounds(m, 16l, false), "a home with no word rounds every stream")
        register_mtp_tick_streams(PROBE, @@tick_one)
        t |> success(mtp_tick_rounds(m, 1l, false), "a lone stream takes its round on a home of one")
        t |> success(!mtp_tick_rounds(m, 2l, true), "two streams on a home of one step plain")
        register_mtp_tick_streams(PROBE, @@tick_four)
        t |> success(mtp_tick_rounds(m, 4l, true), "four streams that ask for picks round on a home of four")
        t |> success(!mtp_tick_rounds(m, 4l, false), "... four with a sampled stream among them step plain: the home's joint round takes picks alone")
        t |> success(!mtp_tick_rounds(m, 5l, true), "... and five step plain")
        register_mtp_tick_streams(PROBE, @@tick_none)
        t |> success(mtp_tick_rounds(m, 16l, false), "a home that answers zero has no word")
        select_decode_override(found)
        unregister_decode_override(PROBE)
        delete m
    }
}

[test(description = "`install_rdec_hc_whole` sets the installed tier's word on running a hyper-connection chain with its routed experts on the device and `rdec_hc_whole` reads it back, the word found put back")]
def test_rdec_hc_whole_word(t : T?) {
    let found = rdec_hc_whole()
    install_rdec_hc_whole(true)
    t |> success(rdec_hc_whole(), "a tier that runs the chain whole says so")
    install_rdec_hc_whole(false)
    t |> success(!rdec_hc_whole(), "a tier whose chain sums a routed layer's experts on the host says no")
    install_rdec_hc_whole(found)
    t |> equal(rdec_hc_whole(), found, "the word found is put back")
}

[unused_argument(t, segs)]
def private probe_segs(t : Model; var segs : array<PrefillSeg>) : bool => false

[unused_argument(t, s, npos, start_pos)]
def private gather_on_device(t : Model; s : Session; npos : int64; start_pos : int64) : bool => true

//! whether the active prefill override claims any seat registered beside it
def private prefill_seats_armed() : bool {
    return (active_prefill_serves_segments() || active_prefill_splits_span() || active_prefill_serves_mrope()
        || active_prefill_serves_ds())
}

[test(description = "`unregister_prefill_override` removes a probe prefill override and every seat registered under its name, deselects it only when active, and a re-registered bare name claims no seat while a re-registered seat does")]
def test_unregister_prefill_override(t : T?) {
    t |> run("unregister_prefill_override drops the override and its seats, deselecting it where it is active") @(t : T?) {
        let found = active_prefill_override()
        t |> success(!has_prefill_override(PROBE), "the probe is not registered before the cell")
        register_prefill_override(PROBE, @@prefill_declines)
        register_prefill_segments_override(PROBE, @@probe_segs)
        register_prefill_override_split_span(PROBE)
        register_prefill_override_mrope_tables(PROBE)
        register_prefill_override_ds_adds(PROBE)
        register_embed_dev_gates(PROBE, @@gather_on_device, @@gather_on_device)
        t |> success(select_prefill_override(PROBE), "the probe selects")
        t |> success(active_prefill_serves_segments() && active_prefill_splits_span() && active_prefill_serves_mrope()
            && active_prefill_serves_ds(), "the probe's four seats are armed")
        t |> success(has_embed_dev_prefill_gate(PROBE), "the probe's gather gate is registered under its name")
        unregister_prefill_override(PROBE)
        t |> success(!has_prefill_override(PROBE), "the probe is gone from the registry")
        t |> success(!has_embed_dev_prefill_gate(PROBE), "and so is its gather gate")
        t |> equal(active_prefill_override(), "", "an active override unregistered is deselected")
        t |> success(!select_prefill_override(PROBE), "an unregistered name no longer selects")
        register_prefill_override(PROBE, @@prefill_declines)
        register_prefill_override(PROBE_OTHER, @@prefill_declines)
        select_prefill_override(PROBE_OTHER)
        unregister_prefill_override(PROBE)
        t |> equal(active_prefill_override(), PROBE_OTHER, "an inactive override unregistered leaves the active one selected")
        select_prefill_override(found)
        unregister_prefill_override(PROBE_OTHER)
        register_prefill_override(PROBE, @@prefill_declines)
        select_prefill_override(PROBE)
        t |> success(!prefill_seats_armed(), "the seats went with the override: the name re-registered bare claims none")
        register_prefill_override_split_span(PROBE)
        t |> success(prefill_seats_armed(), "the control: a seat registered under the name arms with it")
        select_prefill_override(found)
        unregister_prefill_override(PROBE)
        t |> equal(active_prefill_override(), found, "the selection found is put back")
        t |> success(!has_prefill_override(PROBE), "the probe is unregistered after the cell")
    }
}

[test(description = "Each Metal driver knob getter (decode fuse, prefill last row, decode concurrent rail, which reads any negative as the env default, batch split-chain pin, decode knockout, gemma trace, gemma carry pre-norm) reads back what its setter set and the value found restores, and the carry choice leaves the decode carry alone with no drafter attached")]
def test_metal_knob_getters(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> run("get_metal_decode_fuse reads the rail set_metal_decode_fuse set") @(t : T?) {
            let found = get_metal_decode_fuse()
            for (v in fixed_array(1, 0, -1)) {
                set_metal_decode_fuse(v)
                t |> equal(get_metal_decode_fuse(), v, "the fuse rail reads {v}")
            }
            set_metal_decode_fuse(found)
            t |> equal(get_metal_decode_fuse(), found, "the rail found is put back")
        }
        t |> run("get_metal_prefill_lastrow reads the tail set_metal_prefill_lastrow set") @(t : T?) {
            let found = get_metal_prefill_lastrow()
            for (v in fixed_array(!found, found)) {
                set_metal_prefill_lastrow(v)
                t |> equal(get_metal_prefill_lastrow(), v, "the last-row tail reads {v}")
            }
            set_metal_prefill_lastrow(found)
            t |> equal(get_metal_prefill_lastrow(), found, "the tail found is put back")
        }
        t |> run("get_metal_decode_concurrent reads the rail set_metal_decode_concurrent set, any negative as the env default") @(t : T?) {
            let found = get_metal_decode_concurrent()
            for (v in fixed_array(1, 0, -1)) {
                set_metal_decode_concurrent(v)
                t |> equal(get_metal_decode_concurrent(), v, "the concurrent rail reads {v}")
            }
            set_metal_decode_concurrent(-7)
            t |> equal(get_metal_decode_concurrent(), -1, "any negative reads the env default, -1")
            set_metal_decode_concurrent(found)
            t |> equal(get_metal_decode_concurrent(), found, "the rail found is put back")
        }
        t |> run("get_metal_batch_addrms_unfused reads the split-chain pin set_metal_batch_addrms_unfused set") @(t : T?) {
            let found = get_metal_batch_addrms_unfused()
            for (v in fixed_array(!found, found)) {
                set_metal_batch_addrms_unfused(v)
                t |> equal(get_metal_batch_addrms_unfused(), v, "the split-chain pin reads {v}")
            }
            set_metal_batch_addrms_unfused(found)
            t |> equal(get_metal_batch_addrms_unfused(), found, "the pin found is put back")
        }
        t |> run("get_metal_decode_skip reads the knockout set_metal_decode_skip armed") @(t : T?) {
            let found = get_metal_decode_skip()
            for (v in fixed_array("attn", "")) {
                set_metal_decode_skip(v)
                t |> equal(get_metal_decode_skip(), v, "the knockout reads '{v}'")
            }
            set_metal_decode_skip(found)
            t |> equal(get_metal_decode_skip(), found, "the knockout found is put back")
        }
        t |> run("gemma_trace and gemma_carry_pre_norm read the drafter levers their setters set") @(t : T?) {
            let trace = gemma_trace()
            let pre = gemma_carry_pre_norm()
            let carry = metal_mtp_carry_pre()
            set_gemma_trace(!trace)
            t |> equal(gemma_trace(), !trace, "the trace lever reads what was set")
            set_gemma_trace(trace)
            t |> equal(gemma_trace(), trace, "the trace lever found is put back")
            set_gemma_carry_pre_norm(!pre)
            t |> equal(gemma_carry_pre_norm(), !pre, "the h reading reads what was set")
            t |> equal(metal_mtp_carry_pre(), carry, "with no drafter attached the decode's carry is left alone - the choice applies at the attach")
            set_gemma_carry_pre_norm(pre)
            t |> equal(gemma_carry_pre_norm(), pre, "the h reading found is put back")
        }
    } else {
        t |> skip("das_metal is not built on this platform; the Metal drivers' knobs are not compiled")
    }
}

[test(description = "Each Metal form seat getter (prefill half-X, prefill tall stamps, legacy-GEMM pin, dflash soft pick) reads back what its setter set and the value found restores")]
def test_metal_form_seat_getters(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> run("get_metal_prefill_half_x reads the half-X seat set_metal_prefill_half_x set") @(t : T?) {
            let found = get_metal_prefill_half_x()
            for (v in fixed_array(!found, found)) {
                set_metal_prefill_half_x(v)
                t |> equal(get_metal_prefill_half_x(), v, "the half-X seat reads {v}")
            }
            set_metal_prefill_half_x(found)
            t |> equal(get_metal_prefill_half_x(), found, "the half-X seat found is put back")
        }
        t |> run("get_metal_prefill_tall reads the tall-stamp seat set_metal_prefill_tall set") @(t : T?) {
            let found = get_metal_prefill_tall()
            for (v in fixed_array(!found, found)) {
                set_metal_prefill_tall(v)
                t |> equal(get_metal_prefill_tall(), v, "the tall-stamp seat reads {v}")
            }
            set_metal_prefill_tall(found)
            t |> equal(get_metal_prefill_tall(), found, "the tall-stamp seat found is put back")
        }
        t |> run("get_metal_prefill_mulmm_legacy reads the legacy-GEMM pin set_metal_prefill_mulmm_legacy set") @(t : T?) {
            let found = get_metal_prefill_mulmm_legacy()
            for (v in fixed_array(!found, found)) {
                set_metal_prefill_mulmm_legacy(v)
                t |> equal(get_metal_prefill_mulmm_legacy(), v, "the legacy-GEMM pin reads {v}")
            }
            set_metal_prefill_mulmm_legacy(found)
            t |> equal(get_metal_prefill_mulmm_legacy(), found, "the legacy-GEMM pin found is put back")
        }
        t |> run("get_metal_dflash_soft_pick reads the soft pick knob set_metal_dflash_soft_pick set") @(t : T?) {
            let found = get_metal_dflash_soft_pick()
            for (v in fixed_array(!found, found)) {
                set_metal_dflash_soft_pick(v)
                t |> equal(get_metal_dflash_soft_pick(), v, "the soft pick knob reads {v}")
            }
            set_metal_dflash_soft_pick(found)
            t |> equal(get_metal_dflash_soft_pick(), found, "the soft pick knob found is put back")
        }
    } else {
        t |> skip("das_metal is not built on this platform; the Metal drivers' knobs are not compiled")
    }
}

[test(description = "`get_span_fuse` reads back the span fuse `set_span_fuse` set, and the value found restores")]
def test_span_fuse_getter(t : T?) {
    t |> run("get_span_fuse reads the span fuse set_span_fuse set") @(t : T?) {
        let found = get_span_fuse()
        for (v in fixed_array(!found, found)) {
            set_span_fuse(v)
            t |> equal(get_span_fuse(), v, "the span fuse reads {v}")
        }
        set_span_fuse(found)
        t |> equal(get_span_fuse(), found, "the span fuse found is put back")
    }
}

//! whether `buf` holds bytes and every one is `v`
def private bytes_all(buf : array<uint8>; v : uint8) : bool => !empty(buf) && all(buf, $(b) => b == v)

[test(description = "A session's K/V buffers start as `set_kv_init` asks: the unfilled start sizes them and writes no byte, zero and poison write every byte (0, and 0xFF - a NaN row through the f32 and the q8_0 codec), a paged pool's groups start the same way as they grow, a fill past its chunk covers its range and nothing beside it, `kv_init_of` reads each start's spelling and anything else as unfilled, and the pin restores as found")]
def test_kv_start(t : T?) {
    t |> run("unfilled, zero and poison starts of a flat session's slabs and a paged pool's groups") @(t : T?) {
        let c = Config(dim = 256l, hidden_dim = 32l, n_layers = 2l, n_heads = 4l, n_kv_heads = 2l, vocab_size = 8l, seq_len = 16l,
            head_size = 64l, kv_dim = 128l, shared_weights = true, rope_freq_base = 10000.0)
        let pin = kv_init_pin()
        set_kv_init(KvInit.unfilled)
        let b0 = kv_bytes_started()
        var u <- make_run_state(c)
        let nk = long_length(u.key_cache)
        let nv = long_length(u.value_cache)
        t |> success(nk > 0l && nv > 0l, "unfilled: the slabs are sized ({nk} K bytes, {nv} V bytes)")
        t |> equal(kv_bytes_started(), b0, "unfilled: no byte of them is written")
        delete u
        set_kv_init(KvInit.zero)
        t |> equal(kv_init(), KvInit.zero, "the pin decides the start")
        var z <- make_run_state(c)
        t |> success(bytes_all(z.key_cache, 0u8) && bytes_all(z.value_cache, 0u8), "zero: every byte 0")
        t |> equal(kv_bytes_started(), b0 + nk + nv, "zero: every byte of both slabs is written")
        delete z
        set_kv_init(KvInit.poison)
        var p <- make_run_state(c)
        t |> success(bytes_all(p.key_cache, 0xFFu8) && bytes_all(p.value_cache, 0xFFu8), "poison: every byte 0xFF")
        t |> success(!bytes_all(p.key_cache, 0u8), "the zero check tells a poisoned slab apart")
        t |> equal(long_length(p.key_cache), nk, "poison: the K slab's size")
        unsafe {
            let d = addr<float const?>(p.key_cache[0])
            t |> success(d[0] != d[0] && d[c.kv_dim - 1l] != d[c.kv_dim - 1l], "poison: an f32 row reads NaN")
        }
        delete p
        var q <- make_run_state(c, KVDtype.q8_0, KVDtype.q8_0)
        var row : array<float>
        row |> resize(c.kv_dim)
        unsafe {
            cvt_q8kv_to_f32(addr(row[0]), addr<uint8 const?>(q.value_cache[0]), c.kv_dim)
        }
        var nan_n = 0l
        for (x in row) {
            nan_n += x != x ? 1l : 0l
        }
        t |> equal(nan_n, c.kv_dim, "poison: a q8_0 row reads NaN at every element")
        delete row
        delete q
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        let g0 = kv_pool_alloc_group(pool)
        t |> success(g0 >= 0 && bytes_all(pool.kblobs[0], 0xFFu8) && bytes_all(pool.vblobs[0], 0xFFu8), "poison: a paged pool's first groups start 0xFF as the pool grows")
        set_kv_init(KvInit.unfilled)
        let grown = long_length(pool.kblobs[0])
        for (_g in range(8)) {
            kv_pool_alloc_group(pool)
        }
        t |> success(long_length(pool.kblobs[0]) > grown, "the pool grew past its first groups")
        var first_all = true
        for (i in range64(grown)) {
            first_all &&= pool.kblobs[0][i] == 0xFFu8
        }
        t |> success(first_all, "... and growing it rewrote no byte of the groups it had")
        delete pool
        set_kv_init(KvInit.poison)
        var buf <- [for (_i in range(100)); 0x11u8]
        kv_bytes_start(buf, 10l, 90l, 7l)
        var inside = 0
        var outside = 0
        for (b, i in buf, count()) {
            inside += i >= 10 && i < 90 && b == 0xFFu8 ? 1 : 0
            outside += (i < 10 || i >= 90) && b == 0x11u8 ? 1 : 0
        }
        t |> equal(inside, 80, "a fill of 80 bytes in chunks of 7 covers its whole range")
        t |> equal(outside, 20, "... and no byte beside it")
        delete buf
        t |> success(kv_init_of("zero") == KvInit.zero && kv_init_of("poison") == KvInit.poison && kv_init_of("unfilled") == KvInit.unfilled, "the knob's spellings are the starts' names")
        t |> success(kv_init_of("") == KvInit.unfilled && kv_init_of("zeros") == KvInit.unfilled, "unset, and a spelling that names no start, read as unfilled")
        restore_kv_init(pin)
        let back = kv_init_pin()
        t |> success(back.pinned == pin.pinned && back.value == pin.value, "the pin is back as found")
    }
}

enum private ProbeStart {
    cold
    warm
    hot
}

var private g_probe_knob = true
var private g_probe_reads = 0   //! the times `probe_start_now`'s own body ran: a pinned lever answers without it

[lever]
def private probe_flag() : bool => g_probe_knob

[lever(name = probe_start)]
def private probe_start_now() : ProbeStart {
    g_probe_reads++
    return ProbeStart.warm
}

[test(description = "A `[lever]` getter answers its own body until `set_X` pins a value, `reset_X` lifts the pin, `X_pin` / `restore_X` carry a pinned and an unpinned state back exactly, `with_X` pins for its block alone and nests, and `name =` names the generated functions apart from the getter")]
def test_lever_macro(t : T?) {
    t |> run("an unpinned lever reads its knob, a pinned one the pin; reset, restore and with put the state back") @(t : T?) {
        t |> success(probe_flag() && !probe_flag_pin().pinned, "unpinned: the getter's own body answers")
        g_probe_knob = false
        t |> success(!probe_flag(), "... and follows the knob")
        set_probe_flag(true)
        t |> success(probe_flag() && probe_flag_pin().pinned && probe_flag_pin().value, "set pins the value over the knob")
        let pinned = probe_flag_pin()
        reset_probe_flag()
        t |> success(!probe_flag() && !probe_flag_pin().pinned, "reset lifts the pin: the knob decides again")
        let lifted = probe_flag_pin()
        restore_probe_flag(pinned)
        t |> success(probe_flag() && probe_flag_pin().pinned, "restore brings a pinned state back")
        restore_probe_flag(lifted)
        t |> success(!probe_flag() && !probe_flag_pin().pinned, "... and an unpinned one")
        var seen = 0
        with_probe_flag(true) {
            seen += probe_flag() ? 1 : 0
            with_probe_flag(false) {
                seen += probe_flag() ? 0 : 10
            }
            seen += probe_flag() && probe_flag_pin().pinned ? 100 : 0
        }
        t |> equal(seen, 111, "with pins for its block, a nested with for its own, the outer pin back between them")
        t |> success(!probe_flag() && !probe_flag_pin().pinned, "... and the state it found after it")
        g_probe_knob = true
    }
    t |> run("a block that panics leaves with's pin put back, and the panic reaches the caller") @(t : T?) {
        set_probe_flag(false)
        var caught = ""
        try {
            with_probe_flag(true) {
                panic("lever probe panic")
            }
        } recover {
            caught = this_context().last_exception
        }
        t |> success(find(caught, "lever probe panic") >= 0, "the block's panic is re-raised: '{caught}'")
        let back = probe_flag_pin()
        t |> success(back.pinned && !back.value, "the pin found (false) is back after the panic")
        reset_probe_flag()
    }
    t |> run("a lever over an enum, named apart from its getter") @(t : T?) {
        let r0 = g_probe_reads
        t |> equal(probe_start_now(), ProbeStart.warm, "unpinned: the body's value")
        t |> equal(g_probe_reads, r0 + 1, "... read through the body")
        set_probe_start(ProbeStart.hot)
        t |> equal(probe_start_now(), ProbeStart.hot, "pinned: the pin's value")
        t |> equal(g_probe_reads, r0 + 1, "... with the body not run")
        with_probe_start(ProbeStart.cold) {
            t |> equal(probe_start_now(), ProbeStart.cold, "with pins its own value")
        }
        t |> success(probe_start_pin().pinned && probe_start_pin().value == ProbeStart.hot, "... and puts the pin it found back")
        reset_probe_start()
        t |> success(!probe_start_pin().pinned && probe_start_pin().value == ProbeStart.cold, "reset leaves the type's default behind an unpinned lever")
    }
}

typedef BoolPin = tuple<pinned : bool; value : bool>

//! a bool lever of the engine through its five functions: the value against the knob pinned and read, the reset, `with` for a block,
//! and the pin found put back
def private bool_lever_walk(t : T?; name : string; get : function<() : bool>; set : function<(v : bool) : void>;
                            reset : function<() : void>; pin : function<() : BoolPin>; restore : function<(p : BoolPin) : void>;
                            wth : function<(v : bool; blk : block) : void>) {
    let found = invoke(pin)
    invoke(reset)
    let knob = invoke(get)
    t |> success(!invoke(pin).pinned, "{name}: reset leaves no pin, and the getter reads the knob ({knob})")
    invoke(set, !knob)
    t |> success(invoke(get) == !knob && invoke(pin).pinned, "{name}: set pins the value against the knob")
    var inside = false
    invoke(wth, knob) {
        inside = invoke(get) == knob
    }
    t |> success(inside && invoke(get) == !knob, "{name}: with pins for its block and puts the pin back")
    invoke(restore, found)
    let back = invoke(pin)
    t |> success(back.pinned == found.pinned && (!found.pinned || back.value == found.value), "{name}: the pin is back as found")
}

[test(description = "Each of the engine's levers - source_release, image_save, lane_read, cpu_prefill, and the enum levers kv_init and gpu_kv_want - reads its knob unpinned, the pinned value once set, `with_`'s value inside its block alone, and comes back as found through `_pin` / `restore_`, and `allow_cpu_prefill` writes the cpu_prefill lever")]
def test_engine_levers(t : T?) {
    t |> run("the four bool levers") @(t : T?) {
        bool_lever_walk(t, "source_release", @@source_release, @@set_source_release, @@reset_source_release, @@source_release_pin, @@restore_source_release, @@with_source_release)
        bool_lever_walk(t, "image_save", @@image_save_enabled, @@set_image_save, @@reset_image_save, @@image_save_pin, @@restore_image_save, @@with_image_save)
        bool_lever_walk(t, "lane_read", @@lane_read, @@set_lane_read, @@reset_lane_read, @@lane_read_pin, @@restore_lane_read, @@with_lane_read)
        bool_lever_walk(t, "cpu_prefill", @@cpu_prefill_allowed, @@set_cpu_prefill, @@reset_cpu_prefill, @@cpu_prefill_pin, @@restore_cpu_prefill, @@with_cpu_prefill)
    }
    t |> run("allow_cpu_prefill writes the cpu_prefill lever its getter reads") @(t : T?) {
        let found = cpu_prefill_pin()
        reset_cpu_prefill()
        t |> equal(cpu_prefill_allowed(), g_env_engine.cpu_prefill, "unpinned, the getter reads DASLLAMA_CPU_PREFILL")
        for (v in fixed_array(false, true)) {
            allow_cpu_prefill(v)
            t |> success(cpu_prefill_allowed() == v && cpu_prefill_pin().pinned, "allow_cpu_prefill({v}) reads back pinned")
        }
        restore_cpu_prefill(found)
        let back = cpu_prefill_pin()
        t |> success(back.pinned == found.pinned && back.value == found.value, "the declaration found is put back")
    }
    t |> run("the two enum levers") @(t : T?) {
        let start = kv_init_pin()
        with_kv_init(KvInit.zero) {
            t |> equal(kv_init(), KvInit.zero, "kv_init: with pins the start for its block")
        }
        let start_back = kv_init_pin()
        t |> success(start_back.pinned == start.pinned && start_back.value == start.value, "kv_init: ... and puts the pin back")
        let want = gpu_kv_want_pin()
        set_gpu_kv_want(KVDtype.tq4)
        t |> success(gpu_kv_want_pin().pinned && gpu_kv_want() == KVDtype.tq4, "gpu_kv_want: set pins the codec")
        with_gpu_kv_want(KVDtype.q8_0) {
            t |> equal(gpu_kv_want(), KVDtype.q8_0, "gpu_kv_want: with pins the codec for its block")
        }
        t |> equal(gpu_kv_want(), KVDtype.tq4, "gpu_kv_want: ... and puts the pin back")
        reset_gpu_kv_want()
        t |> success(!gpu_kv_want_pin().pinned && gpu_kv_want() == KVDtype.f16, "gpu_kv_want: unpinned, the getter's own f16")
        restore_gpu_kv_want(want)
        t |> equal(gpu_kv_want_pin().pinned, want.pinned, "gpu_kv_want: the pin is back as found")
    }
}
