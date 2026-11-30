// lint-skip-file: one macro name registered twice, by design
options gen2

require _dup_reader

[export]
def main() {
    print("unreachable\n")
}
