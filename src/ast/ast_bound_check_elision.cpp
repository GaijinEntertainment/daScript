#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_visitor.h"
#include "ast_cfg.h"
#include "ast_bound_check_elision.h"
#include "ast_effects.h"

#include <set>
#include <algorithm>
#include <iterator>
#include <optional>

namespace das {

    // Forward "must" dataflow over a function's CFG. A fact is `0 <= idx < BOUND`, where BOUND is a
    // constant or length(arrayVar). A loop over a range and a branch guard make facts; a join keeps
    // only the facts every predecessor holds. Writing any array variable drops every length fact,
    // writing idx drops its facts, and code that may reach a shared variable (a global, a reference,
    // one whose address is taken or that a block uses) drops the facts that name it. An ExprAt with a
    // live fact, or a constant index inside a fixed dim, gets noBoundCheck; otherwise the check stays.
    std::optional<int64_t> constIntValue ( const Expression * e ) {
        if ( e->rtti_isR2V() ) e = ((ExprRef2Value *)e)->subexpr;
        if ( e->rtti_isVar() ) {
            auto var = ((ExprVar *)e)->variable;
            if ( var && var->global && var->type->constant && var->init ) return constIntValue(var->init);
            return std::nullopt;
        }
        if ( !e->rtti_isConstant() || !e->type ) return std::nullopt;
        switch ( e->type->baseType ) {
        case Type::tInt:    return int64_t(((ExprConstInt *)e)->getValue());
        case Type::tInt8:   return int64_t(((ExprConstInt8 *)e)->getValue());
        case Type::tInt16:  return int64_t(((ExprConstInt16 *)e)->getValue());
        case Type::tInt64:  return ((ExprConstInt64 *)e)->getValue();
        case Type::tUInt:   return int64_t(((ExprConstUInt *)e)->getValue());
        case Type::tUInt8:  return int64_t(((ExprConstUInt8 *)e)->getValue());
        case Type::tUInt16: return int64_t(((ExprConstUInt16 *)e)->getValue());
        case Type::tUInt64: {
            auto u = ((ExprConstUInt64 *)e)->getValue();
            if ( u>uint64_t(INT64_MAX) ) return std::nullopt;
            return int64_t(u);
        }
        default:            return std::nullopt;
        }
    }
    std::optional<std::pair<int64_t,int64_t>> constRange ( const Expression * src ) {
        if ( src->rtti_isConstant() && src->type && src->type->isRange() ) {
            if ( src->type->baseType==Type::tRange ) {
                auto r = ((ExprConstRange *)src)->getValue(); return std::pair<int64_t,int64_t>{r.from, r.to};
            } else if ( src->type->baseType==Type::tRange64 ) {
                auto r = ((ExprConstRange64 *)src)->getValue(); return std::pair<int64_t,int64_t>{r.from, r.to};
            } else if ( src->type->baseType==Type::tURange ) {
                auto r = ((ExprConstURange *)src)->getValue(); return std::pair<int64_t,int64_t>{r.from, r.to};
            } else if ( src->type->baseType==Type::tURange64 ) {
                auto r = ((ExprConstURange64 *)src)->getValue();
                if ( r.from>uint64_t(INT64_MAX) || r.to>uint64_t(INT64_MAX) ) return std::nullopt;
                return std::pair<int64_t,int64_t>{int64_t(r.from), int64_t(r.to)};
            }
            return std::nullopt;
        }
        if ( src->rtti_isCall() ) {
            auto call = (ExprCall *) src;
            bool isCtor = call->name=="range" || call->name=="urange" || call->name=="range64" || call->name=="urange64";
            if ( isCtor && call->func && call->func->builtIn ) {
                if ( call->arguments.size()==1 ) {
                    if ( auto hi = constIntValue(call->arguments[0]) ) return std::pair<int64_t,int64_t>{0, *hi};
                } else if ( call->arguments.size()==2 ) {
                    auto lo = constIntValue(call->arguments[0]);
                    auto hi = constIntValue(call->arguments[1]);
                    if ( lo && hi ) return std::pair<int64_t,int64_t>{*lo, *hi};
                }
            }
        }
        return std::nullopt;
    }
    namespace {
        static std::optional<int64_t> fixedDim ( const TypeDeclPtr & t ) {
            if ( !t ) return std::nullopt;
            if ( t->baseType==Type::tFixedArray && t->fixedDim>0 ) return int64_t(t->fixedDim);
            if ( t->isVectorType() ) return int64_t(t->getVectorDim());
            return std::nullopt;
        }
        static Variable * lengthOfVar ( const Expression * e ) {
            if ( !e->rtti_isCall() ) return nullptr;
            auto call = (ExprCall *) e;
            if ( call->name!="length" || call->arguments.size()!=1 || !isLanguageFunction(call->func) ) return nullptr;
            auto a = call->arguments[0];
            if ( !a->rtti_isVar() ) return nullptr;
            return ((ExprVar *)a)->variable;
        }
        // (lo, lenOf)
        static std::optional<std::pair<int64_t,Variable*>> symbolicLenRange ( const Expression * src ) {
            if ( !src->rtti_isCall() ) return std::nullopt;
            auto call = (ExprCall *) src;
            if ( (call->name!="range" && call->name!="urange") || !isLanguageFunction(call->func) ) return std::nullopt;
            if ( call->arguments.size()==1 ) {
                if ( auto lenOf = lengthOfVar(call->arguments[0]) ) return std::pair<int64_t,Variable*>{0, lenOf};
            } else if ( call->arguments.size()==2 ) {
                auto lenOf = lengthOfVar(call->arguments[1]);
                auto lo = constIntValue(call->arguments[0]);
                if ( lenOf && lo ) return std::pair<int64_t,Variable*>{*lo, lenOf};
            }
            return std::nullopt;
        }
        static bool isUnsignedVar ( const Variable * v ) {
            if ( !v || !v->type ) return false;
            switch ( v->type->baseType ) {
            case Type::tUInt: case Type::tUInt8: case Type::tUInt16: case Type::tUInt64: return true;
            default: return false;
            }
        }
        static Expression * castOperand ( Expression * e ) {
            if ( e->rtti_isCast() ) return ((ExprCast *)e)->subexpr;
            if ( !e->rtti_isCall() ) return nullptr;
            auto c = (ExprCall *)e;
            if ( c->arguments.size()!=1 || !isLanguageFunction(c->func) ) return nullptr;
            const bool isIntOrWider = c->name=="int" || c->name=="uint" || c->name=="int64" || c->name=="uint64";
            return isIntOrWider ? c->arguments[0] : nullptr;
        }
        static bool keepsEveryValue ( const TypeDecl * from, const TypeDecl * to ) {
            if ( !from || !to ) return false;
            if ( from->baseType==to->baseType ) return true;
            if ( !from->isInteger() || !to->isInteger() ) return false;
            const bool wasSigned = from->isSignedInteger(), isSigned = to->isSignedInteger();
            if ( wasSigned==isSigned ) return to->getSizeOf()>=from->getSizeOf();
            return isSigned && to->getSizeOf()>from->getSizeOf();
        }
        enum class Casts { keepNonNegativeInt, keepEveryValue };
        static Expression * unwrap ( Expression * e, Casts casts ) {
            while (e) {
                if ( e->rtti_isR2V() ) { e = ((ExprRef2Value *)e)->subexpr; continue; }
                auto operand = castOperand(e);
                if ( !operand ) return e;
                if ( casts==Casts::keepEveryValue && !keepsEveryValue(operand->type, e->type) ) return e;
                e = operand;
            }
            return e;
        }
        static Variable * asVar ( Expression * e, Casts casts ) {
            e = unwrap(e, casts);
            return (e && e->rtti_isVar()) ? ((ExprVar *)e)->variable : nullptr;
        }
        // a comparison bound: either length(lv), or the constant cv
        struct Bound { bool isLen; Variable * lv; int64_t cv; };
        static std::optional<Bound> boundOf ( Expression * e ) {
            if ( auto lv = lengthOfVar(unwrap(e, Casts::keepNonNegativeInt)) ) return Bound{true, lv, 0};
            if ( auto cv = constIntValue(unwrap(e, Casts::keepEveryValue)) ) return Bound{false, nullptr, *cv};
            return std::nullopt;
        }

