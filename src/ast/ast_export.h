#pragma once

#include "daScript/ast/ast.h"

namespace das {
    uint64_t getVariableListAotHash ( const Program * program, const vector<const Variable *> & globs, uint64_t initHash );
}
