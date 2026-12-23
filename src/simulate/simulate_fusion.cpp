#include "daScript/misc/platform.h"

#ifdef _MSC_VER
#pragma warning(disable:4505)
#endif

#include "simulate_fusion.h"
#include "daScript/simulate/simulate_fusion_hooks.h"
#include "daScript/simulate/sim_policy.h"
#include "daScript/simulate/simulate_visit_op.h"

#include <mutex>

namespace das {

    class SimNodeInfoLookup {
        struct Name {
            string      name;
            string      typeName;
            uint32_t            hash;
            uint32_t            source;
            mutable uint32_t    candidates;
        };
        struct NodeEntry {
            SimNode *   node;
            uint32_t    nameId;
            uint32_t    root;
        };
        struct RecentName {
            const char *    name;
            uint32_t        nameId;
            uint32_t        typeLength;
        };
        struct LastFind {
            SimNode *       node;
            uint32_t        nameId;
        };
        struct NameCollector : SimVisitor {
            NameCollector ( SimNodeInfoLookup & ni, SimNode * node ) : info(ni), thisNode(node) {}
            virtual void op ( const char * name, uint32_t, const string & typeName ) override {
                info.add(thisNode, name, typeName);
            }
            virtual void sub ( SimNode **, uint32_t, const char * ) override {}
            virtual SimNode * sub ( SimNode * node, const char * ) override { return node; }
            SimNodeInfoLookup & info;
            SimNode * thisNode;
        };
        static constexpr size_t         minSlots = 1024;
        static constexpr uint32_t       noName = ~0u;
        vector<Name>                    names;
        vector<uint32_t>                nameSlots = vector<uint32_t>(64, 0);
        vector<NodeEntry>               slots;
        uint32_t                        shift = 0;
        uint32_t                        used = 0;
        uint32_t                        root = 0;
        vector<const FusionEntry *>     candidateList = vector<const FusionEntry *>(1, nullptr);
        // caches below only make lookups faster
        mutable LastFind                lastFind[2] = {};
        RecentName                      recent[256] = {};
        uint32_t intern ( const char * name, const char * typeName, size_t typeLength ) {
            uint32_t hash = 2166136261u;
            const char * ch = name;
            for ( ; *ch; ++ch ) hash = (hash ^ uint8_t(*ch)) * 16777619u;
            size_t nameLength = size_t(ch - name);
            hash = (hash ^ uint8_t('<')) * 16777619u;
            for ( size_t i=0; i!=typeLength; ++i ) hash = (hash ^ uint8_t(typeName[i])) * 16777619u;
            size_t mask = nameSlots.size() - 1;
            size_t slot = hash & mask;
            for ( ; nameSlots[slot]; slot = (slot + 1) & mask ) {
                const auto & nm = names[nameSlots[slot] - 1];
                if ( nm.hash==hash && nm.name==name && nm.typeName==typeName ) return nameSlots[slot] - 1;
            }
            uint32_t id = uint32_t(names.size());
            names.push_back({string(name, nameLength), string(typeName, typeLength), hash, fusionSourceId(name), ~0u});
            nameSlots[slot] = id + 1;
            if ( names.size() * 2 > nameSlots.size() ) {
                nameSlots.assign(nameSlots.size() * 2, 0);
                mask = nameSlots.size() - 1;
                for ( uint32_t i=0, is=uint32_t(names.size()); i!=is; ++i ) {
                    size_t at = names[i].hash & mask;
                    while ( nameSlots[at] ) at = (at + 1) & mask;
                    nameSlots[at] = i + 1;
                }
            }
            return id;
        }
        uint32_t internRecent ( const char * name, const char * typeName, size_t typeLength ) {
            auto & rn = recent[((uintptr_t(name) >> 3) ^ (typeLength * 37) ^ (typeLength ? uint8_t(typeName[0]) : 0)) & 255];
            if ( rn.name==name && rn.typeLength==typeLength ) {
                const auto & nm = names[rn.nameId];
                if ( nm.name==name && memcmp(nm.typeName.c_str(), typeName, typeLength)==0 ) return rn.nameId;
            }
            rn = { name, intern(name, typeName, typeLength), uint32_t(typeLength) };
            return rn.nameId;
        }
        size_t slotOf ( SimNode * node ) const {
            size_t slot = (uint64_t(intptr_t(node)) * 0x9E3779B97F4A7C15ull) >> shift;
            while ( slots[slot].root==root && slots[slot].node!=node ) slot = (slot + 1) & (slots.size() - 1);
            return slot;
        }
        void resize ( size_t size ) {
            vector<NodeEntry> old(size, NodeEntry{nullptr, 0, 0});
            old.swap(slots);
            shift = 64 - das_ctz(uint32_t(size));
            for ( const auto & ne : old ) {
                if ( ne.root==root ) slots[slotOf(ne.node)] = ne;
            }
        }
        const Name * find ( SimNode * node ) const {
            uint32_t nameId = noName;
            if ( lastFind[0].node==node ) {
                nameId = lastFind[0].nameId;
            } else if ( lastFind[1].node==node ) {
                nameId = lastFind[1].nameId;
            } else {
                const auto & ne = slots[slotOf(node)];
                if ( ne.root==root ) nameId = ne.nameId;
                lastFind[1] = lastFind[0];
                lastFind[0] = { node, nameId };
            }
            return nameId!=noName ? &names[nameId] : nullptr;
        }
#if DAS_FUSION
        ___noinline void addCandidates ( const Name & nm );
#endif
    public:
        void startRoot () {
            root ++;
            used = 0;
            lastFind[0] = lastFind[1] = {};
            if ( slots.empty() ) resize(minSlots);
        }
        void add ( SimNode * node, const char * name, const string & typeName ) {
            uint32_t nameId = internRecent(name, typeName.c_str(), typeName.size());
            if ( lastFind[0].node==node || lastFind[1].node==node ) lastFind[0] = lastFind[1] = {};
            auto & ne = slots[slotOf(node)];
            bool isNew = ne.root!=root;
            ne = { node, nameId, root };
            if ( isNew && ++used * 2 > slots.size() ) resize(slots.size() * 2);
        }
        void collect ( SimNode * node ) {
            NameCollector collector(*this, node);
            node->visit(collector);
        }
        uint32_t sourceOf ( SimNode * node ) const {
            auto nm = find(node);
            return nm ? nm->source : 0;
        }
        bool find ( SimNode * node, const char * & name, const char * & typeName ) const {
            auto nm = find(node);
            if ( !nm ) return false;
            name = nm->name.c_str();
            typeName = nm->typeName.c_str();
            return true;
        }
#if DAS_FUSION
        const FusionEntry * const * candidates ( SimNode * node ) {
            auto nm = find(node);
            if ( !nm ) return candidateList.data();
            if ( nm->candidates==~0u ) addCandidates(*nm);
            return candidateList.data() + nm->candidates;
        }
#endif
    };

