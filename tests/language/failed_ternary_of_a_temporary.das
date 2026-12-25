//! a ternary with a temporary value in one arm returned as a plain
//! value does not compile
options gen2
expect 30343

require daslib/safe_addr

def dangling(use_null : bool) : int? {
    var a = 13
    var none : int?
    return use_null ? none : safe_addr(a)
}
