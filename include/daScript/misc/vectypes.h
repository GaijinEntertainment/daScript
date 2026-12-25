#pragma once

#include <limits>
#include <type_traits>

#include "daScript/misc/string_writer.h"

namespace das
{
    template <typename TT>
    struct vec_extract {
        static __forceinline TT x ( vec4f t ) { return v_extract_x(t); }
        static __forceinline TT y ( vec4f t ) { return v_extract_y(t); }
        static __forceinline TT z ( vec4f t ) { return v_extract_z(t); }
        static __forceinline TT w ( vec4f t ) { return v_extract_w(t); }
    };

    template <>
    struct vec_extract<int32_t> {
        static __forceinline int32_t x ( vec4f t ) { return v_extract_xi(v_cast_vec4i(t)); }
        static __forceinline int32_t y ( vec4f t ) { return v_extract_yi(v_cast_vec4i(t)); }
        static __forceinline int32_t z ( vec4f t ) { return v_extract_zi(v_cast_vec4i(t)); }
        static __forceinline int32_t w ( vec4f t ) { return v_extract_wi(v_cast_vec4i(t)); }
    };

    template <>
    struct vec_extract<uint32_t> {
        static __forceinline uint32_t x ( vec4f t ) { return v_extract_xi(v_cast_vec4i(t)); }
        static __forceinline uint32_t y ( vec4f t ) { return v_extract_yi(v_cast_vec4i(t)); }
        static __forceinline uint32_t z ( vec4f t ) { return v_extract_zi(v_cast_vec4i(t)); }
        static __forceinline uint32_t w ( vec4f t ) { return v_extract_wi(v_cast_vec4i(t)); }
    };

    template <>
    struct vec_extract<int64_t> {
        static __forceinline int64_t x ( vec4f t ) { union { vec4f t; int64_t T[2]; } temp; temp.t = t; return temp.T[0]; }
        static __forceinline int64_t y ( vec4f t ) { union { vec4f t; int64_t T[2]; } temp; temp.t = t; return temp.T[1]; }
    };

    template <>
    struct vec_extract<uint64_t> {
        static __forceinline uint64_t x ( vec4f t ) { union { vec4f t; uint64_t T[2]; } temp; temp.t = t; return temp.T[0]; }
        static __forceinline uint64_t y ( vec4f t ) { union { vec4f t; uint64_t T[2]; } temp; temp.t = t; return temp.T[1]; }
    };

    // spelled in the element types vec2/vec3/vec4 actually hold, not in int/unsigned
    __forceinline vec4f vec_loadu_x(const float v) {return v_set_x(v);}
    __forceinline vec4f vec_loadu_x(const int32_t v) {return v_cast_vec4f(v_seti_x(v));}
    __forceinline vec4f vec_loadu_x(const uint32_t v) {return v_cast_vec4f(v_seti_x(int32_t(v)));}
    __forceinline vec4f vec_load(const float *v) {return v_ld(v);}
    __forceinline vec4f vec_load(const int32_t *v) {return v_cast_vec4f(v_ldi((const int *)v));}
    __forceinline vec4f vec_load(const uint32_t *v) {return vec_load((const int32_t *)v);}
    __forceinline vec4f vec_loadu(const float *v) {return v_ldu(v);}
    __forceinline vec4f vec_loadu(const int32_t *v) {return v_cast_vec4f(v_ldui((const int *)v));}
    __forceinline vec4f vec_loadu(const uint32_t *v) {return vec_loadu((const int32_t *)v);}
    __forceinline vec4f vec_loadu3(const float *v)
    {
#ifdef __clang__
      vec4f vv = v_zero();
      memcpy(&vv, v, sizeof(float) * 3);
      return vv;
#else
      return v_ldu_p3(v);
#endif
    }
    __forceinline vec4f vec_loadu3(const int32_t *v)
    {
#ifdef __clang__
      vec4i vv = v_zeroi();
      memcpy(&vv, v, sizeof(int32_t) * 3);
      return v_cast_vec4f(vv);
#else
      return v_cast_vec4f(v_ldui_p3((const int *)v));
#endif
    }
    __forceinline vec4f vec_loadu3(const uint32_t *v) {return vec_loadu3((const int32_t *)v);}
    __forceinline vec4f vec_loadu_half(const float *v) {return v_ldu_half(v);}
    __forceinline vec4f vec_loadu_half(const int32_t *v) {return v_cast_vec4f(v_ldui_half((const int *)v));}
    __forceinline vec4f vec_loadu_half(const uint32_t *v) {return vec_loadu_half((const int32_t *)v);}

    template <typename TT>
    struct vec2 {
        TT   x, y;
        __forceinline friend StringWriter & operator<< (StringWriter & stream, const vec2<TT> & vec) {
            stream << vec.x << DAS_PRINT_VEC_SEPARATROR << vec.y;
            return stream;
        }
        __forceinline bool operator == ( const vec2<TT> & vec ) const {
            return x==vec.x && y==vec.y;
        }
        __forceinline bool operator != ( const vec2<TT> & vec ) const {
            return x!=vec.x || y!=vec.y;
        }
        __forceinline vec2() = default;
        __forceinline vec2(const vec2 &) = default;
        __forceinline vec2 & operator = (const vec2 &) = default;
        __forceinline vec2(vec4f t) : x(vec_extract<TT>::x(t)), y(vec_extract<TT>::y(t)) {}
        __forceinline vec2(TT X, TT Y) : x(X), y(Y) {}
        __forceinline vec2(TT t) : x(t), y(t) {}
        __forceinline operator vec4f() const { return vec_loadu_half(&x); };
    };

