#include "daScript/misc/platform.h"

#ifdef _MSC_VER
#pragma warning(disable:4505)
#endif

#include "simulate_fusion.h"

#if DAS_FUSION

#include <cstring>

#include "daScript/simulate/sim_policy.h"
#include "simulate_fusion_op2.h"
#include "daScript/simulate/simulate_visit_op.h"

namespace das {

    static __forceinline bool isFastCopyBytes(uint32_t s) {
        return s == 1 || s == 2 || (s > 0 && s <= 32 && (s & 3) == 0);
    }

    // copy reference
    //  &a = b
    struct FusionPoint_MiscCopyReference final : FusionPointOp2 {
        DAS_SIMNODE_CLASSES_BEGIN
        struct SimNode_CopyReferenceLocAny : SimNode_Op2Fusion {
            virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override {
                DAS_PROFILE_NODE
                char  ** pl = (char **)l.computeLocal(context);
                char * pr   = r.computeAnyPtr(context);
                *pl = pr;
                return v_zero();
            }
        };
        virtual SimNode * match(const SimNodeInfoLookup & info, SimNode *, SimNode * node_l, SimNode *, Context * context, bool & anyLeft, bool & anyRight) const override {
            if (false) {}
            else if ( is(info, node_l, "GetLocal" )) { anyRight = true; return context->code->makeNode<SimNode_CopyReferenceLocAny>();  }
            return nullptr;
        }
        virtual void set(SimNode_Op2Fusion * result, SimNode * node) const override {
            result->set("CopyReference",Type::none,node->debugInfo);
        }
        virtual SimNode * fuse(const SimNodeInfoLookup & info, SimNode * node, Context * context) const override {
            SimNode_CopyReference * crnode = static_cast<SimNode_CopyReference *>(node);
            return fuseOp2(info, node, crnode->l, crnode->r, context);
        }
    };

    struct SimNode_Op2FusionCopyRef : SimNode_Op2Fusion {
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            string name = op;
            name += getSimSourceName(l.type);
            name += getSimSourceName(r.type);
            vis.op(name.c_str());
            l.visit(vis);
            r.visit(vis);
            V_ARG(size);
            V_END();
        }
        uint32_t size;
    };

#define IMPLEMENT_OP2_COPYREF_NODE(COMPUTEL,COMPUTER) \
    template <int typeSize> \
    struct SimNode_CopyRefValueFixed_##COMPUTEL##_##COMPUTER : SimNode_Op2FusionCopyRef { \
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override { \
            DAS_PROFILE_NODE \
            auto pr = r.compute##COMPUTER(context); \
            auto pl = l.compute##COMPUTEL(context); \
            memcpy(pl, pr, typeSize); \
            return v_zero(); \
        } \
    }; \
    struct SimNode_CopyRefValue_##COMPUTEL##_##COMPUTER : SimNode_Op2FusionCopyRef { \
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override { \
            DAS_PROFILE_NODE \
            auto pr = r.compute##COMPUTER(context); \
            auto pl = l.compute##COMPUTEL(context); \
            memcpy(pl, pr, size); \
            return v_zero(); \
        } \
    };

#define MATCH_OP2_COPYREF_NODE(COMPUTEL,COMPUTER) \
    if (isFastCopyBytes(size)) { \
        return ccode.makeNodeUnrollNZ<SimNode_CopyRefValueFixed_##COMPUTEL##_##COMPUTER>(size); \
    } else { \
        return ccode.makeNode<SimNode_CopyRefValue_##COMPUTEL##_##COMPUTER>(); \
    }

#define MATCH_OP2_COPYREF_LEFT_ANY(NODENAME,COMPUTEL) \
    else if (is(info, node_l, NODENAME) ) { \
        anyRight = true; \
        MATCH_OP2_COPYREF_NODE(COMPUTEL,AnyPtr); \
    }

#define MATCH_OP2_COPYREF_RIGHT_ANY(NODENAME,COMPUTER) \
    else if (is(info, node_r, NODENAME) ) { \
        anyLeft = true; \
        MATCH_OP2_COPYREF_NODE(AnyPtr,COMPUTER); \
    }

