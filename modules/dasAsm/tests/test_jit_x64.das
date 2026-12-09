options gen2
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

var g_n = 27
var g_loop = 6511134
var g_primes = 2000
var g_seven = 7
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

//! compiles the named functions of this module into one blob and
//! installs them
def private jit_these(t : T?; names : array<string>; vec3_ldu : bool = false) : NativeCode {
    var prog = JitProgram()
    prog.vec3_ldu = vec3_ldu
    jit_globals(prog, this_context())
    for (name in names) {
        this_module() |> for_each_function(name) $(fun) {
            t |> equal(jit_function(prog, fun), "", name)
        }
    }
    return jit_install(prog, this_context())
}

[test(description = "the recursive fibonacci kernel compiled by the JIT returns what the interpreter returns")]
def test_fib_recursive(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = fibR(g_n)
    t |> equal(want, 196418)
    var code = jit_these(t, ["fibR"])
    t |> success(has_jit_fastpath(@@fibR), "fibR runs native code")
    t |> equal(fibR(g_n), want)
    unsafe(remove_jit(@@fibR))
    release(code)
}

[test(description = "a for loop over a range with locals, a compound assignment and a copy compiles to the interpreter's answer")]
def test_fib_loop(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = fibI(g_loop)
    t |> equal(want, 1781508648)
    var code = jit_these(t, ["fibI"])
    t |> success(has_jit_fastpath(@@fibI), "fibI runs native code")
    t |> equal(fibI(g_loop), want)
    t |> equal(fibI(g_zero), 0)
    t |> equal(fibI(-g_seven), 0)
    unsafe(remove_jit(@@fibI))
    release(code)
}

[test(description = "a jitted function calls another jitted function, takes its bool result, and returns from inside a loop")]
def test_primes(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = primes(g_primes)
    t |> equal(want, 303)
    var code = jit_these(t, ["primes", "isprime"])
    t |> success(has_jit_fastpath(@@primes) && has_jit_fastpath(@@isprime),
                 "primes and isprime run native code")
    t |> equal(primes(g_primes), want)
    t |> success(isprime(g_seven) && !isprime(g_seven + 2))
    unsafe(remove_jit(@@primes))
    unsafe(remove_jit(@@isprime))
    release(code)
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
    var code = jit_these(t, ["odd_below"])
    t |> equal(odd_below(g_seven * 3, -1), all)
    t |> equal(odd_below(g_seven * 3, g_seven), some)
    unsafe(remove_jit(@@odd_below))
    release(code)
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
    var code = jit_these(t, ["mix64", "mixu", "negate", "flip"])
    t |> equal(mix64(g_a64, g_b64), want64)
    t |> equal(mixu(g_au, g_bu), wantu)
    t |> equal(negate(g_seven), wantn)
    t |> equal(wantn, -8)
    t |> success(!flip(g_flag) && flip(!g_flag))
    unsafe(remove_jit(@@mix64))
    unsafe(remove_jit(@@mixu))
    unsafe(remove_jit(@@negate))
    unsafe(remove_jit(@@flip))
    release(code)
}

