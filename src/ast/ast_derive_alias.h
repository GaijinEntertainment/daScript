#pragma once

#include "daScript/ast/ast.h"

namespace das {

    bool mayReadDestination ( Expression * value, Expression * dest );

    class SymbolUseScope {
    public:
        SymbolUseScope ( Program * prog );
        ~SymbolUseScope ();
    protected:
        Program * program;
        das_hash_map<const Function *, FunctionSymbolState> savedFunctions;
        das_hash_map<const Variable *, VariableSymbolState> savedVariables;
    };

    // src/ast/ARCHITECTURE_INLINE.md#inline-assignment-order
    // src/ast/ARCHITECTURE_ALIASING.md#in-place-build-aliases
    class AssignmentBuildOracle {
    public:
        AssignmentBuildOracle ( Program * prog ) : program(prog) {}
        bool buildsInDestination ( Function * enclosing, ExprOp2 * assign );
    protected:
        void deriveAliasFacts ();
        Program * program;
        unique_ptr<SymbolUseScope> marks;
    };

}
