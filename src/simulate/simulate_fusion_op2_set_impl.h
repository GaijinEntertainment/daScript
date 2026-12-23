#define MATCH_OP2_SET(OPNAME,LNODENAME,RNODENAME,COMPUTEL,COMPUTER) \
    else if ( source_l==FUSION_SOURCE_ID(LNODENAME) && source_r==FUSION_SOURCE_ID(RNODENAME) ) { \
        return ccode.makeNode<SimNode_##OPNAME##_##COMPUTEL##_##COMPUTER>(); \
    }

#define MATCH_OP2_SET_ANY(OPNAME,LNODENAME,COMPUTEL) \
    else if ( source_l==FUSION_SOURCE_ID(LNODENAME) ) { \
        anyRight = true; \
        return ccode.makeNode<SimNode_##OPNAME##_##COMPUTEL##_Any>(); \
    }

#undef IMPLEMENT_OP2_SET_NODES_MNH
#undef MATCH_OP2_SET_MNH
// src/simulate/ARCHITECTURE.md#global-by-hash-source
#ifdef FUSION_OP2_SET_GLOBAL_MNH
#if DAS_FUSION>=2
#define IMPLEMENT_OP2_SET_NODES_MNH(INLINE,OPNAME,TYPE,CTYPE) \
    IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,GlobalMnh,Local); \
    IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,GlobalMnh);
#define MATCH_OP2_SET_MNH(OPNAME) \
    MATCH_OP2_SET(OPNAME,"GetGlobalMnh","GetLocalR2V",GlobalMnh,Local) \
    MATCH_OP2_SET_ANY(OPNAME,"GetGlobalMnh",GlobalMnh)
#else
#define IMPLEMENT_OP2_SET_NODES_MNH(INLINE,OPNAME,TYPE,CTYPE) \
    IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,GlobalMnh);
#define MATCH_OP2_SET_MNH(OPNAME) \
    MATCH_OP2_SET_ANY(OPNAME,"GetGlobalMnh",GlobalMnh)
#endif
#else
#define IMPLEMENT_OP2_SET_NODES_MNH(INLINE,OPNAME,TYPE,CTYPE)
#define MATCH_OP2_SET_MNH(OPNAME)
#endif

#if DAS_FUSION>=2

//  a SetOPNAME b
#define IMPLEMENT_ANY_SETOP(INLINE,OPNAME,TYPE,CTYPE,RCTYPE) \
    struct FusionPoint_Set_##OPNAME##_##CTYPE final : FusionPointOp2 { \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,CMResOfs,Const); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,Global,Local); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,Local,Const); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,Local,Local); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,Local,LocalRefOff); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,LocalRefOff,LocalRefOff); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,LocalRefOff,Argument); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,LocalRefOff,Const); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,ArgumentRefOff,ArgumentRefOff); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,ArgumentRefOff,Local); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,ArgumentRef,Const); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,ArgumentRef,Argument); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,ArgumentRef,LocalRefOff); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,ArgumentRef,Local); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,ThisBlockArgumentRef,ThisBlockArgument); \
        IMPLEMENT_OP2_SET_NODE(INLINE,OPNAME,TYPE,CTYPE,ThisBlockArgumentRef,ThisBlockArgumentRef); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,Global); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,Local); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,CMResOfs); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,LocalRefOff); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,ArgumentRef); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,ArgumentRefOff); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,ThisBlockArgumentRef); \
        IMPLEMENT_OP2_SET_NODES_MNH(INLINE,OPNAME,TYPE,CTYPE) \
        virtual SimNode * match(const SimNodeInfoLookup & info, SimNode *, SimNode * node_l, SimNode * node_r, Context * context, bool & anyLeft, bool & anyRight) const override { \
            auto & ccode = *(context->code); \
            if ( !node_l || !node_r ) return nullptr; \
            const uint32_t source_l = sourceOf(info,node_l), source_r = sourceOf(info,node_r); \
            /* match op2 */ if ( !(source_l | source_r) ) { return nullptr; } \
            MATCH_OP2_SET(OPNAME,"GetCMResOfs","ConstValue",CMResOfs,Const) \
            MATCH_OP2_SET(OPNAME,"GetGlobal","GetLocalR2V",Global,Local) \
            MATCH_OP2_SET(OPNAME,"GetLocal","ConstValue",Local,Const) \
            MATCH_OP2_SET(OPNAME,"GetLocal","GetLocalR2V",Local,Local) \
            MATCH_OP2_SET(OPNAME,"GetLocal","GetLocalRefOffR2V",Local,LocalRefOff) \
            MATCH_OP2_SET(OPNAME,"GetLocalRefOff","GetLocalRefOffR2V",LocalRefOff,LocalRefOff) \
            MATCH_OP2_SET(OPNAME,"GetLocalRefOff","GetArgument",LocalRefOff,Argument) \
            MATCH_OP2_SET(OPNAME,"GetLocalRefOff","ConstValue",LocalRefOff,Const) \
            MATCH_OP2_SET(OPNAME,"GetArgumentRefOff","GetArgumentRefOffR2V",ArgumentRefOff,ArgumentRefOff) \
            MATCH_OP2_SET(OPNAME,"GetArgumentRefOff","GetLocalR2V",ArgumentRefOff,Local) \
            MATCH_OP2_SET(OPNAME,"GetArgument","ConstValue",ArgumentRef,Const) \
            MATCH_OP2_SET(OPNAME,"GetArgument","GetArgument",ArgumentRef,Argument) \
            MATCH_OP2_SET(OPNAME,"GetArgument","GetLocalRefOffR2V",ArgumentRef,LocalRefOff) \
            MATCH_OP2_SET(OPNAME,"GetArgument","GetLocalR2V",ArgumentRef,Local) \
            MATCH_OP2_SET(OPNAME,"GetThisBlockArgument","GetThisBlockArgument",ThisBlockArgumentRef,ThisBlockArgument) \
            MATCH_OP2_SET(OPNAME,"GetThisBlockArgument","GetThisBlockArgumentR2V",ThisBlockArgumentRef,ThisBlockArgumentRef) \
            MATCH_OP2_SET_ANY(OPNAME,"GetGlobal",Global) \
            MATCH_OP2_SET_ANY(OPNAME,"GetLocal",Local) \
            MATCH_OP2_SET_ANY(OPNAME,"GetCMResOfs",CMResOfs) \
            MATCH_OP2_SET_ANY(OPNAME,"GetLocalRefOff",LocalRefOff) \
            MATCH_OP2_SET_ANY(OPNAME,"GetArgument",ArgumentRef) \
            MATCH_OP2_SET_ANY(OPNAME,"GetArgumentRefOff",ArgumentRefOff) \
            MATCH_OP2_SET_ANY(OPNAME,"GetThisBlockArgument",ThisBlockArgumentRef) \
            MATCH_OP2_SET_MNH(OPNAME) \
            return nullptr; \
        } \
        virtual void set(SimNode_Op2Fusion * result, SimNode * node) const override { \
            result->set(#OPNAME,Type(ToBasicType<CTYPE>::type),node->debugInfo); \
            IMPLEMENT_OP2_SET_SETUP_NODE(result,node); \
        } \
        virtual SimNode * fuse(const SimNodeInfoLookup & info, SimNode * node, Context * context) const override { \
            return fuseOp2(info, node, FUSION_OP2_SUBEXPR_LEFT(CTYPE,node), FUSION_OP2_SUBEXPR_RIGHT(CTYPE,node), context); \
        } \
    };

