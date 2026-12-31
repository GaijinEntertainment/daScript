options gen2

module _strict_math_helper public

require math

//! a module without `options strict_math`, for the strict tests

[inline]
def spliced_mad(a, b, c : float) : float => mad(a, b, c)

[never_inline]
def called_mad(a, b, c : float) : float => mad(a, b, c)

def generic_mad(a, b, c : auto(TT)) : TT => mad(a, b, c)

[never_inline]
def called_sine(x : float) : float {
    var s, c : float
    sincos(x, s, c)
    return s
}

[never_inline]
def called_arcs(p : float4) : float4 => float4(asin(p).x, acos(p).y, atan(p).z, atan_est(p).w)

[never_inline]
def called_slopes(rise, run : float4) : float2 => float2(atan2(rise, run).x, atan2_est(rise, run).y)

let QUATERNION_RESULTS = fixed_array("quat_mul", "quat_mul_vec", "quat_from_unit_vec_ang",
    "quat_from_euler of a vector", "quat_from_euler of three floats", "euler_from_quat",
    "quat_slerp", "column 0 of compose", "column 1 of compose", "column 2 of compose",
    "the rotation of decompose", "the scale of decompose")

//! generic: an instance follows the `strict_math` of its module
def quaternion_results(a, b : auto(TT); weight : float) : TT[12] {
    let angles = a.xyz * 3.0
    let placed = compose(a.xyz, b, b.xyz + float3(2.0))
    var skewed : float4x4
    skewed[0] = float4(a.xyz, 0.0)
    skewed[1] = float4(b.yzx, 0.0)
    skewed[2] = float4(a.zxy + b.xyz, 0.0)
    skewed[3] = float4(b.xyz, 1.0)
    var pos, scale : float3
    var rot : float4
    decompose(skewed, pos, rot, scale)
    return fixed_array(quat_mul(a, b), float4(quat_mul_vec(a, b.xyz), 0.0),
        quat_from_unit_vec_ang(b.xyz, a.x * 3.0), quat_from_euler(angles),
        quat_from_euler(angles.x, angles.y, angles.z), float4(euler_from_quat(a), 0.0),
        quat_slerp(weight, a, b), placed[0], placed[1], placed[2], rot, float4(scale, 0.0))
}

[never_inline]
def called_quaternion_results(a, b : float4; weight : float) : float4[12] =>
    quaternion_results(a, b, weight)

[never_inline]
def called_dot(a, b : float3) : float => dot(a, b)

[never_inline]
def called_arc(a, b : float3) : float4 => quat_from_unit_arc(a, b)

[never_inline]
def called_quat(m : float3x3) : float4 => quat(m)

[never_inline]
def called_quat(m : float3x4) : float4 => quat(m)

[never_inline]
def called_quat(m : float4x4) : float4 => quat(m)

[never_inline]
def called_determinant(m : float4x4) : float => determinant(m)

[never_inline]
def called_inverse(m : float4x4) : float4x4 => inverse(m)
