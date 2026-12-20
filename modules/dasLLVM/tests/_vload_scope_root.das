options gen2

// test_vload_and_vstore_keep_the_alias_scope dumps this under -jit: a
// helper with two noalias pointers that moves a vector with vload and
// vstore, inlined into a loop, a function that reads the bytes of a
// uint as a float around a store to them, and one that moves a bool
// and an enumeration.

[hint(alwaysinline, noalias = dst, noalias = src)]
def scale_row(var dst : float?; src : float?; k : float) {
    unsafe {
        vstore(dst, vload(src, type<vfloat8>) * vfloat8(k))
    }
}

[hint(noinline)]
def scale(var dst : float?; src : float?; n : int; k : float) {
    unsafe {
        for (i in range(n / 8)) {
            scale_row(dst + i * 8, src + i * 8, k)
        }
    }
}

[hint(noinline)]
def reads_what_it_stored(var p : uint?) : bool {
    unsafe {
        let before = vload(p, type<float>)
        vstore(p, 7u)
        return vload(p, type<float>) != before
    }
}

enum Tone : uint8 {
    low
    mid
    high
}

[hint(noinline)]
def flags_and_tones(var p : uint8?) : int {
    unsafe {
        let on = vload(p, type<bool>)
        let tone = vload(p + 1, type<Tone>)
        vstore(p + 2, !on)
        vstore(p + 3, Tone.high)
        return (on ? 10 : 0) + int(tone)
    }
}

[export]
def main {
    let n = 16 + length(get_command_line_arguments())
    var src, dst : array<float>
    src |> resize(n)
    dst |> resize(n)
    for (i in range(n)) {
        src[i] = float(i)
    }
    var bits = 0x3f800000u
    unsafe {
        scale(addr(dst[0]), addr(src[0]), n, 2.0)
        print("SCALE {dst[5]} {dst[15]} STORED {reads_what_it_stored(addr(bits))} {bits}\n")
        var bytes = fixed_array(1u8, 1u8, 9u8, 9u8)
        print("FLAGS {flags_and_tones(addr(bytes[0]))} {int(bytes[2])} {int(bytes[3])}\n")
    }
}
