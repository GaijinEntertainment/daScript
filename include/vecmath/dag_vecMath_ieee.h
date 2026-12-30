//
// Dagor Engine 6.5 - 1st party libs
// Copyright (C) Gaijin Games KFT.  All rights reserved.
//
#pragma once

// included by dag_vecMath_pc_sse.h and dag_vecMath_trig.h only

#if defined(_MSC_VER) && !defined(__clang__)
#pragma float_control(precise, on, push)
#endif
// fast math must not reassociate these ops
namespace vecmath_ieee
{
#if defined(__GNUC__) && !defined(__clang__) && (_TARGET_SIMD_SSE || _TARGET_SIMD_NEON)
// gcc ignores the fp pragmas; an empty asm hides the result
VECTORCALL VECMATH_FINLINE vec4f keep(vec4f r)
{
#if _TARGET_SIMD_SSE
  __asm__("" : "+x"(r));
#else
  __asm__("" : "+w"(r));
#endif
  return r;
}
#elif defined(__GNUC__) && !defined(__clang__) && defined(__FAST_MATH__)
// the scalar backend's vec4f is four floats in memory
VECTORCALL VECMATH_FINLINE vec4f keep(vec4f r)
{
  __asm__("" : "+m"(r));
  return r;
}
#else
VECTORCALL VECMATH_FINLINE vec4f keep(vec4f r) { return r; }
#endif
#if defined(__clang__) && !_TARGET_SIMD_SCALAR
// operators obey this pragma; intrinsics do not
#define VECMATH_IEEE_ORDER _Pragma("clang fp reassociate(off) contract(off)")
VECTORCALL VECMATH_FINLINE vec4f add(vec4f a, vec4f b) { VECMATH_IEEE_ORDER return a + b; }
VECTORCALL VECMATH_FINLINE vec4f sub(vec4f a, vec4f b) { VECMATH_IEEE_ORDER return a - b; }
VECTORCALL VECMATH_FINLINE vec4f mul(vec4f a, vec4f b) { VECMATH_IEEE_ORDER return a * b; }
VECTORCALL VECMATH_FINLINE vec4f div(vec4f a, vec4f b) { VECMATH_IEEE_ORDER return a / b; }
#undef VECMATH_IEEE_ORDER
#else
VECTORCALL VECMATH_FINLINE vec4f add(vec4f a, vec4f b) { return keep(v_add(a, b)); }
VECTORCALL VECMATH_FINLINE vec4f sub(vec4f a, vec4f b) { return keep(v_sub(a, b)); }
VECTORCALL VECMATH_FINLINE vec4f mul(vec4f a, vec4f b) { return keep(v_mul(a, b)); }
VECTORCALL VECMATH_FINLINE vec4f div(vec4f a, vec4f b) { return keep(v_div(a, b)); }
#endif
#if !defined(VECMATH_NO_FMA) && \
  (_TARGET_SIMD_NEON || (_TARGET_SIMD_SSE && (defined(__FMA__) || (defined(__AVX2__) && defined(_MSC_VER) && !defined(__clang__)))))
#define VECMATH_IEEE_FUSED_MADD 1
VECTORCALL VECMATH_FINLINE vec4f madd(vec4f a, vec4f b, vec4f c) { return keep(v_madd(a, b, c)); }
VECTORCALL VECMATH_FINLINE vec4f nmsub(vec4f a, vec4f b, vec4f c) { return keep(v_nmsub(a, b, c)); }
#else
#define VECMATH_IEEE_FUSED_MADD 0
VECTORCALL VECMATH_FINLINE vec4f madd(vec4f a, vec4f b, vec4f c) { return add(mul(a, b), c); }
VECTORCALL VECMATH_FINLINE vec4f nmsub(vec4f a, vec4f b, vec4f c) { return sub(c, mul(a, b)); }
#endif
} // namespace vecmath_ieee
#if defined(_MSC_VER) && !defined(__clang__)
#pragma float_control(pop)
#endif
