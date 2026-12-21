options gen2
options indenting = 4

require test_dasbind_cache_own_reg

[export]
def probe : int => own_abs_sum(-3, -4) + own_abs(-5)
