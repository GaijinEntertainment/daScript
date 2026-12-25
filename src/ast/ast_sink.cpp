#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_visitor.h"
#include "ast_folding.h"
#include "daScript/ast/ast_expressions.h"

#include "ast_effects.h"
#include "ast_generate_typed.h"
#include "ast_sink.h"

namespace das {

    // src/ast/ARCHITECTURE_EFFECTS.md#sink-pure-let

    namespace {

        ExprIfThenElse * sinkTargetIf ( Expression * e ) {
            if ( !e || !e->rtti_isIfThenElse() ) return nullptr;
            auto ite = static_cast<ExprIfThenElse *>(e);
            return !ite->isStatic && droppable(ite->cond) ? ite : nullptr;
        }

        bool sinkableLet ( Expression * stmt ) {
            if ( !stmt->rtti_isLet() ) return false;
            auto let = static_cast<ExprLet *>(stmt);
            if ( let->variables.size()!=1 ) return false;
            auto v = let->variables[0];
            if ( !v->init || !v->type || v->type->ref ) return false;
            if ( v->inScope || v->pod_delete ) return false;
            if ( v->init_via_move && (v->init->type==nullptr || v->init->type->isRef()) ) return false;
            return droppable(v->init);
        }

        struct ForwardCandidate {
            size_t          level = 0;
            Expression *    statement = nullptr;
            Expression *    parent = nullptr;
        };

        struct PathStep {
            Expression *    expr = nullptr;
            int             impure = -1;
            size_t          pureFrom = 0;
        };

        template <typename TT>
        bool forEachOperand ( Expression * e, TT && fn ) {
            auto all = [&]( vector<ExpressionPtr> & slots ) {
                for ( auto & slot : slots ) fn(slot);
                return true;
            };
            if ( e->rtti_isNullCoalescing() || e->rtti_isSafeAt() ) return false;
            if ( e->rtti_isR2V() ) { fn(static_cast<ExprRef2Value *>(e)->subexpr); return true; }
            if ( e->rtti_isCast() ) { fn(static_cast<ExprCast *>(e)->subexpr); return true; }
            if ( e->rtti_isPtr2Ref() ) { fn(static_cast<ExprPtr2Ref *>(e)->subexpr); return true; }
            if ( e->rtti_isReturn() ) { fn(static_cast<ExprReturn *>(e)->subexpr); return true; }
            if ( e->rtti_isOp1() ) { fn(static_cast<ExprOp1 *>(e)->subexpr); return true; }
            if ( e->rtti_isField() ) { fn(static_cast<ExprField *>(e)->value); return true; }
            if ( e->rtti_isIfThenElse() ) { fn(static_cast<ExprIfThenElse *>(e)->cond); return true; }
            if ( e->rtti_isOp2() ) {
                auto op = static_cast<ExprOp2 *>(e);
                if ( op->op=="&&" || op->op=="||" ) return false;
                fn(op->left);
                fn(op->right);
                return true;
            }
            if ( e->rtti_isAt() ) {
                auto at = static_cast<ExprAt *>(e);
                fn(at->subexpr);
                fn(at->index);
                return true;
            }
            if ( e->rtti_isLet() ) {
                auto let = static_cast<ExprLet *>(e);
                if ( let->variables.size()!=1 ) return false;
                fn(let->variables[0]->init);
                return true;
            }
            if ( e->rtti_isCall() ) return all(static_cast<ExprCall *>(e)->arguments);
            if ( e->rtti_isStringBuilder() ) return all(static_cast<ExprStringBuilder *>(e)->elements);
            if ( e->rtti_isFor() ) return all(static_cast<ExprFor *>(e)->sources);
            return false;
        }

        // src/ast/ARCHITECTURE_EFFECTS.md#forward-read-once-let
        bool evaluatesAfterPureSiblings ( const PathStep & parent, Expression * child ) {
            if ( parent.impure<0 || parent.impure-int(!droppable(child))!=0 ) return false;
            auto p = parent.expr;
            if ( p->rtti_isCall() || p->rtti_isStringBuilder() || p->rtti_isFor() ) return !child->rtti_isBlock();
            bool operand = false;
            forEachOperand(p, [&]( ExpressionPtr & slot ) { operand = operand || slot==child; });
            return operand;
        }

