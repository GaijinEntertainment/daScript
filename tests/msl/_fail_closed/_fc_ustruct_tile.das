// Fail-closed fixture: a cooperative matrix as a @uniform struct must
// be rejected by name; its placeholder field would lower as a uint.

expect 50501

options gen2

require metal/msl_shader
require spirv/spirv_builtins

class FcUstructTile {
    @ssbo @binding = 0 dst : array<float>
    @uniform @binding = 1 tile : coopmatA_f16_16x16

    [metal_kernel(name="fc_ustruct_tile_msl")]
    def kern {
        dst[gl_GlobalInvocationID.x] = 1.0
    }
}
