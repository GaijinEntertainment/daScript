// Fail-closed fixture: a call named simdgroup_barrier with an
// argument - a same-module overload the emitter reaches by name.
// The barrier lowers only as the no-argument builtin.

expect 50501

options gen2

require metal/msl_shader

def simdgroup_barrier(x : uint) {
}

class FcSimdgroupBarrierArgs {
    @ssbo @binding = 0 dst : array<uint>

    [metal_kernel(name="fc_simdgroup_barrier_args_msl")]
    def kern {
        let i = gl_GlobalInvocationID.x
        simdgroup_barrier(i)
        dst[i] = i
    }
}
