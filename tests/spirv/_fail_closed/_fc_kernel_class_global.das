// Fail-closed fixture: a global whose initializer constructs a kernel
// class. The class is a template once its shader exists - refused at
// compile, not an initializer with no target.

expect 30903, 30241

options gen2

require spirv/spirv_shader

class FcGlobKern {
    @ssbo @binding = 0 dat : array<float>

    [spirv_kernel(local_size_x=64, name="fc_kernel_class_global_spv")]
    def kern {
        let i = gl_GlobalInvocationID.x
        dat[i] = dat[i] * 2.0
    }
}

var g_fc_kern = new FcGlobKern()

[export]
def main {
    print("{g_fc_kern != null} {length(fc_kernel_class_global_spv)}\n")
}