    template <typename TT>
    struct vec3 {
        TT   x, y, z;
        __forceinline friend StringWriter & operator<< (StringWriter & stream, const vec3<TT> & vec) {
            stream << vec.x << DAS_PRINT_VEC_SEPARATROR << vec.y << DAS_PRINT_VEC_SEPARATROR << vec.z;
            return stream;
        }
        __forceinline bool operator == ( const vec3<TT> & vec ) const {
            return x==vec.x && y==vec.y && z==vec.z;
        }
        __forceinline bool operator != ( const vec3<TT> & vec ) const {
            return x!=vec.x || y!=vec.y || z!=vec.z;
        }
        __forceinline vec3() = default;
        __forceinline vec3(const vec3 &) = default;
        __forceinline vec3 & operator = (const vec3 &) = default;
        __forceinline vec3(vec4f t) : x(vec_extract<TT>::x(t)), y(vec_extract<TT>::y(t)), z(vec_extract<TT>::z(t)) {}
        __forceinline vec3(TT X, TT Y, TT Z) : x(X), y(Y), z(Z) {}
        __forceinline vec3(TT t) : x(t), y(t), z(t) {}
        __forceinline operator vec4f() const { return vec_loadu3(&x); };
    };

    template <typename TT>
    struct vec4 {
        TT  x, y, z, w;
        __forceinline friend StringWriter & operator<< (StringWriter & stream, const vec4<TT> & vec) {
            stream << vec.x << DAS_PRINT_VEC_SEPARATROR << vec.y << DAS_PRINT_VEC_SEPARATROR << vec.z << DAS_PRINT_VEC_SEPARATROR << vec.w;
            return stream;
        }
        __forceinline bool operator == ( const vec4<TT> & vec ) const {
            return x==vec.x && y==vec.y && z==vec.z && w==vec.w;
        }
        __forceinline bool operator != ( const vec4<TT> & vec ) const {
            return x!=vec.x || y!=vec.y || z!=vec.z || w!=vec.w;
        }
        __forceinline vec4() = default;
        __forceinline vec4(const vec4 &) = default;
        __forceinline vec4 & operator = (const vec4 &) = default;
        __forceinline vec4(vec4f t) : x(vec_extract<TT>::x(t)), y(vec_extract<TT>::y(t)), z(vec_extract<TT>::z(t)), w(vec_extract<TT>::w(t)) {}
        __forceinline vec4(TT X, TT Y, TT Z, TT W) : x(X), y(Y), z(Z), w(W) {}
        __forceinline vec4(TT t) : x(t), y(t), z(t), w(t) {}
        __forceinline operator vec4f() const { return vec_loadu(&x); };
    };

    typedef vec2<float> float2;
    typedef vec3<float> float3;
    typedef vec4<float> float4;

    typedef vec2<int32_t> int2;
    typedef vec3<int32_t> int3;
    typedef vec4<int32_t> int4;

    typedef vec2<uint32_t> uint2;
    typedef vec3<uint32_t> uint3;
    typedef vec4<uint32_t> uint4;

    // ===== 16/8-bit type lattice =====
    // Unlike vec2/3/4 above (32-bit lane extraction), small-element vectors are byte-packed
    // in the low bytes of the vec4f slot, so all conversions are memcpy-based — correct for
    // every element size, including the odd ones (half3 = 6B, byte3 = 3B).

    // scalar IEEE-754 binary16 carrier. NOT named `half` — that word means "low 64 bits of a
    // vec4f register" throughout the C++ internals (v_ldu_half / cast_fVec_half).
    __forceinline float das_float16_to_float ( uint16_t h ) {
        uint32_t sign = uint32_t(h & 0x8000u) << 16;
        uint32_t em = h & 0x7fffu;
        uint32_t r;
        if ( em >= (31u << 10) ) {              // inf / nan
            r = sign | 0x7f800000u | ((em & 0x3ffu) << 13);
        } else if ( em >= (1u << 10) ) {        // normal
            r = sign | ((em + ((127u - 15u) << 10)) << 13);
        } else if ( em != 0 ) {                 // subnormal -> normalized float
            uint32_t m = em;
            int e = -1;
            do { m <<= 1; e++; } while ( (m & (1u << 10)) == 0 );
            r = sign | ((uint32_t(127 - 15 - e) << 23) | ((m & 0x3ffu) << 13));
        } else {                                // +-0
            r = sign;
        }
        float f;
        memcpy(&f, &r, sizeof(f));
        return f;
    }

    __forceinline uint16_t das_float_to_float16 ( float f ) {   // round-to-nearest-even
        uint32_t x;
        memcpy(&x, &f, sizeof(x));
        uint32_t sign = (x >> 16) & 0x8000u;
        uint32_t em = x & 0x7fffffffu;
        if ( em >= 0x7f800000u ) {              // inf / nan
            uint32_t mant = (em > 0x7f800000u) ? ((em >> 13) & 0x3ffu) | 1u : 0u;
            return uint16_t(sign | (31u << 10) | mant);
        }
        if ( em >= ((127u + 16u) << 23) ) {     // overflow -> inf
            return uint16_t(sign | (31u << 10));
        }
        if ( em < ((127u - 25u) << 23) ) {      // underflow -> +-0
            return uint16_t(sign);
        }
        uint32_t base, sh;
        if ( em < ((127u - 14u) << 23) ) {      // subnormal half
            sh = 126u - (em >> 23);
            base = (em & 0x7fffffu) | 0x800000u;
        } else {                                // normal half
            sh = 13u;
            base = em - ((127u - 15u) << 23);
        }
        uint32_t rem = base & ((1u << sh) - 1u);
        base >>= sh;
        uint32_t halfway = 1u << (sh - 1u);
        if ( rem > halfway || (rem == halfway && (base & 1u)) ) base++;
        return uint16_t(sign | base);
    }