        // A proven bound: 0 <= idx < (lenOf ? length(lenOf) : hi).
        struct UB {
            Variable * idx = nullptr;
            Variable * lenOf = nullptr;
            int64_t    hi = 0;
            struct Hash {
                size_t operator () ( const UB & u ) const {
                    size_t h = das::hash<Variable *>()(u.idx);
                    h = h*31 + das::hash<Variable *>()(u.lenOf);
                    return h*31 + das::hash<int64_t>()(u.hi);
                }
            };
            bool operator == ( const UB & o ) const {
                return idx==o.idx && lenOf==o.lenOf && hi==o.hi;
            }
        };
        struct FactSet {
            das_set<UB, UB::Hash> ub;   // proven idx < bound
            das_set<Variable *>   nn;   // proven idx >= 0
            template <typename ST>
            static bool setEq ( const ST & a, const ST & b ) {
                if ( a.size() != b.size() ) return false;
                for ( auto & e : a ) if ( !b.count(e) ) return false;
                return true;
            }
            bool operator == ( const FactSet & o ) const { return setEq(ub,o.ub) && setEq(nn,o.nn); }
        };
        static FactSet meet ( const FactSet & a, const FactSet & b ) {
            FactSet r;
            for ( auto & u : a.ub ) if ( b.ub.count(u) ) r.ub.insert(u);
            for ( auto & v : a.nn ) if ( b.nn.count(v) ) r.nn.insert(v);
            return r;
        }