    uint32_t FusionPoint::sourceOf ( const SimNodeInfoLookup & info, SimNode * node ) {
        return info.sourceOf(node);
    }

    bool FusionPoint::is ( const SimNodeInfoLookup & info, SimNode * node, const char * name ) {
        const char * nodeName, * nodeType;
        return info.find(node, nodeName, nodeType) && strcmp(nodeName, name)==0;
    }

    bool FusionPoint::is2 ( const SimNodeInfoLookup & info, SimNode * lnode, SimNode * rnode, const char * lname, const char * rname ) {
        return is(info, lnode, lname) && is(info, rnode, rname);
    }

    bool FusionPoint::is ( const SimNodeInfoLookup & info, SimNode * node, const char * name, const char * typeName ) {
        const char * nodeName, * nodeType;
        return info.find(node, nodeName, nodeType) && strcmp(nodeName, name)==0 && strcmp(nodeType, typeName)==0;
    }

    static const char * const g_unknownSimSourceName = "???";

    static const char * simSourceNameAt ( int index ) {
        const char * name = getSimSourceName(SimSourceType(index));
        return strcmp(name, g_unknownSimSourceName)==0 ? nullptr : name;
    }

    static bool isSimSourceName ( const char * text ) {
        for ( int index=0; const char * name = simSourceNameAt(index); ++index ) {
            if ( strcmp(text, name)==0 ) return true;
        }
        return false;
    }

