//
// Dagor Engine 6.5 - 1st party libs
// Copyright (C) Gaijin Games KFT.  All rights reserved.
//
#pragma once

#include <vecmath/dag_vecMath.h>
#include <vecmath/dag_vecMath_ieee.h>

#define _TAN_DP1           0.78515625f
#define _TAN_DP2           2.4187564849853515625e-4f
#define _TAN_DP3           3.77489497744594108e-8f

#define _SINCOS_CC0        -0.0013602249f
#define _SINCOS_CC1         0.0416566950f
#define _SINCOS_CC2        -0.4999990225f
#define _SINCOS_SC0        -0.0001950727f
#define _SINCOS_SC1         0.0083320758f
#define _SINCOS_SC2        -0.1666665247f
#define _SINCOS_KC1         1.57079625129f
#define _SINCOS_KC2         7.54978995489e-8f
#define _SINCOS_DP1         1.5703125f
#define _SINCOS_DP2         (_SINCOS_KC1 - _SINCOS_DP1)

#define _TAN_B0             1.0e-4f
#define _TAN_B1             1.0e-35f
#define _TAN_P0             9.38540185543e-3f
#define _TAN_P1             3.11992232697e-3f
#define _TAN_P2             2.44301354525e-2f
#define _TAN_P3             5.34112807005e-2f
#define _TAN_P4             1.33387994085e-1f
#define _TAN_P5             3.33331568548e-1f

#define _TANH_LOG2E         1.4426950216293335f
#define _TANH_ROUND         12582912.f
#define _TANH_LN2_HI       -0.693145751953125f
#define _TANH_LN2_LO       -1.428606765330187e-6f
#define _TANH_E0            0.9999994039535522f
#define _TANH_E1            0.4999912679195404f
#define _TANH_E2            0.16668395698070526f
#define _TANH_E3            0.04189976677298546f
#define _TANH_E4            0.008247390389442444f
#define _TANH_P0            0.021869488536155203f
#define _TANH_P1           -0.05396825396825397f
#define _TANH_P2            0.13333333333333333f
#define _TANH_P3           -0.3333333333333333f

#define _ASIN_P0            4.2163199048e-2f
#define _ASIN_P1            2.4181311049e-2f
#define _ASIN_P2            4.5470025998e-2f
#define _ASIN_P3            7.4953002686e-2f
#define _ASIN_P4            1.6666752422e-1f

#define _ATAN_Q0            2.414213562373095f
#define _ATAN_Q1            0.414213562373095f
#define _ATAN_P0            8.05374449538e-2f
#define _ATAN_P1           -1.38776856032e-1f
#define _ATAN_P2            1.99777106478e-1f
#define _ATAN_P3           -3.33329491539e-1f

#define _ATAN2_EST_P0       1.68566316e-1f
#define _ATAN2_EST_P1      -3.31568241e-1f
#define _ATAN2_MIN_HI       1.17549435e-38f

VECTORCALL VECMATH_FINLINE vec4f v_deg_to_rad(vec4f deg)
{
  return v_mul(deg, v_splats(float(/*M_PI*/ 3.14159265358979323846 / 180.0)));
}

VECTORCALL VECMATH_FINLINE vec4f v_rad_to_deg(vec4f rad)
{
  return v_mul(rad, v_splats(float(180.0 / /*M_PI*/ 3.14159265358979323846)));
}

VECTORCALL VECMATH_FINLINE vec4f v_norm_s_angle(vec4f angle)
{
  return v_sub(angle, v_mul(v_floor(v_mul(v_add(angle, V_C_PI), v_rcp(V_C_TWOPI))), V_C_TWOPI));
}

VECTORCALL VECMATH_FINLINE vec4f v_dir_to_angles(vec3f dir)
{
  vec4f z = v_splat_z(dir);
  vec4f d = v_length2_x(v_perm_xzxz(dir));
  vec4f y = v_perm_xaxa(z, v_splat_y(dir));
  vec4f x = v_perm_xaxa(dir, d);
  vec4f a = v_atan2(y, x);
  return v_xor(a, v_cast_vec4f(v_seti_x(0x80000000)));
}

VECTORCALL VECMATH_FINLINE vec3f v_angles_to_dir(vec4f angles)
{
  vec4f s, c;
  vec4f a = v_xor(angles, v_cast_vec4f(v_seti_x(0x80000000)));
  v_sincos(a, s, c);
  return v_make_vec3f(v_extract_x(c) * v_extract_y(c), v_extract_y(s), v_extract_x(s) * v_extract_y(c));
}

