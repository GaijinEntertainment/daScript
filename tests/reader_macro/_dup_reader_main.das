// lint-skip-file: registers one macro name twice, so it fails to compile by design
options gen2

require _dup_reader

[export]
def main() {
    print("unreachable\n")
}
