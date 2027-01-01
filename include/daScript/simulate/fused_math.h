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
    __forceinline vec4f strict_asin ( vec4f x ) { return v_asin_unfused(x); }
    __forceinline vec4f strict_acos ( vec4f x ) { return v_acos_unfused(x); }
    __forceinline vec4f strict_safe_asin ( vec4f x ) { return v_safe_asin_unfused(x); }
    __forceinline vec4f strict_safe_acos ( vec4f x ) { return v_safe_acos_unfused(x); }
    __forceinline vec4f strict_atan ( vec4f x ) { return v_atan_unfused(x); }
    __forceinline vec4f strict_atan_est ( vec4f x ) { return v_atan_est_unfused(x); }
    __forceinline vec4f strict_atan2 ( vec4f y, vec4f x ) { return v_atan2_unfused(y, x); }
    __forceinline vec4f strict_atan2_est ( vec4f y, vec4f x ) { return v_atan2_est_unfused(y, x); }
    __forceinline float strict_fatan_est ( float x ) { return v_extract_x(v_atan_est_unfused(v_set_x(x))); }
    __forceinline float strict_fatan2_est ( float y, float x ) {
        return v_extract_x(v_atan2_est_unfused(v_set_x(y), v_set_x(x)));
    }
    __forceinline void strict_sincos ( float a, float & sv, float & cv ) {
        vec4f s, c;
        v_sincos_unfused(v_set_x(a), s, c);
        sv = v_extract_x(s);
        cv = v_extract_x(c);
    }

    // src/ast/ARCHITECTURE_STRICT_MATH.md#strict-floats
    __forceinline float strict_ftanh ( float x ) { return v_extract_x(v_tanh_unfused(v_set_x(x))); }
    __forceinline float strict_fasin ( float x ) { return v_extract_x(v_asin_unfused(v_set_x(x))); }
    __forceinline float strict_facos ( float x ) { return v_extract_x(v_acos_unfused(v_set_x(x))); }
    __forceinline float strict_fsafe_asin ( float x ) {
        return v_extract_x(v_safe_asin_unfused(v_set_x(x)));
    }
    __forceinline float strict_fsafe_acos ( float x ) {
        return v_extract_x(v_safe_acos_unfused(v_set_x(x)));
    }
    __forceinline float strict_fatan ( float x ) { return v_extract_x(v_atan_unfused(v_set_x(x))); }
    __forceinline float strict_fatan2 ( float y, float x ) {
        return v_extract_x(v_atan2_unfused(v_set_x(y), v_set_x(x)));
    }
    // src/ast/ARCHITECTURE_STRICT_MATH.md#strict-floats
    __forceinline float strict_fhypot ( float x, float y ) {
        if ( isinf(x) || isinf(y) ) return HUGE_VALF;
        double dx = x, dy = y;
        return float(sqrt(dx * dx + dy * dy));
    }
    template <float (*fn)(float, float)>
    __forceinline vec4f each_lane ( vec4f x, vec4f y ) {
        return v_make_vec4f(
            fn(v_extract_x(x), v_extract_x(y)),
            fn(v_extract_y(x), v_extract_y(y)),
            fn(v_extract_z(x), v_extract_z(y)),
            fn(v_extract_w(x), v_extract_w(y))
        );
    }
    __forceinline vec4f strict_hypot ( vec4f x, vec4f y ) { return each_lane<strict_fhypot>(x, y); }

    // src/ast/ARCHITECTURE_STRICT_MATH.md#strict-lane-sums
    __forceinline float strict_dot3 ( vec4f a, vec4f b ) { return v_extract_x(v_dot3_x_strict(a, b)); }
    __forceinline float strict_lengthSq3 ( vec4f a ) { return v_extract_x(v_dot3_x_strict(a, a)); }
    __forceinline float strict_length3 ( vec4f a ) { return v_extract_x(v_sqrt_x(v_dot3_x_strict(a, a))); }
    __forceinline float strict_invlength3 ( vec4f a ) { return v_extract_x(v_rsqrt_x(v_dot3_x_strict(a, a))); }
    __forceinline float strict_invlengthSq3 ( vec4f a ) { return v_extract_x(v_rcp_x(v_dot3_x_strict(a, a))); }
    __forceinline float strict_distanceSq3 ( vec4f a, vec4f b ) { return strict_lengthSq3(v_sub(a, b)); }
    __forceinline float strict_distance3 ( vec4f a, vec4f b ) { return strict_length3(v_sub(a, b)); }
    __forceinline float strict_invdistance3 ( vec4f a, vec4f b ) { return strict_invlength3(v_sub(a, b)); }
    __forceinline float strict_invdistanceSq3 ( vec4f a, vec4f b ) { return strict_invlengthSq3(v_sub(a, b)); }
    __forceinline float strict_hadd4 ( vec4f a ) { return v_extract_x(v_hadd4_x_strict(a)); }
    __forceinline vec4f strict_normalize3 ( vec4f a ) { return v_norm3_strict(a); }
    __forceinline vec4f strict_safe_over_length ( vec4f a, vec4f lenSq ) {
        vec4f len = v_splat_x(v_sqrt_x(lenSq));
        return v_sel(v_div(a, len), v_zero(), v_is_unsafe_positive_divisor(lenSq));
    }
    __forceinline vec4f strict_safe_normalize3 ( vec4f a ) {
        return strict_safe_over_length(a, v_splat_x(v_dot3_x_strict(a, a)));
    }
    __forceinline vec4f strict_safe_normalize4 ( vec4f a ) {
        return strict_safe_over_length(a, v_splat_x(v_dot4_x(a, a)));
    }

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
