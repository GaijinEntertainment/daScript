options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama   // nolint:STYLE030,LINT019 — umbrella fires each arch [init] registration; used only inside the vulkan static_if half
require dasllama/dasllama_image   // nolint:STYLE030,LINT019 — used only inside the vulkan static_if half
require dasllama/dasllama_config   // nolint:STYLE030,LINT019 — used only inside the vulkan static_if half
require dasllama/dasllama_math
require dasllama/dasllama_env   // nolint:STYLE030,LINT019 - g_env_engine.prefetch, used only inside the vulkan static_if half
require dasllama/dasllama_gguf   // nolint:STYLE030,LINT019 - GGUFMeta, the dry mint's streamed source, used only inside the vulkan static_if half
require dasllama/dasllama_gpu_resident   // vulkan_bake_* — the offline flavor bake under test
require daslib/jobque_boost
require daslib/fio   // nolint:STYLE030,LINT019 — used only inside the vulkan static_if half
require _model_tier
require _model_form   // own_load: a load no block can hold
require _vulkan_lane   // nolint:STYLE030,LINT019 - load_cached_q8, used only inside the vulkan static_if arms (a build without the module drops them)

// The OFFLINE vulkan bake (plan-as-data): the dry tier runs the load walk's accept/refuse
// arithmetic against the config's numbers with NO device — the converter's `-f vulkan` rail.
// Drive through run.das --suite image-vulkan (it arms DASLLAMA_GPU + a small VRAM budget);
// unarmed contexts skip cleanly, as does a build without the vulkan module, so the file is safe in any suite.

[test(description = "With the Vulkan tier armed, the device-free dry mint of SmolLM2 q8 streams a lane off the gguf whose plan maps back with every entry role-stamped and inside the blob", standalone = "the runner's image-vulkan suite is this one file")]
def test_vulkan_dry_bake(tst : T?) {
    own_load("asserts on the load itself - the staged planes it lands on: the plan its dry bake collects")
    tst |> run("SmolLM2 q8: the dry mint streams a lane whose role-stamped plan maps back") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!family_on(t, "llama") || !arm_on(t, "vulkan")) return
            let path = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
            return if (!jit_model_available(t, path))
            // the converter's probed-config path: needs the tier armed (run.das --suite image-vulkan)
            apply_box_profile_runtime()
            let probed = dlim_config_current("q8")
            if (!probed.vulkan_on) {
                t |> skip("vulkan tier not armed (DASLLAMA_GPU) - run via run.das --suite image-vulkan")
                return
            }
            if (!moe_gpu_dry_bake_arm(probed.vulkan)) {
                t |> skip("dry bake declined to arm - see the log")
                return
            }
            let img = path_join(test_temp_dir(), "dasllama_vkbake.dlim")
            let tag = moe_gpu_bake_tag()
            t |> success(!empty(tag), "the armed tier names its bake tag")
            vulkan_bake_begin()   //! the streaming save mints the lane off the gguf by the dry walk
            var mt = Model()
            var jobs : array<FillJob>
            let saved = load_gguf_streaming(path, QuantMode.q8, mt, jobs) $(gm : GGUFMeta; gbytes : array<uint8>) {
                mt.planes_trimmed = true
                return save_model_image_streaming(mt, gm, gbytes, jobs, img, tag)
            }
            delete jobs
            moe_gpu_drop_model()   //! the walk armed the dry device off `mt`, as the cached load drops it
            vulkan_bake_disarm()
            delete mt
            t |> success(saved, "the dry mint streamed the lane off the gguf")
            var b = Model()
            t |> success(load_image(img, b, tag), "the lane parses back (no upload: the dry tier holds no device)")
            t |> success(long_length(b.vkplan) > 0l, "plan has entries ({long_length(b.vkplan)})")
            t |> success(long_length(b.vkblob) > 0l, "blob has bytes ({long_length(b.vkblob)})")
            // every entry is role-stamped (the host-layer split marker carries its own role) and points inside the blob
            var roles_ok = true
            var bounds_ok = true
            for (e in b.vkplan) {
                roles_ok = roles_ok && e.role != int(VkBakeRole.none)
                bounds_ok = (bounds_ok && e.wq_off + e.wq_bytes <= long_length(b.vkblob)
                    && e.ws_off + e.ws_bytes <= long_length(b.vkblob))
            }
            t |> success(roles_ok, "every plan entry carries a stage role")
            t |> success(bounds_ok, "every plan entry's planes sit inside the blob")
            delete b
            remove(img)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "A cold cached SmolLM2 load under the armed Vulkan tier mints only the vulkan lane, with its plan and twin and without the q8 planes, the token table in device layout", standalone = "the runner's image-vulkan suite is this one file")]
def test_vulkan_inline_bake(tst : T?) {
    own_load("writes a `.dlim` image beside the file: the vulkan lane, cold and trimmed")
    tst |> run("SmolLM2 q8: a cold cached load under the armed tier mints the vulkan lane ALONE - the twin streamed off the gguf inside the save, no planar file, no planar family") @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!family_on(t, "llama") || !arm_on(t, "vulkan") || !image_rail_on(t)) return
            let path = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
            return if (!jit_model_available(t, path))
            apply_box_profile_runtime()
            let probed = dlim_config_current("q8")
            if (!probed.vulkan_on) {
                t |> skip("vulkan tier not armed (DASLLAMA_GPU) - run via run.das --suite image-vulkan")
                return
            }
            if (!moe_gpu_dry_bake_arm(probed.vulkan)) {
                t |> skip("dry bake declined to arm - see the log")
                return
            }
                let vk_tag = moe_gpu_bake_tag()
            let img_v = image_path_for(path, vk_tag)
            let img_p = image_path_for(path, "", "q8")
            remove(img_v)
            remove(img_p)
            let release_pin = source_release_pin()
            set_source_release(true)
            let ahead0 = gguf_read_ahead_jobs()
            var a <- load_cached_q8(path)
            restore_source_release(release_pin)
            t |> success(a.image_map != null, "the cold cached load serves an image")
            if (g_env_engine.prefetch) {
                t |> success(gguf_read_ahead_jobs() > ahead0, "the mint's walk read its tensors a tensor ahead, in its measuring walk's order ({gguf_read_ahead_jobs() - ahead0} jobs)")
            }
            t |> success(stat(img_v).is_valid, "the vulkan lane was minted")
            t |> success(!stat(img_p).is_valid, "no planar lane was written: a vulkan-armed load mints its own lane and no other")
            t |> success(long_length(a.vkplan) > 0l, "the served image IS the vulkan lane: it carries the plan ({long_length(a.vkplan)} entries)")
            t |> success(long_length(a.vkblob) > 0l, "... and the device twin")
            t |> success(a.planes_trimmed, "the lane serves flagged trimmed")
            t |> success(long_length(a.vkplan) > 0l && long_length(a.vkblob) > 0l, "... with the plan and the twin")
            t |> equal(long_length(a.qblob), 0l, "... and no q8 planar plane")
            t |> success(long_length(a.embq) > 0l, "... the token table the CPU embed reads, in device layout ({long_length(a.embq)} bytes)")
            delete a
            remove(img_v)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}
