#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_visitor.h"
#include "daScript/ast/ast_const_visitor.h"
#include "daScript/ast/ast_expressions.h"
#include "ast_effects.h"
#include "ast_generate_typed.h"
#include "ast_inscope_pod.h"
#include "ast_optimize.h"
#include "ast_derive_alias.h"

namespace das {

    // ONE leading underscore, not two: GLSL ES reserves any identifier containing `__`
    // (WebGL enforces it), and inlined shader helpers must survive the GLSL backend
    static const char * INLINE_TEMP_PREFIX = "_inl";

    // joining a manufactured prefix (always '_'-terminated) straight onto a name that
    // itself starts with '_' would spell `__` at the seam - the same GLSL ES reservation
    // the prefix above avoids. Such names are routine here: nested inlining renames the
    // inner site's own _inl<M>_* temps, and a callee local or parameter may be
    // '_'-spelled by the user. Leading underscores re-encode as a 'u' run between the
    // namespace and the stripped name (`_inl1_l_` + `_inl0_arg_a` -> `_inl1_lu_inl0_arg_a`),
    // which stays injective: the plain arm's tail never starts with '_', so no 'u' run
    // followed by '_' can collide across arms, and equal runs imply equal tails
    static string joinInlineName ( const string & prefix, const string & name ) {
        DAS_ASSERT(!prefix.empty() && prefix.back()=='_');
        if ( name.empty() || name[0]!='_' ) return prefix + name;
        size_t k = 0;
        while ( k<name.size() && name[k]=='_' ) ++k;
        return prefix.substr(0,prefix.size()-1) + string(k,'u') + "_" + name.substr(k);
    }

    // ===== [inline] splicing, auto inlining, invoke-block inlining =====
    //  1. MustCall - a call to an [inline] function. fail-closed: a shape or position the
    //     splicer can't host is a compile error (bad callee shapes report at the
    //     declaration through the lint pass)
    //  2. AutoCall - best-effort, optimized builds only, declines silently (counted,
    //     logged under log_optimization): calls passing a block LITERAL, plus - behind
    //     `options auto_inline_functions` - plain calls and operator sites whose callee
    //     fits the auto-inline budget. [never_inline] opts out of every best-effort tier
    //  3. InvokeBlock - invoke of a block literal, direct or through a never-rebound
    //     let-bound holder: the block body inlines in place
    // the tiers converge over rounds: an auto splice moves the callee's invoke next to
    // the literal, the next round inlines the block. argument tiers (classifyArguments):
    //  A. leaf args substitute textually;  B. a pure arg read once outside loops
    //     substitutes;  C. everything else binds a `let _inl<N>_arg_*` temp at the anchor
    // a call in a conditionally-evaluated position lowers first (tryLowerCallPosition);
    // `??` and safe-navigation have no lowering and refuse
    // `options never_inline` takes the whole module out of the game: the pass skips its
    // bodies (instances of its generics included, wherever they land) and its functions
    // refuse as callees everywhere - a MustCall on them degrades to a plain call

    namespace {

        // ----- tiny callback walk (visitor without the boilerplate) -----

        template <typename TT>
        class LookupVisitor : public ConstVisitor {
        public:
            LookupVisitor ( const TT & cb ) : callback(cb) {}
        protected:
            const TT & callback;
            virtual bool canVisitQuoteSubexpression ( const ExprQuote * ) override { return false; }
            virtual void preVisitExpression ( const Expression * expr ) override {
                ConstVisitor::preVisitExpression(expr);
                callback(expr);
            }
        };

        template <typename TT>
        void lookupExpressions ( const Expression * root, const TT & cb ) {
            LookupVisitor<TT> vis(cb);
            root->visit(vis);
        }

        // ----- callee shape -----

        class CanInlineScan : public ConstVisitor {
        public:
            CanInlineScan ( bool blockLiteral = false ) : forBlockLiteral(blockLiteral) {}
            string reason;
            bool bad = false;
        protected:
            bool forBlockLiteral;
            int makeBlockDepth = 0;
            int loopDepth = 0;
            virtual bool canVisitQuoteSubexpression ( const ExprQuote * ) override { return false; }
            void flag ( const char * why ) { if ( !bad ) { bad = true; reason = why; } }
            virtual void preVisit ( const ExprGoto * expr ) override { ConstVisitor::preVisit(expr); flag("body contains goto"); }
            virtual void preVisit ( const ExprLabel * expr ) override { ConstVisitor::preVisit(expr); flag("body contains a label"); }
            virtual void preVisit ( const ExprTryCatch * expr ) override { ConstVisitor::preVisit(expr); flag("body contains try/recover"); }
            virtual void preVisit ( const ExprYield * expr ) override { ConstVisitor::preVisit(expr); flag("body contains yield"); }
            virtual void preVisit ( const ExprFor * expr ) override { ConstVisitor::preVisit(expr); loopDepth ++; }
            virtual void visit ( const ExprFor * expr ) override { loopDepth --; ConstVisitor::visit(expr); }
            virtual void preVisit ( const ExprWhile * expr ) override { ConstVisitor::preVisit(expr); loopDepth ++; }
            virtual void visit ( const ExprWhile * expr ) override { loopDepth --; ConstVisitor::visit(expr); }
            // splicing a block body inline dissolves the block boundary; a break/continue
            // not bound to a loop inside the body would re-bind to the invoke site's loop
            virtual void preVisit ( const ExprBreak * expr ) override {
                ConstVisitor::preVisit(expr);
                if ( forBlockLiteral && !makeBlockDepth && !loopDepth ) flag("body breaks out of the block");
            }
            virtual void preVisit ( const ExprContinue * expr ) override {
                ConstVisitor::preVisit(expr);
                if ( forBlockLiteral && !makeBlockDepth && !loopDepth ) flag("body continues out of the block");
            }
            virtual void preVisit ( const ExprMakeBlock * expr ) override {
                ConstVisitor::preVisit(expr);
                // a plain block literal clones with the body; lambda/local-function
                // literals lowered to generated functions - cloning those post-infer is not safe
                if ( expr->isLambda || expr->isLocalFunction || !expr->capture.empty() ) {
                    flag("body contains a lambda literal");
                }
                makeBlockDepth ++;
            }
            virtual void visit ( const ExprMakeBlock * expr ) override {
                makeBlockDepth --;
                ConstVisitor::visit(expr);
            }
            virtual void preVisit ( const ExprMakeGenerator * expr ) override { ConstVisitor::preVisit(expr); flag("body contains a generator"); }
            // assume aliases are function-scoped by name and not renamed by the splice -
            // two spliced bodies declaring the same alias collide (30700)
            virtual void preVisit ( const ExprAssume * expr ) override { ConstVisitor::preVisit(expr); flag("body contains an assume expression"); }
        };


        // where the function's code was written: the root generic for an instance
        // (getOriginPtr walks the fromGeneric chain), the function itself otherwise
        Function * originOf ( Function * fn ) {
            auto origin = fn->getOriginPtr();
            return origin ? origin : fn;
        }

        FloatMode floatModeOf ( const Function * fn ) {
            return fn->module ? fn->module->getFloatMode() : FloatMode::unspecified;
        }

        // src/ast/ARCHITECTURE_STRICT_MATH.md#float-mode-boundary
        bool floatModeKeepsCall ( FloatMode callee, FloatMode caller ) {
            if ( callee == FloatMode::strict ) return caller != FloatMode::strict;
            return callee == FloatMode::fast && caller == FloatMode::strict;
        }

        // `options never_inline` - the function's home module opted out (an instance
        // answers for its origin's module too): it never splices, in either direction
        bool moduleNeverInlines ( Function * fn ) {
            if ( fn->module && fn->module->neverInline ) return true;
            if ( fn->fromGeneric ) {
                auto om = originOf(fn)->module;
                if ( om && om->neverInline ) return true;
            }
            return false;
        }

        // ----- callee param read statistics (for tier B) -----

        struct ParamReadStats {
            das_hash_map<Variable *, int>   readCount;
            das_hash_set<Variable *>        readUnderLoop;
            das_hash_set<Variable *>        readAsRefArg;   // handed onward to a REF parameter - needs real storage, not a value
            das_hash_set<Variable *>        readAsPlace;
            das_hash_set<Variable *>        readAsValue;
            das_hash_set<Variable *>        readAsLoopSource;
            das_hash_set<Variable *>        loopMayNotRun;
            das_hash_set<Variable *>        readAsReinterpretLoad;
            Variable *                      readFirst = nullptr;
        };

        bool evaluationMayRaise ( const Expression * root ) {
            bool raises = false;
            lookupExpressions(root, [&]( const Expression * expr ) {
                raises = raises || nodeRaises(const_cast<Expression *>(expr))
                    || (expr->rtti_isCallFunc() && !callCompletes(static_cast<const ExprCallFunc *>(expr)->func));
            });
            return raises;
        }

        class ParamReadScan : public ConstVisitor {
        public:
            ParamReadScan ( const vector<VariablePtr> & paramVars, ParamReadStats & into ) : stats(into) {
                for ( auto & arg : paramVars ) params.insert(arg);
            }
        protected:
            das_hash_set<Variable *> params;
            ParamReadStats & stats;
            int loopDepth = 0;
            int guardDepth = 0;
            bool returnSeen = false;
            virtual bool canVisitQuoteSubexpression ( const ExprQuote * ) override { return false; }
            virtual void preVisit ( const ExprIfThenElse * expr ) override { ConstVisitor::preVisit(expr); guardDepth ++; }
            virtual void visit ( const ExprIfThenElse * expr ) override { guardDepth --; ConstVisitor::visit(expr); }
            virtual void preVisit ( const ExprTryCatch * expr ) override { ConstVisitor::preVisit(expr); guardDepth ++; }
            virtual void visit ( const ExprTryCatch * expr ) override { guardDepth --; ConstVisitor::visit(expr); }
            virtual void visit ( const ExprReturn * expr ) override { returnSeen = true; ConstVisitor::visit(expr); }
            // src/ast/ARCHITECTURE_INLINE.md#inline-loop-source-argument
            virtual void preVisitForBody ( const ExprFor * expr, const Expression * body ) override { ConstVisitor::preVisitForBody(expr, body); loopDepth ++; }
            virtual void visit ( const ExprFor * expr ) override { if ( expr->body ) loopDepth --; ConstVisitor::visit(expr); }
            virtual void preVisit ( const ExprWhile * expr ) override { ConstVisitor::preVisit(expr); loopDepth ++; }
            virtual void visit ( const ExprWhile * expr ) override { loopDepth --; ConstVisitor::visit(expr); }
            // a block literal's body may run any number of times - reads inside count as under-loop
            virtual void preVisit ( const ExprMakeBlock * expr ) override { ConstVisitor::preVisit(expr); loopDepth ++; }
            virtual void visit ( const ExprMakeBlock * expr ) override { loopDepth --; ConstVisitor::visit(expr); }
            das_hash_set<const Expression *> underR2V;
            virtual void preVisit ( const ExprRef2Value * expr ) override {
                ConstVisitor::preVisit(expr);
                if ( expr->subexpr->rtti_isVar() ) underR2V.insert(expr->subexpr);
                // src/ast/ARCHITECTURE_INLINE.md#inline-reinterpret-load
                if ( expr->subexpr->rtti_isCast() ) {
                    auto cast = static_cast<const ExprCast *>(expr->subexpr);
                    if ( cast->reinterpret && cast->subexpr->rtti_isVar() ) {
                        auto var = static_cast<const ExprVar *>(cast->subexpr)->variable;
                        if ( var && params.find(var)!=params.end() ) stats.readAsReinterpretLoad.insert(var);
                    }
                }
            }
            // src/ast/ARCHITECTURE_INLINE.md#inline-read-only-var-parameter
            das_hash_set<const Expression *> derefBase;
            void noteDeref ( const Expression * base ) {
                if ( base && base->rtti_isVar() && base->type && base->type->isPointer() ) derefBase.insert(base);
            }
            virtual void preVisit ( const ExprField * expr ) override { ConstVisitor::preVisit(expr); noteDeref(expr->value); }
            virtual void preVisit ( const ExprSafeField * expr ) override { ConstVisitor::preVisit(expr); noteDeref(expr->value); }
            virtual void preVisit ( const ExprAt * expr ) override { ConstVisitor::preVisit(expr); noteDeref(expr->subexpr); }
            virtual void preVisit ( const ExprPtr2Ref * expr ) override { ConstVisitor::preVisit(expr); noteDeref(expr->subexpr); }
            virtual void preVisit ( const ExprVar * expr ) override {
                ConstVisitor::preVisit(expr);
                if ( expr->variable && params.find(expr->variable)!=params.end() ) {
                    stats.readCount[expr->variable] ++;
                    if ( loopDepth ) stats.readUnderLoop.insert(expr->variable);
                    if ( expr->isForLoopSource ) {
                        stats.readAsLoopSource.insert(expr->variable);
                        if ( guardDepth || returnSeen ) stats.loopMayNotRun.insert(expr->variable);
                    }
                    if ( expr->r2v || underR2V.find(expr)!=underR2V.end() || derefBase.find(expr)!=derefBase.end() ) {
                        stats.readAsValue.insert(expr->variable);
                    } else if ( !expr->type || !expr->type->isRefType() ) {
                        stats.readAsPlace.insert(expr->variable);
                    }
                }
            }
            void notePos ( const ExprCallFunc * call ) {
                if ( !call->func ) return;
                for ( size_t i=0, is=call->arguments.size(); i!=is && i!=call->func->arguments.size(); ++i ) {
                    auto & fa = call->func->arguments[i];
                    if ( !fa->type || !fa->type->isRef() ) continue;
                    const Expression * a = call->arguments[i];
                    if ( a && a->rtti_isR2V() ) a = static_cast<const ExprRef2Value *>(a)->subexpr;
                    if ( a && a->rtti_isVar() ) {
                        auto v = static_cast<const ExprVar *>(a)->variable;
                        if ( v && params.find(v)!=params.end() ) stats.readAsRefArg.insert(v);
                    }
                }
            }
            virtual void preVisit ( const ExprCall * expr ) override { ConstVisitor::preVisit(expr); notePos(expr); }
            virtual void preVisit ( const ExprOp1 * expr ) override { ConstVisitor::preVisit(expr); notePos(expr); }
            virtual void preVisit ( const ExprOp2 * expr ) override { ConstVisitor::preVisit(expr); notePos(expr); }
        };

        // ----- cross-module reference scan (splice gate) -----

        struct CrossVerdict {
            string hard;        // symbol that stops the splice outright
            string hardWhy;     // ... with the reason to report
            string scope;       // symbol that needs the with (module) wrapper
        };

        class PrivateUseScan : public ConstVisitor {
        public:
            PrivateUseScan ( Module * calleeModule, Module * destModule, bool programOwnsBody )
                : mod(calleeModule), dest(destModule), underscoreExempt(programOwnsBody) {}
            CrossVerdict verdict;
        protected:
            Module * mod;
            Module * dest;
            bool underscoreExempt;  // callee lives in the program module: its _:: already bound here
            void scopeNeed ( const string & name ) {
                if ( verdict.scope.empty() ) verdict.scope = name;
            }
            void checkName ( const string & name, bool generatedNode, Function * fn ) {
                if ( !verdict.hard.empty() || underscoreExempt ) return;
                size_t ofs = 0;
                if ( name.compare(0,4,"__::")==0 ) ofs = 4;
                else if ( name.compare(0,3,"_::")==0 ) ofs = 3;
                if ( !ofs ) return;
                // locked names re-resolve through the fromGeneric fallback - exempt (a
                // clone without fromGeneric is not). a mangled "_::" ([template] products,
                // class-method dispatch) has no fallback and binds the program module
                // before AND after the splice - it stops the splice like a user escape
                if ( ofs==4 && name.find('`', ofs)!=string::npos && fn && fn->fromGeneric ) return;
                // machinery-manufactured _:: that re-resolves identically from the
                // destination (public, non-generic, visible - e.g. coverage's
                // _::add_func_coverage) is exempt. generated _::finalize/_::clone resolves
                // against the CALLING module by design and gates like a user escape
                if ( generatedNode && fn && !fn->privateFunction && !fn->fromGeneric
                    && fn->module && dest && dest->isVisibleDirectly(fn->module) ) return;
                verdict.hard = name;
                verdict.hardWhy = "body dispatches '" + name + "' at the call site's module";
            }
            void checkFunc ( Function * fn, const string & callName, bool generatedNode ) {
                checkName(callName, generatedNode, fn);
                if ( !fn || !verdict.hard.empty() ) return;
                auto origin = originOf(fn);
                if ( fn->fromGeneric ) {
                    for ( auto & arg : fn->arguments ) {
                        if ( arg->type && (arg->type->explicitConst || arg->type->explicitRef) ) {
                            verdict.hard = origin->name;
                            verdict.hardWhy = "body calls explicit-flavored instance '" + origin->name + "'";
                            return;
                        }
                    }
                    // a foreign instance re-resolves only through the origin-generic
                    // fallback, which needs the origin module visible - hence the wrapper
                    if ( fn->module!=dest ) scopeNeed(origin->name);
                }
                if ( fn->privateFunction || origin->privateFunction ) {
                    if ( fn->module!=dest && origin->module!=dest ) scopeNeed(origin->name);
                }
                if ( dest && origin->module && !dest->isVisibleDirectly(origin->module) ) {
                    scopeNeed(origin->name);
                }
            }
            virtual bool canVisitQuoteSubexpression ( const ExprQuote * ) override { return false; }
            virtual void preVisit ( const ExprCall * expr ) override {
                ConstVisitor::preVisit(expr);
                checkFunc(expr->func, expr->name, expr->generated);
            }
            virtual void preVisit ( const ExprOp1 * expr ) override {
                ConstVisitor::preVisit(expr);
                checkFunc(expr->func, "", true);
            }
            virtual void preVisit ( const ExprOp2 * expr ) override {
                ConstVisitor::preVisit(expr);
                checkFunc(expr->func, "", true);
            }
            virtual void preVisit ( const ExprOp3 * expr ) override {
                ConstVisitor::preVisit(expr);
                checkFunc(expr->func, "", true);
            }
            virtual void preVisit ( const ExprAddr * expr ) override {
                ConstVisitor::preVisit(expr);
                checkFunc(expr->func, expr->target, expr->generated);
            }
            virtual void preVisit ( const ExprVar * expr ) override {
                ConstVisitor::preVisit(expr);
                if ( !expr->variable || !verdict.hard.empty() ) return;
                checkName(expr->name, expr->generated, nullptr);
                if ( expr->variable->private_variable ) {
                    if ( expr->variable->module!=dest ) scopeNeed(expr->variable->name);
                } else if ( dest && expr->isGlobalVariable() && expr->variable->module
                    && !dest->isVisibleDirectly(expr->variable->module) ) {
                    scopeNeed(expr->variable->name);
                }
            }
        };

        // ----- cloned-body fixup: rename locals, substitute parameter reads -----

        // src/ast/ARCHITECTURE_COMPILE_MODULES.md#compile-workers
        class CloneShape : public ConstVisitor {
        public:
            vector<Expression *> nodes;
            vector<Variable *> vars;
        protected:
            virtual void preVisitExpression ( const Expression * expr ) override {
                nodes.push_back(const_cast<Expression *>(expr));
            }
            virtual void preVisitLet ( const ExprLet *, const Variable * var, bool ) override {
                vars.push_back(const_cast<Variable *>(var));
            }
            virtual void preVisit ( const ExprFor * expr ) override {
                ConstVisitor::preVisit(expr);
                for ( auto & var : expr->iteratorVariables ) vars.push_back(var);
            }
            virtual void preVisitBlockArgument ( const ExprBlock *, const Variable * var, bool ) override {
                vars.push_back(const_cast<Variable *>(var));
            }
        };

        class RefUnfolding : public Visitor {
        protected:
            virtual bool canVisitQuoteSubexpression ( ExprQuote * ) override { return false; }
            template <typename TT>
            Expression * unfold ( TT * expr ) {
                if ( !expr->r2v || !expr->type ) return expr;
                expr->r2v = false;
                expr->type->ref = true;
                return makeValue(expr);
            }
            virtual ExpressionPtr visit ( ExprVar * expr ) override { return unfold(expr); }
            virtual ExpressionPtr visit ( ExprField * expr ) override { return unfold(expr); }
            virtual ExpressionPtr visit ( ExprAsVariant * expr ) override { return unfold(expr); }
            virtual ExpressionPtr visit ( ExprSafeAsVariant * expr ) override { return unfold(expr); }
            virtual ExpressionPtr visit ( ExprAt * expr ) override { return unfold(expr); }
        };

        Expression * cloneTyped ( Expression * src, const das_hash_set<Variable *> * boundParams = nullptr ) {
            Expression * res = src->clone();
            CloneShape from, to;
            src->visit(from);
            res->visit(to);
            DAS_VERIFYF(from.nodes.size()==to.nodes.size() && from.vars.size()==to.vars.size(),
                "typed clone: the clone has a different shape");
            das_hash_map<Expression *, Expression *> nodeMap;
            das_hash_map<Variable *, Variable *> varMap;
            for ( size_t i=0, is=from.nodes.size(); i!=is; ++i ) nodeMap[from.nodes[i]] = to.nodes[i];
            for ( size_t i=0, is=from.vars.size(); i!=is; ++i ) {
                if ( boundParams && boundParams->find(from.vars[i])!=boundParams->end() ) continue;
                varMap[from.vars[i]] = to.vars[i];
            }
            auto mapBlock = [&]( ExprBlock * blk ) -> ExprBlock * {
                auto it = nodeMap.find(blk);
                return it!=nodeMap.end() ? static_cast<ExprBlock *>(it->second) : blk;
            };
            for ( size_t i=0, is=from.nodes.size(); i!=is; ++i ) {
                Expression * o = from.nodes[i];
                Expression * c = to.nodes[i];
                c->isForLoopSource = o->isForLoopSource;
                c->isCallArgument = o->isCallArgument;
                if ( o->rtti_isMakeLocal() ) {
                    static_cast<ExprMakeLocal *>(c)->initAllFields = static_cast<ExprMakeLocal *>(o)->initAllFields;
                }
                if ( o->rtti_isCallFunc() ) {
                    static_cast<ExprCallFunc *>(c)->func = static_cast<ExprCallFunc *>(o)->func;
                }
                if ( o->rtti_isVar() ) {
                    auto ov = static_cast<ExprVar *>(o);
                    auto cv = static_cast<ExprVar *>(c);
                    cv->varFlags = ov->varFlags;
                    if ( ov->variable ) {
                        auto it = varMap.find(ov->variable);
                        if ( it!=varMap.end() ) cv->variable = it->second;
                    }
                    if ( ov->pBlock ) cv->pBlock = mapBlock(ov->pBlock);
                } else if ( o->rtti_isReturn() ) {
                    auto orr = static_cast<ExprReturn *>(o);
                    auto cr = static_cast<ExprReturn *>(c);
                    cr->returnReference = orr->returnReference;
                    cr->returnInBlock = orr->returnInBlock;
                    if ( orr->returnType ) cr->returnType = new TypeDecl(*orr->returnType);
                } else if ( o->rtti_isMakeStruct() ) {
                    auto om = static_cast<ExprMakeStruct *>(o);
                    auto cm = static_cast<ExprMakeStruct *>(c);
                    cm->constructor = om->constructor;
                } else if ( o->rtti_isFor() ) {
                    auto cf = static_cast<ExprFor *>(c);
                    for ( size_t vi=0, vis=das::min(cf->iteratorVariables.size(), cf->sources.size()); vi!=vis; ++vi ) {
                        cf->iteratorVariables[vi]->loop_source = cf->sources[vi];
                    }
                } else if ( o->rtti_isField() || o->rtti_isSafeField() || o->rtti_isAsVariant()
                        || o->rtti_isSafeAsVariant() || o->rtti_isIsVariant() ) {
                    auto of = static_cast<ExprField *>(o);
                    auto cf = static_cast<ExprField *>(c);
                    cf->fieldFlags = of->fieldFlags;
                    cf->derefFlags = of->derefFlags;
                    cf->annotation = of->annotation;
                    if ( o->rtti_isSafeField() ) static_cast<ExprSafeField *>(c)->skipQQ = static_cast<ExprSafeField *>(o)->skipQQ;
                    if ( o->rtti_isSafeAsVariant() ) static_cast<ExprSafeAsVariant *>(c)->skipQQ = static_cast<ExprSafeAsVariant *>(o)->skipQQ;
                } else if ( o->rtti_isAt() || o->rtti_isSafeAt() ) {
                    static_cast<ExprAt *>(c)->atFlags = static_cast<ExprAt *>(o)->atFlags;
                } else if ( o->rtti_isPtr2Ref() ) {
                    static_cast<ExprPtr2Ref *>(c)->unsafeDeref = static_cast<ExprPtr2Ref *>(o)->unsafeDeref;
                } else if ( strcmp(o->__rtti, "ExprTypeInfo")==0 ) {
                    static_cast<ExprTypeInfo *>(c)->macro = static_cast<ExprTypeInfo *>(o)->macro;
                }
            }
            RefUnfolding unfolding;
            return res->visit(unfolding);
        }

        struct ArgSub {
            Expression *    substitute = nullptr;   // tier A/B: clone this at every read
            Variable *      temp = nullptr;         // tier C: read this temp instead
        };

