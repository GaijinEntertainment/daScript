#include <stdint.h>
#include <string.h>
#include <math.h>

// include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md#strict-source-flags
#if defined(_MSC_VER) && !defined(__clang__)
    #pragma float_control(precise, on)
    #pragma fp_contract(off)
    #if defined(_M_IX86) && _M_IX86_FP < 2
        #error "build this file with /arch:SSE2"
    #endif
    #define VECMATH_FINLINE inline
#else
    #if defined(__FAST_MATH__)
        #error "build this file with -fno-fast-math -ffp-contract=off"
    #elif defined(__i386__) && !defined(__SSE2_MATH__)
        #error "build this file with -msse2 -mfpmath=sse"
    #endif
    #if defined(__clang__)
        #pragma clang fp contract(off)
        #pragma clang diagnostic ignored "-Wmissing-braces"
    #else
        #pragma GCC diagnostic ignored "-Wmissing-braces"
    #endif
    #define VECMATH_FINLINE inline __attribute__((always_inline))
#endif

#undef _TARGET_SIMD_SSE
#undef _TARGET_SIMD_NEON
#undef _TARGET_SIMD_WASM
#undef _TARGET_SIMD_SCALAR
#define _TARGET_SIMD_SCALAR 1

// include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md#strict-matrices
namespace das_strict_vecmath {

#include "vecmath/dag_vecMath.h"

    static mat33f load33 ( const float * a ) {
        mat33f m;
        v_mat33_make_from_33cu_safe(m, a);
        return m;
    }

    static mat44f load43 ( const float * a ) {
        mat44f m;
        v_mat44_make_from_43cu(m, a);
        return m;
    }

    static mat44f load44 ( const float * a ) {
        mat44f m;
        v_mat44_make_from_44cu(m, a);
        return m;
    }
}

namespace das { namespace strict {

    using namespace das_strict_vecmath;

    void mul_44_44 ( float * r, const float * a, const float * b ) {
        mat44f m;
        v_mat44_mul(m, load44(a), load44(b));
        v_mat_44cu_from_mat44(r, m);
    }

    void mul_43_43 ( float * r, const float * a, const float * b ) {
        mat44f m;
        v_mat44_mul43(m, load43(a), load43(b));
        v_mat_43cu_from_mat44(r, m);
    }

    void mul_33_33 ( float * r, const float * a, const float * b ) {
        mat33f ma = load33(a), mb = load33(b), m;
        m.col0 = v_mat33_mul_vec3(ma, mb.col0);
        m.col1 = v_mat33_mul_vec3(ma, mb.col1);
        m.col2 = v_mat33_mul_vec3(ma, mb.col2);
        v_mat_33cu_from_mat33(r, m);
    }

    void mul_44_4 ( float * r, const float * a, const float * v ) {
        v_stu(r, v_mat44_mul_vec4(load44(a), v_ldu(v)));
    }

    void mul_43_3 ( float * r, const float * a, const float * v ) {
        v_stu_p3(r, v_mat44_mul_vec3p(load43(a), v_ldu_p3_safe(v)));
    }

    void mul_33_3 ( float * r, const float * a, const float * v ) {
        v_stu_p3(r, v_mat33_mul_vec3(load33(a), v_ldu_p3_safe(v)));
    }

    void cross ( float * r, const float * a, const float * b ) {
        v_stu_p3(r, v_cross3(v_ldu_p3_safe(a), v_ldu_p3_safe(b)));
    }

    void rotate_43_3 ( float * r, const float * a, const float * v ) {
        v_stu_p3(r, v_mat44_mul_vec3v(load43(a), v_ldu_p3_safe(v)));
    }

    float determinant_44 ( const float * a ) { return v_extract_x(v_mat44_det(load44(a))); }
    float determinant_43 ( const float * a ) { return v_extract_x(v_mat44_det43(load43(a))); }
    float determinant_33 ( const float * a ) { return v_extract_x(v_mat33_det(load33(a))); }

