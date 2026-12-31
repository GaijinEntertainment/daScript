options gen2
options indenting = 4
options persistent_heap

//! Writes the bits of the results of the functions of `math`, a file
//! a row: `_program.das -- <tier> <folder>`. The tier is
//! `interpreted`, `jit` or `aot`, and a run in another one fails.
//! `_compare.das` starts it.

require math
require daslib/fio
require daslib/math_bits
require daslib/random
require _rows

//! a multiple of 2, 4 and 8
let COUNT = 6144

//! one stream of numbers in every shape a function takes
struct Inputs {
    v1 : array<float>
    v2 : array<float2>
    v3 : array<float3>
    v4 : array<float4>
    v8 : array<vfloat8>
    d1 : array<double>
    i1 : array<int>
    i2 : array<int2>
    i3 : array<int3>
    i4 : array<int4>
    u1 : array<uint>
    u2 : array<uint2>
    u3 : array<uint3>
    u4 : array<uint4>
}

var X, Y, Z : Inputs
var N : array<int>

var out_dir : string
var seed = int4(12345, 1013904223, 88172645, 362436069)

def next_random() : uint => random_uint(seed) >> 8u

//! 24 random bits as a float of [-1, 1), exact on every box
def unit() : float => float(int(next_random())) * (1.0 / 8388608.0) - 1.0

//! zeros, ties, the ends of int and of float, a denormal, infinities
//! and a NaN; every pair of them meets in the first rows of X and Y
def specials() : array<float> {
    return <- [0.0, -0.0, 1.0, -1.0, 0.5, -0.5, 1.5, 2.5, -2.5, 0.49999997, 3.0, 16777217.0,
               2147483648.0, -2147483648.0, 3e9, 1e10, -1e18, 1e-20, 1e-40, 1e30, 3.4e38,
               uint_bits_to_float(0x7f800000u), uint_bits_to_float(0xff800000u),
               uint_bits_to_float(0x7fc00000u)]
}

//! most values are ones programs use, the rest are of every size
def ordinary(i : int) : float {
    let family = i & 7
    return unit() if (family < 2)
    return unit() * 8.0 if (family < 4)
    return unit() * 100.0 if (family == 4)
    return unit() * 100000.0 if (family == 5)
    let exponent = 87u + next_random() % 80u
    let sign = family == 6 ? 0u : (next_random() & 1u) << 31u
    return uint_bits_to_float(sign | (exponent << 23u) | (next_random() & 0x7fffffu))
}

let TINY_COUNT = 24

//! zeros, then as many floats so small that `normalize` takes a whole
//! vector of them for zero
def tiny(i : int) : float => i < TINY_COUNT / 2 ? 0.0 : float(i) * 1e-12

//! the double carries bits a float has no room for
def push_number(var to : Inputs; value : float) {
    to.v1 |> push(value)
    to.d1 |> push(double(value) * (1.0lf + double(unit()) * 1.0e-8lf))
    let word = float_bits_to_int(value)
    to.i1 |> push(word)
    to.u1 |> push(uint(word))
}

def fill_vectors(var to : Inputs) {
    assume f = to.v1
    assume n = to.i1
    to.v2 <- [for (i in range(COUNT / 2)); float2(f[i * 2], f[i * 2 + 1])]
    to.v3 <- [for (i in range(COUNT / 3)); float3(f[i * 3], f[i * 3 + 1], f[i * 3 + 2])]
    to.v4 <- [for (i in range(COUNT / 4));
        float4(f[i * 4], f[i * 4 + 1], f[i * 4 + 2], f[i * 4 + 3])]
    to.i2 <- [for (i in range(COUNT / 2)); int2(n[i * 2], n[i * 2 + 1])]
    to.u2 <- [for (v in to.i2); uint2(v)]
    to.i3 <- [for (i in range(COUNT / 3)); int3(n[i * 3], n[i * 3 + 1], n[i * 3 + 2])]
    to.u3 <- [for (v in to.i3); uint3(v)]
    to.i4 <- [for (i in range(COUNT / 4));
        int4(n[i * 4], n[i * 4 + 1], n[i * 4 + 2], n[i * 4 + 3])]
    to.u4 <- [for (v in to.i4); uint4(v)]
    to.v8 <- [for (i in range(COUNT / 8)); vfloat8(to.v4[i * 2], to.v4[i * 2 + 1])]
}

