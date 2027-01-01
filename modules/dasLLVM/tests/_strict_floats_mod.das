options gen2
options strict_math

module _strict_floats_mod

require math

//! the floats a fast-math program has LLVM intrinsics for

[never_inline]
def public strict_floats(x, y : float) : float4 => float4(exp(x), exp2(x), pow(y, x), tanh(x))

var private g_negative = -1.0
//! the module's only call of `log2`
var private g_log2_at_start = log2(g_negative)

[never_inline]
def public strict_log2_at_start() : float => g_log2_at_start
