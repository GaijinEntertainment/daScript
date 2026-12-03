//! A function whose arguments take more than 32 argument slots must
//! not compile: a vfloat16 passed by value takes four slots, so nine
//! take 36.
options gen2
options no_aot
expect 30505

def too_wide(a, b, c, d, e, f, g, h, i : vfloat16) : float {
    return a[0] + b[0] + c[0] + d[0] + e[0] + f[0] + g[0] + h[0] + i[0]
}

[export]
def main() {
    let v = vfloat16(1.0)
    print("{too_wide(v, v, v, v, v, v, v, v, v)}\n")
}
