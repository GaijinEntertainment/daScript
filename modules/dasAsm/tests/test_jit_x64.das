options gen2
options remove_unused_symbols = false // the tests look functions up by name
options indenting = 4
options rtti

require dastest/testing_boost public
require asm/asm_x64
require asm/jit_x64
require daslib/ast_boost
require daslib/rtti
require jit
require math
require strings
require daslib/apply
require daslib/fio
require dasbind
require _jit_x64_common
require UnitTest

var g_n = 27
var g_loop = 6511134
var g_primes = 2000
var g_zero = 0
var g_a64 = 123456789012l
var g_b64 = -9876543l
var g_au = 4000000000u
var g_bu = 7u
var g_flag = true
var g_fa = 3.25
var g_fb = -1.5
var g_dc = 0.125lf
var g_nan = 0.
var g_va = float2(1.5, -2.25)
var g_vb = float2(0.75, 3.)
var g_side = 64
var g_v3a = float3(1.5, -2.25, 0.5)
var g_v3b = float3(0.75, 3., -4.5)

[export, sideeffects]
def fibR(n : int) : int {
    if (n < 2) return n
    return fibR(n - 1) + fibR(n - 2)
}

[export, sideeffects]
def ends_in_a_call(n : int) : int => fibR(n)

[export, sideeffects]
def fibI(n : int) : int {
    var last = 1
    var cur = 0
    for (_i in range(n)) {
        let tmp = cur
        cur += last
        last = tmp
    }
    return cur
}

[export, sideeffects]
def isprime(n : int) : bool {
    for (i in range(2, n)) {
        if (n % i == 0) {
            return false
        }
    }
    return true
}

[export, sideeffects]
def primes(n : int) : int {
    var count = 0
    for (i in range(2, n + 1)) {
        if (isprime(i)) {
            ++count
        }
    }
    return count
}

[export, sideeffects]
def odd_below(n, stop : int) : int {
    var count = 0
    var last = 0
    for (i in range(n)) {
        if (i == stop) break
        if ((i & 1) == 0) continue
        last = count ++
    }
    return count * 1000 + last
}

[export, sideeffects]
def int_rem(a, b : int) : int => a % b

[export, sideeffects]
def mix64(a, b : int64) : int64 => (a * b - a / b) ^ (a % b) | 5l

[export, sideeffects]
def mixu(a, b : uint) : uint => a / b + a % b * 3u - ~b

[export, sideeffects]
def negate(a : int) : int {
    var x = -a
    x --
    return x
}

[export, sideeffects]
def flip(a : bool) : bool {
    let b = !a
    return b
}

[export, sideeffects]
def fmix(a, b : float; c : double) : double {
    var x = a * b - a / b
    x *= 2.
    x -= b
    if (x != a && -x <= b) {
        x = sqrt(x * x + 1.)
    }
    return double(x) + c * double(int(a)) - double(rcp_est(b))
}

[export, sideeffects]
def fsum(n : int) : float {
    var sum = 0.
    var i = 0
    while (i < n) {
        sum += rcp_est(float(i + 1)) / float(n)
        i ++
    }
    return sum
}

[export, sideeffects]
def fhalf(a : float) : float => a * 0.5

[export, sideeffects]
def fcalls(a, b : float) : float => fhalf(a) + fhalf(b) * fhalf(a + b)

[export, sideeffects]
def classify(a, b : float; c, d : int) : int {
    var res = 0
    if (a < b || c > d) {
        res++
    }
    if (a == b && c != d) {
        res += 10
    }
    if ((a > b || a != b) && (c == d || b >= a)) {
        res += 100
    }
    let both = a <= b && c <= d
    let either = a != b || c == d
    let same = a == b
    return res + (both ? 1000 : 0) + (either ? 10000 : 0) + (same ? 100000 : 0)
}

[export, sideeffects]
def mandel_level(c : float2) : int {
    var l = 0
    var z = c
    while (length(z) < 2.0 && l < 255) {
        z = float2(z.x * z.x - z.y * z.y, z.x * z.y + z.y * z.x) + c
        l ++
    }
    return l - 1
}

[export, sideeffects]
def mandel(n : int) : int {
    let xmin = -2.0
    let ymin = -2.0
    let dx = 4.0 / float(n)
    let dy = 4.0 / float(n)
    var total = 0
    var xy = float2(xmin, ymin)
    for (_i in range(n)) {
        xy.y = ymin
        for (_j in range(64)) {
            total += mandel_level(xy)
            xy.y += dy
        }
        xy.x += dx
    }
    return total
}

[export, sideeffects]
def v2mix(a, b : float2) : float {
    var c = a * b - a / b
    c += b
    let d = float2(c.y, c.x) - float2(0.5, 0.25)
    return length(d + a) + d.x * (a + b).y
}

[export, sideeffects]
def exp_loop(n : int) : float {
    var sum = 0.
    for (i in range(n)) {
        sum += exp(rcp_est(float(i + 1)))
    }
    return sum
}

[export, sideeffects]
def c_calls(a, b : float; d : double; k : uint; v : float2) : double {
    let h = uint32_hash(k) + clz(k)
    let t = atan2(v, float2(b, a))
    var res = (double(pow(a * a, b) + atan2(b, a) * sin(a + t.x) - cos(t.y)) + exp(d)
        + double(float(k)))
    if (is_nan(a) || !is_nan(sqrt(b - a - 100.))) {
        res += 1000.lf
    }
    return res + double(h % 1000u)
}

[export, sideeffects]
def v3mix(a, b : float3; s : float) : float {
    var c = a * b - a / b
    c += b * s
    c *= 0.5
    var acc : float3
    acc -= c / s
    let d = float3(c.z, c.x, c.y) + s * a
    return length_sq(d - acc) + dot(d, a) + distance(a, b) + d.y - acc.z
}

[export, sideeffects]
def v3pass(a : float3; s : float) : float3 {
    let b = a + float3(s, s * 2., s * 3.)
    return b * b
}

[export, sideeffects]
def v3calls(a, b : float3; s : float) : float {
    let p = v3pass(a, s) - v3pass(b, -s)
    return p.x + p.y * 10. + p.z * 100.
}

let SOLAR_MASS = 4. * PI * PI
let DAYS_PER_YEAR = 365.24

struct Body {
    x : float3
    pad : float
    v : float3
    mass : float
}

var g_bodies = fixed_array(Body(
        x = float3(0, 0, 0), v = float3(0, 0, 0), mass = SOLAR_MASS), Body(
        x = float3(4.84143144246472090, -1.16032004402742839, -1.03622044471123109e-01),
        v = float3(1.66007664274403694e-03 * DAYS_PER_YEAR, 7.69901118419740425e-03 * DAYS_PER_YEAR,
                   -6.90460016972063023e-05 * DAYS_PER_YEAR),
        mass = 9.54791938424326609e-04 * SOLAR_MASS), Body(
        x = float3(8.34336671824457987e+00, 4.12479856412430479e+00, -4.03523417114321381e-01),
        v = float3(-2.76742510726862411e-03 * DAYS_PER_YEAR,
                   4.99852801234917238e-03 * DAYS_PER_YEAR,
            2.30417297573763929e-05 * DAYS_PER_YEAR),
        mass = 2.85885980666130812e-04 * SOLAR_MASS), Body(
        x = float3(1.28943695621391310e+01, -1.51111514016986312e+01, -2.23307578892655734e-01),
        v = float3(2.96460137564761618e-03 * DAYS_PER_YEAR, 2.37847173959480950e-03 * DAYS_PER_YEAR,
                   -2.96589568540237556e-05 * DAYS_PER_YEAR),
        mass = 4.36624404335156298e-05 * SOLAR_MASS), Body(
        x = float3(1.53796971148509165e+01, -2.59193146099879641e+01, 1.79258772950371181e-01),
        v = float3(2.68067772490389322e-03 * DAYS_PER_YEAR, 1.62824170038242295e-03 * DAYS_PER_YEAR,
                   -9.51592254519715870e-05 * DAYS_PER_YEAR),
        mass = 5.15138902046611451e-05 * SOLAR_MASS))

var g_ints = fixed_array(10, 20, 30, 40)

[export, sideeffects]
def nb_offset_momentum(var bodies : Body[5]) {
    var px : float3
    for (b in bodies) {
        px -= b.v * b.mass
    }
    bodies[0].v = px / SOLAR_MASS
}

[export, sideeffects, hint(unsafe_range_check)]
def nb_advance(var bodies : Body[5]) {
    for (i in range(5)) {
        var b = bodies[i]
        for (j in range(i + 1, 5)) {
            var b2 : Body& = unsafe(bodies[j])
            let dx = b.x - b2.x
            let distanced = length_sq(dx)
            let mag = 1.0 / (distanced * sqrt(distanced))
            b.v -= (dx * b2.mass) * mag
            b2.v += (dx * b.mass) * mag
        }
        b.x += b.v
        bodies[i] = b
    }
}

[export, sideeffects]
def nb_energy(var bodies : Body[5]) : float {
    var e = 0.0
    var i = 0
    for (b in bodies) {
        e += 0.5 * b.mass * length_sq(b.v)
        ++i
        for (j in range(i, 5)) {
            let b2 = bodies[j]
            e -= (b.mass * b2.mass) / distance(b.x, b2.x)
        }
    }
    return e
}

struct Weighed {
    a : int
    b : float
}

[export, sideeffects]
def pairs_weighed(var pairs : array<Weighed>; bias : int) : float {
    var total = 0.
    for (p in pairs) {
        var q & = unsafe(p)
        q.a += bias
        total += float(p.a) * q.b
    }
    var first & = unsafe(pairs[0])
    first.b += total
    return total + first.b
}

[export, sideeffects]
def fixed_scaled(var cells : int[6]; by : int) : int {
    var total = 0
    for (c in cells) {
        c *= by
        total += spent(c, 3)
    }
    return total
}

[export, sideeffects]
def pair_twice(var p : Weighed; other : Weighed) : float {
    p.a += other.a
    p.b += other.b
    p = p
    return float(p.a) + p.b + float(spent(p.a, 2))
}

[export, sideeffects]
def bumps_through_ref(var v : array<float>; k : int) : float {
    var r & = unsafe(v[k])
    r += 1.5
    return r * 2.0 + v[k]
}

[export, sideeffects]
def copies_onto_itself(var p : TwoVectors) {
    p = p
}

[export, sideeffects]
def times_constants(n : int; m : int64; u : uint) : int64 =>
    (int64(n * 2 + n * 3 + n * 8 + n * 9 + n * 20 + n * 24 + n * 7 + n * 72 + n * -4 + n * 1)
        + m * 5l + m * 96l + m * 1000003l + int64(u * 12u) + int64(u * 0x80000000u))

struct Wide24 {
    a : int64
    b : int
    c : float
    d : int
}

[export, sideeffects]
def strides_summed(var rows : array<Wide24>; cells : int[40]; i : int) : int64 {
    var total = int64(cells[i] + cells[i + 7])
    for (k in range(length(rows))) {
        rows[k].b += k
        total += rows[k].a + int64(rows[k].b + rows[k].d)
    }
    return total + rows[i].a
}

[export, sideeffects]
def fork_or(a, b, n : int) : int => (a > 3 || b < 2) ? n : spent(n * 7, 3)

[export, sideeffects]
def fork_and(a, b, n : int) : int => (a > 3 && b < 2) ? 11 : spent(n * 7, 3)

[export, sideeffects]
def fork_not(flag : bool; n : int) : int => !flag ? n : spent(n, 2) + 1

[export, sideeffects]
def fork_float(a : float; n : int) : float => a < 0.5 ? a : float(spent(n, 2)) * 0.25

[export, sideeffects]
def fork_early(a, n : int) : int {
    if (a > 5) {
        return a < 9 ? n : spent(n, 2)
    }
    return n == 0 ? a : spent(a * n, 3)
}

[export, sideeffects]
def forks_total(a, b, n : int) : float {
    let whole = (fork_or(a, b, n) + 3 * fork_and(a, b, n) + 5 * fork_not(a > b, n)
        + 7 * fork_early(a, n) + 11 * fork_early(a + 6, n) + 13 * fork_early(a, 0))
    return float(whole) + fork_float(float(a) * 0.125, n) + fork_float(float(b), n)
}

var g_fork_final = 0
var g_tail = 0

[export, sideeffects]
def fork_with_finally(k : int) : int {
    return k > 5 ? k : k * 3
} finally {
    g_fork_final += k
}

[export, sideeffects]
def fork_call_first(a, n : int) : int => a > 3 ? spent(n, 2) : n

[export, sideeffects]
def first_big(var a : array<int>; v : int) : int {
    for (x in a) {
        if (x >= v) {
            return x > 100 ? x : -x
        }
    }
    return 0
}

[export, sideeffects]
def fork_in_block(n : int) : int {
    return apply_to(n) $(x) {
        return x > 1 ? x : x * 7 + 1
    }
}

[export, sideeffects]
def pick4(c : bool; a, b : float4) : float4 => c ? a : b

[export, sideeffects]
def tail_return(n : int) {
    g_tail = n
    if (n > 3) {
        g_tail = n * 100
        return
    }
}

[export, sideeffects]
def pushes_while_locked(var a : array<int>) : int {
    var refused = 0
    var total = 0
    for (x in a) {
        for (y in a) {
            total += x * y
        }
        try {
            a |> push(x)   // nolint:PERF006 the push the lock refuses is the case under test
        } recover {
            refused ++
        }
    }
    a |> push(100)
    return refused * 1000000 + total * 100 + length(a)
}

[export, sideeffects]
def sums_array(a : array<float>; scale : float) : float {
    var total = 0.
    var weight = scale
    for (x in a) {
        total += x * weight
        weight += 0.5
    }
    return total
}

var g_lock_rounds = 0

//! the mark, the lock count and the flags of a dynamic array, as
//! three whole numbers
def private lock_words(var a : array<int>) : uint? {
    unsafe {
        return reinterpret<uint?>(addr<uint8?>(a) + 24)
    }
}

[export, sideeffects]
def lock_seen(var a : array<int>; wreck : bool) : uint {
    var seen = 0u
    for (x in a) {
        g_lock_rounds += x
        unsafe {
            var words = lock_words(a)
            seen = words[1]
            if (wreck) {
                words[0] = 0u
            }
        }
    }
    return seen
}

struct TwoVectors {
    a : float4
    b : float4
}

[export, sideeffects]
def copies_body(var into : Body; from : Body) {
    into = from
}

[export, sideeffects]
def copies_two_vectors(var into : TwoVectors; from : TwoVectors) {
    into = from
}

struct Nested {
    head : float4
    body : Body
}

struct Wide3 {
    v : float3
    cells : int[62]
}

[export, sideeffects]
def copies_nested(var into : Nested; from : Nested) {
    into = from
}

[export, sideeffects]
def copies_wide3(var rows : array<Wide3>; from : Wide3) {
    rows[0] = from
}

[export, sideeffects]
def nb_scale(scale : float; var bodies : Body[5]) {
    for (b in bodies) {
        b.mass *= scale * scale
        b.v *= scale
    }
}

def nb_run(steps : int) : float {
    nb_offset_momentum(g_bodies)
    let before = nb_energy(g_bodies)
    nb_scale(0.01, g_bodies)
    for (_i in range(steps)) {
        nb_advance(g_bodies)
    }
    nb_scale(1. / 0.01, g_bodies)
    return before + nb_energy(g_bodies) * 1000.
}

[export, sideeffects]
def pick(var a : int[4]; i : int) : int {
    a[1] ++
    return a[i] + a[3]
}

[export, sideeffects, hint(vec3_ldu)]
def v3mix_ldu(a, b : float3; s : float) : float {
    var c = a * b - a / b
    c += b * s
    c *= 0.5
    var acc : float3
    acc -= c / s
    let d = float3(c.z, c.x, c.y) + s * a
    return length_sq(d - acc) + dot(d, a) + distance(a, b) + d.y - acc.z
}

var g_count = 3
var g_total = 1.5

[export, sideeffects]
def bump(n : int) : int {
    g_count += n
    g_total = g_total * 2. + float(g_count)
    g_count ++
    return g_count
}

[export, sideeffects]
def nb_steps(steps : int) : float {
    nb_scale(0.01, g_bodies)
    for (_i in range(steps)) {
        nb_advance(g_bodies)
    }
    nb_scale(1. / 0.01, g_bodies)
    return nb_energy(g_bodies)
}

struct Particle {
    position : float3
    velocity : float3
}

[export, sideeffects]
def sim(var objects : array<Particle>) {
    for (obj in objects) {
        obj.position += obj.velocity
    }
}

[export, sideeffects, hint(vec3_ldu)]
def sim_ldu(var objects : array<Particle>) {
    for (obj in objects) {
        obj.position += obj.velocity
    }
}

[export, sideeffects]
def sim_many(var objects : array<Particle>; count : int) {
    for (_i in range(count)) {
        sim(objects)
        sim_ldu(objects)
    }
}

[export, sideeffects]
def running_sum(var a : array<int>; n : int) : int {
    var s = 0
    for (i in range(n)) {
        s += a[i]
        a[i] = s
    }
    return s + length(a)
}

[export, sideeffects]
def find_first(var a : array<int>; v : int) : int {
    var at = 0
    for (x in a) {
        if (x == v) return at
        at ++
    }
    return -1
}

def private make_particles(n : int) : array<Particle> {
    var res : array<Particle>
    res |> resize(n)
    var i = 0
    for (obj in res) {
        obj.position = float3(float(i), float(i + 1), float(i + 2))
        obj.velocity = float3(1.0, 2.0, 3.0)
        i ++
    }
    return <- res
}

var g_solutions : int

[export, sideeffects, hint(unsafe_range_check)]
def isplaceok(a : int[8]; n, c, cmn, cpn : int) : bool {
    for (i in range(n)) {
        let ai = a[i]
        if (ai == c || ai == cmn + i || ai == cpn - i) {
            return false
        }
    }
    return true
}

[export, sideeffects, hint(unsafe_range_check)]
def addqueen(var a : int[8]; n : int) {
    for (c in range(8)) {
        if (isplaceok(a, n, c, c - n, c + n)) {
            a[n] = c
            if (n == 7) {
                g_solutions ++
            } else {
                addqueen(a, n + 1)
            }
        }
    }
}

[export, sideeffects]
def queens() : int {
    g_solutions = 0
    var a : int[8]
    addqueen(a, 0)
    return g_solutions
}

let g_sha_primes = fixed_array<uint>(
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2)

[export, sideeffects, unsafe_deref, hint(unsafe_range_check)]
def digest_block(data : uint?; var hash : uint[8]) {
    var digest : uint[64]
    for (j in range(16)) {
        digest[j] = unsafe(data[j])
    }
    for (j in range(16, 64)) {
        let v0 = digest[j - 15]
        let s0 = (v0 >>> 7u) ^ (v0 >>> 18u) ^ (v0 >> 3u)
        let v1 = digest[j - 2]
        let s1 = (v1 >>> 17u) ^ (v1 >>> 19u) ^ (v1 >> 10u)
        digest[j] = digest[j - 16] + s0 + digest[j - 7] + s1
    }
    var a = hash[0]
    var b = hash[1]
    var c = hash[2]
    var d = hash[3]
    var e = hash[4]
    var f = hash[5]
    var g = hash[6]
    var h = hash[7]
    for (i in range(64)) {
        let s0 = (a >>> 2u) ^ (a >>> 13u) ^ (a >>> 22u)
        let maj = (a & b) ^ (a & c) ^ (b & c)
        let t2 = s0 + maj
        let s1 = (e >>> 6u) ^ (e >>> 11u) ^ (e >>> 25u)
        let ch = (e & f) ^ ((~e) & g)
        let t1 = h + s1 + ch + g_sha_primes[i] + digest[i]
        h = g
        g = f
        f = e
        e = d + t1
        d = c
        c = b
        b = a
        a = t1 + t2
    }
    hash[0] += a
    hash[1] += b
    hash[2] += c
    hash[3] += d
    hash[4] += e
    hash[5] += f
    hash[6] += g
    hash[7] += h
}

[export, sideeffects]
def shifts(a : int; b : uint; n : int; x : int64) : int64 {
    let left = a << n
    let right = a >> n
    let logical = b >> uint(n)
    let turned = (b <<< uint(n)) ^ (b >>> 5u)
    return (int64(left) + int64(right) * 3l + int64(logical) * 5l + int64(turned) + (x >> 7l)
        + (x << 3l))
}

[export, sideeffects]
def peek_at(p : int?; i : int) : int {
    unsafe {
        return p[i] + p[0]
    }
}

def private sha_blocks(var msg : array<uint>) : uint[8] {
    var hash = fixed_array<uint>(0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f,
                                 0x9b05688c, 0x1f83d9ab, 0x5be0cd19)
    for (i in range(length(msg) / 16)) {
        digest_block(unsafe(addr(msg[i * 16])), hash)
    }
    return hash
}

struct Node {
    x, y : int
    left, right : Node?
}

[export, sideeffects, unsafe_deref]
def tree_merge(var lower, greater : Node?; var result : Node?&) {
    if (lower == null) {
        result = greater
    } elif (greater == null) {
        result = lower
    } elif (lower.y < greater.y) {
        result = lower
        tree_merge(lower.right, greater, lower.right)
    } else {
        result = greater
        tree_merge(lower, greater.left, greater.left)
    }
}

[export, sideeffects, unsafe_deref]
def tree_split(var orig : Node?; var lower : Node?&; var greater_or_equal : Node?&; value : int) {
    if (orig == null) {
        lower = null
        greater_or_equal = null
    } elif (orig.x < value) {
        lower = orig
        tree_split(lower.right, lower.right, greater_or_equal, value)
    } else {
        greater_or_equal = orig
        tree_split(greater_or_equal.left, lower, greater_or_equal.left, value)
    }
}

[export, sideeffects, unsafe_deref]
def tree_has(var orig : Node?&; x : int) : bool {
    var lower, equal, greater, equal_or_greater : Node?
    tree_split(orig, lower, equal_or_greater, x)
    tree_split(equal_or_greater, equal, greater, x + 1)
    let res = equal != null
    var tmp : Node?
    tree_merge(lower, equal, tmp)
    tree_merge(tmp, greater, orig)
    return res
}

[export, sideeffects, unsafe_deref]
def tree_insert(var orig : Node?&; x : int) {
    var lower, equal, greater, equal_or_greater : Node?
    tree_split(orig, lower, equal_or_greater, x)
    tree_split(equal_or_greater, equal, greater, x + 1)
    if (equal == null) {
        equal = new Node(x = x, y = (x * 7919 + 13) % 10007)
    }
    var tmp : Node?
    tree_merge(lower, equal, tmp)
    tree_merge(tmp, greater, orig)
}

[export, sideeffects, unsafe_deref]
def tree_erase(var orig : Node?&; x : int) {
    var lower, equal, greater, equal_or_greater : Node?
    tree_split(orig, lower, equal_or_greater, x)
    tree_split(equal_or_greater, equal, greater, x + 1)
    tree_merge(lower, greater, orig)
    unsafe {
        delete equal
    }
}

[export, sideeffects]
def tree_run(var tree : Node?&; count : int) : int {
    var cur = 5
    var res = 0
    for (i in range(1, count)) {
        let a = i % 3
        cur = (cur * 57 + 43) % 10007
        if (a == 0) {
            tree_insert(tree, cur)
        } elif (a == 1) {
            tree_erase(tree, cur)
        } elif (tree_has(tree, cur)) {
            res ++
        }
    }
    return res
}

[export, sideeffects]
def first_x(p : Node?) : int => p.x

[export, sideeffects, hint(unsafe_range_check)]
def hinted_first_x(p : Node?) : int => p.x

[export, sideeffects, hint(unsafe_range_check = false)]
def hint_off_first_x(p : Node?) : int => p.x

[export, sideeffects, hint(unsafe_range_check = false)]
def hint_off_pick(arr : int[4]; i : int) : int => arr[i]

[export, sideeffects]
def make_particle(a, b : float3; s : float) : float {
    let p = Particle(position = a * s, velocity = b)
    var q = Particle(velocity = p.position)
    q.position = p.velocity + q.velocity
    return q.position.x + q.position.y * 10. + q.velocity.z * 100.
}

[export, sideeffects, no_jit]
def uses_a_string(n : int) : int {
    let s = "{n}"
    return length(s) + n
}

[export, sideeffects]
def calls_interpreted(n : int) : int => uses_a_string(n) * 2 + uses_a_string(n + 1000)

[export, sideeffects]
def called_early(n : int) : int => n * 3 + 1

[export, sideeffects]
def calls_early_first(n : int) : int => called_early(n) + 5

[export, sideeffects, no_jit]
def calls_early_and_fails(n : int) : int {
    let twice = called_early(n) + called_early(n + 1)
    let s = "{twice}"
    return length(s)
}

[export, sideeffects]
def calls_early_after(n : int) : int => called_early(n + 2) * 7 + n

[export, sideeffects]
def dict(var tab : table<string; int>; src : array<string>) : int {
    clear(tab)
    var max_occ = 0
    for (s in src) {
        max_occ = max(++tab[s], max_occ)
    }
    return max_occ
}

[export, sideeffects]
def histogram(var tab : table<int; int>; n : int) : int {
    var total = 0
    for (i in range(n)) {
        tab[i % 7] += i
        total += tab[i % 3]
    }
    return total
}

def private make_words(n : int) : array<string> {
    var res : array<string>
    res |> reserve(n)
    for (i in range(n)) {
        res |> push("{(271828183u ^ uint(i * 119)) % 40u}")
    }
    return <- res
}

[export, sideeffects]
def sort_down(var tab : array<int>) {
    sort(tab, $(a, b) => a > b) // nolint:STYLE047
}

[export, sideeffects]
def apply_to(n : int; blk : block<(x : int) : int>) : int {
    var total = 0
    for (i in range(n)) {
        total += invoke(blk, i)
    }
    return total
}

[export, sideeffects]
def use_apply(k : int) : int {
    var seen = 0
    let r = apply_to(5) $(x) {
        seen ++
        return x * k + seen
    }
    return r * 100 + seen
}

[export, sideeffects]
def wide_ranges(n : int64; m : uint) : int64 {
    var total = 0l
    for (i in range64(n)) {
        total += i * 3l
    }
    for (i in range64(-5l, n)) {
        total -= i
    }
    for (u in urange(m)) {
        total += int64(u)
    }
    for (u in urange(3000000000u, 3000000005u)) {
        total += int64(u >> 20u)
    }
    return total
}

[export, sideeffects]
def digits(nums : array<float>) : int {
    var total = 0
    for (x in nums) {
        total += length(string(x))
    }
    return total
}

[export, sideeffects]
def assign_ops(a : int; b : uint; x : int64) : int64 {
    var i = a
    var u = b
    var w = x
    i *= 7
    i /= 3
    i %= 1000
    i <<= 2
    i >>= 1
    u *= 3u
    u /= 5u
    u %= 100000u
    u >>= 3u
    u <<<= 5u
    u >>>= 2u
    w *= -3l
    w /= 7l
    w %= 1000000l
    return int64(i) + int64(u) * 1000l + w
}

struct Named {
    name : string
    tags : array<int>
    count : int
}

[export, sideeffects]
def pick_name(k : int) : string {
    if (k == 0) return ""
    return k > 0 ? "positive" : "negative"
}

[export, sideeffects]
def checked_half(k : int) : int {
    assert(k % 2 == 0, "an even number is expected")
    verify(k != 100)
    return k / 2
}

[export, sideeffects]
def reset_named(var n : Named) : int {
    let before = n.count + length(n.tags)
    var fresh : Named
    fresh.count = before
    memzero(n)
    n.count = fresh.count * 2
    n.name = "reset"
    return before
}

[export, sideeffects]
def make_body(m : float; at : float3) : Body => Body(x = at, mass = m)

[export, sideeffects]
def heavier(a, b : Body) : Body {
    if (a.mass > b.mass) return a
    var res = b
    res.mass += a.mass
    return res
}

[export, sideeffects]
def build_bodies(k : float) : float {
    let small = make_body(k, float3(k, k * 2., k * 3.))
    var big = make_body(k * 10., float3(1., 2., 3.))
    let chosen = heavier(small, big)
    let moved <- big
    return chosen.mass + chosen.x.y + moved.mass * 100. + big.mass
}

[export, sideeffects]
def swap_ints(var a, b : int&) {
    var t <- a
    a <- b
    b <- t
}

[export, sideeffects]
def collect(n : int) : array<int> {
    var res : array<int>
    res |> resize(n)
    for (i in range(n)) {
        res[i] = i * i
    }
    return <- res
}

[export, sideeffects]
def or_not(a, b : bool; x, y : int) : int => (a || !b) ? x : y

[export, sideeffects]
def describe_shape(k : int; r : float; tag : string) : string =>
    "{tag} #{k}: {r} {float2(r, r)} {k > 1}!"

struct Knob {
    level : int = 5
    scale : float = 2.5
    tint : Tint = Tint.green
    name : string = "knob"
}

[export, sideeffects]
def knob_level(k : int) : float {
    let knob = Knob(level = k)
    return float(knob.level + length(knob.name)) * knob.scale + float(int(knob.tint))
}

enum Tint : uint8 {
    red = 1
    green = 200
    blue = 255
}

bitfield Flags {
    ready
    armed
    hot
}

[export, sideeffects]
def narrow_sum(bytes : array<uint8>; shorts : array<int16>) : int64 {
    var total = 0l
    for (byte in bytes) {
        total += int64(byte) + int64(int8(byte))
    }
    for (short in shorts) {
        total += int64(short) * 3l + int64(uint16(short))
    }
    return total
}

[export, sideeffects]
def narrow_store(var bytes : array<uint8>; v : int; f : float) {
    bytes[0] = uint8(v)
    bytes[1] = uint8(f)
    bytes[2] = uint8(int8(-v))
    bytes[3] = uint8(uint(v) >> 8u)
}

