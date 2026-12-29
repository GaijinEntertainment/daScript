#include "daScript/misc/platform.h"

#include "daScript/simulate/fused_math.h"

// tests/ARCHITECTURE.md#math-bits
namespace das {

    // include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#build-fuses
#if defined(VECMATH_FUSED_MADD)
    bool das_math_is_fused () { return true; }
#else
    bool das_math_is_fused () { return false; }
#endif
}
