#pragma once

#include <vecmath/dag_vecMath.h>

__forceinline void * v_extract_ptr(vec4i a) {
#if INTPTR_MAX == INT32_MAX
    return (void*)v_extract_xi(a);
#else
    return (void*)v_extract_xi64(a);
#endif

}

#if defined(_MSC_VER) && !defined(__clang__) && INTPTR_MAX == INT32_MAX//MSVC generates flawed code, for example in _builtin_binary_save, so make it out of line
DAS_API vec4i VECTORCALL v_ldu_ptr(const void * a);
#else
VECTORCALL __forceinline vec4i v_ldu_ptr(const void * a) {
#if INTPTR_MAX == INT32_MAX
    return v_seti_x((int32_t)a);
#else
    return v_ldui_half(&a);
#endif
}
#endif

template <typename ET, int N, typename OP>
__forceinline vec4i v_lanewise(vec4i a, vec4i b, OP op) {
    union {
        vec4i       v;
        ET          a[4];
    } A, B, C;
    A.v = a;
    B.v = b;
    for ( int i = 0; i != N; ++i ) C.a[i] = op(A.a[i], B.a[i]);
    return C.v;
}

__forceinline vec4i v_divi2(vec4i a, vec4i b) {
    return v_lanewise<int32_t, 2>(a, b, [](int32_t x, int32_t y) { return x / y; });
}

__forceinline vec4i v_modi2(vec4i a, vec4i b) {
    return v_lanewise<int32_t, 2>(a, b, [](int32_t x, int32_t y) { return y==-1 ? 0 : x % y; });
}

__forceinline vec4i v_divi3(vec4i a, vec4i b) {
    return v_lanewise<int32_t, 3>(a, b, [](int32_t x, int32_t y) { return x / y; });
}

__forceinline vec4i v_modi3(vec4i a, vec4i b) {
    return v_lanewise<int32_t, 3>(a, b, [](int32_t x, int32_t y) { return y==-1 ? 0 : x % y; });
}

__forceinline vec4i v_divi4(vec4i a, vec4i b) {
    return v_lanewise<int32_t, 4>(a, b, [](int32_t x, int32_t y) { return x / y; });
}

__forceinline vec4i v_modi4(vec4i a, vec4i b) {
    return v_lanewise<int32_t, 4>(a, b, [](int32_t x, int32_t y) { return y==-1 ? 0 : x % y; });
}

__forceinline vec4i v_mulu(vec4i a, vec4i b) {
    return v_lanewise<uint32_t, 4>(a, b, [](uint32_t x, uint32_t y) { return x * y; });
}

__forceinline vec4i v_divu2(vec4i a, vec4i b) {
    return v_lanewise<uint32_t, 2>(a, b, [](uint32_t x, uint32_t y) { return x / y; });
}

__forceinline vec4i v_modu2(vec4i a, vec4i b) {
    return v_lanewise<uint32_t, 2>(a, b, [](uint32_t x, uint32_t y) { return x % y; });
}

__forceinline vec4i v_divu3(vec4i a, vec4i b) {
    return v_lanewise<uint32_t, 3>(a, b, [](uint32_t x, uint32_t y) { return x / y; });
}

__forceinline vec4i v_modu3(vec4i a, vec4i b) {
    return v_lanewise<uint32_t, 3>(a, b, [](uint32_t x, uint32_t y) { return x % y; });
}

__forceinline vec4i v_divu4(vec4i a, vec4i b) {
    return v_lanewise<uint32_t, 4>(a, b, [](uint32_t x, uint32_t y) { return x / y; });
}

__forceinline vec4i v_modu4(vec4i a, vec4i b) {
    return v_lanewise<uint32_t, 4>(a, b, [](uint32_t x, uint32_t y) { return x % y; });
}
