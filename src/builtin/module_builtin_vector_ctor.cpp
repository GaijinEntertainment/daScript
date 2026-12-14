#include "daScript/misc/platform.h"

#include "module_builtin.h"

#include "daScript/ast/ast_interop.h"
#include "daScript/simulate/simulate_nodes.h"
#include "daScript/ast/ast_policy_types.h"
#include "daScript/simulate/simulate_visit_op.h"
#include "daScript/simulate/sim_policy.h"

namespace das
{
    DAS_SIMNODE_CLASSES_BEGIN
    // VECTOR C-TOR
    template <typename TT, typename Policy, int vecS>
    struct SimNode_VecCtor;

#if defined(_MSC_VER)
#pragma warning(push)
#pragma warning(disable:4244)
#endif

    template <typename TT, typename Policy>
    struct SimNode_VecCtor<TT,Policy,1> : SimNode_CallBase {
        SimNode_VecCtor(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(VecCtor_1);
            V_SUB(arguments[0]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f argValue;
            evalArgs(context, &argValue);
            return Policy::splats(cast<TT>::to(argValue));
        }
    };

    template <typename TT, typename Policy>
    struct SimNode_VecCtor<TT,Policy,2> : SimNode_CallBase {
        SimNode_VecCtor(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(VecCtor_2);
            V_SUB(arguments[0]);
            V_SUB(arguments[1]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f argValues[2];
            evalArgs(context, argValues);
            alignas(16) TT ret[2];
            ret[0] = cast<TT>::to(argValues[0]);
            ret[1] = cast<TT>::to(argValues[1]);
            return Policy::setXY(ret);
        }
    };

    template <typename TT, typename Policy>
    struct SimNode_VecCtor<TT,Policy,3> : SimNode_CallBase {
        SimNode_VecCtor(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(VecCtor_3);
            V_SUB(arguments[0]);
            V_SUB(arguments[1]);
            V_SUB(arguments[2]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f argValues[3];
            evalArgs(context, argValues);
            alignas(16) TT ret[4];
            ret[0] = cast<TT>::to(argValues[0]);
            ret[1] = cast<TT>::to(argValues[1]);
            ret[2] = cast<TT>::to(argValues[2]);
            ret[3] = 0;
            return Policy::setAligned(ret);
        }
    };

    template <typename TT, typename Policy>
    struct SimNode_VecCtor<TT,Policy,4> : SimNode_CallBase {
        SimNode_VecCtor(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(VecCtor_4);
            V_SUB(arguments[0]);
            V_SUB(arguments[1]);
            V_SUB(arguments[2]);
            V_SUB(arguments[3]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f argValues[4];
            evalArgs(context, argValues);
            alignas(16) TT ret[4];
            ret[0] = cast<TT>::to(argValues[0]);
            ret[1] = cast<TT>::to(argValues[1]);
            ret[2] = cast<TT>::to(argValues[2]);
            ret[3] = cast<TT>::to(argValues[3]);
            return Policy::setAligned(ret);
        }
    };

    template <typename TT, typename Policy>
    struct SimNode_Range1Ctor: SimNode_CallBase {
        SimNode_Range1Ctor(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(Range1Ctor);
            V_SUB(arguments[0]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f argValue;
            evalArgs(context, &argValue);
            alignas(16) TT ret[2];
            ret[0] = 0;
            ret[1] = cast<TT>::to(argValue);
            return Policy::setXY(ret);
        }
    };

