options gen2

require _llvm_tune_fat_tpl_lib

// App face of llvm_tune.das's fat-mode template leg: a fat exe prints
// the dispatched clone's answer, (n + 3) * 10, plus one where its
// class converts halves, plus 100 k. argv-length operand: no folding.

[export, tune_policy(missing = "fallback")]
def main : int {
    let n = length(get_command_line_arguments())
    print("TPL {fat_tpl(n, 3)} N {n}\n")
    return 0
}