VECTORCALL VECMATH_FINLINE vec4f v_sin_from_cos(vec4f c) { return v_sqrt(v_sub(V_C_ONE, v_sqr(c))); }
VECTORCALL VECMATH_FINLINE vec4f v_cos_from_sin(vec4f s) { return v_sin_from_cos(s); }
VECTORCALL VECMATH_FINLINE vec4f v_sin_from_cos_x(vec4f c) { return v_sqrt_x(v_sub_x(V_C_ONE, v_sqr_x(c))); }
VECTORCALL VECMATH_FINLINE vec4f v_cos_from_sin_x(vec4f s) { return v_sin_from_cos_x(s); }

// calculates 4 in ~2.14x speed of win libc implementation for 1, with same precision
VECTORCALL VECMATH_FINLINE void v_sincos(vec4f x, vec4f& s, vec4f& c)
{
  vec4f xl = v_add(v_mul(x, V_C_2_DIV_PI), v_btsel(V_C_HALF, x, v_msbit()));
  vec4i q = v_cvt_vec4i(xl);
#if _TARGET_SIMD_SSE && !defined(__AVX__)
  vec4f qf = v_cvt_vec4f(q); // legacy-encoded roundps is slow here on Intel E-cores
#else
  vec4f qf = v_trunc(xl);
#endif
#if VECMATH_IEEE_FUSED_MADD
  xl = v_nmsub(qf, v_splats(_SINCOS_KC2), v_nmsub(qf, v_splats(_SINCOS_KC1), x));
#else
  namespace op = vecmath_ieee;
  xl = op::nmsub(qf, v_splats(_SINCOS_KC2), op::nmsub(qf, v_splats(_SINCOS_DP2), op::nmsub(qf, v_splats(_SINCOS_DP1), x)));
#endif

  vec4f xl2 = v_mul(xl, xl), xl3 = v_mul(xl2, xl);
  vec4f cx = v_madd(v_madd(v_madd(v_splats(_SINCOS_CC0), xl2, v_splats(_SINCOS_CC1)), xl2, v_splats(_SINCOS_CC2)), xl2, V_C_ONE);
  vec4f sx = v_madd(v_madd(v_madd(v_splats(_SINCOS_SC0), xl2, v_splats(_SINCOS_SC1)), xl2, v_splats(_SINCOS_SC2)), xl3, xl);

  // bit 0 of q swaps; sin sign is bit 1, cos sign bit 1 xor bit 0
  vec4f swap = v_cast_vec4f(v_slli(q, 31));
  vec4f sinSign = v_and(v_cast_vec4f(v_slli(q, 30)), V_CI_SIGN_MASK);
  s = v_xor(v_sel(sx, cx, swap), sinSign);
  c = v_xor(v_sel(cx, sx, swap), v_xor(sinSign, swap));
}

// calculates 4 in 2x speed of win libc implementation for 1, with same precision
VECTORCALL VECMATH_FINLINE vec4f v_sin(vec4f ang)
{
  vec4f s, c;
  v_sincos(ang, s, c);
  return s;
}

// calculates 4 in 2x speed of win libc implementation for 1, with same precision
VECTORCALL VECMATH_FINLINE vec4f v_cos(vec4f ang)
{
  vec4f s, c;
  v_sincos(ang, s, c);
  return c;
}

// calculates 4 in ~1.13x speed of win libc implementation for 1, with same precision
VECTORCALL VECMATH_FINLINE vec4f v_tan(vec4f ang)
{
  vec4f x = v_abs(ang);
  vec4f signBit = v_and(ang, V_CI_SIGN_MASK);
  vec4f xl = v_mul(x, V_C_4_DIV_PI);
  vec4f cmp = v_cmp_gt(x, v_splats(_TAN_B0));

  vec4i q = v_cvt_vec4i(xl);
  q = v_addi(q, V_CI_1);
  q = v_andi(q, v_splatsi(~1));
  xl = v_cvt_vec4f(q);

  x = vecmath_ieee::nmsub(xl, v_splats(_TAN_DP1), x);
  x = vecmath_ieee::nmsub(xl, v_splats(_TAN_DP2), x);
  x = vecmath_ieee::nmsub(xl, v_splats(_TAN_DP3), x);

  vec4f x2 = v_mul(x, x);

  vec4f y = v_madd(x2, v_splats(_TAN_P0), v_splats(_TAN_P1));
  y = v_madd(y, x2, v_splats(_TAN_P2));
  y = v_madd(y, x2, v_splats(_TAN_P3));
  y = v_madd(y, x2, v_splats(_TAN_P4));
  y = v_madd(y, x2, v_splats(_TAN_P5));
  y = vecmath_ieee::madd(y, vecmath_ieee::mul(x2, x), x);

  y = v_sel(x, y, cmp);

  q = v_andi(q, V_CI_2);
  q = v_cmp_eqi(q, v_zeroi());
  cmp = v_cast_vec4f(q);

  vec4f z = v_div(v_neg(V_C_ONE), y);
  y = v_sel(z, y, cmp);
  return v_xor(y, signBit);
}

