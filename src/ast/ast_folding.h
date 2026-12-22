#pragma once

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_visitor.h"

namespace das {
    class PassVisitor : public Visitor {
    public:
        explicit PassVisitor(int32_t round) : round(round) {}
        using Visitor::preVisit;
        using Visitor::visit;
        virtual void preVisitProgram ( Program * prog ) override;
        virtual void visitProgram ( Program * prog ) override;
        virtual void reportFolding();
        virtual void preVisit ( Function * f ) override;
        virtual FunctionPtr visit ( Function * f ) override;
        virtual bool canVisitFunction ( Function * f ) override {
            // The optimization round checks whether the function
            // was changed (marked as dirty) during the current or previous
            // optimization run.
            // The round counter starts with 1 and the func's counter
            // starts with 0.
            return !f->isTemplate && funcIsDirty(f);
        }
        bool funcIsDirty( Function * f ) const {
            return f->optimizationRound >= (round - 1);
        }
        __forceinline bool didAnything() const { return anyFolding; }
    protected:
        bool        anyFolding = false;
        int         round = 0;
        Program *   program = nullptr;
        Function *  func = nullptr;
    };

    // a call the folder may evaluate in place: no side effects, native, and its result is a
    // value a constant can hold
    bool isConstExprFunc ( Function * fun );

    class FoldingVisitor : public PassVisitor {
    public:
        FoldingVisitor(const ProgramPtr & prog, int32_t round = 0)
            : PassVisitor(round), ctx(prog->getContextStackSize()), helper(ctx.debugInfo) {
            ctx.thisProgram = prog.get();
            ctx.thisHelper = &helper;
            ctx.heap = make_unique<LinearHeapAllocator>();
            ctx.stringHeap = make_unique<LinearStringAllocator>();
            ctx.category = Bitfield(uint32_t(ContextCategory::folding_context));
        }
    protected:
        Context         ctx;
        DebugInfoHelper helper;
        das_set<Variable *> constExprFolding;            // globals whose init is mid-fold, which is what breaks a cycle of consts defined off each other
        das_map<Variable *, ExpressionPtr> constExprFolded;  // what each global folded to, so a const read N times is folded once rather than N times over its whole init
        bool            foldPending = false;
        bool            demandFoldConstInit = false;    // evaluate an initializer the policy left unfolded, where a constant is demanded of it
        bool            recordConstAccess = true;       // a recorded fold silences the unused-variable and dead-store lints on that global, so asking what a const is worth must not record one
    protected:
        vec4f DAS_EVAL_ABI eval ( Expression * expr, bool & failed );
        ExpressionPtr evalAndFold ( Expression * expr );
        ExpressionPtr evalAndFoldString ( Expression * expr );
        ExpressionPtr evalAndFoldStringBuilder ( ExprStringBuilder * expr );
        ExpressionPtr cloneWithType ( ExpressionPtr expr );
        ExpressionPtr getConstExpr ( Expression * expr );
        ExpressionPtr foldConstInit ( Expression * expr );
        ExpressionPtr selfContainedCopy ( Expression * expr, int & budget, vector<Variable *> & readVariables );
        ExpressionPtr foldOverWide ( Expression * expr );
        bool isSameFoldValue ( const TypeDeclPtr & t, vec4f a, vec4f b ) const {
            return memcmp(&a,&b,t->getSizeOf()) == 0;
        }
    };
}
