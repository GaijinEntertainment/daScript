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

}
