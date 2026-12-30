options gen2
options indenting = 4

require daslib/flatten

//! Shader-like code has no pointers: `reads_one` uses one itself, and
//! `calls_a_reader` inlines a function that does. Both are refused.

struct Lit {
    v : float
}

var private g_lit : Lit?

def lit_value() : float => g_lit.v

[flatten]
def reads_one(p : Lit?) : float => p.v + 1.0

[flatten]
def calls_a_reader(x : float) : float => x + lit_value()

[export]
def main {
    g_lit = new Lit(v = 1.0)
    print("{reads_one(g_lit)} {calls_a_reader(1.0)}\n")
}