        class DeclNameCollect : public ConstVisitor {
        public:
            DeclNameCollect ( das_hash_set<string> & nn ) : names(nn) {}
        protected:
            das_hash_set<string> & names;
            virtual bool canVisitQuoteSubexpression ( const ExprQuote * ) override { return false; }
            void add ( const Variable * var ) {
                names.insert(var->name);
                if ( !var->aka.empty() ) names.insert(var->aka);
            }
            virtual void preVisitLet ( const ExprLet * let, const Variable * var, bool last ) override {
                ConstVisitor::preVisitLet(let, var, last);
                add(var);
            }
            virtual void preVisit ( const ExprFor * expr ) override {
                ConstVisitor::preVisit(expr);
                for ( auto & var : expr->iteratorVariables ) add(var);
            }
            virtual void preVisitBlockArgument ( const ExprBlock * block, const Variable * var, bool lastArg ) override {
                ConstVisitor::preVisitBlockArgument(block, var, lastArg);
                add(var);
            }
        };

        // free variable names of an expression (the can_shadow capture-check input)
        class FreeNameCollect : public ConstVisitor {
        public:
            FreeNameCollect ( das_hash_set<string> & nn ) : names(nn) {}
        protected:
            das_hash_set<string> & names;
            virtual bool canVisitQuoteSubexpression ( const ExprQuote * ) override { return false; }
            virtual void preVisit ( const ExprVar * expr ) override {
                ConstVisitor::preVisit(expr);
                names.insert(expr->name);
            }
        };

        class LocalNameCollect : public ConstVisitor {
        public:
            LocalNameCollect ( das_hash_map<string, string> & r, das_hash_set<string> & cs, const string & p )
                : rename(r), canShadowArgs(cs), prefix(p) {}
        protected:
            das_hash_map<string, string> & rename;
            // can_shadow names are semantic (an ECS resolves the component by the
            // argument name) - never renamed; colliding sites decline instead
            das_hash_set<string> & canShadowArgs;
            string prefix;
            virtual bool canVisitQuoteSubexpression ( const ExprQuote * ) override { return false; }
            void renameVar ( const string & name, const string & aka ) {
                if ( rename.find(name)==rename.end() ) rename[name] = joinInlineName(prefix, name);
                if ( !aka.empty() && rename.find(aka)==rename.end() ) rename[aka] = joinInlineName(prefix, name);
            }
            virtual void preVisitLet ( const ExprLet * let, const Variable * var, bool last ) override {
                ConstVisitor::preVisitLet(let, var, last);
                renameVar(var->name, var->aka);
            }
            virtual void preVisit ( const ExprFor * expr ) override {
                ConstVisitor::preVisit(expr);
                for ( auto & var : expr->iteratorVariables ) renameVar(var->name, var->aka);
            }
            // block-literal arguments rename too: after the splice they sit in the caller's
            // scope chain, and an unrenamed argument could shadow a caller local (an error)
            virtual void preVisitBlockArgument ( const ExprBlock * block, const Variable * var, bool lastArg ) override {
                ConstVisitor::preVisitBlockArgument(block, var, lastArg);
                // a plain argument must rename: after the splice it can shadow a caller-side
                // name, which is 30701. a can_shadow argument keeps its (semantic) name.
                if ( var->can_shadow ) {
                    canShadowArgs.insert(var->name);
                    if ( !var->aka.empty() ) canShadowArgs.insert(var->aka);
                    return;
                }
                renameVar(var->name, var->aka);
            }
        };

        class InlineBodyRewriter : public Visitor {
        public:
            InlineBodyRewriter ( das_hash_map<Variable *, ArgSub> & ps, das_hash_map<string, string> & rn,
                const LineInfo & at, bool clearUnsafe )
                : paramSub(ps), rename(rn), tempAt(at), clearUserUnsafe(clearUnsafe) {}
        protected:
            das_hash_map<Variable *, ArgSub> & paramSub;    // keyed by ORIGINAL callee param
            das_hash_map<string, string> & rename;
            LineInfo tempAt;                // call site location for manufactured temp reads
            bool clearUserUnsafe = false;   // splicing a function callee (not an invoke-block literal)
            enum class DeclKind {
                Renamed,        // renamed within its scope
                KeepsName,      // a can_shadow argument keeps its semantic name - and shields it from outer renamed declarations
            };
            das_hash_map<string, vector<DeclKind>> activeDecl;  // scope gate for the name-based rename: per-name stack, innermost wins
            vector<vector<string>> declFrames { {} };
            void activateDecl ( const string & name, DeclKind kind ) {
                activeDecl[name].push_back(kind);
                declFrames.back().push_back(name);
            }
            void pushDeclFrame () { declFrames.emplace_back(); }
            void popDeclFrame () {
                for ( auto & n : declFrames.back() ) activeDecl[n].pop_back();
                declFrames.pop_back();
            }
            bool renameActive ( const string & name ) const {
                auto it = activeDecl.find(name);
                return it!=activeDecl.end() && !it->second.empty() && it->second.back()==DeclKind::Renamed;
            }
            virtual bool canVisitQuoteSubexpression ( ExprQuote * ) override { return false; }
            virtual void preVisitExpression ( Expression * expr ) override {
                Visitor::preVisitExpression(expr);
                // keep the CALLER module's unsafe accounting unchanged - the callee's module
                // already accounted, and callee-origin unsafe stays authorized via alwaysSafe
                if ( clearUserUnsafe ) expr->userSaidItsSafe = false;
            }
            virtual ExpressionPtr visit ( ExprVar * expr ) override {
                // a cloned ExprVar still points at the ORIGINAL callee variable - param matching is exact
                if ( expr->variable ) {
                    auto it = paramSub.find(expr->variable);
                    if ( it != paramSub.end() ) {
                        auto & sub = it->second;
                        ExprVar * read = nullptr;
                        if ( sub.temp ) {
                            read = makeLocalRead(tempAt, sub.temp);
                        } else {
                            Expression * res = cloneTyped(sub.substitute);
                            if ( !res->rtti_isVar() ) return res;
                            read = static_cast<ExprVar *>(res);
                            if ( expr->alwaysSafe ) read->alwaysSafe = true;
                        }
                        read->type->constant |= expr->type->constant;
                        return read;
                    }
                }
                auto rit = rename.find(expr->name);
                if ( rit != rename.end() && renameActive(expr->name) ) {
                    expr->name = rit->second;
                }
                return Visitor::visit(expr);
            }
            virtual ExpressionPtr visit ( ExprRef2Value * expr ) override {
                auto sub = expr->subexpr;
                if ( sub->rtti_isTypeDecl() && sub->type ) {
                    if ( auto zero = makeTypeWitnessZero(expr->at, sub->type) ) return zero;
                    return Visitor::visit(expr);
                }
                if ( sub->type && !sub->type->isRef() ) return sub;
                if ( sub->type ) {
                    expr->type = new TypeDecl(*sub->type);
                    expr->type->ref = false;
                }
                return Visitor::visit(expr);
            }
            virtual void preVisitLet ( ExprLet * let, const VariablePtr & var, bool last ) override {
                Visitor::preVisitLet(let, var, last);
                auto rit = rename.find(var->name);
                if ( rit != rename.end() ) { activateDecl(var->name, DeclKind::Renamed); var->name = rit->second; }
                if ( !var->aka.empty() ) {
                    auto ait = rename.find(var->aka);
                    if ( ait != rename.end() ) { activateDecl(var->aka, DeclKind::Renamed); var->aka = ait->second; }
                }
                // a compiled callee's returned local may alias the CMRES slot (allocateStack) -
                // stale in the caller's frame; present virgin state, the caller re-derives
                var->aliasCMRES = false;
            }
            virtual void preVisit ( ExprFor * expr ) override {
                Visitor::preVisit(expr);
                pushDeclFrame();
                for ( size_t i=0, is=expr->iterators.size(); i!=is; ++i ) {
                    auto rit = rename.find(expr->iterators[i]);
                    if ( rit != rename.end() ) { activateDecl(expr->iterators[i], DeclKind::Renamed); expr->iterators[i] = rit->second; }
                }
                for ( auto & var : expr->iteratorVariables ) {
                    auto rit = rename.find(var->name);
                    if ( rit != rename.end() ) var->name = rit->second;
                }
            }
            // src/ast/ARCHITECTURE_INLINE.md#inline-loop-source-argument
            virtual ExpressionPtr visit ( ExprFor * expr ) override {
                popDeclFrame();
                for ( size_t i=0, is=das::min(expr->iteratorVariables.size(), expr->sources.size()); i!=is; ++i ) {
                    auto & var = expr->iteratorVariables[i];
                    auto & source = expr->sources[i];
                    var->loop_source = source;
                    if ( source->rtti_isMakeArray() && source->type && var->type ) var->type->constant = source->type->constant;
                }
                return Visitor::visit(expr);
            }
            virtual void preVisit ( ExprBlock * block ) override {
                Visitor::preVisit(block);
                pushDeclFrame();
            }
            virtual ExpressionPtr visit ( ExprBlock * block ) override {
                popDeclFrame();
                return Visitor::visit(block);
            }
            // src/ast/ARCHITECTURE_INLINE.md#inline-reinterpret-load
            virtual ExpressionPtr visit ( ExprCast * expr ) override {
                if ( expr->type && expr->subexpr->type ) expr->type->ref = expr->subexpr->type->ref;
                return Visitor::visit(expr);
            }
            virtual ExpressionPtr visit ( ExprMakeBlock * expr ) override {
                expr->type = static_cast<ExprBlock *>(expr->block)->makeBlockType();
                return Visitor::visit(expr);
            }
            virtual void preVisitBlockArgument ( ExprBlock * block, const VariablePtr & var, bool lastArg ) override {
                Visitor::preVisitBlockArgument(block, var, lastArg);
                if ( !block->annotations.empty() && !var->isAccessUnused() ) var->marked_used = true;
                // the rename map is name-keyed and cannot tell a can_shadow argument from a
                // renamable local - the flag on the variable can
                if ( var->can_shadow ) {
                    activateDecl(var->name, DeclKind::KeepsName);
                    if ( !var->aka.empty() ) activateDecl(var->aka, DeclKind::KeepsName);
                    return;
                }
                auto rit = rename.find(var->name);
                if ( rit != rename.end() ) { activateDecl(var->name, DeclKind::Renamed); var->name = rit->second; }
                else { activateDecl(var->name, DeclKind::KeepsName); }
                if ( !var->aka.empty() ) {
                    auto ait = rename.find(var->aka);
                    if ( ait != rename.end() ) { activateDecl(var->aka, DeclKind::Renamed); var->aka = ait->second; }
                    else { activateDecl(var->aka, DeclKind::KeepsName); }
                }
            }
        };

        // attribution only: stack traces and at-keyed macros read the splice as the call
        // site; liveness gating uses frame positions (LocalVariableInfo::openPos). runs
        // BEFORE InlineBodyRewriter so substituted caller expressions keep their own at
        class SpliceAtStamp : public Visitor {
        public:
            SpliceAtStamp ( const LineInfo & at ) : callAt(at) {}
            LineInfo callAt;
            bool markGenerated = true;
        protected:
            virtual bool canVisitQuoteSubexpression ( ExprQuote * ) override { return false; }
            virtual void preVisitExpression ( Expression * expr ) override {
                Visitor::preVisitExpression(expr);
                expr->at = callAt;
                // a spliced clone is compiler-inserted: the original body is linted at its
                // definition, and at-keyed macros must not re-analyze the copy (the stamp
                // makes it look host-authored, defeating their foreign-file heuristics).
                // temp INITS are exempt - they are caller-authored argument/prefix
                // expressions merely relocated, and marking them would hide lint findings
                // on user code
                if ( markGenerated ) expr->generated = true;
            }
        };

        // ----- statement anchors (same scheme as the CSE prescan) -----

        // where a splice inserts its manufactured statements (arg/result temps, the body)
        struct StmtAnchor {
            ExprBlock * block = nullptr;    // the statement list hosting the site
            int         index = -1;         // the site's statement position in block->list at collect time
        };

        enum class SiteKind {
            MustCall,   // call to an [inline] function: fail-closed contract, errors
            AutoCall,   // call with a block-literal argument: best-effort, silent declines
            InvokeBlock // invoke of a block literal (direct or let-bound): best-effort, inlines the block
        };

        struct PlannedSite {
            Expression * callLike = nullptr;    // ExprCall or ExprInvoke
            Expression * stmt = nullptr;        // the anchored statement: anchor.block->list[anchor.index] at collect time
            StmtAnchor  anchor;
            SiteKind    kind = SiteKind::MustCall;
            string      withModule;             // innermost `with (module ...)` at the site
            bool        slotsHeld = false;
        };

        // src/ast/ARCHITECTURE_EFFECTS.md#macro-owned-shape
        bool isAnnotated ( Function * fn, bool ignoreUnsafeDeref, string & why ) {
            auto annotation = macroAnnotation(fn, ignoreUnsafeDeref);
            if ( annotation ) why = "annotated function [" + annotation->name + "]";
            return annotation!=nullptr;
        }

        // ----- auto-inline budget (heuristic plain-call candidacy) -----

        struct BodyCost {
            int     nodes = 0;
            bool    hasLoop = false;
            int64_t stackBytes = 0;     // sum of local let sizes - the frame the body owns
            int     statements = 0;
        };

        BodyCost bodyCost ( Expression * body, bool withStack = false ) {
            BodyCost bc;
            das_hash_map<Structure *, uint64_t> structSizes;
            lookupExpressions(body, [&](const Expression * e) {
                bc.nodes ++;
                if ( e->rtti_isFor() || e->rtti_isWhile() ) bc.hasLoop = true;
                if ( e->rtti_isBlock() ) bc.statements += int(static_cast<const ExprBlock *>(e)->list.size());
                if ( withStack && e->rtti_isLet() ) {
                    auto let = static_cast<const ExprLet *>(e);
                    for ( auto & v : let->variables ) {
                        if ( v->type && !v->type->isAutoOrAlias() ) bc.stackBytes += v->type->getSizeOf64(structSizes);
                    }
                }
            });
            return bc;
        }

        constexpr int64_t AUTO_INLINE_CALLEE_STACK_BYTES  = 512;
        constexpr int64_t AUTO_INLINE_CALLER_FRAME_BYTES  = 4096;
        constexpr int64_t AUTO_INLINE_HELD_BYTES          = 64;
        constexpr int64_t RETURN_FLAG_SLOT_BYTES          = 16;

        int64_t slotBytes ( const TypeDecl * type ) {
            if ( !type || type->isAutoOrAlias() ) return 0;
            int64_t size = type->ref ? int64_t(sizeof(void *)) : int64_t(type->getSizeOf64());
            return (size + 15) & ~int64_t(15);
        }

        // src/ast/ARCHITECTURE_EFFECTS.md#held-frame-slots
        int64_t nodeSlotBytes ( const Expression * e, bool splicedOnly = false ) {
            if ( e->rtti_isMakeBlock() && !splicedOnly ) return int64_t(sizeof(Block) + sizeof(BlockArguments));
            if ( !e->rtti_isLet() ) return 0;
            int64_t bytes = 0;
            for ( auto & v : static_cast<const ExprLet *>(e)->variables ) {
                if ( !splicedOnly || v->name.compare(0, strlen(INLINE_TEMP_PREFIX), INLINE_TEMP_PREFIX)==0 ) bytes += slotBytes(v->type);
            }
            return bytes;
        }

        // best-effort candidacy config; caches live one patch round - splices change bodies
        struct AutoInlineCfg {
            bool blockLiterals = false;     // block-literal call sites + invoke-block sites
            bool functions = false;         // heuristic tier over plain calls (auto_inline_functions)
            bool collectingCaller = false;
            int  budget = 64;               // heuristic node budget (auto_inline_cost)
            int  unrollBudget = 0;
            bool unrollFull = false;        // loop_unroll_full
            Module * thisModule = nullptr;  // heuristic tier is same-module-only
            das_hash_map<Function *, string> * budgetCache = nullptr;   // why a body is over the budget; empty when it fits
            das_hash_map<Function *, bool> * blockBudgetCache = nullptr;
            das_hash_set<Function *> * budgetExempt = nullptr;  // private, referenced exactly once: moves, not duplicates
            das_hash_set<Function *> * overBudgetLogged = nullptr;
        };

        // src/ast/ARCHITECTURE_INLINE_PASS.md#over-budget-log
        string overBudgetReason ( Function * fn, const AutoInlineCfg & cfg ) {
            BodyCost bc = bodyCost(fn->body, true);
            if ( bc.hasLoop ) return "has a loop";      // a loop's runtime dwarfs the call overhead
            if ( bc.nodes > cfg.budget ) {
                return to_string(bc.nodes) + " nodes, budget " + to_string(cfg.budget) + " (auto_inline_cost)";
            }
            if ( bc.stackBytes > AUTO_INLINE_CALLEE_STACK_BYTES ) {
                return to_string(bc.stackBytes) + " bytes of locals, limit " + to_string(AUTO_INLINE_CALLEE_STACK_BYTES);
            }
            return "";
        }

        bool fitsAutoInlineBudget ( Function * fn, const AutoInlineCfg & cfg ) {
            if ( fn->tryInline ) return true;
            if ( cfg.budgetExempt && cfg.budgetExempt->find(fn)!=cfg.budgetExempt->end() ) return true;
            if ( !cfg.budgetCache ) return false;
            auto it = cfg.budgetCache->find(fn);
            if ( it == cfg.budgetCache->end() ) it = cfg.budgetCache->emplace(fn, overBudgetReason(fn, cfg)).first;
            return it->second.empty();
        }

        Variable * firstEvaluatedVariable ( ExprBlock * body, bool pastGenerated = false );

        // src/ast/ARCHITECTURE_INLINE.md#inline-forwarding-body
        bool forwardsParameter ( Function * fn ) {
            if ( !fn->body || !fn->body->rtti_isBlock() ) return false;
            auto var = firstEvaluatedVariable(static_cast<ExprBlock *>(fn->body), true);
            if ( !var ) return false;
            for ( auto & arg : fn->arguments ) {
                if ( arg==var ) return true;
            }
            return false;
        }

        bool autoCandidateFn ( Function * fn, const AutoInlineCfg & cfg ) {
            if ( !fn || fn->mustInline || fn->builtIn ) return false;
            if ( !fn->body || fn->isTemplate ) return false;
            if ( fn->neverInline ) return false;
            if ( fn->generated ) return false;
            if ( fn->tryInline ) return cfg.blockLiterals;
            if ( !cfg.functions ) return false;
            if ( fn->module != cfg.thisModule ) return false;
            return true;
        }

        bool autoEligibleFn ( Function * fn, const AutoInlineCfg & cfg ) {
            return autoCandidateFn(fn, cfg) && fitsAutoInlineBudget(fn, cfg);
        }

        bool fitsBlockLiteralBudget ( Function * fn, const AutoInlineCfg & cfg ) {
            if ( !cfg.blockBudgetCache || fn->tryInline ) return true;
            if ( cfg.budgetExempt && cfg.budgetExempt->find(fn)!=cfg.budgetExempt->end() ) return true;
            auto it = cfg.blockBudgetCache->find(fn);
            if ( it != cfg.blockBudgetCache->end() ) return it->second;
            bool ok = bodyCost(fn->body).nodes <= cfg.budget;
            (*cfg.blockBudgetCache)[fn] = ok;
            return ok;
        }

        // src/ast/ARCHITECTURE_LITERAL_MOVE.md#heap-literal-argument
        bool passesHeapLiteral ( const ExprCall * call ) {
            for ( auto & a : call->arguments ) {
                if ( !a->rtti_isMakeArray() || a->rtti_isMakeTuple() ) continue;
                if ( static_cast<const ExprMakeArray *>(a)->makeArrayOnHeap ) return true;
            }
            return false;
        }

        ExprCall * stackArrayHeader ( Expression * init ) {
            if ( !init->rtti_isCall() ) return nullptr;
            auto call = static_cast<ExprCall *>(init);
            return call->func && call->func->isBuiltinGenericInstance("to_array_temp")
                && call->arguments[0]->rtti_isMakeArray() ? call : nullptr;
        }

        bool passesBlockLiteral ( const Expression * callLike ) {
            if ( !callLike->rtti_isCall() ) return false;
            for ( auto & a : static_cast<const ExprCall *>(callLike)->arguments ) {
                if ( a->rtti_isMakeBlock() ) return true;
            }
            return false;
        }

        // the func behind a call-like splice edge: a direct call or an ExprOp1/2/3 site.
        // rtti_isOp2 is true for copy/move/clone too - their func never passes the
        // eligibility gates, so the over-approximation is harmless
        Function * callLikeFunc ( const Expression * expr ) {
            if ( expr->rtti_isCall() ) return static_cast<const ExprCall *>(expr)->func;
            if ( expr->rtti_isOp1() || expr->rtti_isOp2() || expr->rtti_isOp3() ) {
                return static_cast<const ExprCallFunc *>(expr)->func;
            }
            return nullptr;
        }

        // src/ast/ARCHITECTURE_EFFECTS.md#collecting-caller
        bool argumentMayCollect ( const Expression * callLike ) {
            bool may = false;
            lookupExpressions(callLike, [&](const Expression * e) {
                if ( e==callLike ) return;
                auto fn = callLikeFunc(e);
                may |= fn ? fn->needCallerStackFrame : e->rtti_isInvoke();
            });
            return may;
        }

        bool autoEligibleCall ( const ExprCall * call, const AutoInlineCfg & cfg ) {
            if ( !call->func || call->func->mustInline || call->func->builtIn ) return false;
            if ( !call->func->body || call->func->isTemplate ) return false;
            if ( call->func->neverInline ) return false;    // explicit opt-out, both tiers
            if ( passesHeapLiteral(call) ) return false;
            if ( cfg.blockLiterals && passesBlockLiteral(call) ) {
                return fitsBlockLiteralBudget(call->func, cfg);
            }
            if ( cfg.collectingCaller && !argumentMayCollect(call) ) return false;
            return autoEligibleFn(call->func, cfg);
        }

        bool autoEligibleOp ( const ExprCallFunc * op, const AutoInlineCfg & cfg ) {
            if ( cfg.collectingCaller && !argumentMayCollect(op) ) return false;
            return autoEligibleFn(op->func, cfg);
        }

        struct PlannedLoop {
            ExprFor *   loop = nullptr;
            ExprBlock * block = nullptr;
        };

        constexpr uint64_t UNROLL_ANNOTATION_MAX_PASSES = 256;

        template <typename RangeT, typename ValueT>
        bool rangePassValues ( const LineInfo & at, vec4f bounds, Type valueType, uint64_t maxPasses, vector<ExpressionPtr> & values ) {
            auto r = cast<RangeT>::to(bounds);
            if ( r.from >= r.to ) return true;
            uint64_t count = uint64_t(r.to) - uint64_t(r.from);
            if ( count > maxPasses ) return false;
            for ( uint64_t i=0; i!=count; ++i ) {
                auto type = new TypeDecl(valueType, at);
                type->constant = true;
                values.push_back(makeTypedConst(at, type, cast<ValueT>::from(ValueT(uint64_t(r.from) + i))));
            }
            return true;
        }

        // src/ast/ARCHITECTURE_INLINE_PASS.md#loop-unroll
        bool loopPassValues ( ExprFor * loop, uint64_t maxPasses, vector<ExpressionPtr> & values, bool & constantValues ) {
            if ( loop->sources.size()!=1 || loop->iteratorVariables.size()!=1 ) return false;
            Expression * src = loop->sources[0];
            Variable * var = loop->iteratorVariables[0];
            if ( !src->type || !var->type ) return false;
            constantValues = true;
            if ( src->rtti_isConstant() ) {
                vec4f bounds = static_cast<ExprConst *>(src)->value;
                switch ( src->type->baseType ) {
                case Type::tRange:      return rangePassValues<range,int32_t>(src->at, bounds, Type::tInt, maxPasses, values);
                case Type::tURange:     return rangePassValues<urange,uint32_t>(src->at, bounds, Type::tUInt, maxPasses, values);
                case Type::tRange64:    return rangePassValues<range64,int64_t>(src->at, bounds, Type::tInt64, maxPasses, values);
                case Type::tURange64:   return rangePassValues<urange64,uint64_t>(src->at, bounds, Type::tUInt64, maxPasses, values);
                default:                return false;
                }
            }
            if ( !src->type->isFixedArray() || src->type->fixedDim<0 || uint64_t(src->type->fixedDim)>maxPasses ) return false;
            if ( src->rtti_isMakeArray() && !src->rtti_isMakeTuple() ) {
                auto literal = static_cast<ExprMakeArray *>(src);
                if ( literal->makeArrayOnHeap ) return false;
                for ( auto & value : literal->values ) {
                    if ( !value->rtti_isConstant() ) return false;
                }
                values.assign(literal->values.begin(), literal->values.end());
                return true;
            }
            if ( src->rtti_isVar() ) {
                constantValues = false;
                for ( int32_t i=0, is=src->type->fixedDim; i!=is; ++i ) {
                    auto indexType = new TypeDecl(Type::tInt, src->at);
                    indexType->constant = true;
                    auto array = cloneTyped(src);
                    array->isForLoopSource = false;
                    auto element = new ExprAt(src->at, array, makeTypedConst(src->at, indexType, cast<int32_t>::from(i)));
                    element->type = new TypeDecl(*var->type);
                    element->type->ref = true;
                    values.push_back(element);
                }
                return true;
            }
            return false;
        }

        bool bodyHas ( const Function * fn, bool (*isOne)(const Expression *) ) {
            bool found = false;
            lookupExpressions(fn->body, [&](const Expression * e) {
                found = found || isOne(e);
            });
            return found;
        }

