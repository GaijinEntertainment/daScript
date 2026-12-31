#if !defined(__FAST_MATH__) && !defined(_M_FP_FAST)
#error "test_vecmath_fast_math.cpp must be compiled with -ffast-math / /fp:fast"
#endif
#if !defined(VECMATH_NO_FMA)
#error "test_vecmath_fast_math.cpp must be compiled with VECMATH_NO_FMA: a fused step hides the fault"
#endif

#ifndef _MSC_VER
#ifndef __forceinline
#define __forceinline inline __attribute__((always_inline))
#endif
#endif

#include <vecmath/dag_vecMath.h>
#include <vecmath/dag_vecMath_trig.h>
#include <daScript/simulate/vecmath_unfused.h>
#include <stdio.h>
#include <math.h>

static int g_failed = 0;

static void check_near(const char *name, const float *got, float x, float y, float z, float w, float tol)
{
  const float want[4] = {x, y, z, w};
  for (int k = 0; k < 4; k++)
    if (!(fabsf(got[k] - want[k]) <= tol)) {
      printf("FAIL %s lane %d: got %.9g want %.9g\n", name, k, got[k], want[k]);
      g_failed++;
    }
}

int main()
{
  volatile float unknown_one = 1.0f;
  const float one = unknown_one;

  float in[4] = {0.25f * one, 0.5f * one, 1.0f * one, 3.0f * one}, out[4];
  v_stu(out, v_tanh(v_ldu(in)));
  check_near("tanh", out, 0.244918662f, 0.462117157f, 0.761594156f, 0.995054754f, 4e-7f);
  v_stu(out, v_tanh_unfused(v_ldu(in)));
  check_near("tanh_unfused", out, 0.244918662f, 0.462117157f, 0.761594156f, 0.995054754f, 4e-7f);

  float neg[4] = {-0.3f * one, -0.75f * one, -2.0f * one, -20.0f * one};
  v_stu(out, v_tanh(v_ldu(neg)));
  check_near("tanh_neg", out, -0.291312623f, -0.635148952f, -0.964027580f, -1.0f, 4e-7f);

  float far_x[4] = {100.0f * one, 1000.0f * one, -5000.0f * one, 10000.0f * one};
  v_stu(out, v_sin(v_ldu(far_x)));
  check_near("sin", out, -0.506365641f, 0.826879541f, 0.987966439f, -0.305614389f, 4e-7f);
  v_stu(out, v_cos(v_ldu(far_x)));
  check_near("cos", out, 0.862318872f, 0.562379076f, 0.154668406f, -0.952155368f, 4e-7f);
  v_stu(out, v_tan(v_ldu(far_x)));
  check_near("tan", out, -0.587213915f, 1.470324156f, 6.387642203f, 0.320971135f, 8e-6f);
  v_stu(out, v_sin_unfused(v_ldu(far_x)));
  check_near("sin_unfused", out, -0.506365641f, 0.826879541f, 0.987966439f, -0.305614389f, 4e-7f);
  v_stu(out, v_cos_unfused(v_ldu(far_x)));
  check_near("cos_unfused", out, 0.862318872f, 0.562379076f, 0.154668406f, -0.952155368f, 4e-7f);
  v_stu(out, v_tan_unfused(v_ldu(far_x)));
  check_near("tan_unfused", out, -0.587213915f, 1.470324156f, 6.387642203f, 0.320971135f, 8e-6f);

  float unit[4] = {0.25f * one, 0.5f * one, 0.75f * one, 0.96875f * one};
  v_stu(out, v_asin_unfused(v_ldu(unit)));
  check_near("asin_unfused", out, 0.252680255f, 0.523598776f, 0.848062079f, 1.32014066f, 4e-7f);
  v_stu(out, v_acos_unfused(v_ldu(unit)));
  check_near("acos_unfused", out, 1.31811607f, 1.04719755f, 0.722734248f, 0.250655662f, 4e-7f);
  float slope[4] = {0.3f * one, 1.0f * one, 5.0f * one, -40.0f * one};
  v_stu(out, v_atan_unfused(v_ldu(slope)));
  check_near("atan_unfused", out, 0.291456794f, 0.785398163f, 1.37340077f, -1.54580153f, 4e-7f);
  float rise[4] = {1.0f * one, -2.0f * one, 0.5f * one, -3.0f * one};
  float run[4] = {3.0f * one, 1.0f * one, -4.0f * one, -0.25f * one};
  v_stu(out, v_atan2_unfused(v_ldu(rise), v_ldu(run)));
  check_near("atan2_unfused", out, 0.321750554f, -1.10714872f, 3.01723766f, -1.65393756f, 6e-7f);

  if (g_failed) { printf("%d fast-math vecmath checks FAILED\n", g_failed); return 1; }
  printf("all fast-math vecmath checks passed\n");
  return 0;
}
