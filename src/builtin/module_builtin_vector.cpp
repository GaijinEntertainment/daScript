#include "daScript/misc/platform.h"

#include "module_builtin.h"

#include "daScript/ast/ast_interop.h"
#include "daScript/simulate/simulate_nodes.h"
#include "daScript/ast/ast_policy_types.h"
#include "daScript/simulate/simulate_visit_op.h"
#include "daScript/simulate/sim_policy.h"

namespace das
{
    DEFINE_VECTOR_POLICY(float2);
    DEFINE_VECTOR_POLICY(float3);
    DEFINE_VECTOR_POLICY(float4);
    DEFINE_VECTOR_POLICY(int2);
    DEFINE_VECTOR_POLICY(int3);
    DEFINE_VECTOR_POLICY(int4);
    DEFINE_VECTOR_POLICY(uint2);
    DEFINE_VECTOR_POLICY(uint3);
    DEFINE_VECTOR_POLICY(uint4);

    // fp16 family — closed arithmetic via SimPolicy_HalfVec (promote-compute-narrow).
    // ==/!= stay on the wave-3 addEquNeqVal externs (address-bearing), so no BASIC set here.
#define DEFINE_FP16_VECTOR_POLICY(CTYPE)                \
    DEFINE_OP2_EVAL_NUMERIC_POLICY(CTYPE);              \
    DEFINE_OP2_EVAL_VECNUMERIC_POLICY(CTYPE);

    DEFINE_FP16_VECTOR_POLICY(half2);
    DEFINE_FP16_VECTOR_POLICY(half3);
    DEFINE_FP16_VECTOR_POLICY(half4);
    DEFINE_FP16_VECTOR_POLICY(half8);

    // scalar float16 — numeric + ordered comparisons (all through the generic vec4f
    // eval path: the typed-eval ABI has no fp16 slot)
    DEFINE_OP2_EVAL_NUMERIC_POLICY(float16_t);
    DEFINE_OP2_EVAL_ORDERED_POLICY(float16_t);

    DEFINE_OP2_EVAL_BASIC_POLICY(range);
    DEFINE_OP2_EVAL_BASIC_POLICY(urange);
    DEFINE_OP2_EVAL_BASIC_POLICY(range64);
    DEFINE_OP2_EVAL_BASIC_POLICY(urange64);

#define DEFINE_VECTOR_BIN_POLICY(CTYPE)                 \
    IMPLEMENT_OP2_EVAL_POLICY(BinAnd, CTYPE);           \
    IMPLEMENT_OP2_EVAL_POLICY(BinOr,  CTYPE);           \
    IMPLEMENT_OP2_EVAL_POLICY(BinXor, CTYPE);           \
    IMPLEMENT_OP2_EVAL_POLICY(BinShl, CTYPE);           \
    IMPLEMENT_OP2_EVAL_POLICY(BinShr, CTYPE);           \
    IMPLEMENT_OP2_EVAL_SET_POLICY(SetBinAnd, CTYPE);    \
    IMPLEMENT_OP2_EVAL_SET_POLICY(SetBinOr,  CTYPE);    \
    IMPLEMENT_OP2_EVAL_SET_POLICY(SetBinXor, CTYPE);    \
    IMPLEMENT_OP2_EVAL_SET_POLICY(SetBinShl, CTYPE);    \
    IMPLEMENT_OP2_EVAL_SET_POLICY(SetBinShr, CTYPE);

    DEFINE_VECTOR_BIN_POLICY(int2);
    DEFINE_VECTOR_BIN_POLICY(int3);
    DEFINE_VECTOR_BIN_POLICY(int4);
    DEFINE_VECTOR_BIN_POLICY(uint2);
    DEFINE_VECTOR_BIN_POLICY(uint3);
    DEFINE_VECTOR_BIN_POLICY(uint4);

