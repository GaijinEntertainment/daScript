options gen2
options indenting = 4
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
options disable_auto_inline

module _lab_cuda_nv4_decode shared public

//! The nvfp4 decode lab's kernel (`cuda_nv4_decode_lab.das`): one decode loop over K/V groups on the shipped pair,
//! `nvfp4kv_quant2` and `nvfp4kv_scale_half`

require dasllama/dasllama_lint public
require cuda/cuda_kernel public
require daslib/shader_lingua_franca
require spirv/spirv_markers
require dasllama/dasllama_cuda_common public
require dasllama/dasllama_cuda_dispatch
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_kernels_common public
require dasllama/dasllama_gpu_kernels_discrete public
require daslib/templates
require daslib/typemacro_boost

struct LabNv4DecodeArgs {
    groups : uint     //! the groups a thread decodes
    ngroups : uint    //! the groups the data holds, nine words each: eight of codes, one of four scale bytes
}

//! A thread decodes `groups` groups of 64 elements as the mirror's shadow pass does - a scale a sub-block of sixteen, two
//! codes a byte - and stores the sum of the scaled values
[cuda_dispatch(name = "lab_nv4_decode", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuLabNv4Decode {
    @ssbo @binding = 0 @readonly data : array<uint>
    @ssbo @binding = 1 outf : array<float>
    @kargs pa : LabNv4DecodeArgs

    [cuda_kernel(local_size_x = 256, name = "lab_nv4_decode_cuda")]
    def run {
        let t = gl_GlobalInvocationID.x
        var acc = 0.0
        var g = 0u
        while (g < pa.groups) {
            let gi = ((t * 7u + g) % pa.ngroups) * 9u
            let sw = data[gi + 8u]
            for [unroll] (wi in range(8)) {
                let w = data[gi + uint(wi)]
                let sc = nvfp4kv_scale_half((sw >> uint((wi / 2) * 8)) & 255u)
                for [unroll] (bk in range(4)) {
                    let by = (w >> uint(bk * 8)) & 255u
                    acc += (nvfp4kv_quant2(by & 15u) + nvfp4kv_quant2(by >> 4u)) * sc
                }
            }
            g++
        }
        outf[t] = acc
    }
}
