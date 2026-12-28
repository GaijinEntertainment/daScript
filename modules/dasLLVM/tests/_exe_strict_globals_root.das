options gen2
options fast_math

require _float_mode_strict_module
require daslib/math_bits

[export]
def main() {
    let sum = float_bits_to_uint(STRICT_GLOBAL_SUM)
    let block_sum = float_bits_to_uint(STRICT_BLOCK_SUM)
    print("GLOBALS {sum:x} {block_sum:x}\n")
}
