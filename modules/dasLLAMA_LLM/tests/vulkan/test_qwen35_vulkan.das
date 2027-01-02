options gen2
options stack = 1048576
options persistent_heap   // what one test maps goes before the next maps its own
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_tower.das
require ../../../dasLLAMA/tests/_compares.das   // mismatch_exact
require dasllama/dasllama_common   // the box's file
require dasllama/dasllama_gpu_math
require dasllama/dasllama_lever   // with_put_back
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama_vulkan_common
require dasllama/dasllama_vulkan_mul   // put_bytes
require dasllama/dasllama_vulkan_weight_image   // land_vul_image
require qwen35/qwen35_card
require dasllama/dasllama_weight_file
require qwen35/qwen35_file
require qwen35/qwen35_tower
require qwen35/qwen35_tower_vulkan
require qwen35/qwen35_vulkan
require vulkan
require daslib/jobque_boost
require math
require dasllama_llm/dasllama_llm

// Qwen3.5's driver on a Vulkan card, with no model: what it makes of numbers, and its tower on a made file. No other driver is compiled here.

//! the made tower on a Vulkan card against the same math in floats, a picture all in one command
def private run_vulkan_tower(t : T?; path : string; s : TowerShape; large : bool) {
    let how = LlmSettings(home = "vulkan", tower = path, picture_cap = 512l)
    let trunk = Qwen35Shape(dim = s.out, rope = 64l)
    var inscope k <- make_vul_kit(WINDOW)
    if (!empty(k.err)) {
        t |> not_run(k.err)
        return
    }
    var inscope own <- open_tower(path, trunk)
    var inscope f <- open_tower_vulkan(how, trunk)
    t |> equal(f.why, "")
    t |> equal(qwen35_tower_vulkan::bake_tower(f), "", "baked")
    t |> equal(qwen35_tower_vulkan::serve_tower(f), "", "served")
    var tower = new Qwen35TowerVulkan(shape = f.shape, cap = cap_of(how))
    tower.file <- f
    vk_as(k.own) $ {
        if (!tower_kernels_there(*tower)) {
            t |> not_run("no Vulkan card whose matrix cores these are")
            unsafe {
                delete tower
            }
            return
        }
        tower.weights <- qwen35_tower_vulkan::tower_image_room(tower.file)
        tower.lay_weights(k)
        var most = 0l
        tower.each_mul() $(what) {
            t |> equal(refuse_mul(k, what, STEP_ROWS), "")
            most = max(most, mul_scratch(k, what))
        }
        var count = VulBump()
        tower.lay_scratch(count)
        var b = VulBump(dev = make_device_buf(count.bytes + most + padded_rows(tower.cap) * s.out * 4l + 512l, [soft = true]))
        tower.lay_scratch(b)
        tower.muls = take(b, most)
        tower.made = take_floats(b, padded_rows(tower.cap), s.out)
        t |> equal(tower.take_desk(), "")
        t |> equal(land_vul_kit(k), "")
        land_vul_image(tower.file.weights, tower.weights)
        let host = make_host_buf(tower.made.bytes, false, [cached = true, soft = true])
        check_pictures(t, own, tower.cap, large) $(picture : VisionImage; grid : int2) : float const? {
            let n = tower.to_desk(picture, grid)
            var raw = alloc_transient_cmd()
            var cmd = VulCmd(raw = raw, h = cmd_open(raw, false))
            tower->encode(cmd, k, n) $ {
                cmd_full_barrier(raw)
            }
            cmd_full_barrier(raw)
            cmd_copy_range(raw, tower.made.dev, tower.made.off, host.buf, 0l, rows_of(grid) * s.out * 4l)
            cmd_close(raw)
            submit_wait(raw)
            free_transient_cmd(raw)
            t |> equal(length(cmd.gone), 0, "every kernel was there")
            return unsafe(reinterpret<float const?>(host.mapped))
        }
        destroy_host_buf(host)
        release_device_buf(b.dev)
        unsafe {                            // its buffers are the kit's owner's
            delete tower
        }
    }
    unmap(own.weights)
}

[test(description = "on a Vulkan card a picture's rows are those plain floats make of the same file: heads the attention's kernel takes as they are and heads with zeros behind them, rows of no whole 64s, a feed-forward narrower than a row, pictures inside one slice of the tower's rows and one of two", timeout = 120)]
def test_made_tower_rows(t : T?) {
    with_dasllama_jobque_() {
        each_made_tower(t) $(path; s; large) {
            run_vulkan_tower(t, path, s, large)
        }
    }
}

[test(description = "on KHR matrix cores, and on every card where the setting asks for it, a round's rows take the prompt's kernel from fewer keys than on NVIDIA's own; a setting of 0 or no kernel means never; no card is asked")]
def test_rounds_by_the_setting(t : T?) {
    for (there, khr, asked, past in [true, true, true, true, false], [true, false, false, true, true], [-1l, -1l, 1l, 0l, 1l], [RD_UNSPLIT_POS, RD_WIDE_POS, RD_UNSPLIT_POS, LONG_MAX, LONG_MAX]) {
        t |> equal(rounds_tile_past(there, khr, asked), past, "KHR {khr}, asked {asked}")
    }
}
