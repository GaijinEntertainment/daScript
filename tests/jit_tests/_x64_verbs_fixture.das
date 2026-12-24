options gen2

require daslib/x64_avx
require _taint_bytes

// test_x64_verb_lowering compiles this for an x86_64 class and for
// the host, dumping the IR: each x64_avx verb a row lowers, a wide
// unsigned-by-signed idot4 and a 16-byte idot of each signedness,
// over bytes that arrive through the command line's length, so no
// call folds before the emitter sees it.

def taint_u32(n : int) : ubyte32 {
    var b : ubyte32
    for (i in range(32)) {
        b[i] = uint8((i * 37 + n) & 255)
    }
    return b
}

def taint_u64(n : int) : ubyte64 {
    var b : ubyte64
    for (i in range(64)) {
        b[i] = uint8((i * 29 + n) & 255)
    }
    return b
}

def taint_f16(n : int) : vfloat16 {
    var v : vfloat16
    for (i in range(16)) {
        v[i] = float(i * n) * 0.37
    }
    return v
}

[export]
def main() {
    let n = length(get_command_line_arguments())
    let u = taint_u32(n)
    let s = taint_s32(n + 3)
    let m = maddubs(u, s)
    let g = sign_apply(s, taint_s32(n + 7))
    let d = idot4(u, s)
    let ds = idot(taint_s16(n), taint_s16(n + 5))
    let du = idot(ubyte16(taint_s16(n + 1)), taint_s16(n + 6))
    let ms = multishift(taint_u64(n), taint_u64(n + 1))
    let pm = permute2(taint_u64(n + 2), taint_u64(n + 3), taint_u64(n + 4))
    let bf = to_bf16(taint_f16(n))
    print("VERBS {m[0]} {g[0]} {d[0]} {ds} {du} {ms[0]} {pm[0]} {bf[1]}\n")
}
