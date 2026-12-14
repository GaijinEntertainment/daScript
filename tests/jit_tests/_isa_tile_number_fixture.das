options gen2

require daslib/x64_amx

// test_isa_row_lowering compiles this for the x86-amx class: the
// tile's number is not a literal, so the compile fails naming the
// rule.

[export]
def main() {
    let n = length(get_command_line_arguments())
    tile_zero(n & 7)
}