    struct float16_t {
        uint16_t bits;
        __forceinline float16_t() = default;
        __forceinline float16_t(const float16_t &) = default;
        __forceinline float16_t & operator = (const float16_t &) = default;
        __forceinline explicit float16_t(float f) : bits(das_float_to_float16(f)) {}
        __forceinline float toFloat() const { return das_float16_to_float(bits); }
        __forceinline explicit operator float() const { return toFloat(); }
        // include/daScript/simulate/ARCHITECTURE.md#half-compare
        __forceinline bool operator == ( const float16_t & v ) const { return comparable(v) && sortKey() == v.sortKey(); }
        __forceinline bool operator != ( const float16_t & v ) const { return !(*this == v); }
        __forceinline bool operator <  ( const float16_t & v ) const { return comparable(v) && sortKey() < v.sortKey(); }
        __forceinline bool operator <= ( const float16_t & v ) const { return comparable(v) && sortKey() <= v.sortKey(); }
        __forceinline bool operator >  ( const float16_t & v ) const { return v < *this; }
        __forceinline bool operator >= ( const float16_t & v ) const { return v <= *this; }
        __forceinline int32_t magnitude () const { return bits & 0x7fff; }
        __forceinline int32_t sortKey () const { return (bits & 0x8000) ? -magnitude() : magnitude(); }
        __forceinline bool isNan () const { return magnitude() > 0x7c00; }
        __forceinline bool comparable ( const float16_t & v ) const { return !isNan() && !v.isNan(); }
        __forceinline friend StringWriter & operator<< (StringWriter & stream, const float16_t & v) {
            stream << v.toFloat();
            return stream;
        }
    };
    static_assert(sizeof(float16_t) == 2, "float16_t must be 2 bytes");

    // print 8-bit lanes numerically, not as characters
    template <typename TT> struct svec_print { typedef TT type; };
    template <> struct svec_print<int8_t>  { typedef int32_t type; };
    template <> struct svec_print<uint8_t> { typedef uint32_t type; };

    template <typename TT, typename QQ>
    __forceinline TT svec_lane ( QQ value ) {
        if constexpr ( std::is_same<TT,float16_t>::value ) return TT(float(value));
        else if constexpr ( std::is_integral<QQ>::value ) return TT(value);
        else return TT(int32_t(value));
    }

    template <typename TT>
    struct svec2 {
        TT x, y;
        __forceinline friend StringWriter & operator<< (StringWriter & stream, const svec2<TT> & vec) {
            stream << typename svec_print<TT>::type(vec.x) << DAS_PRINT_VEC_SEPARATROR << typename svec_print<TT>::type(vec.y);
            return stream;
        }
        __forceinline bool operator == ( const svec2<TT> & vec ) const { return x==vec.x && y==vec.y; }
        __forceinline bool operator != ( const svec2<TT> & vec ) const { return x!=vec.x || y!=vec.y; }
        __forceinline svec2() = default;
        __forceinline svec2(const svec2 &) = default;
        __forceinline svec2 & operator = (const svec2 &) = default;
        __forceinline svec2(vec4f t) { memcpy(this, &t, sizeof(*this)); }
        __forceinline svec2(TT X, TT Y) : x(X), y(Y) {}
        __forceinline svec2(TT t) : x(t), y(t) {}
        template <typename QQ, typename = typename std::enable_if<std::is_arithmetic<QQ>::value>::type>
        __forceinline svec2(QQ X, QQ Y) : x(svec_lane<TT>(X)), y(svec_lane<TT>(Y)) {}
        template <typename QQ, typename = typename std::enable_if<std::is_arithmetic<QQ>::value>::type>
        __forceinline svec2(QQ t) : x(svec_lane<TT>(t)), y(svec_lane<TT>(t)) {}
        __forceinline operator vec4f() const { vec4f r = v_zero(); memcpy(&r, this, sizeof(*this)); return r; }
    };

    template <typename TT>
    struct svec3 {
        TT x, y, z;
        __forceinline friend StringWriter & operator<< (StringWriter & stream, const svec3<TT> & vec) {
            stream << typename svec_print<TT>::type(vec.x) << DAS_PRINT_VEC_SEPARATROR << typename svec_print<TT>::type(vec.y)
                << DAS_PRINT_VEC_SEPARATROR << typename svec_print<TT>::type(vec.z);
            return stream;
        }
        __forceinline bool operator == ( const svec3<TT> & vec ) const { return x==vec.x && y==vec.y && z==vec.z; }
        __forceinline bool operator != ( const svec3<TT> & vec ) const { return x!=vec.x || y!=vec.y || z!=vec.z; }
        __forceinline svec3() = default;
        __forceinline svec3(const svec3 &) = default;
        __forceinline svec3 & operator = (const svec3 &) = default;
        __forceinline svec3(vec4f t) { memcpy(this, &t, sizeof(*this)); }
        __forceinline svec3(TT X, TT Y, TT Z) : x(X), y(Y), z(Z) {}
        __forceinline svec3(TT t) : x(t), y(t), z(t) {}
        template <typename QQ, typename = typename std::enable_if<std::is_arithmetic<QQ>::value>::type>
        __forceinline svec3(QQ X, QQ Y, QQ Z) : x(svec_lane<TT>(X)), y(svec_lane<TT>(Y)), z(svec_lane<TT>(Z)) {}
        template <typename QQ, typename = typename std::enable_if<std::is_arithmetic<QQ>::value>::type>
        __forceinline svec3(QQ t) : x(svec_lane<TT>(t)), y(svec_lane<TT>(t)), z(svec_lane<TT>(t)) {}
        __forceinline operator vec4f() const { vec4f r = v_zero(); memcpy(&r, this, sizeof(*this)); return r; }
    };