// (t - 1) / (t + 1) for t = e^(2x), 2^n * (1 + p) with n = round(2x * log2(e)); x is clamped where the
// quotient rounds to +-1, which keeps 2^n a normal number. The quotient cancels near 0, so |x| < 0.25
// takes the odd series. n and r take the ieee ops: fast math would cancel _TANH_ROUND
VECTORCALL VECMATH_FINLINE vec4f v_tanh(vec4f x)
{
  namespace op = vecmath_ieee;
  vec4f ang = v_max(v_min(x, v_splats(9.f)), v_splats(-9.f));
  ang = v_add(ang, ang);
  vec4f scaled = op::madd(ang, v_splats(_TANH_LOG2E), v_splats(_TANH_ROUND)); // n in the low mantissa bits
  vec4f n = op::sub(scaled, v_splats(_TANH_ROUND));
  vec4f r = op::madd(n, v_splats(_TANH_LN2_LO), op::madd(n, v_splats(_TANH_LN2_HI), ang));
  vec4f r2 = v_mul(r, r);
  vec4f p = v_madd(v_madd(v_splats(_TANH_E4), r, v_splats(_TANH_E3)), r2, v_madd(v_splats(_TANH_E2), r, v_splats(_TANH_E1)));
  p = v_madd(p, r2, v_mul(v_splats(_TANH_E0), r));
  vec4f pow2 = v_cast_vec4f(v_addi(v_slli(v_cast_vec4i(scaled), 23), v_cast_vec4i(V_C_ONE)));
  vec4f t = v_madd(p, pow2, pow2);
  vec4f quotient = v_div(v_sub(t, V_C_ONE), v_add(t, V_C_ONE));

  vec4f x2 = v_mul(x, x);
  vec4f s = v_madd(v_splats(_TANH_P0), x2, v_splats(_TANH_P1));
  s = v_madd(s, x2, v_splats(_TANH_P2));
  s = v_madd(s, x2, v_splats(_TANH_P3));
  s = v_madd(s, x2, V_C_ONE);
  vec4f res = v_btsel(quotient, v_mul(x, s), v_cmp_lt(v_abs(x), v_splats(0.25f)));
  vec4i nanBits = v_cmp_gti(v_andi(v_cast_vec4i(x), v_splatsi(0x7fffffff)), v_splatsi(0x7f800000)); // fast math folds x == x
  return v_btsel(res, x, v_cast_vec4f(nanBits));
}

// ax >= 0: asin(ax) below 0.5, else asin(sqrt((1 - ax) / 2))
VECTORCALL VECMATH_FINLINE vec4f v_asin_est_arg_internal(vec4f ax, vec4f &outer)
{
  outer = v_cmp_ge(ax, V_C_HALF);
  vec4f zOuter = v_nmsub(ax, V_C_HALF, V_C_HALF);
  vec4f z = v_sel(v_mul(ax, ax), zOuter, outer);
  vec4f s = v_sel(ax, v_sqrt(zOuter), outer);
  vec4f y = v_madd(z, v_splats(_ASIN_P0), v_splats(_ASIN_P1));
  y = v_madd(y, z, v_splats(_ASIN_P2));
  y = v_madd(y, z, v_splats(_ASIN_P3));
  y = v_madd(y, z, v_splats(_ASIN_P4));
  return v_madd(v_mul(y, z), s, s);
}

VECTORCALL VECMATH_FINLINE vec4f v_asin_est(vec4f ang)
{
  vec4f absVal = v_abs(ang), outer;
  vec4f p = v_asin_est_arg_internal(absVal, outer);
  vec4f res = v_sel(p, v_sub(V_C_HALFPI, v_add(p, p)), outer);
  return v_or(v_xor(res, v_and(ang, V_CI_SIGN_MASK)), v_cmp_gt(absVal, V_C_ONE));
}

