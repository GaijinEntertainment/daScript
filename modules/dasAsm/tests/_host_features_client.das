options gen2

require asm/asm_x64

// The client of the named-class test: the features the dasAsm JIT
// builds for in this process, as a number

[export]
def main {
    print("FEATURES {uint(host_features())}\n")
}
