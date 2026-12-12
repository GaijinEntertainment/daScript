options gen2

require asm/just_in_time_x64_asm
require daslib/ast

//! a program that requires the x86-64 JIT of dasAsm whatever JIT
//! drives its compile, and names that driver
[export]
def main() {
    print("driver=[{jit_driver()}]\n")
}
