#pragma once

#include "daScript/misc/platform.h"

#if defined(DAS_ARCH_X64) && defined(_TARGET_SIMD_SSE) && !defined(VECMATH_FUSED_MADD) && !defined(VECMATH_NO_FMA)
    #define DAS_FUSED_BY_CPU 1
#else
    #define DAS_FUSED_BY_CPU 0
#endif

#if DAS_FUSED_BY_CPU || defined(VECMATH_FUSED_MADD)
    #define DAS_SECOND_VECMATH 1
#else
    #define DAS_SECOND_VECMATH 0
#endif

#if DAS_SECOND_VECMATH && defined(_MSC_VER) && !defined(__clang__) && defined(_TARGET_SIMD_SSE)
    #define DAS_FUSED_MSVC 1
    #include <immintrin.h>
#else
    #define DAS_FUSED_MSVC 0
#endif

namespace das {

    DAS_API bool das_cpu_supports ( const char * feature );

    struct MathKernels {
        vec4f (*sin) ( vec4f x );
        vec4f (*cos) ( vec4f x );
        vec4f (*tan) ( vec4f x );
        vec4f (*tanh) ( vec4f x );
        void (*sincos) ( vec4f x, vec4f & s, vec4f & c );
    };

#if DAS_SECOND_VECMATH
    // include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#second-vecmath
    DAS_API extern const MathKernels g_secondVecmath;
#endif
    // include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#fused-by-cpu
    DAS_API extern const MathKernels * const g_fusedMath;
    DAS_API bool das_math_is_fused ();

    // include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#strict-unfused
#if defined(_M_IX86) || defined(__i386__)
    __forceinline float strict_mad ( float a, float b, float c ) {
        return v_extract_x(v_add_x(v_mul_x(v_set_x(a), v_set_x(b)), v_set_x(c)));
    }
#else
    __forceinline float strict_mad ( float a, float b, float c ) { return a * b + c; }
#endif
    __forceinline double strict_mad ( double a, double b, double c ) { return a * b + c; }
    __forceinline vec4f strict_mad ( vec4f a, vec4f b, vec4f c ) { return v_add(v_mul(a, b), c); }

#if DAS_FUSED_MSVC
    __forceinline float fused_mad_x ( float a, float b, float c ) {
        return _mm_cvtss_f32(_mm_fmadd_ss(_mm_set_ss(a), _mm_set_ss(b), _mm_set_ss(c)));
    }
    __forceinline double fused_mad_x ( double a, double b, double c ) {
        return _mm_cvtsd_f64(_mm_fmadd_sd(_mm_set_sd(a), _mm_set_sd(b), _mm_set_sd(c)));
    }
#endif

#if DAS_FUSED_BY_CPU
#if DAS_FUSED_MSVC
    __forceinline vec4f fused_mad ( vec4f a, vec4f b, vec4f c ) { return _mm_fmadd_ps(a, b, c); }
#else
    __forceinline float fused_mad_x ( float a, float b, float c ) {
        __asm__ ( "vfmadd213ss {%2, %1, %0|%0, %1, %2}" : "+x"(a) : "x"(b), "xm"(c) );
        return a;
    }
    __forceinline double fused_mad_x ( double a, double b, double c ) {
        __asm__ ( "vfmadd213sd {%2, %1, %0|%0, %1, %2}" : "+x"(a) : "x"(b), "xm"(c) );
        return a;
    }
    __forceinline vec4f fused_mad ( vec4f a, vec4f b, vec4f c ) {
        __asm__ ( "vfmadd213ps {%2, %1, %0|%0, %1, %2}" : "+x"(a) : "x"(b), "xm"(c) );
        return a;
    }
#endif
    __forceinline float math_mad ( float a, float b, float c ) { return g_fusedMath ? fused_mad_x(a, b, c) : strict_mad(a, b, c); }
    __forceinline double math_mad ( double a, double b, double c ) { return g_fusedMath ? fused_mad_x(a, b, c) : strict_mad(a, b, c); }
    __forceinline vec4f math_mad ( vec4f a, vec4f b, vec4f c ) { return g_fusedMath ? fused_mad(a, b, c) : v_madd(a, b, c); }
    __forceinline vec4f math_sin ( vec4f x ) { return g_fusedMath ? g_fusedMath->sin(x) : v_sin(x); }
    __forceinline vec4f math_cos ( vec4f x ) { return g_fusedMath ? g_fusedMath->cos(x) : v_cos(x); }
    __forceinline vec4f math_tan ( vec4f x ) { return g_fusedMath ? g_fusedMath->tan(x) : v_tan(x); }
    __forceinline vec4f math_tanh ( vec4f x ) { return g_fusedMath ? g_fusedMath->tanh(x) : v_tanh(x); }
    __forceinline void math_sincos ( vec4f x, vec4f & s, vec4f & c ) {
        if ( g_fusedMath ) g_fusedMath->sincos(x, s, c); else v_sincos(x, s, c);
    }
#else
#if DAS_FUSED_MSVC
    __forceinline float math_mad ( float a, float b, float c ) { return fused_mad_x(a, b, c); }
    __forceinline double math_mad ( double a, double b, double c ) { return fused_mad_x(a, b, c); }
#elif defined(VECMATH_FUSED_MADD)
    __forceinline float math_mad ( float a, float b, float c ) { return fmaf(a, b, c); }
    __forceinline double math_mad ( double a, double b, double c ) { return fma(a, b, c); }
#else
    __forceinline float math_mad ( float a, float b, float c ) { return strict_mad(a, b, c); }
    __forceinline double math_mad ( double a, double b, double c ) { return strict_mad(a, b, c); }
#endif
    __forceinline vec4f math_mad ( vec4f a, vec4f b, vec4f c ) { return v_madd(a, b, c); }
    __forceinline vec4f math_sin ( vec4f x ) { return v_sin(x); }
    __forceinline vec4f math_cos ( vec4f x ) { return v_cos(x); }
    __forceinline vec4f math_tan ( vec4f x ) { return v_tan(x); }
    __forceinline vec4f math_tanh ( vec4f x ) { return v_tanh(x); }
    __forceinline void math_sincos ( vec4f x, vec4f & s, vec4f & c ) { v_sincos(x, s, c); }
#endif

#if defined(VECMATH_FUSED_MADD)
    __forceinline vec4f strict_sin ( vec4f x ) { return g_secondVecmath.sin(x); }
    __forceinline vec4f strict_cos ( vec4f x ) { return g_secondVecmath.cos(x); }
    __forceinline vec4f strict_tan ( vec4f x ) { return g_secondVecmath.tan(x); }
    __forceinline vec4f strict_tanh ( vec4f x ) { return g_secondVecmath.tanh(x); }
#else
    __forceinline vec4f strict_sin ( vec4f x ) { return v_sin(x); }
    __forceinline vec4f strict_cos ( vec4f x ) { return v_cos(x); }
    __forceinline vec4f strict_tan ( vec4f x ) { return v_tan(x); }
    __forceinline vec4f strict_tanh ( vec4f x ) { return v_tanh(x); }
#endif
}