VECTORCALL VECMATH_FINLINE vec4f v_acos_est(vec4f ang)
{
  vec4f absVal = v_abs(ang), outer;
  vec4f p = v_asin_est_arg_internal(absVal, outer);
  vec4f signBit = v_and(ang, V_CI_SIGN_MASK);
  vec4f outerRes = v_add(v_and(v_is_neg(ang), V_C_PI), v_xor(v_add(p, p), signBit));
  vec4f res = v_sel(v_sub(V_C_HALFPI, v_xor(p, signBit)), outerRes, outer);
  return v_or(res, v_cmp_gt(absVal, V_C_ONE));
}

#include "dag_vecMath_acos.h"

// ax >= 0: t is ax reduced to |t| <= tan(pi/8), atan(ax) = offs + atan(t)
VECTORCALL VECMATH_FINLINE vec4f v_atan_reduce_internal(vec4f ax, vec4f &offs)
{
  vec4f big = v_cmp_ge(ax, v_splats(_ATAN_Q0));
  vec4f mid = v_cmp_ge(ax, v_splats(_ATAN_Q1));
  offs = v_add(v_and(mid, V_C_PI_DIV_4), v_and(big, V_C_PI_DIV_4));
  return v_div(v_sub(v_andnot(big, ax), v_and(mid, V_C_ONE)), v_add(v_and(mid, ax), v_andnot(big, V_C_ONE)));
}

VECTORCALL VECMATH_FINLINE vec4f v_atan(vec4f x)
{
  vec4f offs, t = v_atan_reduce_internal(v_abs(x), offs);
  vec4f z = v_mul(t, t);
  vec4f p = v_madd(z, v_splats(_ATAN_P0), v_splats(_ATAN_P1));
  p = v_madd(p, z, v_splats(_ATAN_P2));
  p = v_madd(p, z, v_splats(_ATAN_P3));
  vec4f absAtan = vecmath_ieee::madd(p, vecmath_ieee::mul(z, t), vecmath_ieee::add(t, offs));
  return v_xor(absAtan, v_and(x, V_CI_SIGN_MASK));
}

VECTORCALL VECMATH_FINLINE vec4f v_atan_est(vec4f x)
{
  vec4f offs, t = v_atan_reduce_internal(v_abs(x), offs);
  vec4f z = v_mul(t, t);
  vec4f p = v_madd(z, v_splats(_ATAN2_EST_P0), v_splats(_ATAN2_EST_P1));
  return v_xor(v_add(v_madd(v_mul(p, z), t, t), offs), v_and(x, V_CI_SIGN_MASK));
}

// atan_t is atan of the min/max ratio, reduced by pi/4 in the reduce lanes
VECTORCALL VECMATH_FINLINE vec4f v_atan2_octant_internal(vec4f atan_t, vec4f reduce, vec4f y, vec4f x, vec4f ax, vec4f ay)
{
  vec4f swap = v_cmp_gt(ay, ax);
  vec4f negX = v_cast_vec4f(v_cmp_lti(v_cast_vec4i(x), v_zeroi())); // -0 is negative, as in libc
  vec4f flip = v_and(v_xor(swap, negX), V_CI_SIGN_MASK);
  vec4f signY = v_and(y, V_CI_SIGN_MASK);
  vec4f offs = v_add(v_sel(v_and(negX, V_C_PI), V_C_HALFPI, swap), v_xor(v_and(reduce, V_C_PI_DIV_4), flip));
  return v_add(v_xor(offs, signY), v_xor(atan_t, v_xor(flip, signY))); // signY * (offs + flip * atan_t)
}

// min/max ratio stays in [0,1], so tiny inputs need no divisor cutoff
VECTORCALL VECMATH_FINLINE vec4f v_atan2(vec4f y, vec4f x)
{
  vec4f ax = v_abs(x), ay = v_abs(y);
  vec4f hi = v_max(v_max(ax, v_splats(_ATAN2_MIN_HI)), ay), lo = v_min(ay, ax);
  vec4f r = v_div(lo, hi);
  vec4f reduce = v_cmp_gt(r, v_splats(_ATAN_Q1));
  vec4f t = v_sel(r, v_div(v_sub(r, V_C_ONE), v_add(r, V_C_ONE)), reduce);
  vec4f z = v_mul(t, t);
  vec4f p = v_madd(z, v_splats(_ATAN_P0), v_splats(_ATAN_P1));
  p = v_madd(p, z, v_splats(_ATAN_P2));
  p = v_madd(p, z, v_splats(_ATAN_P3));
  vec4f atanT = vecmath_ieee::madd(p, vecmath_ieee::mul(z, t), t);
  return v_atan2_octant_internal(atanT, reduce, y, x, ax, ay);
}