        static bool isPlainValue ( const TypeDecl * t ) {
            return t && !t->isPointer() && (t->isWorkhorseType() || t->isVectorType());
        }

        struct Writes {
            das_set<Variable *> vars;
            bool mayChangeAnyLength = false;
            bool mayChangeSharedValues = false;
            bool mayChangeAnythingShared = false;
        };
        static bool stepRunsCode ( const ExprFor * fr ) {
            return !all_of(fr->sources.begin(), fr->sources.end(), isCountedSource);
        }
        struct WriteScan : Visitor {
            Writes & w;
            das_set<Expression *> elementContainers;
            explicit WriteScan ( Writes & out ) : w(out) {}
            void wrote ( const TypeDecl * t ) { (isPlainValue(t) ? w.mayChangeSharedValues : w.mayChangeAnythingShared) = true; }
            virtual void preVisit ( ExprAt * e ) override {
                Visitor::preVisit(e);
                if ( e->subexpr && e->subexpr->rtti_isVar() ) elementContainers.insert(e->subexpr);
                if ( e->write ) wrote(e->type);
            }
            virtual void preVisit ( ExprVar * e ) override {
                Visitor::preVisit(e);
                if ( !e->write || !e->variable || elementContainers.find(e)!=elementContainers.end() ) return;
                w.vars.insert(e->variable);
                wrote(e->variable->type);
                if ( e->variable->type && e->variable->type->isGoodArrayType() ) w.mayChangeAnyLength = true;
            }
            virtual void preVisit ( ExprDelete * e ) override { Visitor::preVisit(e); w.mayChangeAnythingShared = true; }
            virtual void preVisit ( ExprYield * e ) override { Visitor::preVisit(e); w.mayChangeAnythingShared = true; }
            virtual void preVisit ( ExprFor * e ) override { Visitor::preVisit(e); if ( stepRunsCode(e) ) w.mayChangeAnythingShared = true; }
            virtual void preVisitExpression ( Expression * e ) override {
                Visitor::preVisitExpression(e);
                if ( mayWriteUnseenMemory(e) ) w.mayChangeAnythingShared = true;
            }
        };
        static Writes writesOf ( Expression * e ) {
            Writes w;
            WriteScan s(w);
            if ( e ) e->visit(s);
            return w;
        }

        struct SharedScan : Visitor {
            das_set<Variable *> shared;
            int escapeDepth = 0;
            virtual void preVisit ( ExprMakeBlock * e ) override { Visitor::preVisit(e); escapeDepth++; }
            virtual ExpressionPtr visit ( ExprMakeBlock * e ) override { escapeDepth--; return Visitor::visit(e); }
            virtual void preVisit ( ExprRef2Ptr * e ) override { Visitor::preVisit(e); escapeDepth++; }
            virtual ExpressionPtr visit ( ExprRef2Ptr * e ) override { escapeDepth--; return Visitor::visit(e); }
            virtual void preVisitLetInit ( ExprLet * let, const VariablePtr & var, Expression * init ) override {
                Visitor::preVisitLetInit(let, var, init);
                if ( var->type->ref ) escapeDepth++;
            }
            virtual ExpressionPtr visitLetInit ( ExprLet * let, const VariablePtr & var, Expression * init ) override {
                if ( var->type->ref ) escapeDepth--;
                return Visitor::visitLetInit(let, var, init);
            }
            virtual void preVisit ( ExprVar * e ) override {
                Visitor::preVisit(e);
                auto v = e->variable;
                if ( v && (escapeDepth || v->global || v->type->ref) ) shared.insert(v);
            }
            static das_set<Variable *> of ( Function * fn ) {
                SharedScan s;
                for ( auto & arg : fn->arguments ) if ( arg->type->isRef() ) s.shared.insert(arg);
                fn->body->visit(s);
                return das::move(s.shared);
            }
        };