    template <typename TT>
    struct svec4 {
        TT x, y, z, w;
        __forceinline friend StringWriter & operator<< (StringWriter & stream, const svec4<TT> & vec) {
            stream << typename svec_print<TT>::type(vec.x) << DAS_PRINT_VEC_SEPARATROR << typename svec_print<TT>::type(vec.y)
                << DAS_PRINT_VEC_SEPARATROR << typename svec_print<TT>::type(vec.z) << DAS_PRINT_VEC_SEPARATROR << typename svec_print<TT>::type(vec.w);
            return stream;
        }
        __forceinline bool operator == ( const svec4<TT> & vec ) const { return x==vec.x && y==vec.y && z==vec.z && w==vec.w; }
        __forceinline bool operator != ( const svec4<TT> & vec ) const { return x!=vec.x || y!=vec.y || z!=vec.z || w!=vec.w; }
        __forceinline svec4() = default;
        __forceinline svec4(const svec4 &) = default;
        __forceinline svec4 & operator = (const svec4 &) = default;
        __forceinline svec4(vec4f t) { memcpy(this, &t, sizeof(*this)); }
        __forceinline svec4(TT X, TT Y, TT Z, TT W) : x(X), y(Y), z(Z), w(W) {}
        __forceinline svec4(TT t) : x(t), y(t), z(t), w(t) {}
        template <typename QQ, typename = typename std::enable_if<std::is_arithmetic<QQ>::value>::type>
        __forceinline svec4(QQ X, QQ Y, QQ Z, QQ W) : x(svec_lane<TT>(X)), y(svec_lane<TT>(Y)), z(svec_lane<TT>(Z)), w(svec_lane<TT>(W)) {}
        template <typename QQ, typename = typename std::enable_if<std::is_arithmetic<QQ>::value>::type>
        __forceinline svec4(QQ t) : x(svec_lane<TT>(t)), y(svec_lane<TT>(t)), z(svec_lane<TT>(t)), w(svec_lane<TT>(t)) {}
        __forceinline operator vec4f() const { vec4f r = v_zero(); memcpy(&r, this, sizeof(*this)); return r; }
    };

    template <typename TT>
    struct svec8 {
        TT s[8];
        __forceinline friend StringWriter & operator<< (StringWriter & stream, const svec8<TT> & vec) {
            for ( int i = 0; i != 8; ++i ) {
                if ( i ) stream << DAS_PRINT_VEC_SEPARATROR;
                stream << typename svec_print<TT>::type(vec.s[i]);
            }
            return stream;
        }
        __forceinline bool operator == ( const svec8<TT> & vec ) const {
            for ( int i = 0; i != 8; ++i ) if ( !(s[i] == vec.s[i]) ) return false;
            return true;
        }
        __forceinline bool operator != ( const svec8<TT> & vec ) const { return !(*this == vec); }
        __forceinline svec8() = default;
        __forceinline svec8(const svec8 &) = default;
        __forceinline svec8 & operator = (const svec8 &) = default;
        __forceinline svec8(vec4f t) { memcpy(this, &t, sizeof(*this)); }
        __forceinline svec8(TT s0, TT s1, TT s2, TT s3, TT s4, TT s5, TT s6, TT s7) : s{s0, s1, s2, s3, s4, s5, s6, s7} {}
        __forceinline svec8(TT t) { for ( int i = 0; i != 8; ++i ) s[i] = t; }
        template <typename QQ, typename = typename std::enable_if<std::is_arithmetic<QQ>::value>::type>
        __forceinline svec8(QQ s0, QQ s1, QQ s2, QQ s3, QQ s4, QQ s5, QQ s6, QQ s7)
            : s{svec_lane<TT>(s0), svec_lane<TT>(s1), svec_lane<TT>(s2), svec_lane<TT>(s3), svec_lane<TT>(s4), svec_lane<TT>(s5), svec_lane<TT>(s6), svec_lane<TT>(s7)} {}
        template <typename QQ, typename = typename std::enable_if<std::is_arithmetic<QQ>::value>::type>
        __forceinline svec8(QQ t) { for ( int i = 0; i != 8; ++i ) s[i] = svec_lane<TT>(t); }
        __forceinline operator vec4f() const { vec4f r = v_zero(); memcpy(&r, this, sizeof(*this)); return r; }
    };

    template <typename TT>
    struct svec16 {
        TT s[16];
        __forceinline friend StringWriter & operator<< (StringWriter & stream, const svec16<TT> & vec) {
            for ( int i = 0; i != 16; ++i ) {
                if ( i ) stream << DAS_PRINT_VEC_SEPARATROR;
                stream << typename svec_print<TT>::type(vec.s[i]);
            }
            return stream;
        }
        __forceinline bool operator == ( const svec16<TT> & vec ) const {
            for ( int i = 0; i != 16; ++i ) if ( !(s[i] == vec.s[i]) ) return false;
            return true;
        }
        __forceinline bool operator != ( const svec16<TT> & vec ) const { return !(*this == vec); }
        __forceinline svec16() = default;
        __forceinline svec16(const svec16 &) = default;
        __forceinline svec16 & operator = (const svec16 &) = default;
        __forceinline svec16(vec4f t) { memcpy(this, &t, sizeof(*this)); }
        __forceinline svec16(TT s0, TT s1, TT s2, TT s3, TT s4, TT s5, TT s6, TT s7,
                             TT s8, TT s9, TT sa, TT sb, TT sc, TT sd, TT se, TT sf)
            : s{s0, s1, s2, s3, s4, s5, s6, s7, s8, s9, sa, sb, sc, sd, se, sf} {}
        __forceinline svec16(TT t) { for ( int i = 0; i != 16; ++i ) s[i] = t; }
        template <typename QQ, typename = typename std::enable_if<std::is_arithmetic<QQ>::value>::type>
        __forceinline svec16(QQ s0, QQ s1, QQ s2, QQ s3, QQ s4, QQ s5, QQ s6, QQ s7,
                             QQ s8, QQ s9, QQ sa, QQ sb, QQ sc, QQ sd, QQ se, QQ sf)
            : s{svec_lane<TT>(s0), svec_lane<TT>(s1), svec_lane<TT>(s2), svec_lane<TT>(s3), svec_lane<TT>(s4), svec_lane<TT>(s5), svec_lane<TT>(s6), svec_lane<TT>(s7),
                svec_lane<TT>(s8), svec_lane<TT>(s9), svec_lane<TT>(sa), svec_lane<TT>(sb), svec_lane<TT>(sc), svec_lane<TT>(sd), svec_lane<TT>(se), svec_lane<TT>(sf)} {}
        template <typename QQ, typename = typename std::enable_if<std::is_arithmetic<QQ>::value>::type>
        __forceinline svec16(QQ t) { for ( int i = 0; i != 16; ++i ) s[i] = svec_lane<TT>(t); }
        __forceinline operator vec4f() const { vec4f r = v_zero(); memcpy(&r, this, sizeof(*this)); return r; }
    };

