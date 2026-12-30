// Fail-closed fixture: the placeholder field of a shader resource
// must not be readable, through a value or a reference local.
expect 50501

options gen2

require spirv/spirv_shader
require spirv/spirv_builtins

var @set = 0 @binding = 0 fc_tex : sampler2D
var @set = 0 @binding = 1 @format = "rgba8" fc_img : image2D
var @set = 0 @binding = 2 fc_tlas : accelerationStructureEXT
var @ssbo @set = 0 @binding = 3 fc_out : array<uint>

[compute_shader(local_size_x=64, name="fc_field_of_local_spv")]
def fc_field_of_local {
    let tex = fc_tex
    fc_out[gl_GlobalInvocationID.x] = tex.texture2D
}

[compute_shader(local_size_x=64, name="fc_field_of_reference_spv")]
def fc_field_of_reference {
    let img & = fc_img
    fc_out[gl_GlobalInvocationID.x] = img.texture2D
}

[compute_shader(local_size_x=64, name="fc_field_of_tlas_spv")]
def fc_field_of_tlas {
    let tlas = fc_tlas
    fc_out[gl_GlobalInvocationID.x] = tlas.topLevelAS
}