        // src/ast/ARCHITECTURE_EFFECTS.md#hints-across-a-splice
        string annotationOnOneSide ( const Function * caller, const Function * callee, bool blockLiteral ) {
            auto only = [](const string & annotation, bool onCaller) {
                return annotation + " is on the " + (onCaller ? "caller" : "callee") + " only";
            };
            const string divisionHint = "unsafe_division_check", wideHint = "vec3_ldu";
            bool callerDivision = hasHint(caller, divisionHint);
            if ( callerDivision!=hasHint(callee, divisionHint) && bodyHas(callee, isCheckedDivision) ) {
                return only("hint(" + divisionHint + ")", callerDivision);
            }
            auto callerWide = hintState(caller, wideHint), calleeWide = hintState(callee, wideHint);
            if ( callerWide!=calleeWide && bodyHas(callee, isVec3InMemory) ) {
                bool oneIsOn = callerWide==HintState::on || calleeWide==HintState::on;
                return only("hint(" + wideHint + (oneIsOn ? ")" : " = false)"), callerWide==(oneIsOn ? HintState::on : HintState::off));
            }
            const string rangeHint = "unsafe_range_check";
            bool callerRange = hasHint(caller, rangeHint), calleeRange = hasHint(callee, rangeHint);
            if ( callee->tryInline ) {
                for ( const char * hint : { "strict_aliasing", "no_strict_aliasing" } ) {
                    if ( hasHint(caller, hint)!=hasHint(callee, hint) ) return only(string("hint(") + hint + ")", hasHint(caller, hint));
                }
                bool sameRange = callerRange==calleeRange;
                if ( (sameRange && caller->unsafeDeref==callee->unsafeDeref) || !bodyHas(callee, isCheckedAccess) ) return "";
                return sameRange ? only("[unsafe_deref]", caller->unsafeDeref) : only("hint(" + rangeHint + ")", callerRange);
            }
            auto hint = hintMissingFrom(caller, callee);
            if ( !hint.empty() ) return only("hint(" + hint + ")", false);
            if ( !blockLiteral ) hint = hintMissingFrom(callee, caller);
            else if ( callerRange && !calleeRange ) hint = rangeHint;
            return hint.empty() ? "" : only("hint(" + hint + ")", true);
        }

        // collects splice sites, each tagged with its (block, index) statement anchor
        class InlineCollect : public Visitor {
        public:
            InlineCollect ( const Function * caller, const AutoInlineCfg & cfg, TextWriter * log = nullptr )
                : cfg(cfg), callerMode(floatModeOf(caller)), logs(log) {}
            vector<PlannedSite> sites;      // in visit order: within a block, increasing index
            vector<PlannedLoop> loops;
            int64_t heldBytes = 0;
        protected:
            const AutoInlineCfg & cfg;
            FloatMode callerMode;
            int finallyDepth = 0;
            TextWriter * logs = nullptr;    // log_optimization sink; a degraded [inline] contract must be visible
            vector<StmtAnchor> blockStack;
            vector<string> withModules;     // enclosing module-flavored with scopes
            virtual bool canVisitQuoteSubexpression ( ExprQuote * ) override { return false; }
            virtual void preVisit ( ExprBlock * blk ) override {
                Visitor::preVisit(blk);
                blockStack.push_back(StmtAnchor{blk, -1});
                if ( !blk->finalList.empty() ) finallyDepth ++;
            }
            virtual ExpressionPtr visit ( ExprBlock * blk ) override {
                blockStack.pop_back();
                if ( !blk->finalList.empty() ) finallyDepth --;
                return Visitor::visit(blk);
            }
            virtual void preVisitExpression ( Expression * expr ) override {
                Visitor::preVisitExpression(expr);
                if ( finallyDepth ) heldBytes += nodeSlotBytes(expr, true);
            }
            virtual void preVisit ( ExprWith * expr ) override {
                Visitor::preVisit(expr);
                if ( expr->isModuleWith() ) withModules.push_back(expr->moduleName);
            }
            virtual ExpressionPtr visit ( ExprWith * expr ) override {
                if ( expr->isModuleWith() ) withModules.pop_back();
                return Visitor::visit(expr);
            }
            virtual void preVisitBlockExpression ( ExprBlock * block, Expression * expr ) override {
                Visitor::preVisitBlockExpression(block, expr);
                if ( !blockStack.empty() && blockStack.back().block==block ) blockStack.back().index++;
            }
            // src/ast/ARCHITECTURE_INLINE_PASS.md#loop-unroll
            virtual ExpressionPtr visit ( ExprFor * expr ) override {
                if ( cfg.unrollBudget>0 && !blockStack.empty() ) loops.push_back(PlannedLoop{expr, blockStack.back().block});
                return Visitor::visit(expr);
            }
            void plan ( Expression * expr, SiteKind kind ) {
                if ( auto callee = callLikeFunc(expr) ) {
                    if ( moduleNeverInlines(callee) ) {         // stays a plain call
                        if ( logs && (kind==SiteKind::MustCall || callee->tryInline) ) {
                            *logs << "INLINE  declined " << callee->name << " - `options never_inline` module " << callee->module->name << "\n";
                        }
                        return;
                    }
                    if ( floatModeKeepsCall(floatModeOf(callee), callerMode) ) {
                        if ( logs && (kind==SiteKind::MustCall || callee->tryInline) ) {
                            *logs << "INLINE  declined " << callee->name << " - module " << callee->module->name
                                << (callee->module->strictMath ? " has options strict_math and the caller does not\n"
                                    : " has options fast_math and the caller has options strict_math\n");
                        }
                        return;
                    }
                }
                // the anchoring statement is the innermost open block's CURRENT
                // statement - not the last statement any nested block visited
                // (an elif condition visits after the outer if's then-block)
                PlannedSite site;
                site.callLike = expr;
                site.kind = kind;
                if ( !withModules.empty() ) site.withModule = withModules.back();
                site.slotsHeld = finallyDepth > 0;
                if ( !blockStack.empty() && blockStack.back().index >= 0
                    && blockStack.back().index < int(blockStack.back().block->list.size()) ) {
                    site.anchor = blockStack.back();
                    site.stmt = site.anchor.block->list[site.anchor.index];
                }
                sites.push_back(site);
            }
            // src/ast/ARCHITECTURE_INLINE_PASS.md#over-budget-log
            void logOverBudget ( Function * fn ) {
                if ( !logs || !cfg.overBudgetLogged || !cfg.budgetCache || !autoCandidateFn(fn, cfg) ) return;
                auto verdict = cfg.budgetCache->find(fn);
                if ( verdict == cfg.budgetCache->end() || verdict->second.empty() ) return;
                if ( !cfg.overBudgetLogged->insert(fn).second ) return;
                *logs << "AUTO-INLINE OVER BUDGET " << fn->name << " at " << fn->at.describe()
                      << ": " << verdict->second << "\n";
            }
            void logNotPlanned ( ExprCallFunc * expr ) {
                auto fn = expr->func;
                if ( logs && cfg.collectingCaller && fn && fn->tryInline ) {
                    *logs << "AUTO-INLINE DECLINED at " << expr->at.describe() << ": " << fn->name
                          << ": the caller can collect the heap\n";
                }
                logOverBudget(fn);
            }
            virtual void preVisit ( ExprCall * expr ) override {
                Visitor::preVisit(expr);
                if ( expr->func && expr->func->mustInline ) {
                    plan(expr, SiteKind::MustCall);
                } else if ( autoEligibleCall(expr, cfg) ) {
                    plan(expr, SiteKind::AutoCall);
                } else {
                    logNotPlanned(expr);
                }
            }
            // operator-overload sites. dispatch is exact-typed, so these never fire
            // for ExprCopy/ExprMove/ExprClone (which derive from ExprOp2)
            void planOp ( ExprCallFunc * expr ) {
                if ( expr->func && expr->func->mustInline ) {
                    plan(expr, SiteKind::MustCall);
                } else if ( autoEligibleOp(expr, cfg) ) {
                    plan(expr, SiteKind::AutoCall);
                } else {
                    logNotPlanned(expr);
                }
            }
            virtual void preVisit ( ExprOp1 * expr ) override { Visitor::preVisit(expr); planOp(expr); }
            virtual void preVisit ( ExprOp2 * expr ) override { Visitor::preVisit(expr); planOp(expr); }
            virtual void preVisit ( ExprOp3 * expr ) override { Visitor::preVisit(expr); planOp(expr); }
            virtual void preVisit ( ExprInvoke * expr ) override {
                Visitor::preVisit(expr);
                if ( !cfg.blockLiterals || expr->isInvokeMethod || expr->arguments.empty() ) return;
                Expression * a0 = expr->arguments[0];
                if ( a0->rtti_isR2V() ) a0 = static_cast<ExprRef2Value *>(a0)->subexpr;
                if ( a0->rtti_isMakeBlock() || a0->rtti_isVar() ) plan(expr, SiteKind::InvokeBlock);  // a var arg0 traces via BlockBindingScan, or skips
            }
        };

        // let-bound block literals: a variable move-initialized from a literal and never
        // REBOUND still holds it at every invoke (an invoke writes its block argument but
        // cannot rebind the holder, so invoke arg0 reads don't disqualify). each binding
        // remembers its module-with scope: a literal must keep resolving where it was written
        struct BlockBinding {
            ExprMakeBlock * literal = nullptr;
            string          withModule;
            int             invokes = 0;
        };
        class BlockBindingScan : public Visitor {
        public:
            das_hash_map<Variable *, BlockBinding> binding;
            das_hash_set<Variable *> disq;
            das_hash_map<Variable *, int> invokes;
        protected:
            das_hash_set<Expression *> invokeArg0;
            vector<string> withModules;
            virtual bool canVisitQuoteSubexpression ( ExprQuote * ) override { return false; }
            virtual void preVisit ( ExprWith * expr ) override {
                Visitor::preVisit(expr);
                if ( expr->isModuleWith() ) withModules.push_back(expr->moduleName);
            }
            virtual ExpressionPtr visit ( ExprWith * expr ) override {
                if ( expr->isModuleWith() ) withModules.pop_back();
                return Visitor::visit(expr);
            }
            virtual void preVisitLet ( ExprLet * let, const VariablePtr & var, bool last ) override {
                Visitor::preVisitLet(let, var, last);
                if ( var->init && var->init->rtti_isMakeBlock() ) {
                    if ( binding.find(var)!=binding.end() ) disq.insert(var);  // paranoia: one binding only
                    binding[var] = BlockBinding{static_cast<ExprMakeBlock *>(var->init),
                        withModules.empty() ? string() : withModules.back()};
                }
            }
            virtual void preVisit ( ExprInvoke * expr ) override {
                Visitor::preVisit(expr);
                if ( expr->arguments.empty() ) return;
                Expression * a0 = expr->arguments[0];
                if ( a0->rtti_isR2V() ) a0 = static_cast<ExprRef2Value *>(a0)->subexpr;
                if ( a0->rtti_isVar() ) {
                    invokeArg0.insert(a0);
                    if ( auto var = static_cast<ExprVar *>(a0)->variable ) invokes[var] ++;
                }
            }
            virtual void preVisit ( ExprVar * expr ) override {
                Visitor::preVisit(expr);
                if ( expr->variable && expr->write
                    && invokeArg0.find(expr)==invokeArg0.end() ) disq.insert(expr->variable);
            }
        };

        // ----- eager-position and prefix analysis within one statement -----

        enum class EvalKind {
            Eager,          // evaluated exactly once, unconditionally
            Conditional,    // conditionally, with a lowering (&&, ||, ?:)
            Unlowerable,    // conditionally, without one (??, safe navigation)
        };

        // src/ast/ARCHITECTURE_INLINE.md#inline-assignment-order
        struct AssignmentOrder {
            AssignmentOrder ( Program * prog ) : oracle(prog) {}
            AssignmentBuildOracle oracle;
            Function * enclosing = nullptr;
            bool valueFirst ( ExprOp2 * op2 ) {
                if ( !op2->rtti_isCopy() && strcmp(op2->__rtti, "ExprMove")!=0 ) return false;
                return !oracle.buildsInDestination(enclosing, op2);
            }
        };

        // src/ast/ARCHITECTURE_INLINE.md#inline-assignment-order
        // children of `e` in evaluation order; an assignment's two sides follow it only
        // when `order` is given. statement kinds list only their same-statement
        // expressions (an if statement lists its condition; nested blocks anchor their
        // own statements)
        void childrenInEvalOrder ( Expression * e, vector<pair<Expression *,EvalKind>> & out,
                AssignmentOrder * order = nullptr ) {
            out.clear();
            if ( e->rtti_isOp3() ) {
                // a user-overloaded op3 evaluates as a call - every operand eager;
                // only the builtin form selects its arms lazily
                auto op3 = static_cast<ExprOp3 *>(e);
                EvalKind condArm = (!op3->func || op3->func->builtIn) ? EvalKind::Conditional : EvalKind::Eager;
                out.emplace_back(op3->subexpr, EvalKind::Eager);
                out.emplace_back(op3->left, condArm);
                out.emplace_back(op3->right, condArm);
            } else if ( e->rtti_isOp2() && order && order->valueFirst(static_cast<ExprOp2 *>(e)) ) {
                auto op2 = static_cast<ExprOp2 *>(e);
                out.emplace_back(op2->right, EvalKind::Eager);
                out.emplace_back(op2->left, EvalKind::Eager);
            } else if ( e->rtti_isOp2() ) {
                // &&/|| (and their &&=/||= assignment forms) short-circuit only in
                // builtin form - a user overload is a call
                auto op2 = static_cast<ExprOp2 *>(e);
                bool condRight = (op2->op=="&&" || op2->op=="||"
                        || op2->op=="&&=" || op2->op=="||=")
                    && isLanguageOperator(op2);
                out.emplace_back(op2->left, EvalKind::Eager);
                out.emplace_back(op2->right, condRight ? EvalKind::Conditional : EvalKind::Eager);
            } else if ( e->rtti_isNullCoalescing() ) {
                auto nc = static_cast<ExprNullCoalescing *>(e);
                out.emplace_back(nc->subexpr, EvalKind::Eager);
                out.emplace_back(nc->defaultValue, EvalKind::Unlowerable);
            } else if ( e->rtti_isField() || e->rtti_isSafeField() || e->rtti_isAsVariant()
                    || e->rtti_isIsVariant() || e->rtti_isSafeAsVariant() ) {
                out.emplace_back(static_cast<ExprField *>(e)->value, EvalKind::Eager);
            } else if ( e->rtti_isSafeAt() ) {
                auto sa = static_cast<ExprSafeAt *>(e);
                out.emplace_back(sa->subexpr, EvalKind::Eager);
                out.emplace_back(sa->index, EvalKind::Unlowerable);
            } else if ( e->rtti_isOp1() ) {
                out.emplace_back(static_cast<ExprOp1 *>(e)->subexpr, EvalKind::Eager);
            } else if ( e->rtti_isR2V() ) {
                out.emplace_back(static_cast<ExprRef2Value *>(e)->subexpr, EvalKind::Eager);
            } else if ( e->rtti_isStringBuilder() ) {
                auto sb = static_cast<ExprStringBuilder *>(e);
                for ( auto & a : sb->elements ) out.emplace_back(a, EvalKind::Eager);
            } else if ( e->rtti_isReturn() ) {
                auto r = static_cast<ExprReturn *>(e);
                if ( r->subexpr ) out.emplace_back(r->subexpr, EvalKind::Eager);
            } else if ( e->rtti_isLet() ) {
                auto let = static_cast<ExprLet *>(e);
                for ( auto & v : let->variables ) {
                    if ( v->init ) out.emplace_back(v->init, EvalKind::Eager);
                }
            } else if ( e->rtti_isIfThenElse() ) {
                out.emplace_back(static_cast<ExprIfThenElse *>(e)->cond, EvalKind::Eager);
            } else if ( e->rtti_isFor() ) {
                auto f = static_cast<ExprFor *>(e);
                for ( auto & s : f->sources ) out.emplace_back(s, EvalKind::Eager);
            } else if ( e->rtti_isWith() ) {
                auto wi = static_cast<ExprWith *>(e);
                if ( wi->with ) out.emplace_back(wi->with, EvalKind::Eager);
            } else if ( e->rtti_isAt() ) {
                auto at = static_cast<ExprAt *>(e);
                out.emplace_back(at->subexpr, EvalKind::Eager);
                out.emplace_back(at->index, EvalKind::Eager);
            } else if ( e->rtti_isCast() ) {
                out.emplace_back(static_cast<ExprCast *>(e)->subexpr, EvalKind::Eager);
            } else if ( e->rtti_isUnsafe() ) {
                out.emplace_back(static_cast<ExprUnsafe *>(e)->body, EvalKind::Eager);
            } else if ( e->rtti_isRef2Ptr() ) {
                out.emplace_back(static_cast<ExprRef2Ptr *>(e)->subexpr, EvalKind::Eager);
            } else if ( e->rtti_isPtr2Ref() ) {
                out.emplace_back(static_cast<ExprPtr2Ref *>(e)->subexpr, EvalKind::Eager);
            } else if ( e->rtti_isSwizzle() ) {
                out.emplace_back(static_cast<ExprSwizzle *>(e)->value, EvalKind::Eager);
            } else if ( e->rtti_isAscend() ) {
                out.emplace_back(static_cast<ExprAscend *>(e)->subexpr, EvalKind::Eager);
            } else if ( e->rtti_isMakeStruct() ) {
                for ( auto & fields : static_cast<ExprMakeStruct *>(e)->structs ) {
                    for ( auto & field : *fields ) out.emplace_back(field->value, EvalKind::Eager);
                }
            } else if ( e->rtti_isMakeVariant() ) {
                for ( auto & field : static_cast<ExprMakeVariant *>(e)->variants ) out.emplace_back(field->value, EvalKind::Eager);
            } else if ( e->rtti_isMakeArray() ) {
                for ( auto & v : static_cast<ExprMakeArray *>(e)->values ) out.emplace_back(v, EvalKind::Eager);
            } else if ( e->rtti_isCallLikeExpr() ) {
                auto & args = static_cast<ExprLooksLikeCall *>(e)->arguments;
                bool skipMethod = e->rtti_isInvoke() && static_cast<ExprInvoke *>(e)->isInvokeMethod;
                for ( size_t i=skipMethod, is=args.size(); i!=is; ++i ) out.emplace_back(args[i], EvalKind::Eager);
            }
        }

        template <typename Pred>
        bool everyOperand ( Expression * e, Pred && pred ) {
            vector<pair<Expression *,EvalKind>> kids;
            childrenInEvalOrder(e, kids);
            return all_of(kids.begin(), kids.end(), [&]( auto & kid ) { return pred(kid.first); });
        }

        // an lvalue chain whose root is a global variable, walked through field/index/cast views
        bool isGlobalRooted ( Expression * e ) {
            for ( ;; ) {
                if ( !e ) return false;
                if ( e->rtti_isVar() ) {
                    auto ev = static_cast<ExprVar *>(e);
                    return (ev->variable || ev->type) && ev->isGlobalVariable();
                }
                if ( e->rtti_isField() ) e = static_cast<ExprField *>(e)->value;
                else if ( e->rtti_isSafeField() ) e = static_cast<ExprSafeField *>(e)->value;
                else if ( e->rtti_isAsVariant() ) e = static_cast<ExprAsVariant *>(e)->value;
                else if ( e->rtti_isSafeAsVariant() ) e = static_cast<ExprSafeAsVariant *>(e)->value;
                else if ( e->rtti_isSwizzle() ) e = static_cast<ExprSwizzle *>(e)->value;
                else if ( e->rtti_isAt() ) e = static_cast<ExprAt *>(e)->subexpr;
                else if ( e->rtti_isSafeAt() ) e = static_cast<ExprSafeAt *>(e)->subexpr;
                else if ( e->rtti_isCast() ) e = static_cast<ExprCast *>(e)->subexpr;
                else if ( e->rtti_isR2V() ) e = static_cast<ExprRef2Value *>(e)->subexpr;
                else return false;
            }
        }

        // may this expression's evaluation move (earlier, later, or become conditional)?
        // node-level noSideEffects flags are stale at patch time; function sideEffectFlags
        // are fresh (buildAccessFlags runs right before the patch slot) - derive from the tree
        // src/ast/ARCHITECTURE_INLINE.md#inline-argument-after-sibling
        bool isReorderSafe ( Expression * e, bool stableGlobals = false, bool throughLiterals = false ) {
            auto safe = [&]( Expression * x ) { return isReorderSafe(x, stableGlobals, throughLiterals); };
            if ( !e ) return true;
            if ( e->rtti_isConstant() ) return true;
            if ( e->rtti_isMakeBlock() ) return true;   // making a block writes nothing (and
                                                        // hoisting one would copy a non-copyable)
            if ( e->rtti_isTypeDecl() ) return true;    // type<...> witness: a compile-time tag
            if ( e->rtti_isUnsafe() ) return safe(static_cast<ExprUnsafe *>(e)->body);
            if ( e->rtti_isVar() ) return true;     // lvalue: storage identity is stable - only the R2V load below is time-sensitive
            if ( e->rtti_isR2V() ) {
                auto sub = static_cast<ExprRef2Value *>(e)->subexpr;
                // the value can change mid-inline - snapshot it
                if ( !stableGlobals && isGlobalRooted(sub) ) return false;
                return safe(sub);
            }
            if ( e->rtti_isAt() && isMutatingIndex(static_cast<ExprAt *>(e)) ) return false;
            if ( throughLiterals && e->rtti_isStringBuilder() ) return everyOperand(e, safe);
            if ( throughLiterals && e->rtti_isMakeLocal() ) return !literalHasEffects(e) && everyOperand(e, safe);
            if ( auto literal = throughLiterals ? heapArrayLiteral(e) : nullptr ) return safe(literal);
            if ( e->rtti_isCallFunc() ) {
                auto fn = static_cast<ExprCallFunc *>(e)->func;
                if ( fn ? fn->hasObservableEffects() : e->rtti_isCall() ) return false;
            }
            bool known = e->rtti_isField() || e->rtti_isSafeField() || e->rtti_isAsVariant() || e->rtti_isSafeAsVariant()
                || e->rtti_isSwizzle() || e->rtti_isCast() || e->rtti_isAt() || e->rtti_isSafeAt() || e->rtti_isNullCoalescing()
                || e->rtti_isOp1() || e->rtti_isOp2() || e->rtti_isOp3() || e->rtti_isCall();
            return known && everyOperand(e, safe);
        }

        bool argumentHasEffect ( Expression * e ) {
            return !isReorderSafe(e, true);
        }

        // a callee that writes nothing (no var by-ref params, no external state, no
        // globals - accessGlobal does not split reads from writes - no invokes) cannot
        // invalidate anything an argument expression read
        bool calleeWriteFree ( Function * fn ) {
            return !fn->hasObservableEffects();
        }

        // the arguments and parameters of one splice site: a direct call binds the whole
        // argument list, an invoke binds arguments[1..] against the block's parameters
        struct SiteArgs {
            const vector<ExpressionPtr> *  args = nullptr;
            size_t                         ofs = 0;
            const vector<VariablePtr> *    params = nullptr;
            size_t count () const { return params->size(); }
            Expression * arg ( size_t i ) const { return (*args)[ofs+i]; }
            const VariablePtr & param ( size_t i ) const { return (*params)[i]; }
        };

        bool argReadsOnlyPrivateLocals ( Expression * e ) {
            if ( !e ) return true;
            if ( e->rtti_isConstant() || e->rtti_isTypeDecl() ) return true;
            if ( e->rtti_isVar() ) {
                auto v = static_cast<ExprVar *>(e);
                if ( !v->variable ) return false;
                if ( v->isGlobalVariable() ) return false;
                if ( v->variable->access_ref ) return false;    // address taken somewhere
                auto vt = v->variable->type;
                return !vt || !(vt->ref || vt->isRefType());
            }
            bool known = e->rtti_isR2V() || e->rtti_isCast() || e->rtti_isOp1() || e->rtti_isOp2() || e->rtti_isOp3() || e->rtti_isCall();
            return known && everyOperand(e, argReadsOnlyPrivateLocals);
        }

        // src/ast/ARCHITECTURE_INLINE.md#inline-loop-source-argument
        ExprMakeArray * stackLiteralForLoopSource ( Expression * arg, Variable * param, const ParamReadStats & stats,
                bool stableGlobals ) {
            auto literal = stackLoopLiteral(arg);
            bool onHeap = literal!=nullptr;
            if ( !literal && arg->rtti_isMakeArray() && !arg->rtti_isMakeTuple() ) literal = static_cast<ExprMakeArray *>(arg);
            if ( !literal || !literal->makeType || (!onHeap && literal->makeArrayOnHeap) ) return nullptr;
            auto reads = stats.readCount.find(param);
            if ( reads==stats.readCount.end() || reads->second!=1 ) return nullptr;
            if ( !stats.readAsLoopSource.count(param) || stats.readUnderLoop.count(param) ) return nullptr;
            for ( auto & value : literal->values ) {
                if ( value->rtti_isConstant() ) continue;
                if ( evaluationMayRaise(value) && (!stableGlobals || stats.loopMayNotRun.count(param)) ) return nullptr;
                if ( !isReorderSafe(value, stableGlobals) ) return nullptr;
                if ( !stableGlobals && !argReadsOnlyPrivateLocals(value) ) return nullptr;
            }
            auto stack = static_cast<ExprMakeArray *>(cloneTyped(literal));
            stack->isCallArgument = false;
            stack->isForLoopSource = true;
            if ( onHeap ) {
                stack->makeArrayOnHeap = false;
                stack->type = makeFixedArrayTypeDecl(int32_t(stack->values.size()), new TypeDecl(*stack->makeType));
            }
            return stack;
        }

