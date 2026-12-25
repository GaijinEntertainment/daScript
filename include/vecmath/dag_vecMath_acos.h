//
// Dagor Engine 6.5 - 1st party libs
// Copyright (C) Gaijin Games KFT.  All rights reserved.
//
#pragma once

// included by dag_vecMath_trig.h only

#define _ACOS_PIO2_HI   1.570796251296997f
#define _ACOS_PIO2_LO   7.549790126404332e-08f
#define _ACOS_PIO2_HI13 1.57080078125f
#define _ACOS_PIO2_LO13 -4.454454938240815e-06f
#define _ACOS_PIO4_HI13 0.785400390625f
#define _ACOS_PIO4_LO13 -2.2272274690704075e-06f

#define _ACOS_D0   1.5707963267834935
#define _ACOS_D1   -0.2146018331644236
#define _ACOS_D2   0.08904845041996667
#define _ACOS_D3   -0.050789418180344485
#define _ACOS_D4   0.03364630490330761
#define _ACOS_D5   -0.024158291624583658
#define _ACOS_D6   0.017805054421794198
#define _ACOS_D7   -0.012501140305561795
#define _ACOS_D8   0.00754295125361597
#define _ACOS_D9   -0.003452917620527863
#define _ACOS_D10  0.0010202328205743778
#define _ACOS_D11  -0.00014215733421581465
#define _ACOS_D_PI 3.141592653589793

#if defined(_MSC_VER) && !defined(__clang__)
#pragma float_control(precise, on, push)
#endif
// |a| = ax; for ax >= 0.5, ax = 1 - 2 * root^2 and asin(root) = rootHigh + low
VECTORCALL VECMATH_FINLINE vec4f v_asin_terms_internal(vec4f ax, vec4f outer, vec4f &rootHigh, vec4f &low)
{
  namespace op = vecmath_ieee;
  vec4f zOuter = op::nmsub(ax, V_C_HALF, V_C_HALF);
  vec4f root = v_sqrt(zOuter);
  vec4f z = v_sel(op::mul(ax, ax), zOuter, outer);

  vec4f y = op::madd(z, v_splats(_ASIN_P0), v_splats(_ASIN_P1));
  y = op::madd(y, z, v_splats(_ASIN_P2));
  y = op::madd(y, z, v_splats(_ASIN_P3));
  y = op::madd(y, z, v_splats(_ASIN_P4));
  vec4f yz = op::mul(y, z);

  // a 12-bit root high part squares exactly
  rootHigh = v_and(root, v_cast_vec4f(v_splatsi(int(0xFFFFF000u))));
  vec4f rootSum = v_max(op::add(root, rootHigh), v_splats(1e-30f));
  vec4f rootLow = op::div(op::nmsub(rootHigh, rootHigh, zOuter), rootSum);
  low = op::madd(root, yz, rootLow);
  return yz;
}

VECTORCALL VECMATH_FINLINE vec4f v_acos(vec4f ang)
{
  namespace op = vecmath_ieee;
  vec4f absVal = v_and(ang, v_cast_vec4f(v_splatsi(0x7FFFFFFF)));
  vec4f outer = v_cmp_ge(absVal, V_C_HALF);
  vec4f rootHigh, low, yz = v_asin_terms_internal(absVal, outer, rootHigh, low);

  vec4f middle = op::sub(v_splats(_ACOS_PIO2_HI), op::sub(ang, op::nmsub(ang, yz, v_splats(_ACOS_PIO2_LO))));
  vec4f above = op::add(rootHigh, low);
  vec4f below = op::sub(op::sub(v_splats(_ACOS_PIO2_HI13), rootHigh), op::sub(low, v_splats(_ACOS_PIO2_LO13)));
  vec4f half = v_sel(above, below, ang);

  vec4f res = v_sel(middle, op::add(half, half), outer);
  return v_or(res, v_cmp_gt(absVal, V_C_ONE));
}

