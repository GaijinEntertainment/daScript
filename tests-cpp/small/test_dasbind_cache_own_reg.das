options gen2
options indenting = 4

module test_dasbind_cache_own_reg public

require dasbind public

[extern(cdecl, name="abs", windows_library="msvcrt", linux_library="libc.so.6", macos_library="libSystem.B.dylib")]
def own_abs(x : int) : int => 0

//! a non-const reference gives the proxy a side effect of its own
[extern(cdecl, late, name="own_bump", library="test_dasbind_cache_own_nope")]
def own_bump(var x : int&) : int => 0

def own_abs_sum(a, b : int) : int => own_abs(a) + own_abs(b)
