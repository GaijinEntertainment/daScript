// Fail-closed fixture: the placeholder field of a cooperative
// matrix can't be read, written or initialized by a kernel; the
// field is private, so the compiler refuses it for every emitter.
expect 30900:2, 30936

options gen2

require spirv/spirv_shader
require spirv/spirv_builtins

var @ssbo @set = 0 @binding = 0 fc_out : array<uint>

[compute_shader(local_size_x=64, name="fc_tile_placeholder_spv")]
def fc_tile_placeholder {
    var tile = coopmatAcc_f32_16x16(placeholder = 1u)
    tile.placeholder = 2u
    fc_out[gl_GlobalInvocationID.x] = tile.placeholder
}
