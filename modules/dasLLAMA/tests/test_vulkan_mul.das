options gen2
options persistent_heap
options stack = 524288
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require ?vulkan _vulkan_mul_cells

// The Vulkan multiply on a card, model-free: `_vulkan_mul_cells.das` has the cells. They skip on a build with no Vulkan and on a box
// with no Vulkan card.

[test(description = "Every format's planes multiply a step's rows and a window's on a card to the CPU's sums, from one buffer or several")]
def test_vul_formats(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        run_vul_formats(t)
    } else {
        t->skip("a build with no Vulkan")
    }
}

[test(description = "A window whose sums are made in four shares of x comes to the CPU's")]
def test_vul_shares(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        run_vul_shares(t)
    } else {
        t->skip("a build with no Vulkan")
    }
}

[test(description = "A feed-forward block of the shared launches keeps to the CPU's floats, over the formats that read x in different forms")]
def test_vul_blocks(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        run_vul_blocks(t)
    } else {
        t->skip("a build with no Vulkan")
    }
}

[test(description = "Planes of two formats read one normed row, its floats taken beside, and each keeps to the CPU's sums")]
def test_vul_mixed(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        run_vul_mixed(t)
    } else {
        t->skip("a build with no Vulkan")
    }
}

[test(description = "A format, a row or a norm no kernel serves is refused by name before anything is recorded")]
def test_vul_refusals(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        run_vul_refusals(t)
    } else {
        t->skip("a build with no Vulkan")
    }
}
