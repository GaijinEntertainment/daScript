options gen2
options indenting = 4
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
options disable_auto_inline

module _lab_cuda_nv4_decode shared public

//! The nvfp4 decode lab's kernels (`cuda_nv4_decode_lab.das`): one decode loop over K/V groups, stamped a form of the
//! e2m1 code's value and a form of the scale byte's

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
require daslib/math_bits   // uint_bits_to_float

struct LabNv4DecodeArgs {
    groups : uint     //! the groups a thread decodes
    ngroups : uint    //! the groups the data holds, nine words each: eight of codes, one of four scale bytes
}

//! an e2m1 nibble's doubled value off a packed table of the eight magnitudes
def lab_quant2_table(n : uint) : float {
    let mag = int((0xC8643210u >> ((n & 7u) << 2u)) & 15u)
    return float((n & 8u) != 0u ? -mag : mag)
}

//! a scale byte at half its value with no branch: the subnormal and the normal both built, the NaN code off its bits
def lab_scale_half_select(b : uint) : float {
    let a = b & 0x7Fu
    let v = a < 8u ? float(a) * 0.0009765625 : uint_bits_to_float((a << 20u) + 0x3B800000u)
    return a == 0x7Fu ? uint_bits_to_float(0x7F800000u | b) : v
}

//! A thread decodes `groups` groups of 64 elements as the mirror's shadow pass does - a scale a sub-block of sixteen, two
//! codes a byte - and stores the sum of the scaled values
[ |> template_struct_instance]
class template LabNv4DecodeT {
    @ssbo @binding = 0 @readonly data : array<uint>
    @ssbo @binding = 1 outf : array<float>
    @kargs pa : LabNv4DecodeArgs
    @template_constant QTABLE : bool = false    //!< the code's value off the packed table, else `nvfp4kv_quant2`
    @template_constant SSELECT : bool = false   //!< the scale with no branch, else `nvfp4kv_scale_half`

    def quant(n : uint) : float {
        static_if (QTABLE) {
            return lab_quant2_table(n)
        } else {
            return nvfp4kv_quant2(n)
        }
    }

    def scale(b : uint) : float {
        static_if (SSELECT) {
            return lab_scale_half_select(b)
        } else {
            return nvfp4kv_scale_half(b)
        }
    }

    def decode_body {
        let t = gl_GlobalInvocationID.x
        var acc = 0.0
        var g = 0u
        while (g < pa.groups) {
            let gi = ((t * 7u + g) % pa.ngroups) * 9u
            let sw = data[gi + 8u]
            for [unroll] (wi in range(8)) {
                let w = data[gi + uint(wi)]
                let sc = scale((sw >> uint((wi / 2) * 8)) & 255u)
                for [unroll] (bk in range(4)) {
                    let by = (w >> uint(bk * 8)) & 255u
                    acc += (quant(by & 15u) + quant(by >> 4u)) * sc
                }
            }
            g++
        }
        outf[t] = acc
    }
}

[cuda_dispatch(name = "lab_nv4_decode", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuLabNv4Decode : LabNv4DecodeT {
    [cuda_kernel(local_size_x = 256, name = "lab_nv4_decode_cuda")]
    def run {
        decode_body()
    }
}

[cuda_dispatch(name = "lab_nv4_decode_q", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuLabNv4DecodeQ : LabNv4DecodeT {
    override QTABLE = true

    [cuda_kernel(local_size_x = 256, name = "lab_nv4_decode_q_cuda")]
    def run {
        decode_body()
    }
}

[cuda_dispatch(name = "lab_nv4_decode_s", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuLabNv4DecodeS : LabNv4DecodeT {
    override SSELECT = true

    [cuda_kernel(local_size_x = 256, name = "lab_nv4_decode_s_cuda")]
    def run {
        decode_body()
    }
}

[cuda_dispatch(name = "lab_nv4_decode_qs", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuLabNv4DecodeQS : LabNv4DecodeT {
    override QTABLE = true
    override SSELECT = true

    [cuda_kernel(local_size_x = 256, name = "lab_nv4_decode_qs_cuda")]
    def run {
        decode_body()
    }
}
