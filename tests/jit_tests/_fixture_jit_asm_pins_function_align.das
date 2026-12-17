//! the pins fixture of the x86-64 JIT: functions at no alignment
options gen2
options _jit_function_align = 1

require _fixture_jit_asm_pins_module

[export]
def main() {
    let n = length(get_command_line_arguments()) + 9
    print("pins={pins_sum(n) + pins_odd(n) + pins_mix(n, 3)}\n")
}
