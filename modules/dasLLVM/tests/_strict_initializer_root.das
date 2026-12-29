options gen2
options strict_math

require math

//! child of llvm_jit_baseline.das: globals of a strict module,
//! one initialized by a `mad` of three others, one by a block
var g_a = 1.1
var g_b = 3.3
var g_c = -3.63
var g_sum = mad(g_a, g_b, g_c)
var g_steps <- [for (x in range(3)); float(x) * g_a]

[export]
def main {
    print("SUM=[{g_sum}] STEPS=[{length(g_steps)}]\n")
}
