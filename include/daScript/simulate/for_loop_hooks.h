#pragma once

#include "daScript/simulate/simulate.h"

namespace das {

    struct ForLoopHooks {
        static __forceinline void iteration ( Context & ) {}
        static __forceinline void step ( Context &, SimNode * ) {}
        static __forceinline SimNode * body ( SimNode * hoisted, SimNode ** ) { return hoisted; }
    };

    struct ForLoopKeepAliveHooks : ForLoopHooks {
        static __forceinline void iteration ( Context & context ) { DAS_KEEPALIVE_LOOP(&context); }
    };

    struct ForLoopDebugHooks : ForLoopHooks {
        static __forceinline void step ( Context & context, SimNode * node ) { DAS_SINGLE_STEP(context,node->debugInfo,true); }
        static __forceinline SimNode * body ( SimNode *, SimNode ** list ) { return list[0]; }
    };

}