[export, sideeffects]
def casts(i : int; u : uint; l : int64; ul : uint64; f : float; d : double; big : double;
          fbig : float) : double {
    var total = double(i) + double(u) + double(l) + double(ul) + double(f)
    total += (double(float(u)) + double(float(ul)) + double(float(l)) + double(float(d))
        + double(float(i)))
    total += (double(int(f)) + double(uint(float(u))) + double(int64(d)) + double(uint64(d))
        + double(uint64(big)) + double(uint64(fbig)))
    total += (double(int8(i)) + double(uint8(i)) + double(int16(i)) + double(uint16(u))
        + double(int(ul)) + double(uint(l)))
    total += (double(int64(i)) + double(uint64(i)) + double(int64(u)) + double(int16(f))
        + double(uint8(d)) + double(int8(-f)))
    return total
}

[export, sideeffects]
def tint_weight(t : Tint; flags : Flags) : int {
    var w = t == Tint.green ? 10 : (t != Tint.red ? 20 : 30)
    if (flags.armed) {
        w += 100
    }
    if ((flags & Flags.hot) == Flags.hot) {
        w += 1000
    }
    let more = flags | Flags.ready
    return w + int(more) + int(t)
}

[export, sideeffects]
def lanes_from(i : int; f : float) : float4 {
    let a = float3(i, i + 1, i + 2)
    let b = float4(f, f + 1., f + 2., f + 3.)
    let c = float2(i, -i)
    let s = float3(f)
    let k = float4(i)
    return b * k + float4(a.x + s.x, a.y + s.y, a.z + s.z, c.x + c.y)
}

[export, sideeffects]
def written(k : int; r : float; tag : string) : string {
    return build_string() $(w) {
        w |> write(tag)
        w |> write(k)
        w |> write(": ")
        w |> write(float2(r, -r))
        w |> write(k > 3)
    }
}

[export, sideeffects]
def joined(a, b : string; n : int) : string {
    var res = a + b
    for (_i in range(n)) {
        if (res < "m") {
            res += "-"   // nolint:PERF001 the kernel under test is the join in a loop
        } elif (res != a) {
            res += b   // nolint:PERF001 the kernel under test is the join in a loop
        }
    }
    return res == "" ? "empty" : res
}

[export, sideeffects]
def pairs_sum(a : array<int>; b : int[4]; n : int) : int {
    var total = 0
    for (x, y, i in a, b, range(n)) {
        total += x * y + i
        if (total > 1000) return -total
    }
    for (i, x in urange(3u), a) {
        total += int(i) * x
    }
    return total
}

[export, sideeffects]
def twice(x : int) : int => x * 2

[export, sideeffects]
def call_through(f : function<(x : int) : int>; l : lambda<(x : int) : int>; x : int) : int =>
    invoke(f, x) + invoke(l, x) * 100

[export, sideeffects]
def pick_and_call(x : int) : int {
    let f = x > 0 ? @@twice : @@negate
    return invoke(f, x)
}

struct Pair {
    first : tuple<a : int; b : float>
    count : int
}

[export, sideeffects]
def drop_pair(var p : Pair?&; var l : lambda<(x : int) : int>&) : float {
    let got = p == null ? -1. : float(p.first.a) + p.first.b
    unsafe {
        delete p
        delete l
    }
    return got
}

class Counter {
    total : int
    def gain(by : int) : int {
        total += by
        return total
    }
    def gain_twice(by : int) : int => gain(by) + gain(by)
}

struct Tagged {
    name : string
    pair : tuple<a : int; b : string>
}

[export, sideeffects]
def table_ops(var tab : table<string; int>; var seen : table<int>; key : string; n : int) : int {
    var score = key_exists(tab, key) ? 1 : 0
    seen |> insert(n)
    seen |> insert(n + 1)
    score += key_exists(seen, n + 1) ? 10 : 0
    score += key_exists(seen, n + 2) ? 100 : 0
    score += (tab?[key] ?? -5) * 1000
    score += (tab?["absent"] ?? 7) * 100000
    if (erase(tab, key)) {
        score += 10000000
    }
    return score + (key_exists(tab, key) ? 1 : 0)
}

[export, sideeffects]
def or_default(p : int?; q : float?; d : int) : float => float(p ?? d) + (q ?? 0.5)

[export, sideeffects]
def shape_radius(s : Shape; p : Shape?) : float {
    let through = p ?as circle
    let direct = unsafe(s ?as circle)
    return (direct ?? -1.) + (through ?? -2.) * 10.
}

[export, sideeffects]
def bits_of_float(f : float; var into : Tagged; var from : Tagged) : uint {
    into = from
    unsafe {
        return reinterpret<uint>(f)
    }
}

class Meter {
    low : int
    high : int = 100
    def Meter(from : int) {
        low = from
    }
    def span() : int => high - low
}

[export, sideeffects]
def meter_span(from : int) : int {
    var m = new Meter(from)
    let res = m->span()
    unsafe {
        delete m
    }
    return res
}

[export, sideeffects]
def literals(k : int; name : string) : int {
    let pair = (k, name)
    let named = (count = k * 2, title = name, scale = 0.5)
    let four = fixed_array(k, k + 1, k + 2, k + 3)
    var boxed = new Tagged(name = name, pair = (a = k, b = "inner"))
    let res = (pair._0 + length(pair._1) + named.count + int(named.scale * 4.) + four[3]
        + boxed.pair.a + length(boxed.pair.b) + length(boxed.name))
    unsafe {
        delete boxed
    }
    return res
}

[export, sideeffects]
def here_line() : int {
    let at = get_line_info()
    return int(at.line)
}

[export, sideeffects]
def big_move(var from : int[100]; var into : array<int>) : int {
    into |> resize(100)
    unsafe {
        reinterpret<int[100]>(addr(into[0])) <- from
    }
    return into[99] + from[99]
}

struct Wide {
    cells : int[40]
    last : int
}

[export, sideeffects]
def make_wide(k : int) : Wide => Wide(last = k * 3)

[export, sideeffects]
def reassign(k : int) : int {
    var w, other : Wide
    let guard = k
    if (k > 0) {
        w = Wide(last = k)
        other = make_wide(k)
    }
    w.cells[39]++
    return guard + w.last + w.cells[39] + other.last
}

[export, sideeffects]
def walk_sources(text : string; numbers : array<int>; n : int) : int {
    var total = 0
    for (ch, x, i in text, numbers, count()) {
        total += (ch - 'a') * x + i
    }
    for (i, j in count(10, 2), range(n)) {
        total += i * j
        if (total > 100000) return -1
    }
    for (ch in text) {
        total += ch == 'c' ? 1000 : 0
    }
    return total
}

var g_final = 0

[export, sideeffects]
def nested_blocks(n : int; scale : float) : float {
    var total = 0.
    apply_to(n) $(x) {
        let inner = apply_to(2) $(y) {
            return x * 10 + y
        }
        total += float(inner) * scale
        return x
    }
    return total
}

[export, sideeffects]
def with_finally(k : int) : int {
    if (k > 5) {
        return k * 2
    }
    return k
} finally {
    g_final += k
}

[export, sideeffects]
def body_with_finally(k : int) : Body {
    return Body(mass = float(k))
} finally {
    g_final += 100
}

class Gauge {
    low : int
    marks : array<int>
    def Gauge(from : int) {
        low = from
        marks <- [from, from + 1, from + 2]
    }
}

[export, sideeffects]
def gauge_marks(from : int) : int {
    var g = new Gauge(from)
    let res = g.marks[2] + length(g.marks) * 100
    unsafe {
        delete g
    }
    return g == null ? res : -1
}

[export, sideeffects]
def last_mark(var marks : array<Tagged>) : Tagged& {
    unsafe {
        return marks[length(marks) - 1]
    }
}

[export, sideeffects]
def tagged_or(p : Tagged?; fallback : Tagged) : int {
    let chosen = p ?? fallback
    return length(chosen.name) + chosen.pair.a
}

[export, sideeffects]
def tagged_pick(first : bool; a, b : Tagged) : int => length((first ? a : b).name)

typedef MarkFn = function<(a : int) : int>

def mark_twice(a : int) : int => a * 2

var g_mark_fns : table<string; MarkFn>
var g_mark_fn : MarkFn

//! seven parameters before it put `fn` past the argument registers:
//! the call passes it in the argument array
[export, sideeffects, no_jit]
def mark_fn_is_none(_a, _b, _c, _d, _e, _f, _g : int; fn : MarkFn) : bool => fn == null

[export, sideeffects]
def mark_fn_passed() : bool => mark_fn_is_none(1, 2, 3, 4, 5, 6, 7, default<MarkFn>)

//! six parameters take the registers; the flag, the number and the
//! pointer after them come on the stack, and the calls leave the
//! three no register to live in
[export, sideeffects]
def late_params(a, b, c, d, e, f : int; flag : bool; g : int; p : int const?) : int {
    var res = 0
    for (i in range(a)) {
        res += mark_twice(b + i) * c - mark_twice(d) * e + f
        res += (flag ? mark_twice(g) : g) + unsafe(p[i])
    }
    return res
}

[export, sideeffects]
def late_params_passed(n : int) : int {
    let cells = fixed_array(5, 7, 11)
    let p = unsafe(addr(cells[0]))
    return (late_params(3, n, 2, 4, 5, 6, true, 9, p) * 1000
        + late_params(2, n, 3, 5, 7, 1, false, -8, p))
}

[export, sideeffects]
def mark_fn_or_none(name : string) : int {
    g_mark_fn = g_mark_fns?[name] ?? MarkFn()
    let own = g_mark_fns?[name] ?? default<MarkFn>
    let first = g_mark_fn != null ? invoke(g_mark_fn, 3) : -1
    let second = own != null ? invoke(own, 4) : -1
    g_mark_fn = default<MarkFn>
    return first * 100 + second + (g_mark_fn == null ? 0 : 50)
}

[export, sideeffects]
def shape_fields(s : Shape) : float {
    unsafe {
        return s.circle + s.box.y
    }
}

[export, sideeffects]
def guarded_rem(a, b : int) : int {
    var res = -1
    var stage = 0
    try {
        stage = 1
        res = a % b
        stage = 2
    } recover {
        res = -100 - stage
    }
    return res * 10 + stage
}

var g_seed = int4(1, 2, 3, 4)

[export, sideeffects]
def lanes_shifted(v : int2; by : int) : int2 => v >> by

[export, sideeffects]
def lcg_step(var seed : int4&) : int {
    seed = int4(214013) * seed + int4(2531011)
    let i12 = (seed.xy >> 16) & int2(32767)
    return i12.x + (i12.y << 15)
}

[export, sideeffects]
def ivec_mix(a, b : int4; k : int; u : uint3) : int {
    var v = (a + b) * k - b
    v ^= int4(k, k + 1, k + 2, k + 3)
    v |= a & b
    let w = v.wzyx << 2
    let shifted = u >> k
    var res = w.x + w.y * 3 + w.z * 5 + w.w * 7 + int(shifted.x + shifted.y + shifted.z)
    if (a == b) {
        res += 1000000
    }
    if (a != a.xyzw) {
        res += 5000000
    }
    let f = float4(v) * 0.5
    let back = int4(f)
    g_seed.z = back.z
    let kept = g_seed.z
    return res + back.y + kept + lcg_step(g_seed)
}

var g_counter = 10
var g_ratio = 1.5

[export, sideeffects]
def bump_counter(by : int) : int {
    g_counter += by
    g_ratio *= 2.
    return by
}

[export, sideeffects]
def reads_before_call(var p : Named?) : float {
    let a = g_counter + bump_counter(5)
    let b = g_counter * 2 - bump_counter(1)
    let c = g_ratio + float(bump_counter(0))
    let d = p.count < bump_named(p) ? 1 : 0
    return float(a * 1000 + b * 10 + d) + c
}

[export, sideeffects]
def bump_named(var p : Named?) : int {
    p.count += 100
    return p.count
}

[export, sideeffects]
def div_edges(a, b : int; x, y : int64) : int64 {
    var m = a
    m %= b
    return int64(a % b) * 1000000l + int64(a % -1) * 1000l + int64(m) + x % y + (x % -1l) * 7l
}

[export, sideeffects]
def div_overflow(a, b : int; x, y : int64) : int64 => int64(a / b) + x / y

variant Shape {
    circle : float
    box : float2
    named : string
    blob : Body
}

[export, sideeffects]
def shape_area(s : Shape) : float {
    if (s is circle) return 3. * (s as circle) * (s as circle)
    if (s is box) {
        let sides = s as box
        return sides.x * sides.y
    }
    return s is blob ? (s as blob).mass : float(length(s as named))
}

[export, sideeffects]
def make_shape(k : int; r : float) : Shape {
    if (k == 0) return Shape(circle = r)
    if (k == 1) return Shape(box = float2(r, r + 1.))
    if (k == 2) return Shape(blob = Body(mass = r * 2.))
    return Shape(named = "big")
}

[export, sideeffects]
def shapes_total(n : int) : float {
    var total = 0.
    for (i in range(n)) {
        let s = make_shape(i % 4, float(i))
        total += shape_area(s)
    }
    return total
}

[export, sideeffects]
def wrong_case(r : float) : float {
    let s = Shape(circle = r)
    return (s as box).x
}

[export, sideeffects]
def last_of_cloned(n : int) : int {
    var copy := collect(n)
    let last = copy[n - 1]
    delete copy
    return last
}

[test(description = "the recursive fibonacci kernel compiled by the JIT returns what the interpreter returns")]
def test_fib_recursive(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = fibR(g_n)
    t |> equal(want, 196418)
    jit_these(t, ["fibR"])
    t |> success(has_jit_fastpath(@@fibR), "fibR runs native code")
    t |> equal(fibR(g_n), want)
    unsafe(remove_jit(@@fibR))
}

[test(description = "a for loop over a range with locals, a compound assignment and a copy compiles to the interpreter's answer")]
def test_fib_loop(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = fibI(g_loop)
    t |> equal(want, 1781508648)
    jit_these(t, ["fibI"])
    t |> success(has_jit_fastpath(@@fibI), "fibI runs native code")
    t |> equal(fibI(g_loop), want)
    t |> equal(fibI(g_zero), 0)
    t |> equal(fibI(-g_seven), 0)
    unsafe(remove_jit(@@fibI))
}

[test(description = "a jitted function calls another jitted function, takes its bool result, and returns from inside a loop")]
def test_primes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = primes(g_primes)
    t |> equal(want, 303)
    jit_these(t, ["primes", "isprime"])
    t |> success(has_jit_fastpath(@@primes) && has_jit_fastpath(@@isprime),
                 "primes and isprime run native code")
    t |> equal(primes(g_primes), want)
    t |> success(isprime(g_seven) && !isprime(g_seven + 2))
    unsafe(remove_jit(@@primes))
    unsafe(remove_jit(@@isprime))
}

[test(description = "break, continue and a postfix increment whose value is used behave as in the interpreter")]
def test_loop_exits(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let all = odd_below(g_seven * 3, -1)
    let some = odd_below(g_seven * 3, g_seven)
    t |> equal(all, 10009)
    t |> equal(some, 3002)
    jit_these(t, ["odd_below"])
    t |> equal(odd_below(g_seven * 3, -1), all)
    t |> equal(odd_below(g_seven * 3, g_seven), some)
    unsafe(remove_jit(@@odd_below))
}

[test(description = "multiply, divide and int_rem of signed 64-bit and unsigned 32-bit values, and the unary operators, match the interpreter")]
def test_arithmetic(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want64 = mix64(g_a64, g_b64)
    let wantu = mixu(g_au, g_bu)
    let wantn = negate(g_seven)
    jit_these(t, ["mix64", "mixu", "negate", "flip"])
    t |> equal(mix64(g_a64, g_b64), want64)
    t |> equal(mixu(g_au, g_bu), wantu)
    t |> equal(negate(g_seven), wantn)
    t |> equal(wantn, -8)
    t |> success(!flip(g_flag) && flip(!g_flag))
    unsafe(remove_jit(@@mix64))
    unsafe(remove_jit(@@mixu))
    unsafe(remove_jit(@@negate))
    unsafe(remove_jit(@@flip))
}

[test(description = "a jitted int_rem by zero raises the interpreter's panic instead of a hardware fault")]
def test_division_check(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["int_rem"])
    t |> equal(int_rem(g_seven, 4), 3)
    var caught = false
    var got = 0
    try {
        got = int_rem(g_seven, g_zero)
    } recover {
        caught = true
    }
    t |> success(caught, "the zero divisor reached the check")
    t |> equal(got, 0)
    unsafe(remove_jit(@@int_rem))
}

[test(description = "float and double arithmetic, casts, sqrt and a while loop match the interpreter bit for bit")]
def test_float(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want_mix = fmix(g_fa, g_fb, g_dc)
    let want_swap = fmix(g_fb, g_fa, g_dc)
    let want_sum = fsum(g_seven * 100)
    let want_calls = fcalls(g_fa, g_fb)
    jit_these(t, ["fmix", "fsum", "fhalf", "fcalls"])
    t |> success(has_jit_fastpath(@@fmix) && has_jit_fastpath(@@fsum) && has_jit_fastpath(@@fcalls),
                 "the float kernels run native code")
    t |> equal(fmix(g_fa, g_fb, g_dc), want_mix)
    t |> equal(fmix(g_fb, g_fa, g_dc), want_swap)
    t |> equal(fsum(g_seven * 100), want_sum)
    t |> equal(fcalls(g_fa, g_fb), want_calls)
    unsafe(remove_jit(@@fmix))
    unsafe(remove_jit(@@fsum))
    unsafe(remove_jit(@@fhalf))
    unsafe(remove_jit(@@fcalls))
}

[test(description = "&& and || short-circuit under a branch and as values, and float comparisons treat a NaN as unordered")]
def test_logic(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    g_nan = sqrt(g_fb)
    let floats = fixed_array(g_fa, g_fb, g_fa, g_nan)
    var want : array<int>
    want |> reserve(32)
    for (a in floats) {
        for (b in floats) {
            for (c in range(2)) {
                want |> push(classify(a, b, c, 1))
            }
        }
    }
    jit_these(t, ["classify"])
    t |> success(has_jit_fastpath(@@classify), "classify runs native code")
    var at = 0
    var distinct : table<int>
    for (a in floats) {
        for (b in floats) {
            for (c in range(2)) {
                t |> equal(classify(a, b, c, 1), want[at], "classify({a}, {b}, {c}, 1)")
                distinct |> insert(want[at])
                at ++
            }
        }
    }
    t |> success(length(distinct) >= 5, "the cases cover different outcomes")
    unsafe(remove_jit(@@classify))
}

[test(description = "the mandelbrot kernel with float2 locals, arguments, components and length matches the interpreter")]
def test_mandelbrot(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = mandel(g_side)
    let want_mix = v2mix(g_va, g_vb)
    t |> equal(want, 107701)
    jit_these(t, ["mandel", "mandel_level", "v2mix"])
    t |> success(has_jit_fastpath(@@mandel) && has_jit_fastpath(@@mandel_level)
                 && has_jit_fastpath(@@v2mix), "the float2 kernels run native code")
    t |> equal(mandel(g_side), want)
    t |> equal(v2mix(g_va, g_vb), want_mix)
    unsafe(remove_jit(@@mandel))
    unsafe(remove_jit(@@mandel_level))
    unsafe(remove_jit(@@v2mix))
}

[test(description = "builtins with no instruction form are called at their C address, with float, double, integer and float2 arguments and results")]
def test_c_calls(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want_exp = exp_loop(g_seven * 1000)
    let want = c_calls(g_fa, g_fb, g_dc, g_au, g_va)
    let want_swap = c_calls(g_fb, g_fa, g_dc, g_bu, g_vb)
    jit_these(t, ["exp_loop", "c_calls"])
    t |> success(has_jit_fastpath(@@exp_loop) && has_jit_fastpath(@@c_calls),
                 "the kernels run native code")
    t |> equal(exp_loop(g_seven * 1000), want_exp)
    t |> equal(c_calls(g_fa, g_fb, g_dc, g_au, g_va), want)
    t |> equal(c_calls(g_fb, g_fa, g_dc, g_bu, g_vb), want_swap)
    unsafe(remove_jit(@@exp_loop))
    unsafe(remove_jit(@@c_calls))
}

[test(description = "float3 arithmetic, a vector with a float, components, float3 arguments and results match the interpreter under both ways of loading a float3")]
def test_float3(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want_mix = v3mix(g_v3a, g_v3b, g_fa)
    let want_calls = v3calls(g_v3a, g_v3b, g_fb)
    var sizes : array<int>
    sizes |> reserve(2)
    for (wide_load in fixed_array(false, true)) {
        //! `sim` reads its float3 values through memory, where the load the
        //! option picks is still emitted; the locals of the others live in
        //! registers
        let code = jit_these(t, ["v3mix", "v3pass", "v3calls", "sim"], wide_load, 1)
        sizes |> push(code.code_size)
        t |> success(has_jit_fastpath(@@v3mix) && has_jit_fastpath(@@v3calls),
                     "the float3 kernels run native code")
        t |> equal(v3mix(g_v3a, g_v3b, g_fa), want_mix)
        t |> equal(v3calls(g_v3a, g_v3b, g_fb), want_calls)
        unsafe(remove_jit(@@v3mix))
        unsafe(remove_jit(@@v3pass))
        unsafe(remove_jit(@@v3calls))
        unsafe(remove_jit(@@sim))
    }
    t |> success(sizes[0] > sizes[1],
                 "the 8 + 4 load is the longer code, so the option changed what was emitted")
}

[test(description = "the n-body kernel over a fixed array of structs matches the interpreter: fields, element addresses, references, struct copies and a for over the array")]
def test_nbodies(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let saved = g_bodies
    let want = nb_run(g_seven * 10)
    let want_bodies = g_bodies
    g_bodies = saved
    jit_these(t, ["nb_offset_momentum", "nb_advance", "nb_energy", "nb_scale"])
    t |> success(has_jit_fastpath(@@nb_advance) && has_jit_fastpath(@@nb_energy)
                 && has_jit_fastpath(@@nb_scale) && has_jit_fastpath(@@nb_offset_momentum),
        "the n-body kernels run native code")
    t |> equal(nb_run(g_seven * 10), want)
    for (got, expected in g_bodies, want_bodies) {
        t |> equal(got.x, expected.x)
        t |> equal(got.v, expected.v)
        t |> equal(got.mass, expected.mass)
    }
    g_bodies = saved
    unsafe(remove_jit(@@nb_offset_momentum))
    unsafe(remove_jit(@@nb_advance))
    unsafe(remove_jit(@@nb_energy))
    unsafe(remove_jit(@@nb_scale))
}

[test(description = "an index past the end of a fixed array, or a negative one, raises the interpreter's panic")]
def test_index_check(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["pick"])
    t |> equal(pick(g_ints, 2), 70)
    t |> equal(g_ints[1], 21)
    for (bad in fixed_array(g_seven, -1, 4)) {
        var caught = false
        try {
            pick(g_ints, bad)
        } recover {
            caught = true
        }
        t |> success(caught, "index {bad} reached the check")
    }
    t |> equal(pick(g_ints, 3), 80)
    unsafe(remove_jit(@@pick))
}

[test(description = "hint(vec3_ldu) on a function gives it the 16-byte float3 load the program option gives every function")]
def test_vec3_ldu_hint(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = v3mix(g_v3a, g_v3b, g_fa)
    let plain = jit_these(t, ["v3mix", "sim"], false, 1)
    let hinted = jit_these(t, ["v3mix_ldu", "sim_ldu"], false, 1)
    t |> equal(v3mix(g_v3a, g_v3b, g_fa), want)
    t |> equal(v3mix_ldu(g_v3a, g_v3b, g_fa), want)
    t |> success(hinted.code_size < plain.code_size, "the hinted function is the shorter code")
    unsafe(remove_jit(@@v3mix))
    unsafe(remove_jit(@@sim))
    unsafe(remove_jit(@@sim_ldu))
    unsafe(remove_jit(@@v3mix_ldu))
}

[test(description = "a jitted function reads and writes global variables and passes a global array to another jitted function")]
def test_globals(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let saved = g_bodies
    let want_bump = bump(g_seven)
    let want_count = g_count
    let want_total = g_total
    nb_offset_momentum(g_bodies)
    let want_energy = nb_steps(g_seven * 10)
    g_bodies = saved
    g_count = 3
    g_total = 1.5
    jit_these(t,
                         ["bump", "nb_steps", "nb_offset_momentum", "nb_advance", "nb_energy",
                          "nb_scale"])
    t |> success(has_jit_fastpath(@@bump) && has_jit_fastpath(@@nb_steps),
                 "the kernels run native code")
    t |> equal(bump(g_seven), want_bump)
    t |> equal(g_count, want_count)
    t |> equal(g_total, want_total)
    nb_offset_momentum(g_bodies)
    t |> equal(nb_steps(g_seven * 10), want_energy)
    g_bodies = saved
    g_count = 3
    g_total = 1.5
    unsafe(remove_jit(@@nb_offset_momentum))
    unsafe(remove_jit(@@nb_advance))
    unsafe(remove_jit(@@nb_energy))
    unsafe(remove_jit(@@nb_scale))
    unsafe(remove_jit(@@bump))
    unsafe(remove_jit(@@nb_steps))
}

[test(description = "the particles kernel over a dynamic array of structs matches the interpreter, with and without the 16-byte float3 load")]
def test_particles(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var want <- make_particles(g_seven * 100)
    var got <- make_particles(g_seven * 100)
    sim_many(want, g_seven)
    jit_these(t, ["sim", "sim_ldu", "sim_many"])
    t |> success(has_jit_fastpath(@@sim) && has_jit_fastpath(@@sim_ldu)
                 && has_jit_fastpath(@@sim_many), "the kernels run native code")
    sim_many(got, g_seven)
    var same = true
    for (a, b in got, want) {
        same &&= a.position == b.position && a.velocity == b.velocity
    }
    t |> success(same, "every particle is where the interpreter put it")
    t |> equal(got[length(got) - 1].position, float3(713., 728., 743.))
    got |> resize(3)
    t |> equal(length(got), 3, "the array is unlocked after the loops")
    unsafe(remove_jit(@@sim))
    unsafe(remove_jit(@@sim_ldu))
    unsafe(remove_jit(@@sim_many))
}

[test(description = "a dynamic array is indexed with a check against its size, its length is read, and a return from inside a loop over it leaves it unlocked")]
def test_dynamic_array(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var a <- [1, 2, 3, 4, 5]
    var b <- [1, 2, 3, 4, 5]
    let want_sum = running_sum(a, 5)
    let want_at = find_first(a, 10)
    jit_these(t, ["running_sum", "find_first"])
    t |> equal(running_sum(b, 5), want_sum)
    t |> equal(want_sum, 20)
    t |> equal(b[4], 15)
    t |> equal(find_first(b, 10), want_at)
    t |> equal(want_at, 3)
    t |> equal(find_first(b, -5), -1)
    b |> push(7)
    t |> equal(length(b), 6, "the array is unlocked after a return from inside the loop")
    var caught = false
    try {
        running_sum(b, 7)
    } recover {
        caught = true
    }
    t |> success(caught, "an index at the size reached the check")
    unsafe(remove_jit(@@running_sum))
    unsafe(remove_jit(@@find_first))
}

[test(description = "the eight queens search recurses over a local fixed array, counts in a global and finds the 92 solutions")]
def test_queen(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    t |> equal(queens(), 92)
    jit_these(t, ["isplaceok", "addqueen", "queens"])
    t |> success(has_jit_fastpath(@@isplaceok) && has_jit_fastpath(@@addqueen)
                 && has_jit_fastpath(@@queens), "the kernels run native code")
    g_solutions = -1
    t |> equal(queens(), 92)
    t |> equal(g_solutions, 92)
    unsafe(remove_jit(@@isplaceok))
    unsafe(remove_jit(@@addqueen))
    unsafe(remove_jit(@@queens))
}

[test(description = "the sha256 block function with rotates, shifts, a raw pointer and a global table of constants gives the interpreter's hash")]
def test_sha256(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var msg <- [for (i in range(g_seven * 16)); 0x2e2e2e2eu + uint(i) * 2654435761u]
    let want = sha_blocks(msg)
    let want_shifts = shifts(-g_seven * 1000, g_au, 3, g_b64)
    jit_these(t, ["digest_block", "shifts"])
    t |> success(has_jit_fastpath(@@digest_block) && has_jit_fastpath(@@shifts),
                 "the kernels run native code")
    let got = sha_blocks(msg)
    for (a, b in got, want) {
        t |> equal(a, b)
    }
    t |> success(got[0] != 0x6a09e667u, "the hash moved")
    t |> equal(shifts(-g_seven * 1000, g_au, 3, g_b64), want_shifts)
    unsafe(remove_jit(@@digest_block))
    unsafe(remove_jit(@@shifts))
}

[test(description = "an index through a null raw pointer raises the interpreter's panic")]
def test_null_pointer(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["peek_at"])
    t |> equal(peek_at(unsafe(addr(g_ints[0])), 2), g_ints[2] + g_ints[0])
    var caught = false
    try {
        peek_at(null, 1)
    } recover {
        caught = true
    }
    t |> success(caught, "the null pointer reached the check")
    unsafe(remove_jit(@@peek_at))
}

[test(description = "hint(unsafe_range_check = false) keeps the bounds check of an element read")]
def test_range_hint_off(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["hint_off_pick"])
    t |> equal(hint_off_pick(g_ints, 1), g_ints[1])
    var caught = false
    try {
        hint_off_pick(g_ints, g_seven)
    } recover {
        caught = true
    }
    t |> success(caught, "the bad index reached its check")
    unsafe(remove_jit(@@hint_off_pick))
}

[test(description = "hint(unsafe_range_check) leaves a field read with no null check, and = false keeps it")]
def test_range_hint(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let checked <- compiled(t, ["first_x"])
    let hinted <- compiled(t, ["hinted_first_x"])
    t |> success(length(hinted.a.code) < length(checked.a.code), "the hinted read is shorter")
    jit_these(t, ["hint_off_first_x"])
    var caught = false
    try {
        hint_off_first_x(null)
    } recover {
        caught = true
    }
    t |> success(caught, "the null pointer reached its check")
    unsafe(remove_jit(@@hint_off_first_x))
}

