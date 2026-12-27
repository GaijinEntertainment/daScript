// Fixture for uncategorized_no_aot.das - fails to compile: a strict
// [inline] body cannot go into default code, where it would not be
// strict. The strict callers here, one of default functions, are fine.
expect 30100:1

options gen2

[inline, never_fast_math]
def strict_step(x : float) : float => x * 0.5 + 1.0

[inline]
def default_step(x : float) : float => x * 0.25 + 2.0

[never_fast_math]
def strict_caller(x : float) : float {
    var a = strict_step(x)
    var b = default_step(x)
    swap(a, b)
    return a - b
}

def default_caller(x : float) : float => strict_step(x)

[export]
def main {
    print("{strict_caller(1.0)} {default_caller(1.0)}\n")
}
