#if !defined(VECMATH_NO_FMA)
#error "test_vecmath_unfused.cpp must be compiled with VECMATH_NO_FMA: vecmath's own bodies are the reference"
#endif
#if defined(__FAST_MATH__) || defined(_M_FP_FAST)
#error "test_vecmath_unfused.cpp must be compiled with precise math"
#endif

#ifndef _MSC_VER
#ifndef __forceinline
#define __forceinline inline __attribute__((always_inline))
#endif
#endif

#include <daScript/simulate/vecmath_unfused.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>

static int g_failed = 0;
static int g_checked = 0;

static uint32_t bits_of(float v)
{
  uint32_t bits;
  memcpy(&bits, &v, 4);
  return bits;
}

static bool same_bits(float got, float want)
{
  g_checked++;
  if (bits_of(got) == bits_of(want)) return true;
  g_failed++;
  return false;
}

static void check_same_bits(const char *name, const float *in, vec4f got, vec4f want, const float *first = nullptr)
{
  float g[4], w[4];
  v_stu(g, got);
  v_stu(w, want);
  for (int k = 0; k < 4; k++) {
    if (same_bits(g[k], w[k]) || g_failed > 16) continue;
    if (first) printf("FAIL %s(%.9g, %.9g)", name, first[k], in[k]);
    else printf("FAIL %s(%.9g)", name, in[k]);
    printf(": unfused 0x%08x, vecmath 0x%08x\n", bits_of(g[k]), bits_of(w[k]));
  }
}

static void check_same_lanes(const char *name, const char *part, float scale, vec4f got, vec4f want)
{
  float g[4], w[4];
  v_stu(g, got);
  v_stu(w, want);
  for (int k = 0; k < 4; k++) {
    if (same_bits(g[k], w[k]) || g_failed > 16) continue;
    printf("FAIL %s%s lane %d at scale %g: unfused 0x%08x, vecmath 0x%08x\n", name, part, k, scale, bits_of(g[k]), bits_of(w[k]));
  }
}

static void check_same_columns(const char *name, float scale, mat44f_cref got, mat44f_cref want)
{
  check_same_lanes(name, " column 0", scale, got.col0, want.col0);
  check_same_lanes(name, " column 1", scale, got.col1, want.col1);
  check_same_lanes(name, " column 2", scale, got.col2, want.col2);
  check_same_lanes(name, " column 3", scale, got.col3, want.col3);
}

static float next_unit(uint32_t &seed)
{
  seed = seed * 1664525u + 1013904223u;
  return float(seed >> 8) / 8388608.0f - 1.0f;
}

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#unfused-bodies
static void check_matrices(float scale, uint32_t &seed)
{
  float in[20];
  for (float &lane : in) lane = next_unit(seed) * scale;
  mat44f m;
  m.col0 = v_ldu(in);
  m.col1 = v_ldu(in + 4);
  m.col2 = v_ldu(in + 8);
  m.col3 = v_ldu(in + 12);
  mat33f m3;
  v_mat33_from_mat44(m3, m);
  vec4f v = v_ldu(in + 16);
  check_same_lanes("mat44_mul_vec4", "", scale, v_mat44_mul_vec4_unfused(m, v), v_mat44_mul_vec4(m, v));
  check_same_lanes("mat44_mul_vec3v", "", scale, v_mat44_mul_vec3v_unfused(m, v), v_mat44_mul_vec3v(m, v));
  check_same_lanes("mat44_mul_vec3p", "", scale, v_mat44_mul_vec3p_unfused(m, v), v_mat44_mul_vec3p(m, v));
  check_same_lanes("mat33_mul_vec3", "", scale, v_mat33_mul_vec3_unfused(m3, v), v_mat33_mul_vec3(m3, v));
  check_same_lanes("mat44_det", "", scale, v_mat44_det_unfused(m), v_mat44_det(m));
  mat44f n, got, want;
  n.col0 = m.col2;
  n.col1 = m.col3;
  n.col2 = m.col0;
  n.col3 = m.col1;
  v_mat44_mul_unfused(got, m, n);
  v_mat44_mul(want, m, n);
  check_same_columns("mat44_mul", scale, got, want);
  v_mat44_mul43_unfused(got, m, n);
  v_mat44_mul43(want, m, n);
  check_same_columns("mat44_mul43", scale, got, want);
  v_mat44_orthonormal_inverse43_unfused(got, m);
  v_mat44_orthonormal_inverse43(want, m);
  check_same_columns("mat44_orthonormal_inverse43", scale, got, want);
  v_mat44_inverse_unfused(got, m);
  v_mat44_inverse(want, m);
  check_same_columns("mat44_inverse", scale, got, want);
}