        static bool mayChangeLengthOf ( Variable * arr, const Writes & w, const das_set<Variable *> & shared ) {
            return w.mayChangeAnyLength || (w.mayChangeAnythingShared && shared.count(arr));
        }

        // facts genned by a for-loop's induction variables (valid throughout the loop body block)
        static void loopGen ( ExprFor * fr, const das_set<Variable *> & shared, FactSet & out ) {
            if ( !fr ) return;
            Writes earlierIterations = writesOf(fr->body);
            if ( stepRunsCode(fr) ) earlierIterations.mayChangeAnythingShared = true;
            auto lengthHolds = [&]( Variable * arr, size_t source ) {
                if ( mayChangeLengthOf(arr, earlierIterations, shared) ) return false;
                for ( size_t later=source+1; later<fr->sources.size(); ++later ) {
                    if ( mayChangeLengthOf(arr, writesOf(fr->sources[later]), shared) ) return false;
                }
                return true;
            };
            auto n = fr->iteratorVariables.size()<fr->sources.size() ? fr->iteratorVariables.size() : fr->sources.size();
            for ( size_t i=0; i<n; ++i ) {
                auto v = fr->iteratorVariables[i];
                if ( !v ) continue;
                if ( auto r = constRange(fr->sources[i]); r && r->first>=0 ) {
                    out.ub.insert(UB{v, nullptr, r->second}); out.nn.insert(v);
                } else if ( auto s = symbolicLenRange(fr->sources[i]); s && s->first>=0 && lengthHolds(s->second, i) ) {
                    out.ub.insert(UB{v, s->second, 0}); out.nn.insert(v);
                }
            }
        }

        // facts that hold on the edge where `cond` is `isTrue`
        static void condFacts ( Expression * cond, bool isTrue, FactSet & out ) {
            if ( !cond || !cond->rtti_isOp2() ) return;
            auto op2 = (ExprOp2 *) cond;
            if ( !isLanguageOperator(op2) ) return;
            int pred = 0;   // 1:<  2:<=  3:>  4:>=
            if ( op2->name=="<" ) pred=1; else if ( op2->name=="<=" ) pred=2;
            else if ( op2->name==">" ) pred=3; else if ( op2->name==">=" ) pred=4;
            if ( !pred ) return;
            if ( !isTrue ) pred = (pred==1)?4 : (pred==2)?3 : (pred==3)?2 : 1;   // negate on the false edge
            Expression * L = op2->left; Expression * R = op2->right;
            Variable * vL = asVar(L, Casts::keepEveryValue); Variable * vR = asVar(R, Casts::keepEveryValue);
            auto bL = boundOf(L); auto bR = boundOf(R);
            // upper bound  idx < UPPER
            if ( pred==1 && vL && bR ) out.ub.insert(UB{vL, bR->isLen?bR->lv:nullptr, bR->isLen?0:bR->cv});              // v < R
            if ( pred==3 && vR && bL ) out.ub.insert(UB{vR, bL->isLen?bL->lv:nullptr, bL->isLen?0:bL->cv});              // L > v => v < L
            if ( pred==2 && vL && bR && !bR->isLen && bR->cv!=INT64_MAX ) out.ub.insert(UB{vL, nullptr, bR->cv+1});                          // v <= c => v < c+1
            if ( pred==4 && vR && bL && !bL->isLen && bL->cv!=INT64_MAX ) out.ub.insert(UB{vR, nullptr, bL->cv+1});                          // c >= v => v < c+1
            // lower bound  idx >= 0
            if ( pred==4 && vL && bR && !bR->isLen && bR->cv>=0 )  out.nn.insert(vL);                                   // v >= c>=0
            if ( pred==2 && vR && bL && !bL->isLen && bL->cv>=0 )  out.nn.insert(vR);                                   // c<=v, c>=0
            if ( pred==3 && vL && bR && !bR->isLen && bR->cv>=-1 ) out.nn.insert(vL);                                   // v > c>=-1
            if ( pred==1 && vR && bL && !bL->isLen && bL->cv>=-1 ) out.nn.insert(vR);                                   // c<v, c>=-1
        }