    // built-in numeric types
    template <typename TT>
    void addFunctionVecBit(Module & mod, const ModuleLibrary & lib) {
        //                                     policy              ret   arg1 arg2    name
     // mod.addFunction( (new BuiltInFn<Sim_BinNot<TT>,     TT,   TT>("~",      lib)) );
        mod.addFunction( (new BuiltInFn<Sim_BinAnd<TT>,     TT,   TT,  TT>("&",      lib, "BinAnd")) );
        mod.addFunction( (new BuiltInFn<Sim_BinOr<TT>,      TT,   TT,  TT>("|",      lib, "BinOr")) );
        mod.addFunction( (new BuiltInFn<Sim_BinXor<TT>,     TT,   TT,  TT>("^",      lib, "BinXor")) );
        mod.addFunction( (new BuiltInFn<Sim_BinShl<TT>,     TT,   TT,  int32_t>("<<",     lib, "BinShl")) );
        mod.addFunction( (new BuiltInFn<Sim_BinShr<TT>,     TT,   TT,  int32_t>(">>",     lib, "BinShr")) );
        mod.addFunction( (new BuiltInFn<Sim_SetBinAnd<TT>,  void, TT&, TT>("&=",     lib, "SetBinAnd"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (new BuiltInFn<Sim_SetBinOr<TT>,   void, TT&, TT>("|=",     lib, "SetBinOr"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (new BuiltInFn<Sim_SetBinXor<TT>,  void, TT&, TT>("^=",     lib, "SetBinXor"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (new BuiltInFn<Sim_SetBinShl<TT>,  void, TT&, int32_t>("<<=",    lib, "SetBinShl"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (new BuiltInFn<Sim_SetBinShr<TT>,  void, TT&, int32_t>(">>=",    lib, "SetBinShr"))
                        ->setSideEffects(SideEffects::modifyArgument) );
    }

    // include/daScript/simulate/ARCHITECTURE_WIDE_VECTORS.md#wide-operations
    template <typename ET, bool isFloat = std::is_floating_point<ET>::value>
    struct WideWrap { typedef typename std::make_unsigned<ET>::type type; };

    template <typename ET>
    struct WideWrap<ET,true> { typedef ET type; };

    template <typename ET>
    struct WideLanes {
        typedef typename WideWrap<ET>::type WT;
        static __forceinline void Add ( ET * a, const ET * b, int n, Context &, LineInfo * ) {
            for ( int i=0; i!=n; ++i ) a[i] = ET(WT(a[i]) + WT(b[i]));
        }
        static __forceinline void Sub ( ET * a, const ET * b, int n, Context &, LineInfo * ) {
            for ( int i=0; i!=n; ++i ) a[i] = ET(WT(a[i]) - WT(b[i]));
        }
        static __forceinline void Mul ( ET * a, const ET * b, int n, Context &, LineInfo * ) {
            for ( int i=0; i!=n; ++i ) a[i] = ET(WT(a[i]) * WT(b[i]));
        }
        static __forceinline void Div ( ET * a, const ET * b, int n, Context & context, LineInfo * at ) {
            if constexpr ( !std::is_floating_point<ET>::value ) {
                for ( int i=0; i!=n; ++i ) {
                    if ( b[i]==0 ) context.throw_error_at(at, "division by zero");
                    if constexpr ( std::is_signed<ET>::value ) {
                        if ( a[i]==std::numeric_limits<ET>::min() && b[i]==ET(-1) ) context.throw_error_at(at, "division overflow");
                    }
                }
            }
            for ( int i=0; i!=n; ++i ) a[i] = a[i] / b[i];
        }
        static __forceinline void Unm ( ET * a, int n ) {
            if constexpr ( std::is_floating_point<ET>::value ) {
                for ( int i=0; i!=n; ++i ) a[i] = -a[i];
            } else {
                for ( int i=0; i!=n; ++i ) a[i] = ET(WT(0) - WT(a[i]));
            }
        }
    };

#define DEFINE_WIDE_OP2(CALL)                                                               \
    template <typename VT, typename ET>                                                     \
    struct SimNode_Wide##CALL : SimNode_Op2 {                                               \
        SimNode_Wide##CALL ( const LineInfo & at ) : SimNode_Op2(at) {}                     \
        virtual SimNode * visit ( SimVisitor & vis ) override {                             \
            return visitOp2(vis, #CALL "Wide", sizeof(VT), typeName<VT>::name());           \
        }                                                                                   \
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override {                    \
            throwWideThroughEval(context, debugInfo); \
        }                                                                                   \
        virtual void evalTo ( Context & context, char * dst ) override {                    \
            DAS_PROFILE_NODE                                                                \
            VT rv;                                                                          \
            l->evalTo(context, dst);                                                        \
            r->evalTo(context, (char *) &rv);                                               \
            WideLanes<ET>::CALL((ET *) dst, rv.s, int(sizeof(VT)/sizeof(ET)), context, &debugInfo); \
        }                                                                                   \
    };

    DEFINE_WIDE_OP2(Add)
    DEFINE_WIDE_OP2(Sub)
    DEFINE_WIDE_OP2(Mul)
    DEFINE_WIDE_OP2(Div)
#undef DEFINE_WIDE_OP2

    template <typename VT, typename ET>
    struct SimNode_WideUnm : SimNode_Op1 {
        SimNode_WideUnm ( const LineInfo & at ) : SimNode_Op1(at) {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            return visitOp1(vis, "UnmWide", sizeof(VT), typeName<VT>::name());
        }
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override {
            throwWideThroughEval(context, debugInfo);
        }
        virtual void evalTo ( Context & context, char * dst ) override {
            DAS_PROFILE_NODE
            x->evalTo(context, dst);
            WideLanes<ET>::Unm((ET *) dst, int(sizeof(VT)/sizeof(ET)));
        }
    };

    template <typename VT, bool EQUAL>
    struct SimNode_WideEqu : SimNode_Op2 {
        DAS_BOOL_NODE;
        SimNode_WideEqu ( const LineInfo & at ) : SimNode_Op2(at) {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            return visitOp2(vis, EQUAL ? "EquWide" : "NotEquWide", sizeof(VT), typeName<VT>::name());
        }
        __forceinline bool compute ( Context & context ) {
            DAS_PROFILE_NODE
            VT lv, rv;
            l->evalTo(context, (char *) &lv);
            r->evalTo(context, (char *) &rv);
            return (lv==rv)==EQUAL;
        }
    };

    template <typename VT, typename ET>
    void addFunctionWide ( Module & mod, const ModuleLibrary & lib ) {
        mod.addFunction( (new BuiltInFn<SimNode_WideEqu<VT,true>,  bool, const VT, const VT>("==", lib, "Equ")) );
        mod.addFunction( (new BuiltInFn<SimNode_WideEqu<VT,false>, bool, const VT, const VT>("!=", lib, "NotEqu")) );
        mod.addFunction( (new BuiltInFn<SimNode_WideAdd<VT,ET>, VT, VT, VT>("+", lib, "Add")) );
        mod.addFunction( (new BuiltInFn<SimNode_WideSub<VT,ET>, VT, VT, VT>("-", lib, "Sub")) );
        mod.addFunction( (new BuiltInFn<SimNode_WideMul<VT,ET>, VT, VT, VT>("*", lib, "Mul")) );
        mod.addFunction( divisionMayRaise<VT>(new BuiltInFn<SimNode_WideDiv<VT,ET>, VT, VT, VT>("/", lib, "Div")) );
        mod.addFunction( (new BuiltInFn<SimNode_WideUnm<VT,ET>, VT, VT>("-", lib, "Unm")) );
    }

    void Module_BuiltIn::addVectorTypes(ModuleLibrary & lib) {
        // float2
        addFunctionBasic<float2>(*this,lib);
        addFunctionNumeric<float2>(*this,lib);
        addFunctionVecNumeric<float2,float>(*this,lib);
        // float3
        addFunctionBasic<float3>(*this,lib);
        addFunctionNumeric<float3>(*this,lib);
        addFunctionVecNumeric<float3, float>(*this,lib);
        // float4
        addFunctionBasic<float4>(*this,lib);
        addFunctionNumeric<float4>(*this,lib);
        addFunctionVecNumeric<float4, float>(*this,lib);
        // int2
        addFunctionBasic<int2>(*this,lib);
        addFunctionNumeric<int2>(*this,lib);
        addFunctionVecNumeric<int2, int32_t>(*this,lib);
        addFunctionVecBit<int2>(*this,lib);
        // int3
        addFunctionBasic<int3>(*this,lib);
        addFunctionNumeric<int3>(*this,lib);
        addFunctionVecNumeric<int3, int32_t>(*this,lib);
        addFunctionVecBit<int3>(*this,lib);
        // int4
        addFunctionBasic<int4>(*this,lib);
        addFunctionNumeric<int4>(*this,lib);
        addFunctionVecNumeric<int4,int32_t>(*this,lib);
        addFunctionVecBit<int4>(*this,lib);
        // uint2
        addFunctionBasic<uint2>(*this,lib);
        addFunctionNumeric<uint2>(*this,lib);
        addFunctionVecNumeric<uint2, uint32_t>(*this,lib);
        addFunctionVecBit<uint2>(*this,lib);
        // uint3
        addFunctionBasic<uint3>(*this,lib);
        addFunctionNumeric<uint3>(*this,lib);
        addFunctionVecNumeric<uint3,uint32_t>(*this,lib);
        addFunctionVecBit<uint3>(*this,lib);
        // uint4
        addFunctionBasic<uint4>(*this,lib);
        addFunctionNumeric<uint4>(*this,lib);
        addFunctionVecNumeric<uint4, uint32_t>(*this,lib);
        addFunctionVecBit<uint4>(*this,lib);
        // range
        addFunctionBasic<range>(*this,lib);
        // urange
        addFunctionBasic<urange>(*this,lib);
        // range64
        addFunctionBasic<range64>(*this,lib);
        // urange64
        addFunctionBasic<urange64>(*this,lib);
        // fp16 family — closed arithmetic (a*b+c on half4 yields half4); equality came
        // with the storage wave (addEquNeqVal externs), so no addFunctionBasic here
        addFunctionNumeric<half2>(*this,lib);
        addFunctionVecNumeric<half2,float16_t>(*this,lib);
        addFunctionNumeric<half3>(*this,lib);
        addFunctionVecNumeric<half3,float16_t>(*this,lib);
        addFunctionNumeric<half4>(*this,lib);
        addFunctionVecNumeric<half4,float16_t>(*this,lib);
        addFunctionNumeric<half8>(*this,lib);
        addFunctionVecNumeric<half8,float16_t>(*this,lib);
        // scalar float16 — numeric + ordered comparisons
        addFunctionNumeric<float16_t>(*this,lib);
        addFunctionOrdered<float16_t>(*this,lib);
        addFunctionWide<vfloat8,float>(*this,lib);
        addFunctionWide<vfloat16,float>(*this,lib);
        addFunctionWide<vint8,int32_t>(*this,lib);
        addFunctionWide<vint16,int32_t>(*this,lib);
        addFunctionWide<vuint8,uint32_t>(*this,lib);
        addFunctionWide<vuint16,uint32_t>(*this,lib);
    }
}
