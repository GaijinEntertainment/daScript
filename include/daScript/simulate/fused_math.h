#pragma once

#include "daScript/misc/platform.h"
#include "daScript/simulate/vecmath_unfused.h"

#if defined(VECMATH_FUSED_MADD) && defined(_MSC_VER) && !defined(__clang__) && defined(_TARGET_SIMD_SSE)
    #include <immintrin.h>
#endif

namespace das {

    // include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#build-fuses
    DAS_API bool das_math_is_fused ();

    // include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#strict-unfused
#if defined(_M_IX86) || defined(__i386__)
    __forceinline float strict_mad ( float a, float b, float c ) {
        return v_extract_x(v_add_x(v_mul_x(v_set_x(a), v_set_x(b)), v_set_x(c)));
    }
#else
    __forceinline float strict_mad ( float a, float b, float c ) { return a * b + c; }
#endif
    // include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#no-contraction
    __forceinline double strict_mad ( double a, double b, double c ) { return a * b + c; }
    __forceinline vec4f strict_mad ( vec4f a, vec4f b, vec4f c ) { return v_madd_unfused(a, b, c); }
    __forceinline vec4f strict_sin ( vec4f x ) { return v_sin_unfused(x); }
    __forceinline vec4f strict_cos ( vec4f x ) { return v_cos_unfused(x); }
    __forceinline vec4f strict_tan ( vec4f x ) { return v_tan_unfused(x); }
    __forceinline vec4f strict_tanh ( vec4f x ) { return v_tanh_unfused(x); }

    // include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#build-fuses
#if !defined(VECMATH_FUSED_MADD)
    __forceinline float plain_mad ( float a, float b, float c ) { return strict_mad(a, b, c); }
    __forceinline double plain_mad ( double a, double b, double c ) { return strict_mad(a, b, c); }
#elif defined(_MSC_VER) && !defined(__clang__) && defined(_TARGET_SIMD_SSE)
    __forceinline float plain_mad ( float a, float b, float c ) {
        return v_extract_x(v_madd_x(v_set_x(a), v_set_x(b), v_set_x(c)));
    }
    __forceinline double plain_mad ( double a, double b, double c ) {
        return _mm_cvtsd_f64(_mm_fmadd_sd(_mm_set_sd(a), _mm_set_sd(b), _mm_set_sd(c)));
    }
#else
    __forceinline float plain_mad ( float a, float b, float c ) { return fmaf(a, b, c); }
    __forceinline double plain_mad ( double a, double b, double c ) { return fma(a, b, c); }
#endif
}