    bool FusionPoint::isFusedOp2 ( const SimNodeInfoLookup & info, SimNode * node, const char * op, const char * typeName ) {
        const char * nodeName, * nodeType;
        if ( !info.find(node, nodeName, nodeType) || strcmp(nodeType, typeName)!=0 ) return false;
        return isFusedOp2(info, node, op);
    }

    bool FusionPoint::isFusedOp2 ( const SimNodeInfoLookup & info, SimNode * node,
                                   const char * op ) {
        const char * name, * nodeType;
        if ( !info.find(node, name, nodeType) ) return false;
        size_t opLength = strlen(op);
        if ( strncmp(name, op, opLength)!=0 ) return false;
        const char * sources = name + opLength;
        for ( int index=0; const char * left = simSourceNameAt(index); ++index ) {
            size_t leftLength = strlen(left);
            if ( strncmp(sources, left, leftLength)==0 && isSimSourceName(sources + leftLength) ) return true;
        }
        return false;
    }

    namespace {
        struct FusionOpName {
            char        buf[256];
            uint32_t    n = 0;
            FusionOpName & operator << ( const char * str ) {
                size_t l = strlen(str);
                DAS_ASSERT(n + l < sizeof(buf));
                memcpy(buf + n, str, l + 1);
                n += uint32_t(l);
                return *this;
            }
        };
    }

    static const string & fusionTypeName ( Type baseType ) {
        static const vector<string> names = [] {
            vector<string> table(256);
            for ( int i=0; i!=256; ++i ) table[i] = das_to_string(Type(i));
            return table;
        }();
        return uint32_t(baseType) < names.size() ? names[baseType] : names[Type::none];
    }

    static void visitFusionOp ( SimVisitor & vis, const char * name, Type baseType, bool typed ) {
        if ( typed ) {
            vis.op(name, getTypeBaseSize(baseType), fusionTypeName(baseType));
        } else {
            vis.op(name);
        }
    }

    SimNode * SimNode_Op1Fusion::visit(SimVisitor & vis) {
        V_BEGIN();
        if ( vis.readsNames ) {
            FusionOpName name;
            name << op << getSimSourceName(subexpr.type);
            visitFusionOp(vis, name.buf, baseType, baseType!=Type::none && baseType!=Type::anyArgument);
        }
        subexpr.visit(vis);
        V_END();
    }

    SimNode * SimNode_Op2Fusion::visit(SimVisitor & vis) {
        V_BEGIN();
        if ( vis.readsNames ) {
            FusionOpName name;
            name << op << getSimSourceName(l.type) << getSimSourceName(r.type);
            visitFusionOp(vis, name.buf, baseType, baseType!=Type::none && baseType!=Type::anyArgument);
        }
        l.visit(vis);
        r.visit(vis);
        V_END();
    }

    SimNode * SimNode_Op2Fusion::visitIf ( SimVisitor & vis, SimNode * & if_true,
                                           SimNode * & if_false ) {
        V_BEGIN_CR();
        if ( vis.readsNames ) {
            FusionOpName name;
            name << "If" << op << (if_false ? "ThenElse" : "Then") << getSimSourceName(l.type) << getSimSourceName(r.type);
            visitFusionOp(vis, name.buf, baseType, baseType!=Type::none && baseType!=Type::anyArgument);
        }
        l.visit(vis);
        r.visit(vis);
        V_SUB(if_true);
        if ( if_false ) {
            V_SUB(if_false);
        }
        V_END();
    }

    SimNode * SimNode_Op2Index::visit(SimVisitor & vis) {
        V_BEGIN();
        if ( vis.readsNames ) {
            FusionOpName name;
            name << op << getSimSourceName(l.type) << getSimSourceName(r.type);
            visitFusionOp(vis, name.buf, baseType, baseType!=Type::none);
        }
        l.visit(vis);
        r.visit(vis);
        V_ARG(stride);
        V_ARG(offset);
        V_END();
    }

    SimNode * FusionPointOp1::fuseOp1(const SimNodeInfoLookup & info, SimNode * node, SimNode * node_x, Context * context) const {
        SimNode_Op1Fusion * result = (SimNode_Op1Fusion *) match(info,node,node_x,context);
        if (result) {
            set(result, node);
            result->subexpr = static_cast<SimNode_SourceBase *>(node_x)->subexpr;
            if ( node->rtti_node_isErrorMessage() ) {
                result->errorMessage = static_cast<SimNode_WithErrorMessage *>(node)->errorMessage;
            } else if ( node_x->rtti_node_isErrorMessage() ) {
                result->errorMessage = static_cast<SimNode_WithErrorMessage *>(node_x)->errorMessage;
            }
            return result;
        } else {
            return node;
        }
    }

