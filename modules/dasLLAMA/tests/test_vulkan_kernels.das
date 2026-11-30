options gen2
options _function_length = 0   // one flat gate per kernel arm: fixture build, dispatch, compare (the tier suites' shape)
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require math
require strings   // starts_with: the roster cell finds an entry by its name's head
require daslib/enum_trait
require dasllama/dasllama_math
require _compares
require _kernel_oracles   // rope_tab_ref: the rope and KV-writer cells' oracle
require _sel_oracle   // select_rows_oracle, sel_words, SelRow: the selection cell's oracle and its result shape (vulkan-free)
require _moe_routing_oracles   // the routing cells' fixtures and oracles, the CUDA kernel file's too
require _vk_kq_fixtures
require _kq_fixtures
require ?vulkan _vkd_toy
require ?vulkan _vkd_oracles
require ?vulkan _vk_codec_attn
require ?vulkan vulkan
require ?vulkan vulkan/vulkan_boost
require ?vulkan dasllama/dasllama_vulkan_common
require ?vulkan dasllama/dasllama_vulkan_classes
require ?vulkan dasllama/dasllama_gpu_knee   // vk_alt_stamps: the load-ahead cell toggles the served set
require dasllama/dasllama_gpu_math   // softcap_exp - the softcap cells' oracle
require ?vulkan dasllama/dasllama_vulkan_prefill
require ?vulkan dasllama/dasllama_vulkan_decode   // da_nsplit - the decode attention's key-split pick the tile-pick cell pins
require ?vulkan dasllama/dasllama_vulkan_seams
require ?vulkan dasllama/dasllama_kqformat
require ?vulkan dasllama/dasllama_convert   // quantize_q8_0_into: the hyper-connection low-rank requant's oracle
require ?vulkan dasllama/dasllama_math_gen   // q20q8_rm_gemv_gen, q10q8_rm_gemv_gen: the one-copy rail's row-major kernels, read off the device GEMV's own plane bytes
require ?vulkan spirv/spirv_dis   // foreach_inst / count_op_operand_at: the stamp-shape cells' instruction walks
require ?vulkan spirv/spirv_grammar   // SpvOp / SpvDecoration / SpvStorageClass
require dasllama/dasllama_gemm_schema   // nolint:STYLE029,LINT019 — kq_dev_ssb_i sizes the fixtures' device scale planes inside the vulkan arm; the darwin world reads only its kqformat re-export
require ?vulkan daslib/shader_lingua_franca   // gl_GlobalInvocationID — the CPU replay drives it per lane (only vulkan-guarded arms replay)
require dasllama/dasllama_common   // MoeGate: the routing cells' select oracle takes the softmax router
require dasllama/dasllama_math_gen   // rm_gemv_gen: the one-copy rail's row-major kernel the tq2 agreement cell reads off the device plane
require dasllama/dasllama_arch_qwen35
require daslib/strings_boost   // join: the spawned fixture's source
require daslib/math_bits   // float_bits_to_uint / uint_bits_to_float: the NaN sentinel by bit pattern, the read-back planes as floats
require daslib/f16_cvt   // nolint:STYLE030,LINT019 — the half conversions of the vulkan cells, unused in the darwin world
require _discrete_cells   // nolint:STYLE030,LINT019 — I8_SENTINEL_BITS and the f16 s-column case body both homes run, unused in the darwin world

//! The Vulkan tier's kernel classes against their CPU oracles, one cell a class family: the decode GEMVs, the acts,
//! requants and combines, the rope and K/V stores, the routing and schedules, the router GEMV's stamps (f32, bf16 word
//! pairs, bf16 halfwords at an odd dim), the per-layer-embedding classes and the device roster; the GEMM tiles are
//! `test_vulkan_kernels_gemm.das`, the attention classes `test_vulkan_kernels_attn.das`. Skips: every cell without
//! dasVulkan or a Vulkan device; the cm2 arms off a coopmat2 device created in cm2 mode; the slot legs of the rotated
//! residual GEMV's cell and of the load-ahead GEMV's under a `DASLLAMA_VK_ALT_STAMPS` pin; a class rail a device declines.

let private NAN_HALF = 0x7E00   //! the sentinel half no kernel writes: a NaN
let private NAN_HALF_PAIR = 0x7E007E00u   //! ... in both lanes of a word

// The model-less Vulkan kernel-unit suite ([vk_dispatch] bring-up): a class kernel dispatched
// through the GENERATED surface (ensure/set/enc — per-class layout, push constants, hazard rail)
// against the CPU run of the SAME method (the class body is ordinary daslang; the driver loop
// feeds gl_GlobalInvocationID). The facts the cells' gates key on: a Vulkan device (a class's
// ensure engages it); an NV_coopmat2 device in cm2 mode (DASLLAMA_COOPMAT=cm2) for the cm2
// l/m/s/e arms; KHR cooperative matrix at subgroup 32 for the KHR arm; DASLLAMA_CM2_TILE and
// DASLLAMA_CM2_SPLITK for the tile-pick cell; a device over the deltanet chain's shared-memory
// cap for the dn step cells (`g_gpu.dn_shared_ok`, else they skip); a device over the batched
// decode attention classes' workgroup footprint (`ensure_da_attn_b*_cls`, else the da_attn_b, the
// wide-head and the gated cells skip) and a coopmat device for their h128 arms. Without dasVulkan
// (or with no device) every check skips or feints cleanly.

[test(description = "The toy class kernel dispatched through the generated vk_dispatch surface equals the same method run on the CPU bit for bit on 250 lanes, the CPU loop overrunning the range so the in-kernel guard is tested")]
def test_vkd_class_dispatch(t0 : T?) {
    t0 |> run("class kernel through the generated [vk_dispatch] surface == CPU") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_vkd_toy()) {
                t |> skip("no Vulkan device")
                return
            }
            let n = 250   // deliberately not a multiple of 64 — the in-kernel guard covers the pad
            var xs : array<float>
            xs |> resize(n)
            for (i in range(n)) {
                xs[i] = float(i) * 0.25 - 7.0
            }
            // CPU oracle: the same method on an instance with plain arrays; the loop overruns the
            // logical range exactly like the padded GPU grid does, so the guard is under test too
            var k = new VkdToy()
            k.xs := xs
            k.ys |> resize(n)
            k.pa = VtArgs(n = uint(n), gain = 2.5)
            for (i in range(n + 6)) {
                gl_GlobalInvocationID = uint3(uint(i), 0u, 0u)
                k->run()
            }
            // device: SSBOs + the generated set/encoder, one submit, readback
            var gpu : array<float>
            with_cell_planes() $(var cp : CellPlanes) {
                let px = cp |> in_(xs)
                let py = cp |> out_(n)
                var s = cp |> cls_set(fixed_array(px, py), @@set_vkd_toy)
                var pc = VtArgs(n = uint(n), gain = 2.5)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_vkd_toy(raw, h, s, pc, int64(n))
                }
                delete gpu
                gpu <- cp |> plane_run(py)
            }
            check_exact(t, "GPU vs CPU on all {n} lanes", gpu, k.ys)
            delete xs
            delete gpu
            unsafe {
                delete k
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "Every invocation of a class pipeline reads gl_SubgroupSize equal to the width the tier records, the device own width or the pin where the two differ, over 256 lanes")]
def test_vkd_subgroup_width(t0 : T?) {
    t0 |> run("a class pipeline runs at the width the tier reads: the device's own, or the pin where the two differ") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_vkd_subgroup()) {
                t |> skip("no Vulkan device")
                return
            }
            let n = 256
            var widths : array<uint>
            with_cell_planes() $(var cp : CellPlanes) {
                let pw = cp |> out_words(int64(n) * 4l, 0xFFFFFFFFu)
                var s = cp |> cls_set(fixed_array(pw), @@set_vkd_subgroup)
                var pc = VdArgs(n = uint(n))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_vkd_subgroup(raw, h, s, pc, int64(n))
                }
                delete widths
                widths <- cp |> plane_as(pw, type<uint>, n)
            }
            var off = 0
            for (w in widths) {
                if (int64(w) != g_gpu.subgroup_size) {
                    off++
                }
            }
            let own = int(subgroup_properties(g_gpu.phys).subgroupSize)
            let pinned = g_gpu.sg_pin != 0u ? " (pinned over the device's {own})" : ""
            t |> success(off == 0, "every invocation reads gl_SubgroupSize {g_gpu.subgroup_size}{pinned} ({off} of {n} off)")
            delete widths
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

let private SPV_CAP_COOPMAT_KHR = 6022u
let private SPV_CAP_COOPMAT_NV = 5357u
let private SPV_CAP_NV_COOPMAT2_FIRST = 5430u   //! CooperativeMatrixReductionsNV through TensorAddressingNV: the NV_cooperative_matrix2 capabilities
let private SPV_CAP_NV_COOPMAT2_LAST = 5439u

def private has_nv_coopmat_cap(caps : table<uint>) : bool {
    for (c in keys(caps)) {
        if (c == SPV_CAP_COOPMAT_NV || (c >= SPV_CAP_NV_COOPMAT2_FIRST && c <= SPV_CAP_NV_COOPMAT2_LAST)) return true
    }
    return false
}

//! the kept words of one stamp, read back through the pipeline seat's keeping seam
def private kept_stamp_shape(kernel : string) : tuple<wg_vars : int; caps : table<uint>> {
    var res : tuple<wg_vars : int; caps : table<uint>>
    res.wg_vars = -1
    static_if (typeinfo builtin_module_exists(vulkan)) {
        g_vkd_spv_kept |> get(kernel) $(words) {
            res.wg_vars = count_op_operand_at(words, SpvOp.Variable, 2, uint(SpvStorageClass.Workgroup))
            foreach_inst(words) $(op : uint; w : array<uint>; s, n : int) {
                if (op == uint(SpvOp.Capability) && n == 1) {
                    res.caps |> insert(w[s])
                }
            }
        }
    }
    return <- res
}

//! the kernel cells' approx bar with a poison past the expectation's largest magnitude, outside the bar at any scale
let private BAR_APPROX_CTRL = Bar(rel = APPROX_REL, poison_of_max = true, poison_abs = 0.5)

//! a kept stamp's GLSL.std.450 Tanh instructions (x) and those of them whose operand is an FClamp's result (y)
def private kept_tanh_reads(kernel : string) : int2 {
    var res = int2(0, 0)
    static_if (typeinfo builtin_module_exists(vulkan)) {
        g_vkd_spv_kept |> get(kernel) $(words) {
            var clamps : table<uint>
            foreach_inst(words) $(op : uint; w : array<uint>; s, n : int) {
                if (op == uint(SpvOp.ExtInst) && n >= 5 && w[s + 3] == uint(GLSLstd450.FClamp)) {
                    clamps |> insert(w[s + 1])
                }
            }
            foreach_inst(words) $(op : uint; w : array<uint>; s, n : int) {
                if (op == uint(SpvOp.ExtInst) && n >= 5 && w[s + 3] == uint(GLSLstd450.Tanh)) {
                    res.x++
                    if (key_exists(clamps, w[s + 4])) {
                        res.y++
                    }
                }
            }
            delete clamps
        }
    }
    return res
}

//! whether the flash stamp ladder refuses the stamp: the ensure ladder, or the encode ladder when `enc`
def private fa_ladder_panics(enc, khr : bool; hs : int64; gated, cap : bool; sink : bool = false) : bool {
    var tripped = false
    static_if (typeinfo builtin_module_exists(vulkan)) {
        try {
            if (enc) {
                var raw : VkCommandBuffer
                var h : VkHaz
                var s : VkDescriptorSet
                var pc : FaArgs
                fa_stamp_enc(khr, hs, gated, cap, sink, false, raw, h, s, pc, 1l)
            } else {
                fa_stamp_ensure(khr, hs, gated, cap, sink, false)
            }
        } recover {
            tripped = true
        }
    }
    return tripped
}

def private nonwritable_bindings(words : array<uint>) : table<int> {
    var res : table<int>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        var binding_of : table<uint; int>
        var nonwritable : table<uint>
        foreach_inst(words) $(op : uint; w : array<uint>; s, n : int) {
            if (op == uint(SpvOp.Decorate) && n == 3 && w[s + 1] == uint(SpvDecoration.Binding)) {
                binding_of[w[s]] = int(w[s + 2])
            } elif (op == uint(SpvOp.Decorate) && n == 2 && w[s + 1] == uint(SpvDecoration.NonWritable)) {
                nonwritable |> insert(w[s])
            }
        }
        for (id, b in keys(binding_of), values(binding_of)) {
            if (key_exists(nonwritable, id)) {
                res |> insert(b)
            }
        }
    }
    return <- res
}

[test(description = "In the toy kernel SPIR-V the lens decorates NonWritable on the binding the kernel only reads and not on the one it writes, exactly one of the two")]
def test_vkd_readonly_stamp(t0 : T?) {
    t0 |> run("the lens stamps NonWritable on every binding the kernel never writes, and on those alone") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            var ro <- nonwritable_bindings(vkd_toy_spv)
            t |> success(key_exists(ro, 0), "binding 0, read only, is NonWritable")
            t |> success(!key_exists(ro, 1), "binding 1, written, is not")
            t |> equal(1, length(ro), "one binding of the two is NonWritable")
            delete ro
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "In the kept SPIR-V of the flash stamps at heads 64 to 512 the KHR arm alone declares its four Workgroup tiles and the KHR capability, the cm2 arm none and only NV cooperative-matrix capabilities; under a shared-memory cap below the KHR tile's footprint a head's slot builds its small-tile twin, and a head with no twin declines")]
def test_vkd_fa_stamp_words(t0 : T?) {
    t0 |> run("the folded flash template's stamps: the KHR arm's shared-memory tiles exist on its stamps alone, and each arm asks for its own cooperative-matrix capability") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_tower_clamp_cvt_cls()) {   // engage the device without touching coopmat rails
                t |> skip("no Vulkan device")
                return
            }
            let cm2_on = g_gpu.has_coopmat2_fa
            let khr_on = khr_kq_tile_on()
            if (!cm2_on && !khr_on) {
                t |> skip("the flash stamps need cooperative matrices (NV_coopmat2 with the flash trio, or KHR coopmat at subgroup 32)")
                return
            }
            let head_sizes = fixed_array<int64>(64l, 128l, 256l, 512l)
            g_vkd_spv_keep = true
            vkd_pipes_rebuild()   // a stamp an earlier cell built rebuilds through the keeping seat; every dispatch here waits its fence, so the device is idle
            var cm2_ok = true
            var khr_ok = true
            for (hs in head_sizes) {
                cm2_ok = cm2_ok && (!cm2_on || fa_stamp_ensure(false, hs, false, false, false, false))
                let khr_name = "fa_khr_h{hs}_cls_spv"
                let builds = g_gpu.max_wg_bytes >= FA_KHR_WG_BYTES || vkd_slot_kernel(khr_name) != khr_name   // its own tiles under the cap, or its twin's
                khr_ok = khr_ok && (!khr_on || fa_stamp_ensure(true, hs, false, false, false, false) == builds)
            }
            g_vkd_spv_keep = false   // off before any assert, so a red cell keeps nothing past this one
            t |> success(cm2_ok, "every cm2 flash stamp engages on an fa-capable device")
            t |> success(khr_ok, "every KHR flash stamp the shared-memory cap holds - its own tiles or its twin's - engages on a coopmat device, and one it holds neither of declines")
            for (hs in head_sizes) {
                if (cm2_on) {
                    var cm2 <- kept_stamp_shape("fa_cm2_h{hs}_cls_spv")
                    t |> equal(0, cm2.wg_vars, "the cm2 h{hs} stamp declares no Workgroup variable: the KHR arm's four tiles gate off it")
                    t |> success(has_nv_coopmat_cap(cm2.caps), "the cm2 h{hs} stamp asks for the NV cooperative-matrix capabilities")
                    delete cm2
                }
                if (khr_on && key_exists(g_vkd_spv_kept, vkd_slot_kernel("fa_khr_h{hs}_cls_spv"))) {
                    var khr <- kept_stamp_shape(vkd_slot_kernel("fa_khr_h{hs}_cls_spv"))
                    t |> equal(4, khr.wg_vars, "the KHR h{hs} stamp declares its four shared-memory tiles")
                    t |> success(key_exists(khr.caps, SPV_CAP_COOPMAT_KHR), "the KHR h{hs} stamp asks for the KHR cooperative-matrix capability")
                    t |> success(!has_nv_coopmat_cap(khr.caps), "the KHR h{hs} stamp asks for no NV cooperative-matrix capability: the cm2 typedefs it inherits emit nothing")
                    delete khr
                }
            }
            g_vkd_spv_kept |> clear()
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The flash ensure and encode ladders panic before device work on a softcap or gated stamp off head 256, a head size no stamp serves, KHR head 96, and a sink stamp off head 64 or with a softcap")]
def test_vkd_fa_stamp_refusals(t0 : T?) {
    t0 |> run("the flash stamp ladders refuse a softcap or gated stamp off head size 256 on either arm and a head size no stamp serves, before any device work") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            for (enc in fixed_array(false, true)) {
                let ladder = enc ? "encode" : "ensure"
                t |> success(fa_ladder_panics(enc, true, 128l, true, false), "no gated stamp off head size 256 on the KHR arm: the {ladder} ladder refuses")
                t |> success(fa_ladder_panics(enc, false, 128l, false, true), "no softcap stamp off head size 256: the {ladder} ladder refuses")
                t |> success(fa_ladder_panics(enc, false, 128l, true, false), "no gated stamp off head size 256: the {ladder} ladder refuses")
                t |> success(fa_ladder_panics(enc, false, 112l, false, false), "a head size no stamp serves: the {ladder} ladder refuses")
                t |> success(fa_ladder_panics(enc, true, 96l, false, false), "the KHR arm has no head-96 stamp: the {ladder} ladder refuses")
            }
            t |> success(fa_ladder_panics(false, false, 128l, false, false, true), "no sink stamp off head size 64: the ensure ladder refuses")
            t |> success(fa_ladder_panics(false, false, 256l, false, true, true), "no sink stamp at the softcap's head size: the ensure ladder refuses")
            t |> success(fa_ladder_panics(true, true, 128l, false, false, true), "no sink stamp off head size 64: the encode ladder refuses")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! spawns a compile of a one-class [vk_dispatch] program whose kernel writes its second binding; `ro` declares that binding @readonly - the shape the lens refuses
def private spawn_readonly_fixture(ro : bool; tag : string) : tuple<rc : int; out : string> {
    let roarg = ro ? "@readonly " : ""
    let src = join([
        "options gen2",
        "options _dasllama_internal = true",
        "",
        "require dasllama/dasllama_lint public",
        "require spirv/spirv_shader",
        "require vulkan",
        "require vulkan/vulkan_boost",
        "require dasllama/dasllama_vulkan_common",
        "require dasllama/dasllama_vulkan_dispatch",
        "",
        "struct RoArgs \{",
        "    n : uint",
        "\}",
        "",
        "[vk_dispatch(name = \"ro_fixture\", grid = \"n/64\", params = \"n : int64\")]",
        "class RoFixture \{",
        "    @ssbo @binding = 0 xs : array<float>",
        "    @ssbo @binding = 1 {roarg}ys : array<float>",
        "    @push_constant pa : RoArgs",
        "",
        "    [spirv_kernel(local_size_x = 64, name = \"ro_fixture_spv\")]",
        "    def run \{",
        "        let i = gl_GlobalInvocationID.x",
        "        if (i < pa.n) \{",
        "            ys[i] = xs[i] * 2.0",
        "        \}",
        "    \}",
        "\}",
        "",
        "[export]",
        "def main() \{",
        "    print(\"ok\\n\")",
        "\}"], "\n")
    return spawn_compile_only(src, "vk_lens_{tag}", 180.0)
}

[test(description = "A compile-only child declaring readonly on a binding its vk_dispatch kernel writes fails with an error naming the member and binding, while the twin without the qualifier compiles")]
def test_vkd_lens_readonly_gate(t0 : T?) {
    t0 |> run("[vk_dispatch] refuses @readonly on a binding a kernel writes and compiles the plain twin") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let bad = spawn_readonly_fixture(true, "bad")
            t |> success(bad.rc != 0, "a written @readonly binding must not compile")
            t |> success(find(bad.out, "is @readonly but a kernel of RoFixture writes binding 1") >= 0, "the refusal names the member and the binding: {bad.out}")
            let good = spawn_readonly_fixture(false, "ok")
            t |> equal(0, good.rc, "the twin without the qualifier compiles: {good.out}")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! spawns a compile of a one-class [vk_dispatch] program whose kernel writes binding `bind`, its input at binding 0 - past
//! the hazard rail's last binding the lens refuses
def private spawn_binding_cap_fixture(bind : int; tag : string) : tuple<rc : int; out : string> {
    let src = join([
        "options gen2",
        "options _dasllama_internal = true",
        "",
        "require dasllama/dasllama_lint public",
        "require spirv/spirv_shader",
        "require vulkan",
        "require vulkan/vulkan_boost",
        "require dasllama/dasllama_vulkan_common",
        "require dasllama/dasllama_vulkan_dispatch",
        "",
        "struct BcArgs \{",
        "    n : uint",
        "\}",
        "",
        "[vk_dispatch(name = \"bc_fixture\", grid = \"n/64\", params = \"n : int64\")]",
        "class BcFixture \{",
        "    @ssbo @binding = 0 xs : array<float>",
        "    @ssbo @binding = {bind} ys : array<float>",
        "    @push_constant pa : BcArgs",
        "",
        "    [spirv_kernel(local_size_x = 64, name = \"bc_fixture_spv\")]",
        "    def run \{",
        "        let i = gl_GlobalInvocationID.x",
        "        if (i < pa.n) \{",
        "            ys[i] = xs[i] * 2.0",
        "        \}",
        "    \}",
        "\}",
        "",
        "[export]",
        "def main() \{",
        "    print(\"ok\\n\")",
        "\}"], "\n")
    return spawn_compile_only(src, "vk_bind_cap_{tag}", 180.0)
}

[test(description = "A compile-only child whose vk_dispatch class binds a buffer at VKD_SET_BINDINGS fails naming the dispatch, the binding and the rail's last binding, while the twin at the last binding compiles")]
def test_vkd_lens_binding_cap(t0 : T?) {
    t0 |> run("[vk_dispatch] refuses a binding past the hazard rail's set bits and compiles one at the last") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let bad = spawn_binding_cap_fixture(VKD_SET_BINDINGS, "past")
            t |> success(bad.rc != 0, "a binding at {VKD_SET_BINDINGS} must not compile")
            t |> success(find(bad.out, "[vk_dispatch] bc_fixture: binding {VKD_SET_BINDINGS} - the hazard rail's SetBits caps at binding {VKD_SET_BINDINGS - 1}") >= 0,
                "the refusal names the dispatch, the binding and the cap: {bad.out}")
            let good = spawn_binding_cap_fixture(VKD_SET_BINDINGS - 1, "last")
            t |> equal(0, good.rc, "the twin at binding {VKD_SET_BINDINGS - 1} compiles: {good.out}")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! a two-kernel class whose `[vk_dispatch]` names its kernel by `kern`: a `*` prefix picks exactly one method or the lens refuses
def private spawn_kernel_prefix_fixture(kern, tag : string) : tuple<rc : int; out : string> {
    let src = join([
        "options gen2",
        "options _dasllama_internal = true",
        "",
        "require dasllama/dasllama_lint public",
        "require spirv/spirv_shader",
        "require vulkan",
        "require vulkan/vulkan_boost",
        "require dasllama/dasllama_vulkan_common",
        "require dasllama/dasllama_vulkan_dispatch",
        "",
        "struct PfArgs \{",
        "    n : uint",
        "\}",
        "",
        "[vk_dispatch(name = \"pf_fixture\", kernel = \"{kern}\", grid = \"n/64\", params = \"n : int64\")]",
        "class PfFixture \{",
        "    @ssbo @binding = 0 xs : array<float>",
        "    @ssbo @binding = 1 ys : array<float>",
        "    @push_constant pa : PfArgs",
        "",
        "    [spirv_kernel(local_size_x = 64, name = \"pf_fixture_a_spv\")]",
        "    def run_a \{",
        "        let i = gl_GlobalInvocationID.x",
        "        if (i < pa.n) \{",
        "            ys[i] = xs[i] * 2.0",
        "        \}",
        "    \}",
        "",
        "    [spirv_kernel(local_size_x = 64, name = \"pf_fixture_b_spv\")]",
        "    def run_b \{",
        "        let i = gl_GlobalInvocationID.x",
        "        if (i < pa.n) \{",
        "            ys[i] = xs[i] * 3.0",
        "        \}",
        "    \}",
        "\}",
        "",
        "[export]",
        "def main() \{",
        "    print(\"ok\\n\")",
        "\}"], "\n")
    return spawn_compile_only(src, "vk_prefix_{tag}", 180.0)
}

[test(description = "A compile-only child whose vk_dispatch kernel= prefix matches two spirv_kernel methods fails with an error counting the matches, while the exact method name compiles")]
def test_vkd_lens_kernel_prefix_gate(t0 : T?) {
    t0 |> run("[vk_dispatch] refuses a kernel= prefix that names two methods and compiles the exact twin") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let bad = spawn_kernel_prefix_fixture("run_*", "bad")
            t |> success(bad.rc != 0, "a prefix naming two [spirv_kernel] methods must not compile")
            t |> success(find(bad.out, "names 2 [spirv_kernel] methods") >= 0, "the refusal counts the matches: {bad.out}")
            let good = spawn_kernel_prefix_fixture("run_a", "ok")
            t |> equal(0, good.rc, "the exact name compiles: {good.out}")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! one stand-in fixture: the second class's extra `[vk_dispatch]` arguments, its @workgroup floats, its output binding, its push
//! struct, whether its kernel writes its input and declares `local_size_x_id`, and the refusal its compile must carry ("" = compiles)
struct private StandInCase {
    tag : string
    ann : string
    wg : int
    bind : int
    args : string
    writes_in : bool
    own_id : bool
    needle : string
}

//! spawns a compile of a two-class [vk_dispatch] program: the primary `st_primary` (64 floats of @workgroup stage, bindings 0
//! and 1, the push struct StArgs) and a second class shaped by `c`
def private spawn_stand_in_fixture(c : StandInCase) : tuple<rc : int; out : string> {
    let own = c.own_id ? ", local_size_x_id = 0" : ""
    let poke = c.writes_in ? "            xs[i] = 0.0" : ""
    let src = join([
        "options gen2",
        "options _dasllama_internal = true",
        "",
        "require dasllama/dasllama_lint public",
        "require spirv/spirv_shader",
        "require vulkan",
        "require vulkan/vulkan_boost",
        "require dasllama/dasllama_vulkan_common",
        "require dasllama/dasllama_vulkan_dispatch",
        "",
        "struct StArgs \{",
        "    n : uint",
        "\}",
        "",
        "struct StArgs2 \{",
        "    n : uint",
        "\}",
        "",
        "[vk_dispatch(name = \"st_primary\", grid = \"n/64\", params = \"n : int64\")]",
        "class StPrimary \{",
        "    @ssbo @binding = 0 xs : array<float>",
        "    @ssbo @binding = 1 ys : array<float>",
        "    @push_constant pa : StArgs",
        "    @workgroup stage : float[64]",
        "",
        "    [spirv_kernel(local_size_x = 64, name = \"st_primary_spv\")]",
        "    def run \{",
        "        let i = gl_GlobalInvocationID.x",
        "        let lane = gl_LocalInvocationID.x & 31u",
        "        if (i < pa.n) \{",
        "            stage[lane] = xs[i]",
        "        \}",
        "        barrier()",
        "        if (i < pa.n) \{",
        "            ys[i] = stage[lane] * 2.0",
        "        \}",
        "    \}",
        "\}",
        "",
        "[vk_dispatch(name = \"st_second\", grid = \"n/64\", params = \"n : int64\"{c.ann})]",
        "class StSecond \{",
        "    @ssbo @binding = 0 xs : array<float>",
        "    @ssbo @binding = {c.bind} ys : array<float>",
        "    @push_constant pa : {c.args}",
        "    @workgroup stage : float[{c.wg}]",
        "",
        "    [spirv_kernel(local_size_x = 64{own}, name = \"st_second_spv\")]",
        "    def run \{",
        "        let i = gl_GlobalInvocationID.x",
        "        let lane = gl_LocalInvocationID.x & 31u",
        "        if (i < pa.n) \{",
        "            stage[lane] = xs[i]",
        "        \}",
        "        barrier()",
        "        if (i < pa.n) \{",
        "            ys[i] = stage[lane] * 2.0",
        poke,
        "        \}",
        "    \}",
        "\}",
        "",
        "[export]",
        "def main() \{",
        "    print(\"ok\\n\")",
        "\}"], "\n")
    return spawn_compile_only(src, "vk_stand_in_{c.tag}", 180.0)
}

[test(description = "A compile-only child whose vk_dispatch class misuses subgroup, alt_of, alt_bit or wg_twin_of fails with the refusal that names the misuse - another subgroup value, own with no specialized width, a primary not declared above, a footprint past the primary's or not under it, other bindings, another push struct, another access, a bit outside the served set - while an alternate and a twin that repeat their primary's dispatch surface compile", timeout = 1200)]
def test_vkd_lens_stand_in_gates(t0 : T?) {
    t0 |> run("[vk_dispatch] refuses a stand-in that does not repeat its primary, and compiles one that does") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let alt = ", alt_of = \"st_primary\", alt_bit = 5"
            let twin = ", wg_twin_of = \"st_primary\""
            // the primary stages 64 floats, 256 B: an alternate may stage as much, a twin must stage less
            var inscope cases <- [
                StandInCase(tag = "alt_ok", ann = alt, wg = 64, bind = 1, args = "StArgs", needle = ""),
                StandInCase(tag = "twin_ok", ann = twin, wg = 32, bind = 1, args = "StArgs", needle = ""),
                StandInCase(tag = "subgroup", ann = ", subgroup = \"wide\"", wg = 64, bind = 1, args = "StArgs", needle = "subgroup = \"wide\" - the one value is \"own\""),
                StandInCase(tag = "own_width", ann = ", subgroup = \"own\"", wg = 64, bind = 1, args = "StArgs",
                    needle = "subgroup = \"own\" needs a [spirv_kernel] declaring local_size_x with local_size_x_id = 0"),
                StandInCase(tag = "alt_missing", ann = ", alt_of = \"st_missing\", alt_bit = 5", wg = 64, bind = 1, args = "StArgs",
                    needle = "not an alternate of 'st_missing' - 'st_missing' names no [vk_dispatch] class declared above it in this module"),
                StandInCase(tag = "alt_footprint", ann = alt, wg = 128, bind = 1, args = "StArgs",
                    needle = "not an alternate of 'st_primary' - its @workgroup footprint (512 B) passes the primary's (256 B)"),
                StandInCase(tag = "alt_binds", ann = alt, wg = 64, bind = 2, args = "StArgs", needle = "it binds [0,2], the primary [0,1]"),
                StandInCase(tag = "alt_push", ann = alt, wg = 64, bind = 1, args = "StArgs2", needle = "its push struct is 'StArgs2', the primary's 'StArgs'"),
                StandInCase(tag = "alt_access", ann = alt, wg = 64, bind = 1, args = "StArgs", writes_in = true, needle = "its kernel body's access differs from the primary's"),
                StandInCase(tag = "alt_bit", ann = ", alt_of = \"st_primary\", alt_bit = 63", wg = 64, bind = 1, args = "StArgs",
                    needle = "alt_bit = 63 is not a bit of the served set (0..62)"),
                StandInCase(tag = "twin_missing", ann = ", wg_twin_of = \"st_missing\"", wg = 32, bind = 1, args = "StArgs",
                    needle = "wg_twin_of 'st_missing' names no [vk_dispatch] class declared above it in this module"),
                StandInCase(tag = "twin_footprint", ann = twin, wg = 64, bind = 1, args = "StArgs",
                    needle = "not a twin of 'st_primary' - its @workgroup footprint (256 B) is not under the primary's (256 B)")]
            for (c in cases) {
                let r = spawn_stand_in_fixture(c)
                if (empty(c.needle)) {
                    t |> equal(0, r.rc, "{c.tag}: a stand-in that repeats its primary's dispatch surface compiles: {r.out}")
                } else {
                    t |> success(r.rc != 0, "{c.tag}: the stand-in must not compile")
                    t |> success(find(r.out, c.needle) >= 0, "{c.tag}: the refusal reads `{c.needle}`: {r.out}")
                }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the roster entry whose name starts with `prefix`, as arming reads it; generic so a build without the vulkan module never infers it
def private roster_on(roster; prefix : string) : bool {
    for (e in roster) {
        if (e.name |> starts_with(prefix)) {
            return e.present && !e.off
        }
    }
    panic("no device-init roster entry starts with '{prefix}'")
}

[test(description = "Every device-init roster entry is named once, says what rides on it and names only a Vulkan-tier knob, and each arming field (coopmat, cm2, decvec, ReBAR, subgroup pin) reads as its entry says"), arch(at="../ARCHITECTURE_GPU_VULKAN.md#vk-extension-roster")]
def test_vkd_ext_roster(t0 : T?) {
    t0 |> run("the device-init roster: one entry per capability, each saying what rides on it, agreeing with the arming") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            var inscope roster <- vk_ext_roster(g_gpu.phys)
            t |> success(length(roster) >= 12, "the roster names the tier's capabilities ({length(roster)} entries)")
            var seen : table<string>
            for (e in roster) {
                t |> success(!key_exists(seen, e.name), "a roster entry is named once: {e.name}")
                seen |> insert(e.name)
                t |> success(!empty(e.rides), "a roster entry says what rides on it: {e.name}")
                t |> success(empty(e.knob) || (e.knob |> starts_with("DASLLAMA_VK_")) || e.knob == "DASLLAMA_COOPMAT", "a roster knob is a Vulkan-tier env knob: {e.name} -> '{e.knob}'")
                t |> success(!e.off || !empty(e.knob), "a route is held off only by a named knob: {e.name}")
            }
            t |> equal(g_gpu.has_coopmat, roster_on(roster, "VK_KHR_cooperative_matrix"), "has_coopmat follows the VK_KHR_cooperative_matrix entry")
            t |> equal(g_gpu.has_coopmat2, roster_on(roster, "VK_NV_cooperative_matrix2 (workgroup"), "has_coopmat2 follows the VK_NV_cooperative_matrix2 entry")
            t |> equal(g_gpu.has_coopmat2_fa, roster_on(roster, "VK_NV_cooperative_matrix2 reductions"), "has_coopmat2_fa follows the cm2 flash-attention entry")
            t |> equal(g_gpu.decvec_on, roster_on(roster, "VK_NV_cooperative_matrix_decode_vector"), "decvec_on follows the decode-vector entry and its knob")
            t |> equal(g_gpu.sm_count > 0, roster_on(roster, "VK_NV_shader_sm_builtins"), "the SM count follows the VK_NV_shader_sm_builtins entry")
            t |> equal(g_gpu.full_sg_on, roster_on(roster, "computeFullSubgroups"), "full_sg_on follows the computeFullSubgroups entry and its knob")
            t |> equal(g_gpu.sg_pin != 0u, roster_on(roster, "subgroupSizeControl at"), "sg_pin follows the subgroupSizeControl entry and its knob")
            t |> equal(g_gpu.has_memprio, g_gpu.has_coopmat && roster_on(roster, "VK_EXT_memory_priority"), "has_memprio follows the VK_EXT_memory_priority entry and its knob on a coopmat device")
            t |> equal(g_gpu.rebar_type >= 0, roster_on(roster, "a ReBAR memory type"), "the ReBAR type follows the ReBAR entry and its knob")
            t |> equal(g_gpu.dn_shared_ok, roster_on(roster, "maxComputeSharedMemorySize"), "dn_shared_ok follows the shared-memory limit entry")
            t |> success(g_gpu.xfer_fam < 0 || roster_on(roster, "timelineSemaphore"), "an armed transfer queue rides the timelineSemaphore entry")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "A spirv_decode method called directly from a kernel body on the plane element computes on the device bit for bit what the same method computes on the CPU over two q8-shaped blocks"), arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#cm2-decode-16bit-lanes")]
def test_vkd_direct_decode(t0 : T?) {
    t0 |> run("a [spirv_decode] method called directly from the kernel body == the same method on the CPU") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_vkd_direct_decode()) {
                t |> skip("no Vulkan device")
                return
            }
            let n = 64   //! two q8-shaped blocks of 32 quants
            var k = new VkdDirectDecode()
            k.wq |> resize(2)
            k.ws <- [float16(0.5), float16(-0.25)]
            k.y |> resize(n)
            k.pa = VdArgs(n = uint(n))
            for (b in range(2)) {
                for (i in range(16)) {
                    let q0 = (b * 32 + i * 2) % 23 - 11
                    let q1 = (b * 32 + i * 2 + 1) % 23 - 11
                    k.wq[b].qs[i] = int16((q0 & 0xFF) | ((q1 & 0xFF) << 8))
                }
            }
            for (i in range(n)) {
                gl_GlobalInvocationID = uint3(uint(i), 0u, 0u)
                k->run()
            }
            var gpu : array<float>
            with_cell_planes() $(var cp : CellPlanes) {
                let pwq = cp |> in_plain(k.wq)
                let pws = cp |> in_plain(k.ws)
                let py = cp |> out_(n)
                var s = cp |> cls_set(fixed_array(pwq, pws, py), @@set_vkd_direct_decode)
                var pc = VdArgs(n = uint(n))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_vkd_direct_decode(raw, h, s, pc, 1l)
                }
                delete gpu
                gpu <- cp |> plane_run(py)
            }
            var nonzero = 0
            for (v in k.y) {
                nonzero += v != 0.0 ? 1 : 0
            }
            t |> success(nonzero > 48, "the oracle is non-trivial ({nonzero} of {n} lanes non-zero)")
            check_exact(t, "GPU vs CPU on all {n} lanes through the direct decode call", gpu, k.y)
            delete gpu
            unsafe {
                delete k
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The cls_ar add-rms class equals the shipped vk_add_rms seam bit for bit on the normed row and residual, and with the gpt-oss output bias partner it equals the seam fed the pre-added partner and the CPU oracle within 2e-3")]
def test_vkd_ar_class(t0 : T?) {
    t0 |> run("ar_add_rms class twin == the vk_add_rms seam (bit-exact, same reduce order)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_cls_ar()) {
                t |> skip("no Vulkan device")
                return
            }
            let dim = 1024
            let eps = 1e-5
            let ascale = 1.44
            var fx <- ar_fixture(dim, dim)
            var x <- fx.x
            var a <- fx.a
            var w <- fx.w
            // the seam is the reference: the SHIPPED kernel on the same device, same inputs
            var x2 := x
            var y2 : array<float>
            y2 |> resize(dim)
            vk_add_rms(x2, a, w, y2, int64(dim), eps, ascale, true)
            // the residual plane is IN-PLACE, so it cannot hold a sentinel — this liveness check
            // is its non-vacuity witness (add_on with a[0] = -3.0 must change x2)
            t |> success(x2[0] != x[0], "the seam wrote the residual stream")
            // the class twin through the generated surface
            var r <- cls_ar_run(x, a, w, GkAddRmsArgs(dim = uint(dim), add_on = 1u, eps = eps, ascale = ascale), 1)
            var yc <- r.y
            var xc <- r.x
            var bad_y = 0
            var bad_x = 0
            for (i in range(dim)) {
                if (yc[i] != y2[i]) {
                    bad_y++
                }
                if (xc[i] != x2[i]) {
                    bad_x++
                }
            }
            t |> success(bad_y == 0, "normed output bit-exact vs the seam ({bad_y} of {dim} diverge)")
            t |> success(bad_x == 0, "residual stream bit-exact vs the seam ({bad_x} of {dim} diverge)")
            //! the biased add partner (gpt-oss's attention output bias): the bias row rides the norms plane past the norm row, the
            //! kernel adds it to the partner before the add; the seam fed the pre-added partner is the bit-exact reference
            {
                var b <- row_fill(dim, 23, 0, 0.09, 3.1, 71)
                var ab <- [for (i in range(dim)); a[i] + b[i]]
                var wb <- biased_norms(w, b)
                var x3 := x
                var y3 : array<float>
                y3 |> resize(dim)
                vk_add_rms(x3, ab, w, y3, int64(dim), eps, ascale, true)
                var r3 <- cls_ar_run(x, a, wb, GkAddRmsArgs(dim = uint(dim), add_on = 1u, eps = eps, ascale = ascale, abias_on = 1u, aboff = uint(dim)), 1)
                var ycb <- r3.y
                var xcb <- r3.x
                var bad_yb = 0
                var bad_xb = 0
                var moved = 0
                for (i in range(dim)) {
                    if (ycb[i] != y3[i]) {
                        bad_yb++
                    }
                    if (xcb[i] != x3[i]) {
                        bad_xb++
                    }
                    if (xcb[i] != x2[i]) {
                        moved++
                    }
                }
                t |> success(bad_yb == 0, "biased partner: the normed output is bit-exact vs the seam fed the pre-added partner ({bad_yb} of {dim} diverge)")
                t |> success(bad_xb == 0, "biased partner: the residual stream is bit-exact vs that seam ({bad_xb} of {dim} diverge)")
                t |> success(moved > 0, "biased partner control: the bias moves the residual off the unbiased step ({moved} of {dim})")
                //! the CPU oracle beside the seam: x' = (x + a + b) * ascale, y = w * x' * rsqrt(mean(x'^2) + eps)
                var x_cpu, y_cpu : array<float>
                x_cpu |> resize(dim)
                y_cpu |> resize(dim)
                for (i in range(dim)) {
                    x_cpu[i] = (x[i] + ab[i]) * ascale
                }
                rmsnorm(y_cpu, x_cpu, w, int64(dim), eps)
                t |> success(mismatch_approx(ycb, y_cpu) == 0 && mismatch_approx(xcb, x_cpu) == 0, "biased partner: the normed output and the residual match the CPU oracle ({mismatch_approx(ycb, y_cpu)} / {mismatch_approx(xcb, x_cpu)} of {dim} off)")
                y_cpu[2] += 0.5
                t |> success(mismatch_approx(ycb, y_cpu) == 1, "biased partner control: the CPU bar reds one poisoned element")
                delete ycb
                delete xcb
                delete x_cpu
                delete y_cpu
                delete b
                delete ab
                delete wb
                delete x3
                delete y3
            }
            delete x
            delete a
            delete w
            delete x2
            delete y2
            delete yc
            delete xc
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the residual-step fixture's rows: `n` residual and partner elements (whole rows of `dim`) on two modular ramps scaled by `xs`
//! and `as_`, offset by `xo` and `ao`, and the `dim`-wide norm row 0.5 up on a ramp of step `ws`
def private ar_fixture(n, dim : int; xs : float = 0.11; xo : float = 5.0; as_ : float = 0.07; ao : float = 3.0; ws : float = 0.05) : tuple<x : array<float>; a : array<float>; w : array<float>> {
    var x <- row_fill(n, 37, 0, xs, xo, 101)
    var a <- row_fill(n, 13, 0, as_, ao, 89)
    var w <- row_fill(dim, 1, 0, ws, -0.5, 17)
    return <- (x <- x, a <- a, w <- w)
}

//! the norms plane of a step with an output bias: the norm row `w`, then the bias row `b` past it
def private biased_norms(w, b : array<float>) : array<float> {
    var wb := w
    wb |> push_from(b)
    return <- wb
}

//! a fused residual + requant stamp's planes back: the quants as words, the scales, the residual row and the normed row
struct private ArRqOut {
    q : array<uint>
    s : array<float>
    x : array<float>
    y : array<float>
}

//! one fused residual + requant stamp (`name`: cls_ar_rq_b, or the row-storing / Q8_K forms cls_ar_rqx, cls_ar_rqk,
//! cls_ar_rqkx) over the residual `x` (written in place), the partner `a` and the norms plane `w`: the quants under -128, the
//! scales - a superblock's under `kform` - and the stored row under the NaN sentinel
def private ar_rq_run(name : string; x, a, w : array<float>; pc; kform, storex : bool) : ArRqOut {
    var r : ArRqOut
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let dim = length(x)
        with_cell_planes() $(var cp : CellPlanes) {
            let px = cp |> io_(x)
            let pa = cp |> in_(a)
            let pw = cp |> in_(w)
            let pq = cp |> out_words(int64(dim), I8_SENTINEL_BITS)
            let ps = cp |> out_(kform ? dim / int(KQ_SB_ELEMS) : dim / int(KQ_B32_ELEMS))
            let py = cp |> out_(storex ? dim : 1)
            var args = pc
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                if (name == "cls_ar_rq_b") {
                    var s = cp |> cls_set(fixed_array(px, pa, pw, pq, ps), @@set_cls_ar_rq_b)
                    enc_cls_ar_rq_b(raw, h, s, args, 1l)
                } elif (name == "cls_ar_rqx") {
                    var s = cp |> cls_set(fixed_array(px, pa, pw, pq, ps, py), @@set_cls_ar_rqx)
                    enc_cls_ar_rqx(raw, h, s, args, 1l)
                } elif (name == "cls_ar_rqk") {
                    var s = cp |> cls_set(fixed_array(px, pa, pw, pq, ps), @@set_cls_ar_rqk)
                    enc_cls_ar_rqk(raw, h, s, args, 1l)
                } else {
                    var s = cp |> cls_set(fixed_array(px, pa, pw, pq, ps, py), @@set_cls_ar_rqkx)
                    enc_cls_ar_rqkx(raw, h, s, args, 1l)
                }
            }
            r.q <- cp |> plane_as(pq, type<uint>, dim / 4)
            r.s <- cp |> plane_run(ps)
            r.x <- cp |> plane_run(px)
            r.y <- cp |> plane_run(py)
        }
    }
    return <- r
}

//! one cls_ar dispatch over `nrows` rows (`pc` the class's GkAddRmsArgs): the norm plane `w` whole, the residual `x` read and written in
//! place, y under the -999.25 sentinel - a GPU-vs-GPU compare is vacuous-prone, two dead kernels leave two matching zeroed
//! planes, and no real computation lands the sentinel; y and x come back
def private cls_ar_run(x, a, w : array<float>; pc; nrows : int) : tuple<y : array<float>; x : array<float>> {
    var y_out, x_out : array<float>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        with_cell_planes() $(var cp : CellPlanes) {
            let px = cp |> io_(x)
            let pa = cp |> in_(a)
            let pw = cp |> in_(w)
            let py = cp |> out_words(long_length(x) * 4l, float_bits_to_uint(-999.25))
            var s = cp |> cls_set(fixed_array(px, pa, pw, py), @@set_cls_ar)
            var args = pc
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_cls_ar(raw, h, s, args, int64(nrows))
            }
            delete y_out
            delete x_out
            y_out <- cp |> plane_as(py, type<float>, length(x))
            x_out <- cp |> plane_run(px)
        }
    }
    return <- (y <- y_out, x <- x_out)
}

//! the E-series pre-step's finish (`PleFinish`, a `GkPleFinish` stamp): three layers' slices of 256 over two rows in place, side =
//! (side + pnorm . rms(proj)) / sqrt(2) against the CPU form at the approx bar; the slices read as one row miss it, the control
[test(description = "PleFinish rewrites six 256-wide side slices in place as the CPU finish normed a slice at a time within 2e-3, the one-norm-over-every-slice form differing as control")]
def test_vkd_ple_finish(t0 : T?) {
    t0 |> run("ple_finish: the side rows == the CPU finish a slice at a time") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(vk_moe_init() && ensure_ple_finish_cls())) {
                t |> skip("no Vulkan device")
                return
            }
            let ple = 256
            let nsl = 6
            let eps = 1e-6
            let ascale = 1.0 / sqrt(2.0)
            var fx <- ar_fixture(ple * nsl, ple)
            var want, flat : array<float>
            want |> resize(ple * nsl)
            flat |> resize(ple * nsl)
            var sall = 0.0
            for (k in range(ple * nsl)) {
                sall += fx.a[k] * fx.a[k]
            }
            let finv = 1.0 / sqrt(sall / float(ple * nsl) + eps)
            for (r in range(nsl)) {
                var sa = 0.0
                for (k in range(ple)) {
                    sa += fx.a[r * ple + k] * fx.a[r * ple + k]
                }
                let ainv = 1.0 / sqrt(sa / float(ple) + eps)
                for (k in range(ple)) {
                    want[r * ple + k] = (fx.x[r * ple + k] + fx.w[k] * fx.a[r * ple + k] * ainv) * ascale
                    flat[r * ple + k] = (fx.x[r * ple + k] + fx.w[k] * fx.a[r * ple + k] * finv) * ascale
                }
            }
            t |> success(mismatch_exact(want, flat) > 0, "ple_finish: the slice norms differ from one norm over every slice (the control)")
            with_cell_planes() $(var cp : CellPlanes) {
                let pa = cp |> in_(fx.a)
                let pw = cp |> in_(fx.w)
                let py = cp |> io_(fx.x)
                var sc = cp |> cls_set(fixed_array(pa, pw, py), @@set_ple_finish_cls)
                var args = GkPleFinArgs(ple = uint(ple), eps = eps)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_ple_finish_cls(raw, h, sc, args, int64(nsl))
                }
                var got <- cp |> plane_run(py)
                check(t, "ple_finish", got, want, BAR_APPROX, Shape(row_width = ple))
                t |> success(moved_off(want, fx.x, 0, BAR_APPROX), "ple_finish: the finish moved element 0 off its input past the bar (the in-place compare's control)")
                delete got
            }
            delete want
            delete flat
            delete fx
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the classifier epilogue's rows form: `rows` logits rows through one dispatch of `rows` (the whole plane), or a
//! dispatch of one row `rows` times - the row-at-a-time form is the rows form at one row
def private cls_epi_rows_run(y : array<float>; supp : array<uint>; vocab, rows : int64; cap : float; a_row_at_a_time : bool) : array<float> {
    var yc : array<float>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let per = a_row_at_a_time ? 1l : rows   //! rows a dispatch
        var r0 = 0l
        while (r0 < rows) {
            with_cell_planes() $(var cp : CellPlanes) {
                let py = cp |> io_(copy_span(y, r0 * vocab, per * vocab))
                let ps = cp |> in_plain(supp)
                var s = cp |> cls_set(fixed_array(py, ps), @@set_cls_epi)
                var pc = GkClsEpiArgs(vocab = uint(vocab), cap = cap, nsupp = uint(length(supp)), rows = uint(per))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_cls_epi(raw, h, s, pc, (vocab * per + 255l) / 256l)
                }
                yc |> push_from(cp |> plane_run(py))
            }
            r0 += per
        }
    }
    return <- yc
}

[test(description = "The classifier epilogue over four 1000-wide logits rows in one dispatch equals the one-row dispatch bit for bit, every logit within 1e-4 of the CPU softcap and every suppressed id pinned on every row")]
def test_vkd_cls_epi_rows(t0 : T?) {
    t0 |> run("cls_epi over four logits rows == the one-row dispatch a row at a time, and the CPU softcap with the pins") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_cls_epi()) {
                t |> skip("no Vulkan device")
                return
            }
            let vocab = 1000l   //! off the 256-lane grid, so the last workgroup's guard is exercised on every row
            let rows = 4l
            let cap = 30.0
            var supp <- [3u, 777u, 999u]
            var y <- row_fill(int(vocab * rows), 37, 0, 0.7, 60.0, 211)   //! reaches past the cap on both sides
            var want : array<float>   // the CPU form: the cap in the exp form the kernel takes, then the pins
            want |> resize(vocab * rows)
            for (i in range64(vocab * rows)) {
                var v = softcap_exp(y[i], cap)
                let id = uint(i % vocab)
                for (s in supp) {
                    if (s == id) {
                        v = -1.0e30
                    }
                }
                want[i] = v
            }
            var four <- cls_epi_rows_run(y, supp, vocab, rows, cap, false)
            var one <- cls_epi_rows_run(y, supp, vocab, rows, cap, true)
            var bad = 0
            var over = 0
            var over_poison = 0
            var pinned = 0
            var maxdiff = 0.0
            var worst = 0l
            let bar = 1e-4
            for (i in range64(vocab * rows)) {
                if (four[i] != one[i]) {
                    bad++
                }
                if (want[i] <= -1.0e29) {
                    if (four[i] <= -1.0e29) {
                        pinned++
                    }
                } else {
                    let d = abs(four[i] - want[i])
                    if (d > maxdiff) {
                        maxdiff = d
                        worst = i
                    }
                    if (!(d <= bar)) {
                        over++
                    }
                    if (abs(four[i] - (want[i] + 0.01)) > bar) {
                        over_poison++
                    }
                }
            }
            t |> success(bad == 0, "the four-row dispatch is the one-row dispatch a row at a time, bit for bit ({bad} of {vocab * rows} diverge)")
            t |> success(over == 0, "every capped logit within {bar} of the CPU softcap ({over} over; max difference {maxdiff} at row {worst / vocab} id {worst % vocab})")
            t |> success(over_poison > 0, "the bar is live: an added 0.01 lands outside it ({over_poison} over)")
            t |> equal(pinned, int(rows) * length(supp), "every suppressed id pinned on every row")
            delete four
            delete one
            delete want
            delete y
            delete supp
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the device pick of every row of a [rows x vocab] plane: the first maximum's id a row, as the host reads it
def private cls_argmax_run(y : array<float>; vocab, rows : int64) : array<uint> {
    var ids : array<uint>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let nchunk = int64(CLS_ARGMAX_CHUNKS)
        with_cell_planes() $(var cp : CellPlanes) {
            let py = cp |> in_(y)
            let pm = cp |> out_(int(rows * nchunk))   //! the partials the second pass reads: an unwritten slot must be a sentinel, not a stale max
            let pi = cp |> out_(int(rows * nchunk))
            let pd = cp |> out_(int(rows))
            var sp = cp |> cls_set(fixed_array(py, pm, pi), @@set_cls_argmax_part)
            var sf = cp |> cls_set(fixed_array(pm, pi, pd), @@set_cls_argmax_fin)
            var pc = ArgmaxArgs(vocab = uint(vocab))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_cls_argmax_part(raw, h, sp, pc, rows * nchunk)
                enc_cls_argmax_fin(raw, h, sf, pc, rows)
            }
            ids <- cp |> plane_as( // nolint:PERF030,LINT019 - fresh; Vulkan cell runs once
                pd, type<uint>, int(rows))
        }
    }
    return <- ids
}

//! the host's reading of the same plane: the first maximum a row, the walk `parallel_argmax` runs - which splits a row this
//! wide across a job queue, and this model-free file opens none
def private first_max_rows(y : array<float>; vocab, rows : int64) : array<uint> {
    var ids : array<uint>
    ids |> resize(rows)
    for (r in range64(rows)) {
        var mi = 0l
        for (i in range64(1l, vocab)) {
            if (y[r * vocab + i] > y[r * vocab + mi]) {
                mi = i
            }
        }
        ids[r] = uint(mi)
    }
    return <- ids
}

[test(description = "The two-pass device argmax picks the host first maximum on every row at 262144 and 1000 vocab: ties on the lower id, an all-equal or all-NaN row at id 0, NaN and -inf lanes skipped")]
def test_vkd_cls_argmax(t0 : T?) {
    t0 |> run("cls_argmax: every row's pick is the first maximum's id through the two passes, at a 262144 and a 1000 vocab, ties, an all-equal row, a row with NaN and -inf lanes and an all-NaN row included") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_cls_argmax_part() || !ensure_cls_argmax_fin()) {
                t |> skip("no Vulkan device")
                return
            }
            let nan = unsafe(reinterpret<float>(0x7FC00000u))
            let ninf = unsafe(reinterpret<float>(0xFF800000u))
            for (vocab in fixed_array(262144l, 1000l)) {
                let rows = 6l
                var inscope y : array<float>
                y |> resize(vocab * rows)
                for (i in range64(vocab * rows)) {
                    y[i] = hash_unit(uint(i) * 7u + 3u) * 20.0
                }
                //! row 1's maximum sits twice: the lower id must win, as the host's first-maximum walk reads
                let hi = 50.0   //! past the plane's range (hash_unit spans [-2, 2), scaled by 20)
                y[vocab + 900l] = hi
                y[vocab + 37l] = hi
                y[2l * vocab + vocab - 1l] = hi   //! row 2's at the last id
                for (i in range64(vocab)) {   //! row 0 pinned whole (every id suppressed): the first id wins, as the host's walk reads
                    y[i] = -1.0e30
                }
                //! row 4: NaN lanes below and above the maximum and a -inf lane, the widest finite lane at 123 must win; row 5: every lane NaN
                y[4l * vocab + 5l] = nan
                y[4l * vocab + 123l] = hi
                y[4l * vocab + 700l] = nan
                y[4l * vocab + 701l] = ninf
                for (i in range64(vocab)) {
                    y[5l * vocab + i] = nan
                }
                var inscope got <- cls_argmax_run(y, vocab, rows)
                var inscope want <- first_max_rows(y, vocab, rows)
                let bad = mismatch_exact(got, want)
                to_log(LOG_INFO, "cls_argmax at vocab {vocab}: device picks {got}, the host's first maxima {want} ({bad} of {rows} rows off)\n")
                t |> success(bad == 0, "vocab {vocab}: every row's device pick is the host's first maximum ({bad} of {rows} rows off; row 1 {got[1]} of {want[1]}, row 2 {got[2]} of {want[2]}, row 4 {got[4]} of {want[4]}, row 5 {got[5]} of {want[5]})")
                t |> equal(int64(want[1]), 37l, "vocab {vocab}: the tie lands on the lower id")
                t |> equal(int64(got[0]), 0l, "vocab {vocab}: the all-equal row lands id 0")
                t |> equal(int64(got[4]), 123l, "vocab {vocab}: the row with NaN and -inf lanes lands its widest finite lane")
                t |> equal(int64(got[5]), 0l, "vocab {vocab}: the all-NaN row lands id 0, never the empty-slice sentinel 0xFFFFFFFF ({got[5]})")
                want[3] = want[3] == 0u ? 1u : 0u   //! the poison: a wrong id on one row must red the compare
                t |> equal(mismatch_exact(got, want), 1, "vocab {vocab}: the pick compare reds one poisoned row")
                delete got
                delete want
                delete y
            }
        } else {
            t |> skip("no vulkan module")
        }
    }
}

//! the device selection of every row of a [rows x vocab] plane under the sampler words `sel`, each row's landing sorted by id
def private cls_select_run(y : array<float>; sel : array<uint>; vocab, rows : int64; tag : string) : array<SelRow> {
    var out : array<SelRow>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let cap = SEL_CAP
        let hdrw = int64(CLS_SEL_HDR)
        let recw = int64(CLS_SELECT_RECENT)
        with_cell_planes() $(var cp : CellPlanes) {
            let py = cp |> in_(y)
            let ps = cp |> in_plain(sel)
            let ph = cp |> out_words(hdrw * rows * 4l, 0xFFFFFFFFu)
            let pi = cp |> out_words(cap * rows * 4l, 0xFFFFFFFFu)
            let pv = cp |> out_(int(cap * rows))
            let pr = cp |> out_(int(recw * rows))
            var st = cp |> cls_set(fixed_array(py, ps, ph, pi, pv, pr), @@set_cls_select)
            var pc = GkClsSelArgs(vocab = uint(vocab))
            cp |> cell_record_timed(tag, "cls_select: {rows} rows x {vocab}") $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_cls_select(raw, h, st, pc, rows)
            }
            var inscope hdr <- cp |> plane_as(ph, type<uint>, int(hdrw * rows))
            var inscope ids <- cp |> plane_as(pi, type<uint>, int(cap * rows))
            var inscope vals <- cp |> plane_as(pv, type<float>, int(cap * rows))
            var inscope rec <- cp |> plane_as(pr, type<float>, int(recw * rows))
            out <- sel_unpack( // nolint:PERF030,LINT019 - fresh; Vulkan cell runs once
                hdr, ids, vals, rec, sel, rows)
        }
    }
    return <- out
}

[test(description = "cls_select lands per row the ids at or above the 1024th largest logit with their logits, max and denominator as select_rows_oracle does at 262144 and 1000 vocab, ties, overflow, NaN rows and the recent window included")]
def test_vkd_cls_select(t0 : T?) {
    t0 |> run("cls_select: every row lands the ids at or above its 1024th largest logit with their logits, its max and its denominator at its temperature, at a 262144 and a 1000 vocab - ties at the K-th kept, a row whose ties overflow the landing flagged, NaN and -inf lanes, an all-equal and an all-NaN row, the recent window's logits beside") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_cls_select()) {
                t |> skip("no Vulkan device")
                return
            }
            for (vocab in fixed_array(262144l, 1000l)) {   //! the shared six-row fixture and the shared gate: the Metal cell's reading
                var inscope f <- sel_fixture(vocab)
                var inscope got <- cls_select_run(f.y, f.words, vocab, f.rows, "cls_select vocab {vocab}")
                var inscope want <- select_rows_oracle(f.y, f.temps, f.recent, vocab, f.rows, int64(CLS_SELECT_K), SEL_CAP)
                sel_gate_compare(t, "cls_select vocab {vocab}", got, want, vocab)
            }
            // the served shape's time: three plain rows (a depth-2 verify) at Qwen3.6-35B's vocabulary, no row overflowing
            let served_vocab = 248320l
            var inscope yp : array<float>
            yp |> resize(served_vocab * 3l)
            for (i in range64(served_vocab * 3l)) {
                yp[i] = hash_unit(uint(i) * 13u + 1u) * 20.0 + hash_unit(uint(i) * 3u + 7u) * 0.01
            }
            var inscope tp <- [0.7, 0.7, 0.7]
            var inscope rp <- [[1l], [2l], [3l]]
            var inscope wp <- sel_words(tp, rp)
            var inscope gp <- cls_select_run(yp, wp, served_vocab, 3l, "cls_select served shape")
            var inscope wantp <- select_rows_oracle(yp, tp, rp, served_vocab, 3l, int64(CLS_SELECT_K), SEL_CAP)
            t |> equal(mismatch_exact(gp[1].ids, wantp[1].ids), 0, "the served shape's middle row lands the host's survivors ({length(gp[1].ids)}; first mismatch at {first_mismatch(gp[1].ids, wantp[1].ids)})")
        } else {
            t |> skip("no vulkan module")
        }
    }
}

[test(description = "cls_ar with a row base equals the vk_add_rms seam bit for bit on the rows from row0, the row below keeping its residual and the normed sentinel")]
def test_vkd_cls_ar_row0(t0 : T?) {
    t0 |> run("cls_ar with a row base lands on the rows from row0 and leaves the rows below untouched") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_cls_ar()) {
                t |> skip("no Vulkan device, or the cls_ar pipeline failed to build")
                return
            }
            let dim = 1024
            let rows = 3
            let row0 = 1
            let total = dim * rows
            let eps = 1e-5
            var fx <- ar_fixture(total, dim)
            var x <- fx.x
            var a <- fx.a
            var w <- fx.w
            // the reference: the seam row by row from row0; rows below keep x and a sentinel y
            var x2 := x
            var y2 : array<float>
            y2 |> resize(total)
            for (i in range(total)) {
                y2[i] = -999.25
            }
            for (r in range(row0, rows)) {
                var inscope xr, ar, yr : array<float>
                xr |> resize(dim)
                ar |> resize(dim)
                yr |> resize(dim)
                for (i in range(dim)) {
                    xr[i] = x[r * dim + i]
                    ar[i] = a[r * dim + i]
                }
                vk_add_rms(xr, ar, w, yr, int64(dim), eps, 1.0, true)
                for (i in range(dim)) {
                    x2[r * dim + i] = xr[i]
                    y2[r * dim + i] = yr[i]
                }
                delete xr
                delete ar
                delete yr
            }
            var r <- cls_ar_run(x, a, w, GkAddRmsArgs(dim = uint(dim), add_on = 1u, eps = eps, ascale = 1.0, row0 = uint(row0)), rows - row0)
            let bad_y = mismatch_exact(r.y, y2)
            let bad_x = mismatch_exact(r.x, x2)
            t |> success(bad_y == 0, "normed rows from row0 bit-exact, the row below still the sentinel ({bad_y} of {total} diverge)")
            t |> success(bad_x == 0, "residual rows from row0 bit-exact, the row below untouched ({bad_x} of {total} diverge)")
            delete x
            delete a
            delete w
            delete x2
            delete y2
            delete r
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! `body` under a shared-memory cap of at most `cap` bytes: every class pipeline rebuilds under it, and under the device's
//! own again on the way out; the cells wait their fences, so the device is idle at both rebuilds
def private with_wg_cap(cap : uint; body : block<() : void>) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let own = g_gpu.max_wg_bytes
        let keep = g_vkd_spv_keep
        g_gpu.max_wg_bytes = min(own, cap)
        g_vkd_spv_keep = true
        vkd_pipes_rebuild()
        invoke(body)
        g_gpu.max_wg_bytes = own
        g_vkd_spv_keep = keep
        vkd_pipes_rebuild()
    }
}

[test(description = "Under a 32768 B shared-memory cap the cls_ar pipe slot builds from its small-slab twin, whose rows at the twin's widest row (8064) match the CPU residual step within the approx bar and, where the device builds the 8192-float stamp, equal that stamp's bit for bit")]
def test_vkd_ar_small_slab_twin(t0 : T?) {
    t0 |> run("the small-slab twin serves the residual step under the cap, at the widest row it stages") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_cls_ar()) {
                t |> skip("no Vulkan device, or the cls_ar pipeline failed to build")
                return
            }
            let dim = int(RDEC_AR_SMALL_DIM)
            let rows = 2
            let total = dim * rows
            let eps = 1e-5
            let ascale = 1.44
            var fx <- ar_fixture(total, dim)
            var x <- fx.x
            var a <- fx.a
            var w <- fx.w
            let args = GkAddRmsArgs(dim = uint(dim), add_on = 1u, eps = eps, ascale = ascale)
            let builds_wide = g_gpu.max_wg_bytes >= ROW_SLAB_WG_BYTES
            var wide <- cls_ar_run(x, a, w, args, rows)   // the 8192-float stamp where the device builds it, the twin again where it does not
            var twin : tuple<y : array<float>; x : array<float>>
            var twin_built = false
            with_wg_cap(ROW_SLAB_SMALL_WG_BYTES) {
                g_vkd_spv_kept |> erase("cls_ar_spv")
                g_vkd_spv_kept |> erase("cls_ar_s_spv")
                verify(ensure_cls_ar(), "the cls_ar slot must build under the cap")
                delete twin
                twin <- cls_ar_run(x, a, w, args, rows)
                twin_built = key_exists(g_vkd_spv_kept, "cls_ar_s_spv") && !key_exists(g_vkd_spv_kept, "cls_ar_spv")
            }
            t |> success(twin_built, "under the cap the slot built the twin's words (cls_ar_s_spv) and not the class's own")
            var x_cpu, y_cpu : array<float>
            x_cpu |> resize(total)
            y_cpu |> resize(total)
            for (i in range(total)) {
                x_cpu[i] = (x[i] + a[i]) * ascale
            }
            for (r in range(rows)) {
                var inscope xr, yr : array<float>
                xr |> resize(dim)
                yr |> resize(dim)
                for (i in range(dim)) {
                    xr[i] = x_cpu[r * dim + i]
                }
                rmsnorm(yr, xr, w, int64(dim), eps)
                for (i in range(dim)) {
                    y_cpu[r * dim + i] = yr[i]
                }
            }
            t |> success(mismatch_approx(twin.y, y_cpu) == 0 && mismatch_approx(twin.x, x_cpu) == 0,
                "the twin's normed rows and residual rows match the CPU step ({mismatch_approx(twin.y, y_cpu)} / {mismatch_approx(twin.x, x_cpu)} of {total} off)")
            y_cpu[total - 1] += 0.5
            t |> success(mismatch_approx(twin.y, y_cpu) == 1, "control: the bar reds the poisoned last column of the last row, the slab's far end")
            if (builds_wide) {
                t |> success(mismatch_exact(twin.y, wide.y) == 0 && mismatch_exact(twin.x, wide.x) == 0,
                    "the twin's rows are the 8192-float stamp's bit for bit ({mismatch_exact(twin.y, wide.y)} / {mismatch_exact(twin.x, wide.x)} of {total} diverge)")
            } else {
                to_log(LOG_INFO, "test_vkd_ar_small_slab_twin: the device's cap ({int(g_gpu.max_wg_bytes)} B) builds no 8192-float stamp - the bit-for-bit leg needs a device that does\n")
            }
            delete x
            delete a
            delete w
            delete wide
            delete twin
            delete x_cpu
            delete y_cpu
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "actf16 dispatched at an element base writes bit for bit the halves the same row dispatched from zero writes, and the halves below the base keep their sentinel")]
def test_vkd_actf16_base(t0 : T?) {
    t0 |> run("actf16 with an element base == the same row dispatched from zero; the halves below the base keep their sentinel") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_actf16_cls()) {
                t |> skip("no Vulkan device, or the actf16 pipeline failed to build")
                return
            }
            let nelem = 2048
            let total = nelem * 2
            var gh <- row_fill(total, 29, 0, 0.06, 1.9, 61)
            var uh <- row_fill(total, 43, 0, 0.05, 2.1, 83)
            // arm 0: the second row's data at the front, base 0; arm 1: the plane as is, base nelem
            var g0, u0 : array<float>
            g0 |> resize(total)
            u0 |> resize(total)
            for (i in range(nelem)) {
                g0[i] = gh[nelem + i]
                u0[i] = uh[nelem + i]
            }
            var h0 <- actf16_halves(g0, u0, nelem, 0)
            var h1 <- actf16_halves(gh, uh, nelem, nelem)
            var bad_row = 0
            var bad_sent = 0
            for (i in range(nelem / 2)) {
                if (h1[nelem / 2 + i] != h0[i]) {
                    bad_row++
                }
                if (h1[i] != 0xFC00FC00u) {
                    bad_sent++
                }
            }
            t |> success(bad_row == 0, "the based row equals the same row dispatched from zero ({bad_row} of {nelem / 2} words diverge)")
            t |> success(bad_sent == 0, "the halves below the base keep the sentinel ({bad_sent} of {nelem / 2} words written)")
            delete gh
            delete uh
            delete g0
            delete u0
            delete h0
            delete h1
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The tanh GELU act on gate values out to 300 matches the CPU form within 2e-3 with every half finite, and every Tanh in the actf16 SPIR-V reads an FClamp result")]
def test_vkd_act_gelu_past_clamp(t0 : T?) {
    t0 |> run("the tanh GELU act on gate values past the tanh clamp (|v| to 300) == the CPU oracle, every half finite") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_actf16_cls()) {
                t |> skip("no Vulkan device, or the actf16 pipeline failed to build")
                return
            }
            let nelem = 1024
            let big <- [12.0, -12.0, 20.0, -20.0, 60.0, -60.0, 300.0, -300.0]
            var gh <- row_fill(nelem, 29, 0, 0.06, 1.9, 61)
            for (i in range(nelem / 8)) {
                gh[i * 8] = big[i % 8]
            }
            var uh <- row_fill(nelem, 43, 0, 0.05, 2.1, 83)
            let past = length([for (v in gh); v; where abs(v) > 10.0])
            t |> success(past == nelem / 8, "the fixture puts {nelem / 8} gate values past the clamp's reach")
            var h_cls <- actf16_halves(gh, uh, nelem, 0)
            var got <- [for (i in range(nelem)); half_at(h_cls, i)]
            var want <- [for (i in range(nelem)); act_mul_ref(gh[i], uh[i], true)]
            t |> success(all_finite(got), "every half the act landed is finite")
            check_rows(t, "actf16 gelu past the clamp", got, want, BAR_APPROX, FLAT_ROWS)
            g_vkd_spv_keep = true
            vkd_pipes_rebuild()
            let built = ensure_actf16_cls()
            g_vkd_spv_keep = false
            t |> success(built, "the actf16 stamp rebuilds through the keeping seat")
            let tanh = kept_tanh_reads("actf16_cls_spv")
            t |> success(tanh.x > 0 && tanh.x == tanh.y, "every tanh in the actf16 stamp reads a clamp's result ({tanh.y} of {tanh.x}): a device tanh built from exp answers NaN past +-15")
            g_vkd_spv_kept |> clear()
            delete gh
            delete uh
            delete h_cls
            delete got
            delete want
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the f16 act over the per-layer-embedding side rows (the projection's f16 feed): gelu(gate) x layer 1's slice of four
//! position-major side rows of three layers (`ubase` / `ustride` / `ulen`) against the CPU form, each half within the act's
//! approx bar; then the same base with no stride, the contiguous row from `ubase` against its own CPU form (`gk_up_at`'s
//! stride-0 arm: a form that drops the base reads the row from zero and misses), which misses the strided form - the control
[test(description = "actf16 over strided side rows (ubase, ustride, ulen) matches gelu of the gate times the layer side slice within 2e-3, and with no stride reads the contiguous row from ubase, which misses the strided form")]
def test_vkd_actf16_strided(t0 : T?) {
    t0 |> run("actf16 over the strided side rows == gelu(gate) x the layer's side slice") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_actf16_cls()) {
                t |> skip("no Vulkan device, or the actf16 pipeline failed to build")
                return
            }
            let nelem = 1024
            let ple = 256
            let all = 3 * ple
            var gh <- row_fill(nelem, 29, 0, 0.21, 6.0, 61)
            var side <- row_fill(4 * all, 13, 0, 0.19, 3.0, 53)
            let want <- [for (i in range(nelem)); act_mul_ref(gh[i], side[(i / ple) * all + ple + i % ple], ACT_GELU)]
            var got <- actf16_halves(gh, side, nelem, 0, ple, all, ple)
            var flat <- actf16_halves(gh, side, nelem, 0, ple, 0, 0)   //! the side read as one contiguous row from ubase
            let want_flat <- [for (i in range(nelem)); act_mul_ref(gh[i], side[ple + i], ACT_GELU)]
            var bad = 0
            var flat_bad = 0
            var flat_off = 0
            for (i in range(nelem)) {
                let v = unpackHalf2x16(got[i / 2])[i % 2]
                let fv = unpackHalf2x16(flat[i / 2])[i % 2]
                bad += abs(v - want[i]) > 2e-3 * max(abs(want[i]), 1.0) ? 1 : 0
                flat_bad += abs(fv - want_flat[i]) > 2e-3 * max(abs(want_flat[i]), 1.0) ? 1 : 0
                flat_off += abs(fv - want[i]) > 2e-3 * max(abs(want[i]), 1.0) ? 1 : 0
            }
            t |> equal(bad, 0, "every half within the bar of the CPU form over the layer's slice")
            t |> equal(flat_bad, 0, "with no stride every half reads the contiguous row from ubase")
            t |> success(flat_off > 0, "the control: the contiguous read misses the strided form ({flat_off} of {nelem})")
            delete gh
            delete side
            delete got
            delete flat
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! one actf16 dispatch of `nelem` elements from element `elem0` of `g` and `u`: the whole half plane back, every half it was
//! not written left at -inf
def private actf16_halves(g, u : array<float>; nelem, elem0 : int; ubase : int = 0; ustride : int = 0; ulen : int = 0) : array<uint> {
    var halves : array<uint>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        with_cell_planes() $(var cp : CellPlanes) {
            let pg = cp |> in_(g)
            let pu = cp |> in_(u)
            let ph = cp |> out_words(long_length(g) * 2l, 0xFC00FC00u)
            var sc = cp |> cls_set(fixed_array(pg, pu, ph), @@set_actf16_cls)
            var pc = ActArgs(nelem = uint(nelem), act = ACT_GELU, nblk = 0u, elem0 = uint(elem0), ubase = uint(ubase), ustride = uint(ustride), ulen = uint(ulen))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_actf16_cls(raw, h, sc, pc, int64((nelem / 4 + 255) / 256))
            }
            halves <- cp |> plane_as( // nolint:PERF030,LINT019 - fresh; Vulkan cell runs once
                ph, type<uint>, length(g) / 2)
        }
    }
    return <- halves
}

// ===== the kq GEMV family: class kernels vs the CPU oracle, per format =====
// Synthetic planes — any bit pattern is valid K-quant data, EXCEPT the scale words, which are
// composed from finite halves so a NaN can't poison the compare.

// ===== CPU oracles =====
// The reference side of every arm: plain sequential math (the Metal kernel-unit pattern), or the
// class's own per-block methods driven lane-free. Device subgroup/tile folds reassociate float
// sums, so float compares take the relative bar; integer packs and max folds are order-free and
// stay exact, except quants downstream of exp/tanh (GPU transcendentals differ by ulps — those
// compare as signed bytes within +-1).

// the dot-product cells' bar - 1e-3 of the larger of 1 and the reference - over n outputs from base
def private rel_mismatches(got, want : array<float>; base, n : int) : int {
    var bad = 0
    for (i in range(n)) {
        if (!(abs(got[base + i] - want[base + i]) <= 1e-3 * max(1.0, abs(want[base + i])))) {
            bad++
        }
    }
    return bad
}

// the beta/alpha planes' written positions alone: the words between the two planes stay untouched
def private ba_plane_mismatches(got, want : array<float>; npos, ne, nvh, ob_b, ob_g, ostride : int) : int {
    var bad = 0
    for (p in range(npos)) {
        for (e in range(ne)) {
            let at = (e < nvh ? ob_b : ob_g) + p * ostride + e % nvh
            if (!(abs(got[at] - want[at]) <= 1e-3 * max(1.0, abs(want[at])))) {
                bad++
            }
        }
    }
    return bad
}


//! the first word of `got` with a byte outside +-tol of `want`'s, -1 when none
def private first_qbytes_off(got, want : array<uint>; tol : int) : int {
    for (i in range(min(length(got), length(want)))) {
        return i if (qword_off(got[i], want[i], tol) > 0)
    }
    return -1
}

//! the quant words `got` within one step of `want`, byte for byte and of one length, and the control: `want`'s first byte three steps
//! off must red the same compare
def private check_qbytes(t : T?; tag : string; got, want : array<uint>) {
    let bad = mismatch_qbytes(got, want, 1)
    let verdict = "the quant bytes within one step ({bad} off, the first in word {first_qbytes_off(got, want, 1)}, {length(got)} words against {length(want)})"
    to_log(LOG_INFO, "{tag}: {verdict}\n")
    t |> success(bad == 0 && length(got) == length(want), "{tag}: {verdict}")
    var poisoned := want
    poisoned[0] = (poisoned[0] & ~0xFFu) | ((poisoned[0] + 3u) & 0xFFu)
    t |> success(mismatch_qbytes(got, poisoned, 1) > 0, "{tag}: the bar reds a quant byte three steps off")
    delete poisoned
}

//! the nineteen kq formats with a decode GEMV leaf and a batch tile, the order the family cells walk
let private KQ_LEAF_FMTS = fixed_array(int(KqFmt.k4), int(KqFmt.q40), int(KqFmt.k5), int(KqFmt.k6), int(KqFmt.iq4xs), int(KqFmt.k3), int(KqFmt.iq3s), int(KqFmt.iq3xxs), int(KqFmt.iq4nl), int(KqFmt.k2), int(KqFmt.iq2s), int(KqFmt.iq2xs), int(KqFmt.iq2xxs), int(KqFmt.iq3s4), int(KqFmt.nv4), int(KqFmt.tq2), int(KqFmt.tq1),
    int(KqFmt.iq1s), int(KqFmt.iq1m))

//! the family's class rails engage on the device: every leaf's pipeline builds, else the cell skips
def private kq_leaf_rails_engage(ensure : block<(fmt : int) : bool>) : bool {
    for (f in KQ_LEAF_FMTS) {
        if (!invoke(ensure, f)) return false
    }
    return true
}

let private GEMV_PLANES = fixed_array(0, 1, 2, 3, 4, 5)   //! a GEMV cell's plane ids in the classes' binding order

//! the fixture on a cell's planes in the GEMV classes' binding order - [w, ws, regions, xq, xs, y] at hazard bits 1 .. 32 - the `rows` outputs under the sentinel
def private gemv_cell_planes(var cp; f : GemvFix; rows : int) {
    cp |> in_plain(f.wqh, 1u)
    cp |> in_plain(f.wsh, 2u)
    cp |> in_plain(f.regs, 4u)
    cp |> in_plain(f.xqh, 8u)
    cp |> in_plain(f.xsh, 16u)
    cp |> out_(rows, 0, 0, 32u)
}

//! a fused gate + up cell's region records over its two stacks: `nreg` slots of `d` rows `units` units wide, the gate stack's
//! regions in `g`, the up stack's - past every gate row - in `u`
def private gu_regions(nreg, d, units : int) : tuple<g : array<uint>; u : array<uint>> {
    var g <- [for (i in range(nreg * 2)); i % 2 == 0 ? uint((i / 2) * d * units) : 0u]
    var u <- [for (i in range(nreg * 2)); i % 2 == 0 ? uint((nreg + i / 2) * d * units) : 0u]
    return <- (g <- g, u <- u)
}

//! a fused gate + up cell's hidden rows - the quants `oq` and the scales `os`, `nblk` Q8_0 blocks - against the activated
//! reference `act`: every scale, every dequantized value within a quant step, and the poisoned oracle element of every block
//! missing (`q8_blocks_off`'s control)
def private gu_blocks_hold(t : T?; tag : string; oq : array<int8>; os, act : array<float>; nblk : int) {
    let off = q8_blocks_off(oq, os, act, nblk)
    t |> success(off.scales == 0, "{tag}: the block scales match ({off.scales} of {nblk} off)")
    let verdict = "the dequantized hidden rows sit within a quant step ({off.values} of {nblk * 32} off; the largest {off.worst} steps at element {off.worst_at})"
    to_log(LOG_INFO, "{tag}: {verdict}\n")
    t |> success(off.values == 0, "{tag}: {verdict}")
    t |> success(off.poison_inside == 0, "{tag}: the bar reds a poisoned oracle element in every block ({off.poison_inside} passed)")
}

//! a per-32 format's decode GEMV - one lane a block over Q8_0 activations, `d` rows in each of two regions - at each width
//! in `ns`, against the scalar dot's float order (`row_oracle` a row) with its poisoned element; the weight quants `wq_words`
//! a block hashed at `i + wq_seed`, `scales` the format's scale plane over a block count; each also folds the two regions
//! under their weights inside its summed twin
def private per32_gemv_cell(t : T?; fmt : KqFmt; ns : array<int>; wq_words : int; wq_seed, xq_mul, xq_add : uint; row_oracle;
                            scales : block<(totblk : int) : array<uint>>) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        for (n in ns) {
            let nb = n / 32
            let d = 3
            let nreg = 2
            let rows = nreg * d
            var inscope wsh <- invoke(scales, rows * nb)
            var f <- gemv_fix(nreg, d, nb, wq_words, wq_seed, wsh, nb, 8, xq_mul, xq_add, 0.25, 0.125, 5)
            var inscope y_ref : array<float>
            y_ref |> resize(rows)
            for (r in range(nreg)) {
                for (row in range(d)) {
                    y_ref[r * d + row] = invoke(row_oracle, f.wqh, f.wsh, f.xqh, f.xsh, r * d * nb + row * nb, nb)
                }
            }
            with_cell_planes() $(var cp : CellPlanes) {
                gemv_cell_planes(cp, f, rows)
                var s_cls = gemv_cls_set(int(fmt), gather_planes(cp.dev, GEMV_PLANES), gather_planes(cp.bytes, GEMV_PLANES), gather_planes(cp.hazard_bit, GEMV_PLANES))
                var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u)
                cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                    gemv_enc(int(fmt), raw2, h2, s_cls, pc, int64(rows))
                }
                var inscope y_cls <- plane_run(cp, 5)
                check_rows(t, "{fmt} GEMV at n {n} against the scalar dot", y_cls, y_ref, BAR_APPROX_CTRL, FLAT_ROWS)
                var inscope y_poison := y_cls   // the bar's control
                y_poison[0] += 1.0 + 2.0 * logits_maxabs(y_ref)
                t |> success(mismatch_approx(y_poison, y_ref) > 0, "the {fmt} GEMV bar reds a poisoned element")
                delete y_poison
                delete y_cls
            }
            delete y_ref
            delete f
            per32_sum_rows_cell(t, fmt, n, wq_words, wq_seed, xq_mul, xq_add, row_oracle, scales)
        }
    }
}

let private SUM_SLOTS = 2   //! the summed cell's slots a token row: a row's k picks

//! the routed down GEMV summed under the routing weights (`Blk32GemvT.sum_shell`) over 1, 2 and 4 token rows of SUM_SLOTS slots
//! each, every slot its own weights and activation row: each row's output the k-row oracle - its slots' scalar dots under their
//! weights - with a poisoned row as the bar's control, and every row of a wider dispatch bit for bit the same row of a narrower
//! one over the same planes, so the N-row command's rows fold as the one-row command's row does
def private per32_sum_rows_cell(t : T?; fmt : KqFmt; n, wq_words : int; wq_seed, xq_mul, xq_add : uint; row_oracle;
                                scales : block<(totblk : int) : array<uint>>) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return if (!gemv_shell_ensure(int(fmt), GEMV_SHELL_SUM))
        let nb = n / 32
        let d = 3
        let widths = fixed_array(1, 2, 4)
        let nreg = 4 * SUM_SLOTS
        var inscope wsh <- invoke(scales, nreg * d * nb)
        var f <- gemv_fix(nreg, d, nb, wq_words, wq_seed + 5u, wsh, nreg * nb, 8, xq_mul, xq_add + 3u, 0.25, 0.125, 5)
        for (r in range(nreg)) {
            f.regs[r * 2 + 1] = uint(r * nb)
        }
        var inscope wgt <- [for (r in range(nreg)); 0.625 - 0.25 * float(r)]
        var inscope dots : array<float>
        dots |> reserve(nreg * d)
        for (r in range(nreg)) {   //! the oracle reads its activation row from block 0: each slot's row cut out of the plane
            var inscope xq <- [for (w in range(nb * 8)); f.xqh[r * nb * 8 + w]]
            var inscope xs <- [for (b in range(nb)); f.xsh[r * nb + b]]
            for (row in range(d)) {
                dots |> push(invoke(row_oracle, f.wqh, f.wsh, xq, xs, r * d * nb + row * nb, nb))
            }
        }
        var inscope ys_ref : array<float>
        ys_ref |> resize(4 * d)
        for (p in range(4)) {
            for (row in range(d)) {
                for (j in range(SUM_SLOTS)) {
                    let r = p * SUM_SLOTS + j
                    ys_ref[p * d + row] += wgt[r] * dots[r * d + row]
                }
            }
        }
        with_cell_planes() $(var cp : CellPlanes) {
            gemv_cell_planes(cp, f, nreg * d)
            let psw = cp |> in_(wgt)
            var outs : array<array<float>>
            for (w in widths) {
                let pys = cp |> out_(w * d, 0, 0, 64u)
                var s_sum = cp |> cls_set(fixed_array(0, 1, 2, 3, 4, pys, psw), @@set_q51_gemv_sum_cls)
                var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(w * SUM_SLOTS), ybase = 0u, ncols = uint(w))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    gemv_shell_enc(int(fmt), GEMV_SHELL_SUM, raw, h, s_sum, pc, gemv_wgs(int64(w * d), 0u))
                }
                var o <- plane_run(cp, pys)
                outs |> emplace(o)
            }
            for (wi in range(3)) {
                let w = widths[wi]
                var inscope want <- [for (i in range(w * d)); ys_ref[i]]
                check(t, "{fmt} GEMV summed over {w} token row(s) at n {n}: every row its k slots' dots under their weights", outs[wi], want,
                    Bar(rel = APPROX_REL, poison = 2.0, poison_of_max = true, poison_abs = 1.0), Shape(row_width = d))
                if (wi > 0) {
                    let pw = widths[wi - 1]
                    var inscope head <- [for (i in range(pw * d)); outs[wi][i]]
                    check_exact(t, "{fmt} GEMV summed: the {w}-row dispatch's first {pw} row(s) bit for bit the {pw}-row dispatch's", head, outs[wi - 1])
                }
            }
            delete outs
        }
        delete f
    }
}

[test(description = "The decode GEMV of all nineteen kq leaf formats matches the class CPU oracle within 2e-3 at 1, 2 and 20 superblocks a row and at every lane split, and the oracle matches the float dequant witness where one exists")]
def test_vkd_kq_gemv_family(t0 : T?) {
    t0 |> run("kq GEMV class family == the CPU oracle (all 19 formats)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!kq_leaf_rails_engage() <| $(fmt : int) => gemv_cls_ensure(fmt)) {
                t |> skip("no Vulkan device, or a kq GEMV class pipeline failed to build")
                return
            }
            for (nsb in fixed_array(1, 2, 20)) {   //! superblocks a row: 256 wide (the E-series projection's row), 512 wide, the guarded tail alone; 5120 wide, four unrolled steps and a tail at every lane split
            let d = 3        // rows per region
            let nreg = 2
            let rows = nreg * d
            for (fmt in KQ_LEAF_FMTS) {
                let ws_words_n = kq_ws_words(fmt, rows * nsb)
                var inscope wsh <- kq_ws_plane(fmt, ws_words_n, 1u, uint(fmt) * 13u, d * nsb)   //! a region a plane: its own site scale
                var f <- kq_gemv_fix(fmt, nreg, d, nsb, uint(fmt) * 77777u, wsh, nsb, 64, 31u, 5u, 0.5, 0.25, 7)
                var inscope y_ref <- kq_gemv_oracle(fmt, f.wqh, f.wsh, f.xqh, f.xsh, f.regs, nsb * 256, d, nreg)
                with_cell_planes() $(var cp : CellPlanes) {
                    gemv_cell_planes(cp, f, rows)
                    var s_cls = gemv_cls_set(fmt, gather_planes(cp.dev, GEMV_PLANES), gather_planes(cp.bytes, GEMV_PLANES), gather_planes(cp.hazard_bit, GEMV_PLANES))
                    //! the three lane splits of a subgroup: one row, two rows, four rows (the 16-block row keeps every lane busy at eight)
                    for (lanes_per_row in fixed_array(0u, 16u, 8u)) {
                        let wgs = gemv_wgs(int64(rows), lanes_per_row)
                        plane_refill(cp, 5)   //! a lane split that stores no row leaves the sentinel, not the last split's rows
                        var pc = GemvArgs(n = uint(nsb * 256), d = uint(d), nreg = uint(nreg), ybase = 0u, lanes_per_row = lanes_per_row)
                        cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                            gemv_cls_enc(fmt, raw2, h2, s_cls, pc, wgs)
                        }
                        var inscope y_cls <- plane_run(cp, 5)
                        let bad = mismatch_approx(y_cls, y_ref)
                        let lanes = lanes_per_row == 0u ? g_gpu.subgroup_size : int64(lanes_per_row)
                        t |> success(bad == 0, "fmt {fmt} at {lanes} lanes per row: class kernel matches the CPU oracle ({bad} of {rows} rows off)")
                        var inscope y_poison := y_cls   // the bar's control
                        y_poison[0] += 1.0 + 2.0 * logits_maxabs(y_ref)
                        t |> success(mismatch_approx(y_poison, y_ref) > 0, "fmt {fmt} at {lanes} lanes per row: the GEMV bar reds a poisoned element")
                        delete y_poison
                        delete y_cls
                    }
                }
                if (kq_has_float_oracle(fmt)) {
                    var inscope y_flt <- kq_gemv_float_oracle(fmt, f.wqh, f.wsh, f.xqh, f.xsh, f.regs, nsb * 256, d, nreg)
                    let badf = mismatch_approx(y_ref, y_flt)
                    t |> success(badf == 0, "fmt {fmt}: the class bit-math matches the float dequant oracle ({badf} of {rows} rows off)")
                    delete y_flt
                }
                delete y_ref
                delete f
            }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the int sums of each 16 activation quants of `xq` - the Q8_K form's block sums the row-major kernels' min term reads
def private q8k_block_sums(xq : array<uint>; n : int) : array<int> => <- [for (b in range(n / 16)); q8k_sum16(xq, b)]

def private q8k_sum16(xq : array<uint>; b : int) : int {
    var acc = 0
    for (i in range(16)) {
        acc += byte_s8(xq, b * 16 + i)
    }
    return acc
}

[test(description = "Off the same device plane bytes of each ternary and 1-bit grid member - seven-superblock rows, so every odd row starts on a two-byte scale row's high half, tq1's 52-byte and the 1-bit members' 48-byte quant rows on no 16-byte boundary - the device decode GEMV and the one-copy rail's CPU row-major kernel (`rm_gemv_gen`) each match the class CPU oracle within 2e-3 on every one of 24 rows and each other within the same bar, a poisoned expected element reddening each bar")]
def test_vkd_lowbit_rm_agrees(t0 : T?) {
    for (tf in [KqFmt.tq2, KqFmt.tq1, KqFmt.iq1s, KqFmt.iq1m]) {
        t0 |> run("{tf}: the row-major CPU kernel == the device decode GEMV off one plane") <| @(t : T?) {
            static_if (typeinfo builtin_module_exists(vulkan)) {
                let fmt = int(tf)
                if (!gemv_cls_ensure(fmt)) {
                    t |> skip("no Vulkan device")
                    return
                }
                let nsb = 7
                let d = 24
                let n = nsb * 256
                var inscope wsh <- kq_ws_plane(fmt, kq_ws_words(fmt, d * nsb), 1u, 29u)
                var f <- kq_gemv_fix(fmt, 1, d, nsb, 4242u, wsh, nsb, 64, 31u, 5u, 0.5, 0.25, 7)
                var inscope y_dev : array<float>
                with_cell_planes() $(var cp : CellPlanes) {
                    gemv_cell_planes(cp, f, d)
                    var s_cls = gemv_cls_set(fmt, gather_planes(cp.dev, GEMV_PLANES), gather_planes(cp.bytes, GEMV_PLANES), gather_planes(cp.hazard_bit, GEMV_PLANES))
                    var pc = GemvArgs(n = uint(n), d = uint(d), nreg = 1u, ybase = 0u)
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        gemv_enc(fmt, raw, h, s_cls, pc, int64(d))
                    }
                    delete y_dev
                    y_dev <- plane_run(cp, 5)
                }
                var inscope xbs <- q8k_block_sums(f.xqh, n)
                var inscope y_rm <- nan_plane(d)
                unsafe {
                    kq_fmt_stamp(tf) $(F) {
                        rm_gemv_gen(addr(y_rm[0]), addr<uint8 const?>(f.wqh[0]), addr<uint8 const?>(f.wsh[0]),
                            addr<int8 const?>(f.xqh[0]), addr<float const?>(f.xsh[0]), addr<int const?>(xbs[0]), int64(n), 0l, int64(d), F)
                    }
                }
                var inscope y_ref <- kq_gemv_oracle(fmt, f.wqh, f.wsh, f.xqh, f.xsh, f.regs, n, d, 1)
                check_rows(t, "{tf} device decode GEMV at {nsb} superblocks a row against the class CPU oracle", y_dev, y_ref, BAR_APPROX_CTRL, FLAT_ROWS)
                check_rows(t, "{tf} row-major CPU kernel at {nsb} superblocks a row against the class CPU oracle", y_rm, y_ref, BAR_APPROX_CTRL, FLAT_ROWS)
                check_rows(t, "{tf} device decode GEMV against the row-major CPU kernel off the same plane", y_dev, y_rm, BAR_APPROX_CTRL, FLAT_ROWS)
                delete f
            } else {
                t |> skip("dasVulkan not present")
            }
        }
    }
}

//! the token-table gather's leaves (`KqEmb<Fmt>`, `KqGemvLeafT` under `EMB`) for every superblock format: four rows - three token
//! ids off a five-row table past a one-row lead (the plane's block base), one `EMB_ID_HOST` row copying the host's staged row -
//! against the class's own lane decode, and on the formats with a float witness each gathered row dotted with a Q8_K activation
//! row against `kq_gemv_float_oracle` over the same table row (the lanes in element order, independent of the class bit-math)
[test(description = "The token-table gather of all nineteen superblock formats matches the class lane decode within 2e-3 on three ids past a lead row and one host-staged row, each gathered row dotting to the float GEMV within 1e-3")]
def test_vkd_emb_gather_family(t0 : T?) {
    t0 |> run("the token-table gather's leaves == the class lane decode, and the float witness, for all 19 superblock formats") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!kq_leaf_rails_engage() <| $(fmt : int) => emb_cls_ensure(fmt)) {
                t |> skip("no Vulkan device, or a token-table gather pipeline failed to build")
                return
            }
            let nsb = 2
            let n = nsb * 256
            let vocab = 5
            let lead = 1   //! one table row ahead of the table: the gather reads past its block base
            let escale = 1.5
            var inscope ids <- [3u, 0u, EMB_ID_HOST, 4u]
            let rows = length(ids)
            var inscope xh <- row_fill(rows * n, 7, 3, 0.01, -0.5)
            for (fmt in KQ_LEAF_FMTS) {
                var inscope wq <- kq_dev_wq_plane(fmt, (vocab + lead) * nsb, 1u, uint(fmt) * 9973u)
                var inscope ws <- kq_ws_plane(fmt, kq_ws_words(fmt, (vocab + lead) * nsb), 1u, uint(fmt) * 17u)
                let wblk0 = uint(lead * nsb)
                var inscope y_ref <- emb_gather_oracle(fmt, wq, ws, ids, xh, n, wblk0, escale)
                with_cell_planes() $(var cp : CellPlanes) {
                    let pq = cp |> in_plain(wq, 1u)
                    let ps = cp |> in_plain(ws, 2u)
                    let pid = cp |> in_plain(ids, 4u)
                    let pxh = cp |> in_(xh, 0, 0, 8u)
                    let py = cp |> out_(rows * n, 0, 0, 16u)
                    var s = emb_cls_set(fmt, (wq = cp.dev[pq], ws = cp.dev[ps], wqb = cp.bytes[pq], wsb = cp.bytes[ps]), cp.dev[pid], cp.bytes[pid], 4u,
                        cp.dev[pxh], cp.bytes[pxh], cp.dev[py], cp.bytes[py], 16u)
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        emb_cls_enc(fmt, raw, h, s, int64(rows), int64(n), int64(wblk0), escale)
                    }
                    var inscope y <- cp |> plane_run(py)
                    check_rows(t, "{kq_fmt_of_slot(fmt)} token-table gather against the class lane decode", y, y_ref, BAR_APPROX_CTRL, n)
                    if (kq_has_float_oracle(fmt)) {   //! the witness: a gathered row's dot with a Q8_K row against the float GEMV over the same table row
                        var inscope xq <- hashed_words(nsb * 64, 31u, 5u)
                        var inscope xs <- row_fill(nsb, 1, 0, 0.25, -0.5, 7)   //! a Q8_K row's one scale a superblock
                        for (r in range(rows)) {
                            continue if (ids[r] == EMB_ID_HOST)
                            var inscope reg <- [wblk0 + ids[r] * uint(nsb), 0u]
                            var inscope want <- kq_gemv_float_oracle(fmt, wq, ws, xq, xs, reg, n, 1, 1)
                            var dot = 0.0
                            for (e in range(n)) {
                                let qb = int(int8((xq[e / 4] >> uint((e % 4) * 8)) & 0xFFu))
                                dot += y[r * n + e] / escale * float(qb) * xs[e / 256]
                            }
                            t |> success(abs(dot - want[0]) <= 1e-3 * max(1.0, abs(want[0])), "{kq_fmt_of_slot(fmt)} row {r}: the gathered row's dot {dot} is the float GEMV's {want[0]}")
                            t |> success(abs(dot + 1.0 + abs(want[0]) - want[0]) > 1e-3 * max(1.0, abs(want[0])), "{kq_fmt_of_slot(fmt)} row {r}: the dot's bar reds a value moved by more than the row's magnitude")
                        }
                    }
                }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The per-32 token-table gathers for q51, iq4nl32, q4032, q5032, q20 and q10 match the engine plane dequant under the embed scale within 2e-3, three ids past a lead row and one host-staged row")]
def test_vkd_emb_gather_b32(t0 : T?) {
    t0 |> run("the per-32 token-table gathers == the engine's plane dequant, for q51, iq4nl32, q4032, q5032, q20 and q10") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!emb_cls_ensure(int(KqFmt.q51)) || !emb_cls_ensure(int(KqFmt.iq4nl32)) || !emb_cls_ensure(int(KqFmt.q4032)) || !emb_cls_ensure(int(KqFmt.q5032))
                    || !emb_cls_ensure(int(KqFmt.q20)) || !emb_cls_ensure(int(KqFmt.q10))) {
                t |> skip("no Vulkan device, or a per-32 gather pipeline failed to build")
                return
            }
            let vocab = 5
            let lead = 1
            let escale = 1.5
            var inscope ids <- [3u, 0u, EMB_ID_HOST, 4u]
            let rows = length(ids)
            for (f in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032, KqFmt.q20, KqFmt.q10]) {
                let n = kq_grouped_b32(f) ? 128 : 96   // three 32-blocks a row; a grouped member's rows are whole groups, four blocks
                let nb = n / 32
                var inscope xh <- row_fill(rows * n, 7, 3, 0.01, -0.5)
                let totblk = (vocab + lead) * nb
                let qwords = int(kq_qsb(f) / 4l)
                var inscope wq <- hashed_words(totblk * qwords, 1u, uint(f) * 9973u)
                var inscope ws <- blk32_scale_plane(f, totblk)
                var inscope kqb <- [for (i in range(totblk * qwords * 4)); uint8((wq[i / 4] >> uint((i % 4) * 8)) & 0xFFu)]
                var inscope ksb <- [for (i in range(length(ws) * 4)); uint8((ws[i / 4] >> uint((i % 4) * 8)) & 0xFFu)]
                var inscope y_ref : array<float>
                y_ref |> resize(rows * n)
                for (r in range(rows)) {
                    if (ids[r] == EMB_ID_HOST) {
                        for (e in range(n)) {
                            y_ref[r * n + e] = xh[r * n + e]
                        }
                        continue
                    }
                    var inscope blk : array<float>
                    blk |> resize(32)
                    for (b in range(nb)) {
                        dequant_b32_plane_block(f, kqb, ksb, int64((lead + int(ids[r])) * nb + b), blk, 0l)
                        for (e in range(32)) {
                            y_ref[r * n + b * 32 + e] = blk[e] * escale
                        }
                    }
                }
                with_cell_planes() $(var cp : CellPlanes) {
                    let pq = cp |> in_plain(wq, 1u)
                    let ps = cp |> in_plain(ws, 2u)
                    let pid = cp |> in_plain(ids, 4u)
                    let pxh = cp |> in_(xh, 0, 0, 8u)
                    let py = cp |> out_(rows * n, 0, 0, 16u)
                    let fmt = int(f)
                    var s = emb_cls_set(fmt, (wq = cp.dev[pq], ws = cp.dev[ps], wqb = cp.bytes[pq], wsb = cp.bytes[ps]), cp.dev[pid], cp.bytes[pid], 4u,
                        cp.dev[pxh], cp.bytes[pxh], cp.dev[py], cp.bytes[py], 16u)
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        emb_cls_enc(fmt, raw, h, s, int64(rows), int64(n), int64(lead * nb), escale)
                    }
                    var inscope y <- cp |> plane_run(py)
                    check_rows(t, "{f} token-table gather against the engine's plane dequant", y, y_ref, BAR_APPROX_CTRL, n)
                }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the kq experts' gate+up+act twins (Q4_K, IQ4_XS and the iq3s4 form of IQ3_S) against the family cell's oracle run twice:
//! both stacks' rows in one plane (the up stack's regions after the gate's), the activated rows' Q8_0 blocks within a quant step at
//! every lane split, the scales within 2e-3, and the three-kernel path's hidden rows byte for byte; a poisoned oracle element must red
[test(description = "The fused kq gate and up GEMV with gelu and Q8_0 requant (k4, iq4xs, iq3s4, iq2s) matches the CPU chain, quants within a step at every lane split, and the three-kernel path byte for byte")]
def test_vkd_kq_gemv_k4_gu(t0 : T?) {
    t0 |> run("kq gate + up GEMVs, the act and its Q8_0 requant in one dispatch == the CPU chain") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_actrq_cls()) {   //! the three-kernel path's rails for the byte compare
                t |> skip("no Vulkan device")
                return
            }
            for (fmt in fixed_array(int(KqFmt.k4), int(KqFmt.iq4xs), int(KqFmt.iq3s4), int(KqFmt.iq2s))) {   //! iq2s: the grid staged over the 256 lanes
            if (!(gemv_shell_ensure(fmt, GEMV_SHELL_GU) && gemv_cls_ensure(fmt))) {
                t |> failure("the {kq_fmt_of_slot(fmt)} gu and GEMV classes did not build on a live device")
                continue
            }
            for (shape in fixed_array((d = 64, nreg = 3), (d = 704, nreg = 8))) {   //! two blocks a slot; the 26B's eight slots of 704
            let nsb = 11        // 2816 wide: the 26B's routed feed
            let d = shape.d
            let nreg = shape.nreg
            let rows = nreg * d
            let nblk = rows / 32
            let nwsb = 2 * rows * nsb   // the gate stack's rows, then the up stack's
            let wq_words = nwsb * 32
            let ws_words_n = kq_ws_words(fmt, nwsb)
            var inscope wqh <- hashed_words(wq_words, 7u, 4441u)
            var inscope wsh <- ws_plane(ws_words_n, 3u, 91u)
            var inscope xqh <- hashed_words(nsb * 64, 23u, 17u)
            var inscope xsh <- row_fill(nsb, 1, 0, 0.25, -0.5, 5)
            var rg <- gu_regions(nreg, d, nsb)
            var inscope y_g <- kq_gemv_oracle(fmt, wqh, wsh, xqh, xsh, rg.g, nsb * 256, d, nreg)
            var inscope y_u <- kq_gemv_oracle(fmt, wqh, wsh, xqh, xsh, rg.u, nsb * 256, d, nreg)
            var inscope act <- [for (i in range(nblk * 32)); act_mul_ref(y_g[i], y_u[i], true)]
            with_cell_planes() $(var cp : CellPlanes) {
                let pwq = cp |> in_plain(wqh)
                let pws = cp |> in_plain(wsh)
                let prg = cp |> in_plain(rg.g)
                let pxq = cp |> in_plain(xqh)
                let pxs = cp |> in_(xsh)
                let py = cp |> out_(rows)
                let prg3 = cp |> in_plain(rg.u)
                let poq = cp |> out_words(int64(rows), NAN_SENTINEL_BITS)
                let pos = cp |> out_(nblk)
                let fused = fixed_array(pwq, pws, prg, pxq, pxs, py, pxs, prg3, poq, pos)   //! slot 6 the engine's grid table, set below
                var bufs = gather_planes(cp.dev, fused)
                var sizes = gather_planes(cp.bytes, fused)
                var bits = gather_planes(cp.hazard_bit, fused)
                bufs[6] = kq_grid_dev()
                sizes[6] = KQ_GRID_BYTES
                bits[6] = 0u
                var s_cls = set_kq_gemv_k4_gu_cls(bufs, sizes, bits)
                for (lanes_per_row in fixed_array(0u, 16u, 8u)) {
                    for (p in fixed_array(py, poq, pos)) {
                        cp |> plane_refill(p)
                    }
                    var pc = GemvArgs(n = uint(nsb * 256), d = uint(d), nreg = uint(nreg), ybase = 0u, lanes_per_row = lanes_per_row, act = ACT_GELU)
                    cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                        gemv_shell_enc(fmt, GEMV_SHELL_GU, raw2, h2, s_cls, pc, int64(nblk))
                    }
                    var inscope oq <- cp |> plane_as(poq, type<int8>, rows)
                    var inscope os <- cp |> plane_run(pos)
                    var inscope y_cls <- cp |> plane_run(py)
                    let badg = mismatch_approx(y_cls, y_g)
                    let lanes = lanes_per_row == 0u ? g_gpu.subgroup_size : int64(lanes_per_row)
                    let tag = "{kq_fmt_of_slot(fmt)} gu {nreg} x {d} at {lanes} lanes per row"
                    t |> success(badg == 0, "{tag}: the gate rows match the family's oracle ({badg} of {rows} off)")
                    gu_blocks_hold(t, tag, oq, os, act, nblk)
                    if (lanes_per_row == 16u) {   //! the three-kernel path on the same planes at the served lane split: its hidden rows byte for byte
                        let pyu = cp |> out_(rows)
                        let poq2 = cp |> out_words(int64(rows), NAN_SENTINEL_BITS)
                        let pos2 = cp |> out_(nblk)
                        var s_g = gemv_cls_set(fmt, gather_planes(cp.dev, GEMV_PLANES), gather_planes(cp.bytes, GEMV_PLANES), gather_planes(cp.hazard_bit, GEMV_PLANES))
                        let up = fixed_array(pwq, pws, prg3, pxq, pxs, pyu)
                        var s_u = gemv_cls_set(fmt, gather_planes(cp.dev, up), gather_planes(cp.bytes, up), gather_planes(cp.hazard_bit, up))
                        var s_a = cp |> cls_set(fixed_array(py, pyu, poq2, pos2), @@set_actrq_cls)
                        var pc2 = GemvArgs(n = uint(nsb * 256), d = uint(d), nreg = uint(nreg), ybase = 0u, lanes_per_row = 16u)
                        var pca = ActArgs(nelem = uint(rows), act = ACT_GELU, nblk = uint(nblk))
                        cp |> plane_refill(py)   //! the gate GEMV writes the fused run's gate plane: the sentinel back first, or a skipped dispatch reads as a match
                        cp |> cell_record() $(raw3 : VkCommandBuffer; var h3 : VkHaz) {
                            gemv_cls_enc(fmt, raw3, h3, s_g, pc2, gemv_wgs(int64(rows), 16u))
                            gemv_cls_enc(fmt, raw3, h3, s_u, pc2, gemv_wgs(int64(rows), 16u))
                            enc_q8_actrq_cls(raw3, h3, s_a, pca, (int64(rows) / 4l + 255l) / 256l)
                        }
                        var inscope oq2 <- cp |> plane_as(poq2, type<int8>, rows)
                        var inscope os2 <- cp |> plane_run(pos2)
                        let bad = mismatch_q8(oq, os, oq2, os2, 0.0, 0)
                        t |> success(bad == 0, "{tag}: the hidden rows match the three-kernel path byte for byte ({bad} of {rows} quants and {nblk} scales off)")
                        delete oq2
                        delete os2
                    }
                    delete oq
                    delete os
                    delete y_cls
                }
            }
            delete wqh
            delete wsh
            delete xqh
            delete xsh
            delete rg
            delete y_g
            delete y_u
            delete act
            }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The Q8_0 and Q8_K act requants under silu, clamped swiglu and strided gelu match the CPU oracle (quants within a step, scales within 2e-3), the biased swiglu twins need their bias rows, and the combine matches")]
def test_vkd_act_family(t0 : T?) {
    t0 |> run("act/requant + combine class kernels == the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(ensure_q8_actrq_cls() && ensure_q8k_actrq_cls() && ensure_combine_cls())) {
                t |> skip("no Vulkan device")
                return
            }
            let nelem = 1024
            var gh <- row_fill(nelem, 29, 0, 0.21, 6.0, 61)
            var uh <- row_fill(nelem, 11, 0, 0.17, 4.0, 47)
            //! the E-series side rows: four rows of 256 at layer 1 of three, position-major (`ubase` / `ustride` / `ulen`), and the
            //! layer's slice gathered contiguous for the oracle
            let ple = 256
            let all = 3 * ple
            let side <- row_fill(4 * all, 13, 0, 0.19, 3.0, 53)
            let us <- [for (i in range(nelem)); side[(i / ple) * all + ple + i % ple]]
            // arm 0 = q8 (32-blocks), arm 1 = q8k (256-superblocks); arms 2 and 3 the same under the clamped swiglu (gpt-oss's act code
            // on the unbiased kernels); arms 4 and 5 under gelu over the strided side rows
            for (arm in range(6)) {
                let q8k = (arm & 1) == 1
                let strided = arm >= 4
                let act = arm >= 4 ? ACT_GELU : (arm >= 2 ? ACT_OAI : ACT_SILU)
                let nblk = q8k ? nelem / 256 : nelem / 32
                var inscope q_cls : array<uint>
                var inscope s_cls : array<float>
                with_cell_planes() $(var cp : CellPlanes) {
                    let pg = cp |> in_(gh)
                    let pu = cp |> in_(strided ? side : uh)
                    let pq = cp |> out_words(int64(nelem), I8_SENTINEL_BITS)   // 1 byte per quant either way
                    let ps = cp |> out_(nblk)
                    var sc = cp |> cls_set(fixed_array(pg, pu, pq, ps), @@set_actrq_cls)
                    var pc = ActArgs(nelem = uint(nelem), act = act, nblk = uint(nblk))
                    if (strided) {
                        pc.ubase = uint(ple)
                        pc.ustride = uint(all)
                        pc.ulen = uint(ple)
                    }
                    cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                        if (q8k) {
                            enc_q8k_actrq_cls(raw2, h2, sc, pc, 1l)   // 256 threads cover both shapes at nelem = 1024
                        } else {
                            enc_q8_actrq_cls(raw2, h2, sc, pc, 1l)
                        }
                    }
                    delete q_cls
                    delete s_cls
                    q_cls <- cp |> plane_as(pq, type<uint>, nelem / 4)
                    s_cls <- cp |> plane_run(ps)
                }
                var inscope q_ref : array<uint>
                var inscope s_ref : array<float>
                actrq_oracle(gh, strided ? us : uh, nelem, q8k, act, q_ref, s_ref)
                // exp/tanh differ by ulps between backends: quants compare as bytes +-1, scales approx
                let tag = "{q8k ? "q8k" : "q8"} actrq{act == ACT_OAI ? " under the clamped swiglu" : ""}{strided ? " over the strided side rows" : ""}"
                check_qbytes(t, tag, q_cls, q_ref)
                check_rows(t, "{tag} scales", s_cls, s_ref, BAR_APPROX_CTRL, FLAT_ROWS)
                delete q_ref
                delete s_ref
                delete q_cls
                delete s_cls
            }
            //! the biased twins under the clamped swiglu (gpt-oss): three slot rows of 128, each row's expert naming its gate and up
            //! bias rows out of a six-expert plane; the Q8_0 requant form and the f16 form against the oracle over the biased inputs
            t |> success(ensure_q8_actrq_b_cls() && ensure_actf16_b_cls(), "the biased act twins compile on this device")
            {
                let brow = 128
                let ne = 6
                let nrow = 3
                let nb = nrow * brow
                var rex <- [2u, 0u, 5u]
                var gb <- row_fill(ne * brow, 13, 0, 0.3, 4.5, 31)   //! biases past the 7 clamp on some elements: the clamps must engage
                var ub <- row_fill(ne * brow, 17, 0, 0.4, 5.6, 29)
                var gh2, uh2 : array<float>
                gh2 |> resize(nb)
                uh2 |> resize(nb)
                for (e in range(nb)) {
                    let ex = int(rex[e / brow])
                    gh2[e] = gh[e] + gb[ex * brow + e % brow]
                    uh2[e] = uh[e] + ub[ex * brow + e % brow]
                }
                var q_cls : array<uint>
                var s_cls : array<float>
                var h_cls : array<uint>
                var pc = ActArgs(nelem = uint(nb), act = ACT_OAI, nblk = uint(nb / 32), bias_on = 1u, gboff = 0u, brow = uint(brow))
                with_cell_planes() $(var cp : CellPlanes) {
                    let pg = cp |> in_(gh)
                    let pu = cp |> in_(uh)
                    let pq = cp |> out_words(int64(nb), NAN_SENTINEL_BITS)
                    let ps = cp |> out_(nb / 32)
                    let ph = cp |> out_words(int64(nb) * 2l, NAN_SENTINEL_BITS)
                    let pgb = cp |> in_(gb)
                    let pub = cp |> in_(ub)
                    let prex = cp |> in_plain(rex)
                    var sc = cp |> cls_set(fixed_array(pg, pu, pq, ps, pgb, pub, prex), @@set_q8_actrq_b_cls)
                    var sc16 = cp |> cls_set(fixed_array(pg, pu, ph, pgb, pub, prex), @@set_actf16_b_cls)
                    cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                        enc_q8_actrq_b_cls(raw2, h2, sc, pc, (int64(nb) / 4l + 255l) / 256l)
                        enc_actf16_b_cls(raw2, h2, sc16, pc, (int64(nb) / 4l + 255l) / 256l)
                    }
                    delete q_cls
                    delete s_cls
                    delete h_cls
                    q_cls <- cp |> plane_as(pq, type<uint>, nb / 4)
                    s_cls <- cp |> plane_run(ps)
                    h_cls <- cp |> plane_as(ph, type<uint>, nb / 2)
                }
                var q_ref : array<uint>
                var s_ref : array<float>
                actrq_oracle(gh2, uh2, nb, false, ACT_OAI, q_ref, s_ref)
                check_qbytes(t, "the biased q8 actrq under the clamped swiglu", q_cls, q_ref)
                check_rows(t, "the biased q8 actrq under the clamped swiglu, scales", s_cls, s_ref, BAR_APPROX_CTRL, FLAT_ROWS)
                var h_ref, h_got : array<float>
                h_ref |> resize(nb)
                h_got |> resize(nb)
                for (e in range(nb)) {
                    h_ref[e] = float(float16(act_mul_ref(gh2[e], uh2[e], ACT_OAI)))
                }
                for (i in range(nb)) {
                    h_got[i] = half_at(h_cls, i)
                }
                let badh = mismatch_rel("", h_got, h_ref, 2.0e-3, 2.0e-3 * logits_maxabs(h_ref))
                t |> success(badh == 0, "the biased f16 act under the clamped swiglu matches the oracle within the half's rounding ({badh} of {nb} off)")
                //! the controls: an unbiased oracle must red both forms (the bias rows carry the signal)
                var q_nb : array<uint>
                var s_nb : array<float>
                actrq_oracle(gh, uh, nb, false, ACT_OAI, q_nb, s_nb)
                t |> success(mismatch_qbytes(q_cls, q_nb, 1) > 0, "biased actrq control: the unbiased oracle reds the compare")
                h_ref[7] += 0.5
                t |> success(mismatch_rel("", h_got, h_ref, 2.0e-3, 2.0e-3 * logits_maxabs(h_ref)) == 1, "biased f16 act control: the bar reds one poisoned element")
                delete rex
                delete gb
                delete ub
                delete gh2
                delete uh2
                delete q_cls
                delete s_cls
                delete h_cls
                delete q_ref
                delete s_ref
                delete h_ref
                delete h_got
                delete q_nb
                delete s_nb
            }
            // the combine
            {
                let n = 64
                let k = 4
                let npos = 3
                let nrows = 8
                var sidx : array<uint>
                var sw : array<float>
                sidx |> resize(npos * k)
                sw |> resize(npos * k)
                for (i in range(npos * k)) {
                    sidx[i] = hash_word(uint(i)) % uint(nrows)
                    sw[i] = 0.125 + float(i % 5) * 0.25
                }
                var rows <- row_fill(nrows * n, 7, 0, 0.13, 5.5, 93)
                var a_cls : array<float>
                with_cell_planes() $(var cp : CellPlanes) {
                    let pa = cp |> out_(npos * n)   //! r0 == 0 starts the sum: the accumulator rows are written, never read
                    let psi = cp |> in_plain(sidx)
                    let psw = cp |> in_(sw)
                    let pr = cp |> in_(rows)
                    var sc = cp |> cls_set(fixed_array(pa, psi, psw, pr), @@set_combine_cls)
                    var pc = GkMoeCombArgs(n = uint(n), k = uint(k), r0 = 0u, r1 = uint(nrows))
                    cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                        enc_combine_cls(raw2, h2, sc, pc, int64(npos))
                    }
                    delete a_cls
                    a_cls <- cp |> plane_run(pa)
                }
                // oracle: same slot order, but the device contracts mul+add to fma — approx bar
                var a_ref : array<float>
                a_ref |> resize(npos * n)
                for (p in range(npos)) {
                    for (i in range(n)) {
                        var acc = 0.0
                        for (j in range(k)) {
                            acc += sw[p * k + j] * rows[int(sidx[p * k + j]) * n + i]
                        }
                        a_ref[p * n + i] = acc
                    }
                }
                check_rows(t, "combine against the CPU oracle", a_cls, a_ref, BAR_APPROX_CTRL, n)
                delete sidx
                delete sw
                delete rows
                delete a_ref
                delete a_cls
            }
            delete gh
            delete uh
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the KV writers' rows at one position: q from `q0h` at `qoff`, k and v from `kvh` at `koff` / `voff`, each biased by its
//! `bh` row past `bpad` (q, then k, then v) when the cell has one; q and k rotated by the engine's table rope on the cos | sin
//! row of `csh` at `csoff`; k and v through `round`, the mirror's grid
def private rope_kv_rows(q0h, kvh, bh, csh : array<float>; qoff, koff, voff, csoff, bpad, nh, nkvh, hs : int;
                         round : block<(x : float) : float>) : tuple<q : array<float>; k : array<float>; v : array<float>> {
    let qd = nh * hs
    let kvd = nkvh * hs
    var cs <- cossin_rows(csh, csoff, hs)
    var q <- biased_row(q0h, qoff, bh, bpad, qd)
    var k <- biased_row(kvh, koff, bh, bpad + qd, kvd)
    var v <- biased_row(kvh, voff, bh, bpad + qd + kvd, kvd)
    rope_tab_ref(q, 0, hs, hs, qd, true, cs.c, cs.s)
    rope_tab_ref(k, 0, hs, hs, kvd, true, cs.c, cs.s)
    for (i in range(kvd)) {
        k[i] = invoke(round, k[i])
        v[i] = invoke(round, v[i])
    }
    delete cs
    return <- (q <- q, k <- k, v <- v)
}

//! the rope + K/V store (`rope_kv_cls`, or under `f16` its half-mirror twin) on one row against the CPU oracle: the q rows roped
//! in place, k roped and v raw into the mirrors at row 0, with the q/k/v bias rows past a pad under `biased` - the oracle adds
//! the bias first, then the engine's NEOX table rotation, the mirrors on the half grid under `f16`; the approx bars ride out
//! the device's fma contraction
def private rope_kv_arm(t : T?; f16, biased : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let hs = 64
        let half = hs / 2
        let nh = 4
        let nkvh = 2
        let qd = nh * hs
        let kvd = nkvh * hs
        let npairs = (nh + nkvh) * half
        var qh <- row_fill(qd, 23, 0, 0.09, 3.0, 71)
        var kvh <- row_fill(qd + 2 * kvd, 19, 0, 0.07, 2.9, 83)
        var csh : array<float>
        csh |> resize(hs)
        for (i in range(half)) {
            csh[i] = 0.3 + float(i % 9) * 0.07          // cos row
            csh[half + i] = 0.1 + float(i % 7) * 0.11   // sin row
        }
        let bpad = biased ? 64 : 0   // the bias rows sit past a pad, so boff is exercised off its default
        var bh <- biased ? bias_past_pad(bpad, qd + 2 * kvd, 13, 0.05, 0.7, 29, 55.0) : array<float>()
        var ref <- rope_kv_rows(qh, kvh, bh, csh, 0, qd, qd + kvd, 0, bpad, nh, nkvh, hs) $(x : float) => f16 ? f16r(x) : x
        with_cell_planes() $(var cp : CellPlanes) {
            //! the shared template's class: q@0, the [q | k | v] rows@1 and @2 (k, v views), kmir@3, vmir@4, bias@5, cossin@6 and @7 (cos, sin views), tok@8 (pos 0 -> row 0)
            let pq = cp |> io_(qh)
            let pkv = cp |> in_(kvh)
            let pkm = mirror_plane(cp, kvd, f16)
            let pvm = mirror_plane(cp, kvd, f16)
            let pcs = cp |> in_(csh)
            let ptok = cp |> in_plain([TokMeta()])
            let pb = biased ? in_(cp, bh) : pcs
            let planes = fixed_array(pq, pkv, pkv, pkm, pvm, pb, pcs, pcs, ptok)
            var sc = f16 ? cls_set(cp, planes, @@set_rope_kv_f16_cls) : cls_set(cp, planes, @@set_rope_kv_cls)
            var pc = gk_rope_kv_args(int64(qd), int64(kvd), int64(hs), int64(nh * half), int64(npairs), true, biased, int64(hs), int64(bpad), 0l, 1l, 0l, 0l, 0l, 0l)
            cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                if (f16) {
                    enc_rope_kv_f16_cls(raw2, h2, sc, pc, int64((npairs + 255) / 256))
                } else {
                    enc_rope_kv_cls(raw2, h2, sc, pc, int64((npairs + 255) / 256))
                }
            }
            var cls_q <- cp |> plane_run(pq)
            var m <- mirror_pair(cp, pkm, pvm, kvd, f16)
            let tag = "{f16 ? "rope_kv_f16" : "rope_kv_store"}{biased ? " with the q/k/v bias" : ""}"
            t |> success(moved_off(ref.q, qh, 3, BAR_APPROX_CTRL), "{tag}: the roped q row differs from its input at a rotated index past the bar (the in-place compare has teeth)")
            check_rows(t, "{tag}, q", cls_q, ref.q, BAR_APPROX_CTRL, qd, hs)
            mirror_rows_check(t, tag, m, ref.k, ref.v, 0, kvd, kvd)
            delete cls_q
            delete m
        }
        delete qh
        delete kvh
        delete csh
        delete bh
        delete ref
    }
}

[test(description = "The rope and K/V store with q/k/v bias past a pad matches the NEOX table rope oracle within 2e-3 on q in place and both mirrors, and qk_rms matches the per-head rms oracle within 2e-3")]
def test_vkd_rope_family(t0 : T?) {
    t0 |> run("rope_kv_store + qk_rms class kernels == the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(ensure_rope_kv_cls() && ensure_qk_rms_cls())) {
                t |> skip("no Vulkan device")
                return
            }
            rope_kv_arm(t, false, true)
            let hs = 64
            let nh = 4
            let nkvh = 2
            let qd = nh * hs
            let kvd = nkvh * hs
            // ===== qk_rms =====
            {
                let rows = 2
                let qstride = qd
                let kstride = kvd
                let eps = 1e-5
                var qh <- row_fill(rows * qd, 31, 0, 0.08, 2.5, 67)
                var kh <- row_fill(rows * kvd, 43, 0, 0.06, 1.7, 59)
                var wh <- [for (i in range(2 * hs)); 0.4 + float(i % 13) * 0.06]
                var cls_q, cls_k : array<float>
                with_cell_planes() $(var cp : CellPlanes) {
                    // the class kernel: q@0, k@1, weights@2
                    let pq = cp |> io_(qh)
                    let pk = cp |> io_(kh)
                    let pw = cp |> in_(wh)
                    var sc = cp |> cls_set(fixed_array(pq, pk, pw), @@set_qk_rms_cls)
                    var pc = GkQkRmsArgs(hs = uint(hs), nh = uint(nh), nkvh = uint(nkvh),
                        qstride = uint(qstride), kstride = uint(kstride), kbase = 0u,
                        qwoff = 0u, kwoff = uint(hs), eps = eps)
                    cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                        enc_qk_rms_cls(raw2, h2, sc, pc, int64(rows * (nh + nkvh)))
                    }
                    delete cls_q
                    delete cls_k
                    cls_q <- cp |> plane_run(pq)
                    cls_k <- cp |> plane_run(pk)
                }
                // oracle: per-head rms (1/sqrt(mean(v^2)+eps)) times the shared weight row —
                // the device reduces sum-of-squares in tree order, so approx bars
                var ref_q, ref_k : array<float>
                ref_q |> resize(rows * qd)
                ref_k |> resize(rows * kvd)
                for (r in range(rows)) {
                    for (hh in range(nh + nkvh)) {
                        let is_q = hh < nh
                        let base = is_q ? r * qstride + hh * hs : r * kstride + (hh - nh) * hs
                        let wbase = is_q ? 0 : hs
                        unsafe {
                            if (is_q) {
                                rmsnorm(addr<float?>(ref_q[base]), addr<float const?>(qh[base]), addr<float const?>(wh[wbase]), int64(hs), eps)
                            } else {
                                rmsnorm(addr<float?>(ref_k[base]), addr<float const?>(kh[base]), addr<float const?>(wh[wbase]), int64(hs), eps)
                            }
                        }
                    }
                }
                check_rows(t, "qk_rms, q", cls_q, ref_q, BAR_APPROX_CTRL, qd, hs)
                check_rows(t, "qk_rms, k", cls_k, ref_k, BAR_APPROX_CTRL, kvd, hs)
                delete qh
                delete kh
                delete wh
                delete ref_q
                delete ref_k
                delete cls_q
                delete cls_k
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The fused add-rms Q8_0 requant matches the CPU chain (quants within a step, scales and residual within 2e-3), with and without the bias partner, its Q8_K and row-storing stamps agree, and the plain Q8_K requant is bit-exact")]
def test_vkd_requant_family(t0 : T?) {
    t0 |> run("fused ar+requant + q8k requant class kernels == the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(ensure_cls_ar_rq_b() && ensure_cls_q8k_rq() && ensure_cls_ar_rqx() && ensure_cls_ar_rqk() && ensure_cls_ar_rqkx())) {
                t |> skip("no Vulkan device")
                return
            }
            // ===== the fused ar + Q8_0 requant =====
            {
                let dim = 1024
                let eps = 1e-5
                let ascale = 1.25
                var fx <- ar_fixture(dim, dim, 0.09, 4.2, 0.06, 2.6, 0.04)
                var x <- fx.x
                var a <- fx.a
                var w <- fx.w
                // the class kernel: x@0, a@1, w@2, outq@3, outs@4
                let pc = GkAddRmsArgs(dim = uint(dim), add_on = 1u, eps = eps, ascale = ascale)
                var r <- ar_rq_run("cls_ar_rq_b", x, a, w, pc, false, false)
                var q_cls <- r.q
                var s_cls <- r.s
                var x_cls <- r.x
                delete r
                // oracle: x' = (x+a)*ascale in place, rms over the row, y = w*(x'*inv), Q8_0 pack —
                // the wg reduce reassociates the sum of squares, so quants ride the byte bar
                var x_ref, y_ref : array<float>
                x_ref |> resize(dim)
                y_ref |> resize(dim)
                for (i in range(dim)) {
                    x_ref[i] = (x[i] + a[i]) * ascale
                }
                rmsnorm(y_ref, x_ref, w, int64(dim), eps)
                var q_ref : array<uint>
                var s_ref : array<float>
                requant_oracle(y_ref, 0, dim, false, q_ref, s_ref)
                check_qbytes(t, "ar+requant fused", q_cls, q_ref)
                check_rows(t, "ar+requant fused, scales", s_cls, s_ref, BAR_APPROX_CTRL, FLAT_ROWS)
                check_rows(t, "ar+requant fused, the residual row", x_cls, x_ref, BAR_APPROX_CTRL, FLAT_ROWS)
                //! the biased add partner (gpt-oss's output bias) on the fused stamp: the bias row rides the norms plane past the norm row
                {
                    var b <- row_fill(dim, 23, 0, 0.09, 3.1, 71)
                    var wb <- biased_norms(w, b)
                    let pcb = GkAddRmsArgs(dim = uint(dim), add_on = 1u, eps = eps, ascale = ascale, abias_on = 1u, aboff = uint(dim))
                    var rb <- ar_rq_run("cls_ar_rq_b", x, a, wb, pcb, false, false)
                    var qb_cls <- rb.q
                    var sb_cls <- rb.s
                    var xb_cls <- rb.x
                    delete rb
                    var xb_ref, yb_ref : array<float>
                    xb_ref |> resize(dim)
                    yb_ref |> resize(dim)
                    for (i in range(dim)) {
                        xb_ref[i] = (x[i] + a[i] + b[i]) * ascale
                    }
                    rmsnorm(yb_ref, xb_ref, w, int64(dim), eps)
                    var qb_ref : array<uint>
                    var sb_ref : array<float>
                    requant_oracle(yb_ref, 0, dim, false, qb_ref, sb_ref)
                    let badb = (mismatch_qbytes(qb_cls, qb_ref, 1) + mismatch_approx(sb_cls, sb_ref)
                        + mismatch_approx(xb_cls, xb_ref))
                    t |> success(badb == 0, "ar+requant fused with the biased partner matches the CPU oracle ({badb} elements off)")
                    t |> success(mismatch_approx(xb_cls, x_ref) > 0, "biased partner control: the bias moves the residual off the unbiased step ({mismatch_approx(xb_cls, x_ref)} of {dim})")
                    delete b
                    delete wb
                    delete qb_cls
                    delete sb_cls
                    delete xb_cls
                    delete xb_ref
                    delete yb_ref
                    delete qb_ref
                    delete sb_ref
                }
                //! the three stamps beside it over the same x, a, w (x re-uploaded: the add writes it in place)
                var q_ref_k : array<uint>
                var s_ref_k : array<float>
                requant_oracle(y_ref, 0, dim, true, q_ref_k, s_ref_k)
                let stamps <- fixed_array(
                    (name = "cls_ar_rqx", kform = false, storex = true),
                    (name = "cls_ar_rqk", kform = true, storex = false),
                    (name = "cls_ar_rqkx", kform = true, storex = true))
                for (stamp in stamps) {
                    let kform = stamp.kform
                    let storex = stamp.storex
                    var r3 <- ar_rq_run(stamp.name, x, a, w, pc, kform, storex)
                    var inscope q_got <- r3.q
                    var inscope s_got <- r3.s
                    var inscope y_got <- r3.y
                    delete r3
                    var badk = 0
                    if (kform) {
                        badk = mismatch_qbytes(q_got, q_ref_k, 1) + mismatch_approx(s_got, s_ref_k)
                        //! the Q8_K bars' control: one scale pushed past the relative bar, one quant byte two steps off
                        var inscope s_poison := s_ref_k
                        s_poison[1] += 0.01 + 0.01 * abs(s_ref_k[1])
                        var inscope q_poison := q_ref_k
                        q_poison[3] = q_poison[3] ^ 0x02020202u
                        t |> success(mismatch_approx(s_got, s_poison) > 0 && mismatch_qbytes(q_got, q_poison, 1) > 0,
                            "{stamp.name}: the Q8_K scale and quant bars red a poisoned expectation")
                        delete s_poison
                        delete q_poison
                    } else {
                        badk = mismatch_qbytes(q_got, q_cls, 0) + mismatch_approx(s_got, s_cls)
                    }
                    if (storex) {
                        badk += mismatch_approx(y_got, y_ref)
                        var inscope poison := y_got   // the row bar's control: one element pushed past it must red
                        poison[7] += 1.0 + 2.0 * abs(y_ref[7])
                        t |> success(mismatch_approx(poison, y_ref) > 0, "{stamp.name}: the row bar reds a poisoned element")
                        delete poison
                    }
                    t |> success(badk == 0, "{stamp.name} (Q8_K {kform}, the row stored {storex}) matches ({badk} elements off)")
                    delete q_got
                    delete s_got
                    delete y_got
                }
                delete q_ref_k
                delete s_ref_k
                delete x
                delete a
                delete w
                delete x_ref
                delete y_ref
                delete q_ref
                delete s_ref
                delete q_cls
                delete s_cls
                delete x_cls
            }
            // ===== the Q8_K requant =====
            {
                let nsb = 4
                let nelem = nsb * 256
                var src <- row_fill(nelem, 61, 0, 0.05, 2.8, 113)
                var q_cls : array<uint>
                var s_cls : array<float>
                with_cell_planes() $(var cp : CellPlanes) {
                    // the class kernel: src@0, outq@1, outs@2
                    let psrc = cp |> in_(src)
                    let pq = cp |> out_words(int64(nelem), I8_SENTINEL_BITS)
                    let ps = cp |> out_(nsb)
                    var sc = cp |> cls_set(fixed_array(psrc, pq, ps), @@set_rq_cls)
                    var pc = RqArgs(inbase = 0u, nblk = uint(nsb))
                    cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                        enc_cls_q8k_rq(raw2, h2, sc, pc, int64((nsb * 32 + 255) / 256))
                    }
                    delete q_cls
                    delete s_cls
                    q_cls <- cp |> plane_as(pq, type<uint>, nelem / 4)
                    s_cls <- cp |> plane_run(ps)
                }
                // plain requant of f32 rows — amax is order-free, the pack deterministic: exact
                var q_ref : array<uint>
                var s_ref : array<float>
                requant_oracle(src, 0, nelem, true, q_ref, s_ref)
                let bad = mismatch_qbytes(q_cls, q_ref, 0) + mismatch_exact(s_cls, s_ref)
                t |> success(bad == 0, "q8k requant matches the CPU oracle bit-exact ({bad} elements off)")
                delete src
                delete q_ref
                delete s_ref
                delete q_cls
                delete s_cls
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The q51 decode GEMV over Q8_0 activations matches the scalar dot within 2e-3 at 704 and 1408 wide, and its summed twin folds one, two and four token rows of two weighted slots, wider rows bit for bit")]
def test_vkd_q51_gemv(t0 : T?) {
    t0 |> run("q51 GEMV class kernel == the scalar dot's float order (one lane a block over Q8_0 activations; 704 and 1408 wide)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q51_gemv_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            //! 704: 22 blocks, one subgroup pass with idle lanes; 1408: 44, a second, partial pass
            per32_gemv_cell(t, KqFmt.q51, [704, 1408], 5, 61u, 19u, 7u, @@q51_gemv_row_oracle) $(totblk : int) {
                return <- [for (b in range(totblk)); packHalf2x16(float2(0.002 * float(1 + b % 7), 0.001 * float(b % 5) - 0.002))]
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The iq4nl32 decode GEMV over Q8_0 activations matches the scalar dot within 2e-3 at 640 and 1280 wide, and its summed twin folds one, two and four token rows of two weighted slots")]
def test_vkd_iq4nl32_gemv(t0 : T?) {
    t0 |> run("iq4nl32 GEMV class kernel == the scalar dot's float order (one lane a block over Q8_0 activations; 640 and 1280 wide)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_iq4nl32_gemv_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            //! 640: 20 blocks, one subgroup pass with idle lanes; 1280: 40, a second, partial pass
            per32_gemv_cell(t, KqFmt.iq4nl32, [640, 1280], 4, 67u, 23u, 5u, @@iq4nl32_gemv_row_oracle) $(totblk : int) {
                return <- iq4nl32_scale_words(totblk, 0.002)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The q4032 decode GEMV over Q8_0 activations matches the scalar dot within 2e-3 at 640 and 896 wide, and its summed twin folds one, two and four token rows of two weighted slots")]
def test_vkd_q4032_gemv(t0 : T?) {
    t0 |> run("q4032 GEMV class kernel == the scalar dot's float order (the linear code over iq4nl32's blocks; 640 and 896 wide)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q4032_gemv_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            per32_gemv_cell(t, KqFmt.q4032, [640, 896], 4, 71u, 29u, 5u, @@q4032_gemv_row_oracle) $(totblk : int) {
                return <- iq4nl32_scale_words(totblk, 0.002)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The q5032 decode GEMV over Q8_0 activations matches the scalar dot within 2e-3 at 896 and 1408 wide, and its summed twin folds one, two and four token rows of two weighted slots")]
def test_vkd_q5032_gemv(t0 : T?) {
    t0 |> run("q5032 GEMV class kernel == the scalar dot's float order (q51's blocks re-centred to q - 16 under a half-word d; 896 and 1408 wide)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q5032_gemv_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            per32_gemv_cell(t, KqFmt.q5032, [896, 1408], int(KQ_Q5032_QWORDS), 73u, 31u, 5u, @@q5032_gemv_row_oracle) $(totblk : int) {
                return <- iq4nl32_scale_words(totblk, 0.002)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the q5032 scalar dot (the GEMV cells' row oracle) against the plane bytes' own decode (`dequant_q5032_plane_block`, f64
//! sums): the class oracle and the kernel share the dot, so the plane's bit layout is pinned by a witness neither reads
[test(description = "The q5032 scalar dot the GEMV cells use as oracle matches the plane-dequant float witness within 1e-4 over 44 hashed blocks, and zeroing the qh words moves the witness past 1e-3")]
def test_vkd_q5032_float_witness(t0 : T?) {
    t0 |> run("q5032: the scalar dot == the plane-dequant float witness over hashed planes, and a dropped qh bit reads apart") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            let nb = 44
            var inscope wq <- hashed_words(nb * int(KQ_Q5032_QWORDS), 1u, 73u)
            var inscope ws <- iq4nl32_scale_words(nb, 0.002)
            var inscope xq <- hashed_words(nb * 8, 31u, 5u)
            var inscope xs <- [for (b in range(nb)); 0.05 + 0.01 * float(b % 5)]
            let dot = q5032_gemv_row_oracle(wq, ws, xq, xs, 0, nb)
            let wit = q5032_gemv_float_oracle(wq, ws, xq, xs, 0, nb)
            t |> success(abs(dot - wit) <= 1.0e-4 * max(1.0, abs(wit)), "the scalar dot {dot} matches the plane-dequant witness {wit}")
            for (b in range(nb)) {
                wq[b * int(KQ_Q5032_QWORDS) + int(KQ_B32_QWORDS)] = 0u
            }
            let dropped = q5032_gemv_float_oracle(wq, ws, xq, xs, 0, nb)
            t |> success(abs(dropped - wit) > 1.0e-3 * max(1.0, abs(wit)), "the control: the planes with their qh words zeroed read apart ({dropped} vs {wit})")
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The q20 decode GEMV over Q8_0 activations matches the scalar dot within 2e-3 at 1408 and 2048 wide, and its summed twin folds one, two and four token rows of two weighted slots")]
def test_vkd_q20_gemv(t0 : T?) {
    t0 |> run("q20 GEMV class kernel == the scalar dot's float order (2-bit codes spread to signed lanes q - 1 under the group's half-word d; 1408 and 2048 wide)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q20_gemv_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            // 1408: 44 blocks, the expert down width of the MoE carrier; 2048: 64, the dense width of the 1.7B and the MoE's gate and up
            per32_gemv_cell(t, KqFmt.q20, [1408, 2048], int(KQ_Q20_QWORDS), 79u, 37u, 5u,
                    @@(wq, ws, xq : array<uint>; xs : array<float>; wb0, nb : int) : float {
                        return lowbit_gemv_row_oracle(KqFmt.q20, wq, ws, xq, xs, wb0, nb)
                    }) $(totblk : int) {
                return <- blk32_scale_plane(KqFmt.q20, totblk)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the one-copy rail's premise for a low-bit member: the CPU row-major kernel (`<fmt>q8_rm_gemv_gen`) and the device GEMV read the SAME plane bytes
def private lowbit_rm_same_bytes(t : T?; fmt : KqFmt; wq_seed : uint) {   // nolint:STYLE037 - kq_fmt_stamp's generated arms, one a format
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (!gemv_cls_ensure(int(fmt))) {
            t |> skip("no Vulkan device")
            return
        }
        let n = 2048
        let nb = n / 32
        let d = 6
        var inscope wsh <- blk32_scale_plane(fmt, d * nb)
        var f <- gemv_fix(1, d, nb, int(kq_qsb(fmt) / 4l), wq_seed, wsh, nb, 8, 41u, 3u, 0.25, 0.125, 5)
        for (w in f.xqh) {   // the Q8_0 range, -127 .. 127: q10's row-major sign flip (`lev s`) reads a -128 byte as itself
            for (k in range(4)) {
                if (((w >> uint(k * 8)) & 0xFFu) == 0x80u) {
                    w ^= 0x01u << uint(k * 8)
                }
            }
        }
        var inscope y_rm <- nan_plane(d)
        unsafe {
            kq_fmt_stamp(fmt) $(F) {
                rm_gemv_gen(addr(y_rm[0]), addr<uint8 const?>(f.wqh[0]), addr<uint8 const?>(f.wsh[0]), addr<int8 const?>(f.xqh[0]),
                    addr<float const?>(f.xsh[0]), null, int64(n), 0l, int64(d), F)
            }
        }
        with_cell_planes() $(var cp : CellPlanes) {
            gemv_cell_planes(cp, f, d)
            var s_cls = gemv_cls_set(int(fmt), gather_planes(cp.dev, GEMV_PLANES), gather_planes(cp.bytes, GEMV_PLANES), gather_planes(cp.hazard_bit, GEMV_PLANES))
            var pc = GemvArgs(n = uint(n), d = uint(d), nreg = 1u, ybase = 0u)
            cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                gemv_enc(int(fmt), raw2, h2, s_cls, pc, int64(d))
            }
            var inscope y_dev <- plane_run(cp, 5)
            check_rows(t, "the {fmt} device GEMV against the CPU row-major kernel over the same bytes", y_dev, y_rm, BAR_APPROX_CTRL, FLAT_ROWS)
        }
        delete f
    } else {
        t |> skip("dasVulkan not present")
    }
}

[test(description = "Off one q20 plane pair the CPU row-major kernel of the one-copy rail and the Vulkan decode GEMV land the same rows within 2e-3 at 2048 wide, and a poisoned row reds the bar")]
def test_vkd_q20_gemv_rm_same_bytes(t0 : T?) {
    t0 |> run("q20: the CPU row-major kernel == the device GEMV over the same plane bytes") <| @(t : T?) {
        lowbit_rm_same_bytes(t, KqFmt.q20, 83u)
    }
}

[test(description = "The q10 decode GEMV over Q8_0 activations matches the scalar dot within 2e-3 at 1408 and 2048 wide, and its summed twin folds one, two and four token rows of two weighted slots")]
def test_vkd_q10_gemv(t0 : T?) {
    t0 |> run("q10 GEMV class kernel == the scalar dot's float order (sign bits spread to signed lanes +-1 under the four-block group's half-word d; 1408 and 2048 wide)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q10_gemv_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            // 1408: 44 blocks in 11 groups, the expert down width of the MoE carrier; 2048: 64, the dense width of the 1.7B and the MoE's gate and up
            per32_gemv_cell(t, KqFmt.q10, [1408, 2048], int(KQ_Q10_QWORDS), 89u, 37u, 5u,
                    @@(wq, ws, xq : array<uint>; xs : array<float>; wb0, nb : int) : float {
                        return lowbit_gemv_row_oracle(KqFmt.q10, wq, ws, xq, xs, wb0, nb)
                    }) $(totblk : int) {
                return <- blk32_scale_plane(KqFmt.q10, totblk)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "Off one q10 plane pair the CPU row-major kernel of the one-copy rail and the Vulkan decode GEMV land the same rows within 2e-3 at 2048 wide, and a poisoned row reds the bar")]
def test_vkd_q10_gemv_rm_same_bytes(t0 : T?) {
    t0 |> run("q10: the CPU row-major kernel == the device GEMV over the same plane bytes") <| @(t : T?) {
        lowbit_rm_same_bytes(t, KqFmt.q10, 97u)
    }
}

[test(description = "The mx4 decode GEMV over Q8_0 activations matches the scalar dot within 2e-3 at 704 and gpt-oss 2880 wide, and its summed twin folds one, two and four token rows of two weighted slots")]
def test_vkd_mx4_gemv(t0 : T?) {
    t0 |> run("mx4 GEMV class kernel == the scalar dot's float order (one lane a block over Q8_0 activations; 704 and 2880 wide)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_mx4_gemv_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            //! 704: 22 blocks, one subgroup pass with idle lanes; 2880: 90, gpt-oss's width, three passes, the last partial
            per32_gemv_cell(t, KqFmt.mx4, [704, 2880], 4, 67u, 19u, 7u, @@mx4_gemv_row_oracle) $(totblk : int) {
                return <- mx4_scale_words(totblk)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the fused mx4 gate + up + act + requant on one fixture: the gate stack's rows then the up stack's in one plane, the slots'
//! regions on both, a six-expert bias plane and the slots' experts; the fused dispatch against the oracle (the bias added before
//! the clamped swiglu), then the split path - two GEMVs and the biased requant - byte for byte
def private mx4_gemv_gu_run(t : T?; d, nreg : int; bias : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let n = 2880   //! gpt-oss's routed width: 90 blocks a row
        let nb = n / 32
        let rows = nreg * d
        let nblk = rows / 32
        let ne = 6
        let totblk = 2 * rows * nb   // the gate stack's blocks, then the up stack's
        var wqh <- hashed_words(totblk * 4, 5u, 977u)
        var xqh <- hashed_words(nb * 8, 29u, 11u)
        var xsh <- row_fill(nb, 1, 0, 0.125, -0.25, 5)
        var gb, ub : array<float>
        var rex : array<uint>
        gb |> resize(ne * d)
        ub |> resize(ne * d)
        rex |> resize(nreg)
        var wsh <- mx4_scale_words(totblk)
        for (i in range(ne * d)) {   //! biases of the dots' own magnitude, some past the 7 clamp
            gb[i] = bias ? float((i * 13) % 31) * 0.5 - 7.5 : 0.0
            ub[i] = bias ? float((i * 17) % 29) * 0.6 - 8.4 : 0.0
        }
        for (r in range(nreg)) {
            rex[r] = uint((r * 5 + 2) % ne)
        }
        var gu <- gu_regions(nreg, d, nb)
        let act = bias ? ACT_OAI : ACT_SILU
        var oq : array<int8>
        var os, y_cls : array<float>
        var oq2 : array<int8>
        var os2 : array<float>
        with_cell_planes() $(var cp : CellPlanes) {
            let pwq = cp |> in_plain(wqh)
            let pws = cp |> in_plain(wsh)
            let prg = cp |> in_plain(gu.g)
            let pxq = cp |> in_plain(xqh)
            let pxs = cp |> in_(xsh)
            let py = cp |> out_(rows)
            let prg3 = cp |> in_plain(gu.u)
            let pgb = cp |> in_(gb)
            let pub = cp |> in_(ub)
            let prex = cp |> in_plain(rex)
            let poq = cp |> out_words(int64(rows), NAN_SENTINEL_BITS)
            let pos = cp |> out_(nblk)
            let pyg = cp |> out_(rows)   //! the split path on the same planes: the two GEMVs, then the (biased) act + requant
            let pyu = cp |> out_(rows)
            let poq2 = cp |> out_words(int64(rows), NAN_SENTINEL_BITS)
            let pos2 = cp |> out_(nblk)
            var s_cls = cp |> cls_set(fixed_array(pwq, pws, prg, pxq, pxs, py, prg3, pgb, pub, prex, poq, pos), @@set_mx4_gemv_gu_cls)
            let gate = fixed_array(pwq, pws, prg, pxq, pxs, pyg)
            let up = fixed_array(pwq, pws, prg3, pxq, pxs, pyu)
            var s_g = gemv_cls_set(int(KqFmt.mx4), gather_planes(cp.dev, gate), gather_planes(cp.bytes, gate), gather_planes(cp.hazard_bit, gate))
            var s_u = gemv_cls_set(int(KqFmt.mx4), gather_planes(cp.dev, up), gather_planes(cp.bytes, up), gather_planes(cp.hazard_bit, up))
            var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u, act = act, bias_on = bias ? 1u : 0u, gboff = 0u)
            var pc2 = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u)
            var pca = ActArgs(nelem = uint(rows), act = act, nblk = uint(nblk), bias_on = bias ? 1u : 0u, gboff = 0u, brow = uint(d))
            cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                enc_mx4_gemv_gu_cls(raw2, h2, s_cls, pc, int64(nblk))
                gemv_enc(int(KqFmt.mx4), raw2, h2, s_g, pc2, int64(rows))
                gemv_enc(int(KqFmt.mx4), raw2, h2, s_u, pc2, int64(rows))
                if (bias) {
                    var s_a = cp |> cls_set(fixed_array(pyg, pyu, poq2, pos2, pgb, pub, prex), @@set_q8_actrq_b_cls)
                    enc_q8_actrq_b_cls(raw2, h2, s_a, pca, (int64(rows) / 4l + 255l) / 256l)
                } else {
                    var s_a = cp |> cls_set(fixed_array(pyg, pyu, poq2, pos2), @@set_actrq_cls)
                    enc_q8_actrq_cls(raw2, h2, s_a, pca, (int64(rows) / 4l + 255l) / 256l)
                }
            }
            delete oq
            delete os
            delete y_cls
            delete oq2
            delete os2
            oq <- cp |> plane_as(poq, type<int8>, rows)
            os <- cp |> plane_run(pos)
            y_cls <- cp |> plane_run(py)
            oq2 <- cp |> plane_as(poq2, type<int8>, rows)
            os2 <- cp |> plane_run(pos2)
        }
        var y_g, y_u : array<float>
        y_g |> resize(rows)
        y_u |> resize(rows)
        for (r in range(nreg)) {
            for (row in range(d)) {
                y_g[r * d + row] = mx4_gemv_row_oracle(wqh, wsh, xqh, xsh, r * d * nb + row * nb, nb)
                y_u[r * d + row] = mx4_gemv_row_oracle(wqh, wsh, xqh, xsh, (nreg + r) * d * nb + row * nb, nb)
            }
        }
        let badg = mismatch_approx(y_cls, y_g)
        var y_gp := y_g   //! the gate rows' control: one element pushed past the bar must red
        y_gp[0] += 1.0 + 2.0 * logits_maxabs(y_g)
        let badgp = mismatch_approx(y_cls, y_gp)
        //! the activated reference row: each slot row's expert biases added before the act
        var a_ref <- [for (rg in range(nblk * 32)); act_mul_ref(y_g[rg] + gb[int(rex[rg / d]) * d + rg % d], y_u[rg] + ub[int(rex[rg / d]) * d + rg % d], act)]
        let tag = "mx4 gu {nreg} x {d}{bias ? " biased" : ""}"
        t |> success(badg == 0, "{tag}: the gate rows match the scalar dot ({badg} of {rows} off)")
        t |> success(badgp == 1, "{tag}: the gate rows' bar reds one poisoned element ({badgp})")
        delete y_gp
        gu_blocks_hold(t, tag, oq, os, a_ref, nblk)
        delete a_ref
        let bad = mismatch_q8(oq, os, oq2, os2, 0.0, 0)
        t |> success(bad == 0, "{tag}: the hidden rows match the split path byte for byte ({bad} of {rows} quants and {nblk} scales off)")
        delete wqh
        delete wsh
        delete xqh
        delete xsh
        delete gb
        delete ub
        delete rex
        delete gu
        delete oq
        delete os
        delete oq2
        delete os2
        delete y_cls
        delete y_g
        delete y_u
    }
}

[test(description = "The fused mx4 gate and up GEMV with act and Q8_0 requant matches the scalar dots (gate rows within 2e-3, quants within a step), biased clamped swiglu and plain silu, and the split path byte for byte")]
def test_vkd_mx4_gemv_gu(t0 : T?) {
    t0 |> run("mx4 gate + up GEMVs, the biased clamped-swiglu act and its Q8_0 requant in one dispatch == the scalar dot and the split path (gpt-oss's routed step)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(ensure_mx4_gemv_gu_cls() && ensure_mx4_gemv_cls() && ensure_q8_actrq_b_cls() && ensure_q8_actrq_cls())) {   //! the split path's rails for the byte compare
                t |> skip("no Vulkan device")
                return
            }
            mx4_gemv_gu_run(t, 64, 3, true)     //! two blocks a slot, the biases past the clamp
            mx4_gemv_gu_run(t, 2880, 4, true)   //! gpt-oss's four slots of 2880
            mx4_gemv_gu_run(t, 64, 3, false)    //! the plain silu form, no bias plane
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the fused gate + up + act + Q8_0 requant dispatch against the CPU oracle: the two q8 GEMVs in the scalar order,
//! the activation, and the block quant of the hidden row - the dequantized row within a quant step of the oracle's,
//! the scales within the GEMV bar, under both activations and at a width whose block count is off the 16-block lane pass
def private q8_gemv_gu_run(t; n, hid : int; act : uint) {
    let nb = n / 32
    let nblk_out = hid / 32
    let totblk = hid * nb
    var gqh, gsh, uqh, ush : array<uint>
    q8_plane(totblk, 1u, 71u, 1u, 3u, gqh, gsh)
    q8_plane(totblk, 3u, 5u, 7u, 11u, uqh, ush)
    var xqh <- hashed_words(nb * 8, 17u, 9u)
    var xsh <- row_fill(nb, 1, 0, 0.125, -0.25, 5)
    var oq : array<int8>
    var os : array<float>
    with_cell_planes() $(var cp : CellPlanes) {
        let pg = cp |> in_plain(gqh)
        let pgs = cp |> in_plain(gsh)
        let pu = cp |> in_plain(uqh)
        let pus = cp |> in_plain(ush)
        let pxq = cp |> in_plain(xqh)
        let pxs = cp |> in_(xsh)
        let poq = cp |> out_words(int64(hid), NAN_SENTINEL_BITS)
        let pos = cp |> out_(nblk_out)
        var s_cls = cp |> cls_set(fixed_array(pg, pgs, pu, pus, pxq, pxs, poq, pos), @@set_q8_gemv_gu_n1_cls)
        var pc = GuNArgs(n = uint(n), d = uint(hid), gblk = 0u, ublk = 0u, act = act, ncols = 1u)
        cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
            enc_q8_gemv_gu_n1_cls(raw, h, s_cls, pc, int64(nblk_out))
        }
        delete oq
        oq <- cp |> plane_as(poq, type<int8>, hid)
        delete os
        os <- cp |> plane_run(pos)
    }
    // the oracle: the q8 GEMM oracle over one record with the x row as its one column, per plane, then the activation
    let one_row <- [0u, 0u, 1u, 0u]
    var g_ref, u_ref : array<float>
    g_ref |> resize(hid)
    u_ref |> resize(hid)
    q8_gemm_oracle(gqh, gsh, xqh, xsh, one_row, 1, n, hid, g_ref)
    q8_gemm_oracle(uqh, ush, xqh, xsh, one_row, 1, n, hid, u_ref)
    var hidden : array<float>
    hidden |> resize(hid)
    for (row in range(hid)) {
        hidden[row] = act_mul_ref(g_ref[row], u_ref[row], act)
    }
    gu_blocks_hold(t, "q8 gu act {act} n {n} hid {hid}", oq, os, hidden, nblk_out)
    delete hidden
    delete gqh
    delete gsh
    delete uqh
    delete ush
    delete xqh
    delete xsh
    delete oq
    delete os
}

[test(description = "The fused q8 gate and up GEMV with act and Q8_0 requant matches the CPU chain, scales matching and quants within a step, under gelu at 36 blocks deep and silu and clamped swiglu at 16")]
def test_vkd_q8_gemv_gu(t0 : T?) {
    t0 |> run("fused q8 gate + up GEMV + act + Q8_0 requant == the CPU oracle (gelu, silu and the clamped swiglu; 36 and 16 blocks deep)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_gu_n1_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            q8_gemv_gu_run(t, 1152, 256, ACT_GELU)   // gemma-3-1b's dim: 36 blocks, a partial third lane pass; eight requant blocks
            q8_gemv_gu_run(t, 512, 96, ACT_SILU)    // 16 blocks: exactly one lane pass; three blocks
            q8_gemv_gu_run(t, 512, 96, ACT_OAI)   //! the third branch of the kernel's act select, gpt-oss's clamped swiglu
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the fused per-layer-embedding tail: gelu(gate) x the side row, its Q8_0 blocks and the proj GEMV in one dispatch,
//! against the same chain in the scalar order; the bar is the dot envelope (a one-step quant flip at a rounding tie
//! sits far under it), with a poisoned expectation that must red
def private q8_gemv_pleact_run(t; n, d : int) {
    let nb = n / 32
    let totblk = d * nb
    var wqh, wsh : array<uint>
    q8_plane(totblk, 5u, 19u, 3u, 7u, wqh, wsh)
    var gh <- row_fill(n, 37, 0, 0.06, 3.0, 101)
    var sh <- row_fill(3 * n, 29, 0, 0.05, 2.0, 83)   // three layers' side rows: the cell reads the middle one
    var y_cls : array<float>
    with_cell_planes() $(var cp : CellPlanes) {
        let py = cp |> out_(d)
        var s_cls = cp |> cls_set(fixed_array(cp |> in_plain(wqh), cp |> in_plain(wsh), cp |> in_(gh), cp |> in_(sh), py), @@set_q8_gemv_pleact_cls)
        var pc = PleActArgs(n = uint(n), d = uint(d), wblk = 0u, ubase = uint(n), act = ACT_GELU)
        let rpw = 4l * g_gpu.rows_per_wg
        cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
            enc_q8_gemv_pleact_cls(raw, h, s_cls, pc, (int64(d) + rpw - 1l) / rpw)
        }
        delete y_cls
        y_cls <- cp |> plane_run(py)
    }
    // the oracle: the activated row through the engine's Q8_0 quantizer, then each row's dot in the scalar block order
    let act <- [for (e in range(n)); act_mul_ref(gh[e], sh[n + e], true)]
    var qx <- q8_roundtrip(act, int64(n), false)
    var xq <- [for (q in qx.xq); int(q)]
    var xs <- qx.xs
    delete qx
    var bad = 0
    var pbad = 0
    for (row in range(d)) {
        var acc = 0.0
        var env = 0.0
        for (b in range(nb)) {
            let wb = row * nb + b
            let ws16 = wb % 2 == 0 ? unpackHalf2x16(wsh[wb / 2]).x : unpackHalf2x16(wsh[wb / 2]).y
            var idot = 0
            var ienv = 0
            for (j in range(32)) {
                let w = int(int8(uint8((wqh[wb * 8 + j / 4] >> uint((j % 4) * 8)) & 0xFFu)))
                idot += w * xq[b * 32 + j]
                ienv += abs(w * xq[b * 32 + j])
            }
            acc += float(idot) * ws16 * xs[b]
            env += float(ienv) * abs(ws16) * xs[b]
        }
        let bar = 2e-3 * env + 1e-6
        if (!(abs(y_cls[row] - acc) <= bar)) {
            bad++
        }
        if (abs(y_cls[row] - (acc + 3.0 * bar)) <= bar) {   // the control: the expectation pushed three bars must miss
            pbad++
        }
    }
    t |> success(bad == 0, "q8 pleact n {n} d {d}: the proj row matches the CPU chain ({bad} of {d} rows off)")
    t |> success(pbad == 0, "q8 pleact n {n} d {d}: the bar reds a poisoned expectation on every row ({pbad} passed)")
    delete wqh
    delete wsh
    delete gh
    delete sh
    delete xq
    delete xs
    delete y_cls
}

//! the q8 GEMV with the residual step as its last workgroup's epilogue, against the GEMV in the scalar block order and
//! `ArRq`'s math on the CPU: the residual row updated in place, the normed (or raw) row's Q8_0 blocks; the counter
//! reads zero after the dispatch; a poisoned expectation must red
//! `abias`: the GEMV's row takes a bias row out of the norms plane (its third row here) before the add - gpt-oss's attention output bias
//! the GEMV-epilogue cells' host fixture: the q8 weight plane over `d` rows of `n`, the Q8_0 x row, the residual row,
//! and three rows in the norms plane - the post norm at 0, the next norm at d, the bias row at 2d
struct GemvArFixture {
    wqh : array<uint>
    wsh : array<uint>
    xqh : array<uint>
    xsh : array<float>
    xres : array<float>
    wnh : array<float>
}

def private q8_gemv_ar_fixture(n, d : int) : GemvArFixture {
    let nb = n / 32
    let totblk = d * nb
    var fx <- GemvArFixture(wqh <- hashed_words(totblk * 8, 3u, 29u), wsh <- ws_plane(totblk / 2 + 1, 5u, 1u),
        xqh <- hashed_words(nb * 8, 13u, 7u), xsh <- row_fill(nb, 1, 0, 0.1, -0.2, 7), xres <- row_fill(d, 43, 0, 0.4, 19.0, 97))
    fx.wnh |> resize(3 * d)
    for (i in range(2 * d)) {
        fx.wnh[i] = 0.8 + float(i % 9) * 0.05
    }
    for (i in range(d)) {
        fx.wnh[2 * d + i] = float((i * 31) % 67) * 0.6 - 19.8   //! a bias of the residual row's own magnitude, so a dropped add is loud
    }
    return <- fx
}

//! the q8 GEMV + residual step's ten planes over the fixture, in `set_q8_gemv_ar_cls`'s binding order: the GEMV's y row at 4,
//! the residual row in place at 5, the norm rows at 6, the quants at 7, the scales at 8
def private gemv_ar_planes(var cp; fx : GemvArFixture; d : int) : int[10] {   //! `cp` untyped: the CellPlanes type lives behind the `?vulkan` require, and a typed signature breaks the compile where the module is absent
    let pwq = cp |> in_plain(fx.wqh)
    let pws = cp |> in_plain(fx.wsh)
    let pxq = cp |> in_plain(fx.xqh)
    let pxs = cp |> in_plain(fx.xsh)
    let py = cp |> out_(d)
    let pxr = cp |> io_(fx.xres)
    let pwn = cp |> in_(fx.wnh)
    let poq = cp |> out_words(int64(d), NAN_SENTINEL_BITS)
    let pos = cp |> out_(d / 32)
    let pcnt = cp |> out_words(16l, 0u)
    return fixed_array(pwq, pws, pxq, pxs, py, pxr, pwn, poq, pos, pcnt)
}

def private q8_gemv_ar_run(t; n, d : int; pre_on, raw : bool; ascale : float; abias : bool = false; rot : bool = false) {
    let nblk_out = d / 32
    var fx <- q8_gemv_ar_fixture(n, d)
    let eps = 1.0e-6
    var xr_cls : array<float>
    var oq : array<int8>
    var os : array<float>
    var cnt_after : array<uint>
    with_cell_planes() $(var cp : CellPlanes) {
        let pl = gemv_ar_planes(cp, fx, d)
        var s_cls = rot ? cp |> cls_set(pl, @@set_q8_gemv_ar_rot_cls) : cp |> cls_set(pl, @@set_q8_gemv_ar_cls)
        var pc = GemvArArgs(n = uint(n), d = uint(d), wblk = 0u, xblk = 0u, add_on = 1u, woff = uint(d), pwoff = 0u,
            pre_on = pre_on ? 1u : 0u, no_norm = raw ? 1u : 0u, eps = eps, ascale = ascale, abias_on = abias ? 1u : 0u, aboff = uint(2 * d))
        let rpw = 4l * g_gpu.rows_per_wg
        cp |> cell_record() $(rw : VkCommandBuffer; var h : VkHaz) {
            if (rot) {
                enc_q8_gemv_ar_rot_cls(rw, h, s_cls, pc, (int64(d) + rpw - 1l) / rpw)
            } else {
                enc_q8_gemv_ar_cls(rw, h, s_cls, pc, (int64(d) + rpw - 1l) / rpw)
            }
        }
        delete xr_cls
        xr_cls <- cp |> plane_run(pl[5])
        delete oq
        oq <- cp |> plane_as(pl[7], type<int8>, d)
        delete os
        os <- cp |> plane_run(pl[8])
        delete cnt_after
        cnt_after <- cp |> plane_as(pl[9], type<uint>, 4)
    }
    // the oracle: the q8 GEMM oracle over one record with the x row as its one column, then the residual step's math
    let one_row <- [0u, 0u, 1u, 0u]
    var y : array<float>
    y |> resize(d)
    q8_gemm_oracle(fx.wqh, fx.wsh, fx.xqh, fx.xsh, one_row, 1, n, d, y)
    if (abias) {
        for (k in range(d)) {
            y[k] += fx.wnh[2 * d + k]
        }
    }
    var aref := y   //! the add partner the step sees: the normed GEMV row under pre_on, the raw row otherwise
    if (pre_on) {
        rmsnorm(unsafe(addr<float?>(aref[0])), unsafe(addr<float const?>(y[0])), unsafe(addr<float const?>(fx.wnh[0])), int64(d), eps)
    }
    var xr_ref <- [for (k in range(d)); (fx.xres[k] + aref[k]) * ascale]
    var normed := xr_ref
    if (!raw) {
        rmsnorm(unsafe(addr<float?>(normed[0])), unsafe(addr<float const?>(xr_ref[0])), unsafe(addr<float const?>(fx.wnh[d])), int64(d), eps)
    }
    //! the residual bar: the step's own rounding on the row, plus the GEMV's on the partner it adds - a 512-deep dot whose
    //! terms cancel lands a few 1e-4 of its magnitude off the oracle's order (two rows of 2816 read 3e-4 at gemma-4-26B's width)
    var badx = 0
    var pbadx = 0
    for (k in range(d)) {
        let bar = 1e-4 * abs(xr_ref[k]) + 1e-4 + 4e-4 * abs(aref[k]) * ascale
        if (!(abs(xr_cls[k] - xr_ref[k]) <= bar)) {
            badx++
        }
        if (abs(xr_cls[k] - (xr_ref[k] + 0.1 * abs(xr_ref[k]) + 0.1)) > bar) {   //! the control: an expectation pushed a tenth off must red
            pbadx++
        }
    }
    let off = q8_blocks_off(oq, os, normed, nblk_out)
    let tag = "n {n} d {d} pre {pre_on ? 1 : 0} raw {raw ? 1 : 0} bias {abias ? 1 : 0}{rot ? " rotated" : ""}"
    t |> success(badx == 0, "q8 gemv+ar {tag}: the residual row matches the oracle ({badx} of {d} off)")
    t |> success(pbadx == d, "q8 gemv+ar {tag}: the residual bar reds an oracle row pushed a tenth off ({pbadx} of {d} red)")
    t |> success(off.scales == 0, "q8 gemv+ar {tag}: the block scales match ({off.scales} of {nblk_out} off)")
    t |> success(off.values == 0, "q8 gemv+ar {tag}: the dequantized row sits within a quant step ({off.values} of {d} off, the worst {off.worst} steps at {off.worst_at})")
    t |> success(cnt_after[0] == 0u, "q8 gemv+ar {tag}: the arrival counter reads zero after the dispatch ({cnt_after[0]})")
    t |> success(off.poison_inside == 0, "q8 gemv+ar {tag}: the bar reds a poisoned oracle element in every block ({off.poison_inside} passed)")
    delete fx
    delete xr_cls
    delete oq
    delete os
    delete cnt_after
    delete y
    delete xr_ref
    delete normed
}

[test(description = "The q8 GEMV with the residual step as its last workgroup epilogue matches the CPU chain on the residual row and Q8_0 blocks for sandwich, raw, plain and biased steps at several widths, the counter back at zero")]
def test_vkd_q8_gemv_ar(t0 : T?) {
    t0 |> run("q8 GEMV with the residual step as its last workgroup's epilogue == the CPU chain (the sandwich step, the raw-quant step, a plain step)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_ar_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            q8_gemv_ar_run(t, 512, 1152, true, false, 1.0)    // gemma-3-1b's wo step: the add partner normed first, then the FFN norm's quant
            q8_gemv_ar_run(t, 256, 1536, true, true, 1.0)     // an E-series down step: the row quantized as it is for the PLE gate
            q8_gemv_ar_run(t, 512, 1024, false, false, 0.5)   // a plain step under an output scale
            q8_gemv_ar_run(t, 512, 1024, false, false, 1.0, true)   // gpt-oss's wo step: the output bias row added before the residual
            q8_gemv_ar_run(t, 512, 1152, true, false, 1.0, true)    // a sandwich-normed wo step with an output bias: the bias rides the partner before its norm
            q8_gemv_ar_run(t, 512, 2816, true, false, 1.0)    // gemma-4-26B's wo step: two whole four-column rounds and a three-column tail
            q8_gemv_ar_run(t, 512, 2816, false, false, 1.0)   // the same width on the plain step (the four-column arm's tail)
            q8_gemv_ar_run(t, 896, 896, false, false, 1.0)    //! Qwen2.5-0.5B's wo step: a width off the four-column round's 1024, so the round's clamped loads pull the last block's line ahead of its writes - the re-read must be coherent
            q8_gemv_ar_run(t, 4864, 896, false, false, 1.0)   // ... and its down step: 152 blocks, whole passes then a guarded tail
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The q8 GEMV + residual step's rotated alternate matches the CPU chain at rows of whole passes (K 2048 and K 6144), of whole passes then a guarded tail, and under one pass, and under its bit the class's slot builds the alternate's words, its own with the bit off")]
def test_vkd_q8_gemv_ar_rot(t0 : T?) {
    t0 |> run("the rotated q8 GEMV + residual step == the CPU chain, and serves the q8_gemv_ar_cls slot under its bit") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_ar_cls() || !ensure_q8_gemv_ar_rot_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            q8_gemv_ar_run(t, 2048, 1024, false, false, 1.0, false, true)   // whole passes at K 2048, the rows' walks all apart
            q8_gemv_ar_run(t, 6144, 1536, true, true, 1.0, false, true)     // an E-series down step at its own width
            q8_gemv_ar_run(t, 4864, 896, false, false, 1.0, false, true)    // whole passes then a guarded tail
            q8_gemv_ar_run(t, 256, 1536, true, true, 1.0, false, true)      // under one pass on a 32-lane subgroup: nothing to rotate
            if (vk_alt_pinned()) {
                t |> skip("DASLLAMA_VK_ALT_STAMPS pins the set: the slot legs cannot toggle it")
                return
            }
            let saved = vk_alt_stamps()
            let rules = vk_alt_device_rules_()
            set_vk_alt_device_rules_(false)   // the legs toggle the bit themselves: an AMD device's own rule would hold it on
            set_vk_alt_stamps(saved | (1l << int64(VK_ALT_Q8_AR_ROT)))
            vkd_pipes_rebuild()
            verify(ensure_q8_gemv_ar_cls(), "the slot must build under the bit")
            t |> equal(vkd_slot_kernel("q8_gemv_ar_cls_spv"), "q8_gemv_ar_rot_cls_spv", "under the bit the slot serves the rotated alternate")
            set_vk_alt_stamps(saved & ~(1l << int64(VK_ALT_Q8_AR_ROT)))
            vkd_pipes_rebuild()
            verify(ensure_q8_gemv_ar_cls(), "the slot must build with the bit off")
            t |> equal(vkd_slot_kernel("q8_gemv_ar_cls_spv"), "q8_gemv_ar_cls_spv", "control: with the bit off the slot is its own stamp")
            set_vk_alt_stamps(saved)
            set_vk_alt_device_rules_(true)
            t |> equal(vk_alt_served(), saved | vk_alt_device_set(), "the served set is the box's and the device's own rule bits ({vk_alt_device_set()})")
            if (g_gpu.vendor == VK_VENDOR_AMD) {
                t |> success((vk_alt_served() & (1l << int64(VK_ALT_Q8_AR_ROT))) != 0l, "an AMD device serves the rotated alternate by its rule, whatever set the box stores")
            } else {
                t |> equal(vk_alt_device_set() & (1l << int64(VK_ALT_Q8_AR_ROT)), 0l, "control: this device's own rules carry no rotated-GEMV bit")
            }
            set_vk_alt_device_rules_(rules)
            vkd_pipes_rebuild()
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the epilogue's residual step against the row kernel fed the GEMV's own y row - the same residual row and norms, the
//! updated row, the quants and the scales bit for bit: the N-row command's sites take the row kernel where the one-row
//! command's take the epilogue, and the regions cells hold the two commands bit for bit
def private q8_gemv_ar_twin_run(t; n, d : int; pre_on : bool; ascale : float) {
    let nblk_out = d / 32
    var fx <- q8_gemv_ar_fixture(n, d)
    let eps = 1.0e-6
    var xr_epi_h : array<float>
    var oq_epi_h : array<uint>
    var os_epi_h, xr_row_h : array<float>
    var oq_row_h : array<uint>
    var os_row_h : array<float>
    with_cell_planes() $(var cp : CellPlanes) {
        let pl = gemv_ar_planes(cp, fx, d)
        let pxr_row = cp |> io_(fx.xres)
        let poq_row = cp |> out_words(int64(d), NAN_SENTINEL_BITS)
        let pos_row = cp |> out_(nblk_out)
        var s_epi = cp |> cls_set(pl, @@set_q8_gemv_ar_cls)
        var s_row = cp |> cls_set(fixed_array(pxr_row, pl[4], pl[6], poq_row, pos_row), @@set_cls_ar_rq_b)
        var pc = GemvArArgs(n = uint(n), d = uint(d), wblk = 0u, xblk = 0u, add_on = 1u, woff = uint(d), pwoff = 0u,
            pre_on = pre_on ? 1u : 0u, no_norm = 0u, eps = eps, ascale = ascale, abias_on = 0u, aboff = uint(2 * d))
        let rpw = 4l * g_gpu.rows_per_wg
        var pca = GkAddRmsArgs(dim = uint(d), add_on = 1u, woff = uint(d), eps = eps, ascale = ascale, pre_on = pre_on ? 1u : 0u, pwoff = 0u)
        cp |> cell_record() $(rw : VkCommandBuffer; var h : VkHaz) {
            enc_q8_gemv_ar_cls(rw, h, s_epi, pc, (int64(d) + rpw - 1l) / rpw)
            enc_cls_ar_rq_b(rw, h, s_row, pca, 1l)
        }
        delete xr_epi_h
        xr_epi_h <- cp |> plane_run(pl[5])
        delete oq_epi_h
        oq_epi_h <- cp |> plane_as(pl[7], type<uint>, d / 4)
        delete os_epi_h
        os_epi_h <- cp |> plane_run(pl[8])
        delete xr_row_h
        xr_row_h <- cp |> plane_run(pxr_row)
        delete oq_row_h
        oq_row_h <- cp |> plane_as(poq_row, type<uint>, d / 4)
        delete os_row_h
        os_row_h <- cp |> plane_run(pos_row)
    }
    let tag = "n {n} d {d} pre {pre_on ? 1 : 0}"
    t |> success(xr_epi_h[0] != fx.xres[0], "q8 gemv+ar twin {tag}: the epilogue wrote the residual row")
    t |> success(xr_row_h[0] != fx.xres[0], "q8 gemv+ar twin {tag}: the row kernel wrote the residual row")
    let badx = mismatch_exact(xr_epi_h, xr_row_h)
    let first = first_mismatch(xr_epi_h, xr_row_h, 0, 0, d)
    if (first >= 0) {
        to_log(LOG_INFO, "q8 gemv+ar twin {tag}: first residual mismatch at {first}: epilogue {xr_epi_h[first]} row kernel {xr_row_h[first]}\n")
    }
    t |> success(badx == 0, "q8 gemv+ar twin {tag}: the epilogue's residual row == the row kernel's ({badx} of {d} off)")
    //! the scales and the quants follow the row's reduce, which two shaders of a device that rounds a shader at a time
    //! (`vk_rounds_alike`) land an ulp apart: the scales at the approx bar and the quants a step there, bit for bit elsewhere
    let alike = vk_rounds_alike()
    let bads = alike ? mismatch_exact(os_epi_h, os_row_h) : mismatch_approx(os_epi_h, os_row_h)
    t |> success(bads == 0, "q8 gemv+ar twin {tag}: the epilogue's block scales {alike ? "==" : "sit at the approx bar of"} the row kernel's ({bads} of {nblk_out} off)")
    var os_poison := os_row_h
    os_poison[nblk_out - 1] = os_poison[nblk_out - 1] * 1.25 + 0.25
    t |> equal(alike ? mismatch_exact(os_epi_h, os_poison) : mismatch_approx(os_epi_h, os_poison), bads + 1, "q8 gemv+ar twin {tag}: the scales' compare reds one poisoned scale")
    delete os_poison
    let badq = mismatch_qbytes(oq_epi_h, oq_row_h, alike ? 0 : 1)
    t |> success(badq == 0, "q8 gemv+ar twin {tag}: the epilogue's quants {alike ? "==" : "sit within a step of"} the row kernel's ({badq} of {d} off)")
    delete fx
    delete xr_epi_h
    delete xr_row_h
    delete oq_epi_h
    delete oq_row_h
    delete os_epi_h
    delete os_row_h
}

[test(description = "The q8 GEMV epilogue residual step equals the cls_ar_rq_b row kernel fed the same y row bit for bit on the residual row, scales and quants - the scales at the approx bar and the quants within a step on a device that rounds a shader at a time - sandwich and plain steps at gemma widths")]
def test_vkd_q8_gemv_ar_row_twin(t0 : T?) {
    t0 |> run("q8 GEMV epilogue's residual step == the row kernel fed the same y row, bit for bit (the sandwich step and the plain step)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_ar_cls() || !ensure_cls_ar_rq_b()) {
                t |> skip("no Vulkan device")
                return
            }
            q8_gemv_ar_twin_run(t, 512, 1152, true, 1.0)    // gemma-3-1b's wo step
            q8_gemv_ar_twin_run(t, 2048, 2304, true, 1.0)   // gemma-2-2b's wo step: eight heads of 256 into the 2304 residual
            q8_gemv_ar_twin_run(t, 9216, 2304, true, 1.0)   // gemma-2-2b's down step
            q8_gemv_ar_twin_run(t, 512, 1024, false, 0.5)   // a plain step under an output scale
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! one output plane of an N-form cell: its name in the asserts, the 32-bit words one column holds, whether the two forms'
//! words are the same by claim - a plane whose words differ by design (a feed word carrying its row) is the caller's compare -
//! and the words under its first column's base
struct NformPlane {
    name : string
    words : int
    cmp : bool = true
    head : int
    approx : bool   //! the plane's words are floats held at the approx bar and not word for word: a device that rounds a shader at a time (`vk_rounds_alike`)
}

//! the output planes of one form as the blocks bind them: plane p's device buffer and its bytes
struct NformOuts {
    bufs : array<uint64>
    bytes : array<int64>
}

//! the two forms' output planes read back: `one[p]` over every column of the extent, column c at c * (head + words) + head;
//! `nf[p]` the last count's, column c at head + c * words (`head` and `words` plane p's)
struct NformPlanes {
    one : array<array<uint>>
    nf : array<array<uint>>
}

//! a read-back plane's words as the floats the kernel stored
def private plane_floats(w : array<uint>) : array<float> => <- [for (x in w); uint_bits_to_float(x)]

//! the words of `ncols` live columns of a plane off between the forms; a live column the N form never wrote - every word still the sentinel - counts whole
def private nform_plane_mismatch(one, nf : array<uint>; ncols, head, words : int; approx : bool = false) : int {
    var bad = 0
    for (c in range(ncols)) {
        let nbase = head + c * words
        let obase = c * (head + words) + head
        var sentinels = 0
        for (i in range(words)) {
            if (nf[nbase + i] == NAN_SENTINEL_BITS) {
                sentinels++
            }
        }
        if (sentinels == words) {
            bad += words
            continue
        }
        for (i in range(words)) {
            if (approx) {
                let a = uint_bits_to_float(nf[nbase + i])
                let b = uint_bits_to_float(one[obase + i])
                if (!(abs(a - b) <= APPROX_REL * max(abs(a), abs(b)))) {
                    bad++
                }
            } elif (nf[nbase + i] != one[obase + i]) {
                bad++
            }
        }
    }
    return bad
}

//! the asserts behind `nform_cols_cell` at one count: every compared plane's live columns word for word, the words under each
//! plane's head and the slots past the last live column still the sentinel, and one poisoned word of the first compared plane reddening its compare
def private nform_cols_compare(t : T?; tag : string; ncols, ncol_max : int; planes : array<NformPlane>; var r : NformPlanes) {
    var stale = 0
    var poisoned = false
    for (p in range(length(planes))) {
        let pl = planes[p]
        if (pl.cmp) {
            let bad = nform_plane_mismatch(r.one[p], r.nf[p], ncols, pl.head, pl.words, pl.approx)
            t |> success(bad == 0, "{tag}: {pl.name} over the live columns are the one form's {pl.approx ? "at the approx bar" : "word for word"} ({bad} of {ncols * pl.words} words off)")
            if (!poisoned) {
                poisoned = true
                let at = pl.head + (ncols - 1) * pl.words + pl.words / 2
                let kept = r.nf[p][at]
                r.nf[p][at] = pl.approx ? kept ^ 0x00400000u : kept ^ 0x55u   // a float's top mantissa bit moves it a quarter or more; a word's low bits move it at all
                t |> equal(nform_plane_mismatch(r.one[p], r.nf[p], ncols, pl.head, pl.words, pl.approx), 1, "{tag}: the bar on {pl.name} reds one poisoned word")
                r.nf[p][at] = kept
            }
        }
        for (i in range(pl.head)) {
            if (r.nf[p][i] != NAN_SENTINEL_BITS) {
                stale++
            }
        }
        for (i in range(pl.head + ncols * pl.words, pl.head + (ncol_max + 1) * pl.words)) {
            if (r.nf[p][i] != NAN_SENTINEL_BITS) {
                stale++
            }
        }
    }
    t |> success(stale == 0, "{tag}: the words under the base and the slots past the last live column keep the sentinel ({stale} written)")
}

//! one N-form-vs-one-form cell: `one_col(c, raw, h, outs)` records the one form for column `c` of the extent `ncol_max`,
//! `n_form(ncols, raw, h, outs)` the N form at each count of `counts`; the output planes are made here - one slot past the
//! extent, plane p's one form the cell's plane 2p and its N form 2p + 1 - NaN-filled before every run, copied back under the
//! hazard mask `bits`, compared by `nform_cols_compare` and returned
def private nform_cols_cell(t : T?; tag : string; counts : array<int>; ncol_max : int; planes : array<NformPlane>; bits : uint; one_col; n_form) : NformPlanes {
    var res : NformPlanes
    static_if (typeinfo builtin_module_exists(vulkan)) {
        with_cell_planes() $(var cp : CellPlanes) {
            let np = length(planes)
            var one_outs, n_outs : NformOuts
            for (pl in planes) {
                let po = cp |> out_words(int64(pl.head + pl.words) * 4l, NAN_SENTINEL_BITS, bits)
                let pn = cp |> out_words(int64(pl.head + pl.words * (ncol_max + 1)) * 4l, NAN_SENTINEL_BITS, bits)
                one_outs.bufs |> push(cp.dev[po])
                one_outs.bytes |> push(cp.bytes[po])
                n_outs.bufs |> push(cp.dev[pn])
                n_outs.bytes |> push(cp.bytes[pn])
            }
            res.one |> resize(np)
            res.nf |> resize(np)
            for (c in range(ncol_max)) {
                for (p in range(np)) {
                    cp |> plane_refill(2 * p)
                }
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    invoke(one_col, c, raw, h, one_outs)
                }
                for (p in range(np)) {
                    res.one[p] |> push_from(plane_as(cp, 2 * p, type<uint>, int(cp.bytes[2 * p] / 4l)))
                }
            }
            for (ncols in counts) {
                for (p in range(np)) {
                    cp |> plane_refill(2 * p + 1)
                }
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    invoke(n_form, ncols, raw, h, n_outs)
                }
                for (p in range(np)) {
                    delete res.nf[p]
                    res.nf[p] <- plane_as(cp, 2 * p + 1, type<uint>, int(cp.bytes[2 * p + 1] / 4l))
                }
                nform_cols_compare(t, "{tag} at {ncols} column(s)", ncols, ncol_max, planes, res)
            }
            delete one_outs
            delete n_outs
        }
    }
    return <- res
}

//! the one-row columns against the CPU chain: per column the q8 GEMM oracle over one record with the x row as its one column,
//! per plane, then the activation - its block scales within 2e-3, the dequantized hidden row within a quant step
def private q8_gemv_gu_oracle_cols(t; tag : string; oq_w, os_w : array<uint>; gqh, gsh, uqh, ush, xqh : array<uint>; xsh : array<float>; n, hid, ncols : int; act : uint) {
    let nb = n / 32
    let nblk_out = hid / 32
    let one_rec <- [0u, 0u, 1u, 0u]
    var obad = 0
    var obads = 0
    var opoison = 0
    for (c in range(ncols)) {
        var inscope xq_c : array<uint>
        var inscope xs_c : array<float>
        xq_c |> resize(nb * 8)
        xs_c |> resize(nb)
        for (i in range(nb * 8)) {
            xq_c[i] = xqh[c * nb * 8 + i]
        }
        for (i in range(nb)) {
            xs_c[i] = xsh[c * nb + i]
        }
        var inscope g_ref, u_ref : array<float>
        g_ref |> resize(hid)
        u_ref |> resize(hid)
        q8_gemm_oracle(gqh, gsh, xq_c, xs_c, one_rec, 1, n, hid, g_ref)
        q8_gemm_oracle(uqh, ush, xq_c, xs_c, one_rec, 1, n, hid, u_ref)
        var inscope act_c <- [for (e in range(hid)); act_mul_ref(g_ref[e], u_ref[e], act)]
        var inscope oq_c <- [for (e in range(hid)); int8(uint8((oq_w[c * (hid / 4) + e / 4] >> uint((e % 4) * 8)) & 0xFFu))]
        var inscope os_c <- [for (b in range(nblk_out)); uint_bits_to_float(os_w[c * nblk_out + b])]
        let off = q8_blocks_off(oq_c, os_c, act_c, nblk_out)
        obads += off.scales
        obad += off.values
        opoison += off.poison_inside
        delete act_c
        delete oq_c
        delete os_c
        delete g_ref
        delete u_ref
        delete xq_c
        delete xs_c
    }
    t |> success(obads == 0, "one-row fused gate-up {tag}: every column's block scales match the CPU oracle ({obads} of {nblk_out * ncols} off)")
    t |> success(obad == 0, "one-row fused gate-up {tag}: every column's dequantized hidden row sits within a quant step of the CPU oracle ({obad} of {hid * ncols} off)")
    t |> success(opoison == 0, "one-row fused gate-up {tag}: the bar reds a poisoned oracle element in every block ({opoison} passed)")
}

//! the fused gate-up GEMV's N-column form over `ncols` columns against the one-row kernel run a column at a time, word for
//! word through `nform_cols_cell`; the one-row columns over the extent against the CPU chain
def private q8_gemv_gu_n_run(t; n, hid, ncols : int; act : uint) {
    let nb = n / 32
    let nblk_out = hid / 32
    let totblk = hid * nb
    let wq_bytes = int64(totblk) * 32l
    let ws_bytes = int64(totblk) * 2l
    let xq_bytes = int64(nb) * 32l
    let xs_bytes = int64(nb) * 4l
    let ncol_max = max(ncols, 8)
    var gqh, gsh, uqh, ush : array<uint>
    q8_plane(totblk, 1u, 71u, 1u, 3u, gqh, gsh)
    q8_plane(totblk, 3u, 5u, 7u, 11u, uqh, ush)
    var xqh <- hashed_words(nb * 8 * ncol_max, 17u, 9u)
    var xsh <- row_fill(nb * ncol_max, 1, 0, 0.125, -0.25, 5)
    let gqd = make_device_buf(wq_bytes)
    let gsd = make_device_buf(ws_bytes)
    let uqd = make_device_buf(wq_bytes)
    let usd = make_device_buf(ws_bytes)
    let xqd = make_device_buf(xq_bytes)
    let xsd = make_device_buf(xs_bytes)
    let xqd_n = make_device_buf(xq_bytes * int64(ncols))
    let xsd_n = make_device_buf(xs_bytes * int64(ncols))
    let gbits = fixed_array(1u, 2u, 4u, 8u, 16u, 32u, 64u, 64u)
    let shape = "n {n} hid {hid} act {act}"
    unsafe {
        upload_region_at(gqd, 0l, addr<uint8 const?>(gqh[0]), wq_bytes)
        upload_region_at(gsd, 0l, addr<uint8 const?>(gsh[0]), ws_bytes)
        upload_region_at(uqd, 0l, addr<uint8 const?>(uqh[0]), wq_bytes)
        upload_region_at(usd, 0l, addr<uint8 const?>(ush[0]), ws_bytes)
        upload_region_at(xqd_n, 0l, addr<uint8 const?>(xqh[0]), xq_bytes * int64(ncols))
        upload_region_at(xsd_n, 0l, addr<uint8 const?>(xsh[0]), xs_bytes * int64(ncols))
    }
    var planes <- nform_cols_cell(t, "N-row fused gate-up {shape}", [ncols], ncol_max,
        [NformPlane(name = "the quant bytes", words = hid / 4), NformPlane(name = "the block scales", words = nblk_out)], 64u,
        $(c : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
            unsafe {
                upload_region_at(xqd, 0l, addr<uint8 const?>(xqh[c * nb * 8]), xq_bytes)
                upload_region_at(xsd, 0l, addr<uint8 const?>(xsh[c * nb]), xs_bytes)
            }
            var s_one = set_q8_gemv_gu_n1_cls(fixed_array(gqd, gsd, uqd, usd, xqd, xsd, o.bufs[0], o.bufs[1]),
                fixed_array(wq_bytes, ws_bytes, wq_bytes, ws_bytes, xq_bytes, xs_bytes, o.bytes[0], o.bytes[1]), gbits)
            var pc1 = GuNArgs(n = uint(n), d = uint(hid), gblk = 0u, ublk = 0u, act = act, ncols = 1u)
            enc_q8_gemv_gu_n1_cls(raw, h, s_one, pc1, int64(nblk_out))
        },
        $(nc : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
            var s_n = q8_gemv_gu_n_set(fixed_array(gqd, gsd, uqd, usd, xqd_n, xsd_n, o.bufs[0], o.bufs[1]),
                fixed_array(wq_bytes, ws_bytes, wq_bytes, ws_bytes, xq_bytes * int64(nc), xs_bytes * int64(nc), o.bytes[0], o.bytes[1]), gbits)
            var pc = GuNArgs(n = uint(n), d = uint(hid), gblk = 0u, ublk = 0u, act = act, ncols = uint(nc))
            q8_gemv_gu_n_enc(raw, h, s_n, pc, int64(nblk_out))
        })
    q8_gemv_gu_oracle_cols(t, shape, planes.one[0], planes.one[1], gqh, gsh, uqh, ush, xqh, xsh, n, hid, ncol_max, act)
    delete planes
    delete gqh
    delete gsh
    delete uqh
    delete ush
    delete xqh
    delete xsh
}

[test(description = "The N-column fused q8 gate-up stamps at 1 to 11 columns equal the one-row kernel run a column at a time word for word, slots past the last column untouched, and the one-row rows match the CPU chain")]
def test_vkd_q8_gemv_gu_n(t0 : T?) {
    t0 |> run("fused q8 gate-up GEMV's N-column stamps == the one-row kernel a column at a time, bit for bit; the one-row rows == the CPU chain") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(ensure_q8_gemv_gu_n1_cls() && q8_gemv_gu_n_ensure(8l))) {
                t |> skip("no Vulkan device")
                return
            }
            q8_gemv_gu_n_run(t, 512, 1152, 4, ACT_SILU)   //! the four-column stamp full
            q8_gemv_gu_n_run(t, 256, 512, 3, ACT_GELU)   //! an odd count on the four-column stamp: its last lane re-dots column 2, a subgroup idles in the quantize
            q8_gemv_gu_n_run(t, 512, 1024, 8, ACT_SILU)   //! the eight-column stamp full: every subgroup a column at 32 lanes, two rounds at 64
            q8_gemv_gu_n_run(t, 256, 512, 5, ACT_SILU)   //! the eight-column stamp at five: three lanes re-dot column 4
            q8_gemv_gu_n_run(t, 256, 512, 2, ACT_GELU)   //! the two-column stamp full
            q8_gemv_gu_n_run(t, 256, 512, 1, ACT_SILU)   //! one column on the two-column stamp: the one-row command's shape through the N form
            q8_gemv_gu_n_run(t, 256, 512, 2, ACT_OAI)   //! the clamped swiglu through the N form
            q8_gemv_gu_n_run(t, 256, 512, 11, ACT_SILU)   //! past the widest stamp: an eight-column tile and a four-column one at `col0` 8
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the N-column form against the one-row dispatches, one a column, word for word through `nform_cols_cell`: the same kernel
//! math in the same order; the one-row form's CPU chain is `q8_gemv_pleact_run`'s at the same widths
def private q8_gemv_pleact_cols_run(t; n, d, ncols : int) {
    let nb = n / 32
    let totblk = d * nb
    let wq_bytes = int64(totblk) * 32l
    let ws_bytes = int64(totblk) * 2l
    let all = 3 * n   // three layers' side rows a column: the cell reads the middle one
    let ncol_max = 8
    var wqh, wsh : array<uint>
    q8_plane(totblk, 5u, 19u, 3u, 7u, wqh, wsh)
    var gh <- row_fill(ncol_max * n, 37, 0, 0.06, 3.0, 101)
    var sh <- row_fill(ncol_max * all, 29, 0, 0.05, 2.0, 83)
    let g_bytes = int64(ncols * n) * 4l
    let s_bytes = int64(ncols * all) * 4l
    let g1_bytes = int64(n) * 4l
    let s1_bytes = int64(all) * 4l
    let wqd = make_device_buf(wq_bytes)
    let wsd = make_device_buf(ws_bytes)
    let gd = make_device_buf(g_bytes)
    let sd = make_device_buf(s_bytes)
    let gd1 = make_device_buf(g1_bytes)
    let sd1 = make_device_buf(s1_bytes)
    let rpw = 4l * g_gpu.rows_per_wg
    let groups = (int64(d) + rpw - 1l) / rpw
    let gbits = fixed_array(1u, 2u, 4u, 8u, 16u)
    unsafe {
        upload_region_at(wqd, 0l, addr<uint8 const?>(wqh[0]), wq_bytes)
        upload_region_at(wsd, 0l, addr<uint8 const?>(wsh[0]), ws_bytes)
        upload_region_at(gd, 0l, addr<uint8 const?>(gh[0]), g_bytes)
        upload_region_at(sd, 0l, addr<uint8 const?>(sh[0]), s_bytes)
    }
    var planes <- nform_cols_cell(t, "q8 pleact n {n} d {d}", [ncols], ncol_max, [NformPlane(name = "the proj rows", words = d)], 16u,
        $(c : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
            unsafe {
                upload_region_at(gd1, 0l, addr<uint8 const?>(gh[c * n]), g1_bytes)
                upload_region_at(sd1, 0l, addr<uint8 const?>(sh[c * all]), s1_bytes)
            }
            var s1 = set_q8_gemv_pleact_cls(fixed_array(wqd, wsd, gd1, sd1, o.bufs[0]), fixed_array(wq_bytes, ws_bytes, g1_bytes, s1_bytes, o.bytes[0]), gbits)
            var pc1 = PleActArgs(n = uint(n), d = uint(d), wblk = 0u, ubase = uint(n), act = ACT_GELU)
            enc_q8_gemv_pleact_cls(raw, h, s1, pc1, groups)
        },
        $(nc : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
            var s_cls = set_q8_gemv_pleact_cls(fixed_array(wqd, wsd, gd, sd, o.bufs[0]), fixed_array(wq_bytes, ws_bytes, g_bytes, s_bytes, o.bytes[0]), gbits)
            var pc = PleActArgs(n = uint(n), d = uint(d), wblk = 0u, ubase = uint(n), act = ACT_GELU, ncols = uint(nc), sstride = uint(all))
            enc_q8_gemv_pleact_cls(raw, h, s_cls, pc, groups)
        })
    delete planes
    delete wqh
    delete wsh
    delete gh
    delete sh
}

[test(description = "The fused per-layer-embedding gelu act, Q8_0 requant and q8 proj GEMV matches the CPU chain within the dot envelope bar at 256 and 128 wide, and its N-column form equals the one-row dispatches bit for bit")]
def test_vkd_q8_gemv_pleact(t0 : T?) {
    t0 |> run("fused per-layer-embedding act + Q8_0 requant + q8 proj GEMV == the CPU chain (256 and 128 wide)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_pleact_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            q8_gemv_pleact_run(t, 256, 200)   // the E-series side row: eight blocks, a partial last workgroup
            q8_gemv_pleact_run(t, 128, 64)    // a narrower row: the idle upper lanes of the build
            q8_gemv_pleact_cols_run(t, 256, 200, 4)   // the N-row command's columns: four rows, the E-series width
            q8_gemv_pleact_cols_run(t, 128, 64, 3)    // an odd column count on the narrower row
            q8_gemv_pleact_cols_run(t, 256, 200, 8)   // the per-row planes' extent: every column's words live
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The q8 decode GEMV over two regions of three rows at 512 wide matches the q8 GEMM oracle within 2e-3, unwritten rows read against the sentinel, a poisoned element reddening the bar")]
def test_vkd_q8_gemv_pair(t0 : T?) {
    t0 |> run("q8 GEMV class kernel == the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let nb = 16      // 32-blocks per row reduction (n = 512)
            let d = 3
            let nreg = 2
            let rows = nreg * d
            let totblk = rows * nb
            {
                var wsh <- [for (i in range(totblk / 2)); ws_word(uint(i))]   //! two f16 scales a word: the device plane's totblk * 2 bytes
                var f <- gemv_fix(nreg, d, nb, 8, 55u, wsh, nb, 8, 17u, 9u, 0.25, 0.125, 5)
                let wgs = (int64(rows) + g_gpu.rows_per_wg - 1l) / g_gpu.rows_per_wg
                // the q8 GEMM oracle over one record of one activation row: the regions' weight rows lie end to end
                var y_ref : array<float>
                y_ref |> resize(rows)
                var rec <- [0u, 0u, 1u, 0u]
                q8_gemm_oracle(f.wqh, f.wsh, f.xqh, f.xsh, rec, 1, nb * 32, rows, y_ref)
                delete rec
                with_cell_planes() $(var cp : CellPlanes) {
                    gemv_cell_planes(cp, f, rows)   //! a row the GEMV never stores keeps the sentinel
                    var s_cls = cp |> cls_set(GEMV_PLANES, @@set_q8_gemv_cls)
                    var pc = GemvArgs(n = 512u, d = uint(d), nreg = uint(nreg), ybase = 0u)
                    cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                        enc_q8_gemv_cls(raw2, h2, s_cls, pc, wgs)
                    }
                    var y_cls <- plane_run(cp, 5)
                    let bad = mismatch_approx(y_cls, y_ref)
                    t |> success(bad == 0, "q8 GEMV matches the CPU oracle ({bad} of {rows} rows off)")
                    var y_poison := y_cls   // the bar's control
                    y_poison[0] += 1.0 + 2.0 * logits_maxabs(y_ref)
                    t |> success(mismatch_approx(y_poison, y_ref) > 0, "the q8 GEMV bar reds a poisoned element")
                    delete y_poison
                    delete y_cls
                }
                delete y_ref
                delete f
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the q8 decode GEMV's rows over `f`'s planes through the class slot's surface, or through the load-ahead class's own
def private q8_gemv_rows(f : GemvFix; nb, d, nreg : int; ahead : bool) : array<float> {
    var y : array<float>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        verify(ahead ? ensure_q8_gemv_ahead_cls() : ensure_q8_gemv_cls(), "the q8 GEMV pipeline must build")
        let rows = nreg * d
        let wgs = (int64(rows) + g_gpu.rows_per_wg - 1l) / g_gpu.rows_per_wg
        with_cell_planes() $(var cp : CellPlanes) {
            gemv_cell_planes(cp, f, rows)
            var pc = GemvArgs(n = uint(nb * 32), d = uint(d), nreg = uint(nreg), ybase = 0u)
            if (ahead) {
                var s_ahead = cp |> cls_set(GEMV_PLANES, @@set_q8_gemv_ahead_cls)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_q8_gemv_ahead_cls(raw, h, s_ahead, pc, wgs)
                }
            } else {
                var s_cls = cp |> cls_set(GEMV_PLANES, @@set_q8_gemv_cls)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_q8_gemv_cls(raw, h, s_cls, pc, wgs)
                }
            }
            delete y
            y <- plane_run(cp, 5)
        }
    }
    return <- y
}

[test(description = "The q8 decode GEMV's load-ahead class matches the q8 GEMM oracle within the approx bar at rows of 16, 40 and 232 blocks - under one pass, whole passes, and a row through the four-pass step, the two-pass step and a partial pass - and is the class stamp's rows bit for bit where the tier pins no subgroup width; with its bit in the served set the q8_gemv_cls slot builds from the class's words and dispatches its rows bit for bit, and with the bit off from its own")]
def test_vkd_q8_gemv_ahead(t0 : T?) {
    t0 |> run("the load-ahead q8 GEMV == the CPU oracle, and serves the q8_gemv_cls slot under its bit") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_cls() || !ensure_q8_gemv_ahead_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let saved = vk_alt_stamps()
            let rules = vk_alt_device_rules_()
            let keep = g_vkd_spv_keep
            let pinned = vk_alt_pinned()   // DASLLAMA_VK_ALT_STAMPS shadows the knob: the served legs cannot toggle the set
            let d = 3
            let nreg = 2
            let rows = nreg * d
            for (nb in fixed_array(16, 40, 232)) {
                var wsh <- [for (i in range(rows * nb / 2)); ws_word(uint(i))]
                var f <- gemv_fix(nreg, d, nb, 8, 55u, wsh, nb, 8, 17u, 9u, 0.25, 0.125, 5)
                var y_ref : array<float>
                y_ref |> resize(rows)
                var rec <- [0u, 0u, 1u, 0u]
                q8_gemm_oracle(f.wqh, f.wsh, f.xqh, f.xsh, rec, 1, nb * 32, rows, y_ref)
                delete rec
                var y_ahead <- q8_gemv_rows(f, nb, d, nreg, true)
                let bad = mismatch_approx(y_ahead, y_ref)
                t |> success(bad == 0, "{nb} blocks: the load-ahead rows match the CPU oracle ({bad} of {rows} rows off)")
                var y_poison := y_ahead
                y_poison[rows - 1] += 1.0 + 2.0 * logits_maxabs(y_ref)
                t |> success(mismatch_approx(y_poison, y_ref) == 1, "{nb} blocks, control: the bar reds a poisoned last row")
                delete y_poison
                if (!pinned) {
                    g_vkd_spv_keep = true
                    set_vk_alt_device_rules_(false)   // the legs toggle the bit themselves: an AMD device's own rule would hold it on
                    set_vk_alt_stamps(0l)
                    vkd_pipes_rebuild()   // the slot's next ensure builds again, whatever set it was last built under
                    g_vkd_spv_kept |> erase("q8_gemv_cls_spv")
                    var y_own <- q8_gemv_rows(f, nb, d, nreg, false)
                    t |> success(key_exists(g_vkd_spv_kept, "q8_gemv_cls_spv"), "{nb} blocks, control: with the bit off the slot builds its own words")
                    if (g_gpu.sg_pin == 0u) {
                        t |> equal(mismatch_exact(y_ahead, y_own), 0, "{nb} blocks: at one subgroup width the load-ahead rows are the class stamp's bit for bit")
                    } else {
                        t |> equal(mismatch_approx(y_ahead, y_own), 0, "{nb} blocks: across the pinned and the device's own width the rows agree within the approx bar")
                    }
                    set_vk_alt_stamps(1l << int64(VK_ALT_Q8_GEMV))
                    g_vkd_spv_kept |> erase("q8_gemv_cls_spv")
                    g_vkd_spv_kept |> erase("q8_gemv_ahead_cls_spv")
                    var y_served <- q8_gemv_rows(f, nb, d, nreg, false)
                    t |> success(key_exists(g_vkd_spv_kept, "q8_gemv_ahead_cls_spv") && !key_exists(g_vkd_spv_kept, "q8_gemv_cls_spv"),
                        "{nb} blocks: with the bit on the slot builds the alternate's words and not its own")
                    t |> equal(mismatch_exact(y_served, y_ahead), 0, "{nb} blocks: ... and dispatches the load-ahead class's rows bit for bit")
                    set_vk_alt_stamps(saved)
                    set_vk_alt_device_rules_(rules)
                    g_vkd_spv_keep = keep
                    delete y_own
                    delete y_served
                }
                delete y_ahead
                delete y_ref
                delete f
            }
            if (pinned) {
                t |> skip("DASLLAMA_VK_ALT_STAMPS pins the set: the slot legs cannot toggle it")
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the per-32 formats' columns against the engine's scalar dots: column c's activation row (the quants and scales c x nb
//! blocks in) dotted with every weight row, landing at c x d + row
def private blk32_ncol_oracle(f : KqFmt; wqh, wsh, xqh : array<uint>; xsh : array<float>; n, d, ncol_max : int) : array<float> {
    let nb = n / 32
    var y_ref : array<float>
    y_ref |> resize(d * ncol_max)
    static_if (typeinfo builtin_module_exists(vulkan)) {
        for (c in range(ncol_max)) {
            var inscope xq_c <- [for (i in range(nb * 8)); xqh[c * nb * 8 + i]]
            var inscope xs_c <- [for (i in range(nb)); xsh[c * nb + i]]
            for (row in range(d)) {
                y_ref[c * d + row] = (f == KqFmt.q51 ? q51_gemv_row_oracle(wqh, wsh, xq_c, xs_c, row * nb, nb)
                    : (f == KqFmt.iq4nl32 ? iq4nl32_gemv_row_oracle(wqh, wsh, xq_c, xs_c, row * nb, nb)
                    : (f == KqFmt.q4032 ? q4032_gemv_row_oracle(wqh, wsh, xq_c, xs_c, row * nb, nb)
                    : (f == KqFmt.q5032 ? q5032_gemv_row_oracle(wqh, wsh, xq_c, xs_c, row * nb, nb)
                    : ((f == KqFmt.q20 || f == KqFmt.q10) ? lowbit_gemv_row_oracle(f, wqh, wsh, xq_c, xs_c, row * nb, nb)
                    : mx4_gemv_row_oracle(wqh, wsh, xq_c, xs_c, row * nb, nb))))))
            }
        }
    }
    return <- y_ref
}

//! the N-column cell's legs: the class's own stamps, the q8 row-pair stamps, the rotated twins
enum private NcolLeg {
    plain
    paired
    rotated
}

//! one format's N-column decode GEMV against its one-column class over a synthetic [n x d] plane and twelve activation
//! rows of distinct content: the one-column class once per row (its region naming that row's activation blocks, its
//! `ybase` that row's y), held to the CPU oracle; then the N class at 1 to 8 columns and the tiled encoder at 9 and 12 (`ystride` = d), every
//! column bit for bit against the one-column row - the N form walks a lane's blocks in the one-column's order and folds
//! the lanes the same way (`gemv_shell_n` against `gemv_shell`, `Q8GemvNT` against `Q8Gemv`), so the sums land in one
//! order - the sentinel past the columns it wrote untouched; the q8 plane runs again with the row-pair stamps engaged
//! (`g_q8_n2_min_n` at 0 over the even d, restored after), and a format with rotated twins once more under them at the float bar; a poisoned element per bar
def private gemv_ncol_arm(t : T?; f : KqFmt; n, d : int) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let fmt = int(f)
        let name = "{f}"
        let q8 = f == KqFmt.q8
        let blk32 = !q8 && kq_block32(f)
        let xblk = kq_block32(f) ? n / 32 : n / 256
        let rules = vk_alt_device_rules_()
        set_vk_alt_device_rules_(false)   // the columns are held to the class's own one-row stamp: a device's own rule would seat the load-ahead alternate in that slot
        verify(gemv_cls_ensure(fmt), "the one-column class must build again under the set without the device's rules")   // a changed set stales the slot; its next ensure builds
        let one_alt = q8 && vk_alt_bit(VK_ALT_Q8_GEMV)   // a stored or pinned set still seats it, at another subgroup width: the rows then agree within the float bar, not word for word
        let xq_col = kq_block32(f) ? xblk * 8 : xblk * 64
        let ncol_max = 12   //! past the leaves' eight: 9 and 12 run through `gemv_enc`'s column tiles
        var wqh, wsh : array<uint>
        if (q8) {
            q8_plane(d * xblk, 1u, uint(fmt) * 77777u, 1u, uint(fmt) * 13u, wqh, wsh)
        } elif (blk32) {
            wqh |> push_from(hashed_words(d * xblk * int(kq_qsb(f) / 4l), 1u, uint(fmt) * 77777u))
            wsh |> push_from(blk32_scale_plane(f, d * xblk))
        } else {
            wqh |> push_from(kq_dev_wq_plane(fmt, d * xblk, 1u, uint(fmt) * 77777u))
            wsh |> push_from(kq_ws_plane(fmt, kq_ws_words(fmt, d * xblk), 1u, uint(fmt) * 13u))
        }
        var xqh <- hashed_words(xq_col * ncol_max, 31u, 5u)
        var xsh <- row_fill(xblk * ncol_max, 1, 0, 0.25, -0.5, 7)
        let wq_bytes = long_length(wqh) * 4l
        let ws_bytes = long_length(wsh) * 4l
        let xq_bytes = int64(xq_col * ncol_max) * 4l
        let xs_bytes = int64(xblk * ncol_max) * 4l
        let wqd = make_device_buf(wq_bytes)
        let wsd = make_device_buf(ws_bytes)
        let xqd = make_device_buf(xq_bytes)
        let xsd = make_device_buf(xs_bytes)
        let rgd = make_device_buf(8l)   //! the region pair, uploaded before each record: the one form's x column, the N form's row 0
        let gbits = fixed_array(1u, 2u, 4u, 8u, 16u, 32u)
        unsafe {
            upload_region_at(wqd, 0l, addr<uint8 const?>(wqh[0]), wq_bytes)
            upload_region_at(wsd, 0l, addr<uint8 const?>(wsh[0]), ws_bytes)
            upload_region_at(xqd, 0l, addr<uint8 const?>(xqh[0]), xq_bytes)
            upload_region_at(xsd, 0l, addr<uint8 const?>(xsh[0]), xs_bytes)
        }
        var y_one : array<uint>
        let n2_min_prior = g_q8_n2_min_n
        for (leg in fixed_array(NcolLeg.plain, NcolLeg.paired, NcolLeg.rotated)) {
            let paired = leg == NcolLeg.paired
            let rotated = leg == NcolLeg.rotated   // the rotated twins: a column's sum is the class's terms in another order, so the float bar
            continue if ((paired && !q8) || (rotated && !(q8 || gemv_n_rot_fmt(fmt))))
            g_q8_n2_min_n = paired ? 0u : 0xFFFFFFFFu
            g_gemv_n_rot_any = rotated
            let form = paired ? "{name} row-pair" : (rotated ? "{name} rotated" : name)
            let twin = q8 ? (uint(n) < Q8_N_ROT_OWN_UNDER ? "q8_gemv_n4o_cls_spv" : "q8_gemv_n4r_cls_spv") : "kq_gemv_{name}_n4r_cls_spv"
            let twin0 = rotated ? vk_kernel_coverage_of(twin) : 0l
            t |> success(gemv_cls_ensure_n(fmt), "{form}: the N-column class rail engages")
            var planes <- nform_cols_cell(t, form, [1, 2, 3, 4, 5, 6, 7, 8, 9, 12], ncol_max, [NformPlane(name = "the y rows", words = d, approx = one_alt || rotated)], 32u,   // every count: the odd ones leave dead columns on the wider stamps
                $(c : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
                    var inscope pair <- [0u, uint(c * xblk)]
                    upload_region_at(rgd, 0l, unsafe(addr<uint8 const?>(pair[0])), 8l)
                    var s1 = gemv_cls_set(fmt, fixed_array(wqd, wsd, rgd, xqd, xsd, o.bufs[0]), fixed_array(wq_bytes, ws_bytes, 8l, xq_bytes, xs_bytes, o.bytes[0]), gbits)
                    var pc1 = GemvArgs(n = uint(n), d = uint(d), nreg = 1u, ybase = 0u)
                    gemv_enc(fmt, raw, h, s1, pc1, int64(d))
                    delete pair
                },
                $(ncols : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
                    var inscope pair <- [0u, 0u]
                    upload_region_at(rgd, 0l, unsafe(addr<uint8 const?>(pair[0])), 8l)
                    var s_n = gemv_cls_set_n(fmt, fixed_array(wqd, wsd, rgd, xqd, xsd, o.bufs[0]), fixed_array(wq_bytes, ws_bytes, 8l, xq_bytes, xs_bytes, o.bytes[0]), gbits)
                    var pc = GemvArgs(n = uint(n), d = uint(d), nreg = 1u, ybase = 0u, ncols = uint(ncols), ystride = uint(d),
                        lanes_per_row = gemv_lanes_per_row(fmt, int64(n)))
                    if (uint(ncols) <= GEMV_COL_TILE) {
                        gemv_cls_enc_n(fmt, raw, h, s_n, pc, gemv_wgs(int64(d), pc.lanes_per_row))   //! the class entry: the one-column count still lands on the narrowest N stamp
                    } else {
                        gemv_enc(fmt, raw, h, s_n, pc, int64(d))   //! the tiled entry: two dispatches, the second's `col0` at eight
                    }
                    delete pair
                })
            if (rotated) {
                t |> success(vk_kernel_coverage_of(twin) > twin0, "{form}: the four-column twin `{twin}` dispatched")
            }
            delete y_one
            y_one <- planes.one[0]
            delete planes
        }
        g_gemv_n_rot_any = false
        g_q8_n2_min_n = n2_min_prior
        set_vk_alt_device_rules_(rules)
        var y_ref <- blk32 ? blk32_ncol_oracle(f, wqh, wsh, xqh, xsh, n, d, ncol_max) : gemv_ncol_oracle(f, wqh, wsh, xqh, xsh, n, d, ncol_max)
        var y_onef <- plane_floats(y_one)
        let bad_o = mismatch_approx(y_onef, y_ref)
        t |> success(bad_o == 0, "{name}: the one-column class over every activation row matches the CPU oracle ({bad_o} of {d * ncol_max} off)")
        y_ref[d + 2] += 1.0 + abs(y_ref[d + 2])   //! the poison: one past the element's own magnitude (an int8 dot lands in the hundreds of thousands)
        t |> success(mismatch_approx(y_onef, y_ref) == 1, "{name}: the oracle bar reds one poisoned element")
        delete y_ref
        delete y_onef
        delete y_one
        delete wqh
        delete wsh
        delete xqh
        delete xsh
    }
}

[test(description = "For every format the discrete homes stamp, the N-column decode GEMV at 1 to 12 columns equals its one-column class column by column bit for bit, q8 row-pair stamps included, and the rotated twins within the float bar, the one-column rows within 2e-3 of the oracle")]
def test_vkd_gemv_ncol(t0 : T?) {
    t0 |> run("every format's N-column decode GEMV == its one-column class") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let fmts <- kq_gemv_fmts()
            t |> equal(length(fmts), 1 + length(KQ_LEAF_FMTS), "the superblock roster is q8 and the nineteen kq leaves")
            for (f in type<KqFmt>) {
                continue if (kq_discrete_unstamped(f))
                t |> success(gemv_cls_ensure(int(f)), "{f}: the one-column class rail engages")
                gemv_ncol_arm(t, f, 1024, 96)   //! n a multiple of 256 for the superblock formats, d even for the row-pair stamps
                gemv_ncol_arm(t, f, 4096, 90)   //! a wider reduction at a row count off the lane splits' multiples
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The deltanet Q8_0 requant at an input offset matches the CPU requant bit-exact, and the f16 converters (gelu act, plain convert, clamped swiglu act) match the f32 oracle through their halves within 2e-3")]
def test_vkd_cvt_family(t0 : T?) {
    t0 |> run("dn requant + cvt/act-f16 class kernels == the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_cls_dn_rq()) {
                t |> skip("no Vulkan device")
                return
            }
            // dn_requant: src floats at an offset -> Q8_0 words + scales
            {
                let nblk = 24
                let inbase = 64
                var srch <- row_fill(inbase + nblk * 32, 37, 0, 0.04, 2.2, 113)
                let wgs = (nblk * 8 + 255) / 256
                var q_cls : array<uint>
                var s_cls : array<float>
                with_cell_planes() $(var cp : CellPlanes) {
                    let psrc = cp |> in_(srch)
                    let pq = cp |> out_words(int64(nblk) * 32l, I8_SENTINEL_BITS)
                    let ps = cp |> out_(nblk)
                    var sc = cp |> cls_set(fixed_array(psrc, pq, ps), @@set_rq_cls)
                    var pc = RqArgs(inbase = uint(inbase), nblk = uint(nblk))
                    cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                        enc_cls_dn_rq(raw2, h2, sc, pc, int64(wgs))
                    }
                    delete q_cls
                    delete s_cls
                    q_cls <- cp |> plane_as(pq, type<uint>, nblk * 8)
                    s_cls <- cp |> plane_run(ps)
                }
                // plain Q8_0 requant with an input offset — exact
                var q_ref : array<uint>
                var s_ref : array<float>
                requant_oracle(srch, inbase, nblk * 32, false, q_ref, s_ref)
                let bad = mismatch_qbytes(q_cls, q_ref, 0) + mismatch_exact(s_cls, s_ref)
                t |> success(bad == 0, "dn_requant matches the CPU oracle bit-exact ({bad} off)")
                delete srch
                delete q_ref
                delete s_ref
                delete q_cls
                delete s_cls
            }
            // the f16 converters: act-f16, f16 convert (mode-free classes)
            {
                verify(ensure_actf16_cls() && ensure_tower_clamp_cvt_cls(),
                    "the cvt class rails must engage on a live device")
                let nelem = 2048
                var gh <- row_fill(nelem, 29, 0, 0.06, 1.9, 61)
                var uh <- row_fill(nelem, 43, 0, 0.05, 2.1, 83)
                for (arm in range(1, 4)) {   // 1 = act-f16 (gelu), 2 = f16 convert, 3 = act-f16 under the clamped swiglu
                    var inscope h_cls : array<uint>
                    with_cell_planes() $(var cp : CellPlanes) {
                        let pg = cp |> in_(gh)
                        let pu = cp |> in_(uh)
                        let ph = cp |> out_words(int64(nelem) * 2l, NAN_SENTINEL_BITS)
                        let wgs = (nelem / 4 + 255) / 256
                        cp |> cell_record() $(raw2 : VkCommandBuffer; var h2 : VkHaz) {
                            if (arm != 2) {
                                var sc = cp |> cls_set(fixed_array(pg, pu, ph), @@set_actf16_cls)
                                var pc = ActArgs(nelem = uint(nelem), act = arm == 3 ? ACT_OAI : ACT_GELU, nblk = 0u)
                                enc_actf16_cls(raw2, h2, sc, pc, int64(wgs))
                            } else {
                                var sc = cp |> cls_set(fixed_array(pu, ph), @@set_tower_clamp_cvt_cls)
                                var pc = gk_f16_rows_args(uint(nelem))
                                enc_tower_clamp_cvt_cls(raw2, h2, sc, pc, int64(wgs))
                            }
                        }
                        delete h_cls
                        h_cls <- cp |> plane_as(ph, type<uint>, nelem / 2)
                    }
                    // oracle in f32, compared through the f16 halves the kernels emit (the gelu
                    // arm carries transcendental ulps — approx absorbs both)
                    var inscope got, want : array<float>
                    got |> resize(nelem)
                    want |> resize(nelem)
                    for (i in range(nelem)) {
                        got[i] = half_at(h_cls, i)
                        want[i] = arm == 2 ? uh[i] : act_mul_ref(gh[i], uh[i], arm == 3 ? ACT_OAI : ACT_GELU)
                    }
                    check_rows(t, "cvt arm {arm} against the CPU oracle", got, want, BAR_APPROX_CTRL, FLAT_ROWS)
                    delete got
                    delete want
                    delete h_cls
                }
                delete gh
                delete uh
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! `bpad` slots of `pad` then bias rows to `bpad + n` as `row_fill` lays them over the whole index: a KV writer's bias plane
def private bias_past_pad(bpad, n, mul : int; scale, off : float; modulus : int; pad : float) : array<float> {
    var bh <- row_fill(bpad + n, mul, 0, scale, off, modulus)
    for (i in range(bpad)) {
        bh[i] = pad
    }
    return <- bh
}

//! the elements of the K and V mirror rows [w0, w0 + n) of `m` (the V mirror `vbase` past the K one) off the oracle's at `approx`
//! a mirror compare's count off the approx bar and its largest difference, at that mirror element
struct MirrorOff {
    bad : int
    worst : float
    worst_at : int = -1
}

def private mirror_elem(var off : MirrorOff; got, want : float; at : int) {
    if (!approx(got, want)) {
        off.bad++
    }
    let d = abs(got - want)
    if (d > off.worst) {
        off.worst = d
        off.worst_at = at
    }
}

//! the K rows `mk` and V rows `mv` of `n` elements from `w0` against the mirror plane `m`, V at `vbase`
def private mirror_rows_off(m, mk, mv : array<float>; w0, n, vbase : int) : MirrorOff {
    var off = MirrorOff()
    for (i in range(n)) {
        off |> mirror_elem(m[w0 + i], mk[w0 + i], w0 + i)
        off |> mirror_elem(m[vbase + w0 + i], mv[w0 + i], vbase + w0 + i)
    }
    return off
}

//! `mirror_rows_off` asserted 0 under `tag`, and its control: the oracle's first K element moved past its own magnitude must red it
def private mirror_rows_check(t : T?; tag : string; m, mk, mv : array<float>; w0, n, vbase : int) {
    let off = mirror_rows_off(m, mk, mv, w0, n, vbase)
    let verdict = "the K and V mirror rows match the CPU oracle ({off.bad} off; the largest difference {off.worst} at mirror element {off.worst_at})"
    to_log(LOG_INFO, "{tag}: {verdict}\n")
    t |> success(off.bad == 0, "{tag}: {verdict}")
    var poisoned := mk
    poisoned[w0] += 1.0 + abs(poisoned[w0])
    t |> success(mirror_rows_off(m, poisoned, mv, w0, n, vbase).bad > 0, "{tag}: the bar reds a poisoned K mirror element")
    delete poisoned
}

//! a KV writer cell's mirror plane of `n` elements - halves under `f16` - under the NaN sentinel
def private mirror_plane(var cp; n : int; f16 : bool) : int => f16 ? out_words(cp, int64(n) * 2l, NAN_SENTINEL_BITS) : out_(cp, n)

//! the K mirror plane `pk` then the V one `pv`, `n` elements each, as floats: `mirror_rows_off`'s operand
def private mirror_pair(cp; pk, pv, n : int; f16 : bool) : array<float> {
    var m <- f16 ? unpack_f16(plane_as(cp, pk, type<float16>, n)) : plane_as(cp, pk, type<float>, n)
    m |> push_from(f16 ? unpack_f16(plane_as(cp, pv, type<float16>, n)) : plane_as(cp, pv, type<float>, n))
    return <- m
}

//! the batched KV writer's oracle over `npos` positions of the four-head, two-kv-head, 64-wide fixture: the bias row at
//! `bpad` first, then each position's NEOX pairs off its cos row; the roped q rows, and k roped + v raw (plus bias) at the
//! absolute mirror rows from `pos0` past `layerbase`, on the half grid under `f16`
def private rope_kv_b_ref(q0h, kvh, bh, csh : array<float>; npos, pos0, layerbase, bpad : int; f16 : bool) : tuple<q : array<float>; mk : array<float>; mv : array<float>> {
    let nh = 4
    let nkvh = 2
    let hs = 64
    let qd = nh * hs
    let kvd = nkvh * hs
    let mirn = layerbase + (pos0 + npos) * kvd
    var q_ref, mk_ref, mv_ref : array<float>
    q_ref |> resize(npos * qd)
    mk_ref |> resize(mirn)
    mv_ref |> resize(mirn)
    for (p in range(npos)) {
        var ref <- rope_kv_rows(q0h, kvh, bh, csh, p * qd, p * kvd, npos * kvd + p * kvd, p * hs, bpad, nh, nkvh, hs) $(x : float) => f16 ? f16r(x) : x
        let mo = layerbase + (pos0 + p) * kvd
        for (i in range(qd)) {
            q_ref[p * qd + i] = ref.q[i]
        }
        for (i in range(kvd)) {
            mk_ref[mo + i] = ref.k[i]
            mv_ref[mo + i] = ref.v[i]
        }
        delete ref
    }
    return <- (q <- q_ref, mk <- mk_ref, mv <- mv_ref)
}

//! the batched rope + K/V store (`rope_kv_b_cls`, or under `f16` its half-mirror twin) over five positions into the mirrors
//! at absolute rows against the CPU oracle - the split k / v projection rows, then the merged [k | v] rows over a mirror
//! sentinel - with the q/k/v bias rows past a pad under `biased`; the f32 stamp's in-place q rows compare too
def private rope_kv_b_arm(t : T?; f16, biased : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let nh = 4
        let nkvh = 2
        let hs = 64
        let half = hs / 2
        let qd = nh * hs
        let kvd = nkvh * hs
        let npos = 5
        let pos0 = 7
        let layerbase = 256
        let voff = npos * kvd   // v rows base inside the kv projection buffer
        let ppp = (nh + nkvh) * half
        let kpair0 = nh * half
        let mirn = layerbase + (pos0 + npos) * kvd
        let name = f16 ? "rope_kv_b_f16{biased ? " with the q/k/v bias" : ""}" : "rope_kv_store_b"
        var q0h <- row_fill(npos * qd, 31, 0, 0.05, 1.6, 67)
        var kvh <- row_fill(voff + npos * kvd, 23, 0, 0.04, 1.5, 71)
        var csh <- row_fill(npos * hs, 13, 0, 0.045, 0.9, 41)
        let bpad = biased ? 96 : 0   // the bias rows sit past a pad, so boff is exercised off its default
        var bh <- biased ? bias_past_pad(bpad, qd + 2 * kvd, 19, 0.02, 0.3, 31, 77.0) : array<float>()
        let wgs = (npos * ppp + 255) / 256
        var oref <- rope_kv_b_ref(q0h, kvh, bh, csh, npos, pos0, layerbase, bpad, f16)
        let q_ref & = oref.q
        let mk_ref & = oref.mk
        let mv_ref & = oref.mv
        // the merged k|v projection layout (the DASLLAMA_VK_KV_MERGE default): [k | v] per position at stride 2*kvd, v at
        // +kvd - the same oracle rows must land
        var kvm_h : array<float>
        kvm_h |> resize(npos * 2 * kvd)
        for (p in range(npos)) {
            for (c in range(kvd)) {
                kvm_h[p * 2 * kvd + c] = kvh[p * kvd + c]
                kvm_h[p * 2 * kvd + kvd + c] = kvh[voff + p * kvd + c]
            }
        }
        let w0 = layerbase + pos0 * kvd
        for (merged in fixed_array(false, true)) {
            with_cell_planes() $(var cp : CellPlanes) {
                let pq = cp |> io_(q0h)
                let pkv = merged ? in_(cp, kvm_h) : in_(cp, kvh)
                let pkm = mirror_plane(cp, mirn, f16)
                let pvm = mirror_plane(cp, mirn, f16)
                let pcs = cp |> in_(csh)
                let pb = biased ? in_(cp, bh) : pcs
                let planes = fixed_array(pq, pkv, pkv, pkm, pvm, pb, pcs, pcs)
                var sc = f16 ? cls_set(cp, planes, @@set_rope_kv_b_f16_cls) : cls_set(cp, planes, @@set_rope_kv_b_cls)
                var pc = GkRopeKvArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(hs),
                    rot = uint(2 * half), neox = 1u, npairs_q = uint(kpair0),
                    npairs = uint(ppp), mirbase = uint(layerbase), rows = uint(npos), qrow = uint(qd), cstride = uint(hs),
                    pos0 = uint(pos0), voff = uint(merged ? kvd : voff), kvrow = uint(merged ? 2 * kvd : kvd), boff = uint(bpad), has_bias = biased ? 1u : 0u)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    if (f16) {
                        enc_rope_kv_b_f16_cls(raw, h, sc, pc, int64(wgs))
                    } else {
                        enc_rope_kv_b_cls(raw, h, sc, pc, int64(wgs))
                    }
                }
                var inscope q_cls <- cp |> plane_run(pq)
                var inscope m_cls <- mirror_pair(cp, pkm, pvm, mirn, f16)
                let form = merged ? " over merged k|v rows (kstride 2*kvd, voff kvd)" : ""
                if (!f16) {
                    check_rows(t, "{name}{form}, q", q_cls, q_ref, BAR_APPROX_CTRL, qd, hs)
                }
                mirror_rows_check(t, "{name}{form}", m_cls, mk_ref, mv_ref, w0, npos * kvd, mirn)
                delete q_cls
                delete m_cls
            }
        }
        delete kvm_h
        delete q0h
        delete kvh
        delete csh
        delete bh
        delete oref
    }
}

//! the fused qk-norm + rope + K/V store (`qkn_rope_cls`, or under `f16` its half-mirror twin) on one row, one workgroup a
//! head, against the CPU oracle, with the q/k/v bias rows past a pad under `biased`; the f32 stamp then runs its N-row form
//! over two stacked rows, each at its own token meta, against the one-row kernel bit for bit
def private qkn_rope_arm(t : T?; f16, biased : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let nh = 4
        let nkvh = 2
        let hs = 64
        let half = hs / 2
        let qd = nh * hs
        let kvd = nkvh * hs
        let neox = 1
        // ONE mirror row both planes: the class twin composes it as layerbase + pos*kvd (the serving ladder always wrote
        // equal K/V rows; the independent-rows freedom was the old kernel's meta accident, not a contract)
        let krow = 192
        let eps = 0.00001
        let mirn2 = krow + nkvh * hs
        let name = f16 ? "qkn_rope_f16{biased ? " with the q/k/v bias" : ""}" : "qkn_rope_kv"
        var q0h <- row_fill(qd, 31, 0, 0.05, 1.6, 67)
        var kvh <- row_fill(qd + 2 * kvd, 23, 0, 0.04, 1.5, 71)
        var csh <- row_fill(hs, 13, 0, 0.045, 0.9, 41)
        var wnh <- [for (i in range(2 * hs)); 0.75 + float(i % 11) * 0.05]
        let bpad = biased ? 96 : 0   // the bias rows sit past a pad, so boff is exercised off its default
        var bh <- biased ? bias_past_pad(bpad, qd + 2 * kvd, 17, 0.02, 0.28, 29, 77.0) : array<float>()
        let wgs = nh + nkvh
        var pc = GkQknRopeArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(hs),
            half = uint(half), neox = uint(neox), nh = uint(nh),
            layerbase = uint(krow), qwoff = 0u,
            kwoff = uint(hs), eps = eps, boff = uint(bpad), hasb = biased ? 1u : 0u)
        var q_cls, m_cls : array<float>
        with_cell_planes() $(var cp : CellPlanes) {
            let pq = cp |> io_(q0h)
            let pkv = cp |> in_(kvh)
            let pkm = mirror_plane(cp, mirn2, f16)
            let pvm = mirror_plane(cp, mirn2, f16)
            let pcs = cp |> in_(csh)
            let pwn = cp |> in_(wnh)
            let ptok = cp |> in_plain([TokMeta()])   // mirror row = layerbase alone
            let pb = biased ? in_(cp, bh) : pcs
            let planes = fixed_array(pq, pkv, pkm, pvm, pcs, pwn, ptok, pb, pkv)
            var sc = f16 ? cls_set(cp, planes, @@set_qkn_rope_f16_cls) : cls_set(cp, planes, @@set_qkn_rope_cls)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                if (f16) {
                    enc_qkn_rope_f16_cls(raw, h, sc, pc, int64(wgs))
                } else {
                    enc_qkn_rope_cls(raw, h, sc, pc, int64(wgs))
                }
            }
            delete q_cls
            delete m_cls
            q_cls <- cp |> plane_run(pq)
            m_cls <- mirror_pair(cp, pkm, pvm, mirn2, f16)
        }
        var ref <- qkn_rope_rows(q0h, kvh, bh, wnh, csh, bpad, nh, nkvh, hs, krow, mirn2, eps) $(x : float) => f16 ? f16r(x) : x
        check_rows(t, "{name}, q", q_cls, ref.q, BAR_APPROX_CTRL, qd, hs)
        mirror_rows_check(t, name, m_cls, ref.mk, ref.mv, krow, nkvh * hs, mirn2)
        if (!f16) {
            qkn_rope_n_rows(t, q0h, kvh, csh, wnh, bh, pc)
        }
        delete q0h
        delete kvh
        delete csh
        delete wnh
        delete bh
        delete ref
        delete q_cls
        delete m_cls
    }
}

//! one `qkn_rope_cls` dispatch of `wgs` workgroups under `pc` into an N-form cell's outputs `o` (the q plane, `q` uploaded over
//! it, then the K and V mirrors) over `cp`'s input planes `ins` (the kv rows, the cos row, the norm rows, the token meta, the bias)
def private qkn_cell_enc(cp; o : NformOuts; ins : int[5]; q : array<float>; pc; wgs : int; raw; var h) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        upload_region_at(o.bufs[0], 0l, unsafe(addr<uint8 const?>(q[0])), long_length(q) * 4l)
        var sc = set_qkn_rope_cls(fixed_array(o.bufs[0], cp.dev[ins[0]], o.bufs[1], o.bufs[2], cp.dev[ins[1]], cp.dev[ins[2]], cp.dev[ins[3]], cp.dev[ins[4]],
                cp.dev[ins[0]]),
            fixed_array(o.bytes[0], cp.bytes[ins[0]], o.bytes[1], o.bytes[2], cp.bytes[ins[1]], cp.bytes[ins[2]], cp.bytes[ins[3]], cp.bytes[ins[4]],
                cp.bytes[ins[0]]),
            fixed_array(1u, 0u, 2u, 4u, 0u, 0u, 0u, 0u, 0u))
        var pcv = pc
        enc_qkn_rope_cls(raw, h, sc, pcv, int64(wgs))
    }
}

//! `qkn_rope_cls`'s N-row form over two stacked rows of `qkn_rope_arm`'s fixture (`pc` its one-row arguments, `wnh` / `bh` its
//! norm and bias rows - no bias plane where `bh` is empty), each row at its own token meta, against the one-row kernel on that row
//! alone at position 0 word for word through `nform_cols_cell`: the q rows in place, the mirror rows past layerbase
def private qkn_rope_n_rows(t : T?; q0h, kvh, csh, wnh, bh : array<float>; pc) {
    let nh = 4
    let nkvh = 2
    let hs = 64
    let qd = nh * hs
    let kvd = nkvh * hs
    let krow = 192
    let wgs = nh + nkvh
    let kvrow = qd + 2 * kvd
    var q2h, kv2h, cs2h : array<float>
    q2h |> resize(2 * qd)
    kv2h |> resize(2 * kvrow)
    cs2h |> resize(2 * hs)
    for (i in range(qd)) {
        q2h[i] = q0h[i]
        q2h[qd + i] = q0h[qd - 1 - i] * 0.7 - 0.2
    }
    for (i in range(kvrow)) {
        kv2h[i] = kvh[i]
        kv2h[kvrow + i] = kvh[kvrow - 1 - i] * 0.6 + 0.1
    }
    for (i in range(hs)) {
        cs2h[i] = csh[i]
        cs2h[hs + i] = csh[hs - 1 - i] * 0.9
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        with_cell_planes() $(var cp : CellPlanes) {
            let pwn = cp |> in_(wnh)
            let pkv0 = cp |> in_(copy_span(kv2h, 0, kvrow))
            let pkv1 = cp |> in_(copy_span(kv2h, kvrow, kvrow))
            let pcs0 = cp |> in_(copy_span(cs2h, 0, hs))
            let pcs1 = cp |> in_(copy_span(cs2h, hs, hs))
            let pkv = fixed_array(pkv0, pkv1)
            let pcs = fixed_array(pcs0, pcs1)
            let ptok1 = cp |> in_plain([TokMeta()])
            let pkv2 = cp |> in_(kv2h)
            let pcs2 = cp |> in_(cs2h)
            let ptok2 = cp |> in_plain([TokMeta(pos = 0u), TokMeta(pos = 1u)])
            let pb = empty(bh) ? -1 : in_(cp, bh)
            var pc2 = pc
            pc2.rowwg = uint(wgs)
            pc2.kvrow = uint(kvrow)
            pc2.qrow = uint(qd)
            pc2.cosrow = uint(hs)
            var planes <- nform_cols_cell(t, "qkn_rope_kv over two rows", [2], 2,
                [NformPlane(name = "the q rows", words = qd), NformPlane(name = "the K mirror rows", words = kvd, head = krow),
                 NformPlane(name = "the V mirror rows", words = kvd, head = krow)], 7u,
                $(c : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
                    qkn_cell_enc(cp, o, fixed_array(pkv[c], pcs[c], pwn, ptok1, pb < 0 ? pcs[c] : pb), copy_span(q2h, c * qd, qd), pc, wgs, raw, h)
                },
                $(nrows : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
                    qkn_cell_enc(cp, o, fixed_array(pkv2, pcs2, pwn, ptok2, pb < 0 ? pcs2 : pb), copy_span(q2h, 0, nrows * qd), pc2, wgs * nrows, raw, h)
                })
            delete planes
        }
    }
    delete q2h
    delete kv2h
    delete cs2h
}

//! the batched rope + K/V store at a row base past zero (`GkRopeKvArgs.row0`, a segment's window row base): the positions' rows
//! sit two rows into the q, the merged [k | v] and the cos/sin planes behind poison rows, the q rows ahead untouched and the
//! mirrors as the one-segment arm lands them
def private rope_kv_b_row0_arm(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let nh = 4
        let nkvh = 2
        let hs = 64
        let half = hs / 2
        let qd = nh * hs
        let kvd = nkvh * hs
        let npos = 5
        let pos0 = 7
        let lead = 2
        let layerbase = 256
        let voff = npos * kvd
        let ppp = (nh + nkvh) * half
        let kpair0 = nh * half
        let mirn = layerbase + (pos0 + npos) * kvd
        var q0h <- row_fill(npos * qd, 31, 0, 0.05, 1.6, 67)
        var kvh <- row_fill(voff + npos * kvd, 23, 0, 0.04, 1.5, 71)
        var csh <- row_fill(npos * hs, 13, 0, 0.045, 0.9, 41)
        let bh : array<float>
        var oref <- rope_kv_b_ref(q0h, kvh, bh, csh, npos, pos0, layerbase, 0, false)
        let trail = 2   //! a co-segment's rows behind these, which the store must leave alone
        var qlead <- [for (i in range((lead + npos + trail) * qd)); i < lead * qd || i >= (lead + npos) * qd ? 10000.0 : q0h[i - lead * qd]]
        var kvm_lead <- [for (_i in range((lead + npos) * 2 * kvd)); 10000.0]   //! the merged [k | v] rows from row `lead`
        for (p in range(npos)) {
            for (c in range(kvd)) {
                kvm_lead[(lead + p) * 2 * kvd + c] = kvh[p * kvd + c]
                kvm_lead[(lead + p) * 2 * kvd + kvd + c] = kvh[voff + p * kvd + c]
            }
        }
        var cs_lead <- [for (i in range((lead + npos) * hs)); i < lead * hs ? 10000.0 : csh[i - lead * hs]]
        let wgs = (npos * ppp + 255) / 256
        with_cell_planes() $(var cp : CellPlanes) {
            let pq = cp |> io_(qlead)
            let pkv = cp |> in_(kvm_lead)
            let pkm = mirror_plane(cp, mirn, false)
            let pvm = mirror_plane(cp, mirn, false)
            let pcs = cp |> in_(cs_lead)
            let planes = fixed_array(pq, pkv, pkv, pkm, pvm, pcs, pcs, pcs)
            var sc = cls_set(cp, planes, @@set_rope_kv_b_cls)
            var pc = GkRopeKvArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(hs), rot = uint(2 * half), neox = 1u, npairs_q = uint(kpair0),
                npairs = uint(ppp), mirbase = uint(layerbase), rows = uint(npos), pos0 = uint(pos0), voff = uint(kvd), kvrow = uint(2 * kvd),
                qrow = uint(qd), cstride = uint(hs), boff = 0u, has_bias = 0u, row0 = uint(lead))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_rope_kv_b_cls(raw, h, sc, pc, int64(wgs))
            }
            var inscope q_cls <- cp |> plane_run(pq)
            var inscope m_cls <- mirror_pair(cp, pkm, pvm, mirn, false)
            var lead_moved = 0
            var lead_first = -1
            for (i in range(lead * qd)) {
                if (q_cls[i] != 10000.0) {
                    lead_first = lead_first < 0 ? i : lead_first
                    lead_moved++
                }
            }
            t |> equal(lead_moved, 0, "rope_kv_store_b at row0 {lead}: the {lead} lead q rows stay untouched ({lead_moved} elements written, the first at {lead_first})")
            var trail_moved = 0
            for (i in range((lead + npos) * qd, (lead + npos + trail) * qd)) {
                trail_moved += q_cls[i] != 10000.0 ? 1 : 0
            }
            t |> equal(trail_moved, 0, "rope_kv_store_b at row0 {lead}: the {trail} q rows past the segment stay untouched ({trail_moved} elements written)")
            var inscope q_rows <- [for (i in range(npos * qd)); q_cls[lead * qd + i]]
            t |> success(moved_off(oref.q, q0h, 3, BAR_APPROX_CTRL), "rope_kv_store_b at row0 {lead}: the roped q row differs from its input at a rotated index past the bar (the in-place compare has teeth)")
            check_rows(t, "rope_kv_store_b at row0 {lead}, q", q_rows, oref.q, BAR_APPROX_CTRL, qd, hs)
            mirror_rows_check(t, "rope_kv_store_b at row0 {lead}", m_cls, oref.mk, oref.mv, layerbase + pos0 * kvd, npos * kvd, mirn)
        }
        delete qlead
        delete kvm_lead
        delete cs_lead
        delete q0h
        delete kvh
        delete csh
        delete oref
    }
}

//! one window-form `qkn_rope_cls` dispatch: `nr` rows from row `row0` of planes `rows` deep, their k and v rows `kvrow` apart in the
//! projection plane (`kv`, the v rows at `vbase`), at positions from `pos0`; the q plane in place, then the K and V mirrors
def private qkn_window_run(q, kv, cs, wn : array<float>; pc; nr, mirn : int) : tuple<q : array<float>; m : array<float>> {
    var out : tuple<q : array<float>; m : array<float>>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        with_cell_planes() $(var cp : CellPlanes) {
            let pq = cp |> io_(q)
            let pkv = cp |> in_(kv)
            let pkm = cp |> out_(mirn)
            let pvm = cp |> out_(mirn)
            let pcs = cp |> in_(cs)
            let pwn = cp |> in_(wn)
            let ptok = cp |> in_plain([TokMeta(pos = 0u), TokMeta(pos = 1u), TokMeta(pos = 2u)])
            var sc = cp |> cls_set(fixed_array(pq, pkv, pkm, pvm, pcs, pwn, ptok, pcs, pkv), @@set_qkn_rope_cls)
            var pcv = pc
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_qkn_rope_cls(raw, h, sc, pcv, int64(nr) * int64(pc.rowwg))
            }
            out.q <- cp |> plane_run(pq)
            out.m <- mirror_pair(cp, pkm, pvm, mirn, false)
        }
    }
    return <- out
}

//! the window's fused q/k norm, rope and K/V store: `qkn_rope_cls`'s window form over three rows past two lead rows of planes laid
//! as the window lays them - q rows, the [k | v] projection rows, the rope rows - at positions 7 to 9 of the mirror, bit for bit
//! the token rows' form over the same rows laid as the token command lays them ([q | k | v] a row, the positions off the token block)
[test(description = "The window form of qkn_rope_cls over three rows past two lead rows at positions 7 to 9 equals its token-rows form bit for bit on q and both mirrors, the lead q rows untouched")]
def test_vkd_qkn_rope_window(t0 : T?) {
    t0 |> run("qkn_rope_cls's window form == its token rows' form over the same three rows, bit for bit, the lead rows untouched") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_qkn_rope_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let nh = 4
            let nkvh = 2
            let hs = 64
            let qd = nh * hs
            let kvd = nkvh * hs
            let lead = 2
            let nr = 3
            let pos0 = 7
            let mirn = (pos0 + nr + 2) * kvd
            var q5 <- row_fill((lead + nr) * qd, 31, 0, 0.05, 1.6, 67)
            var kv5 <- row_fill((lead + nr) * 2 * kvd, 23, 0, 0.04, 1.5, 71)
            var cs5 <- row_fill((lead + nr) * hs, 13, 0, 0.045, 0.9, 41)
            var wnh <- [for (i in range(2 * hs)); 0.75 + float(i % 11) * 0.05]
            let base = GkQknRopeArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(hs), half = uint(hs / 2), neox = 1u, nh = uint(nh),
                qwoff = 0u, kwoff = uint(hs), eps = 0.00001, rowwg = uint(nh + nkvh), qrow = uint(qd), cosrow = uint(hs))
            var pw = base
            pw.win = 1u
            pw.pos0 = uint(pos0)
            pw.row0 = uint(lead)
            pw.kvrow = uint(2 * kvd)
            pw.kbase = 0u
            pw.vbase = uint(kvd)
            var win <- qkn_window_run(q5, kv5, cs5, wnh, pw, nr, mirn)
            //! the token rows' form: the three rows alone, each projection row [q | k | v], positions off the token block from 7
            var q3 <- [for (i in range(nr * qd)); q5[lead * qd + i]]
            var kv3 : array<float>
            kv3 |> resize(nr * (qd + 2 * kvd))
            var cs3 <- [for (i in range(nr * hs)); cs5[lead * hs + i]]
            for (r in range(nr)) {
                for (i in range(2 * kvd)) {
                    kv3[r * (qd + 2 * kvd) + qd + i] = kv5[(lead + r) * 2 * kvd + i]
                }
            }
            var pt = base
            pt.kvrow = uint(qd + 2 * kvd)
            pt.layerbase = uint(pos0 * kvd)
            var tok <- qkn_window_run(q3, kv3, cs3, wnh, pt, nr, mirn)
            var win_rows <- [for (i in range(nr * qd)); win.q[lead * qd + i]]
            check_exact(t, "the window form's q rows against the token rows' form", win_rows, tok.q)
            var mw <- [for (i in range(2 * nr * kvd)); win.m[(i / (nr * kvd)) * mirn + pos0 * kvd + i % (nr * kvd)]]
            var mt <- [for (i in range(2 * nr * kvd)); tok.m[(i / (nr * kvd)) * mirn + pos0 * kvd + i % (nr * kvd)]]
            check_exact(t, "the window form's K and V mirror rows against the token rows' form", mw, mt)
            delete mw
            delete mt
            var kept = 0
            for (i in range(lead * qd)) {
                kept += win.q[i] == q5[i] ? 1 : 0
            }
            t |> equal(kept, lead * qd, "the q rows ahead of the window's row base are untouched")
            t |> success(mismatch_exact(win_rows, [for (i in range(nr * qd)); q5[lead * qd + i]]) > 0, "the window form roped its q rows in place")
            delete win_rows
            delete win
            delete tok
            delete q3
            delete kv3
            delete cs3
            delete q5
            delete kv5
            delete cs5
            delete wnh
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The batched rope and K/V store (split and merged k|v rows, biased, and at a row base past poison rows) and the fused qk-norm rope store match the CPU oracle within 2e-3, the N-row qkn form bit for bit")]
def test_vkd_rope_b_pair(t0 : T?) {
    t0 |> run("batch rope + fused qkn-rope class kernels == the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(ensure_rope_kv_b_cls() && ensure_qkn_rope_cls())) {
                t |> skip("no Vulkan device")
                return
            }
            rope_kv_b_arm(t, false, true)
            rope_kv_b_row0_arm(t)
            qkn_rope_arm(t, false, true)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The attention prep class run as the q and k passes matches the CPU oracle within 2e-3: gated q deinterleave, projection bias, per-head qk rms, partial NEOX rope, the k panel at absolute rows")]
def test_vkd_at_prep(t0 : T?) {
    t0 |> run("attention prep class (q+k collapse) == the CPU oracle (gated+qknorm+partial rope+projection bias)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            if (!ensure_at_prep_cls()) {
                t |> skip("at_prep class declined on this device (workgroup cap)")
                return
            }
            let nh = 4
            let nkvh = 2
            let hs = 64
            let half = 16   // PARTIAL rope: dims [32, 64) pass through unroped
            let qd = nh * hs
            let kvd = nkvh * hs
            let rows = 3
            let w0 = 5      // the k panel lands at absolute positions
            let eps = 0.00001
            let flags = AT_FLAG_GATED_Q | AT_FLAG_QK_NORM
            // smalls layout (offsets ride meta words / push args): eps@0, rmsq@16, rmsk@16+hs,
            // cos rows, sin rows
            let rmsq_off = 16
            let rmsk_off = 16 + hs
            let cos_off = 16 + 2 * hs
            let sin_off = cos_off + rows * half
            let sm_n = sin_off + rows * half
            var srcqh <- row_fill(rows * 2 * qd, 19, 0, 0.045, 1.7, 79)
            var srckh <- row_fill(rows * kvd, 27, 0, 0.055, 1.4, 59)
            var smh <- row_fill(sm_n, 11, 0, 0.05, 0.8, 37)
            var bh <- row_fill(qd + kvd, 7, 0, 0.03, 0.3, 23)   //! the projection bias: [q (qd) | k (kvd)], the k pass reads at boff = qd
            smh[0] = eps
            var o_cls : array<float>
            with_cell_planes() $(var cp : CellPlanes) {
                let psq = cp |> in_(srcqh)
                let psk = cp |> in_(srckh)
                let psm = cp |> in_(smh)
                let pb = cp |> in_(bh)
                let pqp = cp |> out_(rows * qd)
                let pg = cp |> out_(rows * qd)
                let pkp = cp |> out_((w0 + rows) * kvd)
                // the class collapse: ONE kernel, two dispatches with different push values
                var scq = cp |> cls_set(fixed_array(psq, pqp, pg, psm, pb), @@set_at_prep_cls)
                var sck = cp |> cls_set(fixed_array(psk, pkp, pg, psm, pb), @@set_at_prep_cls)
                var pcq = AtPrepArgs(d = uint(qd), nh = uint(nh), hs = uint(hs),
                    half = uint(half), flags = flags, rms_off = uint(rmsq_off),
                    cos_off = uint(cos_off), sin_off = uint(sin_off), obase = 0u,
                    is_q_pass = 1u, boff = 0u, hasb = 1u, eps = eps)
                var pck = AtPrepArgs(d = uint(kvd), nh = uint(nkvh), hs = uint(hs),
                    half = uint(half), flags = flags, rms_off = uint(rmsk_off),
                    cos_off = uint(cos_off), sin_off = uint(sin_off), obase = uint(w0),
                    is_q_pass = 0u, boff = uint(qd), hasb = 1u, eps = eps)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_at_prep_cls(raw, h, scq, pcq, int64(rows))
                    enc_at_prep_cls(raw, h, sck, pck, int64(rows))
                }
                for (p in fixed_array(pqp, pg, pkp)) {
                    o_cls |> push_from(cp |> plane_run(p))
                }
            }
            //! oracle: deinterleave (gated q), bias, per-head rms with the pass's weight row, partial NEOX rope over dims [0, 2*half), panel rows at obase + p
            var o_ref : array<float>
            o_ref |> resize(2 * rows * qd + (w0 + rows) * kvd)
            let kb0 = 2 * rows * qd + w0 * kvd
            for (p in range(rows)) {
                for (leg in range(2)) {
                    let isq = leg == 0
                    let d = isq ? qd : kvd
                    let nhh = isq ? nh : nkvh
                    let rms_off = isq ? rmsq_off : rmsk_off
                    let boff = isq ? 0 : qd
                    var inscope rrow : array<float>
                    rrow |> resize(d)
                    for (i in range(d)) {
                        let hh = i / hs
                        let j = i % hs
                        if (isq) {
                            rrow[i] = srcqh[p * 2 * qd + hh * 2 * hs + j] + bh[i]
                            o_ref[rows * qd + p * qd + i] = srcqh[p * 2 * qd + hh * 2 * hs + hs + j]
                        } else {
                            rrow[i] = srckh[p * kvd + i] + bh[boff + i]
                        }
                    }
                    for (hh in range(nhh)) {
                        unsafe {
                            rmsnorm(addr<float?>(rrow[hh * hs]), addr<float const?>(rrow[hh * hs]), addr<float const?>(smh[rms_off]), int64(hs), eps)
                        }
                    }
                    rope_tab_ref(rrow, 0, hs, 2 * half, d, true, smh, smh, cos_off + p * half, sin_off + p * half)
                    for (i in range(d)) {
                        o_ref[(isq ? p * qd : kb0 + p * kvd) + i] = rrow[i]
                    }
                    delete rrow
                }
            }
            var bad = 0
            for (i in range(2 * rows * qd)) {   // q panel + gate stash
                if (!approx(o_cls[i], o_ref[i])) {
                    bad++
                }
            }
            for (i in range(rows * kvd)) {   // k panel: only the written absolute rows
                if (!approx(o_cls[kb0 + i], o_ref[kb0 + i])) {
                    bad++
                }
            }
            t |> success(bad == 0, "at_prep class collapse matches the CPU oracle ({bad} off)")
            delete srcqh
            delete srckh
            delete smh
            delete bh
            delete o_ref
            delete o_cls
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

let private HCT_DIM = 96        //! off the 256-lane workgroup: the row loops take a tail, the elementwise grids a partial group
let private HCT_HC = 4
let private HCT_LR = 32         //! one Q8_0 block of low-rank row
let private HCT_HCD = HCT_HC * HCT_DIM
let private HCT_EPS = 1e-6

//! the hc_mix oracle over `rows` wide rows: the engine's mixer tail with no scatter logits, the mean of each row's sigmoid-gated streams
def private hc_mix_ref(xn, gate : array<float>; rows : int) : array<float> {
    var want : array<float>
    want |> resize(rows * HCT_DIM)
    var gated := xn
    for (r in range(rows)) {
        unsafe {
            hc_mix_tail(addr(gated[r * HCT_HCD]), addr(gate[r * HCT_HCD]), null, null, addr(want[r * HCT_DIM]), int64(HCT_DIM), int64(HCT_HC))
        }
    }
    delete gated
    return <- want
}

//! the CPU rmsnorm of `n` elements from `xo` under the weight row at `wo`, into `out` from `oo`
def private hct_rms(x : array<float>; xo : int; w : array<float>; wo : int; n : int; var out : array<float>; oo : int) {
    unsafe {
        rmsnorm(addr<float?>(out[oo]), addr<float const?>(x[xo]), addr<float const?>(w[wo]), int64(n), HCT_EPS)
    }
}

//! the scatter's CPU form: res_c += out x 2 sigmoid(inj_c / hc), `out` the block row, or under `moe` the routed sum plus the shared row at `g`
def private hct_comb_ref(res : array<float>; outr, inj, acc : array<float>; moe, sh : bool; g : float) : array<float> {
    var r := res
    let v <- [for (i in range(HCT_DIM)); moe ? acc[i] + (sh ? outr[i] * g : 0.0) : outr[i]]
    unsafe {
        hc_combine(addr(r[0]), addr(v[0]), addr(inj[0]), int64(HCT_DIM), int64(HCT_HC))
    }
    return <- r
}

[test(description = "The hyper-connection seams match their CPU forms within 2e-3: grouped rms with a per-stream gamma at a site offset, silu(lo / hc) Q8_0 requant within a quant step, the gated stream mean, and the scatter on its four flag paths")]
def test_vkd_hc_seams(t0 : T?) {
    t0 |> run("hc_norm: stream c of the wide row under gamma row c == the CPU rmsnorm, the site's rows at an offset") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_hc_norm_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let res <- row_fill(HCT_HCD, 31, 7, 0.05, 1.7)
            let wn <- row_fill(2 * HCT_HCD, 13, 5, 0.03, 1.1)   //! two sites' gamma rows: the dispatch reads the second site's
            var want : array<float>
            want |> resize(HCT_HCD)
            unsafe {
                hc_grouped_norm(addr(want[0]), addr(res[0]), addr(wn[HCT_HCD]), int64(HCT_DIM), int64(HCT_HC), HCT_EPS)
            }
            with_cell_planes() $(var cp : CellPlanes) {
                let rp = cp |> in_(res)
                let wp = cp |> in_(wn)
                let xp = cp |> out_(HCT_HCD)
                var s = cp |> cls_set(fixed_array(rp, xp, wp), @@set_hc_norm_cls)
                var pa = GkHcNormArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), woff = uint(HCT_HCD), row0 = 0u, eps = HCT_EPS)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_hc_norm_cls(raw, h, s, pa, int64(HCT_HC))
                }
                check_rows(t, "hc_norm vs the grouped CPU rmsnorm", cp |> plane_run(xp), want, BAR_APPROX, HCT_DIM)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t0 |> run("hc_lo_rq: silu(lo / hc) into Q8_0 blocks == the CPU quantizer over the activated row") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_hc_lo_rq_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let lo <- row_fill(HCT_LR, 19, 3, 0.4, 6.0)
            var act : array<float>
            act |> resize(HCT_LR)
            for (i in range(HCT_LR)) {
                let v = lo[i] / float(HCT_HC)
                act[i] = silu_f32(v)
            }
            var q_ref : array<int8>
            var s_ref : array<float>
            q_ref |> resize(HCT_LR)
            s_ref |> resize(HCT_LR / 32)
            quantize_q8_0_into(act, int64(HCT_LR), q_ref, s_ref, 0l, 0l)
            with_cell_planes() $(var cp : CellPlanes) {
                let lp = cp |> in_(lo)
                let qp = cp |> out_(HCT_LR / 4)   //! the quant bytes: a float slot holds four
                let sp = cp |> out_(HCT_LR / 32)
                var s = cp |> cls_set(fixed_array(lp, qp, sp), @@set_hc_lo_rq_cls)
                var pa = HcLoArgs(nblk = uint(HCT_LR / 32), inv_hc = 1.0 / float(HCT_HC))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_hc_lo_rq_cls(raw, h, s, pa, rq_wgs(false, int64(HCT_LR)))
                }
                let scales <- cp |> plane_run(sp)
                check_rows(t, "hc_lo_rq block scales vs the CPU quantizer", scales, s_ref, BAR_APPROX, FLAT_ROWS)
                let qbytes <- staged(cp.host.mapped, cp.host_off[qp], HCT_LR, type<int8>)
                var deq, deq_ref : array<float>
                deq |> resize(HCT_LR)
                deq_ref |> resize(HCT_LR)
                for (i in range(HCT_LR)) {
                    deq[i] = float(int(qbytes[i])) * scales[i / 32]
                    deq_ref[i] = float(int(q_ref[i])) * s_ref[i / 32]
                }
                //! a quant may round a step apart where the device's exp lands the activation on the other side of a boundary: the bar is one step
                check_rows(t, "hc_lo_rq dequantized row vs the CPU quantizer's", deq, deq_ref, Bar(rel = 0.0, abs_floor = 1.01 * s_ref[0], poison = 1.0), FLAT_ROWS)
                delete deq
                delete deq_ref
            }
            delete act
            delete q_ref
            delete s_ref
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t0 |> run("hc_mix: the sigmoid-gated stream mean into the block input row == the CPU form") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_hc_mix_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let xn <- row_fill(HCT_HCD, 23, 11, 0.05, 1.3)
            let gate <- row_fill(HCT_HCD, 29, 5, 0.2, 3.0)
            let want <- hc_mix_ref(xn, gate, 1)
            with_cell_planes() $(var cp : CellPlanes) {
                let xp = cp |> in_(xn)
                let gp = cp |> in_(gate)
                let bp = cp |> out_(HCT_DIM)
                var s = cp |> cls_set(fixed_array(xp, gp, bp), @@set_hc_mix_cls)
                var pa = GkHcMixArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), rows = 1u)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_hc_mix_cls(raw, h, s, pa, int64((HCT_DIM + 255) / 256))
                }
                check_rows(t, "hc_mix vs the CPU gated mean", cp |> plane_run(bp), want, BAR_APPROX, FLAT_ROWS)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t0 |> run("hc_comb: the scatter under the site logits - the plain row, the routed sum with the shared row gated, ungated, and with no shared row") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_hc_comb_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let res <- row_fill(HCT_HCD, 37, 3, 0.05, 1.2)
            let outr <- row_fill(HCT_DIM, 41, 7, 0.06, 1.5)
            let inj <- row_fill(HCT_HC, 43, 5, 0.9, 1.8)
            let acc <- row_fill(HCT_DIM, 47, 9, 0.04, 1.1)
            let lstride = 9
            let lidx = lstride - 1   // the gate logit sits in the row's last column
            var logits <- row_fill(lstride, 53, 1, 0.5, 2.0)
            logits[lidx] = 0.7   // a sigmoid off one half, so the ungated arm reads apart
            let g = sigmoid_f32(logits[lidx])
            with_cell_planes() $(var cp : CellPlanes) {
                let rp0 = cp |> io_(res)
                let rp1 = cp |> io_(res)
                let rp2 = cp |> io_(res)
                let rp3 = cp |> io_(res)
                let op = cp |> in_(outr)
                let ip = cp |> in_(inj)
                let ap = cp |> in_(acc)
                let lp = cp |> in_(logits)
                var s0 = cp |> cls_set(fixed_array(rp0, op, ip, ap, lp), @@set_hc_comb_cls)
                var s1 = cp |> cls_set(fixed_array(rp1, op, ip, ap, lp), @@set_hc_comb_cls)
                var s2 = cp |> cls_set(fixed_array(rp2, op, ip, ap, lp), @@set_hc_comb_cls)
                var s3 = cp |> cls_set(fixed_array(rp3, op, ip, ap, lp), @@set_hc_comb_cls)
                let wgs = int64((HCT_HCD + 255) / 256)
                var pa0 = GkHcCombArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), moe_on = 0u, sh_on = 0u, gated = 0u, rows = 1u, row0 = 0u, lstride = uint(lstride))
                var pa1 = GkHcCombArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), moe_on = 1u, sh_on = 1u, gated = 1u, rows = 1u, row0 = 0u, lstride = uint(lstride))
                var pa2 = GkHcCombArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), moe_on = 1u, sh_on = 1u, gated = 0u, rows = 1u, row0 = 0u, lstride = uint(lstride))
                var pa3 = GkHcCombArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), moe_on = 1u, sh_on = 0u, gated = 1u, rows = 1u, row0 = 0u, lstride = uint(lstride))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_hc_comb_cls(raw, h, s0, pa0, wgs)
                    enc_hc_comb_cls(raw, h, s1, pa1, wgs)
                    enc_hc_comb_cls(raw, h, s2, pa2, wgs)
                    enc_hc_comb_cls(raw, h, s3, pa3, wgs)
                }
                check_rows(t, "hc_comb plain (the block row)", cp |> plane_run(rp0), hct_comb_ref(res, outr, inj, acc, false, false, 1.0), BAR_APPROX, HCT_DIM)
                check_rows(t, "hc_comb routed + gated shared row", cp |> plane_run(rp1), hct_comb_ref(res, outr, inj, acc, true, true, g), BAR_APPROX, HCT_DIM)
                check_rows(t, "hc_comb routed + ungated shared row", cp |> plane_run(rp2), hct_comb_ref(res, outr, inj, acc, true, true, 1.0), BAR_APPROX, HCT_DIM)
                check_rows(t, "hc_comb routed, no shared row", cp |> plane_run(rp3), hct_comb_ref(res, outr, inj, acc, true, false, g), BAR_APPROX, HCT_DIM)
                let r1 <- cp |> plane_run(rp1)
                let r2 <- cp |> plane_run(rp2)
                t |> success(mismatch_approx(r1, r2) > 0, "the gated and ungated arms land apart (the gate is read)")
            }
            delete logits
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the window forms of the mixer seams: the norm at a row offset, the gated mean and the scatter over rows - each against the
//! one-row CPU form applied a row at a time, the rows outside the dispatch's slice untouched
[test(description = "The window forms of the hyper-connection seams (hc_init copies, cat2 exact, hc_norm over rows and from row0, hc_mix and hc_comb over rows) match the one-row CPU form a row at a time within 2e-3, rows outside untouched")]
def test_vkd_hc_rows(t0 : T?) {
    t0 |> run("hc_init: hc copies of every embedded row open the wide rows") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_hc_init_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let rows = 3
            let x <- row_fill(rows * HCT_DIM, 31, 7, 0.05, 1.7)
            var want : array<float>
            want |> resize(rows * HCT_HCD)
            for (r in range(rows)) {
                for (c in range(HCT_HC)) {
                    for (i in range(HCT_DIM)) {
                        want[r * HCT_HCD + c * HCT_DIM + i] = x[r * HCT_DIM + i]
                    }
                }
            }
            with_cell_planes() $(var cp : CellPlanes) {
                let xp = cp |> in_(x)
                let rp = cp |> out_(rows * HCT_HCD)
                var s = cp |> cls_set(fixed_array(xp, rp), @@set_hc_init_cls)
                var pa = GkHcInitArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), rows = uint(rows))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_hc_init_cls(raw, h, s, pa, int64((rows * HCT_HCD + 255) / 256))
                }
                check_rows(t, "hc_init wide rows", cp |> plane_run(rp), want, BAR_APPROX, HCT_HCD)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t0 |> run("cat2: [a row ; b row] position-major over the streams, stream-major past a carried row, a read at a cat's stride") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_cat2_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            //! (np, rep, smaj, a0, as_, b0) a row: the hc draft and verify warm, the chain's prompt warm, the draft's in-cat row
            for (arm in [(3, HCT_HC, 0, 0, 0, 0), (3, HCT_HC, 1, 1, 0, HCT_HC), (1, HCT_HC, 0, 0, 2 * HCT_DIM, 0), (5, 1, 0, 2, 0, 2)]) {
                let (np, rep, smaj, a0, as_, b0) = arm
                let rows = np * rep
                let ast = as_ == 0 ? HCT_DIM : as_
                var inscope a <- row_fill((a0 + np) * ast, 31, 7, 0.05, 1.7)
                var inscope b <- row_fill((b0 + rows) * HCT_DIM, 13, 5, 0.03, 1.1)
                var inscope want : array<float>
                want |> resize(rows * 2 * HCT_DIM)
                for (r in range(rows)) {
                    let p = smaj != 0 ? r % np : r / rep
                    let c = smaj != 0 ? r / np : r % rep
                    for (i in range(HCT_DIM)) {
                        want[r * 2 * HCT_DIM + i] = a[(a0 + p) * ast + i]
                        want[r * 2 * HCT_DIM + HCT_DIM + i] = b[(b0 + p * rep + c) * HCT_DIM + i]
                    }
                }
                with_cell_planes() $(var cp : CellPlanes) {
                    let yp = cp |> out_(rows * 2 * HCT_DIM)
                    let ap = cp |> in_(a)
                    let bp = cp |> in_(b)
                    var s = cp |> cls_set(fixed_array(yp, ap, bp), @@set_cat2_cls)
                    var pa = GkCat2Args(d = uint(HCT_DIM), rows = uint(rows), rep = uint(rep), smaj = uint(smaj), np = uint(np), a0 = uint(a0),
                        as_ = uint(as_), b0 = uint(b0))
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        enc_cat2_cls(raw, h, s, pa, int64((rows * HCT_DIM + 255) / 256))
                    }
                    check_rows(t, "cat2 np {np} rep {rep} smaj {smaj} a0 {a0} as {as_} b0 {b0}", cp |> plane_run(yp), want, BAR_EXACT, 2 * HCT_DIM)
                }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t0 |> run("hc_norm over rows: two wide rows normed at once, and the last row alone from row0 into row 0 (the head mixer's read)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_hc_norm_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let res <- row_fill(2 * HCT_HCD, 31, 7, 0.05, 1.7)
            let wn <- row_fill(HCT_HCD, 13, 5, 0.03, 1.1)
            var want : array<float>
            want |> resize(2 * HCT_HCD)
            for (g in range(2 * HCT_HC)) {
                hct_rms(res, g * HCT_DIM, wn, (g % HCT_HC) * HCT_DIM, HCT_DIM, want, g * HCT_DIM)
            }
            let want1 <- copy_span(want, HCT_HCD, HCT_HCD)
            with_cell_planes() $(var cp : CellPlanes) {
                let rp = cp |> in_(res)
                let wp = cp |> in_(wn)
                let xp = cp |> out_(2 * HCT_HCD)
                let xp1 = cp |> out_(HCT_HCD)
                var s = cp |> cls_set(fixed_array(rp, xp, wp), @@set_hc_norm_cls)
                var s1 = cp |> cls_set(fixed_array(rp, xp1, wp), @@set_hc_norm_cls)
                var pa = GkHcNormArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), woff = 0u, row0 = 0u, eps = HCT_EPS)
                var pa1 = GkHcNormArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), woff = 0u, row0 = 1u, eps = HCT_EPS)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_hc_norm_cls(raw, h, s, pa, int64(2 * HCT_HC))
                    enc_hc_norm_cls(raw, h, s1, pa1, int64(HCT_HC))
                }
                check_rows(t, "hc_norm two rows", cp |> plane_run(xp), want, BAR_APPROX, HCT_DIM)
                check_rows(t, "hc_norm the last row from row0 into row 0", cp |> plane_run(xp1), want1, BAR_APPROX, HCT_DIM)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t0 |> run("hc_mix over rows: two rows' gated stream means") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_hc_mix_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let xn <- row_fill(2 * HCT_HCD, 23, 11, 0.05, 1.3)
            let gate <- row_fill(2 * HCT_HCD, 29, 5, 0.2, 3.0)
            let want <- hc_mix_ref(xn, gate, 2)
            with_cell_planes() $(var cp : CellPlanes) {
                let xp = cp |> in_(xn)
                let gp = cp |> in_(gate)
                let bp = cp |> out_(2 * HCT_DIM)
                var s = cp |> cls_set(fixed_array(xp, gp, bp), @@set_hc_mix_cls)
                var pa = GkHcMixArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), rows = 2u)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_hc_mix_cls(raw, h, s, pa, int64((2 * HCT_DIM + 255) / 256))
                }
                check_rows(t, "hc_mix two rows", cp |> plane_run(bp), want, BAR_APPROX, HCT_DIM)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
    t0 |> run("hc_comb over rows: the routed + gated scatter of rows 1..2 of three, each row under its own logits, row 0 untouched") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_hc_comb_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let rows = 3
            let lstride = 9
            let lidx = lstride - 1
            let res <- row_fill(rows * HCT_HCD, 37, 3, 0.05, 1.2)
            let outr <- row_fill(rows * HCT_DIM, 41, 7, 0.06, 1.5)
            let inj <- row_fill(rows * HCT_HC, 43, 5, 0.9, 1.8)
            let acc <- row_fill(rows * HCT_DIM, 47, 9, 0.04, 1.1)
            let logits <- row_fill(rows * lstride, 53, 1, 0.5, 2.0)
            var want : array<float>
            want |> reserve(rows * HCT_HCD)
            want |> push_from(copy_span(res, 0, HCT_HCD))
            for (r in range(1, rows)) {
                let g = sigmoid_f32(logits[r * lstride + lidx])
                want |> push_from(hct_comb_ref(copy_span(res, r * HCT_HCD, HCT_HCD), copy_span(outr, r * HCT_DIM, HCT_DIM),
                    copy_span(inj, r * HCT_HC, HCT_HC), copy_span(acc, r * HCT_DIM, HCT_DIM), true, true, g))
            }
            with_cell_planes() $(var cp : CellPlanes) {
                let rp = cp |> io_(res)
                let op = cp |> in_(outr)
                let ip = cp |> in_(inj)
                let ap = cp |> in_(acc)
                let lp = cp |> in_(logits)
                var s = cp |> cls_set(fixed_array(rp, op, ip, ap, lp), @@set_hc_comb_cls)
                var pa = GkHcCombArgs(dim = uint(HCT_DIM), hc = uint(HCT_HC), moe_on = 1u, sh_on = 1u, gated = 1u,
                    rows = uint(rows - 1), row0 = 1u, lstride = uint(lstride))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_hc_comb_cls(raw, h, s, pa, int64(((rows - 1) * HCT_HCD + 255) / 256))
                }
                check_rows(t, "hc_comb rows 1..2 scattered, row 0 kept", cp |> plane_run(rp), want, BAR_APPROX, HCT_DIM)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

let private PLT_NROWS = 5   //! the conv ring: (kern - 1) x dil + 1 rows at kern 3, dil 2
let private PLT_KERN = 3
let private PLT_DIL = 2

//! the PLE gate's CPU form for the row at `row_at`: each stream's normed key against its normed residual, the signed-sqrt sigmoid
//! gate on the value row at `val_at` into `gated`, the gated row normed into `normed` at `normed_at`; returns the stream dots
def private ple_gate_row_ref(key, res, val, wn : array<float>; row_at, val_at : int; var gated : array<float>; var normed : array<float>;
                             normed_at : int) : array<float> {
    let dim = HCT_DIM
    let hcd = HCT_HCD
    var kn, qn : array<float>
    kn |> resize(hcd)
    qn |> resize(hcd)
    var svs : array<float>
    svs |> reserve(HCT_HC)
    for (c in range(HCT_HC)) {
        hct_rms(key, row_at + c * dim, wn, c * dim, dim, kn, c * dim)
        hct_rms(res, row_at + c * dim, wn, hcd + c * dim, dim, qn, c * dim)
        var sv = 0.0
        for (i in range(dim)) {
            sv += kn[c * dim + i] * qn[c * dim + i]
        }
        sv *= 1.0 / sqrt(float(dim))
        svs |> push(sv)
        let mag = sqrt(max(abs(sv), 1.0e-6))
        let g = sigmoid_f32(sv > 0.0 ? mag : (sv < 0.0 ? -mag : 0.0))
        for (i in range(dim)) {
            gated[row_at + c * dim + i] = val[val_at + i] * g
        }
        hct_rms(gated, row_at + c * dim, wn, 2 * hcd + c * dim, dim, normed, normed_at + c * dim)
    }
    delete kn
    delete qn
    return <- svs
}

//! the side input's two kernels at position `pos` against the CPU form: the gate's `gated` rows and the ring slot it writes, the
//! conv's landing in the residual; a position under the taps' reach (`pos` < (kern - 1) x dil) reads zero before the sequence
def private ple_side_case(t : T?; pos : int) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let dim = HCT_DIM
        let hc = HCT_HC
        let hcd = HCT_HCD
        var key <- row_fill(hcd, 31, 7, 0.05, 1.7)
        for (i in range(dim, 2 * dim)) {   //! streams 1 and 3 read a negated key: their dots take the other sign
            key[i] = -key[i]
            key[2 * dim + i] = -key[2 * dim + i]
        }
        let res <- row_fill(hcd, 13, 5, 0.06, 1.9)
        let val <- row_fill(dim, 17, 3, 0.05, 1.4)
        let hist <- row_fill(PLT_NROWS * hcd, 19, 11, 0.04, 1.2)
        let wn <- row_fill(3 * hcd + hcd * PLT_KERN, 23, 9, 0.03, 1.1)
        var gated_ref : array<float>
        var hist_ref := hist
        var res_ref := res
        gated_ref |> resize(hcd)
        let slot = (pos % PLT_NROWS) * hcd
        var svs <- ple_gate_row_ref(key, res, val, wn, 0, 0, gated_ref, hist_ref, slot)
        var npos_sv = 0
        var nneg_sv = 0
        for (sv in svs) {
            if (sv > 0.0) {
                npos_sv++
            } elif (sv < 0.0) {
                nneg_sv++
            }
        }
        delete svs
        t |> success(npos_sv > 0 && nneg_sv > 0, "the fixture's stream dots take both signs ({npos_sv} positive, {nneg_sv} negative)")
        for (e in range(hcd)) {
            var co = 0.0
            for (k in range(PLT_KERN)) {
                let src_pos = pos - (PLT_KERN - 1 - k) * PLT_DIL
                if (src_pos >= 0) {
                    co += wn[3 * hcd + e * PLT_KERN + k] * hist_ref[(src_pos % PLT_NROWS) * hcd + e]
                }
            }
            res_ref[e] = (res[e] + gated_ref[e]) + silu_f32(co)
        }
        var toks <- [TokMeta(pos = uint(pos), cnt = uint(pos + 1), dnslot = 0u)]
        with_cell_planes() $(var cp : CellPlanes) {
            let kp = cp |> in_(key)
            let rp = cp |> io_(res)
            let vp = cp |> in_(val)
            let gp = cp |> out_(hcd)
            let hp = cp |> io_(hist)
            let wp = cp |> in_(wn)
            let tp = cp |> in_plain(toks)
            var sg = cp |> cls_set(fixed_array(kp, rp, vp, gp, hp, wp, tp, hp), @@set_ple_gate_cls)
            var sc = cp |> cls_set(fixed_array(rp, gp, hp, wp, tp, hp), @@set_ple_conv_cls)
            var pg = GkPleGateArgs(dim = uint(dim), hc = uint(hc), nrows = uint(PLT_NROWS),
                rows = 0u, pos0 = 0u, eps = HCT_EPS, inv_sq = 1.0 / sqrt(float(dim)))
            var pc = GkPleConvArgs(dim = uint(dim), hc = uint(hc), kern = uint(PLT_KERN), dil = uint(PLT_DIL),
                rows = 0u, pos0 = 0u)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_ple_gate_cls(raw, h, sg, pg, int64(hc))
                enc_ple_conv_cls(raw, h, sc, pc, int64((hcd + 255) / 256))
            }
            check_rows(t, "ple_gate gated rows at pos {pos}", cp |> plane_run(gp), gated_ref, BAR_APPROX, dim)
            check_rows(t, "ple_gate conv ring at pos {pos} (the slot written, the others kept)", cp |> plane_run(hp), hist_ref, BAR_APPROX, hcd)
            check_rows(t, "ple_conv residual landing at pos {pos}", cp |> plane_run(rp), res_ref, BAR_APPROX, dim)
        }
        delete toks
        delete gated_ref
        delete hist_ref
        delete res_ref
    }
}

//! the side input's window form over `rows` rows from `pos0` against the CPU form a row at a time: the gate's rows and its normed
//! panel rows, the conv reading a tap inside the window off the panel and before it off the ring;
//! `tok_pos`: `pos0` off the token record (`PLE_POS_TOK`, the verify's form) and the rows committed to the ring after the conv (`PleCommit`); without it the ring stays untouched
def private ple_panel_case(t : T?; rows, pos0 : int; tok_pos : bool = false) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let dim = HCT_DIM
        let hc = HCT_HC
        let hcd = HCT_HCD
        var key <- row_fill(rows * hcd, 31, 7, 0.05, 1.7)
        for (r in range(rows)) {
            for (i in range(dim, 2 * dim)) {   //! streams 1 and 3 read a negated key, as the one-row case
                key[r * hcd + i] = -key[r * hcd + i]
                key[r * hcd + 2 * dim + i] = -key[r * hcd + 2 * dim + i]
            }
        }
        let res <- row_fill(rows * hcd, 13, 5, 0.06, 1.9)
        let val <- row_fill(rows * dim, 17, 3, 0.05, 1.4)
        let hist <- row_fill(PLT_NROWS * hcd, 19, 11, 0.04, 1.2)
        let wn <- row_fill(3 * hcd + hcd * PLT_KERN, 23, 9, 0.03, 1.1)
        var gated_ref, panel_ref : array<float>
        var res_ref := res
        gated_ref |> resize(rows * hcd)
        panel_ref |> resize(rows * hcd)
        for (r in range(rows)) {
            var inscope svs <- ple_gate_row_ref(key, res, val, wn, r * hcd, r * dim, gated_ref, panel_ref, r * hcd)
            delete svs
        }
        var from_ring = 0
        var from_panel = 0
        for (r in range(rows)) {
            let pos = pos0 + r
            for (e in range(hcd)) {
                var co = 0.0
                for (k in range(PLT_KERN)) {
                    let src_pos = pos - (PLT_KERN - 1 - k) * PLT_DIL
                    if (src_pos >= pos0) {
                        co += wn[3 * hcd + e * PLT_KERN + k] * panel_ref[(src_pos - pos0) * hcd + e]
                        from_panel += e == 0 ? 1 : 0
                    } elif (src_pos >= 0) {
                        co += wn[3 * hcd + e * PLT_KERN + k] * hist[(src_pos % PLT_NROWS) * hcd + e]
                        from_ring += e == 0 ? 1 : 0
                    }
                }
                res_ref[r * hcd + e] = (res[r * hcd + e] + gated_ref[r * hcd + e]) + silu_f32(co)
            }
        }
        t |> success(from_ring > 0 && from_panel > 0, "the fixture's taps read both the ring and the panel ({from_ring} ring, {from_panel} panel)")
        var hist_ref := hist
        if (tok_pos) {
            for (r in range(rows)) {
                let slot = (pos0 + r) % PLT_NROWS
                for (e in range(hcd)) {
                    hist_ref[slot * hcd + e] = panel_ref[r * hcd + e]
                }
            }
        }
        var toks <- [TokMeta(pos = uint(tok_pos ? pos0 : 0), cnt = 1u, dnslot = 0u)]
        with_cell_planes() $(var cp : CellPlanes) {
            let kp = cp |> in_(key)
            let rp = cp |> io_(res)
            let vp = cp |> in_(val)
            let gp = cp |> out_(rows * hcd)
            let hp = cp |> io_(hist)
            let wp = cp |> in_(wn)
            let tp = cp |> in_plain(toks)
            let pp = cp |> out_(rows * hcd)
            var sg = cp |> cls_set(fixed_array(kp, rp, vp, gp, hp, wp, tp, pp), @@set_ple_gate_cls)
            var sc = cp |> cls_set(fixed_array(rp, gp, hp, wp, tp, pp), @@set_ple_conv_cls)
            var sm = cp |> cls_set(fixed_array(pp, hp, tp), @@set_ple_commit_cls)
            let push_pos = tok_pos ? PLE_POS_TOK : uint(pos0)
            var pg = GkPleGateArgs(dim = uint(dim), hc = uint(hc), nrows = uint(PLT_NROWS),
                rows = uint(rows), pos0 = push_pos, eps = HCT_EPS, inv_sq = 1.0 / sqrt(float(dim)))
            var pc = GkPleConvArgs(dim = uint(dim), hc = uint(hc), kern = uint(PLT_KERN), dil = uint(PLT_DIL),
                rows = uint(rows), pos0 = push_pos)
            var pm = PleCommitArgs(dim = uint(dim), hc = uint(hc), nrows = uint(PLT_NROWS), rows = uint(rows))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_ple_gate_cls(raw, h, sg, pg, int64(rows * hc))
                enc_ple_conv_cls(raw, h, sc, pc, int64((rows * hcd + 255) / 256))
                if (tok_pos) {
                    enc_ple_commit_cls(raw, h, sm, pm, int64((rows * hcd + 255) / 256))
                }
            }
            let form = tok_pos ? "pos off the token record" : "pos off the push"
            check_rows(t, "ple_gate window gated rows from pos {pos0} ({form})", cp |> plane_run(gp), gated_ref, BAR_APPROX, dim)
            check_rows(t, "ple_gate window panel rows (the normed gated rows, {form})", cp |> plane_run(pp), panel_ref, BAR_APPROX, dim)
            if (tok_pos) {
                check_rows(t, "ple_commit lands the rows in the ring's slots of their positions", cp |> plane_run(hp), hist_ref, BAR_APPROX, hcd)
            } else {
                check_rows(t, "ple_gate window leaves the ring untouched", cp |> plane_run(hp), hist, BAR_APPROX, hcd)
            }
            check_rows(t, "ple_conv window residual landing (taps off the panel and the ring, {form})", cp |> plane_run(rp), res_ref, BAR_APPROX, dim)
        }
        delete hist_ref
        delete toks
        delete gated_ref
        delete panel_ref
        delete res_ref
    }
}

[test(description = "The n-gram side input gate and conv match the CPU form within 2e-3 inside and under the taps reach, the ring slot written and others kept, in the window panel form and the verify form committing rows")]
def test_vkd_ple_side(t0 : T?) {
    t0 |> run("ple_gate + ple_conv: the n-gram side input's gate, its ring slot and the conv's landing == the CPU form, inside and under the taps' reach") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init() || !ensure_ple_gate_cls() || !ensure_ple_conv_cls() || !ensure_ple_commit_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            ple_side_case(t, 7)   //! every tap reads a written slot
            ple_side_case(t, 1)   //! the two earlier taps sit before the sequence and read zero
            ple_panel_case(t, 3, 6)   //! the window form: three rows whose taps read the ring before the window and the panel inside it
            ple_panel_case(t, 3, 6, true)   //! the verify's form: the position off the token record, three rows committed to the ring after the conv (1152 elements: the last workgroup partial, so the guard's false arm runs)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the deltanet cells' gate: a live device and a deltanet chain the device's shared memory holds; false with the skip registered
//! where either is missing
def private dn_cells_gate(t : T?) : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (!vk_moe_init()) {
            t |> skip("no Vulkan device")
            return false
        }
        if (!g_gpu.dn_shared_ok) {
            t |> skip("dn chain declined on this device (shared-memory cap)")
            return false
        }
        return true
    } else {
        return false
    }
}

[test(description = "dn_cap_tail writes for two captures in one dispatch, one past the taps and one under them reading the entry image, bit for bit the ring hand-off oracle, the words between the images keeping their sentinel")]
def test_vkd_dn_cap_tail(t0 : T?) {
    t0 |> run("dn_cap_tail == the ring hand-off of a window cut at the capture's row, into the checkpoint row") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            verify(ensure_dn_cap_tail_cls(), "the dn_cap_tail class rail must engage on a live device")
            let cd = 200
            let taps = 3
            let img = cd * taps
            let old_off = 16
            let wlen = 5
            let rows <- [4, 2]   //! a capture past the taps, and one under them (its first row off the entry image)
            var src <- hash_fill(wlen * cd, 523u, 1000u, 500.0, 1.0)
            var smalls <- hash_fill(old_off + 2 * img + 8, 911u, 1000u, 250.0, 2.0)   //! the oracle writes the cut ring's image past the entry image
            var inscope capw <- [uint(rows[0]), 0u, uint(rows[1]), uint(img + 4)]   //! the second row's base four floats past the first's image
            with_cell_planes() $(var cp : CellPlanes) {
                let ps = cp |> in_plain(src)
                let pm = cp |> in_plain(smalls)
                let pc = cp |> in_plain(capw)
                let pd = cp |> out_(2 * img + 4)
                var sc = cp |> cls_set(fixed_array(ps, pm, pc, pd), @@set_dn_cap_tail_cls)
                var pa = DnCapTailArgs(cd = uint(cd), taps = uint(taps), row0 = 0u, entry_off = uint(old_off), cap_rec = 0u, cap_hist_off = 0u)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_dn_cap_tail_cls(raw, h, sc, pa, dn_cap_tail_wgs(int64(cd), int64(taps)) * 2l)
                }
                var got <- cp |> plane_run(pd)
                for (ci in range(2)) {
                    let r = rows[ci]
                    var want_all <- dn_tail_oracle(src, smalls, cd, taps, max(r - taps, 0), max(taps - r, 0), old_off, old_off + img + 4)
                    var want <- [for (i in range(img)); want_all[old_off + img + 4 + i]]
                    var mine <- [for (i in range(img)); got[ci * (img + 4) + i]]
                    check_exact(t, "dn_cap_tail capture after {r} rows", mine, want)
                    delete mine
                    delete want
                    delete want_all
                }
                var lost = 0
                var first_lost = -1
                for (i in range(4)) {
                    if (float_bits_to_uint(got[img + i]) != NAN_SENTINEL_BITS) {
                        first_lost = first_lost < 0 ? img + i : first_lost
                        lost++
                    }
                }
                to_log(LOG_INFO, "dn_cap_tail gap: {lost} of 4 words lost their sentinel, first at word {first_lost}\n")
                t |> equal(lost, 0, "dn_cap_tail: the words between the two rows' images keep their sentinel ({lost} lost, first at word {first_lost})")
                delete got
            }
            delete smalls
            delete src
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the window chain's conv-history hand-off: the call's last window's rows into the per-channel ring image, and a window shorter
//! than the taps (a continuation's lone short window) reading its leading rows off the image the call entered on
[test(description = "dn_tail writes the per-channel ring bit for bit as the CPU form at 5, 3, 2 and 1 window rows over 200 channels, short windows reading the entry image, and differs from the zero-history ring")]
def test_vkd_dn_tail(t0 : T?) {
    t0 |> run("dn_tail == the per-channel ring the decode step reads: the last taps rows of a window, the leading rows of a window shorter than the taps off the entry image") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            verify(ensure_dn_tail_cls(), "the dn_tail class rail must engage on a live device")
            let cd = 200   //! off the 256-thread grid: the last workgroup partial
            let taps = 3
            let img = cd * taps
            let old_off = 16
            let out_off = old_off + img + 4   //! four foreign words between the two images, which the kernel must leave alone
            for (wlen in [5, 3, 2, 1]) {
                let row0 = max(wlen - taps, 0)
                let old_rows = max(taps - wlen, 0)
                var src <- hash_fill(wlen * cd, 515u + uint(wlen), 1000u, 500.0, 1.0)
                var smalls <- hash_fill(out_off + img + 8, 907u, 1000u, 250.0, 2.0)
                var want <- dn_tail_oracle(src, smalls, cd, taps, row0, old_rows, old_off, out_off)
                with_cell_planes() $(var cp : CellPlanes) {
                    let ps = cp |> in_plain(src)
                    let pm = cp |> io_(smalls)
                    var sc = cp |> cls_set(fixed_array(ps, pm), @@set_dn_tail_cls)
                    var pc = DnTailArgs(cd = uint(cd), taps = uint(taps), row0 = uint(row0), hist_off = uint(out_off), old_rows = uint(old_rows), old_off = uint(old_off))
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        enc_dn_tail_cls(raw, h, sc, pc, int64((img + 255) / 256))
                    }
                    var got <- cp |> plane_run(pm)
                    check_exact(t, "dn_tail at {wlen} window rows ({old_rows} off the entry image)", got, want)
                    if (old_rows > 0) {   //! the control: the zero-history tail a prompt from position zero writes must miss a continuation's ring
                        var zeroed := smalls
                        for (i in range(img)) {
                            zeroed[old_off + i] = 0.0
                        }
                        var from_zero <- dn_tail_oracle(src, zeroed, cd, taps, row0, old_rows, old_off, out_off)
                        for (i in range(img)) {
                            from_zero[old_off + i] = smalls[old_off + i]
                        }
                        t |> success(mismatch_exact(got, from_zero) > 0, "dn_tail at {wlen} rows: the zero-history ring differs from the continued one")
                        delete from_zero
                        delete zeroed
                    }
                    delete got
                }
                delete want
                delete smalls
                delete src
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the window rows `[lead, lead + npos)` of `rows` a row of `w` floats each, the `lead` rows ahead of them garbage that a kernel
//! reading them would carry into its output
def private dn_rows_at(rows : array<float>; lead, w : int) : array<float> {
    var out <- row_fill(lead * w, 31, 0, 7.0, 3.0, 13)
    out |> push_from(rows)
    return <- out
}

//! a segmented window's recurrent parts: the conv and the scan dispatched at a row base past zero read and write the part's rows
//! alone - its src and conv rows, its beta / g rows, its o rows - bit for bit the same rows dispatched at row 0

//! the chunked scan's arms run where the device has the KHR tiles at subgroup 32; there its stamp must compile, so a broken stamp reds the
//! cell instead of skipping as an absent device
def private dn_chunk_armed() : bool {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        return false if (!khr_kq_tile_on())
        verify(ensure_dn_scan_chunk_cls(), "the chunked deltanet scan must compile on a device with the KHR tiles at subgroup 32")
        return true
    } else {
        return false
    }
}

[test(description = "dn_conv and dn_scan at a row base past zero equal the row-0 dispatch bit for bit, lead rows untouched; a half-run capture equals the half-only scan exactly, and the chunked scan holds 1e-2 of peak")]
def test_vkd_dn_rows_base(t0 : T?) {
    t0 |> run("dn_conv and dn_scan at a row base past zero == the same rows at row 0, bit for bit, the rows ahead of the base untouched") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!dn_cells_gate(t)) return
            verify(ensure_dn_conv_cls() && ensure_dn_scan_cls(), "the dn class rails must engage on a device over the shared cap")
            let ds = 128
            let nkh = 2
            let nvh = 4
            let kd = nkh * ds
            let cd = 2 * kd + nvh * ds
            let di = nvh * ds
            let dconv = 4
            let taps = dconv - 1
            let npos = 21
            let lead = 9
            let eps = 0.00001
            let taps_off = 16
            let hist_off = taps_off + cd * dconv
            var inscope srch <- row_fill(npos * cd, 19, 0, 0.03, 1.1, 79)
            var inscope srcl <- dn_rows_at(srch, lead, cd)
            var inscope smh <- row_fill(hist_off + cd * taps, 11, 0, 0.02, 0.35, 37)
            var inscope convs : array<array<float>>
            for (base in fixed_array(0, lead)) {
                with_cell_planes() $(var cp : CellPlanes) {
                    let psrc = cp |> in_(base == 0 ? srch : srcl)
                    let psm = cp |> in_(smh)
                    let po = cp |> out_((base + npos) * cd)
                    var sc = cp |> cls_set(fixed_array(psrc, po, psm), @@set_dn_conv_cls)
                    var pc = GkDnConvArgs(npos = uint(npos), cd = uint(cd), kd = uint(kd), ds = uint(ds), dconv = uint(dconv), hist_mode = 1u,
                        taps_off = uint(taps_off), hist_off = uint(hist_off), eps = eps, qscale = 1.25, row0 = uint(base))
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        enc_dn_conv_cls(raw, h, sc, pc, dn_conv_wgs(int64(cd), int64(npos)))
                    }
                    var inscope o <- cp |> plane_run(po)
                    var lead_kept = 0
                    for (i in range(base * cd)) {
                        lead_kept += float_bits_to_uint(o[i]) == NAN_SENTINEL_BITS ? 1 : 0
                    }
                    t |> equal(lead_kept, base * cd, "dn_conv at row base {base}: the rows ahead of the base keep their sentinel")
                    convs |> emplace <| [for (i in range(npos * cd)); o[base * cd + i]]
                }
            }
            check_exact(t, "dn_conv at row base {lead} against row 0", convs[1], convs[0])
            //! the scan over the conv rows, with the beta / g rows and the o rows at the same base
            let beta_off = 16
            let g_off = beta_off + (lead + npos) * nvh
            let a_off = g_off + (lead + npos) * nvh
            let dt_off = a_off + nvh
            var inscope bg <- row_fill((lead + npos) * nvh, 17, 0, 0.03, 0.6, 43)
            var inscope scans : array<array<float>>
            var inscope cap_got, st_half, cap_ref : array<float>
            for (base in fixed_array(0, lead)) {
                var inscope smv : array<float>
                smv |> resize(dt_off + nvh)
                for (i in range(npos * nvh)) {
                    smv[beta_off + (base + i / nvh) * nvh + i % nvh] = bg[lead * nvh + i]
                    smv[g_off + (base + i / nvh) * nvh + i % nvh] = bg[i]
                }
                for (i in range(nvh)) {
                    smv[a_off + i] = -0.4 - float(i) * 0.1
                    smv[dt_off + i] = 0.05 * float(i)
                }
                var inscope convh : array<float>
                convh |> resize((base + npos) * cd)
                for (i in range(npos * cd)) {   //! unit-scale rows, the conv stage's L2-normed shape
                    convh[base * cd + i] = (float((i * 19) % 79) * 0.025 - 0.9) * 0.15
                }
                var inscope sth <- row_fill(nvh * ds * ds, 13, 0, 0.02, 0.5, 53)
                var inscope capw <- [uint(npos / 2), 0u]
                with_cell_planes() $(var cp : CellPlanes) {
                    let pconv = cp |> in_(convh)
                    let pst = cp |> io_(sth)
                    let psm = cp |> in_(smv)
                    let po = cp |> out_((base + npos) * di)
                    let pcaps = cp |> in_plain(capw)
                    let pcap = cp |> out_(nvh * ds * ds)
                    var sc = cp |> cls_set(fixed_array(pconv, pst, psm, po, pcaps, pcap), @@set_dn_scan_cls)
                    var pcs = DnScanArgs(npos = uint(npos), cd = uint(cd), kd = uint(kd), nvh = uint(nvh), nkh = uint(nkh), ds = uint(ds),
                        beta_off = uint(beta_off), g_off = uint(g_off), a_off = uint(a_off), dt_off = uint(dt_off), o_off = 0u,
                        di = uint(di), row0 = uint(base), cap_n = base == 0 ? 1u : 0u, cap_rec = 0u, cap_state_off = 0u)
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        enc_dn_scan_cls(raw, h, sc, pcs, dn_scan_wgs(int64(nvh), int64(ds)))
                    }
                    var inscope o <- cp |> plane_run(po)
                    var inscope st_got <- cp |> plane_run(pst)
                    var lead_kept = 0
                    for (i in range(base * di)) {
                        lead_kept += float_bits_to_uint(o[i]) == NAN_SENTINEL_BITS ? 1 : 0
                    }
                    t |> equal(lead_kept, base * di, "dn_scan at row base {base}: the o rows ahead of the base keep their sentinel")
                    var got <- [for (i in range(npos * di)); o[base * di + i]]
                    got |> push_from(st_got)
                    scans |> emplace(got)
                    if (base == 0) {
                        delete cap_got
                        cap_got <- cp |> plane_run(pcap)
                    } elif (dn_chunk_armed()) {   //! the chunked scan at the same row base past zero: its rows and state within the bar of the per-token scan's
                        let pst2 = cp |> io_(sth)
                        let po2 = cp |> out_((base + npos) * di)
                        var sc2 = cp |> cls_set(fixed_array(pconv, pst2, psm, po2, pcaps, pcap), @@set_dn_scan_chunk_cls)
                        cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                            enc_dn_scan_chunk_cls(raw, h, sc2, pcs, dn_scan_chunk_wgs(int64(nvh), int64(ds), DN_CHUNK_VS))
                        }
                        var inscope o2 <- cp |> plane_run(po2)
                        var inscope st2 <- cp |> plane_run(pst2)
                        var inscope got2 <- [for (i in range(npos * di)); o2[base * di + i]]
                        got2 |> push_from(st2)
                        let last = length(scans) - 1
                        let floor2 = 1e-2 * logits_maxabs(scans[last])
                        check_rows(t, "dn_scan_chunk at row base {base} within the bar of the per-token scan's rows and state", got2, scans[last],
                            Bar(rel = 1e-2, abs_floor = floor2, poison_of_max = true, poison_abs = 0.5), ds)
                    }
                }
                if (base == 0) {   //! the capture's references over the same fixture: the scan over the first half alone, and the CPU oracle
                    var inscope nocap <- [0u, 0u]
                    with_cell_planes() $(var cp : CellPlanes) {
                        let pconv = cp |> in_(convh)
                        let pst = cp |> io_(sth)
                        let psm = cp |> in_(smv)
                        let po = cp |> out_(npos * di)
                        let pcaps = cp |> in_plain(nocap)
                        let pcap = cp |> out_(nvh * ds * ds)
                        var sc = cp |> cls_set(fixed_array(pconv, pst, psm, po, pcaps, pcap), @@set_dn_scan_cls)
                        var pcs = DnScanArgs(npos = uint(npos / 2), cd = uint(cd), kd = uint(kd), nvh = uint(nvh), nkh = uint(nkh), ds = uint(ds),
                            beta_off = uint(beta_off), g_off = uint(g_off), a_off = uint(a_off), dt_off = uint(dt_off), o_off = 0u,
                            di = uint(di), row0 = 0u, cap_n = 0u, cap_rec = 0u, cap_state_off = 0u)
                        cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                            enc_dn_scan_cls(raw, h, sc, pcs, dn_scan_wgs(int64(nvh), int64(ds)))
                        }
                        delete st_half
                        st_half <- cp |> plane_run(pst)
                    }
                    t |> success(moved_off(st_half, sth, 0, BAR_EXACT), "dn_scan half run: the in-place state moved off its input at element 0 ({st_half[0]} from {sth[0]})")
                    var inscope ref <- dn_delta_ref(convh, sth, smv, npos / 2, nkh, nvh, ds, beta_off, g_off, a_off, dt_off)
                    delete cap_ref
                    cap_ref <- [for (i in range(nvh * ds * ds)); ref[(npos / 2) * di + i]]
                }
            }
            check_exact(t, "dn_scan at row base {lead} against row 0 (the o rows, then the state)", scans[1], scans[0])
            check_exact(t, "dn_scan capture after {npos / 2} rows against the scan over those rows alone (the state)", cap_got, st_half)
            //! the chunked WY form equals the sequential rule in exact arithmetic: the drift is reassociation, which the peak-floored bar absorbs
            let cap_floor = 1e-2 * logits_maxabs(cap_ref)
            check_rows(t, "dn_scan capture after {npos / 2} rows against the sequential CPU oracle (the state)", cap_got, cap_ref,
                Bar(rel = 1e-2, abs_floor = cap_floor, poison_of_max = true, poison_abs = 0.5), ds)
            var inscope st_whole <- [for (i in range(nvh * ds * ds)); scans[0][npos * di + i]]
            t |> success(all_finite(cap_got) && all_finite(st_whole), "dn_scan capture control: every value it reads is finite")
            t |> success(mismatch_exact(cap_got, st_whole) > 0, "dn_scan capture control: the captured state is not the whole run's")
            if (dn_chunk_armed()) {   //! the chunked scan over the same rows at row base 0: its capture row cuts the first chunk at {npos / 2}
                var inscope smv : array<float>
                smv |> resize(dt_off + nvh)
                for (i in range(npos * nvh)) {
                    smv[beta_off + i] = bg[lead * nvh + i]
                    smv[g_off + i] = bg[i]
                }
                for (i in range(nvh)) {
                    smv[a_off + i] = -0.4 - float(i) * 0.1
                    smv[dt_off + i] = 0.05 * float(i)
                }
                var inscope convh : array<float>
                convh |> resize(npos * cd)
                for (i in range(npos * cd)) {   //! the per-token run's rows at base 0
                    convh[i] = (float((i * 19) % 79) * 0.025 - 0.9) * 0.15
                }
                var inscope o_seq <- [for (i in range(npos * di)); scans[0][i]]
                let o_floor = 1e-2 * logits_maxabs(o_seq)
                for (withcap in fixed_array(true, false)) {   //! with the capture cutting the first chunk at {npos / 2}, and over whole chunks
                    var inscope sth <- row_fill(nvh * ds * ds, 13, 0, 0.02, 0.5, 53)
                    var inscope capw <- [uint(npos / 2), 0u]
                    var inscope o_chunk, st_chunk, cap_chunk : array<float>
                    with_cell_planes() $(var cp : CellPlanes) {
                        let pconv = cp |> in_(convh)
                        let pst = cp |> io_(sth)
                        let psm = cp |> in_(smv)
                        let po = cp |> out_(npos * di)
                        let pcaps = cp |> in_plain(capw)
                        let pcap = cp |> out_(nvh * ds * ds)
                        var sc = cp |> cls_set(fixed_array(pconv, pst, psm, po, pcaps, pcap), @@set_dn_scan_chunk_cls)
                        var pcs = DnScanArgs(npos = uint(npos), cd = uint(cd), kd = uint(kd), nvh = uint(nvh), nkh = uint(nkh), ds = uint(ds),
                            beta_off = uint(beta_off), g_off = uint(g_off), a_off = uint(a_off), dt_off = uint(dt_off), o_off = 0u,
                            di = uint(di), row0 = 0u, cap_n = withcap ? 1u : 0u, cap_rec = 0u, cap_state_off = 0u)
                        cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                            enc_dn_scan_chunk_cls(raw, h, sc, pcs, dn_scan_chunk_wgs(int64(nvh), int64(ds), DN_CHUNK_VS))
                        }
                        delete o_chunk
                        o_chunk <- cp |> plane_run(po)
                        delete st_chunk
                        st_chunk <- cp |> plane_run(pst)
                        delete cap_chunk
                        cap_chunk <- cp |> plane_run(pcap)
                    }
                    let tag = withcap ? "under the capture" : "over whole chunks"
                    {   //! the same run against the sequential CPU oracle at its own shape, and the state moved off its input
                        var inscope st_in <- row_fill(nvh * ds * ds, 13, 0, 0.02, 0.5, 53)
                        var inscope seq_ref <- dn_delta_ref(convh, st_in, smv, npos, nkh, nvh, ds, beta_off, g_off, a_off, dt_off)
                        var inscope got_c := o_chunk
                        got_c |> push_from(st_chunk)
                        check_rows(t, "dn_scan_chunk {tag} against the sequential CPU oracle (the o rows, then the state)", got_c, seq_ref,
                            Bar(rel = 1e-2, abs_floor = o_floor, poison_of_max = true, poison_abs = 0.5), ds)
                        var inscope st_ref_c <- copy_span(seq_ref, npos * di, nvh * ds * ds)
                        let at = maxdiff_at(st_ref_c, st_in)
                        t |> success(moved_off(st_chunk, st_in, at, Bar(rel = 1e-2, abs_floor = cap_floor)), "dn_scan_chunk {tag}: the state, written in place, moved off its input at element {at}")
                    }
                    check_rows(t, "dn_scan_chunk's o rows {tag} against the per-token scan's", o_chunk, o_seq, Bar(rel = 1e-2, abs_floor = o_floor, poison_of_max = true, poison_abs = 0.5), ds)
                    check_rows(t, "dn_scan_chunk's state after {npos} rows {tag} against the per-token scan's", st_chunk, st_whole, Bar(rel = 1e-2, abs_floor = cap_floor, poison_of_max = true, poison_abs = 0.5), ds)
                    if (withcap) {
                        check_rows(t, "dn_scan_chunk's capture after {npos / 2} rows (a chunk cut at the capture) against the sequential CPU oracle", cap_chunk, cap_ref, Bar(rel = 1e-2, abs_floor = cap_floor, poison_of_max = true, poison_abs = 0.5), ds)
                        t |> success(mismatch_exact(cap_chunk, st_chunk) > 0, "dn_scan_chunk capture control: the captured state is not the whole run's")
                    }
                }
            } else {
                t |> skip("dn_scan_chunk at a capture row: no KHR cooperative matrices at subgroup 32 on this device")
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The deltanet conv, fused step and two-phase scan match their CPU oracles within 2e-3 at heads 64 and 128, the chunked scan holds its bar over 70 rows, and the sigmoid out-gate stamps miss the silu oracle")]
def test_vkd_dn_family(t0 : T?) {
    t0 |> run("deltanet class kernels == the CPU oracle (conv, fused step, 2-phase scan)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!dn_cells_gate(t)) return
            verify(ensure_dn_conv_cls() && ensure_dn_step_cls() && ensure_dn_scan_cls() && ensure_dn_scan_p3_cls(),
                "the dn class rails must engage on a device over the shared cap")
            for (ds in fixed_array(64, 128)) {   //! ds 64 keeps a state column in one row part of the fused step; 128, the served hybrids' head size, splits it in two and takes the scan's eight-lane clusters
            let nkh = 2
            let nvh = 4
            let kd = nkh * ds
            let cd = 2 * kd + nvh * ds
            let dconv = 4
            let taps = dconv - 1
            let eps = 0.00001
            let qscale = 1.25
            // --- dn_conv: depthwise conv + SiLU + q/k L2-norm, channel-major over position blocks ---
            {
                let npos = 37   //! a second position block primed from window rows
                let hist_mode = 1
                let taps_off = 16
                let hist_off = taps_off + cd * dconv
                let sm_n = hist_off + cd * taps
                var inscope srch <- row_fill(npos * cd, 19, 0, 0.03, 1.1, 79)
                var inscope smh <- row_fill(sm_n, 11, 0, 0.02, 0.35, 37)
                smh[0] = eps
                smh[1] = qscale
                var inscope o_cls : array<float>
                with_cell_planes() $(var cp : CellPlanes) {
                    let psrc = cp |> in_(srch)
                    let psm = cp |> in_(smh)
                    let po = cp |> out_(npos * cd)
                    var sc = cp |> cls_set(fixed_array(psrc, po, psm), @@set_dn_conv_cls)
                    var pc = GkDnConvArgs(npos = uint(npos), cd = uint(cd), kd = uint(kd), ds = uint(ds),
                        dconv = uint(dconv), hist_mode = uint(hist_mode), taps_off = uint(taps_off),
                        hist_off = uint(hist_off), eps = eps, qscale = qscale)
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        enc_dn_conv_cls(raw, h, sc, pc, dn_conv_wgs(int64(cd), int64(npos)))
                    }
                    delete o_cls
                    o_cls <- cp |> plane_run(po)
                }
                // oracle: depthwise conv (history rows below position 0) + SiLU, then per-ds-block
                // L2 norm over the q/k regions with qscale on the q blocks
                var inscope o_ref <- dn_conv_ref(srch, smh, hist_off, smh, taps_off, npos, cd, dconv, kd, ds, eps, qscale)
                check_rows(t, "dn_conv at ds {ds} against the CPU oracle", o_cls, o_ref, BAR_APPROX_CTRL, cd)
                delete srch
                delete smh
                delete o_ref
                delete o_cls
            }
            // --- dn_step_fused: the whole per-v-head decode chain, state + ring in place ---
            {
                let par = 1
                let beta_off = 16
                let g_off = beta_off + nvh
                let a_off = g_off + nvh
                let dt_off = a_off + nvh
                let taps_off = dt_off + nvh
                let wnorm_off = taps_off + cd * dconv
                let hist_off = wnorm_off + ds
                let sm_n = hist_off + 2 * cd * taps
                let nblk = nvh * ds / 32
                var inscope projh <- row_fill(cd + nvh * ds, 23, 0, 0.03, 1.0, 71)
                var inscope sth <- row_fill(nvh * ds * ds, 13, 0, 0.02, 0.5, 53)
                var inscope smh <- row_fill(sm_n, 17, 0, 0.02, 0.4, 43)
                smh[0] = eps
                smh[1] = qscale
                smh[2] = float(par)
                for (i in range(nvh)) {
                    smh[a_off + i] = -0.4 - float(i) * 0.1   // a stays negative (decay)
                }
                var inscope pars <- [par]
                var inscope slots <- [0]
                let offs = fixed_array(beta_off, g_off, a_off, dt_off, taps_off, wnorm_off, hist_off, 0)
                var got <- dn_step_rows_run(projh, sth, smh, pars, slots, 1, nblk, ds, nvh, nkh, cd, dconv, offs, eps, qscale, false)
                var inscope ref <- dn_step_ref(projh, sth, smh, par, nvh, nkh, cd, ds, dconv, beta_off, g_off, a_off, dt_off, taps_off, wnorm_off, hist_off, eps, qscale)
                var inscope q_ref : array<uint>
                var inscope s_ref : array<float>
                requant_oracle(ref.out, 0, nvh * ds, false, q_ref, s_ref)
                let bad = (mismatch_approx(got.state, ref.state) + mismatch_approx(got.smalls, ref.smalls)
                    + mismatch_approx(got.oscales, s_ref) + mismatch_qbytes(got.oquants, q_ref, 1))
                t |> success(bad == 0, "dn_step_fused matches the CPU oracle at ds {ds} ({bad} elements off)")
                //! the f32 arm (oform 1): the same step leaves the o row as floats - the pre-quant oracle row - and advances state and ring alike
                var gotf <- dn_step_rows_run(projh, sth, smh, pars, slots, 1, nblk, ds, nvh, nkh, cd, dconv, offs, eps, qscale, true)
                let badf = mismatch_approx(gotf.of32, ref.out) + mismatch_approx(gotf.state, ref.state) + mismatch_approx(gotf.smalls, ref.smalls)
                t |> success(badf == 0, "dn_step_fused's f32 o row (oform 1) at ds {ds} matches the pre-quant oracle with state and ring advanced alike ({badf} elements off)")
                delete gotf
                //! the sigmoid out-gate stamp (`dn_step_sig_cls`, qwen4exp): the same step, the o row gated by sigmoid(z); the silu oracle is its control
                var gots <- dn_step_rows_run(projh, sth, smh, pars, slots, 1, nblk, ds, nvh, nkh, cd, dconv, offs, eps, qscale, true, false, true)
                let bads = mismatch_approx(gots.of32, ref.out_sig) + mismatch_approx(gots.state, ref.state) + mismatch_approx(gots.smalls, ref.smalls)
                let wids = span_maxdiff(gots.of32, ref.out_sig, 0, 0, length(ref.out_sig))
                t |> success(bads == 0, "dn_step_sig's f32 o row at ds {ds} matches the sigmoid-gated oracle with state and ring advanced alike ({bads} elements off, the o row's widest {wids.diff} at {wids.at})")
                t |> success(mismatch_approx(gots.of32, ref.out) > 0, "dn_step_sig at ds {ds} lands off the silu oracle (the two stamps differ)")
                delete gots
                delete projh
                delete sth
                delete smh
                delete q_ref
                delete s_ref
                delete got
                delete pars
                delete slots
            }
            // --- dn_scan + the out-norm over 70 rows: the state advanced through every token ---
            {
                let npos = 70
                let CS = 64
                let nch = (npos + CS - 1) / CS
                let di = nvh * ds
                let slab_stride = 7 * CS * ds + 2 * CS * CS + 4 * CS
                let st_off = nvh * nch * slab_stride
                let o_off = st_off + nvh * (ds * ds + CS * ds)
                let beta_off = 16
                let g_off = beta_off + npos * nvh
                let a_off = g_off + npos * nvh
                let dt_off = a_off + nvh
                let wnorm_off = dt_off + nvh
                let sm_n = wnorm_off + ds
                var inscope convh : array<float>
                convh |> resize(npos * cd)
                for (i in range(npos * cd)) {   //! unit-scale q/k rows, the conv stage's L2-normed shape: on unnormed rows the delta rule's recurrence overflows float range within the window at ds 128
                    convh[i] = (float((i * 19) % 79) * 0.025 - 0.9) * 0.15
                }
                var inscope zh <- row_fill(npos * di, 29, 0, 0.05, 1.5, 61)
                var inscope sth <- row_fill(nvh * ds * ds, 13, 0, 0.02, 0.5, 53)
                var inscope smh <- row_fill(sm_n, 17, 0, 0.03, 0.6, 43)
                smh[0] = eps
                for (i in range(nvh)) {
                    smh[a_off + i] = -0.4 - float(i) * 0.1
                }
                for (i in range(ds)) {
                    smh[wnorm_off + i] = 0.8 + float(i % 9) * 0.04
                }
                let cmp_n = npos * di + nvh * ds * ds
                var pcs = DnScanArgs(npos = uint(npos), cd = uint(cd), kd = uint(kd),
                    nvh = uint(nvh), nkh = uint(nkh), ds = uint(ds),
                    beta_off = uint(beta_off), g_off = uint(g_off), a_off = uint(a_off),
                    dt_off = uint(dt_off), o_off = uint(o_off), di = uint(di))
                var pc3 = GkDnGateArgs(nvh = uint(nvh), di = uint(di), ds = uint(ds),
                    o_off = uint(o_off), wnorm_off = uint(wnorm_off), eps = eps)
                //! the scan from the uploaded state, then the out-norm gated by silu(z) and, the second time, by the sigmoid out-gate
                //! stamp (`dn_scan_p3_sig_cls`, qwen4exp); where the device has the KHR tiles, the chunked scan (`dn_scan_chunk_cls`:
                //! 70 rows = four whole chunks and a six-row tail) under the silu one
                let chunk_on = dn_chunk_armed()
                var inscope outs : array<array<float>>
                outs |> reserve(3)
                with_cell_planes() $(var cp : CellPlanes) {
                    let pconv = cp |> in_(convh)
                    let pz = cp |> in_(zh)
                    let pst = cp |> io_(sth)
                    let psm = cp |> in_(smh)
                    let pslab = cp |> out_(npos * di, o_off)   //! the o rows past the scan's workspace under the sentinel: a row the scan or the out-norm skips reds
                    var inscope nocap <- [0u, 0u]
                    let pcaps = cp |> in_plain(nocap)
                    let pcap = cp |> out_(16)
                    let scan_planes = fixed_array(pconv, pst, psm, pslab, pcaps, pcap)
                    var sc1 = cp |> cls_set(scan_planes, @@set_dn_scan_cls)
                    var scc = chunk_on ? cp |> cls_set(scan_planes, @@set_dn_scan_chunk_cls) : sc1
                    for (form in range(chunk_on ? 3 : 2)) {
                        let sig = form == 1
                        let chunk = form == 2
                        if (form > 0) {
                            cp |> plane_upload(pst, sth)
                            cp |> plane_refill(pslab)
                        }
                        if (sig) {
                            verify(ensure_dn_scan_p3_sig_cls(), "the sigmoid out-norm stamp must compile on a device that compiled the silu one")
                        }
                        let p3 = fixed_array(pz, pslab, psm)
                        var sc3 = sig ? cp |> cls_set(p3, @@set_dn_scan_p3_sig_cls) : cp |> cls_set(p3, @@set_dn_scan_p3_cls)
                        cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                            if (chunk) {
                                enc_dn_scan_chunk_cls(raw, h, scc, pcs, dn_scan_chunk_wgs(int64(nvh), int64(ds), DN_CHUNK_VS))
                            } else {
                                enc_dn_scan_cls(raw, h, sc1, pcs, dn_scan_wgs(int64(nvh), int64(ds)))
                            }
                            if (sig) {
                                enc_dn_scan_p3_sig_cls(raw, h, sc3, pc3, int64(npos))
                            } else {
                                enc_dn_scan_p3_cls(raw, h, sc3, pc3, int64(npos))
                            }
                        }
                        var inscope o <- cp |> plane_run(pslab)
                        var inscope st_got <- cp |> plane_run(pst)
                        o |> push_from(st_got)
                        delete st_got
                        outs |> emplace(o)
                    }
                }
                var inscope o_cls <- outs[0]
                var inscope o_cls_sig <- outs[1]
                // the chunked WY form equals the sequential rule in exact arithmetic: the drift is reassociation, which the peak-floored bars absorb
                var inscope o_raw <- dn_delta_ref(convh, sth, smh, npos, nkh, nvh, ds, beta_off, g_off, a_off, dt_off)
                var inscope o_ref <- dn_gate_ref(o_raw, zh, smh, npos, nvh, ds, wnorm_off, eps, false)
                var inscope o_ref_sig <- dn_gate_ref(o_raw, zh, smh, npos, nvh, ds, wnorm_off, eps, true)   //! the sigmoid out-gate's rows (the `dn_scan_p3_sig_cls` stamp's), the state part alike
                let floor = 1e-2 * logits_maxabs(o_ref)
                let bad = mismatch_rel("", o_cls, o_ref, 1e-2, floor)
                t |> success(bad == 0, "dn_scan + out-norm matches the CPU oracle at ds {ds} ({bad} of {cmp_n} off)")
                var inscope poison := o_cls   //! the bar's control: one normed o value pushed past both bars must red
                poison[0] += 1.0 + 2.0 * logits_maxabs(o_ref)
                t |> success(mismatch_rel("", poison, o_ref, 1e-2, floor) > 0, "dn_scan + out-norm at ds {ds}: the bar reds a poisoned value")
                delete poison
                //! the sigmoid out-gate stamp's rows gated by sigmoid(z); the silu oracle is its control
                let bads = mismatch_rel("", o_cls_sig, o_ref_sig, 1e-2, floor)
                let wids = span_maxdiff(o_cls_sig, o_ref_sig, 0, 0, cmp_n)
                t |> success(bads == 0, "dn_scan + the sigmoid out-norm stamp matches the CPU oracle at ds {ds} ({bads} of {cmp_n} off, widest {wids.diff} at {wids.at})")
                t |> success(mismatch_rel("", o_cls_sig, o_ref, 1e-2, floor) > 0, "dn_scan_p3_sig at ds {ds} lands off the silu oracle (the two stamps differ)")
                if (chunk_on) {   //! the chunked scan's rows and state against the same oracle, and against the per-token scan's
                    var inscope o_chunk <- outs[2]
                    let badc = mismatch_rel("", o_chunk, o_ref, 1e-2, floor)
                    let widc = span_maxdiff(o_chunk, o_ref, 0, 0, cmp_n)
                    t |> success(badc == 0, "dn_scan_chunk + out-norm matches the CPU oracle at ds {ds} ({badc} of {cmp_n} off, widest {widc.diff} at row {widc.at / ds} col {widc.at % ds})")
                    let bads2 = mismatch_rel("", o_chunk, o_cls, 1e-2, floor)
                    let wid2 = span_maxdiff(o_chunk, o_cls, 0, 0, cmp_n)
                    t |> success(bads2 == 0, "dn_scan_chunk at ds {ds} lands within the bar of the per-token scan ({bads2} of {cmp_n} off, widest {wid2.diff} at row {wid2.at / ds} col {wid2.at % ds})")
                    var inscope poison_c := o_chunk
                    poison_c[cmp_n - 1] += 1.0 + 2.0 * logits_maxabs(o_ref)
                    t |> success(mismatch_rel("", poison_c, o_ref, 1e-2, floor) > 0, "dn_scan_chunk at ds {ds}: the bar reds a poisoned state value")
                } else {
                    t |> skip("dn_scan_chunk at ds {ds}: no KHR cooperative matrices at subgroup 32 on this device")
                }
                delete o_cls_sig
                delete o_ref_sig
                delete convh
                delete zh
                delete sth
                delete smh
                delete o_ref
                delete o_cls
                delete outs
            }
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

struct DnRowsOut {
    state : array<float>
    smalls : array<float>
    oscales : array<float>
    oquants : array<uint>
    of32 : array<float>
}

def private dn_step_enc(raw; var h; var sc; var pc; wgs : int64; zsig : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (zsig) {
            enc_dn_step_sig_cls(raw, h, sc, pc, wgs)
        } else {
            enc_dn_step_cls(raw, h, sc, pc, wgs)
        }
    }
}

//! `dn_step_cls` over `nrows` rows on buffers of its own - one dispatch, or under `seq` a dispatch a row in order (the rows' first
//! row in the push, the same-slab verify's form) - two calls share no device plane; `zsig` takes the sigmoid out-gate stamp
def private dn_step_rows_run(proj, st, sm : array<float>; pars, slots : array<int>; nrows, nblk, ds, nvh, nkh, cd, dconv : int;
                             offs : int[8]; eps, qscale : float; out_f32 : bool; seq : bool = false; zsig : bool = false) : DnRowsOut {
    var r : DnRowsOut
    static_if (typeinfo builtin_module_exists(vulkan)) {   //! the device half: a fully typed function is inferred in a build without the module too
        let ring = cd * (dconv - 1)
        with_cell_planes() $(var cp : CellPlanes) {
            let pproj = cp |> in_(proj)
            let pst = cp |> io_(st)
            let psm = cp |> io_(sm)
            let psc = cp |> out_(nrows * nblk)
            let pq = cp |> out_(nrows * nblk * 8)
            let ptok = cp |> in_plain([for (i in range(nrows)); TokMeta(parity = uint(pars[i]), dnslot = uint(slots[i]))])
            let pof = cp |> out_(nrows * nvh * ds)
            for (i in range(seq ? 1 : nrows)) {   // the ring image each row writes starts as a sentinel: a skipped ring advance cannot compare equal (sequential rows write the image the row before read, so the first row's alone is filled here - the rest between the dispatches)
                nan_sentinel_upload(cp.dev[psm], int64(ring) * 4l, int64(offs[6] + slots[i] * 2 * ring + (1 - pars[i]) * ring) * 4l)
            }
            if (zsig) {
                verify(ensure_dn_step_sig_cls(), "the sigmoid out-gate stamp must compile on a device that compiled the silu one")
            }
            let idx = fixed_array(pproj, pst, psm, psc, pq, ptok, pof)
            var sc = zsig ? cp |> cls_set(idx, @@set_dn_step_sig_cls) : cp |> cls_set(idx, @@set_dn_step_cls)
            var pc = DnStepArgs(cd = uint(cd), kd = uint(nkh * ds), nkh = uint(nkh), ds = uint(ds), dconv = uint(dconv),
                beta_off = uint(offs[0]), g_off = uint(offs[1]), a_off = uint(offs[2]), dt_off = uint(offs[3]),
                taps_off = uint(offs[4]), wnorm_off = uint(offs[5]), hist_off = uint(offs[6]),
                eps = eps, qscale = qscale, out_f32 = out_f32 ? 1u : 0u, beta_row_stride = uint(offs[7]))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                if (seq) {
                    for (i in range(nrows)) {
                        if (i > 0) {   // the image this row writes held the row before's input: a sentinel now, so a skipped ring advance cannot compare equal
                            cp |> plane_fill_cmd(psm, raw, h, offs[6] + slots[i] * 2 * ring + (1 - pars[i]) * ring, ring)
                        }
                        pc.row0 = uint(i)
                        dn_step_enc(raw, h, sc, pc, int64(nvh), zsig)
                    }
                } else {
                    dn_step_enc(raw, h, sc, pc, int64(nvh * nrows), zsig)
                }
            }
            r.state <- cp |> plane_run(pst)
            r.smalls <- cp |> plane_run(psm)
            r.oscales <- cp |> plane_run(psc)
            r.oquants <- cp |> plane_as(pq, type<uint>, nrows * nblk * 8)
            r.of32 <- cp |> plane_run(pof)
        }
    }
    return <- r
}

//! the dn step cells' fixture: `nrows` rows over `nslots` slots at head size `ds` - the rows' projections, every slot's state,
//! the smalls plane (eps, qscale, the rows' beta and alpha rows, a, dt, the taps, the norm row, a ring pair a slot) and the
//! offsets the push carries
struct private DnFixture {
    nrows : int
    nslots : int
    nkh : int
    nvh : int
    cd : int
    dconv : int
    eps : float
    qscale : float
    bstride : int
    beta_off : int
    g_off : int
    hist_off : int
    ring : int
    sm_n : int
    prow : int
    st_n : int
    nblk : int
    orow : int
    offs : int[8]
    projh : array<float>
    sth : array<float>
    smh : array<float>
}

def private dn_fixture(nrows, nslots, ds : int; out_f32 : bool) : DnFixture {
    var f <- DnFixture(nrows = nrows, nslots = nslots, nkh = 2, nvh = 4, dconv = 4, eps = 0.00001, qscale = 1.25, beta_off = 16)
    let kd = f.nkh * ds
    f.cd = 2 * kd + f.nvh * ds
    let taps = f.dconv - 1
    f.bstride = 2 * f.nvh
    f.g_off = f.beta_off + nrows * f.bstride
    let a_off = f.g_off + nrows * f.nvh
    let dt_off = a_off + f.nvh
    let taps_off = dt_off + f.nvh
    let wnorm_off = taps_off + f.cd * f.dconv
    f.hist_off = wnorm_off + ds
    f.ring = f.cd * taps
    f.sm_n = f.hist_off + nslots * 2 * f.ring
    f.prow = f.cd + f.nvh * ds
    f.st_n = f.nvh * ds * ds
    f.nblk = f.nvh * ds / 32
    f.orow = out_f32 ? f.nvh * ds : f.nblk * 8
    f.offs = fixed_array(f.beta_off, f.g_off, a_off, dt_off, taps_off, wnorm_off, f.hist_off, f.bstride)
    f.projh <- row_fill(nrows * f.prow, 29, 0, 0.03, 1.0, 67)
    f.sth <- row_fill(nslots * f.st_n, 13, 0, 0.02, 0.5, 53)
    f.smh <- row_fill(f.sm_n, 17, 0, 0.02, 0.4, 43)
    f.smh[0] = f.eps
    f.smh[1] = f.qscale
    for (i in range(f.nvh)) {
        f.smh[a_off + i] = -0.4 - float(i) * 0.1
    }
    return <- f
}

//! `dn_step_rows_run` over the fixture's `nrows` rows (`proj` the rows' projections, `st` the slots' states, `sm` the smalls) in `pars` / `slots`
def private dn_fixture_run(f : DnFixture; proj, st, sm : array<float>; pars, slots : array<int>; nrows : int; ds : int; out_f32 : bool; seq : bool = false) : DnRowsOut =>
    <- dn_step_rows_run(proj, st, sm, pars, slots, nrows, f.nblk, ds, f.nvh, f.nkh, f.cd, f.dconv, f.offs, f.eps, f.qscale, out_f32, seq)

//! a row's beta and alpha rows moved to row 0's place in a copy of `sm`: the one-row dispatch reads row 0
def private dn_row_smalls(sm : array<float>; r, beta_off, g_off, bstride, nvh : int) : array<float> {
    var sm1 := sm
    for (i in range(nvh)) {
        sm1[beta_off + i] = sm[beta_off + r * bstride + i]
        sm1[g_off + i] = sm[g_off + r * nvh + i]
    }
    return <- sm1
}

//! row `r`'s o row of `got` against `want`'s row 0: the elements off, the first off (the scales' first too on the q8 form),
//! and the largest f32 difference with its head and column, logged under `tag` and answered as the count off
def private dn_o_row_off(tag : string; got, want : DnRowsOut; r, nvh, ds, nblk : int; out_f32 : bool) : int {
    if (out_f32) {
        let n = nvh * ds
        let off = mismatch_exact(got.of32, want.of32, r * n, 0, n)
        let md = span_maxdiff(got.of32, want.of32, r * n, 0, n)
        to_log(LOG_INFO, "{tag}: row {r}'s o row {off} of {n} f32 elements off, the largest difference {md.diff} at head {md.at / ds} col {md.at % ds}\n")
        return off
    }
    let sc_off = mismatch_exact(got.oscales, want.oscales, r * nblk, 0, nblk)
    let q_off = mismatch_exact(got.oquants, want.oquants, r * nblk * 8, 0, nblk * 8)
    let sc_first = first_mismatch(got.oscales, want.oscales, r * nblk, 0, nblk)
    let q_first = first_mismatch(got.oquants, want.oquants, r * nblk * 8, 0, nblk * 8)
    let md = span_maxdiff(got.oscales, want.oscales, r * nblk, 0, nblk)
    to_log(LOG_INFO, "{tag}: row {r}'s o row {sc_off} of {nblk} scales off (the first at {sc_first}, the largest difference {md.diff} at block {md.at}), {q_off} of {nblk * 8} quant words off (the first at {q_first})\n")
    return sc_off + q_off
}

//! the slot state and ring pair of `got` against `want` at the same offsets: the elements off and the largest difference with its
//! row and column (a state row is `ds` wide, a ring row is a tap of `cd` channels), logged under `tag`
def private dn_state_ring_off(tag : string; got, want : DnRowsOut; st_off, st_n, hist_off, ring, cd, ds : int) : int {
    let st_diffs = mismatch_exact(got.state, want.state, st_off, st_off, st_n)
    let ring_diffs = mismatch_exact(got.smalls, want.smalls, hist_off, hist_off, 2 * ring)
    let sm = span_maxdiff(got.state, want.state, st_off, st_off, st_n)
    let rm = span_maxdiff(got.smalls, want.smalls, hist_off, hist_off, 2 * ring)
    to_log(LOG_INFO, "{tag}: the state {st_diffs} elements off (the largest difference {sm.diff} at row {sm.at / ds} col {sm.at % ds}), the two ring images {ring_diffs} elements off (the largest difference {rm.diff} at tap {rm.at / cd} channel {rm.at % cd})\n")
    return st_diffs + ring_diffs
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-token-command")]
def private dn_step_rows_arm(t : T?; ds : int; out_f32 : bool) {
    let nrows = 2
    var f <- dn_fixture(nrows, nrows, ds, out_f32)
    var pars <- [1, 0]   //! the slots' parities differ: each row reads its own image
    var slots <- [0, 1]
    var got <- dn_fixture_run(f, f.projh, f.sth, f.smh, pars, slots, nrows, ds, out_f32)
    let tag = "dn_step_fused, {nrows} rows in two slots, ds {ds}, o as {out_f32 ? "f32" : "q8"}"
    for (r in range(nrows)) {
        var inscope proj1 <- copy_span(f.projh, r * f.prow, f.prow)
        var inscope sm1 <- dn_row_smalls(f.smh, r, f.beta_off, f.g_off, f.bstride, f.nvh)
        var inscope pars1 <- [pars[r]]
        var inscope slots1 <- [slots[r]]
        var want <- dn_fixture_run(f, proj1, f.sth, sm1, pars1, slots1, 1, ds, out_f32)
        let st_ring_off = dn_state_ring_off("{tag} row {r} in slot {slots[r]}", got, want, r * f.st_n, f.st_n, f.hist_off + r * 2 * f.ring, f.ring, f.cd, ds)
        let o_off = dn_o_row_off(tag, got, want, r, f.nvh, ds, f.nblk, out_f32)
        t |> success(st_ring_off == 0 && o_off == 0,
            "{tag}: row {r} in slot {slots[r]} - state and ring {st_ring_off}, o row {o_off} elements off the one-row dispatch")
        let other = 1 - r   //! the control: row r's reference must miss the other row's o row, so the compare can fail
        let ctrl = out_f32 ? mismatch_exact(got.of32, want.of32, other * f.nvh * ds, 0, f.nvh * ds) : mismatch_exact(got.oquants, want.oquants, other * f.nblk * 8, 0, f.nblk * 8)
        t |> success(ctrl > 0, "control: row {r}'s one-row reference misses row {other}'s o row ({ctrl} elements apart)")
        delete proj1
        delete sm1
        delete pars1
        delete slots1
        delete want
    }
    delete got
    delete f
    delete pars
    delete slots
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-verify-command")]
def private dn_step_sameslot_arm(t : T?; ds : int; out_f32 : bool) {
    let nrows = 3
    var f <- dn_fixture(nrows, 1, ds, out_f32)
    var pars <- [1, 0, 1]   //! the ring parity flips a row: each row reads the image the row before it wrote
    var slots <- [0, 0, 0]
    var got <- dn_fixture_run(f, f.projh, f.sth, f.smh, pars, slots, nrows, ds, out_f32, true)
    let tag = "dn_step_fused, {nrows} rows of one slot a dispatch a row, ds {ds}, o as {out_f32 ? "f32" : "q8"}"
    let ring1 = f.hist_off + f.ring   //! the second row's ring image: sentinel-filled between the dispatches, so its input is what the run wrote
    to_log(LOG_INFO, "{tag}: state[0] {got.state[0]} from {f.sth[0]}, the second row's ring image [0] {got.smalls[ring1]} from {f.smh[ring1]}\n")
    t |> success(got.state[0] != f.sth[0], "{tag}: the slot's state moved off its input at element 0 ({got.state[0]} from {f.sth[0]})")
    t |> success(got.smalls[ring1] != f.smh[ring1], "{tag}: the second row's ring image moved off its input at element 0 ({got.smalls[ring1]} from {f.smh[ring1]})")
    var st_r := f.sth
    var sm_r := f.smh
    for (r in range(nrows)) {
        var inscope proj1 <- copy_span(f.projh, r * f.prow, f.prow)
        var inscope sm1 <- dn_row_smalls(sm_r, r, f.beta_off, f.g_off, f.bstride, f.nvh)
        var inscope pars1 <- [pars[r]]
        var inscope slots1 <- [0]
        var want <- dn_fixture_run(f, proj1, st_r, sm1, pars1, slots1, 1, ds, out_f32)
        let o_off = dn_o_row_off(tag, got, want, r, f.nvh, ds, f.nblk, out_f32)
        t |> success(o_off == 0, "{tag}: row {r}'s o row {o_off} of {f.orow} elements off the one-row dispatch on the state row {r - 1} left")
        if (r == 1) {
            var inscope sm0 <- dn_row_smalls(f.smh, r, f.beta_off, f.g_off, f.bstride, f.nvh)
            var cold <- dn_fixture_run(f, proj1, f.sth, sm0, pars1, slots1, 1, ds, out_f32)
            let ctrl = out_f32 ? mismatch_exact(got.of32, cold.of32, r * f.nvh * ds, 0, f.nvh * ds) : mismatch_exact(got.oquants, cold.oquants, r * f.nblk * 8, 0, f.nblk * 8)
            t |> success(ctrl > 0, "{tag} control: row 1 from the untouched state misses the sequential row 1 ({ctrl} elements apart)")
            delete sm0
            delete cold
        }
        if (r == nrows - 1) {
            let st_ring_off = dn_state_ring_off("{tag} after the last row", got, want, 0, f.st_n, f.hist_off, f.ring, f.cd, ds)
            t |> success(st_ring_off == 0, "{tag}: after the last row the state and the two ring images are the chained one-row dispatches' ({st_ring_off} elements off)")
        }
        st_r := want.state
        sm_r := want.smalls
        delete proj1
        delete sm1
        delete pars1
        delete slots1
        delete want
    }
    delete st_r
    delete sm_r
    delete got
    delete f
    delete pars
    delete slots
}

[test(description = "The fused deltanet step over three rows of one slot, a dispatch a row, equals the one-row dispatch chained on the state each row left, bit for bit on o rows, state and both ring images, at ds 64 and 128")]
def test_vkd_dn_step_rows_sameslot(t0 : T?) {
    t0 |> run("dn_step_fused over three rows of one slot a dispatch a row == the one-row dispatch a row at a time, chained") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!dn_cells_gate(t)) return
            verify(ensure_dn_step_cls(), "the dn step class rail must engage on a device over the shared cap")
            for (ds in fixed_array(64, 128)) {
                dn_step_sameslot_arm(t, ds, false)
                dn_step_sameslot_arm(t, ds, true)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The fused deltanet step over two rows in two region slots equals the one-row dispatch a row at a time bit for bit on each o row, slot state and both ring images, at ds 64 and 128, q8 and f32 o")]
def test_vkd_dn_step_rows(t0 : T?) {
    t0 |> run("dn_step_fused over two rows in two region slots == the one-row dispatch a row at a time") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!dn_cells_gate(t)) return
            verify(ensure_dn_step_cls(), "the dn step class rail must engage on a device over the shared cap")
            for (ds in fixed_array(64, 128)) {
                dn_step_rows_arm(t, ds, false)
                dn_step_rows_arm(t, ds, true)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The prefill f32 beta and alpha GEMM dn_ba matches the CPU dot over the f32 weight rows within 1e-3 at 21 and 40 rows from a row base of 64, only written positions compared")]
def test_vkd_dn_ba(t0 : T?) {
    t0 |> run("dn_ba (the prefill's f32 beta/alpha GEMM) == the CPU dot at a partial tile and past one workgroup") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            verify(ensure_dn_ba_cls(), "the dn_ba class rail must engage on a live device")
            for (npos in [21, 40]) {   // a partial 16-row tile alone; two full tiles + a partial one
                dn_ba_cell(t, "dn_ba npos {npos}", 256, 8, npos, 64, false, false)   // the layer's row base 64 in the f32 plane
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! dn_ba at one geometry against the CPU dot over the f32 weight rows (the layer's `ne` rows from row base `woff`): the
//! beta outputs at 16, the alpha outputs past an 8-word gap, the plane under the sentinel and only the written positions
//! compared; the bar's control pushes the first alpha output (`poison_beta`: the first beta output); `timed` logs the dispatch
//! before its submit and times the submit, so a device hang names its kernel
def private dn_ba_cell(t : T?; tag : string; dim, nvh, npos, woff : int; poison_beta, timed : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let ne = 2 * nvh
        let ostride = nvh
        let ob_b = 16
        let ob_g = ob_b + npos * ostride + 8
        let out_n = ob_g + npos * ostride
        var wh <- hash_fill(woff + ne * dim, 0u, 1000u, 500.0, 1.0)
        var xh <- hash_fill(npos * dim, 77777u, 1000u, 500.0, 1.0)
        var want : array<float>
        want |> resize(out_n)
        for (p in range(npos)) {   // the device reads the file's f32 rows: the oracle dots the same floats
            for (e in range(ne)) {
                var acc = 0.0
                for (k in range(dim)) {
                    acc += wh[woff + e * dim + k] * xh[p * dim + k]
                }
                want[(e < nvh ? ob_b : ob_g) + p * ostride + e % nvh] = acc
            }
        }
        let wgs = dn_ba_wgs(int64(npos), int64(nvh))
        var got : array<float>
        with_cell_planes() $(var cp : CellPlanes) {
            let pw = cp |> in_plain(wh)
            let px = cp |> in_(xh)
            let po = cp |> out_(out_n)
            var sc = cp |> cls_set(fixed_array(pw, px, po), @@set_dn_ba_cls)
            var pc = DnBaArgs(npos = uint(npos), dim = uint(dim), nvh = uint(nvh), woff = uint(woff), xstride = uint(dim),
                obase_b = uint(ob_b), obase_g = uint(ob_g), ostride = uint(ostride))
            if (timed) {
                cp |> cell_record_timed(tag, "{wgs} workgroups over {npos} rows x {ne} outputs x {dim}") $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_dn_ba_cls(raw, h, sc, pc, wgs)
                }
            } else {
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_dn_ba_cls(raw, h, sc, pc, wgs)
                }
            }
            delete got
            got <- cp |> plane_run(po)
        }
        let bad = ba_plane_mismatches(got, want, npos, ne, nvh, ob_b, ob_g, ostride)
        t |> success(bad == 0, "{tag}: {bad} of {npos * ne} outputs off the CPU dot")
        let at = poison_beta ? ob_b : ob_g
        var poison := got   // the bar's control: one output pushed past it must red
        poison[at] += 1.0 + 2.0 * abs(want[at])
        t |> success(ba_plane_mismatches(poison, want, npos, ne, nvh, ob_b, ob_g, ostride) > 0, "{tag}: the bar reds a poisoned output")
        delete poison
        delete wh
        delete xh
        delete want
        delete got
    }
}

// the scan against the sequential CPU delta rule at one geometry: one dispatch, logged before the
// submit and timed after it, so a device hang names its kernel
def private dn_scan_cell(t : T?; tag : string; ds, nkh, nvh, npos : int) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        {
            let kd = nkh * ds
            let di = nvh * ds
            let cd = 2 * kd + di
            let beta_off = 16
            let g_off = beta_off + npos * nvh
            let a_off = g_off + npos * nvh
            let dt_off = a_off + nvh
            let sm_n = dt_off + nvh
            let o_off = 64   // the o rows sit past a header the kernel must leave alone
            var convh : array<float>
            convh |> reserve(npos * cd)   //! the whole-window arm's conv plane passes the unreserved-growth guard
            convh |> resize(npos * cd)
            for (i in range(npos * cd)) {   // unit-scale q/k rows keep the 512-step recurrence bounded
                convh[i] = (float((i * 19) % 79) * 0.025 - 0.9) * 0.15
            }
            var sth <- row_fill(nvh * ds * ds, 13, 0, 0.02, 0.5, 53)
            var smh <- row_fill(sm_n, 17, 0, 0.03, 0.6, 43)
            for (i in range(nvh)) {
                smh[a_off + i] = -0.4 - float(i) * 0.1
            }
            let wgs = dn_scan_wgs(int64(nvh), int64(ds))
            var got : array<float>   //! the o rows, then the state
            var head_kept = 0
            with_cell_planes() $(var cp : CellPlanes) {
                let pconv = cp |> in_(convh)
                let pst = cp |> io_(sth)
                let psm = cp |> in_(smh)
                let po = cp |> out_(npos * di, o_off)
                var inscope nocap <- [0u, 0u]
                let pcaps = cp |> in_plain(nocap)
                let pcap = cp |> out_(16)
                var sc = cp |> cls_set(fixed_array(pconv, pst, psm, po, pcaps, pcap), @@set_dn_scan_cls)
                var pcs = DnScanArgs(npos = uint(npos), cd = uint(cd), kd = uint(kd),
                    nvh = uint(nvh), nkh = uint(nkh), ds = uint(ds),
                    beta_off = uint(beta_off), g_off = uint(g_off), a_off = uint(a_off),
                    dt_off = uint(dt_off), o_off = uint(o_off), di = uint(di))
                cp |> cell_record_timed("dn_scan {tag}", "{wgs} workgroups over {npos} rows") $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_dn_scan_cls(raw, h, sc, pcs, wgs)
                }
                var whole <- cp |> plane_whole(po)
                for (i in range(o_off)) {
                    head_kept += float_bits_to_uint(whole[i]) == NAN_SENTINEL_BITS ? 1 : 0
                }
                delete got
                got <- cp |> plane_run(po)
                var st_got <- cp |> plane_run(pst)
                got |> push_from(st_got)
                delete st_got
                delete whole
            }
            t |> equal(head_kept, o_off, "dn_scan {tag}: the {o_off}-word header ahead of the o rows keeps its sentinel")
            var ref <- dn_delta_ref(convh, sth, smh, npos, nkh, nvh, ds, beta_off, g_off, a_off, dt_off)   // raw o rows: the out-norm is phase 3's
            let floor = 1e-2 * logits_maxabs(ref)
            let bad = mismatch_rel("", got, ref, 1e-2, floor)
            t |> success(bad == 0, "dn_scan {tag}: {bad} of {length(got)} o-row and state values off the sequential oracle")
            var poison := got   // the bar's control: one o value pushed past both bars must red
            poison[0] += 1.0 + 2.0 * logits_maxabs(ref)
            t |> success(mismatch_rel("", poison, ref, 1e-2, floor) > 0, "dn_scan {tag}: the bar reds a poisoned value")
            delete poison
            delete convh
            delete sth
            delete smh
            delete got
            delete ref
        }
    }
}

// the 9B-class geometry the small-model zoo never reaches: 32 value heads over ds 128 (the scan's
// 8-lane column clusters, all three shuffle stages) and a full 64-row beta/alpha tile
[test(description = "The deltanet scan at the 9B geometry (32 heads, ds 128) matches the sequential CPU delta rule within 1e-2 of the peak at 512 rows, one row and the whole DN_WINDOW, the header kept")]
def test_vkd_dn_9b_scan(t0 : T?) {
    t0 |> run("dn_scan at the 9B geometry (32 heads, ds 128, 512 rows) == the sequential CPU delta rule") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!dn_cells_gate(t)) return
            verify(ensure_dn_scan_cls(), "the dn_scan class rail must engage on a live device")
            dn_scan_cell(t, "9B", 128, 16, 32, 512)
            dn_scan_cell(t, "one token", 128, 16, 32, 1)   //! the prefetch's clamp fires on the first iteration
            dn_scan_cell(t, "the whole window", 128, 16, 32, int(DN_WINDOW))   //! the gate arrays' exact bound
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

// a narrow state: at ds 32 a column group spans 128 columns, so three of every four lanes are
// idle - their reads clamp to column 0 and their stores stay off; the last head's idle columns
// would otherwise read past the conv plane
[test(description = "The deltanet scan at a narrow ds 32 state over 64 rows, idle lanes clamped, matches the sequential CPU delta rule within 1e-2 of the peak, the header ahead of the o rows kept")]
def test_vkd_dn_scan_narrow(t0 : T?) {
    t0 |> run("dn_scan at a narrow state (4 heads, ds 32, 64 rows) == the sequential CPU delta rule") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!dn_cells_gate(t)) return
            verify(ensure_dn_scan_cls(), "the dn_scan class rail must engage on a live device")
            dn_scan_cell(t, "narrow", 32, 2, 4, 64)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "dn_ba at the 9B geometry (dim 4096, 32 heads, 512 rows) from the second layer row base matches the CPU dot within 1e-3, a poisoned beta output reddening the bar")]
def test_vkd_dn_9b_ba(t0 : T?) {
    t0 |> run("dn_ba at the 9B geometry (dim 4096, 32 heads, 512 rows) == the CPU dot") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            verify(ensure_dn_ba_cls(), "the dn_ba class rail must engage on a live device")
            dn_ba_cell(t, "dn_ba 9B geometry", 4096, 32, 512, 64 * 4096, true, true)   // the second layer's rows: the base offset is under test too
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the bf16 router-form GEMV (the per-layer-embedding projection's own rows): ne rows at a row base, the ne outputs at an output base,
//! and under an output scale (`yscale`, the projection's 1/sqrt(dim)) the same dots scaled
[test(description = "The bf16 router GEMV matches the CPU dot within 1e-3 at a row and output base, in the two-base form with the gap untouched, with the rms norm folded in, and under an output scale, each unfolded form missing")]
def test_vkd_router_gemv_bf16(t0 : T?) {
    t0 |> run("router_gemv_bf16 (the bf16 router-form rows) == the CPU dot at a row base and an output base") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            verify(ensure_router_gemv_bf16_cls(), "the router_gemv_bf16 class rail must engage on a live device")
            let dim = 4096
            let ne = 32
            let woff = ne * dim   // the second layer's alpha rows
            let obase = 16
            let out_n = obase + ne + 8
            var wh <- hash_fill(woff + ne * dim, 4242u, 1000u, 500.0, 1.0)
            var xh <- hash_fill(dim, 99u, 1000u, 500.0, 1.0)
            var want : array<float>
            want |> resize(out_n)
            var wh16 <- pack_bf16(wh)
            for (e in range(ne)) {
                var acc = 0.0
                for (k in range(dim)) {
                    acc += bf16_value(wh16[woff + e * dim + k]) * xh[k]
                }
                want[obase + e] = acc
            }
            //! the two-base form: the rows from ne1 on land at obase2, the four sentinel words between the halves untouched
            let ne1 = ne / 2
            let obase2 = obase + ne1 + 4
            var want2 : array<float>
            want2 |> resize(out_n)
            for (e in range(ne)) {
                want2[(e < ne1 ? obase : obase2 - ne1) + e] = want[obase + e]
            }
            //! the norm-folded form: every expert row's dot over x under the norm row at nwoff, scaled by the row's weightless rms
            let nwoff = 64
            var wnh <- hash_fill(nwoff + dim, 777u, 1000u, 1000.0, -0.5)
            let eps = 1.0e-6
            var ssn = 0.0
            for (k in range(dim)) {
                ssn += xh[k] * xh[k]
            }
            let invn = 1.0 / sqrt(ssn / float(dim) + eps)
            var want3 : array<float>
            want3 |> resize(out_n)
            for (e in range(ne)) {
                var acc = 0.0
                for (k in range(dim)) {
                    acc += bf16_value(wh16[woff + e * dim + k]) * (xh[k] * wnh[nwoff + k])
                }
                want3[obase + e] = acc * invn
            }
            with_cell_planes() $(var cp : CellPlanes) {
                let pw = cp |> in_plain(wh16)
                let px = cp |> in_(xh)
                let po = cp |> out_(out_n)
                let pn = cp |> in_(wnh)
                var sc = cp |> cls_set(fixed_array(pw, px, po, px), @@set_router_gemv_bf16_cls)
                var pc = GkRouterArgs(ne = uint(ne), dim = uint(dim), woff = uint(woff), obase = uint(obase))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_router_gemv_bf16_cls(raw, h, sc, pc, int64(ne))
                }
                var got <- cp |> plane_run(po)
                let bad = rel_mismatches(got, want, obase, ne)
                t |> success(bad == 0, "router_gemv_bf16: {bad} of {ne} outputs off the CPU dot")
                var poison := got   // the bar's control: one output pushed past it must red
                poison[obase] += 1.0 + 2.0 * abs(want[obase])
                t |> success(rel_mismatches(poison, want, obase, ne) > 0, "router_gemv_bf16: the bar reds a poisoned output")
                delete poison
                cp |> plane_refill(po)
                var pc2 = GkRouterArgs(ne = uint(ne), dim = uint(dim), woff = uint(woff), obase = uint(obase), ne_split = uint(ne1), obase_split = uint(obase2))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_router_gemv_bf16_cls(raw, h, sc, pc2, int64(ne))
                }
                var got2 <- cp |> plane_run(po)
                let bad2 = rel_mismatches(got2, want2, obase, ne1) + rel_mismatches(got2, want2, obase2, ne1)
                var gap = 0
                for (i in range(obase + ne1, obase2)) {
                    if (float_bits_to_uint(got2[i]) != NAN_SENTINEL_BITS) {
                        gap++
                    }
                }
                t |> success(bad2 == 0 && gap == 0, "router_gemv_bf16 two bases: {bad2} of {ne} outputs off the CPU dot, {gap} of 4 gap words written")
                cp |> plane_refill(po)
                var sc3 = cp |> cls_set(fixed_array(pw, px, po, pn), @@set_router_gemv_bf16_cls)
                var pc3 = GkRouterArgs(ne = uint(ne), dim = uint(dim), woff = uint(woff), obase = uint(obase), norm_on = 1u, nwoff = uint(nwoff), eps = eps)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_router_gemv_bf16_cls(raw, h, sc3, pc3, int64(ne))
                }
                var got3 <- cp |> plane_run(po)
                let bad3 = rel_mismatches(got3, want3, obase, ne)
                t |> success(bad3 == 0, "router_gemv_bf16 norm-folded: {bad3} of {ne} outputs off the CPU chain")
                t |> success(rel_mismatches(got3, want, obase, ne) > 0, "router_gemv_bf16 norm-folded: the control - the unnormed dot must miss")
                cp |> plane_refill(po)
                var pc4 = GkRouterArgs(ne = uint(ne), dim = uint(dim), woff = uint(woff), obase = uint(obase), yscale = 0.125)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_router_gemv_bf16_cls(raw, h, sc, pc4, int64(ne))
                }
                var got4 <- cp |> plane_run(po)
                var want4 := want
                for (e in range(ne)) {
                    want4[obase + e] *= 0.125
                }
                var inscope g4 <- [for (i in range(ne)); got4[obase + i]]
                var inscope w4 <- [for (i in range(ne)); want4[obase + i]]
                check(t, "router_gemv_bf16 under the output scale: every output the dot scaled", g4, w4, Bar(rel = 1e-3, abs_floor = 1e-3, poison_scaled = true), FLAT_SHAPE)
                t |> success(rel_mismatches(got4, want, obase, ne) > 0, "router_gemv_bf16 under the output scale: the control - the unscaled dot must miss")
                delete got4
                delete want4
                delete got
                delete got2
                delete got3
            }
            delete wnh
            delete want3
            delete want2
            delete wh
            delete wh16
            delete xh
            delete want
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the decode's f32 beta/alpha GEMV - the f32 stamp over the file's rows in its two-base form, one row and three rows a dispatch
[test(description = "The f32 router GEMV in its two-base form lands the beta and alpha rows within 1e-3 of the CPU dot at one and three columns, the words between the two bases untouched")]
def test_vkd_router_gemv_f32_ba(t0 : T?) {
    t0 |> run("router_gemv (the decode's f32 beta/alpha rows) == the CPU dot over the f32 rows: the beta rows at one base, the alpha rows at the other, one and three columns") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            verify(ensure_router_gemv_cls(), "the router_gemv class rail must engage on a live device")
            let dim = 2048
            let nvh = 32
            let ne = 2 * nvh
            let woff = ne * dim   // the second recurrent layer's [beta ; alpha] rows
            let ob_b = 16
            let ob_g = ob_b + 3 * nvh + 4
            let out_n = ob_g + 3 * nvh + 8
            var wh <- hash_fill(woff + ne * dim, 4343u, 1000u, 500.0, 1.0)
            var xh <- hash_fill(3 * dim, 101u, 1000u, 500.0, 1.0)
            for (ncols in [1, 3]) {
                var want : array<float>
                want |> resize(out_n)
                for (c in range(ncols)) {
                    for (e in range(ne)) {
                        var acc = 0.0
                        for (k in range(dim)) {
                            acc += wh[woff + e * dim + k] * xh[c * dim + k]
                        }
                        want[e < nvh ? ob_b + c * nvh + e : ob_g + c * nvh + (e - nvh)] = acc
                    }
                }
                with_cell_planes() $(var cp : CellPlanes) {
                    let pw = cp |> in_plain(wh)
                    let px = cp |> in_(xh)
                    let po = cp |> out_(out_n)
                    var sc = cp |> cls_set(fixed_array(pw, px, po, px), @@set_router_gemv_cls)
                    var pc = GkRouterArgs(ne = uint(ne), dim = uint(dim), woff = uint(woff), obase = uint(ob_b),
                        ne_split = uint(nvh), obase_split = uint(ob_g), ncols = uint(ncols))
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        enc_router_gemv_cls(raw, h, sc, pc, int64(ne))
                    }
                    var got <- cp |> plane_run(po)
                    let bad = rel_mismatches(got, want, ob_b, ncols * nvh) + rel_mismatches(got, want, ob_g, ncols * nvh)
                    t |> success(bad == 0, "router_gemv f32 ba, {ncols} column(s): {bad} of {ncols * ne} outputs off the CPU dot")
                    var gap = 0
                    for (i in range(ob_b + ncols * nvh, ob_g)) {
                        if (float_bits_to_uint(got[i]) != NAN_SENTINEL_BITS) {
                            gap++
                        }
                    }
                    t |> equal(gap, 0, "router_gemv f32 ba, {ncols} column(s): the words between the beta and alpha bases untouched")
                    var poison := got   // the bar's control: one alpha output pushed past it must red
                    poison[ob_g] += 1.0 + 2.0 * abs(want[ob_g])
                    t |> success(rel_mismatches(poison, want, ob_g, ncols * nvh) > 0, "router_gemv f32 ba: the bar reds a poisoned output")
                    delete poison
                    delete got
                }
                delete want
            }
            delete wh
            delete xh
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

// ===== the f16-KV-mirror instance family (the KT = float16 stamps of the codec templates) =====

// f16 readback rows -> f32 for the compares
def private unpack_f16(src : array<float16>) : array<float> {
    var out : array<float>
    out |> resize(length(src))
    for (s, o in src, out) {
        o = float(s)
    }
    return <- out
}

[test(description = "The f16-mirror writer stamps (rope_kv, batched rope_kv_b, qkn_rope) land K and V on the half grid within 2e-3 of the CPU oracle, with and without the q/k/v bias past a pad")]
def test_vkd_kv16_writers(t0 : T?) {
    t0 |> run("f16-mirror writer instances == the CPU oracle (rope_kv / rope_kv_b / qkn_rope)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(ensure_rope_kv_f16_cls() && ensure_rope_kv_b_f16_cls() && ensure_qkn_rope_f16_cls())) {
                t |> skip("no Vulkan device")
                return
            }
            // --- rope_kv_f16: k/v rows land f16, the clamp a no-op at these magnitudes ---
            for (biased in fixed_array(false, true)) {
                rope_kv_arm(t, true, biased)
            }
            for (biased in fixed_array(false, true)) {
                rope_kv_b_arm(t, true, biased)
            }
            for (biased in fixed_array(false, true)) {
                qkn_rope_arm(t, true, biased)
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The q8 token-table gather equals the CPU dequant then embed scale bit for bit, at the approx bar on a device that rounds a shader at a time (the folded-scale order reading apart) and the f32 gather the scaled table rows, an EMB_ID_HOST row copying the staged host row")]
def test_vkd_emb_gather_q8_f32(t0 : T?) {
    t0 |> run("the q8 and f32 token-table gathers == the CPU dequant and rows, an EMB_ID_HOST row the host's staged row") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_emb_gather_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let dim = 64
            let nbb = dim / 32
            let vocab = 16
            let npos = 8
            let scale = sqrt(1536.0)   //! gemma-4-E2B's embed scale: off the lattice, so the dequant's two roundings and the folded scale's part
            let wblk0 = 3              // the plane sits 3 blocks into its slab - the serving shape, never block 0
            let totblk = wblk0 + vocab * nbb
            var wqh <- hashed_words(totblk * 8, 1u, 5u)
            var wsh16 : array<float16>
            var idsh : array<uint>
            wsh16 |> resize(totblk)
            idsh |> resize(npos)
            for (i in range(totblk)) {
                wsh16[i] = float16(0.0625 + float(i % 7) * 0.03125 + float(i % 5) * 0.0013)
            }
            for (i in range(npos)) {
                idsh[i] = uint((i * 5 + 3) % 6)   // a 6-cycle over 8 rows: tokens 3 and 2 gather twice
            }
            idsh[npos - 2] = EMB_ID_HOST   //! one row the host stages: the gather copies it in place of a table row
            var xhh <- row_fill(npos * dim, 11, 2, 0.0625, -3.0)
            var y_cls : array<float>
            with_cell_planes() $(var cp : CellPlanes) {
                let pwq = cp |> in_plain(wqh)
                let pws = cp |> in_plain(wsh16)
                let pid = cp |> in_plain(idsh)
                let pxh = cp |> in_(xhh)
                let px = cp |> out_(npos * dim)
                var scq = cp |> cls_set(fixed_array(pwq, pws, pid, px, pxh), @@set_emb_gather_cls)
                var pc = EmbArgs(npos = uint(npos), dim = uint(dim), wblk0 = uint(wblk0), embed_scale = scale)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_emb_gather_cls(raw, h, scq, pc, int64((npos * dim / 4 + 255) / 256))
                }
                delete y_cls
                y_cls <- cp |> plane_run(px)
            }
            var y_ref : array<float>
            y_ref |> resize(npos * dim)
            for (r in range(npos)) {
                for (col in range(dim)) {
                    if (idsh[r] == EMB_ID_HOST) {
                        y_ref[r * dim + col] = xhh[r * dim + col]
                        continue
                    }
                    let ib = wblk0 + int(idsh[r]) * nbb + col / 32
                    let by = col % 32
                    let w = wqh[ib * 8 + by / 4]
                    let q = int8(w >> uint(8 * (by % 4)))
                    y_ref[r * dim + col] = (float(int(q)) * float(wsh16[ib])) * scale   //! the host embed's order: the row's dequant, then the embed scale (`embed_row`, `scale_inplace`)
                }
            }
            //! bit for bit where the device rounds as the CPU does; within the approx bar where its compiler re-associates the dequant and the scale
            let alike = vk_rounds_alike()
            let bad = alike ? mismatch_exact(y_cls, y_ref) : mismatch_approx(y_cls, y_ref)
            t |> success(bad == 0, "q8 token-table gather matches the CPU dequant and the host row ({bad} of {npos * dim} off{alike ? "" : ", at the approx bar"})")
            var folded = 0   //! the order control: the scale folded into the block scale first rounds apart on this fixture
            var dev_folded = 0
            for (r in range(npos)) {
                for (col in range(dim)) {
                    continue if (idsh[r] == EMB_ID_HOST)
                    let ib = wblk0 + int(idsh[r]) * nbb + col / 32
                    let by = col % 32
                    let q = int8(wqh[ib * 8 + by / 4] >> uint(8 * (by % 4)))
                    let fv = float(int(q)) * (float(wsh16[ib]) * scale)
                    folded += fv != y_ref[r * dim + col] ? 1 : 0
                    dev_folded += fv != y_cls[r * dim + col] ? 1 : 0
                }
            }
            to_log(LOG_INFO, "q8 gather: the device off the folded order at {dev_folded} elements, the host order at {bad}\n")
            t |> success(folded > 0, "the q8 gather's order control: the scale folded into the block scale lands {folded} elements off the host's order")
            var y_poison := y_cls   // the compare's control
            y_poison[(npos - 2) * dim] += 0.5
            t |> success((alike ? mismatch_exact(y_poison, y_ref) : mismatch_approx(y_poison, y_ref)) > 0, "the compare reds a host row moved by a half")
            delete y_poison
            if (ensure_emb_gather_f32_cls()) {   //! the f32 stamp over an F32/F16/BF16 table's exact rows: a distinct pattern, so a crossed binding cannot pass
                var wfh : array<float>
                wfh |> resize(vocab * dim)
                for (i in range(vocab * dim)) {
                    wfh[i] = float(i % 97) * 0.125 - 6.0
                }
                var yf_cls : array<float>
                with_cell_planes() $(var cp : CellPlanes) {
                    let pwf = cp |> in_(wfh)
                    let pid = cp |> in_plain(idsh)
                    let pxh = cp |> in_(xhh)
                    let px = cp |> out_(npos * dim)
                    var scf = cp |> cls_set(fixed_array(pwf, pid, px, pxh), @@set_emb_gather_f32_cls)
                    var pc = EmbArgs(npos = uint(npos), dim = uint(dim), wblk0 = 0u, embed_scale = scale)
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        enc_emb_gather_f32_cls(raw, h, scf, pc, int64((npos * dim / 4 + 255) / 256))
                    }
                    delete yf_cls
                    yf_cls <- cp |> plane_run(px)
                }
                var yf_ref : array<float>
                yf_ref |> resize(npos * dim)
                for (r in range(npos)) {
                    for (col in range(dim)) {
                        yf_ref[r * dim + col] = idsh[r] == EMB_ID_HOST ? xhh[r * dim + col] : wfh[int(idsh[r]) * dim + col] * scale
                    }
                }
                let badf = mismatch_exact(yf_cls, yf_ref)
                t |> success(badf == 0, "f32 token-table gather matches the CPU rows and the host row ({badf} of {npos * dim} off)")
                var yf_poison := yf_cls
                yf_poison[0] += 0.5
                t |> success(mismatch_exact(yf_poison, yf_ref) > 0, "the f32 compare reds a row moved by a half")
                delete yf_poison
                delete wfh
                delete yf_cls
                delete yf_ref
            } else {
                t |> failure("the f32 gather class failed to build on a device that built the q8 one")
            }
            delete wqh
            delete wsh16
            delete idsh
            delete xhh
            delete y_cls
            delete y_ref
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The hot pool combine with its slot window at 1 to k adds the hit rows under their weights to the host row within 1e-3 at width 300, zero-weight NaN rows skipped, and the window at 0 loses the host row")]
def test_vkd_hot_combine(t0 : T?) {
    t0 |> run("the hot expert pool's combine (the slot window past 0 over slot rows 1 .. k): the hit rows add to the host's sum, a zero weight skips its stale row") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_combine_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let n = 300   //! past one workgroup's 256 threads: the strided loop's second trip
            let k = 5
            let nhit = 3
            var miss <- hash_steps(n, 71u)
            var w : array<float>
            var down <- hash_steps(k * n, 83u)
            var ident1 : array<uint>
            w |> resize(k)
            ident1 |> resize(k)
            for (j in range(k)) {
                w[j] = j < nhit ? 0.05 + float(j) * 0.07 : 0.0
                ident1[j] = uint(j + 1)
            }
            let nan = unsafe(reinterpret<float>(0x7FC00000u))
            for (i in range(nhit * n, k * n)) {
                down[i] = nan   // a miss's row is stale: no hit chain wrote it
            }
            var y, y0 : array<float>
            with_cell_planes() $(var cp : CellPlanes) {
                let pa = cp |> io_(miss)
                let pa0 = cp |> io_(miss)
                let pid = cp |> in_plain(ident1)
                let pw = cp |> in_(w)
                let pd = cp |> in_(down)
                var sp = cp |> cls_set(fixed_array(pa, pid, pw, pd), @@set_combine_cls)
                var s0 = cp |> cls_set(fixed_array(pa0, pid, pw, pd), @@set_combine_cls)
                var pc = GkMoeCombArgs(n = uint(n), k = uint(k), r0 = 1u, r1 = uint(k) + 1u)
                var pc0 = GkMoeCombArgs(n = uint(n), k = uint(k), r0 = 0u, r1 = uint(k))   // the window at 0 starts the sum: the host's row is lost
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_combine_cls(raw, h, sp, pc, 1l)
                    enc_combine_cls(raw, h, s0, pc0, 1l)
                }
                delete y
                y <- cp |> plane_run(pa)
                delete y0
                y0 <- cp |> plane_run(pa0)
            }
            var want : array<float>
            want |> resize(n)
            for (i in range(n)) {
                var acc = miss[i]
                for (j in range(nhit)) {
                    acc += w[j] * down[j * n + i]
                }
                want[i] = acc
            }
            var finite = 0
            var lost = 0
            for (i in range(n)) {
                finite++ if (y[i] == y[i] && abs(y[i]) < 1.0e6)
                lost++ if (!(abs(y0[i] - want[i]) <= 1.0e-4))
            }
            t |> equal(finite, n, "no stale row reached the sum: a zero weight skips its row, whose NaN a product would carry")
            let bad = rel_mismatches(y, want, 0, n)
            let widest = span_maxdiff(y, want, 0, 0, n)
            t |> success(bad == 0, "the hit rows add to the host's sum under their weights ({bad} of {n} off, widest {widest.diff} at {widest.at})")
            var poison := want
            poison[n - 1] += 0.01
            t |> success(rel_mismatches(y, poison, 0, n) == 1, "control: the bar reds one poisoned element")
            t |> success(lost > n / 2, "control: a slot window at 0 starts the sum over, loses the host's row and reads a row past the hits ({lost} of {n} off)")
            delete miss
            delete w
            delete down
            delete ident1
            delete y
            delete y0
            delete want
            delete poison
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The by-row f16 gather over a nine-row window of 21 bucket rows at widths 100, 256 and 300 lands each grid entry position row as halves within 1e-3 of the peak, the two slack rows keeping their sentinel")]
def test_vkd_moe_gather_row(t0 : T?) {
    t0 |> run("the per-expert chain's by-row gather (moe_gather_f16_row_cls): window row b takes its grid entry's position row as halves, chunk-local; the rows past the window keep their sentinel") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_moe_gather_f16_row_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let npos = 7
            let k = 3
            let nk = npos * k
            let r0 = 5      //! the window [5, 14) of the 21 bucket rows
            let rows = 9
            let slack = 2   //! rows past the window the dispatch never writes
            var entry_of_bucket_row <- gather_row_entries(nk)
            for (n in [100, 256, 300]) {   //! under one stride of the 256 threads, whole strides, a tail
                var x <- hash_steps(npos * n, 91u)
                var halves : array<uint16>
                with_cell_planes() $(var cp : CellPlanes) {
                    let px = cp |> in_(x)
                    let pb = cp |> in_plain(entry_of_bucket_row)
                    let pg = cp |> out_words(int64((rows + slack) * n) * 2l, NAN_HALF_PAIR)
                    var sg = cp |> cls_set(fixed_array(px, pb, pg), @@set_moe_gather_f16_row_cls)
                    var pc = GatherArgs(n = uint(n), k = uint(k), r0 = uint(r0), r1 = uint(r0 + rows))
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        enc_moe_gather_f16_row_cls(raw, h, sg, pc, int64(rows))
                    }
                    delete halves
                    halves <- cp |> plane_as(pg, type<uint16>, (rows + slack) * n)
                }
                var got : array<float>
                got |> resize(rows * n)
                for (i in range(rows * n)) {
                    got[i] = f16_to_f32(uint(halves[i]))
                }
                gather_row_check(t, "gather row n {n}", got, x, entry_of_bucket_row, n, k, r0, rows)
                var strayed = 0
                var first_stray = -1
                for (i in range(rows * n, (rows + slack) * n)) {
                    if (halves[i] != uint16(NAN_HALF)) {
                        strayed++
                        if (first_stray < 0) {
                            first_stray = i
                        }
                    }
                }
                t |> equal(strayed, 0, "gather row n {n}: the rows past the window keep their sentinel ({strayed} of {slack * n} written, the first at {first_stray})")
                delete x
                delete halves
                delete got
            }
            delete entry_of_bucket_row
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The by-row combine adds each window row weighted down row onto its position within 1e-5 of the peak at widths 100, 256 and 300, an unreached position untouched, and at a region base the chunk-row-0 read misses")]
def test_vkd_combine_row(t0 : T?) {
    t0 |> run("the per-expert chain's by-row combine (combine_row_cls): window row b adds its weighted down row onto its position's accumulated row at every stride regime, a position no row reaches untouched") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_combine_row_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let npos = 7   //! position 6 is reached by no window row and keeps its accumulated row
            let k = 2
            let nk = npos * k
            let r0 = 4
            let rows = 6   //! the window [4, 10): rows of one expert, one a position, at alternating slots
            var entry_of_bucket_row <- combine_row_entries(npos, k, r0, rows)
            var w_packed <- hash_steps(nk, 97u)   // a position's k weights in a row: the layout every dispatch ships
            for (n in [100, 256, 300]) {   //! under one stride of the 256 threads, whole strides, a tail
                var acc <- hash_steps(npos * n, 71u)
                var down <- hash_steps(rows * n, 83u)
                var y : array<float>
                with_cell_planes() $(var cp : CellPlanes) {
                    let pa = cp |> io_(acc)
                    let pw = cp |> in_(w_packed)
                    let pd = cp |> in_(down)
                    let pb = cp |> in_plain(entry_of_bucket_row)
                    var sp = cp |> cls_set(fixed_array(pa, pw, pd, pb), @@set_combine_row_cls)
                    var pc = GkMoeCombArgs(n = uint(n), k = uint(k), r0 = uint(r0), r1 = uint(r0 + rows))
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        enc_combine_row_cls(raw, h, sp, pc, int64(rows))
                    }
                    delete y
                    y <- cp |> plane_run(pa)
                }
                let tag = "combine row n {n}"
                combine_row_check(t, tag, y, acc, w_packed, down, entry_of_bucket_row, n, k, npos, r0, rows)
                delete y
                //! the region-base arm (`goff`): a bundle's second region starts at chunk row 2 of the dispatch's down rows and at
                //! grid entry r0 + 2 of the list, so the dispatch over rows 2..5 reads `down_rows[(2 + b) * n]`; the oracle over
                //! the same rows read from chunk row 0 must miss
                let rb = 2
                var yb : array<float>
                with_cell_planes() $(var cp : CellPlanes) {
                    let pa = cp |> io_(acc)
                    let pw = cp |> in_(w_packed)
                    let pd = cp |> in_(down)
                    let pb = cp |> in_plain(entry_of_bucket_row)
                    var sp = cp |> cls_set(fixed_array(pa, pw, pd, pb), @@set_combine_row_cls)
                    var pc = GkMoeCombArgs(n = uint(n), k = uint(k), r0 = uint(r0 + rb), r1 = uint(r0 + rows), goff = uint(rb))
                    cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                        enc_combine_row_cls(raw, h, sp, pc, int64(rows - rb))
                    }
                    delete yb
                    yb <- cp |> plane_run(pa)
                }
                var wantb <- combine_row_oracle(acc, w_packed, down, entry_of_bucket_row, n, k, r0 + rb, rb, rows - rb)
                var wantb0 <- combine_row_oracle(acc, w_packed, down, entry_of_bucket_row, n, k, r0 + rb, 0, rows - rb)
                let barb = Bar(kind = BarKind.rel_of_max, rel = 1e-5, abs_floor = 1e-6, poison_abs = 0.01, poison_at = 3 * n + 5)
                check(t, "{tag}, region base 2", yb, wantb, barb, Shape(row_width = n))
                t |> success(check_count(yb, wantb0, barb) > n, "{tag}, region base 2: control - the rows read from chunk row 0 miss ({check_count(yb, wantb0, barb)} of {npos * n} off)")
                delete yb
                delete wantb
                delete wantb0
                delete acc
                delete down
            }
            delete w_packed
            delete entry_of_bucket_row
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The decode combine classes (routed sum, routed plus shared row gated and ungated) match the CPU sum within 1e-3 at width 300, the gate moving the shared row off unit weight")]
def test_vkd_dec_combine_pair(t0 : T?) {
    t0 |> run("decode combine class kernels (routed, routed + shared gated and ungated) == the CPU sum") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_dec_combine_cls() || !ensure_dec_combine_sh_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            let n = 300
            let k = 5
            let ngate = 8
            let gidx = 6
            var xin <- hash_steps(n, 11u)
            var w : array<float>
            var down <- hash_steps(k * n, 37u)
            var sh <- hash_steps(n, 23u)
            var gate : array<float>
            w |> resize(k)
            gate |> resize(ngate)
            for (j in range(k)) {
                w[j] = 0.05 + float(j) * 0.07
            }
            for (i in range(ngate)) {
                gate[i] = float(i) * 0.5 - 2.0   // gate[gidx] = 1.0: a sigmoid off 0.5, so an ungated arm reads apart
            }
            let wgs = int64((n + 255) / 256)
            var y_r, y_s, y_u : array<float>
            with_cell_planes() $(var cp : CellPlanes) {
                let px = cp |> in_(xin)
                let pw = cp |> in_(w)
                let pd = cp |> in_(down)
                let psh = cp |> in_(sh)
                let pg = cp |> in_(gate)
                let por = cp |> out_(n)
                let pos = cp |> out_(n)
                let pou = cp |> out_(n)
                var sr = cp |> cls_set(fixed_array(px, pw, pd, por), @@set_dec_combine_cls)
                var ss = cp |> cls_set(fixed_array(px, pw, pd, psh, pg, pos), @@set_dec_combine_sh_cls)
                var su = cp |> cls_set(fixed_array(px, pw, pd, psh, pg, pou), @@set_dec_combine_sh_cls)
                var pcr = DecCombineArgs(n = uint(n), k = uint(k))
                var pcs = DecCombineArgs(n = uint(n), k = uint(k), gidx = uint(gidx), gated = 1u)
                var pcu = DecCombineArgs(n = uint(n), k = uint(k), gidx = uint(gidx), gated = 0u)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_dec_combine_cls(raw, h, sr, pcr, wgs)
                    enc_dec_combine_sh_cls(raw, h, ss, pcs, wgs)
                    enc_dec_combine_sh_cls(raw, h, su, pcu, wgs)
                }
                delete y_r
                y_r <- cp |> plane_run(por)
                delete y_s
                y_s <- cp |> plane_run(pos)
                delete y_u
                y_u <- cp |> plane_run(pou)
            }
            var r_ref, s_ref, u_ref : array<float>
            r_ref |> resize(n)
            s_ref |> resize(n)
            u_ref |> resize(n)
            let g = sigmoid_f32(gate[gidx])
            for (i in range(n)) {
                var acc = 0.0
                for (j in range(k)) {
                    acc += w[j] * down[j * n + i]
                }
                r_ref[i] = xin[i] + acc
                s_ref[i] = xin[i] + acc + g * sh[i]
                u_ref[i] = xin[i] + acc + sh[i]
            }
            // the bar: both sides sum k f32 products in the same order over operands under 1, so only the driver's fma contraction and the device exp separate them - a few ulp of 1
            let bad_r = rel_mismatches(y_r, r_ref, 0, n)
            t |> success(bad_r == 0, "routed combine matches the CPU sum ({bad_r} of {n} off)")
            let bad_s = rel_mismatches(y_s, s_ref, 0, n)
            t |> success(bad_s == 0, "routed + gated shared combine matches the CPU sum ({bad_s} of {n} off)")
            let bad_u = rel_mismatches(y_u, u_ref, 0, n)
            t |> success(bad_u == 0, "routed + ungated shared combine matches the CPU sum ({bad_u} of {n} off)")
            var moved = 0
            for (i in range(n)) {
                moved++ if (y_s[i] != y_u[i])
            }
            t |> success(moved > 0, "gate control: the gate moves the shared row's weight off 1 ({moved} of {n})")
            var r_poison := r_ref
            r_poison[n - 1] += 0.01
            t |> success(rel_mismatches(y_r, r_poison, 0, n) == 1, "routed combine control: the bar reds one poisoned element")
            var s_poison := s_ref
            s_poison[n - 1] += 0.01
            t |> success(rel_mismatches(y_s, s_poison, 0, n) == 1, "shared combine control: the bar reds one poisoned element")
            delete xin
            delete w
            delete down
            delete sh
            delete gate
            delete y_r
            delete y_s
            delete y_u
            delete r_ref
            delete s_ref
            delete u_ref
            delete r_poison
            delete s_poison
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the split-vs-fused residual cells' fixture: `nrows` rows of `dim` residual and partner, the norm row past `woff` pad words
def private ar_fused_fixture(dim, nrows, woff : int) : tuple<x : array<float>; aa : array<float>; wn : array<float>> {
    var x <- [for (i in range(nrows * dim)); 0.375 + float(i % 13) * 0.0625 - float(i % 5) * 0.125]
    var aa <- [for (i in range(nrows * dim)); float(i % 7) * 0.25 - 0.5]
    var wn <- [for (i in range(woff + dim)); 0.75 + float(i % 9) * 0.03125]
    return <- (x <- x, aa <- aa, wn <- wn)
}

//! the split and the fused legs' residual planes: IN-PLACE, so neither can hold a sentinel - the liveness pair is their witness - then bit for bit
def private ar_fused_residual_check(t : T?; xh, x_split, x_fused : array<float>) {
    t |> success(x_split[0] != xh[0], "the split ar wrote the residual stream")
    t |> success(x_fused[0] != xh[0], "the fused ar wrote the residual stream")
    let badx = mismatch_exact(x_split, x_fused)
    t |> success(badx == 0, "fused residual update == split ({badx} of {length(xh)} off)")
}

//! the fused residual step against the split pair over six 128-wide rows, bit for bit: under `rq` the Q8_0 requant fold
//! (`cls_ar_rq_b` against `cls_ar` + `cls_dn_rq`, the quant words and the scales), else the half store (`cls_ar_f16_b`
//! against `cls_ar` + `tower_clamp_cvt_cls`, the half words); the compared planes of each leg under its own sentinel
def private ar_fused_arm(t : T?; rq : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let dim = 128
        let nrows = 6
        let woff = 64
        let nblk = nrows * (dim / 32)
        var fx <- ar_fused_fixture(dim, nrows, woff)
        let out_bytes = rq ? fixed_array(int64(nblk) * 32l, int64(nblk) * 4l) : fixed_array(int64(nrows * dim) * 2l, 0l)
        //! two DIFFERENT sentinels on the compared planes: a dead leg on either side reads as a mismatch - a float word on the quant
        //! and scale planes, a half twice over on the f16 rows
        let sent_split = rq ? float_bits_to_uint(-999.25) : packHalf2x16(float2(-999.25, -999.25))
        let sent_fused = rq ? float_bits_to_uint(-777.5) : packHalf2x16(float2(-777.5, -777.5))
        with_cell_planes() $(var cp : CellPlanes) {
            let pxs = cp |> io_(fx.x)
            let pxf = cp |> io_(fx.x)
            let paa = cp |> in_(fx.aa)
            let pwn = cp |> in_(fx.wn)
            let pyo = cp |> out_(nrows * dim)
            let pas = cp |> out_words(out_bytes[0], sent_split)
            let paf = cp |> out_words(out_bytes[0], sent_fused)
            let pbs = rq ? cp |> out_words(out_bytes[1], sent_split) : -1
            let pbf = rq ? cp |> out_words(out_bytes[1], sent_fused) : -1
            var sca = cp |> cls_set(fixed_array(pxs, paa, pwn, pyo), @@set_cls_ar)
            var scs = rq ? cp |> cls_set(fixed_array(pyo, pas, pbs), @@set_rq_cls) : cp |> cls_set(fixed_array(pyo, pas), @@set_tower_clamp_cvt_cls)
            var scf = rq ? cp |> cls_set(fixed_array(pxf, paa, pwn, paf, pbf), @@set_cls_ar_rq_b) : cp |> cls_set(fixed_array(pxf, paa, pwn, paf), @@set_cls_ar_f16_b)
            var pca = GkAddRmsArgs(dim = uint(dim), add_on = 1u, woff = uint(woff), eps = 1e-5, ascale = 1.0)
            var pcr = RqArgs(inbase = 0u, nblk = uint(nblk))
            var pcc = gk_f16_rows_args(uint(nrows * dim))
            let swgs = int64((nrows * dim / 4 + 255) / 256)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_cls_ar(raw, h, sca, pca, int64(nrows))
                if (rq) {
                    enc_cls_dn_rq(raw, h, scs, pcr, swgs)
                    enc_cls_ar_rq_b(raw, h, scf, pca, int64(nrows))
                } else {
                    enc_tower_clamp_cvt_cls(raw, h, scs, pcc, swgs)
                    enc_cls_ar_f16_b(raw, h, scf, pca, int64(nrows))
                }
            }
            let nw = int(out_bytes[0] / 4l)
            var a_split_h <- cp |> plane_as(pas, type<uint>, nw)
            var a_fused_h <- cp |> plane_as(paf, type<uint>, nw)
            if (rq) {
                check_exact(t, "fused quant words == split", a_fused_h, a_split_h)
                var s_split_h <- cp |> plane_as(pbs, type<float>, nblk)
                var s_fused_h <- cp |> plane_as(pbf, type<float>, nblk)
                check_exact(t, "fused scales == split", s_fused_h, s_split_h)
                delete s_split_h
                delete s_fused_h
            } else {
                check_exact(t, "fused f16 rows == split", a_fused_h, a_split_h)
            }
            var x_split_h <- cp |> plane_run(pxs)
            var x_fused_h <- cp |> plane_run(pxf)
            ar_fused_residual_check(t, fx.x, x_split_h, x_fused_h)
            delete a_split_h
            delete a_fused_h
            delete x_split_h
            delete x_fused_h
        }
        delete fx
    }
}

[test(description = "The fused add-rms Q8_0 requant cls_ar_rq_b over six 128-wide rows equals the split cls_ar plus cls_dn_rq pair bit for bit on quant words, scales and the residual row")]
def test_vkd_ar_rq_fused(t0 : T?) {
    t0 |> run("fused batch ar+rq == the split cls_ar + cls_dn_rq pair, bit-exact") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_cls_ar() || !ensure_cls_dn_rq() || !ensure_cls_ar_rq_b()) {
                t |> skip("no Vulkan device")
                return
            }
            ar_fused_arm(t, true)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The fused add-rms f16 store cls_ar_f16_b over six 128-wide rows equals the split cls_ar plus clamp-convert pair bit for bit on the half rows and the residual row")]
def test_vkd_ar_f16_fused(t0 : T?) {
    t0 |> run("fused batch ar+f16 == the split cls_ar + tower_clamp_cvt_cls pair, bit-exact") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_cls_ar() || !ensure_tower_clamp_cvt_cls() || !ensure_cls_ar_f16_b()) {
                t |> skip("no Vulkan device")
                return
            }
            ar_fused_arm(t, false)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

// ===== the resident MoE block's routing kernels (router GEMM, per-row top-k, the bucket schedule, the gated combine) =====

//! the router GEMM: two layers' [ner x dim] rows, the second layer's dispatched through woff; logits at the ner
//! stride; `ner` past a half-tile exercises both rows of an invocation, under it the second row's guard alone
def private moe_router_arm(t : T?; ner : int) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        var wh, xh : array<float>
        router_gemm_planes(ner, wh, xh)
        var got : array<float>
        with_cell_planes() $(var cp : CellPlanes) {
            let pw = cp |> in_(wh)
            let px = cp |> in_(xh)
            let pl = cp |> out_(MR_NPOS * ner)
            var sc = cp |> cls_set(fixed_array(pw, px, pl), @@set_router_gemm_cls)
            var pc = RouterGemmArgs(npos = uint(MR_NPOS), ne = uint(ner), dim = uint(MR_DIM), woff = uint(ner * MR_DIM))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_router_gemm_cls(raw, h, sc, pc, router_gemm_wgs(int64(MR_NPOS), int64(ner)))
            }
            delete got
            got <- cp |> plane_run(pl)
        }
        var want <- router_gemm_oracle(wh, xh, ner)
        router_gemm_check(t, ner, got, want)
        delete wh
        delete xh
        delete got
        delete want
    }
}

//! the per-row select against moe_select_core over the same rows: norm on with no scale, norm off with a scale
//! `gate` and `rbias` are the CPU select's own form (gpt-oss: softmax_weight, a router bias before the pick), which the kernel serves on its renormalized-softmax arm
def private moe_topk_rows_arm(t : T?; norm : bool; wscale : float; gate : MoeGate; rbias : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        var lh, rb : array<float>
        topk_rows_planes(rbias, lh, rb)
        var gidx : array<uint>
        var gw : array<float>
        with_cell_planes() $(var cp : CellPlanes) {
            let pl = cp |> in_(lh)
            let prb = cp |> in_(rb)
            let pw = cp |> out_(MR_NPOS * MR_K)
            let pidx = cp |> out_(MR_NPOS * MR_K)
            var sc = cp |> cls_set(fixed_array(pl, pw, pl, prb, pidx), @@set_topk_rows_cls)   //! no down scale: the logits fill the ds binding, never read at GK_NO_DSCALE
            var pc = GkTopKArgs(ne = uint(MR_NE), k = uint(MR_K), norm = norm || gate == MoeGate.softmax_weight ? 1u : 0u, lstride = uint(MR_NER), wscale = wscale, dsoff = GK_NO_DSCALE,
                rbias_on = rbias ? 1u : 0u, rboff = uint(MR_NE))
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_topk_rows_cls(raw, h, sc, pc, int64(MR_NPOS))
            }
            delete gidx
            gidx <- cp |> plane_as(pidx, type<uint>, MR_NPOS * MR_K)
            delete gw
            gw <- cp |> plane_run(pw)
        }
        topk_rows_verdict(t, gidx, gw, lh, rb, norm, wscale, gate, rbias)
        delete rb
        delete lh
        delete gidx
        delete gw
    }
}

//! the bucket schedule against its CPU twin, word for word over the whole planes (three empty experts, a sentinel fill)
//! `ordered`: the stamp that places a bucket's rows in slot-row order, its row map the CPU twin's word for word
def private moe_sched_arm(t : T?; ne : int = MR_NE; s_only : bool = false; ordered : bool = false) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let nk = 4 * MR_NPOS * MR_K
        let wt_gu = 3
        let wt_dn = 2
        let sh = sched_shape(nk, ne, wt_gu, wt_dn, s_only)
        var idx <- sched_cell_idx(nk, ne)
        let bases = fixed_array(1_000u, 96u, 2_000u, 96u, 3_000u, 48u)
        var winv, w1, w3, w2 : array<uint>
        sched_oracle(idx, ne, wt_gu, wt_dn, sh, bases, winv, w1, w3, w2, s_only)
        let s_bytes = long_length(w1) * 4l
        var ginv, g1, g3, g2, gbex : array<uint>
        with_cell_planes() $(var cp : CellPlanes) {
            let pidx = cp |> in_plain(idx)
            let pinv = cp |> out_(nk)
            let p1 = cp |> out_words(s_bytes, MR_SENT)
            let p3 = cp |> out_words(s_bytes, MR_SENT)
            let p2 = cp |> out_words(s_bytes, MR_SENT)
            let pbex = cp |> out_(nk)
            var sc = cp |> cls_set(fixed_array(pidx, pinv, p1, p3, p2, pbex), @@set_moe_sched_cls)
            var pc = SchedArgs(nk = uint(nk), ne = uint(ne), wt_gu = uint(wt_gu), wt_dn = uint(wt_dn),
                map_off = uint(sh.map_off), map_off_mgu = uint(sh.map_off_mgu), map_off_mdn = uint(sh.map_off_mdn),
                bound_gu = uint(sh.bound_gu), bound_dn = uint(sh.bound_dn), bound_mgu = uint(sh.bound_mgu), bound_mdn = uint(sh.bound_mdn),
                base1 = bases[0], stride1 = bases[1], base3 = bases[2], stride3 = bases[3], base2 = bases[4], stride2 = bases[5],
                s_only = s_only ? 1u : 0u)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                moe_sched_enc(int64(ne), raw, h, sc, pc, ordered)
            }
            delete ginv
            ginv <- cp |> plane_as(pinv, type<uint>, nk)
            delete g1
            g1 <- cp |> plane_as(p1, type<uint>, length(w1))
            delete g3
            g3 <- cp |> plane_as(p3, type<uint>, length(w1))
            delete g2
            g2 <- cp |> plane_as(p2, type<uint>, length(w1))
            delete gbex
            gbex <- cp |> plane_as(pbex, type<uint>, nk)
        }
        sched_maps_check(t, idx, ginv, gbex) $(e) => (start = bucket_start(idx, e), rows = bucket_rows(idx, e))
        delete gbex
        if (ordered) {
            t |> success(mismatch_qbytes(ginv, winv, 0) == 0, "the ordered stamp's row map is the CPU twin's word for word: every bucket's rows sit in slot-row order ({nk} slot rows)")
            winv[nk - 1] ^= 1u
            t |> success(mismatch_qbytes(ginv, winv, 0) > 0, "order control: one row of the twin's map moved reds the compare")
        }
        t |> success(mismatch_qbytes(g1, w1, 0) == 0, "the gate plane's s and m records, maps and sentinel tails match the CPU twin word for word ({length(w1)} words)")
        t |> success(mismatch_qbytes(g3, w3, 0) == 0, "the up plane's schedule matches")
        t |> success(mismatch_qbytes(g2, w2, 0) == 0, "the down plane's schedule matches (its own tile counts and tails)")
        let last = s_only ? sh.map_off + sh.bound_dn - 1 : sh.map_off_mdn + sh.bound_mdn - 1
        w2[last] = 0u
        t |> success(mismatch_qbytes(g2, w2, 0) > 0, "schedule control: the last map's last sentinel word flipped reds the compare")
        delete idx
        delete winv
        delete w1
        delete w3
        delete w2
        delete ginv
        delete g1
        delete g3
        delete g2
    }
}

//! the residual step with the combine folded in: x += [g *] shared row + the k weighted expert rows
//! through the slot map, then the next norm - the f32 and the f16 normed-row forms against one CPU
//! oracle; `with_sh` = the layer has a shared expert (its rows ride the add partner)
//! `dbias` = each slot's row takes its expert's down bias before its weight (gpt-oss), the slot -> expert map from a six-expert plane
def private moe_ar_comb_arm(t : T?; gated, with_sh, dbias : bool) {   // nolint:STYLE037,LINT019 — one arm: the fixture, both forms' dispatches, the oracle, the compares
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let n = 64
        let k = dbias ? 12 : 3   //! twelve slots on the biased arm: the row pass's eight-slot register form and its tail past them
        let npos = 5
        let ne = 6
        let eps = 1.0e-6
        var fx <- ar_comb_fixture(n, k, npos)
        var wn, lg, db : array<float>
        var sex : array<uint>
        ar_comb_planes(n, k, npos, ne, dbias, wn, lg, db, sex)
        var got_x, got_y : array<float>
        var got_h : array<uint>
        var got_q : array<int8>
        var got_s : array<float>
        var pc = GkAddRmsArgs(dim = uint(n), add_on = with_sh ? 1u : 0u, woff = 0u, eps = eps, ascale = 1.0, row0 = 0u,
            slots = uint(k), lstride = uint(MR_NER), gated = gated ? 1u : 0u, dbias_on = dbias ? 1u : 0u, dboff = dbias ? uint(ne * n) : 0u)
        with_cell_planes() $(var cp : CellPlanes) {
            let px = cp |> io_(fx.xs)
            let psh = cp |> in_(fx.sh)
            let pwn = cp |> in_(wn)
            let pyo = cp |> out_(npos * n)
            let psi = cp |> in_plain(fx.sidx)
            let psw = cp |> in_(fx.sw)
            let pro = cp |> in_(fx.rows)
            let plg = cp |> in_(lg)
            let pdb = cp |> in_(db)
            let psex = cp |> in_plain(sex)
            let pyh = cp |> out_words(int64(npos * n) * 2l, NAN_SENTINEL_BITS)
            let poq = cp |> out_words(int64(npos * n), NAN_SENTINEL_BITS)
            let pos = cp |> out_(npos * n / 32)
            //! the f32 form: x updated in place, the normed row to yo
            var sc = cp |> cls_set(fixed_array(px, psh, pwn, pyo, psi, psw, pro, plg, pdb, psex), @@set_cls_ar_comb)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_cls_ar_comb(raw, h, sc, pc, int64(npos))
            }
            delete got_x
            got_x <- cp |> plane_run(px)
            delete got_y
            got_y <- cp |> plane_run(pyo)
            //! the f16 form over a fresh x
            cp |> plane_upload(px, fx.xs)
            var sc16 = cp |> cls_set(fixed_array(px, psh, pwn, pyh, psi, psw, pro, plg, pdb, psex), @@set_cls_ar_comb_f16_b)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_cls_ar_comb_f16_b(raw, h, sc16, pc, int64(npos))
            }
            delete got_h
            got_h <- cp |> plane_as(pyh, type<uint>, npos * n / 2)
            //! the quantizing twin over a fresh x: the normed rows as Q8_0 blocks at the row binding, the scales past the slot map
            cp |> plane_upload(px, fx.xs)
            var scq = cp |> cls_set(fixed_array(px, psh, pwn, poq, psi, psw, pro, plg, pdb, psex, pos), @@set_cls_ar_comb_rq)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_cls_ar_comb_rq(raw, h, scq, pc, int64(npos))
            }
            delete got_q
            got_q <- cp |> plane_as(poq, type<int8>, npos * n)
            delete got_s
            got_s <- cp |> plane_run(pos)
        }
        var want_x, want_y : array<float>
        ar_comb_oracle(fx, wn, lg, db, sex, n, k, npos, ne, gated, with_sh, dbias, eps, want_x, want_y)
        let arm = (with_sh ? (gated ? "gated shared" : "ungated shared") : "no shared") + " expert" + (dbias ? ", down biases" : "")
        //! the quantizing twin: every block's scale within 2e-3 of the oracle's amax over 127, every dequantized element within a quant step
        let off = q8_blocks_off(got_q, got_s, want_y, npos * n / 32)
        t |> success(off.scales == 0, "the combine-folded residual step ({arm}): the quantizing twin's block scales match the oracle ({off.scales} of {npos * n / 32} off)")
        t |> success(off.values == 0, "the combine-folded residual step ({arm}): the quantizing twin's rows sit within a quant step of the oracle ({off.values} of {npos * n} off)")
        t |> success(off.poison_inside == 0, "combine-folded residual control: the quant bar reds a poisoned oracle element in every block ({off.poison_inside} passed)")
        ar_comb_check(t, "the combine-folded residual step ({arm})", "combine-folded residual control", fx.xs, got_x, got_y, got_h, true, want_x, want_y, n)
        delete fx
        delete wn
        delete lg
        delete got_x
        delete got_y
        delete got_h
        delete got_q
        delete got_s
        delete want_x
        delete want_y
        delete sex
        delete db
    }
}

//! the gemma-4 combine on the template both homes stamp (`GkMoeCombG4`): x = (x + post(post2(sum_j w_j d_j) + post1(dense))) *
//! ascale, then the next norm - the routed sum and the dense row each under their own post norm, their sum under the layer's, the
//! step scaled by the output scale; the f32, f16 and Q8_0 normed-row forms against `g4_comb_ref`, then the f32 form over rows the
//! down GEMV summed (`presummed`, a row a position) - the slot map's step the control that misses
def private moe_ar_comb_g4_arm(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let n = 64
        let k = 8   //! gemma-4's eight routed slots
        let npos = 5
        let eps = 1.0e-6
        let ascale = 0.75
        var fx <- ar_comb_fixture(n, k, npos)
        var wn : array<float>   //! four norm rows: the next norm, the dense post norm, the routed post norm, the layer's post norm
        wn |> resize(4 * n)
        for (i in range(4 * n)) {
            wn[i] = 0.5 + float((i * 3) % 7) * 0.125
        }
        var summed <- row_fill(npos * n, 13, 0, 0.11, 4.5, 59)   //! the presummed leg's routed rows, a row a position
        let nblk = npos * n / 32
        let rq = ensure_cls_ar_comb_g4_rq()
        var got_x, got_y, got_xs, got_ys : array<float>
        var got_h : array<uint>
        var oq : array<int8>
        var os : array<float>
        var pc = GkMoeCombArgs(n = uint(n), k = uint(k), eps = eps, ascale = ascale, nwoff = 0u, dpost_off = uint(n),
            rpost_off = uint(2 * n), spost_off = uint(3 * n))
        with_cell_planes() $(var cp : CellPlanes) {
            let px = cp |> io_(fx.xs)
            let psh = cp |> in_(fx.sh)
            let pwn = cp |> in_(wn)
            let pyo = cp |> out_(npos * n)
            let psi = cp |> in_plain(fx.sidx)
            let psw = cp |> in_(fx.sw)
            let pro = cp |> in_(fx.rows)
            let pps = cp |> in_(summed)
            let pyh = cp |> out_words(int64(npos * n) * 2l, NAN_SENTINEL_BITS)
            let poq = cp |> out_words(int64(npos * n), NAN_SENTINEL_BITS)
            let pos = cp |> out_(nblk)
            var sc = cp |> cls_set(fixed_array(px, psi, psw, pro, psh, pwn, pyo), @@set_cls_ar_comb_g4)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_cls_ar_comb_g4(raw, h, sc, pc, int64(npos))
            }
            delete got_x
            got_x <- cp |> plane_run(px)
            delete got_y
            got_y <- cp |> plane_run(pyo)
            cp |> plane_upload(px, fx.xs)
            var sc16 = cp |> cls_set(fixed_array(px, psi, psw, pro, psh, pwn, pyh), @@set_cls_ar_comb_g4_f16_b)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_cls_ar_comb_g4_f16_b(raw, h, sc16, pc, int64(npos))
            }
            delete got_h
            got_h <- cp |> plane_as(pyh, type<uint>, npos * n / 2)
            //! the quantizing twin: the same step, the normed rows as Q8_0 blocks (two a row)
            if (rq) {
                cp |> plane_upload(px, fx.xs)
                var scq = cp |> cls_set(fixed_array(px, psi, psw, pro, psh, pwn, poq, pos), @@set_cls_ar_comb_g4_rq)
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_cls_ar_comb_g4_rq(raw, h, scq, pc, int64(npos))
                }
                delete oq
                oq <- cp |> plane_as(poq, type<int8>, npos * n)
                delete os
                os <- cp |> plane_run(pos)
            }
            cp |> plane_upload(px, fx.xs)
            cp |> plane_refill(pyo)
            var pcs = pc
            pcs.presummed = 1u
            var scs = cp |> cls_set(fixed_array(px, psi, psw, pps, psh, pwn, pyo), @@set_cls_ar_comb_g4)
            cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                enc_cls_ar_comb_g4(raw, h, scs, pcs, int64(npos))
            }
            delete got_xs
            got_xs <- cp |> plane_run(px)
            delete got_ys
            got_ys <- cp |> plane_run(pyo)
        }
        var want <- g4_comb_ref(n, k, npos, fx.sidx, fx.sw, fx.rows, fx.sh, fx.xs, wn, eps, ascale, false)
        //! the quantizing twin held to the oracle's blocks
        if (rq) {
            let off = q8_blocks_off(oq, os, want.y, nblk)
            t |> success(off.scales == 0, "the gemma-4 quantizing combine: the block scales match the oracle's normed rows ({off.scales} of {nblk} off)")
            t |> success(off.values == 0, "the gemma-4 quantizing combine: the dequantized rows sit within a quant step of the oracle ({off.values} of {npos * n} off)")
            t |> success(off.poison_inside == 0, "gemma-4 quantizing combine control: the quant bar reds a poisoned oracle element in every block ({off.poison_inside} passed)")
        }
        var wsum <- g4_comb_ref(n, k, npos, fx.sidx, fx.sw, summed, fx.sh, fx.xs, wn, eps, ascale, true)
        check(t, "the gemma-4 combine over presummed rows: the residual rows match the CPU oracle", got_xs, wsum.x, BAR_APPROX, Shape(row_width = n))
        check(t, "the gemma-4 combine over presummed rows: the normed rows match the CPU oracle", got_ys, wsum.y, BAR_APPROX, Shape(row_width = n))
        t |> success(mismatch_approx(got_xs, want.x) > 0, "gemma-4 combine control: the slot map's step misses the presummed rows' device step")
        ar_comb_check(t, "the gemma-4 combine step", "gemma-4 combine control", fx.xs, got_x, got_y, got_h, true, want.x, want.y, n)
        delete fx
        delete wn
        delete summed
        delete got_x
        delete got_y
        delete got_xs
        delete got_ys
        delete got_h
        delete oq
        delete os
        delete want
        delete wsum
    }
}

//! the N-row command's top-k against the one-row top-k run a row at a time: the picks, the weights and the region
//! records bit for bit, the rows' feed blocks where the one-row form writes row zero's - and the picks against the host
//! select, the same oracle the window's per-row form holds to; `gptoss_router_bias` takes the biased pick
def private topk_n_arm(t : T?; gptoss_router_bias : bool; ne : int = 40; k : int = 6; depth1 : bool = false) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let npos = 4
        let lstride = ne + 8
        let xnb1 = 7u
        let xnb2 = 5u
        var lh, rb : array<float>
        topk_wide_planes(ne, npos, lstride, gptoss_router_bias, lh, rb)
        let l_bytes = int64(npos * lstride) * 4l
        let l1_bytes = int64(lstride) * 4l
        let rb_bytes = int64(2 * ne) * 4l
        let ds_bytes = 16l
        let ld = make_device_buf(l_bytes)
        let ld1 = make_device_buf(l1_bytes)
        let dsd = make_device_buf(ds_bytes)
        let rbd = make_device_buf(rb_bytes)
        let gbits = fixed_array(1u, 2u, 4u, 8u, 16u, 0u, 0u, 32u)
        var pc = GkTopKArgs(ne = uint(ne), k = uint(k), norm = 1u, wscale = 0.0, dsoff = GK_NO_DSCALE, rbias_on = gptoss_router_bias ? 1u : 0u, rboff = uint(ne),
            base1 = 100u, stride1 = 1000u, base3 = 200u, stride3 = 1000u, base2 = 300u, stride2 = 2000u, xnb2 = xnb2,
            lstride = uint(lstride), xnb1 = xnb1)
        var pc1 = pc
        pc1.lstride = 0u
        pc1.xnb1 = 0u
        unsafe {
            upload_region_at(ld, 0l, addr<uint8 const?>(lh[0]), l_bytes)
            upload_region_at(rbd, 0l, addr<uint8 const?>(rb[0]), rb_bytes)
            nan_sentinel_upload(dsd, ds_bytes)
        }
        let arm = gptoss_router_bias ? "router bias" : "plain"
        let tag = "topk_n ({arm}, {ne} experts{depth1 ? ", the one-deep stamp" : ""})"
        let ne64 = depth1 ? 1l : int64(ne)   //! the stamp `topk_n_enc` picks: the one-deep one under `depth1`, the control past 256
        var planes <- nform_cols_cell(t, tag, [npos], npos,
            [NformPlane(name = "the w1 slot blocks", words = 2 * k, cmp = false), NformPlane(name = "the w3 slot blocks", words = 2 * k, cmp = false),
             NformPlane(name = "the w2 slot blocks", words = 2 * k, cmp = false), NformPlane(name = "the weights", words = k), NformPlane(name = "the picks", words = k)],
            2u | 4u | 8u | 16u | 32u,
            $(p : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
                upload_region_at(ld1, 0l, unsafe(addr<uint8 const?>(lh[p * lstride])), l1_bytes)
                var sc1 = set_topk_n_cls(fixed_array(ld1, o.bufs[0], o.bufs[1], o.bufs[2], o.bufs[3], dsd, rbd, o.bufs[4]),
                    fixed_array(l1_bytes, o.bytes[0], o.bytes[1], o.bytes[2], o.bytes[3], ds_bytes, rb_bytes, o.bytes[4]), gbits)
                topk_n_enc(ne64, raw, h, sc1, pc1, 1l)
            },
            $(nrows : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
                var scN = set_topk_n_cls(fixed_array(ld, o.bufs[0], o.bufs[1], o.bufs[2], o.bufs[3], dsd, rbd, o.bufs[4]),
                    fixed_array(l_bytes, o.bytes[0], o.bytes[1], o.bytes[2], o.bytes[3], ds_bytes, rb_bytes, o.bytes[4]), gbits)
                topk_n_enc(ne64, raw, h, scN, pc, int64(nrows))
            })
        var bad = 0
        var badx = 0
        for (p in range(npos)) {
            for (j in range(k)) {
                let s = p * k + j
                if (planes.nf[0][s * 2] != planes.one[0][s * 2] || planes.nf[1][s * 2] != planes.one[1][s * 2] || planes.nf[2][s * 2] != planes.one[2][s * 2]) {
                    bad++
                }
                if (planes.nf[0][s * 2 + 1] != uint(p) * xnb1 || planes.nf[1][s * 2 + 1] != uint(p) * xnb1 || planes.nf[2][s * 2 + 1] != uint(s) * xnb2
                        || planes.one[0][s * 2 + 1] != 0u || planes.one[1][s * 2 + 1] != 0u || planes.one[2][s * 2 + 1] != uint(j) * xnb2) {
                    badx++
                }
            }
        }
        t |> success(bad == 0, "{tag}: the rows' weight blocks == the one-row top-k a row at a time ({bad} of {npos * k} slots off)")
        t |> success(badx == 0, "{tag}: every slot's feed blocks are its row's, the one-row form's row zero's ({badx} of {npos * k} slots off)")
        let live = npos * k   //! the N plane holds one row past the extent (the sentinel slot): the host select covers the live rows
        var gw <- [for (i in range(live)); uint_bits_to_float(planes.nf[3][i])]
        var gidx <- [for (i in range(live)); planes.nf[4][i]]
        var sel <- topk_rows_select(MoeGate.softmax, lh, rb, npos, ne, k, lstride, ne, true, true, 0.0)
        if (depth1) {
            var off = 0
            for (g, w in gidx, sel.idx) {
                off += int64(g) != w ? 1 : 0
            }
            t |> success(off > 0, "{tag} control: the stamp that reaches 256 misses the host select's picks past them ({off} of {live} off)")
        } else {
            topk_rows_compare(t, tag, gidx, gw, sel)
        }
        delete sel
        delete gidx
        delete gw
        delete planes
        delete lh
        delete rb
    }
}

[test(description = "The N-row top-k over four rows equals the one-row top-k bit for bit and the host select, plain and under the router bias; the two-deep stamp does so over 512 experts at ten picks, where the one-deep stamp misses")]
def test_vkd_topk_n(t0 : T?) {
    t0 |> run("the N-row command's top-k == the one-row top-k a row at a time, bit for bit, and the host select") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_topk_n_cls()) {
                t |> skip("no Vulkan device")
                return
            }
            topk_n_arm(t, gptoss_router_bias = false)
            topk_n_arm(t, gptoss_router_bias = true)
            if (topk_n_ensure(512l)) {   //! the two-deep stamp: 512 experts, Qwen3-Next's ten picks a row
                topk_n_arm(t, false, 512, 10)
                topk_n_arm(t, true, 512, 10)
                topk_n_arm(t, false, 512, 10, true)   //! the control: the one-deep stamp over the same rows
            } else {
                t |> success(false, "the two-deep top-k stamp declined on a device the one-deep stamp serves")
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the router GEMV's descriptor set on the stamp `bf16` names
def private router_set(bf16 : bool; bufs; sizes; hw : bool = false) {
    if (bf16 && hw) return set_router_gemv_bf16_hw_cls(bufs, sizes, fixed_array(0u, 1u, 2u, 0u))
    return bf16 ? set_router_gemv_bf16_cls(bufs, sizes, fixed_array(0u, 1u, 2u, 0u)) : set_router_gemv_cls(bufs, sizes, fixed_array(0u, 1u, 2u, 0u))
}

//! the router GEMV recorded on the stamp `bf16` names
def private router_enc(bf16 : bool; raw; var h; var sc; var pc; groups : int64; hw : bool = false) {
    if (bf16 && hw) {
        enc_router_gemv_bf16_hw_cls(raw, h, sc, pc, groups)
    } elif (bf16) {
        enc_router_gemv_bf16_cls(raw, h, sc, pc, groups)
    } else {
        enc_router_gemv_cls(raw, h, sc, pc, groups)
    }
}

//! the CPU oracle: each row's dot with every expert row, the row under its rms and the norm row where the fused norm is on;
//! the bar is the sum's rounding over dim terms of the same order, the envelope scaling it with the row
def private router_cols_oracle(t : T?; arm : string; got, xh, nh, wdev : array<float>; ncols, ne, dim, obase : int; norm_on : bool; eps : float) {
    let xn <- [for (i in range(ncols * dim)); norm_on ? xh[i] * nh[i % dim] : xh[i]]
    var ref <- dense_ref_rows(wdev, xn, ncols, dim, ne)
    for (c in range(ncols)) {
        var ss = 0.0
        for (i in range(dim)) {
            ss += xh[c * dim + i] * xh[c * dim + i]
        }
        let inv = norm_on ? 1.0 / sqrt(ss / float(dim) + eps) : 1.0
        for (e in range(c * ne, (c + 1) * ne)) {
            ref.want[e] *= inv
            ref.env[e] *= inv
        }
    }
    check(t, "{arm}: the logits vs the CPU oracle", copy_span(got, obase, ncols * ne), ref.want, Bar(kind = BarKind.envelope, rel = 1e-4, abs_floor = 1e-6),
        Shape(row_width = ne), ref.env)
    delete ref
}

//! the router GEMV over `ncols` x rows against the one-row dispatch a row at a time (word for word through `nform_cols_cell`:
//! one kernel body, the same order) and against a CPU oracle of the same dot - the bf16 stamp's weights truncated as the device
//! reads them, and under `norm_on` each row's rms under a norm row, as the gemma-4 MoE router reads its input
def private router_cols_arm(t : T?; ncols : int; norm_on, bf16 : bool; hw : bool = false) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let stamp = bf16 ? (hw ? "bf16 halfword" : "bf16") : "f32"
        let form = "router_gemv {stamp}{norm_on ? " under the fused rms" : ""}"
        let arm = "{form} over {ncols} columns"
        let rail = (bf16 ? (hw ? ensure_router_gemv_bf16_hw_cls() : ensure_router_gemv_bf16_cls()) : ensure_router_gemv_cls())
        if (!rail) {
            t |> skip("{arm}: the class rail declined on this device")
            return
        }
        let dim = hw ? 2049 : 2048   //! the halfword stamp's odd dim: every other row starts mid-word
        let ne = 24
        let obase = 8
        let ncol_max = max(ncols, 8)
        var wh <- hash_fill(ne * dim, 777u, 1000u, 500.0, 1.0)
        var xh <- hash_fill(ncol_max * dim, 31u, 1000u, 500.0, 1.0)
        var nh <- hash_fill(dim, 9u, 1000u, 1000.0, -0.5)
        var wh16 <- pack_bf16(wh)
        var wdev : array<float>   //! the weights as the device reads them: the bf16 stamp's truncated, the f32 stamp's as given
        wdev |> resize(ne * dim)
        for (i in range(ne * dim)) {
            wdev[i] = bf16 ? bf16_value(wh16[i]) : wh[i]
        }
        let w_bytes = bf16 ? long_length(wh16) * 2l : int64(ne * dim) * 4l
        let x_bytes = int64(ncols * dim) * 4l
        let x1_bytes = int64(dim) * 4l
        let n_bytes = int64(dim) * 4l
        let wd = make_device_buf(w_bytes)
        let xd = make_device_buf(x_bytes)
        let xd1 = make_device_buf(x1_bytes)
        let nd = make_device_buf(n_bytes)
        let eps = 1e-6
        let non = norm_on ? 1u : 0u
        unsafe {
            if (bf16) {
                upload_region_at(wd, 0l, addr<uint8 const?>(wh16[0]), w_bytes)
            } else {
                upload_region_at(wd, 0l, addr<uint8 const?>(wh[0]), w_bytes)
            }
            upload_region_at(xd, 0l, addr<uint8 const?>(xh[0]), x_bytes)
            upload_region_at(nd, 0l, addr<uint8 const?>(nh[0]), n_bytes)
        }
        var planes <- nform_cols_cell(t, form, [ncols], ncol_max, [NformPlane(name = "the logits", words = ne, head = obase, approx = !vk_rounds_alike())], 2u,
            $(c : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
                upload_region_at(xd1, 0l, unsafe(addr<uint8 const?>(xh[c * dim])), x1_bytes)
                var sc1 = router_set(bf16, fixed_array(wd, xd1, o.bufs[0], nd), fixed_array(w_bytes, x1_bytes, o.bytes[0], n_bytes), hw)
                var pc1 = GkRouterArgs(ne = uint(ne), dim = uint(dim), woff = 0u, obase = uint(obase), norm_on = non, nwoff = 0u, eps = eps)
                router_enc(bf16, raw, h, sc1, pc1, int64(ne), hw)
            },
            $(nc : int; raw : VkCommandBuffer; var h : VkHaz; o : NformOuts) {
                var sc = router_set(bf16, fixed_array(wd, xd, o.bufs[0], nd), fixed_array(w_bytes, x_bytes, o.bytes[0], n_bytes), hw)
                var pc = GkRouterArgs(ne = uint(ne), dim = uint(dim), woff = 0u, obase = uint(obase), norm_on = non, nwoff = 0u, eps = eps, ncols = uint(nc))
                router_enc_cols(bf16, raw, h, sc, pc, int64(ne), hw)   //! past eight columns, two tiles (the second's `col0` at eight)
            })
        var got <- plane_floats(planes.nf[0])
        router_cols_oracle(t, arm, got, xh, nh, wdev, ncols, ne, dim, obase, norm_on, eps)
        delete got
        delete planes
        delete wh
        delete xh
        delete nh
        delete wh16
        delete wdev
    } else {
        t |> skip("dasVulkan not present")
    }
}

//! the per-layer-embedding branch's f32 act (`PleActF32`, a `GkPleAct` stamp, the f32 projection's x): npos gate rows of ple against the side rows'
//! layer-l slice, position-major rows `all` apart, gelu_tanh(gate) x side against the CPU form at the approx bar; the side read
//! contiguously (as the stride were ple) misses it, the control
[test(description = "PleActF32 computes gelu of the gate times the layer slice of strided side rows within 2e-3 of the CPU form over five positions, the contiguous-read form differing as control")]
def test_vkd_ple_act_f32(t0 : T?) {
    t0 |> run("ple_act_f32: gelu(gate) x the strided side rows == the CPU form") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            verify(ensure_ple_act_f32_cls(), "the ple_act_f32 class rail must engage on a live device")
            let ple = 64
            let nl = 3
            let l = 2
            let npos = 5
            let all = nl * ple
            var gate <- [for (i in range(npos * ple)); 0.21 * float(i % 43) - 4.3]
            var side <- [for (i in range(npos * all)); 0.17 * float(i % 23) - 1.9]
            var want, flat : array<float>
            want |> resize(npos * ple)
            flat |> resize(npos * ple)
            for (p in range(npos)) {
                for (i in range(ple)) {
                    want[p * ple + i] = act_mul_ref(gate[p * ple + i], side[p * all + l * ple + i], true)
                    flat[p * ple + i] = act_mul_ref(gate[p * ple + i], side[l * ple + p * ple + i], true)
                }
            }
            t |> success(mismatch_exact(want, flat) > 0, "ple_act_f32: the strided rows differ from the contiguous read (the control)")
            with_cell_planes() $(var cp : CellPlanes) {
                let pg = cp |> in_(gate)
                let ps = cp |> in_(side)
                let po = cp |> out_(npos * ple)
                var sc = cp |> cls_set(fixed_array(pg, ps, po), @@set_ple_act_f32_cls)
                var pc = GkPleActArgs(nelem = uint(npos * ple), sbase = uint(l * ple), sstride = uint(all), slen = uint(ple))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_ple_act_f32_cls(raw, h, sc, pc, int64((npos * ple + 255) / 256))
                }
                var got <- cp |> plane_run(po)
                check(t, "ple_act_f32", got, want, BAR_APPROX, Shape(row_width = ple))
                delete got
            }
            delete gate
            delete side
            delete want
            delete flat
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the per-layer-embedding projection's per-window f16 panel (`PleBf16Cvt`): bf16 halves widened by their bit shift and stored f16
//! bit for bit the language's half cast of the widened value, a value past the half range saturated, the elements past the count kept
[test(description = "PleBf16Cvt stores each bf16 element as the half of its widened value bit for bit over 1030 elements, saturating past-range values at 65504 and leaving the words past the count untouched")]
def test_vkd_ple_bf16_cvt(t0 : T?) {
    t0 |> run("ple_bf16_cvt: the bf16 rows as f16 == the widened value's half, saturated") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            verify(ensure_ple_bf16_cvt_cls(), "the ple_bf16_cvt class rail must engage on a live device")
            let n = 1030
            var src <- [for (i in range(n)); 0.37 * float(i % 61) - 11.0]
            src[7] = 1.0e6   //! past the half range: saturates at 65504
            src[8] = -1.0e6
            var w16 <- pack_bf16(src)
            var want <- [for (h in w16); float(float16(clamp(bf16_value(h), -65504.0, 65504.0)))]
            with_cell_planes() $(var cp : CellPlanes) {
                let pw = cp |> in_plain(w16)
                let po = cp |> out_words(int64(n + 2) * 2l, 0xFFFFFFFFu)
                var sc = cp |> cls_set(fixed_array(pw, po), @@set_ple_bf16_cvt_cls)
                var pc = gk_f16_rows_args(uint(n))
                cp |> cell_record() $(raw : VkCommandBuffer; var h : VkHaz) {
                    enc_ple_bf16_cvt_cls(raw, h, sc, pc, int64((n / 4 + 255) / 256 + 1))
                }
                var got <- cp |> plane_as(po, type<float16>, n + 2)
                var inscope gotf <- [for (i in range(n)); float(got[i])]
                check_exact(t, "ple_bf16_cvt: every element the widened value's half", gotf, want)
                t |> equal(float(got[7]), 65504.0, "ple_bf16_cvt: a value past the half range saturates")
                var tail <- cp |> plane_as(po, type<uint16>, n + 2)
                t |> success(tail[n] == uint16(0xFFFF) && tail[n + 1] == uint16(0xFFFF), "ple_bf16_cvt: the elements past the count kept (read {tail[n]}, {tail[n + 1]})")
                delete got
                delete tail
            }
            delete src
            delete w16
            delete want
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The router GEMV over 3, 8 and 12 x rows as columns equals the one-row dispatch bit for bit - at the approx bar on a device that rounds a shader at a time - on the f32, bf16 and odd-dim bf16 halfword stamps, with and without fused rms, and the CPU dot within its envelope bar")]
def test_vkd_router_gemv_cols(t0 : T?) {
    t0 |> run("the router GEMV over x rows as columns == the one-row dispatch a row at a time, bit for bit, and the CPU dot") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            router_cols_arm(t, 3, false, true)    // the E-series pre-step projection's stamp
            router_cols_arm(t, 8, false, true)    // ... at the per-row planes' extent
            router_cols_arm(t, 3, false, false)   // the MoE router's stamp
            router_cols_arm(t, 3, true, false)    // ... under the gemma-4 router's fused rms
            router_cols_arm(t, 8, true, false)    // ... at the extent, every partial slot live
            router_cols_arm(t, 12, true, false)   // ... past it, in two column tiles
            router_cols_arm(t, 12, false, true)   // ... the bf16 stamp the same
            router_cols_arm(t, 3, false, true, true)    // the bf16 rows' halfword stamp at an odd dim
            router_cols_arm(t, 12, false, true, true)   // ... past the extent, in two column tiles
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

[test(description = "The resident MoE routing kernels match CPU oracles: the router GEMM at a layer offset, per-row top-k against moe_select_core, the bucket schedule word for word at 20 and 512 experts, and the combine-folded residual step")]
def test_vkd_moe_routing(t0 : T?) {
    t0 |> run("the resident MoE block's routing kernels == the CPU oracles: router GEMM, per-row top-k, the bucket schedule, the combine-folded residual step") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(ensure_router_gemm_cls() && ensure_topk_rows_cls() && ensure_moe_sched_cls() && ensure_cls_ar_comb() && ensure_cls_ar_comb_f16_b()
                    && ensure_cls_ar_comb_rq() && ensure_cls_ar_comb_g4() && ensure_cls_ar_comb_g4_f16_b())) {
                t |> skip("no Vulkan device")
                return
            }
            moe_router_arm(t, MR_NER)
            moe_router_arm(t, 9)   //! fewer rows than the tile's half: the second row of every invocation is guarded off
            moe_topk_rows_arm(t, true, 0.0, MoeGate.softmax, false)
            moe_topk_rows_arm(t, false, 2.5, MoeGate.softmax, false)
            moe_topk_rows_arm(t, false, 0.0, MoeGate.softmax_weight, true)   //! gpt-oss: the biased pick, softmax over the picks
            moe_sched_arm(t)
            t |> success(moe_sched_ensure(512l), "the 512-thread schedule stamp engages")
            moe_sched_arm(t, 512)   //! past 256 experts: the 512-thread stamp, experts past 256 routed
            moe_sched_arm(t, MR_NE, true)   //! the Q8-fed chain's s-only schedule: every bucket a run of 32-row tiles, no m piece
            t |> success(moe_sched_ensure(int64(MR_NE), true) && moe_sched_ensure(512l, true), "the ordered schedule stamps engage")
            moe_sched_arm(t, MR_NE, false, true)   // a bucket's rows in slot-row order: two rounds of 256 slot rows
            moe_sched_arm(t, 512, false, true)     // ... and on the 512-thread stamp
            moe_ar_comb_arm(t, true, true, false)
            moe_ar_comb_arm(t, false, true, false)
            moe_ar_comb_arm(t, false, false, false)
            moe_ar_comb_arm(t, false, false, true)   //! gpt-oss: the down biases under the routing weights
            moe_ar_comb_g4_arm(t)
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the GEMV family's lanes-per-row rule, pinned per (format, row length): the codebook and grid formats
//! take fewer lanes than the k-lattice formats at the same length, the q8 GEMV always the whole subgroup
[test(description = "gemv_lanes_per_row returns the pinned lane split per row length from 768 to 8192: the grid and codebook formats, the k-lattice formats, and q8 always the whole subgroup")]
def test_vkd_gemv_lane_rule(t0 : T?) {
    t0 |> run("gemv_lanes_per_row: the measured lane split per format class and row length") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            // nv4 decodes its nibbles off a sixteen-entry table like iq4nl, and takes the grid split with it (`gemv_grid_fmt`)
            let grid = fixed_array(KqFmt.iq2s, KqFmt.iq2xs, KqFmt.iq2xxs, KqFmt.iq3xxs, KqFmt.iq4xs, KqFmt.iq4nl, KqFmt.iq3s4, KqFmt.nv4)
            let lattice = fixed_array(KqFmt.k2, KqFmt.k3, KqFmt.k4, KqFmt.k5, KqFmt.k6, KqFmt.q40, KqFmt.iq3s)
            //! row length -> (the grid formats' lanes, the k-lattice formats' lanes); 0 = the whole subgroup
            let rows = fixed_array((n = 768l, g = 8u, l = 8u), (n = 1024l, g = 8u, l = 16u), (n = 1536l, g = 8u, l = 16u),
                (n = 2048l, g = 16u, l = 16u), (n = 3072l, g = 16u, l = 16u), (n = 4096l, g = 16u, l = 0u), (n = 8192l, g = 16u, l = 0u))
            for (r in rows) {
                for (f in grid) {
                    t |> equal(gemv_lanes_per_row(int(f), r.n), r.g, "{f} at K {r.n}: a grid format takes {r.g} lanes per row")
                }
                for (f in lattice) {
                    t |> equal(gemv_lanes_per_row(int(f), r.n), r.l, "{f} at K {r.n}: a k-lattice format takes {r.l} lanes per row")
                }
                t |> equal(gemv_lanes_per_row(int(KqFmt.q8), r.n), 0u, "q8 at K {r.n}: the whole subgroup")
            }
        } else {
            t |> skip("dasVulkan not present")
        }
    }
}

//! the fused gate + up GEMV's publish (`KqGemvLeafT.gu_shell`) re-derived on the CPU: each turn's lanes write their rows' dots at their own
//! slots, and subgroup 0's lane j gathers row j off the slot `gemv_lane_row_slot` names - row j's own dots, on the turn that serves it,
//! for every row of the block, at every subgroup width and lanes-per-row split the shell runs; the rows each lane serves are the
//! shell's earlier inline mapping, and the row's own index read as a slot is the control that misses
[test(description = "Re-derived on the CPU, the gate-up shell publish gathers every one of 32 rows exactly once off a slot holding that row at subgroup widths 32 and 64 and every lane split, the row index read as a slot missing")]
def test_vkd_gu_publish_slots(t0 : T?) {
    t0 |> run("gu_shell: the slot each row's dots are gathered from holds that row") <| @(t : T?) {
        for (sgs in fixed_array(32u, 64u)) {
            let nsg = 256u / sgs
            for (lpr in fixed_array(8u, 16u, sgs)) {
                let per_sg = sgs / lpr
                let per_turn = nsg * per_sg
                var gathered, hits : uint[32]
                var flat_misses = 0
                var slab : uint[256]
                var turn = 0u
                while (turn * per_turn < 32u) {
                    for (sg in urange(nsg)) {
                        for (lane in urange(sgs)) {
                            let lr = gemv_lane_row(turn, sg, lane, lpr, sgs, nsg)
                            t |> equal(lr, turn * per_turn + sg * per_sg + lane / lpr, "sgs {int(sgs)} lpr {int(lpr)}: the shell's row mapping")
                            slab[sg * sgs + lane] = lr
                        }
                    }
                    for (j in urange(32u)) {
                        if (j >= turn * per_turn && j < (turn + 1u) * per_turn) {
                            gathered[j] = slab[gemv_lane_row_slot(j, turn, lpr, sgs, nsg)]
                            hits[j]++
                            flat_misses += slab[j] != j ? 1 : 0
                        }
                    }
                    turn++
                }
                for (j in urange(32u)) {
                    t |> equal(hits[j], 1u, "sgs {int(sgs)} lpr {int(lpr)}: row {int(j)} gathered on exactly one turn")
                    t |> equal(gathered[j], j, "sgs {int(sgs)} lpr {int(lpr)}: row {int(j)} gathered off its own lane's slot")
                }
                t |> success(flat_misses > 0, "sgs {int(sgs)} lpr {int(lpr)}: the row's own index read as a slot holds another row (the control)")
            }
        }
    }
}

[test(description = "A staging batch lands five pieces at odd and overlapping offsets byte for byte in one submit, and regions past the staging buffer flush mid-bracket or take the chunked path with every byte landing")]
def test_vkd_upload_batch(t0 : T?) {
    t0 |> run("the staging batch: uploads opened as one batch land in one submit at their offsets, byte for byte, and the batch is closed after") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            let total = 4096l
            let dev = make_device_buf(total)
            var zero : array<uint8>
            zero |> resize(int(total))
            upload_region_at(dev, 0l, unsafe(addr<uint8 const?>(zero[0])), total)
            var want : array<uint8>
            want |> resize(int(total))
            let pieces = fixed_array((off = 0l, n = 96l, seed = 3), (off = 100l, n = 1l, seed = 5), (off = 777l, n = 1001l, seed = 7), (off = 2048l, n = 2048l, seed = 11), (off = 1800l, n = 200l, seed = 13))
            t |> success(!upload_batch_is_open(), "no batch is open before the cell")
            upload_batch_open()
            for (p in pieces) {
                var inscope piece : array<uint8>
                piece |> resize(int(p.n))
                for (i in range64(p.n)) {
                    piece[i] = uint8((i * 31l + int64(p.seed) * 7l) % 256l)
                    want[p.off + i] = piece[i]
                }
                upload_region_at(dev, p.off, unsafe(addr<uint8 const?>(piece[0])), p.n)
            }
            t |> success(upload_batch_is_open(), "the batch stays open across the uploads")
            upload_batch_close()
            t |> success(!upload_batch_is_open(), "the close leaves no batch open")
            var back <- make_host_buf(total, false)
            cmd_one_shot() $(raw; var _h) {
                cmd_copy_range(raw, dev, 0l, back.buf, 0l, total)
            }
            var wrong = 0l
            unsafe {
                let got = reinterpret<uint8?>(back.mapped)
                for (i in range64(total)) {
                    if (got[i] != want[i]) {
                        wrong++
                    }
                }
            }
            t |> equal(wrong, 0l, "every byte of every piece landed at its offset, the later piece over the earlier where they overlap")
            destroy_host_buf(back)
            destroy_device_buf(dev)
        } else {
            t |> skip("no vulkan module")
        }
    }
    t0 |> run("the staging batch past its buffer: regions whose sum exceeds the staging bytes flush mid-bracket, a single region past them lands through the chunked path, and every byte of each lands") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!vk_moe_init()) {
                t |> skip("no Vulkan device")
                return
            }
            let piece_bytes = STAGING_BYTES * 5l / 8l   // three such regions: the second and third each overflow the buffer and flush what sits before them
            let big_bytes = STAGING_BYTES + STAGING_BYTES / 16l   // one region past the buffer: the chunked path, the batch flushed before it
            let total = 3l * piece_bytes
            let dev = make_device_buf(total)
            var want : array<uint8>
            want |> reserve(total)
            want |> resize(total)
            var piece : array<uint8>
            piece |> reserve(big_bytes)
            piece |> resize(big_bytes)
            t |> success(!upload_batch_is_open(), "no batch is open before the cell")
            upload_batch_open()
            for (p in range64(3l)) {
                for (i in range64(piece_bytes)) {
                    piece[i] = uint8((i * 31l + p * 7l + 3l) % 256l)
                    want[p * piece_bytes + i] = piece[i]
                }
                upload_region_at(dev, p * piece_bytes, unsafe(addr<uint8 const?>(piece[0])), piece_bytes)
            }
            let big_off = piece_bytes / 2l
            for (i in range64(big_bytes)) {
                piece[i] = uint8((i * 17l + 11l) % 256l)
                want[big_off + i] = piece[i]
            }
            upload_region_at(dev, big_off, unsafe(addr<uint8 const?>(piece[0])), big_bytes)
            t |> success(upload_batch_is_open(), "the batch stays open across the flushes")
            upload_batch_close()
            t |> success(!upload_batch_is_open(), "the close leaves no batch open")
            var back <- make_host_buf(total, false)
            cmd_one_shot() $(raw; var _h) {
                cmd_copy_range(raw, dev, 0l, back.buf, 0l, total)
            }
            var wrong = 0l
            var first_wrong = -1l
            unsafe {
                let got = reinterpret<uint8?>(back.mapped)
                for (i in range64(total)) {
                    if (got[i] != want[i]) {
                        first_wrong = wrong == 0l ? i : first_wrong
                        wrong++
                    }
                }
            }
            t |> equal(wrong, 0l, "every byte of the three regions and of the oversize region landed at its offset ({wrong} wrong, the first at {first_wrong})")
            destroy_host_buf(back)
            destroy_device_buf(dev)
            delete piece
            delete want
        } else {
            t |> skip("no vulkan module")
        }
    }
}