[test(description = "the treap kernel walks struct pointers, allocates nodes with new, and deletes them through a call into the interpreter")]
def test_tree(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var tree : Node?
    let want = tree_run(tree, g_seven * 3000)
    unsafe {
        delete tree
    }
    var prog = JitProgram()
    jit_globals(prog, this_context())
    var reasons : table<string; string>
    for (
         name in ["tree_merge", "tree_split", "tree_has", "tree_insert", "tree_erase", "tree_run",
                  "first_x"]) {
        this_module() |> for_each_function(name) $(fun) {
            reasons |> insert(name, jit_function(prog, fun))
        }
    }
    for (
         name in ["tree_merge", "tree_split", "tree_has", "tree_insert", "tree_erase", "tree_run",
                  "first_x"]) {
        t |> equal(reasons?[name] ?? "missing", "", name)
    }
    jit_install(prog, this_context())
    t |> success(has_jit_fastpath(@@tree_run) && has_jit_fastpath(@@tree_has)
                 && has_jit_fastpath(@@tree_split), "the kernels run native code")
    t |> success(has_jit_fastpath(@@tree_insert) && has_jit_fastpath(@@tree_erase),
                 "insert and erase run native code too")
    var other : Node?
    t |> equal(tree_run(other, g_seven * 3000), want)
    t |> success(want > 0, "some lookups found their value")
    var caught = false
    try {
        first_x(null)
    } recover {
        caught = true
    }
    t |> success(caught, "a field of a null pointer reached the check")
    unsafe {
        delete other
    }
    unsafe(remove_jit(@@tree_merge))
    unsafe(remove_jit(@@tree_split))
    unsafe(remove_jit(@@tree_has))
    unsafe(remove_jit(@@tree_insert))
    unsafe(remove_jit(@@tree_erase))
    unsafe(remove_jit(@@tree_run))
    unsafe(remove_jit(@@first_x))
}

[test(description = "a struct literal builds in place, and a function that does not compile is rolled back and reached through the interpreter; the calls it made to a function compiled later are forgotten, and the calls made before it and after it still land")]
def test_struct_literal_and_fallback(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = make_particle(g_v3a, g_v3b, g_fa)
    let want_calls = calls_interpreted(g_seven)
    var prog = JitProgram()
    //! a function that fails gives back the padding ahead of it too
    prog.function_align = 64
    jit_globals(prog, this_context())
    var size_before = 0
    var size_after = 0
    this_module() |> for_each_function("make_particle") $(fun) {
        t |> equal(jit_function(prog, fun), "", "make_particle")
    }
    this_module() |> for_each_function("uses_a_string") $(fun) {
        size_before = length(prog.a.code)
        t |> success(!empty(jit_function(prog, fun)), "a string builder does not compile")
        size_after = length(prog.a.code)
    }
    t |> equal(size_after, size_before, "the failed function left no bytes in the blob")
    this_module() |> for_each_function("calls_interpreted") $(fun) {
        t |> equal(jit_function(prog, fun), "", "calls_interpreted")
    }
    let code = jit_install(prog, this_context())
    t |> success(has_jit_fastpath(@@calls_interpreted) && !has_jit_fastpath(@@uses_a_string),
                 "the caller is native and its callee is not")
    t |> equal(make_particle(g_v3a, g_v3b, g_fa), want)
    t |> equal(calls_interpreted(g_seven), want_calls)
    t |> equal(want_calls, 1027)
    unsafe(remove_jit(@@make_particle))
    unsafe(remove_jit(@@calls_interpreted))
    var late = JitProgram()
    jit_globals(late, this_context())
    jit_into(t, late, ["calls_early_first"])
    this_module() |> for_each_function("calls_early_and_fails") $(fun) {
        t |> success(!empty(jit_function(late, fun)), "a string builder does not compile")
        t |> success(late.a.call_end <= length(late.a.code),
                     "the end of its last call is forgotten")
    }
    jit_into(t, late, ["calls_early_after", "called_early"])
    jit_install(late, this_context())
    t |> success(has_jit_fastpath(@@calls_early_first) && has_jit_fastpath(@@calls_early_after)
        && has_jit_fastpath(@@called_early), "the three that compile run native code")
    t |> equal(calls_early_first(g_seven), 27)
    t |> equal(calls_early_after(g_seven), 203)
    t |> equal(calls_early_and_fails(g_seven), 2)
    unsafe(remove_jit(@@calls_early_first))
    unsafe(remove_jit(@@calls_early_after))
    unsafe(remove_jit(@@called_early))
}

[test(description = "the dictionary kernel counts strings in a table through the runtime's table index, and an int-keyed table reads and writes in place")]
def test_dict(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let words <- make_words(g_seven * 100)
    var want_tab, got_tab : table<string; int>
    var want_hist, got_hist : table<int; int>
    let want = dict(want_tab, words)
    let want_total = histogram(want_hist, g_seven * 10)
    jit_these(t, ["dict", "histogram"])
    t |> success(has_jit_fastpath(@@dict) && has_jit_fastpath(@@histogram),
                 "the kernels run native code")
    t |> equal(dict(got_tab, words), want)
    t |> success(want > 1, "some word repeats")
    t |> equal(length(got_tab), length(want_tab))
    for (k, v in keys(want_tab), values(want_tab)) {
        t |> equal(got_tab?[k] ?? -1, v, k)
    }
    t |> equal(dict(got_tab, words), want, "clear emptied the table before the second count")
    t |> equal(histogram(got_hist, g_seven * 10), want_total)
    for (k, v in keys(want_hist), values(want_hist)) {
        t |> equal(got_hist?[k] ?? -1, v)
    }
    unsafe(remove_jit(@@dict))
    unsafe(remove_jit(@@histogram))
}

[test(description = "a block literal compiles to native code that reaches its function's locals and arguments; the runtime's sort and both jitted and interpreted callers invoke it")]
def test_blocks(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var want <- [for (i in range(g_seven * 30)); (i * 7919 + 13) % 1009]
    var got := want
    sort_down(want)
    let want_apply = use_apply(g_seven)
    t |> equal(want_apply, 8505)
    for (names in [["sort_down", "use_apply", "apply_to"], ["use_apply"], ["apply_to"]]) {
        jit_these(t, names)
        t |> equal(use_apply(g_seven), want_apply, "with {names} native")
        if (length(names) == 3) {
            sort_down(got)
            var same = length(got) == length(want)
            for (a, b in got, want) {
                same &&= a == b
            }
            t |> success(same && got[0] >= got[1] && got[1] >= got[length(got) - 1],
                         "the array is sorted downward as the interpreter sorts it")
            unsafe(remove_jit(@@sort_down))
        }
        if (names |> has_value("use_apply")) {
            unsafe(remove_jit(@@use_apply))
        }
        if (names |> has_value("apply_to")) {
            unsafe(remove_jit(@@apply_to))
        }
    }
}

[export, sideeffects]
def rotor_mul(a, b : float4) : float4 => abi_rotor_value(abi_rotor(a) * abi_rotor(b))

[export, sideeffects]
def rotor_and_assign(a, b : float4) : float4 {
    var r = abi_rotor(a)
    r &&= abi_rotor(b)
    return abi_rotor_value(r)
}

[export, sideeffects]
def rotor_conjugate(a : float4) : float4 => abi_rotor_value(-abi_rotor(a))

[export, sideeffects]
def rotor_same(a, b : float4) : bool => abi_rotor(a) == abi_rotor(b)

[export, sideeffects]
def bool_and_rotor(a : bool; b : float4) : bool => a && abi_rotor(b)

[export, sideeffects]
def bool_or_rotor(a : bool; b : float4) : bool => a || abi_rotor(b)

struct OrderProbe {
    x : int
}

var g_probe_x = 1
var g_probe_left = true

[sideeffects]
def operator *(a, b : OrderProbe) : int {
    g_probe_x = 10
    return a.x * b.x
}

[export, sideeffects]
def read_before_call(a, b : OrderProbe) : int => g_probe_x + (a * b)

[sideeffects]
def operator +(var a : int&; b : OrderProbe) : int {
    a += b.x
    return a
}

[sideeffects]
def operator &&(var a : bool&; b : OrderProbe) : bool {
    a = a != (b.x == 2)
    return a
}

[sideeffects]
def write_probes() : OrderProbe {
    g_probe_x = 10
    g_probe_left = false
    return OrderProbe(x = 2)
}

[export, sideeffects]
def add_to_place() : int => g_probe_x + write_probes()

[export, sideeffects]
def and_with_place() : bool => g_probe_left && write_probes()

[sideeffects]
def clear_probe_left() : float4 {
    g_probe_left = false
    return float4(1.)
}

[export, sideeffects]
def and_after_clear() : bool => g_probe_left && abi_rotor(clear_probe_left())

[export, sideeffects]
def or_after_clear() : bool => g_probe_left || abi_rotor(clear_probe_left())

[export, sideeffects]
def clock_apart(a, b : clock) : double => a - b

[test(description = "an operator on a handled type calls the function the host bound to it")]
def test_handled_operator(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let later = clock(int64(g_seven) * 100l)
    let earlier = clock(int64(g_seven))
    let want = clock_apart(later, earlier)
    jit_these(t, ["clock_apart"])
    t |> success(has_jit_fastpath(@@clock_apart), "clock_apart runs native code")
    t |> equal(clock_apart(later, earlier), want)
    unsafe(remove_jit(@@clock_apart))
}

[test(description = "an operator that takes its left operand by reference changes the variable itself, with what the right operand wrote to it")]
def test_operator_on_a_place(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["add_to_place", "and_with_place"])
    g_probe_x = 1
    t |> equal(add_to_place(), 12)
    t |> equal(g_probe_x, 12)
    g_probe_left = true
    t |> equal(and_with_place(), true)
    t |> equal(g_probe_left, true)
    unsafe(remove_jit(@@add_to_place))
    unsafe(remove_jit(@@and_with_place))
}

[test(description = "*, &&=, unary - and == on a handled type over float4 call the host's functions, not lane math")]
def test_handled_vector_operators(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let a = float4(1., 2., 3., float(g_seven))
    let b = float4(-4., 5., 6., float(g_seven))
    let product = rotor_mul(a, b)
    let conjugate = rotor_conjugate(a)
    t |> equal(conjugate, float4(-1., -2., -3., 7.))
    t |> success(rotor_same(a, b), "the host compares w alone")
    t |> equal(rotor_and_assign(a, b), product)
    jit_these(t, ["rotor_mul", "rotor_and_assign", "rotor_conjugate", "rotor_same"])
    t |> equal(rotor_mul(a, b), product)
    t |> equal(rotor_and_assign(a, b), product)
    t |> equal(rotor_conjugate(a), conjugate)
    t |> success(rotor_same(a, b), "native code calls the host's ==")
    unsafe(remove_jit(@@rotor_mul))
    unsafe(remove_jit(@@rotor_and_assign))
    unsafe(remove_jit(@@rotor_conjugate))
    unsafe(remove_jit(@@rotor_same))
}

[test(description = "&& and || with a handled operand call the host's function for either value of the left one")]
def test_handled_logic_operators(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let b = float4(float(g_seven))
    jit_these(t, ["bool_and_rotor", "bool_or_rotor"])
    for (a in [g_zero != 0, g_zero == 0]) {
        t |> equal(bool_and_rotor(a, b), !a, "&& of {a}")
        t |> equal(bool_or_rotor(a, b), !a, "|| of {a}")
    }
    unsafe(remove_jit(@@bool_and_rotor))
    unsafe(remove_jit(@@bool_or_rotor))
}

[test(description = "the left operand is read before the call on its right writes it, as in the interpreter: under the language's + and under the host's && and ||")]
def test_operator_call_order(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let a = OrderProbe(x = 1)
    let b = OrderProbe(x = 2)
    g_probe_x = 1
    let want = read_before_call(a, b)
    jit_these(t, ["read_before_call", "and_after_clear", "or_after_clear"])
    g_probe_x = 1
    t |> equal(read_before_call(a, b), want)
    g_probe_left = true
    t |> equal(and_after_clear(), false, "the host's && takes the left value of before the call")
    g_probe_left = true
    t |> equal(or_after_clear(), false, "the host's || takes the left value of before the call")
    unsafe(remove_jit(@@read_before_call))
    unsafe(remove_jit(@@and_after_clear))
    unsafe(remove_jit(@@or_after_clear))
}

[test(description = "a for over a 64-bit range and over an unsigned range counts as the interpreter does, past the signed 32-bit limit too")]
def test_wide_ranges(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = wide_ranges(int64(g_seven) * 10l, g_bu)
    let want_empty = wide_ranges(-int64(g_seven), uint(g_zero))
    jit_these(t, ["wide_ranges"])
    t |> equal(wide_ranges(int64(g_seven) * 10l, g_bu), want)
    t |> equal(wide_ranges(-int64(g_seven), uint(g_zero)), want_empty)
    t |> equal(want_empty, 14305l,
               "empty ranges ran no iterations, and the range past 2^31 ran five")
    unsafe(remove_jit(@@wide_ranges))
}

[test(description = "a string that dies in the call consuming it is built in the context's buffer, and the count of its characters matches the interpreter")]
def test_temp_string(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let nums <- [for (i in range(g_seven * 20)); float(i) * 1.25 - 3.5]
    let want = digits(nums)
    jit_these(t, ["digits"])
    t |> success(has_jit_fastpath(@@digits), "digits runs native code")
    t |> equal(digits(nums), want)
    t |> success(want > length(nums), "every number printed at least two characters")
    unsafe(remove_jit(@@digits))
}

[test(description = "the compound assignments of integers multiply, divide, take the remainder, shift and rotate in place as the interpreter does")]
def test_assign_ops(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = assign_ops(-g_seven * 1000, g_au, g_a64)
    let want_other = assign_ops(g_seven * 12345, g_bu, g_b64)
    jit_these(t, ["assign_ops"])
    t |> equal(assign_ops(-g_seven * 1000, g_au, g_a64), want)
    t |> equal(assign_ops(g_seven * 12345, g_bu, g_b64), want_other)
    unsafe(remove_jit(@@assign_ops))
}

[test(description = "string constants are returned and stored, assert and verify raise on a false condition, and memzero and a non-plain struct local work in place")]
def test_strings_asserts_memzero(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["pick_name", "checked_half", "reset_named"])
    t |> success(has_jit_fastpath(@@pick_name) && has_jit_fastpath(@@checked_half)
                 && has_jit_fastpath(@@reset_named), "the functions run native code")
    t |> equal(pick_name(g_seven), "positive")
    t |> equal(pick_name(-g_seven), "negative")
    t |> success(empty(pick_name(g_zero)))
    t |> equal(checked_half(g_seven * 2), g_seven)
    for (bad in fixed_array(g_seven, 100)) {
        var caught = false
        try {
            checked_half(bad)
        } recover {
            caught = true
        }
        t |> success(caught, "{bad} reached the check")
    }
    var n <- Named(name = "old", count = g_seven - 2, tags <- [1, 2])
    t |> equal(reset_named(n), g_seven)
    t |> equal(n.count, g_seven * 2)
    t |> equal(n.name, "reset")
    t |> equal(length(n.tags), 0)
    unsafe(remove_jit(@@pick_name))
    unsafe(remove_jit(@@checked_half))
    unsafe(remove_jit(@@reset_named))
}

[test(description = "a struct is returned by value from native and interpreted callees, built in place or copied, and a move leaves its source zeroed")]
def test_by_value_results(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = build_bodies(g_fa)
    for (
         names in [["make_body", "heavier", "build_bodies", "swap_ints", "collect"],
                   ["build_bodies"], ["make_body", "heavier"]]) {
        jit_these(t, names)
        t |> equal(build_bodies(g_fa), want, "with {names} native")
        let b = make_body(g_fa, g_v3a)
        t |> equal(b.mass, g_fa)
        t |> equal(b.x, g_v3a)
        t |> equal(b.v, float3(0.))
        var x = 3
        var y = g_seven
        swap_ints(x, y)
        t |> success(x == g_seven && y == 3, "the two integers changed places")
        var squares <- collect(g_seven)
        t |> equal(length(squares), g_seven)
        t |> equal(squares[g_seven - 1], 36)
        delete squares
        t |> equal(last_of_cloned(g_seven), 36, "the interpreter takes a native by-value result " +
            "from the address the call returns")
        for (name in names) {
            if (name == "make_body") {
                unsafe(remove_jit(@@make_body))
            } elif (name == "heavier") {
                unsafe(remove_jit(@@heavier))
            } elif (name == "build_bodies") {
                unsafe(remove_jit(@@build_bodies))
            } elif (name == "collect") {
                unsafe(remove_jit(@@collect))
            } else {
                unsafe(remove_jit(@@swap_ints))
            }
        }
    }
}

[test(description = "a program compiled with dump on maps every byte of its code - functions, a block body, check stubs, a thunk, texts - and the map reads back from its text")]
def test_map(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var quiet = JitProgram()
    jit_globals(quiet, this_context())
    this_module() |> for_each_function("fibR") $(fun) {
        t |> equal(jit_function(quiet, fun), "", "fibR")
    }
    t |> equal(length(quiet.map), 0, "no rows are kept without dump")
    var prog = JitProgram()
    prog.dump = true
    jit_globals(prog, this_context())
    jit_into(t, prog, ["fibR", "use_apply", "pick_name", "checked_half"])
    let code = jit_install(prog, this_context())
    var map <- jit_map(prog, code, "tests/test_jit_x64.das")
    t |> equal(map.rows[0].offset, 0)
    t |> success(map.rows[0].kind == MapKind.func && map.rows[0].name |> ends_with("fibR"),
                 "the first row is the first function compiled")
    t |> success(map.rows[0].at |> find("test_jit_x64.das:") >= 0,
                 "a function row carries its file and line")
    var counts : int[9]
    var covered = 0
    for (row in map.rows) {
        counts[int(row.kind)] ++
        covered += stands_alone(row.kind) ? row.size : 0
    }
    t |> equal(covered, map.size, "the rows that stand alone cover the code with no gap")
    t |> equal(counts[int(MapKind.func)], 4)
    t |> equal(counts[int(MapKind.body)], 1)
    t |> equal(counts[int(MapKind.resume)], 1)
    t |> equal(counts[int(MapKind.thunk)], 1,
               "apply_to did not compile here, so its call goes through a thunk")
    t |> equal(counts[int(MapKind.wrapper)], 4,
               "each function has the entry the interpreter calls beside its own")
    t |> success(counts[int(MapKind.stub)] >= 2 && counts[int(MapKind.text)] >= 2,
                 "checks and texts have rows")
    let body = find_index_if(map.rows) $(row) => row.kind == MapKind.body
    t |> success(map.rows[owner_of(map, body)].name |> ends_with("use_apply"),
                 "the block body belongs to the function that makes the block")
    t |> equal(row_at(map, map.rows[body].offset + 1), body)
    t |> equal(row_at(map, map.size), -1)
    let back <- parse_map(map_text(map))
    t |> equal(back.error, "")
    t |> success(back.base == map.base && back.size == map.size && back.source == map.source,
                 "the header reads back")
    t |> equal(length(back.rows), length(map.rows))
    for (a, b in back.rows, map.rows) {
        t |> success(a.offset == b.offset && a.size == b.size && a.kind == b.kind
                     && a.name == b.name && a.at == b.at, "row {b.name} reads back")
    }
    t |> success(length(map.externs) >= 2 && length(back.externs) == length(map.externs),
                 "the runtime addresses read back")
    t |> equal(back.externs?[intptr(get_jit_call_or_fastcall())] ?? "", "jit_call_or_fastcall")
    t |> equal(parse_map("nothing").error, "not a jit_x64 map")
    unsafe {
        remove_jit(@@fibR)
        remove_jit(@@use_apply)
        remove_jit(@@pick_name)
        remove_jit(@@checked_half)
    }
}

[test(description = "variant literals, `is` and `as` compile to the interpreter's answers, and `as` on another case raises the interpreter's panic")]
def test_variants(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = shapes_total(g_seven * 3)
    for (
         names in [["shape_area", "make_shape", "shapes_total", "wrong_case"], ["shape_area"],
                   ["make_shape"], ["shapes_total"]]) {
        jit_these(t, names)
        t |> equal(shapes_total(g_seven * 3), want, "with {names} native")
        t |> equal(shape_area(make_shape(3, g_fa)), 3., "the named case holds its string")
        var caught = false
        try {
            wrong_case(g_fa)
        } recover {
            caught = true
        }
        t |> success(caught, "`as` on a case the variant does not hold reached the check")
        for (name in names) {
            if (name == "shape_area") {
                unsafe(remove_jit(@@shape_area))
            } elif (name == "make_shape") {
                unsafe(remove_jit(@@make_shape))
            } elif (name == "shapes_total") {
                unsafe(remove_jit(@@shapes_total))
            } else {
                unsafe(remove_jit(@@wrong_case))
            }
        }
    }
}

[test(description = "the true exit of `||` survives its value moving to the frame: a negated right side under a `?:` condition")]
def test_or_spilled(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["or_not"])
    for (a in [false, true]) {
        for (b in [false, true]) {
            t |> equal(or_not(a, b, 3, g_seven), a || !b ? 3 : g_seven, "{a} || !{b}")
        }
    }
    unsafe(remove_jit(@@or_not))
}

[test(description = "under daslang -jit a string builder and a builtin that reads its arguments' types are native code and print what the interpreter prints")]
def test_string_builder(t : T?) {
    if (!jit_enabled() || !host_is_x64()) {
        t |> skip("runs when the suite itself runs under daslang -jit on an x86-64 host")
        return
    }
    t |> success(has_jit_fastpath(@@describe_shape), "describe_shape runs native code")
    t |> equal(describe_shape(g_seven, g_fa, "box"), "box #7: {g_fa} {float2(g_fa, g_fa)} true!")
    t |> equal(describe_shape(0, 0.5, ""), " #0: 0.5 0.5,0.5 false!")
    t |> success(has_jit_fastpath(@@written), "written runs native code")
    t |> equal(written(g_seven, 0.5, "n"), "n7: 0.5,-0.5true")
}

[test(description = "integers of 8 and 16 bits, enumerations, bitfields and every scalar cast compile to the interpreter's answers")]
def test_narrow_and_casts(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let bytes <- [1u8, 200u8, 255u8]
    let shorts <- [int16(-2), int16(300)]
    let want_casts = casts(-1234567, 4000000000u, -9876543210l, 18000000000000000000ul, 123.75,
                           200.5lf, 15000000000000000000.lf, 12000000000000000000.)
    let want_lanes = lanes_from(g_seven, g_fa)
    jit_these(t,
                         ["narrow_sum", "narrow_store", "casts", "tint_weight", "lanes_from",
                          "knob_level"])
    t |> equal(narrow_sum(bytes, shorts), 67128l)
    var out <- [0u8, 0u8, 0u8, 0u8]
    narrow_store(out, 4660, 200.9)
    t |> success(out[0] == 52u8 && out[1] == 200u8 && out[2] == 204u8 && out[3] == 18u8,
                 "the bytes stored are {out}")
    t |> equal(
               casts(-1234567, 4000000000u, -9876543210l, 18000000000000000000ul, 123.75, 200.5lf,
                     15000000000000000000.lf, 12000000000000000000.), want_casts)
    t |> equal(tint_weight(Tint.green, Flags.armed | Flags.hot), 1317)
    t |> equal(tint_weight(Tint.red, Flags.ready), 32)
    t |> equal(tint_weight(Tint.blue, bitfield(0)), 276)
    t |> equal(lanes_from(g_seven, g_fa), want_lanes)
    t |> equal(lanes_from(2, 0.5), float4(3.5, 6.5, 9.5, 7.))
    t |> equal(knob_level(3), 217.5,
               "a struct literal runs the struct's initializer before its own fields")
    unsafe {
        remove_jit(@@narrow_sum)
        remove_jit(@@narrow_store)
        remove_jit(@@casts)
        remove_jit(@@tint_weight)
        remove_jit(@@lanes_from)
        remove_jit(@@knob_level)
    }
}

[test(description = "strings compare and join in the runtime with a null string as the empty one, and a for over several sources ends with the shortest")]
def test_strings_and_sources(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var numbers <- [1, 2, 3, 4, 5]
    let weights = fixed_array(10, 20, 30, 40)
    jit_these(t, ["joined", "pairs_sum"])
    t |> equal(joined("ab", "z", 3), "abz---")
    t |> equal(joined("x", "y", 2), "xyyy")
    t |> equal(joined("", "", 0), "empty")
    t |> equal(joined("", "", 2), "--")
    t |> equal(pairs_sum(numbers, weights, 3), 151,
               "three sources stop at the range, two at the unsigned range")
    t |> equal(pairs_sum(numbers, weights, g_seven), 314, "the fixed array of four is the shortest")
    t |> equal(pairs_sum(numbers, fixed_array(400, 400, 400, 400), g_seven), -1201,
               "a return from inside the loop")
    numbers |> push(6)
    t |> equal(length(numbers), 6,
               "the return from inside the loop unlocked the array: it takes a push")
    unsafe {
        remove_jit(@@joined)
        remove_jit(@@pairs_sum)
    }
}

[test(description = "a function address, invoke of a function and of a lambda, a tuple field and delete of a pointer and of a lambda compile to the interpreter's answers")]
def test_functions_and_lambdas(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t,
                         ["twice", "call_through", "pick_and_call", "drop_pair", "Counter`gain",
                          "Counter`gain_twice"])
    let bias = g_seven
    var add_bias <- @capture(= bias)(x : int) : int {
        return x + bias
    }
    t |> equal(call_through(@@twice, add_bias, 5), 1210)
    t |> equal(pick_and_call(21), 42)
    t |> equal(pick_and_call(-3), 2)
    var caught = false
    let none : function<(x : int) : int>
    try {
        call_through(none, add_bias, 1)
    } recover {
        caught = true
    }
    t |> success(caught, "invoke of a null function reached the check")
    var counter = new Counter()
    t |> equal(counter->gain_twice(3), 9, "a method called from a method is read from the object")
    t |> equal(counter.total, 6)
    var p = new Pair(first = (a = 3, b = 0.5), count = 1)
    t |> equal(drop_pair(p, add_bias), 3.5)
    t |> success(p == null && add_bias == null, "both were left null")
    t |> equal(drop_pair(p, add_bias), -1., "deleting null does nothing")
    unsafe {
        remove_jit(@@twice)
        remove_jit(@@call_through)
        remove_jit(@@pick_and_call)
        remove_jit(@@drop_pair)
        remove_jit(@@Counter`gain)
        remove_jit(@@Counter`gain_twice)
    }
}

[test(description = "key_exists, a set insert, erase, ?[], ??, ?as and reinterpret compile to the interpreter's answers, and a copy of a struct holding a string copies its bytes")]
def test_tables_and_nulls(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["table_ops", "or_default", "shape_radius", "bits_of_float"])
    var tab <- { "one" => 1, "two" => 2 }
    var seen : table<int>
    t |> equal(table_ops(tab, seen, "two", g_seven), 10702011)
    t |> success(!key_exists(tab, "two") && key_exists(seen, g_seven) && length(seen) == 2,
                 "the key left the table and two went into the set")
    t |> equal(table_ops(tab, seen, "two", g_seven), 695010)
    var three = 3
    var half = 0.25
    unsafe {
        t |> equal(or_default(addr(three), addr(half), 9), 3.25)
        t |> equal(or_default(null, null, 9), 9.5)
        var round = Shape(circle = 2.)
        var square = Shape(box = float2(1., 1.))
        t |> equal(shape_radius(round, addr(round)), 22.)
        t |> equal(shape_radius(square, null), -21.)
        t |> equal(shape_radius(round, addr(square)), -18.)
    }
    var a = Tagged(name = "a")
    var b = Tagged(name = "b", pair = (a = g_seven, b = "seven"))
    t |> equal(bits_of_float(1., a, b), 0x3f800000)
    t |> success(a.name == "b" && a.pair.a == g_seven && a.pair.b == "seven",
                 "the struct was copied whole")
    unsafe {
        remove_jit(@@table_ops)
        remove_jit(@@or_default)
        remove_jit(@@shape_radius)
        remove_jit(@@bits_of_float)
    }
}

