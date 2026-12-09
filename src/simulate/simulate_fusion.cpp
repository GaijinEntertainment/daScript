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

    SimNodeInfoLookup::SimNodeInfoLookup () {
        text.resize(1024);
        textSize = 1;
        nameSlots.assign(64, 0);
        intern("", "", 0);
    }

    uint32_t SimNodeInfoLookup::addText ( const char * str, size_t length ) {
        if ( !length ) return 0;
        if ( textSize + length + 1 > text.size() ) text.resize(das::max(size_t(text.size()) * 2, size_t(textSize + length + 1)));
        uint32_t offset = textSize;
        memcpy(text.data() + offset, str, length + 1);
        textSize += uint32_t(length + 1);
        return offset;
    }

    uint32_t SimNodeInfoLookup::intern ( const char * name, const char * typeName, size_t typeLength ) {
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
            if ( nm.hash==hash && strcmp(str(nm.name), name)==0 && strcmp(str(nm.typeName), typeName)==0 ) return nameSlots[slot] - 1;
        }
        uint32_t id = uint32_t(names.size());
        uint32_t nameOffset = addText(name, nameLength);
        names.push_back({nameOffset, addText(typeName, typeLength), hash});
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

    void SimNodeInfoLookup::build () {
        size_t size = 8;
        shift = 61;
        while ( size < collected.size() * 2 ) { size <<= 1; shift--; }
        slots.assign(size, SimNodeInfo{nullptr, 0});
        lastNode[0] = lastNode[1] = nullptr;
        for ( auto & ni : collected ) {
            size_t slot = (uint64_t(intptr_t(ni.node)) * 0x9E3779B97F4A7C15ull) >> shift;
            while ( slots[slot].node && slots[slot].node!=ni.node ) slot = (slot + 1) & (size - 1);
            slots[slot] = ni;
        }
    }

    bool FusionPoint::is ( const SimNodeInfoLookup & info, SimNode * node, const char * name ) {
        auto it = info.find(node);
        if ( !it ) return false;
        return SimNodeInfoLookup::same(info.str(it->name), name);
    }

    bool FusionPoint::is2 ( const SimNodeInfoLookup & info, SimNode * lnode, SimNode * rnode, const char * lname, const char * rname ) {
        auto itl = info.find(lnode);
        if ( !itl || !SimNodeInfoLookup::same(info.str(itl->name), lname) ) return false;
        auto itr = info.find(rnode);
        if ( !itr || !SimNodeInfoLookup::same(info.str(itr->name), rname) ) return false;
        return true;
    }

    bool FusionPoint::is ( const SimNodeInfoLookup & info, SimNode * node, const char * name, const char * typeName ) {
        auto it = info.find(node);
        if ( !it ) return false;
        return SimNodeInfoLookup::same(info.str(it->name), name) && SimNodeInfoLookup::same(info.str(it->typeName), typeName);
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
        auto it = info.find(node);
        if ( !it || strcmp(info.str(it->typeName), typeName)!=0 ) return false;
        return isFusedOp2(info, node, op);
    }

    bool FusionPoint::isFusedOp2 ( const SimNodeInfoLookup & info, SimNode * node,
                                   const char * op ) {
        auto it = info.find(node);
        if ( !it ) return false;
        size_t opLength = strlen(op);
        const char * name = info.str(it->name);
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
        FusionOpName name;
        name << op << getSimSourceName(subexpr.type);
        visitFusionOp(vis, name.buf, baseType, baseType!=Type::none && baseType!=Type::anyArgument);
        subexpr.visit(vis);
        V_END();
    }

    SimNode * SimNode_Op2Fusion::visit(SimVisitor & vis) {
        V_BEGIN();
        FusionOpName name;
        name << op << getSimSourceName(l.type) << getSimSourceName(r.type);
        visitFusionOp(vis, name.buf, baseType, baseType!=Type::none && baseType!=Type::anyArgument);
        l.visit(vis);
        r.visit(vis);
        V_END();
    }

    SimNode * SimNode_Op2Fusion::visitIf ( SimVisitor & vis, SimNode * & if_true,
                                           SimNode * & if_false ) {
        V_BEGIN_CR();
        FusionOpName name;
        name << "If" << op << (if_false ? "ThenElse" : "Then") << getSimSourceName(l.type) << getSimSourceName(r.type);
        visitFusionOp(vis, name.buf, baseType, baseType!=Type::none && baseType!=Type::anyArgument);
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
        FusionOpName name;
        name << op << getSimSourceName(l.type) << getSimSourceName(r.type);
        visitFusionOp(vis, name.buf, baseType, baseType!=Type::none);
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

    struct SimNodeCollector : SimVisitor {
        SimNodeCollector ( SimNodeInfoLookup & ni ) : info(ni) {}
        virtual void preVisit ( SimNode * node ) override {
            thisNode = node;
        }
        virtual void op ( const char * name, uint32_t, const string & typeName ) override {
            info.collected.push_back({thisNode, info.internRecent(name, typeName.c_str(), typeName.size())});
        }
        SimNodeInfoLookup & info;
        SimNode * thisNode = nullptr;
    };

    struct SimNodeNameCollector : SimNodeCollector {
        SimNodeNameCollector ( SimNodeInfoLookup & ni ) : SimNodeCollector(ni) {}
        virtual void sub ( SimNode **, uint32_t, const char * ) override {}
        virtual SimNode * sub ( SimNode * node, const char * ) override { return node; }
    };

    void SimNodeInfoLookup::collect ( SimNode * node ) {
        size_t first = collected.size();
        SimNodeNameCollector collector(*this);
        node->visit(collector);
        lastNode[0] = lastNode[1] = nullptr;
        if ( collected.size() * 2 > slots.size() ) {
            build();
            return;
        }
        for ( size_t i=first, is=collected.size(); i!=is; ++i ) {
            const auto & ni = collected[i];
            size_t slot = (uint64_t(intptr_t(ni.node)) * 0x9E3779B97F4A7C15ull) >> shift;
            while ( slots[slot].node && slots[slot].node!=ni.node ) slot = (slot + 1) & (slots.size() - 1);
            slots[slot] = ni;
        }
    }

#if DAS_FUSION
    static constexpr int g_fusionTableCount = int(sizeof(g_fusionTables) / sizeof(g_fusionTables[0]));
    static_assert(g_fusionTableCount <= 32, "fusion table mask is 32 bits");
    static uint32_t g_fusionTablesByBit[1024];
#endif

    struct SimFusion : SimVisitor {
        SimFusion ( Context * ctx, TextWriter & wr, SimNodeInfoLookup & ni, vector<uint32_t> & cs, vector<const FusionEntry *> & cl )
            : context(ctx), ss(wr), info(ni), candidateStart(cs), candidateList(cl) {
        }
#if DAS_FUSION
        uint32_t candidates ( uint32_t id ) {
            if ( candidateStart.size() <= id ) candidateStart.resize(info.names.size(), ~0u);
            if ( candidateStart[id]!=~0u ) return candidateStart[id];
            uint32_t start = uint32_t(candidateList.size());
            const auto & nm = info.names[id];
            const char * name = info.str(nm.name);
            const char * typeName = info.str(nm.typeName);
            uint32_t tables = g_fusionTablesByBit[fusionFilterBit(nm.hash)];
            while ( tables ) {
                auto table = g_fusionTables[das_ctz(tables)];
                tables &= tables - 1;
                for ( uint32_t slot = nm.hash & table->mask; table->slots[slot].entry; slot = (slot + 1) & table->mask ) {
                    if ( table->slots[slot].hash != nm.hash ) continue;
                    const FusionEntry & entry = table->entries[table->slots[slot].entry - 1];
                    if ( strcmp(name, entry.name)==0 && strcmp(typeName, entry.typeName)==0 ) {
                        candidateList.push_back(&entry);
                    }
                }
            }
            candidateList.push_back(nullptr);
            candidateStart[id] = start;
            return start;
        }
#endif
        virtual SimNode * visit ( SimNode * node ) override {
#if DAS_FUSION
            for ( ;; ) {
                auto ni = info.find(node);
                SimNode * newNode = node;
                for ( uint32_t c = candidates(ni ? uint32_t(ni - info.names.data()) : 0); candidateList[c] && newNode==node; ++c ) {
                    newNode = candidateList[c]->point->fuse(info, node, context);
                }
                if ( newNode==node ) break;
                node = newNode;
                info.collect(node);
            }
#endif
            return node;
        }
        Context * context = nullptr;
        TextWriter & ss;
        SimNodeInfoLookup & info;
        vector<uint32_t> & candidateStart;
        vector<const FusionEntry *> & candidateList;
    };

    void fusionContext ( Context & context, TextWriter & logs, bool enableFusion ) {
        if ( !enableFusion ) return;
        SimNodeInfoLookup info;
        vector<uint32_t> candidateStart;
        vector<const FusionEntry *> candidateList;
        auto fuseRoot = [&]( SimNode *& root ) {
            info.collected.clear();
            SimNodeCollector collector(info);
            root->visit(collector);
            info.build();
            SimFusion fuse(&context, logs, info, candidateStart, candidateList);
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