    SimNode * FusionPointOp2::fuseOp2(const SimNodeInfoLookup & info, SimNode * node, SimNode * node_l, SimNode * node_r, Context * context) const {
        bool anyLeft = false, anyRight = false;
        SimNode_Op2Fusion * result = (SimNode_Op2Fusion *) match(info,node,node_l,node_r,context,anyLeft,anyRight);
        if ( result ) {
            set(result,node);
            if ( !anyLeft && node_l->rtti_node_isSourceBase() ) {
                result->l = static_cast<SimNode_SourceBase *>(node_l)->subexpr;
            } else {
                result->l.setSimNode(node_l);
            }
            if ( !anyRight && node_r->rtti_node_isSourceBase() ) {
                result->r = static_cast<SimNode_SourceBase *>(node_r)->subexpr;
            } else {
                result->r.setSimNode(node_r);
            }
            if ( node_l && node_l->rtti_node_isErrorMessage() ) {
                result->errorMessage = static_cast<SimNode_WithErrorMessage *>(node_l)->errorMessage;
            } else if ( node_r && node_r->rtti_node_isErrorMessage() ) {
                result->errorMessage = static_cast<SimNode_WithErrorMessage *>(node_r)->errorMessage;
            }
            return result;
        } else {
            return node;
        }
    }

    const char * getSimSourceName(SimSourceType st) {
        switch ( st ) {
        case SimSourceType::sSimNode:                          return "Any";
        case SimSourceType::sConstValue:                       return "Const";
        case SimSourceType::sCMResOff:                         return "Cmro";
        case SimSourceType::sBlockCMResOff:                    return "Bcmro";
        case SimSourceType::sLocal:                            return "Loc";
        case SimSourceType::sLocalRefOff:                      return "Locro";
        case SimSourceType::sArgument:                         return "Arg";
        case SimSourceType::sArgumentRef:                      return "Argr";
        case SimSourceType::sArgumentRefOff:                   return "Argro";
        case SimSourceType::sBlockArgument:                    return "Barg";
        case SimSourceType::sBlockArgumentRef:                 return "Bargr";
        case SimSourceType::sThisBlockArgument:                return "Tbarg";
        case SimSourceType::sThisBlockArgumentRef:             return "Tbargr";
        case SimSourceType::sGlobal:                           return "Glob";
        case SimSourceType::sShared:                           return "Shared";
        case SimSourceType::sGlobalMnh:                        return "GlobMnh";
        };
        return g_unknownSimSourceName;
    }

#if DAS_FUSION
    extern const FusionTable fusionTable_misc_copy_reference;
    extern const FusionTable fusionTable_op1;
    extern const FusionTable fusionTable_return;
    extern const FusionTable fusionTable_ptrfdr;
    extern const FusionTable fusionTable_if;
    extern const FusionTable fusionTable_op2;
    extern const FusionTable fusionTable_op2_set;
    extern const FusionTable fusionTable_op2_bool;
    extern const FusionTable fusionTable_op2_bin;
#if DAS_FUSION>=2
    extern const FusionTable fusionTable_op2_vec;
    extern const FusionTable fusionTable_op2_set_vec;
    extern const FusionTable fusionTable_op2_bool_vec;
    extern const FusionTable fusionTable_op2_bin_vec;
    extern const FusionTable fusionTable_op2_scalar_vec;
#endif
    extern const FusionTable fusionTable_at;
    extern const FusionTable fusionTable_at_array;
    extern const FusionTable fusionTable_tableindex;
    extern const FusionTable fusionTable_tablewithhash;
    extern const FusionTable fusionTable_call1;
    extern const FusionTable fusionTable_call2;
    extern const FusionTable fusionTable_widen;
#if DAS_FUSION>=2
    extern const FusionTable fusionTable_ptr_at;
#endif
#endif

#if DAS_FUSION
    static const FusionTable * const g_fusionTables[] = {
        &fusionTable_misc_copy_reference,
        &fusionTable_op1,
        &fusionTable_return,
        &fusionTable_ptrfdr,
        &fusionTable_if,
        &fusionTable_op2,
        &fusionTable_op2_set,
        &fusionTable_op2_bool,
        &fusionTable_op2_bin,
#if DAS_FUSION>=2
        &fusionTable_op2_vec,
        &fusionTable_op2_set_vec,
        &fusionTable_op2_bool_vec,
        &fusionTable_op2_bin_vec,
        &fusionTable_op2_scalar_vec,
#endif
        &fusionTable_at,
        &fusionTable_at_array,
        &fusionTable_tableindex,
        &fusionTable_tablewithhash,
        &fusionTable_call1,
        &fusionTable_call2,
        &fusionTable_widen,
#if DAS_FUSION>=2
        &fusionTable_ptr_at,
#endif
    };
#endif

#if DAS_FUSION
    static constexpr int g_fusionTableCount = int(sizeof(g_fusionTables) / sizeof(g_fusionTables[0]));
    static_assert(g_fusionTableCount <= 32, "fusion table mask is 32 bits");
    static uint32_t g_fusionTablesByBit[1024];

