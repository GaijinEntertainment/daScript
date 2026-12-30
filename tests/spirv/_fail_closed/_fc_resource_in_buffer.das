// Fail-closed fixture: a struct that holds an image or an
// acceleration structure can't be a buffer element; the layout
// would store the resource's placeholder field.
expect 50501

options gen2

require spirv/spirv_shader
require spirv/spirv_builtins

struct WithImage {
    scale : float
    img : image2D
}

struct WithTlas {
    scale : float
    tlas : accelerationStructureEXT
}

var @ssbo @set = 0 @binding = 0 fc_with_image : array<WithImage>
var @ssbo @set = 0 @binding = 1 fc_with_tlas : array<WithTlas>

[compute_shader(local_size_x=64, name="fc_image_in_buffer_spv")]
def fc_image_in_buffer {
    let i = gl_GlobalInvocationID.x
    fc_with_image[i].scale = fc_with_image[i].scale * 2.0
}

[compute_shader(local_size_x=64, name="fc_tlas_in_buffer_spv")]
def fc_tlas_in_buffer {
    let i = gl_GlobalInvocationID.x
    fc_with_tlas[i].scale = fc_with_tlas[i].scale * 2.0
}
