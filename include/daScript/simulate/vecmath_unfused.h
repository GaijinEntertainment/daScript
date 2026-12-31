#pragma once

#include <vecmath/dag_vecMath.h>
#include <vecmath/dag_vecMath_trig.h>

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#unfused-bodies
VECTORCALL VECMATH_FINLINE vec4f v_madd_unfused(vec4f a, vec4f b, vec4f c) { return vecmath_ieee::add(vecmath_ieee::mul(a, b), c); }
VECTORCALL VECMATH_FINLINE vec4f v_nmsub_unfused(vec4f a, vec4f b, vec4f c) { return vecmath_ieee::sub(c, vecmath_ieee::mul(a, b)); }
VECTORCALL VECMATH_FINLINE vec4f v_msub_unfused(vec4f a, vec4f b, vec4f c) { return vecmath_ieee::sub(vecmath_ieee::mul(a, b), c); }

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
  y = v_madd_unfused(y, vecmath_ieee::mul(x2, x), x);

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
  vec4i nanBits = v_cmp_gti(v_andi(v_cast_vec4i(x), v_splatsi(0x7fffffff)), v_splatsi(0x7f800000));
  return v_btsel(res, x, v_cast_vec4f(nanBits));
}

#if defined(_MSC_VER) && !defined(__clang__)
#pragma float_control(precise, on, push)
#endif
// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#unfused-bodies
VECTORCALL VECMATH_FINLINE vec4f v_asin_terms_unfused(vec4f ax, vec4f outer, vec4f &rootHigh, vec4f &low)
{
  namespace op = vecmath_ieee;
  vec4f zOuter = v_nmsub_unfused(ax, V_C_HALF, V_C_HALF);
  vec4f root = v_sqrt(zOuter);
  vec4f z = v_sel(op::mul(ax, ax), zOuter, outer);

  vec4f y = v_madd_unfused(z, v_splats(_ASIN_P0), v_splats(_ASIN_P1));
  y = v_madd_unfused(y, z, v_splats(_ASIN_P2));
  y = v_madd_unfused(y, z, v_splats(_ASIN_P3));
  y = v_madd_unfused(y, z, v_splats(_ASIN_P4));
  vec4f yz = op::mul(y, z);

  rootHigh = v_and(root, v_cast_vec4f(v_splatsi(int(0xFFFFF000u))));
  vec4f rootSum = v_max(op::add(root, rootHigh), v_splats(1e-30f));
  vec4f rootLow = op::div(v_nmsub_unfused(rootHigh, rootHigh, zOuter), rootSum);
  low = v_madd_unfused(root, yz, rootLow);
  return yz;
}

VECTORCALL VECMATH_FINLINE vec4f v_acos_unfused(vec4f ang)
{
  namespace op = vecmath_ieee;
  vec4f absVal = v_and(ang, v_cast_vec4f(v_splatsi(0x7FFFFFFF)));
  vec4f outer = v_cmp_ge(absVal, V_C_HALF);
  vec4f rootHigh, low, yz = v_asin_terms_unfused(absVal, outer, rootHigh, low);

  vec4f middle = op::sub(v_splats(_ACOS_PIO2_HI), op::sub(ang, v_nmsub_unfused(ang, yz, v_splats(_ACOS_PIO2_LO))));
  vec4f above = op::add(rootHigh, low);
  vec4f below = op::sub(op::sub(v_splats(_ACOS_PIO2_HI13), rootHigh), op::sub(low, v_splats(_ACOS_PIO2_LO13)));
  vec4f half = v_sel(above, below, ang);

  vec4f res = v_sel(middle, op::add(half, half), outer);
  return v_or(res, v_cmp_gt(absVal, V_C_ONE));
}

VECTORCALL VECMATH_FINLINE vec4f v_asin_unfused(vec4f ang)
{
  namespace op = vecmath_ieee;
  vec4f absVal = v_and(ang, v_cast_vec4f(v_splatsi(0x7FFFFFFF)));
  vec4f outer = v_cmp_ge(absVal, V_C_HALF);
  vec4f rootHigh, low, yz = v_asin_terms_unfused(absVal, outer, rootHigh, low);

  vec4f half = op::sub(op::sub(v_splats(_ACOS_PIO4_HI13), rootHigh), op::sub(low, v_splats(_ACOS_PIO4_LO13)));
  vec4f res = v_sel(v_madd_unfused(absVal, yz, absVal), op::add(half, half), outer);
  return v_or(v_xor(res, v_and(ang, V_CI_SIGN_MASK)), v_cmp_gt(absVal, V_C_ONE));
}
#if defined(_MSC_VER) && !defined(__clang__)
#pragma float_control(pop)
#endif

