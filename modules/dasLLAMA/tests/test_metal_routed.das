options gen2
options persistent_heap
options stack = 524288
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require ?das_metal _metal_routed_cells

// Rows through a layer's routed experts on Metal, made-up ones: `_metal_routed_cells.das` holds them to the same rows an expert at a
// time in floats on the CPU, on a build with Metal. They skip where there is no Metal device; those of the matrix unit skip where the GPU
// has none too, and where the eight-row kernels are off (`DASLLAMA_METAL_ROWS_MT=0`) or their probe fails; that of the kept races skips where a run goes by
// no tune file's (`DASLLAMA_METAL_TENSOR=0`, a policy of no crowns).

[test(description = "A window's rows through their experts, in expert order and as they lie, give what each gives an expert at a time")]
def test_metal_routed_windows(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_routed_windows(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "A window's rows through their experts in the tiles of a GPU with no matrix unit, and in both kinds by turns, give what each gives an expert at a time")]
def test_metal_routed_plain_windows(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_plain_windows(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "The box's races of a format's experts, and of its plain multiply where it ran none, say which tiles a window's rows go in")]
def test_metal_routed_races(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        check_expert_races(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "A load races the expert tiles of the formats the tune file names no race of, keeps those races in it, and leaves the one it names")]
def test_metal_routed_kept_races(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_kept_expert_races(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "One, two, three and eight rows of a step through their experts give what each gives an expert at a time")]
def test_metal_routed_steps(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_routed_steps(t, true)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "One, two, three and eight rows of a step through their experts, by the kernels of a GPU with no matrix unit, give what each gives an expert at a time")]
def test_metal_routed_plain_steps(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_routed_steps(t, false)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "Experts of a shape or a format without kernels are refused in words, and a step that goes a slower way says so")]
def test_metal_routed_refusals(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        check_routed_refusals(t)
    } else {
        t->skip("a build with no Metal")
    }
}
