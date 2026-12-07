// Fail-closed fixture: a @uniform member of type double. MSL has no
// 64-bit float, so the emitter names the member types it lowers and
// refuses the member.

expect 50501

options gen2

require metal/msl_shader

class FcUniformElemDouble {
    @ssbo @binding = 0 dst : array<float>
    @uniform @binding = 1 k : double

    [metal_kernel(name="fc_uniform_elem_double_msl")]
    def kern {
        let i = gl_GlobalInvocationID.x
        dst[i] = float(k)
    }
}