def fill_inputs() {
    let edges <- specials()
    let n = length(edges)
    N |> reserve(COUNT)
    for (i in range(COUNT)) {
        let paired = i < n * n
        let after = i - n * n
        X |> push_number(paired ? edges[i % n] : after < TINY_COUNT ? tiny(after) : ordinary(i))
        Y |> push_number(paired ? edges[i / n] : ordinary(i + 3))
        Z |> push_number(paired ? edges[i * 7 % n] : ordinary(i + 5))
        N |> push(int(next_random()) - 8388608)
    }
    fill_vectors(X)
    fill_vectors(Y)
    fill_vectors(Z)
}

//! the row's file name ends in what a value of it is
def lane_kind(_v : double) : string => "f64"
def lane_kind(_v : int | int2 | int3 | int4 | vint8) : string => "i32"
def lane_kind(_v : uint | uint2 | uint3 | uint4) : string => "i32"
def lane_kind(_v : auto) : string => "f32"

def save(name : string; values : array<auto(TT)>) {
    fopen("{out_dir}/{name}.{lane_kind(default<TT>)}", "wb") $(f) {
        panic("can't write {name} into {out_dir}") if (f == null)
        fwrite(f, values)
    }
}

//! `_compare.das` prints a differing row's inputs from these
def save_inputs(name : string; numbers : Inputs) {
    save("in_{name}.v1", numbers.v1)
    save("in_{name}.d1", numbers.d1)
}

def mad_by_x(a, b, c : auto(TT)) : TT => mad(a, b.x, c)
def lerp_by_x(a, b, c : auto(TT)) : TT => lerp(a, b, c.x)
def scaled_sum(a, b, c : auto(TT)) : TT => a * b + c
def sum3(a, b, c : auto(TT)) : TT => a + b + c
def divided(a, b : auto(TT)) : TT => a / b
def modulo(a, b : auto(TT)) : TT => a % b
def negated(a : auto(TT)) : TT => -a
def sincos_sine(x : auto(TT)) : TT {
    var s, c : TT
    sincos(x, s, c)
    return s
}
def sincos_cosine(x : auto(TT)) : TT {
    var s, c : TT
    sincos(x, s, c)
    return c
}
//! no cosine is above 2, but the compiler does not know that
def sine_beside_cosine(x : auto(TT)) : TT {
    let c = cos(x)
    return c > TT(2.0) ? c : sin(x)
}
def refracted(v, n : auto(TT)) : TT => refract(v, n, 0.7)