    struct SimNode_VecPassThrough: SimNode_CallBase {
        SimNode_VecPassThrough(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(VecPassThrough);
            V_SUB(arguments[0]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f argValue;
            evalArgs(context, &argValue);
            return argValue;
        }
    };

#if defined(_MSC_VER)
#pragma warning(pop)
#endif

#define ADD_VEC_CTOR_1(VTYPE,VNAME) \
addFunction ( (makeBuiltInFn<SimNode_Zero,const VTYPE>(#VTYPE,lib,"v_zero",false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<float,   SimPolicy<VTYPE>,1>,const VTYPE,float>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<double,  SimPolicy<VTYPE>,1>,const VTYPE,double>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<int32_t, SimPolicy<VTYPE>,1>,const VTYPE,int32_t>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<uint32_t,SimPolicy<VTYPE>,1>,const VTYPE,uint32_t>(#VTYPE,lib,VNAME,false)) );

#define ADD_RANGE_CTOR_1(VTYPE,VNAME) \
addFunction ( (makeBuiltInFn<SimNode_Zero,const VTYPE>(#VTYPE,lib,"v_zero",false)) ); \
addFunction ( (makeBuiltInFn<SimNode_Range1Ctor<float,   SimPolicy<VTYPE>>,const VTYPE,float>(#VTYPE,lib,"mk_" VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_Range1Ctor<double,  SimPolicy<VTYPE>>,const VTYPE,double>(#VTYPE,lib,"mk_" VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_Range1Ctor<int32_t, SimPolicy<VTYPE>>,const VTYPE,int32_t>(#VTYPE,lib,"mk_" VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_Range1Ctor<uint32_t,SimPolicy<VTYPE>>,const VTYPE,uint32_t>(#VTYPE,lib,"mk_" VNAME,false)) );

#define ADD_RANGE64_CTOR_1(VTYPE,VNAME) \
ADD_RANGE_CTOR_1(VTYPE,VNAME) \
addFunction ( (makeBuiltInFn<SimNode_Range1Ctor<int64_t, SimPolicy<VTYPE>>,const VTYPE,int64_t>(#VTYPE,lib,"mk_" VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_Range1Ctor<uint64_t,SimPolicy<VTYPE>>,const VTYPE,uint64_t>(#VTYPE,lib,"mk_" VNAME,false)) );

#define ADD_VEC_CTOR_2(VTYPE,VNAME) \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<float,   SimPolicy<VTYPE>,2>,const VTYPE,float,float>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<double,  SimPolicy<VTYPE>,2>,const VTYPE,double,double>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<int32_t, SimPolicy<VTYPE>,2>,const VTYPE,int32_t,int32_t>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<uint32_t,SimPolicy<VTYPE>,2>,const VTYPE,uint32_t,uint32_t>(#VTYPE,lib,VNAME,false)) );

#define ADD_VEC64_CTOR_2(VTYPE,VNAME) \
ADD_VEC_CTOR_2(VTYPE,VNAME) \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<int64_t, SimPolicy<VTYPE>,2>,const VTYPE,int64_t,int64_t>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<uint64_t,SimPolicy<VTYPE>,2>,const VTYPE,uint64_t,uint64_t>(#VTYPE,lib,VNAME,false)) );

#define ADD_VEC_CTOR_3(VTYPE,VNAME) \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<float,   SimPolicy<VTYPE>,3>,const VTYPE,float,float,float>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<double,  SimPolicy<VTYPE>,3>,const VTYPE,double,double,double>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<int32_t, SimPolicy<VTYPE>,3>,const VTYPE,int32_t,int32_t,int32_t>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<uint32_t,SimPolicy<VTYPE>,3>,const VTYPE,uint32_t,uint32_t,uint32_t>(#VTYPE,lib,VNAME,false)) );

#define ADD_VEC_CTOR_4(VTYPE,VNAME) \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<float,   SimPolicy<VTYPE>,4>,const VTYPE,float,float,float,float>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<double,  SimPolicy<VTYPE>,4>,const VTYPE,double,double,double,double>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<int32_t, SimPolicy<VTYPE>,4>,const VTYPE,int32_t,int32_t,int32_t,int32_t>(#VTYPE,lib,VNAME,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecCtor<uint32_t,SimPolicy<VTYPE>,4>,const VTYPE,uint32_t,uint32_t,uint32_t,uint32_t>(#VTYPE,lib,VNAME,false)) );

    struct SimNode_Int4ToFloat4 : SimNode_CallBase {
        SimNode_Int4ToFloat4(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(Int4ToFloat4);
            V_SUB(arguments[0]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f i4 = arguments[0]->eval(context);
            return quarter_int_to_float(i4);
        }
    };

    struct SimNode_UInt4ToFloat4 : SimNode_CallBase {
        SimNode_UInt4ToFloat4(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(UInt4ToFloat4);
            V_SUB(arguments[0]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f i4 = arguments[0]->eval(context);
            return quarter_uint_to_float(i4);
        }
    };

    struct SimNode_Float4ToInt4 : SimNode_CallBase {
        SimNode_Float4ToInt4(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(Float4ToInt4);
            V_SUB(arguments[0]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f f4 = arguments[0]->eval(context);
            return quarter_float_to_int(f4);
        }
    };

    struct SimNode_Float4ToUInt4 : SimNode_CallBase {
        SimNode_Float4ToUInt4(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(Float4ToUInt4);
            V_SUB(arguments[0]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f f4 = arguments[0]->eval(context);
            return quarter_float_to_uint(f4);
        }
    };

    struct SimNode_AnyIntToAnyInt : SimNode_CallBase {
        SimNode_AnyIntToAnyInt(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(AnyIntToAnyInt);
            V_SUB(arguments[0]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            return arguments[0]->eval(context);
        }
    };

    // ===== 16/8-bit lattice ctors =====
    // Byte-packed lanes converted per element from the scalar argument type. No SimPolicy
    // dependency — the storage-only int families deliberately have none.

#if defined(_MSC_VER)
#pragma warning(push)
#pragma warning(disable:4244)
#endif

    template <typename ET> struct SVecConv {
        template <typename AT> static __forceinline ET conv ( AT v ) { return ET(v); }
    };
    template <> struct SVecConv<float16_t> {
        template <typename AT> static __forceinline float16_t conv ( AT v ) { return float16_t(float(v)); }
    };

    template <typename VT, typename ET, typename AT>
    struct SimNode_SVecSplat : SimNode_CallBase {
        SimNode_SVecSplat(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(SVecSplat);
            V_SUB(arguments[0]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f argValue;
            evalArgs(context, &argValue);
            VT ret ( SVecConv<ET>::conv(cast<AT>::to(argValue)) );
            return (vec4f) ret;
        }
    };

    template <typename VT, typename ET, typename AT, int vecS>
    struct SimNode_SVecCtor : SimNode_CallBase {
        SimNode_SVecCtor(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(SVecCtor);
            for ( int i=0; i!=vecS; ++i ) {
                arguments[i] = vis.sub(arguments[i],"argument");
            }
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            DAS_PROFILE_NODE
            vec4f argValues[vecS];
            evalArgs(context, argValues);
            VT ret;
            memset(&ret, 0, sizeof(VT));
            ET * el = (ET *) &ret;
            for ( int i=0; i!=vecS; ++i ) {
                el[i] = SVecConv<ET>::conv(cast<AT>::to(argValues[i]));
            }
            return (vec4f) ret;
        }
    };

#if defined(_MSC_VER)
#pragma warning(pop)
#endif

#define ADD_SVEC_SPLAT(VTYPE,ETYPE,ATYPE) \
addFunction ( (makeBuiltInFn<SimNode_SVecSplat<VTYPE,ETYPE,ATYPE>,const VTYPE,ATYPE>(#VTYPE,lib,#VTYPE,false)) );

#define ADD_SVEC_CTOR_2(VTYPE,ETYPE,ATYPE) \
addFunction ( (makeBuiltInFn<SimNode_SVecCtor<VTYPE,ETYPE,ATYPE,2>,const VTYPE,ATYPE,ATYPE>(#VTYPE,lib,#VTYPE,false)) );

#define ADD_SVEC_CTOR_3(VTYPE,ETYPE,ATYPE) \
addFunction ( (makeBuiltInFn<SimNode_SVecCtor<VTYPE,ETYPE,ATYPE,3>,const VTYPE,ATYPE,ATYPE,ATYPE>(#VTYPE,lib,#VTYPE,false)) );

#define ADD_SVEC_CTOR_4(VTYPE,ETYPE,ATYPE) \
addFunction ( (makeBuiltInFn<SimNode_SVecCtor<VTYPE,ETYPE,ATYPE,4>,const VTYPE,ATYPE,ATYPE,ATYPE,ATYPE>(#VTYPE,lib,#VTYPE,false)) );

#define ADD_SVEC_CTOR_8(VTYPE,ETYPE,ATYPE) \
addFunction ( (makeBuiltInFn<SimNode_SVecCtor<VTYPE,ETYPE,ATYPE,8>,const VTYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE>(#VTYPE,lib,#VTYPE,false)) );

#define ADD_SVEC_CTOR_16(VTYPE,ETYPE,ATYPE) \
addFunction ( (makeBuiltInFn<SimNode_SVecCtor<VTYPE,ETYPE,ATYPE,16>,const VTYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE,ATYPE>(#VTYPE,lib,#VTYPE,false)) );

// zero + pass-through + {float,double,int,uint} x {splat, N-arg} — mirrors the arg-type
// coverage the 32-bit vector families get from ADD_VEC_CTOR_*
#define ADD_SVEC_FAMILY(VTYPE,ETYPE,N) \
addFunction ( (makeBuiltInFn<SimNode_Zero,const VTYPE>(#VTYPE,lib,"das_svec_zero<" #VTYPE ">",false)) ); \
addFunction ( (makeBuiltInFn<SimNode_VecPassThrough, VTYPE, VTYPE>(#VTYPE,lib,#VTYPE,false)) ); \
ADD_SVEC_SPLAT(VTYPE,ETYPE,float)    ADD_SVEC_CTOR_##N(VTYPE,ETYPE,float) \
ADD_SVEC_SPLAT(VTYPE,ETYPE,double)   ADD_SVEC_CTOR_##N(VTYPE,ETYPE,double) \
ADD_SVEC_SPLAT(VTYPE,ETYPE,int32_t)  ADD_SVEC_CTOR_##N(VTYPE,ETYPE,int32_t) \
ADD_SVEC_SPLAT(VTYPE,ETYPE,uint32_t) ADD_SVEC_CTOR_##N(VTYPE,ETYPE,uint32_t)

    // include/daScript/simulate/ARCHITECTURE_WIDE_VECTORS.md#wide-operations
    template <typename VT, typename ET>
    struct SimNode_WVecSplat : SimNode_CallBase {
        SimNode_WVecSplat(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(WVecSplat);
            V_SUB(arguments[0]);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            throwWideThroughEval(context, debugInfo);
        }
        virtual void evalTo ( Context & context, char * dst ) override {
            DAS_PROFILE_NODE
            ET value = cast<ET>::to(arguments[0]->eval(context));
            ET * el = (ET *) dst;
            for ( int i=0, is=int(sizeof(VT)/sizeof(ET)); i!=is; ++i ) {
                el[i] = value;
            }
        }
    };

    template <typename VT, typename ET, int vecS>
    struct SimNode_WVecCtor : SimNode_CallBase {
        SimNode_WVecCtor(const LineInfo & at) : SimNode_CallBase(at,"") {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(WVecCtor);
            for ( int i=0; i!=vecS; ++i ) {
                arguments[i] = vis.sub(arguments[i],"argument");
            }
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval(Context & context) override {
            throwWideThroughEval(context, debugInfo);
        }
        virtual void evalTo ( Context & context, char * dst ) override {
            DAS_PROFILE_NODE
            vec4f argValues[vecS];
            evalArgs(context, argValues);
            ET * el = (ET *) dst;
            for ( int i=0; i!=vecS; ++i ) {
                el[i] = cast<ET>::to(argValues[i]);
            }
        }
    };
    DAS_SIMNODE_CLASSES_END

#define ADD_WVEC_FAMILY_8(VTYPE,ETYPE) \
addFunction ( (makeBuiltInFn<SimNode_WVecSplat<VTYPE,ETYPE>,const VTYPE,ETYPE>(#VTYPE,lib,#VTYPE,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_WVecCtor<VTYPE,ETYPE,8>,const VTYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE>(#VTYPE,lib,#VTYPE,false)) );

#define ADD_WVEC_FAMILY_16(VTYPE,ETYPE) \
addFunction ( (makeBuiltInFn<SimNode_WVecSplat<VTYPE,ETYPE>,const VTYPE,ETYPE>(#VTYPE,lib,#VTYPE,false)) ); \
addFunction ( (makeBuiltInFn<SimNode_WVecCtor<VTYPE,ETYPE,16>,const VTYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE,ETYPE>(#VTYPE,lib,#VTYPE,false)) );

    void Module_BuiltIn::addVectorCtor(ModuleLibrary & lib) {
        ADD_WVEC_FAMILY_8(vfloat8, float);
        ADD_WVEC_FAMILY_16(vfloat16, float);
        ADD_WVEC_FAMILY_8(vint8, int32_t);
        ADD_WVEC_FAMILY_16(vint16, int32_t);
        ADD_WVEC_FAMILY_8(vuint8, uint32_t);
        ADD_WVEC_FAMILY_16(vuint16, uint32_t);
        // include/daScript/simulate/ARCHITECTURE_WIDE_EXTERNS.md#wide-externs
#define ADD_WVEC_EXTERN(VTYPE, CPPNAME, ...) \
    addExternInline<DAS_BIND_FUN((__VA_ARGS__))>(*this, lib, #VTYPE, SideEffects::none, CPPNAME);
#define ADD_WVEC_FROM_SCALAR(VTYPE, ST) \
    ADD_WVEC_EXTERN(VTYPE, "wide_splat<" #VTYPE "," #ST ">", wide_splat<VTYPE,ST>)
#define ADD_WVEC_CONVERT(TO, FROM, FN) \
    ADD_WVEC_EXTERN(TO, "wide_map1<" #TO "," #FROM "," #FN ">", wide_map1<TO,FROM,FN>)
#define ADD_WVEC_BITS(TO, FROM) \
    ADD_WVEC_EXTERN(TO, "wide_bits<" #TO "," #FROM ">", wide_bits<TO,FROM>)
#define ADD_WVEC_CTORS(W8, W16, Q4, SPLAT_FROM1, SPLAT_FROM2, SPLAT_FROM3) \
    ADD_WVEC_EXTERN(W8,  "das_svec_zero<" #W8 ">",  das_svec_zero<W8>) \
    ADD_WVEC_EXTERN(W16, "das_svec_zero<" #W16 ">", das_svec_zero<W16>) \
    ADD_WVEC_BITS(W8, W8) \
    ADD_WVEC_BITS(W16, W16) \
    ADD_WVEC_FROM_SCALAR(W8,  SPLAT_FROM1) \
    ADD_WVEC_FROM_SCALAR(W8,  SPLAT_FROM2) \
    ADD_WVEC_FROM_SCALAR(W8,  SPLAT_FROM3) \
    ADD_WVEC_FROM_SCALAR(W16, SPLAT_FROM1) \
    ADD_WVEC_FROM_SCALAR(W16, SPLAT_FROM2) \
    ADD_WVEC_FROM_SCALAR(W16, SPLAT_FROM3) \
    ADD_WVEC_EXTERN(W8,  "wide_join<" #W8 ">",  wide_join<W8,Q4,Q4>) \
    ADD_WVEC_EXTERN(W16, "wide_join<" #W16 ">", wide_join<W16,W8,W8>) \
    ADD_WVEC_EXTERN(W16, "wide_join<" #W16 ">", wide_join<W16,Q4,Q4,Q4,Q4>)
        ADD_WVEC_CTORS(vfloat8, vfloat16, float4, double,  int32_t, uint32_t)
        ADD_WVEC_CTORS(vint8,   vint16,   int4,   float,   double,  uint32_t)
        ADD_WVEC_CTORS(vuint8,  vuint16,  uint4,  float,   double,  int32_t)
#define ADD_WVEC_CROSS(WF, WI, WU) \
    ADD_WVEC_CONVERT(WF, WI, quarter_int_to_float) \
    ADD_WVEC_CONVERT(WF, WU, quarter_uint_to_float) \
    ADD_WVEC_CONVERT(WI, WF, quarter_float_to_int) \
    ADD_WVEC_CONVERT(WU, WF, quarter_float_to_uint) \
    ADD_WVEC_BITS(WI, WU) \
    ADD_WVEC_BITS(WU, WI)
        ADD_WVEC_CROSS(vfloat8,  vint8,  vuint8)
        ADD_WVEC_CROSS(vfloat16, vint16, vuint16)
#undef ADD_WVEC_CROSS
#undef ADD_WVEC_CTORS
#undef ADD_WVEC_BITS
#undef ADD_WVEC_CONVERT
#undef ADD_WVEC_FROM_SCALAR
        // float2
        ADD_VEC_CTOR_1(float2,"v_splats");
        ADD_VEC_CTOR_2(float2,"float2");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, float2, float2>("float2",lib,"float2",false)) );
        addFunction( (makeBuiltInFn<SimNode_Int4ToFloat4, float2, int2>("float2",lib,"cvt_ifloat2",false)) );
        addFunction( (makeBuiltInFn<SimNode_UInt4ToFloat4,float2,uint2>("float2",lib,"cvt_ufloat2",false)) );
        // float3
        ADD_VEC_CTOR_1(float3,"v_splats");
        ADD_VEC_CTOR_3(float3,"float3");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, float3, float3>("float3",lib,"float3",false)) );
        addFunction( (makeBuiltInFn<SimNode_Int4ToFloat4, float3, int3>("float3",lib,"cvt_ifloat3",false)) );
        addFunction( (makeBuiltInFn<SimNode_UInt4ToFloat4,float3,uint3>("float3",lib,"cvt_ufloat3",false)) );
        addExternInline<DAS_BIND_FUN(float3_from_xy_z)> (*this, lib, "float3", SideEffects::none, "float3_from_xy_z");
        addExternInline<DAS_BIND_FUN(float3_from_x_yz)> (*this, lib, "float3", SideEffects::none, "float3_from_x_yz");
        // float4
        ADD_VEC_CTOR_1(float4,"v_splats");
        ADD_VEC_CTOR_4(float4,"float4");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, float4, float4>("float4",lib,"float4",false)) );
        addFunction( (makeBuiltInFn<SimNode_Int4ToFloat4, float4, int4>("float4",lib,"cvt_ifloat4",false)) );
        addFunction( (makeBuiltInFn<SimNode_UInt4ToFloat4,float4,uint4>("float4",lib,"cvt_ufloat4",false)) );
        addExternInline<DAS_BIND_FUN(float4_from_xyz_w)>  (*this, lib, "float4", SideEffects::none, "float4_from_xyz_w");
        addExternInline<DAS_BIND_FUN(float4_from_x_yzw)>  (*this, lib, "float4", SideEffects::none, "float4_from_x_yzw");
        addExternInline<DAS_BIND_FUN(float4_from_xy_zw)>  (*this, lib, "float4", SideEffects::none, "float4_from_xy_zw");
        addExternInline<DAS_BIND_FUN(float4_from_xy_z_w)> (*this, lib, "float4", SideEffects::none, "float4_from_xy_z_w");
        addExternInline<DAS_BIND_FUN(float4_from_x_yz_w)> (*this, lib, "float4", SideEffects::none, "float4_from_x_yz_w");
        addExternInline<DAS_BIND_FUN(float4_from_x_y_zw)> (*this, lib, "float4", SideEffects::none, "float4_from_x_y_zw");
        // int2
        ADD_VEC_CTOR_1(int2,"int2");
        ADD_VEC_CTOR_2(int2,"int2");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, int2, int2>("int2",lib,"int2",false)) );
        addFunction( (makeBuiltInFn<SimNode_Float4ToInt4, int2, float2>("int2",lib,"cvt_int2",false)) );
        addFunction( (makeBuiltInFn<SimNode_AnyIntToAnyInt,int2, uint2>("int2",lib,"cvt_pass",false)) );
        // int3
        ADD_VEC_CTOR_1(int3,"int3");
        ADD_VEC_CTOR_3(int3,"int3");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, int3, int3>("int3",lib,"int3",false)) );
        addFunction( (makeBuiltInFn<SimNode_Float4ToInt4, int3, float3>("int3",lib,"cvt_int3",false)) );
        addFunction( (makeBuiltInFn<SimNode_AnyIntToAnyInt,int3, uint3>("int3",lib,"cvt_pass",false)) );
        addExternInline<DAS_BIND_FUN(int3_from_xy_z)> (*this, lib, "int3", SideEffects::none, "int3_from_xy_z");
        addExternInline<DAS_BIND_FUN(int3_from_x_yz)> (*this, lib, "int3", SideEffects::none, "int3_from_x_yz");
        // int4
        ADD_VEC_CTOR_1(int4,"int4");
        ADD_VEC_CTOR_4(int4,"int4");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, int4, int4>("int4",lib,"int4",false)) );
        addFunction( (makeBuiltInFn<SimNode_Float4ToInt4, int4, float4>("int4",lib,"cvt_int4",false)) );
        addFunction( (makeBuiltInFn<SimNode_AnyIntToAnyInt,int4, uint4>("int4",lib,"cvt_pass",false)) );
        addExternInline<DAS_BIND_FUN(int4_from_xyz_w)>  (*this, lib, "int4", SideEffects::none, "int4_from_xyz_w");
        addExternInline<DAS_BIND_FUN(int4_from_x_yzw)>  (*this, lib, "int4", SideEffects::none, "int4_from_x_yzw");
        addExternInline<DAS_BIND_FUN(int4_from_xy_zw)>  (*this, lib, "int4", SideEffects::none, "int4_from_xy_zw");
        addExternInline<DAS_BIND_FUN(int4_from_xy_z_w)> (*this, lib, "int4", SideEffects::none, "int4_from_xy_z_w");
        addExternInline<DAS_BIND_FUN(int4_from_x_yz_w)> (*this, lib, "int4", SideEffects::none, "int4_from_x_yz_w");
        addExternInline<DAS_BIND_FUN(int4_from_x_y_zw)> (*this, lib, "int4", SideEffects::none, "int4_from_x_y_zw");
        // uint2
        ADD_VEC_CTOR_1(uint2,"uint2");
        ADD_VEC_CTOR_2(uint2,"uint2");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, uint2, uint2>("uint2",lib,"uint2",false)) );
        addFunction( (makeBuiltInFn<SimNode_Float4ToUInt4,uint2,float2>("uint2",lib,"cvt_uint2",false)) );
        addFunction( (makeBuiltInFn<SimNode_AnyIntToAnyInt,uint2, int2>("uint2",lib,"cvt_pass",false)) );
        // uint3
        ADD_VEC_CTOR_1(uint3,"uint3");
        ADD_VEC_CTOR_3(uint3,"uint3");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, uint3, uint3>("uint3",lib,"uint3",false)) );
        addFunction( (makeBuiltInFn<SimNode_Float4ToUInt4,uint3,float3>("uint3",lib,"cvt_uint3",false)) );
        addFunction( (makeBuiltInFn<SimNode_AnyIntToAnyInt,uint3, int3>("uint3",lib,"cvt_pass",false)) );
        addExternInline<DAS_BIND_FUN(uint3_from_xy_z)> (*this, lib, "uint3", SideEffects::none, "uint3_from_xy_z");
        addExternInline<DAS_BIND_FUN(uint3_from_x_yz)> (*this, lib, "uint3", SideEffects::none, "uint3_from_x_yz");
        // uint4
        ADD_VEC_CTOR_1(uint4,"uint4");
        ADD_VEC_CTOR_4(uint4,"uint4");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, uint4, uint4>("uint4",lib,"uint4",false)) );
        addFunction( (makeBuiltInFn<SimNode_Float4ToUInt4,uint4,float4>("uint4",lib,"cvt_uint4",false)) );
        addFunction( (makeBuiltInFn<SimNode_AnyIntToAnyInt,uint4, int4>("uint4",lib,"cvt_pass",false)) );
        addExternInline<DAS_BIND_FUN(uint4_from_xyz_w)>  (*this, lib, "uint4", SideEffects::none, "uint4_from_xyz_w");
        addExternInline<DAS_BIND_FUN(uint4_from_x_yzw)>  (*this, lib, "uint4", SideEffects::none, "uint4_from_x_yzw");
        addExternInline<DAS_BIND_FUN(uint4_from_xy_zw)>  (*this, lib, "uint4", SideEffects::none, "uint4_from_xy_zw");
        addExternInline<DAS_BIND_FUN(uint4_from_xy_z_w)> (*this, lib, "uint4", SideEffects::none, "uint4_from_xy_z_w");
        addExternInline<DAS_BIND_FUN(uint4_from_x_yz_w)> (*this, lib, "uint4", SideEffects::none, "uint4_from_x_yz_w");
        addExternInline<DAS_BIND_FUN(uint4_from_x_y_zw)> (*this, lib, "uint4", SideEffects::none, "uint4_from_x_y_zw");
        // range
        ADD_RANGE_CTOR_1(range,"range");
        ADD_VEC_CTOR_2(range,"range");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, range, range>("range",lib,"range",false)) );
        addFunction ( (makeBuiltInFn<SimNode_VecCtor<int32_t,SimPolicy<range>,2>,range,int32_t,int32_t>("interval",lib,"range",false)) );
        // urange
        ADD_RANGE_CTOR_1(urange,"urange");
        ADD_VEC_CTOR_2(urange,"urange");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, urange, urange>("urange",lib,"urange",false)) );
        addFunction ( (makeBuiltInFn<SimNode_VecCtor<uint32_t,SimPolicy<urange>,2>,urange,uint32_t,uint32_t>("interval",lib,"urange",false)) );
        // range64
        ADD_RANGE64_CTOR_1(range64,"range64");
        ADD_VEC64_CTOR_2(range64,"range64");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, range64, range64>("range64",lib,"range64",false)) );
        addFunction ( (makeBuiltInFn<SimNode_VecCtor<int64_t,SimPolicy<range64>,2>,range64,int64_t,int64_t>("interval",lib,"range64",false)) );
        // urange64
        ADD_RANGE64_CTOR_1(urange64,"urange64");
        ADD_VEC64_CTOR_2(urange64,"urange64");
        addFunction( (makeBuiltInFn<SimNode_VecPassThrough, urange64, urange64>("urange64",lib,"urange64",false)) );
        addFunction ( (makeBuiltInFn<SimNode_VecCtor<uint64_t,SimPolicy<urange64>,2>,urange64,uint64_t,uint64_t>("interval",lib,"urange64",false)) );
        // ===== 16/8-bit lattice =====
        ADD_SVEC_FAMILY(half2,  float16_t, 2);
        ADD_SVEC_FAMILY(half3,  float16_t, 3);
        ADD_SVEC_FAMILY(half4,  float16_t, 4);
        ADD_SVEC_FAMILY(half8,  float16_t, 8);
        // fp16-scalar-argument ctors: half2(1.h, 2.h) and splats from a float16 value
        ADD_SVEC_SPLAT(half2, float16_t, float16_t) ADD_SVEC_CTOR_2(half2, float16_t, float16_t)
        ADD_SVEC_SPLAT(half3, float16_t, float16_t) ADD_SVEC_CTOR_3(half3, float16_t, float16_t)
        ADD_SVEC_SPLAT(half4, float16_t, float16_t) ADD_SVEC_CTOR_4(half4, float16_t, float16_t)
        ADD_SVEC_SPLAT(half8, float16_t, float16_t) ADD_SVEC_CTOR_8(half8, float16_t, float16_t)
        ADD_SVEC_FAMILY(short2, int16_t,   2);
        ADD_SVEC_FAMILY(short3, int16_t,   3);
        ADD_SVEC_FAMILY(short4, int16_t,   4);
        ADD_SVEC_FAMILY(short8, int16_t,   8);
        ADD_SVEC_FAMILY(ushort2, uint16_t, 2);
        ADD_SVEC_FAMILY(ushort3, uint16_t, 3);
        ADD_SVEC_FAMILY(ushort4, uint16_t, 4);
        ADD_SVEC_FAMILY(ushort8, uint16_t, 8);
        ADD_SVEC_FAMILY(byte2,  int8_t,    2);
        ADD_SVEC_FAMILY(byte3,  int8_t,    3);
        ADD_SVEC_FAMILY(byte4,  int8_t,    4);
        ADD_SVEC_FAMILY(byte8,  int8_t,    8);
        ADD_SVEC_FAMILY(byte16, int8_t,    16);
        ADD_SVEC_FAMILY(ubyte2,  uint8_t,  2);
        ADD_SVEC_FAMILY(ubyte3,  uint8_t,  3);
        ADD_SVEC_FAMILY(ubyte4,  uint8_t,  4);
        ADD_SVEC_FAMILY(ubyte8,  uint8_t,  8);
        ADD_SVEC_FAMILY(ubyte16, uint8_t,  16);
        // lane-wise converts: widen = ctor-name overload on the wider type; narrow =
        // ctor-name overload (C-truncation, mirrors the int8(x) scalar cast) plus a
        // `_sat` variant that clamps to the target range (the Q8-quant shape; the native
        // sqxtn/PACK lowering is a later JIT wave)
#define ADD_SVEC_CVT(TO,TOE,FROM,FE) \
    addExternInline<DAS_BIND_FUN((das_sv_cvt<TO,TOE,FROM,FE>))>(*this, lib, #TO, SideEffects::none, "das_sv_cvt<" #TO "," #TOE "," #FROM "," #FE ">");
#define ADD_SVEC_CVT_SAT(TO,TOE,FROM,FE) \
    addExternInline<DAS_BIND_FUN((das_sv_cvt_sat<TO,TOE,FROM,FE>))>(*this, lib, #TO "_sat", SideEffects::none, "das_sv_cvt_sat<" #TO "," #TOE "," #FROM "," #FE ">");
        // widen to 32-bit families
        ADD_SVEC_CVT(int2, int32_t, short2, int16_t);
        ADD_SVEC_CVT(int3, int32_t, short3, int16_t);
        ADD_SVEC_CVT(int4, int32_t, short4, int16_t);
        ADD_SVEC_CVT(int2, int32_t, byte2, int8_t);
        ADD_SVEC_CVT(int3, int32_t, byte3, int8_t);
        ADD_SVEC_CVT(int4, int32_t, byte4, int8_t);
        ADD_SVEC_CVT(uint2, uint32_t, ushort2, uint16_t);
        ADD_SVEC_CVT(uint3, uint32_t, ushort3, uint16_t);
        ADD_SVEC_CVT(uint4, uint32_t, ushort4, uint16_t);
        ADD_SVEC_CVT(uint2, uint32_t, ubyte2, uint8_t);
        ADD_SVEC_CVT(uint3, uint32_t, ubyte3, uint8_t);
        ADD_SVEC_CVT(uint4, uint32_t, ubyte4, uint8_t);
        // widen within the lattice (8-lane included — the Q8 dot shape)
        ADD_SVEC_CVT(short2, int16_t, byte2, int8_t);
        ADD_SVEC_CVT(short3, int16_t, byte3, int8_t);
        ADD_SVEC_CVT(short4, int16_t, byte4, int8_t);
        ADD_SVEC_CVT(short8, int16_t, byte8, int8_t);
        ADD_SVEC_CVT(ushort2, uint16_t, ubyte2, uint8_t);
        ADD_SVEC_CVT(ushort3, uint16_t, ubyte3, uint8_t);
        ADD_SVEC_CVT(ushort4, uint16_t, ubyte4, uint8_t);
        ADD_SVEC_CVT(ushort8, uint16_t, ubyte8, uint8_t);
#define ADD_SVEC_SIGN(SVT,SET,UVT,UET) \
        ADD_SVEC_CVT(SVT, SET, UVT, UET); \
        ADD_SVEC_CVT(UVT, UET, SVT, SET);
        ADD_SVEC_SIGN(byte2, int8_t, ubyte2, uint8_t)
        ADD_SVEC_SIGN(byte3, int8_t, ubyte3, uint8_t)
        ADD_SVEC_SIGN(byte4, int8_t, ubyte4, uint8_t)
        ADD_SVEC_SIGN(byte8, int8_t, ubyte8, uint8_t)
        ADD_SVEC_SIGN(byte16, int8_t, ubyte16, uint8_t)
        ADD_SVEC_SIGN(short2, int16_t, ushort2, uint16_t)
        ADD_SVEC_SIGN(short3, int16_t, ushort3, uint16_t)
        ADD_SVEC_SIGN(short4, int16_t, ushort4, uint16_t)
        ADD_SVEC_SIGN(short8, int16_t, ushort8, uint16_t)
#undef ADD_SVEC_SIGN
        // narrow, truncating + saturating
        ADD_SVEC_CVT(short2, int16_t, int2, int32_t);      ADD_SVEC_CVT_SAT(short2, int16_t, int2, int32_t);
        ADD_SVEC_CVT(short3, int16_t, int3, int32_t);      ADD_SVEC_CVT_SAT(short3, int16_t, int3, int32_t);
        ADD_SVEC_CVT(short4, int16_t, int4, int32_t);      ADD_SVEC_CVT_SAT(short4, int16_t, int4, int32_t);
        ADD_SVEC_CVT(byte2, int8_t, int2, int32_t);        ADD_SVEC_CVT_SAT(byte2, int8_t, int2, int32_t);
        ADD_SVEC_CVT(byte3, int8_t, int3, int32_t);        ADD_SVEC_CVT_SAT(byte3, int8_t, int3, int32_t);
        ADD_SVEC_CVT(byte4, int8_t, int4, int32_t);        ADD_SVEC_CVT_SAT(byte4, int8_t, int4, int32_t);
        ADD_SVEC_CVT(ushort2, uint16_t, uint2, uint32_t);  ADD_SVEC_CVT_SAT(ushort2, uint16_t, uint2, uint32_t);
        ADD_SVEC_CVT(ushort3, uint16_t, uint3, uint32_t);  ADD_SVEC_CVT_SAT(ushort3, uint16_t, uint3, uint32_t);
        ADD_SVEC_CVT(ushort4, uint16_t, uint4, uint32_t);  ADD_SVEC_CVT_SAT(ushort4, uint16_t, uint4, uint32_t);
        ADD_SVEC_CVT(ubyte2, uint8_t, uint2, uint32_t);    ADD_SVEC_CVT_SAT(ubyte2, uint8_t, uint2, uint32_t);
        ADD_SVEC_CVT(ubyte3, uint8_t, uint3, uint32_t);    ADD_SVEC_CVT_SAT(ubyte3, uint8_t, uint3, uint32_t);
        ADD_SVEC_CVT(ubyte4, uint8_t, uint4, uint32_t);    ADD_SVEC_CVT_SAT(ubyte4, uint8_t, uint4, uint32_t);
        ADD_SVEC_CVT(byte8, int8_t, short8, int16_t);      ADD_SVEC_CVT_SAT(byte8, int8_t, short8, int16_t);
        ADD_SVEC_CVT(ubyte8, uint8_t, ushort8, uint16_t);  ADD_SVEC_CVT_SAT(ubyte8, uint8_t, ushort8, uint16_t);
        // fp16 <-> float per arity (narrowing rounds RNE per lane), + half8 <-> 2x float4
        ADD_SVEC_CVT(half2, float16_t, float2, float);
        ADD_SVEC_CVT(half3, float16_t, float3, float);
        ADD_SVEC_CVT(half4, float16_t, float4, float);
        ADD_SVEC_CVT(float2, float, half2, float16_t);
        ADD_SVEC_CVT(float3, float, half3, float16_t);
        ADD_SVEC_CVT(float4, float, half4, float16_t);
        ADD_SVEC_CVT(half8, float16_t, vfloat8, float);
        ADD_SVEC_CVT(vfloat8, float, half8, float16_t);

        // include/daScript/simulate/ARCHITECTURE_WIDE_EXTERNS.md#wide-externs
        ADD_SVEC_CVT(vint8, int32_t, short8, int16_t);
        ADD_SVEC_CVT(vint8, int32_t, byte8, int8_t);
        ADD_SVEC_CVT(vint16, int32_t, byte16, int8_t);
        ADD_SVEC_CVT(vuint8, uint32_t, ushort8, uint16_t);
        ADD_SVEC_CVT(vuint8, uint32_t, ubyte8, uint8_t);
        ADD_SVEC_CVT(vuint16, uint32_t, ubyte16, uint8_t);
        ADD_SVEC_CVT(short8, int16_t, vint8, int32_t);     ADD_SVEC_CVT_SAT(short8, int16_t, vint8, int32_t);
        ADD_SVEC_CVT(byte8, int8_t, vint8, int32_t);       ADD_SVEC_CVT_SAT(byte8, int8_t, vint8, int32_t);
        ADD_SVEC_CVT(byte16, int8_t, vint16, int32_t);     ADD_SVEC_CVT_SAT(byte16, int8_t, vint16, int32_t);
        ADD_SVEC_CVT(ushort8, uint16_t, vuint8, uint32_t); ADD_SVEC_CVT_SAT(ushort8, uint16_t, vuint8, uint32_t);
        ADD_SVEC_CVT(ubyte8, uint8_t, vuint8, uint32_t);   ADD_SVEC_CVT_SAT(ubyte8, uint8_t, vuint8, uint32_t);
        ADD_SVEC_CVT(ubyte16, uint8_t, vuint16, uint32_t); ADD_SVEC_CVT_SAT(ubyte16, uint8_t, vuint16, uint32_t);

        addExternInline<DAS_BIND_FUN(das_half8_pack)>(*this, lib, "half8", SideEffects::none, "das_half8_pack");
        addExternInline<DAS_BIND_FUN(das_half8_lo)>(*this, lib, "half8_lo", SideEffects::none, "das_half8_lo");
        addExternInline<DAS_BIND_FUN(das_half8_hi)>(*this, lib, "half8_hi", SideEffects::none, "das_half8_hi");
        // the idot family — the lattice's first compute ops (exact integer dots; results
        // always signed, operand signedness selects the overload — the OpSDot/OpSUDot split)
        addExternInline<DAS_BIND_FUN(das_idot4_ss)>(*this, lib, "idot4", SideEffects::none, "das_idot4_ss")->args({"acc","a","b"});
        addExternInline<DAS_BIND_FUN(das_idot4_us)>(*this, lib, "idot4", SideEffects::none, "das_idot4_us")->args({"acc","a","b"});
        addExternInline<DAS_BIND_FUN(das_idot4z_ss)>(*this, lib, "idot4", SideEffects::none, "das_idot4z_ss")->args({"a","b"});
        addExternInline<DAS_BIND_FUN(das_idot4z_us)>(*this, lib, "idot4", SideEffects::none, "das_idot4z_us")->args({"a","b"});
        addExternInline<DAS_BIND_FUN(das_idot_ss)>(*this, lib, "idot", SideEffects::none, "das_idot_ss")->args({"a","b"});
        addExternInline<DAS_BIND_FUN(das_idot_us)>(*this, lib, "idot", SideEffects::none, "das_idot_us")->args({"a","b"});
        addExternInline<DAS_BIND_FUN(das_shuffle_b16)>(*this, lib, "shuffle", SideEffects::none, "das_shuffle_b16")->args({"lut","idx"});
        addExternInline<DAS_BIND_FUN((das_sv_zip_low<byte16>))>(*this, lib, "zip_low", SideEffects::none, "das_sv_zip_low<byte16>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_sv_zip_low<ubyte16>))>(*this, lib, "zip_low", SideEffects::none, "das_sv_zip_low<ubyte16>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_sv_zip_high<byte16>))>(*this, lib, "zip_high", SideEffects::none, "das_sv_zip_high<byte16>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_sv_zip_high<ubyte16>))>(*this, lib, "zip_high", SideEffects::none, "das_sv_zip_high<ubyte16>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_sv_unzip_even<byte16>))>(*this, lib, "unzip_even", SideEffects::none, "das_sv_unzip_even<byte16>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_sv_unzip_even<ubyte16>))>(*this, lib, "unzip_even", SideEffects::none, "das_sv_unzip_even<ubyte16>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_sv_unzip_odd<byte16>))>(*this, lib, "unzip_odd", SideEffects::none, "das_sv_unzip_odd<byte16>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_sv_unzip_odd<ubyte16>))>(*this, lib, "unzip_odd", SideEffects::none, "das_sv_unzip_odd<ubyte16>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN(das_prefetch)>(*this, lib, "prefetch", SideEffects::modifyExternal, "das_prefetch")->arg("p");
        addExternInline<DAS_BIND_FUN(das_idot2)>(*this, lib, "idot2", SideEffects::none, "das_idot2")->args({"acc","a","b"});
        addExternInline<DAS_BIND_FUN(das_idot2z)>(*this, lib, "idot2", SideEffects::none, "das_idot2z")->args({"a","b"});
#define ADD_SVEC_ARITH(VTYPE,ETYPE) \
    addExternInline<DAS_BIND_FUN((das_sv_add<VTYPE,ETYPE>))>(*this, lib, "+", SideEffects::none, "das_sv_add<" #VTYPE "," #ETYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_sub<VTYPE,ETYPE>))>(*this, lib, "-", SideEffects::none, "das_sv_sub<" #VTYPE "," #ETYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_mul<VTYPE,ETYPE>))>(*this, lib, "*", SideEffects::none, "das_sv_mul<" #VTYPE "," #ETYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_neg<VTYPE,ETYPE>))>(*this, lib, "-", SideEffects::none, "das_sv_neg<" #VTYPE "," #ETYPE ">")->args({"a"}); \
    addExternInline<DAS_BIND_FUN((das_sv_set_add<VTYPE,ETYPE>))>(*this, lib, "+=", SideEffects::modifyArgument, "das_sv_set_add<" #VTYPE "," #ETYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_set_sub<VTYPE,ETYPE>))>(*this, lib, "-=", SideEffects::modifyArgument, "das_sv_set_sub<" #VTYPE "," #ETYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_set_mul<VTYPE,ETYPE>))>(*this, lib, "*=", SideEffects::modifyArgument, "das_sv_set_mul<" #VTYPE "," #ETYPE ">")->args({"a","b"});
        ADD_SVEC_ARITH(byte2, int8_t);
        ADD_SVEC_ARITH(byte3, int8_t);
        ADD_SVEC_ARITH(byte4, int8_t);
        ADD_SVEC_ARITH(byte8, int8_t);
        ADD_SVEC_ARITH(byte16, int8_t);
        ADD_SVEC_ARITH(ubyte2, uint8_t);
        ADD_SVEC_ARITH(ubyte3, uint8_t);
        ADD_SVEC_ARITH(ubyte4, uint8_t);
        ADD_SVEC_ARITH(ubyte8, uint8_t);
        ADD_SVEC_ARITH(ubyte16, uint8_t);
        ADD_SVEC_ARITH(short2, int16_t);
        ADD_SVEC_ARITH(short3, int16_t);
        ADD_SVEC_ARITH(short4, int16_t);
        ADD_SVEC_ARITH(short8, int16_t);
        ADD_SVEC_ARITH(ushort2, uint16_t);
        ADD_SVEC_ARITH(ushort3, uint16_t);
        ADD_SVEC_ARITH(ushort4, uint16_t);
        ADD_SVEC_ARITH(ushort8, uint16_t);
        // the integer-lattice bit surface, parity with addFunctionVecBit on the 32-bit vector
        // families: per-lane <<//>> by a scalar count (masked to lane width; signed >> is
        // arithmetic), bitwise & | ^, and the five compound assigns — the JIT overrides all
        // of them with native vector IR
#define ADD_SVEC_BITOPS(VTYPE,ETYPE) \
    addExternInline<DAS_BIND_FUN((das_sv_shr<VTYPE,ETYPE>))>(*this, lib, ">>", SideEffects::none, "das_sv_shr<" #VTYPE "," #ETYPE ">")->args({"v","count"}); \
    addExternInline<DAS_BIND_FUN((das_sv_shl<VTYPE,ETYPE>))>(*this, lib, "<<", SideEffects::none, "das_sv_shl<" #VTYPE "," #ETYPE ">")->args({"v","count"}); \
    addExternInline<DAS_BIND_FUN((das_sv_and<VTYPE>))>(*this, lib, "&", SideEffects::none, "das_sv_and<" #VTYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_or<VTYPE>))>(*this, lib, "|", SideEffects::none, "das_sv_or<" #VTYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_xor<VTYPE>))>(*this, lib, "^", SideEffects::none, "das_sv_xor<" #VTYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_set_shr<VTYPE,ETYPE>))>(*this, lib, ">>=", SideEffects::modifyArgument, "das_sv_set_shr<" #VTYPE "," #ETYPE ">")->args({"v","count"}); \
    addExternInline<DAS_BIND_FUN((das_sv_set_shl<VTYPE,ETYPE>))>(*this, lib, "<<=", SideEffects::modifyArgument, "das_sv_set_shl<" #VTYPE "," #ETYPE ">")->args({"v","count"}); \
    addExternInline<DAS_BIND_FUN((das_sv_set_and<VTYPE>))>(*this, lib, "&=", SideEffects::modifyArgument, "das_sv_set_and<" #VTYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_set_or<VTYPE>))>(*this, lib, "|=", SideEffects::modifyArgument, "das_sv_set_or<" #VTYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_set_xor<VTYPE>))>(*this, lib, "^=", SideEffects::modifyArgument, "das_sv_set_xor<" #VTYPE ">")->args({"a","b"});
        ADD_SVEC_BITOPS(byte2, int8_t);
        ADD_SVEC_BITOPS(byte3, int8_t);
        ADD_SVEC_BITOPS(byte4, int8_t);
        ADD_SVEC_BITOPS(byte8, int8_t);
        ADD_SVEC_BITOPS(byte16, int8_t);
        ADD_SVEC_BITOPS(ubyte2, uint8_t);
        ADD_SVEC_BITOPS(ubyte3, uint8_t);
        ADD_SVEC_BITOPS(ubyte4, uint8_t);
        ADD_SVEC_BITOPS(ubyte8, uint8_t);
        ADD_SVEC_BITOPS(ubyte16, uint8_t);
        ADD_SVEC_BITOPS(short2, int16_t);
        ADD_SVEC_BITOPS(short3, int16_t);
        ADD_SVEC_BITOPS(short4, int16_t);
        ADD_SVEC_BITOPS(short8, int16_t);
        ADD_SVEC_BITOPS(ushort2, uint16_t);
        ADD_SVEC_BITOPS(ushort3, uint16_t);
        ADD_SVEC_BITOPS(ushort4, uint16_t);
        ADD_SVEC_BITOPS(ushort8, uint16_t);

        // include/daScript/simulate/ARCHITECTURE_WIDE_EXTERNS.md#wide-externs
        ADD_SVEC_BITOPS(vint8, int32_t);
        ADD_SVEC_BITOPS(vint16, int32_t);
        ADD_SVEC_BITOPS(vuint8, uint32_t);
        ADD_SVEC_BITOPS(vuint16, uint32_t);
#define ADD_SVEC_LANE_SHIFTS(VTYPE,ETYPE) \
    addExternInline<DAS_BIND_FUN((das_sv_shrv<VTYPE,ETYPE>))>(*this, lib, ">>", SideEffects::none, "das_sv_shrv<" #VTYPE "," #ETYPE ">")->args({"v","counts"}); \
    addExternInline<DAS_BIND_FUN((das_sv_shlv<VTYPE,ETYPE>))>(*this, lib, "<<", SideEffects::none, "das_sv_shlv<" #VTYPE "," #ETYPE ">")->args({"v","counts"});
        ADD_SVEC_LANE_SHIFTS(int2, int32_t);
        ADD_SVEC_LANE_SHIFTS(int3, int32_t);
        ADD_SVEC_LANE_SHIFTS(int4, int32_t);
        ADD_SVEC_LANE_SHIFTS(uint2, uint32_t);
        ADD_SVEC_LANE_SHIFTS(uint3, uint32_t);
        ADD_SVEC_LANE_SHIFTS(uint4, uint32_t);
        ADD_SVEC_LANE_SHIFTS(vint8, int32_t);
        ADD_SVEC_LANE_SHIFTS(vint16, int32_t);
        ADD_SVEC_LANE_SHIFTS(vuint8, uint32_t);
        ADD_SVEC_LANE_SHIFTS(vuint16, uint32_t);
#define ADD_SVEC_UNSIGNED_LANES(VTYPE,ETYPE) \
    addExternInline<DAS_BIND_FUN((das_sv_avg<VTYPE,ETYPE>))>(*this, lib, "avg", SideEffects::none, "das_sv_avg<" #VTYPE "," #ETYPE ">")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_sv_sub_sat<VTYPE,ETYPE>))>(*this, lib, "sub_sat", SideEffects::none, "das_sv_sub_sat<" #VTYPE "," #ETYPE ">")->args({"a","b"});
        ADD_SVEC_UNSIGNED_LANES(ubyte2, uint8_t);
        ADD_SVEC_UNSIGNED_LANES(ubyte3, uint8_t);
        ADD_SVEC_UNSIGNED_LANES(ubyte4, uint8_t);
        ADD_SVEC_UNSIGNED_LANES(ubyte8, uint8_t);
        ADD_SVEC_UNSIGNED_LANES(ubyte16, uint8_t);
        ADD_SVEC_UNSIGNED_LANES(ubyte32, uint8_t);
        ADD_SVEC_UNSIGNED_LANES(ubyte64, uint8_t);
        ADD_SVEC_UNSIGNED_LANES(ushort2, uint16_t);
        ADD_SVEC_UNSIGNED_LANES(ushort3, uint16_t);
        ADD_SVEC_UNSIGNED_LANES(ushort4, uint16_t);
        ADD_SVEC_UNSIGNED_LANES(ushort8, uint16_t);
        ADD_SVEC_UNSIGNED_LANES(ushort16, uint16_t);
        ADD_SVEC_UNSIGNED_LANES(ushort32, uint16_t);
#define ADD_WLANE_CTORS(VT, HALF, SPLAT1, SPLAT2) \
    ADD_WVEC_EXTERN(VT, "das_svec_zero<" #VT ">", das_svec_zero<VT>) \
    ADD_WVEC_EXTERN(VT, "wide_bits<" #VT "," #VT ">", wide_bits<VT,VT>) \
    ADD_WVEC_EXTERN(VT, "wide_splat<" #VT "," #SPLAT1 ">", wide_splat<VT,SPLAT1>) \
    ADD_WVEC_EXTERN(VT, "wide_splat<" #VT "," #SPLAT2 ">", wide_splat<VT,SPLAT2>) \
    ADD_WVEC_EXTERN(VT, "wide_join<" #VT ">", wide_join<VT,HALF,HALF>)
#define ADD_WLANE_SIGN(SVT, UVT) \
    ADD_WVEC_EXTERN(SVT, "wide_bits<" #SVT "," #UVT ">", wide_bits<SVT,UVT>) \
    ADD_WVEC_EXTERN(UVT, "wide_bits<" #UVT "," #SVT ">", wide_bits<UVT,SVT>)
#define ADD_WLANE_INT(VT, ET) \
    ADD_SVEC_ARITH(VT, ET) \
    ADD_SVEC_BITOPS(VT, ET)
        ADD_WLANE_CTORS(byte32,   byte16,   int32_t, uint32_t)
        ADD_WLANE_CTORS(byte64,   byte32,   int32_t, uint32_t)
        ADD_WLANE_CTORS(ubyte32,  ubyte16,  int32_t, uint32_t)
        ADD_WLANE_CTORS(ubyte64,  ubyte32,  int32_t, uint32_t)
        ADD_WLANE_CTORS(short16,  short8,   int32_t, uint32_t)
        ADD_WLANE_CTORS(short32,  short16,  int32_t, uint32_t)
        ADD_WLANE_CTORS(ushort16, ushort8,  int32_t, uint32_t)
        ADD_WLANE_CTORS(ushort32, ushort16, int32_t, uint32_t)
        ADD_WLANE_CTORS(half16,   half8,    float,   double)
        ADD_WLANE_CTORS(half32,   half16,   float,   double)
        ADD_WLANE_SIGN(byte32, ubyte32)
        ADD_WLANE_SIGN(byte64, ubyte64)
        ADD_WLANE_SIGN(short16, ushort16)
        ADD_WLANE_SIGN(short32, ushort32)
        ADD_WLANE_INT(byte32, int8_t)
        ADD_WLANE_INT(byte64, int8_t)
        ADD_WLANE_INT(ubyte32, uint8_t)
        ADD_WLANE_INT(ubyte64, uint8_t)
        ADD_WLANE_INT(short16, int16_t)
        ADD_WLANE_INT(short32, int16_t)
        ADD_WLANE_INT(ushort16, uint16_t)
        ADD_WLANE_INT(ushort32, uint16_t)
        ADD_SVEC_CVT(short16, int16_t, byte16, int8_t);
        ADD_SVEC_CVT(ushort16, uint16_t, ubyte16, uint8_t);
        ADD_SVEC_CVT(short32, int16_t, byte32, int8_t);
        ADD_SVEC_CVT(ushort32, uint16_t, ubyte32, uint8_t);
        ADD_SVEC_CVT(vint8, int32_t, ushort8, uint16_t);
        ADD_SVEC_CVT(vint16, int32_t, short16, int16_t);
        ADD_SVEC_CVT(vint16, int32_t, ushort16, uint16_t);
        ADD_SVEC_CVT(vint16, int32_t, ubyte16, uint8_t);
        ADD_SVEC_CVT(vuint16, uint32_t, ushort16, uint16_t);
        ADD_SVEC_CVT(byte16, int8_t, short16, int16_t);       ADD_SVEC_CVT_SAT(byte16, int8_t, short16, int16_t);
        ADD_SVEC_CVT(ubyte16, uint8_t, ushort16, uint16_t);   ADD_SVEC_CVT_SAT(ubyte16, uint8_t, ushort16, uint16_t);
        ADD_SVEC_CVT(byte32, int8_t, short32, int16_t);       ADD_SVEC_CVT_SAT(byte32, int8_t, short32, int16_t);
        ADD_SVEC_CVT(ubyte32, uint8_t, ushort32, uint16_t);   ADD_SVEC_CVT_SAT(ubyte32, uint8_t, ushort32, uint16_t);
        ADD_SVEC_CVT(short16, int16_t, vint16, int32_t);      ADD_SVEC_CVT_SAT(short16, int16_t, vint16, int32_t);
        ADD_SVEC_CVT(ushort16, uint16_t, vuint16, uint32_t);  ADD_SVEC_CVT_SAT(ushort16, uint16_t, vuint16, uint32_t);
        ADD_SVEC_CVT(half16, float16_t, vfloat16, float);
        ADD_SVEC_CVT(vfloat16, float, half16, float16_t);
        addExternInline<DAS_BIND_FUN((das_widot4<vint8,byte32,byte32>))>(*this, lib, "idot4", SideEffects::none, "das_widot4<vint8,byte32,byte32>")->args({"acc","a","b"});
        addExternInline<DAS_BIND_FUN((das_widot4<vint8,ubyte32,byte32>))>(*this, lib, "idot4", SideEffects::none, "das_widot4<vint8,ubyte32,byte32>")->args({"acc","a","b"});
        addExternInline<DAS_BIND_FUN((das_widot4z<vint8,byte32,byte32>))>(*this, lib, "idot4", SideEffects::none, "das_widot4z<vint8,byte32,byte32>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_widot4z<vint8,ubyte32,byte32>))>(*this, lib, "idot4", SideEffects::none, "das_widot4z<vint8,ubyte32,byte32>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_widot4<vint16,byte64,byte64>))>(*this, lib, "idot4", SideEffects::none, "das_widot4<vint16,byte64,byte64>")->args({"acc","a","b"});
        addExternInline<DAS_BIND_FUN((das_widot4<vint16,ubyte64,byte64>))>(*this, lib, "idot4", SideEffects::none, "das_widot4<vint16,ubyte64,byte64>")->args({"acc","a","b"});
        addExternInline<DAS_BIND_FUN((das_widot4z<vint16,byte64,byte64>))>(*this, lib, "idot4", SideEffects::none, "das_widot4z<vint16,byte64,byte64>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_widot4z<vint16,ubyte64,byte64>))>(*this, lib, "idot4", SideEffects::none, "das_widot4z<vint16,ubyte64,byte64>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_widot2<vint8,short16>))>(*this, lib, "idot2", SideEffects::none, "das_widot2<vint8,short16>")->args({"acc","a","b"});
        addExternInline<DAS_BIND_FUN((das_widot2z<vint8,short16>))>(*this, lib, "idot2", SideEffects::none, "das_widot2z<vint8,short16>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_widot2<vint16,short32>))>(*this, lib, "idot2", SideEffects::none, "das_widot2<vint16,short32>")->args({"acc","a","b"});
        addExternInline<DAS_BIND_FUN((das_widot2z<vint16,short32>))>(*this, lib, "idot2", SideEffects::none, "das_widot2z<vint16,short32>")->args({"a","b"});
        addExternInline<DAS_BIND_FUN((das_wshuffle<byte32,ubyte32>))>(*this, lib, "shuffle", SideEffects::none, "das_wshuffle<byte32,ubyte32>")->args({"lut","idx"});
        addExternInline<DAS_BIND_FUN((das_wshuffle<byte64,ubyte64>))>(*this, lib, "shuffle", SideEffects::none, "das_wshuffle<byte64,ubyte64>")->args({"lut","idx"});
#define ADD_VCMP(VT, ET, MT, MET) \
    addExternInline<DAS_BIND_FUN((das_vcmp<MT,MET,VT,ET,0>))>(*this, lib, "cmp_eq", SideEffects::none, "das_vcmp<" #MT "," #MET "," #VT "," #ET ",0>")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_vcmp<MT,MET,VT,ET,1>))>(*this, lib, "cmp_ne", SideEffects::none, "das_vcmp<" #MT "," #MET "," #VT "," #ET ",1>")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_vcmp<MT,MET,VT,ET,2>))>(*this, lib, "cmp_lt", SideEffects::none, "das_vcmp<" #MT "," #MET "," #VT "," #ET ",2>")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_vcmp<MT,MET,VT,ET,3>))>(*this, lib, "cmp_le", SideEffects::none, "das_vcmp<" #MT "," #MET "," #VT "," #ET ",3>")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_vcmp<MT,MET,VT,ET,4>))>(*this, lib, "cmp_gt", SideEffects::none, "das_vcmp<" #MT "," #MET "," #VT "," #ET ",4>")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_vcmp<MT,MET,VT,ET,5>))>(*this, lib, "cmp_ge", SideEffects::none, "das_vcmp<" #MT "," #MET "," #VT "," #ET ",5>")->args({"a","b"}); \
    addExternInline<DAS_BIND_FUN((das_vselect<MT,VT>))>(*this, lib, "select", SideEffects::none, "das_vselect<" #MT "," #VT ">")->args({"mask","a","b"});
        ADD_VCMP(float2, float, int2, int32_t)
        ADD_VCMP(int2, int32_t, int2, int32_t)
        ADD_VCMP(uint2, uint32_t, uint2, uint32_t)
        ADD_VCMP(float3, float, int3, int32_t)
        ADD_VCMP(int3, int32_t, int3, int32_t)
        ADD_VCMP(uint3, uint32_t, uint3, uint32_t)
        ADD_VCMP(float4, float, int4, int32_t)
        ADD_VCMP(int4, int32_t, int4, int32_t)
        ADD_VCMP(uint4, uint32_t, uint4, uint32_t)
        ADD_VCMP(half2, float16_t, short2, int16_t)
        ADD_VCMP(short2, int16_t, short2, int16_t)
        ADD_VCMP(ushort2, uint16_t, ushort2, uint16_t)
        ADD_VCMP(half3, float16_t, short3, int16_t)
        ADD_VCMP(short3, int16_t, short3, int16_t)
        ADD_VCMP(ushort3, uint16_t, ushort3, uint16_t)
        ADD_VCMP(half4, float16_t, short4, int16_t)
        ADD_VCMP(short4, int16_t, short4, int16_t)
        ADD_VCMP(ushort4, uint16_t, ushort4, uint16_t)
        ADD_VCMP(half8, float16_t, short8, int16_t)
        ADD_VCMP(short8, int16_t, short8, int16_t)
        ADD_VCMP(ushort8, uint16_t, ushort8, uint16_t)
        ADD_VCMP(byte2, int8_t, byte2, int8_t)
        ADD_VCMP(ubyte2, uint8_t, ubyte2, uint8_t)
        ADD_VCMP(byte3, int8_t, byte3, int8_t)
        ADD_VCMP(ubyte3, uint8_t, ubyte3, uint8_t)
        ADD_VCMP(byte4, int8_t, byte4, int8_t)
        ADD_VCMP(ubyte4, uint8_t, ubyte4, uint8_t)
        ADD_VCMP(byte8, int8_t, byte8, int8_t)
        ADD_VCMP(ubyte8, uint8_t, ubyte8, uint8_t)
        ADD_VCMP(byte16, int8_t, byte16, int8_t)
        ADD_VCMP(ubyte16, uint8_t, ubyte16, uint8_t)
        ADD_VCMP(vfloat8, float, vint8, int32_t)
        ADD_VCMP(vint8, int32_t, vint8, int32_t)
        ADD_VCMP(vuint8, uint32_t, vuint8, uint32_t)
        ADD_VCMP(vfloat16, float, vint16, int32_t)
        ADD_VCMP(vint16, int32_t, vint16, int32_t)
        ADD_VCMP(vuint16, uint32_t, vuint16, uint32_t)
        ADD_VCMP(byte32, int8_t, byte32, int8_t)
        ADD_VCMP(ubyte32, uint8_t, ubyte32, uint8_t)
        ADD_VCMP(byte64, int8_t, byte64, int8_t)
        ADD_VCMP(ubyte64, uint8_t, ubyte64, uint8_t)
        ADD_VCMP(short16, int16_t, short16, int16_t)
        ADD_VCMP(ushort16, uint16_t, ushort16, uint16_t)
        ADD_VCMP(half16, float16_t, short16, int16_t)
        ADD_VCMP(short32, int16_t, short32, int16_t)
        ADD_VCMP(ushort32, uint16_t, ushort32, uint16_t)
        ADD_VCMP(half32, float16_t, short32, int16_t)
#undef ADD_VCMP
#undef ADD_WLANE_INT
#undef ADD_WLANE_SIGN
#undef ADD_WLANE_CTORS
#undef ADD_WVEC_EXTERN
#undef ADD_SVEC_ARITH
#undef ADD_SVEC_BITOPS
#undef ADD_SVEC_CVT
#undef ADD_SVEC_CVT_SAT
#undef ADD_WVEC_FAMILY_8
#undef ADD_WVEC_FAMILY_16
    }
}

