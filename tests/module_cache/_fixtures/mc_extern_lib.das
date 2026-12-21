options gen2
options indenting = 4

module mc_extern_lib

require dasbind

let @extern_library nope = "mc_extern_nope"

//! a late binding resolves at the first call: no library is needed
[extern(cdecl, late, name="mc_extern_nope", lib=nope)]
def mc_extern_nope(x : int) : int => 0

//! the call puts the proxy into this module's own record
def mc_extern_probe(call_extern : bool = false) : int => call_extern ? mc_extern_nope(1) : 7