[test(description = "tuple and fixed array literals, new of a struct with a literal and of a class with a constructor, and a C function's result built in memory compile to the interpreter's answers")]
def test_literals_and_new(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want_line = here_line()
    jit_these(t,
                         ["Meter`span", "meter_span", "literals", "here_line", "big_move",
                          "make_wide", "reassign"])
    t |> equal(meter_span(30), 70)
    t |> equal(literals(g_seven, "abc"), 51)
    t |> equal(here_line(), want_line)
    t |> equal(reassign(g_seven), 36,
               "a literal and a call result assigned to a variable are built in the variable")
    t |> equal(reassign(0), 1)
    var hundred : int[100]
    for (i in range(100)) {
        hundred[i] = i * 3
    }
    var landed : array<int>
    t |> equal(big_move(hundred, landed), 297, "a pointer cast to a fixed array is the memory it " +
        "points at, and the moved source is zeroed")
    t |> success(landed[1] == 3 && landed[50] == 150 && hundred[0] == 0 && hundred[50] == 0,
                 "400 bytes moved in a loop")
    unsafe {
        remove_jit(@@Meter`span)
        remove_jit(@@meter_span)
        remove_jit(@@literals)
        remove_jit(@@here_line)
        remove_jit(@@big_move)
        remove_jit(@@make_wide)
        remove_jit(@@reassign)
    }
}

[test(description = "a for over a string, an iterator and counted sources together steps each source in its turn and ends with the shortest, a return from inside the loop included")]
def test_iterators(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let numbers <- [5, 6, 7, 8]
    let want = walk_sources("abcde", numbers, g_seven)
    let want_short = walk_sources("ab", numbers, 2)
    let want_none = walk_sources("", numbers, 0)
    jit_these(t, ["walk_sources"])
    t |> equal(walk_sources("abcde", numbers, g_seven), want)
    t |> equal(want, 1442)
    t |> equal(walk_sources("ab", numbers, 2), want_short)
    t |> equal(walk_sources("", numbers, 0), want_none)
    t |> equal(walk_sources("abcde", numbers, 1000), -1,
               "a return from inside a loop over two iterators")
    unsafe(remove_jit(@@walk_sources))
}

[test(description = "a block inside a block reads the outer block's argument, and a finally section runs on every way out of a function with its result kept")]
def test_blocks_and_finally(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    for (
         names in [["apply_to", "nested_blocks", "with_finally", "body_with_finally"],
                   ["nested_blocks", "with_finally", "body_with_finally"]]) {
        jit_these(t, names)
        t |> equal(nested_blocks(3, 0.5), 31.5, "with {names} native")
        g_final = 0
        t |> equal(with_finally(g_seven), 14)
        t |> equal(g_final, g_seven)
        t |> equal(with_finally(1), 1)
        t |> equal(g_final, g_seven + 1)
        let b = body_with_finally(3)
        t |> success(b.mass == 3. && g_final == g_seven + 101,
                     "a result built in memory outlives the finally section")
        for (name in names) {
            if (name == "apply_to") {
                unsafe(remove_jit(@@apply_to))
            } elif (name == "nested_blocks") {
                unsafe(remove_jit(@@nested_blocks))
            } elif (name == "with_finally") {
                unsafe(remove_jit(@@with_finally))
            } else {
                unsafe(remove_jit(@@body_with_finally))
            }
        }
    }
}

[test(description = "a dynamic array literal, delete of an object, a returned reference, ?? over a value in memory or a function value, a zero function value passed in the argument array and a variant's field by name compile to the interpreter's answers")]
def test_tail(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t,
                         ["Gauge`Gauge", "gauge_marks", "last_mark", "tagged_or", "tagged_pick",
                          "shape_fields", "guarded_rem", "mark_fn_or_none", "mark_fn_passed"])
    t |> equal(gauge_marks(g_seven), 309)
    var marks <- [Tagged(name = "first"), Tagged(name = "second", pair = (a = 2, b = ""))]
    last_mark(marks).name = "changed"
    t |> equal(marks[1].name, "changed", "the function returned the element itself")
    t |> equal(tagged_or(unsafe(addr(marks[1])), marks[0]), 9)
    t |> equal(tagged_or(null, marks[0]), 5)
    t |> equal(tagged_pick(true, marks[0], marks[1]), 5, "?: over values in memory picks the place")
    t |> equal(tagged_pick(false, marks[0], marks[1]), 7)
    t |> equal(mark_fn_or_none("twice"), -101, "a missing key gives the zero function")
    g_mark_fns |> insert("twice", @@mark_twice)
    t |> equal(mark_fn_or_none("twice"), 608)
    g_mark_fns |> clear()
    t |> success(mark_fn_passed(), "a zero function in the argument array is all eight bytes")
    t |> equal(shape_fields(Shape(box = float2(1.5, 2.5))), 4.)
    t |> equal(guarded_rem(g_seven, 4), 32, "a try that ran to its end")
    t |> equal(guarded_rem(g_seven, g_zero), -1009,
               "a panic in the try arm ran the recover arm, with the locals as the try left them")
    unsafe {
        remove_jit(@@Gauge`Gauge)
        remove_jit(@@gauge_marks)
        remove_jit(@@last_mark)
        remove_jit(@@tagged_or)
        remove_jit(@@tagged_pick)
        remove_jit(@@shape_fields)
        remove_jit(@@guarded_rem)
        remove_jit(@@mark_fn_or_none)
        remove_jit(@@mark_fn_passed)
    }
}

//! how many reads of 8 bytes into rax the code `name` compiles to
//! makes above its frame, where the caller left the parameters past
//! the registers, and through r11, the wrapper's argument array
def private whole_params_read(t : T?; name : string) : int {
    return places_in(t, name, host_features(), false) $(code : array<uint8>; at : int) {
        return false if (code[at] != 0x8bu8 || at + 2 >= length(code))
        let rex = code[at - 1]
        let modrm = code[at + 1]
        return ((rex == 0x48u8 && modrm == 0x45u8 && uint(code[at + 2]) - 0x10u < 0x70u)
            || (rex == 0x49u8 && (modrm == 0x43u8 || modrm == 0x83u8)))
    }
}

[test(description = "a parameter past the registers is read at the width the caller wrote it: of a bool, an int and a pointer that come on the stack the pointer alone is read as 8 bytes, by the function and by the wrapper the interpreter calls; the answers are the interpreter's, called from native code and from outside")]
def test_params_on_the_stack(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    t |> equal(whole_params_read(t, "late_params"), 2, "the pointer alone, in both entries")
    let cells = fixed_array(5, 7, 11)
    let p = unsafe(addr(cells[0]))
    let want = late_params_passed(g_seven)
    let want_one = late_params(3, g_seven, 2, 4, 5, 6, true, -9, p)
    jit_these(t, ["mark_twice", "late_params", "late_params_passed"])
    t |> equal(late_params_passed(g_seven), want)
    t |> equal(late_params(3, g_seven, 2, 4, 5, 6, true, -9, p), want_one)
    unsafe {
        remove_jit(@@mark_twice)
        remove_jit(@@late_params)
        remove_jit(@@late_params_passed)
    }
}

[test(description = "vectors of integers: constructors, lane-wise operators, shifts, swizzles in and out of order, equality and conversion to and from floats compile to the interpreter's answers")]
def test_int_vectors(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    g_seed = int4(1, 2, 3, 4)
    let want = ivec_mix(int4(1, -2, 3, 40000), int4(5, 6, -7, 8), g_seven,
                        uint3(1000u, 0x80000000u, 77u))
    let seed_after = g_seed
    g_seed = int4(1, 2, 3, 4)
    let want_same = ivec_mix(int4(9, 9, 9, 9), int4(9, 9, 9, 9), 2, uint3(1u, 2u, 3u))
    jit_these(t, ["lcg_step", "ivec_mix", "lanes_shifted"])
    g_seed = int4(1, 2, 3, 4)
    t |> equal(
               ivec_mix(int4(1, -2, 3, 40000), int4(5, 6, -7, 8), g_seven,
                        uint3(1000u, 0x80000000u, 77u)), want)
    t |> equal(g_seed, seed_after)
    g_seed = int4(1, 2, 3, 4)
    t |> equal(ivec_mix(int4(9, 9, 9, 9), int4(9, 9, 9, 9), 2, uint3(1u, 2u, 3u)), want_same)
    t |> equal(
               ivec_mix(int4(1, -2, 3, 40000), int4(5, 6, -7, 8), g_seven + 32,
                        uint3(1000u, 0x80000000u, 77u)) != 0, true)
    t |> equal(lanes_shifted(int2(-8, 16), -30 * g_seven / g_seven), int2(-2, 4),
               "a count past 31 is taken modulo 32")
    var seed = int4(7, 8, 9, 10)
    t |> equal(lcg_step(seed), 2097213)
    t |> equal(seed, int4(4029102, 4243115, 4457128, 4671141))
    unsafe {
        remove_jit(@@lcg_step)
        remove_jit(@@ivec_mix)
        remove_jit(@@lanes_shifted)
    }
}

[test(description = "the left side of an operator is read before a call on the right side runs, so a call that writes the variable does not change what was read")]
def test_left_read_first(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["bump_counter", "bump_named", "reads_before_call"])
    g_counter = 10
    g_ratio = 1.5
    var named = new Named(count = 1)
    t |> equal(reads_before_call(named), 15297.,
               "10 + 5, then 15 * 2 - 1, then 1 < 101, then the ratio as it was after two calls")
    t |> equal(g_counter, 16)
    unsafe {
        delete named
        remove_jit(@@bump_counter)
        remove_jit(@@bump_named)
        remove_jit(@@reads_before_call)
    }
}

//! how many xmm registers the frames of `prog` save, each checked to
//! be one a callee keeps under Windows, saved in order, inside its
//! frame
def private xmm_saves_of(t : T?; prog : JitProgram) : int {
    var xmm_saves = 0
    for (frame in prog.unwind_frames) {
        xmm_saves += frame.xmm_saves
        var after = frame.alloc_at
        for (k in range(frame.xmm_saves)) {
            t |> success(frame.xmm_reg[k] >= 6 && frame.xmm_reg[k] <= 15,
                         "xmm{frame.xmm_reg[k]} is one a callee keeps")
            t |> success(frame.xmm_at[k] > after, "each save comes after the step before it")
            after = frame.xmm_at[k]
            t |> success(frame.xmm_off[k] >= 32 && (frame.xmm_off[k] & 15) == 0
                && frame.xmm_off[k] + 16 <= frame.alloc,
                         "a save sits in the frame, {frame.xmm_off[k]} of {frame.alloc} bytes " +
                "above rsp, at a multiple of 16")
        }
    }
    return xmm_saves
}

//! how many frames of `prog` are an entry the interpreter calls for a
//! native one: each pushes r12, rsi and rdi and takes the 32 bytes a
//! callee may write - with 16 more where it keeps the address of a
//! wide result, and the outgoing arguments where the native entry
//! reads parameters past its registers - every step where its record
//! says it is
def private wrappers_of(t : T?; prog : JitProgram) : int {
    var wrappers = 0
    for (frame in prog.unwind_frames) {
        continue if (frame.pushes == 0 || frame.push_reg[0] != 12)
        wrappers ++
        t |> success(frame.pushes == 3 && frame.push_reg[1] == 6 && frame.push_reg[2] == 7
            && frame.push_at[0] == 2 && frame.push_at[1] == 3 && frame.push_at[2] == 4
            && frame.alloc_at == (frame.alloc < 128 ? 8 : 11) && frame.alloc >= 32
            && (frame.alloc & 15) == 0,
                     "an entry the interpreter calls pushes r12, rsi and rdi, then takes " +
            "{frame.alloc} bytes, 32 or more in sixteens")
    }
    return wrappers
}

[test(description = "the kernels named here also compile for the Windows calling convention: the code is not run here, the emitter must only get through it. Every stretch of code names a frame that keeps the stack a multiple of 16 and the 32 bytes a callee may write; an entry C++ calls saves r12, rsi and rdi and a native entry none of them")]
def test_compiles_for_windows(t : T?) {
    var prog = JitProgram()
    prog.win64 = true
    jit_globals(prog, this_context())
    let names = fixed_array(
        "fibR", "fibI", "primes", "isprime", "odd_below", "mix64", "mixu", "negate", "flip",
        "int_rem", "fmix",
        "fsum", "fhalf", "fcalls", "classify", "mandel", "mandel_level", "v2mix", "exp_loop",
        "c_calls", "v3mix",
        "v3pass", "v3calls", "nb_offset_momentum", "nb_advance", "nb_energy", "nb_scale", "pick",
        "v3mix_ldu",
        "bump", "nb_steps", "sim", "sim_ldu", "sim_many", "running_sum", "find_first", "isplaceok",
        "addqueen",
        "queens", "digest_block", "shifts", "peek_at", "dict", "histogram", "wide_ranges", "digits",
        "assign_ops",
        "pick_name", "checked_half", "reset_named", "or_not", "narrow_sum", "narrow_store", "casts",
        "tint_weight",
        "lanes_from", "knob_level", "joined", "pairs_sum", "twice", "call_through", "pick_and_call",
        "drop_pair",
        "Counter`gain", "Counter`gain_twice", "table_ops", "or_default", "shape_radius",
        "bits_of_float",
        "Meter`span", "meter_span", "literals", "here_line", "big_move", "make_wide", "reassign",
        "walk_sources",
        "Gauge`Gauge", "gauge_marks", "last_mark", "tagged_or", "tagged_pick", "shape_fields",
        "guarded_rem",
        "lcg_step", "ivec_mix", "bump_counter", "bump_named", "reads_before_call", "sort_down",
        "use_apply", "apply_to",
        "make_body", "heavier", "build_bodies", "swap_ints", "collect", "shape_area", "make_shape",
        "shapes_total",
        "wrong_case", "nested_blocks", "with_finally", "body_with_finally")
    var compiled = 0
    for (name in names) {
        this_module() |> for_each_function(name) $(fun) {
            t |> equal(jit_function(prog, fun), "", name)
            compiled ++
        }
    }
    t |> equal(compiled, length(names))
    var last_end = 0
    var entries = 0
    var natives = 0
    t |> success(xmm_saves_of(t, prog) > 0,
                 "a function with a float in a register saves that register")
    for (r in prog.unwind_ranges) {
        t |> success(r.begin >= last_end && r.end >= r.begin,
            "the stretches of code follow one another: {r.begin}..{r.end} after {last_end}")
        last_end = r.end
        entries += r.entry ? 1 : 0
        let frame = prog.unwind_frames[r.frame]
        t |> success(((8 * frame.pushes + frame.alloc) & 15) == 8,
                     "the pushes and the frame of {frame.pushes} pushes and {frame.alloc} bytes " +
            "leave the stack a multiple of 16")
        continue if (frame.pushes == 0)
        t |> success(frame.alloc >= 32, "a frame keeps the 32 bytes a callee may write")
        var from_host = false
        var kept_for_host = 0
        for (k in range(frame.pushes)) {
            from_host ||= frame.push_reg[k] == 12
            kept_for_host += frame.push_reg[k] == 6 || frame.push_reg[k] == 7 ? 1 : 0
        }
        t |> equal(kept_for_host, from_host ? 2 : 0,
                   "an entry C++ calls saves r12, rsi and rdi; a native entry none of the three")
        natives += from_host ? 0 : 1
    }
    t |> equal(entries, length(prog.unwind_frames),
               "every frame has one stretch that starts with its prologue")
    t |> success(length(prog.unwind_frames) > compiled, "block bodies have frames of their own")
    let wrappers = wrappers_of(t, prog)
    t |> success(wrappers > 0 && natives >= wrappers,
                 "a function with a native entry has the interpreter's entry too")
}

[export, sideeffects]
def read_leaf(n : int) : int => n * 3 + 1

[export, sideeffects]
def read_and_return(n : int) : int => read_leaf(n)

[export, sideeffects]
def read_and_store(n : int) : int {
    var kept = read_leaf(n)
    var p = unsafe(addr(kept))
    (*p)++
    return kept
}

[export, sideeffects]
def read_and_compare(n : int) : int {
    if (read_leaf(n) == 22) {
        return 1
    }
    return 2
}

[export, sideeffects]
def read_and_keep(n : int) : int => read_leaf(n) + read_leaf(n + 1)

[export, sideeffects]
def read_after_a_fork(pick : bool; n : int) : int {
    let v = pick ? n : read_leaf(n)
    return v + 1
}

var g_read_sink = 0

[export, sideeffects]
def read_into_local(n : int) : int {
    var total = read_leaf(n)
    for (i in range(n)) {
        total += i
    }
    return total
}

[export, sideeffects]
def read_into_set_local(n : int) : int {
    var total = 0
    for (i in range(n)) {
        total += i
    }
    total = read_leaf(n)
    for (i in range(n)) {
        total += i
    }
    return total
}

[export, sideeffects]
def read_into_slot(n : int) : int {
    var kept = 0
    var p = unsafe(addr(kept))
    kept = read_leaf(n)
    (*p)++
    return kept
}

[export, sideeffects]
def read_and_compare_global(n : int) : int {
    if (g_read_sink == read_leaf(n)) {
        return 1
    }
    return 2
}

[export, sideeffects]
def read_none() : int => g_seven

[export, sideeffects]
def read_and_spill(n : int) : int => read_leaf(n) + read_none()

//! moves of a call's result, rax, into r8
def private result_moves_of(t : T?; name : string) : int =>
    moves_between(t, name, [0], [8])

[test(description = "the result of a call is read from rax by a return, a store or a compare that follows the call at once, with no move to another register; the second arm of a fork moves it once, into the register the arms share; a result that has to last past other code is moved - native answers equal the literals")]
def test_call_result_read_in_place(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    t |> equal(result_moves_of(t, "read_and_return"), 0, "a return reads rax")
    t |> equal(result_moves_of(t, "read_and_store"), 0, "a store reads rax")
    t |> equal(result_moves_of(t, "read_and_compare"), 0, "a compare reads rax")
    t |> equal(result_moves_of(t, "read_and_keep"), 2, "a result that lasts is moved")
    t |> equal(result_moves_of(t, "read_after_a_fork"), 1, "one move into the arms' register")
    t |> equal(result_moves_of(t, "read_into_local"), 0, "a new local in a register reads rax")
    t |> equal(result_moves_of(t, "read_into_set_local"), 0, "a set local in a register reads rax")
    t |> equal(result_moves_of(t, "read_into_slot"), 0, "a set local in memory reads rax")
    t |> equal(result_moves_of(t, "read_and_compare_global"), 0, "a compare with memory reads rax")
    t |> equal(result_moves_of(t, "read_and_spill"), 1,
               "a result saved for the next call leaves rax; the next one is moved")
    jit_these(t, ["read_leaf", "read_and_return", "read_and_store", "read_and_compare",
                             "read_and_keep", "read_after_a_fork", "read_into_local",
                             "read_into_set_local", "read_into_slot", "read_and_compare_global",
                             "read_none", "read_and_spill"])
    t |> equal(read_and_return(g_seven), 22)
    t |> equal(read_and_store(g_seven), 23)
    t |> equal(read_and_compare(g_seven), 1)
    t |> equal(read_and_compare(g_seven + 1), 2)
    t |> equal(read_and_keep(g_seven), 47)
    t |> equal(read_after_a_fork(true, g_seven), 8)
    t |> equal(read_after_a_fork(false, g_seven), 23)
    t |> equal(read_into_local(g_seven), 43)
    t |> equal(read_into_set_local(g_seven), 43)
    t |> equal(read_into_slot(g_seven), 23)
    g_read_sink = 22
    t |> equal(read_and_compare_global(g_seven), 1)
    t |> equal(read_and_compare_global(g_seven + 1), 2)
    t |> equal(read_and_spill(g_seven), 29)
    unsafe {
        remove_jit(@@read_into_local)
        remove_jit(@@read_into_set_local)
        remove_jit(@@read_into_slot)
        remove_jit(@@read_and_compare_global)
        remove_jit(@@read_none)
        remove_jit(@@read_and_spill)
        remove_jit(@@read_leaf)
        remove_jit(@@read_and_return)
        remove_jit(@@read_and_store)
        remove_jit(@@read_and_compare)
        remove_jit(@@read_and_keep)
        remove_jit(@@read_after_a_fork)
    }
}

var g_asked_a = 1000l
var g_asked_b = 7l

[export, sideeffects]
def asked_leaf(a, b : int64) : int64 => a * 10l + b

[export, sideeffects]
def asked_sums() : int64 => asked_leaf(g_asked_a + g_asked_b, g_asked_a - g_asked_b)

[export, sideeffects]
def asked_chains() : int64 =>
    asked_leaf(g_asked_a + g_asked_b + g_asked_a, g_asked_a - g_asked_b - g_asked_b)

var g_asked_bytes = fixed_array<uint8>(1u8, 2u8, 3u8, 4u8, 5u8, 6u8, 7u8, 8u8, 9u8, 10u8, 11u8,
                                       12u8)
var g_asked_ints : int?

[export, sideeffects]
def asked_two_bytes(a, b : uint8?) : int64 => int64(*a) * 10l + int64(*b)

[export, sideeffects]
def asked_casts() : int64 {
    unsafe {
        return asked_two_bytes(reinterpret<uint8?>(g_asked_ints + 1),
                               reinterpret<uint8?>(g_asked_ints + 2))
    }
}

[export, sideeffects]
def asked_four(a, b, c, d : int64) : int64 => a * 1000l + b * 100l + c * 10l + d

[export, sideeffects]
def asked_past_the_pool() : int64 =>
    asked_four(1l, 2l, g_asked_a + g_asked_b, g_asked_a / g_asked_b)

//! moves from r8 or r9 into rdi or rsi, the registers a native entry
//! takes its first two parameters in
def private argument_moves_of(t : T?; name : string) : int =>
    moves_between(t, name, [8, 9], [7, 6])

[test(description = "an argument of a native call is made in the register the callee takes it in: a sum of two globals, and a sum of three built on the sum of two, reach rdi and rsi with no move from another register; an argument that travels in rdx is made elsewhere, so a division for the next argument leaves it whole - native answers equal the literals")]
def test_argument_made_in_its_register(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    t |> equal(argument_moves_of(t, "asked_sums"), 0, "two sums")
    t |> equal(argument_moves_of(t, "asked_chains"), 0, "two sums of three")
    t |> equal(argument_moves_of(t, "asked_casts"), 0, "two sums, each cast to another pointer")
    let code = jit_these(t, ["asked_leaf", "asked_sums", "asked_chains", "asked_two_bytes",
                             "asked_casts", "asked_four", "asked_past_the_pool"])
    g_asked_ints = unsafe(addr<int?>(g_asked_bytes[0]))
    t |> equal(asked_sums(), 11063l)
    t |> equal(asked_casts(), 59l)
    t |> equal(asked_chains(), 21056l)
    t |> equal(asked_past_the_pool(), 11412l)
    unsafe {
        remove_jit(@@asked_leaf)
        remove_jit(@@asked_sums)
        remove_jit(@@asked_chains)
        remove_jit(@@asked_two_bytes)
        remove_jit(@@asked_casts)
        remove_jit(@@asked_four)
        remove_jit(@@asked_past_the_pool)
    }
}

//! how many loads of 16 unaligned bytes the code `name` compiles to
//! holds
def private wide_loads_of(t : T?; name : string) : int {
    return places_in(t, name, host_features(), false) $(code : array<uint8>; at : int) {
        //! movups xmm, m is 0f 10 with no f2, f3 or 66 ahead of it or
        //! of its rex byte. In the VEX encoding it is 10 after a prefix
        //! that names 128 bits, no first source and none of f2, f3 and
        //! 66: c5 and that byte, or c4, a byte of map 0f and that byte
        return true if (code[at] == 0x10u8 && vex_map0f_at(code, at, 0x7fu, 0x78u))
        let rex = (uint(code[at - 1]) & 0xf0u) == 0x40u
        let ahead = uint(code[rex ? at - 2 : at - 1])
        return (code[at] == 0x0fu8 && code[at + 1] == 0x10u8 && ahead != 0xf2u
            && ahead != 0xf3u && ahead != 0x66u)
    }
}

[test(description = "a multiply by a constant gives the interpreter's value whether it compiles to a shift, to lea and a shift or to a multiply: 2, 3, 8, 9, 20, 24, 72 and the ones no short form fits, of 32 and 64 bits, with operands that wrap; an element of a 24-byte struct and of a 4-byte whole number is found at its index")]
def test_times_a_constant(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let ns = fixed_array(0, 1, -1, 7, 123456789, -2147483647, 2147483647)
    var wants : array<int64>
    wants |> reserve(length(ns))
    for (n in ns) {
        wants |> push(times_constants(n, int64(n) * 3000000007l, uint(n)))
    }
    var cells : int[40]
    for (c, i in cells, count()) {
        c = i * i - 9
    }
    var rows <- [for (i in range(9)); Wide24(a = int64(i) * 1000l, b = i, c = 0.5, d = -i)]
    let want_strides = strides_summed(rows, cells, 5)
    t |> equal(want_strides, 41187l)
    jit_these(t, ["times_constants", "strides_summed"])
    t |> equal(times_constants(g_seven, int64(g_seven) * 3000000007l, uint(g_seven)),
               21002186196489822l, "the products of seven")
    for (n, want in ns, wants) {
        t |> equal(times_constants(n, int64(n) * 3000000007l, uint(n)), want, "n {n}")
    }
    var again <- [for (i in range(9)); Wide24(a = int64(i) * 1000l, b = i, c = 0.5, d = -i)]
    t |> equal(strides_summed(again, cells, 5), want_strides)
    unsafe {
        remove_jit(@@times_constants)
        remove_jit(@@strides_summed)
    }
}

[test(description = "a variable that holds an address lives in a register: the element a loop over a dynamic or a fixed array is at, with a call in the loop and without, a reference local, and a parameter passed by its address, each read through that register and written through it, a float behind a reference among them; a struct copied onto itself through its parameter is not copied")]
def test_addresses_in_registers(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var first <- [Weighed(a = 1, b = 0.5), Weighed(a = 4, b = 2.), Weighed(a = -3, b = 1.25)]
    let want = pairs_weighed(first, 7)
    t |> equal(want, 62.5)
    var cells = fixed_array(3, 5, 8, 13, 21, 34)
    let want_fixed = fixed_scaled(cells, 3)
    t |> equal(want_fixed, 84)
    var one = Weighed(a = 5, b = 1.5)
    let want_twice = pair_twice(one, Weighed(a = 4, b = 0.25))
    t |> equal(want_twice, 15.75)
    t |> equal(wide_loads_of(t, "copies_onto_itself"), 0,
               "a struct copied onto itself is not copied")
    var prog = JitProgram()
    jit_globals(prog, this_context())
    for (name in ["pairs_weighed", "fixed_scaled", "pair_twice", "bumps_through_ref", "spent"]) {
        this_module() |> for_each_function(name) $(fun) {
            let before = prog.address_reads
            t |> equal(jit_function(prog, fun), "", name)
            t |> success(name == "spent" || prog.address_reads > before,
                         "{name} reads an address from a register")
        }
    }
    jit_install(prog, this_context())
    var second <- [Weighed(a = 1, b = 0.5), Weighed(a = 4, b = 2.), Weighed(a = -3, b = 1.25)]
    t |> equal(pairs_weighed(second, 7), want)
    t |> success(second[0].a == first[0].a && second[0].b == first[0].b
        && second[2].a == first[2].a, "the array was written through the registers")
    var again = fixed_array(3, 5, 8, 13, 21, 34)
    t |> equal(fixed_scaled(again, 3), want_fixed)
    t |> equal(again[5], cells[5])
    var two = Weighed(a = 5, b = 1.5)
    t |> equal(pair_twice(two, Weighed(a = 4, b = 0.25)), want_twice)
    t |> success(two.a == 9 && two.b == 1.75, "the struct was written through its register")
    var floats <- [1., 2., 3.]
    t |> equal(bumps_through_ref(floats, 1), 10.5)
    t |> equal(floats[1], 3.5)
    unsafe {
        remove_jit(@@bumps_through_ref)
        remove_jit(@@pairs_weighed)
        remove_jit(@@fixed_scaled)
        remove_jit(@@pair_twice)
        remove_jit(@@spent)
    }
}

[test(description = "every function starts at a multiple of the program's function alignment, whatever the length of the one before it; at 1 the second one starts where the first ends")]
def test_function_alignment(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    for (to in [64, 16, 1]) {
        var prog = JitProgram()
        prog.function_align = to
        jit_globals(prog, this_context())
        var unaligned = 0
        var apart = 0
        var ends_aligned = 0
        for (name in ["fork_or", "spent", "fork_float", "fibR"]) {
            this_module() |> for_each_function(name) $(fun) {
                let before = length(prog.a.code)
                t |> equal(jit_function(prog, fun), "", name)
                let at = label_offset(prog.a, native_of(prog, intptr(fun)))
                unaligned += (at & (to - 1)) != 0 ? 1 : 0
                apart += to == 1 && at != before ? 1 : 0
                ends_aligned += (length(prog.a.code) & 15) == 0 ? 1 : 0
            }
        }
        t |> equal(unaligned, 0, "four functions, each at a multiple of {to}")
        t |> equal(apart, 0, "left where they fall, each starts where the code before it ends")
        t |> success(ends_aligned < 4,
                     "the functions do not all end at a multiple of 16 by themselves")
    }
}

[test(description = "`return c ? x : y` with x a variable, a parameter or a constant leaves by the branch on c, the value returned by code after the function: c an `||` that turns true on its first side or its second, an `&&`, a negation, a float result, and a `?:` whose arms are each a `?:`, each with the value written here; a first arm that is a call, a fork returned from a block body, from inside a loop over an array, which is then unlocked, of a vector, and from a function with a finally section, which runs on both ways out; a function that ends in a return has no jump to its own epilogue")]
def test_return_of_a_fork(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var wants <- [for (i in range(20)); forks_total(1 + i / 4, i % 4, (1 + i / 4) * 9 + i % 4)]
    let names = ["fork_or", "fork_and", "fork_not", "fork_float", "fork_early", "forks_total",
                 "spent", "fork_with_finally", "fork_call_first", "first_big", "fork_in_block",
                 "pick4", "tail_return"]
    var prog = JitProgram()
    jit_globals(prog, this_context())
    jit_into(t, prog, names)
    t |> equal(prog.forked_returns, 7, "each of the seven returns of a fork left by its one branch")
    let code = jit_install(prog, this_context())
    for (want, i in wants, count()) {
        t |> equal(forks_total(1 + i / 4, i % 4, (1 + i / 4) * 9 + i % 4), want, "case {i}")
    }
    forks_by_value(t)
    var alone = JitProgram()
    jit_globals(alone, this_context())
    jit_into(t, alone, ["fibR", "ends_in_a_call"])
    var to_next = 0
    for (i in range(length(alone.a.code) - 4)) {
        to_next += (alone.a.code[i] == 0xe9u8 && alone.a.code[i + 1] == 0u8
            && alone.a.code[i + 2] == 0u8 && alone.a.code[i + 3] == 0u8
            && alone.a.code[i + 4] == 0u8) ? 1 : 0
    }
    t |> equal(to_next, 0, "no jump to the instruction after it")
    unsafe {
        remove_jit(@@fork_with_finally)
        remove_jit(@@fork_call_first)
        remove_jit(@@first_big)
        remove_jit(@@fork_in_block)
        remove_jit(@@pick4)
        remove_jit(@@tail_return)
        remove_jit(@@fork_or)
        remove_jit(@@fork_and)
        remove_jit(@@fork_not)
        remove_jit(@@fork_float)
        remove_jit(@@fork_early)
        remove_jit(@@forks_total)
        remove_jit(@@spent)
    }
}

//! the forks of `test_return_of_a_fork`, each against the value it
//! has
def private forks_by_value(t : T?) {
    t |> equal(fork_or(5, 9, 4), 4)
    t |> equal(fork_or(1, 9, 4), 10)
    t |> equal(fork_or(1, 1, 4), 4)
    t |> equal(fork_and(5, 1, 3), 11)
    t |> equal(fork_and(5, 4, 3), 7)
    t |> equal(fork_not(false, 6), 6)
    t |> equal(fork_not(true, 6), 4)
    t |> equal(fork_float(0.25, 8), 0.25)
    t |> equal(fork_float(0.75, 8), 1.0)
    t |> equal(fork_early(7, 4), 4)
    t |> equal(fork_early(10, 4), 2)
    t |> equal(fork_early(2, 0), 2)
    t |> equal(fork_early(2, 5), 4)
    g_fork_final = 0
    t |> equal(fork_with_finally(7), 7)
    t |> equal(fork_with_finally(2), 6)
    t |> equal(g_fork_final, 9, "the finally section ran on both ways out")
    t |> equal(fork_call_first(5, 8), 4)
    t |> equal(fork_call_first(1, 8), 8)
    var big <- [1, 5, 200]
    t |> equal(first_big(big, 4), -5)
    t |> equal(first_big(big, 150), 200)
    big |> push(3)
    t |> equal(length(big), 4, "the array is unlocked after a fork returned from its loop")
    t |> equal(fork_in_block(4), 14)
    let low = float4(1., 2., 3., 4.)
    let high = float4(5., 6., 7., 8.)
    t |> success(pick4(true, low, high) == low && pick4(false, low, high) == high,
                 "a fork of vectors picks its arm")
    tail_return(2)
    t |> equal(g_tail, 2)
    tail_return(5)
    t |> equal(g_tail, 500)
}

[test(description = "a loop over a dynamic array locks it in place: a push inside the loop is refused, a loop inside a loop over the same array counts the lock twice, and the array is free once the loops end; the loop is no call, so under Windows a float summed over an array lives in an xmm register, which the function saves")]
def test_array_lock_in_place(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var first <- [3, 4, 5]
    let want = pushes_while_locked(first)
    t |> equal(want, 3 * 1000000 + 144 * 100 + 4, "three pushes refused, one taken after the loop")
    let floats <- [1.5, 2.5, 4.]
    let want_sum = sums_array(floats, 2.)
    t |> equal(want_sum, 21.25)
    jit_these(t, ["pushes_while_locked", "sums_array"])
    var second <- [3, 4, 5]
    t |> equal(pushes_while_locked(second), want)
    t |> equal(sums_array(floats, 2.), want_sum)
    unsafe {
        remove_jit(@@pushes_while_locked)
        remove_jit(@@sums_array)
    }
    var prog = JitProgram()
    prog.win64 = true
    jit_globals(prog, this_context())
    this_module() |> for_each_function("sums_array") $(fun) {
        t |> equal(jit_function(prog, fun), "", "sums_array")
    }
    var saves = 0
    for (frame in prog.unwind_frames) {
        saves += frame.xmm_saves
    }
    t |> success(saves >= 2, "the sum and the weight live in xmm registers across the loop")
}

[test(description = "a lock that finds a mark with no count, a lock whose count has no room left and an unlock that finds no mark each raise the runtime's panic from compiled code, the two locks before the loop runs a round; an array exempt from locking is not counted")]
def test_array_lock_refused(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["lock_seen"])
    var a <- [1, 2, 3]
    var words = lock_words(a)
    var seen = lock_seen(a, false)
    t |> equal(seen, 1u, "locked once inside the loop")
    var caught = 0
    g_lock_rounds = 0
    unsafe(words[0]) = 1u
    try {
        seen = lock_seen(a, false)
    } recover {
        caught ++
    }
    unsafe {
        words[0] = 0xa11b3da7u
        words[1] = 0xffffffffu
    }
    try {
        seen = lock_seen(a, false)
    } recover {
        caught ++
    }
    t |> equal(caught, 2, "a mark with no count and a count with no room were refused")
    t |> equal(g_lock_rounds, 0, "and neither loop ran a round")
    unsafe {
        words[0] = 0u
        words[1] = 0u
    }
    try {
        seen = lock_seen(a, true)
    } recover {
        caught ++
    }
    t |> equal(caught, 3, "the unlock that found no mark was refused")
    unsafe {
        words[1] = 0u
        words[2] |= 2u
    }
    seen = lock_seen(a, false)
    t |> equal(seen, 0u, "an array exempt from locking is not counted")
    unsafe {
        words[2] &= ~2u
        remove_jit(@@lock_seen)
    }
}