        static void applyKill ( const Writes & w, const das_set<Variable *> & shared, FactSet & f ) {
            auto changed = [&]( Variable * v ) {
                return w.vars.count(v) || ((w.mayChangeSharedValues || w.mayChangeAnythingShared) && shared.count(v));
            };
            for ( auto it=f.ub.begin(); it!=f.ub.end(); ) {
                const bool lengthChanged = it->lenOf && mayChangeLengthOf(it->lenOf, w, shared);
                if ( lengthChanged || changed(it->idx) ) it=f.ub.erase(it); else ++it;
            }
            for ( auto it=f.nn.begin(); it!=f.nn.end(); ) { if ( changed(*it) ) it=f.nn.erase(it); else ++it; }
        }

        // mark ExprAt nodes in a straight-line stmt against the facts holding at that point.
        // does not descend into deferred bodies (lambdas/blocks) - their facts are not this scope's.
        struct MarkScan : Visitor {
            const FactSet * f = nullptr;
            TextWriter *    logs = nullptr;   // when set, report each elided access
            const char *    fnName = "";
            int lam = 0;
            void report ( ExprAt * e, const char * why ) {
                if ( logs ) *logs << "[bound-check-elision] " << fnName << ": " << e->at.describe()
                                  << " " << e->describe() << " (" << why << ")\n";
            }
            virtual void preVisit ( ExprMakeBlock * e ) override { Visitor::preVisit(e); lam++; }
            virtual ExpressionPtr visit ( ExprMakeBlock * e ) override { lam--; return Visitor::visit(e); }
            virtual void preVisit ( ExprAt * e ) override {
                Visitor::preVisit(e);
                if ( lam || e->noBoundCheck ) return;
                if ( auto dim = fixedDim(e->subexpr->type) ) {
                    if ( auto c = constIntValue(e->index) ) { if ( *c>=0 && *c<*dim ) { e->noBoundCheck = true; report(e,"const index"); } return; }
                    auto v = asVar(e->index, Casts::keepNonNegativeInt);
                    if ( v && (isUnsignedVar(v) || f->nn.count(v)) )
                        for ( const auto & u : f->ub ) if ( u.idx==v && !u.lenOf && u.hi<=*dim ) { e->noBoundCheck = true; report(e,"induction/guard in fixed dim"); break; }
                } else if ( e->subexpr->type && e->subexpr->type->isGoodArrayType() ) {
                    auto v = asVar(e->index, Casts::keepNonNegativeInt); auto a = asVar(e->subexpr, Casts::keepNonNegativeInt);
                    if ( v && a && (isUnsignedVar(v) || f->nn.count(v)) )
                        for ( const auto & u : f->ub ) if ( u.idx==v && u.lenOf==a ) { e->noBoundCheck = true; report(e,"index bounded by length"); break; }
                }
            }
            static void mark ( Expression * stmt, const FactSet & f, TextWriter * logs, const char * fnName ) {
                MarkScan ms; ms.f = &f; ms.logs = logs; ms.fnName = fnName; stmt->visit(ms);
            }
        };

        struct AbcAnalysis {
            const Cfg & cfg;
            TextWriter * logs = nullptr;   // when set, report each elided access
            das_set<Variable *> shared;
            explicit AbcAnalysis ( const Cfg & c ) : cfg(c) {}

            void enterBlock ( CfgBlock * b, FactSet & f ) const {
                if ( b->loopStep && stepRunsCode(b->loopStep) ) {
                    Writes step;
                    step.mayChangeAnythingShared = true;
                    applyKill(step, shared, f);
                }
                loopGen(b->loopSource, shared, f);
            }

            static bool isBranch ( CfgBlock * b ) { return b->succ.size()==2 && !b->stmts.empty(); }

            FactSet transfer ( const FactSet & in, CfgBlock * b ) const {
                FactSet f = in;
                enterBlock(b, f);
                for ( auto s : b->stmts ) applyKill(writesOf(s), shared, f);
                return f;
            }
            FactSet edgeOut ( CfgBlock * from, CfgBlock * to, const FactSet & out ) const {
                FactSet r = out;
                if ( isBranch(from) ) {
                    bool isTrue = ( from->succ[0]==to );
                    bool isFalse = ( from->succ[1]==to );
                    if ( isTrue != isFalse ) condFacts(from->stmts.back(), isTrue, r);   // skip if ambiguous (both)
                }
                return r;
            }