[test(description = "a jitted int_rem by zero raises the interpreter's panic instead of a hardware fault")]
def test_division_check(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var code = jit_these(t, ["int_rem"])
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
    release(code)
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
    var code = jit_these(t, ["fmix", "fsum", "fhalf", "fcalls"])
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
    release(code)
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
    var code = jit_these(t, ["classify"])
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
    release(code)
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
    var code = jit_these(t, ["mandel", "mandel_level", "v2mix"])
    t |> success(has_jit_fastpath(@@mandel) && has_jit_fastpath(@@mandel_level)
                 && has_jit_fastpath(@@v2mix), "the float2 kernels run native code")
    t |> equal(mandel(g_side), want)
    t |> equal(v2mix(g_va, g_vb), want_mix)
    unsafe(remove_jit(@@mandel))
    unsafe(remove_jit(@@mandel_level))
    unsafe(remove_jit(@@v2mix))
    release(code)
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
    var code = jit_these(t, ["exp_loop", "c_calls"])
    t |> success(has_jit_fastpath(@@exp_loop) && has_jit_fastpath(@@c_calls),
                 "the kernels run native code")
    t |> equal(exp_loop(g_seven * 1000), want_exp)
    t |> equal(c_calls(g_fa, g_fb, g_dc, g_au, g_va), want)
    t |> equal(c_calls(g_fb, g_fa, g_dc, g_bu, g_vb), want_swap)
    unsafe(remove_jit(@@exp_loop))
    unsafe(remove_jit(@@c_calls))
    release(code)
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
        var code = jit_these(t, ["v3mix", "v3pass", "v3calls"], wide_load)
        sizes |> push(code.size)
        t |> success(has_jit_fastpath(@@v3mix) && has_jit_fastpath(@@v3calls),
                     "the float3 kernels run native code")
        t |> equal(v3mix(g_v3a, g_v3b, g_fa), want_mix)
        t |> equal(v3calls(g_v3a, g_v3b, g_fb), want_calls)
        unsafe(remove_jit(@@v3mix))
        unsafe(remove_jit(@@v3pass))
        unsafe(remove_jit(@@v3calls))
        release(code)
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
    var code = jit_these(t, ["nb_offset_momentum", "nb_advance", "nb_energy", "nb_scale"])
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
    release(code)
}

[test(description = "an index past the end of a fixed array, or a negative one, raises the interpreter's panic")]
def test_index_check(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var code = jit_these(t, ["pick"])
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
    release(code)
}

[test(description = "hint(vec3_ldu) on a function gives it the 16-byte float3 load the program option gives every function")]
def test_vec3_ldu_hint(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = v3mix(g_v3a, g_v3b, g_fa)
    var plain = jit_these(t, ["v3mix"])
    var hinted = jit_these(t, ["v3mix_ldu"])
    t |> equal(v3mix(g_v3a, g_v3b, g_fa), want)
    t |> equal(v3mix_ldu(g_v3a, g_v3b, g_fa), want)
    t |> success(hinted.size < plain.size, "the hinted function is the shorter code")
    unsafe(remove_jit(@@v3mix))
    unsafe(remove_jit(@@v3mix_ldu))
    release(plain)
    release(hinted)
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
    var code = jit_these(t,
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
    release(code)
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
    var code = jit_these(t, ["sim", "sim_ldu", "sim_many"])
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
    release(code)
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
    var code = jit_these(t, ["running_sum", "find_first"])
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
    release(code)
}

[test(description = "the eight queens search recurses over a local fixed array, counts in a global and finds the 92 solutions")]
def test_queen(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    t |> equal(queens(), 92)
    var code = jit_these(t, ["isplaceok", "addqueen", "queens"])
    t |> success(has_jit_fastpath(@@isplaceok) && has_jit_fastpath(@@addqueen)
                 && has_jit_fastpath(@@queens), "the kernels run native code")
    g_solutions = -1
    t |> equal(queens(), 92)
    t |> equal(g_solutions, 92)
    unsafe(remove_jit(@@isplaceok))
    unsafe(remove_jit(@@addqueen))
    unsafe(remove_jit(@@queens))
    release(code)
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
    var code = jit_these(t, ["digest_block", "shifts"])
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
    release(code)
}

[test(description = "an index through a null raw pointer raises the interpreter's panic")]
def test_null_pointer(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var code = jit_these(t, ["peek_at"])
    t |> equal(peek_at(unsafe(addr(g_ints[0])), 2), g_ints[2] + g_ints[0])
    var caught = false
    try {
        peek_at(null, 1)
    } recover {
        caught = true
    }
    t |> success(caught, "the null pointer reached the check")
    unsafe(remove_jit(@@peek_at))
    release(code)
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
    var code = jit_install(prog, this_context())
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
    release(code)
}

[test(description = "a struct literal builds in place, and a function that does not compile is rolled back and reached through the interpreter")]
def test_struct_literal_and_fallback(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = make_particle(g_v3a, g_v3b, g_fa)
    let want_calls = calls_interpreted(g_seven)
    var prog = JitProgram()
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
    var code = jit_install(prog, this_context())
    t |> success(has_jit_fastpath(@@calls_interpreted) && !has_jit_fastpath(@@uses_a_string),
                 "the caller is native and its callee is not")
    t |> equal(make_particle(g_v3a, g_v3b, g_fa), want)
    t |> equal(calls_interpreted(g_seven), want_calls)
    t |> equal(want_calls, 1027)
    unsafe(remove_jit(@@make_particle))
    unsafe(remove_jit(@@calls_interpreted))
    release(code)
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
    var code = jit_these(t, ["dict", "histogram"])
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
    release(code)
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
        var code = jit_these(t, names)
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
        release(code)
    }
}

