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
            Expression *    movedTo = nullptr;
            int             total = 0;
            bool            forwardable = false;
        };

        bool siblingsArePure ( const vector<ExpressionPtr> & operands, Expression * child ) {
            bool found = false;
            for ( auto & operand : operands ) {
                if ( operand==child ) found = true;
                else if ( !droppable(operand) ) return false;
            }
            return found;
        }

        // src/ast/ARCHITECTURE_EFFECTS.md#forward-read-once-let
        bool evaluatesAfterPureSiblings ( Expression * parent, Expression * child ) {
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
                return siblingsArePure({op->left, op->right}, child);
            }
            if ( parent->rtti_isAt() ) {
                auto at = static_cast<ExprAt *>(parent);
                return siblingsArePure({at->subexpr, at->index}, child);
            }
            if ( parent->rtti_isCall() ) return siblingsArePure(static_cast<ExprCall *>(parent)->arguments, child);
            if ( parent->rtti_isStringBuilder() ) {
                return siblingsArePure(static_cast<ExprStringBuilder *>(parent)->elements, child);
            }
            if ( parent->rtti_isFor() ) return siblingsArePure(static_cast<ExprFor *>(parent)->sources, child);
            if ( parent->rtti_isLet() ) {
                auto let = static_cast<ExprLet *>(parent);
                return let->variables.size()==1 && let->variables[0]->init==child;
            }
            if ( parent->rtti_isIfThenElse() ) return static_cast<ExprIfThenElse *>(parent)->cond==child;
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
            vector<Expression *> path;
            bool forwarding = false;
            virtual void preVisitExpression ( Expression * expr ) override {
                PassVisitor::preVisitExpression(expr);
                path.push_back(expr);
            }
            virtual ExpressionPtr visitExpression ( Expression * expr ) override {
                path.pop_back();
                return PassVisitor::visitExpression(expr);
            }
            // src/ast/ARCHITECTURE_EFFECTS.md#forward-read-once-let
            bool evaluatesAfterPureSiblingsFrom ( Expression * statement ) const {
                size_t depth = path.size();
                while ( depth>0 && path[depth-1]!=statement ) depth --;
                if ( depth==0 ) return false;
                for ( size_t i=depth-1; i+1<path.size(); ++i ) {
                    if ( !evaluatesAfterPureSiblings(path[i], path[i+1]) ) return false;
                }
                return true;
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
                    f.statement = path[f.level];
                    f.forwardable = expr->r2v && !expr->write && evaluatesAfterPureSiblingsFrom(f.statement);
                }
                auto it = candidates.find(expr->variable);
                if ( it==candidates.end() ) return;
                auto & c = it->second;
                auto reader = letVar(path[c.level]);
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
                if ( f.total!=1 || !f.forwardable ) return false;
                auto stmt = f.statement;
                while ( auto next = movedTo(stmt) ) stmt = next;
                if ( stmt!=list[i+1] ) return false;
                ReplaceNode replace(f.read, var->init);
                list[i+1] = list[i+1]->visit(replace);
                if ( !replace.done ) return false;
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
