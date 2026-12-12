options gen2

require _fixture_jit_macro_module

[export]
def main() {
    print("answer={jit_fixture_answer()}\n")
}