#define MATCH_OP2_COPYREF(LNODENAME,RNODENAME,COMPUTEL,COMPUTER) \
    else if ( is2(info,node_l,node_r,LNODENAME,RNODENAME) ) { \
        MATCH_OP2_COPYREF_NODE(COMPUTEL,COMPUTER); \
    }

    // copy reference value
    //  *a = *b
    struct FusionPoint_MiscCopyRefValue final : FusionPointOp2 {
        IMPLEMENT_OP2_COPYREF_NODE(AnyPtr, AnyPtr);
        IMPLEMENT_OP2_COPYREF_NODE(Local, AnyPtr);
        IMPLEMENT_OP2_COPYREF_NODE(AnyPtr, Local);
        IMPLEMENT_OP2_COPYREF_NODE(Local, Local);
        IMPLEMENT_OP2_COPYREF_NODE(Local, ThisBlockArgumentRef);
        IMPLEMENT_OP2_COPYREF_NODE(Local, ArgumentRefOff);
        IMPLEMENT_OP2_COPYREF_NODE(CMResOfs, AnyPtr);
        IMPLEMENT_OP2_COPYREF_NODE(CMResOfs, Local);
        IMPLEMENT_OP2_COPYREF_NODE(CMResOfs, Argument);
        IMPLEMENT_OP2_COPYREF_NODE(AnyPtr, CMResOfs);
        IMPLEMENT_OP2_COPYREF_NODE(LocalRefOff, AnyPtr);
        IMPLEMENT_OP2_COPYREF_NODE(AnyPtr, LocalRefOff);
        IMPLEMENT_OP2_COPYREF_NODE(LocalRefOff, Local);
        IMPLEMENT_OP2_COPYREF_NODE(LocalRefOff, ArgumentRefOff);
        IMPLEMENT_OP2_COPYREF_NODE(ArgumentRefOff, Local);
        IMPLEMENT_OP2_COPYREF_NODE(ArgumentRef, Argument);
        IMPLEMENT_OP2_COPYREF_NODE(ArgumentRef, AnyPtr);
        IMPLEMENT_OP2_COPYREF_NODE(AnyPtr, ArgumentRef);
        DAS_SIMNODE_CLASSES_END
        virtual SimNode * match(const SimNodeInfoLookup & info, SimNode * node, SimNode * node_l, SimNode * node_r, Context * context, bool & anyLeft, bool & anyRight) const override {
            auto crnode = static_cast<SimNode_CopyRefValue *> (node);
            uint32_t size = crnode->size;
            auto & ccode = *(context->code);
            if (false) { }
            // *, *
            MATCH_OP2_COPYREF("GetLocal","GetLocal",Local,Local)
            MATCH_OP2_COPYREF("GetLocal","GetThisBlockArgument",Local,ThisBlockArgumentRef)
            MATCH_OP2_COPYREF("GetLocal","GetArgumentRefOff",Local,ArgumentRefOff)
            MATCH_OP2_COPYREF("GetLocalRefOff","GetLocal",LocalRefOff,Local)
            MATCH_OP2_COPYREF("GetLocalRefOff","GetArgumentRefOff",LocalRefOff,ArgumentRefOff)
            MATCH_OP2_COPYREF("GetCMResOfs","GetLocal",CMResOfs,Local)
            MATCH_OP2_COPYREF("GetCMResOfs","GetArgumentRef",CMResOfs,Argument)
            MATCH_OP2_COPYREF("GetArgumentRefOff","GetLocal",ArgumentRefOff,Local)
            MATCH_OP2_COPYREF("GetArgument","GetArgumentRef",ArgumentRef,Argument)
            // *, any
            MATCH_OP2_COPYREF_LEFT_ANY("GetLocal",Local)
            MATCH_OP2_COPYREF_LEFT_ANY("GetCMResOfs",CMResOfs)
            MATCH_OP2_COPYREF_LEFT_ANY("GetLocalRefOff",LocalRefOff)
            MATCH_OP2_COPYREF_LEFT_ANY("GetArgument",ArgumentRef)
            // any, *
            MATCH_OP2_COPYREF_RIGHT_ANY("GetLocal",Local)
            MATCH_OP2_COPYREF_RIGHT_ANY("GetCMResOfs",CMResOfs)
            MATCH_OP2_COPYREF_RIGHT_ANY("GetLocalRefOff",LocalRefOff)
            MATCH_OP2_COPYREF_RIGHT_ANY("GetArgument",ArgumentRef)
            // fallback
            else {
                if (isFastCopyBytes(size)) {
                    anyLeft = anyRight = true;
                    return ccode.makeNodeUnrollNZ<SimNode_CopyRefValueFixed_AnyPtr_AnyPtr>(size);
                }
            }
            return nullptr;
        }
        virtual void set(SimNode_Op2Fusion * result, SimNode * node) const override {
            auto opcresult = static_cast<SimNode_Op2FusionCopyRef *>(result);
            auto crnode = static_cast<SimNode_CopyRefValue *> (node);
            opcresult->set("CopyRefValue",Type::none,node->debugInfo);
            opcresult->size = crnode->size;
        }
        virtual SimNode * fuse(const SimNodeInfoLookup & info, SimNode * node, Context * context) const override {
            SimNode_CopyRefValue * crnode = static_cast<SimNode_CopyRefValue *>(node);
            return fuseOp2(info, node, crnode->l, crnode->r, context);
        }
    };

    static constexpr FusionEntry fusionEntries_misc_copy_reference[] = {
        FUSION_ENTRY("CopyReference","",FusionPoint_MiscCopyReference)
        FUSION_ENTRY("CopyRefValue","",FusionPoint_MiscCopyRefValue)
    };

    FUSION_TABLE(fusionTable_misc_copy_reference, fusionEntries_misc_copy_reference)
}

#endif

