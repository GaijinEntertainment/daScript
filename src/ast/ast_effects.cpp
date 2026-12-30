#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_expressions.h"
#include "ast_effects.h"

namespace das {

    bool isCheckedAccess ( const Expression * expr ) {
        if ( expr->rtti_isNullCoalescing() ) return false;
        if ( expr->rtti_isAt() || expr->rtti_isPtr2Ref() ) return true;
        if ( !expr->rtti_isField() ) return false;
        auto object = static_cast<const ExprField *>(expr)->value;
        return object->type && object->type->isPointer();
    }

    bool isCheckedDivision ( const Expression * expr ) {
        if ( !expr->rtti_isOp2() ) return false;
        auto op2 = static_cast<const ExprOp2 *>(expr);
        if ( op2->op!="/" && op2->op!="%" && op2->op!="/=" && op2->op!="%=" ) return false;
        auto dividend = op2->left->type;
        if ( !dividend || !(dividend->isSignedIntegerOrIntVec() || dividend->isUnsignedIntegerOrIntVec()) ) return false;
        auto divisor = op2->right;
        bool literal = divisor->rtti_isConstant() && divisor->type && divisor->type->isInteger();
        return !literal || constEquals(divisor, 0) || constEquals(divisor, -1);
    }

    bool isVec3InMemory ( const Expression * expr ) {
        auto type = expr->type;
        if ( !type || !type->isVectorType() || type->getVectorDim()!=3 ) return false;
        if ( expr->rtti_isVar() ) {
            auto var = static_cast<const ExprVar *>(expr)->variable;
            return !var || var->global || var->type->ref;
        }
        if ( expr->rtti_isSwizzle() ) return type->ref || static_cast<const ExprSwizzle *>(expr)->r2v;
        return type->ref || expr->rtti_isField() || expr->rtti_isAt() || expr->rtti_isAsVariant() || expr->rtti_isNullCoalescing();
    }

    bool nodeRaises ( Expression * expr ) {
        if ( expr->rtti_isAsVariant() || expr->rtti_isInvoke() || expr->rtti_isAssert() ) return true;
        if ( !isCheckedAccess(expr) ) return false;
        if ( expr->rtti_isAt() ) return !static_cast<ExprAt *>(expr)->noBoundCheck;
        if ( expr->rtti_isPtr2Ref() ) return !static_cast<ExprPtr2Ref *>(expr)->unsafeDeref;
        return !static_cast<ExprField *>(expr)->unsafeDeref;
    }

    bool isMutatingIndex ( const ExprAt * expr ) {
        auto indexed = expr->subexpr->type;
        return ( indexed->isHandle() && indexed->annotation->isIndexMutable(expr->index->type) ) || indexed->isGoodTableType();
    }

    // src/ast/ARCHITECTURE_INLINE_PASS.md#unreferenced-instances
    bool canOnlyBeCalled ( const Function * fn ) {
        return fn->privateFunction && fn->body && !fn->builtIn && !fn->isTemplate
            && !fn->addr && !fn->addressTaken && !fn->exports
            && !fn->init && !fn->shutdown && !fn->lateInit && !fn->macroFunction;
    }

    bool isLanguageFunction ( const Function * fn ) {
        return !fn || (fn->builtIn && fn->module->name=="$");
    }

    static bool isHandledOperand ( const Expression * expr ) {
        return expr->type && expr->type->isHandle();
    }

    bool isLanguageOperator ( const ExprOp1 * expr ) {
        return isLanguageFunction(expr->func) && !isHandledOperand(expr->subexpr);
    }

    bool isLanguageOperator ( const ExprOp2 * expr ) {
        return isLanguageFunction(expr->func) && !isHandledOperand(expr->left) && !isHandledOperand(expr->right);
    }

    static bool isMove ( const Expression * expr ) {
        return expr->__rtti && strcmp(expr->__rtti, "ExprMove")==0;
    }

    bool mayWriteUnseenMemory ( Expression * expr ) {
        constexpr uint32_t CSE_TRANSPARENT_CALL_EFFECTS =
              uint32_t(SideEffects::modifyArgument)
            | uint32_t(SideEffects::captureString);
        if ( !expr->rtti_isCallLikeExpr() || expr->noSideEffects ) return false;
        if ( expr->rtti_isCopy() || expr->rtti_isClone() || isMove(expr) ) return false;
        if ( expr->rtti_isCallFunc() ) {
            auto func = static_cast<ExprCallFunc *>(expr)->func;
            if ( func && !(func->observableEffects() & ~CSE_TRANSPARENT_CALL_EFFECTS) ) return false;
        }
        return true;
    }

    bool callRaises ( Function * fn ) {
        return fn && (fn->mayRaise() || (!fn->builtIn && !fn->knownSideEffects));
    }

    bool isCountedSource ( const Expression * src ) {
        return src->type && (src->type->isRange() || src->type->isGoodArrayType() || src->type->isArray());
    }

    static bool walksTable ( Expression * src ) {
        if ( !src->rtti_isCall() ) return false;
        auto fn = static_cast<ExprCall *>(src)->func;
        return fn && (fn->isBuiltinGenericInstance("keys") || fn->isBuiltinGenericInstance("values"));
    }

    // src/ast/ARCHITECTURE_EFFECTS.md#loops-that-may-not-end
    bool nodeMayNotEnd ( Expression * expr ) {
        if ( expr->rtti_isWhile() || expr->rtti_isGoto() ) return true;
        if ( !expr->rtti_isFor() ) return false;
        for ( auto & src : static_cast<ExprFor *>(expr)->sources ) {
            if ( !isCountedSource(src) && !walksTable(src) ) return true;
        }
        return false;
    }

