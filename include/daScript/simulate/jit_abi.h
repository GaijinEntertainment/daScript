#pragma once

#include "daScript/simulate/simulate.h"

#ifndef DAS_SHOULD_USE_STUBS
#ifdef DAS_AOT_COMPILER
#define DAS_SHOULD_USE_STUBS 1
#else
#define DAS_SHOULD_USE_STUBS 0
#endif
#endif

namespace das {

template <> struct WrapType<float2> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<float3> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<float4> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<int2> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<int3> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<int4> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<uint2> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<uint3> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<uint4> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<range> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<urange> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<range64> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct WrapType<urange64> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };

// include/daScript/simulate/ARCHITECTURE_WIDE_EXTERNS.md#wide-externs
template <typename ET, int N>
struct WrapType<wvec<ET,N>> { enum { value = true }; typedef const wvec<ET,N> * type; typedef const wvec<ET,N> * rettype; };

template <typename ET, int N>
struct WideArgByPointer : wvec<ET,N> {
    WideArgByPointer ( const wvec<ET,N> * value ) : wvec<ET,N>(*value) {}
};

template <typename ET, int N>
struct WrapArgType<wvec<ET,N>> { typedef WideArgByPointer<ET,N> type; };

template <> struct WrapType<Func> { enum { value = true }; typedef void * type; typedef void * rettype; };
template <> struct WrapType<Lambda> { enum { value = true }; typedef void * type; typedef void * rettype; };

template <typename T>
struct WrapType<smart_ptr_raw<T>> { enum { value = true }; typedef smart_ptr_jit * type; typedef smart_ptr_jit * rettype; };

template <typename T>
struct WrapType<smart_ptr<T>> { enum { value = true }; typedef smart_ptr_jit * type; typedef smart_ptr_jit * rettype; };

// Resolve WrapType transitively: if WrapType<T>::type is itself wrapped, follow the chain.
// e.g. Quat -> Point4 -> vec4f resolves to vec4f.
template <typename T, bool = WrapType<typename WrapType<T>::type>::value>
struct ResolvedWrapType : WrapType<T> {};

template <typename T>
struct ResolvedWrapType<T, true> {
    using inner = typename WrapType<T>::type;
    enum { value = true };
    typedef typename WrapType<inner>::type type;
    typedef typename WrapType<inner>::rettype rettype;
};

// modules/dasLLVM/ARCHITECTURE_WIDE_VECTORS.md#small-lane-externs
template <typename TT> struct ResolvedWrapType<svec2<TT>, false> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <typename TT> struct ResolvedWrapType<svec3<TT>, false> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <typename TT> struct ResolvedWrapType<svec4<TT>, false> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <typename TT> struct ResolvedWrapType<svec8<TT>, false> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <typename TT> struct ResolvedWrapType<svec16<TT>, false> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };
template <> struct ResolvedWrapType<float16_t, false> { enum { value = true }; typedef vec4f type; typedef vec4f rettype; };

struct HalfInSlot : float16_t {
    HalfInSlot ( vec4f slot ) : float16_t(cast<float16_t>::to(slot)) {}
    operator vec4f () const { return cast<float16_t>::from(*this); }
};

template <> struct WrapArgType<float16_t> { typedef HalfInSlot type; };
template <> struct WrapRetType<float16_t> { typedef HalfInSlot type; };

template <typename T>
using JitSideT = ResolvedWrapType<
    conditional_t<JitConstRefByValue<T>::value,
        remove_cv_t<remove_reference_t<T>>,
        T>
    >;

template <typename T>
using JitSideT_t = typename JitSideT<T>::type;

template <typename... Ts> struct AnyVectorType;
template <> struct AnyVectorType<> { enum { value = false }; };
template <typename T> struct AnyVectorType<T> { enum { value = JitSideT<T>::value }; };
template <typename Head, typename... Tail> struct AnyVectorType<Head, Tail...>
    { enum { value = JitSideT<Head>::value || AnyVectorType<Tail...>::value }; };

template <typename TT> struct NeedVectorWrap;
template <typename Ret, typename ... Args> struct NeedVectorWrap< Ret(*)(Args...) > {
    enum {
        result = JitSideT<Ret>::value,
        arguments = AnyVectorType<Args...>::value,
        value = result || arguments,
        wideResult = das_is_wide<Ret>::value
    };
};

