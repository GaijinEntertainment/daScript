options gen2
options indenting = 4
options _dasllama_internal = true

module _metal_race_fixture shared public

//! The raw-MSL Metal races' shared scaffold: a chain of sites in one timed command buffer, its per-site mean and cv over
//! rounds, the read-bandwidth reference over one plane, and a device output read back and held to a reference.
//! A figure drops the caller's `RaceClock.burn` warmup chains and is computed over the `rounds` timed after them.

require math
require daslib/f16_cvt
require metal/das_metal_boost
require dasllama/dasllama_metal_common   // race_uniform_u32
require _race_fixture   // held: the largest difference and its magnitude bound
require ../../../utils/serverbench/_row_stats.das   // spread_of: the mean and cv of the timed chains

//! a timed figure's shape: `rounds` chains timed after `burn` untimed ones
struct RaceClock {
    sites : int
    rounds : int
    burn : int
}

//! the GPU ms of one command buffer encoding `step(i)` for `ch` sites, a barrier after each; -1 where it failed
def chain_ms(queue : MetalCommandQueue?; ch : int; step : block<(enc : MetalComputeEncoder?; i : int) : void>) : double {
    var err = ""
    var gpu = 0.0lf
    let ok = with_compute_encoder_timed(queue, err, gpu) $(enc) {
        for (i in range(ch)) {
            invoke(step, enc, i)
            metal_memory_barrier(enc)
        }
    }
    if (!ok) {
        print("chain: {err}\n")
    }
    return ok ? gpu : -1.0lf
}

typedef SiteTime = tuple<us : double; cv : double; ok : bool>

//! us a site: the mean of the clock's timed chains after its burn, and the chains' cv in percent; not `ok` (no figure)
//! where a timed chain failed
def site_us(queue : MetalCommandQueue?; clk : RaceClock; step : block<(enc : MetalComputeEncoder?; i : int) : void>) : SiteTime {
    for (_w in range(clk.burn)) {
        chain_ms(queue, clk.sites, step)
    }
    var ms <- [for (_r in range(clk.rounds)); chain_ms(queue, clk.sites, step)]
    for (m in ms) {
        return (us = 0.0lf, cv = 0.0lf, ok = false) if (m < 0.0lf)
    }
    var t <- [for (m in ms); float(m * 1000.0lf / double(clk.sites))]
    let s = spread_of(t)
    return (us = double(s.mean), cv = double(s.cv), ok = true)
}

//! the report row of `name` whose timed chains failed: a refusal, no figure
def refused_row(name : string) {
    print("{name}\trefused: a timed chain failed\n")
}

//! the read-bandwidth reference: `bw_read` of `src` over one `stride`-byte plane of `plane` a site, site i reading copy i % `copies`
def bw_read_us(dev : MetalDevice?; queue : MetalCommandQueue?; clk : RaceClock; src : string; plane : MetalBuffer?; stride : uint64; copies : int;
               out : MetalBuffer?; threadgroups : uint) : SiteTime {
    var err = ""
    var pbw = pso_from_source(dev, src, "bw_read", true, err)
    var bn4 = race_uniform_u32(dev, uint(stride / 16ul))
    return site_us(queue, clk) $(enc; i) {
        metal_set_pipeline(enc, pbw)
        metal_set_buffer(enc, plane, uint64(i % copies) * stride, 2)
        metal_set_buffer(enc, out, 0ul, 4)
        metal_set_buffer(enc, bn4, 0ul, 6)
        metal_dispatch_threadgroups(enc, uint3(threadgroups, 1u, 1u), uint3(256u, 1u, 1u))
    }
}

//! the largest difference of `by`'s first floats from `want`, over want's largest magnitude
def rel_of(want : array<float>; by : MetalBuffer?) : float {
    let h = held(buf_download(by, length(want), type<float>), want, 1.0)
    return h.diff / max(h.bound, 1e-30)
}