[test(description = "the copy of a struct holds no 16-byte load over a 12-byte vector field, at the top of the struct or in a struct nested in it, and still takes whole 16-byte vectors 16 bytes at a time; each copy leaves the fields of its source, and one of 256 bytes or more stops at the end of the value")]
def test_struct_copy_by_pieces(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    t |> equal(wide_loads_of(t, "copies_body"), 0, "no 16-byte load in the copy of a Body")
    t |> equal(wide_loads_of(t, "copies_two_vectors"), 2,
               "two 16-byte loads in the copy of two float4")
    t |> equal(wide_loads_of(t, "copies_nested"), 1, "one 16-byte load ahead of a nested Body")
    let from = Body(x = g_v3a, pad = 7., v = g_v3b, mass = 3.5)
    jit_these(t, ["copies_body", "copies_two_vectors", "copies_nested", "copies_wide3"])
    var into = Body()
    copies_body(into, from)
    t |> success(into.x == from.x && into.pad == from.pad && into.v == from.v
        && into.mass == from.mass, "every field arrived")
    let two = TwoVectors(a = float4(1., 2., 3., 4.), b = float4(5., 6., 7., 8.))
    var twin = TwoVectors()
    copies_two_vectors(twin, two)
    t |> success(twin.a == two.a && twin.b == two.b, "both vectors arrived")
    let nest = Nested(head = float4(9., 8., 7., 6.), body = from)
    var nested = Nested()
    copies_nested(nested, nest)
    t |> success(nested.head == nest.head && nested.body.x == from.x && nested.body.pad == 7.
        && nested.body.v == from.v && nested.body.mass == 3.5, "the nested struct arrived")
    var rows : array<Wide3>
    rows |> resize(2)
    rows[1].v = float3(7., 8., 9.)
    var wide = Wide3(v = float3(1., 2., 3.))
    wide.cells[61] = 5
    copies_wide3(rows, wide)
    t |> success(rows[0].v == wide.v && rows[0].cells[61] == 5, "the wide struct arrived")
    t |> success(rows[1].v == float3(7., 8., 9.), "and the copy stopped at its end")
    unsafe {
        remove_jit(@@copies_body)
        remove_jit(@@copies_two_vectors)
        remove_jit(@@copies_nested)
        remove_jit(@@copies_wide3)
    }
}

[test(description = "the record Windows walks a frame by names the prologue's steps last first, and for code past a block inside the function names them all at offset 0")]
def test_unwind_record(t : T?) {
    var frame = UnwindFrame(pushes = 7, alloc_at = 20, alloc = 144)
    frame.push_at = fixed_array(1, 5, 7, 9, 11, 12, 13, 0, 0, 0)
    frame.push_reg = fixed_array(5, 3, 12, 13, 14, 6, 7, 0, 0, 0)
    let entry <- unwind_info(frame, true)
    t |> equal(entry,
               [0x01u8, 0x14u8, 0x09u8, 0x00u8, 0x14u8, 0x01u8, 0x12u8, 0x00u8, 0x0du8, 0x70u8,
                0x0cu8, 0x60u8,
        0x0bu8, 0xe0u8, 0x09u8, 0xd0u8, 0x07u8, 0xc0u8, 0x05u8, 0x30u8, 0x01u8, 0x50u8, 0x00u8,
        0x00u8])
    let rest <- unwind_info(frame, false)
    t |> equal(rest,
               [0x01u8, 0x00u8, 0x09u8, 0x00u8, 0x00u8, 0x01u8, 0x12u8, 0x00u8, 0x00u8, 0x70u8,
                0x00u8, 0x60u8,
        0x00u8, 0xe0u8, 0x00u8, 0xd0u8, 0x00u8, 0xc0u8, 0x00u8, 0x30u8, 0x00u8, 0x50u8, 0x00u8,
        0x00u8])
    frame.alloc = 64
    let small <- unwind_info(frame, true)
    t |> success(length(small) == 20 && small[2] == 0x08u8 && small[4] == 0x14u8
                 && small[5] == 0x72u8, "a frame of 128 bytes or less takes one slot: {small}")
    frame.alloc = 1048576
    let huge <- unwind_info(frame, true)
    t |> success(huge[2] == 0x0au8 && huge[5] == 0x11u8 && huge[6] == 0x00u8 && huge[7] == 0x00u8
                 && huge[8] == 0x10u8 && huge[9] == 0x00u8,
        "a frame of 512K or more spells its size in two slots: {huge}")
    //! a frame that saves xmm15 64 bytes above rsp: the save is the last
    //! step of the prologue, so the record names it first, in two slots
    var saver = UnwindFrame(pushes = 7, alloc_at = 20, alloc = 144, xmm_saves = 1)
    saver.push_at = fixed_array(1, 5, 7, 9, 11, 12, 13, 0, 0, 0)
    saver.push_reg = fixed_array(5, 3, 12, 13, 14, 6, 7, 0, 0, 0)
    saver.xmm_reg[0] = 15
    saver.xmm_at[0] = 30
    saver.xmm_off[0] = 64
    let saving <- unwind_info(saver, true)
    t |> equal(saving,
               [0x01u8, 0x1eu8, 0x0bu8, 0x00u8, 0x1eu8, 0xf8u8, 0x04u8, 0x00u8, 0x14u8, 0x01u8,
                0x12u8, 0x00u8, 0x0du8, 0x70u8, 0x0cu8, 0x60u8, 0x0bu8, 0xe0u8, 0x09u8, 0xd0u8,
                0x07u8, 0xc0u8, 0x05u8, 0x30u8, 0x01u8, 0x50u8, 0x00u8, 0x00u8])
}

[test(description = "the remainder of anything by -1 is 0 and the quotient of the smallest integer by -1 raises the interpreter's panic, at both widths")]
def test_division_edges(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["div_edges", "div_overflow"])
    t |> equal(div_edges(INT_MIN, -1, LONG_MIN, -1l), 0l)
    t |> equal(div_edges(-7, 3, -9l, 4l), -1000002l)
    t |> equal(div_overflow(-8, -1, 12l, -1l), -4l)
    var caught = 0
    try {
        div_overflow(INT_MIN, -1, 1l, 1l)
    } recover {
        caught ++
    }
    try {
        div_overflow(1, 1, LONG_MIN, -1l)
    } recover {
        caught ++
    }
    t |> equal(caught, 2, "both widths reached the overflow check")
    unsafe {
        remove_jit(@@div_edges)
        remove_jit(@@div_overflow)
    }
}

struct OrderTriple {
    a, b, c : int
}

var g_order = 0

[sideeffects]
def order_mark(mark, index : int) : int {
    g_order = g_order * 10 + mark
    return index
}

[export, sideeffects]
def copy_order(var ints : array<int>; var triples : array<OrderTriple>; var flags : array<bool>; x,
               y : int) : int {
    g_order = 0
    ints[order_mark(1, 0)] = ints[order_mark(2, 1)]
    triples[order_mark(3, 0)] = triples[order_mark(4, 1)]
    triples[order_mark(5, 1)] <- triples[order_mark(6, 2)]
    flags[x + y - 3] = x < y
    ints[order_mark(9, 1)] <- ints[order_mark(9, 0)]
    let seen = ints[1]
    ints[order_mark(7, seen - 19)] = seen + order_mark(8, 5)
    return g_order
}

[test(description = "a copy and a move evaluate the right side before the left one, for a scalar and for a value in memory, and a comparison on the right survives the left side's arithmetic")]
def test_copy_order(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["copy_order"])
    var ints <- [10, 20]
    var triples <- [OrderTriple(c = 1), OrderTriple(c = 7), OrderTriple(c = 9)]
    var flags <- [false, false]
    t |> equal(copy_order(ints, triples, flags, 1, 2), 2143659987)
    t |> equal(ints[0], 0, "a moved scalar leaves its source empty")
    t |> equal(ints[1], 25)
    t |> equal(triples[0].c, 7)
    t |> equal(triples[1].c, 9)
    t |> equal(triples[2].c, 0, "a move leaves the source empty")
    t |> equal(flags[0], true)
    unsafe {
        remove_jit(@@copy_order)
    }
}

[export, sideeffects]
def empty_pairs(var tab : table<uint64; int>; var other : table<uint64; int>) : int {
    var total = 0
    for (k, v in keys(tab), values(tab)) {
        total += int(k) + v
    }
    for (i, k, v in range(3), keys(tab), values(other)) {
        total += i + int(k) + v
    }
    return total
}

[test(description = "a loop over two iterators of an empty table opens both and closes both: the table is left unlocked, and so is a table behind a source that follows an empty one")]
def test_empty_iterators(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["empty_pairs"])
    var nothing : table<uint64; int>
    var some <- { 3ul => 4 }
    t |> equal(empty_pairs(nothing, some), 0)
    nothing[1ul] = 2
    some[5ul] = 6
    t |> equal(length(nothing) + length(some), 3,
               "both tables take an insert: neither stayed locked")
    t |> equal(empty_pairs(some, some), 3 + 4 + 5 + 6 + 3 + 4 + 5 + 6 + 1)
    unsafe {
        remove_jit(@@empty_pairs)
    }
}

[export, sideeffects]
def wide_mix(a, b : vfloat8; k : int) : vfloat8 {
    var r = a + b * vfloat8(2.0)
    r = -r
    r[k] = a[k] / b[k]
    return r
}

[export, sideeffects]
def wide_ints(a, b : vint16; n : int) : int {
    let q = a / b
    let s = (a - b) * vint16(n)
    var total = 0
    for (i in range(16)) {
        total += q[i] + s[i]
    }
    return total + (a == b ? 1000 : 0) + (a != b ? 5000 : 0) + (-a == a ? 70000 : 0)
}

[export, sideeffects]
def wide_halves(v : vfloat16; w : vuint8) : float {
    let hi = v.hi
    let pair = hi + v.lo
    return pair[7] + pair[0] + float(w[3] / 3u) + float((w + w)[5])
}

[sideeffects]
def wide_bump(var a : vfloat8&) : vfloat8 {
    a = a * vfloat8(10.0)
    return vfloat8(1.0)
}

[export, sideeffects]
def wide_left_first(var a : vfloat8) : vfloat8 => a + wide_bump(a) + a

[export, sideeffects]
def wide_through(a : vfloat8; scale : float; b : vfloat8) : vfloat8 =>
    wide_mix(a * vfloat8(scale), b, 1) - a

[test(description = "wide vectors by value: arguments in two and four slots, a result the caller takes back, lane by lane operators, division checks, a lane by its index, halves, and a call that passes them on - native answers equal the interpreter's")]
def test_wide_vectors(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let a = vfloat8(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0)
    let b = vfloat8(0.5, 0.25, 4.0, -2.0, 8.0, 1.5, -1.0, 16.0)
    let ia = vint16(7, -8, 9, 100, -100, 64, 3, 2, 1, 0, -1, 55, 1000, -1000, 12, 13)
    let ib = vint16(2, 3, -4, 7, 9, -8, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10)
    let v = vfloat16(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0,
                     15.0, 16.0)
    let w = vuint8(3u, 6u, 9u, 12u, 15u, 18u, 21u, 24u)
    let mix = wide_mix(a, b, 3)
    let ints = wide_ints(ia, ib, 3)
    let same = wide_ints(ib, ib + vint16(0), 1)
    let halves = wide_halves(v, w)
    let through = wide_through(a, 2.0, b)
    let ordered = wide_left_first(a)
    jit_these(t,
                         ["wide_mix", "wide_ints", "wide_halves", "wide_through",
                          "wide_left_first"])
    t |> success(wide_left_first(a) == ordered,
                 "the left side of an operator is read before a right side that writes it")
    t |> equal(ordered[1], 2.0 + 1.0 + 20.0)
    t |> success(wide_mix(a, b, 3) == mix, "operators, negation and a lane written by its index")
    t |> equal(wide_ints(ia, ib, 3), ints)
    t |> equal(wide_ints(ib, ib + vint16(0), 1), same)
    t |> equal(wide_halves(v, w), halves)
    t |> success(wide_through(a, 2.0, b) == through,
                 "a wide result of one native function is the argument of the next")
    var caught = 0
    try {
        wide_ints(ia, vint16(0), 1)
    } recover {
        caught ++
    }
    try {
        wide_ints(vint16(INT_MIN), vint16(-1), 1)
    } recover {
        caught ++
    }
    t |> equal(caught, 2, "a zero divisor and the smallest integer by -1 both raise the panic")
    unsafe {
        remove_jit(@@wide_mix)
        remove_jit(@@wide_ints)
        remove_jit(@@wide_halves)
        remove_jit(@@wide_through)
        remove_jit(@@wide_left_first)
    }
}

var g_trace = 0

[export, sideeffects]
def finally_ways(n, stop, way : int) : int {
    g_trace = 0
    var total = 0
    var round = 0
    while (round < 2) {
        for (i in range(n)) {
            if (i == stop) {
                return total if (way == 1)
                break if (way == 2)
            }
            continue if ((i & 1) != 0)
            total += i
        } finally {
            g_trace ++
        }
        round ++
    } finally {
        g_trace += 100
    }
    return -total
}

[export, sideeffects]
def jump_table(k : int) : int {
    var r = 0
    goto k
    label 0:
    r++
    label 1:
    r += 10
    return r
    label 2:
    r = 7
    return r
}

[export, sideeffects]
def range_values(r : range; n : int64) : int64 {
    var total = 0l
    for (i in r) {
        total += int64(i)
    }
    let long_one = range64(n)
    for (i in long_one) {
        total += i
    }
    let both = range(r.y, r.x + 100)
    return (total + int64(both.x) * 1000l + int64(both[1])
        + (long_one == range64(0l, n) ? 1000000l : 0l) + long_one.y)
}

[export, sideeffects]
def float_rem(a, b : float; x, y : double) : double {
    var m = a
    m %= b
    return double(a % b) * 1000.0lf + x % y + double(m)
}

[test(description = "an inner block's finally section runs on every way out - the end, a break, a continue, a return - once a round; goto reaches a label ahead of it; ranges are values; a float remainder is fmod - native answers equal the interpreter's")]
def test_ways_out_and_ranges(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var want : array<int>
    want |> reserve(64)
    for (way in range(3)) {
        for (stop in range(-1, 5)) {
            want |> push(finally_ways(6, stop, way))
            want |> push(g_trace)
        }
    }
    for (k in range(3)) {
        want |> push(jump_table(k))
    }
    let ranges = range_values(range(3, 9), 5l)
    let rems = float_rem(7.5, 2.0, -7.25lf, 2.0lf) + float_rem(-1.0e30, 3.0, 5.0lf, -0.75lf)
    jit_these(t, ["finally_ways", "jump_table", "range_values", "float_rem"])
    var got : array<int>
    got |> reserve(64)
    for (way in range(3)) {
        for (stop in range(-1, 5)) {
            got |> push(finally_ways(6, stop, way))
            got |> push(g_trace)
        }
    }
    for (k in range(3)) {
        got |> push(jump_table(k))
    }
    t |> equal(length(got), length(want))
    for (g, w, at in got, want, count()) {
        t |> equal(g, w, "answer {at}")
    }
    t |> equal(range_values(range(3, 9), 5l), ranges)
    t |> equal(float_rem(7.5, 2.0, -7.25lf, 2.0lf) + float_rem(-1.0e30, 3.0, 5.0lf, -0.75lf), rems)
    var caught = 0
    try {
        jump_table(9)
    } recover {
        caught ++
    }
    t |> equal(caught, 1, "a number that names no label raises the panic")
    unsafe {
        remove_jit(@@finally_ways)
        remove_jit(@@jump_table)
        remove_jit(@@range_values)
        remove_jit(@@float_rem)
    }
}

struct Meters {
    value : float
}

def operator %(a : float; b : int) : int => int(a) * 100 + b

def operator +(a, b : Meters) : Meters => Meters(value = a.value + b.value + 0.5)

def operator -(a : Meters) : Meters => Meters(value = -a.value)

[export, sideeffects]
def user_operators(a : float; b : int; m : Meters) : float =>
    float(a % b) + (m + -m).value + (m + m).value

[test(description = "an operator the program defines is called, on plain numbers too, where the builtin operator of the same spelling would have computed something else")]
def test_user_operators(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = user_operators(7.5, 3, Meters(value = 2.0))
    t |> equal(want, 703.0 + 0.5 + 4.5)
    jit_these(t, ["user_operators"])
    t |> equal(user_operators(7.5, 3, Meters(value = 2.0)), want)
    unsafe {
        remove_jit(@@user_operators)
    }
}

struct SafeLink {
    value : int
    next : SafeLink?
}

[export, sideeffects]
def safe_reads(p : SafeLink?; arr : array<int>; dim : int[3]; tab : table<int; int>;
               i : int) : int {
    let a = p?.value ?? -1
    let n = p?.next?.value ?? -2
    let e = arr?[i] ?? -3
    let d = dim?[i] ?? -4
    let k = tab?[i] ?? -5
    assume shown = arr
    return a + n * 10 + e * 100 + d * 1000 + k * 10000 + length(shown) * 100000
}

[test(description = "?. and ?[] give the field or the element behind a pointer that is not null and an index in range, and null otherwise; assume names an expression - native answers equal the interpreter's")]
def test_safe_reads(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var tail = new SafeLink(value = 7)
    var head = new SafeLink(value = 3, next = tail)
    let arr <- [10, 20, 30]
    let dim = fixed_array(4, 5, 6)
    let tab <- { 1 => 8, 5 => 9 }
    var want : array<int>
    want |> reserve(16)
    for (i in range(-1, 6)) {
        want |> push(safe_reads(i % 2 == 0 ? head : (i == 1 ? tail : null), arr, dim, tab, i))
    }
    jit_these(t, ["safe_reads"])
    for (i, w in range(-1, 6), want) {
        t |> equal(safe_reads(i % 2 == 0 ? head : (i == 1 ? tail : null), arr, dim, tab, i), w,
                   "index {i}")
    }
    unsafe {
        remove_jit(@@safe_reads)
        delete head
        delete tail
    }
}

var g_ticks = 0

[sideeffects]
def tick(v : bool) : bool {
    g_ticks ++
    return v
}

[export, sideeffects]
def lazy_assign(a, b : bool) : int {
    g_ticks = 0
    var x = a
    x &&= tick(b)
    var y = a
    y ||= tick(b)
    return (x ? 1 : 0) + (y ? 2 : 0) + g_ticks * 10
}

[export, sideeffects]
def picked_move(pick : bool) : int {
    var first = "one"
    var second = "two"
    let got <- [ <- (pick ? first : second)]
    return ((got[0] == "one" ? 1 : 0) + (got[0] == "two" ? 2 : 0) + (empty(first) ? 10 : 0)
        + (empty(second) ? 100 : 0))
}

def private raw_byte(s : string; i : int) : int {
    unsafe {
        return int(reinterpret<uint8?>(s)[i])
    }
}

[export, sideeffects]
def bytes_past_zero() : int {
    let first = "d\x00e"
    let second = "d\x00e"
    return raw_byte(first, 2) * 1000 + raw_byte(second, 2) + length(first) * 1000000
}

[export, sideeffects]
def sources_then_variables(d : int[4]) : int {
    var total = 0
    for (x, y in d, to_array(d)) {
        total += x * y
    }
    for (x, y in d, to_array(d)) {
        total += x + y
    }
    return total
}

[export, sideeffects]
def lane_of_a_value(n : int64) : int64 =>
    range64(n, n + 5l)[1] * 100l + range64(n)[1] + range64(n, n + 2l).x

[test(description = "&&= and ||= evaluate their right side only when it can change the answer; a ? : of two variables under <- empties the one picked; a string constant keeps its bytes past a zero byte; loop variables start after every source was evaluated; a lane is read out of a range that is only a value - native answers equal the interpreter's")]
def test_found_in_lambda_bodies(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let d = fixed_array(1, 2, 3, 4)
    let want = (lazy_assign(true, true) + lazy_assign(true, false) * 100
        + lazy_assign(false, true) * 10000 + lazy_assign(false, false) * 1000000)
    let moved = picked_move(true) * 1000 + picked_move(false)
    let past = bytes_past_zero()
    let sums = sources_then_variables(d)
    let lanes = lane_of_a_value(7l)
    t |> equal(moved, 11102)
    jit_these(t,
                         ["lazy_assign", "picked_move", "bytes_past_zero", "sources_then_variables",
                          "lane_of_a_value"])
    t |> equal(lazy_assign(true, true) + lazy_assign(true, false) * 100 + lazy_assign(false,
        true) * 10000 + lazy_assign(false, false) * 1000000, want)
    t |> equal(picked_move(true) * 1000 + picked_move(false), moved)
    t |> equal(bytes_past_zero(), past)
    t |> equal(sources_then_variables(d), sums)
    t |> equal(lane_of_a_value(7l), lanes)
    unsafe {
        remove_jit(@@lazy_assign)
        remove_jit(@@picked_move)
        remove_jit(@@bytes_past_zero)
        remove_jit(@@sources_then_variables)
        remove_jit(@@lane_of_a_value)
    }
}

[export, sideeffects]
def matrix_ops(var m : float4x4; i : int) : float {
    m[i] = float4(1.0, 2.0, 3.0, 4.0)
    let n = -m
    let p = m * n
    return p[i].x + n[i].y + m[i].z
}

[test(description = "a type the runtime binds is indexed through the type's own function, and its operators are the runtime's functions: a row of a float4x4, its negation and a product - native answers equal the interpreter's")]
def test_bound_type_hooks(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var m : float4x4
    identity(m)
    let want = matrix_ops(m, 2)
    jit_these(t, ["matrix_ops"])
    t |> equal(matrix_ops(m, 2), want)
    var caught = 0
    try {
        matrix_ops(m, 4)
    } recover {
        caught ++
    }
    t |> equal(caught, 1, "a row out of range raises the type's own panic")
    unsafe {
        remove_jit(@@matrix_ops)
    }
}

struct ClonedInto {
    name : string
    items : array<int>
    n : int
}

[export, sideeffects]
def literal_shapes(src : array<int>) : int {
    var z = fixed_array<int>(1, 2, 3, 4)
    let before = z[1]
    z = default<int[4]>
    let c = ClonedInto(name = "x", items := src, n = 3)
    var total = 0
    apply(c) $ [unused_argument(field)] (name : string; field) {
        total += length(name)
    }
    return z[0] + z[3] + before * 7 + length(c.items) * 10 + c.n * 100 + total * 1000
}

[export, sideeffects]
def drop_bound() : bool {
    unsafe {
        var access <- make_file_access("")
        delete access
        return access == null
    }
}

[test(description = "a literal of no values is the zero of its type; a struct literal with a cloned field runs its block; a block a macro spliced in runs in place; a smart pointer to a bound type is deleted by the type's own function - native answers equal the interpreter's")]
def test_literal_shapes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let src <- [5, 6, 7]
    let want = literal_shapes(src)
    t |> equal(want, 14 + 30 + 300 + (4 + 5 + 1) * 1000)
    jit_these(t, ["literal_shapes", "drop_bound"])
    t |> equal(literal_shapes(src), want)
    t |> success(drop_bound(), "the deleted smart pointer is left null")
    unsafe {
        remove_jit(@@literal_shapes)
        remove_jit(@@drop_bound)
    }
}

[export, sideeffects]
def moved_vector(var from : float3&; var to : array<float3>; k : int) : float {
    to[k] <- from
    return to[k].x + to[k].y * 10.0 + to[k].z * 100.0 + from.x + from.y + from.z
}

[test(description = "a vector of three lanes moves by its bytes and leaves its place zeroed - native answers equal the interpreter's")]
def test_moved_vector(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var a = float3(1.0, 2.0, 3.0)
    var arr : array<float3>
    arr |> resize(2)
    let want = moved_vector(a, arr, 1)
    t |> equal(want, 321.0)
    a = float3(1.0, 2.0, 3.0)
    jit_these(t, ["moved_vector"])
    t |> equal(moved_vector(a, arr, 0), want)
    t |> equal(a, float3(0.0), "the moved vector's place is zeroed")
    unsafe {
        remove_jit(@@moved_vector)
    }
}

[export, sideeffects]
def half_things(x, y : float; n : int) : float {
    let a = float16(x)
    let b = float16(y)
    var c = a * b + a
    c -= b
    let v = half4(x, y, x + y, 1.0)
    let w = v * v + v
    let s = short4(n, n + 1, -n, 300000)
    let bytes = byte4(n, 2, 3, -4)
    let back = float4(w)
    return (float(c) + back.x + back.w + float(int4(s).w) + float(int4(bytes).x)
        + (a < b ? 1000.0 : 0.0) + float(-a))
}

[test(description = "half floats and vectors of small lanes: conversions, arithmetic and comparison through the runtime, constructors from scalars - native answers equal the interpreter's")]
def test_half_and_small_lanes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = half_things(1.5, 2.25, 7) + half_things(-3.0, 0.1, -2) * 3.0
    jit_these(t, ["half_things"])
    t |> equal(half_things(1.5, 2.25, 7) + half_things(-3.0, 0.1, -2) * 3.0, want)
    unsafe {
        remove_jit(@@half_things)
    }
}

[export, sideeffects]
def run_body_block(k : int; blk : block<(x : int) : Body>) : float {
    let b = invoke(blk, k)
    return b.mass + b.x.y * 10.0
}

[export, sideeffects]
def run_pair_block(k : int; blk : block<(x : int) : tuple<a : int; b : float>>) : float {
    let p = invoke(blk, k)
    return float(p.a) + p.b
}

[export, sideeffects]
def mass_of(b : Body) : float => b.mass

[export, sideeffects]
def run_body_passed(k : int; blk : block<(x : int) : Body>) : float => mass_of(invoke(blk, k))

[export, sideeffects]
def blocks_build_results(k : int; scale : float) : float {
    let body = run_body_block(k) $(x : int) : Body {
        let built = Body(mass = float(x) * scale, x = float3(1.0, float(x + 1), 3.0))
        return built
    }
    let pair = run_pair_block(k) $(x : int) : tuple<a : int; b : float> {
        let built = (a = x * 3, b = scale)
        return built
    }
    let direct = run_body_block(k) $(x : int) : Body {
        return Body(mass = float(x) * scale, x = float3(1.0, float(x + 1), 3.0))
    }
    let direct_pair = run_pair_block(k) $(x : int) : tuple<a : int; b : float> {
        return (a = x * 3, b = scale)
    }
    let passed = run_body_passed(k) $(x : int) : Body {
        return Body(mass = float(x) * scale, x = float3(1.0, float(x + 1), 3.0))
    }
    return body * 100.0 + pair + (direct == body && direct_pair == pair ? 0.0 : 100000.0) + (
        passed == float(k) * scale ? 0.0 : 200000.0)
}