        bool exprContains ( Expression * root, Expression * what ) {
            if ( root==what ) return true;
            vector<pair<Expression *,EvalKind>> kids;
            childrenInEvalOrder(root, kids);
            for ( auto & k : kids ) {
                if ( k.first && exprContains(k.first, what) ) return true;
            }
            return false;
        }

        // src/ast/ARCHITECTURE_INLINE.md#inline-unlisted-position
        Expression * unlistedHolderOf ( Expression * stmt, Expression * call ) {
            bool present = false, inNestedBlock = false;
            lookupExpressions(stmt, [&](const Expression * e) {
                if ( inNestedBlock ) return;
                present |= e==call;
                if ( !e->rtti_isBlock() ) return;
                lookupExpressions(e, [&](const Expression * nested) { inNestedBlock |= nested==call; });
            });
            if ( !present || inNestedBlock ) return nullptr;
            Expression * holder = stmt;
            vector<pair<Expression *,EvalKind>> kids;
            for ( ;; ) {
                childrenInEvalOrder(holder, kids);
                Expression * next = nullptr;
                for ( auto & k : kids ) {
                    if ( k.first && exprContains(k.first, call) ) { next = k.first; break; }
                }
                if ( !next ) return holder;
                holder = next;
            }
        }

        static bool isStaticAssert ( const Expression * expr ) {
            return strcmp(expr->__rtti, "ExprStaticAssert")==0;
        }

        static bool isPassedStaticAssert ( const Expression * expr ) {
            if ( !isStaticAssert(expr) ) return false;
            auto & args = static_cast<const ExprLooksLikeCall *>(expr)->arguments;
            return !args.empty() && args[0]->rtti_isConstant()
                && args[0]->type && args[0]->type->baseType==Type::tBool
                && static_cast<const ExprConstBool *>(args[0])->getValue();
        }

        // src/ast/ARCHITECTURE_INLINE.md#inline-unsafe-expression-graft
        ExprReturn * soleReturn ( ExprBlock * body, bool pastGenerated = false ) {
            for ( ;; ) {
                if ( !body->finalList.empty() ) return nullptr;
                Expression * only = nullptr;
                for ( auto & stmt : body->list ) {
                    if ( isPassedStaticAssert(stmt) ) continue;
                    if ( pastGenerated && stmt->generated ) continue;
                    if ( only ) return nullptr;
                    only = stmt;
                }
                if ( !only ) return nullptr;
                if ( only->rtti_isReturn() ) return static_cast<ExprReturn *>(only);
                if ( only->rtti_isUnsafe() ) only = static_cast<ExprUnsafe *>(only)->body;
                if ( !only || !only->rtti_isBlock() ) return nullptr;
                body = static_cast<ExprBlock *>(only);
                if ( body->isClosure ) return nullptr;
            }
        }

        // src/ast/ARCHITECTURE_INLINE.md#inline-parameter-read-first
        Variable * firstEvaluatedVariable ( ExprBlock * body, bool pastGenerated ) {
            auto ret = soleReturn(body, pastGenerated);
            if ( !ret || !ret->subexpr ) return nullptr;
            Expression * e = ret->subexpr;
            vector<pair<Expression *,EvalKind>> kids;
            while ( !e->rtti_isVar() ) {
                childrenInEvalOrder(e, kids);
                if ( kids.size()!=1 || !kids[0].first || e->rtti_isMakeStruct() ) return nullptr;
                e = kids[0].first;
            }
            return static_cast<ExprVar *>(e)->variable;
        }

        // src/ast/ARCHITECTURE_INLINE.md#inline-unsafe-expression-graft
        Expression * underCalleeUnsafe ( Function * callee, Expression * grafted, const LineInfo & at ) {
            if ( !callee || !callee->hasUnsafe || !grafted ) return grafted;
            auto wrap = new ExprUnsafe(at);
            wrap->body = grafted;
            wrap->generated = true;
            if ( grafted->type ) wrap->type = new TypeDecl(*grafted->type);
            return wrap;
        }

        enum class SitePosition { Eager, Conditional, NotFound, Unsupported };

        struct PathScan {
            vector<Expression *> conditionalOps;    // on the path, outermost LAST (pushed on unwind)
        };

        SitePosition findPath ( Expression * root, Expression * call, PathScan & scan ) {
            if ( root==call ) return SitePosition::Eager;
            vector<pair<Expression *,EvalKind>> kids;
            childrenInEvalOrder(root, kids);
            for ( auto & k : kids ) {
                if ( !k.first ) continue;
                if ( !exprContains(k.first, call) ) continue;
                auto sub = findPath(k.first, call, scan);
                if ( sub==SitePosition::NotFound || sub==SitePosition::Unsupported ) return sub;
                if ( k.second==EvalKind::Unlowerable ) return SitePosition::Unsupported;
                if ( k.second==EvalKind::Conditional ) {
                    scan.conditionalOps.push_back(root);
                    return SitePosition::Conditional;
                }
                return sub;
            }
            return SitePosition::NotFound;
        }

        bool returnAlwaysReads ( ExprBlock * body, Variable * param ) {
            auto ret = soleReturn(body);
            if ( !ret || !ret->subexpr ) return false;
            Expression * read = nullptr;
            lookupExpressions(ret->subexpr, [&]( const Expression * expr ) {
                if ( expr->rtti_isVar() && static_cast<const ExprVar *>(expr)->variable==param ) read = const_cast<Expression *>(expr);
            });
            PathScan scan;
            return read && findPath(ret->subexpr, read, scan)==SitePosition::Eager;
        }

        bool quietUpTo ( Expression * root, Expression * call, AssignmentOrder & order ) {
            if ( root==call ) return isReorderSafe(call, true, true);
            vector<pair<Expression *,EvalKind>> kids;
            childrenInEvalOrder(root, kids, &order);
            for ( auto & k : kids ) {
                if ( k.first && exprContains(k.first, call) ) {
                    bool literalActs = root->rtti_isMakeLocal() && literalHasEffects(root, k.first);
                    return !literalActs && quietUpTo(k.first, call, order);
                }
                if ( !isReorderSafe(k.first, true, true) ) return false;
            }
            return false;
        }

        // src/ast/ARCHITECTURE_INLINE.md#inline-statement-order
        bool passesConstructorEffect ( Expression * root, Expression * moved ) {
            if ( !root->rtti_isMakeStruct() ) return false;
            auto ctor = static_cast<ExprMakeStruct *>(root)->constructor;
            if ( !ctor ) return false;
            auto made = ctor->classParent || !ctor->body ? nullptr : soleReturn(static_cast<ExprBlock *>(ctor->body), true);
            bool writes = ctor->hasObservableEffects() && !(made && isReorderSafe(made->subexpr, true, true));
            bool completes = callCompletes(ctor) || (made && !evaluationMayRaise(made->subexpr));
            if ( !writes && completes ) return false;
            bool readsPrivate = moved->rtti_isCallLikeExpr() && everyOperand(moved, argReadsOnlyPrivateLocals);
            return (writes && !readsPrivate) || !isReorderSafe(moved) || evaluationMayRaise(moved);
        }

        // src/ast/ARCHITECTURE_INLINE.md#inline-statement-order
        bool collectSideEffectPrefix ( Expression * root, Expression * call, vector<Expression *> & prefix,
                AssignmentOrder & order ) {
            if ( root==call ) return true;
            vector<pair<Expression *,EvalKind>> kids;
            childrenInEvalOrder(root, kids, &order);
            auto next = find_if(kids.begin(), kids.end(), [&]( auto & k ) { return k.first && exprContains(k.first, call); });
            if ( next==kids.end() ) return true;
            if ( passesConstructorEffect(root, call) ) return false;
            bool quiet = quietUpTo(root, call, order);
            bool placesMustStay = root->rtti_isMakeLocal() && !quiet;
            size_t savedAbove = prefix.size();
            for ( auto k = kids.begin(); k!=next; ++k ) {
                auto e = k->first;
                if ( !e || e->rtti_isMakeBlock() ) continue;
                if ( placesMustStay && isPlace(e) ) return false;
                bool borrowed = e->type && !e->type->canCopy();
                bool fixed = borrowed ? everyOperand(e, argReadsOnlyPrivateLocals) : argReadsOnlyPrivateLocals(e);
                bool canStay = quiet || rootsInVar(e) || (fixed && !evaluationMayRaise(e));
                if ( !canStay || !isReorderSafe(e) ) prefix.push_back(e);
            }
            return collectSideEffectPrefix(next->first, call, prefix, order)
                && none_of(prefix.begin() + savedAbove, prefix.end(), [&]( auto saved ) { return passesConstructorEffect(root, saved); });
        }

        // shapes that always produce a fresh value, never a view of caller storage. a
        // ref-returning call types ref=true and binds a reference before reaching here; the
        // ternary derives from ExprCallFunc yet SELECTS an arm, so it yields a view
        bool isProvenRvalue ( Expression * e ) {
            e = peelCasts(e);
            if ( !e || e->rtti_isOp3() ) return false;
            return e->rtti_isCallFunc() || e->rtti_isInvoke()
                || e->rtti_isMakeStruct() || e->rtti_isMakeArray() || e->rtti_isMakeTuple()
                || e->rtti_isMakeVariant();
        }

        struct TempPolicies {
            bool relaxedPointerConst = false;
            bool unsafeTableLookup = false;
        };

        // manufactured `let/var name [&] = init`
        ExprLet * makeTemp ( const TempPolicies & tempPolicies, const LineInfo & at, const string & name, Expression * init,
                             bool isConst, bool isRef, bool viaMove ) {
            // a move from a CONST source is 30940: a block holder clone-initializes, a workhorse
            // copies, a proven rvalue moves unconst, anything else refuses
            bool moveFromConst = viaMove && init->type->constant;
            bool blockHolder = !isRef && init->type->isGoodBlockType();
            if ( moveFromConst && !blockHolder && !init->type->isWorkhorseType() ) {
                if ( !isProvenRvalue(init) ) return nullptr;
                init->type->constant = false;
                moveFromConst = false;
            }
            auto var = new Variable();
            var->name = name;
            var->at = at;
            var->generated = true;
            TypeDeclPtr autoT = new TypeDecl(Type::autoinfer, at);
            autoT->constant = isConst;
            autoT->removeConstant = !isConst;
            autoT->ref = isRef;
            const bool dropsTemporary = moveFromConst && isStringOrDistinctString(init->type);
            auto varT = inferLetInitType(autoT, init->type, dropsTemporary, tempPolicies.relaxedPointerConst);
            if ( !varT || varT->isVoid() ) return nullptr;
            var->type = varT;
            if ( !var->type->at.fileInfo ) var->type->at = at;
            var->type->sanitize();
            init->markNoDiscard();
            var->init = init;
            var->init_via_move = viaMove && !moveFromConst;
            var->init_via_clone = moveFromConst && blockHolder;
            if ( tempPolicies.unsafeTableLookup && !var->type->ref ) markSafeTableLookupInit(init);
            auto let = new ExprLet();
            let->at = at;
            // visibility stays closed until the init ran
            let->atInit = init->at;
            let->variables.push_back(var);
            return let;
        }

        // src/ast/ARCHITECTURE_LOOP_SOURCE.md#stack-array-argument
        ExprLet * moveLiteralToTemp ( const TempPolicies & tempPolicies, ExprCall * header, const LineInfo & at, const string & name ) {
            auto & literal = header->arguments[0];
            auto let = makeTemp(tempPolicies, at, name, literal, true, false, !literal->type->canCopy());
            if ( let ) literal = makeLocalRead(at, let->variables[0]);
            return let;
        }

        ExprLet * makeUninitDecl ( const LineInfo & at, const string & name, const TypeDecl * type ) {
            auto var = new Variable();
            var->name = name;
            var->at = at;
            var->generated = true;
            var->type = new TypeDecl(*type);
            if ( !var->type->at.fileInfo ) var->type->at = at;
            var->type->constant = false;
            var->type->ref = false;
            var->type->safeWhenUninitialized = true;    // assigned before any read by construction
            auto let = new ExprLet();
            let->at = at;
            let->variables.push_back(var);
            return let;
        }

        // a copy with top-level ref/const erased - the two flavors the splice machinery adapts
        gc_local<TypeDecl> stripConstRef ( const TypeDecl * t ) {
            auto c = new TypeDecl(*t);
            c->ref = false;
            c->constant = false;
            return gc_local<TypeDecl>(c);
        }

        // a by-value temp is a local, and a type that cannot be one (31020/30199) would make
        // an illegal local - refusing keeps the call a call, instead of erroring on a generated name
        bool tempTypeIsLocal ( Expression * init, bool ref, bool callerIsGenerator ) {
            if ( !init->type ) return true;
            // a block local is legal over a make-block only (30198), and not in a generator,
            // whose top-level locals lift into the capture structure where a block would dangle
            if ( init->type->isGoodBlockType() ) return init->rtti_isMakeBlock() && !callerIsGenerator;
            if ( ref ) return true;
            if ( !init->type->isLocal() ) return false;
            return init->type->canCopy() || init->type->canMove()
                || !init->type->hasNonTrivialCtor();
        }

        // ----- multi-return rewrite on the spliced clone -----
        // every function-level return in the CLONE becomes a result store (the standalone
        // callee keeps its shape). terminal returns (control after them is already
        // function exit) store in place, zero overhead:
        //      if (c) { return A } else { return B }   =>   if (c) { _res = A } else { _res = B }
        // any other shape stores through a generated `_inl<N>_ret : bool`:
        //      while (w) { if (d) { return B } }; return C
        //  =>  while (w) { if (d) { _res = B; _ret = true; break } }
        //      if (!_ret) { _res = C }
        // break unwinds block finallys and closes iterators exactly like return did, and
        // the store runs before the unwind. NO goto: a label would disqualify the whole
        // caller from CSE and DSE

        enum class RetExit { None, Maybe, FromInnerLoop, Always };

        struct ReturnStoreRewrite {
            ReturnStoreRewrite ( Variable * res, Variable * flag, Function * nf )
                : resVar(res), flagVar(flag), notFn(nf) {}
            Variable * resVar;
            Variable * flagVar;
            Function * notFn;
            bool flagUsed = false;
            void apply ( ExprBlock * body ) {
                if ( blockTerminal(body, true, false) ) {
                    rewriteTerminalBlock(body);
                } else {
                    flagUsed = true;
                    transformBlock(body, false);
                }
            }
            static bool hasEarlyReturnWithFinally ( ExprBlock * body ) {
                if ( blockTerminal(body, true, false) ) return false;
                return blockHasEarlyReturnWithFinally(body);
            }
            static bool stmtHasReturn ( Expression * s ) {
                if ( s->rtti_isReturn() ) return true;
                if ( s->rtti_isIfThenElse() ) {
                    auto ite = static_cast<ExprIfThenElse *>(s);
                    if ( stmtHasReturn(ite->if_true) ) return true;
                    return ite->if_false && stmtHasReturn(ite->if_false);
                }
                if ( s->rtti_isBlock() ) {
                    auto blk = static_cast<ExprBlock *>(s);
                    for ( auto & stmt : blk->list ) {
                        if ( stmtHasReturn(stmt) ) return true;
                    }
                    return false;
                }
                if ( s->rtti_isFor() ) {
                    auto f = static_cast<ExprFor *>(s);
                    return f->body && stmtHasReturn(f->body);
                }
                if ( s->rtti_isWhile() ) {
                    auto w = static_cast<ExprWhile *>(s);
                    return w->body && stmtHasReturn(w->body);
                }
                if ( s->rtti_isUnsafe() ) {
                    auto u = static_cast<ExprUnsafe *>(s);
                    return u->body && stmtHasReturn(u->body);
                }
                if ( s->rtti_isWith() ) {
                    auto w = static_cast<ExprWith *>(s);
                    return w->body && stmtHasReturn(w->body);
                }
                return false;   // block literals keep their returns - not ours
            }
            static bool stmtHasEarlyReturnWithFinally ( Expression * s ) {
                if ( s->rtti_isIfThenElse() ) {
                    auto ite = static_cast<ExprIfThenElse *>(s);
                    if ( stmtHasEarlyReturnWithFinally(ite->if_true) ) return true;
                    return ite->if_false && stmtHasEarlyReturnWithFinally(ite->if_false);
                }
                if ( s->rtti_isBlock() ) return blockHasEarlyReturnWithFinally(static_cast<ExprBlock *>(s));
                if ( s->rtti_isFor() ) {
                    auto f = static_cast<ExprFor *>(s);
                    return f->body && stmtHasEarlyReturnWithFinally(f->body);
                }
                if ( s->rtti_isWhile() ) {
                    auto w = static_cast<ExprWhile *>(s);
                    return w->body && stmtHasEarlyReturnWithFinally(w->body);
                }
                if ( s->rtti_isUnsafe() ) {
                    auto u = static_cast<ExprUnsafe *>(s);
                    return u->body && stmtHasEarlyReturnWithFinally(u->body);
                }
                if ( s->rtti_isWith() ) {
                    auto w = static_cast<ExprWith *>(s);
                    return w->body && stmtHasEarlyReturnWithFinally(w->body);
                }
                return false;
            }
            static bool blockHasEarlyReturnWithFinally ( ExprBlock * blk ) {
                auto & list = blk->list;
                for ( size_t i=0, n=list.size(); i!=n; ++i ) {
                    if ( !blk->finalList.empty() && i+1<n && stmtHasReturn(list[i]) ) return true;
                    if ( stmtHasEarlyReturnWithFinally(list[i]) ) return true;
                }
                return false;
            }
            // return x   =>   _res = x        return <- x   =>   _res <- x
            // a PROVEN copyable rvalue demotes the move to a copy (ExprMove rejects
            // rvalues, 30941); an unproven one keeps it - a wrong demote is 30950
            Expression * makeStore ( ExprReturn * ret ) const {
                if ( !resVar ) return ret->subexpr;         // void: keep the side effects, if any
                if ( !ret->subexpr ) return nullptr;        // defensive - infer rejects value-less returns
                bool storeAsCopy = ret->moveSemantics
                    && ret->subexpr->type
                    && !ret->subexpr->type->ref
                    && ret->subexpr->type->canCopy();
                if ( ret->moveSemantics && !storeAsCopy ) {
                    return makeMove(ret->at, makeLocalRead(ret->at, resVar), ret->subexpr);
                }
                return makeCopy(ret->at, makeLocalRead(ret->at, resVar), ret->subexpr);
            }
        protected:
            // ----- terminality prescan (read-only) -----
            static bool stmtTerminal ( Expression * stmt, bool tail, bool underLoop ) {  // every return under stmt already falls out of the function
                if ( stmt->rtti_isReturn() ) return tail && !underLoop;
                if ( stmt->rtti_isIfThenElse() ) {
                    auto ite = static_cast<ExprIfThenElse *>(stmt);
                    if ( !armTerminal(ite->if_true, tail, underLoop) ) return false;
                    if ( ite->if_false && !armTerminal(ite->if_false, tail, underLoop) ) return false;
                    return true;
                }
                if ( stmt->rtti_isBlock() ) {
                    return blockTerminal(static_cast<ExprBlock *>(stmt), tail, underLoop);
                }
                if ( stmt->rtti_isFor() ) {
                    auto f = static_cast<ExprFor *>(stmt);
                    return !f->body || stmtTerminal(f->body, false, true);
                }
                if ( stmt->rtti_isWhile() ) {
                    auto w = static_cast<ExprWhile *>(stmt);
                    return !w->body || stmtTerminal(w->body, false, true);
                }
                if ( stmt->rtti_isUnsafe() ) {
                    auto u = static_cast<ExprUnsafe *>(stmt);
                    return !u->body || stmtTerminal(u->body, tail, underLoop);
                }
                if ( stmt->rtti_isWith() ) {
                    auto w = static_cast<ExprWith *>(stmt);
                    return !w->body || stmtTerminal(w->body, tail, underLoop);
                }
                return true;    // no other statement kind hosts a function-level return (block literals keep theirs)
            }
            static bool armTerminal ( Expression * arm, bool tail, bool underLoop ) {    // same, for an if arm (may be a naked return)
                if ( arm->rtti_isReturn() ) return tail && !underLoop;
                return stmtTerminal(arm, tail, underLoop);
            }
            static bool blockTerminal ( ExprBlock * blk, bool tail, bool underLoop ) {  // same, for every statement of a block
                for ( size_t i=0, n=blk->list.size(); i!=n; ++i ) {
                    if ( !stmtTerminal(blk->list[i], tail && (i==n-1), underLoop) ) return false;
                }
                return true;
            }
            // ----- terminal tier: in-place stores -----
            // return X   =>   _res = X   in place (a bare void return just disappears)
            void rewriteTerminalBlock ( ExprBlock * blk ) {
                auto & list = blk->list;
                for ( size_t i=0; i<list.size(); ) {
                    if ( list[i]->rtti_isReturn() ) {
                        auto store = makeStore(static_cast<ExprReturn *>(list[i]));
                        if ( store ) { list[i] = store; ++i; }
                        else list.erase(list.begin()+i);    // bare void return
                        continue;
                    }
                    rewriteTerminalStmt(list[i]);
                    ++i;
                }
            }
            // a naked canonicalized arm: return X   =>   { _res = X }
            void rewriteTerminalArm ( ExpressionPtr & arm ) {
                if ( arm->rtti_isReturn() ) {
                    auto store = makeStore(static_cast<ExprReturn *>(arm));
                    auto blk = new ExprBlock();
                    blk->at = arm->at;
                    if ( store ) blk->list.push_back(store);
                    arm = blk;
                    return;
                }
                rewriteTerminalStmt(arm);
            }
            void rewriteTerminalStmt ( ExpressionPtr & slot ) {   // same, descending the statement shells
                Expression * s = slot;
                if ( s->rtti_isIfThenElse() ) {
                    auto ite = static_cast<ExprIfThenElse *>(s);
                    rewriteTerminalArm(ite->if_true);
                    if ( ite->if_false ) rewriteTerminalArm(ite->if_false);
                } else if ( s->rtti_isBlock() ) {
                    rewriteTerminalBlock(static_cast<ExprBlock *>(s));
                } else if ( s->rtti_isUnsafe() ) {
                    auto u = static_cast<ExprUnsafe *>(s);
                    if ( u->body ) rewriteTerminalStmt(u->body);
                } else if ( s->rtti_isWith() ) {
                    auto w = static_cast<ExprWith *>(s);
                    if ( w->body ) rewriteTerminalStmt(w->body);
                }
                // loops hold no returns here (terminality proved it) - nothing to descend for
            }
            // ----- flag tier -----
            Expression * flagRead ( const LineInfo & at ) const {
                return makeLocalRead(at, flagVar);
            }
            Expression * flagSet ( const LineInfo & at ) const {
                return makeCopy(at, makeLocalRead(at, flagVar), makeConstBool(at, true));
            }
            // in a loop:  S_ret; REST   =>   S_ret'; if (_ret) { break }; REST
            // elsewhere:  S_ret; TAIL   =>   S_ret'; if (!_ret) { TAIL }
            RetExit transformBlock ( ExprBlock * blk, bool inLoop ) {
                auto & list = blk->list;
                RetExit overall = RetExit::None;
                for ( size_t i=0; i<list.size(); ++i ) {
                    RetExit exitKind = transformStmt(list[i], inLoop);
                    if ( exitKind==RetExit::Always ) {
                        list.resize(i+1);   // anything after is dead
                        return RetExit::Always;
                    }
                    if ( exitKind==RetExit::None ) continue;
                    overall = RetExit::Maybe;
                    if ( inLoop ) {
                        // the returning paths of any other statement already broke out of this loop
                        if ( exitKind!=RetExit::FromInnerLoop ) continue;
                        auto brkBlk = new ExprBlock();
                        brkBlk->at = list[i]->at;
                        brkBlk->list.push_back(new ExprBreak(list[i]->at));
                        list.insert(list.begin()+i+1,
                            makeIf(list[i]->at, flagRead(list[i]->at), brkBlk, nullptr));
                        ++i;    // past the guard
                        continue;
                    }
                    if ( i+1 >= list.size() ) break;
                    // non-loop level: the tail runs only when no return fired
                    auto tailBlk = new ExprBlock();
                    tailBlk->at = list[i+1]->at;
                    tailBlk->list.assign(list.begin()+i+1, list.end());
                    list.resize(i+1);
                    RetExit tailExit = transformBlock(tailBlk, false);
                    list.push_back(makeIf(tailBlk->at,
                        makeNot(tailBlk->at, notFn, flagRead(tailBlk->at)), tailBlk, nullptr));
                    // flagged paths returned, and an always-returning tail covers the rest
                    return tailExit==RetExit::Always ? RetExit::Always : RetExit::Maybe;
                }
                return overall;
            }
            RetExit transformArm ( ExpressionPtr & arm, bool inLoop ) {   // same, re-blocking a naked arm first
                if ( arm->rtti_isReturn() ) {   // naked canonicalized arm - re-block and retry
                    auto blk = new ExprBlock();
                    blk->at = arm->at;
                    blk->list.push_back(arm);
                    arm = blk;
                }
                return transformStmt(arm, inLoop);
            }
            // return X   =>   { _res = X; _ret = true; (break when in a loop) }
            RetExit transformStmt ( ExpressionPtr & slot, bool inLoop ) {
                Expression * s = slot;
                if ( s->rtti_isReturn() ) {
                    auto ret = static_cast<ExprReturn *>(s);
                    auto blk = new ExprBlock();
                    blk->at = ret->at;
                    if ( auto store = makeStore(ret) ) blk->list.push_back(store);
                    blk->list.push_back(flagSet(ret->at));
                    if ( inLoop ) blk->list.push_back(new ExprBreak(ret->at));
                    slot = blk;
                    return RetExit::Always;
                }
                if ( s->rtti_isIfThenElse() ) {
                    auto ite = static_cast<ExprIfThenElse *>(s);
                    RetExit a = transformArm(ite->if_true, inLoop);
                    RetExit b = ite->if_false ? transformArm(ite->if_false, inLoop) : RetExit::None;
                    if ( a==RetExit::Always && ite->if_false && b==RetExit::Always ) return RetExit::Always;
                    if ( a==RetExit::FromInnerLoop || b==RetExit::FromInnerLoop ) return RetExit::FromInnerLoop;
                    if ( a!=RetExit::None || b!=RetExit::None ) return RetExit::Maybe;
                    return RetExit::None;
                }
                if ( s->rtti_isBlock() ) {
                    return transformBlock(static_cast<ExprBlock *>(s), inLoop);
                }
                if ( s->rtti_isFor() ) {
                    auto f = static_cast<ExprFor *>(s);
                    if ( f->body && f->body->rtti_isBlock() ) {
                        if ( transformBlock(static_cast<ExprBlock *>(f->body), true)!=RetExit::None ) {
                            return RetExit::FromInnerLoop;  // may have exited via a flagged break
                        }
                    }
                    return RetExit::None;
                }
                if ( s->rtti_isWhile() ) {
                    auto w = static_cast<ExprWhile *>(s);
                    if ( w->body && w->body->rtti_isBlock() ) {
                        if ( transformBlock(static_cast<ExprBlock *>(w->body), true)!=RetExit::None ) {
                            return RetExit::FromInnerLoop;
                        }
                    }
                    return RetExit::None;
                }
                if ( s->rtti_isUnsafe() ) {
                    auto u = static_cast<ExprUnsafe *>(s);
                    if ( u->body ) return transformStmt(u->body, inLoop);
                    return RetExit::None;
                }
                if ( s->rtti_isWith() ) {
                    auto w = static_cast<ExprWith *>(s);
                    if ( w->body ) return transformStmt(w->body, inLoop);
                    return RetExit::None;
                }
                return RetExit::None;
            }
        };

