#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "ast_match.h"
#include "ast_effects.h"
#include "daScript/ast/ast_expressions.h"
#include "daScript/ast/ast_visitor.h"
#include "daScript/ast/ast_simulate.h"
#include "daScript/simulate/simulate_fusion_hooks.h"

#include "daScript/simulate/runtime_array.h"
#include "daScript/simulate/runtime_table_nodes.h"
#include "daScript/simulate/runtime_range.h"
#include "daScript/simulate/runtime_string_delete.h"
#include "daScript/simulate/hash.h"
#include "daScript/simulate/das_qsort_r.h"

#include "daScript/simulate/simulate_nodes.h"

#include "daScript/simulate/simulate_visit_op.h"
#include "daScript/misc/gc_node.h"
#include "daScript/simulate/aot_builtin.h"
#include "daScript/simulate/standalone_ctx_utils.h"
#include "daScript/simulate/debug_agent.h"

das::Context * get_context ( int stackSize=0 );//link time resolved dependencies

namespace das
{
    static constexpr uint32_t FOLDING_MAX_FAST_CALL_DEPTH = 4096;

    // src/ast/ARCHITECTURE.md#program-scoped-symbol-state
    static __forceinline int32_t programIndexOf ( const Context & context, const Function * fn ) {
        return context.thisProgram ? context.thisProgram->indexOf(fn) : -1;
    }
    static __forceinline int32_t programIndexOf ( const Context & context, const Variable * var ) {
        return context.thisProgram ? context.thisProgram->indexOf(var) : -1;
    }
    // the callee's SimFunction: the program's slot, or - simulating outside any program - the context's table by hash
    static __forceinline SimFunction * programFunction ( Context & context, Function * fn ) {
        if ( auto index = programIndexOf(context, fn); index>=0 ) return context.getFunction(index);
        return context.thisProgram ? nullptr : context.fnByMangledName(fn->getMangledNameHash());
    }
    // topological sort for the [init] nodes

    struct InitSort {
        struct Entry {
            uint64_t    id;
            vector<string>  pass;
            vector<string>  before;
            vector<string>  after;
        };
        vector<Entry> entires;

        struct Node {
            uint64_t            id;
            vector<uint64_t>    before;
        };

        vector<Node> build_unsorted () {
            map<uint64_t, Node> nodes;
            map<string, set<uint64_t>> tags;
            for ( auto & e : entires ) {
                Node & n = nodes[e.id];
                n.id = e.id;
                for ( auto & p : e.pass ) {
                    tags[p].insert(e.id);
                }
            }
            for ( auto & e : entires ) {
                Node & n = nodes[e.id];
                for ( auto & b : e.before ) {
                    for ( auto & t : tags[b] ) {
                        n.before.push_back(t);
                    }
                }
                for ( auto & a : e.after ) {
                    for ( auto & t : tags[a] ) {
                        nodes[t].before.push_back(e.id);
                    }
                }
            }
            vector<Node> unsorted;
            for ( auto & n : nodes ) {
                unsorted.emplace_back(n.second);
            }
            return unsorted;
        }

        vector<uint64_t> sort () {
            auto unsorted = build_unsorted();
            vector<uint64_t> result;
            auto lnodes = unsorted.size();
            if ( lnodes != 0 ) {
                vector<Node> sorted;
                sorted.reserve(lnodes);
                while ( unsorted.size() ) {
                    auto node = das::move(unsorted[0]);
                    unsorted.erase(unsorted.begin());
                    if ( node.before.size()==0 ) {
                        for ( auto & other : unsorted ) {
                            for ( int i=int(other.before.size())-1; i>=0; --i ) {
                                if ( other.before[i] == node.id ) {
                                    other.before.erase(other.before.begin()+i);
                                }
                            }
                        }
                        sorted.emplace_back(node);
                    } else {
                        unsorted.emplace_back(node);
                    }
                }
                DAS_ASSERTF(sorted.size()==lnodes,"cyclic dependency in [init] nodes");
                result.reserve(lnodes);
                for ( auto & n : sorted ) {
                    result.push_back(n.id);
                }
            }
            return result;
        }

        void addNode ( uint64_t mnh, AnnotationArgumentList & args ) {
            Entry e;
            e.id = mnh;
            for ( auto & arg : args ) {
                if ( arg.name=="tag" && arg.type==Type::tString ) {
                    e.pass.push_back(arg.sValue);
                } else if ( arg.name=="before" && arg.type==Type::tString ) {
                    e.before.push_back(arg.sValue);
                } else if ( arg.name=="after" && arg.type==Type::tString ) {
                    e.after.push_back(arg.sValue);
                }
            }
            entires.push_back(e);
        }
    };

    // Const-string table key: bake the key bytes (into the const-string heap) and their hash
    // at simulate time so the runtime node skips the per-lookup hash_blockz64 walk. Returns the
    // baked key char* (and sets outHash) when keyType is string and keyExpr is an ExprConstString;
    // nullptr otherwise (caller falls back to the regular hashing node).
    static __forceinline char * bakeConstStringKey ( Context & context, Expression * keyExpr,
            const TypeDecl * keyType, uint64_t & outHash ) {
        if ( keyType->baseType != Type::tString || !keyExpr->rtti_isStringConstant() ) return nullptr;
        char * keyStr = context.constStringHeap->impl_allocateString(static_cast<ExprConstString*>(keyExpr)->getValue());
        outHash = hash_blockz64((uint8_t *)keyStr);
        return keyStr;
    }

    static bool isPlainScalarConstant ( const Expression * val, Type recordBaseType ) {
        if ( !val->rtti_isConstant() || val->type->isRef() ) return false;
        auto bt = static_cast<const ExprConst *>(val)->baseType;
        if ( bt!=recordBaseType ) return false;
        switch ( bt ) {
            case Type::tInt8:   case Type::tUInt8:  case Type::tInt16:  case Type::tUInt16:
            case Type::tInt:    case Type::tUInt:   case Type::tInt64:  case Type::tUInt64:
            case Type::tInt2:   case Type::tInt3:   case Type::tInt4:
            case Type::tUInt2:  case Type::tUInt3:  case Type::tUInt4:
            case Type::tFloat:  case Type::tFloat2: case Type::tFloat3: case Type::tFloat4:
            case Type::tDouble:
                return true;
            default:
                return false;
        }
    }

    int plainConstantRun ( const ExprMakeArray * mka, int index ) {
        Type recordBaseType = mka->recordType->isRef() ? Type::none : mka->recordType->baseType;
        int total = int(mka->values.size());
        int run = 0;
        while ( index + run != total && isPlainScalarConstant(mka->values[index + run], recordBaseType) ) run++;
        return run >= 4 ? run : 0;
    }

    DAS_SIMNODE_CLASSES_BEGIN
    struct SimNode_ConstBlob : SimNode_ConstValue {
        SimNode_ConstBlob ( const LineInfo & at, char * blob, uint32_t bytes )
            : SimNode_ConstValue(at, cast<char *>::from(blob)), size(bytes),
              contentHash(hash_block64((const uint8_t *)blob, bytes)) {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            vis.preVisit(this);
            vis.op("ConstBlob");
            vis.arg(size, "size");
            vis.arg(contentHash, "contentHash");
            return vis.visit(this);
        }
        uint32_t size;
        uint64_t contentHash;
    };
    DAS_SIMNODE_CLASSES_END

    using ExprSimMap = daslang_dense_map<const Expression *, SimNode *>;

    struct SimulateVisitor : ConstVisitor {
        Context & context;
        ExprSimMap & e2v;
        daslang_dense_map<const Expression *, char *> constantBlobs;
        gc_local<TypeDecl> noneType;
        const ExprMakeArray * constantRunArray = nullptr;
        int constantRunEnd = 0;
        bool constantRunSkip = false;
        virtual bool canVisitMakeArrayIndex ( const ExprMakeArray * expr, int index, const Expression *, bool ) override {
            if ( constantRunArray!=expr || index>=constantRunEnd ) {
                int run = plainConstantRun(expr, index);
                constantRunArray = expr;
                constantRunEnd = index + (run ? run : 1);
                constantRunSkip = run!=0;
            }
            return !constantRunSkip;
        }
        TypeDecl * noneTypeAt ( const LineInfo & at ) {
            if ( !noneType ) noneType = gc_local<TypeDecl>(new TypeDecl(Type::none, at));
            noneType->at = at;
            return noneType;
        }
        das_hash_map<const Expression*, vector<SimNode*>> makeLocalInits;
        das_hash_map<const ExprLet*, vector<SimNode*>> letInitVec;
        das_hash_set<const Expression*> inLogicalChain;

        SimulateVisitor ( Context & ctx, ExprSimMap & map ) : context(ctx), e2v(map) {}

        // include/daScript/simulate/ARCHITECTURE_WIDE_VECTORS.md#wide-calls
        const Function * func = nullptr;
        int argumentSlot ( const ExprVar * expr ) const {
            return func ? func->getArgumentSlot(expr->argumentIndex) : expr->argumentIndex;
        }
        int blockArgumentSlot ( const ExprVar * expr ) const {
            return Function::getArgumentSlot(expr->pBlock->arguments, expr->argumentIndex);
        }
        SimNode_CallBase * sv_makeWideInvoke ( const ExprInvoke * expr, uint32_t methodOffset );

        struct LabelScope { const Expression * root; const uint8_t * known = nullptr; uint32_t total = 0; };
        vector<LabelScope> labelScopes;
        void sv_collectKnownLabels();

        virtual bool canVisitLabel ( const ExprLabel * ) override { return false; }
        virtual bool canVisitReader ( const ExprReader * ) override { return false; }

        void setE ( const Expression * e, SimNode * n ) {
            e2v.insert_or_assign(e, n);
            // the GC locals gate and LineInfoArg externs read the position via &node->debugInfo
            if ( n && context.thisHelper ) context.thisHelper->stampSimNode(e, n->debugInfo);
        }

        SimNode * getE ( const Expression * e ) {
            auto it = e2v.lookup(e);
            DAS_ASSERTF(it, "SimulateVisitor::getE - expression not found in e2v");
            return *it;
        }

        // All expression types must be handled by explicit visit() overrides.
        virtual void visitExpression ( const Expression * expr ) override {
            DAS_ASSERTF(0, "SimulateVisitor: unhandled expression type %s", expr->__rtti);
            setE(expr, nullptr);
        }

        // Simulate an expression subtree via the visitor walk
        SimNode * simulateExpression ( const Expression * expr ) {
            if ( labelScopes.empty() ) labelScopes.push_back({ expr });
            expr->visit(*this);
            return getE(expr);
        }

        // --- Helper methods ---
        vector<SimNode *> simulateExprMakeVariant(const ExprMakeVariant *mkv);
        vector<SimNode *> simulateExprMakeStruct(const ExprMakeStruct *mks);
        vector<SimNode *> simulateExprMakeArray(const ExprMakeArray *mka);
        vector<SimNode *> simulateExprMakeTuple(const ExprMakeTuple *mkt);

        SimNode * sv_makeLocalCMResMove(const LineInfo & at, uint32_t offset, ExpressionPtr rE);
        SimNode * sv_makeLocalCMResCopy(const LineInfo & at, uint32_t offset, ExpressionPtr rE);
        SimNode * sv_makeLocalRefMove(const LineInfo & at, uint32_t stackTop, uint32_t offset, ExpressionPtr rE);
        SimNode * sv_makeLocalRefCopy(const LineInfo & at, uint32_t stackTop, uint32_t offset, ExpressionPtr rE);
        SimNode * sv_makeLocalMove(const LineInfo & at, uint32_t stackTop, ExpressionPtr rE);
        SimNode * sv_makeLocalCopy(const LineInfo & at, uint32_t stackTop, ExpressionPtr rE);
        SimNode * sv_makeCopy(const LineInfo & at, ExpressionPtr lE, ExpressionPtr rE);
        SimNode * sv_makeMove(const LineInfo & at, ExpressionPtr lE, ExpressionPtr rE);
        SimNode_CallBase * sv_simulateCall(const FunctionPtr & func, const ExprLooksLikeCall * expr, SimNode_CallBase * pCall);
        void sv_setOperatorArguments(SimNode_CallBase * pCall, const FunctionPtr & func, const LineInfo & at,
            SimNode * first, SimNode * second);
        SimNode * sv_trySimulate(const Expression * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType);
        SimNode * sv_trySimulate_Var(const ExprVar * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType);
        SimNode * sv_trySimulate_Cast(const ExprCast * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType);
        SimNode * sv_trySimulate_At(const ExprAt * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType);
        SimNode * sv_trySimulate_Swizzle(const ExprSwizzle * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType);
        SimNode * sv_trySimulate_Field(const ExprField * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType);
        SimNode * sv_trySimulate_OffsetSource(const Expression * expr, uint32_t offset,
                                                 const TypeDeclPtr & r2vType);
        vector<SimNode*> sv_simulateLocal(const ExprMakeLocal * expr);
        SimNode * sv_simulateLetInit(const VariablePtr & var, bool local);
        vector<SimNode *> sv_simulateLetInits(const ExprLet * pLet);
        void sv_simulateLabels(const ExprBlock * expr, SimNode_Block * block, const das_map<int32_t,uint32_t> & ofsmap);
        void sv_simulateFinal(const ExprBlock * expr, SimNode_Final * block);
        void sv_simulateBlock(const ExprBlock * expr, SimNode_Block * block);
        void sv_whileSimulateFinal(ExpressionPtr bod, SimNode_Block * blk);
        vector<SimNode *> sv_collectExpressions(const vector<ExpressionPtr> & lis, das_map<int32_t,uint32_t> * ofsmap = nullptr);
        SimNode * sv_discardWide ( const Expression * expr, SimNode * node );
        SimNode * sv_keepAlive(const LineInfo & at, SimNode * result);
        SimNode * sv_foldingTick(const LineInfo & at, SimNode * result);

        // All ExprConstXxx types simulate identically: ConstValue(at, value)
#define SV_CONST_VISIT(ExprType) \
        void visit(const ExprType * expr) override { \
            setE(expr, context.code->makeNode<SimNode_ConstValue>(expr->at, expr->value)); \
        }
        // ExprConst is called as final dispatch after specific ExprConstXxx visitors.
        // Those already set e2v, so this is a no-op passthrough.
        void visit(const ExprConst *) override {}
        SV_CONST_VISIT(ExprFakeContext)
        SV_CONST_VISIT(ExprFakeLineInfo)
        SV_CONST_VISIT(ExprConstPtr)
        SV_CONST_VISIT(ExprConstEnumeration)
        SV_CONST_VISIT(ExprConstBitfield)
        SV_CONST_VISIT(ExprConstInt8)
        SV_CONST_VISIT(ExprConstInt16)
        SV_CONST_VISIT(ExprConstInt64)
        SV_CONST_VISIT(ExprConstInt)
        SV_CONST_VISIT(ExprConstInt2)
        SV_CONST_VISIT(ExprConstInt3)
        SV_CONST_VISIT(ExprConstInt4)
        SV_CONST_VISIT(ExprConstUInt8)
        SV_CONST_VISIT(ExprConstUInt16)
        SV_CONST_VISIT(ExprConstUInt64)
        SV_CONST_VISIT(ExprConstUInt)
        SV_CONST_VISIT(ExprConstUInt2)
        SV_CONST_VISIT(ExprConstUInt3)
        SV_CONST_VISIT(ExprConstUInt4)
        SV_CONST_VISIT(ExprConstRange)
        SV_CONST_VISIT(ExprConstURange)
        SV_CONST_VISIT(ExprConstRange64)
        SV_CONST_VISIT(ExprConstURange64)
        SV_CONST_VISIT(ExprConstBool)
        SV_CONST_VISIT(ExprConstFloat)
        SV_CONST_VISIT(ExprConstFloat16)
        SV_CONST_VISIT(ExprConstFloat2)
        SV_CONST_VISIT(ExprConstFloat3)
        SV_CONST_VISIT(ExprConstFloat4)
        SV_CONST_VISIT(ExprConstDouble)
#undef SV_CONST_VISIT

        void visit(const ExprConstString * expr) override;
        void visit(const ExprLooksLikeCall *) override {}
        void visit(const ExprVar * expr) override;
        void visit(const ExprAddr * expr) override;
        void visit(const ExprTypeDecl * expr) override;
        void visit(const ExprBreak * expr) override;
        void visit(const ExprContinue * expr) override;
        void visit(const ExprAssume * expr) override;
        void visit(const ExprStaticAssert * expr) override;

        void visit(const ExprReader * expr) override;
        void visit(const ExprLabel * expr) override;
        void visit(const ExprTag * expr) override;
        void visit(const ExprIs * expr) override;
        void visit(const ExprMakeGenerator * expr) override;
        void visit(const ExprYield * expr) override;
        void visit(const ExprArrayComprehension * expr) override;

        void visit(const ExprRef2Value * expr) override;
        void visit(const ExprRef2Ptr * expr) override;
        void visit(const ExprPtr2Ref * expr) override;
        void visit(const ExprCast * expr) override;
        void visit(const ExprAscend * expr) override;
        void visit(const ExprDelete * expr) override;
        void visit(const ExprMemZero * expr) override;
        void visit(const ExprUnsafe * expr) override;
        void visit(const ExprWith * expr) override;

        void visit(const ExprNullCoalescing * expr) override;
        void visit(const ExprGoto * expr) override;
        void visit(const ExprOp1 * expr) override;
        void preVisit(const ExprOp2 * expr) override;
        void visit(const ExprOp2 * expr) override;
        void visit(const ExprOp3 * expr) override;
        void visit(const ExprCopy * expr) override;
        void visit(const ExprMove * expr) override;
        void visit(const ExprClone * expr) override;
        void visit(const ExprTryCatch * expr) override;

        void visit(const ExprAssert * expr) override;
        void visit(const ExprQuote * expr) override;
        void visit(const ExprDebug * expr) override;
        void visit(const ExprInvoke * expr) override;
        void visit(const ExprErase * expr) override;
        void visit(const ExprSetInsert * expr) override;
        void visit(const ExprFind * expr) override;
        void visit(const ExprKeyExists * expr) override;
        void visit(const ExprTypeInfo * expr) override;
        void visit(const ExprCall * expr) override;
        void visit(const ExprNamedCall * expr) override;
        void visit(const ExprNew * expr) override;

        void visit(const ExprAt * expr) override;
        void visit(const ExprSafeAt * expr) override;
        void visit(const ExprSwizzle * expr) override;
        void visit(const ExprField * expr) override;
        void visit(const ExprSafeField * expr) override;
        void visit(const ExprIsVariant * expr) override;
        void visit(const ExprAsVariant * expr) override;
        void visit(const ExprSafeAsVariant * expr) override;
        void visit(const ExprStringBuilder * expr) override;

        void visit(const ExprReturn * expr) override;
        void visit(const ExprIfThenElse * expr) override;
        void visit(const ExprWhile * expr) override;
        void visit(const ExprFor * expr) override;

        void visit(const ExprBlock * expr) override;
        void visit(const ExprLet * expr) override;
        void preVisit(const ExprMakeBlock * expr) override;
        void visit(const ExprMakeBlock * expr) override;
        void visit(const ExprMakeVariant * expr) override;
        void visit(const ExprMakeStruct * expr) override;
        void visit(const ExprMakeArray * expr) override;
        void visit(const ExprMakeTuple * expr) override;
    };

    // Free function wrapper for SimulateVisitor — usable from other translation units.
    SimNode * simulateExpression ( Context & context, Expression * expr ) {
        ExprSimMap e2v;
        SimulateVisitor sv(context, e2v);
        return sv.simulateExpression(expr);
    }

    SimNode * trySimulateExpression ( Context & context, const Expression * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType ) {
        ExprSimMap e2v;
        SimulateVisitor sv(context, e2v);
        return sv.sv_trySimulate(expr, extraOffset, r2vType);
    }

    SimNode * simulateLetInit ( Context & context, const VariablePtr & var, bool local ) {
        ExprSimMap e2v;
        SimulateVisitor sv(context, e2v);
        if ( var->init ) sv.simulateExpression(var->init);
        return sv.sv_simulateLetInit(var, local);
    }

    // common for move and copy

    SimNode_CallBase * getCallBase ( SimNode * node ) {
#if DAS_ENABLE_KEEPALIVE
        if ( node->rtti_node_isKeepAlive() ) {
            SimNode_KeepAlive * ka = static_cast<SimNode_KeepAlive *>(node);
            node = ka->value;
        }
#endif
        DAS_ASSERTF(node->rtti_node_isCallBase(),"we are calling getCallBase on a node, which is not a call base node."
                    "we should not be here, script compiler should have caught this during compilation.");
        return static_cast<SimNode_CallBase *>(node);
    }

