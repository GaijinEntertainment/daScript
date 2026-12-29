#pragma once

#include <vecmath/dag_vecMath.h>
#include <vecmath/dag_vecMath_trig.h>

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#unfused-bodies
VECTORCALL VECMATH_FINLINE vec4f v_madd_unfused(vec4f a, vec4f b, vec4f c) { return vecmath_ieee::add(vecmath_ieee::mul(a, b), c); }
VECTORCALL VECMATH_FINLINE vec4f v_nmsub_unfused(vec4f a, vec4f b, vec4f c) { return vecmath_ieee::sub(c, vecmath_ieee::mul(a, b)); }

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#unfused-bodies
VECTORCALL VECMATH_FINLINE void v_sincos_unfused(vec4f x, vec4f& s, vec4f& c)
{
  vec4f xl = v_madd_unfused(x, V_C_2_DIV_PI, v_btsel(V_C_HALF, x, v_msbit()));
  vec4i q = v_cvt_vec4i(xl);
#if _TARGET_SIMD_SSE
  vec4f qf = v_cvt_vec4f(q);
#else
  vec4f qf = v_trunc(xl);
#endif
  xl = v_nmsub_unfused(qf, v_splats(_SINCOS_DP1), x);
  xl = v_nmsub_unfused(qf, v_splats(_SINCOS_DP2), xl);
  xl = v_nmsub_unfused(qf, v_splats(_SINCOS_KC2), xl);

  vec4f xl2 = v_mul(xl, xl), xl3 = v_mul(xl2, xl);
  vec4f cx = v_madd_unfused(v_splats(_SINCOS_CC0), xl2, v_splats(_SINCOS_CC1));
  cx = v_madd_unfused(cx, xl2, v_splats(_SINCOS_CC2));
  cx = v_madd_unfused(cx, xl2, V_C_ONE);
  vec4f sx = v_madd_unfused(v_splats(_SINCOS_SC0), xl2, v_splats(_SINCOS_SC1));
  sx = v_madd_unfused(sx, xl2, v_splats(_SINCOS_SC2));
  sx = v_madd_unfused(sx, xl3, xl);

  vec4f swap = v_cast_vec4f(v_slli(q, 31));
  vec4f sinSign = v_and(v_cast_vec4f(v_slli(q, 30)), V_CI_SIGN_MASK);
  s = v_xor(v_sel(sx, cx, swap), sinSign);
  c = v_xor(v_sel(cx, sx, swap), v_xor(sinSign, swap));
}

VECTORCALL VECMATH_FINLINE vec4f v_sin_unfused(vec4f ang)
{
  vec4f s, c;
  v_sincos_unfused(ang, s, c);
  return s;
}

VECTORCALL VECMATH_FINLINE vec4f v_cos_unfused(vec4f ang)
{
  vec4f s, c;
  v_sincos_unfused(ang, s, c);
  return c;
}

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#unfused-bodies
VECTORCALL VECMATH_FINLINE vec4f v_tan_unfused(vec4f ang)
{
  vec4f x = v_abs(ang);
  vec4f signBit = v_and(ang, V_CI_SIGN_MASK);
  vec4f xl = v_mul(x, V_C_4_DIV_PI);
  vec4f cmp = v_cmp_gt(x, v_splats(_TAN_B0));

  vec4i q = v_cvt_vec4i(xl);
  q = v_addi(q, V_CI_1);
  q = v_andi(q, v_splatsi(~1));
  xl = v_cvt_vec4f(q);

  x = v_nmsub_unfused(xl, v_splats(_TAN_DP1), x);
  x = v_nmsub_unfused(xl, v_splats(_TAN_DP2), x);
  x = v_nmsub_unfused(xl, v_splats(_TAN_DP3), x);

  vec4f x2 = v_mul(x, x);

  vec4f y = v_madd_unfused(x2, v_splats(_TAN_P0), v_splats(_TAN_P1));
  y = v_madd_unfused(y, x2, v_splats(_TAN_P2));
  y = v_madd_unfused(y, x2, v_splats(_TAN_P3));
  y = v_madd_unfused(y, x2, v_splats(_TAN_P4));
  y = v_madd_unfused(y, x2, v_splats(_TAN_P5));
  y = v_mul(y, x2);
  y = v_madd_unfused(y, x, x);

  y = v_sel(x, y, cmp);

  q = v_andi(q, V_CI_2);
  q = v_cmp_eqi(q, v_zeroi());
  cmp = v_cast_vec4f(q);

  vec4f z = v_div(v_neg(V_C_ONE), y);
  y = v_sel(z, y, cmp);
  return v_xor(y, signBit);
}

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#unfused-bodies
VECTORCALL VECMATH_FINLINE vec4f v_tanh_unfused(vec4f x)
{
  namespace op = vecmath_ieee;
  vec4f ang = v_max(v_min(x, v_splats(9.f)), v_splats(-9.f));
  ang = v_add(ang, ang);
  vec4f scaled = v_madd_unfused(ang, v_splats(_TANH_LOG2E), v_splats(_TANH_ROUND));
  vec4f n = op::sub(scaled, v_splats(_TANH_ROUND));
  vec4f r = v_madd_unfused(n, v_splats(_TANH_LN2_LO), v_madd_unfused(n, v_splats(_TANH_LN2_HI), ang));
  vec4f r2 = v_mul(r, r);
  vec4f pHi = v_madd_unfused(v_splats(_TANH_E4), r, v_splats(_TANH_E3));
  vec4f pLo = v_madd_unfused(v_splats(_TANH_E2), r, v_splats(_TANH_E1));
  vec4f p = v_madd_unfused(pHi, r2, pLo);
  p = v_madd_unfused(p, r2, op::mul(v_splats(_TANH_E0), r));
  vec4f pow2 = v_cast_vec4f(v_addi(v_slli(v_cast_vec4i(scaled), 23), v_cast_vec4i(V_C_ONE)));
  vec4f t = v_madd_unfused(p, pow2, pow2);
  vec4f quotient = v_div(v_sub(t, V_C_ONE), v_add(t, V_C_ONE));

  vec4f x2 = v_mul(x, x);
  vec4f s = v_madd_unfused(v_splats(_TANH_P0), x2, v_splats(_TANH_P1));
  s = v_madd_unfused(s, x2, v_splats(_TANH_P2));
  s = v_madd_unfused(s, x2, v_splats(_TANH_P3));
  s = v_madd_unfused(s, x2, V_C_ONE);
  vec4f res = v_btsel(quotient, v_mul(x, s), v_cmp_lt(v_abs(x), v_splats(0.25f)));
  return v_btsel(x, res, v_cmp_eq(x, x));
}

// src/ast/ARCHITECTURE_STRICT_MATH.md#strict-lane-sums
VECTORCALL VECMATH_FINLINE vec4f v_dot3_x_strict(vec4f a, vec4f b)
{
#if _TARGET_SIMD_NEON
  return v_dot3_x(a, b);
#else
  return v_hadd3_x(v_mul(a, b));
#endif
}

// src/ast/ARCHITECTURE_STRICT_MATH.md#strict-lane-sums
VECTORCALL VECMATH_FINLINE vec4f v_hadd4_x_strict(vec4f a)
{
#if _TARGET_SIMD_NEON || _TARGET_SIMD_SSE >= 4
  return v_hadd4_x(a);
#else
  vec4f s = v_add(a, v_perm_yxwz(a));
  return v_add_x(s, v_splat_z(s));
#endif
}