        bool replaceChild ( Expression * parent, Variable * what, const ExpressionPtr & with ) {
            bool replaced = false;
            forEachOperand(parent, [&]( ExpressionPtr & slot ) {
                if ( replaced || !slot || !slot->rtti_isVar() || static_cast<ExprVar *>(slot)->variable!=what ) return;
                slot = with;
                replaced = true;
            });
            return replaced;
        }

        // src/ast/ARCHITECTURE_EFFECTS.md#forward-read-once-let
        bool forwardableLet ( Expression * stmt ) {
            if ( !sinkableLet(stmt) ) return false;
            auto v = static_cast<ExprLet *>(stmt)->variables[0];
            if ( v->init_via_move || v->init_via_clone || !v->init->type || v->init->type->ref ) return false;
            return v->type->isSameType(*v->init->type, RefMatters::no, ConstMatters::no, TemporaryMatters::no);
        }

        class SinkPureLets : public PassVisitor {
        public:
            using PassVisitor::PassVisitor;
            using PassVisitor::visit;
            using PassVisitor::preVisit;
            TextWriter * logs = nullptr;
            bool forwardEnabled = true;
        protected:
            das_hash_map<Variable *, vector<ExprBlock *>> readBlocks;
            vector<ExprBlock *> blocks;
            das_hash_map<Variable *, ForwardCandidate> forwards;
            das_hash_map<ExprBlock *, vector<ExpressionPtr>> sunk;
            vector<PathStep> path;
            bool forwarding = false;
            virtual void preVisitExpression ( Expression * expr ) override {
                PassVisitor::preVisitExpression(expr);
                size_t level = path.size();
                size_t pureFrom = level;
                if ( forwarding && level && evaluatesAfterPureSiblings(path.back(), expr) ) pureFrom = path.back().pureFrom;
                int impure = 0;
                bool straight = forwarding && forEachOperand(expr, [&]( ExpressionPtr & slot ) { impure += int(slot && !droppable(slot)); });
                path.push_back({expr, straight ? impure : -1, pureFrom});
            }
            virtual ExpressionPtr visitExpression ( Expression * expr ) override {
                path.pop_back();
                return PassVisitor::visitExpression(expr);
            }
            virtual bool canVisitStructure ( Structure * ) override { return false; }
            virtual bool canVisitStructureFieldInit ( Structure * ) override { return false; }
            virtual bool canVisitArgumentInit ( Function *, const VariablePtr &, Expression * ) override { return false; }
            virtual bool canVisitQuoteSubexpression ( ExprQuote * ) override { return false; }
            virtual bool canVisitGlobalVariable ( Variable * ) override { return false; }
            virtual bool canVisitEnumeration ( Enumeration * ) override { return false; }
            virtual void preVisit ( Function * fun ) override {
                PassVisitor::preVisit(fun);
                readBlocks.clear();
                blocks.clear();
                forwards.clear();
                path.clear();
                forwarding = forwardEnabled && !hasMacroOwnedShape(fun);
            }
            static Variable * sinkVar ( Expression * stmt ) {
                return sinkableLet(stmt) ? static_cast<ExprLet *>(stmt)->variables[0] : nullptr;
            }
            virtual void preVisit ( ExprBlock * block ) override {
                PassVisitor::preVisit(block);
                blocks.push_back(block);
                for ( size_t i=0; forwarding && i+1<block->list.size(); ++i ) {
                    if ( !forwardableLet(block->list[i]) ) continue;
                    forwards[static_cast<ExprLet *>(block->list[i])->variables[0]].level = path.size();
                }
                ExprIfThenElse * ite = nullptr;
                for ( size_t i=block->list.size(); i-->0; ) {
                    auto stmt = block->list[i];
                    if ( auto target = sinkTargetIf(stmt) ) {
                        ite = target;
                    } else if ( ite && sinkVar(stmt) ) {
                        readBlocks.emplace(sinkVar(stmt), vector<ExprBlock *>());
                    } else {
                        ite = nullptr;
                    }
                }
            }
            virtual void preVisit ( ExprVar * expr ) override {
                PassVisitor::preVisit(expr);
                auto fwd = forwards.find(expr->variable);
                if ( fwd!=forwards.end() ) {
                    auto & f = fwd->second;
                    bool forwardable = !f.statement && expr->r2v && !expr->write && path.back().pureFrom<=f.level;
                    f.statement = path[f.level].expr;
                    f.parent = forwardable && path.size()>=2 ? path[path.size()-2].expr : nullptr;
                }
                auto it = readBlocks.find(expr->variable);
                if ( it==readBlocks.end() ) return;
                auto & chain = it->second;
                if ( chain.empty() ) {
                    chain = blocks;
                    return;
                }
                size_t n = das::min(chain.size(), blocks.size());
                while ( n>0 && chain[n-1]!=blocks[n-1] ) n --;
                chain.resize(n);
            }
            ExprBlock * sinkArm ( Expression * stmt, ExprIfThenElse * ite ) {
                auto it = readBlocks.find(sinkVar(stmt));
                if ( it==readBlocks.end() ) return nullptr;
                auto & chain = it->second;
                size_t n = blocks.size();
                for ( auto gate = ite; gate && n<chain.size(); n ++ ) {
                    auto blk = chain[n];
                    if ( blk!=gate->if_true && blk!=gate->if_false ) break;
                    size_t head = 0;
                    while ( head<blk->list.size() && sinkVar(blk->list[head]) ) head ++;
                    gate = head<blk->list.size() ? sinkTargetIf(blk->list[head]) : nullptr;
                }
                return n>blocks.size() ? chain[n-1] : nullptr;
            }
            // src/ast/ARCHITECTURE_EFFECTS.md#forward-read-once-let
            bool forwardLet ( Expression * stmt, Expression * next ) {
                auto var = sinkVar(stmt);
                auto it = var ? forwards.find(var) : forwards.end();
                if ( it==forwards.end() ) return false;
                auto & f = it->second;
                if ( !f.parent || f.statement!=next ) return false;
                if ( !replaceChild(f.parent, var, var->init) ) return false;
                if ( logs ) *logs << "FORWARD " << var->name << " at " << stmt->at.describe() << "\n";
                return true;
            }
            virtual ExpressionPtr visit ( ExprBlock * block ) override {
                auto & list = block->list;
                ExprIfThenElse * ite = nullptr;
                for ( size_t i=list.size(); i-->0; ) {
                    if ( auto target = sinkTargetIf(list[i]) ) {
                        ite = target;
                    } else if ( !list[i]->rtti_isLet() ) {
                        ite = nullptr;
                    } else if ( auto arm = ite ? sinkArm(list[i], ite) : nullptr ) {
                        sunk[arm].push_back(list[i]);
                        list[i] = nullptr;
                        reportFolding();
                    }
                }
                for ( auto & moved : sunk ) {
                    auto & head = moved.first->list;
                    head.insert(head.begin(), moved.second.size(), nullptr);
                    for ( size_t k=0; k<moved.second.size(); ++k ) head[k] = moved.second[moved.second.size()-1-k];
                }
                sunk.clear();
                size_t next = list.size();
                for ( size_t i=list.size(); i-->0; ) {
                    if ( !list[i] ) continue;
                    if ( next<list.size() && forwardLet(list[i], list[next]) ) {
                        list[i] = nullptr;
                        reportFolding();
                    } else {
                        next = i;
                    }
                }
                size_t kept = 0;
                for ( auto stmt : list ) {
                    if ( stmt ) list[kept++] = stmt;
                }
                list.resize(kept);
                blocks.pop_back();
                return PassVisitor::visit(block);
            }
        };
    }

    bool optimizationSink ( Program * program, int32_t round ) {
        if ( program->options.getBoolOption("disable_sink", program->policies.disable_sink) ) return false;
        SinkPureLets pass(round);
        pass.forwardEnabled = !program->options.getBoolOption("disable_forward", program->policies.disable_forward);
        if ( program->options.getBoolOption("log_optimization", program->policies.log_optimization) ) pass.logs = program->compileLog;
        program->visit(pass);
        return pass.didAnything();
    }
}
