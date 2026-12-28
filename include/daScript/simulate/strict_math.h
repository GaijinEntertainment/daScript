#pragma once

#include "daScript/misc/platform.h"

// include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md#strict-math
#define DAS_STRICT_MATH_FN1(X) \
    X(sin) X(cos) X(tan) X(asin) X(acos) X(atan) X(safe_asin) X(safe_acos) \
    X(sinh) X(cosh) X(tanh) X(asinh) X(acosh) X(atanh) \
    X(exp) X(exp2) X(expm1) X(log) X(log2) X(log10) X(log1p) X(cbrt)

#define DAS_STRICT_MATH_FN2(X) \
    X(pow) X(atan2) X(hypot)

namespace das { namespace strict {

    #define DAS_STRICT_DECLARE(NAME) \
        DAS_API float NAME ( float x ); \
        DAS_API double NAME ( double x );
    DAS_STRICT_MATH_FN1(DAS_STRICT_DECLARE)
    #undef DAS_STRICT_DECLARE

    #define DAS_STRICT_DECLARE(NAME) \
        DAS_API float NAME ( float x, float y ); \
        DAS_API double NAME ( double x, double y );
    DAS_STRICT_MATH_FN2(DAS_STRICT_DECLARE)
    #undef DAS_STRICT_DECLARE

    DAS_API void sincos ( float x, float & s, float & c );
    DAS_API void sincos ( double x, double & s, double & c );

    DAS_API float mad ( float a, float b, float c );
    DAS_API double mad ( double a, double b, double c );
    DAS_API float lerp ( float a, float b, float t );
    DAS_API double lerp ( double a, double b, double t );
    DAS_API float smoothstep ( float from, float to, float x );
    DAS_API float smoothstep_lane ( float from, float to, float x );
    DAS_API float square_root ( float x );
    DAS_API float reciprocal ( float x );

    DAS_API float hadd ( const float * a, int n );
    DAS_API float hmin ( const float * a, int n );
    DAS_API float hmax ( const float * a, int n );
    DAS_API float dot ( const float * a, const float * b, int n );
    DAS_API float distance_sq ( const float * a, const float * b, int n );
    DAS_API void normalize ( float * r, const float * a, int n );
    DAS_API void fast_normalize ( float * r, const float * a, int n );
    DAS_API void cross ( float * r, const float * a, const float * b );
    DAS_API void reflect ( float * r, const float * v, const float * normal, int n );
    DAS_API void refract ( float * r, const float * v, const float * normal, float ratio, int n );

    void mul_44_44 ( float * r, const float * a, const float * b );
    void mul_43_43 ( float * r, const float * a, const float * b );
    void mul_33_33 ( float * r, const float * a, const float * b );
    void mul_44_4 ( float * r, const float * a, const float * v );
    void mul_43_3 ( float * r, const float * a, const float * v );
    void mul_33_3 ( float * r, const float * a, const float * v );
    void rotate_43_3 ( float * r, const float * a, const float * v );
    float determinant_44 ( const float * a );
    float determinant_43 ( const float * a );
    float determinant_33 ( const float * a );
    void inverse_44 ( float * r, const float * a );
    void inverse_43 ( float * r, const float * a );
    void orthonormal_inverse_43 ( float * r, const float * a );
    void persp_forward_44 ( float * r, float wk, float hk, float zn, float zf );
    void persp_reverse_44 ( float * r, float wk, float hk, float zn, float zf );
    void look_at_44 ( float * r, const float * eye, const float * at, const float * up );
    void compose_44 ( float * r, const float * pos, const float * rot, const float * scale );
    void decompose_44 ( const float * a, float * pos, float * rot, float * scale );

    void quat_from_unit_arc ( float * r, const float * v0, const float * v1 );
    void quat_from_unit_vec_ang ( float * r, const float * v, float ang );
    void quat_from_euler ( float * r, float x, float y, float z );
    void euler_from_quat ( float * r, const float * q );
    void quat_from_33 ( float * r, const float * a );
    void quat_from_43 ( float * r, const float * a );
    void quat_from_44 ( float * r, const float * a );
    void quat_mul_quat ( float * r, const float * a, const float * b );
    void quat_mul_vec3 ( float * r, const float * q, const float * v );
    void quat_slerp_4 ( float * r, float t, const float * a, const float * b );
}}