    typedef svec2<float16_t> half2;
    typedef svec3<float16_t> half3;
    typedef svec4<float16_t> half4;
    typedef svec8<float16_t> half8;

    typedef svec2<int16_t> short2;
    typedef svec3<int16_t> short3;
    typedef svec4<int16_t> short4;
    typedef svec8<int16_t> short8;

    typedef svec2<uint16_t> ushort2;
    typedef svec3<uint16_t> ushort3;
    typedef svec4<uint16_t> ushort4;
    typedef svec8<uint16_t> ushort8;

    typedef svec2<int8_t> byte2;      // byte = SIGNED int8 (house naming: bare=signed)
    typedef svec3<int8_t> byte3;
    typedef svec4<int8_t> byte4;
    typedef svec8<int8_t> byte8;
    typedef svec16<int8_t> byte16;

    typedef svec2<uint8_t> ubyte2;
    typedef svec3<uint8_t> ubyte3;
    typedef svec4<uint8_t> ubyte4;
    typedef svec8<uint8_t> ubyte8;
    typedef svec16<uint8_t> ubyte16;

    static_assert(sizeof(half3) == 6 && sizeof(half8) == 16 && sizeof(byte3) == 3 && sizeof(byte16) == 16,
        "small-element vectors must be tightly packed");

    template <typename TT, int N>
    struct alignas(16) wvec {
        TT s[N];
        wvec() = default;
        explicit __forceinline wvec ( TT value ) {
            for ( int i = 0; i != N; ++i ) s[i] = value;
        }
        template <typename... Rest, typename = typename std::enable_if<sizeof...(Rest)+1==size_t(N)>::type>
        __forceinline wvec ( TT first, Rest... rest ) : s{ first, TT(rest)... } {}
        __forceinline friend StringWriter & operator<< (StringWriter & stream, const wvec<TT,N> & vec) {
            for ( int i = 0; i != N; ++i ) {
                if ( i ) stream << DAS_PRINT_VEC_SEPARATROR;
                stream << typename svec_print<TT>::type(vec.s[i]);
            }
            return stream;
        }
        __forceinline bool operator == ( const wvec<TT,N> & vec ) const {
            for ( int i = 0; i != N; ++i ) if ( !(s[i] == vec.s[i]) ) return false;
            return true;
        }
        __forceinline bool operator != ( const wvec<TT,N> & vec ) const { return !(*this == vec); }
        __forceinline TT & operator [] ( int i ) { return s[i]; }
        __forceinline const TT & operator [] ( int i ) const { return s[i]; }
    };

    typedef wvec<float, 8> vfloat8;
    typedef wvec<float, 16> vfloat16;
    typedef wvec<int32_t, 8> vint8;
    typedef wvec<int32_t, 16> vint16;
    typedef wvec<uint32_t, 8> vuint8;
    typedef wvec<uint32_t, 16> vuint16;
    typedef wvec<int8_t, 32> byte32;
    typedef wvec<int8_t, 64> byte64;
    typedef wvec<uint8_t, 32> ubyte32;
    typedef wvec<uint8_t, 64> ubyte64;
    typedef wvec<int16_t, 16> short16;
    typedef wvec<int16_t, 32> short32;
    typedef wvec<uint16_t, 16> ushort16;
    typedef wvec<uint16_t, 32> ushort32;
    typedef wvec<float16_t, 16> half16;
    typedef wvec<float16_t, 32> half32;
    static_assert(sizeof(byte32) == 32 && sizeof(byte64) == 64 && sizeof(ubyte32) == 32 && sizeof(ubyte64) == 64 && sizeof(short16) == 32 && sizeof(short32) == 64 && sizeof(ushort16) == 32 && sizeof(ushort32) == 64 && sizeof(half16) == 32 && sizeof(half32) == 64,
        "wide small-lane vectors must be tightly packed");

    static_assert(sizeof(vfloat8) == 32 && sizeof(vint8) == 32 && sizeof(vuint8) == 32
        && sizeof(vfloat16) == 64 && sizeof(vint16) == 64 && sizeof(vuint16) == 64,
        "wide vectors must be tightly packed");
    static_assert(alignof(vfloat8) == 16 && alignof(vint8) == 16 && alignof(vuint8) == 16
        && alignof(vfloat16) == 16 && alignof(vint16) == 16 && alignof(vuint16) == 16,
        "wide vectors align to the vec4f slot");

    // include/daScript/simulate/ARCHITECTURE_WIDE_EXTERNS.md#wide-externs
    template <typename WT> struct wide_lane;
    template <typename ET, int N> struct wide_lane<wvec<ET,N>> { typedef ET type; };

    template <typename WT>
    constexpr size_t wide_quarters () { return sizeof(WT) / sizeof(vec4f); }

    template <typename WT>
    __forceinline vec4f wide_quarter ( const WT & v, size_t q ) { return v_ldu((const float *)(v.s + q*4)); }

    template <typename WT>
    __forceinline void wide_set_quarter ( WT & v, size_t q, vec4f x ) { v_stu(v.s + q*4, x); }

    template <typename WTO, typename WFROM, vec4f (*fn)(vec4f)>
    __forceinline WTO wide_map1 ( WFROM a ) {
        WTO r{};
        for ( size_t q=0; q!=wide_quarters<WTO>(); ++q ) wide_set_quarter(r, q, fn(wide_quarter(a,q)));
        return r;
    }

    template <typename WTO, typename WFROM>
    __forceinline WTO wide_bits ( WFROM a ) {
        static_assert(sizeof(WTO) == sizeof(WFROM), "a bit copy keeps the size");
        WTO r;
        memcpy(&r, &a, sizeof(WTO));
        return r;
    }

    template <typename WT, typename ST>
    __forceinline WT wide_splat ( ST value ) { return WT(typename wide_lane<WT>::type(value)); }

