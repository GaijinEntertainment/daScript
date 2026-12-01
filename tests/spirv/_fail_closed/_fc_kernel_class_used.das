// Fail-closed fixture: a program that constructs a kernel class. The
// class is a template once its shader exists, so its constructor is
// never compiled - refused at compile, not a call with no target.

expect 30903

options gen2

require spirv/spirv_shader

class FcUsedKern {
    @ssbo @binding = 0 dat : array<float>

    [spirv_kernel(local_size_x=64, name="fc_kernel_class_used_spv")]
    def kern {
        let i = gl_GlobalInvocationID.x
        dat[i] = dat[i] * 2.0
    }
}

[export]
def main {
    var k = new FcUsedKern()
    print("{k != null} {length(fc_kernel_class_used_spv)}\n")
}