            void run () {
                size_t n = cfg.blocks.size();
                if ( !n || !cfg.func ) return;
                shared = SharedScan::of(cfg.func);
                // universe of all facts that could ever be genned - the optimistic top for intersection.
                FactSet U;
                for ( auto b : cfg.blocks ) {
                    loopGen(b->loopSource, shared, U);
                    if ( isBranch(b) ) { condFacts(b->stmts.back(), true, U); condFacts(b->stmts.back(), false, U); }
                }
                vector<FactSet> OUT(n, U);
                auto inOf = [&]( CfgBlock * b ) -> FactSet {
                    if ( b==cfg.entry || b->pred.empty() ) return FactSet();
                    FactSet in; bool first = true;
                    for ( auto p : b->pred ) {
                        FactSet eo = edgeOut(p, b, OUT[p->id]);
                        if ( first ) { in = eo; first = false; } else in = meet(in, eo);
                    }
                    return in;
                };
                bool changed = true;
                while ( changed ) {
                    changed = false;
                    for ( auto b : cfg.blocks ) {
                        FactSet out = transfer(inOf(b), b);
                        if ( !(out==OUT[b->id]) ) { OUT[b->id] = out; changed = true; }
                    }
                }
                // mark: replay the transfer per block, marking accesses against the facts at each stmt.
                for ( auto b : cfg.blocks ) {
                    FactSet cur = inOf(b);
                    enterBlock(b, cur);
                    for ( auto s : b->stmts ) {
                        applyKill(writesOf(s), shared, cur);          // kill first, then mark: an access in a mutating stmt is not elided
                        MarkScan::mark(s, cur, logs, cfg.func ? cfg.func->name.c_str() : "?");
                    }
                }
            }
        };

        // src/ast/ARCHITECTURE_EFFECTS.md#unchecked-splices
        struct MarkAllScan : Visitor {
            TextWriter * logs = nullptr;
            bool bounds = false;
            bool nulls = false;
            const char * fnName = "";
            int lam = 0;
            virtual void preVisit ( ExprMakeBlock * e ) override { Visitor::preVisit(e); lam++; }
            virtual ExpressionPtr visit ( ExprMakeBlock * e ) override { lam--; return Visitor::visit(e); }
            virtual void preVisit ( ExprAt * e ) override {
                Visitor::preVisit(e);
                if ( !bounds || lam || e->noBoundCheck ) return;
                e->noBoundCheck = true;
                if ( logs ) *logs << "[bound-check-elision] " << fnName << ": " << e->at.describe()
                                  << " " << e->describe() << " (unsafe_range_check hint)\n";
            }
            virtual void preVisit ( ExprPtr2Ref * e ) override {
                Visitor::preVisit(e);
                if ( nulls ) e->unsafeDeref = true;
            }
            virtual void preVisit ( ExprField * e ) override {
                Visitor::preVisit(e);
                if ( nulls && e->value->type && e->value->type->isPointer() ) e->unsafeDeref = true;
            }
            static void mark ( Function * fn, bool bounds, TextWriter * logs ) {
                if ( !fn->body || !fn->body->rtti_isBlock() ) return;
                MarkAllScan s;
                s.logs = logs;
                s.bounds = bounds;
                s.nulls = fn->unsafeDeref;
                s.fnName = fn->name.c_str();
                fn->body->visit(s);
            }
        };
    }

    void markUncheckedAccess ( Program * program, const ProgramCfg * pcfg, TextWriter & logs ) {
        if ( !program || !program->thisModule ) return;
        const bool doElide = program->options.getBoolOption("bound_check_elision", false);
        const bool doLog = program->options.getBoolOption("log_bound_check_elision", false);
        program->thisModule->functions.foreach([&](auto & fn){
            const bool hinted = hasHint(fn, "unsafe_range_check");
            if ( hinted || fn->unsafeDeref ) MarkAllScan::mark(fn, hinted, doLog ? &logs : nullptr);
            if ( hinted ) return;
            // proven elision over the CFG (opt-in via bound_check_elision)
            if ( doElide && pcfg ) {
                if ( auto c = pcfg->forFunction(fn) ) {
                    AbcAnalysis a(*c);
                    a.logs = doLog ? &logs : nullptr;
                    a.run();
                }
            }
        });
    }

}
