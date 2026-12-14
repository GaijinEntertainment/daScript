// Fail-closed fixture: a LOCAL of a wide small-lane type is rejected
// with the CPU-only diagnostic.

expect 50501

options gen2

require metal/msl_shader

class FcLatticeWide32Local {
    @ssbo @binding = 0 src : array<uint>
    @ssbo @binding = 1 dst : array<uint>

    [metal_kernel(name="fc_lattice_wide32_local_msl")]
    def kern {
        let i = gl_GlobalInvocationID.x
        var t : half32
        dst[i] = src[i]
    }
}
