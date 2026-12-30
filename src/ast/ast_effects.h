#pragma once

#include "daScript/ast/ast.h"

namespace das {
    struct ExprAt;
    struct ExprOp1;
    struct ExprOp2;
    bool nodeRaises ( Expression * expr );
    bool callRaises ( Function * fn );
    bool mayWriteUnseenMemory ( Expression * expr );
    bool isCountedSource ( const Expression * src );
    bool isCheckedAccess ( const Expression * expr );
    bool isCheckedDivision ( const Expression * expr );
    bool isVec3InMemory ( const Expression * expr );
    bool constEquals ( Expression * e, double v );
    bool canOnlyBeCalled ( const Function * fn );
    bool isLanguageFunction ( const Function * fn );
    bool isLanguageOperator ( const ExprOp1 * expr );
    bool isLanguageOperator ( const ExprOp2 * expr );
    bool hasOpenContract ( const Function * fn );
    bool nodeMayNotEnd ( Expression * expr );
    bool callCompletes ( Function * fn );
    void armFoldingLoopBudget ();
    void spendFoldingLoopBudget ( Context & context );
    bool droppable ( Expression * expr );
    bool isMutatingIndex ( const ExprAt * expr );
    Expression * peelCasts ( Expression * expr );
    bool rootsInVar ( Expression * expr );
    bool isPlace ( Expression * expr );
    bool literalHasEffects ( Expression * literal, const Expression * before = nullptr );
    bool isMovableTemporary ( Expression * init );
    bool isTemporaryElement ( Expression * init, bool throughCasts = false );
    const Annotation * macroAnnotation ( const Function * fn, bool ignoreUnsafeDeref );
    bool hasMacroOwnedShape ( const Function * fn );
    bool hasHint ( const Function * fn, const string & name );
    enum class HintState { unset, off, on };
    HintState hintState ( const Function * fn, const string & name );
    string hintMissingFrom ( const Function * target, const Function * hinted );
    void refreshAccessFlags ( Program * prog, Function * fn );
    void foldAfterSplice ( Program * prog, Function * fn );
    // a global of a frozen (already compiled) module is read-only: module jobs that require it
    // must not stamp its flags. src/ast/ARCHITECTURE_COMPILE_MODULES.md#compile-workers
    inline bool isFrozenGlobal ( const Variable * var ) {
        return var->module && var->module->frozen;
    }
}