#ifndef DAS_JIT_LINK_NAMES
#define DAS_JIT_LINK_NAMES 1
#endif

DAS_API bool is_linkable_symbol ( const char * name );
inline const char * linkable_or_null ( const char * name ) { return name && is_linkable_symbol(name) ? name : nullptr; }

// The symbol name the linker sees for F, or nullptr where it is not known.
// The asm operand prints the symbol exactly as the assembler gets it, so a
// build can call F by name instead of through a startup-filled address slot.
template <auto F>
const char * linker_name_of () {
#if DAS_JIT_LINK_NAMES && defined(__clang__) && defined(__ELF__) && defined(__x86_64__)
    const char * name;
    asm(".pushsection .rodata.str1.1,\"aMS\",@progbits,1\n0:\t.asciz \"%c1\"\n\t.popsection\n\tlea 0b(%%rip), %0"
        : "=r"(name) : "s"(F));
    return name;
#elif DAS_JIT_LINK_NAMES && defined(_MSC_VER) && !defined(__clang__) && defined(_M_X64)
    // not tested: the decorated name is "??$linker_name_of@$1" F "@das@@YAPEBDXZ", and a
    // template argument list has its own back-reference table, so F's part is its symbol
    static const string name = [] {
        const string full = __FUNCDNAME__, head = "??$linker_name_of@$1", tail = "@das@@YAPEBDXZ";
        if ( full.size() <= head.size() + tail.size() || full.compare(0, head.size(), head) != 0
                || full.compare(full.size() - tail.size(), tail.size(), tail) != 0 ) return string();
        return full.substr(head.size(), full.size() - head.size() - tail.size());
    }();
    return name.empty() ? nullptr : name.c_str();
#else
    return nullptr;
#endif
}

// a JIT-callable function: its address for a call through a slot, its symbol for a call by name
struct JitTarget { void * address = nullptr; const char * linkName = nullptr; };

template <auto F>
JitTarget jit_target () {
    return { (void *) F, linker_name_of<F>() };
}

template <typename RetT>
RetT jit_stubbed_call () {
    void * volatile no_fn = nullptr;
    return reinterpret_cast<RetT (*)()>(no_fn)();
}

// llvm ir -> c++
template <int CMRES, int wrap, typename FuncT, FuncT fn> struct ImplWrapCall;

template <typename FuncT, FuncT fn>     // no cmres, no wrap
struct ImplWrapCall<false,false,FuncT,fn> {
    static void * get_builtin_address() { return (void *) fn; }
    static const char * get_builtin_link_name() { return linker_name_of<fn>(); }
};

#if defined(_MSC_VER)
#pragma warning(push)
#pragma warning(disable:4191)
#endif

template <int wrap, typename RetT, typename ...Args, RetT(*fn)(Args...)>    // cmres
struct ImplWrapCall<true,wrap,RetT(*)(Args...),fn> {                                // when cmres, we always wrap
    // sanity check
    static_assert(((!JitConstRefByValue<Args>::value || (is_lvalue_reference_v<Args> && is_const_v<remove_reference_t<Args>>)) && ...),
            "JitConstRefByValue can be implemented only for const T&!");
    static void static_call (remove_cv_t<RetT> * result, JitSideT_t<Args>... args ) {
        new (result) RetT (fn(static_cast<typename WrapArgType<Args>::type>(args)...));
    };
    static void * get_builtin_address() { return (void *) &static_call; }
    static const char * get_builtin_link_name() { return linker_name_of<&static_call>(); }
};

// a result wrapper derived from the result only adds conversions, so it views the result;
// any other wrapper (a class to its integer handle) is a value conversion
template <typename RetT, typename WrapT, bool view = is_class<RetT>::value && is_base_of<RetT, WrapT>::value>
struct WrapRetValue {
    static_assert(sizeof(WrapT) == sizeof(RetT), "a result wrapper must not add state");
    static const WrapT & to ( const RetT & res ) { return static_cast<const WrapT &>(res); }
};
template <typename RetT, typename WrapT>
struct WrapRetValue<RetT, WrapT, false> {
    static WrapT to ( const RetT & res ) { return static_cast<WrapT>(res); }
};
// no wrapper: the temporary goes on as is, its conversion to the jit side can be non-const (smart_ptr)
template <typename RetT>
struct WrapRetValue<RetT, RetT, true> {
    static RetT && to ( RetT && res ) { return static_cast<RetT &&>(res); }
};