    template <typename WT, typename... PT>
    __forceinline WT wide_join ( PT... parts ) {
        WT r;
        char * bytes = (char *) &r;
        size_t sizes[] = { sizeof(PT)... };
        const void * sources[] = { &parts... };
        size_t offset = 0;
        for ( size_t p=0; p!=sizeof...(PT); ++p ) {
            memcpy(bytes + offset, sources[p], sizes[p]);
            offset += sizes[p];
        }
        DAS_ASSERT(offset == sizeof(WT));
        return r;
    }

    __forceinline vec4f quarter_int_to_float ( vec4f a ) { return v_cvt_vec4f(v_cast_vec4i(a)); }
    __forceinline vec4f quarter_uint_to_float ( vec4f a ) { return v_cvtu_vec4f_ieee(v_cast_vec4i(a)); }
    __forceinline vec4f quarter_float_to_int ( vec4f a ) { return v_cast_vec4f(v_cvt_vec4i(a)); }
    __forceinline vec4f quarter_float_to_uint ( vec4f a ) { return v_cast_vec4f(v_cvtu_vec4i_ieee(a)); }

    // lane-wise conversions between lattice vectors and the 32-bit families (and between
    // lattice families). The names carry the template args so AOT can emit them verbatim.
    template <typename TO, typename TOE, typename FROM, typename FE>
    __forceinline TO das_sv_cvt ( FROM v ) {
        TO r;
        memset(&r, 0, sizeof(TO));
        constexpr int n = int(sizeof(FROM) / sizeof(FE));
        static_assert(n * sizeof(TOE) == sizeof(TO), "lane count mismatch");
        const FE * s = (const FE *) &v;
        TOE * d = (TOE *) &r;
        for ( int i = 0; i != n; ++i ) d[i] = TOE(s[i]);
        return r;
    }

    // typed zero for AOT emission — the interp zero ctor is SimNode_Zero (a raw vec4f),
    // but emitted C++ needs the value typed or template deduction around it breaks
    template <typename VT>
    __forceinline VT das_svec_zero () {
        VT r;
        memset(&r, 0, sizeof(r));
        return r;
    }

    // half8 <-> 2x float4 pack/unpack (the fp16 SIMD register shape)
    __forceinline half8 das_half8_pack ( float4 lo, float4 hi ) {
        half8 r;
        const float * s = &lo.x;
        for ( int i = 0; i != 4; ++i ) r.s[i] = float16_t(s[i]);
        s = &hi.x;
        for ( int i = 0; i != 4; ++i ) r.s[i + 4] = float16_t(s[i]);
        return r;
    }
    __forceinline float4 das_half8_lo ( half8 v ) {
        return float4(v.s[0].toFloat(), v.s[1].toFloat(), v.s[2].toFloat(), v.s[3].toFloat());
    }
    __forceinline float4 das_half8_hi ( half8 v ) {
        return float4(v.s[4].toFloat(), v.s[5].toFloat(), v.s[6].toFloat(), v.s[7].toFloat());
    }