// one division: lo - hi can flush below 1e-33, lo + hi overflows above 1.7e38
// and/add, not v_sel: AVX blendvps is 3 uops on Intel big cores
VECTORCALL VECMATH_FINLINE vec4f v_atan2_est(vec4f y, vec4f x)
{
  vec4f ax = v_abs(x), ay = v_abs(y);
  vec4f hi = v_max(v_max(ax, v_splats(_ATAN2_MIN_HI)), ay), lo = v_min(ay, ax);
  vec4f reduce = v_cmp_gt(lo, v_mul(hi, v_splats(_ATAN_Q1)));
  vec4f t = v_div(v_sub(lo, v_and(hi, reduce)), v_add(hi, v_and(lo, reduce)));
  vec4f z = v_mul(t, t);
  vec4f p = v_madd(z, v_splats(_ATAN2_EST_P0), v_splats(_ATAN2_EST_P1));
  return v_atan2_octant_internal(v_madd(v_mul(p, z), t, t), reduce, y, x, ax, ay);
}

VECTORCALL VECMATH_FINLINE void v_sincos_x(vec4f ang, vec4f& s, vec4f& c)
{
  v_sincos(ang, s, c);
}

VECTORCALL VECMATH_FINLINE vec4f v_sin_x(vec4f ang)
{
  return v_sin(ang);
}

VECTORCALL VECMATH_FINLINE vec4f v_cos_x(vec4f ang)
{
  return v_cos(ang);
}

VECTORCALL VECMATH_FINLINE vec4f v_tan_x(vec4f ang)
{
  return v_tan(ang);
}

VECTORCALL VECMATH_FINLINE vec4f v_asin_x(vec4f ang)
{
  return v_asin(ang);
}

VECTORCALL VECMATH_FINLINE vec4f v_atan_x(vec4f ang)
{
  return v_atan(ang);
}

VECTORCALL VECMATH_FINLINE vec4f v_atan_est_x(vec4f ang)
{
  return v_atan_est(ang);
}

VECTORCALL VECMATH_FINLINE vec4f v_atan2_x(vec4f y, vec4f x)
{
  return v_atan2(y, x);
}

VECTORCALL VECMATH_FINLINE vec4f v_atan2_est_x(vec4f y, vec4f x)
{
  return v_atan2_est(y, x);
}

VECTORCALL VECMATH_FINLINE vec4f v_safe_asin(vec4f ang)
{
  return v_asin(v_clamp(ang, v_neg(V_C_ONE), V_C_ONE));
}

VECTORCALL VECMATH_FINLINE vec4f v_safe_acos(vec4f ang)
{
  return v_acos(v_clamp(ang, v_neg(V_C_ONE), V_C_ONE));
}

VECTORCALL VECMATH_FINLINE vec4f v_safe_asin_x(vec4f ang)
{
  return v_asin_x(v_clamp(ang, v_neg(V_C_ONE), V_C_ONE));
}

VECTORCALL VECMATH_FINLINE vec4f v_safe_acos_x(vec4f ang)
{
  return v_acos_x(v_clamp(ang, v_neg(V_C_ONE), V_C_ONE));
}

VECTORCALL VECMATH_FINLINE vec4f v_angle_cos(vec3f a, vec3f b)
{
  return v_dot3(v_norm3_safe(a, v_zero()), v_norm3_safe(b, v_zero()));
}

VECTORCALL VECMATH_FINLINE vec4f v_angle_cos_x(vec3f a, vec3f b)
{
  return v_dot3_x(v_norm3_safe(a, v_zero()), v_norm3_safe(b, v_zero()));
}

VECTORCALL VECMATH_FINLINE vec4f v_angle_cos_unsafe(vec3f a, vec3f b)
{
  return v_dot3(v_norm3(a), v_norm3(b));
}

VECTORCALL VECMATH_FINLINE vec4f v_angle_cos_unsafe_x(vec3f a, vec3f b)
{
  return v_dot3_x(v_norm3(a), v_norm3(b));
}

VECTORCALL VECMATH_FINLINE vec4f v_angle(vec3f a, vec3f b)
{
  return v_safe_acos(v_angle_cos(a, b));
}

VECTORCALL VECMATH_FINLINE vec4f v_angle_x(vec3f a, vec3f b)
{
  return v_safe_acos_x(v_angle_cos_x(a, b));
}

VECTORCALL VECMATH_FINLINE vec4f v_angle_unsafe(vec3f a, vec3f b)
{
  return v_safe_acos(v_angle_cos_unsafe(a, b));
}

VECTORCALL VECMATH_FINLINE vec4f v_angle_unsafe_x(vec3f a, vec3f b)
{
  return v_safe_acos_x(v_angle_cos_unsafe_x(a, b));
}
