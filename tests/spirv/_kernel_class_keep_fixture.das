options gen2
options indenting = 4
options _keep_kernel_classes = true    // kept_gain runs the class on the CPU

// Compiled by test_kernel_class_retirement: a module that says the
// option constructs its own kernel class. The underscore keeps the
// directory scan from running it as a test of its own.

require spirv/spirv_shader

class KeptKern {
    @ssbo @binding = 0 kxs : array<float>

    def gain : float => 2.0

    [spirv_kernel(local_size_x=64, name="kept_spv"), marker(no_coverage)]
    def kern {
        let i = gl_GlobalInvocationID.x
        kxs[i] = kxs[i] * gain()
    }
}

def public kept_gain() : float {
    var k = new KeptKern()
    let g = k.gain()
    unsafe {
        delete k
    }
    return g
}