template <typename RetT, typename ...Args, RetT(*fn)(Args...)>
struct ImplWrapCall<false,true,RetT(*)(Args...),fn> {   // no cmres, wrap
    DAS_SUPPRESS_UB
    static typename ResolvedWrapType<RetT>::rettype static_call (JitSideT_t<Args>... args ) {
        // fn is called with its own signature: a class and its wrapper can pass in different registers
        if constexpr ( is_void<RetT>::value ) {
            fn(static_cast<typename WrapArgType<Args>::type>(args)...);
        } else {
            return static_cast<typename ResolvedWrapType<RetT>::rettype>(
                WrapRetValue<RetT, typename WrapRetType<RetT>::type>::to(fn(static_cast<typename WrapArgType<Args>::type>(args)...)));
        }
    };
    static void * get_builtin_address() { return (void *) &static_call; }
    static const char * get_builtin_link_name() { return linker_name_of<&static_call>(); }
};

// c++ -> llvm ir
template <typename RetT, typename ...Args>
struct CallJitFn {   // no cmres, wrap
    static RetT static_call (const JitFn &fn, Args... args ) { // Explicitly cast arguments
        typedef typename ResolvedWrapType<RetT>::type (* FuncType)(typename ResolvedWrapType<Args>::rettype...);
        auto fnPtr = reinterpret_cast<FuncType>(fn.jitFn);
        return static_cast<typename WrapArgType<RetT>::type>(fnPtr(static_cast<typename WrapRetType<Args>::type>(args)...));
    }
};

#if defined(_MSC_VER)
#pragma warning(pop)
#endif

namespace detail {
    template <typename Fn, Fn fn>
    using TableWrap = ImplWrapCall<false, NeedVectorWrap<decltype(fn)>::value, Fn, fn>;
}