VECTORCALL VECMATH_FINLINE vec4f v_safe_asin_unfused(vec4f ang) { return v_asin_unfused(v_clamp(ang, v_neg(V_C_ONE), V_C_ONE)); }
VECTORCALL VECMATH_FINLINE vec4f v_safe_acos_unfused(vec4f ang) { return v_acos_unfused(v_clamp(ang, v_neg(V_C_ONE), V_C_ONE)); }

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#unfused-bodies
VECTORCALL VECMATH_FINLINE vec4f v_atan_unfused(vec4f x)
{
  vec4f offs, t = v_atan_reduce_internal(v_abs(x), offs);
  vec4f z = v_mul(t, t);
  vec4f p = v_madd_unfused(z, v_splats(_ATAN_P0), v_splats(_ATAN_P1));
  p = v_madd_unfused(p, z, v_splats(_ATAN_P2));
  p = v_madd_unfused(p, z, v_splats(_ATAN_P3));
  vec4f absAtan = v_madd_unfused(p, vecmath_ieee::mul(z, t), vecmath_ieee::add(t, offs));
  return v_xor(absAtan, v_and(x, V_CI_SIGN_MASK));
}

VECTORCALL VECMATH_FINLINE vec4f v_atan_est_unfused(vec4f x)
{
  vec4f offs, t = v_atan_reduce_internal(v_abs(x), offs);
  vec4f z = v_mul(t, t);
  vec4f p = v_madd_unfused(z, v_splats(_ATAN2_EST_P0), v_splats(_ATAN2_EST_P1));
  return v_xor(v_add(v_madd_unfused(v_mul(p, z), t, t), offs), v_and(x, V_CI_SIGN_MASK));
}

VECTORCALL VECMATH_FINLINE vec4f v_atan2_unfused(vec4f y, vec4f x)
{
  vec4f ax = v_abs(x), ay = v_abs(y);
  vec4f hi = v_max(v_max(ax, v_splats(_ATAN2_MIN_HI)), ay), lo = v_min(ay, ax);
  vec4f r = v_div(lo, hi);
  vec4f reduce = v_cmp_gt(r, v_splats(_ATAN_Q1));
  vec4f t = v_sel(r, v_div(v_sub(r, V_C_ONE), v_add(r, V_C_ONE)), reduce);
  vec4f z = v_mul(t, t);
  vec4f p = v_madd_unfused(z, v_splats(_ATAN_P0), v_splats(_ATAN_P1));
  p = v_madd_unfused(p, z, v_splats(_ATAN_P2));
  p = v_madd_unfused(p, z, v_splats(_ATAN_P3));
  vec4f atanT = v_madd_unfused(p, vecmath_ieee::mul(z, t), t);
  return v_atan2_octant_internal(atanT, reduce, y, x, ax, ay);
}

VECTORCALL VECMATH_FINLINE vec4f v_atan2_est_unfused(vec4f y, vec4f x)
{
  vec4f ax = v_abs(x), ay = v_abs(y);
  vec4f hi = v_max(v_max(ax, v_splats(_ATAN2_MIN_HI)), ay), lo = v_min(ay, ax);
  vec4f reduce = v_cmp_gt(lo, v_mul(hi, v_splats(_ATAN_Q1)));
  vec4f t = v_div(v_sub(lo, v_and(hi, reduce)), v_add(hi, v_and(lo, reduce)));
  vec4f z = v_mul(t, t);
  vec4f p = v_madd_unfused(z, v_splats(_ATAN2_EST_P0), v_splats(_ATAN2_EST_P1));
  return v_atan2_octant_internal(v_madd_unfused(v_mul(p, z), t, t), reduce, y, x, ax, ay);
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
#if _TARGET_SIMD_NEON || _TARGET_SIMD_SSE
  return v_hadd4_x(a);
#else
  vec4f s = v_add(a, v_perm_yxwz(a));
  return v_add_x(s, v_splat_z(s));
#endif
}

