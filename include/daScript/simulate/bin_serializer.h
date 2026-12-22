#pragma once

#include "daScript/simulate/data_walker.h"
#include "daScript/simulate/simulate.h"

namespace das {
    // save ( obj, block<(bytes:array<uint8>#)>, semanticHash:uint64 )
    DAS_API vec4f _builtin_binary_save ( Context & context, SimNode_CallBase * call, vec4f * args );

    // load ( obj, bytes:array<uint8>, semanticHash:uint64 )
    DAS_API vec4f _builtin_binary_load ( Context & context, SimNode_CallBase * call, vec4f * args );
    DAS_API void _builtin_binary_load ( Context & context, LineInfo * at, TypeInfo* info, const char *data, uint64_t len, char *to, uint64_t semanticHash);
}
