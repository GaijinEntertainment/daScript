// Fail-closed fixture: a struct that holds an image, an
// acceleration structure or a cooperative matrix can't be a
// buffer element, and neither can the matrix; the layout would
// store the placeholder field.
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

struct WithTile {
    scale : float
    tile : coopmatAcc_f32_16x16
}

var @ssbo @set = 0 @binding = 2 fc_with_tile : array<WithTile>
var @ssbo @set = 0 @binding = 3 fc_tiles : array<coopmatA_f16_16x16>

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

[compute_shader(local_size_x=64, name="fc_tile_in_buffer_spv")]
def fc_tile_in_buffer {
    let i = gl_GlobalInvocationID.x
    fc_with_tile[i].scale = fc_with_tile[i].scale * 2.0
}

[compute_shader(local_size_x=64, name="fc_tile_element_spv")]
def fc_tile_element {
    let i = gl_GlobalInvocationID.x
    fc_tiles[i] = fc_tiles[i + 1u]
}