// src/ast/ARCHITECTURE_STRICT_MATH.md#strict-lane-sums
VECTORCALL VECMATH_FINLINE vec4f v_norm3_strict(vec4f a) { return v_div(a, v_splat_x(v_sqrt_x(v_dot3_x_strict(a, a)))); }
VECTORCALL VECMATH_FINLINE vec4f v_dot4_strict(vec4f a, vec4f b) { return v_splat_x(v_hadd4_x_strict(v_mul(a, b))); }
VECTORCALL VECMATH_FINLINE vec4f v_norm4_strict(vec4f a) { return v_div(a, v_splat_x(v_sqrt_x(v_hadd4_x_strict(v_mul(a, a))))); }

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#unfused-bodies
VECTORCALL VECMATH_FINLINE vec4f v_mat44_mul_vec4_unfused(mat44f_cref m, vec4f v)
{
  vec4f tmp0 = v_mul(m.col0, v_splat_x(v));
  vec4f tmp1 = v_mul(m.col1, v_splat_y(v));
  tmp0 = v_madd_unfused(m.col2, v_splat_z(v), tmp0);
  tmp1 = v_madd_unfused(m.col3, v_splat_w(v), tmp1);
  return v_add(tmp0, tmp1);
}

VECTORCALL VECMATH_FINLINE vec4f v_mat44_mul_vec3v_unfused(mat44f_cref m, vec3f v)
{
  vec4f res = v_mul(m.col0, v_splat_x(v));
  res = v_madd_unfused(m.col1, v_splat_y(v), res);
  return v_madd_unfused(m.col2, v_splat_z(v), res);
}

VECTORCALL VECMATH_FINLINE vec4f v_mat44_mul_vec3p_unfused(mat44f_cref m, vec3f v)
{
  vec4f tmp0 = v_mul(m.col0, v_splat_x(v));
  vec4f tmp1 = v_madd_unfused(m.col1, v_splat_y(v), m.col3);
  return v_add(v_madd_unfused(m.col2, v_splat_z(v), tmp0), tmp1);
}

VECTORCALL VECMATH_FINLINE vec3f v_mat33_mul_vec3_unfused(mat33f_cref m, vec3f v)
{
  mat44f m4;
  m4.set33(m, v_zero());
  return v_mat44_mul_vec3v_unfused(m4, v);
}

VECTORCALL VECMATH_FINLINE void v_mat44_mul_unfused(mat44f &dest, mat44f_cref m1, mat44f_cref m2)
{
  vec4f col0 = v_mat44_mul_vec4_unfused(m1, m2.col0);
  vec4f col1 = v_mat44_mul_vec4_unfused(m1, m2.col1);
  vec4f col2 = v_mat44_mul_vec4_unfused(m1, m2.col2);
  vec4f col3 = v_mat44_mul_vec4_unfused(m1, m2.col3);
  dest.col0 = col0;
  dest.col1 = col1;
  dest.col2 = col2;
  dest.col3 = col3;
}

VECTORCALL VECMATH_FINLINE void v_mat44_mul43_unfused(mat44f &dest, mat44f_cref m1, mat44f_cref m2)
{
  vec4f col0 = v_mat44_mul_vec3v_unfused(m1, m2.col0);
  vec4f col1 = v_mat44_mul_vec3v_unfused(m1, m2.col1);
  vec4f col2 = v_mat44_mul_vec3v_unfused(m1, m2.col2);
  vec4f col3 = v_mat44_mul_vec3p_unfused(m1, m2.col3);
  dest.col0 = col0;
  dest.col1 = col1;
  dest.col2 = col2;
  dest.col3 = col3;
}

VECTORCALL VECMATH_FINLINE void v_mat44_orthonormal_inverse43_unfused(mat44f &dest, mat44f_cref m)
{
  mat33f m3;
  v_mat44_transpose_to_mat33(m3, m);
  dest.set33(m3);
  dest.col3 = v_neg(v_mat44_mul_vec3v_unfused(dest, m.col3));
}