[test(description = "a for over a 64-bit range and over an unsigned range counts as the interpreter does, past the signed 32-bit limit too")]
def test_wide_ranges(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = wide_ranges(int64(g_seven) * 10l, g_bu)
    let want_empty = wide_ranges(-int64(g_seven), uint(g_zero))
    var code = jit_these(t, ["wide_ranges"])
    t |> equal(wide_ranges(int64(g_seven) * 10l, g_bu), want)
    t |> equal(wide_ranges(-int64(g_seven), uint(g_zero)), want_empty)
    t |> equal(want_empty, 14305l,
               "empty ranges ran no iterations, and the range past 2^31 ran five")
    unsafe(remove_jit(@@wide_ranges))
    release(code)
}

[test(description = "a string that dies in the call consuming it is built in the context's buffer, and the count of its characters matches the interpreter")]
def test_temp_string(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let nums <- [for (i in range(g_seven * 20)); float(i) * 1.25 - 3.5]
    let want = digits(nums)
    var code = jit_these(t, ["digits"])
    t |> success(has_jit_fastpath(@@digits), "digits runs native code")
    t |> equal(digits(nums), want)
    t |> success(want > length(nums), "every number printed at least two characters")
    unsafe(remove_jit(@@digits))
    release(code)
}

[test(description = "the compound assignments of integers multiply, divide, take the remainder, shift and rotate in place as the interpreter does")]
def test_assign_ops(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want = assign_ops(-g_seven * 1000, g_au, g_a64)
    let want_other = assign_ops(g_seven * 12345, g_bu, g_b64)
    var code = jit_these(t, ["assign_ops"])
    t |> equal(assign_ops(-g_seven * 1000, g_au, g_a64), want)
    t |> equal(assign_ops(g_seven * 12345, g_bu, g_b64), want_other)
    unsafe(remove_jit(@@assign_ops))
    release(code)
}

[test(description = "string constants are returned and stored, assert and verify raise on a false condition, and memzero and a non-plain struct local work in place")]
def test_strings_asserts_memzero(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var code = jit_these(t, ["pick_name", "checked_half", "reset_named"])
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
    release(code)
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
        var code = jit_these(t, names)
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
        release(code)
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
    for (name in ["fibR", "use_apply", "pick_name", "checked_half"]) {
        this_module() |> for_each_function(name) $(fun) {
            t |> equal(jit_function(prog, fun), "", name)
        }
    }
    var code = jit_install(prog, this_context())
    var map <- jit_map(prog, code, "tests/test_jit_x64.das")
    t |> equal(map.rows[0].offset, 0)
    t |> success(map.rows[0].kind == MapKind.func && map.rows[0].name |> ends_with("fibR"),
                 "the first row is the first function compiled")
    t |> success(map.rows[0].at |> find("test_jit_x64.das:") >= 0,
                 "a function row carries its file and line")
    var counts : int[8]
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
    release(code)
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
        var code = jit_these(t, names)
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
        release(code)
    }
}

