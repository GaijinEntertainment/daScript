options gen2

require daslib/tune
require daslib/cpu_class

// The client of the tune-cut test: a template whose rows ask for
// AVX-512, for AVX2 and for nothing, in that order, and a gen= one.
// The answer of the row a compile stamped is 3 plus that row's k; the
// gen= family's reference body answers 3

def template cut_template(a, b : int; k : int = 0) : int => a + b + k

[tune_perm(k = 512, requires = "avx512f"), tune_perm(k = 2, requires = "avx2"), tune_perm(k = 0),
 tune(src = "cut_template", fallback = "k512;k2;k0")]
def cut_add(a, b : int) : int => a + b

[tune_perm(k = 0), tune_perm(k = 2),
 tune(gen = "llvm_code_selftest::add_plus_k", fallback = "k2")]
def cut_gen(a, b : int) : int => a + b

[export, tune_policy(missing = "fallback")]
def main {
    let n = length(get_command_line_arguments())
    let target = tune_native_target()
    let answer = cut_add(n >= 0 ? 1 : 2, 2)
    let plain = cut_gen(n >= 0 ? 1 : 2, 2)
    let build = tune_process_target()
    print("CUT {answer} {uint(target.features)} {cpu_class_name(target.klass)} {plain} "
        + "{uint(build.features)} {cpu_class_name(build.klass)}\n")
}