    SimNode * SimulateVisitor::sv_makeLocalCMResMove (const LineInfo & at, uint32_t offset, ExpressionPtr rE ) {
        const auto & rightType = *rE->type;
        // now, call with CMRES
        if ( rE->rtti_isCall() ) {
            auto cll = static_cast<ExprCall*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetCMResOfs>(rE->at, offset);
                return right;
            }
        }
        // now, invoke with CMRES
        if ( rE->rtti_isInvoke() ) {
            auto cll = static_cast<ExprInvoke*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto * right = getE(rE);
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetCMResOfs>(rE->at, offset);
                return right;
            }
        }
        // now, to the regular move
        auto left = context.code->makeNode<SimNode_GetCMResOfs>(at, offset);
        auto right = getE(rE);
        if ( rightType.isRef() ) {
            return context.code->makeNode<SimNode_MoveRefValue>(at, left, right, rightType.getSizeOf());
        } else {
            return SetValue(context, at, rightType, left, right);
        }
    }

    SimNode * SimulateVisitor::sv_makeLocalCMResCopy(const LineInfo & at, uint32_t offset, ExpressionPtr rE ) {
        const auto & rightType = *rE->type;
        DAS_ASSERT ( rightType.canCopy() &&
                "we are calling makeLocalCMResCopy on a type, which can't be copied."
                "we should not be here, script compiler should have caught this during compilation."
                "compiler later will likely report internal compilation error.");
        auto right = getE(rE);
        // now, call with CMRES
        if ( rE->rtti_isCall() ) {
            auto cll = static_cast<ExprCall*>(rE);
            if ( cll->allowCmresSkip() ) {
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetCMResOfs>(rE->at, offset);
                return right;
            }
        }
        // now, invoke with CMRES
        if ( rE->rtti_isInvoke() ) {
            auto cll = static_cast<ExprInvoke*>(rE);
            if ( cll->allowCmresSkip() ) {
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetCMResOfs>(rE->at, offset);
                return right;
            }
        }
        // wo standard path
        auto left = context.code->makeNode<SimNode_GetCMResOfs>(rE->at, offset);
        if ( rightType.isRef() ) {
            return context.code->makeNode<SimNode_CopyRefValue>(at, left, right, rightType.getSizeOf());
        } else {
            return SetValue(context, at, rightType, left, right);
        }
    }

    SimNode * SimulateVisitor::sv_makeLocalRefMove (const LineInfo & at, uint32_t stackTop, uint32_t offset, ExpressionPtr rE ) {
        const auto & rightType = *rE->type;
        // now, call with CMRES
        if ( rE->rtti_isCall() ) {
            auto cll = static_cast<ExprCall*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetLocalRefOff>(rE->at, stackTop, offset);
                return right;
            }
        }
        // now, invoke with CMRES
        if ( rE->rtti_isInvoke() ) {
            auto cll = static_cast<ExprInvoke*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetLocalRefOff>(rE->at, stackTop, offset);
                return right;
            }
        }
        // now, to the regular move
        auto left = context.code->makeNode<SimNode_GetLocalRefOff>(at, stackTop, offset);
        auto right = getE(rE);
        if ( rightType.isRef() ) {
            return context.code->makeNode<SimNode_MoveRefValue>(at, left, right, rightType.getSizeOf());
        } else {
            return SetValue(context, at, rightType, left, right);
        }
    }

    SimNode * SimulateVisitor::sv_makeLocalRefCopy(const LineInfo & at, uint32_t stackTop, uint32_t offset, ExpressionPtr rE ) {
        const auto & rightType = *rE->type;
        DAS_ASSERT ( rightType.canCopy() &&
                "we are calling makeLocalRefCopy on a type, which can't be copied."
                "we should not be here, script compiler should have caught this during compilation."
                "compiler later will likely report internal compilation error.");
        auto right = getE(rE);
        // now, call with CMRES
        if ( rE->rtti_isCall() ) {
            auto cll = static_cast<ExprCall*>(rE);
            if ( cll->allowCmresSkip() ) {
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetLocalRefOff>(rE->at, stackTop, offset);
                return right;
            }
        }
        // now, invoke with CMRES
        if ( rE->rtti_isInvoke() ) {
            auto cll = static_cast<ExprInvoke*>(rE);
            if ( cll->allowCmresSkip() ) {
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetLocalRefOff>(rE->at, stackTop, offset);
                return right;
            }
        }
        // wo standard path
        auto left = context.code->makeNode<SimNode_GetLocalRefOff>(rE->at, stackTop, offset);
        if ( rightType.isRef() ) {
            return context.code->makeNode<SimNode_CopyRefValue>(at, left, right, rightType.getSizeOf());
        } else {
            return SetValue(context, at, rightType, left, right);
        }
    }

    SimNode * SimulateVisitor::sv_makeLocalMove (const LineInfo & at, uint32_t stackTop, ExpressionPtr rE ) {
        const auto & rightType = *rE->type;
        // now, call with CMRES
        if ( rE->rtti_isCall() ) {
            auto cll = static_cast<ExprCall*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetLocal>(rE->at, stackTop);
                return right;
            }
        }
        // now, invoke with CMRES
        if ( rE->rtti_isInvoke() ) {
            auto cll = static_cast<ExprInvoke*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetLocal>(rE->at, stackTop);
                return right;
            }
        }
        // now, to the regular move
        auto left = context.code->makeNode<SimNode_GetLocal>(at, stackTop);
        auto right = getE(rE);
        if ( rightType.isRef() ) {
            return context.code->makeNode<SimNode_MoveRefValue>(at, left, right, rightType.getSizeOf());
        } else  {
            return SetValue(context, at, rightType, left, right);
        }
    }

    SimNode * SimulateVisitor::sv_makeLocalCopy(const LineInfo & at, uint32_t stackTop, ExpressionPtr rE ) {
        const auto & rightType = *rE->type;
        DAS_ASSERT ( rightType.canCopy() &&
                "we are calling makeLocalCopy on a type, which can't be copied."
                "we should not be here, script compiler should have caught this during compilation."
                "compiler later will likely report internal compilation error.");
        // now, call with CMRES
        if ( rE->rtti_isCall() ) {
            auto cll = static_cast<ExprCall*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetLocal>(rE->at, stackTop);
                return right;
            }
        }
        // now, invoke with CMRES
        if ( rE->rtti_isInvoke() ) {
            auto cll = static_cast<ExprInvoke*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = context.code->makeNode<SimNode_GetLocal>(rE->at, stackTop);
                return right;
            }
        }
        // now, to the regular copy
        auto left = context.code->makeNode<SimNode_GetLocal>(rE->at, stackTop);
        auto right = getE(rE);
        if ( rightType.isRef() ) {
            return context.code->makeNode<SimNode_CopyRefValue>(at, left, right, rightType.getSizeOf());
        } else {
            return SetValue(context, at, rightType, left, right);
        }
    }

    SimNode * SimulateVisitor::sv_makeCopy(const LineInfo & at, ExpressionPtr lE, ExpressionPtr rE ) {
        const auto & rightType = *rE->type;
        DAS_ASSERT ( (rightType.canCopy() || rightType.isGoodBlockType()) &&
                "we are calling makeCopy on a type, which can't be copied."
                "we should not be here, script compiler should have caught this during compilation."
                "compiler later will likely report internal compilation error.");
        // now, call with CMRES
        if ( rE->rtti_isCall() ) {
            auto cll = static_cast<ExprCall*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = getE(lE);
                return right;
            }
        }
        // now, invoke with CMRES
        if ( rE->rtti_isInvoke() ) {
            auto cll = static_cast<ExprInvoke*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = getE(lE);
                return right;
            }
        }
        // now, to the regular copy
        auto left = getE(lE);
        auto right = getE(rE);
        if ( rightType.isRef() ) {
            return context.code->makeNode<SimNode_CopyRefValue>(at, left, right, rightType.getSizeOf());
        } else {
            return SetValue(context, at, rightType, left, right);
        }
    }

    SimNode * SimulateVisitor::sv_makeMove (const LineInfo & at, ExpressionPtr lE, ExpressionPtr rE ) {
        const auto & rightType = *rE->type;
        // now, call with CMRES
        if ( rE->rtti_isCall() ) {
            auto cll = static_cast<ExprCall*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = getE(lE);
                return right;
            }
        }
        // now, invoke with CMRES
        if ( rE->rtti_isInvoke() ) {
            auto cll = static_cast<ExprInvoke*>(rE);
            if ( cll->allowCmresSkip() ) {
                auto right = getE(rE);
                getCallBase(right)->cmresEval = getE(lE);
                return right;
            }
        }
        // now to the regular one
        if ( rightType.isRef() ) {
            auto left = getE(lE);
            auto right = getE(rE);
            return context.code->makeNode<SimNode_MoveRefValue>(at, left, right, rightType.getSizeOf());
        } else {
            // this here might happen during initialization, by moving value types
            // like var t <- 5
            // its ok to generate simplified set here
            auto left = getE(lE);
            auto right = getE(rE);
            return SetValue(context, at, rightType, left, right);
        }
    }

    SimNode * Function::simulate (Context & context) const {
        ExprSimMap e2v;
        return simulate(context, e2v);
    }

    SimNode * Function::simulate (Context & context, ExprSimMap & e2v) const {
        e2v.clear();
        if ( builtIn ) {
            DAS_ASSERTF(0, "can only simulate non built-in function");
            return nullptr;
        }
        for ( auto & ann : annotations ) {
            if ( ann->annotation->rtti_isFunctionAnnotation() ) {
                auto fann = (FunctionAnnotation *)(ann->annotation);
                string err;
                auto node = fann->simulate(&context, (Function*)this, ann->arguments, err);
                if ( !node ) {
                    if ( !err.empty() ) {
                        context.thisProgram->error("integration error, function failed to simulate", err, "",
                            at, CompilationError::internal_function_annotation );
                        return nullptr;
                    }
                } else {
                    return node;
                }
            }
        }
        SimulateVisitor sv(context, e2v);
        sv.func = this;
        sv.simulateExpression(body);
        if ( fastCall ) {
            DAS_ASSERT(totalStackSize == sizeof(Prologue) && "function can't allocate stack");
            DAS_ASSERT((result->isWorkhorseType() || result->isVoid() || result->getArgumentSlots()!=1)
                && "fastcall can only return a workhorse type or a wide vector");
            DAS_ASSERT(body->rtti_isBlock() && "function must contain a block");
            auto block = static_cast<ExprBlock*>(body);
            if ( block->list.size()==0 ) {
                DAS_ASSERT(block->inFunction && block->inFunction->result->isVoid() && "only void function produces fastcall NOP");
                return context.code->makeNode<SimNode_NOP>(block->at);
            }
            if ( block->list.back()->rtti_isReturn() ) {
                DAS_ASSERT(block->list.back()->rtti_isReturn() && "fastcall body expr is return");
                auto retE = static_cast<ExprReturn*>(block->list.back());
                if ( retE->subexpr ) {
                    return sv.getE(retE->subexpr);
                } else {
                    return context.code->makeNode<SimNode_NOP>(retE->at);
                }
            } else {
                return sv.sv_discardWide(block->list.back(), sv.getE(block->list.back()));
            }
        } else {
#if DAS_DEBUGGER
            if ( context.debugger ) {
                auto sbody = sv.getE(body);
                if ( !sbody->rtti_node_isBlock() ) {
                    auto block = context.code->makeNode<SimNodeDebug_BlockNF>(sbody->debugInfo);
                    block->total = 1;
                    block->list = (SimNode **) context.code->allocate(sizeof(SimNode *)*1);
                    block->list[0] = sbody;
                    return block;
                } else {
                    return sbody;
                }
            } else {
                return sv.getE(body);
            }
#else
            return sv.getE(body);
#endif
        }
    }

    vector<SimNode *> SimulateVisitor::simulateExprMakeVariant(const ExprMakeVariant *mkv) {
        gc_guard gc_scope;
        vector<SimNode *> simlist;
        int index = 0;
        auto mkBaseT = mkv->makeType;   // element view - makeType may be a fixed-array chain
        while ( mkBaseT->baseType==Type::tFixedArray && mkBaseT->firstType ) mkBaseT = mkBaseT->firstType;
        int stride = mkv->makeType->getStride();
        // init with 0 it its 'default' initialization
        if ( stride && mkv->variants.empty() ) {
            int bytes = stride;
            SimNode * init0;
            if ( mkv->useCMRES ) {
                if ( bytes <= 32 ) {
                    init0 = context.code->makeNodeUnrollNZ<SimNode_InitLocalCMResN>(bytes, mkv->at, mkv->extraOffset);
                } else {
                    init0 = context.code->makeNode<SimNode_InitLocalCMRes>(mkv->at, mkv->extraOffset, bytes);
                }
            } else if ( mkv->useStackRef ) {
                init0 = context.code->makeNode<SimNode_InitLocalRef>(mkv->at, mkv->stackTop, mkv->extraOffset, bytes);
            } else {
                init0 = context.code->makeNode<SimNode_InitLocal>(mkv->at, mkv->stackTop + mkv->extraOffset, bytes);
            }
            simlist.push_back(init0);
        }
        // now fields
        for ( const auto & decl : mkv->variants ) {
            auto fieldVariant = mkBaseT->findArgumentIndex(decl->name);
            DAS_ASSERT(fieldVariant!=-1 && "should have failed in type infer otherwise");
            // lets set variant index
            uint32_t voffset = mkv->extraOffset + index*stride;
            auto vconst = new ExprConstInt(mkv->at, int32_t(fieldVariant));
            vconst->type = new TypeDecl(Type::tInt, vconst->at);
            setE(vconst, context.code->makeNode<SimNode_ConstValue>(vconst->at, vconst->value));
            SimNode * svi;
            if ( mkv->useCMRES ) {
                svi = sv_makeLocalCMResCopy(mkv->at, voffset, vconst);
            } else if (mkv->useStackRef) {
                svi = sv_makeLocalRefCopy(mkv->at, mkv->stackTop, voffset, vconst);
            } else {
                svi = sv_makeLocalCopy(mkv->at, mkv->stackTop+voffset, vconst);
            }
            simlist.push_back(svi);
            if ( !decl->value ) {
                index ++;
                continue;
            }
            // field itself
            auto fieldOffset = mkBaseT->getVariantFieldOffset(fieldVariant);
            uint32_t offset =  voffset + fieldOffset;
            SimNode * cpy = nullptr;
            if ( decl->value->rtti_isMakeLocal() ) {
                // so what happens here, is we ask it for the generated commands and append it to this list only
                auto mkl = static_cast<ExprMakeLocal*>(decl->value);
                auto lsim = sv_simulateLocal(mkl);
                simlist.insert(simlist.end(), lsim.begin(), lsim.end());
            } else if ( mkv->useCMRES ) {
                if ( decl->moveSemantics ){
                    cpy = sv_makeLocalCMResMove(mkv->at, offset, decl->value);
                } else {
                    cpy = sv_makeLocalCMResCopy(mkv->at, offset, decl->value);
                }
            } else if ( mkv->useStackRef ) {
                if ( decl->moveSemantics ){
                    cpy = sv_makeLocalRefMove(mkv->at, mkv->stackTop, offset, decl->value);
                } else {
                    cpy = sv_makeLocalRefCopy(mkv->at, mkv->stackTop, offset, decl->value);
                }
            } else {
                if ( decl->moveSemantics ){
                    cpy = sv_makeLocalMove(mkv->at, mkv->stackTop+offset, decl->value);
                } else {
                    cpy = sv_makeLocalCopy(mkv->at, mkv->stackTop+offset, decl->value);
                }
            }
            if ( cpy ) simlist.push_back(cpy);
            index++;
        }
        return simlist;
    }

    void SimulateVisitor::visit(const ExprMakeVariant * expr) {
        const auto &at = expr->at;
        SimNode_Block * block;
        if ( expr->useCMRES ) {
            block = context.code->makeNode<SimNode_MakeLocalCMRes>(at);
        } else {
            block = context.code->makeNode<SimNode_MakeLocal>(at, expr->stackTop);
        }
        auto simlist = sv_simulateLocal(expr);
        block->total = int(simlist.size());
        block->list = (SimNode **) context.code->allocate(sizeof(SimNode *)*block->total);
        for ( uint32_t i=0, is=block->total; i!=is; ++i )
            block->list[i] = simlist[i];
        setE(expr, block);
    }

    vector<SimNode *> SimulateVisitor::simulateExprMakeStruct(const ExprMakeStruct *mks) {
        gc_guard gc_scope;
        vector<SimNode *> simlist;
        // init with 0
        int total = int(mks->structs.size());
        auto mkBaseT = mks->makeType;   // element view - makeType may be a fixed-array chain
        while ( mkBaseT->baseType==Type::tFixedArray && mkBaseT->firstType ) mkBaseT = mkBaseT->firstType;
        int stride = mks->makeType->getStride();
        // note: if its an empty tuple init, like [[tuple<int;float>]] and its embedded - we need to zero it out
        bool emptyEmbeddedTuple = ( mkBaseT->baseType==Type::tTuple && total==0);
        bool partialyInitStruct = !mks->doesNotNeedInit && !mks->initAllFields;
        if ( (emptyEmbeddedTuple || partialyInitStruct) && stride ) {
            // zero provided elements means zero-init the WHOLE declared shape (default<T[N]>) -
            // stride is one outer element, which under-counts fixed-array makeTypes
            int bytes = total ? total * stride : int(mks->makeType->getSizeOf());
            SimNode * init0;
            if ( mks->useCMRES ) {
                if ( bytes==0 ) {
                    init0 = nullptr;
                } else if ( bytes <= 32 ) {
                    init0 = context.code->makeNodeUnrollNZ<SimNode_InitLocalCMResN>(bytes, mks->at, mks->extraOffset);
                } else {
                    init0 = context.code->makeNode<SimNode_InitLocalCMRes>(mks->at, mks->extraOffset, bytes);
                }
            } else if ( mks->useStackRef ) {
                init0 = context.code->makeNode<SimNode_InitLocalRef>(mks->at, mks->stackTop, mks->extraOffset, bytes);
            } else {
                init0 = context.code->makeNode<SimNode_InitLocal>(mks->at, mks->stackTop + mks->extraOffset, bytes);
            }
            if (init0) simlist.push_back(init0);
        }
        if ( mkBaseT->baseType == Type::tStructure ) {
            for ( int index=0; index != total; ++index ) {
                if ( mks->constructor ) {
                    uint32_t offset = mks->extraOffset + index*stride;
                    SimNode_CallBase * pCall = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_CallAndCopyOrMove>(0, mks->at);
                    pCall->fnPtr = programFunction(context, mks->constructor);
                    DAS_ASSERT(pCall->fnPtr && "should have failed in type infer otherwise");
                    if ( mks->useCMRES ) {
                        pCall->cmresEval = context.code->makeNode<SimNode_GetCMResOfs>(mks->at, offset);
                    } else if ( mks->useStackRef ) {
                        pCall->cmresEval = context.code->makeNode<SimNode_GetLocalRefOff>(mks->at, mks->stackTop, offset);
                    } else {
                        pCall->cmresEval = context.code->makeNode<SimNode_GetLocal>(mks->at, mks->stackTop + offset);
                    }
                    simlist.push_back(pCall);
                }
                auto & fields = mks->structs[index];
                for ( const auto & decl : *fields ) {
                    auto field = mkBaseT->structType->findField(decl->name);
                    DAS_ASSERT(field && "should have failed in type infer otherwise");
                    uint32_t offset = mks->extraOffset + index*stride + field->offset;
                    SimNode * cpy;
                    if ( decl->value->rtti_isMakeLocal() ) {
                        // so what happens here, is we ask it for the generated commands and append it to this list only
                        auto mkl = static_cast<ExprMakeLocal*>(decl->value);
                        auto lsim = sv_simulateLocal(mkl);
                        simlist.insert(simlist.end(), lsim.begin(), lsim.end());
                        continue;
                    } else if ( mks->useCMRES ) {
                        if ( decl->moveSemantics ){
                            cpy = sv_makeLocalCMResMove(mks->at, offset, decl->value);
                        } else {
                            cpy = sv_makeLocalCMResCopy(mks->at, offset, decl->value);
                        }
                    } else if ( mks->useStackRef ) {
                        if ( decl->moveSemantics ){
                            cpy = sv_makeLocalRefMove(mks->at, mks->stackTop, offset, decl->value);
                        } else {
                            cpy = sv_makeLocalRefCopy(mks->at, mks->stackTop, offset, decl->value);
                        }
                    } else {
                        if ( decl->moveSemantics ){
                            cpy = sv_makeLocalMove(mks->at, mks->stackTop+offset, decl->value);
                        } else {
                            cpy = sv_makeLocalCopy(mks->at, mks->stackTop+offset, decl->value);
                        }
                    }
                    if ( !cpy ) {
                        context.thisProgram->error("internal compilation error, can't generate structure initialization", "", "", mks->at, CompilationError::internal_structure);
                    }
                    simlist.push_back(cpy);
                }
            }
        } else {
            auto ann = mkBaseT->annotation;
            // making fake variable, which points to out field
            string fakeName = "__makelocal";
            auto fakeVariable = new Variable();
            fakeVariable->name = fakeName;
            fakeVariable->type = new TypeDecl(Type::tHandle, fakeVariable->at);
            fakeVariable->type->annotation = ann;
            fakeVariable->at = mks->at;
            if ( mks->useCMRES ) {
                fakeVariable->aliasCMRES = true;
            } else if ( mks->useStackRef ) {
                fakeVariable->stackTop = mks->stackTop;
                fakeVariable->extraLocalOffset = mks->extraOffset;
                fakeVariable->type->ref = true;
                if ( total != 1 ) {
                    // wrap hoists ref onto the fixed-array head (canonical form)
                    fakeVariable->type = makeFixedArrayTypeDecl(total, fakeVariable->type);
                }
            }
            fakeVariable->generated = true;
            // make fake ExprVar which is that field
            auto fakeVar = new ExprVar(mks->at, fakeName);
            fakeVar->type = fakeVariable->type;
            fakeVar->variable = fakeVariable;
            fakeVar->local = true;
            // make fake expression
            ExpressionPtr fakeExpr = fakeVar;
            ExprConstInt * indexExpr = nullptr;
            if ( mks->useStackRef && total > 1 ) {
                // if its stackRef with multiple indices, its actually var[total], and lookup is var[index]
                indexExpr = new ExprConstInt(mks->at, 0);
                indexExpr->type = new TypeDecl(Type::tInt, indexExpr->at);
                fakeExpr = new ExprAt(mks->at, fakeExpr, indexExpr);
                fakeExpr->type = new TypeDecl(Type::tHandle, fakeExpr->at);
                fakeExpr->type->annotation = ann;
                fakeExpr->type->ref = true;
            }
            for ( int index=0; index != total; ++index ) {
                auto & fields = mks->structs[index];
                // adjust var for index
                if ( mks->useCMRES ) {
                    fakeVariable->extraLocalOffset = mks->extraOffset + index*stride;
                } else if ( mks->useStackRef ) {
                    if ( total > 1 ) {
                        indexExpr->value = cast<int32_t>::from(index);
                    }
                } else {
                    fakeVariable->stackTop = mks->stackTop + mks->extraOffset + index*stride;
                }
                // now, setup fields
                for ( const auto & decl : *fields ) {
                    auto fieldType = ann->makeFieldType(decl->name, false);
                    DAS_ASSERT(fieldType && "how did this infer?");
                    uint32_t fieldSize = fieldType->getSizeOf();
                    SimNode * cpy = nullptr;
                    uint32_t fieldOffset = ann->getFieldOffset(decl->name);
                    SimNode * simV = simulateExpression(fakeExpr);
                    auto left = context.code->makeNode<SimNode_FieldDeref>(mks->at, simV, fieldOffset);
                    auto right = getE(decl->value);
                    if ( !decl->value->type->isRef() ) {
                        cpy = SetValue(context, decl->at, *decl->value->type, left, right);
                    } else if ( decl->moveSemantics ) {
                        cpy = context.code->makeNode<SimNode_MoveRefValue>(decl->at, left, right, fieldSize);
                    } else {
                        cpy = context.code->makeNode<SimNode_CopyRefValue>(decl->at, left, right, fieldSize);
                    }
                    simlist.push_back(cpy);
                }
            }
        }
        if ( mks->block ) {
            /*
                TODO: optimize
                    there is no point in making fake invoke expression, we can replace 'self' with fake variable we've made
                    however this needs to happen during infer, and this needs to have different visitor,
                    so that stack is allocated properly in subexpressions etc
            */
            // making fake variable, which points to entire structure
            string fakeName = "__makelocal";
            auto fakeVariable = new Variable();
            fakeVariable->name = fakeName;
            fakeVariable->type = new TypeDecl(*mks->type);
            if ( mks->useCMRES ) {
                fakeVariable->aliasCMRES = true;
                fakeVariable->extraLocalOffset = mks->extraOffset;
            } else if ( mks->useStackRef ) {
                fakeVariable->stackTop = mks->stackTop;
                fakeVariable->extraLocalOffset = mks->extraOffset;
                fakeVariable->type->ref = true;
            } else {
                fakeVariable->stackTop = mks->stackTop + mks->extraOffset;
            }
            fakeVariable->generated = true;
            // make fake ExprVar which is that field
            auto fakeVar = new ExprVar(mks->at, fakeName);
            fakeVar->type = fakeVariable->type;
            fakeVar->variable = fakeVariable;
            fakeVar->local = true;
            // make fake invoke expression
            auto fakeInvoke = new ExprInvoke(mks->at, "invoke");
            fakeInvoke->arguments.push_back(mks->block);
            fakeInvoke->arguments.push_back(fakeVar);
            // simulate it
            auto simI = simulateExpression(fakeInvoke);
            simlist.push_back(simI);
        }
        return simlist;
    }

    void SimulateVisitor::visit(const ExprMakeStruct * expr) {
        const auto &at = expr->at;
        SimNode_Block * blk;
        if ( expr->useCMRES ) {
            blk = context.code->makeNode<SimNode_MakeLocalCMRes>(at);
        } else {
            blk = context.code->makeNode<SimNode_MakeLocal>(at, expr->stackTop);
        }
        auto simlist = sv_simulateLocal(expr);
        blk->total = int(simlist.size());
        blk->list = (SimNode **) context.code->allocate(sizeof(SimNode *)*blk->total);
        for ( uint32_t i=0, is=blk->total; i!=is; ++i )
            blk->list[i] = simlist[i];
        if ( expr->type && expr->type->getArgumentSlots()!=1 ) {
            setE(expr, context.code->makeNode<SimNode_ZeroWide>(at, uint32_t(expr->type->getSizeOf())));
        } else {
            setE(expr, blk);
        }
    }


    vector<SimNode *> SimulateVisitor::simulateExprMakeArray(const ExprMakeArray *mka) {
        vector<SimNode *> simlist;
        // init with 0
        int total = int(mka->values.size());
        uint32_t stride = mka->recordType->getSizeOf();
        if ( !mka->doesNotNeedInit && !mka->initAllFields ) {
            int bytes = total * stride;
            SimNode * init0;
            if ( mka->useCMRES ) {
                if ( bytes==0 ) {
                    init0 = nullptr;
                } else if ( bytes <= 32 ) {
                    init0 = context.code->makeNodeUnrollNZ<SimNode_InitLocalCMResN>(bytes, mka->at, mka->extraOffset);
                } else {
                    init0 = context.code->makeNode<SimNode_InitLocalCMRes>(mka->at, mka->extraOffset, bytes);
                }
            } else if ( mka->useStackRef ) {
                init0 = context.code->makeNode<SimNode_InitLocalRef>(mka->at, mka->stackTop, mka->extraOffset, stride * total);
            } else {
                init0 = context.code->makeNode<SimNode_InitLocal>(mka->at, mka->stackTop + mka->extraOffset, stride * total);
            }
            if (init0) simlist.push_back(init0);
        }
        for ( int index=0; index != total; ++index ) {
            auto & val = mka->values[index];
            uint32_t offset = mka->extraOffset + index*stride;
            SimNode * cpy;
            if ( int run = plainConstantRun(mka, index) ) {
                uint32_t bytes = uint32_t(run) * stride;
                char ** cached = constantBlobs.lookup(val);
                char * blob = cached ? *cached : nullptr;
                if ( !blob ) {
                    blob = context.constStringHeap->allocate(bytes);
                    for ( int i=0; i!=run; ++i ) {
                        memcpy(blob + i*stride, &static_cast<const ExprConst *>(mka->values[index + i])->value, stride);
                    }
                    constantBlobs.insert_or_assign(val, blob);
                }
                SimNode * dst;
                if ( mka->useCMRES ) {
                    dst = context.code->makeNode<SimNode_GetCMResOfs>(mka->at, offset);
                } else if ( mka->useStackRef ) {
                    dst = context.code->makeNode<SimNode_GetLocalRefOff>(mka->at, mka->stackTop, offset);
                } else {
                    dst = context.code->makeNode<SimNode_GetLocal>(mka->at, mka->stackTop + offset);
                }
                auto src = context.code->makeNode<SimNode_ConstBlob>(mka->at, blob, bytes);
                simlist.push_back(context.code->makeNode<SimNode_CopyRefValue>(mka->at, dst, src, bytes));
                index += run - 1;
                continue;
            }
            if ( val->rtti_isMakeLocal() ) {
                // so what happens here, is we ask it for the generated commands and append it to this list only
                auto mkl = static_cast<ExprMakeLocal*>(val);
                auto lsim = sv_simulateLocal(mkl);
                simlist.insert(simlist.end(), lsim.begin(), lsim.end());
                continue;
            } else if ( mka->useCMRES ) {
                if (val->type->canCopy()) {
                    cpy = sv_makeLocalCMResCopy(mka->at, offset, val);
                } else {
                    cpy = sv_makeLocalCMResMove(mka->at, offset, val);
                }
            } else if ( mka->useStackRef ) {
                if (val->type->canCopy()) {
                    cpy = sv_makeLocalRefCopy(mka->at, mka->stackTop, offset, val);
                } else {
                    cpy = sv_makeLocalRefMove(mka->at, mka->stackTop, offset, val);
                }
            } else {
                if (val->type->canCopy()) {
                    cpy = sv_makeLocalCopy(mka->at, mka->stackTop + offset, val);
                } else {
                    cpy = sv_makeLocalMove(mka->at, mka->stackTop + offset, val);
                }
            }
            if ( !cpy ) {
                context.thisProgram->error("internal compilation error, can't generate array initialization", "", "", mka->at, CompilationError::internal_array);
            }
            simlist.push_back(cpy);
        }
        return simlist;
    }

    void SimulateVisitor::visit(const ExprMakeArray * expr) {
        const auto &at = expr->at;
        SimNode_Block * block;
        if ( expr->makeArrayOnHeap ) {
            // build array<T> on the heap; CMRES-style children fill arr.data in place (allocate_stack
            // set useCMRES so sv_simulateLocal below emits the CMRES element writes).
            uint32_t stride = expr->recordType->getSizeOf();
            uint32_t count = uint32_t(expr->values.size());
            block = context.code->makeNode<SimNode_MakeArrayHeap>(at, expr->stackTop, count, stride);
        } else if ( expr->useCMRES ) {
            block = context.code->makeNode<SimNode_MakeLocalCMRes>(at);
        } else {
            block = context.code->makeNode<SimNode_MakeLocal>(at, expr->stackTop);
        }
        auto simlist = sv_simulateLocal(expr);
        block->total = int(simlist.size());
        block->list = (SimNode **) context.code->allocate(sizeof(SimNode *)*block->total);
        for ( uint32_t i=0, is=block->total; i!=is; ++i )
            block->list[i] = simlist[i];
        setE(expr, block);
    }

    vector<SimNode *> SimulateVisitor::simulateExprMakeTuple(const ExprMakeTuple *mkt) {
        vector<SimNode *> simlist;
        // init with 0
        int total = int(mkt->values.size());
        if ( !mkt->doesNotNeedInit && !mkt->initAllFields ) {
            uint32_t sizeOf = mkt->makeType->getSizeOf();
            SimNode * init0;
            if ( mkt->useCMRES ) {
                if ( sizeOf==0 ) {
                    init0 = nullptr;
                } else if ( sizeOf <= 32 ) {
                    init0 = context.code->makeNodeUnrollNZ<SimNode_InitLocalCMResN>(sizeOf, mkt->at, mkt->extraOffset);
                } else {
                    init0 = context.code->makeNode<SimNode_InitLocalCMRes>(mkt->at, mkt->extraOffset, sizeOf);
                }
            } else if ( mkt->useStackRef ) {
                init0 = context.code->makeNode<SimNode_InitLocalRef>(mkt->at, mkt->stackTop, mkt->extraOffset, sizeOf);
            } else {
                init0 = context.code->makeNode<SimNode_InitLocal>(mkt->at, mkt->stackTop + mkt->extraOffset, sizeOf);
            }
            if (init0) simlist.push_back(init0);
        }
        auto offsets = mkt->makeType->getTupleFieldOffsets();
        for ( int index=0; index != total; ++index ) {
            auto & val = mkt->values[index];
            uint32_t offset = mkt->extraOffset + offsets[index];
            SimNode * cpy;
            if ( val->rtti_isMakeLocal() ) {
                // so what happens here, is we ask it for the generated commands and append it to this list only
                auto mkl = static_cast<ExprMakeLocal*>(val);
                auto lsim = sv_simulateLocal(mkl);
                simlist.insert(simlist.end(), lsim.begin(), lsim.end());
                continue;
            } else if ( mkt->useCMRES ) {
                if (val->type->canCopy()) {
                    cpy = sv_makeLocalCMResCopy(mkt->at, offset, val);
                } else {
                    cpy = sv_makeLocalCMResMove(mkt->at, offset, val);
                }
            } else if ( mkt->useStackRef ) {
                if (val->type->canCopy()) {
                    cpy = sv_makeLocalRefCopy(mkt->at, mkt->stackTop, offset, val);
                } else {
                    cpy = sv_makeLocalRefMove(mkt->at, mkt->stackTop, offset, val);
                }
            } else {
                if (val->type->canCopy()) {
                    cpy = sv_makeLocalCopy(mkt->at, mkt->stackTop + offset, val);
                } else {
                    cpy = sv_makeLocalMove(mkt->at, mkt->stackTop + offset, val);
                }
            }
            if ( !cpy ) {
                context.thisProgram->error("internal compilation error, can't generate array initialization", "", "", mkt->at, CompilationError::internal_tuple);
            }
            simlist.push_back(cpy);
        }
        return simlist;
    }

    void SimulateVisitor::visit(const ExprMakeTuple * expr) {
        const auto &at = expr->at;
        SimNode_Block * block;
        if ( expr->useCMRES ) {
            block = context.code->makeNode<SimNode_MakeLocalCMRes>(at);
        } else {
            block = context.code->makeNode<SimNode_MakeLocal>(at, expr->stackTop);
        }
        auto simlist = sv_simulateLocal(expr);
        block->total = int(simlist.size());
        block->list = (SimNode **) context.code->allocate(sizeof(SimNode *)*block->total);
        for ( uint32_t i=0, is=block->total; i!=is; ++i )
            block->list[i] = simlist[i];
        setE(expr, block);
    }

    // reader

    void SimulateVisitor::visit(const ExprReader * expr) {
        context.thisProgram->error("internal compilation error, calling 'simulate' on reader", "", "", expr->at, CompilationError::internal_macro);
        setE(expr, nullptr);
    }

    // label

    void SimulateVisitor::visit(const ExprLabel * expr) {
        context.thisProgram->error("internal compilation error, calling 'simulate' on label", "", "", expr->at, CompilationError::internal_label);
        setE(expr, nullptr);
    }

    // goto

    struct FunctionLabelCollector : ConstVisitor {
        vector<int32_t> labels;
        virtual bool canVisitMakeBlockBody ( const ExprMakeBlock * ) override { return false; }
        virtual void visit ( const ExprLabel * expr ) override {
            labels.push_back(expr->label);
        }
    };

    void SimulateVisitor::sv_collectKnownLabels() {
        auto & scope = labelScopes.back();
        if ( scope.known ) return;
        FunctionLabelCollector collector;
        scope.root->visit(collector);
        int32_t maxLabel = -1;
        for ( auto label : collector.labels ) maxLabel = das::max(maxLabel, label);
        scope.total = das::max(uint32_t(maxLabel + 1), 1u);
        auto known = (uint8_t *) context.code->allocate(scope.total);
        memset(known, 0, scope.total);
        for ( auto label : collector.labels ) if ( label>=0 ) known[label] = 1;
        scope.known = known;
    }

    void SimulateVisitor::visit(const ExprGoto * expr) {
        const auto &at = expr->at;
        SimNode * result = nullptr;
        if ( expr->subexpr ) {
            sv_collectKnownLabels();
            const auto & scope = labelScopes.back();
            result = context.code->makeNode<SimNode_Goto>(at, getE(expr->subexpr), scope.known, scope.total);
        } else {
            result = context.code->makeNode<SimNode_GotoLabel>(at, expr->label);
        }
#if DAS_ENABLE_KEEPALIVE
        if ( context.thisProgram->policies.keep_alive ) {
            result = context.code->makeNode<SimNode_KeepAlive>(at, result);
        }
#endif
        setE(expr, sv_foldingTick(at, result));
    }

    // r2v

    void SimulateVisitor::visit(const ExprRef2Value * expr) {
        const auto &at = expr->at;
        setE(expr, GetR2V(context, at, expr->type, getE(expr->subexpr)));
    }

    void SimulateVisitor::visit(const ExprAddr * expr) {
        const auto &at = expr->at;
        if ( !expr->func ) {
            context.thisProgram->error("internal compilation error, ExprAddr func is null", "", "", at, CompilationError::internal_function);
            setE(expr, nullptr);
            return;
        } else if ( programIndexOf(context,expr->func)<0 ) {
            context.thisProgram->error("internal compilation error, ExprAddr func->index is unused", "", "", at, CompilationError::internal_function);
            setE(expr, nullptr);
            return;

        }
        union {
            uint64_t    mnh;
            vec4f       cval;
        } temp;
        temp.cval = v_zero();
        if ( expr->func->module->isSolidContext ) {
            auto index = programIndexOf(context,expr->func);
            DAS_ASSERT(index>=0 && "address of unsued function? how?");
            temp.mnh = index;
            setE(expr, context.code->makeNode<SimNode_FuncConstValue>(at,temp.cval));
        } else {
            temp.mnh = expr->func->getMangledNameHash();
            setE(expr, context.code->makeNode<SimNode_FuncConstValueMnh>(at,temp.cval));
        }
    }

    void SimulateVisitor::visit(const ExprPtr2Ref * expr) {
        const auto &at = expr->at;
        if ( expr->subexpr->type && expr->subexpr->type->isDistinct() ) {
            setE(expr, getE(expr->subexpr));    // distinct deref is a compile-time relabel
        } else if ( expr->unsafeDeref ) {
            setE(expr, getE(expr->subexpr));
        } else {
            auto errorMessage = context.code->allocateName(", "+expr->subexpr->describe()+" is null");
            setE(expr, context.code->makeNode<SimNode_Ptr2Ref>(at, getE(expr->subexpr), errorMessage));
        }
    }

    void SimulateVisitor::visit(const ExprRef2Ptr * expr) {
        setE(expr, getE(expr->subexpr));
    }

    void SimulateVisitor::visit(const ExprNullCoalescing * expr) {
        const auto &at = expr->at;
        if ( expr->type->isRef() ) {
            setE(expr, context.code->makeNode<SimNode_NullCoalescingRef>(at, getE(expr->subexpr), getE(expr->defaultValue)));
        } else if ( expr->type->isHandle() ) {
            if ( auto resN = expr->type->annotation->simulateNullCoalescing(context, at, getE(expr->subexpr), getE(expr->defaultValue)) ) {
                setE(expr, resN);
            } else {
                context.thisProgram->error("internal compilation error, simulateNullCoalescing returned null", "", "", at, CompilationError::internal_expression);
            }
        } else if ( expr->type->isWideVectorType() ) {
            setE(expr, context.code->makeNode<SimNode_NullCoalescingWide>(at, getE(expr->subexpr), getE(expr->defaultValue), uint32_t(expr->type->getSizeOf())));
        } else {
            setE(expr, context.code->makeValueNode<SimNode_NullCoalescing>(expr->type->getR2VType(), at, getE(expr->subexpr), getE(expr->defaultValue)));
        }
    }

    void SimulateVisitor::visit(const ExprConstString * expr) {
        const auto &at = expr->at;
        if ( !expr->text.empty() ) {
            char* str = context.constStringHeap->impl_allocateString(expr->text);
            setE(expr, context.code->makeNode<SimNode_ConstString>(at, str));
        } else {
            setE(expr, context.code->makeNode<SimNode_ConstString>(at, nullptr));
        }
    }

    void SimulateVisitor::visit(const ExprStaticAssert * expr) {
        setE(expr, nullptr);
    }

    void SimulateVisitor::visit(const ExprAssert * expr) {
        const auto &at = expr->at;
        string message;
        if ( expr->arguments.size()==2 && expr->arguments[1]->rtti_isStringConstant() )
            message = static_cast<ExprConstString*>(expr->arguments[1])->getValue();
        setE(expr, context.code->makeNode<SimNode_Assert>(at, getE(expr->arguments[0]),
            context.constStringHeap->impl_allocateString(message)));
    }

    DAS_SIMNODE_CLASSES_BEGIN
    struct SimNode_AstGetExpression : SimNode_CallBase {
        DAS_PTR_NODE;
        SimNode_AstGetExpression ( const LineInfo & at, ExpressionPtr e, char * d )
            : SimNode_CallBase(at,"") {
            expr = e;
            descr = d;
        }
        virtual SimNode * copyNode ( Context & context, NodeAllocator * code ) override {
            auto that = (SimNode_AstGetExpression *) SimNode::copyNode(context, code);
            that->descr = code->allocateName(descr);
            return that;
        }
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(AstGetExpression);
            V_ARG(descr);
            V_END();
        }
        __forceinline char * compute(Context &) {
            DAS_PROFILE_NODE
            return (char *) expr->clone();
        }
        Expression *  expr;   // requires RTTI
        char *        descr;
    };
    DAS_SIMNODE_CLASSES_END

    void SimulateVisitor::visit(const ExprQuote * expr) {
        const auto &at = expr->at;
        DAS_ASSERTF(expr->arguments.size()==1,"Quote expects to return only one ExpressionPtr."
        "We should not be here, since typeinfer should catch the mismatch.");
        TextWriter ss;
        ss << *expr->arguments[0];
        char * descr = context.code->allocateName(ss.str());
        setE(expr, context.code->makeNode<SimNode_AstGetExpression>(at, expr->arguments[0], descr));
    }

    void SimulateVisitor::visit(const ExprDebug * expr) {
        const auto &at = expr->at;
        TypeInfo * pTypeInfo = context.thisHelper->makeTypeInfo(nullptr, expr->arguments[0]->type);
        string message;
        if ( expr->arguments.size()==2 && expr->arguments[1]->rtti_isStringConstant() )
            message = static_cast<ExprConstString*>(expr->arguments[1])->getValue();
        char * text = context.constStringHeap->impl_allocateString(message);
        if ( expr->arguments[0]->type->getArgumentSlots()!=1 ) {
            setE(expr, context.code->makeNode<SimNode_DebugWide>(at, getE(expr->arguments[0]), pTypeInfo, text));
        } else {
            setE(expr, context.code->makeNode<SimNode_Debug>(at, getE(expr->arguments[0]), pTypeInfo, text));
        }
    }

    void SimulateVisitor::visit(const ExprMemZero * expr) {
        const auto &at = expr->at;
        const auto & subexpr = expr->arguments[0];
        uint32_t dataSize = subexpr->type->getSizeOf();
        setE(expr, context.code->makeNode<SimNode_MemZero>(at, getE(subexpr), dataSize));
    }

    void SimulateVisitor::visit(const ExprMakeGenerator * expr) {
        const auto &at = expr->at;
        DAS_ASSERTF(0, "we should not be here ever, ExprMakeGenerator should completly fold during type inference.");
        context.thisProgram->error("internal compilation error, generating node for ExprMakeGenerator", "", "", at, CompilationError::internal_generator);
        setE(expr, nullptr);
    }

    void SimulateVisitor::visit(const ExprYield * expr) {
        const auto &at = expr->at;
        DAS_ASSERTF(0, "we should not be here ever, ExprYield should completly fold during type inference.");
        context.thisProgram->error("internal compilation error, generating node for ExprYield", "", "", at, CompilationError::internal_generator);
        setE(expr, nullptr);
    }

    void SimulateVisitor::visit(const ExprArrayComprehension * expr) {
        const auto &at = expr->at;
        DAS_ASSERTF(0, "we should not be here ever, ExprArrayComprehension should completly fold during type inference.");
        context.thisProgram->error("internal compilation error, generating node for ExprArrayComprehension", "", "", at, CompilationError::internal_array);
        setE(expr, nullptr);
    }

    void SimulateVisitor::preVisit(const ExprMakeBlock * expr) {
        labelScopes.push_back({ expr->block });
    }

    void SimulateVisitor::visit(const ExprMakeBlock * expr) {
        labelScopes.pop_back();
        const auto &at = expr->at;
        gc_guard gc_scope;
        auto blk = static_cast<ExprBlock*>(expr->block);
        uint32_t argSp = blk->stackTop;
        auto bt = blk->makeBlockType();
        auto debuggerOrGC = context.gcEnabled || context.debugger;
        // unique: the info cache is keyed by block TYPE, and this info carries per-instance locals
        auto info = context.thisHelper->makeInvokeableTypeDebugInfo(bt, blk->at, debuggerOrGC);
        if ( debuggerOrGC ) {
            info->spaceId = context.thisHelper->currentSpaceId;
            context.thisHelper->appendLocalVariables(info, (Expression *)expr);
        }
        setE(expr, context.code->makeNode<SimNode_MakeBlock>(at, getE(expr->block), argSp, expr->stackTop, info));
    }

    // include/daScript/simulate/ARCHITECTURE_WIDE_VECTORS.md#wide-invoke
    SimNode_CallBase * SimulateVisitor::sv_makeWideInvoke ( const ExprInvoke * expr, uint32_t methodOffset ) {
        const auto &at = expr->at;
        auto blockT = expr->arguments[0]->type;
        int first = expr->isInvokeMethod ? 1 : 0;
        int nArg = int(expr->arguments.size()) - first;
        SimNode_CallWideBase * pInvoke;
        if ( blockT->baseType==Type::tBlock ) {
            pInvoke = context.code->makeNode<SimNode_InvokeWide>(at);
        } else if ( blockT->baseType==Type::tString ) {
            auto errorMessage = context.code->allocateName(", "+expr->arguments[0]->describe());
            pInvoke = context.code->makeNode<SimNode_InvokeFnByNameWide>(at, errorMessage);
        } else {
            auto kind = SimNode_InvokeFunctionWide::Kind::lambda;
            if ( blockT->baseType==Type::tFunction ) {
                kind = expr->isInvokeMethod ? SimNode_InvokeFunctionWide::Kind::method : SimNode_InvokeFunctionWide::Kind::function;
            }
            auto errorMessage = context.code->allocateName(", "+expr->arguments[0]->describe());
            auto pFn = context.code->makeNode<SimNode_InvokeFunctionWide>(at, kind, errorMessage);
            pFn->methodOffset = methodOffset;
            pInvoke = pFn;
        }
        pInvoke->wideResult = expr->type && expr->type->getArgumentSlots()!=1;
        pInvoke->copyOrMoveResult = expr->isCopyOrMove();
        if ( pInvoke->copyOrMoveResult ) {
            pInvoke->cmresEval = context.code->makeNode<SimNode_GetLocal>(at, expr->stackTop);
        }
        for ( int a=0; a!=nArg; ++a ) {
            pInvoke->argSlots[a] = uint8_t(expr->arguments[a+first]->type->getArgumentSlots());
        }
        return pInvoke;
    }

    void SimulateVisitor::visit(const ExprInvoke * expr) {
        const auto &at = expr->at;
        auto blockT = expr->arguments[0]->type;
        SimNode_CallBase * pInvoke;
        uint32_t methodOffset = 0;
        if ( expr->isInvokeMethod ) {
            auto field = expr->methodField();
            if ( !field ) {
                context.thisProgram->error("internal compilation error, invoke method expects field", "", "", at, CompilationError::internal_field);
                setE(expr, nullptr);
                return;
            }
            methodOffset = field->fieldRef->offset;
        }
        bool wideInvoke = expr->type && expr->type->getArgumentSlots()!=1;
        for ( size_t i=1, is=expr->arguments.size(); i!=is; ++i ) {
            wideInvoke |= expr->arguments[i]->type && expr->arguments[i]->type->getArgumentSlots()!=1;
        }
        if ( wideInvoke ) {
            pInvoke = sv_makeWideInvoke(expr, methodOffset);
        } else {
            if ( expr->isCopyOrMove() ) {
                DAS_ASSERTF ( blockT->baseType!=Type::tString, "its never CMRES for named function" );
                auto getSp = context.code->makeNode<SimNode_GetLocal>(at, expr->stackTop);
                if ( blockT->baseType==Type::tBlock ) {
                    pInvoke = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_InvokeAndCopyOrMove>(
                                                        int(expr->arguments.size()), at, getSp);
                } else if ( blockT->baseType==Type::tFunction && expr->isInvokeMethod ) {
                    auto errorMessage = context.code->allocateName(", "+expr->arguments[0]->describe());
                    pInvoke = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_InvokeAndCopyOrMoveMethod>(
                                                        int(expr->arguments.size()-1), at, getSp, errorMessage);
                    ((SimNode_InvokeAndCopyOrMoveMethodAny *) pInvoke)->methodOffset = methodOffset;
                } else if ( blockT->baseType==Type::tFunction ) {
                    auto errorMessage = context.code->allocateName(", "+expr->arguments[0]->describe());
                    pInvoke = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_InvokeAndCopyOrMoveFn>(
                                                        int(expr->arguments.size()), at, getSp, errorMessage);
                } else {
                    auto errorMessage = context.code->allocateName(", "+expr->arguments[0]->describe());
                    pInvoke = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_InvokeAndCopyOrMoveLambda>(
                                                        int(expr->arguments.size()), at, getSp, errorMessage);
                }
            } else {
                if ( blockT->baseType==Type::tString ) {
                    auto errorMessage = context.code->allocateName(", "+expr->arguments[0]->describe());
                    pInvoke = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_InvokeFnByName>(int(expr->arguments.size()), at, errorMessage);
                } else if ( blockT->baseType==Type::tBlock ) {
                    pInvoke = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_Invoke>(int(expr->arguments.size()), at);
                } else if ( blockT->baseType==Type::tFunction && expr->isInvokeMethod ) {
                    auto errorMessage = context.code->allocateName(", "+expr->arguments[0]->describe());
                    pInvoke = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_InvokeMethod>(int(expr->arguments.size()-1), at, errorMessage);
                    ((SimNode_InvokeMethodAny *) pInvoke)->methodOffset = methodOffset;
                } else if ( blockT->baseType==Type::tFunction ) {
                    auto errorMessage = context.code->allocateName(", "+expr->arguments[0]->describe());
                    pInvoke = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_InvokeFn>(int(expr->arguments.size()), at, errorMessage);
                } else {
                    auto errorMessage = context.code->allocateName(", "+expr->arguments[0]->describe());
                    pInvoke = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_InvokeLambda>(int(expr->arguments.size()), at, errorMessage);
                }
            }
        }
        pInvoke->debugInfo = at;
        // the invoked frame reads &pInvoke->debugInfo, not the keep-alive wrapper setE gets
        if ( context.thisHelper ) context.thisHelper->stampSimNode(expr, pInvoke->debugInfo);
        int nArg = (int) expr->arguments.size();
        if ( expr->isInvokeMethod ) nArg --;
        if ( nArg ) {
            pInvoke->arguments = (SimNode **) context.code->allocate(nArg * sizeof(SimNode *));
            pInvoke->nArguments = nArg;
            if ( !expr->isInvokeMethod ) {
                for ( int a=0; a!=nArg; ++a ) {
                    pInvoke->arguments[a] = getE(expr->arguments[a]);
                }
            } else {
                for ( int a=0; a!=nArg; ++a ) {
                    pInvoke->arguments[a] = getE(expr->arguments[a+1]);
                }
            }
        } else {
            pInvoke->arguments = nullptr;
            pInvoke->nArguments = 0;
        }
        setE(expr, sv_keepAlive(at, pInvoke));
    }

    void SimulateVisitor::visit(const ExprErase * expr) {
        const auto &at = expr->at;
        auto cont = getE(expr->arguments[0]);
        auto val = getE(expr->arguments[1]);
        if ( expr->arguments[0]->type->isGoodTableType() ) {
            uint32_t valueTypeSize = expr->arguments[0]->type->secondType->getSizeOf();
            Type valueType = expr->arguments[0]->type->firstType->getR2VType();
            if ( !expr->arguments[0]->type->firstType->isWorkhorseType() && !expr->arguments[0]->type->firstType->isWideVectorType() ) {
                val = context.code->makeNode<SimNode_CastToWorkhorse>(at, val);
            }
            setE(expr, context.code->makeTableKeyNode<SimNode_TableErase>(valueType, at, cont, val, valueTypeSize));
        } else {
            DAS_ASSERTF(0, "we should not even be here. erase can only accept tables. infer type should have failed.");
            context.thisProgram->error("internal compilation error, generating erase for non-table type", "", "", at, CompilationError::internal_table);
            setE(expr, nullptr);
        }
    }

    void SimulateVisitor::visit(const ExprSetInsert * expr) {
        const auto &at = expr->at;
        auto cont = getE(expr->arguments[0]);
        auto val = getE(expr->arguments[1]);
        if ( expr->arguments[0]->type->isGoodTableType() ) {
            DAS_ASSERTF(expr->arguments[0]->type->secondType->getSizeOf()==0,"Expecting value type size to be 0 for set insert");
            Type valueType = expr->arguments[0]->type->firstType->getR2VType();
            if ( !expr->arguments[0]->type->firstType->isWorkhorseType() && !expr->arguments[0]->type->firstType->isWideVectorType() ) {
                val = context.code->makeNode<SimNode_CastToWorkhorse>(at, val);
            }
            setE(expr, context.code->makeTableKeyNode<SimNode_TableSetInsert>(valueType, at, cont, val));
        } else {
            DAS_ASSERTF(0, "we should not even be here. erase can only accept tables. infer type should have failed.");
            context.thisProgram->error("internal compilation error, generating set insert for non-table type", "", "", at, CompilationError::internal_table);
            setE(expr, nullptr);
        }
    }

    void SimulateVisitor::visit(const ExprFind * expr) {
        const auto &at = expr->at;
        auto cont = getE(expr->arguments[0]);
        if ( expr->arguments[0]->type->isGoodTableType() ) {
            uint32_t valueTypeSize = expr->arguments[0]->type->secondType->getSizeOf();
            const auto & keyT = expr->arguments[0]->type->firstType;
            uint64_t keyHash = 0u;
            if ( char * keyStr = bakeConstStringKey(context, expr->arguments[1], keyT, keyHash) ) {
                setE(expr, context.code->makeNode<SimNode_TableFind_WithHash>(at, cont, keyStr, keyHash, valueTypeSize));
            } else {
                auto val = getE(expr->arguments[1]);
                Type valueType = keyT->getR2VType();
                if ( !keyT->isWorkhorseType() && !keyT->isWideVectorType() ) {
                    val = context.code->makeNode<SimNode_CastToWorkhorse>(at, val);
                }
                setE(expr, context.code->makeTableKeyNode<SimNode_TableFind>(valueType, at, cont, val, valueTypeSize));
            }
        } else {
            DAS_ASSERTF(0, "we should not even be here. find can only accept tables. infer type should have failed.");
            context.thisProgram->error("internal compilation error, generating find for non-table type", "", "", at, CompilationError::internal_table);
            setE(expr, nullptr);
        }
    }

    void SimulateVisitor::visit(const ExprKeyExists * expr) {
        const auto &at = expr->at;
        auto cont = getE(expr->arguments[0]);
        if ( expr->arguments[0]->type->isGoodTableType() ) {
            uint32_t valueTypeSize = expr->arguments[0]->type->secondType->getSizeOf();
            const auto & keyT = expr->arguments[0]->type->firstType;
            uint64_t keyHash = 0u;
            if ( char * keyStr = bakeConstStringKey(context, expr->arguments[1], keyT, keyHash) ) {
                setE(expr, context.code->makeNode<SimNode_KeyExists_WithHash>(at, cont, keyStr, keyHash, valueTypeSize));
            } else {
                auto val = getE(expr->arguments[1]);
                Type valueType = keyT->getR2VType();
                if ( !keyT->isWorkhorseType() && !keyT->isWideVectorType() ) {
                    val = context.code->makeNode<SimNode_CastToWorkhorse>(at, val);
                }
                setE(expr, context.code->makeTableKeyNode<SimNode_KeyExists>(valueType, at, cont, val, valueTypeSize));
            }
        } else {
            DAS_ASSERTF(0, "we should not even be here. find can only accept tables. infer type should have failed.");
            context.thisProgram->error("internal compilation error, generating find for non-table type", "", "", at, CompilationError::internal_table);
            setE(expr, nullptr);
        }
    }

    void SimulateVisitor::visit(const ExprIs * expr) {
        const auto &at = expr->at;
        DAS_ASSERTF(0, "we should not even be here. 'is' should resolve to const during infer pass.");
        context.thisProgram->error("internal compilation error, generating 'is'", "", "", at, CompilationError::internal_expression);
        setE(expr, nullptr);
    }

    void SimulateVisitor::visit(const ExprTypeDecl * expr) {
        const auto &at = expr->at;
        if ( expr->type && expr->type->getArgumentSlots()!=1 ) {
            setE(expr, context.code->makeNode<SimNode_ZeroWide>(at, uint32_t(expr->type->getSizeOf())));
        } else {
            setE(expr, context.code->makeNode<SimNode_ConstValue>(at, v_zero()));
        }
    }

    void SimulateVisitor::visit(const ExprTypeInfo * expr) {
        const auto &at = expr->at;
        if ( !expr->macro ) {
            DAS_ASSERTF(0, "we should not even be here. typeinfo should resolve to const during infer pass.");
            context.thisProgram->error("internal compilation error, generating typeinfo(...)", "", "", at, CompilationError::internal_macro);
            setE(expr, nullptr);
        } else {
            string errors;
            auto node = expr->macro->simluate(&context, (Expression*)expr, errors);
            if ( !node || !errors.empty() ) {
                context.thisProgram->error("typeinfo(" + expr->trait + "...) macro generated no node; " + errors,
                    "", "", at, CompilationError::runtime_macro);
            }
            setE(expr, node);
        }
    }

    void SimulateVisitor::visit(const ExprDelete * expr) {
        const auto &at = expr->at;
        uint32_t total = uint32_t(expr->subexpr->type->getCountOf());
        DAS_ASSERTF(total==1,"we should not be deleting more than one at a time");
        auto sube = getE(expr->subexpr);
        if ( expr->subexpr->type->baseType==Type::tArray ) {
            auto stride = expr->subexpr->type->firstType->getSizeOf();
            auto errorMessage = context.code->allocateName(", "+expr->describe());
            setE(expr, context.code->makeNode<SimNode_DeleteArray>(at, sube, total, stride, errorMessage));
        } else if ( expr->subexpr->type->baseType==Type::tTable ) {
            auto vts_add_kts = expr->subexpr->type->firstType->getSizeOf() +
                expr->subexpr->type->secondType->getSizeOf();
            auto errorMessage = context.code->allocateName(", "+expr->describe());
            setE(expr, context.code->makeNode<SimNode_DeleteTable>(at, sube, total, vts_add_kts, errorMessage));
        } else if ( expr->subexpr->type->baseType==Type::tPointer ) {
            if ( expr->subexpr->type->firstType->baseType==Type::tStructure ) {
                bool persistent = expr->subexpr->type->firstType->structType->persistent;
                if ( expr->subexpr->type->firstType->structType->isClass ) {
                    if ( expr->sizeexpr ) {
                        auto sze = getE(expr->sizeexpr);
                        setE(expr, context.code->makeNode<SimNode_DeleteClassPtr>(at, sube, total, sze, persistent));
                    } else {
                        context.thisProgram->error("internal compiler error: SimNode_DeleteClassPtr needs size expression", "", "",
                                                at, CompilationError::internal_expression );
                        setE(expr, nullptr);
                    }
                } else {
                    auto structSize = expr->subexpr->type->firstType->getSizeOf();
                    bool isLambda = expr->subexpr->type->firstType->structType->isLambda;
                    setE(expr, context.code->makeNode<SimNode_DeleteStructPtr>(at, sube, total, structSize, persistent, isLambda));
                }
            } else if ( expr->subexpr->type->firstType->baseType==Type::tTuple ) {
                auto structSize = expr->subexpr->type->firstType->getSizeOf();
                setE(expr, context.code->makeNode<SimNode_DeleteStructPtr>(at, sube, total, structSize, false, false));
            } else if ( expr->subexpr->type->firstType->baseType==Type::tVariant ) {
                auto structSize = expr->subexpr->type->firstType->getSizeOf();
                setE(expr, context.code->makeNode<SimNode_DeleteStructPtr>(at, sube, total, structSize, false, false));
            } else {
                auto ann = expr->subexpr->type->firstType->annotation;
                DAS_ASSERT(ann->canDeletePtr() && "has to be able to delete ptr");
                auto resN = ann->simulateDeletePtr(context, at, sube, total);
                if ( !resN ) {
                    context.thisProgram->error("integration error, simulateDelete returned null", "", "",
                                               at, CompilationError::internal_expression );
                }
                setE(expr, resN);
            }
        } else if ( expr->subexpr->type->baseType==Type::tHandle ) {
            auto ann = expr->subexpr->type->annotation;
            DAS_ASSERT(ann->canDelete() && "has to be able to delete");
            auto resN = ann->simulateDelete(context, at, sube, total);
            if ( !resN ) {
                context.thisProgram->error("integration error, simulateDelete returned null", "", "",
                                           at, CompilationError::internal_expression );
            }
            setE(expr, resN);
        } else if ( expr->subexpr->type->baseType==Type::tLambda ) {
            auto errorMessage = context.code->allocateName(", "+expr->describe());
            setE(expr, context.code->makeNode<SimNode_DeleteLambda>(at, sube, total, errorMessage));
        } else {
            DAS_ASSERTF(0, "we should not be here. this is delete for unsupported type. infer types should have failed.");
            context.thisProgram->error("internal compiler error: generating node for unsupported ExprDelete", "", "", at, CompilationError::internal_expression);
            setE(expr, nullptr);
        }
    }

    SimNode * SimulateVisitor::sv_trySimulate_Cast(const ExprCast * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType) {
        return sv_trySimulate(expr->subexpr, extraOffset, r2vType);
    }

    // include/daScript/simulate/ARCHITECTURE_HOT_PATH.md#sanctioned-hot-path-additions
    static bool answersOnlyItsOwnEval ( const Expression * expr ) {
        if ( expr->rtti_isOp3() ) {
            auto op3 = static_cast<const ExprOp3 *>(expr);
            return answersOnlyItsOwnEval(op3->left) || answersOnlyItsOwnEval(op3->right);
        } else if ( expr->rtti_isCallFunc() ) {
            auto call = static_cast<const ExprCallFunc *>(expr);
            return call->func && call->func->builtIn;
        } else if ( expr->rtti_isAddr() ) {
            return true;
        } else if ( expr->rtti_isCast() ) {
            return answersOnlyItsOwnEval(static_cast<const ExprCast *>(expr)->subexpr);
        } else if ( expr->rtti_isNullCoalescing() ) {
            return answersOnlyItsOwnEval(static_cast<const ExprNullCoalescing *>(expr)->defaultValue);
        }
        return false;
    }

    // include/daScript/simulate/ARCHITECTURE_HOT_PATH.md#sanctioned-hot-path-additions
    static bool readsThroughAnotherSlot ( const ExprCast * expr ) {
        const auto & fromType = expr->subexpr->type;
        const auto & toType = expr->type;
        if ( !expr->reinterpret || fromType->isRef() || toType->isRef() ) return false;
        if ( fromType->getR2VType() == toType->getR2VType() ) return false;
        return answersOnlyItsOwnEval(expr->subexpr);
    }

    void SimulateVisitor::visit(const ExprCast * expr) {
        auto se = getE(expr->subexpr);
        if ( readsThroughAnotherSlot(expr) ) {
            se = context.code->makeNode<SimNode_ReinterpretSlot>(expr->at, se);
        }
        setE(expr, se);
    }

    void SimulateVisitor::visit(const ExprAscend * expr) {
        const auto &at = expr->at;
        auto se = getE(expr->subexpr);
        if ( expr->allocate_on_stack && !expr->needTypeInfo ) {
            // the make-local sub-expression already builds into the frame slot and returns sp+stackTop
            setE(expr, se);
            return;
        }
        auto bytes = expr->subexpr->type->getSizeOf();
        TypeInfo * typeInfo = nullptr;
        if ( expr->needTypeInfo ) {
            typeInfo = context.thisHelper->makeTypeInfo(nullptr, expr->subexpr->type);
        }
        SimNode * result;
        auto ascBaseT = expr->subexpr->type;    // element view - may be a fixed-array chain
        while ( ascBaseT->baseType==Type::tFixedArray && ascBaseT->firstType ) ascBaseT = ascBaseT->firstType;
        if ( ascBaseT->baseType==Type::tHandle ) {
            DAS_ASSERTF(expr->useStackRef,"new of handled type should always be over stackref");
            auto ne = ascBaseT->annotation->simulateGetNew(context, at);
            result = context.code->makeNode<SimNode_AscendNewHandleAndRef>(at, se, ne, bytes, expr->stackTop);
        } else {
            bool persistent = false;
            if ( ascBaseT->baseType==Type::tStructure ) {
                persistent = ascBaseT->structType->persistent;
            }
            if ( expr->useStackRef ) {
                result = context.code->makeNode<SimNode_AscendAndRef>(at, se, bytes, expr->stackTop, typeInfo, persistent);
            } else {
                result = context.code->makeNode<SimNode_Ascend<false>>(at, se, bytes, typeInfo, persistent);
            }
        }
        setE(expr, result);
    }

    void SimulateVisitor::visit(const ExprNew * expr) {
        const auto &at = expr->at;
        SimNode * newNode;
        auto newBaseT = expr->typeexpr;     // element view - may be a fixed-array chain
        while ( newBaseT->baseType==Type::tFixedArray && newBaseT->firstType ) newBaseT = newBaseT->firstType;
        if ( newBaseT->baseType == Type::tHandle ) {
            DAS_ASSERT(newBaseT->annotation->canNew() && "how???");
            if ( expr->initializer ) {
                auto pCall = static_cast<SimNode_CallBase *>(expr->func->makeSimNode(context, expr->arguments));
                sv_simulateCall(expr->func, expr, pCall);
                pCall->cmresEval = newBaseT->annotation->simulateGetNew(context, at);
                if ( !pCall->cmresEval ) {
                    context.thisProgram->error("integration error, simulateGetNew returned null", "", "",
                                            at, CompilationError::internal_expression );
                }
                setE(expr, pCall);
                return;
            } else {
                newNode = newBaseT->annotation->simulateGetNew(context, at);
                if ( !newNode ) {
                    context.thisProgram->error("integration error, simulateGetNew returned null", "", "",
                                            at, CompilationError::internal_expression );
                }
            }
        } else {
            bool persistent = false;
            if ( newBaseT->baseType == Type::tStructure ) {
                persistent = newBaseT->structType->persistent;
            }
            // expr->type is FA(...,ptr) for `new T[N]` - walk to the pointer node for the pointee size
            auto ptrT = expr->type;
            while ( ptrT->baseType==Type::tFixedArray && ptrT->firstType ) ptrT = ptrT->firstType;
            int32_t bytes = ptrT->firstType->getBaseSizeOf();
            if ( expr->initializer && expr->func->hasWideSignature() ) {
                auto pCall = context.code->makeNode<SimNode_NewWithInitializerWide>(at, uint32_t(bytes), persistent);
                for ( size_t a=0, as=expr->func->arguments.size(); a!=as; ++a ) {
                    pCall->argSlots[a] = uint8_t(expr->func->arguments[a]->type->getArgumentSlots());
                }
                sv_simulateCall(expr->func, expr, pCall);
                newNode = pCall;
            } else if ( expr->initializer ) {
                auto pCall = (SimNode_CallBase *) context.code->makeNodeUnrollAny<SimNode_NewWithInitializer>(
                    int(expr->arguments.size()), at, bytes, persistent);
                pCall->cmresEval = nullptr;
                sv_simulateCall(expr->func, expr, pCall);
                newNode = pCall;
            } else if ( expr->allocate_on_stack ) {
                newNode = context.code->makeNode<SimNode_NewStack>(at, expr->stackTop, uint32_t(bytes));
            } else {
                newNode = context.code->makeNode<SimNode_New>(at, bytes, persistent);
            }
        }
        if ( expr->type->baseType==Type::tFixedArray ) {
            uint32_t count = expr->type->getCountOf();
            setE(expr, context.code->makeNode<SimNode_NewArray>(at, newNode, expr->stackTop, count));
        } else {
            setE(expr, newNode);
        }
    }

    SimNode * SimulateVisitor::sv_trySimulate_At(const ExprAt * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType) {
        const auto &at = expr->at;
        if ( expr->subexpr->type->isVectorType() ) {
            return nullptr;
        } else if ( expr->subexpr->type->isGoodTableType() ) {
            return nullptr;
        } else if ( expr->subexpr->type->isHandle() ) {
            auto annotation = expr->subexpr->type->annotation;
            uint32_t stride = 0, count = 0;
            if ( expr->index->rtti_isConstant() && annotation->constIndexLayout(stride, count) ) {
                uint32_t idxC = cast<uint32_t>::to(static_cast<ExprConst *>(expr->index)->value);
                if ( idxC >= count ) {
                    context.thisProgram->error("matrix index out of range", "", "",
                        expr->subexpr->at, CompilationError::exceeds_array_index);
                    return nullptr;
                }
                gc_local<TypeDecl> readType = new TypeDecl(r2vType->baseType, cppBindingLineInfo());
                if ( auto tnode = sv_trySimulate(expr->subexpr, idxC*stride + extraOffset, readType.ptr) ) {
                    return tnode;
                }
            }
            auto prv = simulateExpression(expr->subexpr);
            auto pidx = simulateExpression(expr->index);
            SimNode * result;
            if ( r2vType->baseType!=Type::none ) {
                result = annotation->simulateGetAtR2V(context, at, r2vType, prv, pidx, extraOffset, expr->subexpr->type->isConst());
                if ( !result ) {
                    context.thisProgram->error("integration error, simulateGetAtR2V returned null", "", "",
                                               at, CompilationError::internal_expression );
                }
            } else {
                result = annotation->simulateGetAt(context, at, r2vType, prv, pidx, extraOffset, expr->subexpr->type->isConst());
                if ( !result ) {
                    context.thisProgram->error("integration error, simulateGetAt returned null", "", "",
                                               at, CompilationError::internal_expression );
                }
            }
            return result;
        } else if ( expr->subexpr->type->isGoodArrayType() ) {
            auto prv = simulateExpression(expr->subexpr);
            auto pidx = simulateExpression(expr->index);
            uint32_t stride = expr->subexpr->type->firstType->getSizeOf();
            if ( r2vType->baseType!=Type::none ) {
                switch ( expr->index->type->baseType ) {
                case Type::tInt64:  return context.code->makeValueNode<SimNode_ArrayAtR2V_I64>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset);
                case Type::tUInt64: return context.code->makeValueNode<SimNode_ArrayAtR2V_U64>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset);
                default:
                    if ( expr->noBoundCheck ) {
                        return context.code->makeValueNode<SimNode_ArrayAtR2VU>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset);
                    }
                    return context.code->makeValueNode<SimNode_ArrayAtR2V>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset);
                }
            } else {
                switch ( expr->index->type->baseType ) {
                case Type::tInt64:  return context.code->makeNode<SimNode_ArrayAt_I64>(at, prv, pidx, stride, extraOffset);
                case Type::tUInt64: return context.code->makeNode<SimNode_ArrayAt_U64>(at, prv, pidx, stride, extraOffset);
                default:
                    if ( expr->noBoundCheck ) {
                        return context.code->makeNode<SimNode_ArrayAtU>(at, prv, pidx, stride, extraOffset);
                    }
                    return context.code->makeNode<SimNode_ArrayAt>(at, prv, pidx, stride, extraOffset);
                }
            }
        } else if ( expr->subexpr->type->isPointer() ) {
            uint32_t stride = expr->subexpr->type->firstType->getSizeOf();
            auto prv = simulateExpression(expr->subexpr);
            auto pidx = simulateExpression(expr->index);
            if ( r2vType->baseType!=Type::none ) {
                switch ( expr->index->type->baseType ) {
                case Type::tInt:    return context.code->makeValueNode<SimNode_PtrAtR2V_Int>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset);
                case Type::tUInt:   return context.code->makeValueNode<SimNode_PtrAtR2V_UInt>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset);
                case Type::tInt64:  return context.code->makeValueNode<SimNode_PtrAtR2V_Int64>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset);
                case Type::tUInt64: return context.code->makeValueNode<SimNode_PtrAtR2V_UInt64>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset);
                default:
                    context.thisProgram->error("internal compilation error, generating ptr at for unsupported index type " + expr->index->type->describe(), "", "", at, CompilationError::internal_expression);
                    return nullptr;
                };
            } else {
                switch ( expr->index->type->baseType ) {
                case Type::tInt:    return context.code->makeNode<SimNode_PtrAt<int32_t>>(at, prv, pidx, stride, extraOffset);
                case Type::tUInt:   return context.code->makeNode<SimNode_PtrAt<uint32_t>>(at, prv, pidx, stride, extraOffset);
                case Type::tInt64:  return context.code->makeNode<SimNode_PtrAt<int64_t>>(at, prv, pidx, stride, extraOffset);
                case Type::tUInt64: return context.code->makeNode<SimNode_PtrAt<uint64_t>>(at, prv, pidx, stride, extraOffset);
                default:
                    context.thisProgram->error("internal compilation error, generating ptr at for unsupported index type " + expr->index->type->describe(), "", "", at, CompilationError::internal_expression);
                    return nullptr;
                };
            }
        } else {
            uint32_t range = uint32_t(expr->subexpr->type->fixedDim);
            uint32_t stride = expr->subexpr->type->getStride();
            if ( expr->index->rtti_isConstant() ) {
            // if its constant index, like a[3]..., we try to let node bellow simulate
                auto idxCE = static_cast<ExprConst*>(expr->index);
                auto idxBT = expr->index->type->baseType;
                bool idxSigned = (idxBT == Type::tInt || idxBT == Type::tInt64);
                // Read at the index's natural width so int64 / uint64 constants
                // outside the int32 range are NOT silently truncated (e.g. an
                // int64 const 5_000_000_000 would otherwise land as 705032704
                // and produce a wrong "out of range" message + wrong idxC).
                int64_t idx64;
                if ( idxBT == Type::tInt64 ) {
                    idx64 = cast<int64_t>::to(idxCE->value);
                } else if ( idxBT == Type::tUInt64 ) {
                    uint64_t u = cast<uint64_t>::to(idxCE->value);
                    // Anything beyond INT64_MAX is far out of range; clamp into a
                    // representable form for the "out of range" diagnostic only.
                    idx64 = (u > uint64_t(INT64_MAX)) ? INT64_MAX : int64_t(u);
                } else if ( idxBT == Type::tUInt ) {
                    idx64 = int64_t(cast<uint32_t>::to(idxCE->value));
                } else {
                    // tInt and any other narrow integer fall-through
                    idx64 = int64_t(cast<int32_t>::to(idxCE->value));
                }
                if ( (idxSigned && idx64<0) || uint64_t(idx64) >= uint64_t(range) ) {
                    string idxStr;
                    if ( idxBT == Type::tUInt64 )      idxStr = to_string(cast<uint64_t>::to(idxCE->value));
                    else if ( idxBT == Type::tUInt )   idxStr = to_string(uint32_t(idx64));
                    else                               idxStr = to_string(idx64);
                    context.thisProgram->error("index out of range " + idxStr + " of " + to_string(range) + ", " + expr->describe(), "", "",
                        at, CompilationError::exceeds_array);
                    return nullptr;
                }
                uint32_t idxC = uint32_t(idx64);
                auto tnode = sv_trySimulate(expr->subexpr, extraOffset + idxC*stride, r2vType);
                if ( tnode ) {
                    return tnode;
                }
            }
            // regular scenario
            auto prv = simulateExpression(expr->subexpr);
            auto pidx = simulateExpression(expr->index);
            auto errorMessage = context.code->allocateName(", "+expr->describe());
            if ( r2vType->baseType!=Type::none ) {
                switch ( expr->index->type->baseType ) {
                case Type::tInt64:
                    if ( expr->noBoundCheck ) return context.code->makeValueNode<SimNode_AtR2V_I64U>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset, range);
                    return context.code->makeValueNode<SimNode_AtR2V_I64>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset, range, errorMessage);
                case Type::tUInt64:
                    if ( expr->noBoundCheck ) return context.code->makeValueNode<SimNode_AtR2V_U64U>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset, range);
                    return context.code->makeValueNode<SimNode_AtR2V_U64>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset, range, errorMessage);
                default:
                    if ( expr->noBoundCheck ) return context.code->makeValueNode<SimNode_AtR2VU>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset, range);
                    return context.code->makeValueNode<SimNode_AtR2V>(r2vType->getR2VType(), at, prv, pidx, stride, extraOffset, range, errorMessage);
                }
            } else {
                switch ( expr->index->type->baseType ) {
                case Type::tInt64:
                    if ( expr->noBoundCheck ) return context.code->makeNode<SimNode_At_I64U>(at, prv, pidx, stride, extraOffset, range);
                    return context.code->makeNode<SimNode_At_I64>(at, prv, pidx, stride, extraOffset, range, errorMessage);
                case Type::tUInt64:
                    if ( expr->noBoundCheck ) return context.code->makeNode<SimNode_At_U64U>(at, prv, pidx, stride, extraOffset, range);
                    return context.code->makeNode<SimNode_At_U64>(at, prv, pidx, stride, extraOffset, range, errorMessage);
                default:
                    if ( expr->noBoundCheck ) return context.code->makeNode<SimNode_AtU>(at, prv, pidx, stride, extraOffset, range);
                    return context.code->makeNode<SimNode_At>(at, prv, pidx, stride, extraOffset, range, errorMessage);
                }
            }
        }
    }

    void SimulateVisitor::visit(const ExprAt * expr) {
        const auto &at = expr->at;
        if ( expr->subexpr->type->isVectorType() ) {
            auto prv = getE(expr->subexpr);
            auto pidx = getE(expr->index);
            uint32_t range = expr->subexpr->type->getVectorDim();
            uint32_t stride = expr->type->getSizeOf();
            auto errorMessage = context.code->allocateName(", "+expr->describe());
            if ( expr->subexpr->type->ref ) {
                SimNode * res;
                if ( expr->noBoundCheck ) {
                    res = context.code->makeNode<SimNode_AtU>(at, prv, pidx, stride, 0, range);
                } else {
                    res = context.code->makeNode<SimNode_At>(at, prv, pidx, stride, 0, range, errorMessage);
                }
                if ( expr->r2v ) {
                    setE(expr, GetR2V(context, at, expr->type, res));
                } else {
                    setE(expr, res);
                }
            } else if ( expr->subexpr->type->isWideVectorType() ) {
                switch ( expr->type->baseType ) {
                    case tInt:      setE(expr, (SimNode *) context.code->makeNode<SimNode_AtWide<int32_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tUInt:     setE(expr, (SimNode *) context.code->makeNode<SimNode_AtWide<uint32_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tFloat16:  setE(expr, (SimNode *) context.code->makeNode<SimNode_AtWideSmall<float16_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tInt16:    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtWideSmall<int16_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tUInt16:   setE(expr, (SimNode *) context.code->makeNode<SimNode_AtWideSmall<uint16_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tInt8:     setE(expr, (SimNode *) context.code->makeNode<SimNode_AtWideSmall<int8_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tUInt8:    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtWideSmall<uint8_t>>(at, prv, pidx, range, errorMessage)); break;
                    default:        setE(expr, (SimNode *) context.code->makeNode<SimNode_AtWide<float>>(at, prv, pidx, range, errorMessage)); break;
                }
            } else if ( expr->noBoundCheck ) {
                switch ( expr->type->baseType ) {
                    case tInt:      setE(expr, (SimNode *) context.code->makeNode<SimNode_AtVectorU<int32_t>>(at, prv, pidx, range)); break;
                    case tInt64:    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtVectorU<int64_t>>(at, prv, pidx, range)); break;
                    case tUInt:
                    case tBitfield:
                                    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtVectorU<uint32_t>>(at, prv, pidx, range)); break;
                    case tUInt64:
                    case tBitfield64:
                                    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtVectorU<uint64_t>>(at, prv, pidx, range)); break;
                    case tFloat:    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtVectorU<float>>(at, prv, pidx, range)); break;
                    case tFloat16:  setE(expr, (SimNode *) context.code->makeNode<SimNode_AtSVecU<float16_t>>(at, prv, pidx, range)); break;
                    case tInt16:    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtSVecU<int16_t>>(at, prv, pidx, range)); break;
                    case tUInt16:   setE(expr, (SimNode *) context.code->makeNode<SimNode_AtSVecU<uint16_t>>(at, prv, pidx, range)); break;
                    case tInt8:     setE(expr, (SimNode *) context.code->makeNode<SimNode_AtSVecU<int8_t>>(at, prv, pidx, range)); break;
                    case tUInt8:    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtSVecU<uint8_t>>(at, prv, pidx, range)); break;
                    default:
                        DAS_ASSERTF(0, "we should not even be here. infer type should have failed on unsupported_vector[blah]");
                        context.thisProgram->error("internal compilation error, generating vector at for unsupported vector type.", "", "", at, CompilationError::internal_expression);
                        setE(expr, nullptr);
                }
            } else {
                switch ( expr->type->baseType ) {
                    case tInt:      setE(expr, (SimNode *) context.code->makeNode<SimNode_AtVector<int32_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tInt64:    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtVector<int64_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tUInt:
                    case tBitfield:
                                    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtVector<uint32_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tUInt64:
                    case tBitfield64:
                                    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtVector<uint64_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tFloat:    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtVector<float>>(at, prv, pidx, range, errorMessage)); break;
                    case tFloat16:  setE(expr, (SimNode *) context.code->makeNode<SimNode_AtSVec<float16_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tInt16:    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtSVec<int16_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tUInt16:   setE(expr, (SimNode *) context.code->makeNode<SimNode_AtSVec<uint16_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tInt8:     setE(expr, (SimNode *) context.code->makeNode<SimNode_AtSVec<int8_t>>(at, prv, pidx, range, errorMessage)); break;
                    case tUInt8:    setE(expr, (SimNode *) context.code->makeNode<SimNode_AtSVec<uint8_t>>(at, prv, pidx, range, errorMessage)); break;
                    default:
                        DAS_ASSERTF(0, "we should not even be here. infer type should have failed on unsupported_vector[blah]");
                        context.thisProgram->error("internal compilation error, generating vector at for unsupported vector type.", "", "", at, CompilationError::internal_expression);
                        setE(expr, nullptr);
                }
            }
        } else if ( expr->subexpr->type->isGoodTableType() ) {
            auto prv = getE(expr->subexpr);
            uint32_t valueTypeSize = expr->subexpr->type->secondType->getSizeOf();
            const auto & keyT = expr->subexpr->type->firstType;
            SimNode * res = nullptr;
            uint64_t keyHash = 0u;
            if ( char * keyStr = bakeConstStringKey(context, expr->index, keyT, keyHash) ) {
                res = context.code->makeNode<SimNode_TableIndex_WithHash>(at, prv, keyStr, keyHash, valueTypeSize, 0);
            } else {
                auto pidx = getE(expr->index);
                Type keyType = keyT->getR2VType();
                if ( !keyT->isWorkhorseType() && !keyT->isWideVectorType() ) {
                    pidx = context.code->makeNode<SimNode_CastToWorkhorse>(at, pidx);
                }
                res = context.code->makeTableKeyNode<SimNode_TableIndex>(keyType, at, prv, pidx, valueTypeSize, 0);
            }
            if ( expr->r2v ) {
                setE(expr, GetR2V(context, at, expr->type, res));
            } else {
                setE(expr, res);
            }
        } else {
            if ( expr->r2v ) {
                setE(expr, sv_trySimulate(expr, 0, expr->type));
            } else {
                setE(expr, sv_trySimulate(expr, 0, noneTypeAt(expr->at)));
            }
        }
    }

    void SimulateVisitor::visit(const ExprSafeAt * expr) {
        const auto &at = expr->at;
        if ( expr->subexpr->type->isPointer() ) {
            const auto & seT = expr->subexpr->type->firstType;
            if ( seT->isGoodArrayType() ) {
                auto prv = getE(expr->subexpr);
                auto pidx = getE(expr->index);
                uint32_t stride = seT->firstType->getSizeOf();
                switch ( expr->index->type->baseType ) {
                case Type::tInt64:  setE(expr, context.code->makeNode<SimNode_SafeArrayAt_I64>(at, prv, pidx, stride, 0)); break;
                case Type::tUInt64: setE(expr, context.code->makeNode<SimNode_SafeArrayAt_U64>(at, prv, pidx, stride, 0)); break;
                default:            setE(expr, context.code->makeNode<SimNode_SafeArrayAt>(at, prv, pidx, stride, 0)); break;
                }
            } else if ( seT->isGoodTableType() ) {
                auto prv = getE(expr->subexpr);
                uint32_t valueTypeSize = seT->secondType->getSizeOf();
                uint64_t keyHash = 0u;
                if ( char * keyStr = bakeConstStringKey(context, expr->index, seT->firstType, keyHash) ) {
                    setE(expr, context.code->makeNode<SimNode_SafeTableIndex_WithHash>(at, prv, keyStr, keyHash, valueTypeSize));
                } else {
                    auto pidx = getE(expr->index);
                    Type valueType = seT->firstType->getR2VType();
                    if ( !seT->firstType->isWorkhorseType() && !seT->firstType->isWideVectorType() ) {
                        pidx = context.code->makeNode<SimNode_CastToWorkhorse>(at, pidx);
                    }
                    setE(expr, context.code->makeTableKeyNode<SimNode_SafeTableIndex>(valueType, at, prv, pidx, valueTypeSize, 0));
                }
            } else if ( seT->baseType==Type::tFixedArray ) {
                uint32_t range = uint32_t(seT->fixedDim);
                uint32_t stride = seT->getStride();
                auto prv = getE(expr->subexpr);
                auto pidx = getE(expr->index);
                switch ( expr->index->type->baseType ) {
                case Type::tInt64:  setE(expr, context.code->makeNode<SimNode_SafeAt_I64>(at, prv, pidx, stride, 0, range)); break;
                case Type::tUInt64: setE(expr, context.code->makeNode<SimNode_SafeAt_U64>(at, prv, pidx, stride, 0, range)); break;
                default:            setE(expr, context.code->makeNode<SimNode_SafeAt>(at, prv, pidx, stride, 0, range)); break;
                }
            } else if ( seT->isVectorType() ) {
                auto prv = getE(expr->subexpr);
                auto pidx = getE(expr->index);
                uint32_t range = seT->getVectorDim();
                uint32_t stride = expr->type->firstType->getSizeOf();
                setE(expr, context.code->makeNode<SimNode_SafeAt>(at, prv, pidx, stride, 0, range));
            } else {
                // pointer safe-at: null check + pointer arithmetic, no bounds check
                uint32_t stride = seT->getSizeOf();
                auto prv = getE(expr->subexpr);
                auto pidx = getE(expr->index);
                switch ( expr->index->type->baseType ) {
                case Type::tInt:    setE(expr, context.code->makeNode<SimNode_PtrSafeAt<int32_t>>(at, prv, pidx, stride, 0)); break;
                case Type::tUInt:   setE(expr, context.code->makeNode<SimNode_PtrSafeAt<uint32_t>>(at, prv, pidx, stride, 0)); break;
                case Type::tInt64:  setE(expr, context.code->makeNode<SimNode_PtrSafeAt<int64_t>>(at, prv, pidx, stride, 0)); break;
                case Type::tUInt64: setE(expr, context.code->makeNode<SimNode_PtrSafeAt<uint64_t>>(at, prv, pidx, stride, 0)); break;
                default:
                    DAS_VERIFY(0 && "unsupported index type for pointer safe-at");
                    setE(expr, nullptr);
                }
            }
        } else {
            const auto & seT = expr->subexpr->type;
            if ( seT->isGoodArrayType() ) {
                auto prv = getE(expr->subexpr);
                auto pidx = getE(expr->index);
                uint32_t stride = seT->firstType->getSizeOf();
                switch ( expr->index->type->baseType ) {
                case Type::tInt64:  setE(expr, context.code->makeNode<SimNode_SafeArrayAt_I64>(at, prv, pidx, stride, 0)); break;
                case Type::tUInt64: setE(expr, context.code->makeNode<SimNode_SafeArrayAt_U64>(at, prv, pidx, stride, 0)); break;
                default:            setE(expr, context.code->makeNode<SimNode_SafeArrayAt>(at, prv, pidx, stride, 0)); break;
                }
            } else if ( expr->subexpr->type->isGoodTableType() ) {
                auto prv = getE(expr->subexpr);
                uint32_t valueTypeSize = seT->secondType->getSizeOf();
                uint64_t keyHash = 0u;
                if ( char * keyStr = bakeConstStringKey(context, expr->index, seT->firstType, keyHash) ) {
                    setE(expr, context.code->makeNode<SimNode_SafeTableIndex_WithHash>(at, prv, keyStr, keyHash, valueTypeSize));
                } else {
                    auto pidx = getE(expr->index);
                    Type valueType = seT->firstType->getR2VType();
                    if ( !seT->firstType->isWorkhorseType() && !seT->firstType->isWideVectorType() ) {
                        pidx = context.code->makeNode<SimNode_CastToWorkhorse>(at, pidx);
                    }
                    setE(expr, context.code->makeTableKeyNode<SimNode_SafeTableIndex>(valueType, at, prv, pidx, valueTypeSize, 0));
                }
            } else if ( seT->baseType==Type::tFixedArray ) {
                uint32_t range = uint32_t(seT->fixedDim);
                uint32_t stride = seT->getStride();
                auto prv = getE(expr->subexpr);
                auto pidx = getE(expr->index);
                switch ( expr->index->type->baseType ) {
                case Type::tInt64:  setE(expr, context.code->makeNode<SimNode_SafeAt_I64>(at, prv, pidx, stride, 0, range)); break;
                case Type::tUInt64: setE(expr, context.code->makeNode<SimNode_SafeAt_U64>(at, prv, pidx, stride, 0, range)); break;
                default:            setE(expr, context.code->makeNode<SimNode_SafeAt>(at, prv, pidx, stride, 0, range)); break;
                }
            } else if ( seT->isVectorType() && seT->ref ) {
                auto prv = getE(expr->subexpr);
                auto pidx = getE(expr->index);
                uint32_t range = seT->getVectorDim();
                uint32_t stride = getTypeBaseSize(seT->getVectorBaseType());
                setE(expr, context.code->makeNode<SimNode_SafeAt>(at, prv, pidx, stride, 0, range));
            } else {
                DAS_VERIFY(0 && "TODO: safe-at not implemented");
                setE(expr, nullptr);
            }
        }
    }

    SimNode * SimulateVisitor::sv_discardWide ( const Expression * expr, SimNode * node ) {
        if ( expr->type && !expr->type->isRef() && expr->type->isWideVectorType() ) {
            return context.code->makeNode<SimNode_DiscardWide>(expr->at, node);
        } else {
            return node;
        }
    }

    vector<SimNode *> SimulateVisitor::sv_collectExpressions ( const vector<ExpressionPtr> & lis,
                                                               das_map<int32_t,uint32_t> * ofsmap ) {
        vector<SimNode *> simlist;
        for ( auto & node : lis ) {
            if ( node->rtti_isLet()) {
                auto pLet = static_cast<ExprLet*>(node);
                auto it = letInitVec.find(pLet);
                DAS_ASSERTF(it != letInitVec.end(), "collectExpressions: let init nodes not found");
                simlist.insert(simlist.end(), it->second.begin(), it->second.end());
                continue;
            }
            if ( node->rtti_isLabel() ) {
                if ( ofsmap ) {
                    auto lnode = static_cast<ExprLabel*>(node);
                    (*ofsmap)[lnode->label] = uint32_t(simlist.size());
                }
                continue;
            }
            auto it = e2v.lookup(node);
            if ( it && *it ) {
                simlist.push_back(sv_discardWide(node, *it));
            }
        }
        return simlist;
    }

    void SimulateVisitor::sv_simulateFinal ( const ExprBlock * expr, SimNode_Final * block ) {
        vector<SimNode *> simFList = sv_collectExpressions(expr->finalList);
        block->totalFinal = int(simFList.size());
        if ( block->totalFinal ) {
            block->finalList = (SimNode **) context.code->allocate(sizeof(SimNode *)*block->totalFinal);
            for ( uint32_t i=0, is=block->totalFinal; i!=is; ++i )
                block->finalList[i] = simFList[i];
        }
    }

    void SimulateVisitor::sv_simulateBlock ( const ExprBlock * expr, SimNode_Block * block ) {
        das_map<int32_t,uint32_t> ofsmap;
        vector<SimNode *> simlist = sv_collectExpressions(expr->list, &ofsmap);
        block->total = int(simlist.size());
        if ( block->total ) {
            block->list = (SimNode **) context.code->allocate(sizeof(SimNode *)*block->total);
            for ( uint32_t i=0, is=block->total; i!=is; ++i )
                block->list[i] = simlist[i];
        }
        sv_simulateLabels(expr, block, ofsmap);
    }

    void SimulateVisitor::sv_simulateLabels ( const ExprBlock * expr, SimNode_Block * block, const das_map<int32_t,uint32_t> & ofsmap ) {
        if ( expr->maxLabelIndex!=-1 ) {
            block->totalLabels = expr->maxLabelIndex + 1;
            block->labels = (uint32_t *) context.code->allocate(block->totalLabels * sizeof(uint32_t));
            for ( uint32_t i=0, is=block->totalLabels; i!=is; ++i ) {
                block->labels[i] = -1U;
            }
            for ( auto & it : ofsmap ) {
                block->labels[it.first] = it.second;
            }
        }
    }

    void SimulateVisitor::visit(const ExprBlock * expr) {
        das_map<int32_t,uint32_t> ofsmap;
        const auto &at = expr->at;
        vector<SimNode *> simlist = sv_collectExpressions(expr->list, &ofsmap);
        // wow, such empty
        if ( expr->finalList.size()==0 && simlist.size()==0 && !expr->annotationDataSid ) {
            setE(expr, context.code->makeNode<SimNode_NOP>(at));
            return;
        }
        // we memzero block's stack memory, if there is a finally section
        // bad scenario we fight is ( in scope X ; return ; in scope Y )
        if ( expr->finalList.size() ) {
            uint32_t blockDataSize = expr->stackVarBottom - expr->stackVarTop;
            if ( blockDataSize ) {
                for ( const auto & svr : expr->stackCleanVars ) {
                    SimNode * fakeVar = context.code->makeNode<SimNode_GetLocal>(at, svr.first);
                    SimNode * memZ = context.code->makeNode<SimNode_MemZero>(at, fakeVar, svr.second );
                    simlist.insert( simlist.begin(), memZ );
                }
                uint32_t prependedMemZeros = uint32_t(expr->stackCleanVars.size());
                for ( auto & label : ofsmap ) {
                    label.second += prependedMemZeros;
                }
            }
        }
        // TODO: what if list size is 0?
        if ( simlist.size()!=1 || expr->isClosure || expr->finalList.size() || (expr->maxLabelIndex!=-1) ) {
            SimNode_Block * block;
            if ( expr->isClosure ) {
                bool needResult = expr->type!=nullptr && expr->type->baseType!=Type::tVoid;
                if ( expr->maxLabelIndex!=-1 ) {
#if DAS_DEBUGGER
                    if ( context.debugger ) {
                        block = context.code->makeNode<SimNodeDebug_ClosureBlockWithLabels>(at, needResult, expr->annotationData);
                    } else
#endif
                    {
                        block = context.code->makeNode<SimNode_ClosureBlockWithLabels>(at, needResult, expr->annotationData);
                    }
                    sv_simulateLabels(expr, block, ofsmap);
                } else {
                    // the invokeEx code0 fast path evals list[0] bare, skipping the ClosureBlock
                    // epilogue that clears stopForReturn — a block containing a return must take
                    // the full path or the flag leaks into the invoking enumeration and its caller
                    bool C0 = !needResult && simlist.size()==1 && expr->finalList.size()==0 && !expr->hasReturn;
#if DAS_DEBUGGER
                    if ( context.debugger ) {
                        block = context.code->makeNode<SimNodeDebug_ClosureBlock>(at, needResult, C0, expr->annotationData);
                    } else
#endif
                    {
                        block = context.code->makeNode<SimNode_ClosureBlock>(at, needResult, C0, expr->annotationData);
                    }
                }
            } else {
                if ( expr->maxLabelIndex!=-1 ) {
#if DAS_DEBUGGER
                    if ( context.debugger ) {
                        block = context.code->makeNode<SimNodeDebug_BlockWithLabels>(at);
                    } else
#endif
                    {
                        block = context.code->makeNode<SimNode_BlockWithLabels>(at);
                    }
                    sv_simulateLabels(expr, block, ofsmap);
                } else {
                    if ( expr->finalList.size()==0 ) {
#if DAS_DEBUGGER
                        if ( context.debugger ) {
                            block = context.code->makeNode<SimNodeDebug_BlockNF>(at);
                        } else
#endif
                        {
                            auto lsize = int(simlist.size());
                            block = (SimNode_Block *) context.code->makeNodeUnrollAny<SimNode_BlockNFT>(lsize, at);
                        }
                    } else {
#if DAS_DEBUGGER
                        if ( context.debugger ) {
                            block = context.code->makeNode<SimNodeDebug_Block>(at);
                        } else
#endif
                        {
                            block = context.code->makeNode<SimNode_Block>(at);
                        }
                    }
                }
            }
            block->annotationDataSid = expr->annotationDataSid;
            block->total = int(simlist.size());
            if ( block->total ) {
                block->list = (SimNode **) context.code->allocate(sizeof(SimNode *)*block->total);
                for ( uint32_t i=0, is=block->total; i!=is; ++i )
                    block->list[i] = simlist[i];
            }
            if ( !expr->inTheLoop ) {
                sv_simulateFinal(expr, block);
            }
            setE(expr, block);
        } else {
            setE(expr, simlist[0]);
        }
    }

    SimNode * SimulateVisitor::sv_trySimulate_Swizzle(const ExprSwizzle * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType) {
        if ( !expr->value->type->ref ) {
            return nullptr;
        }
        const auto &at = expr->at;
        int offset = expr->value->type->getVectorFieldOffset(expr->fields[0]);
        if  (offset==-1 ) {
            context.thisProgram->error("internal compilation error, swizzle field offset of unsupported type", "", "", at, CompilationError::internal_expression);
            return nullptr;
        }
        if ( auto chain = sv_trySimulate(expr->value, uint32_t(offset) + extraOffset, r2vType) ) {
            return chain;
        }
        auto simV = getE(expr->value);
        if ( r2vType->baseType!=Type::none ) {
            return context.code->makeValueNode<SimNode_FieldDerefR2V>(r2vType->getR2VType(), at, simV, uint32_t(offset) + extraOffset);
        } else {
            return context.code->makeNode<SimNode_FieldDeref>(at, simV, uint32_t(offset) + extraOffset);
        }
    }

    void SimulateVisitor::visit(const ExprSwizzle * expr) {
        const auto &at = expr->at;
        if ( !expr->type->ref ) {
            bool seq = TypeDecl::isSequencialMask(expr->fields);
            if (seq && expr->value->type->ref) {
                setE(expr, sv_trySimulate(expr, 0, expr->type));
            } else if ( expr->type->isWideVectorType() && expr->value->type->isWideVectorType() ) {
                setE(expr, context.code->makeNode<SimNode_SwizzleWideToWide>(at, getE(expr->value),
                    expr->fields.data(), uint8_t(expr->fields.size())));
            } else if ( expr->type->isWideVectorType() ) {
                setE(expr, context.code->makeNode<SimNode_SwizzleVecToWide>(at, getE(expr->value),
                    expr->fields.data(), uint8_t(expr->fields.size())));
            } else if ( expr->value->type->isWideVectorType() ) {
                auto wideBT = expr->value->type->getVectorBaseType();
                if ( wideBT==Type::tFloat16 || wideBT==Type::tInt16 || wideBT==Type::tUInt16 ) {
                    setE(expr, context.code->makeNode<SimNode_SwizzleWideSmall<uint16_t,8>>(at, getE(expr->value),
                        expr->fields.data(), uint8_t(expr->fields.size())));
                } else if ( wideBT==Type::tInt8 || wideBT==Type::tUInt8 ) {
                    setE(expr, context.code->makeNode<SimNode_SwizzleWideSmall<uint8_t,16>>(at, getE(expr->value),
                        expr->fields.data(), uint8_t(expr->fields.size())));
                } else {
                    setE(expr, context.code->makeNode<SimNode_SwizzleWide>(at, getE(expr->value),
                        expr->fields.data(), uint8_t(expr->fields.size())));
                }
            } else {
                auto srcBT = expr->value->type->getVectorBaseType();
                if ( srcBT==Type::tFloat16 || srcBT==Type::tInt16 || srcBT==Type::tUInt16 ) {
                    auto simV = getE(expr->value);
                    setE(expr, context.code->makeNode<SimNode_SwizzleSmall<uint16_t,8>>(at, simV,
                        expr->fields.data(), uint8_t(expr->fields.size())));
                } else if ( srcBT==Type::tInt8 || srcBT==Type::tUInt8 ) {
                    auto simV = getE(expr->value);
                    setE(expr, context.code->makeNode<SimNode_SwizzleSmall<uint8_t,16>>(at, simV,
                        expr->fields.data(), uint8_t(expr->fields.size())));
                } else {
                    auto fsz = expr->fields.size();
                    uint8_t fs[4];
                    fs[0] = expr->fields[0];
                    fs[1] = fsz >= 2 ? expr->fields[1] : expr->fields[0];
                    fs[2] = fsz >= 3 ? expr->fields[2] : expr->fields[0];
                    fs[3] = fsz >= 4 ? expr->fields[3] : expr->fields[0];
                    auto simV = getE(expr->value);
                    if ( expr->type->baseType==Type::tInt64 || expr->type->baseType==Type::tUInt64
                        || expr->type->baseType==Type::tRange64 || expr->type->baseType==Type::tURange64 ) {
                        setE(expr, context.code->makeNode<SimNode_Swizzle64>(at, simV, fs));
                    } else {
                        setE(expr, context.code->makeNode<SimNode_Swizzle>(at, simV, fs));
                    }
                }
            }
        } else {
            if ( expr->r2v ) {
                setE(expr, sv_trySimulate(expr, 0, expr->type));
            } else {
                setE(expr, sv_trySimulate(expr, 0, noneTypeAt(expr->at)));
            }
        }
    }

    void SimulateVisitor::visit(const ExprField * expr) {
        const auto &at = expr->at;
        if ( expr->value->type->isBitfield() ) {
            auto simV = getE(expr->value);
            uint32_t mask = 1u << expr->fieldIndex;
            setE(expr, context.code->makeNode<SimNode_GetBitField>(at, simV, mask));
        } else {
            if ( expr->r2v ) {
                setE(expr, sv_trySimulate(expr, 0, expr->type));
            } else {
                setE(expr, sv_trySimulate(expr, 0, noneTypeAt(expr->at)));
            }
        }
    }

    // src/simulate/ARCHITECTURE.md#unchecked-field-source
    SimNode * SimulateVisitor::sv_trySimulate_OffsetSource(const Expression * expr, uint32_t offset,
                                                              const TypeDeclPtr & r2vType) {
        if ( !expr->rtti_isVar() ) return nullptr;
        auto evar = static_cast<const ExprVar *>(expr);
        auto var = evar->variable;
        if ( evar->block || !var->type->isPointer() || var->type->ref ) return nullptr;
        if ( evar->argument ) return sv_trySimulate_Var(evar, offset, r2vType);
        if ( !evar->local || var->aliasCMRES || var->extraLocalOffset!=0 ) return nullptr;
        const auto &at = evar->at;
        auto & code = *context.code;
        uint32_t stackTop = var->stackTop;
        if ( r2vType->baseType==Type::none ) {
            return code.makeNode<SimNode_GetLocalRefOff>(at, stackTop, offset);
        }
        auto vt = r2vType->getR2VType();
        return code.makeValueNode<SimNode_GetLocalRefOffR2V>(vt, at, stackTop, offset);
    }

    SimNode * SimulateVisitor::sv_trySimulate_Field(const ExprField * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType) {
        const auto &at = expr->at;
        if ( expr->value->type->isBitfield() ) {
            return nullptr;
        }
        int fieldOffset = -1;
        if ( !expr->fieldRef && expr->fieldIndex==-1 ) {
            fieldOffset = (int) expr->annotation->getFieldOffset(expr->name);
        } else if ( expr->fieldIndex != - 1 ) {
            if ( expr->value->type->isPointer() ) {
                if ( expr->value->type->firstType->isVariant() ) {
                    fieldOffset = expr->value->type->firstType->getVariantFieldOffset(expr->fieldIndex);
                } else {
                    fieldOffset = expr->value->type->firstType->getTupleFieldOffset(expr->fieldIndex);
                }
            } else {
                if ( expr->value->type->isVariant() ) {
                    fieldOffset = expr->value->type->getVariantFieldOffset(expr->fieldIndex);
                } else {
                    fieldOffset = expr->value->type->getTupleFieldOffset(expr->fieldIndex);
                }
            }
        } else {
            DAS_ASSERTF(expr->fieldRef, "field can't be null");
            if (!expr->fieldRef) return nullptr;
            fieldOffset = expr->fieldRef->offset;
        }
        DAS_ASSERTF(fieldOffset>=0,"field offset is somehow not there");
        if (expr->value->type->isPointer()) {
            if ( expr->unsafeDeref ) {
                uint32_t offset = fieldOffset + extraOffset;
                if ( auto source = sv_trySimulate_OffsetSource(expr->value, offset, r2vType) ) {
                    return source;
                }
                auto simV = simulateExpression(expr->value);
                if ( r2vType->baseType!=Type::none ) {
                    return context.code->makeValueNode<SimNode_FieldDerefR2V>(r2vType->getR2VType(), at, simV, offset);
                } else {
                    return context.code->makeNode<SimNode_FieldDeref>(at, simV, offset);
                }
            } else {
                auto simV = simulateExpression(expr->value);
                auto errorMessage = context.code->allocateName(", "+expr->value->describe()+" is null");
                if ( r2vType->baseType!=Type::none ) {
                    return context.code->makeValueNode<SimNode_PtrFieldDerefR2V>(r2vType->getR2VType(), at, simV, fieldOffset + extraOffset, errorMessage);
                } else {
                    return context.code->makeNode<SimNode_PtrFieldDeref>(at, simV, fieldOffset + extraOffset, errorMessage);
                }
            }
        } else {
            if ( auto chain = sv_trySimulate(expr->value, extraOffset + fieldOffset, r2vType) ) {
                return chain;
            }
            auto simV = simulateExpression(expr->value);
            if ( r2vType->baseType!=Type::none ) {
                return context.code->makeValueNode<SimNode_FieldDerefR2V>(r2vType->getR2VType(), at, simV, extraOffset + fieldOffset);
            } else {
                return context.code->makeNode<SimNode_FieldDeref>(at, simV, extraOffset + fieldOffset);
            }
        }
    }

    void SimulateVisitor::visit(const ExprIsVariant * expr) {
        const auto &at = expr->at;
        DAS_ASSERT(expr->fieldIndex != -1);
        setE(expr, context.code->makeNode<SimNode_IsVariant>(at, getE(expr->value), expr->fieldIndex));
    }

    void SimulateVisitor::visit(const ExprAsVariant * expr) {
        const auto &at = expr->at;
        int fieldOffset = expr->value->type->getVariantFieldOffset(expr->fieldIndex);
        auto simV = getE(expr->value);
        auto errorMessage = context.code->allocateName(", "+expr->value->describe()+" is not '"+expr->name+"'");
        if ( expr->r2v ) {
            setE(expr, context.code->makeValueNode<SimNode_VariantFieldDerefR2V>(expr->type->getR2VType(), at, simV, fieldOffset, expr->fieldIndex, errorMessage));
        } else {
            setE(expr, context.code->makeNode<SimNode_VariantFieldDeref>(at, simV, fieldOffset, expr->fieldIndex, errorMessage));
        }
    }

    void SimulateVisitor::visit(const ExprSafeAsVariant * expr) {
        const auto &at = expr->at;
        int fieldOffset = expr->value->type->isPointer() ?
            expr->value->type->firstType->getVariantFieldOffset(expr->fieldIndex) :
            expr->value->type->getVariantFieldOffset(expr->fieldIndex);
        auto simV = getE(expr->value);
        if ( expr->skipQQ ) {
            setE(expr, context.code->makeNode<SimNode_SafeVariantFieldDerefPtr>(at, simV, fieldOffset, expr->fieldIndex));
        } else {
            setE(expr, context.code->makeNode<SimNode_SafeVariantFieldDeref>(at, simV, fieldOffset, expr->fieldIndex));
        }
    }

    void SimulateVisitor::visit(const ExprSafeField * expr) {
        const auto &at = expr->at;
        int fieldOffset = -1;
        if ( !expr->annotation ) {
            if ( expr->fieldIndex != - 1 ) {
                if ( expr->value->type->firstType->isVariant() ) {
                    fieldOffset = expr->value->type->firstType->getVariantFieldOffset(expr->fieldIndex);
                } else {
                    fieldOffset = expr->value->type->firstType->getTupleFieldOffset(expr->fieldIndex);
                }
            } else {
                fieldOffset = expr->fieldRef->offset;
            }
            DAS_ASSERTF(fieldOffset>=0,"field offset is somehow not there");
        }
        if ( expr->annotation ) fieldOffset = (int) expr->annotation->getFieldOffset(expr->name);
        if ( expr->skipQQ ) {
            setE(expr, context.code->makeNode<SimNode_SafeFieldDerefPtr>(at, getE(expr->value), fieldOffset));
        } else {
            setE(expr, context.code->makeNode<SimNode_SafeFieldDeref>(at, getE(expr->value), fieldOffset));
        }
    }

    void SimulateVisitor::visit(const ExprStringBuilder * expr) {
        const auto &at = expr->at;
        bool wide = false;
        for ( auto & elem : expr->elements ) {
            wide |= elem->type->getArgumentSlots()!=1;
        }
        SimNode_StringBuilder * pSB = wide
            ? context.code->makeNode<SimNode_StringBuilderWide>(expr->isTempString, at)
            : context.code->makeNode<SimNode_StringBuilder>(expr->isTempString, at);
        if ( int nArg = (int) expr->elements.size() ) {
            pSB->arguments = (SimNode **) context.code->allocate(nArg * sizeof(SimNode *));
            pSB->types = (TypeInfo **) context.code->allocate(nArg * sizeof(TypeInfo *));
            pSB->nArguments = nArg;
            for ( int a=0; a!=nArg; ++a ) {
                pSB->arguments[a] = getE(expr->elements[a]);
                pSB->types[a] = context.thisHelper->makeTypeInfo(nullptr, expr->elements[a]->type);
            }
        } else {
            pSB->arguments = nullptr;
            pSB->types = nullptr;
            pSB->nArguments = 0;
        }
        setE(expr, pSB);
    }


    SimNode * SimulateVisitor::sv_trySimulate_Var(const ExprVar * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType) {
        const auto &at = expr->at;
        if ( expr->block ) {
        } else if ( expr->local ) {
            // extraLocalOffset is part of where the variable itself sits (a fake make-local var
            // carries its slot inside the literal there), so it belongs to the variable and is
            // added here alone - the chain of fields and indices above it never carries it
            uint32_t varOffset = extraOffset + expr->variable->extraLocalOffset;
            if ( expr->variable->type->ref ) {
                if ( r2vType->baseType!=Type::none ) {
                    return context.code->makeValueNode<SimNode_GetLocalRefOffR2V>(r2vType->getR2VType(), at,
                                                    expr->variable->stackTop, varOffset);
                } else {
                    return context.code->makeNode<SimNode_GetLocalRefOff>(at,
                                                    expr->variable->stackTop, varOffset);
                }
            } else if ( expr->variable->aliasCMRES ) {
                if ( r2vType->baseType!=Type::none ) {
                    return context.code->makeValueNode<SimNode_GetCMResOfsR2V>(r2vType->getR2VType(), at, varOffset);
                } else {
                    return context.code->makeNode<SimNode_GetCMResOfs>(at, varOffset);
                }
            } else {
                if ( r2vType->baseType!=Type::none ) {
                    return context.code->makeValueNode<SimNode_GetLocalR2V>(r2vType->getR2VType(), at,
                                                                            expr->variable->stackTop + varOffset);
                } else {
                    return context.code->makeNode<SimNode_GetLocal>(at, expr->variable->stackTop + varOffset);
                }
            }
        } else if ( expr->argument ) {
            if ( expr->variable->type->isPointer() && expr->variable->type->isRef() ) {
                return nullptr;
            } else if ( expr->variable->type->isPointer() ) {
                if ( r2vType->baseType!=Type::none ) {
                    return context.code->makeValueNode<SimNode_GetArgumentRefOffR2V>(r2vType->getR2VType(), at, argumentSlot(expr), extraOffset);
                } else {
                    return context.code->makeNode<SimNode_GetArgumentRefOff>(at, argumentSlot(expr), extraOffset);
                }
            } else if (expr->variable->type->isRef()) {
                if ( r2vType->baseType!=Type::none ) {
                    return context.code->makeValueNode<SimNode_GetArgumentRefOffR2V>(r2vType->getR2VType(), at, argumentSlot(expr), extraOffset);
                } else {
                    return context.code->makeNode<SimNode_GetArgumentRefOff>(at, argumentSlot(expr), extraOffset);
                }
            }
        } else { // global
        }
        return nullptr;
    }

    void SimulateVisitor::visit(const ExprVar * expr) {
        const auto &at = expr->at;
        if ( expr->block ) {
            auto blk = expr->pBlock;
            if (expr->variable->type->isRef()) {
                if (expr->r2v && !expr->type->isRefType()) {
                    if ( expr->thisBlock ) {
                        setE(expr, context.code->makeValueNode<SimNode_GetThisBlockArgumentR2V>(expr->type->getR2VType(), at, blockArgumentSlot(expr)));
                    } else {
                        setE(expr, context.code->makeValueNode<SimNode_GetBlockArgumentR2V>(expr->type->getR2VType(), at, blockArgumentSlot(expr), blk->stackTop));
                    }
                } else {
                    if ( expr->thisBlock ) {
                        setE(expr, context.code->makeNode<SimNode_GetThisBlockArgument>(at, blockArgumentSlot(expr)));
                    } else {
                        setE(expr, context.code->makeNode<SimNode_GetBlockArgument>(at, blockArgumentSlot(expr), blk->stackTop));
                    }
                }
            } else {
                if (expr->r2v && !expr->type->isRefType()) {
                    if ( expr->thisBlock ) {
                        setE(expr, context.code->makeNode<SimNode_GetThisBlockArgument>(at, blockArgumentSlot(expr)));
                    } else {
                        setE(expr, context.code->makeNode<SimNode_GetBlockArgument>(at, blockArgumentSlot(expr), blk->stackTop));
                    }
                }
                else {
                    if ( expr->thisBlock ) {
                        setE(expr, context.code->makeNode<SimNode_GetThisBlockArgumentRef>(at, blockArgumentSlot(expr)));
                    } else {
                        setE(expr, context.code->makeNode<SimNode_GetBlockArgumentRef>(at, blockArgumentSlot(expr), blk->stackTop));
                    }
                }
            }
        } else if ( expr->local ) {
            if ( expr->r2v ) {
                setE(expr, sv_trySimulate(expr, 0, expr->type));
            } else {
                setE(expr, sv_trySimulate(expr, 0, noneTypeAt(expr->at)));
            }
        } else if ( expr->argument) {
            if (expr->variable->type->isRef()) {
                if (expr->r2v && !expr->type->isRefType()) {
                    setE(expr, context.code->makeValueNode<SimNode_GetArgumentR2V>(expr->type->getR2VType(), at, argumentSlot(expr)));
                } else {
                    setE(expr, context.code->makeNode<SimNode_GetArgument>(at, argumentSlot(expr)));
                }
            } else {
                if (expr->r2v && !expr->type->isRefType()) {
                    setE(expr, context.code->makeNode<SimNode_GetArgument>(at, argumentSlot(expr)));
                }
                else {
                    setE(expr, context.code->makeNode<SimNode_GetArgumentRef>(at, argumentSlot(expr)));
                }
            }
        } else {
            // Variables whose `used` flag stayed false get index<0 in allocateStack and no
            // runtime slot. Inside compiled function bodies this is unreachable -- ConstFolding
            // rewrites such refs to their literal init before simulate. But rtti-exposed ASTs
            // (e.g. struct field defaults) bypass folding, so the original ExprVar reference
            // survives. Re-simulating it would emit a GetSharedMnh / GetGlobalMnh that looks
            // up a mnh the variable lookup does not hold -> crash. Emit the const init directly instead.
            if ( programIndexOf(context,expr->variable) < 0 && expr->variable->init
                 && expr->variable->init->rtti_isConstant() ) {
                setE(expr, simulateExpression(expr->variable->init));
                return;
            }
            DAS_ASSERT(programIndexOf(context,expr->variable) >= 0 && "using variable which is not used. how?");
            uint64_t mnh = expr->variable->getMangledNameHash();
            uint32_t offset = context.getGlobalVariable(programIndexOf(context,expr->variable)).offset;
            if ( !expr->variable->module->isSolidContext ) {
                if ( expr->variable->global_shared ) {
                    if ( expr->r2v ) {
                        setE(expr, context.code->makeValueNode<SimNode_GetSharedMnhR2V>(expr->type->getR2VType(), at, offset, mnh));
                    } else {
                        setE(expr, context.code->makeNode<SimNode_GetSharedMnh>(at, offset, mnh));
                    }
                } else {
                    if ( expr->r2v ) {
                        setE(expr, context.code->makeValueNode<SimNode_GetGlobalMnhR2V>(expr->type->getR2VType(), at, offset, mnh));
                    } else {
                        setE(expr, context.code->makeNode<SimNode_GetGlobalMnh>(at, offset, mnh));
                    }
                }
            } else {
                if ( expr->variable->global_shared ) {
                    if ( expr->r2v ) {
                        setE(expr, context.code->makeValueNode<SimNode_GetSharedR2V>(expr->type->getR2VType(), at, offset, mnh));
                    } else {
                        setE(expr, context.code->makeNode<SimNode_GetShared>(at, offset, mnh));
                    }
                } else {
                    if ( expr->r2v ) {
                        setE(expr, context.code->makeValueNode<SimNode_GetGlobalR2V>(expr->type->getR2VType(), at, offset, mnh));
                    } else {
                        setE(expr, context.code->makeNode<SimNode_GetGlobal>(at, offset, mnh));
                    }
                }
            }
        }
    }

    // include/daScript/simulate/ARCHITECTURE_WIDE_VECTORS.md#wide-operations
    void SimulateVisitor::sv_setOperatorArguments(SimNode_CallBase * pCall, const FunctionPtr & func,
            const LineInfo & at, SimNode * first, SimNode * second) {
        uint32_t operands = second ? 2 : 1;
        uint32_t total = max(operands, uint32_t(func->arguments.size()));
        pCall->arguments = (SimNode **) context.code->allocate(total * sizeof(SimNode *));
        pCall->nArguments = total;
        pCall->arguments[0] = first;
        if ( second ) pCall->arguments[1] = second;
        for ( uint32_t ai=operands; ai!=total; ++ai ) {
            pCall->arguments[ai] = context.code->makeNode<SimNode_ConstValue>(at, v_zero());
        }
    }

    void SimulateVisitor::visit(const ExprOp1 * expr) {
        const auto &at = expr->at;
        vector<ExpressionPtr> sarguments = { expr->subexpr };
        if ( expr->func->builtIn && !expr->func->callBased ) {
            auto pSimOp1 = static_cast<SimNode_Op1 *>(expr->func->makeSimNode(context, sarguments));
            pSimOp1->debugInfo = at;
            pSimOp1->x = getE(expr->subexpr);
            setE(expr, pSimOp1);
        } else {
            auto pCall = static_cast<SimNode_CallBase *>(expr->func->makeSimNode(context, sarguments));
            pCall->debugInfo = at;
            pCall->fnPtr = programFunction(context, expr->func);
            sv_setOperatorArguments(pCall, expr->func, at, getE(expr->subexpr), nullptr);
            pCall->cmresEval = context.code->makeNode<SimNode_GetLocal>(at, expr->stackTop);
            setE(expr, pCall);
        }
    }

    // we flatten or(or(or(a,b),c),d) into a single vector {a,b,c,d}
    void flattenOrSequence ( const ExprOp2 * op, vector<ExpressionPtr> & ret ) {
        if ( op->left->rtti_isOp2() && static_cast<ExprOp2*>(op->left)->op==op->op ) {
            flattenOrSequence(static_cast<ExprOp2*>(op->left), ret);
        } else {
            ret.push_back(op->left);
        }
        if ( op->right->rtti_isOp2() && static_cast<ExprOp2*>(op->right)->op==op->op ) {
            flattenOrSequence(static_cast<ExprOp2*>(op->right), ret);
        } else {
            ret.push_back(op->right);
        }
    }

    void SimulateVisitor::preVisit(const ExprOp2 * expr) {
        if ( expr->op!="&&" && expr->op!="||" ) return;
        for ( const Expression * side : { expr->left, expr->right } ) {
            if ( side->rtti_isOp2() && static_cast<const ExprOp2*>(side)->func==expr->func ) inLogicalChain.insert(side);
        }
    }

    void SimulateVisitor::visit(const ExprOp2 * expr) {
        const auto &at = expr->at;
        // special case for logical operator sequence
        if ( expr->func->builtIn && expr->func->module->name=="$" && expr->func->arguments[0]->type->isBool() ) {
            if ( expr->func->name=="||" || expr->func->name=="&&" ) {
                if ( inLogicalChain.count(expr) ) return;
                vector<ExpressionPtr> flat;
                flattenOrSequence(expr, flat);
                if ( flat.size()>2 ) {
                    SimNode_CallBase * pSimNode;
                    if ( expr->func->name=="||" ) {
                        pSimNode = (SimNode_OrAny *) context.code->makeNodeUnrollAny<SimNode_OrT>((int32_t)flat.size(), at);
                    } else if ( expr->func->name=="&&" ) {
                        pSimNode = (SimNode_AndAny *) context.code->makeNodeUnrollAny<SimNode_AndT>((int32_t)flat.size(), at);
                    } else {
                        DAS_ASSERTF(0, "unknown logical operator");
                        setE(expr, nullptr);
                        return;
                    }
                    pSimNode->nArguments = (uint32_t) flat.size();
                    pSimNode->arguments = (SimNode **) context.code->allocate((uint32_t)(flat.size() * sizeof(SimNode *)));
                    for ( uint32_t i=0; i!=uint32_t(flat.size()); ++i ) {
                        pSimNode->arguments[i] = getE(flat[i]);
                    }
                    setE(expr, pSimNode);
                    return;
                }
            }
        }
        vector<ExpressionPtr> sarguments = { expr->left, expr->right };
        if ( expr->func->builtIn && !expr->func->callBased ) {
            auto pSimOp2 = static_cast<SimNode_Op2 *>(expr->func->makeSimNode(context, sarguments));
            pSimOp2->debugInfo = at;
            pSimOp2->l = getE(expr->left);
            pSimOp2->r = getE(expr->right);
            setE(expr, pSimOp2);
        } else {
            auto pCall = static_cast<SimNode_CallBase *>(expr->func->makeSimNode(context, sarguments));
            pCall->debugInfo = at;
            pCall->fnPtr = programFunction(context, expr->func);
            sv_setOperatorArguments(pCall, expr->func, at, getE(expr->left), getE(expr->right));
            pCall->cmresEval = context.code->makeNode<SimNode_GetLocal>(at, expr->stackTop);
            setE(expr, pCall);
        }
    }

    void SimulateVisitor::visit(const ExprOp3 * expr) {
        const auto &at = expr->at;
        if ( !expr->type->isRef() && expr->type->isWideVectorType() ) {
            setE(expr, context.code->makeNode<SimNode_IfThenElseWide>(at,
                getE(expr->subexpr), getE(expr->left), getE(expr->right)));
        } else {
            setE(expr, context.code->makeNode<SimNode_IfThenElse>(at,
                getE(expr->subexpr), getE(expr->left), getE(expr->right)));
        }
    }

    void SimulateVisitor::visit(const ExprTag * expr) {
        const auto &at = expr->at;
        context.thisProgram->error("internal compilation error, trying to simulate a tag", "", "", at, CompilationError::internal_macro);
        setE(expr, nullptr);
    }

    void SimulateVisitor::visit(const ExprMove * expr) {
        const auto &at = expr->at;
        if ( expr->takeOverRightStack ) {
            auto sl = getE(expr->left);
            auto sr = getE(expr->right);
            setE(expr, context.code->makeNode<SimNode_SetLocalRefAndEval>(at, sl, sr, expr->stackTop));
        } else {
            auto retN = sv_makeMove(at, expr->left, expr->right);
            if ( !retN ) {
                context.thisProgram->error("internal compilation error, can't generate move", "", "", at, CompilationError::internal_expression);
            }
            setE(expr, retN);
        }
    }

    void SimulateVisitor::visit(const ExprClone * expr) {
        const auto &at = expr->at;
        SimNode * retN = nullptr;
        if ( expr->left->type->isHandle() ) {
            auto lN = getE(expr->left);
            auto rN = getE(expr->right);
            auto ta = ((TypeAnnotation *)(expr->right->type->annotation));
            if ( !ta->isRefType() && expr->right->type->isRef() ) {
                rN = context.code->makeValueNode<SimNode_Ref2Value>(expr->right->type->getR2VType(), at, rN);
            }
            retN = expr->left->type->annotation->simulateClone(context, at, lN, rN);
        } else if ( expr->left->type->canCopy() ) {
            retN = sv_makeCopy(at, expr->left, expr->right);
        }
        if ( !retN ) {
            context.thisProgram->error("internal compilation error, can't generate clone", "", "", at, CompilationError::internal_expression);
        }
        setE(expr, retN);
    }

    void SimulateVisitor::visit(const ExprCopy * expr) {
        const auto &at = expr->at;
        if ( expr->takeOverRightStack ) {
            auto sl = getE(expr->left);
            auto sr = getE(expr->right);
            setE(expr, context.code->makeNode<SimNode_SetLocalRefAndEval>(at, sl, sr, expr->stackTop));
        } else {
            auto retN = sv_makeCopy(at, expr->left, expr->right);
            if ( !retN ) {
                context.thisProgram->error("internal compilation error, can't generate copy", "", "", at, CompilationError::internal_expression);
            }
            setE(expr, retN);
        }
    }

    void SimulateVisitor::visit(const ExprTryCatch * expr) {
        const auto &at = expr->at;
#if DAS_DEBUGGER
        if ( context.debugger ) {
            setE(expr, context.code->makeNode<SimNodeDebug_TryCatch>(at, getE(expr->try_block), getE(expr->catch_block)));
        } else
#endif
        {
            setE(expr, context.code->makeNode<SimNode_TryCatch>(at, getE(expr->try_block), getE(expr->catch_block)));
        }
    }

    void SimulateVisitor::visit(const ExprReturn * expr) {
        const auto &at = expr->at;
        // return string is its own thing
        if (expr->subexpr && expr->subexpr->type && expr->subexpr->rtti_isConstant()) {
            if (expr->subexpr->type->isSimpleType(Type::tString)) {
                auto cVal = static_cast<ExprConstString*>(expr->subexpr);
                char * str = context.constStringHeap->impl_allocateString(cVal->text);
                setE(expr, context.code->makeNode<SimNode_ReturnConstString>(at, str));
                return;
            }
        }
        // now, lets do the standard everything
        bool skipIt = false;
        if ( expr->subexpr && expr->subexpr->rtti_isMakeLocal() ) {
            if ( static_cast<ExprMakeLocal*>(expr->subexpr)->useCMRES ) {
                skipIt = true;
            }
        }
        SimNode * simSubE = (expr->subexpr && !skipIt) ? getE(expr->subexpr) : nullptr;
        if ( expr->subexpr && !skipIt && !simSubE ) {
            setE(expr, nullptr);
            return;
        }
        if (!expr->subexpr) {
            setE(expr, context.code->makeNode<SimNode_ReturnNothing>(at));
            return;
        } else if ( expr->subexpr->rtti_isConstant() ) {
            auto cVal = static_cast<ExprConst*>(expr->subexpr);
            setE(expr, context.code->makeNode<SimNode_ReturnConst>(at, cVal->value));
            return;
        }
        if ( expr->returnReference ) {
            if ( expr->returnInBlock ) {
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                setE(expr, context.code->makeNode<SimNode_ReturnReferenceFromBlock>(at, simSubE));
            } else {
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                setE(expr, context.code->makeNode<SimNode_ReturnReference>(at, simSubE));
            }
        } else if ( expr->returnInBlock ) {
            if ( expr->returnCallCMRES ) {
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                getCallBase(simSubE)->cmresEval = context.code->makeNode<SimNode_GetBlockCMResOfs>(at, 0, expr->stackTop);
                setE(expr, context.code->makeNode<SimNode_Return>(at, simSubE));
            } else if ( expr->takeOverRightStack ) {
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                setE(expr, context.code->makeNode<SimNode_ReturnRefAndEvalFromBlock>(at,
                            simSubE, expr->refStackTop, expr->stackTop));
            } else if ( expr->block->copyOnReturn  ) {
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                setE(expr, context.code->makeNode<SimNode_ReturnAndCopyFromBlock>(at,
                            simSubE, expr->subexpr->type->getSizeOf(), expr->stackTop));
            } else if ( expr->block->moveOnReturn ) {
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                setE(expr, context.code->makeNode<SimNode_ReturnAndMoveFromBlock>(at,
                    simSubE, expr->subexpr->type->getSizeOf(), expr->stackTop));
            }
        } else if ( expr->subexpr ) {
            if ( expr->returnCallCMRES ) {
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                getCallBase(simSubE)->cmresEval = context.code->makeNode<SimNode_GetCMResOfs>(at, 0);
                setE(expr, context.code->makeNode<SimNode_Return>(at, simSubE));
            } else if ( expr->returnCMRES ) {
                // ReturnLocalCMRes
                if ( expr->subexpr->rtti_isMakeLocal() ) {
                    auto mkl = static_cast<ExprMakeLocal*>(expr->subexpr);
                    if ( mkl->useCMRES ) {
                        SimNode_Block * blockT = context.code->makeNode<SimNode_ReturnLocalCMRes>(at);
                        auto simlist = sv_simulateLocal(mkl);
                        blockT->total = int(simlist.size());
                        blockT->list = (SimNode **) context.code->allocate(sizeof(SimNode *)*blockT->total);
                        for ( uint32_t i=0, is=blockT->total; i!=is; ++i )
                            blockT->list[i] = simlist[i];
                        setE(expr, blockT);
                        return;
                    }
                }
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                setE(expr, context.code->makeNode<SimNode_Return>(at, simSubE));
            } else if ( expr->takeOverRightStack ) {
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                setE(expr, context.code->makeNode<SimNode_ReturnRefAndEval>(at, simSubE, expr->refStackTop));
            } else if ( expr->returnFunc && expr->returnFunc->copyOnReturn ) {
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                setE(expr, context.code->makeNode<SimNode_ReturnAndCopy>(at, simSubE, expr->subexpr->type->getSizeOf()));
            } else if ( expr->returnFunc && expr->returnFunc->moveOnReturn ) {
                DAS_VERIFYF(simSubE, "internal error. can't be zero");
                setE(expr, context.code->makeNode<SimNode_ReturnAndMove>(at, simSubE, expr->subexpr->type->getSizeOf()));
            }
        }
        if ( !e2v.lookup(expr) ) {
            if ( !simSubE ) {
                // this is when subexpr produces no expression worth simulating (meaning its internal reported error or internal error)
                setE(expr, nullptr);
                return;
            }
            if ( expr->subexpr->type->isWideVectorType() ) {
                uint32_t size = uint32_t(expr->subexpr->type->getSizeOf());
                if ( expr->subexpr->type->isRef() ) {
                    DAS_ASSERT(expr->moveSemantics && !expr->returnInBlock && "inference dereferences every other wide return");
                    setE(expr, context.code->makeNode<SimNode_ReturnAndMove>(at, simSubE, size));
                } else if ( expr->returnInBlock ) {
                    DAS_ASSERT(expr->stackTop && "a block with a wide result owns a BlockArguments record");
                    setE(expr, context.code->makeNode<SimNode_ReturnWideFromBlock>(at, simSubE, expr->stackTop));
                } else {
                    setE(expr, context.code->makeNode<SimNode_ReturnWide>(at, simSubE));
                }
            } else if ( expr->moveSemantics ) {
                if ( expr->subexpr->type->isRef() ) {
                    setE(expr, context.code->makeValueNode<SimNode_ReturnAndMoveR2V>(expr->subexpr->type->getR2VType(), at, simSubE));
                } else {
                    setE(expr, context.code->makeNode<SimNode_Return>(at, simSubE));
                }
            } else {
                setE(expr, context.code->makeNode<SimNode_Return>(at, simSubE));
            }
        }
    }

    void SimulateVisitor::visit(const ExprBreak * expr) {
        const auto &at = expr->at;
        setE(expr, context.code->makeNode<SimNode_Break>(at));
    }

    void SimulateVisitor::visit(const ExprContinue * expr) {
        const auto &at = expr->at;
        setE(expr, context.code->makeNode<SimNode_Continue>(at));
    }

    void SimulateVisitor::visit(const ExprIfThenElse * expr) {
        const auto &at = expr->at;
        ExpressionPtr zeroCond = nullptr;
        bool condIfZero = false;
        bool match0 = matchEquNequZero(expr->cond, zeroCond, condIfZero);
#if DAS_DEBUGGER
        if ( context.debugger ) {
            if ( match0 && zeroCond->type->isWorkhorseType() ) {
                if ( condIfZero ) {
                    if ( expr->if_false ) {
                        setE(expr, context.code->makeNumericValueNode<SimNodeDebug_IfZeroThenElse>(zeroCond->type->baseType,
                                        at, getE(zeroCond), getE(expr->if_true), getE(expr->if_false)));
                    } else {
                        setE(expr, context.code->makeNumericValueNode<SimNodeDebug_IfZeroThen>(zeroCond->type->baseType,
                                        at, getE(zeroCond), getE(expr->if_true)));
                    }
                } else {
                    if ( expr->if_false ) {
                        setE(expr, context.code->makeNumericValueNode<SimNodeDebug_IfNotZeroThenElse>(zeroCond->type->baseType,
                                        at, getE(zeroCond), getE(expr->if_true), getE(expr->if_false)));
                    } else {
                        setE(expr, context.code->makeNumericValueNode<SimNodeDebug_IfNotZeroThen>(zeroCond->type->baseType,
                                        at, getE(zeroCond), getE(expr->if_true)));
                    }
                }
            } else {
                // good old if
                if ( expr->if_false ) {
                    setE(expr, context.code->makeNode<SimNodeDebug_IfThenElse>(at, getE(expr->cond),
                                        getE(expr->if_true), getE(expr->if_false)));
                } else {
                    setE(expr, context.code->makeNode<SimNodeDebug_IfThen>(at, getE(expr->cond),
                                        getE(expr->if_true)));
                }
            }
        } else
#endif
        {
            if ( match0 && zeroCond->type->isWorkhorseType() ) {
                if ( condIfZero ) {
                    if ( expr->if_false ) {
                        setE(expr, context.code->makeNumericValueNode<SimNode_IfZeroThenElse>(zeroCond->type->baseType,
                                        at, getE(zeroCond), getE(expr->if_true), getE(expr->if_false)));
                    } else {
                        setE(expr, context.code->makeNumericValueNode<SimNode_IfZeroThen>(zeroCond->type->baseType,
                                        at, getE(zeroCond), getE(expr->if_true)));
                    }
                } else {
                    if ( expr->if_false ) {
                        setE(expr, context.code->makeNumericValueNode<SimNode_IfNotZeroThenElse>(zeroCond->type->baseType,
                                        at, getE(zeroCond), getE(expr->if_true), getE(expr->if_false)));
                    } else {
                        setE(expr, context.code->makeNumericValueNode<SimNode_IfNotZeroThen>(zeroCond->type->baseType,
                                        at, getE(zeroCond), getE(expr->if_true)));
                    }
                }
            } else {
                // good old if
                if ( expr->if_false ) {
                    setE(expr, context.code->makeNode<SimNode_IfThenElse>(at, getE(expr->cond),
                                        getE(expr->if_true), getE(expr->if_false)));
                } else {
                    setE(expr, context.code->makeNode<SimNode_IfThen>(at, getE(expr->cond),
                                        getE(expr->if_true)));
                }
            }
        }
    }

    void SimulateVisitor::visit(const ExprWith * expr) {
        setE(expr, getE(expr->body));
    }

    void SimulateVisitor::visit(const ExprAssume * expr) {
        setE(expr, nullptr);
    }

    void SimulateVisitor::sv_whileSimulateFinal ( ExpressionPtr bod, SimNode_Block * blk ) {
        if ( bod->rtti_isBlock() ) {
            auto pBlock = static_cast<ExprBlock*>(bod);
            sv_simulateBlock(pBlock, blk);
            sv_simulateFinal(pBlock, blk);
        } else {
            context.thisProgram->error("internal error, expecting block", "", "", bod->at, CompilationError::internal_block);
        }
    }

    void SimulateVisitor::visit(const ExprWhile * expr) {
        const auto &at = expr->at;
        SimNode_Block * whileNode = nullptr;
        SimNode * cond = sv_foldingTick(at, getE(expr->cond));
#if DAS_DEBUGGER
        if ( context.debugger ) {
            whileNode = context.code->makeNode<SimNodeDebug_While>(at, cond);
        } else
#endif
#if DAS_ENABLE_KEEPALIVE
        if ( context.thisProgram->policies.keep_alive ) {
            whileNode = context.code->makeNode<SimNodeKeepAlive_While>(at, cond);
        } else
#endif
        {
            whileNode = context.code->makeNode<SimNode_While>(at, cond);
        }
        sv_whileSimulateFinal(expr->body, whileNode);
        setE(expr, whileNode);
    }

    void SimulateVisitor::visit(const ExprUnsafe * expr) {
        setE(expr, getE(expr->body));
    }

    void SimulateVisitor::visit(const ExprFor * expr) {
        const auto &at = expr->at;
        // determine iteration types
        bool nativeIterators = false;
        bool fixedArrays = false;
        bool dynamicArrays = false;
        bool stringChars = false;
        bool rangeBase = false;
        int32_t fixedSize = INT32_MAX;
        for ( auto & src : expr->sources ) {
            if ( !src->type ) continue;
            if ( src->type->isArray() ) {
                fixedSize = das::min(fixedSize, src->type->fixedDim);
                fixedArrays = true;
            } else if ( src->type->isGoodArrayType() ) {
                dynamicArrays = true;
            } else if ( src->type->isGoodIteratorType() ) {
                nativeIterators = true;
            } else if ( src->type->isHandle() ) {
                nativeIterators = true;
            } else if ( src->type->isRange() ) {
                rangeBase = true;
            } else if ( src->type->isString() ) {
                stringChars = true;
            }
        }
        // create loops based on
        int  total = int(expr->sources.size());
        int  sourceTypes = int(dynamicArrays) + int(fixedArrays) + int(rangeBase) + int(stringChars);
        bool hybridRange = rangeBase && (total>1);
        if ( (sourceTypes>1) || hybridRange || nativeIterators || stringChars || total>MAX_FOR_UNROLL ) {
            SimNode_ForWithIteratorBase * result;
#if DAS_DEBUGGER
            if ( context.debugger ) {
                if ( total>MAX_FOR_UNROLL ) {
                    result = (SimNode_ForWithIteratorBase *) context.code->makeNode<SimNodeDebug_ForWithIteratorBase>(at);
                } else {
                    result = (SimNode_ForWithIteratorBase *) context.code->makeNodeUnrollNZ_FOR<SimNodeDebug_ForWithIterator>(total, at);
                }
            } else
#endif
#if DAS_ENABLE_KEEPALIVE
            if ( context.thisProgram->policies.keep_alive ) {
                if ( total>MAX_FOR_UNROLL ) {
                    result = (SimNode_ForWithIteratorBase *) context.code->makeNode<SimNodeKeepAlive_ForWithIteratorBase>(at);
                } else {
                    result = (SimNode_ForWithIteratorBase *) context.code->makeNodeUnrollNZ_FOR<SimNodeKeepAlive_ForWithIterator>(total, at);
                }
            } else
#endif
            {
                if ( total>MAX_FOR_UNROLL ) {
                    result = (SimNode_ForWithIteratorBase *) context.code->makeNode<SimNode_ForWithIteratorBase>(at);
                } else {
                    result = (SimNode_ForWithIteratorBase *) context.code->makeNodeUnrollNZ_FOR<SimNode_ForWithIterator>(total, at);
                }
            }
            result->allocateFor(context.code.get(), total);
            for ( int t=0; t!=total; ++t ) {
                if ( expr->sources[t]->type->isGoodIteratorType() ) {
                    auto errorMessage = context.code->allocateName(", "+expr->sources[t]->describe());
                    result->source_iterators[t] = context.code->makeNode<SimNode_Seq2Iter>(
                        expr->sources[t]->at,
                        getE(expr->sources[t]),
                        errorMessage);
                } else if ( expr->sources[t]->type->isGoodArrayType() ) {
                    result->source_iterators[t] = context.code->makeNode<SimNode_GoodArrayIterator>(
                        expr->sources[t]->at,
                        getE(expr->sources[t]),
                        expr->sources[t]->type->firstType->getSizeOf());
                } else if ( expr->sources[t]->type->isRange() ) {
                    result->source_iterators[t] = context.code->makeRangeNode<SimNode_RangeIterator>(
                        expr->sources[t]->type->baseType, expr->sources[t]->at, getE(expr->sources[t]));
                } else if ( expr->sources[t]->type->isString() ) {
                    result->source_iterators[t] = context.code->makeNode<SimNode_StringIterator>(
                        expr->sources[t]->at,
                        getE(expr->sources[t]));
                } else if ( expr->sources[t]->type->isHandle() ) {
                    result->source_iterators[t] = expr->sources[t]->type->annotation->simulateGetIterator(
                        context,
                        expr->sources[t]->at,
                        getE(expr->sources[t]),
                        expr->sources[t]->type->isConst()
                    );
                } else if ( expr->sources[t]->type->baseType==Type::tFixedArray ) {
                    result->source_iterators[t] = context.code->makeNode<SimNode_FixedArrayIterator>(
                        expr->sources[t]->at,
                        getE(expr->sources[t]),
                        uint32_t(expr->sources[t]->type->fixedDim),
                        expr->sources[t]->type->getStride());
                } else {
                    DAS_ASSERTF(0, "we should not be here. we are doing iterator for on an unsupported type.");
                    context.thisProgram->error("internal compilation error, generating for-with-iterator", "", "", at, CompilationError::internal_expression);
                    setE(expr, nullptr);
                    return;
                }
                result->stackTop[t] = expr->iteratorVariables[t]->stackTop;
            }
            sv_whileSimulateFinal(expr->body, result);
            setE(expr, result);
        } else {
            auto flagsE = expr->body->getEvalFlags();
            bool NF = flagsE == 0;
            SimNode_ForBase * result;
            DAS_ASSERT(expr->body->rtti_isBlock() && "there would be internal error otherwise");
            // Simulate the body FIRST into a scratch block to learn how many SimNodes it
            // actually produces. A dead single statement (`var v = <const>`) is 1 AST node but
            // 0 SimNodes, and the fused single-statement (`loop1`) for-node reads list[0]
            // unconditionally -- so the fused/general choice must follow the SIMULATED count,
            // not the AST count. The body is already simulated bottom-up; this only collects it.
            SimNode_Block forBody(at);
            sv_whileSimulateFinal(expr->body, &forBody);
            // The fused single-statement (`loop1`) for-node reads list[0] unconditionally and
            // its eval uses DAS_PROCESS_LOOP1_FLAGS, which has no jumpToLabel arm -- so a body
            // carrying labels (`goto` targets) must take the general labeled node. Labels are AST
            // nodes but not body SimNodes, so they don't show in `total`; gate on totalLabels too.
            bool loop1 = (forBody.total == 1 && forBody.totalLabels == 0);
            // An empty body (no statements, no labels, no finally) over side-effect-free sources is
            // a pure no-op -- emit nothing (the enclosing block's collectExpressions skips a null
            // node). A side-effecting source, or a label, falls through to the general node, which
            // still evaluates the source and zero-iterates / preserves the label machinery.
            if ( forBody.total==0 && forBody.totalFinal==0 && forBody.totalLabels==0 ) {
                bool pureSources = true;
                for ( auto & src : expr->sources ) {
                    if ( !src->noSideEffects ) { pureSources = false; break; }
                }
                if ( pureSources ) {
                    setE(expr, nullptr);
                    return;
                }
            }
#if DAS_DEBUGGER
            if ( context.debugger ) {
                if ( dynamicArrays ) {
                    if (loop1) {
                        result = (SimNode_ForBase *) context.code->makeNodeUnrollNZ_FOR<SimNodeDebug_ForGoodArray1>(total, at);
                    } else {
                        result = (SimNode_ForBase *) context.code->makeNodeUnrollNZ_FOR<SimNodeDebug_ForGoodArray>(total, at);
                    }
                } else if ( fixedArrays ) {
                    if (loop1) {
                        result = (SimNode_ForBase *)context.code->makeNodeUnrollNZ_FOR<SimNodeDebug_ForFixedArray1>(total, at);
                    } else {
                        result = (SimNode_ForBase *)context.code->makeNodeUnrollNZ_FOR<SimNodeDebug_ForFixedArray>(total, at);
                    }
                } else if ( rangeBase ) {
                    DAS_ASSERT(total==1 && "simple range on 1 loop only");
                    if ( NF ) {
                        if (loop1) {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNodeDebug_ForRangeNF1>(expr->sources[0]->type->baseType, at);
                        } else {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNodeDebug_ForRangeNF>(expr->sources[0]->type->baseType, at);
                        }
                    } else {
                        if (loop1) {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNodeDebug_ForRange1>(expr->sources[0]->type->baseType, at);
                        } else {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNodeDebug_ForRange>(expr->sources[0]->type->baseType, at);
                        }
                    }
                } else {
                    DAS_ASSERTF(0, "we should not be here yet. logic above assumes optimized for path of some kind.");
                    context.thisProgram->error("internal compilation error, generating for", "", "", at, CompilationError::internal_expression);
                    setE(expr, nullptr);
                    return;
                }
            } else
#endif
#if DAS_ENABLE_KEEPALIVE
            if ( context.thisProgram->policies.keep_alive ) {
                if ( dynamicArrays ) {
                    if (loop1) {
                        result = (SimNode_ForBase *) context.code->makeNodeUnrollNZ_FOR<SimNodeKeepAlive_ForGoodArray1>(total, at);
                    } else {
                        result = (SimNode_ForBase *) context.code->makeNodeUnrollNZ_FOR<SimNodeKeepAlive_ForGoodArray>(total, at);
                    }
                } else if ( fixedArrays ) {
                    if (loop1) {
                        result = (SimNode_ForBase *)context.code->makeNodeUnrollNZ_FOR<SimNodeKeepAlive_ForFixedArray1>(total, at);
                    } else {
                        result = (SimNode_ForBase *)context.code->makeNodeUnrollNZ_FOR<SimNodeKeepAlive_ForFixedArray>(total, at);
                    }
                } else if ( rangeBase ) {
                    DAS_ASSERT(total==1 && "simple range on 1 loop only");
                    if ( NF ) {
                        if (loop1) {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNodeKeepAlive_ForRangeNF1>(expr->sources[0]->type->baseType, at);
                        } else {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNodeKeepAlive_ForRangeNF>(expr->sources[0]->type->baseType, at);
                        }
                    } else {
                        if (loop1) {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNodeKeepAlive_ForRange1>(expr->sources[0]->type->baseType, at);
                        } else {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNodeKeepAlive_ForRange>(expr->sources[0]->type->baseType, at);
                        }
                    }
                } else {
                    DAS_ASSERTF(0, "we should not be here yet. logic above assumes optimized for path of some kind.");
                    context.thisProgram->error("internal compilation error, generating for", "", "", at, CompilationError::internal_expression);
                    setE(expr, nullptr);
                    return;
                }
            } else
#endif
            {
                if ( dynamicArrays ) {
                    if (loop1) {
                        result = (SimNode_ForBase *) context.code->makeNodeUnrollNZ_FOR<SimNode_ForGoodArray1>(total, at);
                    } else {
                        result = (SimNode_ForBase *) context.code->makeNodeUnrollNZ_FOR<SimNode_ForGoodArray>(total, at);
                    }
                } else if ( fixedArrays ) {
                    if (loop1) {
                        result = (SimNode_ForBase *)context.code->makeNodeUnrollNZ_FOR<SimNode_ForFixedArray1>(total, at);
                    } else {
                        result = (SimNode_ForBase *)context.code->makeNodeUnrollNZ_FOR<SimNode_ForFixedArray>(total, at);
                    }
                } else if ( rangeBase ) {
                    DAS_ASSERT(total==1 && "simple range on 1 loop only");
                    if ( NF ) {
                        if (loop1) {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNode_ForRangeNF1>(expr->sources[0]->type->baseType, at);
                        } else {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNode_ForRangeNF>(expr->sources[0]->type->baseType, at);
                        }
                    } else {
                        if (loop1) {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNode_ForRange1>(expr->sources[0]->type->baseType, at);
                        } else {
                            result = (SimNode_ForBase *)context.code->makeRangeNode<SimNode_ForRange>(expr->sources[0]->type->baseType, at);
                        }
                    }
                } else {
                    DAS_ASSERTF(0, "we should not be here yet. logic above assumes optimized for path of some kind.");
                    context.thisProgram->error("internal compilation error, generating for", "", "", at, CompilationError::internal_expression);
                    setE(expr, nullptr);
                    return;
                }
            }
            result->allocateFor(context.code.get(), total);
            for ( int t=0; t!=total; ++t ) {
                result->sources[t] = getE(expr->sources[t]);
                if ( expr->sources[t]->type->isGoodArrayType() ) {
                    result->strides[t] = expr->sources[t]->type->firstType->getSizeOf();
                } else {
                    result->strides[t] = expr->sources[t]->type->getStride();
                }
                result->stackTop[t] = expr->iteratorVariables[t]->stackTop;
            }
            result->size = fixedSize;
            // carry the already-simulated body into the chosen node (do not re-simulate)
            result->list = forBody.list;
            result->total = forBody.total;
            result->labels = forBody.labels;
            result->totalLabels = forBody.totalLabels;
            result->finalList = forBody.finalList;
            result->totalFinal = forBody.totalFinal;
            setE(expr, result);
        }
    }

    vector<SimNode *> SimulateVisitor::sv_simulateLetInits(const ExprLet * pLet) {
        vector<SimNode *> simlist;
        simlist.reserve(pLet->variables.size());
        for (auto & var : pLet->variables) {
            SimNode * init;
            if (var->init) {
                init = sv_simulateLetInit(var, true);
            } else if (var->aliasCMRES ) {
                int bytes = var->type->getSizeOf();
                if ( bytes==0 ) {
                    init = nullptr;
                } else if ( bytes <= 32 ) {
                    init = context.code->makeNodeUnrollNZ<SimNode_InitLocalCMResN>(bytes, pLet->at,0);
                } else {
                    init = context.code->makeNode<SimNode_InitLocalCMRes>(pLet->at,0,bytes);
                }
            } else {
                init = context.code->makeNode<SimNode_InitLocal>(pLet->at, var->stackTop, var->type->getSizeOf());
            }
            if (init) simlist.push_back(init);
        }
        return simlist;
    }

    SimNode * SimulateVisitor::sv_simulateLetInit(const VariablePtr & var, bool local) {
        gc_guard _guard;
        SimNode * get;
        if ( local ) {
            if ( var->init && var->init->rtti_isMakeLocal() ) {
                return getE(var->init);
            } else {
                get = context.code->makeNode<SimNode_GetLocal>(var->init->at, var->stackTop);
            }
        } else {
            if ( var->init && var->init->rtti_isMakeLocal() ) {
                return getE(var->init);
            } else {
                auto index = programIndexOf(context,var);
                if ( !var->module->isSolidContext ) {
                    if ( var->global_shared ) {
                        get = context.code->makeNode<SimNode_GetSharedMnh>(var->init->at, index, var->getMangledNameHash());
                    } else {
                        get = context.code->makeNode<SimNode_GetGlobalMnh>(var->init->at, index, var->getMangledNameHash());
                    }
                } else {
                    if ( var->global_shared ) {
                        get = context.code->makeNode<SimNode_GetShared>(var->init->at, index, var->getMangledNameHash());
                    } else {
                        get = context.code->makeNode<SimNode_GetGlobal>(var->init->at, index, var->getMangledNameHash());
                    }
                }
            }
        }
        if ( var->type->ref ) {
            return context.code->makeNode<SimNode_CopyReference>(var->init->at, get,
                                                                 getE(var->init));
        } else if ( var->init_via_move && (var->type->canMove() || var->type->isGoodBlockType()) ) {
            auto varExpr = new ExprVar(var->at, var->name);
            varExpr->variable = var;
            varExpr->local = local;
            varExpr->type = var->type;
            simulateExpression(varExpr);
            auto retN = sv_makeMove(var->init->at, varExpr, var->init);
            if ( !retN ) {
                context.thisProgram->error("internal compilation error, can't generate move", "", "", var->at, CompilationError::internal_expression);
            }
            return retN;
        } else if ( !var->init_via_move && (var->type->canCopy() || var->type->isGoodBlockType()) ) {
            auto varExpr = new ExprVar(var->at, var->name);
            varExpr->variable = var;
            varExpr->local = local;
            varExpr->type = var->type;
            simulateExpression(varExpr);
            auto retN = sv_makeCopy(var->init->at, varExpr, var->init);
            if ( !retN ) {
                context.thisProgram->error("internal compilation error, can't generate copy", "", "", var->at, CompilationError::internal_expression);
            }
            return retN;
        } else if ( var->isCtorInitialized() ) {
            auto varExpr = new ExprVar(var->at, var->name);
            varExpr->variable = var;
            varExpr->local = local;
            varExpr->type = var->type;
            simulateExpression(varExpr);
            SimNode * retN = nullptr; // it has to be CALL with CMRES
            const auto & rE = var->init;
            if ( rE->rtti_isCall() ) {
                auto cll = static_cast<ExprCall*>(rE);
                if ( cll->allowCmresSkip() ) {
                    retN = getE(rE);
                    getCallBase(retN)->cmresEval = getE(varExpr);
                }
            }
            if ( !retN ) {
                context.thisProgram->error("internal compilation error, can't generate class constructor", "", "", var->at, CompilationError::internal_class);
            }
            return retN;
        } else {
            context.thisProgram->error("internal compilation error, initializing variable which can't be copied or moved", "", "", var->at, CompilationError::internal_variable);
            return nullptr;
        }
    }

    void SimulateVisitor::visit(const ExprLet * expr) {
        const auto &at = expr->at;
        auto let = context.code->makeNode<SimNode_Let>(at);
        let->total = (uint32_t) expr->variables.size();
        let->list = (SimNode **) context.code->allocate(let->total * sizeof(SimNode*));
        auto simList = sv_simulateLetInits(expr);
        letInitVec[expr] = simList;
        copy(simList.data(), simList.data() + simList.size(), let->list);
        setE(expr, let);
    }

    DAS_SIMNODE_CLASSES_BEGIN
    // src/ast/ARCHITECTURE_EFFECTS.md#folding-loop-budget
    struct SimNode_FoldingTick : SimNode {
        SimNode_FoldingTick ( const LineInfo & at, SimNode * res ) : SimNode(at), value(res) {}
        virtual SimNode * visit ( SimVisitor & vis ) override {
            V_BEGIN();
            V_OP(FoldingTick);
            V_SUB(value);
            V_END();
        }
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override {
            spendFoldingLoopBudget(context);
            return value->eval(context);
        }
        virtual bool evalBool ( Context & context ) override {
            spendFoldingLoopBudget(context);
            return value->evalBool(context);
        }
        SimNode * value = nullptr;
    };
    DAS_SIMNODE_CLASSES_END

    SimNode * SimulateVisitor::sv_foldingTick ( const LineInfo & at, SimNode * result ) {
        return context.thisProgram->folding ? context.code->makeNode<SimNode_FoldingTick>(at, result) : result;
    }

    SimNode * SimulateVisitor::sv_keepAlive ( const LineInfo & at, SimNode * result ) {
#if DAS_ENABLE_KEEPALIVE
        if ( context.thisProgram->policies.keep_alive ) {
            return context.code->makeNode<SimNode_KeepAlive>(at,result);
        } else
#endif
        {
            return result;
        }
    }

    SimNode_CallBase * SimulateVisitor::sv_simulateCall(const FunctionPtr & func, const ExprLooksLikeCall * expr, SimNode_CallBase * pCall) {
        bool needTypeInfo = false;
        for ( auto & arg : func->arguments ) {
            if ( arg->type->baseType==Type::anyArgument )
                needTypeInfo = true;
        }
        pCall->debugInfo = expr->at;
        // stamp here as well as setE: a wrapped call (keep-alive, NewArray) hands the
        // WRAPPER to setE, but &pCall->debugInfo is what reaches the callee's prologue
        if ( context.thisHelper ) context.thisHelper->stampSimNode(expr, pCall->debugInfo);
        if ( func->builtIn) {
            pCall->fnPtr = nullptr;
        } else if ( auto sfn = programFunction(context, func) ) {
            pCall->fnPtr = sfn;
        } else {
            DAS_ASSERTF(0, "calling function which is not used. how?");
        }
        if ( int nArg = (int) expr->arguments.size() ) {
            pCall->arguments = (SimNode **) context.code->allocate(nArg * sizeof(SimNode *));
            if ( needTypeInfo ) {
                pCall->types = (TypeInfo **) context.code->allocate(nArg * sizeof(TypeInfo *));
            } else {
                pCall->types = nullptr;
            }
            pCall->nArguments = nArg;
            for ( int a=0; a!=nArg; ++a ) {
                pCall->arguments[a] = getE(expr->arguments[a]);
                if ( pCall->types ) {
                    if ( func->arguments[a]->type->baseType==Type::anyArgument ) {
                        pCall->types[a] = context.thisHelper->makeTypeInfo(nullptr, expr->arguments[a]->type);
                    } else {
                        pCall->types[a] = nullptr;
                    }
                }
            }
        } else {
            pCall->arguments = nullptr;
            pCall->nArguments = 0;
        }
        return pCall;
    }

    SimNode * SimulateVisitor::sv_trySimulate(const Expression * expr, uint32_t extraOffset, const TypeDeclPtr & r2vType) {
        if ( expr->rtti_isCast() ) {
            return sv_trySimulate_Cast(static_cast<const ExprCast*>(expr), extraOffset, r2vType);
        }
        if ( expr->rtti_isVar() ) {
            return sv_trySimulate_Var(static_cast<const ExprVar*>(expr), extraOffset, r2vType);
        }
        if ( expr->rtti_isAt() ) {
            return sv_trySimulate_At(static_cast<const ExprAt*>(expr), extraOffset, r2vType);
        }
        if ( expr->rtti_isSwizzle() ) {
            return sv_trySimulate_Swizzle(static_cast<const ExprSwizzle*>(expr), extraOffset, r2vType);
        }
        if ( expr->rtti_isField() ) {
            return sv_trySimulate_Field(static_cast<const ExprField*>(expr), extraOffset, r2vType);
        }
        return nullptr;
    }

    vector<SimNode*> SimulateVisitor::sv_simulateLocal(const ExprMakeLocal * expr) {
        if ( expr->rtti_isMakeVariant() ) {
            makeLocalInits[expr] = simulateExprMakeVariant(static_cast<const ExprMakeVariant*>(expr));
            return makeLocalInits[expr];
        }
        if ( expr->rtti_isMakeStruct() ) {
            makeLocalInits[expr] = simulateExprMakeStruct(static_cast<const ExprMakeStruct*>(expr));
            return makeLocalInits[expr];
        }
        if ( expr->rtti_isMakeArray() && !expr->rtti_isMakeTuple() ) {
            makeLocalInits[expr] = simulateExprMakeArray(static_cast<const ExprMakeArray*>(expr));
            return makeLocalInits[expr];
        }
        if ( expr->rtti_isMakeTuple() ) {
            makeLocalInits[expr] = simulateExprMakeTuple(static_cast<const ExprMakeTuple*>(expr));
            return makeLocalInits[expr];
        }
        makeLocalInits[expr] = vector<SimNode*>();
        return vector<SimNode*>();
    }

    static bool isPlainArgument ( const Expression * arg ) {
        if ( arg->rtti_isR2V() ) arg = static_cast<const ExprRef2Value *>(arg)->subexpr;
        if ( arg->rtti_isVar() || arg->rtti_isConstant() ) return true;
        return arg->type && (arg->type->baseType==Type::fakeContext || arg->type->baseType==Type::fakeLineInfo);
    }

    // include/daScript/simulate/ARCHITECTURE_TEMP_STRINGS.md#temp-string-late-arm
    static bool needsLateTempStringArm ( const ExprCall * expr ) {
        if ( !expr->func->builtIn ) return false;
        if ( expr->func->name!="_temp_string_buffered" && expr->func->name!="_temp_string_buffered_keep" ) return false;
        if ( !expr->arguments[0]->rtti_isCall() ) return false;
        for ( auto & arg : static_cast<const ExprCall *>(expr->arguments[0])->arguments ) {
            if ( !isPlainArgument(arg) ) return true;
        }
        return false;
    }

    void SimulateVisitor::visit(const ExprCall * expr) {
        const auto &at = expr->at;
        auto pCall = static_cast<SimNode_CallBase *>(expr->func->makeSimNode(context, expr->arguments));
        sv_simulateCall(expr->func, expr, pCall);
        if ( needsLateTempStringArm(expr) ) lateArmTempStringSite(context, pCall);
        if ( !expr->doesNotNeedSp && expr->stackTop ) {
            pCall->cmresEval = context.code->makeNode<SimNode_GetLocal>(at, expr->stackTop);
        }
        if ( expr->func->builtIn || !expr->func->recursive ) {
            // TODO: we need to determine, if we need keep-alive for the func
            // basic function which is not recursive in any shape or form may not need one
            setE(expr, pCall);   // we don't need keep-alive for the built-in functions
        } else {
            setE(expr, sv_keepAlive(at, pCall));
        }
    }

    void SimulateVisitor::visit(const ExprNamedCall * expr) {
        DAS_ASSERTF(false, "we should not be here. named call should be promoted to regular call");
        setE(expr, nullptr);
    }

    void Program::buildGMNLookup ( Context & context, TextWriter & logs ) {
        context.variableLookup = make_shared<NameLookup>();
        for ( int i=0, is=context.totalVariables; i!=is; ++i ) {
            auto & gvar = context.globalVariables[i];
            context.variableLookup->insert(gvar.mangledNameHash, gvar.name, uint32_t(i), gvar.offset);
        }
        string failure;
        if ( !context.variableLookup->seal(&failure) ) {
            error("internal compiler error: global variable " + failure, "", "", LineInfo(), CompilationError::internal_global);
            return;
        }
        if ( options.getBoolOption("log_gmn_hash",false) ) {
            logs
                << "totalGlobals: " << context.totalVariables << "\n"
                << "variableLookup:" << context.variableLookup->size() << "\n";
        }
    }

    void Program::buildMNLookup ( Context & context, const vector<FunctionPtr> & lookupFunctions, TextWriter & logs ) {
        context.functionLookup = make_shared<NameLookup>();
        for ( const auto & fn : lookupFunctions ) {
            auto index = indexOf(fn);
            auto & sfn = context.functions[index];
            context.functionLookup->insert(sfn.mangledNameHash, sfn.name, uint32_t(index), uint32_t(index));
        }
        string failure;
        if ( !context.functionLookup->seal(&failure) ) {
            error("internal compiler error: function " + failure, "", "", LineInfo(), CompilationError::internal_function);
            return;
        }
        if ( options.getBoolOption("log_mn_hash",false) ) {
            logs
                << "totalFunctions: " << context.totalFunctions << "\n"
                << "functionLookup:" << context.functionLookup->size() << "\n";
        }
    }

    void Program::buildADLookup ( Context & context, TextWriter & logs ) {
        context.tabAdLookup = make_shared<das_hash_map<uint64_t,uint64_t>>();
        for (auto & pm : library.modules ) {
            for(auto s2d : pm->annotationData ) {
                auto it = context.tabAdLookup->find(s2d.first);
                if ( it != context.tabAdLookup->end() ) {
                    error("internal compiler error: annotation data hash collision " + to_string(s2d.second),
                        "", "", LineInfo(), CompilationError::internal_annotation);
                    return;
                }
                context.tabAdLookup->insert(s2d);
            }
        }
        if ( options.getBoolOption("log_ad_hash",false) ) {
            logs<< "tabAdLookup:" << context.tabAdLookup->size() << "\n";
        }
    }

    void Program::makeMacroModule ( TextWriter & logs ) {
        isCompilingMacros = true;
        int macroStackSize = getContextStackSize();
        thisModule->macroContext = get_context(macroStackSize);
        thisModule->macroContext->category = das::Bitfield(uint32_t(das::ContextCategory::macro_context));
        thisModule->macroContext->contextMutex = new recursive_mutex;    // invoke_in_context locks its target (src/ast/ARCHITECTURE.md#nested-compile)
        auto oldAot = policies.aot;
        auto oldHeap = policies.persistent_heap;
        policies.aot = false;
        policies.persistent_heap = policies.macro_context_persistent_heap;
        simulate(*thisModule->macroContext, logs);
        thisModule->macroContext->thisProgram = nullptr;    // the context outlives this program (src/ast/ARCHITECTURE.md#program-scoped-symbol-state)
        policies.aot = oldAot;
        policies.persistent_heap = oldHeap;
        isCompilingMacros = false;
    }

    extern "C" int64_t ref_time_ticks ();
    extern "C" int get_time_usec (int64_t reft);

    bool isRecursive ( Function * fun, das_hash_set<Function *> & visited ) {
        if ( visited.find(fun) != visited.end() ) {
            return true;
        }
        visited.insert(fun);
        for ( auto call : fun->useFunctions ) {
            if ( isRecursive(call, visited) ) {
                return true;
            }
        }
        return false;
    }

    void Program::updateKeepAliveFlags() {
        if ( !policies.keep_alive ) return;
        for ( auto mod : library.modules ) {
            mod->functions.foreach([&](FunctionPtr & fn){
                if ( fn->builtIn ) return;
                if ( !isUsed(fn) ) return;
                if ( fn->isTemplate ) return;
                das_hash_set<Function *> visited;
                fn->recursive = isRecursive(fn, visited);
            });
        }
    }

    void Program::updateSemanticHash() {
        thisModule->structures.foreach([&](StructurePtr & ps){
            HashBuilder hb;
            das_set<Structure *> dep;
            das_set<Annotation *> adep;
            ps->ownSemanticHash = ps->getOwnSemanticHash(hb,dep,adep);
        });
    }

    void linkProgram ( Program * program, TextWriter & logs, vector<Function *> & linkedFunctions );

    // ARCHITECTURE_LIBRARIES.md#simulate-compiler-lib
    namespace {
        struct MacroDebugInfo : ModuleGroupUserData {
            static constexpr const char * dataName = "$macro_debug_info";
            MacroDebugInfo () : ModuleGroupUserData(dataName) {}
            DebugInfoHelper helper;
        };
    }

    // src/ast/ARCHITECTURE_SIMULATE.md#simulate-owner
    bool Program::simulate ( Context & context, TextWriter & logs, StackAllocator * sharedStack ) {
        CompilationCallbackGuard callbackGuard("", thisModule->fileName, "simulation");
        auto time0 = ref_time_ticks();
    #if !(DAS_ENABLE_KEEPALIVE)
        if ( policies.keep_alive ) {
            error("keep_alive is not enabled in this build. Modify DAS_ENABLE_KEEPALIVE first", "", "", LineInfo(), CompilationError::invalid_options);
            return false;
        }
    #endif
        if ( policies.keep_alive ) {
            updateKeepAliveFlags();
        }
        vector<Function *> linkedFunctions;
        linkProgram(this, logs, linkedFunctions);
        isSimulating = true;
        // the simulate is this program's compile: its init script and its simulate macros run with it bound
        auto bound_env = daScriptEnvironment::getBound();
        struct RestoreBoundProgram {
            daScriptEnvironment * env;
            ProgramPtr program;
            ~RestoreBoundProgram () { env->g_Program = program; }
        } restoreBoundProgram { bound_env, bound_env->g_Program };
        bound_env->g_Program = this;
        context.failed = true;
        context.verySafeContext = options.getBoolOption("very_safe_context",policies.very_safe_context);
        context.maxUnreservedSize = options.getUInt64Option("max_unreserved_size", policies.max_unreserved_size);
        context.maxFastCallDepth = uint32_t(options.getIntOption("max_fast_call_depth", int32_t(policies.max_fast_call_depth)));
        if ( folding && context.maxFastCallDepth==0 ) {
            context.maxFastCallDepth = FOLDING_MAX_FAST_CALL_DEPTH;
        }
        context.maxFramedCallDepth = uint32_t(options.getIntOption("max_framed_call_depth", int32_t(policies.max_framed_call_depth)));
        astTypeInfo.clear();    // this is to be filled via typeinfo(ast_typedecl and such)
        auto disableInit = options.getBoolOption("no_init", policies.no_init);
        context.thisProgram = this;
        context.breakOnException |= policies.debugger;
        context.persistent = options.getBoolOption("persistent_heap", policies.persistent_heap);
        context.gcEnabled = options.getBoolOption("gc", false);
        context.debugger = getDebugger();
        if ( context.persistent ) {
            context.heap = make_unique<PersistentHeapAllocator>();
            context.stringHeap = make_unique<PersistentStringAllocator>();
        } else {
            context.heap = make_unique<LinearHeapAllocator>();
            context.stringHeap = make_unique<LinearStringAllocator>();
        }
        context.heap->setInitialSize ( options.getIntOption("heap_size_hint", policies.heap_size_hint) );
        context.heap->setLimit ( options.getUInt64OptionEx("heap_size_limit", "max_heap_allocated", policies.max_heap_allocated) );
        context.stringHeap->setInitialSize ( options.getIntOption("string_heap_size_hint", policies.string_heap_size_hint) );
        context.stringHeap->setLimit ( options.getUInt64OptionEx("string_heap_size_limit", "max_string_heap_allocated", policies.max_string_heap_allocated) );
        bool trackAlloc = options.getBoolOption("track_allocations", policies.track_allocations);
        context.heap->setTrackAllocations(trackAlloc);
        context.stringHeap->setTrackAllocations(trackAlloc);
        context.constStringHeap = make_shared<ConstStringAllocator>();
        if ( globalStringHeapSize ) {
            context.constStringHeap->setInitialSize(globalStringHeapSize);
        }
        DebugInfoHelper * macroHelper = nullptr;
        if ( isCompilingMacros && !folding && thisModuleGroup && !context.debugger && !context.gcEnabled ) {
            auto shared = (MacroDebugInfo *) thisModuleGroup->getUserData(MacroDebugInfo::dataName);
            if ( !shared ) {
                shared = new MacroDebugInfo();
                thisModuleGroup->setUserData(shared);
            }
            context.debugInfo = shared->helper.debugInfo;
            macroHelper = &shared->helper;
        }
        DebugInfoHelper ownHelper(context.debugInfo);
        DebugInfoHelper & helper = macroHelper ? *macroHelper : ownHelper;
        helper.collectTypeDecls = false;    // nothing reads a simulate's type map (ast.h DebugInfoHelper)
        context.thisHelper = &helper;
        context.globalVariables = (GlobalVariable *) context.code->allocate( totalVariables*sizeof(GlobalVariable) );
        context.globalsSize = 0;
        context.sharedSize = 0;
        if ( totalVariables ) {
            for (auto & pm : library.modules ) {
                pm->globals.foreach([&](auto pvar){
                    if (!isUsed(pvar))
                        return;
                    auto index = indexOf(pvar);
                    if ( index<0 ) {
                        error("Internal compiler errors. Simulating variable which is not used" + pvar->name,
                            "", "", LineInfo(), CompilationError::internal_variable);
                        return;
                    }
                    auto & gvar = context.globalVariables[index];
                    gvar.name = context.code->allocateName(pvar->name);
                    gvar.size = pvar->type->getSizeOf();
                    gvar.debugInfo = helper.makeVariableDebugInfo(*pvar);
                    gvar.flags = 0;
                    if ( pvar->global_shared ) {
                        gvar.offset = (uint32_t) context.sharedSize;
                        gvar.shared = true;
                        context.sharedSize = (context.sharedSize + uint64_t(gvar.size) + 0xful) & ~0xfull;
                    } else {
                        gvar.offset = (uint32_t) context.globalsSize;
                        context.globalsSize = (context.globalsSize + uint64_t(gvar.size) + 0xful) & ~0xfull;
                    }
                    if ( !isCompilingMacros && !folding ) pvar->stackTop = gvar.offset;
                    gvar.mangledNameHash = pvar->getMangledNameHash();
                    gvar.init = nullptr;
                });
            }
        }
        bool canAllocateVariables = true;
        if ( context.globalsSize >= policies.max_static_variables_size || context.globalsSize >= 0x100000000ul ) {
            error("Global variables size exceeds " + to_string(policies.max_static_variables_size), "Global variables size is " + to_string(context.globalsSize) + " bytes", "", LineInfo(), CompilationError::exceeds_global);
            canAllocateVariables = false;
        }
        if ( context.sharedSize >= policies.max_static_variables_size || context.sharedSize >= 0x100000000ul ) {
            error("Shared variables size exceeds " + to_string(policies.max_static_variables_size), "Shared variables size is " + to_string(context.sharedSize) + " bytes", "", LineInfo(), CompilationError::exceeds_global);
            canAllocateVariables = false;
        }
        if ( canAllocateVariables ) {
            context.allocateGlobalsAndShared();
            if ( context.globalsSize && !context.globals ) {
                error("Failed to allocate memory for global variables", "Global variables size is " + to_string(context.globalsSize) + " bytes", "", LineInfo(), CompilationError::runtime_global);
                canAllocateVariables = false;
            }
            if ( context.sharedSize && !context.shared ) {
                error("Failed to allocate memory for shared variables", "Shared variables size is " + to_string(context.sharedSize) + " bytes", "", LineInfo(), CompilationError::runtime_global);
                canAllocateVariables = false;
            }
            context.totalVariables = totalVariables;
        }
        if ( !canAllocateVariables ) {
            context.freeGlobalsAndShared();
            context.globalsSize = 0;
            context.sharedSize = 0;
            context.totalVariables = 0;
        }
        context.functions = (SimFunction *) context.code->allocate( totalFunctions*sizeof(SimFunction) );
        context.totalFunctions = totalFunctions;
        auto debuggerOrGC = context.debugger || context.gcEnabled;
        vector<FunctionPtr> lookupFunctionTable;
        das_hash_map<uint64_t,Function *> fnByMnh;
        bool anyPInvoke = false;
        if ( totalFunctions ) {
            for ( auto pfun : linkedFunctions ) {
                auto index = indexOf(pfun);
                if ( (pfun->init || pfun->shutdown) && disableInit ) {
                    error("[init] is disabled in the options or CodeOfPolicies",
                        "internal compiler error: [init] function made it all the way to simulate somehow", "",
                            pfun->at, CompilationError::internal_function);
                }
                auto mangledName = pfun->getMangledName();
                auto MNH = hash_blockz64((uint8_t *)mangledName.c_str());
                fnByMnh[MNH] = pfun;
                auto & gfun = context.functions[index];
                gfun.name = context.code->allocateName(pfun->name);
                gfun.mangledName = context.code->allocateName(mangledName);
                gfun.debugInfo = helper.makeFunctionDebugInfo(*pfun, mangledName, false);
                if ( folding ) {
                    gfun.debugInfo->flags &= ~ (FuncInfo::flag_init | FuncInfo::flag_shutdown);
                }
                gfun.stackSize = pfun->totalStackSize;
                gfun.mangledNameHash = MNH;
                gfun.code = nullptr;
                gfun.aotFunction = nullptr;
                gfun.jitFunction = nullptr;
                gfun.flags = 0;
                gfun.fastcall = pfun->fastCall;
                gfun.unsafe = pfun->unsafeOperation;
                if ( pfun->result->isRefType() && !pfun->result->ref ) {
                    gfun.cmres = true;
                }
                gfun.wide = pfun->hasWideSignature();
                if ( pfun->module->builtIn && !pfun->module->promoted ) {
                    gfun.builtin = true;
                }
                if ( pfun->pinvoke ) {
                    anyPInvoke = true;
                    gfun.pinvoke = true;
                }
                lookupFunctionTable.push_back(pfun);
            }
        }
        buildMNLookup(context, lookupFunctionTable, logs);
        buildGMNLookup(context, logs);
        buildADLookup(context, logs);
        context.astConstants.reset();
        bool aot_hint = policies.aot && !folding && !thisModule->isModule;
        auto eachSimulateMacro = [&]( auto && ask ) {
            library.foreach_in_order([&](Module * pm) -> bool {
                for ( auto & sm : pm->simulateMacros ) {
                    if ( !ask(pm, sm.get()) ) return false;
                }
                return true;
            }, thisModule.get());
        };
        auto macroFailed = [&]( Module * pm, SimulateMacro * sm, const char * step ) {
            error("simulate macro " + pm->name + "::" + sm->name + " failed to " + step, "", "", LineInfo(), CompilationError::runtime_macro);
            return false;
        };
        bool owned = false;
        if ( !folding && !aot_hint ) {
            eachSimulateMacro([&]( Module *, SimulateMacro * sm ) {
                owned = sm->simulateFunctions(this, &context);
                return !owned;
            });
        }
        ExprSimMap e2v;
        if ( totalFunctions ) {
            for ( auto pfun : lookupFunctionTable ) {
                auto index = indexOf(pfun);
                auto & gfun = context.functions[index];
                if ( debuggerOrGC ) {
                    // number the body BEFORE building sim nodes and locals info: the
                    // positions stamp each expression's sim node as it is built (see
                    // SimulateVisitor::setE), and the intervals feed the locals gate
                    // (see LocalVariableInfo::openPos)
                    gfun.debugInfo->spaceId = frameSpaceId(index);
                    helper.stampFramePositions(gfun.debugInfo, pfun->body, gfun.debugInfo->spaceId);
                    helper.appendGlobalVariables(gfun.debugInfo, pfun);
                }
                if ( gfun.code || linkPrebuilt(context, pfun, gfun) ) continue;
                gfun.code = pfun->simulate(context, e2v);
            }
            // global inits and annotation simulate build nodes outside any position space
            helper.exprFramePos.clear();
            helper.framePosStamping = false;
        }
        if ( totalVariables ) {
            for (auto & pm : library.modules ) {
                pm->globals.foreach([&](auto pvar){
                    if (!isUsed(pvar))
                        return;
                    auto & gvar = context.globalVariables[indexOf(pvar)];
                    if ( !folding && pvar->init ) {
                        if ( disableInit && !pvar->init->rtti_isConstant() ) {
                            error("[init] is disabled in the options or CodeOfPolicies",
                                "internal compiler error: [init] function made it all the way to simulate somehow", "",
                                    pvar->at, CompilationError::internal_global);
                        }
                        if ( pvar->init->rtti_isMakeLocal() ) {
                            if ( pvar->global_shared ) {
                                auto sl = context.code->makeNode<SimNode_GetSharedMnh>(pvar->init->at, gvar.offset, pvar->getMangledNameHash());
                                auto sr = simulateLetInit(context, pvar, false);
                                auto gvari = context.code->makeNode<SimNode_SetLocalRefAndEval>(pvar->init->at, sl, sr, uint32_t(sizeof(Prologue)));
                                auto cndb = context.code->makeNode<SimNode_GetArgument>(pvar->init->at, 1); // arg 1 of init script is "init_globals"
                                gvar.init = context.code->makeNode<SimNode_IfThen>(pvar->init->at, cndb, gvari);
                            } else {
                                auto sl = context.code->makeNode<SimNode_GetGlobalMnh>(pvar->init->at, gvar.offset, pvar->getMangledNameHash());
                                auto sr = simulateLetInit(context, pvar, false);
                                gvar.init = context.code->makeNode<SimNode_SetLocalRefAndEval>(pvar->init->at, sl, sr, uint32_t(sizeof(Prologue)));
                            }
                        } else {
                            gvar.init = simulateLetInit(context, pvar, false);
                        }
                    } else {
                        gvar.init = nullptr;
                    }
                });
            }
        }
        // if there is anything pinvoke or the option is set
        if ( !context.contextMutex && (anyPInvoke || policies.threadlock_context || options.getBoolOption("threadlock_context",false) || policies.debugger) ) {
            context.contextMutex = new recursive_mutex;
        }
        //
        context.globalInitStackSize = globalInitStackSize;
        context.simEnd();
        // if RTTI is enabled
        if (errors.size()) {
            isSimulating = false;
            return false;
        }
        context.failed = false;
#if DAS_FUSION
        if ( !folding && !owned ) {     // note: only run fusion when not folding
            // jit_emit_object must fuse exactly as the aot run that binds its object, or error[50101]
            DAS_ASSERTF(g_fusionContextFn, "fusion library not loaded, add call to NEED_FUSION macro.");
            bool fusion = options.getBoolOption("fusion", policies.fusion);
            if ( isCompilingMacros ) fusion = options.getBoolOption("fusion", false);
            else if ( policies.jit_enabled && !policies.jit_emit_object ) fusion = false;
            g_fusionContextFn(context, logs, fusion);
            if ( aot_hint ) context.relocateCode(true);
        }
#else
        if ( !folding && !owned ) {
            context.relocateCode(true);
        }
#endif
        if ( !folding && !owned && !isCompilingMacros && !aot_hint ) {
            context.relocateCode();
        }
        context.restart();
        // now call annotation simulate
        for ( auto pfun : linkedFunctions ) {
            auto index = indexOf(pfun);
            auto & gfun = context.functions[index];
            for ( const auto & an : pfun->annotations ) {
                auto fna = static_cast<FunctionAnnotation*>(an->annotation);
                if (!fna->simulate(&context, &gfun)) {
                    error("function " + pfun->describe() + " annotation " + fna->name + " simulation failed", "", "",
                        LineInfo(), CompilationError::runtime_function_annotation);
                }
            }
        }
        // verify code and string heaps
#if DAS_FUSION
        if ( !folding && !owned && !isCompilingMacros ) {
            // note: this only matters if code has significant jumping around
            // which is always introduced by fusion
            DAS_ASSERTF(context.code->depth()<=1, "code must come in one page");
        }
#endif
        DAS_ASSERTF(isCompilingMacros || context.constStringHeap->depth()<=1, "strings must come in one page");
        context.stringHeap->setIntern(options.getBoolOption("intern_strings", policies.intern_strings));
        context.stringHeap->setReclaimDisabled(options.getBoolOption("disable_temp_string_reclaim", policies.disable_temp_string_reclaim));
        // log all functions
        if ( options.getBoolOption("log_nodes",false) ) {
            bool displayHash = options.getBoolOption("log_nodes_aot_hash",false);
            for ( int i=0, is=context.totalVariables; i!=is; ++i ) {
                auto & pv = context.globalVariables[i];
                if ( pv.init ) {
                    logs << "// init " << pv.name << "\n";
                    printSimNode(logs, &context, pv.init, displayHash);
                    logs << "\n\n";
                }
            }
            for ( int i=0, is=context.totalFunctions; i!=is; ++i ) {
                if (SimFunction * fn = context.getFunction(i)) {
                    logs << "// " << fn->name << " " << fn->mangledName << "\n";
                    printSimFunction(logs, &context, linkedFunctions[i], fn->code, displayHash);
                    logs << "\n\n";
                }
            }
        }
        // now relocate before we run that init script
        if ( aot_hint ) {
            linkCppAot(context, getGlobalAotLibrary(), logs);
            context.relocateCode(true);
            context.relocateCode();
        }
        // build init functions
        vector<SimFunction *> allInitFunctions;
        for ( int fni=0; fni!=context.totalFunctions; fni++ ) {
            auto & fn = context.functions[fni];
            if ( fn.debugInfo->flags & FuncInfo::flag_init ) {
                allInitFunctions.push_back(&fn);
            }
        }
        das_stable_sort(allInitFunctions.data(), allInitFunctions.data() + allInitFunctions.size(), [](auto a, auto b) {
            int lateA = a->debugInfo->flags & FuncInfo::flag_late_init;
            int lateB = b->debugInfo->flags & FuncInfo::flag_late_init;
            return lateA < lateB;
        });
        if ( options.getBoolOption("log_init") ) {
            logs << "INIT FUNCTIONS:\n";
            for ( auto & inf : allInitFunctions ) {
                logs << "\t" << inf->mangledName << "\n";
            }
            logs << "\n";
        }
        // find first late init
        InitSort initSort;
        int firstLateInit = -1;
        for ( int i=0, is=int(allInitFunctions.size()); i!=is; ++i ) {
            auto initFn = allInitFunctions[i];
            if ( initFn->debugInfo->flags & FuncInfo::flag_late_init ) {
                if ( firstLateInit==-1 ) firstLateInit = i;
                auto pfn = fnByMnh[initFn->mangledNameHash];
                DAS_ASSERT(pfn);
                for ( auto & ann : pfn->annotations ) {
                    if ( ann->annotation->rtti_isFunctionAnnotation() ) {
                        auto fna = static_cast<FunctionAnnotation*>(ann->annotation);
                        if ( fna->name=="init" ) {
                            initSort.addNode(initFn->mangledNameHash, ann->arguments);
                            break;
                        }
                    }
                }
            }
        }
        if ( firstLateInit!=-1 ) {
            auto sorted = initSort.sort();
            for ( int i=0, is=(int)sorted.size(); i!=is; ++i ) {
                allInitFunctions[firstLateInit+i] = context.fnByMangledName(sorted[i]);
            }
        }
        context.totalInitFunctions = (uint32_t) allInitFunctions.size();
        if ( context.totalInitFunctions!=0 && allInitFunctions.data()!=nullptr ) {
            context.initFunctions = (SimFunction **) context.code->allocate(uint32_t(allInitFunctions.size()*sizeof(SimFunction *)));
            memcpy ( context.initFunctions, allInitFunctions.data(), allInitFunctions.size()*sizeof(SimFunction *) );
        } else {
            context.initFunctions = nullptr;
        }
        vector<SimFunction *> allShutdownFunctions;
        for ( int fni=0; fni!=context.totalFunctions; fni++ ) {
            auto & fn = context.functions[fni];
            if ( fn.debugInfo->flags & FuncInfo::flag_shutdown ) {
                allShutdownFunctions.push_back(&fn);
            }
        }
        das_stable_sort(allShutdownFunctions.data(), allShutdownFunctions.data() + allShutdownFunctions.size(), [](auto a, auto b) {
            int lateA = a->debugInfo->flags & FuncInfo::flag_late_shutdown;
            int lateB = b->debugInfo->flags & FuncInfo::flag_late_shutdown;
            return lateA < lateB;
        });
        context.totalShutdownFunctions = int(allShutdownFunctions.size());
        if ( context.totalShutdownFunctions!=0 ) {
            context.shutdownFunctions = (SimFunction **) context.code->allocate(uint32_t(allShutdownFunctions.size()*sizeof(SimFunction *)));
            memcpy ( context.shutdownFunctions, allShutdownFunctions.data(), allShutdownFunctions.size()*sizeof(SimFunction *) );
        } else {
            context.shutdownFunctions = nullptr;
        }
        // run init script and restart
        if ( !folding ) {
            auto time1 = ref_time_ticks();
            bool initScriptSuccess;
            if ( context.stack.size() && context.stack.size()>globalInitStackSize ) {
                initScriptSuccess = context.runWithCatch([&]() {
                    context.runInitScript();
                });
            } else if ( sharedStack && sharedStack->size()>globalInitStackSize ) {
                SharedStackGuard guard(context, *sharedStack);
                initScriptSuccess = context.runWithCatch([&]() {
                    context.runInitScript();
                });
            } else {
                auto ssz = max ( getContextStackSize(), 16384 ) + globalInitStackSize;
                StackAllocator init_stack(ssz);
                SharedStackGuard guard(context, init_stack);
                initScriptSuccess = context.runWithCatch([&]() {
                    context.runInitScript();
                });
            }
            if (!initScriptSuccess) {
                error("exception during init script", context.getException(), "",
                    context.exceptionAt, CompilationError::runtime_function);
                context.clearException();
            }
            if ( options.getBoolOption("log_total_compile_time",policies.log_total_compile_time) ) {
                auto dt = get_time_usec(time1) / 1000000.;
                logs << "init script took " << dt << "\n";
            }
        }
        context.restart();
        if (options.getBoolOption("log_mem",false) ) {
            context.logMemInfo(logs);
            logs << "shared        " << context.getSharedMemorySize() << "\n";
            logs << "unique        " << context.getUniqueMemorySize() << "\n";
        }

        context.thisHelper = &helper;   // note - we may need helper for the 'complete'
        bool anySimulateMacro = false;
        eachSimulateMacro([&]( Module * pm, SimulateMacro * sm ) {
            anySimulateMacro = true;
            return sm->preSimulate(this, &context) || macroFailed(pm, sm, "preSimulate");
        });
        for ( int i=0, is=context.totalFunctions; i!=is; ++i ) {
            Function *func = linkedFunctions[i];
            for (auto &ann : func->annotations) {
                if ( ann->annotation->rtti_isFunctionAnnotation() ) {
                    auto fann = static_cast<FunctionAnnotation*>(ann->annotation);
                    fann->complete(&context, func);
                }
            }
        }
        // the semantic hash feeds getFunctionAotHash - the jit's keys, the AOT generator and
        // linker - which only ever ask about a user program's functions; a macro context is
        // never asked, and a function it shares with the user program gets hashed by that
        // program's own simulate
        bool rtti = options.getBoolOption("rtti",policies.rtti);
        bool freeTables = !rtti && !policies.keep_symbol_tables && !folding && !isCompilingMacros && !is_in_aot() && !policies.jit_enabled;
        if ( !isCompilingMacros && (anySimulateMacro || !freeTables) ) {
            hashFunctions(context, linkedFunctions, owned);
        }
        for (auto pm : library.modules) {
            pm->structures.foreach([&](auto st){
                for ( auto & ann : st->annotations ) {
                    if ( ann->annotation->rtti_isStructureAnnotation() ) {
                        auto sann = static_cast<StructureAnnotation*>(ann->annotation);
                        sann->complete(&context, st);
                    }
                }
            });
        }
        eachSimulateMacro([&]( Module * pm, SimulateMacro * sm ) {
            return sm->simulate(this, &context) || macroFailed(pm, sm, "simulate");
        });
        context.thisHelper = nullptr;
        isSimulating = false;   // the simulate macros are the simulate's (is_compiling answers for them)
        // dispatch about new inited context
        context.announceCreation();
        if ( options.getBoolOption("log_debug_mem",false) ) {
            helper.logMemInfo(logs);
        }
        if ( !rtti ) {
            context.thisProgram = nullptr;
            // a host may keep the program, so free its tables after the main simulate; the folder and the macro
            // module simulate it mid-compile, AOT and JIT emitters read the tables later, hosts read usedVariables
            if ( freeTables ) {
                functionStates = {};
                for ( auto & it : variableStates ) it.second.index = -1;
            }
        }
        if ( options.getBoolOption("log_total_compile_time",policies.log_total_compile_time)
             || options.getBoolOption("log_module_compile_time",policies.log_module_compile_time) ) {
            auto dt = get_time_usec(time0) / 1000000.;
            logs << "simulate (including init script) took " << dt << ", ";
            if ( !thisModule->name.empty() ) logs << thisModule->name << " (" << thisModule->fileName << ")\n";
            else logs << thisModule->fileName << "\n";
        }
        dapiSimulateContext(context);
        return errors.size() == 0;
    }

    // Unused! Consider removing it.
    uint64_t Program::getInitSemanticHashWithDep( uint64_t initHash ) {
        vector<const Variable *> globs;
        globs.reserve(totalVariables);
        for (auto & pm : library.modules) {
            pm->globals.foreach([&](auto var){
                if (isUsed(var)) {
                    globs.push_back(var);
                }
            });
        }
        uint64_t res = getVariableListAotHash(this, globs, initHash);
        // add init functions to dependencies
        const uint64_t fnv_prime = 1099511628211ul;
        for (auto& pm : library.modules) {
            pm->functions.foreach([&](auto pfun){
                if (indexOf(pfun) < 0 || !isUsed(pfun) || !pfun->init)
                    return;
                res = (res ^ getFunctionAotHash(this, pfun)) * fnv_prime;
            });
        }
        initSemanticHashWithDep = res; // pass it to the standalone context registration
        return initSemanticHashWithDep;
    }

    // src/ast/ARCHITECTURE.md#program-scoped-symbol-state
    void Program::hashFunctions ( Context & context, const vector<Function *> & byIndex, bool owned ) {
        for ( auto & it : functionStates ) it.second.aotHash = 0;
        for ( size_t index=0, is=byIndex.size(); index!=is; ++index ) {
            setHash(byIndex[index], owned ? 0 : getFunctionHash(byIndex[index], context.functions[index].code, &context));
        }
    }

    struct AstConstantWalk : Visitor {
        vector<ExprQuote *> quotes;
        vector<ExprTypeInfo *> typeDecls;
        virtual void preVisit ( ExprQuote * expr ) override {
            Visitor::preVisit(expr);
            quotes.push_back(expr);
        }
        virtual void preVisit ( ExprTypeInfo * expr ) override {
            Visitor::preVisit(expr);
            if ( expr->trait=="ast_typedecl" && expr->typeexpr ) typeDecls.push_back(expr);
        }
    };

    template <typename TT>
    static void forEachQuoteKey ( Function * fun, const vector<ExprQuote *> & quotes, TT && cb ) {
        uint64_t mnh = fun->getMangledNameHash();
        for ( size_t i=0, is=quotes.size(); i!=is; ++i ) {
            const auto & at = quotes[i]->at;
            uint64_t ordinal = 0;
            for ( size_t j=0; j!=i; ++j ) {
                const auto & bt = quotes[j]->at;
                if ( bt.line==at.line && bt.column==at.column && bt.last_line==at.last_line && bt.last_column==at.last_column ) ordinal++;
            }
            uint64_t key = mnh;
            for ( uint64_t v : { uint64_t(at.line), uint64_t(at.column), uint64_t(at.last_line), uint64_t(at.last_column), ordinal } ) {
                key = (key ^ v) * 0x100000001b3ull;
            }
            cb(quotes[i], key);
        }
    }

    uint64_t getQuoteKey ( Function * fun, const Expression * quote ) {
        AstConstantWalk walk;
        fun->visit(walk);
        uint64_t res = 0;
        forEachQuoteKey(fun, walk.quotes, [&]( ExprQuote * q, uint64_t key ) {
            if ( q==quote ) res = key;
        });
        return res;
    }

    bool functionHasAstConstants ( Function * fun ) {
        AstConstantWalk walk;
        fun->visit(walk);
        return !walk.quotes.empty() || !walk.typeDecls.empty();
    }

    void linkAstConstants ( Context & context, Function * fun ) {
        AstConstantWalk walk;
        fun->visit(walk);
        if ( walk.quotes.empty() && walk.typeDecls.empty() ) return;
        if ( !context.astConstants ) context.astConstants = make_shared<das_hash_map<uint64_t,void *>>();
        auto & table = *context.astConstants;
        forEachQuoteKey(fun, walk.quotes, [&]( ExprQuote * q, uint64_t key ) {
            table[key] = q->arguments[0];
        });
        for ( auto ti : walk.typeDecls ) {
            auto tName = ti->typeexpr->getMangledName();
            table[hash_blockz64((uint8_t *)tName.c_str())] = ti->typeexpr;
        }
    }

    static void linkAotCode ( SimFunction & fn, SimNode * code ) {
        fn.code = code;
        if ( code->rtti_node_isJit() ) {
            fn.jit = true;
            fn.jitFunction = get_jit_function(code);
        } else {
            fn.aot = true;
            fn.aotFunction = ((SimNode_CallBase *) code)->aotFunction;
        }
    }

    bool Program::linkPrebuilt ( Context & context, Function * fn, SimFunction & gfun ) {
        if ( !isCompilingMacros || folding || !fn->module->fromBinary ) return false;
        auto & lib = getGlobalAotLibrary();
        auto it = fn->noAot ? lib.byName.end() : lib.byName.find(gfun.mangledNameHash);
        if ( it == lib.byName.end() ) {
            LOG(LogLevel::warning) << "'" << gfun.mangledName << "' is served from the binary, but has no prebuilt code; it interprets\n";
            return false;
        }
        linkAotCode(gfun, it->second(context));
        linkAstConstants(context, fn);
        return true;
    }

    void Program::linkCppAot ( Context & context, AotLibrary & aotLib, TextWriter & logs ) {
        bool logIt = options.getBoolOption("log_aot",false);
        bool isLlvmAot = !aotLib.empty() && aotLib.begin()->second.is_jit;
        // make list of functions
        vector<Function *> fnn; fnn.reserve(totalFunctions);
        for (auto & pm : library.modules) {
            pm->functions.foreach([&](auto pfun){
                if (indexOf(pfun) < 0 || !isUsed(pfun) || pfun->isTemplate)
                    return;
                fnn.push_back(pfun);
            });
        }
        hashFunctions(context, fnn, false);
        vector<pair<int,uint64_t>> misses;
        vector<pair<int,const char *>> declined;
        das_hash_map<Module *,int> linkedPerModule;
        for ( int fni=0, fnis=context.totalFunctions; fni!=fnis; ++fni ) {
            if ( !fnn[fni]->noAot && !(isLlvmAot && fnn[fni]->requestNoJit) ) {
                SimFunction & fn = context.functions[fni];
                uint64_t semHash = getFunctionAotHash(this, fnn[fni]);
                auto it = aotLib.find(semHash);
                if ( it != aotLib.end() && it->second.declineReason ) {
                    if ( logIt ) logs << "DECLINED " << fn.mangledName << " AOT=0x" << HEX << semHash << DEC << ": " << it->second.declineReason << "\n";
                    declined.emplace_back(fni, it->second.declineReason);
                } else if ( it != aotLib.end() ) {
                    linkAotCode(fn, (it->second)(context));
                    linkedPerModule[fnn[fni]->module] += 1;
                    if ( policies.aot_macros ) linkAstConstants(context, fnn[fni]);
                    if ( logIt ) logs << fn.mangledName << " AOT=0x" << HEX << semHash << DEC << "\n";
                } else {
                    if ( logIt ) logs << "NOT FOUND " << fn.mangledName << " AOT=0x" << HEX << semHash << DEC << "\n";
                    misses.emplace_back(fni, semHash);
                }
            }
        }
        for ( auto & miss : misses ) {
            int fni = miss.first;
            SimFunction & fn = context.functions[fni];
            auto fnModule = fnn[fni]->module;
            TextWriter tp;
            tp << "semantic hash is " << HEX << miss.second << DEC << "\n";
            if ( linkedPerModule.find(fnModule) == linkedPerModule.end() ) {
                tp << "no AOT stub links for any function of module '" << fnModule->name << "': its file is not in the AOT build, or its artifact predates every function in it\n";
                tp << "list it in tests/aot/CMakeLists.txt (a tests/daslib file goes in AOT_DASLIB_FILES, one file per line; other test folders glob)\n";
                tp << "options no_aot is only for a file a required module keeps out of AOT, and a file cannot be both listed and no_aot\n";
            } else {
                tp << "other functions of module '" << fnModule->name << "' link, so its AOT artifact (C++ or LLVM object) is stale for this one\n";
                tp << "regenerate the artifact and rebuild (skills/internal/aot_hash_desync_debugging.md)\n";
            }
            tp << "// " << getAotHashComment(this, fnn[fni]) << "\n";
            printSimFunction(tp, &context, fnn[fni], fn.code, true);
            linkError(string(fn.mangledName), tp.str() );
        }
        for ( auto & [fni, reason] : declined ) {
            SimFunction & fn = context.functions[fni];
            TextWriter tp;
            tp << "LLVM AOT declined this function (it interprets unless fail_on_no_aot is set): " << reason << "\n";
            linkError(string(fn.mangledName), tp.str() );
        }
    }
}