VECTORCALL VECMATH_FINLINE void v_mat44_inverse_unfused(mat44f &dest, mat44f_cref m)
{
  vec4f tmp0 = v_perm_xzac(m.col0, m.col1);
  vec4f tmp1 = v_perm_xzac(m.col2, m.col3);
  vec4f tmp2 = v_perm_ywbd(m.col0, m.col1);
  vec4f tmp3 = v_perm_ywbd(m.col2, m.col3);
  vec4f row0 = v_perm_xzac(tmp0, tmp1);
  vec4f row1 = v_perm_xzac(tmp3, tmp2);
  vec4f row2 = v_perm_ywbd(tmp0, tmp1);
  vec4f row3 = v_perm_ywbd(tmp3, tmp2);

  vec4f minor0, minor1, minor2, minor3, t;

  t = v_perm_yxwz(v_mul(row2, row3));
  minor0 = v_mul(row1, t);
  minor1 = v_mul(row0, t);
  t = v_rot_2(t);
  minor0 = v_msub_unfused(row1, t, minor0);
  minor1 = v_msub_unfused(row0, t, minor1);
  minor1 = v_rot_2(minor1);

  t = v_perm_yxwz(v_mul(row1, row2));
  minor0 = v_madd_unfused(row3, t, minor0);
  minor3 = v_mul(row0, t);
  t = v_rot_2(t);
  minor0 = v_nmsub_unfused(row3, t, minor0);
  minor3 = v_msub_unfused(row0, t, minor3);
  minor3 = v_rot_2(minor3);

  t = v_perm_yxwz(v_mul(v_rot_2(row1), row3));
  row2 = v_rot_2(row2);
  minor0 = v_madd_unfused(row2, t, minor0);
  minor2 = v_mul(row0, t);
  t = v_rot_2(t);
  minor0 = v_nmsub_unfused(row2, t, minor0);
  minor2 = v_msub_unfused(row0, t, minor2);
  minor2 = v_rot_2(minor2);

  t = v_perm_yxwz(v_mul(row0, row1));
  minor2 = v_madd_unfused(row3, t, minor2);
  minor3 = v_msub_unfused(row2, t, minor3);
  t = v_rot_2(t);
  minor2 = v_msub_unfused(row3, t, minor2);
  minor3 = v_nmsub_unfused(row2, t, minor3);

  t = v_perm_yxwz(v_mul(row0, row3));
  minor1 = v_nmsub_unfused(row2, t, minor1);
  minor2 = v_madd_unfused(row1, t, minor2);
  t = v_rot_2(t);
  minor1 = v_madd_unfused(row2, t, minor1);
  minor2 = v_nmsub_unfused(row1, t, minor2);

  t = v_perm_yxwz(v_mul(row0, row2));
  minor1 = v_madd_unfused(row3, t, minor1);
  minor3 = v_nmsub_unfused(row1, t, minor3);
  t = v_rot_2(t);
  minor1 = v_nmsub_unfused(row3, t, minor1);
  minor3 = v_madd_unfused(row1, t, minor3);

  vec4f det = v_rcp_safe(v_dot4_strict(row0, minor0));
  dest.col0 = v_mul(det, minor0);
  dest.col1 = v_mul(det, minor1);
  dest.col2 = v_mul(det, minor2);
  dest.col3 = v_mul(det, minor3);
}

VECTORCALL VECMATH_FINLINE vec4f v_mat44_det_unfused(mat44f_cref m)
{
  vec4f tmp0 = v_perm_xzac(m.col0, m.col1);
  vec4f tmp1 = v_perm_xzac(m.col2, m.col3);
  vec4f tmp2 = v_perm_ywbd(m.col0, m.col1);
  vec4f tmp3 = v_perm_ywbd(m.col2, m.col3);
  vec4f t0 = v_perm_xzac(tmp0, tmp1);
  vec4f t1 = v_perm_xzac(tmp3, tmp2);
  vec4f t2 = v_perm_ywbd(tmp0, tmp1);
  vec4f t3 = v_perm_ywbd(tmp3, tmp2);

  vec4f t23 = v_perm_yxwz(v_mul(t2, t3));
  vec4f cof0 = v_mul(t1, t23);
  cof0 = v_neg(v_nmsub_unfused(t1, v_rot_2(t23), cof0));
  vec4f t12 = v_perm_yxwz(v_mul(t1, t2));
  cof0 = v_madd_unfused(t3, t12, cof0);
  cof0 = v_nmsub_unfused(t3, v_rot_2(t12), cof0);
  vec4f t1r = v_rot_2(t1);
  vec4f t2r = v_rot_2(t2);
  vec4f t1r3 = v_perm_yxwz(v_mul(t1r, t3));
  cof0 = v_madd_unfused(t2r, t1r3, cof0);
  cof0 = v_nmsub_unfused(t2r, v_rot_2(t1r3), cof0);
  return v_dot4_strict(t0, cof0);
}

