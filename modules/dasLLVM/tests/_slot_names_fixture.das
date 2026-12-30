options gen2
options remove_unused_symbols = false

require daslib/ast_boost
require math

struct Point {
    x : int = 1
}

def by_var(f : FunctionPtr) : bool {
    var blk = f.body as ExprBlock   // nolint:LINT003 - the var is the case: it types blk.list[0]'s at slot without const
    return blk.list[0] is ExprReturn
}

def by_let(f : FunctionPtr) : bool {
    let blk = f.body as ExprBlock
    return blk.list[0] is ExprReturn
}

def by_let_after_a_call(f : FunctionPtr) : bool {
    let blk = f.body as ExprBlock
    let count = length(blk.list)
    return count > 0 && blk.list[0] is ExprBlock
}

def twin_a() : int => 7

def addr_twin_a() : int => 9

def takes_an_address() : function<() : int> => @@twin_a

def twin_b() : int => 7

def other_slots(tab : table<string; int>) : int {
    let p = Point()
    let fn = @@by_var
    var s, c : float
    sincos(float(p.x), s, c)
    return p.x + (tab?["a"] ?? 0) + (fn != null ? 1 : 0) + int(s * s + c * c)
}
