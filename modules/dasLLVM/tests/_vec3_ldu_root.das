options gen2

[never_inline, hint(noinline, vec3_ldu)]
def wide_read(points : array<float3>; at : int) : float3 => points[at]

[never_inline, hint(noinline)]
def exact_read(points : array<float3>; at : int) : float3 => points[at]

[export]
def main {
    let points <- [float3(1., 2., 3.), float3(4., 5., 6.)]
    print("READS {wide_read(points, 0)} {exact_read(points, 0)}\n")
}