        // src/ast/ARCHITECTURE_INLINE.md#inline-trailing-return
        ExprReturn * trailingReturn ( ExprBlock * body ) {
            auto & list = body->list;
            if ( list.size()<2 || !body->finalList.empty() || !list.back()->rtti_isReturn() ) return nullptr;
            auto ret = static_cast<ExprReturn *>(list.back());
            if ( !ret->subexpr || ret->moveSemantics ) return nullptr;
            auto rt = ret->subexpr->type;
            if ( rt && rt->constant && rt->isRefType() && !isProvenRvalue(ret->subexpr) ) return nullptr;
            for ( size_t i=0, is=list.size()-1; i!=is; ++i ) {
                if ( list[i]->rtti_isLabel() || ReturnStoreRewrite::stmtHasReturn(list[i]) ) return nullptr;
            }
            return ret;
        }

    } // anonymous namespace

    // ----- the [inline] shape contract -----

    bool canFunctionInline ( Function * fn, string & err ) {
        if ( fn->isTemplate ) return true;      // instances are checked instead
        if ( fn->builtIn || !fn->body ) { err = "[inline] requires a function with a das body"; return false; }
        if ( !fn->body->rtti_isBlock() ) { err = "[inline] requires a block body"; return false; }
        if ( fn->generator ) { err = "[inline] does not support generators"; return false; }
        if ( fn->lambda ) { err = "[inline] does not support lambdas"; return false; }
        if ( fn->isCustomProperty || fn->propertyFunction ) { err = "[inline] does not support property functions"; return false; }
        if ( fn->result && !fn->result->isVoid() ) {
            // src/ast/ARCHITECTURE_INLINE.md#inline-forwarding-body
            if ( fn->result->ref && !forwardsParameter(fn) ) {
                err = "[inline] result must be by-value (or void), unless the body only forwards a parameter";
                return false;
            }
            // the splice dissolves the call boundary a `#` result's lifetime is fenced to (30915)
            if ( fn->result->temporary ) { err = "[inline] does not support a temporary (#) result"; return false; }
            // the result temp is manufactured uninitialized (zeroed) - a required C++ ctor would never run
            if ( fn->result->isRefType() && fn->result->hasNonTrivialCtor() ) { err = "[inline] result type requires nontrivial construction"; return false; }
        }
        for ( auto & arg : fn->arguments ) {
            if ( !arg->type ) continue;
            if ( arg->type->temporary ) { err = "[inline] does not support temporary (#) parameter '" + arg->name + "'"; return false; }
            if ( arg->type->implicit ) { err = "[inline] does not support implicit parameter '" + arg->name + "'"; return false; }
            // the arg temp would need inscope/move discipline the splicer does not manufacture
            if ( arg->type->smartPtr ) { err = "[inline] does not support smart-pointer parameter '" + arg->name + "'"; return false; }
        }
        if ( fn->result && fn->result->smartPtr ) { err = "[inline] does not support a smart-pointer result"; return false; }
        auto body = static_cast<ExprBlock *>(fn->body);
        // block-level finally inside the body splices fine; a function-level one would run against the spliced result stores
        if ( !body->finalList.empty() ) { err = "[inline] does not support a function-level finally"; return false; }
        CanInlineScan scan;
        fn->body->visit(scan);
        if ( scan.bad ) { err = "[inline] " + scan.reason; return false; }
        if ( ReturnStoreRewrite::hasEarlyReturnWithFinally(body) ) { err = "[inline] early returns conflict with a finally section"; return false; }
        return true;
    }

    // true when `fn` is reachable from its own body through direct calls (or operator
    // sites) to [inline] functions - splicing such a cycle would never terminate
    static bool inlineGraphReaches ( Function * target, Function * cur, das_hash_set<Function *> & visited ) {
        if ( !cur->body ) return false;
        bool found = false;
        lookupExpressions(cur->body, [&](const Expression * expr) {
            if ( found ) return;
            Function * fn = callLikeFunc(expr);
            if ( !fn || !fn->mustInline ) return;
            if ( fn==target ) { found = true; return; }
            if ( visited.insert(fn).second ) {
                if ( inlineGraphReaches(target, fn, visited) ) found = true;
            }
        });
        return found;
    }

    bool isInlineRecursionFree ( Function * fn, string & err ) {
        if ( fn->isTemplate || !fn->body ) return true;
        das_hash_set<Function *> visited;
        if ( inlineGraphReaches(fn, fn, visited) ) { err = "[inline] function is recursive through the inline graph"; return false; }
        return true;
    }

    // ----- best-effort shape gates (auto inlining and block inlining decline, never error) -----

    namespace {

        // any local declared as a reference (`let & =` / `var & =`), including the
        // manufactured argument references of an earlier splice round
        bool bindsLocalRef ( Expression * root ) {
            bool found = false;
            lookupExpressions(root, [&](const Expression * e) {
                if ( found || !e->rtti_isLet() ) return;
                auto let = static_cast<const ExprLet *>(e);
                for ( auto & v : let->variables ) {
                    if ( v->type && v->type->ref ) { found = true; return; }
                }
            });
            return found;
        }

        // a `#` argument into a non-`#`, non-implicit parameter: legal on the original
        // node, but spliced, the temp's lifetime is no longer fenced by the call boundary
        bool hasTempArgumentMismatch ( Expression * root ) {
            bool mismatch = false;
            lookupExpressions(root, [&](const Expression * e) {
                if ( mismatch ) return;
                if ( e->rtti_isCall() ) {
                    auto c = static_cast<const ExprCall *>(e);
                    if ( !c->func ) return;
                    size_t n = das::min(c->arguments.size(), c->func->arguments.size());
                    for ( size_t i=0; i!=n; ++i ) {
                        auto & at = c->arguments[i]->type;
                        auto & pt = c->func->arguments[i]->type;
                        if ( at && pt && at->temporary && !pt->temporary && !pt->implicit ) {
                            mismatch = true;
                            return;
                        }
                    }
                } else if ( e->rtti_isInvoke() ) {
                    auto inv = static_cast<const ExprInvoke *>(e);
                    if ( inv->arguments.empty() ) return;
                    auto & bt = inv->arguments[0]->type;
                    if ( !bt || bt->argTypes.empty() ) return;
                    size_t n = das::min(inv->arguments.size()-1, bt->argTypes.size());
                    for ( size_t i=0; i!=n; ++i ) {
                        auto & at = inv->arguments[i+1]->type;
                        auto & pt = bt->argTypes[i];
                        if ( at && pt && at->temporary && !pt->temporary && !pt->implicit ) {
                            mismatch = true;
                            return;
                        }
                    }
                }
            });
            return mismatch;
        }

        // a block literal that can inline in place: a plain in-frame block
        // with a single-exit body and a non-reference (or void) result. splicing dissolves
        // the block boundary, so a break/continue not bound to a loop inside the body is out
        bool canBlockInline ( ExprMakeBlock * mkb, string & why ) {
            if ( mkb->isLambda || mkb->isLocalFunction || !mkb->capture.empty() ) { why = "lambda literal"; return false; }
            if ( !mkb->block || !mkb->block->rtti_isBlock() ) { why = "no block body"; return false; }
            auto blk = static_cast<ExprBlock *>(mkb->block);
            for ( auto & ann : blk->annotations ) {
                if ( !ann->annotation ) continue;
                why = "annotated block [" + ann->annotation->name + "]";   // the splice would drop the annotation's call-site semantics
                return false;
            }
            bool isVoid = !blk->returnType || blk->returnType->isVoid();
            if ( !isVoid && blk->returnType->ref ) { why = "result is not by-value"; return false; }
            if ( !isVoid && blk->returnType->temporary ) { why = "temporary result"; return false; }
            if ( !isVoid && blk->returnType->isRefType() && blk->returnType->hasNonTrivialCtor() ) { why = "result requires nontrivial construction"; return false; }
            for ( auto & arg : blk->arguments ) {
                if ( !arg->type ) { why = "unresolved parameter"; return false; }
                if ( arg->type->temporary ) { why = "temporary (#) parameter"; return false; }
                if ( arg->type->implicit ) { why = "implicit parameter"; return false; }
                if ( arg->type->smartPtr ) { why = "smart-pointer parameter"; return false; }
            }
            if ( blk->returnType && blk->returnType->smartPtr ) { why = "smart-pointer result"; return false; }
            if ( hasTempArgumentMismatch(mkb) ) { why = "body carries a temporary-flavored call"; return false; }
            CanInlineScan scan(true);
            blk->visit(scan);
            if ( scan.bad ) { why = scan.reason; return false; }
            if ( ReturnStoreRewrite::hasEarlyReturnWithFinally(blk) ) { why = "early returns conflict with a finally section"; return false; }
            return true;
        }

        bool spliceGraphReaches ( Function * target, Function * cur, const AutoInlineCfg & cfg,
                das_hash_set<Function *> & visited, vector<Function *> & path, das_hash_set<Function *> & onCycle ) {
            if ( !cur->body ) return false;
            bool found = false;
            lookupExpressions(cur->body, [&](const Expression * expr) {
                if ( found ) return;
                Function * fn = callLikeFunc(expr);
                if ( !fn ) return;
                if ( !fn->mustInline ) {
                    bool eligible = expr->rtti_isCall()
                        ? autoEligibleCall(static_cast<const ExprCall *>(expr), cfg)
                        : autoEligibleFn(fn, cfg);
                    if ( !eligible ) return;
                }
                if ( fn==target ) {
                    found = true;
                    for ( auto f : path ) onCycle.insert(f);
                    return;
                }
                if ( visited.insert(fn).second ) {
                    path.push_back(fn);
                    if ( spliceGraphReaches(target, fn, cfg, visited, path, onCycle) ) found = true;
                    path.pop_back();
                }
            });
            return found;
        }

        // over the combined graph: [inline] calls AND auto-eligible calls/operator sites -
        // splicing a cycle would re-manufacture eligible sites every round
        bool isRecursiveThroughInlineGraph ( Function * fn, const AutoInlineCfg & cfg, das_hash_set<Function *> & onCycle ) {
            if ( onCycle.find(fn)!=onCycle.end() ) return true;
            das_hash_set<Function *> visited;
            vector<Function *> path = { fn };
            return spliceGraphReaches(fn, fn, cfg, visited, path, onCycle);
        }

    } // anonymous namespace

    // ----- the patch pass -----

    namespace {

        void scopeStatements ( ExprBlock * blk, int from, int count, das_hash_map<ExprBlock *, int> & indexShift ) {
            if ( count<=0 ) return;
            auto & list = blk->list;
            auto scope = new ExprBlock();
            scope->at = list[from]->at;
            scope->generated = true;
            scope->list.assign(list.begin()+from, list.begin()+from+count);
            list.erase(list.begin()+from, list.begin()+from+count);
            list.insert(list.begin()+from, scope);
            indexShift[blk] -= count - 1;
        }

        struct InlinePatch {
            InlinePatch ( Program * prog, TextWriter * log, bool logOptimization, bool must, const AutoInlineCfg & cfg )
                : program(prog), assignOrder(prog), logs(log), logOpt(logOptimization), mustEnabled(must), moduleAutoCfg(cfg) {
                tempPolicies.relaxedPointerConst = prog->options.getBoolOption("relaxed_pointer_const", prog->policies.relaxed_pointer_const);
                tempPolicies.unsafeTableLookup = prog->options.getBoolOption("unsafe_table_lookup", prog->policies.unsafe_table_lookup);
                TypeDecl boolType(Type::tBool, LineInfo());
                notFn = findBuiltinOperator(prog->library, "!", &boolType);
            }
            Program * program = nullptr;
            TempPolicies tempPolicies;
            AssignmentOrder assignOrder;
            Function * notFn = nullptr;
            das_hash_set<Expression *> keptCalls;   // src/ast/ARCHITECTURE_INLINE.md#inline-forwarding-body
            TextWriter * logs = nullptr;
            bool logOpt = false;
            bool mustEnabled = true;
            AutoInlineCfg moduleAutoCfg;
            bool changed = false;
            int inlined = 0;        // [inline] sites
            int inlinedAuto = 0;    // auto block-literal call sites
            int invokeBlocks = 0;   // invoke-of-literal sites
            int declined = 0;       // best-effort sites the pass passed on
            int unrolled = 0;
            das_hash_map<ExprBlock *, ParamReadStats> statsCache;
            das_hash_map<Function *, bool> shapeCache;
            das_hash_map<Function *, pair<bool,string>> autoOkCache;
            das_hash_set<Function *> inlineCycleMembers;
            das_hash_map<ExprMakeBlock *, pair<bool,string>> invokeBlockShapeCache;
            das_hash_map<Function *, CrossVerdict> privateUseCache;
            das_hash_map<Function *, bool> cycleCache;
            das_hash_map<Function *, vector<Function *>> calleesCache;

            const vector<Function *> & calleesOf ( Function * fn ) {
                auto it = calleesCache.find(fn);
                if ( it != calleesCache.end() ) return it->second;
                auto & callees = calleesCache[fn];
                lookupExpressions(fn->body, [&](const Expression * e) {
                    Function * callee = callLikeFunc(e);
                    if ( callee && callee->body ) callees.push_back(callee);
                });
                return callees;
            }

            // is `fn` reachable from its own body over the RUNTIME call graph (every call,
            // not just splice-eligible)? capped - beyond it assume acyclic. cached verdicts
            // stay valid across rounds (a stale `true` merely declines conservatively)
            bool callerOnCallCycle ( Function * fn ) {
                auto it = cycleCache.find(fn);
                if ( it != cycleCache.end() ) return it->second;
                das_hash_set<Function *> visited;
                vector<Function *> work;
                auto push = [&](Function * f) {
                    if ( f && f->body && visited.size()<128 && visited.insert(f).second ) {
                        work.push_back(f);
                    }
                };
                push(fn);
                bool found = false;
                while ( !work.empty() && !found ) {
                    Function * cur = work.back();
                    work.pop_back();
                    for ( auto callee : calleesOf(cur) ) {
                        if ( callee==fn ) { found = true; break; }
                        push(callee);
                    }
                }
                cycleCache[fn] = found;
                return found;
            }

            bool calleeShapeOk ( Function * fn ) {
                auto it = shapeCache.find(fn);
                if ( it != shapeCache.end() ) return it->second;
                string err;
                bool ok = canFunctionInline(fn, err) && isInlineRecursionFree(fn, err);
                shapeCache[fn] = ok;
                return ok;
            }

            bool autoCalleeOk ( Function * fn, string & why ) {
                auto it = autoOkCache.find(fn);
                if ( it != autoOkCache.end() ) { why = it->second.second; return it->second.first; }
                bool ok = true;
                if ( !canFunctionInline(fn, why) ) {
                    ok = false;
                } else if ( fn->unsafeOperation ) {
                    ok = false;
                    why = "unsafe operation";
                } else if ( hasHint(fn, "noinline") ) {
                    ok = false;
                    why = "hint(noinline)";
                } else if ( hasTempArgumentMismatch(fn->body) ) {
                    ok = false;
                    why = "body carries a temporary-flavored call";
                } else if ( bindsLocalRef(fn->body) ) {     // a chained splice can re-bind it to a non-addressable initializer (31019)
                    ok = false;
                    why = "body binds a local reference";
                } else if ( isAnnotated(fn, fn->tryInline, why) ) {
                    ok = false;
                } else {
                    string genericAlias;    // type<TT> naming the generic's own alias
                    bool pendingAssert = false;
                    lookupExpressions(fn->body, [&](const Expression * expr) {
                        pendingAssert |= isStaticAssert(expr) && !isPassedStaticAssert(expr);
                        if ( !genericAlias.empty() || !expr->rtti_isTypeDecl() ) return;
                        auto td = static_cast<const ExprTypeDecl *>(expr);
                        if ( td->typeexpr && td->typeexpr->isAutoOrAlias() ) genericAlias = td->typeexpr->describe();
                    });
                    if ( !genericAlias.empty() ) {
                        ok = false;
                        why = "body carries a generic alias type<" + genericAlias + ">";
                    } else if ( pendingAssert ) {
                        ok = false;
                        why = "body carries a static assert that has not passed yet";
                    } else if ( isRecursiveThroughInlineGraph(fn, moduleAutoCfg, inlineCycleMembers) ) {
                        ok = false;
                        why = "recursive through the inline graph";
                    }
                }
                autoOkCache[fn] = pair<bool,string>(ok, why);
                return ok;
            }

            bool invokeBlockShapeOk ( ExprMakeBlock * mkb, string & why ) {
                auto it = invokeBlockShapeCache.find(mkb);
                if ( it != invokeBlockShapeCache.end() ) { why = it->second.second; return it->second.first; }
                bool ok = canBlockInline(mkb, why);
                invokeBlockShapeCache[mkb] = pair<bool,string>(ok, why);
                return ok;
            }

            const ParamReadStats & paramStats ( ExprBlock * body, const vector<VariablePtr> & params ) {
                auto it = statsCache.find(body);
                if ( it != statsCache.end() ) return it->second;
                auto & stats = statsCache[body];
                ParamReadScan scan(params, stats);
                body->visit(scan);
                stats.readFirst = firstEvaluatedVariable(body);
                return stats;
            }

            const CrossVerdict & privateUse ( Function * fn, Module * originModule ) {
                auto it = privateUseCache.find(fn);
                if ( it != privateUseCache.end() ) return it->second;
                PrivateUseScan scan(originModule, program->thisModule.get(),
                    fn->module==program->thisModule.get());
                fn->body->visit(scan);
                return privateUseCache[fn] = scan.verdict;
            }

            void error ( const string & what, const LineInfo & at ) {
                program->error(what, "", "", at, CompilationError::invalid_annotation);
            }

            // a MUST site that can't splice fails the compile; a best-effort site
            // declines silently (counted, logged under log_optimization)
            void siteFail ( const PlannedSite & site, const string & what, const LineInfo & at ) {
                bool authored = !site.callLike->generated;
                if ( !authored ) keptCalls.insert(site.callLike);
                if ( site.kind==SiteKind::MustCall && authored ) {
                    error(what, at);
                } else {
                    decline(site, what, at);
                }
            }

            void decline ( const PlannedSite & site, const string & why, const LineInfo & at ) {
                declined ++;
                if ( logOpt && logs ) {
                    *logs << (site.kind==SiteKind::InvokeBlock ? "INVOKE-BLOCK DECLINED at " : "AUTO-INLINE DECLINED at ")
                          << at.describe() << ": " << why << "\n";
                }
            }

            void recordCompletedSite ( const PlannedSite & site, Function * caller, const string & subjName,
                    const string & scopeModule = string() ) {
                switch ( site.kind ) {
                    case SiteKind::MustCall: inlined ++; break;
                    case SiteKind::AutoCall: inlinedAuto ++; break;
                    case SiteKind::InvokeBlock: invokeBlocks ++; break;
                }
                if ( logOpt && logs ) {
                    const char * verb = site.kind==SiteKind::MustCall ? "INLINE "
                        : site.kind==SiteKind::AutoCall ? "AUTO-INLINE " : "INVOKE-BLOCK ";
                    *logs << verb << subjName << " into " << caller->getMangledName();
                    if ( !scopeModule.empty() ) *logs << " under with (module " << scopeModule << ")";
                    *logs << " at " << site.callLike->at.describe() << "\n";
                }
                changed = true;
            }

            // per-caller working state shared by every site splice in one round
            struct CallerSpliceState {
                das_hash_map<Variable *, BlockBinding> bindings;    // let-bound block literals invokes may resolve to
                das_hash_set<string> callerDeclNames;               // caller decl names (can_shadow capture check)
                int64_t heldBytes = 0;
                das_hash_map<ExprBlock *, int> indexShift;          // statement index drift per block after splices
                das_hash_map<ExprBlock *, bool> labeled;
                bool hasLabel ( ExprBlock * blk ) {
                    auto it = labeled.find(blk);
                    if ( it!=labeled.end() ) return it->second;
                    return labeled[blk] = any_of(blk->list.begin(), blk->list.end(), []( const ExpressionPtr & e ) { return e->rtti_isLabel(); });
                }
            };

            // what a site splices: a callee function, or an invoke's block literal
            struct SpliceSubject {
                Function *      fn = nullptr;       // MustCall / AutoCall
                ExprMakeBlock * literal = nullptr;  // InvokeBlock
                int             literalInvokes = 1;
                string          name;
            };

            // the gated inputs one splice consumes: the body to clone, its result type,
            // the argument/parameter view, and the module-scope decision
            struct SpliceInputs {
                ExprBlock * body = nullptr;
                TypeDecl *  result = nullptr;   // null = void
                SiteArgs    sa;
                vector<ExpressionPtr> opArgs;   // operator sites: operands as an argument vector (sa.args points here)
                bool        needScope = false;  // wrap the spliced body in with (module <origin>)
                string      scopeModule;
            };

            AutoInlineCfg callerAutoCfg ( Function * caller );
            bool callerTooHeavy ( Function * caller );
            bool resolveSubject ( const PlannedSite & site, CallerSpliceState & state, SpliceSubject & subj );
            int liveAnchorIndex ( const PlannedSite & site, const string & subjName, CallerSpliceState & state );
            bool canInlineSubjectAtSite ( const Function * caller, const PlannedSite & site, const SpliceSubject & subj, SpliceInputs & in );
            // how every argument reaches the spliced body

            struct ArgPlan {
                das_hash_map<Variable *, ArgSub> paramSub;  // keyed by the ORIGINAL callee param
                das_hash_set<Variable *> boundParams;
                vector<ExpressionPtr> temps;                // `let _inl<N>_arg_*`, in call-argument order
            };

            bool tryBindArgTemp ( const PlannedSite & site, const string & subjName, const VariablePtr & param,
                bool callerIsGenerator, Expression * init, bool cnst, bool ref, bool viaMove,
                vector<ExpressionPtr> & temps, ArgSub & sub );
            void graftExpressionBody ( Function * caller, const PlannedSite & site, const SpliceSubject & subj,
                const SpliceInputs & in, ArgPlan & plan, CallerSpliceState & state, int anchorIndex );
            bool tryLowerCallPosition ( const PlannedSite & site, const SpliceSubject & subj, const SpliceInputs & in,
                const ArgPlan & plan, CallerSpliceState & state, int anchorIndex );
            void spliceStatements ( Function * caller, const PlannedSite & site, const SpliceSubject & subj,
                const SpliceInputs & in, ArgPlan & plan, CallerSpliceState & state, int anchorIndex, bool exprBody, bool flatBody );
            bool classifyArguments ( Function * caller, const PlannedSite & site, const SpliceSubject & subj, const SpliceInputs & in, ArgPlan & plan );
            bool fitsHeldFrame ( const PlannedSite & site, const SpliceSubject & subj, const SpliceInputs & in,
                const ArgPlan & plan, const CallerSpliceState & state, int64_t & bytes );
            void processSite ( Function * caller, const PlannedSite & site, CallerSpliceState & state );
            void unrollLoop ( const PlannedLoop & site, const AutoInlineCfg & cfg );
            bool processFunction ( Function * caller, bool again );
            void forgetBody ( Function * fn ) {
                autoOkCache.erase(fn);
                privateUseCache.erase(fn);
                statsCache.clear();
                invokeBlockShapeCache.clear();
            }
            void reportUnsplicedCalls ( Function * caller );
        };