    // The idot family — the lattice's first compute ops: exact integer dot products over the
    // 8-bit vectors. idot4 = per-dword-lane 4x i8 (or u8) x i8 MACs accumulated into int32
    // lanes (the sdot/udot/vpdpbusd hardware shape); idot = the full 16-lane reduce the quant
    // kernels accumulate per block. Results are ALWAYS signed; operand signedness selects the
    // overload (the OpSDot / OpSUDot split). Names carry the signedness so AOT emits verbatim.
    __forceinline int4 das_idot4_ss ( int4 acc, byte16 a, byte16 b ) {
        int32_t * r = &acc.x;
        for ( int i = 0; i != 4; ++i )
            for ( int j = 0; j != 4; ++j )
                r[i] += int32_t(a.s[i * 4 + j]) * int32_t(b.s[i * 4 + j]);
        return acc;
    }
    __forceinline int4 das_idot4_us ( int4 acc, ubyte16 a, byte16 b ) {
        int32_t * r = &acc.x;
        for ( int i = 0; i != 4; ++i )
            for ( int j = 0; j != 4; ++j )
                r[i] += int32_t(a.s[i * 4 + j]) * int32_t(b.s[i * 4 + j]);
        return acc;
    }
    __forceinline int4 das_idot4z_ss ( byte16 a, byte16 b ) {
        return das_idot4_ss(int4(0, 0, 0, 0), a, b);
    }
    __forceinline int4 das_idot4z_us ( ubyte16 a, byte16 b ) {
        return das_idot4_us(int4(0, 0, 0, 0), a, b);
    }
    __forceinline int32_t das_idot_ss ( byte16 a, byte16 b ) {
        int32_t s = 0;
        for ( int i = 0; i != 16; ++i ) s += int32_t(a.s[i]) * int32_t(b.s[i]);
        return s;
    }
    __forceinline int32_t das_idot_us ( ubyte16 a, byte16 b ) {
        int32_t s = 0;
        for ( int i = 0; i != 16; ++i ) s += int32_t(a.s[i]) * int32_t(b.s[i]);
        return s;
    }
    // byte table select (tbl1/pshufb): out[i] = lut[idx[i] & 15] — indices masked to the
    // 16-entry table so every input is total (pshufb's bit-7 zeroing never engages)
    __forceinline byte16 das_shuffle_b16 ( byte16 lut, ubyte16 idx ) {
        byte16 r;
        for ( int i = 0; i != 16; ++i ) r.s[i] = lut.s[idx.s[i] & 15];
        return r;
    }
    template <typename VT>
    __forceinline VT das_sv_zip_low ( VT a, VT b ) {
        VT r;
        for ( int i = 0; i != 8; ++i ) { r.s[2*i] = a.s[i]; r.s[2*i+1] = b.s[i]; }
        return r;
    }
    template <typename VT>
    __forceinline VT das_sv_zip_high ( VT a, VT b ) {
        VT r;
        for ( int i = 0; i != 8; ++i ) { r.s[2*i] = a.s[8+i]; r.s[2*i+1] = b.s[8+i]; }
        return r;
    }
    template <typename VT>
    __forceinline VT das_sv_unzip_even ( VT a, VT b ) {
        VT r;
        for ( int i = 0; i != 8; ++i ) { r.s[i] = a.s[2*i]; r.s[8+i] = b.s[2*i]; }
        return r;
    }
    template <typename VT>
    __forceinline VT das_sv_unzip_odd ( VT a, VT b ) {
        VT r;
        for ( int i = 0; i != 8; ++i ) { r.s[i] = a.s[2*i+1]; r.s[8+i] = b.s[2*i+1]; }
        return r;
    }
    __forceinline void das_prefetch ( const void * ) {}
    // the integer-lattice bit surface (parity with the 32-bit vector families): per-lane
    // shifts by a scalar count masked to the LANE width (the scalar &31 rule at lane size;
    // signed >> is arithmetic, unsigned logical; << wraps lanes like the C cast), and the
    // lane-agnostic bitwise & | ^. Names carry the template args so AOT emits verbatim.
    template <typename VT, typename ET>
    __forceinline VT das_sv_shr ( VT v, int32_t count ) {
        constexpr int bits = int(sizeof(ET) * 8);
        const int s = count & (bits - 1);
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        ET * d = (ET *) &v;
        for ( int i = 0; i != n; ++i ) d[i] = ET(d[i] >> s);
        return v;
    }
    template <typename VT, typename ET>
    __forceinline VT das_sv_shl ( VT v, int32_t count ) {
        constexpr int bits = int(sizeof(ET) * 8);
        const int s = count & (bits - 1);
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        ET * d = (ET *) &v;
        for ( int i = 0; i != n; ++i ) d[i] = ET(uint32_t(d[i]) << s);
        return v;
    }
    template <typename VT, typename ET>
    __forceinline VT das_sv_shrv ( VT v, VT counts ) {
        constexpr int bits = int(sizeof(ET) * 8);
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        ET * d = (ET *) &v;
        const ET * c = (const ET *) &counts;
        for ( int i = 0; i != n; ++i ) d[i] = ET(d[i] >> (int(c[i]) & (bits - 1)));
        return v;
    }
    template <typename VT, typename ET>
    __forceinline VT das_sv_avg ( VT a, VT b ) {
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        ET * d = (ET *) &a;
        const ET * c = (const ET *) &b;
        for ( int i = 0; i != n; ++i ) d[i] = ET((uint32_t(d[i]) + uint32_t(c[i]) + 1u) >> 1);
        return a;
    }
    template <typename VT, typename ET>
    __forceinline VT das_sv_sub_sat ( VT a, VT b ) {
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        ET * d = (ET *) &a;
        const ET * c = (const ET *) &b;
        for ( int i = 0; i != n; ++i ) d[i] = d[i] > c[i] ? ET(d[i] - c[i]) : ET(0);
        return a;
    }
    template <typename VT, typename ET>
    __forceinline VT das_sv_shlv ( VT v, VT counts ) {
        constexpr int bits = int(sizeof(ET) * 8);
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        typedef typename std::make_unsigned<ET>::type UT;
        ET * d = (ET *) &v;
        const ET * c = (const ET *) &counts;
        for ( int i = 0; i != n; ++i ) d[i] = ET(UT(d[i]) << (int(c[i]) & (bits - 1)));
        return v;
    }
    template <typename VT, typename ET>
    __forceinline void das_sv_set_shr ( VT & v, int32_t count ) { v = das_sv_shr<VT,ET>(v, count); }
    template <typename VT, typename ET>
    __forceinline void das_sv_set_shl ( VT & v, int32_t count ) { v = das_sv_shl<VT,ET>(v, count); }
    template <typename VT>
    __forceinline VT das_sv_and ( VT a, VT b ) {
        uint8_t * pa = (uint8_t *) &a;
        const uint8_t * pb = (const uint8_t *) &b;
        for ( int i = 0; i != int(sizeof(VT)); ++i ) pa[i] &= pb[i];
        return a;
    }
    template <typename VT>
    __forceinline VT das_sv_or ( VT a, VT b ) {
        uint8_t * pa = (uint8_t *) &a;
        const uint8_t * pb = (const uint8_t *) &b;
        for ( int i = 0; i != int(sizeof(VT)); ++i ) pa[i] |= pb[i];
        return a;
    }
    template <typename VT>
    __forceinline VT das_sv_xor ( VT a, VT b ) {
        uint8_t * pa = (uint8_t *) &a;
        const uint8_t * pb = (const uint8_t *) &b;
        for ( int i = 0; i != int(sizeof(VT)); ++i ) pa[i] ^= pb[i];
        return a;
    }
    template <typename VT>
    __forceinline void das_sv_set_and ( VT & a, VT b ) { a = das_sv_and(a, b); }
    template <typename VT>
    __forceinline void das_sv_set_or ( VT & a, VT b ) { a = das_sv_or(a, b); }
    template <typename VT>
    __forceinline void das_sv_set_xor ( VT & a, VT b ) { a = das_sv_xor(a, b); }

