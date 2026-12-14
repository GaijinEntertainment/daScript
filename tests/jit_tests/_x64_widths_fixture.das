options gen2

// test_x64_width_lowering compiles this for x86_64 classes and a wasm
// one, dumping the IR: avg, idot2 and shuffle at 16, 32 and 64 bytes,
// over lanes that arrive through the command line's length, so no
// call folds before the emitter sees it.

def taint(n : int; _t : type<auto(VT)>) : VT {
    var v : VT
    for (i in range(typeinfo vector_dim(type<VT>))) {
        v[i] = VT((i * 37 + n) & 127)[0]
    }
    return v
}

[export]
def main() {
    let n = length(get_command_line_arguments())
    let a16 = avg(taint(n, type<ubyte16>), taint(n + 1, type<ubyte16>))
    let a32 = avg(taint(n, type<ubyte32>), taint(n + 1, type<ubyte32>))
    let a64 = avg(taint(n, type<ubyte64>), taint(n + 1, type<ubyte64>))
    let d4 = idot2(taint(n, type<short8>), taint(n + 2, type<short8>))
    let d8 = idot2(taint(n, type<short16>), taint(n + 2, type<short16>))
    let d16 = idot2(taint(n, type<short32>), taint(n + 2, type<short32>))
    let s16 = shuffle(taint(n, type<byte16>), taint(n + 3, type<ubyte16>))
    let s32 = shuffle(taint(n, type<byte32>), taint(n + 3, type<ubyte32>))
    let s64 = shuffle(taint(n, type<byte64>), taint(n + 3, type<ubyte64>))
    print("WIDTHS {a16[0]} {a32[0]} {a64[0]} {d4[0]} {d8[0]} {d16[0]} {s16[0]} {s32[0]} {s64[0]}\n")
}
