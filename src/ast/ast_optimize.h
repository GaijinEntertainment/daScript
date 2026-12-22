#pragma once

#include "daScript/ast/ast.h"

namespace das {
    // optimization pass (compiler lib); runs after type inference
    void optimizeProgram ( Program * program, TextWriter & logs, ModuleGroup & libGroup );

    // [inline] shape contract (ast_inline.cpp); shared between the patch pass (skips
    // non-conforming callees) and the annotation lint hook (reports them as errors)
    bool canFunctionInline ( Function * fn, string & err );
    bool isInlineRecursionFree ( Function * fn, string & err );
    bool exprReturns ( ExpressionPtr expr );
}