[test(description = "a block literal whose result is a struct or a tuple writes it where its caller says, whether a native or an interpreted function invokes it - native answers equal the interpreter's")]
def test_block_result_in_memory(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = blocks_build_results(g_seven, g_fa)
    t |> equal(want, (22.75 + 80.0) * 100.0 + 21.0 + 3.25)
    for (
         names in [["blocks_build_results", "run_body_block", "run_pair_block"],
                   ["blocks_build_results"]]) {
        jit_these(t, names)
        t |> success(has_jit_fastpath(@@blocks_build_results),
                     "the function that makes the blocks runs native code")
        t |> equal(blocks_build_results(g_seven, g_fa), want, "with {names} native")
        unsafe {
            remove_jit(@@blocks_build_results)
            if (length(names) > 1) {
                remove_jit(@@run_body_block)
                remove_jit(@@run_pair_block)
            }
        }
    }
}

[export, sideeffects]
def wide_keys(var tab : table<vfloat8; int>; a, b : vfloat8; n : int) : int {
    tab[a] = n
    tab[b] += n * 2
    tab[a]++
    let missing = key_exists(tab, a + b) ? 1000000 : 0
    return (tab?[a] ?? -1) * 1000 + (tab?[b] ?? -1) + missing + (key_exists(tab, b) ? 10000000 : 0)
}

[test(description = "a wide vector is a table key: it is inserted, read, updated and looked up by its address - native answers equal the interpreter's")]
def test_wide_table_keys(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let a = vfloat8(1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0)
    let b = vfloat8(-1.0, 0.5, 3.0, 4.0, 5.0, 6.0, 7.0, 9.0)
    var want_tab, got_tab : table<vfloat8; int>
    let want = wide_keys(want_tab, a, b, g_seven)
    t |> equal(want, 10000000 + 8 * 1000 + 14)
    jit_these(t, ["wide_keys"])
    t |> equal(wide_keys(got_tab, a, b, g_seven), want)
    t |> equal(length(got_tab), 2, "two keys, each inserted once")
    t |> equal(got_tab?[a] ?? -1, 8)
    t |> equal(got_tab?[b] ?? -1, 14)
    t |> equal(wide_keys(got_tab, a, b, 1), 10000000 + 2 * 1000 + 16,
               "the second call finds both keys")
    unsafe {
        remove_jit(@@wide_keys)
    }
}

[export, sideeffects]
def zero_clock(seconds : int64) : int64 {
    let z = default<clock>
    let c = clock(seconds)
    return int64(z) * 1000l + int64(c) + (z < c ? 7000000l : 0l)
}

[test(description = "a literal of no values of a type the runtime binds by value - a clock - is the zero of the number it wraps - native answers equal the interpreter's")]
def test_bound_value_zero(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = zero_clock(int64(g_seven))
    t |> equal(want, 7000007l)
    jit_these(t, ["zero_clock"])
    t |> equal(zero_clock(int64(g_seven)), want)
    t |> equal(zero_clock(0l), 0l)
    unsafe {
        remove_jit(@@zero_clock)
    }
}

[export, sideeffects]
def unsigned_lanes(u2 : uint2; u3 : uint3; u4 : uint4; f2 : float2; f3 : float3; f4 : float4;
                   var fl : float[9]; var ul : uint[9]) {
    let a2 = float2(u2)
    let a3 = float3(u3)
    let a4 = float4(u4)
    let b2 = uint2(f2)
    let b3 = uint3(f3)
    let b4 = uint4(f4)
    fl[0] = a2.x
    fl[1] = a2.y
    fl[2] = a3.x
    fl[3] = a3.y
    fl[4] = a3.z
    fl[5] = a4.x
    fl[6] = a4.y
    fl[7] = a4.z
    fl[8] = a4.w
    ul[0] = b2.x
    ul[1] = b2.y
    ul[2] = b3.x
    ul[3] = b3.y
    ul[4] = b3.z
    ul[5] = b4.x
    ul[6] = b4.y
    ul[7] = b4.z
    ul[8] = b4.w
}

[test(description = "unsigned vectors of 2, 3 and 4 lanes convert to floats with the top bit set, and floats past 2^31 convert to unsigned lanes - native answers equal the interpreter's")]
def test_unsigned_vector_conversions(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let u2 = uint2(0x80000001u, 5u)
    let u3 = uint3(0xffffff00u, 3000000000u, 65537u)
    let u4 = uint4(0x80000000u, 0xfffffe00u, 1u, 2147483647u)
    let f2 = float2(3.0e9, 1.5)
    let f3 = float3(2147483648.0, 4.0e9, 7.75)
    let f4 = float4(4294967040.0, 2147483904.0, 0.0, 65536.5)
    var want_f, got_f : float[9]
    var want_u, got_u : uint[9]
    unsigned_lanes(u2, u3, u4, f2, f3, f4, want_f, want_u)
    t |> equal(want_f[2], 4294967040.0)
    t |> equal(want_u[0], 3000000000u)
    t |> equal(want_u[3], 4000000000u)
    jit_these(t, ["unsigned_lanes"])
    unsigned_lanes(u2, u3, u4, f2, f3, f4, got_f, got_u)
    for (g, w, at in got_f, want_f, count()) {
        t |> equal(g, w, "float lane {at}")
    }
    for (g, w, at in got_u, want_u, count()) {
        t |> equal(g, w, "unsigned lane {at}")
    }
    unsafe {
        remove_jit(@@unsigned_lanes)
    }
}

[export, sideeffects]
def half_more(x, y : float) : float {
    let a = float16(x)
    let b = float16(y)
    let q = a / b
    let v2 = half2(x, y)
    let v3 = half3(x, y, x + y)
    let v8 = half8(x, y, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0)
    let m = v2 * a
    let n = b * v3
    let d = v8 / b
    var w = v3
    w *= a
    w += v3
    let order = ((a < b ? 1.0 : 0.0) + (a <= b ? 10.0 : 0.0) + (a > b ? 100.0 : 0.0)
        + (a >= b ? 1000.0 : 0.0))
    let m2 = float2(m)
    let n3 = float3(n)
    let w3 = float3(w)
    let d8 = vfloat8(d)
    return (float(q) + m2.x + m2.y * 2.0 + n3.x + n3.y * 3.0 + n3.z * 5.0 + w3.x + w3.y * 7.0
        + w3.z * 11.0 + d8[0] + d8[7] * 13.0 + order * 10000.0)
}

[test(description = "half floats: division, a vector times a scalar both ways, a vector over a scalar, the four orderings, vectors of 2, 3 and 8 lanes and an assignment through a vector of 3 - native answers equal the interpreter's")]
def test_half_operators(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = half_more(1.5, 2.25)
    let want_down = half_more(2.25, 1.5)
    let want_same = half_more(-3.0, -3.0)
    jit_these(t, ["half_more"])
    t |> equal(half_more(1.5, 2.25), want)
    t |> equal(half_more(2.25, 1.5), want_down)
    t |> equal(half_more(-3.0, -3.0), want_same)
    t |> success(want != want_down && want_down != want_same, "the orderings change the answer")
    unsafe {
        remove_jit(@@half_more)
    }
}

[export, sideeffects]
def constant_kinds(k : int) : int64 {
    let i8 = int8(-3)
    let u8 = 250u8
    let i16 = int16(-30000)
    let u16 = uint16(60000)
    let h = 1.5h
    let r = urange64(5ul, 3000000000ul)
    let uv = uint4(0x80000000u, 1u, 2u, 0xfffffffeu)
    let i3 = int3(-1, 2, -3)
    let scaled = i3 * int3(k)
    let shifted = uv >> k
    var total = int64(i8) * int64(k) + int64(u8) + int64(i16) * 3l + int64(u16) * 5l
    total += int64(float(h) * float(k) * 2.0)
    total += int64(r.y - r.x) + int64(r.x) * 7l
    total += int64(shifted.x) + int64(shifted.w) * 11l + int64(uv.y + uv.z)
    total += int64(scaled.x) + int64(scaled.y) * 13l + int64(scaled.z) * 17l
    return total
}

[test(description = "constants of 8 and 16 bits, a half float, a 64-bit unsigned range, an unsigned vector and an int3 keep their values - native answers equal the interpreter's")]
def test_constant_kinds(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = constant_kinds(g_seven)
    let want_one = constant_kinds(1)
    jit_these(t, ["constant_kinds"])
    t |> equal(constant_kinds(g_seven), want)
    t |> equal(constant_kinds(1), want_one)
    unsafe {
        remove_jit(@@constant_kinds)
    }
}

[export, sideeffects]
def table_find(var tab : table<int; float>; k : int) : float {
    var found = -1.0
    let p = __builtin_table_find(tab, k)
    if (p != null) {
        found = *p
    }
    var through = -2.0
    tab |> get(k + 1) $(v) {
        through = v
    }
    return found * 10.0 + through
}

[export, sideeffects]
def type_and_debug(x : int) : int {
    let size = typeinfo rtti_typeinfo(type<Body>).size
    let doubled = debug(x * 2, "doubled")
    return int(size) * 1000 + doubled
}

[test(description = "a table find is the address of the key's value, or null for a key the table does not hold - native answers equal the interpreter's")]
def test_table_find(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var tab <- { 1 => 0.5, 2 => 4.0, 7 => 8.0 }
    let want = table_find(tab, 1)
    let want_edge = table_find(tab, 7)
    t |> equal(want, 9.0)
    jit_these(t, ["table_find"])
    t |> success(has_jit_fastpath(@@table_find), "table_find runs native code")
    t |> equal(table_find(tab, 1), want)
    t |> equal(table_find(tab, 7), want_edge)
    t |> equal(table_find(tab, 100), -12.0, "a key the table does not hold is null")
    unsafe {
        remove_jit(@@table_find)
    }
}

[test(description = "under daslang -jit typeinfo of a type's description and debug of a value, which is the value, are native code and answer what the interpreter answers")]
def test_typeinfo_and_debug(t : T?) {
    if (!jit_enabled() || !host_is_x64()) {
        t |> skip("runs when the suite itself runs under daslang -jit on an x86-64 host: a " +
            "description of a type is made only while the program compiles")
        return
    }
    t |> success(has_jit_fastpath(@@type_and_debug), "type_and_debug runs native code")
    t |> equal(type_and_debug(g_seven), typeinfo sizeof(type<Body>) * 1000 + 14)
}

[export, sideeffects]
def goto_named(k : int) : int {
    var r = 0
    if (k > 2) {
        goto label 2
    }
    label 1:
    r += 10
    if (r < 40 && k == 0) {
        goto label 1
    }
    return r + k
    label 2:
    return -k
}

[export, sideeffects]
def goto_out_of_finally(k : int) : int {
    var r = 0
    {
        if (k > 0) {
            goto label 1
        }
        r = 5
    } finally {
        g_final ++
    }
    label 1:
    return r + k
}

[test(description = "goto names a label ahead of it and behind it; a goto out of a block with a finally section runs the section on its way")]
def test_goto_by_name(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want <- [for (k in range(5)); goto_named(k)]
    t |> equal(want[0], 40)
    t |> equal(want[3], -3)
    var prog = JitProgram()
    jit_globals(prog, this_context())
    this_module() |> for_each_function("goto_named") $(fun) {
        t |> equal(jit_function(prog, fun), "", "goto_named")
    }
    this_module() |> for_each_function("goto_out_of_finally") $(fun) {
        t |> equal(jit_function(prog, fun), "", "goto_out_of_finally")
    }
    jit_install(prog, this_context())
    t |> success(has_jit_fastpath(@@goto_named) && has_jit_fastpath(@@goto_out_of_finally),
                 "both run native code")
    for (k in range(5)) {
        t |> equal(goto_named(k), want[k], "goto_named({k})")
    }
    g_final = 0
    t |> equal(goto_out_of_finally(g_seven), g_seven)
    t |> equal(goto_out_of_finally(0), 5)
    t |> equal(g_final, 2, "the finally section ran on both ways out")
    unsafe {
        remove_jit(@@goto_named)
        remove_jit(@@goto_out_of_finally)
    }
}

[persistent]
struct KeptBox {
    v : int
    w : float
}

[export, sideeffects]
def persistent_round(k : int) : int {
    var p = new KeptBox   // nolint:STYLE013 the new without a literal is the form under test
    p.v = k
    p.w = 2.5
    let r = p.v * 2 + int(p.w * 2.0)
    unsafe {
        delete p
    }
    return r + (p == null ? 1000 : 0)
}

[export, sideeffects]
def persistent_literal(k : int) : int {
    var p = new KeptBox(v = k, w = 2.5)
    let r = p.v * 2 + int(p.w * 2.0)
    unsafe {
        delete p
    }
    return r
}

[export, sideeffects]
def drop_kept(var p : KeptBox?) : int {
    let r = p == null ? -1 : p.v
    unsafe {
        delete p
    }
    return r
}

[test(description = "new and delete of a struct the persistent heap holds, the delete of one the interpreter made included - native answers equal the interpreter's")]
def test_persistent_delete(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = persistent_round(g_seven)
    t |> equal(want, 1019)
    jit_these(t, ["persistent_round", "persistent_literal", "drop_kept"])
    t |> success(has_jit_fastpath(@@persistent_round) && has_jit_fastpath(@@drop_kept),
                 "the kernels run native code")
    for (_i in range(100)) {
        t |> equal(persistent_round(g_seven), want)
        t |> equal(persistent_literal(g_seven), 19)
    }
    var made = new KeptBox
    made.v = 42
    t |> equal(drop_kept(made), 42)
    t |> equal(drop_kept(null), -1)
    unsafe {
        remove_jit(@@persistent_round)
        remove_jit(@@persistent_literal)
        remove_jit(@@drop_kept)
    }
}

[export, sideeffects]
def wide_constructors(x : float; i : int; k : int) : float {
    let zf = vfloat8()
    let lanes = vfloat8(x, x + 1.0, x + 2.0, x + 3.0, x + 4.0, x + 5.0, x + 6.0, x + 7.0)
    let zi = vint16()
    let ints = vint8(i, i + 1, i + 2, i + 3, i + 4, i + 5, i + 6, i + 7)
    let uints = vuint16(1u, 2u, 3u, 4u, 5u, 6u, 7u, 8u, 9u, 10u, 11u, 12u, 13u, 14u, 15u, uint(i))
    let zu = vuint8()
    return (zf[k] + lanes[k] * 10.0 + float(zi[k + 8]) + float(ints[k]) * 100.0
        + float(uints[15] + uints[k]) * 1000.0 + float(zu[k]))
}

[test(description = "a wide vector from no arguments is zero and from one argument a lane takes them in order - native answers equal the interpreter's")]
def test_wide_constructors(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var want <- [for (k in range(8)); wide_constructors(g_fa, g_seven, k)]
    t |> equal(want[2], (3.25 + 2.0) * 10.0 + 900.0 + 10000.0)
    jit_these(t, ["wide_constructors"])
    for (k, w in range(8), want) {
        t |> equal(wide_constructors(g_fa, g_seven, k), w, "lane {k}")
    }
    unsafe {
        remove_jit(@@wide_constructors)
    }
}

[export, sideeffects]
def range_kinds(n : uint64; f : float; d : double) : double {
    var total = 0.0lf
    for (u in urange64(n)) {
        total += double(u)
    }
    for (u in urange64(3000000000ul, 3000000000ul + n)) {
        total += double(u - 3000000000ul) * 2.0lf
    }
    let by_float = range(f)
    for (i in by_float) {
        total += double(i) * 100.0lf
    }
    let by_double = range(1.0lf, d)
    for (i in by_double) {
        total += double(i) * 1000.0lf
    }
    var direct = 0.0lf
    for (i in range(f)) {
        direct += double(i) * 100.0lf
    }
    for (i in range(1.0lf, d)) {
        direct += double(i) * 1000.0lf
    }
    return total + sqrt(d * d + 0.5lf) + direct
}

[test(description = "urange64 calls as loop sources, ranges made from a float and from doubles, and the double square root - native answers equal the interpreter's")]
def test_range_kinds(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = range_kinds(5ul, 3.75, 4.5lf)
    let want_none = range_kinds(0ul, 0.5, 0.25lf)
    t |> equal(want, (10.0lf + 20.0lf) + (300.0lf + 6000.0lf) * 2.0lf + sqrt(20.25lf + 0.5lf),
               "ends are cut to whole numbers")
    jit_these(t, ["range_kinds"])
    t |> equal(range_kinds(5ul, 3.75, 4.5lf), want)
    t |> equal(range_kinds(0ul, 0.5, 0.25lf), want_none)
    unsafe {
        remove_jit(@@range_kinds)
    }
}

[export, sideeffects]
def body_of(x : int) : Body => Body(mass = float(x), x = float3(float(x) * 0.5))

[export, sideeffects]
def invoke_by_value(blk : block<(x : int) : Body>; f : function<(x : int) : Body>;
                    l : lambda<(x : int) : Body>; k : int) : float {
    let a = invoke(blk, k)
    let b = invoke(f, k + 1)
    let c = invoke(l, k + 2)
    return a.mass + b.mass * 10.0 + c.mass * 100.0 + a.x.x + b.x.y * 1000.0 + c.x.z * 10000.0
}

[test(description = "invoke of a block, of a function and of a lambda that return a struct by value builds it where the invoke says - native answers equal the interpreter's")]
def test_invoke_by_value(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let bias = g_seven
    var lam <- @capture(= bias)(x : int) : Body {
        return Body(mass = float(x + bias), x = float3(float(bias)))
    }
    let want = invoke_by_value($(x : int) : Body {
        return Body(mass = float(x) * 3.0, x = float3(1.0, 2.0, 3.0))
    }, @@body_of, lam, 3)
    t |> equal(want, 9.0 + 40.0 + 1200.0 + 1.0 + 2000.0 + 70000.0)
    jit_these(t, ["invoke_by_value", "body_of"])
    t |> success(has_jit_fastpath(@@invoke_by_value), "invoke_by_value runs native code")
    let got = invoke_by_value($(x : int) : Body {
        return Body(mass = float(x) * 3.0, x = float3(1.0, 2.0, 3.0))
    }, @@body_of, lam, 3)
    t |> equal(got, want)
    unsafe {
        remove_jit(@@invoke_by_value)
        remove_jit(@@body_of)
        delete lam
    }
}

[export, sideeffects]
def grow_while_walking(var a : array<int>) : int {
    var total = 0
    for (x in a) {
        total += x
        a |> push(x)   // nolint:PERF006 the array lock refuses this push in the loop
    }
    return total
}

[test(description = "a push onto a dynamic array inside a for over it raises the interpreter's panic: the loop locked the array")]
def test_array_lock(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var interpreted = false
    var a <- [1, 2, 3]
    try {
        grow_while_walking(a)
    } recover {
        interpreted = true
    }
    t |> success(interpreted, "the interpreter raises the panic")
    jit_these(t, ["grow_while_walking"])
    t |> success(has_jit_fastpath(@@grow_while_walking), "grow_while_walking runs native code")
    var native = false
    var b <- [1, 2, 3]
    try {
        grow_while_walking(b)
    } recover {
        native = true
    }
    t |> success(native, "native code raises the panic too")
    var empty_one : array<int>
    t |> equal(grow_while_walking(empty_one), 0, "a loop over no elements pushes nothing")
    unsafe {
        remove_jit(@@grow_while_walking)
    }
}

[export, sideeffects]
def deep_sum(n : int) : int {
    var acc = n
    if (n > 0) {
        acc += deep_sum(n - 1)
    }
    return acc
}

var g_deep_by_address : function<(n : int) : int>

[export, sideeffects]
def deep_by_address(n : int) : int {
    var acc = n
    if (n > 0) {
        acc += invoke(g_deep_by_address, n - 1)
    }
    return acc
}

//! seven parameters are more than a native entry takes, so C++ enters
//! this one with no wrapper to set the floor or to put it back
[export, sideeffects]
def deep_under_recover(a, b, c, d, e, f, n : int) : bool {
    var caught = false
    try {
        invoke(g_deep_by_address, a + b + c + d + e + f + n)
    } recover {
        caught = true
    }
    return caught
}

//! where the machine stack ends for native code under this context,
//! null when no entry from C++ is open
def private stack_floor() : void? {
    unsafe {
        let ctx = addr<uint8?>(this_context())
        return *reinterpret<void ??>(ctx + int(CONTEXT_OFFSET_OF_JIT_STACK_FLOOR))
    }
}

[test(description = "with a limit on the machine stack, native code that nests past it raises a stack overflow panic that names the option, whether it calls itself by name or by address, and a call within the limit runs; the limit is in force from the entry C++ comes in at until that entry returns or a panic leaves it")]
def test_machine_stack_limit(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var prog = JitProgram()
    prog.dump = true
    prog.stack_size = 65536u
    jit_globals(prog, this_context())
    jit_into(t, prog, ["deep_sum", "deep_by_address", "deep_under_recover"])
    let code = jit_install(prog, this_context())
    g_deep_by_address = @@deep_by_address
    //! a call by name from this test would reach the code the test itself
    //! was compiled with: the new code is entered by address
    let by_name_code = @@deep_sum
    let by_address_code = @@deep_by_address
    let outside = stack_floor()
    t |> equal(invoke(by_name_code, 100), 5050, "by name, within the limit")
    t |> equal(invoke(by_address_code, 100), 5050, "by address, within the limit")
    t |> success(stack_floor() == outside, "the entry put the floor back when it returned")
    var by_name = false
    try {
        invoke(by_name_code, 5000)
    } recover {
        by_name = true
    }
    t |> success(by_name, "five thousand deep by name is past 64 KB")
    t |> success(stack_floor() == outside, "the panic put the floor back")
    var by_address = false
    try {
        invoke(by_address_code, 5000)
    } recover {
        by_address = true
    }
    t |> success(by_address, "five thousand deep by address is past 64 KB")
    t |> equal(invoke(by_name_code, 100), 5050, "and a call within the limit still runs")
    let under_recover_code = @@deep_under_recover
    t |> success(invoke(under_recover_code, 0, 0, 0, 0, 0, 0, 5000), "a recover in native code")
    t |> success(stack_floor() == outside, "and puts the floor back when no entry of its own does")
    let map <- jit_map(prog, code, "tests/test_jit_x64.das")
    let overflow = "stack overflow, jit_max_stack_size 65536 exceeded in deep_sum"
    let stub = find_index_if(map.rows) $(row) {
        return row.kind == MapKind.stub && row.name |> starts_with(overflow)
    }
    t |> success(stub >= 0, "the panic names the option and the function")
    unsafe {
        remove_jit(@@deep_sum)
        remove_jit(@@deep_by_address)
        remove_jit(@@deep_under_recover)
    }
}

[test(description = "a native call past the program's cap on nested calls raises the interpreter's stack overflow panic, and a call within the cap runs; a call of native code by its address does not count against the cap, and nests deeper than the interpreter's own stack lets a call through it go")]
def test_call_depth_cap(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    t |> equal(deep_sum(200), 20100)
    var prog = JitProgram()
    prog.dump = true
    prog.fast_cap = 50u
    prog.framed_cap = 50u
    jit_globals(prog, this_context())
    jit_into(t, prog, ["deep_sum", "deep_by_address"])
    let code = jit_install(prog, this_context())
    t |> success(has_jit_fastpath(@@deep_sum), "deep_sum runs native code")
    let through = @@deep_sum
    t |> equal(invoke(through, 20), 210, "within the cap")
    var caught = false
    try {
        invoke(through, 200)
    } recover {
        caught = true
    }
    t |> success(caught, "past the cap the check raised the panic")
    let map <- jit_map(prog, code, "tests/test_jit_x64.das")
    let overflow = "stack overflow, max_framed_call_depth 50 exceeded"
    let stub = find_index_if(map.rows) $(row) {
        return row.kind == MapKind.stub && row.name |> starts_with(overflow)
    }
    t |> success(stub >= 0, "the panic names the framed cap")
    let limit = find_index_if(map.rows) $(row) {
        return row.kind == MapKind.stub && find(row.name, "jit_max_stack_size") >= 0
    }
    t |> equal(limit, -1, "with no limit on the machine stack no function checks it")
    t |> equal(invoke(through, 20), 210, "the depth count is back where it was after the panic")
    g_deep_by_address = @@deep_by_address
    t |> equal(deep_by_address(20), 210, "a call by address")
    t |> equal(deep_by_address(1000), 500500, "a thousand deep, past the cap of calls by name")
    unsafe {
        remove_jit(@@deep_sum)
        remove_jit(@@deep_by_address)
    }
}

[test(description = "write_dump writes the code as loaded and its map: the bytes read back, and the map file parses to the same rows")]
def test_write_dump(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var prog = JitProgram()
    prog.dump = true
    jit_globals(prog, this_context())
    jit_into(t, prog, ["fibR", "use_apply"])
    let code = jit_install(prog, this_context())
    var map <- jit_map(prog, code, "tests/test_jit_x64.das")
    var error = ""
    let dir = create_temp_directory("jit_x64_dump", error)
    t |> equal(error, "")
    let prefix = path_join(dir, "dumped")
    t |> success(write_dump(map, prog.a.code, prefix), "both files were written")
    var bytes : array<uint8>
    bytes |> resize(length(prog.a.code))
    var read = 0
    fopen("{prefix}.bin", "rb") $(f) {
        if (f != null) {
            read = fread(f, bytes)
        }
    }
    t |> equal(read, length(prog.a.code))
    t |> equal(int(stat("{prefix}.bin").size), length(prog.a.code),
               "the file holds nothing past the code")
    var same = true
    for (a, b in bytes, prog.a.code) {
        same &&= a == b
    }
    t |> success(same, "the bytes read back")
    let back <- parse_map(fread("{prefix}.map"))
    t |> equal(back.error, "")
    t |> equal(length(back.rows), length(map.rows))
    for (a, b in back.rows, map.rows) {
        t |> success(a.offset == b.offset && a.kind == b.kind && a.name == b.name,
                     "row {b.name} reads back")
    }
    rmdir_rec(dir, error)
    unsafe {
        remove_jit(@@fibR)
        remove_jit(@@use_apply)
    }
}

[test(description = "dump_prefix puts the dump of a program under the folder it is given, and under .cache/daslang/jit_x64 of the das root when the folder is empty")]
def test_dump_prefix_folder(t : T?) {
    let cache = path_join(get_das_root(), ".cache/daslang/jit_x64")
    t |> equal(dump_prefix("a/prog.das"), path_join(cache, "prog"))
    t |> equal(dump_prefix("a/prog.das", "out"), path_join("out", "prog"))
}

[export, sideeffects]
def homes_arith(a, b : int; x : int64) : int64 {
    var p = a
    var q = b
    var third = a + b
    p += q + third
    p -= 3
    p *= q
    q <<= 2
    q >>= 1
    p /= 7
    p %= 1000
    p ^= q
    p |= 1
    p &= 0x7fff
    let pre = ++q
    let post = q++
    q--
    --q
    third = p + q
    p = third
    return int64(p) * 1000l + int64(pre + post + q + third) + x
}

[export, sideeffects]
def homes_wide(x : int64; u : uint) : int64 {
    var l = x
    var v = u
    l *= 3l
    l /= 7l
    l <<= 3
    v /= 3u
    v >>= 1
    v += 5u
    l += int64(v)
    return l
}

[export, sideeffects]
def homes_scopes(n : int) : int {
    var total = 0
    for (i in range(n)) {
        var inner = i
        inner += total
        let both = inner + (inner++)
        total += both - inner
        if ((i & 1) != 0) {
            let deeper = inner * 2
            total += deeper
        }
    }
    var after = total
    after++
    var moved = 0
    var from = n
    moved <- from
    return after + moved + from
}

[export, sideeffects]
def homes_call(blk : block<(v : int) : void>) {
    invoke(blk, 11)
}

[export, sideeffects]
def homes_bodies(n : int) : int {
    var kept = n
    var plain = n * 3
    try {
        var local = kept
        local *= 2
        kept = local
    } recover {
        kept = -1
    }
    plain += kept
    var seen = 0
    homes_call() $(v) {
        var mine = v
        mine += 5
        seen = mine
    }
    var held = n
    {
        var counted = n
        counted++
        held += counted
    } finally {
        held += 100
    }
    return plain + seen + held
}

var g_homes_seen = -1

[export, sideeffects]
def homes_final(early : bool) {
    if (early) {
        return
    }
    var late = 12345
    late++
} finally {
    g_homes_seen = late
}

[test(description = "whole-number locals that live in registers compute what the interpreter computes: every store, both widths, a register reused by a later scope, a read ahead of a write in one expression, and the locals a try, a block or a finally section keeps in memory")]
def test_register_homes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let arith = homes_arith(41, 6, 9l)
    let wide = homes_wide(123456789012l, 4000000000u)
    let scopes = homes_scopes(9)
    let bodies = homes_bodies(5)
    homes_final(true)
    let early_seen = g_homes_seen
    homes_final(false)
    let late_seen = g_homes_seen
    jit_these(t, ["homes_arith", "homes_wide", "homes_scopes", "homes_call",
                             "homes_bodies", "homes_final"])
    t |> equal(homes_arith(41, 6, 9l), arith)
    t |> equal(homes_wide(123456789012l, 4000000000u), wide)
    t |> equal(homes_scopes(9), scopes)
    t |> equal(homes_bodies(5), bodies)
    homes_final(true)
    t |> equal(g_homes_seen, early_seen, "a finally section reads a local no path initialized")
    homes_final(false)
    t |> equal(g_homes_seen, late_seen)
    unsafe {
        remove_jit(@@homes_arith)
        remove_jit(@@homes_wide)
        remove_jit(@@homes_scopes)
        remove_jit(@@homes_call)
        remove_jit(@@homes_bodies)
        remove_jit(@@homes_final)
    }
}

[export, sideeffects]
def fork_chain(n : int) : int =>
    (n == 0 ? 10 : n == 1 ? 11 : n == 2 ? 12 : n == 3 ? 13 : n == 4 ? 14 : n == 5 ? 15
        : n == 6 ? 16 : 17)

[export, sideeffects]
def fork_chain_float(n : int) : float =>
    (n == 0 ? 1.5 : n == 1 ? 2.5 : n == 2 ? 3.5 : n == 3 ? 4.5 : n == 4 ? 5.5 : n == 5 ? 6.5
        : n == 6 ? 7.5 : 8.5)