// src/ast/ARCHITECTURE_STRICT_MATH.md#strict-lane-sums
VECTORCALL VECMATH_FINLINE vec4f v_mat44_det43_strict(mat44f_cref m)
{
  return v_dot3_x_strict(m.col2, v_cross3(m.col0, m.col1));
}

VECTORCALL VECMATH_FINLINE vec4f v_mat33_det_strict(mat33f_cref m)
{
  mat44f m4;
  m4.set33(m, v_zero());
  return v_mat44_det43_strict(m4);
}

VECTORCALL VECMATH_FINLINE void v_mat33_inverse_strict(mat33f &dest, mat33f_cref m)
{
  vec4f tmp2 = v_cross3(m.col0, m.col1);
  vec4f tmp0 = v_cross3(m.col1, m.col2);
  vec4f tmp1 = v_cross3(m.col2, m.col0);
  vec4f invdet = v_rcp_safe(v_splat_x(v_dot3_x_strict(tmp2, m.col2)));
  mat33f adj;
  v_mat33_transpose(adj, tmp0, tmp1, tmp2);
  dest.col0 = v_mul(adj.col0, invdet);
  dest.col1 = v_mul(adj.col1, invdet);
  dest.col2 = v_mul(adj.col2, invdet);
}

VECTORCALL VECMATH_FINLINE void v_mat44_inverse43_strict(mat44f &dest, mat44f_cref m)
{
  mat33f m3;
  m3.col0 = m.col0;
  m3.col1 = m.col1;
  m3.col2 = m.col2;
  v_mat33_inverse_strict(m3, m3);
  dest.set33(m3);
  dest.col3 = v_neg(v_mat44_mul_vec3v_unfused(dest, m.col3));
}

VECTORCALL VECMATH_FINLINE void v_mat44_make_look_at_strict(mat44f &dest, vec4f eye, vec4f at, vec4f up)
{
  dest.col2 = v_norm3_strict(v_sub(at, eye));
  dest.col0 = v_norm3_strict(v_cross3(up, dest.col2));
  dest.col1 = v_cross3(dest.col2, dest.col0);
  dest.col3 = eye;
}

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#unfused-bodies
VECTORCALL VECMATH_FINLINE vec3f v_quat_mul_vec3_unfused(quat4f q, vec3f v)
{
  vec3f t = v_cross3(q, v);
  t = v_add(t, t);
  return v_add(v, v_madd_unfused(v_splat_w(q), t, v_cross3(q, t)));
}

VECTORCALL VECMATH_FINLINE quat4f v_quat_mul_quat_unfused(quat4f q1, quat4f q2)
{
  vec4f tmp0 = v_perm_yzxw(q1);
  vec4f tmp1 = v_perm_zxyw(q2);
  vec4f tmp2 = v_perm_zxyw(q1);
  vec4f tmp3 = v_perm_yzxw(q2);
  vec4f qv = v_mul(v_splat_w(q1), q2);
  qv = v_madd_unfused(v_splat_w(q2), q1, qv);
  qv = v_madd_unfused(tmp0, tmp1, qv);
  qv = v_nmsub_unfused(tmp2, tmp3, qv);
  vec4f product = v_mul(q1, q2);
  vec4f l_wxyz = v_perm_wxyz(q1);
  vec4f r_wxyz = v_perm_wxyz(q2);
  vec4f qw = v_nmsub_unfused(l_wxyz, r_wxyz, product);
  vec4f xy = v_madd_unfused(l_wxyz, r_wxyz, product);
  qw = v_sub(qw, v_perm_zwxy(xy));
  return v_perm_xyzd(qv, qw);
}

