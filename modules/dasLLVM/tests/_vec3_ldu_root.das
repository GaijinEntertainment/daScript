options gen2

[never_inline, hint(noinline, vec3_ldu)]
def wide_read(points : array<float3>; at : int) : float3 => points[at]

[never_inline, hint(noinline)]
def exact_read(points : array<float3>; at : int) : float3 => points[at]

[never_inline, hint(noinline, vec3_ldu)]
def wide_sum(points : array<float3>) : float3 {
    var acc = float3(0., 0., 0.)
    for (p in points) {
        acc += p
    }
    return acc
}

struct Pair3 {
    first : float3
    second : float3
}

[never_inline, hint(noinline, vec3_ldu)]
def wide_local_fields(points : array<float3>) : float3 {
    let pair = Pair3(first = points[0], second = points[1])
    return pair.first + pair.second
}

[export]
def main {
    let points <- [float3(1., 2., 3.), float3(4., 5., 6.)]
    print("READS {wide_read(points, 0)} {exact_read(points, 0)}\n")
    print("SUM {wide_sum(points)}\n")
    print("FIELDS {wide_local_fields(points)}\n")
}
