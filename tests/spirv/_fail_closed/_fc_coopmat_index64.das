// Fail-closed fixture: the index of a cooperative-matrix load is
// int or uint on this emitter. The declaration takes a 64-bit
// index for an emitter that lowers one; this one refuses it by
// name. `expect 50501` keeps dastest/lint off the failing shader.
expect 50501

options gen2

require spirv/spirv_shader
require spirv/spirv_builtins

var @ssbo @binding = 0 fc_ci_a : array<float16>
var @ssbo @binding = 1 fc_ci_b : array<float16>
var @ssbo @binding = 2 fc_ci_c : array<float>

[compute_shader(local_size_x=32, name="fc_coopmat_index64_spv")]
def fc_coopmat_index64 {
    var a : coopmatA_f16_16x16
    var b : coopmatB_f16_16x16
    var acc : coopmatAcc_f32_16x16
    coopmatLoad(a, fc_ci_a, 0ul, 16, 0)
    coopmatLoad(b, fc_ci_b, 0, 16, 1)
    acc = coopmatMulAdd(a, b, acc)
    coopmatStore(acc, fc_ci_c, 0, 16, 1)
}