        // src/ast/ARCHITECTURE_EFFECTS.md#macro-owned-shape
        AutoInlineCfg InlinePatch::callerAutoCfg ( Function * caller ) {
            AutoInlineCfg callerCfg = moduleAutoCfg;
            // src/ast/ARCHITECTURE_EFFECTS.md#collecting-caller
            callerCfg.collectingCaller = caller->needCallerStackFrame;
            if ( !callerCfg.functions && !callerCfg.unrollBudget ) return callerCfg;
            string why;
            bool foreignInstance = caller->fromGeneric && originOf(caller)->module
                && originOf(caller)->module != program->thisModule.get();
            if ( hasMacroOwnedShape(caller) || foreignInstance ) callerCfg.unrollBudget = 0;
            if ( isAnnotated(caller, false, why) ) callerCfg.functions = false;
            return callerCfg;
        }

        bool InlinePatch::callerTooHeavy ( Function * caller ) {
            return bodyCost(caller->body, true).stackBytes > AUTO_INLINE_CALLER_FRAME_BYTES
                || callerOnCallCycle(caller);               // recursive or recursive-ish
        }

        // src/ast/ARCHITECTURE_INLINE_PASS.md#loop-unroll
        void InlinePatch::unrollLoop ( const PlannedLoop & site, const AutoInlineCfg & cfg ) {
            auto loop = site.loop;
            auto & list = site.block->list;
            auto slot = find(list.begin(), list.end(), loop);
            if ( slot==list.end() ||!loop->body || !loop->body->rtti_isBlock() ) return;
            auto body = static_cast<ExprBlock *>(loop->body);
            if ( !body->finalList.empty() || !body->annotations.empty() ) return;
            if ( loop->annotations.getBoolOption("unroll_disable", false) ) return;
            uint64_t maxPasses = UNROLL_ANNOTATION_MAX_PASSES;
            const bool fullAsks = cfg.unrollFull && loop->annotations.getBoolOption("unroll_full", false);
            if ( !loop->annotations.getBoolOption("unroll", fullAsks) ) {
                maxPasses = das::max(uint64_t(cfg.unrollBudget) / uint64_t(das::max(bodyCost(body).statements, 1)), uint64_t(1));
            }
            vector<ExpressionPtr> values;
            bool constantValues;
            if ( !loopPassValues(loop, maxPasses, values, constantValues) ) return;
            CanInlineScan shape(true);
            body->visit(shape);
            if ( shape.bad ) return;
            Variable * var = loop->iteratorVariables[0];
            if ( constantValues ) {
                ParamReadStats stats;
                ParamReadScan scan(loop->iteratorVariables, stats);
                body->visit(scan);
                if ( stats.readAsPlace.count(var) || stats.readAsRefArg.count(var) ) return;
            }
            auto & inlineId = program->thisModule->inlineTempIndex;
            vector<ExpressionPtr> unrolledStatements;
            for ( auto & value : values ) {
                das_hash_map<string, string> rename;
                das_hash_set<string> canShadowArgs;
                LocalNameCollect names(rename, canShadowArgs, INLINE_TEMP_PREFIX + to_string(inlineId) + "_l_");
                body->visit(names);
                if ( !canShadowArgs.empty() ) return;
                das_hash_map<Variable *, ArgSub> paramSub;
                paramSub[var].substitute = value;
                InlineBodyRewriter rewriter(paramSub, rename, loop->at, false);
                auto pass = static_cast<ExprBlock *>(cloneTyped(body)->visit(rewriter));
                unrolledStatements.insert(unrolledStatements.end(), pass->list.begin(), pass->list.end());
                inlineId ++;
            }
            if ( logOpt && logs ) *logs << "UNROLL " << values.size() << " pass(es) at " << loop->at.describe() << "\n";
            slot = list.erase(slot);
            list.insert(slot, unrolledStatements.begin(), unrolledStatements.end());
            unrolled ++;
            changed = true;
        }

        // src/ast/ARCHITECTURE_INLINE_PASS.md#function-at-a-time
        bool InlinePatch::processFunction ( Function * caller, bool again ) {
            if ( moduleNeverInlines(caller) ) return false;
            AutoInlineCfg callerCfg = callerAutoCfg(caller);
            if ( logOpt && callerCfg.functions && callerTooHeavy(caller) ) callerCfg.functions = false;
            if ( again ) callerCfg.budgetExempt = nullptr;
            InlineCollect collect(caller, callerCfg, logOpt ? logs : nullptr);
            caller->body->visit(collect);
            if ( !logOpt && callerCfg.functions ) {
                bool anyAuto = any_of(collect.sites.begin(), collect.sites.end(), [](const PlannedSite & site) {
                    return site.kind==SiteKind::AutoCall;
                });
                if ( anyAuto && callerTooHeavy(caller) ) {
                    callerCfg.functions = false;
                    collect.sites.clear();
                    collect.loops.clear();
                    collect.heldBytes = 0;
                    caller->body->visit(collect);
                }
            }
            if ( collect.sites.empty() && collect.loops.empty() ) return false;
            bool changedBefore = changed;
            changed = false;
            if ( !collect.sites.empty() ) {
                CallerSpliceState state;
                state.heldBytes = collect.heldBytes;
                if ( moduleAutoCfg.blockLiterals ) {
                    BlockBindingScan bscan;
                    caller->body->visit(bscan);
                    for ( auto & kv : bscan.binding ) {
                        if ( bscan.disq.find(kv.first)==bscan.disq.end() ) {
                            auto & b = state.bindings[kv.first];
                            b = kv.second;
                            b.invokes = bscan.invokes[kv.first];
                        }
                    }
                }
                {
                    DeclNameCollect dnc(state.callerDeclNames);
                    caller->body->visit(dnc);
                    for ( auto & arg : caller->arguments ) {
                        state.callerDeclNames.insert(arg->name);
                        if ( !arg->aka.empty() ) state.callerDeclNames.insert(arg->aka);
                    }
                }
                for ( auto & site : collect.sites ) {
                    processSite(caller, site, state);
                }
            }
            for ( auto & site : collect.loops ) {
                unrollLoop(site, callerCfg);
            }
            bool spliced = changed;
            if ( spliced ) forgetBody(caller);
            changed |= changedBefore;
            return spliced;
        }

        // src/ast/ARCHITECTURE_INLINE_PASS.md#inline-unspliced-call
        void InlinePatch::reportUnsplicedCalls ( Function * caller ) {
            if ( moduleNeverInlines(caller) ) return;
            AutoInlineCfg callerCfg = callerAutoCfg(caller);
            InlineCollect collect(caller, callerCfg);
            caller->body->visit(collect);
            for ( auto & site : collect.sites ) {
                if ( site.kind!=SiteKind::MustCall || keptCalls.count(site.callLike) ) continue;
                string name = "the callee";
                if ( auto callee = callLikeFunc(site.callLike) ) name = callee->name;
                error("can't inline " + name + ": the call was left in place and no reason was reported"
                    " - bind the call's result to a local first", site.callLike->at);
            }
        }

        // false = skip silently: an invoke whose arg0 does not trace to a spliceable literal
        bool InlinePatch::resolveSubject ( const PlannedSite & site, CallerSpliceState & state, SpliceSubject & subj ) {
            auto callLike = site.callLike;
            if ( site.kind==SiteKind::InvokeBlock ) {
                auto inv = static_cast<ExprInvoke *>(callLike);
                Expression * a0 = inv->arguments[0];
                if ( a0->rtti_isR2V() ) a0 = static_cast<ExprRef2Value *>(a0)->subexpr;
                if ( a0->rtti_isMakeBlock() ) {
                    subj.literal = static_cast<ExprMakeBlock *>(a0);
                } else if ( a0->rtti_isVar() ) {
                    auto v = static_cast<ExprVar *>(a0);
                    if ( v->variable ) {
                        auto bit = state.bindings.find(v->variable);
                        if ( bit!=state.bindings.end() ) {
                            if ( bit->second.withModule != site.withModule ) {
                                decline(site, "block literal binding crosses a module resolution scope", callLike->at);
                                return false;
                            }
                            subj.literal = bit->second.literal;
                            subj.literalInvokes = bit->second.invokes;
                        }
                    }
                }
                if ( !subj.literal ) return false;
                subj.name = "block";
            } else {
                subj.fn = static_cast<ExprCallFunc *>(callLike)->func;  // ExprCall or ExprOp1/2/3
                subj.name = subj.fn->name;
            }
            return true;
        }

        // the site's statement index in its anchor block, or -1 to skip (next round re-collects)
        int InlinePatch::liveAnchorIndex ( const PlannedSite & site, const string & subjName, CallerSpliceState & state ) {
            auto callLike = site.callLike;
            int anchorIndex = site.anchor.index + state.indexShift[site.anchor.block];     // if the block shifted, adjust the index
            if ( anchorIndex < 0 || anchorIndex >= int(site.anchor.block->list.size())
                || site.anchor.block->list[anchorIndex] != site.stmt ) {
                return -1;      // an earlier splice this round rewrote or detached the statement
            }
            bool siteLive = exprContains(site.stmt, callLike);
            if ( !siteLive && site.stmt->rtti_isWhile() ) {             // the call may sit in the while condition
                siteLive = exprContains(static_cast<ExprWhile *>(site.stmt)->cond, callLike);
            }
            if ( !siteLive && site.stmt->rtti_isIfThenElse() ) {        // or in an elif condition down the if_false chain
                auto lite = static_cast<ExprIfThenElse *>(site.stmt);
                while ( lite->if_false && lite->if_false->rtti_isIfThenElse() ) {
                    auto inner = static_cast<ExprIfThenElse *>(lite->if_false);
                    if ( exprContains(inner->cond, callLike) ) { siteLive = true; break; }
                    lite = inner;
                }
            }
            if ( siteLive ) return anchorIndex;
            if ( auto holder = unlistedHolderOf(site.stmt, callLike) ) {
                string where = holder->rtti_isGoto() ? "is the target of a computed goto" : "sits under " + string(holder->__rtti);
                siteFail(site, "can't inline " + subjName + ": the call " + where
                    + ", a position the inliner can't host - bind the call's result to a local first", callLike->at);
            }
            return -1;
        }

        // false = this site does not splice: declined, failed (reported), or a defensive skip
        bool InlinePatch::canInlineSubjectAtSite ( const Function * caller, const PlannedSite & site, const SpliceSubject & subj, SpliceInputs & in ) {
            auto callLike = site.callLike;
            if ( site.kind==SiteKind::InvokeBlock ) {
                string why;
                if ( !invokeBlockShapeOk(subj.literal, why) ) { decline(site, why, callLike->at); return false; }
                if ( subj.literalInvokes > 1 && bodyCost(subj.literal->block).nodes > moduleAutoCfg.budget ) {
                    decline(site, "a block literal invoked from several sites is over the size cap", callLike->at);
                    return false;
                }
                auto blk = static_cast<ExprBlock *>(subj.literal->block);
                auto inv = static_cast<ExprInvoke *>(callLike);
                if ( inv->arguments.size() != blk->arguments.size()+1 ) { decline(site, "argument count mismatch", callLike->at); return false; }
                in.body = blk;
                if ( blk->returnType && !blk->returnType->isVoid() ) in.result = blk->returnType;
                in.sa.args = &inv->arguments; in.sa.ofs = 1; in.sa.params = &blk->arguments;
            } else {
                Function * calleeFn = subj.fn;
                if ( site.kind==SiteKind::MustCall ) {
                    if ( !calleeShapeOk(calleeFn) ) return false;   // lint reports at the declaration
                } else {
                    string why;
                    if ( !autoCalleeOk(calleeFn, why) ) { decline(site, subj.name + ": " + why, callLike->at); return false; }
                    why = annotationOnOneSide(caller, calleeFn, passesBlockLiteral(callLike));
                    if ( !why.empty() ) { decline(site, subj.name + ": " + why, callLike->at); return false; }
                }
                if ( callLike->rtti_isCall() ) {
                    auto call = static_cast<ExprCall *>(callLike);
                    if ( call->arguments.size() != calleeFn->arguments.size() ) return false; // impossible post-infer (defaults are materialized); guards the classifier's lockstep arg/param walk
                    in.sa.args = &call->arguments;
                } else {    // operator arguments flatten to opArgs
                    if ( callLike->rtti_isOp1() ) {
                        in.opArgs.push_back(static_cast<ExprOp1 *>(callLike)->subexpr);
                    } else if ( callLike->rtti_isOp2() ) {
                        auto op2 = static_cast<ExprOp2 *>(callLike);
                        in.opArgs.push_back(op2->left);
                        in.opArgs.push_back(op2->right);
                    } else {
                        auto op3 = static_cast<ExprOp3 *>(callLike);
                        in.opArgs.push_back(op3->subexpr);
                        in.opArgs.push_back(op3->left);
                        in.opArgs.push_back(op3->right);
                    }
                    if ( in.opArgs.size() != calleeFn->arguments.size() ) return false; // a defaulted operator overload has no operand slot to pad; skip, don't walk out of lockstep
                    in.sa.args = &in.opArgs;
                }
                Module * originModule = originOf(calleeFn)->module;
                // a user-written `with (module ...)` may spell a require path; module names are bare
                string siteWith = site.withModule;
                auto slash = siteWith.find_last_of('/');
                if ( slash != string::npos ) siteWith.erase(0, slash+1);   // foo/bar/farr -> farr
                if ( !siteWith.empty() && siteWith != originModule->name ) {
                    siteFail(site, "can't inline " + subj.name + " here: the call site resolves inside with (module "
                        + site.withModule + ")", callLike->at);
                    return false;
                }
                if ( originModule != program->thisModule.get() ) {
                    auto & verdict = privateUse(calleeFn, originModule);
                    if ( !verdict.hard.empty() ) {
                        siteFail(site, "can't inline " + subj.name + " across modules: " + verdict.hardWhy, callLike->at);
                        return false;
                    }
                    // scope-only needs splice under a generated with (module <origin>);
                    // a site already inside that scope splices bare - re-wrapping its
                    // interior sites every round would never converge
                    in.needScope = !verdict.scope.empty()
                        && siteWith != originModule->name;
                    if ( in.needScope ) in.scopeModule = originModule->name;
                }
                in.body = static_cast<ExprBlock *>(calleeFn->body);
                if ( calleeFn->result && !calleeFn->result->isVoid() ) in.result = calleeFn->result;
                in.sa.ofs = 0; in.sa.params = &calleeFn->arguments;
            }
            return true;
        }

        // manufactures the `let _inl<N>_arg_<param>` temp and plans its read
        bool InlinePatch::tryBindArgTemp ( const PlannedSite & site, const string & subjName, const VariablePtr & param,
                bool callerIsGenerator, Expression * init, bool cnst, bool ref, bool viaMove,
                vector<ExpressionPtr> & temps, ArgSub & sub ) {
            if ( !tempTypeIsLocal(init, ref, callerIsGenerator) ) {
                siteFail(site, "can't inline " + subjName + ": argument '" + param->name
                    + "' needs a temporary, and " + init->type->describe()
                    + " can't be a local variable", site.callLike->at);
                return false;
            }
            const string prefix = INLINE_TEMP_PREFIX + to_string(program->thisModule->inlineTempIndex);
            if ( auto header = stackArrayHeader(init) ) {
                auto itemsLet = moveLiteralToTemp(tempPolicies, header, site.callLike->at, joinInlineName(prefix + "_items_", param->name));
                if ( !itemsLet ) {
                    siteFail(site, "can't inline " + subjName + ": argument '" + param->name + "' is an array literal, and "
                        + header->arguments[0]->type->describe() + " can't be a local variable", site.callLike->at);
                    return false;
                }
                temps.push_back(itemsLet);
            }
            auto let = makeTemp(tempPolicies, site.callLike->at, joinInlineName(prefix + "_arg_", param->name), init, cnst, ref, viaMove);
            if ( !let ) {
                siteFail(site, "can't inline " + subjName + ": argument '" + param->name
                    + "' would need a clone of " + init->type->describe() + " into its temporary", site.callLike->at);
                return false;
            }
            temps.push_back(let);
            sub.temp = let->variables[0];
            return true;
        }

        // plans how every argument reaches the spliced body - tier A/B substitution or a
        // manufactured `_inl<N>_arg_*` temp. false is always reported: a compile error
        // on a MUST site, a silent decline otherwise
        bool InlinePatch::classifyArguments ( Function * caller, const PlannedSite & site, const SpliceSubject & subj, const SpliceInputs & in, ArgPlan & plan ) {
            auto callLike = site.callLike;
            const string & subjName = subj.name;
            auto & sa = in.sa;
            bool needScope = in.needScope;
            auto & paramSub = plan.paramSub;
            auto & stats = paramStats(in.body, *sa.params);
            bool writeFree = subj.fn ? calleeWriteFree(subj.fn) : false;   // a block body is judged unknown
            // src/ast/ARCHITECTURE_INLINE.md#inline-argument-after-sibling
            vector<bool> effectsAfter(sa.count(), false);
            bool effectSeen = false;
            for ( size_t ai=sa.count(); ai-- > 0; ) {
                effectsAfter[ai] = effectSeen;
                effectSeen = effectSeen || argumentHasEffect(sa.arg(ai));
            }
            for ( size_t ai=0, ais=sa.count(); ai!=ais; ++ai ) {
                Expression * arg = sa.arg(ai);
                auto & param = sa.param(ai);
                ArgSub sub;
                bool byRefParam = param->type->ref || param->type->isRefType();
                bool varParam = !param->type->constant;
                // src/ast/ARCHITECTURE_INLINE.md#inline-read-only-var-parameter
                bool usedAsPlace = stats.readAsPlace.find(param)!=stats.readAsPlace.end()
                    || stats.readAsRefArg.find(param)!=stats.readAsRefArg.end();
                bool argNonCopyable = arg->type && !arg->type->canCopy();
                Expression * argLeaf = arg;
                if ( argLeaf->rtti_isR2V() ) argLeaf = static_cast<ExprRef2Value *>(argLeaf)->subexpr;
                bool leafConst = argLeaf->rtti_isConstant();
                bool leafVar = argLeaf->rtti_isVar();
                // src/ast/ARCHITECTURE_INLINE.md#inline-parameter-read-first
                bool quietBeforeRead = writeFree || stats.readFirst==param;
                bool canCalleeInvalidate = (!quietBeforeRead || effectsAfter[ai]) && !argReadsOnlyPrivateLocals(arg);
                auto makeArgTemp = [&]( Expression * init, bool cnst, bool ref, bool viaMove ) {   // binds the per-argument context
                    return tryBindArgTemp(site, subjName, param, caller->generator, init, cnst, ref, viaMove, plan.temps, sub);
                };
                if ( argLeaf->rtti_isTypeDecl() ) {   // type<...> witness: a compile-time tag - a temp would "use" it
                    if ( needScope ) {              // a generic alias can't cross the scope; a resolved witness travels by pointer
                        auto td = static_cast<ExprTypeDecl *>(argLeaf);
                        if ( td->typeexpr && td->typeexpr->isAutoOrAlias() ) {
                            siteFail(site, "can't inline " + subjName + ": generic alias argument '"
                                + param->name + "' can't cross the module scope", callLike->at);
                            return false;
                        }
                    }
                    sub.substitute = argLeaf;
                    paramSub[param] = sub;
                    continue;
                }
                if ( arg->type && arg->type->baseType==Type::tIterator && !leafVar ) {
                    siteFail(site, "can't inline " + subjName + ": iterator argument '"
                        + param->name + "' borrows call-scoped storage", callLike->at);
                    return false;
                }
                // past top-level ref/const, the argument's type must EQUAL the parameter's -
                // a substitution would hand the body a deeper flavor (element const, temp-ness)
                // than it was typed against, and the optimizer trusts types
                bool askedByAuthor = site.kind==SiteKind::MustCall || (subj.fn && subj.fn->tryInline);
                if ( !askedByAuthor && arg->type && param->type ) {
                    if ( !stripConstRef(arg->type)->isSameType(*stripConstRef(param->type), RefMatters::yes,
                            ConstMatters::yes, TemporaryMatters::yes, AllowSubstitute::no, false) ) {
                        decline(site, subjName + ": argument '" + param->name + "' flavor '"
                            + arg->type->describe() + "' vs parameter '" + param->type->describe() + "'", callLike->at);
                        return false;
                    }
                }
                // the literal's body splices too, losing the call-boundary lifetime fence a `#` call needs
                if ( site.kind!=SiteKind::MustCall && argLeaf->rtti_isMakeBlock() && hasTempArgumentMismatch(argLeaf) ) {
                    decline(site, subjName + ": block argument carries a temporary-flavored call", callLike->at);
                    return false;
                }
                if ( byRefParam ) {
                    bool sameConstView = !param->type->constant
                        || (argLeaf->type && (argLeaf->type->constant || argLeaf->type->isGoodBlockType()));
                    bool globalUnderScope = needScope && leafVar
                        && static_cast<ExprVar *>(argLeaf)->isGlobalVariable();
                    if ( leafVar && sameConstView && !globalUnderScope ) {
                        sub.substitute = argLeaf;             // same aliasing as the call itself
                    } else if ( leafVar ) {                 // const-widened var: bind a const reference - falling through would materialize
                        auto init = cloneTyped(arg);
                        init->alwaysSafe = true;            // generated binding to real storage
                        if ( !makeArgTemp(init, !varParam, true, false) ) return false;
                    } else if ( argLeaf->rtti_isMakeBlock() ) {
                        // a once-read literal substitutes (a `#` block parameter does not survive a
                        // holder binding); multi-read binds a holder and block inlining takes over
                        int reads = 0;
                        auto rit = stats.readCount.find(param);
                        if ( rit != stats.readCount.end() ) reads = rit->second;
                        bool underLoop = stats.readUnderLoop.find(param)!=stats.readUnderLoop.end();
                        if ( reads<=1 && !underLoop && !needScope ) {
                            sub.substitute = argLeaf;
                        } else if ( needScope && param->type->temporary ) {
                            siteFail(site, "can't inline " + subjName + ": block argument '"
                                + param->name + "' can't bind outside the module scope", callLike->at);
                            return false;
                        } else {
                            if ( !makeArgTemp(cloneTyped(arg), false, false, true) ) return false;
                        }
                    } else if ( auto stack = needScope ? nullptr : stackLiteralForLoopSource(argLeaf, param, stats,
                            writeFree && !effectsAfter[ai]) ) {
                        sub.substitute = stack;
                        if ( logOpt && logs ) {
                            *logs << "LOOP-SOURCE-LITERAL " << subjName << " argument " << param->name
                                  << " at " << callLike->at.describe() << "\n";
                        }
                    } else if ( stats.readFirst==param && sameConstView && !needScope && !effectsAfter[ai]
                            && arg->type && (arg->type->ref || rootsInVar(argLeaf)) ) {
                        sub.substitute = arg;               // src/ast/ARCHITECTURE_INLINE.md#inline-forwarding-body
                    } else if ( arg->type && (arg->type->ref || rootsInVar(argLeaf)) ) {  // lvalue chain: bind a reference once, like the call did
                        auto init = cloneTyped(arg);
                        init->alwaysSafe = true;            // generated binding to real storage
                        if ( !makeArgTemp(init, !varParam, true, false) ) return false;
                    } else if ( varParam && !isProvenRvalue(argLeaf) ) {
                        siteFail(site, "can't inline " + subjName + ": argument '" + param->name
                            + "' may alias caller storage the callee writes", callLike->at);
                        return false;
                    } else if ( argNonCopyable && arg->type->canMove() && !isTemporaryElement(argLeaf, true) ) {
                        siteFail(site, "can't inline " + subjName + ": argument '" + param->name
                            + "' of non-copyable type '" + arg->type->describe()
                            + "' may be storage the caller keeps, and a temporary would move it out", callLike->at);
                        return false;
                    } else {
                        // rvalue into a ref param: materialize. a block holder must be var -
                        // const would propagate into the invoke, rejecting the block's own var params
                        bool blockValue = arg->type && arg->type->baseType==Type::tBlock;
                        if ( !makeArgTemp(cloneTyped(arg), !varParam && !blockValue, false, argNonCopyable) ) return false;
                    }
                } else if ( varParam && usedAsPlace ) {
                    if ( !makeArgTemp(cloneTyped(arg), false, false, argNonCopyable) ) return false;
                } else if ( leafConst ) {
                    if ( usedAsPlace ) {
                        if ( !makeArgTemp(cloneTyped(arg), true, false, false) ) return false;
                    } else {
                        sub.substitute = argLeaf;
                    }
                } else if ( leafVar ) {
                    bool constForVarParam = varParam && argLeaf->type && argLeaf->type->constant;
                    if ( canCalleeInvalidate || constForVarParam ) {
                        if ( !makeArgTemp(cloneTyped(arg), !varParam, false, varParam && argNonCopyable) ) return false;
                    } else {
                        sub.substitute = argLeaf;
                    }
                } else {
                    // tier B: pure, read at most once, never under a loop
                    int reads = 0;
                    auto rit = stats.readCount.find(param);
                    if ( rit != stats.readCount.end() ) reads = rit->second;
                    bool underLoop = stats.readUnderLoop.find(param)!=stats.readUnderLoop.end();
                    bool takesValue = stats.readAsReinterpretLoad.find(param)!=stats.readAsReinterpretLoad.end();
                    bool needsStorage = (stats.readAsRefArg.find(param)!=stats.readAsRefArg.end() && !(arg->type && arg->type->ref))
                        || (stats.readAsPlace.find(param)!=stats.readAsPlace.end() && !takesValue && !(arg->type && arg->type->isRef()));
                    bool movable = stats.readFirst==param || isReorderSafe(arg, quietBeforeRead && !effectsAfter[ai]);
                    bool raiseSurvives = stats.readFirst==param || !evaluationMayRaise(arg)
                        || (writeFree && !effectsAfter[ai] && returnAlwaysReads(in.body, param));
                    if ( reads<=1 && !underLoop && movable && raiseSurvives && !canCalleeInvalidate
                            && !needScope && !needsStorage ) {
                        sub.substitute = arg;
                    } else {
                        if ( !makeArgTemp(cloneTyped(arg), !varParam, false, argNonCopyable) ) return false;
                    }
                }
                paramSub[param] = sub;
            }
            for ( auto & kv : paramSub ) plan.boundParams.insert(kv.first);
            return true;
        }