[export, sideeffects]
def seven_refs(var a, b, c, d, e, f, g : int&) : int {
    a++
    return a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g
}

[export, sideeffects]
def seven_elements(n : int) : int {
    var cells : int[8]
    for (i in range(8)) {
        cells[i] = n + i
    }
    return seven_refs(cells[n], cells[n + 1], cells[n + 2], cells[n + 3], cells[n + 4],
                      cells[n + 5], cells[n + 6])
}

[export, sideeffects]
def constant_pointer(n : int) : int {
    unsafe {
        return n + int(*reinterpret<uint8?>(";"))
    }
}

[test(description = "an expression that needs more registers than the pool has still compiles: a chain of eight ?: arms of whole numbers and of floats, seven element addresses passed to one call, and a dereference of a string constant's address")]
def test_pool_runs_out(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var forks : array<int>
    var float_forks : array<float>
    forks |> reserve(9)
    float_forks |> reserve(9)
    for (n in range(9)) {
        forks |> push(fork_chain(n))
        float_forks |> push(fork_chain_float(n))
    }
    let elements = seven_elements(1)
    let pointed = constant_pointer(5)
    jit_these(t, ["fork_chain", "fork_chain_float", "seven_refs", "seven_elements",
                             "constant_pointer"])
    for (n in range(9)) {
        t |> equal(fork_chain(n), forks[n])
        t |> equal(fork_chain_float(n), float_forks[n])
    }
    t |> equal(seven_elements(1), elements)
    t |> equal(constant_pointer(5), pointed)
    unsafe {
        remove_jit(@@fork_chain)
        remove_jit(@@fork_chain_float)
        remove_jit(@@seven_refs)
        remove_jit(@@seven_elements)
        remove_jit(@@constant_pointer)
    }
}

[export, sideeffects]
def pointer_walk(n : int; wide : int64) : int64 {
    var cells : int[32]
    for (i in range(32)) {
        cells[i] = i * 3 + n
    }
    unsafe {
        var p = addr(cells[8])
        let q = p + 5
        let r = q - 2
        p += 3
        p++
        p--
        p -= 1
        let by_uint = p + 2u
        let by_int64 = p + wide
        let by_uint64 = p + 4ul
        let by_variable = p + n
        let backwards = q + (-n)
        p += n
        p -= wide
        let apart = q - p
        let behind = p - q
        return (int64(*p + *q * 2 + *r * 3 + *by_uint + *by_int64 + *by_uint64 + *by_variable
            + *backwards) * 1000l + apart * 10l + behind)
    }
}

[test(description = "pointer arithmetic compiles in place and gives what the runtime's functions give: a step and a move by int, uint, int64 and uint64 counts, forward and back, ++ and --, and the distance between two pointers")]
def test_pointer_arithmetic(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let expected = pointer_walk(2, 3l)
    jit_these(t, ["pointer_walk"])
    t |> equal(pointer_walk(2, 3l), expected)
    unsafe {
        remove_jit(@@pointer_walk)
    }
}

[export, sideeffects]
def rounds_of(a, b : int) : int {
    var n = 0
    for (_ in range(a, b)) {
        n++
    }
    return n
}

[export, sideeffects]
def rounds_of_unsigned(a, b : uint) : int {
    var n = 0
    for (_ in urange(a, b)) {
        n++
    }
    return n
}

[export, sideeffects]
def rounds_of_wide(a, b : int64; ua, ub : uint64) : int {
    var n = 0
    for (_ in range64(a, b)) {
        n++
    }
    for (_ in urange64(ua, ub)) {
        n += 100
    }
    return n
}

[export, sideeffects]
def rounds_until_break(a, b : int; stop : int) : int {
    var n = 0
    for (_ in range(a, b)) {
        n++
        break if (n == stop)
    }
    return n
}

[export, sideeffects]
def rounds_of_constants() : int {
    var n = 0
    for (_ in urange(5u, 0x80000005u)) {
        n++
        break if (n >= 4)
    }
    for (_ in urange(0x80000005u, 5u)) {
        n += 100
    }
    for (_ in range(-2, 3)) {
        n += 1000
    }
    return n
}

[export, sideeffects]
def rounds_with_continue(total : int) : int {
    var n = 0
    var odd = 0
    for (_ in range(total)) {
        n++
        continue if ((n & 1) == 0)
        odd++
    }
    for (_ in range(7)) {
        odd += 1000
    }
    for (_ in range(5, 5)) {
        odd += 1000000
    }
    return odd
}

[export, sideeffects]
def counter_in_register(n : int; wide : int64) : int64 {
    var sum = 0l
    for (i in range(n)) {
        for (j in range(i, n)) {
            sum += int64(i * 3 + j)
        }
    }
    for (u in urange(3u, uint(n))) {
        sum += int64(u)
    }
    for (l in range64(wide, wide + 4l)) {
        sum += l
    }
    var cells : int[4]
    for (i, c in range(n), cells) {
        c = i
        sum += int64(c)
    }
    for (_, c in range(n), cells) {
        sum += int64(c) * 2l
    }
    return sum
}

[test(description = "a range loop whose variable lives in a register, and one whose unread variable only counts the rounds down, make the rounds the interpreter makes: signed, unsigned and 64-bit ranges, constant ones above INT_MAX, an empty and a reversed one, a span wider than 32 bits left by break, continue, nested loops and a loop over two sources")]
def test_loop_counters(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let plain = rounds_of(-3, 4) * 100 + rounds_of(5, 5) * 10 + rounds_of(9, 2)
    let unsigned = rounds_of_unsigned(2u, 9u) * 10 + rounds_of_unsigned(9u, 2u)
    let wide = rounds_of_wide(-2l, 3l, 1ul, 4ul) + rounds_of_wide(3l, -2l, 4ul, 1ul)
    let broken = rounds_until_break(INT_MIN, INT_MAX, 3) * 10 + rounds_until_break(0, 2, 5)
    let constants = rounds_of_constants()
    let skipped = rounds_with_continue(9)
    let counted = counter_in_register(4, 10000000000l)
    jit_these(t, ["rounds_of", "rounds_of_unsigned", "rounds_of_wide",
                             "rounds_until_break", "rounds_with_continue", "counter_in_register",
                             "rounds_of_constants"])
    t |> equal(rounds_of(-3, 4) * 100 + rounds_of(5, 5) * 10 + rounds_of(9, 2), plain)
    t |> equal(rounds_of_unsigned(2u, 9u) * 10 + rounds_of_unsigned(9u, 2u), unsigned)
    t |> equal(rounds_of_wide(-2l, 3l, 1ul, 4ul) + rounds_of_wide(3l, -2l, 4ul, 1ul), wide)
    t |> equal(rounds_until_break(INT_MIN, INT_MAX, 3) * 10 + rounds_until_break(0, 2, 5), broken)
    t |> equal(rounds_of_constants(), constants)
    t |> equal(rounds_with_continue(9), skipped)
    t |> equal(counter_in_register(4, 10000000000l), counted)
    unsafe {
        remove_jit(@@rounds_of)
        remove_jit(@@rounds_of_unsigned)
        remove_jit(@@rounds_of_wide)
        remove_jit(@@rounds_until_break)
        remove_jit(@@rounds_with_continue)
        remove_jit(@@rounds_of_constants)
        remove_jit(@@counter_in_register)
    }
}

[export, sideeffects]
def five_weighed(a, b, c, d, e : int) : int {
    var total = 0
    for (round in range(2)) {
        total += a + 2 * b + 3 * c + 4 * d + 5 * e + round
    }
    return total
}

[export, sideeffects]
def five_computed(n : int) : int =>
    five_weighed(n + 1, n * 2, n - 3, n + 4, n * 5) + five_weighed(n, n, 3, n + 1, 5)

[export, sideeffects]
def six_weighed(a, b, c, d, e, f : int) : int {
    var total = 0
    for (round in range(2)) {
        total += a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + round
    }
    return total
}

[export, sideeffects]
def six_computed(n : int) : int => six_weighed(n, n + 1, n * 2, n - 3, n + 4, n * 5)

[export, sideeffects]
def seven_weighed(a, b, c, d, e, f, g : int) : int {
    var total = 0
    for (round in range(2)) {
        total += a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g + round
    }
    return total
}

[export, sideeffects]
def seven_computed(n : int) : int =>
    seven_weighed(n, n + 1, n * 2, n - 3, n + 4, n * 5, n + 6)

[export, sideeffects]
def chained(a, b, c : int) : int => (a + b) * (a - c) + (a ^ c) * b + a * c

[export, sideeffects]
def traded(a, b : int) : int {
    var first = b
    var second = a
    for (round in range(3)) {
        first += second + round
        second -= round
    }
    return first * 100 + second + a * 7 - b
}

[export, sideeffects]
def kinds_weighed(k : int; f : float; p : int?; s : string; d : double) : double {
    var total = 0.lf
    for (round in range(2)) {
        total += double(k + round) + double(f) + double(*p) + double(length(s)) + d
    }
    return total
}

[export, sideeffects]
def kinds_computed(n : int) : double {
    var cell = n * 2
    return kinds_weighed(n + 1, float(n) * 0.5, unsafe(addr(cell)), "four", double(n) * 0.25lf)
}

[export, sideeffects]
def spent(var left : int; step : int) : int {
    var rounds = 0
    while (left > 0) {
        left -= step
        rounds ++
    }
    return rounds
}

[export, sideeffects]
def sum_cells(p : int?; n : int) : int {
    var q = p
    var total = 0
    for (_ in range(n)) {
        total += *q
        q = unsafe(q + 1)
    }
    return total
}

[export, sideeffects]
def cell_at(var p : int?; i : int) : int? {
    var q = p
    for (_ in range(i)) {
        q = unsafe(q + 1)
    }
    return q
}

[export, sideeffects]
def flag_of(a, b : int) : bool {
    var left = a
    for (round in range(2)) {
        left += round
    }
    return left * 3 > b + 1
}

[export, sideeffects]
def natives_total(n : int) : double {
    var cells : int[8]
    for (i in range(8)) {
        cells[i] = i * n + 1
    }
    let whole = (five_computed(n) + six_computed(n) + seven_computed(n) + traded(n, n * 3)
        + chained(n, n * 11, n + 2)
        + spent(n * 10, 3) + (flag_of(n, 5) ? 1 : 0) + (flag_of(1, n) ? 10 : 0))
    var p = unsafe(addr(cells[0]))
    return double(whole + sum_cells(p, 8) + *cell_at(p, n % 8)) + kinds_computed(n)
}

[test(description = "a call between compiled functions passes its arguments in registers: five computed ones that wait on each other for a register, six that fill the registers and seven that go through the argument array, two that are read through the function, three of which one must leave its register before another enters it, a float, a double, a string and a pointer beside whole numbers, a parameter written in its register, a pointer walked in its register, and results that are a pointer and a boolean; a caller compiled alone reaches its interpreted callees and gives the same")]
def test_native_calls(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = natives_total(g_seven)
    let callees = ["five_weighed", "five_computed", "six_weighed", "six_computed", "seven_weighed",
                   "seven_computed", "traded", "chained", "kinds_weighed",
                   "kinds_computed", "spent", "sum_cells", "cell_at", "flag_of"]
    for (alone in [false, true]) {
        var inscope names = ["natives_total"]
        if (!alone) {
            names |> push_from(callees)
        }
        jit_these(t, names)
        t |> equal(natives_total(g_seven), want, "with {names} native")
        t |> equal(seven_computed(g_seven), 875, "seven parameters, the last through the array")
        t |> equal(traded(g_seven, g_seven * 3), 4432, "two parameters in each other's place")
        t |> equal(chained(g_seven, g_seven * 11, g_seven + 2), 973,
                   "each of three parameters reached its own register")
        unsafe {
            remove_jit(@@natives_total)
            if (!alone) {
                remove_jit(@@five_weighed)
                remove_jit(@@five_computed)
                remove_jit(@@six_weighed)
                remove_jit(@@six_computed)
                remove_jit(@@seven_weighed)
                remove_jit(@@seven_computed)
                remove_jit(@@traded)
                remove_jit(@@chained)
                remove_jit(@@kinds_weighed)
                remove_jit(@@kinds_computed)
                remove_jit(@@spent)
                remove_jit(@@sum_cells)
                remove_jit(@@cell_at)
                remove_jit(@@flag_of)
            }
        }
    }
}

[export, sideeffects]
def remainders(a, b : int; ua, ub : uint) : int64 {
    var m = a
    m %= b
    var um = ua
    um %= ub
    return int64(a % b) * 1000003l + int64(m) + int64(ua % ub) * 7l + int64(um)
}

[test(description = "the remainder of 32-bit whole numbers by a variable is what the interpreter gives: operands of either sign, unsigned ones past the signed range, the largest and the smallest int by each other, and the smallest int by -1, which is zero and does not fault")]
def test_remainder_by_variable(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["remainders"])
    t |> equal(remainders(7, 3, 7u, 3u), 1000012l)
    t |> equal(remainders(-7, 3, 4000000000u, 3000000007u), 7998999940l)
    t |> equal(remainders(7, -3, 0xffffffffu, 0x80000001u), 17180869172l)
    t |> equal(remainders(-7, -3, 5u, 0xffffffffu), -999964l)
    t |> equal(remainders(INT_MIN, -1, 0x80000000u, 0xffffffffu), 17179869184l)
    t |> equal(remainders(INT_MIN, 1, 0xffffffffu, 1u), 0l)
    t |> equal(remainders(INT_MAX, INT_MIN, 0xfffffffeu, 0xffffffffu), 2147526596672940l)
    t |> equal(remainders(INT_MIN, INT_MAX, 0x80000000u, 0x7fffffffu), -999996l)
    unsafe(remove_jit(@@remainders))
}

[export, sideeffects]
def checked_cell(cells : int[4]; i : int) : int => cells[i] + i

[test(description = "the code a failed check jumps to raises a panic and is not a call the plan counts: a function with a parameter in a register a call changes and an index check compiles once")]
def test_check_is_not_a_call(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var prog = JitProgram()
    jit_globals(prog, this_context())
    this_module() |> for_each_function("checked_cell") $(fun) {
        t |> equal(jit_function(prog, fun), "", "checked_cell")
    }
    t |> equal(prog.replanned, 0, "the function was planned once")
    jit_install(prog, this_context())
    let cells = fixed_array(3, 5, 7, 11)
    t |> equal(checked_cell(cells, 2), 9)
    unsafe(remove_jit(@@checked_cell))
}

[export, sideeffects]
def read_after_goto(n : int) : int {
    var total = n
    var round = 0
    let step = n * 3
    label 0:
    total += step + step + step + step + step + step
    let o1 = total + 1
    let o2 = total + 2
    let o3 = total + 3
    let o4 = total + 4
    let o5 = total + 5
    total = (o1 + o1 + o1 + o1 + o1 + o1 + o2 + o2 + o2 + o2 + o2 + o2 + o3 + o3 + o3 + o3 + o3 + o3
        + o4 + o4 + o4 + o4 + o4 + o4 + o5 + o5 + o5 + o5 + o5 + o5) % 1000003
    round ++
    if (round < 3) {
        goto label 0
    }
    return total
}

[test(description = "a variable keeps its register to the end of a block that has a label: a goto back to the label reads it again after the last statement that names it, with enough later variables to take every register it could have given up")]
def test_register_kept_past_goto(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["read_after_goto"])
    t |> equal(read_after_goto(g_seven), 791961)
    unsafe(remove_jit(@@read_after_goto))
}

struct Span {
    pad : int
    cells : array<int>
    within : range
}

[export, sideeffects]
def sum_span(var span : Span?; shift : int) : int {
    var total = 0
    for (at in span.within) {
        total += span.cells[shift + at - span.within.x]
    }
    return total
}

[test(description = "a pointer that lives in a register a call changes keeps that register while the places behind it are read: a loop takes its range and its elements through the pointer, round after round")]
def test_pointer_home_is_kept(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var inscope span = Span(within = range(3, 7))
    span.cells <- [1, 10, 200, 3000, 40000]
    jit_these(t, ["sum_span"])
    t |> equal(sum_span(unsafe(addr(span)), 1), 43210)
    unsafe(remove_jit(@@sum_span))
}

[export, sideeffects]
def bit_scans(a : uint; b : uint64) : uint64 =>
    uint64(ctz(a)) + uint64(clz(a)) * 100ul + ctz(b) * 10000ul + clz(b) * 1000000ul

[test(description = "ctz and clz of 32- and 64-bit numbers compile in place and give what the runtime's functions give: the lowest bit alone, the highest bit alone, and a run of bits in the middle")]
def test_bit_scans(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["bit_scans"])
    t |> equal(bit_scans(1u, 1ul), 0x3c159dcul)
    t |> equal(bit_scans(0x80000000u, 0x8000000000000000ul), 0x99d0ful)
    t |> equal(bit_scans(0x00f0u, 0x0000ff0000000000ul), 0xfa47e4ul)
    unsafe(remove_jit(@@bit_scans))
}

[export, sideeffects]
def bound_objects(value : int) : int {
    let made = new ExprConstInt(at = LineInfo(line = uint(value)), value = value)
    var bare = new ExprConstInt
    bare.value = made.value + 1
    var named = new Variable(name := "seven")
    var other = new Variable
    other.name := named.name
    return (int(made.at.line) * 100000 + made.value * 1000 + bare.value * 10
        + (other.name == "seven" ? 5 : 0))
}

[test(description = "new of a type the runtime binds is made by the type's own function, with and without field values, a literal of a bound struct fills its fields in place, and a clone of a bound string runs the type's clone")]
def test_bound_objects(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    ast_gc_guard() {
        let want = bound_objects(7)
        t |> equal(want, 707085)
        jit_these(t, ["bound_objects"])
        t |> success(has_jit_fastpath(@@bound_objects), "bound_objects runs native code")
        t |> equal(bound_objects(7), want)
        t |> equal(bound_objects(31), 3131325)
        unsafe(remove_jit(@@bound_objects))
    }
}

[export, sideeffects]
def small_lanes(a : ushort4; b : byte4; at : int) : int {
    let back = a.wzyx
    let pair = a.yz
    let low = b.x
    let pick = b[at]
    let fixed = b[2]
    let none = default<ushort4>
    return (int(back.x) + int(back.w) * 10 + int(pair.x) * 100 + int(pair.y) * 1000
        + int(low) * 10000 + int(pick) * 100000 + int(fixed) * 1000000 + int(none.z)
        + (2..9).y * 10000000)
}

[export, sideeffects]
def lane_past_the_end(v : float2) : float => v[3]

[test(description = "lanes of a vector of 8- and 16-bit lanes read by swizzle, in order and permuted, and by a constant and a variable index; a constructor of no scalars is zero; a constant index past the last lane panics when it runs")]
def test_small_lanes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let a = ushort4(257u, 2u, 3u, 1000u)
    let b = byte4(5, 6, 7, 8)
    let want = small_lanes(a, b, 3)
    t |> equal(want, 97856770)
    jit_these(t, ["small_lanes", "lane_past_the_end"])
    t |> equal(small_lanes(a, b, 3), want)
    t |> equal(small_lanes(a, b, 1), 97656770)
    var caught = false
    try {
        lane_past_the_end(float2(1., 2.))
    } recover {
        caught = true
    }
    t |> success(caught, "the index past the last lane panics")
    unsafe(remove_jit(@@small_lanes))
    unsafe(remove_jit(@@lane_past_the_end))
}

[export, sideeffects]
def odd_keys(n : int) : int {
    var by_float : table<float; int>
    var by_pair : table<int2; int>
    var by_byte : table<int8; int>
    var by_three : table<float3; int>
    for (i in range(n)) {
        by_float[float(i) * 0.5] = i
        by_pair[int2(i, -i)] = i * 2
        by_byte[int8(i)] = i * 3
        by_three[float3(float(i), 1., 2.)] = i * 4
    }
    var total = 0
    for (i in range(n)) {
        total += (by_float?[float(i) * 0.5] ?? -1000) + (by_pair?[int2(i, -i)] ?? -1000)
        total += (by_byte?[int8(i)] ?? -1000) + (by_three?[float3(float(i), 1., 2.)] ?? -1000)
    }
    //! the builtins themselves: the library functions around them are
    //! functions of their own, which this test does not compile
    total += __builtin_table_erase(by_pair, int2(1, -1)) ? 10000000 : 0
    total += __builtin_table_erase(by_pair, int2(1, -1)) ? 20000000 : 0
    total += __builtin_table_key_exists(by_pair, int2(1, -1)) ? 100000 : 0
    total += __builtin_table_key_exists(by_float, 1.5) ? 1000000 : 0
    total += length(by_pair)
    delete by_float
    delete by_pair
    delete by_byte
    delete by_three
    return total
}

[test(description = "tables keyed by a float, a vector of two ints, an 8-bit int and a float3 insert, find and erase their keys in native code")]
def test_table_keys_of_any_type(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = odd_keys(20)
    t |> equal(want, 11001919)
    jit_these(t, ["odd_keys"])
    t |> success(has_jit_fastpath(@@odd_keys), "odd_keys runs native code")
    t |> equal(odd_keys(20), want)
    unsafe(remove_jit(@@odd_keys))
}

[export, sideeffects]
def assign_through_or(var p : int?) : int {
    var spare = 1
    p ?? spare = 7
    return spare
}

[test(description = "an assignment through `??` writes the pointee when the pointer is set and the default variable when it is null")]
def test_assign_through_null_coalescing(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["assign_through_or"])
    var x = 3
    t |> equal(assign_through_or(unsafe(addr(x))), 1)
    t |> equal(x, 7)
    t |> equal(assign_through_or(null), 7)
    unsafe(remove_jit(@@assign_through_or))
}

[export, sideeffects]
def interval_ends(a, b : int) : int {
    let r = interval(a, b)
    var total = 0
    for (i in r) {
        total += i
    }
    return total + r.x * 1000 + r.y * 100000
}

[test(description = "interval builds the range of its two ends in place, as the range constructor does")]
def test_interval(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["interval_ends"])
    t |> success(has_jit_fastpath(@@interval_ends), "interval_ends runs native code")
    t |> equal(interval_ends(3, 7), 703018)
    unsafe(remove_jit(@@interval_ends))
}

typedef distinct Miles = float

[export, sideeffects]
def miles_sum(a, b : float) : float {
    concept_assert(typeinfo sizeof(type<Miles>) == 4, "a distinct float is a float")
    let x = Miles(a)
    var y = Miles(b)
    *y = *y * 2.
    return *x + *y
}

[test(description = "a value of a distinct type lives where a value of its underlying type lives, and `*` of it reads and writes that value")]
def test_distinct_values(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["miles_sum"])
    t |> success(has_jit_fastpath(@@miles_sum), "miles_sum runs native code")
    t |> equal(miles_sum(1.5, 2.25), 6.)
    unsafe(remove_jit(@@miles_sum))
}

[export, sideeffects]
def arm_exits(n : int) : int {
    var total = 0
    for (i in range(10)) {
        try {
            continue if (i == 1)
            break if (i == n - 12)
            return 1000 + total if (i == n)
            panic("odd") if (i == 2)
            total ++
        } recover {
            total += 100
            return -total if (n < 0)
        }
        total += 10
    }
    return total
}

struct ArmPair {
    a : int
    b : int
}

[export, sideeffects]
def arm_exit_by_value(n : int) : ArmPair {
    try {
        return ArmPair(a = n, b = n * 2) if (n > 0)
        try {
            return ArmPair(a = 7, b = n) if (n < -5)
        } recover {
        }
    } recover {
    }
    return ArmPair(a = -1, b = -1)
}

[test(description = "a return, a break and a continue inside an arm of a try leave the function or the loop around the try, from the first arm, from the recover arm and from a try nested in an arm; a result built in memory is returned the same way")]
def test_exits_out_of_try_arms(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["arm_exits", "arm_exit_by_value"])
    t |> success(has_jit_fastpath(@@arm_exits), "arm_exits runs native code")
    t |> equal(arm_exits(5), 1143)
    t |> equal(arm_exits(20), 176)
    t |> equal(arm_exits(30), 198)
    t |> equal(arm_exits(-1), -111)
    let set = arm_exit_by_value(4)
    t |> equal(set.a * 100 + set.b, 408)
    let nested = arm_exit_by_value(-9)
    t |> equal(nested.a * 100 + nested.b, 691)
    let neither = arm_exit_by_value(0)
    t |> equal(neither.a * 100 + neither.b, -101)
    unsafe(remove_jit(@@arm_exits))
    unsafe(remove_jit(@@arm_exit_by_value))
}

struct LitPoint {
    x : int
    y : int
}

variant LitChoice {
    count : int
    ratio : float
}

[export, sideeffects]
def several_records(n : int) : int {
    var points <- array struct<LitPoint>((x = n, y = 2), (x = 3, y = n * 2))
    var choices <- [LitChoice(count = n), LitChoice(ratio = 0.5), LitChoice(count = 7)]
    var pair = new <tuple<int; float>>
    pair._0 = n
    pair._1 = 1.5
    let both = pair._0 + int(pair._1 * 2.)
    let total = (points[0].x + points[1].y * 10 + (choices[0] as count) * 100
        + (choices[1] is ratio ? 1000 : 0) + (choices[2] as count) * 10000 + both * 100000)
    unsafe {
        delete pair
    }
    delete points
    delete choices
    return total
}

[test(description = "a struct literal and a variant literal of several values fill the elements of an array one after another, and new of a tuple is zeroed memory")]
def test_literals_of_several_records(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = several_records(4)
    t |> equal(want, 771484)
    jit_these(t, ["several_records"])
    t |> success(has_jit_fastpath(@@several_records), "several_records runs native code")
    t |> equal(several_records(4), want)
    unsafe(remove_jit(@@several_records))
}

bitfield Flags8 : uint8 {
    first
    second
    third
}

[export, sideeffects]
def flags8(x : Flags8) : int {
    var f = x | Flags8.third
    f = f ^ Flags8.first
    f = f & (Flags8.first | Flags8.third)
    return int(f)
}

[test(description = "or, xor and and of an 8-bit bitfield compile as they do for the wider ones")]
def test_bitfield8_operators(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["flags8"])
    t |> success(has_jit_fastpath(@@flags8), "flags8 runs native code")
    t |> equal(flags8(Flags8.first | Flags8.second), 4)
    t |> equal(flags8(Flags8.second), 5)
    unsafe(remove_jit(@@flags8))
}

[export, sideeffects, never_inline]
def one_more(v : int) : int => v + 1

[export, sideeffects]
def spans_calls(tab : table<int; int>; n : int) : int {
    var seen = n * 3
    if (key_exists(tab, n)) {
        seen += 5
    }
    var a = n * 3
    a += n
    let b = a + 1
    return seen + b + one_more(b)
}

[test(description = "the plan counts a builtin call and a call of a function inside a variable's scope, and a variable last used ahead of a call gives its register up there: the function is planned once")]
def test_plan_counts_calls(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var inscope tab <- { 4 => 1 }
    let want = spans_calls(tab, 4)
    t |> equal(want, 52)
    var prog = JitProgram()
    jit_globals(prog, this_context())
    jit_into(t, prog, ["spans_calls", "one_more"])
    t |> equal(prog.replanned, 0, "each function was planned once")
    jit_install(prog, this_context())
    t |> equal(spans_calls(tab, 4), want)
    t |> equal(spans_calls(tab, 5), 58)
    unsafe {
        remove_jit(@@spans_calls)
        remove_jit(@@one_more)
    }
}

[export, sideeffects]
def nested_arm_return(n : int) : int {
    try {
        try {
            return n * 3 if (n > 0)
        } recover {
        }
    } recover {
    }
    return -1
}

[export, sideeffects]
def return_then_panic(n : int) : int {
    try {
        if (n >= 0) {
            return n
        } finally {
            panic("late") if (n > 0)
        }
    } recover {
    }
    return -7
}

[test(description = "a whole number returned from a try nested in an arm reaches the caller, and a return whose finally section panics is dropped: the recover arm runs and the function goes on")]
def test_nested_and_dropped_arm_exits(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let dropped = return_then_panic(5)
    t |> equal(dropped, -7)
    jit_these(t, ["nested_arm_return", "return_then_panic"])
    t |> equal(nested_arm_return(4), 12)
    t |> equal(nested_arm_return(0), -1)
    t |> equal(return_then_panic(5), dropped)
    t |> equal(return_then_panic(0), 0)
    t |> equal(return_then_panic(-3), -7)
    unsafe {
        remove_jit(@@nested_arm_return)
        remove_jit(@@return_then_panic)
    }
}

[export, sideeffects]
def find_through(p : table<float; int>?; k : float) : int => p?[k] ?? -1

[test(description = "a find through a pointer to a table keyed by a float finds a key, misses one, and misses in a null pointer")]
def test_table_find_through_a_pointer(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var inscope tab <- { 1.5 => 7, 2.5 => 9 }
    jit_these(t, ["find_through"])
    t |> equal(find_through(unsafe(addr(tab)), 1.5), 7)
    t |> equal(find_through(unsafe(addr(tab)), 3.5), -1)
    t |> equal(find_through(null, 1.5), -1)
    unsafe(remove_jit(@@find_through))
}

[export, sideeffects, never_inline]
def four_shorts(a : ushort4) : ushort4 => a

[export, sideeffects]
def swizzle_of_a_value(a : ushort4) : int {
    let back = four_shorts(a).wzyx
    let one = four_shorts(a).y
    return (int(back.x) + int(back.y) * 10 + int(back.z) * 100 + int(back.w) * 1000
        + int(one) * 10000)
}

[export, sideeffects]
def new_choice(n : int) : int {
    var c = new <LitChoice>
    let zero = (*c) is count ? 1 : 0
    unsafe {
        delete c
    }
    var p = LitPoint(x = n, y = 2)
    with (p) {
        x += y
    }
    return zero * 100 + p.x
}