//! each arm's us a site over its timed rounds: the arms in turn, a round of each and then the next, the first `clk.burn`
//! rounds of each dropped; a round whose chain failed is -1
def rounds_in_turn(queue : MetalCommandQueue?; clk : RaceClock; narms : int; step : block<(enc : MetalComputeEncoder?; arm, i : int) : void>) : array<array<double>> {
    var us : array<array<double>>
    us |> resize(narms)
    for (round in range(clk.burn + clk.rounds)) {
        for (arm in range(narms)) {
            let ms = chain_ms(queue, clk.sites) $(enc; i) {
                invoke(step, enc, arm, i)
            }
            if (round >= clk.burn) {
                us[arm] |> push(ms < 0.0lf ? -1.0lf : ms * 1000.0lf / double(clk.sites))
            }
        }
    }
    return <- us
}

//! `n` halves off a fixed generator, each a multiple of 1/64 in [-amp, amp)
def race_halves(n : int64; seed : uint; amp : float) : array<uint16> {
    var a : array<uint16>
    a |> reserve(n)
    a |> resize(n)
    var s = seed
    for (i in range64(n)) {
        s = s * 1664525u + 1013904223u
        let u = float((s >> 12u) & 1023u) / 512.0 - 1.0
        a[i] = uint16(f32_to_f16(floor(u * amp * 64.0) / 64.0))
    }
    return <- a
}

//! a shared buffer's contents as floats, read in place
def floats_of(b : MetalBuffer?) : float const? => unsafe(reinterpret<float const?>(metal_buffer_contents(b)))

//! the largest relative difference of `a` from `want` over `n` floats, under a floor of 1e-3
def ptr_maxrel(a, want : float const?; n : int64) : float {
    var m = 0.0
    for (i in range64(n)) {
        let w = unsafe(want[i])
        m = max(m, abs(unsafe(a[i]) - w) / max(abs(w), 1e-3))
    }
    return m
}

//! the largest difference of `a` from `want` over `n` floats, over `want`'s largest magnitude - a row that cancels toward zero
//! weighs as little as it reads
def ptr_peak_rel(a, want : float const?; n : int64) : float {
    var diff = 0.0
    var peak = 0.0
    for (i in range64(n)) {
        let w = unsafe(want[i])
        diff = max(diff, abs(unsafe(a[i]) - w))
        peak = max(peak, abs(w))
    }
    return diff / max(peak, 1e-30)
}

//! an arm's time, its ratio to the baseline's, and WRONG with the difference past `bar`
def race_cell(ms, base_ms : double; rel, bar : float) : string {
    let bad = rel <= bar ? "" : " WRONG {rel}"
    return "{fmt(":.3f", ms)} ({fmt(":.2f", ms / base_ms)}{bad})"
}

//! a pipeline built from `src`, its error printed where it does not build
def race_pso(dev : MetalDevice?; src, entry : string; fm : bool) : MetalComputePipeline? {
    var err = ""
    var p = pipeline_from_source(dev, src, entry, fm, err)
    if (p == null) {
        print("pso {entry}: {err}\n")
    }
    return p
}

//! the command-line argument after `key`, "0" where none follows it
def find_value_after(args : array<string>; key : string) : string {
    for (i in range(length(args) - 1)) {
        return args[i + 1] if (args[i] == key)
    }
    return "0"
}

let private ATTN_SLAB_SCORES = 0x100000000ul   //! the scores a slab holds at the most past one step of rows: 8 GiB of halves
let private ATTN_SLAB_STEP = 256l   //! a piece's rows keep every attention stamp's row tile whole

//! the query rows of `n_heads` heads over `nk64` keys one score slab holds, in whole steps, one step at the least: the staged
//! trio's pieces, the races' reference form
def attn_slab_rows(n_heads, nk64 : int64) : int64
    => max((int64(ATTN_SLAB_SCORES) / (n_heads * nk64) / ATTN_SLAB_STEP) * ATTN_SLAB_STEP, ATTN_SLAB_STEP)

//! the fastest of a race's rounds in microseconds, -1 where any round failed
def best_us(rounds : array<double>) : double {
    var best = -1.0lf
    for (r in rounds) {
        return -1.0lf if (r < 0.0lf)
        best = best < 0.0lf ? r : min(best, r)
    }
    return best
}