    void inverse_44 ( float * r, const float * a ) {
        mat44f m;
        v_mat44_inverse(m, load44(a));
        v_mat_44cu_from_mat44(r, m);
    }

    template <typename INVERSE>
    static inline void inverse_43_with ( float * r, const float * a, INVERSE && inverse ) {
        mat44f m;
        inverse(m, load43(a));
        v_mat_43cu_from_mat44(r, m);
    }

    void inverse_43 ( float * r, const float * a ) {
        inverse_43_with(r, a, []( mat44f & m, const mat44f & s ) { v_mat44_inverse43(m, s); });
    }

    void orthonormal_inverse_43 ( float * r, const float * a ) {
        inverse_43_with(r, a, []( mat44f & m, const mat44f & s ) { v_mat44_orthonormal_inverse43(m, s); });
    }

    void persp_forward_44 ( float * r, float wk, float hk, float zn, float zf ) {
        mat44f m;
        v_mat44_make_persp_forward(m, wk, hk, zn, zf);
        v_mat_44cu_from_mat44(r, m);
    }

    void persp_reverse_44 ( float * r, float wk, float hk, float zn, float zf ) {
        mat44f m;
        v_mat44_make_persp_reverse(m, wk, hk, zn, zf);
        v_mat_44cu_from_mat44(r, m);
    }

    static mat44f with_affine_last_column ( mat44f m ) {
        float rows[12];
        v_mat_43cu_from_mat44(rows, m);
        return load43(rows);
    }

    void look_at_44 ( float * r, const float * eye, const float * at, const float * up ) {
        mat44f m;
        v_mat44_make_look_at(m, v_ldu_p3_safe(eye), v_ldu_p3_safe(at), v_ldu_p3_safe(up));
        v_mat_44cu_from_mat44(r, with_affine_last_column(m));
    }

    void compose_44 ( float * r, const float * pos, const float * rot, const float * scale ) {
        mat44f m;
        v_mat44_compose(m, v_ldu_p3_safe(pos), v_ldu(rot), v_ldu_p3_safe(scale));
        v_mat_44cu_from_mat44(r, m);
    }

    void decompose_44 ( const float * a, float * pos, float * rot, float * scale ) {
        vec3f p;
        quat4f q;
        vec4f s;
        v_mat4_decompose(load44(a), p, q, s);
        v_stu_p3(pos, p);
        v_stu(rot, q);
        v_stu_p3(scale, s);
    }

    void quat_from_unit_arc ( float * r, const float * v0, const float * v1 ) {
        v_stu(r, v_quat_from_unit_arc(v_ldu_p3_safe(v0), v_ldu_p3_safe(v1)));
    }

    void quat_from_unit_vec_ang ( float * r, const float * v, float ang ) {
        v_stu(r, v_quat_from_unit_vec_ang(v_ldu_p3_safe(v), v_splats(ang)));
    }

    void quat_from_euler ( float * r, float x, float y, float z ) {
        v_stu(r, v_quat_from_euler(v_make_vec4f(x, y, z, 0.f)));
    }

    void euler_from_quat ( float * r, const float * q ) {
        v_stu_p3(r, v_euler_from_quat(v_ldu(q)));
    }

    void quat_from_33 ( float * r, const float * a ) { v_stu(r, v_quat_from_mat33(load33(a))); }
    void quat_from_43 ( float * r, const float * a ) { v_stu(r, v_quat_from_mat43(load43(a))); }
    void quat_from_44 ( float * r, const float * a ) { v_stu(r, v_quat_from_mat43(load44(a))); }

    void quat_mul_quat ( float * r, const float * a, const float * b ) {
        v_stu(r, v_quat_mul_quat(v_ldu(a), v_ldu(b)));
    }

    void quat_mul_vec3 ( float * r, const float * q, const float * v ) {
        v_stu_p3(r, v_quat_mul_vec3(v_ldu(q), v_ldu_p3_safe(v)));
    }

    void quat_slerp_4 ( float * r, float t, const float * a, const float * b ) {
        v_stu(r, v_quat_slerp(v_splats(t), v_ldu(a), v_ldu(b)));
    }
}}
