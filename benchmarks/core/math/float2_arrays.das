options gen2
options persistent_heap

require dastest/testing_boost
require math

//! float2 workloads over hot arrays: shapes where a packed two-lane
//! operation is the natural code, beside one where each step waits on
//! the step before it. Inputs are not constants and every loop feeds
//! a global, so nothing folds away. One operation is one pass over
//! the array: a per-element time is under the timer's last digit.

let N = 1024
let STEPS = 16
//! CHAINS chains of STEPS steps: a pass as long as one over N
let CHAINS = N / STEPS

var g_sink = 0.0
var g_scale = 1.25
var g_dt = 0.016
var g_blend = 0.375
var g_cos = 0.8
var g_sin = 0.6
var g_stiffness = 3.0

struct Particle2 {
    pos : float2
    vel : float2
}

def make_points(seed_from : uint; lo, hi : float; count : int = N) : array<float2> {
    var points : array<float2>
    points |> resize(count)
    var seed = seed_from
    for (p in points) {
        seed = seed * 1664525u + 1013904223u
        let x = float(seed >> 8u) / float(1 << 24)
        seed = seed * 1664525u + 1013904223u
        let y = float(seed >> 8u) / float(1 << 24)
        p = float2(lo + x * (hi - lo), lo + y * (hi - lo))
    }
    return <- points
}

def keep(points : array<float2>) {
    g_sink += points[0].x + points[N - 1].y
}

[benchmark]
def float2_element_wise(b : B?) {
    let a <- make_points(12345u, -2.0, 2.0)
    let c <- make_points(54321u, 1.0, 3.0)
    var r : array<float2>
    r |> resize(N)
    b |> run("add/{N}") {
        for (ri, ai, ci in r, a, c) {
            ri = ai + ci
        }
        keep(r)
    }
    b |> run("mul/{N}") {
        for (ri, ai, ci in r, a, c) {
            ri = ai * ci
        }
        keep(r)
    }
    b |> run("div/{N}") {
        for (ri, ai, ci in r, a, c) {
            ri = ai / ci
        }
        keep(r)
    }
    b |> run("scale_add/{N}") {
        for (ri, ai, ci in r, a, c) {
            ri = ai * g_scale + ci
        }
        keep(r)
    }
    b |> run("lerp/{N}") {
        for (ri, ai, ci in r, a, c) {
            ri = ai + (ci - ai) * g_blend
        }
        keep(r)
    }
    b |> run("rotate/{N}") {
        for (ri, ai in r, a) {
            ri = float2(ai.x * g_cos - ai.y * g_sin, ai.x * g_sin + ai.y * g_cos)
        }
        keep(r)
    }
}

[benchmark]
def float2_in_place(b : B?) {
    var pos <- make_points(777u, -2.0, 2.0)
    let vel <- make_points(999u, -1.0, 1.0)
    b |> run("integrate/{N}") {
        for (p, v in pos, vel) {
            p += v * g_dt
        }
        keep(pos)
    }
    var particles : array<Particle2>
    particles |> resize(N)
    for (particle, p, v in particles, pos, vel) {
        particle.pos = p
        particle.vel = v
    }
    b |> run("integrate_struct/{N}") {
        for (particle in particles) {
            particle.pos += particle.vel * g_dt
        }
        g_sink += particles[0].pos.x + particles[N - 1].pos.y
    }
}

[benchmark]
def float2_reduce(b : B?) {
    let a <- make_points(12345u, -2.0, 2.0)
    let c <- make_points(54321u, 1.0, 3.0)
    b |> run("dot_sum/{N}") {
        var acc = 0.0
        for (ai, ci in a, c) {
            acc += dot(ai, ci)
        }
        g_sink += acc
    }
    b |> run("length_sum/{N}") {
        var acc = 0.0
        for (ai in a) {
            acc += length(ai)
        }
        g_sink += acc
    }
    b |> run("length_sq_sum/{N}") {
        var acc = 0.0
        for (ai in a) {
            acc += length_sq(ai)
        }
        g_sink += acc
    }
    b |> run("sum/{N}") {
        var acc = float2(0.0, 0.0)
        for (ai in a) {
            acc += ai
        }
        g_sink += acc.x + acc.y
    }
}

[benchmark]
def float2_dependent_chain(b : B?) {
    let c <- make_points(4242u, -0.7, 0.7, CHAINS)
    b |> run("square_add/{CHAINS}x{STEPS}") {
        var acc = 0.0
        for (ci in c) {
            var z = ci
            for (_step in range(STEPS)) {
                z = float2(z.x * z.x - z.y * z.y, z.x * z.y + z.y * z.x) + ci
            }
            acc += length(z)
        }
        g_sink += acc
    }
    b |> run("rotate/{CHAINS}x{STEPS}") {
        var acc = 0.0
        for (ci in c) {
            var z = ci
            for (_step in range(STEPS)) {
                z = float2(z.x * g_cos - z.y * g_sin, z.x * g_sin + z.y * g_cos)
            }
            acc += z.x + z.y
        }
        g_sink += acc
    }
    b |> run("spring/{CHAINS}x{STEPS}") {
        var acc = 0.0
        for (ci in c) {
            var p = ci
            var v = float2(0.0, 0.0)
            for (_step in range(STEPS)) {
                v -= p * (g_stiffness * g_dt)
                p += v * g_dt
            }
            acc += p.x + p.y
        }
        g_sink += acc
    }
}
