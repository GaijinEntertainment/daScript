#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_expressions.h"
#include "ast_effects.h"

namespace das {

    bool nodeRaises ( Expression * expr ) {
        if ( expr->rtti_isAsVariant() || expr->rtti_isInvoke() || expr->rtti_isAssert() ) return true;
        if ( expr->rtti_isAt() ) {
            return !static_cast<ExprAt *>(expr)->noBoundCheck;
        }
        if ( expr->rtti_isPtr2Ref() ) {
            return !static_cast<ExprPtr2Ref *>(expr)->unsafeDeref;
        }
        if ( expr->rtti_isField() ) {
            auto field = static_cast<ExprField *>(expr);
            return !field->unsafeDeref && field->value->type && field->value->type->isPointer();
        }
        return false;
    }

    bool callRaises ( Function * fn ) {
        return fn && (fn->mayRaise() || (!fn->builtIn && !fn->knownSideEffects));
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
            if ( !src->type ) return true;
            bool counted = src->type->isRange() || src->type->isGoodArrayType() || src->type->isArray() || walksTable(src);
            if ( !counted ) return true;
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
            || name=="deprecated" || name=="no_lint" || name=="arch" || name=="marker";
    }

    static const Annotation * annotationOutside ( const Function * fn, bool alsoHotMarks ) {
        for ( auto & ann : fn->annotations ) {
            if ( !ann->annotation ) continue;
            auto & name = ann->annotation->name;
            if ( leavesShapeAlone(name) ) continue;
            if ( alsoHotMarks && (name=="jit" || name=="hint" || name=="unsafe_deref") ) continue;
            return &*ann->annotation;
        }
        return nullptr;
    }

    const Annotation * macroAnnotation ( const Function * fn ) {
        return annotationOutside(fn, false);
    }

    // src/ast/ARCHITECTURE_EFFECTS.md#macro-owned-shape
    bool hasMacroOwnedShape ( const Function * fn ) {
        if ( fn->generated && !fn->lambda && !fn->localFunction ) return true;
        return annotationOutside(fn, true)!=nullptr;
    }

    bool hasHint ( const Function * fn, const char * name ) {
        for ( auto & ann : fn->annotations ) {
            if ( ann->annotation->name=="hint" && ann->arguments.getBoolOption(name, false) ) return true;
        }
        return false;
    }
}
