options gen2
options stack = 1048576
options persistent_heap   // what one test maps goes before the next maps its own
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_tower.das
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_cpu_mul
require dasllama/dasllama_cpu_weight_image   // cpu_image_kind
require dasllama/dasllama_math   // with_dasllama_jobque_
require qwen35/qwen35_file
require qwen35/qwen35_tower
require qwen35/qwen35_tower_cpu
require dasllama_llm/dasllama_llm

// Qwen3.5's driver on the CPU, with no model: its tower on a made file. The driver of no card is compiled here.

//! the made tower on the CPU against the same math in floats
def private run_cpu_tower(t : T?; path : string; s : TowerShape; large : bool) {
    let how = LlmSettings(home = "cpu", tower = path, picture_cap = 512l)
    let trunk = Qwen35Shape(dim = s.out, rope = 64l)
    let box = cpu_box()
    var inscope own <- open_tower(path, trunk)
    var inscope f <- open_tower_cpu(how, trunk)
    t |> equal(f.why, "")
    t |> success(!qwen35_tower_cpu::tower_image_ready(box, f), "nothing baked yet")
    t |> equal(qwen35_tower_cpu::bake_tower(box, f), "", "baked")
    t |> success(qwen35_tower_cpu::tower_image_ready(box, f), "its image stands")
    t |> equal(qwen35_tower_cpu::serve_tower(box, f), "", "served")
    var tower = new Qwen35TowerCpu(shape = f.shape, cap = cap_of(how), slice = 256l)
    tower.file <- f
    tower->lay(box)
    let room = tower->room_bytes()
    check_pictures(t, own, tower.cap, large) $(picture : VisionImage; grid : int2) : float const? {
        tower->encode(picture, grid)
        t |> equal(tower->room_bytes(), room, "a picture works in what the load made")
        return unsafe(addr(tower.made[0]))
    }
    unmap(own.weights)
    unsafe {
        delete tower
    }
}

[test(description = "on the CPU a picture's rows are those plain floats make of the same file, for heads of two widths, a feed-forward narrower than a row and one of no whole blocks, small pictures, larger ones, and one that is no whole blocks", timeout = 120)]
def test_made_tower_rows(t : T?) {
    with_dasllama_jobque_() {
        apply_box_profile_runtime()
        each_made_tower(t) $(path; s; large) {
            run_cpu_tower(t, path, s, large)
        }
    }
}
