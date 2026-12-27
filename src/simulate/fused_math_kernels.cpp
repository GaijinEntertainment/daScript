#if (defined(__x86_64__) || (defined(_M_X64) && !defined(_M_ARM64EC))) && !defined(__FMA__) \
    && !(defined(_MSC_VER) && defined(__AVX2__)) && !defined(VECMATH_NO_FMA) && !defined(_TARGET_SIMD_SCALAR)

#include <stdint.h>
#include <math.h>
#include <immintrin.h>

#if defined(_MSC_VER)
    #include <intrin.h>
    #define VECMATH_FINLINE __forceinline
#else
    #define VECMATH_FINLINE inline __attribute__((always_inline))
#endif

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#no-contraction
#if defined(__clang__)
    #pragma clang diagnostic ignored "-Wmissing-braces"
    #pragma clang fp contract(off)
    #pragma clang attribute push (__attribute__((target("avx,fma"))), apply_to = function)
#elif defined(__GNUC__)
    #pragma GCC diagnostic ignored "-Wmissing-braces"
    #pragma GCC push_options
    #pragma GCC target("avx,fma")
    #pragma GCC optimize("fp-contract=off")
#endif

#if !defined(__AVX__)
    #define __AVX__ 1
#endif
#if !defined(__FMA__)
    #define __FMA__ 1
#endif

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#second-vecmath
namespace das_fused_vecmath {

#include "vecmath/dag_vecMath.h"

#if !defined(VECMATH_FUSED_MADD)
    #error "vecmath was already included, or did not take the FMA path"
#endif

    __m128 kernel_sin ( __m128 x ) { return v_sin(x); }
    __m128 kernel_cos ( __m128 x ) { return v_cos(x); }
    __m128 kernel_tan ( __m128 x ) { return v_tan(x); }
    __m128 kernel_tanh ( __m128 x ) { return v_tanh(x); }
    void kernel_sincos ( __m128 x, __m128 & s, __m128 & c ) { v_sincos(x, s, c); }
}

#if defined(__clang__)
    #pragma clang attribute pop
#elif defined(__GNUC__)
    #pragma GCC pop_options
#endif

#endif
