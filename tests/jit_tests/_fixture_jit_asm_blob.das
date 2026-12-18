//! the program whose native code the x86-64 JIT of dasAsm saves and
//! loads
options gen2

require _fixture_jit_asm_blob_dep

def fold(n : int) : int {
    var s = 0
    for (i in range(n)) {
        s += step(i * i)
    }
    return s
}

[export]
def main() {
    print("blob={fold(length(get_command_line_arguments()) + 9)}\n")
    print("native={is_jit_function(@@fold)}\n")
}