VECTORCALL VECMATH_FINLINE quat4f v_quat_from_unit_vec_ang_unfused(vec3f v, vec4f ang)
{
  vec4f s, c;
  v_sincos_unfused(v_mul(ang, V_C_HALF), s, c);
  return v_perm_xyzd(v_mul(v, s), c);
}

VECTORCALL VECMATH_FINLINE quat4f v_quat_from_euler_unfused(vec3f angles)
{
  vec4f s, c;
  v_sincos_unfused(v_mul(angles, V_C_HALF), s, c);
  vec4f q1 = v_mul(v_mul(v_perm_xycd(v_splat_x(s), v_splat_x(c)),
                         v_perm_xaxa(v_splat_y(s), v_splat_y(c))),
                   v_splat_z(c));
  vec4f q2 = v_mul(v_mul(v_perm_xycd(v_splat_x(c), v_splat_x(s)),
                         v_perm_xaxa(v_splat_y(c), v_splat_y(s))),
                   v_splat_z(s));
  return v_perm_xycd(v_add(q1, q2), v_sub(q1, q2));
}

VECTORCALL VECMATH_FINLINE vec3f v_euler_from_quat_unfused(quat4f quat)
{
  vec4f products = v_mul(v_perm_xzxz(quat), v_perm_ywyw(quat));
  vec4f test = v_add(v_splat_x(products), v_splat_y(products));
  vec4f testSign = v_and(test, V_CI_SIGN_MASK);
  vec4f testAbs = v_xor(test, testSign);
  vec4f specialCase = v_cmp_ge(testAbs, v_splats(0.49999f));
  vec4f m1 = v_perm_xxyy(quat);
  vec4f m2 = v_perm_zwzw(quat);
  vec4f m = v_mul(m1, m2);
  vec4f s = v_rot_2(v_perm_yyww(m));
  vec4f x = v_sub(s, m);
  vec4f qSq = v_sqr(quat);
  vec4f y = v_sub(V_C_HALF, v_add(v_perm_yzxw(qSq), v_splat_z(qSq)));
  x = v_sel(x, quat, specialCase);
  y = v_sel(y, v_splat_w(quat), specialCase);
  vec4f attX = v_add(test, test);
  vec4f attY = v_cos_from_sin_x(attX);
  x = v_sel(x, attX, V_CI_MASK0100);
  y = v_sel(y, v_splat_x(attY), V_CI_MASK0100);
  vec4f angles = v_atan2_unfused(x, y);
  vec4f specialAngles = v_perm_xycd(v_or(v_perm_xaxa(v_add_x(angles, angles), V_C_HALFPI), testSign), v_zero());
  return v_sel(angles, specialAngles, specialCase);
}

VECTORCALL VECMATH_FINLINE void v_mat44_compose_unfused(mat44f &dest, vec4f pos, quat4f rot, vec4f scale)
{
  vec4f select_xyz = (vec4f)V_CI_MASK1110;
  vec4f xyzw_2 = v_add(rot, rot);
  vec4f wwww = v_splat_w(rot);
  vec4f yzxw = v_perm_yzxw(rot), yzxw_2 = v_perm_yzxw(xyzw_2);
  vec4f zxyw = v_perm_zxyw(rot), zxyw_2 = v_perm_zxyw(xyzw_2);
  vec4f tmp0 = v_mul(yzxw_2, wwww);
  vec4f tmp1 = v_nmsub_unfused(yzxw, yzxw_2, V_C_ONE);
  vec4f tmp2 = v_mul(yzxw, xyzw_2);
  tmp0 = v_madd_unfused(zxyw, xyzw_2, tmp0);
  tmp1 = v_nmsub_unfused(zxyw, zxyw_2, tmp1);
  tmp2 = v_nmsub_unfused(zxyw_2, wwww, tmp2);
  vec4f tmp3 = v_perm_ayzw(tmp0, tmp1);
  vec4f tmp4 = v_perm_ayzw(tmp1, tmp2);
  vec4f tmp5 = v_perm_ayzw(tmp2, tmp0);
  dest.col0 = v_and(v_mul(v_perm_xycw(tmp3, tmp2), v_splat_x(scale)), select_xyz);
  dest.col1 = v_and(v_mul(v_perm_xycw(tmp4, tmp0), v_splat_y(scale)), select_xyz);
  dest.col2 = v_and(v_mul(v_perm_xycw(tmp5, tmp1), v_splat_z(scale)), select_xyz);
  dest.col3 = v_perm_xyzd(pos, V_C_ONE);
}