[test(description = "the true exit of `||` survives its value moving to the frame: a negated right side under a `?:` condition")]
def test_or_spilled(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var code = jit_these(t, ["or_not"])
    for (a in [false, true]) {
        for (b in [false, true]) {
            t |> equal(or_not(a, b, 3, g_seven), a || !b ? 3 : g_seven, "{a} || !{b}")
        }
    }
    unsafe(remove_jit(@@or_not))
    release(code)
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
    var code = jit_these(t,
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
    release(code)
}

[test(description = "strings compare and join in the runtime with a null string as the empty one, and a for over several sources ends with the shortest")]
def test_strings_and_sources(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var numbers <- [1, 2, 3, 4, 5]
    let weights = fixed_array(10, 20, 30, 40)
    var code = jit_these(t, ["joined", "pairs_sum"])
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
    release(code)
}

[test(description = "a function address, invoke of a function and of a lambda, a tuple field and delete of a pointer and of a lambda compile to the interpreter's answers")]
def test_functions_and_lambdas(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var code = jit_these(t,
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
    release(code)
}

[test(description = "key_exists, a set insert, erase, ?[], ??, ?as and reinterpret compile to the interpreter's answers, and a copy of a struct holding a string copies its bytes")]
def test_tables_and_nulls(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var code = jit_these(t, ["table_ops", "or_default", "shape_radius", "bits_of_float"])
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
    release(code)
}

[test(description = "tuple and fixed array literals, new of a struct with a literal and of a class with a constructor, and a C function's result built in memory compile to the interpreter's answers")]
def test_literals_and_new(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    let want_line = here_line()
    var code = jit_these(t,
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
    release(code)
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
    var code = jit_these(t, ["walk_sources"])
    t |> equal(walk_sources("abcde", numbers, g_seven), want)
    t |> equal(want, 1442)
    t |> equal(walk_sources("ab", numbers, 2), want_short)
    t |> equal(walk_sources("", numbers, 0), want_none)
    t |> equal(walk_sources("abcde", numbers, 1000), -1,
               "a return from inside a loop over two iterators")
    unsafe(remove_jit(@@walk_sources))
    release(code)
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
        var code = jit_these(t, names)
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
        release(code)
    }
}

[test(description = "a dynamic array literal, delete of an object, a returned reference, ?? over a value in memory and a variant's field by name compile to the interpreter's answers")]
def test_tail(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var code = jit_these(t,
                         ["Gauge`Gauge", "gauge_marks", "last_mark", "tagged_or", "tagged_pick",
                          "shape_fields", "guarded_rem"])
    t |> equal(gauge_marks(g_seven), 309)
    var marks <- [Tagged(name = "first"), Tagged(name = "second", pair = (a = 2, b = ""))]
    last_mark(marks).name = "changed"
    t |> equal(marks[1].name, "changed", "the function returned the element itself")
    t |> equal(tagged_or(unsafe(addr(marks[1])), marks[0]), 9)
    t |> equal(tagged_or(null, marks[0]), 5)
    t |> equal(tagged_pick(true, marks[0], marks[1]), 5, "?: over values in memory picks the place")
    t |> equal(tagged_pick(false, marks[0], marks[1]), 7)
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
    }
    release(code)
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
    var code = jit_these(t, ["lcg_step", "ivec_mix", "lanes_shifted"])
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
    release(code)
}

[test(description = "the left side of an operator is read before a call on the right side runs, so a call that writes the variable does not change what was read")]
def test_left_read_first(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var code = jit_these(t, ["bump_counter", "bump_named", "reads_before_call"])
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
    release(code)
}

[test(description = "every kernel of this file also compiles for the Windows calling convention: the code is not run here, the emitter must only get through it")]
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
    for (r in prog.unwind_ranges) {
        t |> success(r.begin >= last_end && r.end >= r.begin,
            "the stretches of code follow one another: {r.begin}..{r.end} after {last_end}")
        last_end = r.end
        entries += r.entry ? 1 : 0
        let frame = prog.unwind_frames[r.frame]
        t |> success(frame.pushes == 7 && frame.alloc >= 96 && (frame.alloc & 15) == 0,
                     "a frame saves seven registers and takes a multiple of 16 bytes")
    }
    t |> equal(entries, length(prog.unwind_frames),
               "every frame has one stretch that starts with its prologue")
    t |> success(length(prog.unwind_frames) > compiled, "block bodies have frames of their own")
}