    void SimNodeInfoLookup::addCandidates ( const Name & nm ) {
        nm.candidates = uint32_t(candidateList.size());
        uint32_t tables = g_fusionTablesByBit[fusionFilterBit(nm.hash)];
        while ( tables ) {
            auto table = g_fusionTables[das_ctz(tables)];
            tables &= tables - 1;
            for ( uint32_t slot = nm.hash & table->mask; table->slots[slot].entry; slot = (slot + 1) & table->mask ) {
                if ( table->slots[slot].hash != nm.hash ) continue;
                const FusionEntry & fe = table->entries[table->slots[slot].entry - 1];
                if ( nm.name==fe.name && nm.typeName==fe.typeName ) candidateList.push_back(&fe);
            }
        }
        candidateList.push_back(nullptr);
    }
#endif

    struct SimFusion : SimVisitor {
        SimFusion ( Context * ctx, SimNodeInfoLookup & ni )
            : context(ctx), info(ni) {
        }
        virtual void preVisit ( SimNode * node ) override {
            thisNode = node;
        }
        virtual void op ( const char * name, uint32_t, const string & typeName ) override {
            info.add(thisNode, name, typeName);
        }
        virtual SimNode * visit ( SimNode * node ) override {
#if DAS_FUSION
            for ( ;; ) {
                SimNode * newNode = node;
                for ( auto c = info.candidates(node); *c && newNode==node; ++c ) {
                    newNode = (*c)->point->fuse(info, node, context);
                }
                if ( newNode==node ) break;
                node = newNode;
                info.collect(node);
            }
#endif
            return node;
        }
        Context * context = nullptr;
        SimNodeInfoLookup & info;
        SimNode * thisNode = nullptr;
    };

    void fusionContext ( Context & context, TextWriter &, bool enableFusion ) {
        if ( !enableFusion ) return;
        SimNodeInfoLookup info;
        auto fuseRoot = [&]( SimNode *& root ) {
            info.startRoot();
            SimFusion fuse(&context, info);
            root = root->visit(fuse);
        };
        for ( int g=0, gs=context.totalVariables; g!=gs; ++g ) {
            GlobalVariable * var = context.globalVariables + g;
            if ( var->init ) fuseRoot(var->init);
        }
        for ( int i=0, is=context.totalFunctions; i!=is; ++i ) {
            fuseRoot(context.getFunction(i)->code);
        }
    }
}

DAS_CC_API void register_fusion () {
    static std::once_flag fusionHooksOnce;
    std::call_once(fusionHooksOnce, [] {
#if DAS_FUSION
        for ( int t=0; t!=das::g_fusionTableCount; ++t ) {
            for ( int bit=0; bit!=1024; ++bit ) {
                if ( das::g_fusionTables[t]->filter[bit >> 6] & (uint64_t(1) << (bit & 63)) ) {
                    das::g_fusionTablesByBit[bit] |= 1u << t;
                }
            }
        }
#endif
        das::g_fusionContextFn = &das::fusionContext;
    });
}

extern "C" DAS_CC_API void jit_register_fusion () {
    register_fusion();
}