    bool callCompletes ( Function * fn ) {
        return !fn || (!callRaises(fn) && !fn->mayNotEnd());
    }

    bool droppable ( Expression * expr ) {
        return expr && expr->noSideEffects && !expr->mayRaise;
    }

    // src/ast/ARCHITECTURE_EFFECTS.md#macro-owned-shape
    static bool leavesShapeAlone ( const string & name ) {
        return name=="export" || name=="unused_argument" || name=="tag_function" || name=="nodiscard"
            || name=="deprecated" || name=="no_lint" || name=="arch" || name=="marker"
            || name=="try_inline"
            || name=="inline" || name=="never_inline";
    }

    static const Annotation * annotationOutside ( const Function * fn, bool ignoreJit, bool ignoreUnsafeDeref ) {
        for ( auto & ann : fn->annotations ) {
            if ( !ann->annotation ) continue;
            auto & name = ann->annotation->name;
            if ( leavesShapeAlone(name) ) continue;
            if ( name=="hint" || (ignoreJit && name=="jit") ) continue;
            if ( ignoreUnsafeDeref && name=="unsafe_deref" ) continue;
            return &*ann->annotation;
        }
        return nullptr;
    }

    const Annotation * macroAnnotation ( const Function * fn, bool ignoreUnsafeDeref ) {
        return annotationOutside(fn, false, ignoreUnsafeDeref);
    }

    // src/ast/ARCHITECTURE_EFFECTS.md#macro-owned-shape
    bool hasMacroOwnedShape ( const Function * fn ) {
        if ( fn->generated && !fn->lambda && !fn->localFunction ) return true;
        return annotationOutside(fn, true, false)!=nullptr;
    }

    Expression * peelCasts ( Expression * expr ) {
        while ( expr && expr->rtti_isCast() ) expr = static_cast<ExprCast *>(expr)->subexpr;
        return expr;
    }

    bool rootsInVar ( Expression * expr ) {
        auto root = peelCasts(expr);
        return root && root->rtti_isVar();
    }

    bool isPlace ( Expression * expr ) {
        return rootsInVar(expr) || (expr->type && expr->type->ref);
    }

    // src/ast/ARCHITECTURE_LITERAL_MOVE.md#literal-effects
    bool literalHasEffects ( Expression * literal, const Expression * before ) {
        bool reached = false;
        auto movesPlace = [&]( Expression * value, bool moved ) {
            reached = reached || (value && value==before);
            return !reached && value && moved && isPlace(value);
        };
        auto movesField = [&]( auto & field ) { return movesPlace(field->value, field->moveSemantics); };
        if ( literal->rtti_isMakeStruct() ) {
            auto mks = static_cast<ExprMakeStruct *>(literal);
            if ( mks->constructor && mks->constructor->hasObservableEffects() ) return true;
            return (mks->block && !before) || any_of(mks->structs.begin(), mks->structs.end(), [&]( auto & fields ) {
                return any_of(fields->begin(), fields->end(), movesField);
            });
        }
        if ( literal->rtti_isMakeVariant() ) {
            auto & variants = static_cast<ExprMakeVariant *>(literal)->variants;
            return any_of(variants.begin(), variants.end(), movesField);
        }
        auto & values = static_cast<ExprMakeArray *>(literal)->values;
        return any_of(values.begin(), values.end(), [&]( auto & value ) { return movesPlace(value, !value->type->canCopy()); });
    }

    bool isMovableTemporary ( Expression * init ) {
        if ( !init->type || !init->type->canMove() ) return false;
        if ( init->rtti_isMakeLocal() || init->rtti_isMakeBlock() || init->rtti_isAscend() ) return true;
        if ( init->rtti_isCallFunc() ) {
            auto func = static_cast<ExprCallFunc *>(init)->func;
            return func && func->result && !func->result->ref;
        }
        return init->rtti_isInvoke() && static_cast<ExprInvoke *>(init)->isCopyOrMove();
    }

    // src/ast/ARCHITECTURE_LITERAL_MOVE.md#literal-element-move
    bool isTemporaryElement ( Expression * init, bool throughCasts ) {
        if ( throughCasts ) init = peelCasts(init);
        if ( isMovableTemporary(init) ) return true;
        if ( !init->rtti_isOp3() ) return false;
        auto op3 = static_cast<ExprOp3 *>(init);
        return isTemporaryElement(op3->left, throughCasts) && isTemporaryElement(op3->right, throughCasts);
    }

    bool hasHint ( const Function * fn, const string & name ) {
        for ( auto & ann : fn->annotations ) {
            if ( ann->annotation && ann->annotation->name=="hint" && ann->arguments.getBoolOption(name, false) ) return true;
        }
        return false;
    }

    HintState hintState ( const Function * fn, const string & name ) {
        auto state = HintState::unset;
        for ( auto & ann : fn->annotations ) {
            if ( !ann->annotation || ann->annotation->name!="hint" ) continue;
            if ( auto arg = ann->arguments.find(name, Type::tBool) ) state = arg->bValue ? HintState::on : HintState::off;
        }
        return state;
    }

    // src/ast/ARCHITECTURE_EFFECTS.md#hints-across-a-splice
    string hintMissingFrom ( const Function * target, const Function * hinted ) {
        for ( auto & ann : hinted->annotations ) {
            if ( !ann->annotation || ann->annotation->name!="hint" ) continue;
            for ( auto & arg : ann->arguments ) {
                bool on = arg.type==Type::tBool && arg.bValue;
                if ( on && arg.name!="alwaysinline" && !hasHint(target, arg.name) ) return arg.name;
            }
        }
        return "";
    }
}
