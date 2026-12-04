options gen2
module _wide_fastcall_mod shared public

//! One expression and a wide result: a fast call. A pointer to it
//! taken from another module leaves it one.
def public fast_bump(v : vint8; n : int) : vint8 => v + vint8(n)