static void check_inverse_trig(const float *in, const float *other)
{
  vec4f x = v_ldu(in), y = v_ldu(other);
  check_same_bits("asin", in, v_asin_unfused(x), v_asin(x));
  check_same_bits("acos", in, v_acos_unfused(x), v_acos(x));
  check_same_bits("safe_asin", in, v_safe_asin_unfused(x), v_safe_asin(x));
  check_same_bits("safe_acos", in, v_safe_acos_unfused(x), v_safe_acos(x));
  check_same_bits("atan", in, v_atan_unfused(x), v_atan(x));
  check_same_bits("atan_est", in, v_atan_est_unfused(x), v_atan_est(x));
  check_same_bits("atan2", in, v_atan2_unfused(y, x), v_atan2(y, x), other);
  check_same_bits("atan2_est", in, v_atan2_est_unfused(y, x), v_atan2_est(y, x), other);
}

int main()
{
  const float scales[] = {1e-6f, 1e-3f, 0.25f, 1.0f, 3.0f, 9.0f, 100.0f, 1e4f, 1e6f};
  uint32_t seed = 0x2545f491u;
  for (float scale : scales) {
    for (int i = 0; i < 4096; i++) {
      float in[4];
      for (int k = 0; k < 4; k++) in[k] = next_unit(seed) * scale;
      check_matrices(scale, seed);
      vec4f x = v_ldu(in), s, c, su, cu;
      v_sincos(x, s, c);
      v_sincos_unfused(x, su, cu);
      check_same_bits("sincos.s", in, su, s);
      check_same_bits("sincos.c", in, cu, c);
      check_same_bits("sin", in, v_sin_unfused(x), v_sin(x));
      check_same_bits("cos", in, v_cos_unfused(x), v_cos(x));
      check_same_bits("tan", in, v_tan_unfused(x), v_tan(x));
      check_same_bits("tanh", in, v_tanh_unfused(x), v_tanh(x));
      float other[4];
      for (int k = 0; k < 4; k++) other[k] = next_unit(seed) * scales[(i + k) % 9];
      check_inverse_trig(in, other);
    }
  }
  const float edges[4] = {0.0f, -0.0f, 1.17549435e-38f, -1.4e-45f};
  vec4f e = v_ldu(edges);
  check_same_bits("sin", edges, v_sin_unfused(e), v_sin(e));
  check_same_bits("cos", edges, v_cos_unfused(e), v_cos(e));
  check_same_bits("tan", edges, v_tan_unfused(e), v_tan(e));
  check_same_bits("tanh", edges, v_tanh_unfused(e), v_tanh(e));
  const vec4f unordered = v_cast_vec4f(v_make_vec4i(0x7fc00000, int(0xffc00000u), 0x7f800000, int(0xff800000u)));
  float unordered_in[4];
  v_stu(unordered_in, unordered);
  check_same_bits("tanh", unordered_in, v_tanh_unfused(unordered), v_tanh(unordered));
  const float inf = unordered_in[2];
  const float corners[][4] = {
    {0.0f, -0.0f, 1.0f, -1.0f},
    {0.5f, -0.5f, 0.49999997f, 0.99999994f},
    {1.00000012f, -2.0f, 0.41421357f, 2.41421366f},
    {1.17549435e-38f, -1.4e-45f, 3.40282347e+38f, -3.40282347e+38f},
    {unordered_in[0], unordered_in[1], inf, -inf},
  };
  for (const float *xs : corners) {
    for (const float *ys : corners) check_inverse_trig(xs, ys);
  }

  if (g_failed) { printf("%d of %d unfused vecmath lanes differ from vecmath built without FMA\n", g_failed, g_checked); return 1; }
  printf("all %d unfused vecmath lanes match vecmath built without FMA\n", g_checked);
  return 0;
}