[test(description = "the record Windows walks a frame by names the prologue's steps last first, and for code past a block inside the function names them all at offset 0")]
def test_unwind_record(t : T?) {
    var frame = UnwindFrame(pushes = 7, alloc_at = 20, alloc = 144)
    frame.push_at = fixed_array(1, 5, 7, 9, 11, 12, 13, 0)
    frame.push_reg = fixed_array(5, 3, 12, 13, 14, 6, 7, 0)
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
}

[test(description = "the remainder of anything by -1 is 0 and the quotient of the smallest integer by -1 raises the interpreter's panic, at both widths")]
def test_division_edges(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var code = jit_these(t, ["div_edges", "div_overflow"])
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
    release(code)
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
    var code = jit_these(t, ["copy_order"])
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
    release(code)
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
    var code = jit_these(t, ["empty_pairs"])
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
    release(code)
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

[test(description = "wide vectors by value: arguments in two and four slots, a result through the caller's address, lane by lane operators, division checks, a lane by its index, halves, and a call that passes them on - native answers equal the interpreter's")]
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
    var code = jit_these(t,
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
    release(code)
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
    var code = jit_these(t, ["finally_ways", "jump_table", "range_values", "float_rem"])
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
    release(code)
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
    var code = jit_these(t, ["user_operators"])
    t |> equal(user_operators(7.5, 3, Meters(value = 2.0)), want)
    unsafe {
        remove_jit(@@user_operators)
    }
    release(code)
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
    var code = jit_these(t, ["safe_reads"])
    for (i, w in range(-1, 6), want) {
        t |> equal(safe_reads(i % 2 == 0 ? head : (i == 1 ? tail : null), arr, dim, tab, i), w,
                   "index {i}")
    }
    unsafe {
        remove_jit(@@safe_reads)
        delete head
        delete tail
    }
    release(code)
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
    var code = jit_these(t,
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
    release(code)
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
    var code = jit_these(t, ["matrix_ops"])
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
    release(code)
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
    var code = jit_these(t, ["literal_shapes", "drop_bound"])
    t |> equal(literal_shapes(src), want)
    t |> success(drop_bound(), "the deleted smart pointer is left null")
    unsafe {
        remove_jit(@@literal_shapes)
        remove_jit(@@drop_bound)
    }
    release(code)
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
    var code = jit_these(t, ["moved_vector"])
    t |> equal(moved_vector(a, arr, 0), want)
    t |> equal(a, float3(0.0), "the moved vector's place is zeroed")
    unsafe {
        remove_jit(@@moved_vector)
    }
    release(code)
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
    var code = jit_these(t, ["half_things"])
    t |> equal(half_things(1.5, 2.25, 7) + half_things(-3.0, 0.1, -2) * 3.0, want)
    unsafe {
        remove_jit(@@half_things)
    }
    release(code)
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
        var code = jit_these(t, names)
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
        release(code)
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
    var code = jit_these(t, ["wide_keys"])
    t |> equal(wide_keys(got_tab, a, b, g_seven), want)
    t |> equal(length(got_tab), 2, "two keys, each inserted once")
    t |> equal(got_tab?[a] ?? -1, 8)
    t |> equal(got_tab?[b] ?? -1, 14)
    t |> equal(wide_keys(got_tab, a, b, 1), 10000000 + 2 * 1000 + 16,
               "the second call finds both keys")
    unsafe {
        remove_jit(@@wide_keys)
    }
    release(code)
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
    var code = jit_these(t, ["zero_clock"])
    t |> equal(zero_clock(int64(g_seven)), want)
    t |> equal(zero_clock(0l), 0l)
    unsafe {
        remove_jit(@@zero_clock)
    }
    release(code)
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
    var code = jit_these(t, ["unsigned_lanes"])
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
    release(code)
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
    var code = jit_these(t, ["half_more"])
    t |> equal(half_more(1.5, 2.25), want)
    t |> equal(half_more(2.25, 1.5), want_down)
    t |> equal(half_more(-3.0, -3.0), want_same)
    t |> success(want != want_down && want_down != want_same, "the orderings change the answer")
    unsafe {
        remove_jit(@@half_more)
    }
    release(code)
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
    var code = jit_these(t, ["constant_kinds"])
    t |> equal(constant_kinds(g_seven), want)
    t |> equal(constant_kinds(1), want_one)
    unsafe {
        remove_jit(@@constant_kinds)
    }
    release(code)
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
    var code = jit_these(t, ["table_find"])
    t |> success(has_jit_fastpath(@@table_find), "table_find runs native code")
    t |> equal(table_find(tab, 1), want)
    t |> equal(table_find(tab, 7), want_edge)
    t |> equal(table_find(tab, 100), -12.0, "a key the table does not hold is null")
    unsafe {
        remove_jit(@@table_find)
    }
    release(code)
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

[test(description = "goto names a label ahead of it and behind it; a goto out of a block with a finally section is left to the interpreter, which runs the section")]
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
        t |> success(jit_function(prog, fun) |> find("finally") >= 0,
                     "a goto out of a finally section does not compile")
    }
    var code = jit_install(prog, this_context())
    t |> success(has_jit_fastpath(@@goto_named) && !has_jit_fastpath(@@goto_out_of_finally),
                 "only goto_named runs native code")
    for (k in range(5)) {
        t |> equal(goto_named(k), want[k], "goto_named({k})")
    }
    g_final = 0
    t |> equal(goto_out_of_finally(g_seven), g_seven)
    t |> equal(goto_out_of_finally(0), 5)
    t |> equal(g_final, 2, "the finally section ran on both ways out")
    unsafe {
        remove_jit(@@goto_named)
    }
    release(code)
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
    var code = jit_these(t, ["persistent_round", "persistent_literal", "drop_kept"])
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
    release(code)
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
    var code = jit_these(t, ["wide_constructors"])
    for (k, w in range(8), want) {
        t |> equal(wide_constructors(g_fa, g_seven, k), w, "lane {k}")
    }
    unsafe {
        remove_jit(@@wide_constructors)
    }
    release(code)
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
    var code = jit_these(t, ["range_kinds"])
    t |> equal(range_kinds(5ul, 3.75, 4.5lf), want)
    t |> equal(range_kinds(0ul, 0.5, 0.25lf), want_none)
    unsafe {
        remove_jit(@@range_kinds)
    }
    release(code)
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
    var code = jit_these(t, ["invoke_by_value", "body_of"])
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
    release(code)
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
    var code = jit_these(t, ["grow_while_walking"])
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
    release(code)
}

[export, sideeffects]
def deep_sum(n : int) : int {
    var acc = n
    if (n > 0) {
        acc += deep_sum(n - 1)
    }
    return acc
}

[test(description = "a native call past the program's cap on nested calls raises the interpreter's stack overflow panic, and a call within the cap runs")]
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
    this_module() |> for_each_function("deep_sum") $(fun) {
        t |> equal(jit_function(prog, fun), "", "deep_sum")
    }
    var code = jit_install(prog, this_context())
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
    t |> equal(invoke(through, 20), 210, "the depth count is back where it was after the panic")
    unsafe {
        remove_jit(@@deep_sum)
    }
    release(code)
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
    for (name in ["fibR", "use_apply"]) {
        this_module() |> for_each_function(name) $(fun) {
            t |> equal(jit_function(prog, fun), "", name)
        }
    }
    var code = jit_install(prog, this_context())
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
    release(code)
}