#else

//  a SetOPNAME b
#define IMPLEMENT_ANY_SETOP(INLINE,OPNAME,TYPE,CTYPE,RCTYPE) \
    struct FusionPoint_Set_##OPNAME##_##CTYPE final : FusionPointOp2 { \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,Global); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,Local); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,CMResOfs); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,LocalRefOff); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,ArgumentRef); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,ArgumentRefOff); \
        IMPLEMENT_OP2_SET_NODE_ANY(INLINE,OPNAME,TYPE,CTYPE,ThisBlockArgumentRef); \
        IMPLEMENT_OP2_SET_NODES_MNH(INLINE,OPNAME,TYPE,CTYPE) \
        virtual SimNode * match(const SimNodeInfoLookup & info, SimNode *, SimNode * node_l, SimNode * node_r, Context * context, bool & anyLeft, bool & anyRight) const override { \
            auto & ccode = *(context->code); \
            if ( !node_l || !node_r ) return nullptr; \
            const uint32_t source_l = sourceOf(info,node_l), source_r = sourceOf(info,node_r); \
            /* match op2 */ if ( !(source_l | source_r) ) { return nullptr; } \
            MATCH_OP2_SET_ANY(OPNAME,"GetGlobal",Global) \
            MATCH_OP2_SET_ANY(OPNAME,"GetLocal",Local) \
            MATCH_OP2_SET_ANY(OPNAME,"GetCMResOfs",CMResOfs) \
            MATCH_OP2_SET_ANY(OPNAME,"GetLocalRefOff",LocalRefOff) \
            MATCH_OP2_SET_ANY(OPNAME,"GetArgument",ArgumentRef) \
            MATCH_OP2_SET_ANY(OPNAME,"GetArgumentRefOff",ArgumentRefOff) \
            MATCH_OP2_SET_ANY(OPNAME,"GetThisBlockArgument",ThisBlockArgumentRef) \
            MATCH_OP2_SET_MNH(OPNAME) \
            return nullptr; \
        } \
        virtual void set(SimNode_Op2Fusion * result, SimNode * node) const override { \
            result->set(#OPNAME,Type(ToBasicType<CTYPE>::type),node->debugInfo); \
            IMPLEMENT_OP2_SET_SETUP_NODE(result,node); \
        } \
        virtual SimNode * fuse(const SimNodeInfoLookup & info, SimNode * node, Context * context) const override { \
            return fuseOp2(info, node, FUSION_OP2_SUBEXPR_LEFT(CTYPE,node), FUSION_OP2_SUBEXPR_RIGHT(CTYPE,node), context); \
        } \
    };

#endif