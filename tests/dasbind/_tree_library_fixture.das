options gen2
options no_aot // a child program of the lookup test: nothing to AOT

require dasbind

[extern(cdecl, name="dasbind_probe_dbl_at45", library="dasbind_probe")]
def probe_dbl_at45(a0, a1, a2, a3 : int64; a4, a5 : double) : double => 0.0lf

[export]
def main : int {
    let sum = probe_dbl_at45(1l, 2l, 3l, 4l, 5.0lf, 6.0lf)
    return sum == 4349.0lf ? 0 : 3
}