[test(description = "lanes of a small-lane vector that a call returned are read by swizzle; new of a variant is zeroed memory; a with block reads and writes its struct")]
def test_swizzle_of_a_value_and_new_variant(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["four_shorts", "swizzle_of_a_value", "new_choice"])
    t |> equal(swizzle_of_a_value(ushort4(1u, 2u, 3u, 4u)), 21234)
    t |> equal(new_choice(5), 107)
    unsafe {
        remove_jit(@@four_shorts)
        remove_jit(@@swizzle_of_a_value)
        remove_jit(@@new_choice)
    }
}

[export, sideeffects, never_inline]
def point_of(a, b : int) : LitPoint => LitPoint(x = a, y = b)

[export, sideeffects]
def uses_point(n : int) : int {
    let p = point_of(n, n * 2)
    return p.x + p.y * 10
}

[test(description = "a native caller of a function that builds its result in memory passes the result's address ahead of the arguments, to the callee's native entry and through the thunk of an interpreted callee")]
def test_native_call_with_a_result_in_memory(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    for (alone in [false, true]) {
        var inscope names = ["uses_point"]
        if (!alone) {
            names |> push("point_of")
        }
        jit_these(t, names)
        t |> equal(uses_point(3), 63, "with {names} native")
        unsafe {
            remove_jit(@@uses_point)
            if (!alone) {
                remove_jit(@@point_of)
            }
        }
    }
}

[export, sideeffects]
def loops_by_goto(n : int) : int {
    var i = 0
    var total = 0
    label 0:
    total += i
    i ++
    if (i < n) {
        goto label 0
    }
    return total
}

[test(description = "a label a goto jumps back to starts at a multiple of the bytes the program asks for")]
def test_label_alignment(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let plain = aligned_size(t, "loops_by_goto", 1)
    t |> equal(loops_by_goto(10), 45)
    unsafe(remove_jit(@@loops_by_goto))
    let wide = aligned_size(t, "loops_by_goto", 4096)
    t |> equal(loops_by_goto(10), 45)
    t |> success(plain < 4096 && wide > 4096, "the label moved: {plain} and {wide} bytes")
    unsafe(remove_jit(@@loops_by_goto))
}

[export, sideeffects]
def picks(a, b : int; fa, fb : float) : int64 {
    let bits = ((a > b ? 0ul : 1ul) << 3ul) | (a == b ? 7ul : 0x100000000ul)
    let small = a < b ? -1 : 5
    let both = (a > 0 && b > 0) ? 20 : 30
    let flag = a >= b ? true : false
    let floats = fa > fb ? 400 : 500
    let same = fa == fb ? 6000 : 7000
    return (int64(bits) + int64(small) + int64(both) + (flag ? 100l : 200l) + int64(floats)
        + int64(same))
}

[test(description = "a ?: between two constants is picked with no jump and gives what the interpreter gives: 64-bit and negative constants, booleans, a condition joined by &&, and float conditions with a NaN on either side")]
def test_picks_constant(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["picks"])
    t |> equal(picks(3, 2, 1., 2.), 4294974921l)
    t |> equal(picks(2, 3, 2., 1.), 4294974923l)
    t |> equal(picks(-4, -4, 1.5, 1.5), 6650l)
    t |> equal(picks(5, 5, g_nan, 1.), 7640l)
    t |> equal(picks(0, 9, 1., g_nan), 4294975033l)
    unsafe(remove_jit(@@picks))
}

[export, sideeffects]
def dots(a, b : float3; c, d : float4; e, g : float2) : float =>
    dot(a, b) + dot(c, d) * 2. + dot(e, g) * 4.

[export, sideeffects]
def lengths(a : float3; c : float4; e : float2) : float =>
    (length_sq(a) + length_sq(c) * 2. + length_sq(e) * 4. + length(a) * 8. + length(c) * 16.
        + length(e) * 32.)

[export, sideeffects]
def dot_of_three(a, b : float3) : float => dot(a, b)

[export, sideeffects]
def dot_of_four(a, b : float4) : float => dot(a, b)

[export, sideeffects]
def lane_sums(a : float3; c : float4; e : float2) : float =>
    hadd(a) + hadd(c) * 2. + hadd(e) * 4.

[test(description = "the lane sums of two, three and four lanes pick the right lanes in the order of an SSE2 build of the runtime and of an SSE4 one: sums of whole numbers, which no order rounds, equal the interpreter's at either level, and a dot product of four lanes adds x + y and z + w at both, where hadd of an SSE2 build adds x + z and y + w"), no_jit]
def test_lane_sums_at_either_level(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let a = float3(1., 2., 3.)
    let b = float3(4., 5., 6.)
    let c = float4(1., 2., 3., 4.)
    let d = float4(5., 6., 7., 8.)
    let e = float2(3., 4.)
    let g = float2(5., 6.)
    let dotted = dots(a, b, c, d, e, g)
    let squared = lengths(float3(2., 3., 6.), float4(1., 2., 2., 4.), e)
    let summed = lane_sums(a, c, e)
    t |> equal(summed, 54.)
    //! 2^24 + 1 is 2^24 and 1 - 2^24 is exact, so the neighbours add
    //! to 1 and x + z with y + w to 2
    let big = float4(16777216., 1., -16777216., 1.)
    for (level in [2, 4]) {
        jit_these(t, ["dots", "lengths", "lane_sums", "dot_of_four"], false, 0, level)
        t |> equal(dot_of_four(big, float4(1.)), 1., "a dot of four at level {level}")
        t |> equal(lane_sums(float3(), big, float2()), level == 4 ? 2. : 4.,
                   "hadd of four at level {level}")
        t |> equal(dots(a, b, c, d, e, g), dotted, "dots at level {level}")
        t |> equal(lengths(float3(2., 3., 6.), float4(1., 2., 2., 4.), e), squared,
                   "lengths at level {level}")
        t |> equal(lane_sums(a, c, e), summed, "lane sums at level {level}")
        unsafe {
            remove_jit(@@dots)
            remove_jit(@@lengths)
            remove_jit(@@lane_sums)
            remove_jit(@@dot_of_four)
        }
    }
}

[test(description = "dot, length_sq and length of float vectors of two, three and four lanes compile in place and give what the runtime gives, to the bit: three products whose sum depends on the order they are added in come out as the host's build of the runtime adds them")]
def test_vector_dots(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    //! the interpreter's answer is the runtime's: it says which build
    //! this is, and the compiled code gives the same bits
    let three = dot_of_three(float3(4096., 1., 2.), float3(4096., 1., 1.))
    t |> equal(three, DAS_VECMATH_SSE >= 4 ? 16777220. : 16777218.)
    let code = jit_these(t, ["dots", "lengths", "dot_of_three"])
    t |> equal(dots(float3(1., 2., 3.), float3(4., 5., 6.), float4(1., 2., 3., 4.),
                    float4(5., 6., 7., 8.), float2(3., 4.), float2(5., 6.)), 328.)
    t |> equal(lengths(float3(2., 3., 6.), float4(1., 2., 2., 4.), float2(3., 4.)), 495.)
    //! 2^24 + 1 + 2: adding the 1 first loses it, adding the 2 first
    //! rounds up
    t |> equal(dot_of_three(float3(4096., 1., 2.), float3(4096., 1., 1.)), three)
    unsafe {
        remove_jit(@@dots)
        remove_jit(@@lengths)
        remove_jit(@@dot_of_three)
    }
}

[export, sideeffects]
def float_registers(n : int; scale : float; bias : double) : double {
    var acc = 0.
    var wide = bias
    var v = float3(1., 2., 3.)
    var iv = int3(1, 2, 3)
    var step = scale
    for (i in range(n)) {
        acc += float(i) * step
        acc *= 0.5
        acc -= 0.25
        step ++
        wide += double(acc) / 3.lf
        wide *= 1.5lf
        v += float3(step, acc, 1.)
        v *= 0.5
        iv += int3(i, 1, 2)
        iv -= int3(1, 1, 1)
    }
    return (double(acc) + wide + double(v.x + v.y * 2. + v.z * 4.)
        + double(iv.x + iv.y * 10 + iv.z * 100) + double(length_sq(v)))
}

[test(description = "a float, a double and vectors of floats and of whole numbers live in registers where their scope has no call, and every way of changing one there - assignment, += and *= by a value and by a number, ++ - gives what the interpreter gives; a float parameter gets there from the register it arrives in; the function is planned once")]
def test_float_registers(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var prog = JitProgram()
    jit_globals(prog, this_context())
    this_module() |> for_each_function("float_registers") $(fun) {
        t |> equal(jit_function(prog, fun), "", "float_registers")
    }
    t |> equal(prog.replanned, 0, "the function was planned once")
    jit_install(prog, this_context())
    t |> equal(float_registers(9, 0.75, 2.5lf), 3711.77978515625lf)
    t |> equal(float_registers(0, 1., 1.lf), 353.lf)
    unsafe(remove_jit(@@float_registers))
}

[export, sideeffects]
def loops_plain(n : int) : int {
    var total = 0
    for (i in range(n)) {
        total += i * 3
    }
    var k = n
    while (k > 0) {
        total += k
        k -= 2
    }
    return total
}

[export, sideeffects]
def loops_hinted(n : int) : int {
    var total = 0
    for [align = 4096] (i in range(n)) {
        total += i * 3
    }
    var k = n
    while (k > 0) {
        total += k
        k -= 2
    }
    return total
}

//! the bytes one function compiles to in a program of its own with
//! the heads of its loops at multiples of `align`; the function is
//! left installed
def private aligned_size(t : T?; name : string; align : int) : int {
    var prog = JitProgram()
    prog.align = align
    jit_globals(prog, this_context())
    jit_into(t, prog, [name])
    let size = length(prog.a.code)
    jit_install(prog, this_context())
    return size
}

[test(description = "the head of a loop starts at a multiple of the bytes the program asks for, or of its own [align = N] hint: a loop hinted to 4096 is pushed past the first 4096 bytes while its twin without the hint is not, a program-wide 4096 pushes an unhinted loop there too, and both run to the same answer")]
def test_loop_alignment(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = loops_plain(g_seven * 3)
    let plain = aligned_size(t, "loops_plain", 1)
    t |> equal(loops_plain(g_seven * 3), want)
    t |> success(plain < 4096, "left where they fall, the loops take {plain} bytes")
    unsafe(remove_jit(@@loops_plain))
    let wide = aligned_size(t, "loops_plain", 4096)
    t |> equal(loops_plain(g_seven * 3), want)
    t |> success(wide > 4096, "a program-wide 4096 moved a loop head: {wide} bytes")
    unsafe(remove_jit(@@loops_plain))
    let hinted = aligned_size(t, "loops_hinted", 1)
    t |> equal(loops_hinted(g_seven * 3), want)
    t |> success(hinted > 4096, "the hint moved its loop head: {hinted} bytes")
    unsafe(remove_jit(@@loops_hinted))
}

[export, sideeffects]
def float_then_cell(cells : int[4]; i : int; scale : float) : float {
    var acc = scale
    acc *= 2.
    acc += float(cells[i])
    return acc
}

[test(description = "a panic raised in a function that keeps floats in registers unwinds through its frame: under Windows the frame saved those registers for its caller and its record names the saves, so the walk out of it has to read them")]
def test_panic_past_float_registers(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var prog = JitProgram()
    jit_globals(prog, this_context())
    this_module() |> for_each_function("float_then_cell") $(fun) {
        t |> equal(jit_function(prog, fun), "", "float_then_cell")
    }
    t |> equal(prog.replanned, 0, "its floats stayed in registers: the function was planned once")
    jit_install(prog, this_context())
    let cells = fixed_array(3, 5, 7, 11)
    t |> equal(float_then_cell(cells, 2, 1.5), 10.)
    var caught = false
    try {
        float_then_cell(cells, g_seven, 1.5)
    } recover {
        caught = true
    }
    t |> success(caught, "the index check raised its panic and the panic was caught outside")
    t |> equal(float_then_cell(cells, 3, 0.25), 11.5, "and the function runs again after it")
    unsafe(remove_jit(@@float_then_cell))
}

[export, sideeffects]
def reduces(a : float2; b : float3; c : float4) : float =>
    (hadd(a) + hadd(b) * 2. + hadd(c) * 4. + hmin(a) * 8. + hmin(b) * 16. + hmin(c) * 32.
        + hmax(a) * 64. + hmax(b) * 128. + hmax(c) * 256.)

[export, sideeffects]
def hadd_of_four(c : float4) : float => hadd(c)

[export, sideeffects]
def hadd_of_three(b : float3) : float => hadd(b)

[export, sideeffects]
def crossed(a, b : float3) : float3 => cross(a, b)

[export, sideeffects]
def distances(a, b : float3; c, d : float4; e, g : float2) : float =>
    (distance(a, b) + distance_sq(a, b) * 2. + inv_distance(a, b) * 4. + inv_distance_sq(a, b) * 8.
        + distance(c, d) * 16. + distance_sq(c, d) * 32. + inv_distance(c, d) * 64.
        + inv_distance_sq(c, d) * 128. + distance(e, g) * 256. + distance_sq(e, g) * 512.
        + inv_distance(e, g) * 1024. + inv_length(a - b) * 2048. + inv_length(c - d) * 4096.
        + inv_length(e - g) * 8192.)

[test(description = "the sums, least and greatest of a float vector's lanes, the cross product, and the distance and inverse-length family compile in place and give what the runtime gives, to the bit: four lanes whose sum depends on how they are paired come out as the host's build pairs them, and three as it always adds them")]
def test_vector_reductions(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["reduces", "hadd_of_four", "hadd_of_three", "crossed", "distances"])
    t |> equal(reduces(float2(3., -1.), float3(2., 7., -5.), float4(1., 9., -3., 4.)), 3262.)
    //! 2^24 + 1 - 2^24 + 1: paired x + y and z + w the two ones are lost
    //! to rounding apart and the answer is 1; paired x + z and y + w it
    //! is 2
    t |> equal(hadd_of_four(float4(16777216., 1., -16777216., 1.)), DAS_VECMATH_SSE >= 4 ? 1. : 2.)
    t |> equal(hadd_of_three(float3(16777216., 1., -16777216.)), 0.)
    t |> equal(crossed(float3(1., 2., 3.), float3(-4., 5., 0.5)), float3(-14., -12.5, 13.))
    //! every distance here is 5, so each term is exact
    t |> equal(distances(float3(1., 2., 3.), float3(4., 6., 3.), float4(1., 2., 3., 4.),
                         float4(1., 2., 6., 8.), float2(0., 0.), float2(3., 4.)),
               5. + 50. + 0.8 + 0.32 + 80. + 800. + 12.8 + 5.12 + 1280. + 12800. + 204.8 + 409.6
        + 819.2 + 1638.4)
    unsafe {
        remove_jit(@@reduces)
        remove_jit(@@hadd_of_four)
        remove_jit(@@hadd_of_three)
        remove_jit(@@crossed)
        remove_jit(@@distances)
    }
}

[export, sideeffects, no_jit]
def builds_a_string(n : int) : int {
    let s = "{n}"
    return length(s) + n
}

[test(description = "a function with a string builder, which compiles only while its program simulates, is refused with a reason and leaves no bytes in the blob; the interpreter answers for it")]
def test_refused_function_leaves_no_bytes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var prog = JitProgram()
    jit_globals(prog, this_context())
    jit_into(t, prog, ["called_early"])
    var size_before = 0
    var size_after = 0
    this_module() |> for_each_function("builds_a_string") $(fun) {
        size_before = length(prog.a.code)
        let why = jit_function(prog, fun)
        t |> success(!empty(why), "the refusal gives a reason")
        size_after = length(prog.a.code)
    }
    t |> equal(size_after, size_before, "the refused function left no bytes in the blob")
    let code = jit_install(prog, this_context())
    t |> success(has_jit_fastpath(@@called_early) && !has_jit_fastpath(@@builds_a_string),
                 "the neighbour is native and the refused function is not")
    t |> equal(builds_a_string(g_seven), 8)
    unsafe(remove_jit(@@called_early))
}

//! a late extern: its library loads at the first call, so it has no
//! address while the JIT compiles
[extern(cdecl, late, name="dasbind_probe_dbl_at45", library="dasbind_probe")]
def probe_late_at45(a0, a1, a2, a3 : int64; a4, a5 : double) : double => 0.0lf

[extern(cdecl, late, name="dasbind_probe_dbl_at67", library="dasbind_probe")]
def probe_late_at67(a0, a1, a2, a3, a4, a5 : int64; a6, a7 : double) : double => 0.0lf

[export, sideeffects]
def late_extern_calls(n : int64) : double {
    let first = probe_late_at45(n, 2l, 3l, 4l, 1.5lf, 2.5lf)
    let other = probe_late_at67(1l, n, 3l, 4l, 5l, 6l, 1.5lf, 2.5lf)
    return first + other + probe_late_at45(1l, n, 3l, 4l, 0.5lf, 2.5lf)
}

[test(description = "a function that calls two late externs compiles to native code, each extern answers through its own slot, and a second run of the function returns the interpreter's answer again")]
def test_late_extern(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = late_extern_calls(5l)
    t |> equal(want, 663056.5lf)
    jit_these(t, ["late_extern_calls"])
    t |> success(has_jit_fastpath(@@late_extern_calls), "late_extern_calls runs native code")
    t |> equal(late_extern_calls(5l), want)
    t |> equal(late_extern_calls(5l), want)
    unsafe(remove_jit(@@late_extern_calls))
}

//! a late extern whose function the library does not have
[extern(cdecl, late, name="dasbind_probe_no_such_function", library="dasbind_probe")]
def probe_late_missing(a : int64) : int64 => 0l

[export, sideeffects]
def late_extern_missing(n : int64) : int64 => probe_late_missing(n) + 1l

[test(description = "a late extern the library does not have raises a recoverable panic at its call that names the function, instead of stopping the process")]
def test_late_extern_missing(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    jit_these(t, ["late_extern_missing"])
    t |> success(has_jit_fastpath(@@late_extern_missing), "late_extern_missing runs native code")
    var message = ""
    try {
        late_extern_missing(1l)
    } recover {
        message = clone_string(this_context().last_exception)
    }
    t |> success(find(message, "dasbind_probe_no_such_function") >= 0,
                 "the panic names the function: {message}")
    unsafe(remove_jit(@@late_extern_missing))
}

[export, sideeffects, no_jit]
def late_then_refused(n : int) : int {
    let d = probe_late_at45(1l, 2l, 3l, 4l, 0.5lf, 0.5lf)
    let s = "{n}"
    return length(s) + int(d)
}

[test(description = "a function refused after it laid a late extern call takes its slot and records back, and a neighbour that calls the same extern installs and answers natively")]
def test_late_extern_rolled_back(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = late_extern_calls(5l)
    var prog = JitProgram()
    jit_globals(prog, this_context())
    this_module() |> for_each_function("late_then_refused") $(fun) {
        let why = jit_function(prog, fun)
        t |> success(!empty(why), "the refusal gives a reason")
    }
    t |> equal(length(prog.extern_slots), 0, "the refusal took its late slot back")
    t |> equal(length(prog.records), 0, "and every record of the data area it made")
    jit_into(t, prog, ["late_extern_calls"])
    jit_install(prog, this_context())
    t |> success(has_jit_fastpath(@@late_extern_calls) && !has_jit_fastpath(@@late_then_refused),
                 "the neighbour is native and the refused function is not")
    t |> equal(late_extern_calls(5l), want)
    t |> equal(late_then_refused(g_seven), 1 + 4323)
    unsafe(remove_jit(@@late_extern_calls))
}

[test(description = "every address native code reads through a slot sits in the data area on the pages after the code, and none of them appears in the code itself")]
def test_code_holds_no_address(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var prog = JitProgram()
    jit_globals(prog, this_context())
    jit_into(t, prog, ["table_find", "late_extern_calls"])
    var addresses : table<uint64>
    var slots : array<Label>
    for (address, slot in keys(prog.address_slots), values(prog.address_slots)) {
        addresses |> insert(address)
        slots |> push(slot)
    }
    t |> success(length(addresses) > 2, "the functions read addresses of the runtime")
    let code = jit_install(prog, this_context())
    t |> success(code.code_size > 0 && code.code_size < code.size, "the data area follows the code")
    for (slot in slots) {
        t |> success(label_offset(prog.a, slot) >= data_start(code.code_size),
                     "a slot is in the data area")
    }
    var found = 0
    unsafe {
        let bytes = reinterpret<uint8?>(code.code)
        for (at in range(code.code_size - 7)) {
            var v = 0ul
            for (b in range(8)) {
                v |= uint64(bytes[at + b]) << uint64(8 * b)
            }
            found += key_exists(addresses, v) ? 1 : 0
        }
    }
    t |> equal(found, 0, "no address in the code")
    unsafe {
        remove_jit(@@table_find)
        remove_jit(@@late_extern_calls)
    }
}

//! under the debugger the call of `mark_twice` lays its thunk, then
//! the string builder is refused
[export, sideeffects]
def debug_then_refused(n : int) : int {
    let k = mark_twice(n)
    let s = "{n}"
    return length(s) + k
}

[export, sideeffects]
def debug_neighbour(n : int) : int => mark_twice(n) + 1

[test(description = "under the debugger a function refused after it asked for the step routine and a call's thunk takes both labels back, and a neighbour compiled after it installs, steps and calls the interpreter's way")]
def test_debug_labels_rolled_back(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var prog = JitProgram()
    prog.debug_frames = true
    jit_globals(prog, this_context())
    this_module() |> for_each_function("debug_then_refused") $(fun) {
        t |> success(!empty(jit_function(prog, fun)), "the refusal gives a reason")
    }
    t |> equal(prog.step_entry.id, -1, "the refusal took the step routine's label back")
    t |> equal(length(prog.debug_thunks), 0, "the refusal took the thunk's label back")
    jit_into(t, prog, ["debug_neighbour"])
    jit_install(prog, this_context())
    t |> success(is_jit_function(@@debug_neighbour) && !has_jit_fastpath(@@debug_neighbour),
                 "the neighbour is native and a call from C++ goes through its node")
    t |> equal(debug_neighbour(g_seven), 15)
    unsafe(remove_jit(@@debug_neighbour))
}

[export, sideeffects]
def counted_rounds(n : int) : int {
    var sum = 0
    for (i in range(n)) {
        sum += i ^ n
    }
    return sum
}

[export, sideeffects, hint(noinline)]
def runs_block(n : int; blk : block<(k : int) : int>) : int => invoke(blk, n)

//! under keep_alive the loop of the block asks for the routine that
//! calls the hook, then the string builder is refused
[export, sideeffects]
def counted_then_refused(n : int) : int {
    let sum = runs_block(n) $(k : int) : int {
        var r = 0
        for (i in range(k)) {
            r += i
        }
        return r
    }
    let s = "{n}"
    return length(s) + sum
}

[test(description = "under keep_alive a function refused after its loop asked for the routine that calls the hook takes the routine's label back, and a neighbour compiled after it installs and counts its own rounds")]
def test_keep_alive_label_rolled_back(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = counted_rounds(600)
    var prog = JitProgram(keep_alive = true)
    jit_globals(prog, this_context())
    this_module() |> for_each_function("counted_then_refused") $(fun) {
        t |> success(!empty(jit_function(prog, fun)), "the refusal gives a reason")
    }
    t |> equal(prog.keep_alive_entry.id, -1, "the refusal took the routine's label back")
    jit_into(t, prog, ["counted_rounds"])
    jit_install(prog, this_context())
    t |> success(is_jit_function(@@counted_rounds), "the neighbour is native")
    t |> equal(counted_rounds(600), want)
    unsafe(remove_jit(@@counted_rounds))
}

//! how many times `bytes` stand in the `size` bytes at `code`
def private times_in(code : uint8 const?; size : int; bytes : array<uint8>) : int {
    var times = 0
    for (at in range(size - length(bytes) + 1)) {
        var same = true
        for (b, k in bytes, count()) {
            same &&= unsafe(code[at + k]) == b
        }
        times += same ? 1 : 0
    }
    return times
}

[test(description = "under keep_alive the routine that calls the hook saves whole ymm registers and the stub of a loop with no wide vector clears their upper halves where the code is built for AVX; built for none above SSE4.2 the code holds neither instruction, and both builds count the rounds the interpreter counts")]
def test_keep_alive_by_features(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = counted_rounds(600)
    let vzeroupper_bytes = [0xc5u8, 0xf8u8, 0x77u8]
    let save_of_ymm0 = [0xc5u8, 0xfcu8, 0x11u8, 0x44u8, 0x24u8, 0x20u8]
    for (features in fixed_array(CpuFeatures.sse4_2, host_features())) {
        let wide = features.avx ? 1 : 0
        var prog = JitProgram(keep_alive = true, features = features)
        jit_globals(prog, this_context())
        jit_into(t, prog, ["counted_rounds"])
        let size = length(prog.a.code)
        unsafe {
            t |> equal(times_in(addr(prog.a.code[0]), size, vzeroupper_bytes), wide,
                       "the stub clears the upper halves")
            let code = jit_install(prog, this_context())
            let bytes = reinterpret<uint8?>(code.code)
            t |> equal(times_in(bytes, code.code_size, save_of_ymm0), wide,
                       "the routine saves whole ymm registers")
        }
        t |> equal(counted_rounds(600), want)
        unsafe(remove_jit(@@counted_rounds))
    }
}

struct NewBox {
    value : int
    twice : int
}

def NewBox(v : int) => NewBox(value = v, twice = 2 * v)

[export, sideeffects]
def new_shapes(k : int) : int {
    var boxes = new <NewBox[3]>(k)
    var empty = new <NewBox[2]>
    var r = 0
    for (b in boxes) {
        r += b.value + b.twice
    }
    for (b in empty) {
        r += b.value + 100
    }
    let lines = new fixed_array(k, 2 * k, 3)
    r += (*lines)[0] + (*lines)[1] * 10 + (*lines)[2] * 1000
    let numbers = new array<int>(k, 2)
    r += length(*numbers) * 7 + (*numbers)[0]
    unsafe {
        delete boxes
        delete empty
    }
    return r
}

[test(description = "new of a fixed array of structs with and without a constructor, and new of a literal and of a call's result, compile to the interpreter's answers")]
def test_new_shapes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = new_shapes(g_seven)
    jit_these(t, ["new_shapes"])
    t |> success(has_jit_fastpath(@@new_shapes), "new_shapes runs native code")
    t |> equal(new_shapes(g_seven), want)
    unsafe(remove_jit(@@new_shapes))
}

[export, sideeffects]
def goto_through_two(k : int) : int {
    var r = 0
    var items <- [1, 2, 3, 4]
    var rounds <- [1]
    var outer <- [1]
    for (z in outer) {
        {
            for (o in rounds) {
                {
                    for (i in items) {
                        r += i + o + z
                        if (i == k) {
                            goto label 1
                        }
                    }
                    r += 1000
                } finally {
                    r = r * 10 + 1
                    g_final ++
                }
            }
        } finally {
            r = r * 10 + 2
            g_final ++
        }
        r += 5000
    }
    r += 70000
    label 1:
    items |> push(r)
    rounds |> push(r)
    outer |> push(r)
    return r + length(items) + length(rounds) + length(outer)
}

[test(description = "a goto out of two finally sections and three loops over arrays, one inside each section and one around both, runs both sections, innermost first, goes on to its label past the code after the blocks, and leaves each array unlocked for a push after the label")]
def test_goto_through_two_finally_sections(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    g_final = 0
    let want <- [for (k in range(6)); goto_through_two(k)]
    let finals = g_final
    jit_these(t, ["goto_through_two"])
    t |> success(has_jit_fastpath(@@goto_through_two), "goto_through_two runs native code")
    g_final = 0
    for (k in range(6)) {
        t |> equal(goto_through_two(k), want[k], "goto_through_two({k})")
    }
    t |> equal(g_final, finals, "both finally sections ran on every way out")
    unsafe(remove_jit(@@goto_through_two))
}

[export, sideeffects]
def bound_literal(k : int) : int {
    let a = fixed_array(LineInfo(line = uint(k)), LineInfo(line = 7u, column = 2u))
    return int(a[0].line) + int(a[1].line) * 10 + int(a[1].column) * 100
}

[test(description = "a fixed array literal of a bound type compiles to the interpreter's answer")]
def test_bound_literal(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = bound_literal(g_seven)
    jit_these(t, ["bound_literal"])
    t |> success(has_jit_fastpath(@@bound_literal), "bound_literal runs native code")
    t |> equal(bound_literal(g_seven), want)
    unsafe(remove_jit(@@bound_literal))
}

[extern(cdecl, late, name="dasbind_probe_stack_narrow", library="dasbind_probe")]
def probe_stack_floats(a0, a1, a2, a3, a4, a5, a6, a7 : float; a8, a9, a10, a11, a12, a13, a14,
                       a15 : int64; a16 : int8; a17 : int16; a18 : float; a19 : int) : float => 0.0

[export, sideeffects]
def floats_on_the_stack(k : int) : float =>
    probe_stack_floats(0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 8l, 9l, 10l, 11l, 12l, 13l, 14l,
                       15l, int8(16), int16(17), 18.5 + float(k), 19)

[test(description = "a C call with a float past the float registers, after integers on the stack, compiles to the interpreter's answer")]
def test_floats_on_the_stack(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = floats_on_the_stack(g_seven)
    jit_these(t, ["floats_on_the_stack"])
    t |> success(has_jit_fastpath(@@floats_on_the_stack), "floats_on_the_stack runs native code")
    t |> equal(floats_on_the_stack(g_seven), want)
    unsafe(remove_jit(@@floats_on_the_stack))
}

[extern(cdecl, late, name="dasbind_probe_stack13", library="dasbind_probe")]
def probe_stack13(a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12 : int64) : int64 => 0l

[export, sideeffects]
def odd_stack_arguments(x : float) : int64 {
    let sum = probe_stack13(1l, 2l, 3l, 4l, 5l, 6l, 7l, 8l, 9l, 10l, 11l, 12l, 13l)
    return sum + int64(x)
}

[test(description = "a float parameter read after a C call with an odd count of stack arguments compiles to the interpreter's answer")]
def test_odd_stack_arguments(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = odd_stack_arguments(float(g_seven))
    jit_these(t, ["odd_stack_arguments"])
    t |> success(has_jit_fastpath(@@odd_stack_arguments), "odd_stack_arguments runs native code")
    t |> equal(odd_stack_arguments(float(g_seven)), want)
    unsafe(remove_jit(@@odd_stack_arguments))
}