VECTORCALL VECMATH_FINLINE vec4f v_asin(vec4f ang)
{
  namespace op = vecmath_ieee;
  vec4f absVal = v_and(ang, v_cast_vec4f(v_splatsi(0x7FFFFFFF)));
  vec4f outer = v_cmp_ge(absVal, V_C_HALF);
  vec4f rootHigh, low, yz = v_asin_terms_internal(absVal, outer, rootHigh, low);

  vec4f half = op::sub(op::sub(v_splats(_ACOS_PIO4_HI13), rootHigh), op::sub(low, v_splats(_ACOS_PIO4_LO13)));
  vec4f res = v_sel(op::madd(absVal, yz, absVal), op::add(half, half), outer);
  return v_or(v_xor(res, v_and(ang, V_CI_SIGN_MASK)), v_cmp_gt(absVal, V_C_ONE));
}
#if defined(_MSC_VER) && !defined(__clang__)
#pragma float_control(pop)
#endif

// acos(a) = p(a) * sqrt(1 - a) for a = |x|, in double
VECTORCALL VECMATH_FINLINE vec4f v_acos_x(vec4f ang)
{
  vec4f absVal = v_abs(ang);
  vec4f positive, negative;
#if _TARGET_SIMD_SSE
  __m128d a = _mm_cvtps_pd(absVal);
  __m128d a2 = _mm_mul_pd(a, a);
  __m128d a4 = _mm_mul_pd(a2, a2);
  __m128d a8 = _mm_mul_pd(a4, a4);
  __m128d p01 = _mm_add_pd(_mm_mul_pd(_mm_set1_pd(_ACOS_D1), a), _mm_set1_pd(_ACOS_D0));
  __m128d p23 = _mm_add_pd(_mm_mul_pd(_mm_set1_pd(_ACOS_D3), a), _mm_set1_pd(_ACOS_D2));
  __m128d p45 = _mm_add_pd(_mm_mul_pd(_mm_set1_pd(_ACOS_D5), a), _mm_set1_pd(_ACOS_D4));
  __m128d p67 = _mm_add_pd(_mm_mul_pd(_mm_set1_pd(_ACOS_D7), a), _mm_set1_pd(_ACOS_D6));
  __m128d p89 = _mm_add_pd(_mm_mul_pd(_mm_set1_pd(_ACOS_D9), a), _mm_set1_pd(_ACOS_D8));
  __m128d pab = _mm_add_pd(_mm_mul_pd(_mm_set1_pd(_ACOS_D11), a), _mm_set1_pd(_ACOS_D10));
  __m128d q0 = _mm_add_pd(_mm_mul_pd(p23, a2), p01);
  __m128d q1 = _mm_add_pd(_mm_mul_pd(p67, a2), p45);
  __m128d q2 = _mm_add_pd(_mm_mul_pd(pab, a2), p89);
  __m128d p = _mm_add_pd(_mm_add_pd(_mm_mul_pd(q1, a4), q0), _mm_mul_pd(q2, a8));
  __m128d u = _mm_sub_pd(_mm_set1_pd(1.0), a);
  __m128d r = _mm_mul_pd(p, _mm_sqrt_sd(u, u));
  positive = _mm_cvtpd_ps(r);
  negative = _mm_cvtpd_ps(_mm_sub_pd(_mm_set1_pd(_ACOS_D_PI), r));
#elif _TARGET_SIMD_NEON
  float64x2_t a = vcvt_f64_f32(vget_low_f32(absVal));
  float64x2_t a2 = vmulq_f64(a, a);
  float64x2_t a4 = vmulq_f64(a2, a2);
  float64x2_t a8 = vmulq_f64(a4, a4);
  float64x2_t p01 = vaddq_f64(vmulq_f64(vdupq_n_f64(_ACOS_D1), a), vdupq_n_f64(_ACOS_D0));
  float64x2_t p23 = vaddq_f64(vmulq_f64(vdupq_n_f64(_ACOS_D3), a), vdupq_n_f64(_ACOS_D2));
  float64x2_t p45 = vaddq_f64(vmulq_f64(vdupq_n_f64(_ACOS_D5), a), vdupq_n_f64(_ACOS_D4));
  float64x2_t p67 = vaddq_f64(vmulq_f64(vdupq_n_f64(_ACOS_D7), a), vdupq_n_f64(_ACOS_D6));
  float64x2_t p89 = vaddq_f64(vmulq_f64(vdupq_n_f64(_ACOS_D9), a), vdupq_n_f64(_ACOS_D8));
  float64x2_t pab = vaddq_f64(vmulq_f64(vdupq_n_f64(_ACOS_D11), a), vdupq_n_f64(_ACOS_D10));
  float64x2_t q0 = vaddq_f64(vmulq_f64(p23, a2), p01);
  float64x2_t q1 = vaddq_f64(vmulq_f64(p67, a2), p45);
  float64x2_t q2 = vaddq_f64(vmulq_f64(pab, a2), p89);
  float64x2_t p = vaddq_f64(vaddq_f64(vmulq_f64(q1, a4), q0), vmulq_f64(q2, a8));
  float64x2_t r = vmulq_f64(p, vsqrtq_f64(vsubq_f64(vdupq_n_f64(1.0), a)));
  float32x2_t pos = vcvt_f32_f64(r);
  float32x2_t neg = vcvt_f32_f64(vsubq_f64(vdupq_n_f64(_ACOS_D_PI), r));
  positive = vcombine_f32(pos, pos);
  negative = vcombine_f32(neg, neg);
#elif _TARGET_SIMD_WASM
  v128_t a = wasm_f64x2_promote_low_f32x4(VECMATH_WASM_V(absVal));
  v128_t a2 = wasm_f64x2_mul(a, a);
  v128_t a4 = wasm_f64x2_mul(a2, a2);
  v128_t a8 = wasm_f64x2_mul(a4, a4);
  v128_t p01 = wasm_f64x2_add(wasm_f64x2_mul(wasm_f64x2_splat(_ACOS_D1), a), wasm_f64x2_splat(_ACOS_D0));
  v128_t p23 = wasm_f64x2_add(wasm_f64x2_mul(wasm_f64x2_splat(_ACOS_D3), a), wasm_f64x2_splat(_ACOS_D2));
  v128_t p45 = wasm_f64x2_add(wasm_f64x2_mul(wasm_f64x2_splat(_ACOS_D5), a), wasm_f64x2_splat(_ACOS_D4));
  v128_t p67 = wasm_f64x2_add(wasm_f64x2_mul(wasm_f64x2_splat(_ACOS_D7), a), wasm_f64x2_splat(_ACOS_D6));
  v128_t p89 = wasm_f64x2_add(wasm_f64x2_mul(wasm_f64x2_splat(_ACOS_D9), a), wasm_f64x2_splat(_ACOS_D8));
  v128_t pab = wasm_f64x2_add(wasm_f64x2_mul(wasm_f64x2_splat(_ACOS_D11), a), wasm_f64x2_splat(_ACOS_D10));
  v128_t q0 = wasm_f64x2_add(wasm_f64x2_mul(p23, a2), p01);
  v128_t q1 = wasm_f64x2_add(wasm_f64x2_mul(p67, a2), p45);
  v128_t q2 = wasm_f64x2_add(wasm_f64x2_mul(pab, a2), p89);
  v128_t p = wasm_f64x2_add(wasm_f64x2_add(wasm_f64x2_mul(q1, a4), q0), wasm_f64x2_mul(q2, a8));
  v128_t r = wasm_f64x2_mul(p, wasm_f64x2_sqrt(wasm_f64x2_sub(wasm_f64x2_splat(1.0), a)));
  positive = VECMATH_WASM_F(wasm_f32x4_demote_f64x2_zero(r));
  negative = VECMATH_WASM_F(wasm_f32x4_demote_f64x2_zero(wasm_f64x2_sub(wasm_f64x2_splat(_ACOS_D_PI), r)));
#else
  double a = absVal.f[0];
  double a2 = a * a;
  double a4 = a2 * a2;
  double a8 = a4 * a4;
  double q0 = (_ACOS_D3 * a + _ACOS_D2) * a2 + (_ACOS_D1 * a + _ACOS_D0);
  double q1 = (_ACOS_D7 * a + _ACOS_D6) * a2 + (_ACOS_D5 * a + _ACOS_D4);
  double q2 = (_ACOS_D11 * a + _ACOS_D10) * a2 + (_ACOS_D9 * a + _ACOS_D8);
  double r = (q1 * a4 + q0 + q2 * a8) * sqrt(1.0 - a);
  positive = v_set_x(float(r));
  negative = v_set_x(float(_ACOS_D_PI - r));
#endif
  return v_or(v_sel(positive, negative, ang), v_cmp_gt(absVal, V_C_ONE));
}
