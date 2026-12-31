// Fail-closed fixture: a sampler, an acceleration structure or a
// cooperative matrix passed by value to a helper, and a matrix
// built in the shader, must be rejected by name; the placeholder
// field would give each a struct type of its own.
expect 50501

options gen2

require spirv/spirv_shader
require spirv/spirv_builtins

var @set = 0 @binding = 0 fc_tex : sampler2D
var @set = 0 @binding = 1 fc_tlas : accelerationStructureEXT
var @ssbo @set = 0 @binding = 2 fc_out : array<float>

def scale_with(_resource; x : float) : float => x * 2.0

[compute_shader(local_size_x=64, name="fc_sampler_by_value_spv")]
def fc_sampler_by_value {
    let i = gl_GlobalInvocationID.x
    fc_out[i] = scale_with(fc_tex, fc_out[i])
}

[compute_shader(local_size_x=64, name="fc_tlas_by_value_spv")]
def fc_tlas_by_value {
    let i = gl_GlobalInvocationID.x
    fc_out[i] = scale_with(fc_tlas, fc_out[i])
}

[compute_shader(local_size_x=64, name="fc_tile_by_value_spv")]
def fc_tile_by_value {
    let i = gl_GlobalInvocationID.x
    var tile : coopmatAcc_f32_16x16
    fc_out[i] = scale_with(tile, fc_out[i])
}

[compute_shader(local_size_x=64, name="fc_tile_built_spv")]
def fc_tile_built {
    let tile = coopmatA_f16_16x16()
    var b : coopmatB_f16_16x16
    var acc : coopmatAcc_f16_16x16
    coopmatStore(coopmatMulAdd(tile, b, acc), fc_out, 0, 16, 0)
}
