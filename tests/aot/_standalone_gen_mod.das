options gen2

module _standalone_gen_mod public

// A generic the entry module and a required module both instantiate: one C++ body, two
// mangled-name hashes.
[never_inline]
def public twice(a) => a + a
