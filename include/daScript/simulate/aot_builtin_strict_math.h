#pragma once

#include "daScript/simulate/aot.h"
#include "daScript/simulate/strict_math.h"

// include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md#strict-twins
namespace das { namespace strict {

    template <typename VT> struct lanes_of { typedef VT arg; enum { count = sizeof(VT) / sizeof(float) }; };
    template <> struct lanes_of<float2> { typedef vec4f arg; enum { count = 2 }; };
    template <> struct lanes_of<float3> { typedef vec4f arg; enum { count = 3 }; };
    template <> struct lanes_of<float4> { typedef vec4f arg; enum { count = 4 }; };

    template <typename VT>
    struct lanes {
        typedef typename lanes_of<VT>::arg arg;
        enum { count = lanes_of<VT>::count };
        float f[count < 4 ? 4 : count];
        lanes () = default;
        lanes ( const arg & a ) { static_assert(sizeof(f) == sizeof(a), "one float a lane"); memcpy(f, &a, sizeof(f)); }
        arg get () const { arg a; memcpy(&a, f, sizeof(f)); return a; }
    };

    template <typename VT, typename FN, typename ...LANES>
    inline typename lanes_of<VT>::arg map_lanes ( FN && fn, const lanes<VT> & a, const LANES & ...rest ) {
        auto r = a;
        for ( int i=0; i!=lanes<VT>::count; ++i ) r.f[i] = fn(a.f[i], rest.f[i]...);
        return r.get();
    }

    template <typename VT, float (*fn)(float)>
    typename lanes_of<VT>::arg map1 ( typename lanes_of<VT>::arg a ) {
        return map_lanes<VT>(fn, lanes<VT>(a));
    }

    template <typename VT, float (*fn)(float,float)>
    typename lanes_of<VT>::arg map2 ( typename lanes_of<VT>::arg a, typename lanes_of<VT>::arg b ) {
        return map_lanes<VT>(fn, lanes<VT>(a), lanes<VT>(b));
    }

    template <typename VT, float (*fn)(float,float,float)>
    typename lanes_of<VT>::arg map3 ( typename lanes_of<VT>::arg a, typename lanes_of<VT>::arg b, typename lanes_of<VT>::arg c ) {
        return map_lanes<VT>(fn, lanes<VT>(a), lanes<VT>(b), lanes<VT>(c));
    }

    template <typename VT>
    typename lanes_of<VT>::arg mad_scalar ( typename lanes_of<VT>::arg a, float b, typename lanes_of<VT>::arg c ) {
        return map_lanes<VT>([b]( float x, float z ) { return mad(x, b, z); }, lanes<VT>(a), lanes<VT>(c));
    }

    template <typename VT>
    typename lanes_of<VT>::arg lerp_scalar ( typename lanes_of<VT>::arg a, typename lanes_of<VT>::arg b, float t ) {
        return map_lanes<VT>([t]( float x, float y ) { return lerp(x, y, t); }, lanes<VT>(a), lanes<VT>(b));
    }

    template <typename VT, float (*fn)(const float *,int)>
    float reduce ( typename lanes_of<VT>::arg a ) { return fn(lanes<VT>(a).f, lanes<VT>::count); }

    template <typename VT, float (*fn)(const float *,const float *,int)>
    float reduce2 ( typename lanes_of<VT>::arg a, typename lanes_of<VT>::arg b ) {
        return fn(lanes<VT>(a).f, lanes<VT>(b).f, lanes<VT>::count);
    }

    inline float length_sq ( const float * a, int n ) { return dot(a, a, n); }
    inline float length ( const float * a, int n ) { return square_root(dot(a, a, n)); }
    inline float inv_length ( const float * a, int n ) { return reciprocal(length(a, n)); }
    inline float inv_length_sq ( const float * a, int n ) { return reciprocal(dot(a, a, n)); }
    inline float distance ( const float * a, const float * b, int n ) { return square_root(distance_sq(a, b, n)); }
    inline float inv_distance ( const float * a, const float * b, int n ) { return reciprocal(distance(a, b, n)); }
    inline float inv_distance_sq ( const float * a, const float * b, int n ) { return reciprocal(distance_sq(a, b, n)); }

    template <typename VT, void (*fn)(float *,const float *,int)>
    typename lanes_of<VT>::arg whole1 ( typename lanes_of<VT>::arg a ) {
        lanes<VT> r(a);
        fn(r.f, lanes<VT>(a).f, lanes<VT>::count);
        return r.get();
    }

    template <typename VT>
    vec4f vec_reflect ( vec4f v, vec4f n ) {
        lanes<VT> r(v);
        reflect(r.f, lanes<VT>(v).f, lanes<VT>(n).f, lanes<VT>::count);
        return r.get();
    }

    template <typename VT>
    vec4f vec_refract ( vec4f v, vec4f n, float ratio ) {
        lanes<VT> r(v);
        refract(r.f, lanes<VT>(v).f, lanes<VT>(n).f, ratio, lanes<VT>::count);
        return r.get();
    }

    DAS_API vec4f vec_cross ( vec4f a, vec4f b );

    DAS_API float4x4 matrix_mul ( const float4x4 & a, const float4x4 & b );
    DAS_API float3x4 matrix_mul ( const float3x4 & a, const float3x4 & b );
    DAS_API float3x3 matrix_mul ( const float3x3 & a, const float3x3 & b );
    DAS_API float4 matrix_mul ( const float4x4 & a, float4 v );
    DAS_API float3 matrix_mul ( const float3x4 & a, float3 v );
    DAS_API float3 matrix_mul ( const float3x3 & a, float3 v );
    DAS_API float3 matrix_rotate ( const float3x4 & a, float3 v );
    DAS_API float matrix_determinant ( const float4x4 & a );
    DAS_API float matrix_determinant ( const float3x4 & a );
    DAS_API float matrix_determinant ( const float3x3 & a );
    DAS_API float4x4 matrix_inverse ( const float4x4 & a );
    DAS_API float3x4 matrix_inverse ( const float3x4 & a );
    DAS_API float3x4 matrix_orthonormal_inverse ( const float3x4 & a );
    DAS_API float4x4 matrix_persp_forward ( float wk, float hk, float zn, float zf );
    DAS_API float4x4 matrix_persp_reverse ( float wk, float hk, float zn, float zf );
    DAS_API float4x4 matrix_look_at ( float3 eye, float3 at, float3 up );
    DAS_API float4x4 matrix_compose ( float3 pos, float4 rot, float3 scale );
    DAS_API void matrix_decompose ( const float4x4 & a, float3 & pos, float4 & rot, float3 & scale );

    DAS_API float4 quat_from_unit_arc ( float3 v0, float3 v1 );
    DAS_API float4 quat_from_unit_vec_ang ( float3 v, float ang );
    DAS_API float4 quat_from_euler ( float3 angles );
    DAS_API float4 quat_from_euler ( float x, float y, float z );
    DAS_API float3 euler_from_quat ( float4 q );
    DAS_API float4 quat_from_matrix ( const float3x3 & a );
    DAS_API float4 quat_from_matrix ( const float3x4 & a );
    DAS_API float4 quat_from_matrix ( const float4x4 & a );
    DAS_API float4 quat_mul ( float4 a, float4 b );
    DAS_API float3 quat_mul_vec ( float4 q, float3 v );
    DAS_API float4 quat_slerp ( float t, float4 a, float4 b );
}}