        // ----- pure graft: no statements, no anchors, legal in any position -----
        //      def foo(a, b : int) => a + b
        //      let x = foo(p, 2) * k   =>   let x = (p + 2) * k
        void InlinePatch::graftExpressionBody ( Function * caller, const PlannedSite & site, const SpliceSubject & subj,
                const SpliceInputs & in, ArgPlan & plan, CallerSpliceState & state, int anchorIndex ) {
            auto callLike = site.callLike;
            auto & inlineId = program->thisModule->inlineTempIndex;
            das_hash_set<string> argFreeNames;
            {
                // every actual argument: a block-literal argument moves in wholesale, free names included
                FreeNameCollect fnc(argFreeNames);
                for ( size_t ai=0, ais=in.sa.count(); ai!=ais; ++ai ) in.sa.arg(ai)->visit(fnc);
            }
            das_hash_map<string, string> rename;
            das_hash_set<string> canShadowArgs;
            LocalNameCollect pnames(rename, canShadowArgs, INLINE_TEMP_PREFIX + to_string(inlineId) + "_l_");
            in.body->visit(pnames);
            for ( auto & csn : canShadowArgs ) {
                if ( argFreeNames.count(csn) || state.callerDeclNames.count(csn) ) {
                    siteFail(site, "can't inline " + subj.name
                        + ": a substituted expression would be captured by a can_shadow block argument", callLike->at);
                    return;
                }
            }
            InlineBodyRewriter rewriter(plan.paramSub, rename, callLike->at, subj.fn != nullptr);
            auto ret = soleReturn(in.body);
            ExpressionPtr callReplacement = nullptr;
            if ( ret->subexpr ) {
                ExpressionPtr cloned = cloneTyped(ret->subexpr, &plan.boundParams);
                if ( subj.fn ) {    // callee-origin lines; a literal's body is already caller code
                    SpliceAtStamp stamp(callLike->at);
                    cloned = cloned->visit(stamp);
                }
                callReplacement = underCalleeUnsafe(subj.fn, cloned->visit(rewriter), callLike->at);
            }
            if ( site.stmt==callLike ) {
                auto & list = site.anchor.block->list;
                if ( callReplacement ) {
                    list[anchorIndex] = callReplacement;
                } else {
                    list.erase(list.begin()+anchorIndex);
                    state.indexShift[site.anchor.block] -= 1;
                }
            } else {
                if ( !callReplacement ) {
                    siteFail(site, "can't inline void " + subj.name + " here: the call is not a statement", callLike->at);
                    return;
                }
                ReplaceNode rn(callLike, callReplacement);
                auto & slot = site.anchor.block->list[anchorIndex];
                slot = slot->visit(rn);
                if ( !rn.done ) {
                    error("internal error: inlined call not found in its statement", callLike->at);
                    return;
                }
            }
            recordCompletedSite(site, caller, subj.name);
            inlineId ++;
        }

        static bool ternaryLowers ( ExprOp3 * op3 ) {
            auto & lt = op3->left->type;
            auto & rt = op3->right->type;
            return lt && rt && op3->type && !op3->type->ref
                && !lt->isVoid() && !rt->isVoid()
                && !lt->isVoidPointer() && !rt->isVoidPointer()
                && lt->isSameType(*rt, RefMatters::no, ConstMatters::no, TemporaryMatters::yes);
        }

        // a statement-needing splice in a conditionally- or repeatedly-evaluated position must wait: rewrite
        // the position into a splice-friendly shape and let the next round splice there.
        // true = the site was consumed (lowered, or refused with a report); false = the
        // position is eager - the splice proceeds
        // src/ast/ARCHITECTURE_INLINE.md#inline-conditional-lowering
        bool InlinePatch::tryLowerCallPosition ( const PlannedSite & site, const SpliceSubject & subj, const SpliceInputs & in,
                const ArgPlan & plan, CallerSpliceState & state, int anchorIndex ) {
            auto callLike = site.callLike;
            const string & subjName = subj.name;
            auto & inlineId = program->thisModule->inlineTempIndex;
            auto & indexShift = state.indexShift;
            if ( site.stmt->rtti_isWhile() ) {
                auto wh = static_cast<ExprWhile *>(site.stmt);
                if ( exprContains(wh->cond, callLike) && wh->body->rtti_isBlock() ) {
                    // while(C) -> while(true) { if (!(C)) break; ... } - next round splices in the body
                    auto brkBlock = new ExprBlock();
                    brkBlock->at = wh->cond->at;
                    brkBlock->list.push_back(new ExprBreak(wh->cond->at));
                    auto guard = makeIf(wh->cond->at,
                        makeNot(wh->cond->at, notFn, wh->cond), brkBlock, nullptr);
                    auto oldBody = static_cast<ExprBlock *>(wh->body);
                    auto newBody = new ExprBlock();
                    newBody->at = oldBody->at;
                    newBody->inTheLoop = true;
                    oldBody->inTheLoop = false;
                    newBody->list.push_back(guard);
                    newBody->list.push_back(oldBody);
                    wh->body = newBody;
                    wh->cond = makeConstBool(wh->cond->at, true);
                    changed = true;
                    return true;
                }
            }
            if ( site.stmt->rtti_isIfThenElse() ) {
                // if (a) ... elif (C) ... -> if (a) ... else { if (C) ... } - the inner if
                // becomes an anchorable statement; next round splices at its condition
                auto ite = static_cast<ExprIfThenElse *>(site.stmt);
                bool lowered = false;
                while ( ite->if_false && ite->if_false->rtti_isIfThenElse() ) {
                    auto inner = static_cast<ExprIfThenElse *>(ite->if_false);
                    if ( exprContains(inner->cond, callLike) || exprContains(ite->if_false, callLike) ) {
                        auto blk = new ExprBlock();
                        blk->at = inner->at;
                        blk->list.push_back(ite->if_false);
                        ite->if_false = blk;
                        lowered = true;
                        break;
                    }
                    ite = inner;
                }
                if ( lowered ) {
                    changed = true;
                    return true;
                }
            }
            PathScan path;
            auto pos = findPath(site.stmt, callLike, path);
            if ( pos==SitePosition::NotFound ) {
                siteFail(site, "can't inline " + subjName + " here: the call sits in a position the splicer can't reach - hoist the call into its own statement", callLike->at);
                return true;
            }
            if ( pos==SitePosition::Unsupported ) {
                siteFail(site, "can't inline " + subjName + " inside ?? or a safe-navigation suffix - hoist the call into its own statement", callLike->at);
                return true;
            }
            if ( pos==SitePosition::Conditional ) {
                auto condOp = path.conditionalOps.back();   // outermost conditional op on the path
                const string opName = condOp->rtti_isOp2() ? static_cast<ExprOp2 *>(condOp)->op : "?:";
                // &&=/||= produce no value, so the temp hoist below cannot apply - lower to
                // `if (a) a = call()`. the LHS is then read twice: only a plain variable qualifies
                if ( condOp->rtti_isOp2() ) {
                    auto sop = static_cast<ExprOp2 *>(condOp);
                    if ( sop->op=="&&=" || sop->op=="||=" ) {
                        if ( site.stmt!=condOp || !sop->left->rtti_isVar() ) {
                            siteFail(site, "can't inline " + subjName + " in the right side of " + sop->op + " - hoist the call into its own statement", callLike->at);
                            return true;
                        }
                        auto & list = site.anchor.block->list;
                        auto thenBlk = new ExprBlock();
                        thenBlk->at = sop->at;
                        thenBlk->list.push_back(makeCopy(sop->at, cloneTyped(sop->left), sop->right));
                        Expression * cond = cloneTyped(sop->left);
                        if ( sop->op=="||=" ) cond = makeNot(sop->at, notFn, cond);
                        list[anchorIndex] = makeIf(sop->at, cond, thenBlk, nullptr);
                        changed = true;
                        return true;
                    }
                }
                if ( condOp->rtti_isOp3() ) {
                    if ( !ternaryLowers(static_cast<ExprOp3 *>(condOp)) ) {
                        siteFail(site, "can't inline " + subjName + " inside a mixed-type ternary - hoist the call into its own statement", callLike->at);
                        return true;
                    }
                }
                if ( !condOp->type ) {
                    siteFail(site, "can't inline " + subjName + ": '" + opName + "' carries no type - hoist the call into its own statement", callLike->at);
                    return true;
                }
                // the arms store into an uninitialized declaration (30316)
                if ( !condOp->type->ref && condOp->type->hasNonTrivialCtor() ) {
                    siteFail(site, "can't inline " + subjName + ": '" + opName + "' result type "
                        + condOp->type->describe() + " requires nontrivial construction - hoist the call into its own statement", callLike->at);
                    return true;
                }
                // rewrite var+if in place only for a GENERATED hoist temp - a user declaration
                // keeps its metadata (constness, aka) and receives a separate lowered temp.
                Variable * rootVar = nullptr;
                if ( site.stmt->rtti_isLet() ) {
                    auto let = static_cast<ExprLet *>(site.stmt);
                    if ( let->variables.size()==1 && let->variables[0]->init==condOp
                        && let->variables[0]->generated ) {
                        rootVar = let->variables[0];
                    }
                }
                auto & list = site.anchor.block->list;
                bool labeled = state.hasLabel(site.anchor.block);
                if ( labeled && site.stmt->rtti_isLet() ) {
                    siteFail(site, "can't inline " + subjName + " here: a declaration in a block with labels - hoist the call into its own statement", callLike->at);
                    return true;
                }
                if ( !rootVar ) {
                    vector<Expression *> prefix;
                    if ( !collectSideEffectPrefix(site.stmt, condOp, prefix, assignOrder) || !prefix.empty() ) {
                        siteFail(site, "can't inline " + subjName + " here: it would run before something its statement evaluates first - hoist the call into its own statement", callLike->at);
                        return true;
                    }
                    int64_t loweredBytes = slotBytes(condOp->type);
                    if ( !fitsHeldFrame(site, subj, in, plan, state, loweredBytes) ) return true;
                    state.heldBytes += loweredBytes;
                    string tname = INLINE_TEMP_PREFIX + to_string(inlineId) + "_low";
                    inlineId ++;
                    // non-const: a `var p = <temp>` pointer consumer rejects a const reference
                    auto hoist = makeTemp(tempPolicies, callLike->at, tname, condOp, false, false, condOp->type && !condOp->type->canCopy());
                    if ( !hoist ) {
                        siteFail(site, "can't inline " + subjName + ": '" + opName + "' result would need a clone - hoist the call into its own statement", callLike->at);
                        return true;
                    }
                    ReplaceNode rn(condOp, makeValue(makeLocalRead(callLike->at, hoist->variables[0])));
                    list[anchorIndex] = list[anchorIndex]->visit(rn);
                    if ( !rn.done ) {
                        error("internal error: conditional operator not found in its statement", callLike->at);
                        return true;
                    }
                    list.insert(list.begin()+anchorIndex, hoist);
                    indexShift[site.anchor.block] += 1;
                    rootVar = hoist->variables[0];
                }
                vector<ExpressionPtr> replacement;
                bool storeViaMove = rootVar->init_via_move;
                {
                    auto decl = new ExprLet();
                    decl->at = site.stmt->at;
                    auto declT = new TypeDecl(*condOp->type);
                    if ( !declT->at.fileInfo ) declT->at = site.stmt->at;
                    declT->constant = false;
                    declT->ref = false;
                    declT->safeWhenUninitialized = true;
                    rootVar->type = declT;
                    rootVar->init = nullptr;
                    rootVar->init_via_move = false;
                    rootVar->init_via_clone = false;
                    decl->variables.push_back(rootVar);
                    replacement.push_back(decl);
                }
                auto readT = [&]() { return makeLocalRead(site.stmt->at, rootVar); };
                auto armStore = [&]( const LineInfo & at, Expression * src ) -> Expression * {   // mirror the hoist's own init semantics
                    if ( storeViaMove ) return makeMove(at, readT(), src);
                    return makeCopy(at, readT(), src);
                };
                if ( condOp->rtti_isOp3() ) {
                    // let t = c ? A : call()   =>   var t; if (c) { t = A } else { t = call() }
                    Expression * lowered = nullptr;
                    ExprBlock * into = nullptr;
                    for ( auto op3 = static_cast<ExprOp3 *>(condOp); op3; ) {
                        ExprOp3 * next = nullptr;
                        ExprBlock * nextInto = nullptr;
                        auto lowerArm = [&]( Expression * arm ) -> ExprBlock * {
                            auto blk = new ExprBlock();
                            blk->at = op3->at;
                            if ( arm->rtti_isOp3() && exprContains(arm, callLike) && ternaryLowers(static_cast<ExprOp3 *>(arm)) ) {
                                next = static_cast<ExprOp3 *>(arm);
                                nextInto = blk;
                            } else {
                                blk->list.push_back(armStore(op3->at, arm));
                            }
                            return blk;
                        };
                        auto ifx = makeIf(op3->at, op3->subexpr, lowerArm(op3->left), lowerArm(op3->right));
                        if ( into ) into->list.push_back(ifx); else lowered = ifx;
                        into = nextInto;
                        op3 = next;
                    }
                    replacement.push_back(lowered);
                } else if ( condOp->rtti_isOp2() ) {
                    // let t = a && call()   =>   var t; t = a; if (t) { t = call() }   (|| negates the guard)
                    auto op2 = static_cast<ExprOp2 *>(condOp);
                    replacement.push_back(armStore(op2->at, op2->left));
                    auto thenBlk = new ExprBlock();
                    thenBlk->at = op2->at;
                    thenBlk->list.push_back(armStore(op2->at, op2->right));
                    Expression * cond = readT();
                    if ( op2->op=="||" ) cond = makeNot(op2->at, notFn, cond);
                    replacement.push_back(makeIf(op2->at, cond, thenBlk, nullptr));
                } else {
                    siteFail(site, "can't inline " + subjName + " inside '" + opName + "' - hoist the call into its own statement", callLike->at);
                    return true;
                }
                list.erase(list.begin()+anchorIndex);
                list.insert(list.begin()+anchorIndex, replacement.begin(), replacement.end());
                indexShift[site.anchor.block] += int(replacement.size()) - 1;
                if ( labeled ) scopeStatements(site.anchor.block, anchorIndex, int(replacement.size()) + 1, indexShift);
                changed = true;
                return true;
            }
            return false;
        }

        // ----- eager position: hoist the side-effecting prefix, splice temps and body -----
        //      let x = g() + foo(h(), 2)   =>   let _inl0_pre0 = g()
        //                                       let _inl0_arg_a = h()
        //                                       var _inl0_res : int
        //                                       { foo's body: a -> _inl0_arg_a, b -> 2, returns -> _inl0_res }
        //                                       let x = _inl0_pre0 + _inl0_res
        // every declinable check runs BEFORE the prefix hoist mutates the statement - a
        // later decline would orphan the _pre reads (30838, or a segfault in access flags)
        void InlinePatch::spliceStatements ( Function * caller, const PlannedSite & site, const SpliceSubject & subj,
                const SpliceInputs & in, ArgPlan & plan, CallerSpliceState & state, int anchorIndex, bool exprBody, bool flatBody ) {
            auto callLike = site.callLike;
            Function * calleeFn = subj.fn;              // null for InvokeBlock
            const string & subjName = subj.name;
            auto & inlineId = program->thisModule->inlineTempIndex;
            auto & indexShift = state.indexShift;
            auto & temps = plan.temps;
            vector<Expression *> prefix;
            if ( !collectSideEffectPrefix(site.stmt, callLike, prefix, assignOrder) ) {
                siteFail(site, "can't inline " + subjName + " here: it would run before something its statement evaluates first - hoist the call into its own statement", callLike->at);
                return;
            }
            for ( auto pe : prefix ) {
                if ( pe->type && pe->type->isVoid() ) {
                    siteFail(site, "can't inline " + subjName + " here: void expression in the evaluation prefix", callLike->at);
                    return;
                }
                if ( pe->type && pe->type->baseType==Type::tIterator && !pe->rtti_isVar() ) {
                    // same borrow hazard as iterator arguments
                    siteFail(site, "can't inline " + subjName + " here: iterator expression in the evaluation prefix", callLike->at);
                    return;
                }
            }
            bool labeled = state.hasLabel(site.anchor.block);
            if ( labeled && site.stmt->rtti_isLet() ) {
                siteFail(site, "can't inline " + subjName + " here: a declaration in a block with labels - hoist the call into its own statement", callLike->at);
                return;
            }
            for ( auto pe : prefix ) {
                if ( pe->type && !pe->type->ref && !pe->type->canCopy() && pe->type->constant && !pe->type->isWorkhorseType() ) {
                    siteFail(site, "can't inline " + subjName + " here: a constant non-copyable " + pe->type->describe() + " in the evaluation prefix", callLike->at);
                    return;
                }
                if ( pe->type && !pe->type->ref && !pe->type->canCopy() && pe->type->canMove() && !isTemporaryElement(pe, true) ) {
                    siteFail(site, "can't inline " + subjName + " here: a value of non-copyable type '" + pe->type->describe()
                        + "' to its left may be storage the caller keeps, and a temporary would move it out", callLike->at);
                    return;
                }
            }
            // the shape checks only cover a refType result - a by-value nontrivial ctor reaches here (30316)
            if ( in.result && !in.result->ref && in.result->hasNonTrivialCtor() ) {
                siteFail(site, "can't inline " + subjName + ": result type "
                    + in.result->describe() + " requires nontrivial construction", callLike->at);
                return;
            }
            int64_t ownBytes = exprBody || flatBody ? 0 : RETURN_FLAG_SLOT_BYTES + slotBytes(in.result);
            for ( auto pe : prefix ) {
                ownBytes += slotBytes(pe->type);
                if ( auto header = stackArrayHeader(pe) ) ownBytes += slotBytes(header->arguments[0]->type);
            }
            if ( !fitsHeldFrame(site, subj, in, plan, state, ownBytes) ) return;
            state.heldBytes += ownBytes;
            das_hash_set<string> argFreeNames;
            {
                // every actual argument, free names included; collected before the prefix hoist rewrites them
                FreeNameCollect fnc(argFreeNames);
                for ( size_t ai=0, ais=in.sa.count(); ai!=ais; ++ai ) in.sa.arg(ai)->visit(fnc);
            }
            das_hash_map<string, string> rename;
            das_hash_set<string> canShadowArgs;
            // the _l_ sub-namespace keeps callee locals clear of this site's _res/_arg_*/_pre*/_low temps
            LocalNameCollect names(rename, canShadowArgs, INLINE_TEMP_PREFIX + to_string(inlineId) + "_l_");
            in.body->visit(names);
            for ( auto & csn : canShadowArgs ) {
                if ( argFreeNames.count(csn) || state.callerDeclNames.count(csn) ) {
                    siteFail(site, "can't inline " + subjName
                        + ": a substituted expression would be captured by a can_shadow block argument", callLike->at);
                    return;
                }
            }
            vector<ExpressionPtr> splice;
            // stamping is gated on calleeFn throughout - an invoke-block literal is
            // caller code with honest lines already
            SpliceAtStamp stamp(callLike->at);
            auto stampRelocated = [&]( Expression * let ) {
                if ( !calleeFn ) return;
                stamp.markGenerated = false;
                let->visit(stamp);
                stamp.markGenerated = true;
            };
            int preIdx = 0;
            for ( auto pe : prefix ) {
                string tname = INLINE_TEMP_PREFIX + to_string(inlineId) + "_pre" + to_string(preIdx++);
                if ( auto header = stackArrayHeader(pe) ) {
                    auto itemsLet = moveLiteralToTemp(tempPolicies, header, callLike->at, tname + "_items");
                    if ( !itemsLet ) {
                        error("internal error: prefix array literal can't be declared", callLike->at);
                        return;
                    }
                    stampRelocated(itemsLet);
                    splice.push_back(itemsLet);
                }
                auto peAt = pe->at;                 // the host-side read keeps the real position
                ExprLet * tl = nullptr;
                // non-const throughout: a const temp read would stop matching var pointer params downstream
                bool peRef = pe->type && pe->type->ref;
                if ( peRef ) {
                    // lvalue: bind a reference - identity survives, writes land in the original place
                    pe->alwaysSafe = true;          // generated binding to real storage
                    // callLike->at, not pe->at: the temp must be in scope at the splice's park point
                    tl = makeTemp(tempPolicies, callLike->at, tname, pe, pe->type->constant, true, false);
                } else {
                    tl = makeTemp(tempPolicies, callLike->at, tname, pe, false, false, pe->type && !pe->type->canCopy());
                }
                if ( !tl ) {
                    error("internal error: prefix temporary can't be declared", callLike->at);
                    return;
                }
                stampRelocated(tl);
                splice.push_back(tl);
                Expression * peRead = makeLocalRead(peAt, tl->variables[0]);
                ReplaceNode rn(pe, peRef ? peRead : makeValue(peRead));
                auto & slot = site.anchor.block->list[anchorIndex];
                slot = slot->visit(rn);
                if ( !rn.done ) {
                    error("internal error: prefix expression not found in its statement", callLike->at);
                    return;
                }
            }
            InlineBodyRewriter rewriter(plan.paramSub, rename, callLike->at, calleeFn != nullptr);
            ExpressionPtr callReplacement = nullptr;
            for ( auto & t : temps ) stampRelocated(t);
            if ( exprBody ) {
                auto ret = soleReturn(in.body);
                if ( ret->subexpr ) {
                    ExpressionPtr cloned = cloneTyped(ret->subexpr, &plan.boundParams);
                    if ( calleeFn ) cloned = cloned->visit(stamp);
                    callReplacement = underCalleeUnsafe(calleeFn, cloned->visit(rewriter), callLike->at);
                }
                for ( auto & t : temps ) splice.push_back(t);
            } else if ( flatBody ) {
                for ( auto & t : temps ) splice.push_back(t);
                auto bodyClone = static_cast<ExprBlock *>(cloneTyped(in.body, &plan.boundParams));
                bodyClone->visit(stamp);
                auto flat = static_cast<ExprBlock *>(bodyClone->visit(rewriter));
                callReplacement = static_cast<ExprReturn *>(flat->list.back())->subexpr;
                splice.insert(splice.end(), flat->list.begin(), flat->list.end()-1);
                if ( logOpt && logs ) *logs << "FLAT-RETURN " << subjName << " at " << callLike->at.describe() << "\n";
            } else {
                auto bodyClone = static_cast<ExprBlock *>(cloneTyped(in.body, &plan.boundParams));
                if ( calleeFn ) bodyClone->visit(stamp);
                if ( site.kind==SiteKind::InvokeBlock ) {
                    // parameters became substitutions, the result becomes the result temp - a plain scope block remains
                    bodyClone->arguments.clear();
                    bodyClone->annotations.clear();
                    bodyClone->returnType = nullptr;
                    bodyClone->isClosure = false;
                    bodyClone->isLambdaBlock = false;
                    bodyClone->hasReturn = false;
                    bodyClone->copyOnReturn = false;
                    bodyClone->moveOnReturn = false;
                }
                // _res goes FIRST: a no-init decl zero-fills its slot, so the walk reads
                // zeros until a return-store writes it
                Variable * resVar = nullptr;
                if ( in.result ) {
                    auto resLet = makeUninitDecl(callLike->at, INLINE_TEMP_PREFIX + to_string(inlineId) + "_res", in.result);
                    resVar = resLet->variables[0];
                    splice.insert(splice.begin(), resLet);
                }
                auto flagLet = makeTemp(tempPolicies, callLike->at, INLINE_TEMP_PREFIX + to_string(inlineId) + "_ret",
                    makeConstBool(callLike->at, false), false, false, false);
                ReturnStoreRewrite rsr(resVar, flagLet->variables[0], notFn);
                rsr.apply(bodyClone);
                if ( resVar ) {
                    callReplacement = makeValue(makeLocalRead(callLike->at, resVar));
                }
                ExpressionPtr spliced = bodyClone->visit(rewriter);
                spliced = underCalleeUnsafe(calleeFn, spliced, callLike->at);   // spliced => unsafe { spliced } - foldUnsafe ate the callee's own wrappers
                if ( in.needScope ) {                       // spliced => with (module <origin>) { spliced }
                    // arg and prefix temps stay OUTSIDE (caller code resolves at the caller); the
                    // unsafe wrapper stays INSIDE so later splices anchor within its authorization
                    ExprBlock * host = nullptr;
                    if ( spliced->rtti_isBlock() ) {
                        host = static_cast<ExprBlock *>(spliced);
                    } else {
                        host = new ExprBlock();
                        host->at = callLike->at;
                        host->list.push_back(spliced);
                    }
                    auto scopeWrap = new ExprWith(callLike->at);
                    scopeWrap->moduleName = in.scopeModule;
                    scopeWrap->generated = true;
                    scopeWrap->body = host;
                    spliced = scopeWrap;
                }
                if ( !temps.empty() || rsr.flagUsed ) {
                    auto scope = new ExprBlock();
                    scope->at = callLike->at;
                    for ( auto & t : temps ) scope->list.push_back(t);
                    if ( rsr.flagUsed ) scope->list.push_back(flagLet);
                    scope->list.push_back(spliced);
                    spliced = scope;
                }
                if ( spliced->rtti_isBlock() && !(in.result && in.result->ref) ) spliced->generated = true;
                splice.push_back(spliced);
            }
            auto & list = site.anchor.block->list;
            list.insert(list.begin()+anchorIndex, splice.begin(), splice.end());
            indexShift[site.anchor.block] += int(splice.size());
            int stmtIndex = anchorIndex + int(splice.size());
            bool stmtKept = true;
            if ( list[stmtIndex]==callLike ) {
                if ( callReplacement ) {
                    list[stmtIndex] = callReplacement;
                } else {
                    list.erase(list.begin()+stmtIndex);
                    indexShift[site.anchor.block] -= 1;
                    stmtKept = false;
                }
            } else {
                ReplaceNode rn(callLike, callReplacement);
                list[stmtIndex] = list[stmtIndex]->visit(rn);
                if ( !rn.done ) {
                    error("internal error: inlined call not found in its statement", callLike->at);
                    return;
                }
            }
            if ( labeled ) scopeStatements(site.anchor.block, anchorIndex, int(splice.size()) + (stmtKept ? 1 : 0), indexShift);
            recordCompletedSite(site, caller, subjName, in.scopeModule);
            inlineId ++;
        }

