options gen2

// test_no_auto_vectors_hint dumps this under -jit: the same loop
// twice, one function hinted no_auto_vectors, the other plain.

[hint(noinline, no_auto_vectors, noalias = dst, noalias = src)]
def scalar_add(var dst : int?; src : int const?; n : int) {
    unsafe {
        for (i in range(n)) {
            dst[i] = src[i] + 7
        }
    }
}

[hint(noinline, noalias = dst, noalias = src)]
def vector_add(var dst : int?; src : int const?; n : int) {
    unsafe {
        for (i in range(n)) {
            dst[i] = src[i] + 7
        }
    }
}

[export]
def main {
    let n = 64 + length(get_command_line_arguments())
    let src <- [for (i in range(n)); i]
    var a, b : array<int>
    a |> resize(n)
    b |> resize(n)
    unsafe {
        scalar_add(addr(a[0]), addr(src[0]), n)
        vector_add(addr(b[0]), addr(src[0]), n)
    }
    print("ADDS {a[n - 1] - n} {b[n - 1] - n}\n")
}
