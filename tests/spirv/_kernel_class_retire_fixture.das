options gen2
options indenting = 4

// Compiled by test_kernel_class_retirement, which reads the classes
// and functions the compile left as templates. The underscore keeps
// the directory scan from running it as a test of its own.

require spirv/spirv_shader

def RetKern(scale : float) : float => scale * 2.0

class RetBase {
    @ssbo @binding = 0 rxs : array<float>

    def gain : float => 2.0
}

class RetKern : RetBase {
    @ssbo @binding = 1 rys : array<float>

    def static twice(v : float) : float => v * 2.0

    [spirv_kernel(local_size_x=64, name="ret_spv"), marker(no_coverage)]
    def kern {
        let i = gl_GlobalInvocationID.x
        rys[i] = rxs[i] * gain()
    }
}

class RetTwo {
    @ssbo @binding = 0 txs : array<float>
    @ssbo @binding = 1 tys : array<float>

    [spirv_kernel(local_size_x=64, name="ret2_first_spv"), marker(no_coverage)]
    def first {
        let i = gl_GlobalInvocationID.x
        tys[i] = txs[i] * 2.0
    }

    [spirv_kernel(local_size_x=32), marker(no_coverage)]
    def second {
        let i = gl_GlobalInvocationID.x
        tys[i] = txs[i] + 1.0
    }
}

class RetShared {
    def bias : float => 1.0
}

class RetSharedKern : RetShared {
    @ssbo @binding = 0 sxs : array<float>

    [spirv_kernel(local_size_x=64, name="ret_shared_spv"), marker(no_coverage)]
    def kern {
        let i = gl_GlobalInvocationID.x
        sxs[i] = sxs[i] + bias()
    }
}

class RetSharedCpu : RetShared {
    def twice : float => bias() * 2.0
}

def owner_gain(k : RetOwner?; bias : auto(TT)) : float => k != null ? 0.0 : float(bias)

class RetOwner {
    @ssbo @binding = 0 oxs : array<float>

    def scale : float => 2.0

    [spirv_kernel(local_size_x=64, name="ret_owner_spv"), marker(no_coverage)]
    def kern {
        let i = gl_GlobalInvocationID.x
        oxs[i] = oxs[i] * scale()
    }
}

class RetShell : RetOwner {
    def shift : float => 1.0
}

class RetMid : RetShell {
    [spirv_kernel(local_size_x=64, name="ret_mid_spv"), marker(no_coverage)]
    def mid {
        let i = gl_GlobalInvocationID.x
        oxs[i] = oxs[i] * scale() + shift()
    }
}

class RetLeaf : RetMid {
    def probe : float => owner_gain(null, 1)

    [spirv_kernel(local_size_x=64, name="ret_leaf_spv"), marker(no_coverage)]
    def leaf {
        let i = gl_GlobalInvocationID.x
        oxs[i] = oxs[i] + shift()
    }
}
