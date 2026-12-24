#pragma once

#include "daScript/ast/ast.h"

#include <optional>

namespace das {

    struct ProgramCfg;

    std::optional<int64_t> constIntValue ( const Expression * e );
    std::optional<std::pair<int64_t,int64_t>> constRange ( const Expression * src );   // (from, to)

    // Mark the accesses that run unchecked: the ones the function gave up (ARCHITECTURE_EFFECTS.md#unchecked-splices),
    // and provably-in-range ExprAt nodes, using CFG range facts (opt-in via bound_check_elision).
    void markUncheckedAccess ( Program * program, const ProgramCfg * pcfg, TextWriter & logs );

}
