#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/simulate/fused_math.h"

using namespace das;

namespace {

    const uint32_t FUSED_MAD_BITS = 0xb3bd70a4u;
}

TEST_CASE("the runtime fuses multiply-adds exactly where vecmath does in this build") {
#if defined(VECMATH_FUSED_MADD)
    CHECK(das_math_is_fused());
#else
    CHECK_FALSE(das_math_is_fused());
#endif
}

#if !defined(_TARGET_SIMD_SCALAR) && !defined(VECMATH_NO_FMA)

TEST_CASE("an aarch64 build fuses, and so does an x86-64 one with DAS_AVX2_FMA on, which targets AVX2") {
#if defined(__aarch64__) || defined(_M_ARM64)
    CHECK(das_math_is_fused());
#elif (defined(__x86_64__) || defined(_M_X64)) && DAS_TEST_AVX2_FMA
#if defined(__AVX2__)
    const bool targetsAvx2 = true;
#else
    const bool targetsAvx2 = false;
#endif
    CHECK(targetsAvx2);
    CHECK(das_math_is_fused());
#endif
}

#endif

#if !defined(__FAST_MATH__) && !defined(_M_FP_FAST)

TEST_CASE("plain mad of a float, a double and a vector rounds once where the runtime fuses, strict mad twice in every build") {
    volatile float a = 1.1f, b = 3.3f, c = -3.63f;
    const uint32_t plainBits = das_math_is_fused() ? FUSED_MAD_BITS : 0u;
    CHECK(cast<uint32_t>::to(v_set_x(plain_mad(float(a), float(b), float(c)))) == plainBits);
#if !defined(_TARGET_SIMD_SCALAR)
    CHECK(cast<uint32_t>::to(v_madd(v_splats(a), v_splats(b), v_splats(c))) == plainBits);
#endif
    CHECK(cast<uint32_t>::to(v_set_x(strict_mad(float(a), float(b), float(c)))) == 0u);
    CHECK(cast<uint32_t>::to(strict_mad(v_splats(a), v_splats(b), v_splats(c))) == 0u);

    volatile double da = 1.1, db = 3.3, dc = -3.63;
    const double plainDouble = plain_mad(double(da), double(db), double(dc));
    const double strictDouble = strict_mad(double(da), double(db), double(dc));
    CHECK((plainDouble != strictDouble) == das_math_is_fused());
}

#endif
