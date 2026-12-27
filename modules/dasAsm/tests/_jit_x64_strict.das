options gen2
options indenting = 4
options never_fast_math

module _jit_x64_strict

require math
require _jit_x64_common

[export, sideeffects, no_jit]
def strict_sums(a, b, c : float; d, e, g : double) : uint64 {
    var h = fold(fold(14695981039346656037ul, mad(a, b, c)), mad(d, e, g))
    h = fold(fold(h, mad(float4(a), float4(b), float4(c))), mad(float3(a), b, float3(c)))
    let w = mad(vfloat8(a), vfloat8(b), vfloat8(c))
    let ws = mad(vfloat16(a), b, vfloat16(c))
    return fold(fold(fold(h, mad(float2(a), float2(b), float2(c))), w), ws)
}

[inline]
def strict_mad(a, b, c : float) : float => mad(a, b, c)

[try_inline]
def strict_tried_mad(a, b, c : float) : float => mad(a, b, c)

def strict_calls_strict(a, b, c : float) : float => strict_mad(a, b, c)

def strict_calls_plain(a, b, c : float) : float => plain_mad(a, b, c)
