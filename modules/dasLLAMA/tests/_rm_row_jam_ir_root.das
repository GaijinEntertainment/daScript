options gen2
options _dasllama_internal = true

require dasllama/dasllama_gemm_rows_rm
require dasllama/dasllama_kqformat

// The program test_kquant.das's row-loop metadata cell compiles - its claim is this program's own compile: the row-major
// q8 kernel over a 256-bit vector and over a 128-bit one, so a compile-only `--jit-dump` shows which row loop carries
// `llvm.loop.unroll_and_jam.disable`. main walks one row of each so both are used.

[hint(unsafe_range_check, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp)]
def wide_row(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) : void {
    unsafe {
        rm_rows(yp, reinterpret<uint8 const?>(wp), reinterpret<uint8 const?>(sp), xqp, xsp, n, rb, re, 0l, KqFmt.q8, type<byte32>, type<ubyte32>, type<vint8>, type<vfloat8>, true, 1, 0)
    }
}

[hint(unsafe_range_check, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp)]
def narrow_row(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) : void {
    unsafe {
        rm_rows(yp, reinterpret<uint8 const?>(wp), reinterpret<uint8 const?>(sp), xqp, xsp, n, rb, re, 0l, KqFmt.q8, type<byte16>, type<ubyte16>, type<int4>, type<float4>, false, 1, 0)
    }
}

[export]
def main {
    var y : array<float>
    var w : array<int8>
    var s : array<uint16>
    var xq : array<int8>
    var xs : array<float>
    y |> resize(1)
    w |> resize(32)
    s |> resize(1)
    xq |> resize(32)
    xs |> resize(1)
    unsafe {
        wide_row(addr(y[0]), addr(w[0]), addr(s[0]), addr(xq[0]), addr(xs[0]), 32l, 0l, 1l)
        narrow_row(addr(y[0]), addr(w[0]), addr(s[0]), addr(xq[0]), addr(xs[0]), 32l, 0l, 1l)
    }
    print("ROWS {y[0]}\n")
}
