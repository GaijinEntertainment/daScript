options gen2

module _taint_bytes shared public

//! byte vectors computed from `n`. The fixtures pass the command
//! line's length, which the compiler does not know, so it cannot
//! fold a call on these bytes before the emitter sees it

def private taint_signed(var b : auto(TB)&; lanes, n : int) {
    for (i in range(lanes)) {
        b[i] = int8(((i * 11 + n) & 255) - 128)
    }
}

def taint_s16(n : int) : byte16 {
    var b : byte16
    taint_signed(b, 16, n)
    return b
}

def taint_s32(n : int) : byte32 {
    var b : byte32
    taint_signed(b, 32, n)
    return b
}
