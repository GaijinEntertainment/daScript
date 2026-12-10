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

#undef FUSION_OP2_RVALUE_RIGHT
#define FUSION_OP2_RVALUE_RIGHT(CTYPE,expr)     (v_ldu_x((const float *)(expr)))

    DAS_SIMNODE_CLASSES_BEGIN
    IMPLEMENT_OP2_NUMERIC_VEC(MulVecScal);
    IMPLEMENT_OP2_NUMERIC_VEC(DivVecScal);

#undef FUSION_OP2_RVALUE_RIGHT
#define FUSION_OP2_RVALUE_RIGHT(CTYPE,expr)     (das::fusionLoadVec<CTYPE>((const char *)(expr)))

#undef FUSION_OP2_RVALUE_LEFT
#define FUSION_OP2_RVALUE_LEFT(CTYPE,expr)      (v_ldu_x((const float *)(expr)))

    IMPLEMENT_OP2_NUMERIC_VEC(MulScalVec);
    IMPLEMENT_OP2_NUMERIC_VEC(DivScalVec);
    DAS_SIMNODE_CLASSES_END

    static constexpr FusionEntry fusionEntries_op2_scalar_vec[] = {
        REGISTER_OP2_NUMERIC_VEC(MulVecScal)
        REGISTER_OP2_NUMERIC_VEC(DivVecScal)
        REGISTER_OP2_NUMERIC_VEC(MulScalVec)
        REGISTER_OP2_NUMERIC_VEC(DivScalVec)
    };

    FUSION_TABLE(fusionTable_op2_scalar_vec, fusionEntries_op2_scalar_vec)
}

#endif

