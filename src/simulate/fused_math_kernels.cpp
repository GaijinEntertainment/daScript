#if defined(VECMATH_NO_FMA) || defined(_TARGET_SIMD_SCALAR)
#elif (defined(__x86_64__) || (defined(_M_X64) && !defined(_M_ARM64EC))) && !defined(__FMA__) \
    && !(defined(_MSC_VER) && defined(__AVX2__))
    #define DAS_SECOND_VECMATH_FUSES 1
#elif !defined(__wasm_simd128__) && (defined(__ARM_NEON) || defined(__ARM_NEON__) || defined(__FMA__) \
    || (defined(_MSC_VER) && !defined(__clang__) && defined(__AVX2__)))
    #define DAS_SECOND_VECMATH_FUSES 0
#endif

#if defined(DAS_SECOND_VECMATH_FUSES)

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#no-contraction
#if defined(__clang__)
    #pragma clang diagnostic ignored "-Wmissing-braces"
    #pragma clang fp contract(off)
#elif defined(__GNUC__)
    #pragma GCC diagnostic ignored "-Wmissing-braces"
    #pragma GCC optimize("fp-contract=off")
#elif defined(_MSC_VER)
    #pragma fp_contract(off)
#endif

#include <stdint.h>
#include <math.h>
#if defined(__ARM_NEON) || defined(__ARM_NEON__)
    #include <arm_neon.h>
#else
    #include <immintrin.h>
#endif

#if defined(_MSC_VER)
    #include <intrin.h>
    #define VECMATH_FINLINE __forceinline
#else
    #define VECMATH_FINLINE inline __attribute__((always_inline))
#endif

#if DAS_SECOND_VECMATH_FUSES
    #if defined(__clang__)
        #pragma clang attribute push (__attribute__((target("avx,fma"))), apply_to = function)
    #elif defined(__GNUC__)
        #pragma GCC push_options
        #pragma GCC target("avx,fma")
    #endif
    #if !defined(__AVX__)
        #define __AVX__ 1
    #endif
    #if !defined(__FMA__)
        #define __FMA__ 1
    #endif
#else
    #define VECMATH_NO_FMA 1
#endif

// include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#second-vecmath
namespace das_second_vecmath {

#include "vecmath/dag_vecMath.h"

#if defined(VECMATH_FUSED_MADD) != DAS_SECOND_VECMATH_FUSES
    #error "vecmath was already included, or took the FMA path of the build"
#endif

    vec4f kernel_sin ( vec4f x ) { return v_sin(x); }
    vec4f kernel_cos ( vec4f x ) { return v_cos(x); }
    vec4f kernel_tan ( vec4f x ) { return v_tan(x); }
    vec4f kernel_tanh ( vec4f x ) { return v_tanh(x); }
    void kernel_sincos ( vec4f x, vec4f & s, vec4f & c ) { v_sincos(x, s, c); }
}

#if DAS_SECOND_VECMATH_FUSES
    #if defined(__clang__)
        #pragma clang attribute pop
    #elif defined(__GNUC__)
        #pragma GCC pop_options
    #endif
#endif

#endif