VECTORCALL VECMATH_FINLINE vec3f v_mat44_scale43_sq_unfused(mat44f_cref tm)
{
  vec4f r0 = tm.col0, r1 = tm.col1, r2 = tm.col2, r3 = v_zero();
  v_mat44_transpose(r0, r1, r2, r3);
  return v_madd_unfused(r2, r2, v_madd_unfused(r1, r1, v_mul(r0, r0)));
}

// src/ast/ARCHITECTURE_STRICT_MATH.md#strict-lane-sums
VECTORCALL VECMATH_FINLINE quat4f v_quat_180_from_unit_strict(vec3f v0)
{
  vec4f perpXY = v_perm_xyab(v_perm_yaxx(v0, v_neg(v0)), v_zero());
  return v_norm4_strict(v_sel(perpXY, V_C_UNIT_1000, v_is_unsafe_divisor(v_splat_x(v0))));
}

VECTORCALL VECMATH_FINLINE quat4f v_quat_from_unit_arc_strict(vec3f v0, vec3f v1)
{
  vec4f cosAngleX2Plus2 = v_madd_unfused(v_dot3_x_strict(v0, v1), V_C_TWO, V_C_TWO);
  if (v_extract_x(cosAngleX2Plus2) > 1e-4f)
  {
    vec4f len = v_splat_x(v_sqrt_x(cosAngleX2Plus2));
    vec4f onePlusCos = v_splat_x(v_mul_x(cosAngleX2Plus2, V_C_HALF));
    quat4f q = v_perm_xyzd(v_cross3(v0, v1), onePlusCos);
    return v_div(q, len);
  }
  return v_quat_180_from_unit_strict(v0);
}

VECTORCALL VECMATH_FINLINE quat4f v_quat_from_mat33_strict(mat33f_cref m)
{
  mat33f n;
  v_mat33_remove_scale(n, m);
  vec4f mirrored = v_cmp_lt(v_splat_x(v_mat33_det_strict(m)), v_zero());
  n.col2 = v_sel(n.col2, v_neg(n.col2), mirrored);
  return v_norm4_strict(v_quat_from_orthonormal_mat(n.col0, n.col1, n.col2));
}

VECTORCALL VECMATH_FINLINE quat4f v_quat_from_mat43_strict(mat44f_cref m)
{
  mat33f m3;
  v_mat33_from_mat44(m3, m);
  return v_quat_from_mat33_strict(m3);
}

VECTORCALL VECMATH_FINLINE quat4f v_quat_slerp_strict(vec4f t, quat4f a, quat4f b)
{
  vec4f f = v_dot4_strict(a, b);
  vec4f absF = v_abs(f);
  if (v_test_vec_x_ge(absF, v_set_x(0.9999f)))
  {
    vec4f p = v_add(a, v_mul(v_sub(b, a), t));
    vec4f n = v_msub_unfused(v_add(a, b), t, a);
    return v_norm4_strict(v_sel(p, n, v_cmp_lt(f, v_zero())));
  }
  b = v_xor(b, v_and(f, v_msbit()));
  vec4f w = v_acos_unfused(absF);
  vec4f s = v_sin_unfused(v_mul(w, v_perm_xyab(v_merge_hw(v_sub(V_C_ONE, t), t), V_C_ONE)));
  vec4f l = v_mul(a, v_splat_x(s));
  vec4f r = v_mul(b, v_splat_y(s));
  return v_div(v_add(l, r), v_splat_z(s));
}

VECTORCALL VECMATH_FINLINE void v_mat4_decompose_strict(mat44f_cref tm, vec3f &pos, quat4f &rot, vec4f &scl)
{
  pos = tm.col3;
  mat44f m{tm.col0, tm.col1, tm.col2, {}};
  scl = v_sqrt(v_mat44_scale43_sq_unfused(m));
  if (v_test_vec_x_lt_0(v_mat44_det43_strict(m)))
    scl = v_perm_xycw(scl, v_neg(scl));
  v_mat44_apply_scale33(m, v_rcp_safe(scl));
  rot = v_norm4_strict(v_quat_from_orthonormal_mat43(m));
}
