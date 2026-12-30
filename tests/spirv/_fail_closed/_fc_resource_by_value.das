// Fail-closed fixture: a sampler or an acceleration structure
// passed by value to a helper must be rejected by name; its
// placeholder field would give it a struct type of its own.
expect 50501

options gen2

require spirv/spirv_shader
require spirv/spirv_builtins

var @set = 0 @binding = 0 fc_tex : sampler2D
var @set = 0 @binding = 1 fc_tlas : accelerationStructureEXT
var @ssbo @set = 0 @binding = 2 fc_out : array<float>

def scale_with_sampler(_tex : sampler2D; x : float) : float => x * 2.0

def scale_with_tlas(_tlas : accelerationStructureEXT; x : float) : float => x * 2.0

[compute_shader(local_size_x=64, name="fc_sampler_by_value_spv")]
def fc_sampler_by_value {
    let i = gl_GlobalInvocationID.x
    fc_out[i] = scale_with_sampler(fc_tex, fc_out[i])
}

[compute_shader(local_size_x=64, name="fc_tlas_by_value_spv")]
def fc_tlas_by_value {
    let i = gl_GlobalInvocationID.x
    fc_out[i] = scale_with_tlas(fc_tlas, fc_out[i])
}
