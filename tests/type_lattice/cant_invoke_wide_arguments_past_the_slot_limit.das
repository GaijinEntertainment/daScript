//! An invoke whose arguments take more than 32 argument slots must
//! not compile: the block and nine vfloat16 values take 37.
options gen2
options no_aot
expect 30505

[never_inline]
def call_it(blk : block<(a, b, c, d, e, f, g, h, i : vfloat16) : float>) : float {
    let v = vfloat16(1.0)
    return invoke(blk, v, v, v, v, v, v, v, v, v)
}

[export]
def main() {
    let r = call_it() $(a, b, c, d, e, f, g, h, i : vfloat16) : float {
        return a[0] + b[0] + c[0] + d[0] + e[0] + f[0] + g[0] + h[0] + i[0]
    }
    print("{r}\n")
}
