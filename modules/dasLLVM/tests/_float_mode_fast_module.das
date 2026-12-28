options gen2
options fast_math

module _float_mode_fast_module public

[never_inline, hint(noinline)]
def public fast_module_mac(a, b, c : double) : double => a * b + c
