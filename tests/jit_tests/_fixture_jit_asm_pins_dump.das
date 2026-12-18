//! the pins fixture of the x86-64 JIT: the code and its map dumped
options gen2
options _jit_dump = true

require _fixture_jit_asm_pins_module

[export]
def main() {
    let n = length(get_command_line_arguments()) + 9
    print("pins={pins_sum(n) + pins_odd(n) + pins_mix(n, 3)}\n")
}