def elementary_rows() {  // nolint:STYLE037 - a loop a row, one after another
    bits_rows("sin", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("cos", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("tan", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("asin", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("acos", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("safe_asin", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("safe_acos", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("atan", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("sinh", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("cosh", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("tanh", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("asinh", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("acosh", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("atanh", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("exp", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("exp2", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("expm1", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("log", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("log2", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("log10", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("log1p", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("cbrt", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("sqrt", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("rcp", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("atan2", "v1 v2 v3 v4 v8 d1", X, Y)
    bits_rows("pow", "v1 v2 v3 v4 v8 d1", X, Y)
    bits_rows("hypot", "v1 v2 v3 v4 v8 d1", X, Y)
    bits_rows("fmod", "v1 v2 v3 v4 v8 d1", X, Y)
    bits_rows("remainder", "v1 v2 v3 v4 v8 d1", X, Y)
    bits_rows("rsqrt", "v1 v2 v3 v4 v8", X)
    bits_rows("rcp_est", "v1 v2 v3 v4 v8", X)
    bits_rows("rsqrt_est", "v1 v2 v3 v4 v8", X)
    bits_rows("atan_est", "v1 v2 v3 v4 v8", X)
    bits_rows("atan2_est", "v1 v2 v3 v4 v8", X, Y)
    bits_rows("pow_est", "v2 v3 v4", X, Y)
    bits_rows("exp_std", "v1", X)
    bits_rows("exp_est", "v1", X)
    bits_rows("sincos_sine", "v1 d1", X)
    bits_rows("sincos_cosine", "v1 d1", X)
    bits_rows("sine_beside_cosine", "v1 d1", X)
}

def rounding_rows() {  // nolint:STYLE037 - a loop a row, one after another
    bits_rows("floor", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("ceil", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("round", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("fract", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("trunc", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("abs", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("sign", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("saturate", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("negated", "v1 v2 v3 v4 v8 d1", X)
    bits_rows("min", "v1 v2 v3 v4 v8 d1", X, Y)
    bits_rows("max", "v1 v2 v3 v4 v8 d1", X, Y)
    bits_rows("clamp", "v1 v2 v3 v4 v8 d1", X, Y, Z)
    bits_rows("floori", "v1 v2 v3 v4", X)
    bits_rows("ceili", "v1 v2 v3 v4", X)
    bits_rows("roundi", "v1 v2 v3 v4", X)
    bits_rows("trunci", "v1 v2 v3 v4", X)
    save("float_of_int", [for (n in N); float(n)])
}

def integer_rows() {  // nolint:STYLE037 - a loop a row, one after another
    bits_rows("abs", "i1 i2 i3 i4", X)
    bits_rows("sign", "i1 i2 i3 i4 u1 u2 u3 u4", X)
    bits_rows("min", "i1 i2 i3 i4 u1 u2 u3 u4", X, Y)
    bits_rows("max", "i1 i2 i3 i4 u1 u2 u3 u4", X, Y)
    bits_rows("clamp", "i1 i2 i3 i4 u1 u2 u3 u4", X, Y, Z)
    bits_rows("mad", "i1 i2 i3 i4 u1 u2 u3 u4", X, Y, Z)
}

def arithmetic_rows() {  // nolint:STYLE037 - a loop a row, one after another
    bits_rows("scaled_sum", "v1 v2 v3 v4 v8 d1", X, Y, Z)
    bits_rows("sum3", "v1 v2 v3 v4 v8 d1", X, Y, Z)
    bits_rows("mad", "v1 v2 v3 v4 v8 d1", X, Y, Z)
    bits_rows("lerp", "v1 v2 v3 v4 v8 d1", X, Y, Z)
    bits_rows("mad_by_x", "v2 v3 v4", X, Y, Z)
    bits_rows("lerp_by_x", "v2 v3 v4", X, Y, Z)
    bits_rows("divided", "v1 v2 v3 v4 v8 d1", X, Y)
    bits_rows("modulo", "v1 d1", X, Y)
    bits_rows("step", "v1 v2 v3 v4 v8", X, Y)
    bits_rows("smoothstep", "v1 v2 v3 v4 v8", X, Y, Z)
    bits_rows("radians", "v1 v2 v3 v4", X)
    bits_rows("degrees", "v1 v2 v3 v4", X)
}

def geometry_rows() {  // nolint:STYLE037 - a loop a row, one after another
    bits_rows("normalize", "v2 v3 v4 v8", X)
    bits_rows("fast_normalize", "v2 v3 v4 v8", X)
    bits_rows("length", "v2 v3 v4 v8", X)
    bits_rows("hadd", "v2 v3 v4 v8", X)
    bits_rows("length_sq", "v2 v3 v4", X)
    bits_rows("inv_length", "v2 v3 v4", X)
    bits_rows("inv_length_sq", "v2 v3 v4", X)
    bits_rows("hmin", "v2 v3 v4", X)
    bits_rows("hmax", "v2 v3 v4", X)
    bits_rows("dot", "v2 v3 v4 v8", X, Y)
    bits_rows("distance", "v2 v3 v4 v8", X, Y)
    bits_rows("distance_sq", "v2 v3 v4", X, Y)
    bits_rows("inv_distance", "v2 v3 v4", X, Y)
    bits_rows("inv_distance_sq", "v2 v3 v4", X, Y)
    bits_rows("cross", "v3", X, Y)
    bits_rows("reflect", "v2 v3", X, Y)
    bits_rows("refracted", "v2 v3", X, Y)
}

def matrix_of(x, y, z : float4) : float4x4 {
    var m : float4x4
    m[0] = x
    m[1] = y
    m[2] = z
    m[3] = float4(1.0, 2.0, 3.0, 5.0)
    return m
}

def matrix_of(x, y, z : float3) : float3x3 {
    var m : float3x3
    m[0] = x
    m[1] = y
    m[2] = z
    return m
}

def affine_of(x, y, z : float3) : float3x4 {
    var m : float3x4
    m[0] = x
    m[1] = y
    m[2] = z
    m[3] = float3(1.0, 2.0, 3.0)
    return m
}

def matrix_vector(x, y, z : auto(TT)) : TT => matrix_of(x, y, z) * z
def matrix_matrix(x, y, z : auto(TT)) : TT => (matrix_of(x, y, z) * matrix_of(z, x, y))[1]
def matrix_inverse(x, y, z : float4) : float4 => inverse(matrix_of(x, y, z))[2]
def matrix_inverse_second(x, y, z : float4) : float4 => inverse(matrix_of(x, y, z))[1]
def matrix_inverse_last(x, y, z : float4) : float4 => inverse(matrix_of(x, y, z))[3]
def matrix_determinant(x, y, z : auto(TT)) : float => determinant(matrix_of(x, y, z))
def affine_point(x, y, z : float3) : float3 => affine_of(x, y, z) * z
def affine_rotated(x, y, z : float3) : float3 => rotate(affine_of(x, y, z), z)
def affine_product(x, y, z : float3) : float3 => (affine_of(x, y, z) * affine_of(z, x, y))[3]
def affine_inverse(x, y, z : float3) : float3 => inverse(affine_of(x, y, z))[3]
def affine_orthonormal_inverse(x, y, z : float3) : float3 =>
    orthonormal_inverse(affine_of(x, y, z))[3]
def affine_determinant(x, y, z : float3) : float => determinant(affine_of(x, y, z))
def looked_at(eye, at, up : float3) : float4 => look_at(eye, at, up)[0]
def slerped(x, y, z : float4) : float4 => quat_slerp(z.x, x, y)
def quat_rotated(q, v : float4) : float3 => quat_mul_vec(q, v.xyz)
def quat_of_axis_angle(axis, angle : float3) : float4 => quat_from_unit_vec_ang(axis, angle.x)
def quat_of_matrix(x, y, z : auto(TT)) : float4 => quat(matrix_of(x, y, z))
def quat_of_affine(x, y, z : float3) : float4 => quat(affine_of(x, y, z))
def composed(pos, rot, scale : float4) : float4 => compose(pos.xyz, rot, scale.xyz)[0]
def composed_second(pos, rot, scale : float4) : float4 => compose(pos.xyz, rot, scale.xyz)[1]
def composed_third(pos, rot, scale : float4) : float4 => compose(pos.xyz, rot, scale.xyz)[2]

def decomposed_rotation(x, y, z : float4) : float4 {
    var pos, scale : float3
    var rot : float4
    decompose(matrix_of(x, y, z), pos, rot, scale)
    return rot
}

def decomposed_scale(x, y, z : float4) : float3 {
    var pos, scale : float3
    var rot : float4
    decompose(matrix_of(x, y, z), pos, rot, scale)
    return scale
}

def matrix_rows() {  // nolint:STYLE037 - a loop a row, one after another
    bits_rows("matrix_vector", "v3 v4", X, Y, Z)
    bits_rows("matrix_matrix", "v3 v4", X, Y, Z)
    bits_rows("matrix_determinant", "v3 v4", X, Y, Z)
    bits_rows("matrix_inverse", "v4", X, Y, Z)
    bits_rows("matrix_inverse_second", "v4", X, Y, Z)
    bits_rows("matrix_inverse_last", "v4", X, Y, Z)
    bits_rows("affine_point", "v3", X, Y, Z)
    bits_rows("affine_rotated", "v3", X, Y, Z)
    bits_rows("affine_product", "v3", X, Y, Z)
    bits_rows("affine_inverse", "v3", X, Y, Z)
    bits_rows("affine_orthonormal_inverse", "v3", X, Y, Z)
    bits_rows("affine_determinant", "v3", X, Y, Z)
    bits_rows("looked_at", "v3", X, Y, Z)
    bits_rows("slerped", "v4", X, Y, Z)
    bits_rows("quat_mul", "v4", X, Y)
    bits_rows("quat_rotated", "v4", X, Y)
    bits_rows("quat_from_euler", "v3", X)
    bits_rows("quat_from_euler", "v1", X, Y, Z)
    bits_rows("quat_from_unit_arc", "v3", X, Y)
    bits_rows("quat_of_axis_angle", "v3", X, Y)
    bits_rows("euler_from_quat", "v4", X)
    bits_rows("quat_of_matrix", "v3 v4", X, Y, Z)
    bits_rows("quat_of_affine", "v3", X, Y, Z)
    bits_rows("composed", "v4", X, Y, Z)
    bits_rows("composed_second", "v4", X, Y, Z)
    bits_rows("composed_third", "v4", X, Y, Z)
    bits_rows("decomposed_rotation", "v4", X, Y, Z)
    bits_rows("decomposed_scale", "v4", X, Y, Z)
}

//! sums whose steps a tier must neither reorder nor round apart
def running_mad(a, b : array<float>) : float {
    var sum = 0.0
    for (x, y in a, b) {
        sum = mad(x, y, sum)
    }
    return sum
}
def running_product(a, b : array<float>) : float {
    var sum = 0.0
    for (x, y in a, b) {
        sum += x * y
    }
    return sum
}
def running_dot(a, b : array<float4>) : float {
    var sum = 0.0
    for (x, y in a, b) {
        sum += dot(x, y)
    }
    return sum
}

def running_rows() {
    let part = 256
    let parts <- [for (k in range(COUNT / part));
        [for (i in range(part)); float(N[k * part + i]) * 1.1e-7]]
    let wide <- [for (p in parts); [for (x in p); float4(x, x * 0.7, x * 0.3, x * 1.9)]]
    let pairs = length(parts) - 1
    save("running_mad.v1", [for (k in range(pairs)); running_mad(parts[k], parts[k + 1])])
    save("running_product.v1",
        [for (k in range(pairs)); running_product(parts[k], parts[k + 1])])
    save("running_dot.v1", [for (k in range(pairs)); running_dot(wide[k], wide[k + 1])])
}

//! calls on literals: daslang folds them, or LLVM does
def constant_rows() {
    save("constant.v1", [
        sin(0.1), sin(1000.0), sin(1000000.0), cos(0.1), cos(1000.0), tan(0.1), tan(1000.0),
        asin(0.3), acos(0.3), atan(0.3), sinh(0.3), cosh(0.3), tanh(0.3), exp(0.3), exp(11.7),
        exp2(0.3), log(1.00001), log(7.3), log2(7.3), log10(7.3), pow(7.3, 0.7), cbrt(7.3),
        sqrt(7.3), rsqrt(7.3), rcp_est(7.3), rsqrt_est(7.3), mad(1.1, 1.3, -1.43),
        lerp(1.1, 1.3, 0.37), floor(1e10), round(1e10), fract(1e10), round(0.49999997)])
    save("constant.v4", [
        sin(float4(0.1, 1000.0, 1000000.0, -7.3)), cos(float4(0.1, 1000.0, 1000000.0, -7.3)),
        tan(float4(0.1, 1000.0, 1000000.0, -7.3)), exp(float4(0.1, 11.7, -3.3, 77.0)),
        log(float4(0.1, 11.7, 1.00001, 77.0)), tanh(float4(0.1, 1.7, -3.3, 77.0)),
        mad(float4(1.1), float4(1.3), float4(-1.43)), normalize(float4(1.0, 2.0, 3.0, 4.0)),
        lerp(float4(1.1), float4(1.3), float4(0.37)), rcp_est(float4(7.3))])
    save("constant.d1", [
        sin(0.1lf), cos(1000.0lf), tan(1000.0lf), exp(0.3lf), log(7.3lf), pow(7.3lf, 0.7lf),
        tanh(0.3lf), mad(1.1lf, 1.3lf, -1.43lf), lerp(1.1lf, 1.3lf, 0.37lf)])
}

def tier_of(fn : function<() : void>) : string =>
    is_jit_function(fn) ? "jit" : is_aot_function(fn) ? "aot" : "interpreted"

[export]
def main() {
    let args <- get_command_line_arguments()
    let tier = args[length(args) - 2]
    out_dir = args[length(args) - 1]
    fill_inputs()
    save_inputs("x", X)
    save_inputs("y", Y)
    save_inputs("z", Z)
    for (rows in [@@elementary_rows, @@rounding_rows, @@integer_rows, @@arithmetic_rows,
                  @@geometry_rows, @@matrix_rows, @@running_rows, @@constant_rows]) {
        panic("the rows run {tier_of(rows)}, not {tier}") if (tier_of(rows) != tier)
        invoke(rows)
    }
}
