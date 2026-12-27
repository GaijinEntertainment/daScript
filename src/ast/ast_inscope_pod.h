#pragma once

#include "daScript/ast/ast.h"

namespace das {

    enum class InScopePodRewrite { stackLiteral, scopeCollect, moveCollect };

    string inScopePodRefusal ( const Function * func, InScopePodRewrite rewrite );
    string inScopePodSite ( const Function * func );
    ExprMakeArray * heapArrayLiteral ( Expression * expr );
    bool literalElementsOwnHeap ( const ExprMakeArray * literal );
    ExprMakeArray * stackLoopLiteral ( Expression * source );
    DAS_API bool isOpaqueHandle ( const TypeDecl * type );
    DAS_API bool holdsNoHeap ( const TypeDecl * type, bool handleIsValue );
    bool holdsNoHeap ( const Structure * type, bool handleIsValue );

}
