#include "daScript/misc/platform.h"

#ifdef _MSC_VER
#pragma warning(disable:4505)
#endif

#include "simulate_fusion.h"

#if DAS_FUSION>=2

#include "daScript/simulate/sim_policy.h"
#include "simulate_fusion_op2.h"
#include "simulate_fusion_op2_vec_settings.h"

// fake DAS_NODE to support regular eval
#undef DAS_NODE
#define DAS_NODE(TYPE,CTYPE)                                    \
    virtual vec4f DAS_EVAL_ABI eval ( das::Context & context ) override {    \
        return compute(context);                                \
    }

namespace das {

    DAS_SIMNODE_CLASSES_BEGIN
    IMPLEMENT_OP2_NUMERIC_VEC(Add);
    IMPLEMENT_OP2_NUMERIC_VEC(Sub);
    IMPLEMENT_OP2_NUMERIC_VEC(Div);
    IMPLEMENT_OP2_NUMERIC_VEC(Mod);
    IMPLEMENT_OP2_NUMERIC_VEC(Mul);
    DAS_SIMNODE_CLASSES_END

    static constexpr FusionEntry fusionEntries_op2_vec[] = {
        REGISTER_OP2_NUMERIC_VEC(Add)
        REGISTER_OP2_NUMERIC_VEC(Sub)
        REGISTER_OP2_NUMERIC_VEC(Div)
        REGISTER_OP2_NUMERIC_VEC(Mod)
        REGISTER_OP2_NUMERIC_VEC(Mul)
    };

    FUSION_TABLE(fusionTable_op2_vec, fusionEntries_op2_vec)
}

#endif

