#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_visitor.h"
#include "daScript/ast/ast_expressions.h"

#include "ast_effects.h"
#include "ast_generate_typed.h"
#include "ast_sink.h"

namespace das {

    // src/ast/ARCHITECTURE_EFFECTS.md#sink-pure-let

    namespace {

        struct SinkCandidate {
            ExprIfThenElse *    ite = nullptr;
            size_t              depth = 0;
            size_t              level = 0;
            bool                read = false;
            vector<ExprBlock *> common;
            vector<Variable *>  readers;
        };

        void narrowTo ( SinkCandidate & c, const vector<ExprBlock *> & chain, size_t from ) {
            if ( !c.read ) {
                c.common.assign(chain.begin() + from, chain.end());
                c.read = true;
            } else {
                c.common.erase(mismatch(c.common.begin(), c.common.end(), chain.begin() + from, chain.end()).first, c.common.end());
            }
        }

        bool sinkTargetIf ( Expression * e ) {
            if ( !e || !e->rtti_isIfThenElse() ) return false;
            auto ite = static_cast<ExprIfThenElse *>(e);
            return !ite->isStatic && droppable(ite->cond);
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

        ExprBlock * armBlock ( Expression * e ) {
            return ( e && e->rtti_isBlock() ) ? static_cast<ExprBlock *>(e) : nullptr;
        }

        struct ForwardCandidate {
            size_t          level = 0;
            Expression *    statement = nullptr;
            ExprVar *       read = nullptr;
            Expression *    parent = nullptr;
            Expression *    movedTo = nullptr;
            int             total = 0;
            bool            forwardable = false;
        };

        struct PathStep {
            Expression *    expr = nullptr;
            int             impure = 0;
            size_t          pureFrom = 0;
        };

        int impureCount ( const vector<ExpressionPtr> & operands ) {
            int count = 0;
            for ( auto & operand : operands ) {
                if ( !droppable(operand) ) count ++;
            }
            return count;
        }

        int impureOperands ( Expression * parent ) {
            if ( parent->rtti_isOp2() ) {
                auto op = static_cast<ExprOp2 *>(parent);
                return int(!droppable(op->left)) + int(!droppable(op->right));
            }
            if ( parent->rtti_isAt() ) {
                auto at = static_cast<ExprAt *>(parent);
                return int(!droppable(at->subexpr)) + int(!droppable(at->index));
            }
            if ( parent->rtti_isCall() ) return impureCount(static_cast<ExprCall *>(parent)->arguments);
            if ( parent->rtti_isStringBuilder() ) return impureCount(static_cast<ExprStringBuilder *>(parent)->elements);
            if ( parent->rtti_isFor() ) return impureCount(static_cast<ExprFor *>(parent)->sources);
            return 0;
        }

        // src/ast/ARCHITECTURE_EFFECTS.md#forward-read-once-let
        bool evaluatesAfterPureSiblings ( Expression * parent, Expression * child, int impure ) {
            bool othersPure = impure - int(!droppable(child)) == 0;
            if ( parent->rtti_isNullCoalescing() || parent->rtti_isSafeAt() ) return false;
            if ( parent->rtti_isR2V() ) return static_cast<ExprRef2Value *>(parent)->subexpr==child;
            if ( parent->rtti_isCast() ) return static_cast<ExprCast *>(parent)->subexpr==child;
            if ( parent->rtti_isPtr2Ref() ) return static_cast<ExprPtr2Ref *>(parent)->subexpr==child;
            if ( parent->rtti_isReturn() ) return static_cast<ExprReturn *>(parent)->subexpr==child;
            if ( parent->rtti_isOp1() ) return static_cast<ExprOp1 *>(parent)->subexpr==child;
            if ( parent->rtti_isField() ) return static_cast<ExprField *>(parent)->value==child;
            if ( parent->rtti_isOp2() ) {
                auto op = static_cast<ExprOp2 *>(parent);
                if ( op->op=="&&" || op->op=="||" ) return false;
                return othersPure && (op->left==child || op->right==child);
            }
            if ( parent->rtti_isAt() ) {
                auto at = static_cast<ExprAt *>(parent);
                return othersPure && (at->subexpr==child || at->index==child);
            }
            if ( parent->rtti_isCall() || parent->rtti_isStringBuilder() ) return othersPure;
            if ( parent->rtti_isFor() ) return othersPure && static_cast<ExprFor *>(parent)->body!=child;
            if ( parent->rtti_isLet() ) {
                auto let = static_cast<ExprLet *>(parent);
                return let->variables.size()==1 && let->variables[0]->init==child;
            }
            if ( parent->rtti_isIfThenElse() ) return static_cast<ExprIfThenElse *>(parent)->cond==child;
            return false;
        }

        bool replaceChild ( Expression * parent, Expression * what, const ExpressionPtr & with ) {
            auto swap = [&]( ExpressionPtr & slot ) { if ( slot!=what ) return false; slot = with; return true; };
            auto swapAny = [&]( vector<ExpressionPtr> & slots ) {
                for ( auto & slot : slots ) if ( swap(slot) ) return true;
                return false;
            };
            if ( parent->rtti_isR2V() ) return swap(static_cast<ExprRef2Value *>(parent)->subexpr);
            if ( parent->rtti_isCast() ) return swap(static_cast<ExprCast *>(parent)->subexpr);
            if ( parent->rtti_isPtr2Ref() ) return swap(static_cast<ExprPtr2Ref *>(parent)->subexpr);
            if ( parent->rtti_isReturn() ) return swap(static_cast<ExprReturn *>(parent)->subexpr);
            if ( parent->rtti_isOp1() ) return swap(static_cast<ExprOp1 *>(parent)->subexpr);
            if ( parent->rtti_isField() ) return swap(static_cast<ExprField *>(parent)->value);
            if ( parent->rtti_isOp2() ) {
                auto op = static_cast<ExprOp2 *>(parent);
                return swap(op->left) || swap(op->right);
            }
            if ( parent->rtti_isAt() ) {
                auto at = static_cast<ExprAt *>(parent);
                return swap(at->subexpr) || swap(at->index);
            }
            if ( parent->rtti_isCall() ) return swapAny(static_cast<ExprCall *>(parent)->arguments);
            if ( parent->rtti_isStringBuilder() ) return swapAny(static_cast<ExprStringBuilder *>(parent)->elements);
            if ( parent->rtti_isFor() ) return swapAny(static_cast<ExprFor *>(parent)->sources);
            if ( parent->rtti_isLet() ) {
                auto let = static_cast<ExprLet *>(parent);
                return let->variables.size()==1 && swap(let->variables[0]->init);
            }
            if ( parent->rtti_isIfThenElse() ) return swap(static_cast<ExprIfThenElse *>(parent)->cond);
            return false;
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
            das_hash_map<Variable *, SinkCandidate> candidates;
            vector<ExprBlock *> blocks;
            das_hash_map<ExprBlock *, size_t> sunkInto;
            das_hash_map<Variable *, ForwardCandidate> forwards;
            vector<PathStep> path;
            bool forwarding = false;
            virtual void preVisitExpression ( Expression * expr ) override {
                PassVisitor::preVisitExpression(expr);
                size_t level = path.size();
                size_t pureFrom = level;
                if ( forwarding && level && evaluatesAfterPureSiblings(path.back().expr, expr, path.back().impure) ) pureFrom = path.back().pureFrom;
                path.push_back({expr, forwarding ? impureOperands(expr) : 0, pureFrom});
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
                candidates.clear();
                blocks.clear();
                sunkInto.clear();
                forwards.clear();
                path.clear();
                forwarding = forwardEnabled && !hasMacroOwnedShape(fun);
            }
            static Variable * letVar ( Expression * stmt ) {
                if ( !stmt->rtti_isLet() ) return nullptr;
                auto let = static_cast<ExprLet *>(stmt);
                return let->variables.size()==1 ? let->variables[0] : nullptr;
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
                    if ( sinkTargetIf(stmt) ) {
                        ite = static_cast<ExprIfThenElse *>(stmt);
                    } else if ( ite && sinkVar(stmt) ) {
                        auto & c = candidates[sinkVar(stmt)];
                        c.ite = ite;
                        c.depth = blocks.size();
                        c.level = path.size();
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
                    f.total ++;
                    f.read = expr;
                    f.statement = path[f.level].expr;
                    f.parent = path.size()>=2 ? path[path.size()-2].expr : nullptr;
                    f.forwardable = expr->r2v && !expr->write && path.back().pureFrom<=f.level;
                }
                auto it = candidates.find(expr->variable);
                if ( it==candidates.end() ) return;
                auto & c = it->second;
                auto reader = letVar(path[c.level].expr);
                auto rc = reader && reader!=expr->variable ? candidates.find(reader) : candidates.end();
                if ( rc!=candidates.end() && rc->second.ite==c.ite ) {
                    c.readers.push_back(reader);
                } else {
                    narrowTo(c, blocks, das::min(c.depth, blocks.size()));
                }
            }
            ExprBlock * targetArm ( SinkCandidate & c ) {
                for ( auto reader : c.readers ) {
                    narrowTo(c, candidates.find(reader)->second.common, 0);
                }
                size_t n = 0;
                for ( auto gate = c.ite; gate && n<c.common.size(); ) {
                    auto blk = c.common[n];
                    if ( blk!=armBlock(gate->if_true) && blk!=armBlock(gate->if_false) ) break;
                    n ++;
                    auto sunk = sunkInto.find(blk);
                    size_t head = sunk!=sunkInto.end() ? sunk->second : 0;
                    gate = head<blk->list.size() && sinkTargetIf(blk->list[head]) ? static_cast<ExprIfThenElse *>(blk->list[head]) : nullptr;
                }
                c.common.resize(n);
                return n ? c.common.back() : nullptr;
            }
            bool sinkLet ( ExprBlock * block, size_t i, ExprIfThenElse * ite ) {
                auto it = candidates.find(sinkVar(block->list[i]));
                if ( it==candidates.end() || it->second.ite!=ite ) return false;
                auto arm = targetArm(it->second);
                if ( !arm ) return false;
                arm->list.insert(arm->list.begin(), block->list[i]);
                sunkInto[arm] ++;
                block->list.erase(block->list.begin() + i);
                return true;
            }
            Expression * movedTo ( Expression * stmt ) const {
                auto var = letVar(stmt);
                auto it = var ? forwards.find(var) : forwards.end();
                return it!=forwards.end() ? it->second.movedTo : nullptr;
            }
            // src/ast/ARCHITECTURE_EFFECTS.md#forward-read-once-let
            bool forwardLet ( ExprBlock * block, size_t i ) {
                auto & list = block->list;
                if ( i+1>=list.size() ) return false;
                auto var = letVar(list[i]);
                auto it = var ? forwards.find(var) : forwards.end();
                if ( it==forwards.end() ) return false;
                auto & f = it->second;
                if ( f.total!=1 || !f.forwardable || !f.parent ) return false;
                auto stmt = f.statement;
                while ( auto next = movedTo(stmt) ) stmt = next;
                if ( stmt!=list[i+1] ) return false;
                if ( !replaceChild(f.parent, f.read, var->init) ) return false;
                auto init = var->init;
                auto read = init->rtti_isVar() ? forwards.find(static_cast<ExprVar *>(init)->variable) : forwards.end();
                if ( read!=forwards.end() && read->second.parent==list[i] ) read->second.parent = f.parent;
                f.movedTo = list[i+1];
                if ( logs ) *logs << "FORWARD " << var->name << " at " << list[i]->at.describe() << "\n";
                list.erase(list.begin() + i);
                return true;
            }
            virtual ExpressionPtr visit ( ExprBlock * block ) override {
                auto & list = block->list;
                ExprIfThenElse * ite = nullptr;
                for ( size_t i=list.size(); i-->0; ) {
                    if ( sinkTargetIf(list[i]) ) ite = static_cast<ExprIfThenElse *>(list[i]);
                    else if ( !list[i]->rtti_isLet() ) ite = nullptr;
                    else if ( ite && sinkLet(block, i, ite) ) reportFolding();
                }
                for ( size_t i=list.size(); i-->0; ) {
                    if ( forwardLet(block, i) ) reportFolding();
                }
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
