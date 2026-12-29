#include "daScript/misc/platform.h"

#include "daScript/simulate/fused_math.h"

#if DAS_SECOND_VECMATH

namespace das_second_vecmath {
    vec4f kernel_sin ( vec4f x );
    vec4f kernel_cos ( vec4f x );
    vec4f kernel_tan ( vec4f x );
    vec4f kernel_tanh ( vec4f x );
    void kernel_sincos ( vec4f x, vec4f & s, vec4f & c );
}

#endif

// tests/ARCHITECTURE.md#math-bits
namespace das {

#if DAS_SECOND_VECMATH
    const MathKernels g_secondVecmath = {
        das_second_vecmath::kernel_sin, das_second_vecmath::kernel_cos, das_second_vecmath::kernel_tan,
        das_second_vecmath::kernel_tanh, das_second_vecmath::kernel_sincos
    };
#endif

#if DAS_FUSED_BY_CPU

    const MathKernels * const g_fusedMath = das_cpu_supports("fma") ? &g_secondVecmath : nullptr;

    bool das_math_is_fused () { return g_fusedMath != nullptr; }

#else

    const MathKernels * const g_fusedMath = nullptr;

#if defined(VECMATH_FUSED_MADD)
    bool das_math_is_fused () { return true; }
#else
    bool das_math_is_fused () { return false; }
#endif

#endif
}
