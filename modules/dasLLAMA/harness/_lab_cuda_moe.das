options gen2
options indenting = 4
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
options disable_auto_inline

module _lab_cuda_moe shared public

//! The expert lab's own kernels (`cuda_moe_lab.das`): the candidates and floors the shipped launches are timed against

require dasllama/dasllama_lint public
require cuda/cuda_kernel public
require daslib/shader_lingua_franca
require spirv/spirv_markers
require dasllama/dasllama_cuda_common public
require dasllama/dasllama_cuda_dispatch
require dasllama/dasllama_gpu_kernels_common public
require dasllama/dasllama_gpu_kernels_discrete public
require daslib/templates
require daslib/typemacro_boost

struct LabReadArgs {
    nexp : uint    //! the experts read
    bpe : uint     //! the blocks an expert's stack is cut into
    per : uint     //! the 16-byte words a thread reads in a row
    wpe : uint     //! the 16-byte words an expert's stack holds
}

//! A recurrent step's state traffic stood in for: `nexp` blocks each write 256 x `per` 16-byte words, nothing read
[cuda_dispatch(name = "lab_moe_write", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuLabMoeWrite {
    @ssbo @binding = 0 outq4 : array<uint4>
    @kargs pa : LabReadArgs

    [cuda_kernel(local_size_x = 256, name = "lab_moe_write_cuda")]
    def run {
        let b = gl_WorkGroupID.x
        let t = gl_LocalInvocationID.x
        let base = (b * 256u + t) * pa.per
        var i = 0u
        while (i < pa.per) {
            outq4[base + i] = uint4(base + i, t, b, i)
            i++
        }
    }
}

//! The memory floor of an expert launch: every byte of `nexp` experts' stacks read once and folded, nothing computed. A
//! block reads one contiguous piece of one expert, a thread `per` 16-byte words in a row; the fold stores only on a
//! pattern no hashed plane holds, so the reads stand and nothing is written
[cuda_dispatch(name = "lab_moe_read", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuLabMoeRead {
    @ssbo @binding = 0 @readonly wq4 : array<uint4>     //! a stack's device units as 16-byte words
    @ssbo @binding = 1 @readonly regs : array<uint>     //! the experts' first 16-byte words
    @ssbo @binding = 2 outw : array<uint>
    @kargs pa : LabReadArgs

    [cuda_kernel(local_size_x = 256, name = "lab_moe_read_cuda")]
    def run {
        let b = gl_WorkGroupID.x
        let e = b / pa.bpe
        let c = b % pa.bpe
        let t = gl_LocalInvocationID.x
        var ax = 0u
        var ay = 0u
        var az = 0u
        var aw = 0u
        let off = (c * 256u + t) * pa.per
        if (e < pa.nexp && off < pa.wpe) {
            let base = regs[e] + off
            var i = 0u
            while (i < pa.per) {
                let w = wq4[base + i]
                ax ^= w.x
                ay ^= w.y
                az ^= w.z
                aw ^= w.w
                i++
            }
        }
        let v = ax ^ ay ^ az ^ aw
        if (v == 0x5EEDF00Du && ax == 0x0BADC0DEu) {
            outw[b] = v
        }
    }
}
