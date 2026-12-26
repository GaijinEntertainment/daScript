options gen2
options auto_inline_functions = false
options loop_unroll_cost = 0
options log_optimization = true

require strings
require _never_inline_module

//! functions for test_try_inline_log: [try_inline] callees that stay
//! calls, each for the reason in its name, and one that splices

var g_from = 1

[try_inline, unsafe_deref]
def deref_in_callee(p : int const?) : int => *p + g_from

[try_inline]
def deref_in_caller(p : int const?) : int => *p + g_from

[try_inline, hint(unsafe_range_check)]
def range_in_callee(a : array<int>) : int => a[g_from]

[try_inline]
def range_in_caller(a : array<int>) : int => a[g_from]

[try_inline, hint(unsafe_division_check)]
def division_in_callee(a, b : int) : int => a / b

[try_inline]
def division_in_caller(a, b : int) : int => a / b

[try_inline]
def wide_in_caller(p : float3 const&) : float3 => p * 2.

[try_inline, hint(vec3_ldu = false)]
def exact_in_callee(p : float3 const&) : float3 => p * 2.

[try_inline, hint(hot)]
def hot_callee(p : int const?) : int => *p * 2

[try_inline, hint(no_strict_aliasing)]
def alias_in_callee(n : int) : int => n + g_from

[try_inline]
def alias_in_caller(n : int) : int => n + g_from

[try_inline]
def beside_collection(name : string) : int {
    return length(name) + g_from
}

[never_inline]
def collect_now {
    unsafe(heap_collect(true, false))
}

def plain_caller(p : int?; a : array<int>) : int {
    let checked = deref_in_callee(p) + range_in_callee(a) + hot_callee(p)
    return checked + in_never_inline_module(g_from) + alias_in_callee(g_from)
}

[unsafe_deref]
def deref_caller(p : int?) : int => deref_in_caller(p)

[hint(unsafe_range_check)]
def range_caller(a : array<int>) : int => range_in_caller(a)

def checked_caller(p : float3 const&; b : int) : float {
    return exact_in_callee(p).x + float(division_in_callee(8, b))
}

[hint(unsafe_division_check, vec3_ldu)]
def hinted_caller(p : float3 const&; b : int) : float {
    return wide_in_caller(p).x + float(division_in_caller(8, b))
}

[hint(strict_aliasing)]
def alias_caller(n : int) : int => alias_in_caller(n)

def collecting_caller(day : int) : int {
    collect_now()
    return beside_collection("day {day}")
}

[export]
def main {
    var value = 2
    let a <- [1, 2]
    unsafe {
        print("{plain_caller(addr(value), a)} {deref_caller(addr(value))} ")
        print("{range_caller(a)} {alias_caller(1)} ")
    }
    let point = float3(1., 2., 3.)
    print("{checked_caller(point, value)} {hinted_caller(point, value)} ")
    print("{collecting_caller(5)}\n")
}
