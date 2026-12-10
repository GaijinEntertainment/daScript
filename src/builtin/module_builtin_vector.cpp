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
     // mod.addFunction( (makeBuiltInFn<Sim_BinNot<TT>,     TT,   TT>("~",      lib)) );
        mod.addFunction( (makeBuiltInFn<Sim_BinAnd<TT>,     TT,   TT,  TT>("&",      lib, "BinAnd")) );
        mod.addFunction( (makeBuiltInFn<Sim_BinOr<TT>,      TT,   TT,  TT>("|",      lib, "BinOr")) );
        mod.addFunction( (makeBuiltInFn<Sim_BinXor<TT>,     TT,   TT,  TT>("^",      lib, "BinXor")) );
        mod.addFunction( (makeBuiltInFn<Sim_BinShl<TT>,     TT,   TT,  int32_t>("<<",     lib, "BinShl")) );
        mod.addFunction( (makeBuiltInFn<Sim_BinShr<TT>,     TT,   TT,  int32_t>(">>",     lib, "BinShr")) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinAnd<TT>,  void, TT&, TT>("&=",     lib, "SetBinAnd"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinOr<TT>,   void, TT&, TT>("|=",     lib, "SetBinOr"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinXor<TT>,  void, TT&, TT>("^=",     lib, "SetBinXor"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinShl<TT>,  void, TT&, int32_t>("<<=",    lib, "SetBinShl"))
                        ->setSideEffects(SideEffects::modifyArgument) );
        mod.addFunction( (makeBuiltInFn<Sim_SetBinShr<TT>,  void, TT&, int32_t>(">>=",    lib, "SetBinShr"))
                        ->setSideEffects(SideEffects::modifyArgument) );
    }

    // include/daScript/simulate/ARCHITECTURE_WIDE_VECTORS.md#wide-operations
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
    DAS_SIMNODE_CLASSES_END

    template <typename VT, typename ET>
    void addFunctionWide ( Module & mod, const ModuleLibrary & lib ) {
        mod.addFunction( (makeBuiltInFn<SimNode_WideEqu<VT,true>,  bool, const VT, const VT>("==", lib, "Equ")) );
        mod.addFunction( (makeBuiltInFn<SimNode_WideEqu<VT,false>, bool, const VT, const VT>("!=", lib, "NotEqu")) );
        mod.addFunction( (makeBuiltInFn<SimNode_WideAdd<VT,ET>, VT, VT, VT>("+", lib, "Add")) );
        mod.addFunction( (makeBuiltInFn<SimNode_WideSub<VT,ET>, VT, VT, VT>("-", lib, "Sub")) );
        mod.addFunction( (makeBuiltInFn<SimNode_WideMul<VT,ET>, VT, VT, VT>("*", lib, "Mul")) );
        mod.addFunction( divisionMayRaise<VT>(makeBuiltInFn<SimNode_WideDiv<VT,ET>, VT, VT, VT>("/", lib, "Div")) );
        mod.addFunction( (makeBuiltInFn<SimNode_WideUnm<VT,ET>, VT, VT>("-", lib, "Unm")) );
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
        // include/daScript/simulate/ARCHITECTURE_WIDE_VECTORS.md#wide-operations
#define ADD_WIDE_OP(VT, ET, FORM, OP, NAME, EFFECTS, FIRST, SECOND) \
        addExternInline<DAS_BIND_FUN((FORM<VT,WideLanes<ET>::OP>))>(*this, lib, NAME, SideEffects::EFFECTS, \
            #FORM "<" #VT ",WideLanes<" #ET ">::" #OP ">")->args({FIRST, SECOND, "context", "at"})
#define ADD_WIDE_VS(VT, ET, OP, NAME)      ADD_WIDE_OP(VT, ET, wide_op_scalar, OP, NAME, none, "a", "s")
#define ADD_WIDE_SV(VT, ET, OP, NAME)      ADD_WIDE_OP(VT, ET, wide_scalar_op, OP, NAME, none, "s", "b")
#define ADD_WIDE_SET(VT, ET, OP, NAME)     ADD_WIDE_OP(VT, ET, wide_set_op, OP, NAME, modifyArgument, "a", "b")
#define ADD_WIDE_SET_S(VT, ET, OP, NAME)   ADD_WIDE_OP(VT, ET, wide_set_op_scalar, OP, NAME, modifyArgument, "a", "s")
#define ADD_WIDE_OPS(VT, ET) \
        addFunctionWide<VT,ET>(*this,lib); \
        ADD_WIDE_VS(VT, ET, Mul, "*"); \
        ADD_WIDE_SV(VT, ET, Mul, "*"); \
        divisionMayRaise<VT>(ADD_WIDE_VS(VT, ET, Div, "/")); \
        divisionMayRaise<VT>(ADD_WIDE_SV(VT, ET, Div, "/")); \
        ADD_WIDE_SET(VT, ET, Add, "+="); \
        ADD_WIDE_SET(VT, ET, Sub, "-="); \
        ADD_WIDE_SET(VT, ET, Mul, "*="); \
        divisionMayRaise<VT>(ADD_WIDE_SET(VT, ET, Div, "/=")); \
        ADD_WIDE_SET_S(VT, ET, Mul, "*="); \
        divisionMayRaise<VT>(ADD_WIDE_SET_S(VT, ET, Div, "/=")); \
        addExternInline<DAS_BIND_FUN((wide_bits<VT,VT>))>(*this, lib, "+", SideEffects::none, \
            "wide_bits<" #VT "," #VT ">")->arg("a");
        ADD_WIDE_OPS(vfloat8, float)
        ADD_WIDE_OPS(vfloat16, float)
        ADD_WIDE_OPS(vint8, int32_t)
        ADD_WIDE_OPS(vint16, int32_t)
        ADD_WIDE_OPS(vuint8, uint32_t)
        ADD_WIDE_OPS(vuint16, uint32_t)
#undef ADD_WIDE_OPS
#undef ADD_WIDE_SET_S
#undef ADD_WIDE_SET
#undef ADD_WIDE_SV
#undef ADD_WIDE_VS
#undef ADD_WIDE_OP
    }
}
