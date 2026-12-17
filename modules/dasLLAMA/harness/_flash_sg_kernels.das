options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward

// The layouts of the key-split flash on 8x8 simdgroup matrices that lost to the engine's `MetalAttnFlashSg*` stamps, as stamps
// of the engine's own `MetalAttnFlashSgT` - `flash_sg_race.das` races them beside the stamps and the score slab's staged trio:
// eight-row and sixteen-row tiles at every head, and head 512 on four simdgroups. A module of its own: a class template in a JIT'd main program links a second
// function table.
module _flash_sg_kernels shared public

require math
require daslib/typemacro_boost
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill
require dasllama/dasllama_metal_lens
require dasllama/dasllama_gpu_math

var g_lab_pso_sg64 : MetalComputePipeline?
var g_lab_pso_sg96 : MetalComputePipeline?
var g_lab_pso_sg128 : MetalComputePipeline?
var g_lab_pso_sg256 : MetalComputePipeline?
var g_lab_pso_sg512 : MetalComputePipeline?
var g_lab_pso_sg64r2 : MetalComputePipeline?
var g_lab_pso_sg96r2 : MetalComputePipeline?
var g_lab_pso_sg128r2 : MetalComputePipeline?
var g_lab_pso_sg256r2 : MetalComputePipeline?
var g_lab_pso_sg512r2 : MetalComputePipeline?

[metal_dispatch(name = "lab_enc_flash_sg64", pso = "g_lab_pso_sg64", tgmem = "LabFlashSg64_lab_flash_sg_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSg64 : MetalAttnFlashSgT {
    override DK = 64u
    override NR = 1
    override QS = 512
    override SS = 512

    [metal_kernel]
    def lab_flash_sg {
        attn_flash_sg_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_sg96", pso = "g_lab_pso_sg96", tgmem = "LabFlashSg96_lab_flash_sg_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSg96 : MetalAttnFlashSgT {
    override DK = 96u
    override NR = 1
    override QS = 768
    override SS = 512

    [metal_kernel]
    def lab_flash_sg {
        attn_flash_sg_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_sg128", pso = "g_lab_pso_sg128", tgmem = "LabFlashSg128_lab_flash_sg_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSg128 : MetalAttnFlashSgT {
    override DK = 128u
    override NR = 1
    override QS = 1024
    override SS = 512

    [metal_kernel]
    def lab_flash_sg {
        attn_flash_sg_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_sg256", pso = "g_lab_pso_sg256", tgmem = "LabFlashSg256_lab_flash_sg_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSg256 : MetalAttnFlashSgT {
    override DK = 256u
    override NR = 1
    override QS = 2048
    override SS = 512

    [metal_kernel]
    def lab_flash_sg {
        attn_flash_sg_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_sg512", pso = "g_lab_pso_sg512", tgmem = "LabFlashSg512_lab_flash_sg_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSg512 : MetalAttnFlashSgT {
    override DK = 512u
    override NR = 1
    override QS = 4096
    override SS = 512

    [metal_kernel]
    def lab_flash_sg {
        attn_flash_sg_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_sg64r2", pso = "g_lab_pso_sg64r2", tgmem = "LabFlashSg64R2_lab_flash_sg_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSg64R2 : MetalAttnFlashSgT {
    override DK = 64u
    override NR = 2
    override QS = 1024
    override SS = 1024

    [metal_kernel]
    def lab_flash_sg {
        attn_flash_sg_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_sg96r2", pso = "g_lab_pso_sg96r2", tgmem = "LabFlashSg96R2_lab_flash_sg_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSg96R2 : MetalAttnFlashSgT {
    override DK = 96u
    override NR = 2
    override QS = 1536
    override SS = 1024

    [metal_kernel]
    def lab_flash_sg {
        attn_flash_sg_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_sg128r2", pso = "g_lab_pso_sg128r2", tgmem = "LabFlashSg128R2_lab_flash_sg_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSg128R2 : MetalAttnFlashSgT {
    override DK = 128u
    override NR = 2
    override QS = 2048
    override SS = 1024

    [metal_kernel]
    def lab_flash_sg {
        attn_flash_sg_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_sg256r2", pso = "g_lab_pso_sg256r2", tgmem = "LabFlashSg256R2_lab_flash_sg_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSg256R2 : MetalAttnFlashSgT {
    override DK = 256u
    override NR = 2
    override QS = 4096
    override SS = 1024

    [metal_kernel]
    def lab_flash_sg {
        attn_flash_sg_body()
    }
}

[metal_dispatch(name = "lab_enc_flash_sg512r2", pso = "g_lab_pso_sg512r2", tgmem = "LabFlashSg512R2_lab_flash_sg_msl_tgmem", tg = 128,
    grid = "tiles, heads, nsplit", params = "tiles : int64, heads : int64, nsplit : int64")]
class LabFlashSg512R2 : MetalAttnFlashSgT {
    override DK = 512u
    override NR = 2
    override QS = 8192
    override SS = 1024

    [metal_kernel]
    def lab_flash_sg {
        attn_flash_sg_body()
    }
}
