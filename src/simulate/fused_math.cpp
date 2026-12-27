#include "daScript/misc/platform.h"

#include "daScript/simulate/fused_math.h"

#if DAS_FUSED_BY_CPU

namespace das_fused_vecmath {
    __m128 kernel_sin ( __m128 x );
    __m128 kernel_cos ( __m128 x );
    __m128 kernel_tan ( __m128 x );
    __m128 kernel_tanh ( __m128 x );
    void kernel_sincos ( __m128 x, __m128 & s, __m128 & c );
}

#endif

// tests/ARCHITECTURE.md#math-bits
namespace das {

#if DAS_FUSED_BY_CPU

    static const FusedMath g_kernels = {
        das_fused_vecmath::kernel_sin, das_fused_vecmath::kernel_cos, das_fused_vecmath::kernel_tan,
        das_fused_vecmath::kernel_tanh, das_fused_vecmath::kernel_sincos
    };

    const FusedMath * const g_fusedMath = das_cpu_supports("fma") ? &g_kernels : nullptr;

    bool das_math_is_fused () { return g_fusedMath != nullptr; }

#else

    const FusedMath * const g_fusedMath = nullptr;

#if defined(VECMATH_FUSED_MADD)
    bool das_math_is_fused () { return true; }
#else
    bool das_math_is_fused () { return false; }
#endif

#endif
}