#define JIT_TABLE_FUNCTION_EX(TAB_FUN,GETTER) \
    switch ( baseType ) { \
        case Type::tBool:           return detail::TableWrap<decltype(TAB_FUN<bool>), TAB_FUN<bool>>::GETTER(); \
        case Type::tInt8:           return detail::TableWrap<decltype(TAB_FUN<int8_t>), TAB_FUN<int8_t>>::GETTER(); \
        case Type::tUInt8:          return detail::TableWrap<decltype(TAB_FUN<uint8_t>), TAB_FUN<uint8_t>>::GETTER(); \
        case Type::tInt16:          return detail::TableWrap<decltype(TAB_FUN<int16_t>), TAB_FUN<int16_t>>::GETTER(); \
        case Type::tUInt16:         return detail::TableWrap<decltype(TAB_FUN<uint16_t>), TAB_FUN<uint16_t>>::GETTER(); \
        case Type::tInt64:          return detail::TableWrap<decltype(TAB_FUN<int64_t>), TAB_FUN<int64_t>>::GETTER(); \
        case Type::tUInt64:         return detail::TableWrap<decltype(TAB_FUN<uint64_t>), TAB_FUN<uint64_t>>::GETTER(); \
        case Type::tEnumeration:    return detail::TableWrap<decltype(TAB_FUN<int32_t>), TAB_FUN<int32_t>>::GETTER(); \
        case Type::tEnumeration8:   return detail::TableWrap<decltype(TAB_FUN<int8_t>), TAB_FUN<int8_t>>::GETTER(); \
        case Type::tEnumeration16:  return detail::TableWrap<decltype(TAB_FUN<int16_t>), TAB_FUN<int16_t>>::GETTER(); \
        case Type::tEnumeration64:  return detail::TableWrap<decltype(TAB_FUN<int64_t>), TAB_FUN<int64_t>>::GETTER(); \
        case Type::tInt:            return detail::TableWrap<decltype(TAB_FUN<int32_t>), TAB_FUN<int32_t>>::GETTER(); \
        case Type::tInt2:           return detail::TableWrap<decltype(TAB_FUN<int2>), TAB_FUN<int2>>::GETTER(); \
        case Type::tInt3:           return detail::TableWrap<decltype(TAB_FUN<int3>), TAB_FUN<int3>>::GETTER(); \
        case Type::tInt4:           return detail::TableWrap<decltype(TAB_FUN<int4>), TAB_FUN<int4>>::GETTER(); \
        case Type::tUInt:           return detail::TableWrap<decltype(TAB_FUN<uint32_t>), TAB_FUN<uint32_t>>::GETTER(); \
        case Type::tBitfield:       return detail::TableWrap<decltype(TAB_FUN<uint32_t>), TAB_FUN<uint32_t>>::GETTER(); \
        case Type::tBitfield8:      return detail::TableWrap<decltype(TAB_FUN<uint8_t>), TAB_FUN<uint8_t>>::GETTER(); \
        case Type::tBitfield16:     return detail::TableWrap<decltype(TAB_FUN<uint16_t>), TAB_FUN<uint16_t>>::GETTER(); \
        case Type::tBitfield64:     return detail::TableWrap<decltype(TAB_FUN<uint64_t>), TAB_FUN<uint64_t>>::GETTER(); \
        case Type::tUInt2:          return detail::TableWrap<decltype(TAB_FUN<uint2>), TAB_FUN<uint2>>::GETTER(); \
        case Type::tUInt3:          return detail::TableWrap<decltype(TAB_FUN<uint3>), TAB_FUN<uint3>>::GETTER(); \
        case Type::tUInt4:          return detail::TableWrap<decltype(TAB_FUN<uint4>), TAB_FUN<uint4>>::GETTER(); \
        case Type::tFloat:          return detail::TableWrap<decltype(TAB_FUN<float>), TAB_FUN<float>>::GETTER(); \
        case Type::tFloat2:         return detail::TableWrap<decltype(TAB_FUN<float2>), TAB_FUN<float2>>::GETTER(); \
        case Type::tFloat3:         return detail::TableWrap<decltype(TAB_FUN<float3>), TAB_FUN<float3>>::GETTER(); \
        case Type::tFloat4:         return detail::TableWrap<decltype(TAB_FUN<float4>), TAB_FUN<float4>>::GETTER(); \
        case Type::tRange:          return detail::TableWrap<decltype(TAB_FUN<range>), TAB_FUN<range>>::GETTER(); \
        case Type::tURange:         return detail::TableWrap<decltype(TAB_FUN<urange>), TAB_FUN<urange>>::GETTER(); \
        case Type::tRange64:        return detail::TableWrap<decltype(TAB_FUN<range64>), TAB_FUN<range64>>::GETTER(); \
        case Type::tURange64:       return detail::TableWrap<decltype(TAB_FUN<urange64>), TAB_FUN<urange64>>::GETTER(); \
        case Type::tString:         return detail::TableWrap<decltype(TAB_FUN<char *>), TAB_FUN<char *>>::GETTER(); \
        case Type::tDouble:         return detail::TableWrap<decltype(TAB_FUN<double>), TAB_FUN<double>>::GETTER(); \
        case Type::tPointer:        return detail::TableWrap<decltype(TAB_FUN<void *>), TAB_FUN<void *>>::GETTER(); \
        case Type::tVFloat8: \
        case Type::tVInt8: \
        case Type::tVUInt8:         return detail::TableWrap<decltype(TAB_FUN<vuint8>), TAB_FUN<vuint8>>::GETTER(); \
        case Type::tVFloat16: \
        case Type::tVInt16: \
        case Type::tVUInt16:        return detail::TableWrap<decltype(TAB_FUN<vuint16>), TAB_FUN<vuint16>>::GETTER(); \
        default:                    context->throw_error_at(at, "unsupported key type %s", das_to_string(Type(baseType)).c_str() ); \
    } \
    return nullptr;

#define JIT_TABLE_FUNCTION(TAB_FUN) JIT_TABLE_FUNCTION_EX(TAB_FUN,get_builtin_address)

}
