// Fail-closed fixture: a function whose argument names a kernel
// class. The class is a template once its shader exists - refused at
// compile, not a type with no layout at run time.

expect 30241

options gen2

require spirv/spirv_shader

class FcTypedKern {
    @ssbo @binding = 0 dat : array<float>

    [spirv_kernel(local_size_x=64, name="fc_kernel_class_typed_spv")]
    def kern {
        let i = gl_GlobalInvocationID.x
        dat[i] = dat[i] * 2.0
    }
}

def peek(k : FcTypedKern?) : bool => k != null

[export]
def main {
    print("{peek(null)} {length(fc_kernel_class_typed_spv)}\n")
}
