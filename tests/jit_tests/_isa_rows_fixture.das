options gen2

require daslib/x64_amx
require daslib/aarch64_neon

// test_isa_row_lowering compiles this for an x86-amx class on a Linux
// triple, for an aarch64 class and for an x86 class with and without
// F16C, dumping the IR: each x64_amx tile verb, each NEON
// zip / unzip / ushl row and jit_converts_halves, over values that
// arrive through the command line's length, so no call folds before
// the emitter sees it. Nothing here runs.

def taint_u16(n : int) : ubyte16 {
    var b : ubyte16
    for (i in range(16)) {
        b[i] = uint8((i * 37 + n) & 255)
    }
    return b
}

def taint_s16(n : int) : byte16 {
    var b : byte16
    for (i in range(16)) {
        b[i] = int8(((i * 11 + n) & 255) - 128)
    }
    return b
}

def tiles(n : int) {
    var cfg : uint8[64]
    var rows : uint8[1024]
    let ok = tile_permission()
    tile_config(unsafe(addr<void?>(cfg)))
    tile_zero(0)
    tile_load(1, unsafe(addr<void?>(rows)), int64(n))
    tile_load(2, unsafe(addr<void?>(rows)), int64(n))
    tile_dot_bf16(0, 1, 2)
    tile_store(0, unsafe(addr<void?>(rows)), int64(n))
    print("TILES {ok} {rows[n]}\n")
}

def halves_marker() : int => jit_converts_halves() ? 7340033 : 9437189

[export]
def main() {
    let n = length(get_command_line_arguments())
    let a = taint_u16(n)
    let b = taint_u16(n + 5)
    let lo = zip_low(a, b)
    let hi = zip_high(a, b)
    let sa = taint_s16(n + 1)
    let sb = taint_s16(n + 2)
    let ev = unzip_even(sa, sb)
    let od = unzip_odd(sa, sb)
    let sh = ushl(a, taint_s16(n + 3))
    print("NEON {lo} {hi} {ev} {od} {sh} {halves_marker()}\n")
    if (n > 1000) {
        tiles(n)
    }
}
