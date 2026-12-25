#pragma once

#include "daScript/ast/ast.h"

namespace das {
    // src/ast/ARCHITECTURE_GC.md#type-remap
    void gc_collect_type ( TypeDeclPtr & slot, gc_root * target, gc_root * from );
}
