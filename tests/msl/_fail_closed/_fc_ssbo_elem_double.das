// Fail-closed fixture: an @ssbo buffer of doubles. MSL has no 64-bit
// float, so the emitter names the element types it lowers and refuses
// the member.

expect 50501

options gen2

require metal/msl_shader

class FcSsboElemDouble {
    @ssbo @binding = 0 src : array<double>
    @ssbo @binding = 1 dst : array<float>

    [metal_kernel(name="fc_ssbo_elem_double_msl")]
    def kern {
        let i = gl_GlobalInvocationID.x
        dst[i] = float(src[i])
    }
}
