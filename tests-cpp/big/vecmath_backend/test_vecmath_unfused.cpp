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

static void check_same_bits(const char *name, const float *in, vec4f got, vec4f want)
{
  float g[4], w[4];
  v_stu(g, got);
  v_stu(w, want);
  for (int k = 0; k < 4; k++) {
    uint32_t gb, wb;
    memcpy(&gb, &g[k], 4);
    memcpy(&wb, &w[k], 4);
    if (gb != wb) {
      if (g_failed < 16) printf("FAIL %s(%.9g): unfused 0x%08x, vecmath 0x%08x\n", name, in[k], gb, wb);
      g_failed++;
    }
  }
}

int main()
{
  const float scales[] = {1e-6f, 1e-3f, 0.25f, 1.0f, 3.0f, 9.0f, 100.0f, 1e4f, 1e6f};
  uint32_t seed = 0x2545f491u;
  int total = 0;
  for (float scale : scales) {
    for (int i = 0; i < 4096; i++) {
      float in[4];
      for (int k = 0; k < 4; k++) {
        seed = seed * 1664525u + 1013904223u;
        in[k] = (float(seed >> 8) / 8388608.0f - 1.0f) * scale;
      }
      vec4f x = v_ldu(in), s, c, su, cu;
      v_sincos(x, s, c);
      v_sincos_unfused(x, su, cu);
      check_same_bits("sincos.s", in, su, s);
      check_same_bits("sincos.c", in, cu, c);
      check_same_bits("sin", in, v_sin_unfused(x), v_sin(x));
      check_same_bits("cos", in, v_cos_unfused(x), v_cos(x));
      check_same_bits("tan", in, v_tan_unfused(x), v_tan(x));
      check_same_bits("tanh", in, v_tanh_unfused(x), v_tanh(x));
      total += 24;
    }
  }
  const float edges[4] = {0.0f, -0.0f, 1.17549435e-38f, -1.4e-45f};
  vec4f e = v_ldu(edges);
  check_same_bits("sin", edges, v_sin_unfused(e), v_sin(e));
  check_same_bits("cos", edges, v_cos_unfused(e), v_cos(e));
  check_same_bits("tan", edges, v_tan_unfused(e), v_tan(e));
  check_same_bits("tanh", edges, v_tanh_unfused(e), v_tanh(e));
  total += 16;

  if (g_failed) { printf("%d of %d unfused vecmath lanes differ from vecmath built without FMA\n", g_failed, total); return 1; }
  printf("all %d unfused vecmath lanes match vecmath built without FMA\n", total);
  return 0;
}
