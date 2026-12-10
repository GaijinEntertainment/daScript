#include "daScript/misc/platform.h"

#ifdef _MSC_VER
#pragma warning(disable:4505)
#endif

#include "simulate_fusion.h"

#if DAS_FUSION

#include "daScript/simulate/sim_policy.h"
#include "simulate_fusion_op2.h"
#include "simulate_fusion_if_cmp.h"

// fake DAS_NODE to support boolean eval
// src/simulate/ARCHITECTURE.md#if-over-compare
#undef DAS_NODE
#define DAS_NODE(TYPE,CTYPE)                                    \
    virtual bool evalBool ( das::Context & context ) override { \
        return compute(context);                                \
    }                                                           \
    virtual vec4f DAS_EVAL_ABI eval ( das::Context & context ) override {    \
        return cast<bool>::from(compute(context));              \
    }                                                           \
    virtual SimNode * fuseIf ( das::Context * context,          \
                               das::SimNode_IfTheElseAny * ifNode ) override { \
        return das::makeIfCmp(context, this, ifNode);           \
    }

namespace das {

    DAS_SIMNODE_CLASSES_BEGIN
    IMPLEMENT_OP2_WORKHORSE(Equ);
    IMPLEMENT_OP2_WORKHORSE(NotEqu);

    IMPLEMENT_OP2_ENUM(Equ);
    IMPLEMENT_OP2_ENUM(NotEqu);

    IMPLEMENT_OP2_NUMERIC(LessEqu);
    IMPLEMENT_OP2_NUMERIC(GtEqu);
    IMPLEMENT_OP2_NUMERIC(Gt);
    IMPLEMENT_OP2_NUMERIC(Less);
    DAS_SIMNODE_CLASSES_END

    static constexpr FusionEntry fusionEntries_op2_bool[] = {
        REGISTER_OP2_WORKHORSE(Equ)
        REGISTER_OP2_WORKHORSE(NotEqu)

        REGISTER_OP2_ENUM(Equ)
        REGISTER_OP2_ENUM(NotEqu)

        REGISTER_OP2_NUMERIC(LessEqu)
        REGISTER_OP2_NUMERIC(GtEqu)
        REGISTER_OP2_NUMERIC(Gt)
        REGISTER_OP2_NUMERIC(Less)
    };

    FUSION_TABLE(fusionTable_op2_bool, fusionEntries_op2_bool)
}

#endif