    template <typename VT, typename ET>
    __forceinline VT das_sv_add ( VT a, VT b ) {
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        ET * pa = (ET *) &a;
        const ET * pb = (const ET *) &b;
        for ( int i = 0; i != n; ++i ) pa[i] = ET(uint32_t(pa[i]) + uint32_t(pb[i]));
        return a;
    }
    template <typename VT, typename ET>
    __forceinline VT das_sv_sub ( VT a, VT b ) {
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        ET * pa = (ET *) &a;
        const ET * pb = (const ET *) &b;
        for ( int i = 0; i != n; ++i ) pa[i] = ET(uint32_t(pa[i]) - uint32_t(pb[i]));
        return a;
    }
    template <typename VT, typename ET>
    __forceinline VT das_sv_mul ( VT a, VT b ) {
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        ET * pa = (ET *) &a;
        const ET * pb = (const ET *) &b;
        for ( int i = 0; i != n; ++i ) pa[i] = ET(uint32_t(pa[i]) * uint32_t(pb[i]));
        return a;
    }
    template <typename VT, typename ET>
    __forceinline VT das_sv_neg ( VT a ) {
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        ET * pa = (ET *) &a;
        for ( int i = 0; i != n; ++i ) pa[i] = ET(0u - uint32_t(pa[i]));
        return a;
    }
    template <typename VT, typename ET>
    __forceinline VT das_sv_abs ( VT a ) {
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        ET * pa = (ET *) &a;
        for ( int i = 0; i != n; ++i ) pa[i] = pa[i] < 0 ? ET(0u - uint32_t(pa[i])) : pa[i];
        return a;
    }
    template <typename VT, typename ET>
    __forceinline void das_sv_set_add ( VT & a, VT b ) { a = das_sv_add<VT,ET>(a, b); }
    template <typename VT, typename ET>
    __forceinline void das_sv_set_sub ( VT & a, VT b ) { a = das_sv_sub<VT,ET>(a, b); }
    template <typename VT, typename ET>
    __forceinline void das_sv_set_mul ( VT & a, VT b ) { a = das_sv_mul<VT,ET>(a, b); }

    __forceinline int4 das_idot2 ( int4 acc, short8 a, short8 b ) {
        int32_t * r = &acc.x;
        for ( int i = 0; i != 4; ++i ) {
            const uint32_t lo = uint32_t(int32_t(a.s[i * 2]) * int32_t(b.s[i * 2]));
            const uint32_t hi = uint32_t(int32_t(a.s[i * 2 + 1]) * int32_t(b.s[i * 2 + 1]));
            r[i] = int32_t(uint32_t(r[i]) + lo + hi);
        }
        return acc;
    }
    __forceinline int4 das_idot2z ( short8 a, short8 b ) {
        return das_idot2(int4(0, 0, 0, 0), a, b);
    }

    template <typename RT, typename AT, typename BT>
    __forceinline RT das_widot4 ( RT acc, AT a, BT b ) {
        constexpr int n = int(sizeof(RT) / sizeof(int32_t));
        for ( int i = 0; i != n; ++i ) {
            uint32_t s = uint32_t(acc.s[i]);
            for ( int j = 0; j != 4; ++j ) s += uint32_t(int32_t(a.s[i * 4 + j]) * int32_t(b.s[i * 4 + j]));
            acc.s[i] = int32_t(s);
        }
        return acc;
    }
    template <typename RT, typename AT, typename BT>
    __forceinline RT das_widot4z ( AT a, BT b ) {
        RT zero;
        memset(&zero, 0, sizeof(RT));
        return das_widot4<RT,AT,BT>(zero, a, b);
    }
    template <typename RT, typename VT>
    __forceinline RT das_widot2 ( RT acc, VT a, VT b ) {
        constexpr int n = int(sizeof(RT) / sizeof(int32_t));
        for ( int i = 0; i != n; ++i ) {
            const uint32_t lo = uint32_t(int32_t(a.s[i * 2]) * int32_t(b.s[i * 2]));
            const uint32_t hi = uint32_t(int32_t(a.s[i * 2 + 1]) * int32_t(b.s[i * 2 + 1]));
            acc.s[i] = int32_t(uint32_t(acc.s[i]) + lo + hi);
        }
        return acc;
    }
    template <typename RT, typename VT>
    __forceinline RT das_widot2z ( VT a, VT b ) {
        RT zero;
        memset(&zero, 0, sizeof(RT));
        return das_widot2<RT,VT>(zero, a, b);
    }
    template <typename MT, typename MET, typename VT, typename ET, int OP>
    __forceinline MT das_vcmp ( VT a, VT b ) {
        MT r;
        memset(&r, 0, sizeof(MT));
        constexpr int n = int(sizeof(VT) / sizeof(ET));
        static_assert(n * sizeof(MET) == sizeof(MT), "lane count mismatch");
        const ET * pa = (const ET *) &a;
        const ET * pb = (const ET *) &b;
        MET * pr = (MET *) &r;
        for ( int i = 0; i != n; ++i ) {
            const ET x = pa[i];
            const ET y = pb[i];
            const bool t = OP==0 ? x==y : OP==1 ? x!=y : OP==2 ? x<y : OP==3 ? x<=y : OP==4 ? x>y : x>=y;
            pr[i] = MET(t ? -1 : 0);
        }
        return r;
    }
    template <typename MT, typename VT>
    __forceinline VT das_vselect ( MT mask, VT a, VT b ) {
        static_assert(sizeof(MT) == sizeof(VT), "a mask has its vector's size");
        const uint8_t * pm = (const uint8_t *) &mask;
        const uint8_t * pb = (const uint8_t *) &b;
        uint8_t * pa = (uint8_t *) &a;
        for ( int i = 0; i != int(sizeof(VT)); ++i ) pa[i] = uint8_t((pm[i] & pa[i]) | (~pm[i] & pb[i]));
        return a;
    }

    template <typename LT, typename IT>
    __forceinline LT das_wshuffle ( LT lut, IT idx ) {
        LT r;
        for ( int i = 0; i != int(sizeof(LT)); ++i ) r.s[i] = lut.s[(i & ~15) + (idx.s[i] & 15)];
        return r;
    }

    template <typename TO, typename TOE, typename FROM, typename FE>
    __forceinline TO das_sv_cvt_sat ( FROM v ) {
        TO r;
        memset(&r, 0, sizeof(TO));
        constexpr int n = int(sizeof(FROM) / sizeof(FE));
        static_assert(n * sizeof(TOE) == sizeof(TO), "lane count mismatch");
        constexpr int64_t lo = int64_t(std::numeric_limits<TOE>::min());
        constexpr int64_t hi = int64_t(std::numeric_limits<TOE>::max());
        const FE * s = (const FE *) &v;
        TOE * d = (TOE *) &r;
        for ( int i = 0; i != n; ++i ) {
            int64_t x = int64_t(s[i]);
            d[i] = TOE(x < lo ? lo : (x > hi ? hi : x));
        }
        return r;
    }
}