        // src/ast/ARCHITECTURE_EFFECTS.md#held-frame-slots
        bool InlinePatch::fitsHeldFrame ( const PlannedSite & site, const SpliceSubject & subj, const SpliceInputs & in,
                const ArgPlan & plan, const CallerSpliceState & state, int64_t & bytes ) {
            bool addsLocals = site.kind==SiteKind::AutoCall || subj.literalInvokes>1;
            if ( !addsLocals || !site.slotsHeld ) {
                bytes = 0;
                return true;
            }
            for ( auto & let : plan.temps ) bytes += nodeSlotBytes(let);
            lookupExpressions(in.body, [&](const Expression * e) { bytes += nodeSlotBytes(e); });
            for ( size_t ai=0, ais=in.sa.count(); ai!=ais; ++ai ) {
                if ( in.sa.arg(ai)->rtti_isMakeBlock() ) bytes -= nodeSlotBytes(in.sa.arg(ai));
            }
            bytes = das::max(bytes, int64_t(0));
            if ( !bytes || state.heldBytes + bytes <= AUTO_INLINE_HELD_BYTES ) return true;
            decline(site, subj.name + ": " + to_string(bytes) + " bytes of locals beside a finally, where splices hold "
                + to_string(state.heldBytes) + " of " + to_string(AUTO_INLINE_HELD_BYTES), site.callLike->at);
            return false;
        }

        // every early return is a completed action, a MUST-site error, or a silent
        // best-effort decline
        void InlinePatch::processSite ( Function * caller, const PlannedSite & site, CallerSpliceState & state ) {
            auto & inlineId = program->thisModule->inlineTempIndex;
            auto callLike = site.callLike;
            if ( site.kind==SiteKind::MustCall && !mustEnabled ) return;
            SpliceSubject subj;
            if ( !resolveSubject(site, state, subj) ) return;
            Function * calleeFn = subj.fn;              // null for InvokeBlock
            const string & subjName = subj.name;
            if ( !site.stmt || !site.anchor.block ) {
                siteFail(site, "can't inline " + subjName + ": the call has no anchoring statement in a function body - hoist the call into its own statement", callLike->at);
                return;
            }
            int anchorIndex = liveAnchorIndex(site, subj.name, state);
            if ( anchorIndex < 0 ) return;
            SpliceInputs in;
            if ( !canInlineSubjectAtSite(caller, site, subj, in) ) return;
            // a cross-module callee body carries _inl locals minted by its own module's
            // counter - start above them, or the rename map captures this site's names
            if ( calleeFn && calleeFn->module && calleeFn->module->inlineTempIndex > inlineId ) {
                inlineId = calleeFn->module->inlineTempIndex;
            }
            ArgPlan plan;
            if ( !classifyArguments(caller, site, subj, in, plan) ) return;
            bool storesInPlace = false;
            if ( site.stmt->rtti_isOp2() && callLike->type && callLike->type->isRefType() && !callLike->type->ref ) {
                auto store = static_cast<ExprOp2 *>(site.stmt);
                storesInPlace = (store->op=="=" || store->op=="<-" || store->op==":=")
                    && peelCasts(store->right)==callLike;
            }
            auto onlyReturn = soleReturn(in.body);
            bool exprBody = !storesInPlace
                && onlyReturn
                && !onlyReturn->moveSemantics           // a substituted read would COPY where the callee moved
                && !in.needScope;                       // the with (module) wrapper must be a statement
            bool needStatements = !plan.temps.empty() || !exprBody;
            if ( !needStatements ) {
                graftExpressionBody(caller, site, subj, in, plan, state, anchorIndex);
                return;
            }
            if ( calleeFn && in.result && in.result->ref ) {    // src/ast/ARCHITECTURE_INLINE.md#inline-forwarding-body
                auto past = onlyReturn ? nullptr : soleReturn(in.body, true);
                if ( past && !past->moveSemantics && !in.needScope && !storesInPlace && plan.temps.empty() ) {
                    keptCalls.insert(callLike);
                    return;
                }
                siteFail(site, "can't inline " + subj.name + " here: its reference result splices only as an expression,"
                    " and this call needs a local for an argument", callLike->at);
                return;
            }
            int64_t bodyBytes = 0;
            if ( !fitsHeldFrame(site, subj, in, plan, state, bodyBytes) ) return;
            assignOrder.enclosing = caller;
            if ( tryLowerCallPosition(site, subj, in, plan, state, anchorIndex) ) return;
            bool flatBody = !exprBody && !storesInPlace && !in.needScope
                && calleeFn && !calleeFn->hasUnsafe && trailingReturn(in.body);
            spliceStatements(caller, site, subj, in, plan, state, anchorIndex, exprBody, flatBody);
        }

        // DFS postorder over the splice graph inside this module, [inline] functions
        // first: a chain f -> g -> h splices already-inlined bodies in a single round
        void orderInlineFunctions ( Module * thisMod, Function * fn, const AutoInlineCfg & cfg,
                vector<Function *> & order, das_hash_set<Function *> & seen ) {
            if ( !fn->body || fn->isTemplate || fn->stub ) return;
            if ( fn->module != thisMod ) return;
            if ( !seen.insert(fn).second ) return;
            lookupExpressions(fn->body, [&](const Expression * expr) {
                Function * callee = callLikeFunc(expr);
                if ( !callee ) return;
                bool eligible = callee->mustInline || (expr->rtti_isCall()
                    ? autoEligibleCall(static_cast<const ExprCall *>(expr), cfg)
                    : autoEligibleFn(callee, cfg));
                if ( eligible ) {
                    orderInlineFunctions(thisMod, callee, cfg, order, seen);
                }
            });
            order.push_back(fn);
        }

        // ----- return canonicalization (pre-pass) -----

        // optimized builds canonicalize early-exit shapes before candidates are evaluated:
        //  (1) if (c) { ...; return }; TAIL          =>   if (c) { ...; return } else { TAIL }
        //  (2) if (c) { return a } else { return b } =>   return c ? a : b
        class ReturnCanonicalization : public Visitor {
        public:
            bool changed = false;
        protected:
            virtual bool canVisitQuoteSubexpression ( ExprQuote * ) override { return false; }
            // the arm's single `return ...`, or null. a finally-carrying block never
            // qualifies (the fold would drop the finally); neither does a CMRES make
            // (the make-local protocol doesn't survive under an Op3 arm)
            static ExprReturn * armReturn ( Expression * arm ) {
                ExprReturn * ret = nullptr;
                if ( arm->rtti_isReturn() ) {
                    ret = static_cast<ExprReturn *>(arm);
                } else if ( arm->rtti_isBlock() ) {
                    auto blk = static_cast<ExprBlock *>(arm);
                    if ( blk->list.size()==1 && blk->finalList.empty() && blk->list.back()->rtti_isReturn() ) {
                        ret = static_cast<ExprReturn *>(blk->list.back());
                    }
                }
                if ( ret && ret->subexpr && ret->subexpr->rtti_isMakeLocal() ) ret = nullptr;
                return ret;
            }
            void reblockArm ( ExpressionPtr & arm ) {
                if ( arm && arm->rtti_isReturn() ) {
                    auto blk = new ExprBlock();
                    blk->at = arm->at;
                    blk->list.push_back(arm);
                    arm = blk;
                    changed = true;
                }
            }
            virtual ExpressionPtr visit ( ExprIfThenElse * expr ) override {
                if ( expr->if_false && !expr->isStatic && !expr->doNotFold ) {
                    ExprReturn * lr = armReturn(expr->if_true);
                    ExprReturn * rr = armReturn(expr->if_false);
                    if ( lr && rr && lr->moveSemantics==rr->moveSemantics ) {
                        // the merged ternary loses per-arm return coercion, so the arms must
                        // already match EACH OTHER (`return derived?` vs `return base?` stays
                        // an if, so does `return null`); untyped arms fold on the next round
                        if ( lr->subexpr && rr->subexpr
                            && lr->subexpr->type && rr->subexpr->type
                            && !lr->subexpr->type->isRef() && !rr->subexpr->type->isRef()
                            && !lr->subexpr->type->isVoid()
                            && !lr->subexpr->type->isVoidPointer() && !rr->subexpr->type->isVoidPointer()
                            && lr->subexpr->type->isSameType(*rr->subexpr->type, RefMatters::no, ConstMatters::no, TemporaryMatters::yes) ) {
                            auto ternary = new ExprOp3(expr->at, "?", makeValue(expr->cond), lr->subexpr, rr->subexpr);
                            ternary->type = new TypeDecl(*ternary->left->type);
                            ternary->type->constant |= ternary->right->type->constant;
                            auto ret = new ExprReturn(expr->at, ternary);
                            ret->returnFlags = lr->returnFlags;
                            ret->returnFunc = lr->returnFunc;
                            ret->block = lr->block;
                            if ( lr->returnType ) ret->returnType = new TypeDecl(*lr->returnType);
                            ret->type = new TypeDecl();
                            changed = true;
                            return ret;
                        } else if ( !lr->subexpr && !rr->subexpr && isReorderSafe(expr->cond) ) {
                            // both arms are bare returns and evaluating the cond does nothing
                            changed = true;
                            return lr;
                        }
                    }
                }
                reblockArm(expr->if_true);
                reblockArm(expr->if_false);
                return Visitor::visit(expr);
            }
            static bool needsBraces ( ExprBlock * block ) {
                if ( !block->finalList.empty() ) return true;
                for ( auto & expr : block->list ) {
                    if ( expr->rtti_isLet() ) return true;
                }
                return false;
            }
            // src/ast/ARCHITECTURE_INLINE_PASS.md#guard-return-in-a-block
            static bool joinBareBlocks ( ExprBlock * block ) {
                bool any = false;
                for ( int i = int(block->list.size()) - 2; i>=0; i-- ) {
                    if ( !block->list[i]->rtti_isBlock() ) continue;
                    auto inner = static_cast<ExprBlock *>(block->list[i]);
                    if ( needsBraces(inner) ) continue;
                    auto statements = inner->list;
                    block->list.erase(block->list.begin()+i);
                    block->list.insert(block->list.begin()+i, statements.begin(), statements.end());
                    any = true;
                }
                return any;
            }
            virtual ExpressionPtr visit ( ExprBlock * block ) override {
                if ( !block->finalList.empty() ) return Visitor::visit(block);
                bool any = joinBareBlocks(block);
                // tail-else synthesis, reversed order so one walk handles a whole batch
                for ( int i = int(block->list.size()) - 2; i>=0; i-- ) {
                    auto expr = block->list[i];
                    if ( !expr->rtti_isIfThenElse() ) continue;
                    auto ite = static_cast<ExprIfThenElse *>(expr);
                    if ( ite->if_false || ite->isStatic || ite->doNotFold || !ite->if_true->rtti_isBlock() ) continue;
                    auto tb = static_cast<ExprBlock *>(ite->if_true);
                    if ( tb->list.empty() ) continue;
                    auto lastE = tb->list.back();
                    if ( lastE->rtti_isReturn() || lastE->rtti_isBreak() || lastE->rtti_isContinue() ) {
                        auto fb = new ExprBlock();
                        fb->at = block->list[i+1]->at;
                        fb->list.assign(block->list.begin()+i+1, block->list.end());
                        ite->if_false = fb;
                        block->list.resize(i+1);
                        any = true;
                    }
                }
                if ( any ) changed = true;
                return Visitor::visit(block);
            }
        };

        bool canonicalizeReturns ( Function * fn, const AutoInlineCfg & cfg ) {
            if ( !fn->body || !fn->body->rtti_isBlock() ) return false;
            if ( fn->generator || fn->isTemplate ) return false;
            if ( fn->neverInline ) return false;
            if ( moduleNeverInlines(fn) ) return false;
            bool hasBlockParam = false;
            for ( auto & arg : fn->arguments ) {
                if ( arg->type && arg->type->baseType==Type::tBlock ) { hasBlockParam = true; break; }
            }
            if ( !hasBlockParam && !fn->mustInline && !fn->tryInline ) {
                if ( !cfg.functions ) return false;
                bool exempt = cfg.budgetExempt
                    && cfg.budgetExempt->find(fn)!=cfg.budgetExempt->end();
                if ( !exempt ) {
                    BodyCost bc = bodyCost(fn->body);
                    if ( bc.hasLoop || bc.nodes > cfg.budget + cfg.budget/4 ) return false;
                }
            }
            // goto can target a label in a tail this pass would move into an else arm; the
            // feature is rare enough that any use opts the whole function out
            bool hasGotoOrLabel = false;
            lookupExpressions(fn->body, [&](const Expression * e) {
                if ( hasGotoOrLabel ) return;
                if ( e->rtti_isGoto() || e->rtti_isLabel() ) hasGotoOrLabel = true;
            });
            if ( hasGotoOrLabel ) return false;
            bool any = false;
            for ( int round = 0; round!=16; ++round ) {   // converges in 2-3; the cap is paranoia
                ReturnCanonicalization pass;
                fn->body = fn->body->visit(pass);
                if ( !pass.changed ) break;
                any = true;
            }
            return any;
        }

        class InferFlagRefresh : public Visitor {
        public:
            InferFlagRefresh ( Function * f, bool inscopePod ) : func(f), forceInscopePod(inscopePod) {}
            void run () {
                func->hasReturn = false;
                func->body = func->body->visit(*this);
                if ( forceInscopePod && firstReturn && returnCount==1 && firstReturn->moveSemantics
                    && firstReturn->subexpr && firstReturn->subexpr->type && firstReturn->subexpr->rtti_isVar() ) {
                    auto ev = static_cast<ExprVar *>(firstReturn->subexpr);
                    if ( ev->variable ) ev->variable->single_return_via_move = true;
                }
            }
        protected:
            Function * func;
            bool forceInscopePod;
            vector<ExprBlock *> scopes;
            vector<ExprBlock *> returnTargets;
            vector<Expression *> loops;
            vector<bool> inFinally;
            ExprReturn * firstReturn = nullptr;
            int returnCount = 0;
            virtual bool canVisitQuoteSubexpression ( ExprQuote * ) override { return false; }
            virtual void preVisitExpression ( Expression * expr ) override {
                Visitor::preVisitExpression(expr);
                if ( expr->userSaidItsSafe && !expr->generated ) func->hasUnsafe = true;
                if ( expr->rtti_isFor() || expr->rtti_isWhile() ) loops.push_back(expr);
            }
            virtual ExpressionPtr visitExpression ( Expression * expr ) override {
                if ( expr->rtti_isFor() || expr->rtti_isWhile() ) loops.pop_back();
                return Visitor::visitExpression(expr);
            }
            virtual void preVisit ( ExprBlock * block ) override {
                Visitor::preVisit(block);
                resetBlockFlow(block);
                if ( block->isClosure && block->returnType ) returnTargets.push_back(block);
                scopes.push_back(block);
                inFinally.push_back(false);
                block->inFunction = func;
            }
            virtual void preVisitBlockFinal ( ExprBlock * block ) override {
                Visitor::preVisitBlockFinal(block);
                inFinally.back() = true;
            }
            virtual ExpressionPtr visit ( ExprBlock * block ) override {
                scopes.pop_back();
                inFinally.pop_back();
                if ( block->isClosure && block->returnType ) returnTargets.pop_back();
                return Visitor::visit(block);
            }
            virtual ExpressionPtr visit ( ExprFor * expr ) override {
                if ( expr->body && expr->body->rtti_isBlock() ) static_cast<ExprBlock *>(expr->body)->forLoop = true;
                return Visitor::visit(expr);
            }
            virtual void preVisit ( ExprUnsafe * expr ) override {
                Visitor::preVisit(expr);
                func->hasUnsafe = true;
            }
            virtual void preVisit ( ExprReturn * expr ) override {
                Visitor::preVisit(expr);
                markScopesEarlyOut(scopes);
            }
            virtual ExpressionPtr visit ( ExprReturn * expr ) override {
                if ( !returnTargets.empty() ) {
                    expr->block = returnTargets.back();
                    returnTargets.back()->hasReturn = true;
                } else {
                    expr->block = nullptr;
                    func->hasReturn = true;
                }
                if ( forceInscopePod ) {
                    if ( returnCount==0 ) firstReturn = expr;
                    returnCount ++;
                }
                return Visitor::visit(expr);
            }
            virtual ExpressionPtr visit ( ExprBreak * expr ) override {
                markScopesEarlyOut(scopes, loops.back());
                return Visitor::visit(expr);
            }
            virtual ExpressionPtr visit ( ExprContinue * expr ) override {
                markScopesEarlyOut(scopes, loops.back());
                return Visitor::visit(expr);
            }
            virtual void preVisit ( ExprLet * expr ) override {
                Visitor::preVisit(expr);
                setLetVisibility(expr, scopes.back());
            }
            virtual void preVisitLet ( ExprLet * expr, const VariablePtr & var, bool last ) override {
                Visitor::preVisitLet(expr, var, last);
                var->single_return_via_move = false;
            }
            virtual ExpressionPtr visit ( ExprLet * expr ) override {
                setLetEarlyOut(expr, scopes.back()->hasEarlyOut);
                return Visitor::visit(expr);
            }
            virtual ExpressionPtr visit ( ExprVar * expr ) override {
                if ( expr->local && expr->variable ) {
                    expr->variable->used_in_finally |= !inFinally.empty() && inFinally.back();
                } else if ( expr->block ) {
                    expr->thisBlock = !returnTargets.empty() && expr->pBlock==returnTargets.back();
                }
                return Visitor::visit(expr);
            }
        };

    } // anonymous namespace

    bool Program::patchInline() {
        // deliberately option-only, no CodeOfPolicies field: a policy would stamp every
        // shared module compiled under it, and the bit outlives the program that set it
        if ( options.getBoolOption("never_inline", false) ) {
            thisModule->neverInline = true;     // downstream compiles check the bit (moduleNeverInlines)
            return false;
        }
        bool mustEnabled = !options.getBoolOption("disable_inline", policies.disable_inline);
        // the debugger needs true frames and true lines - same reason it disables fastcall
        bool autoEnabled = getOptimize() && !getDebugger()
            && !options.getBoolOption("disable_auto_inline", policies.disable_auto_inline);
        bool autoFns = autoEnabled
            && options.getBoolOption("auto_inline_functions", policies.auto_inline_functions);
        das_hash_map<Function *, string> budgetCache;
        das_hash_map<Function *, bool> blockBudgetCache;
        das_hash_set<Function *> budgetExempt;
        AutoInlineCfg autoCfg;
        autoCfg.blockLiterals = autoEnabled;
        autoCfg.functions = autoFns;
        autoCfg.budget = options.getIntOption("auto_inline_cost", policies.auto_inline_cost);
        autoCfg.unrollBudget = autoEnabled ? options.getIntOption("loop_unroll_cost", policies.loop_unroll_cost) : 0;
        autoCfg.unrollFull = options.getBoolOption("loop_unroll_full", false);
        autoCfg.thisModule = thisModule.get();
        autoCfg.budgetCache = &budgetCache;
        autoCfg.blockBudgetCache = &blockBudgetCache;
        autoCfg.budgetExempt = &budgetExempt;
        das_hash_set<Function *> overBudgetLogged;
        autoCfg.overBudgetLogged = &overBudgetLogged;
        // private functions referenced exactly once - by a plain call in a body - are
        // budget-exempt: the splice MOVES the body (removeUnusedSymbols reaps the husk).
        // private is what makes the count sound: every possible reference is in front
        // of us now. any other reference kind (operator site, @@, initializer) disqualifies
        if ( autoFns && !failed() ) {
            das_hash_map<Function *, int> refs;         // every reference, anywhere
            das_hash_map<Function *, int> callSites;    // plain-call sites in function bodies
            auto exemptCandidate = [&](Function * f) -> bool {
                // instances are STAMPED private by instantiation - exempting them would
                // splice library generics of any size
                return f && canOnlyBeCalled(f) && !f->fromGeneric && f->module==thisModule.get()
                    && !f->mustInline && !f->neverInline;
            };
            auto scanRefs = [&](Expression * root, bool inBody) {
                lookupExpressions(root, [&](const Expression * e) {
                    Function * f = nullptr;
                    bool plainCall = false;
                    if ( e->rtti_isCall() ) { f = static_cast<const ExprCall *>(e)->func; plainCall = true; }
                    else if ( e->rtti_isOp1() ) f = static_cast<const ExprOp1 *>(e)->func;
                    else if ( e->rtti_isOp2() ) f = static_cast<const ExprOp2 *>(e)->func;
                    else if ( e->rtti_isOp3() ) f = static_cast<const ExprOp3 *>(e)->func;
                    else if ( e->rtti_isAddr() ) f = static_cast<const ExprAddr *>(e)->func;
                    if ( !f || !exemptCandidate(f) ) return;
                    refs[f] ++;
                    if ( inBody && plainCall ) callSites[f] ++;
                });
            };
            thisModule->functions.foreach([&](auto fn) {
                if ( fn->body ) scanRefs(fn->body, true);
            });
            for ( auto & var : thisModule->globals.each() ) {
                if ( var->init ) scanRefs(var->init, false);
            }
            for ( auto & structure : thisModule->structures.each() ) {
                for ( auto & fld : structure->fields ) {
                    if ( fld.init ) scanRefs(fld.init, false);
                }
            }
            for ( auto & kv : refs ) {
                if ( kv.second==1 && callSites[kv.first]==1 ) budgetExempt.insert(kv.first);
            }
        }
        bool forceInscopePod = options.getBoolOption("force_inscope_pod", policies.force_inscope_pod);
        if ( autoEnabled && !failed() ) {
            vector<Function *> canon;
            thisModule->functions.foreach([&](auto fn) {
                if ( canonicalizeReturns(fn, autoCfg) ) canon.push_back(fn);
            });
            for ( auto fn : canon ) InferFlagRefresh(fn, forceInscopePod).run();
            if ( !canon.empty() ) {
                astChanged();
                return true;
            }
        }
        // cheap gate: any [inline] function visible at all?
        bool anyInline = false;
        if ( mustEnabled ) {
            library.foreach([&](Module * mod) -> bool {
                if ( !anyInline ) {
                    mod->functions.find_first([&](auto fn) {
                        if ( fn->mustInline ) { anyInline = true; return true; }
                        return false;
                    });
                }
                return true;
            }, "*");
        }
        if ( !anyInline && !autoEnabled ) return false;
        InlinePatch patch(this, compileLog,
            options.getBoolOption("log_optimization", policies.log_optimization),
            mustEnabled && anyInline, autoCfg);
        vector<Function *> order;
        das_hash_set<Function *> seen;
        thisModule->functions.foreach([&](auto fn) {
            if ( fn->mustInline ) orderInlineFunctions(thisModule.get(), fn, autoCfg, order, seen);
        });
        thisModule->functions.foreach([&](auto fn) {
            orderInlineFunctions(thisModule.get(), fn, autoCfg, order, seen);
        });
        for ( auto fn : order ) {
            for ( bool again = false; patch.processFunction(fn, again); again = true ) {
                if ( autoEnabled && !failed() ) foldAfterSplice(this, fn);
                InferFlagRefresh(fn, forceInscopePod).run();
                budgetCache.erase(fn);
                blockBudgetCache.erase(fn);
                if ( failed() ) break;
                refreshAccessFlags(this, fn);
            }
            if ( failed() ) break;
        }
        if ( !patch.changed && mustEnabled && anyInline && !failed() ) {
            for ( auto fn : order ) patch.reportUnsplicedCalls(fn);
        }
        if ( patch.changed ) astChanged();
        if ( patch.logOpt && patch.logs
            && (patch.inlined || patch.inlinedAuto || patch.invokeBlocks || patch.declined) ) {
            *patch.logs << "INLINE: " << patch.inlined << " must + " << patch.inlinedAuto
                        << " auto + " << patch.invokeBlocks << " invoke-block site(s), "
                        << patch.declined << " declined in module " << thisModule->name << "\n";
        }
        if ( patch.logOpt && patch.logs && patch.unrolled ) {
            *patch.logs << "UNROLL: " << patch.unrolled << " loop(s) in module " << thisModule->name << "\n";
        }
        return patch.changed;
    }

    bool hasOpenContract ( const Function * fn ) {
        bool found = false;
        lookupExpressions(fn->body, [&](const Expression * e) {
            found = found || (isStaticAssert(e) && !isPassedStaticAssert(e));
            if ( !e->rtti_isCall() ) return;
            auto callee = static_cast<const ExprCall *>(e)->func;
            found = found || (callee && callee->hasToRunAtCompileTime);
        });
        return found;
    }
}
