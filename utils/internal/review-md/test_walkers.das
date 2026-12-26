options gen2

require dastest/testing_boost public
require strings
require daslib/strings_boost
require daslib/fio
require gate

// End-to-end walker coverage against planted fixture repos, spawned exactly as CI runs
// them: the pilot gate's rejection branches, all.das's rc wiring, main.das's gate-red arm.

def write_at(t : T?; root, rel, text : string) {
    let p = path_join(root, rel)
    let d = dir_name(p)
    if (!empty(d)) {
        mkdir_rec(d)
    }
    t |> success(fwrite(p, text), "wrote {rel}")
}

def run_in(cwd_root : string; args : array<string>) : tuple<rc : int; out : string> {
    let noenv : array<string>
    var out : string
    let rc = run_and_capture(args, cwd_root, noenv, out, 120.0)
    return (rc = rc, out = out)
}

def spawn_at(cwd_root : string; args : array<string>) : tuple<rc : int; out : string> {
    var full : array<string>
    full |> push(walker_self_binary())
    full |> push_from(args)
    return run_in(cwd_root, full)
}

//! "" when the test skipped (not run from the repo root, where `anchor` exists) or has no temp dir
def repo_fixture(t : T?; anchor, prefix : string) : string {
    if (!fexist(path_join(getcwd(), anchor))) {
        t |> skip("not run from the repo root")
        return ""
    }
    let fixture_r = create_temp_directory_result(prefix)
    t |> success(fixture_r is value, "temp fixture dir created")
    return fixture_r is value ? unsafe(fixture_r.value) : ""
}

def make_pilot_fixture(t : T?; tree, root : string) {
    // uppercase on purpose: the green run proves the case-insensitive install scan
    write_at(t, root, "CMakeLists.txt", "INSTALL(FILES src/utils/good-tool/main.das DESTINATION utils/good-tool)\n")
    write_at(t, root, "utils/CMakeLists.txt", "set(DAS_UTILS\n    internal/tidy-tool\n)\nset(DAS_UTILS_SHIPPED_EXES good-tool)\n")
    write_at(t, root, "ci/packaging/packages.py", "DASLANG_TOOLS = [\"good-tool\"]\n")
    write_at(t, root, "utils/good-tool/main.das", "options gen2\n")
    write_at(t, root, "utils/good-tool/README.md", "ships as a prebuilt exe - the DAS_UTILS_SHIPPED_EXES entry\n")
    write_at(t, root, "utils/internal/tidy-tool/main.das", "options gen2\n")
    write_at(t, root, "doc/source/reference/utils/good_tool.rst", "page\n")
    write_at(t, root, "doc/source/reference/utils.rst", "   utils/good_tool.rst\n")
    write_at(t, root, "install/CLAUDE.md", "- `utils/good-tool/` - tool\n- `bin/` - exes (`good-tool.exe`)\n")
    var err : string
    t |> success(copy_file(path_join(tree, "utils/REVIEW.das"), path_join(root, "utils/REVIEW.das"), true, err), "copied the real gate")
}

[test(description = "the utils/ gate is green on a consistent planted tree and fires each of its findings, one per check class, once violations are planted", timeout = 1200)]
def test_pilot_gate_fixtures(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "utils/REVIEW.das", "review_pilot")
    if (empty(fixture)) return
    make_pilot_fixture(t, tree, fixture)

    let green = spawn_at(fixture, [path_join(fixture, "utils/REVIEW.das")])
    t |> equal(0, green.rc, "consistent fixture is green: {green.out}")

    // one violation per check class
    write_at(t, fixture, "utils/internal/Bad_Name/x.txt", "x\n")
    write_at(t, fixture, "utils/rogue-tool/main.das", "options gen2\n")
    write_at(t, fixture, "utils/good-tool/notes.md", "see utils/internal for helpers\n")
    write_at(t, fixture, "utils/CMakeLists.txt", "set(DAS_UTILS\n    internal/tidy-tool\n    good-tool\n)\nset(DAS_UTILS_SHIPPED_EXES good-tool ghost internal/sneak)\n")
    write_at(t, fixture, "ci/packaging/packages.py", "DASLANG_TOOLS = [\"good-tool\", \"phantom\"]\n")
    write_at(t, fixture, "install/CLAUDE.md", "- `utils/good-tool/` - tool\n- `bin/` - exes (`good-tool.exe`, `gone.exe`)\n")

    let red = spawn_at(fixture, [path_join(fixture, "utils/REVIEW.das")])
    t |> equal(1, red.rc, "planted fixture is red")
    for (needle in ["not kebab-case", "has no install rule", "no doc/source/reference/utils/rogue_tool.rst",
                    "no toctree row utils/rogue_tool.rst", "no layout row for external tool utils/rogue-tool/",
                    "references utils/internal", "must record the DAS_UTILS_SHIPPED_EXES decision",
                    "does not name ghost.exe", "`daslang -tool ghost` finds no entry file", "is a path",
                    "is not an external tool directory", "names gone.exe", "DAS_UTILS entry good-tool is not under internal/",
                    "DASLANG_TOOLS does not name ghost", "DASLANG_TOOLS names phantom"]) {
        t |> success(find(red.out, needle) >= 0, "finding fired: {needle}")
    }

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

// The image rail the stamp and tripwire checks read: an IMAGE_VERSION line, two layout
// constants, a layout helper, a `_prepare` one-liner, and the two closure entry points. The
// `PROBE_TAIL` line sits between the one-liner and the next def on purpose - it is outside the
// closure only if a `def ... => expr` window ends on its own header line.
def dasllama_image_text(header_bytes, pad_body, tail : string) : string =>
    "options gen2\n\nlet IMAGE_VERSION = 7\n\nlet IMAGE_PAGE = 16384l\nlet private IMAGE_HEADER_BYTES = {header_bytes}\n\ndef pad_to_page(cur : uint64) : uint64 \{\n    return {pad_body}\n\}\n\ndef private plane_map_prepare() : bool => true\n\nlet PROBE_TAIL = {tail}\n\ndef build_image() \{\n\}\n\ndef parse_image() \{\n\}\n"

// A guarded struct serializer plus the bulk payload form the tripwire check licenses: the
// bulk one writes two fields in the call spelling and carries no verify, and takes an array,
// so it is not a meta serializer.
let DASLLAMA_META_GREEN = "options gen2\n\nstruct Thing \{\n    a : int\n    b : array<int>\n\}\n\ndef private serialize_meta(var arch : Archive; var t : Thing) \{\n    verify(count_meta_fields(t) == 2)\n    serialize(arch, t.a)\n    serialize_pod_array(arch, t.b)\n\}\n\ndef private serialize_bulk(var arch : Archive; var a : array<int>) \{\n    serialize_pod_array(arch, a)\n    serialize_pod_array(arch, a)\n\}\n"

// the same struct serializer with the tripwire dropped - both field writes are call-spelled,
// which the pipe-form-only count missed
let DASLLAMA_META_RED = "options gen2\n\nstruct Thing \{\n    a : int\n    b : array<int>\n\}\n\ndef private serialize_meta(var arch : Archive; var t : Thing) \{\n    serialize(arch, t.a)\n    serialize_pod_array(arch, t.b)\n\}\n"

//! one cm2 batch stamp of the fixture's classes file: `cls` on `base` at BN x BK with its four tile typedefs (a wrong tile is written by hand where a red twin wants one)
//! - `alt` the rest of an alternate's dispatch line
def private vk_stamp(name, cls, base : string; bn, bk : int; unr : int = -1;
                     alt : string = "") : string {
    var s = ("[vk_dispatch(name = \"{name}\", kernel = \"run\"{alt})]\n" +
        "class {cls} : {base} \{\n    override BN = {bn}u\n")
    if (bk != 64) {
        s += "    override BK = {bk}u\n"
    }
    if (unr > 0) {
        s += "    override UNR = {unr}u\n"
    }
    s += "    typedef AT = coopmatWgA_f16_128x{bk}\n    typedef BT = coopmatWgB_f16_{bk}x{bn}\n    typedef ACC = coopmatWgAcc_f16_128x{bn}\n    typedef ACCW = coopmatWgAcc_f32_128x{bn}\n\}\n\n"
    return s
}

//! the family bit of the fixture's knee file, which every
//! rotated-walk alternate of the green classes carries
let VK_ROT_BIT = 1

//! the rotated-walk alternate of the KHR stamp `of`: the same tile
//! under `<stem>_khr_rot_cls`, tied to `of` by the family bit
def private vk_rot_stamp(stem, pfx, of : string) : string =>
    vk_stamp("{stem}_khr_rot_cls", "{pfx}KhrBatchRot", "{pfx}Cm2T", 128, 64, -1,
        ", alt_of = \"{of}\", alt_bit = {VK_ROT_BIT}")

//! a class template whose row stash holds `cap` floats: the slab and
//! its ROW_CAP default, spelled as the slab checks read them
def private row_stash_class(header, cap : string) : string =>
    ("class template {header} \{\n    @workgroup row : float[int(ROW_CAP)]\n" +
        "    @template_constant ROW_CAP : uint = {cap}\n\}\n\n")

//! the engine's cm2 ladder trio `cm2_cls_*`: stamped by `kq_tile_stamp(fmt, CM2_TILE_NONE, ...)` over its `tile_<verb>()` placeholders,
//! the skip list a module `let` of `<fmt>/<tail>` pairs (`skip` its words)
def private vk_live_ladder(skip : string) : string {
    var s = "let private CM2_TILE_TAILS = \"khr_cls cm2e_cls cm2l_cls cm2m_cls cm2s_cls\"\nlet private CM2_TILE_NONE = \"{skip}\"\n\n"
    s += "def cm2_cls_ensure(fmt : int; tc : int64) : bool \{\n    var r = false\n    kq_tile_stamp(fmt, CM2_TILE_NONE, \"batch\", 0, CM2_TILE_TAILS) <| $() \{\n        r = tile_ensure()\n    \}\n    return r\n\}\n\n"
    s += ("def cm2_cls_seat(fmt : int; tc : int64) : int \{\n    var r = 0\n" +
        "    kq_tile_stamp(fmt, CM2_TILE_NONE, \"batch\", 0, CM2_TILE_TAILS) <| $() \{\n" +
        "        r = tile_seat()\n    \}\n    return r\n\}\n\n")
    s += "def cm2_cls_enc(fmt : int; tc : int64) \{\n    kq_tile_stamp(fmt, CM2_TILE_NONE, \"batch\", 0, CM2_TILE_TAILS) <| $() \{\n        tile_enc()\n    \}\n\}\n\n"
    return s
}

//! one class ladder trio (`<prefix>ensure` / `set` / `enc`): stamped by `kq_tile_stamp` over its `tile_<verb>_<tail>` placeholders (with a skip list where `skip` names one), or the hand-written if-ladders the rule bans
def private vk_ladder(prefix, tail : string; stamped : bool; skip : string = "") : string {
    if (!stamped) {
        return "def {prefix}ensure(fmt : int) : bool \{\n    if (fmt == 1) return ensure_kq_batch_k4_{tail}()\n    return ensure_q8_batch_{tail}()\n\}\n\ndef {prefix}set(fmt : int) : int \{\n    if (fmt == 1) return set_kq_batch_k4_{tail}()\n    return set_q8_batch_{tail}()\n\}\n\ndef {prefix}enc(fmt : int) \{\n    if (fmt == 1) \{\n        enc_kq_batch_k4_{tail}()\n    \} else \{\n        enc_q8_batch_{tail}()\n    \}\n\}\n\n"
    }
    let arg = empty(skip) ? "fmt" : "fmt, \"{skip}\""
    return "def {prefix}ensure(fmt : int) : bool \{\n    var r = false\n    kq_tile_stamp({arg}) <| $() \{\n        r = tile_ensure_{tail}()\n    \}\n    return r\n\}\n\ndef {prefix}set(fmt : int) : int \{\n    var r = 0\n    kq_tile_stamp({arg}) <| $() \{\n        r = tile_set_{tail}()\n    \}\n    return r\n\}\n\ndef {prefix}enc(fmt : int) \{\n    kq_tile_stamp({arg}) <| $() \{\n        tile_enc_{tail}()\n    \}\n\}\n\n"
}

//! the discrete file's templates (the shared bodies both discrete
//! homes stamp): the row stashes of ArBase and ArCombG4T, the cm2
//! base with its template constants and the KHR stage, the k4 and q8
//! cm2 templates, one GEMV leaf template. Green: the KHR stage
//! abstract. Red: the KHR stage bodied; the K5 / K6 / K3 / K2 cm2
//! templates `vk_classes_text(true)` stamps (or leaves unstamped)
def private discrete_kernels_text(red : bool) : string {
    var parts <- [
        ("options gen2\n\nrequire spirv/spirv_markers\n\n" +
            "let SCHED_S_ROWS = 32u\nlet SCHED_M_ROWS = 128u\nlet KQ_N_RR = 2\n\n" +
            row_stash_class("ArBase : ResidualT", "8192u") +
            row_stash_class("ArCombG4T : GkMoeCombG4", "8192u")),
        "class template KqCm2BatchT : MoeCmBase \{\n    @template_constant BN : uint = 256u\n    @template_constant BK : uint = 64u\n    @template_constant UNR : uint = 4u\n",
        red ? "    def khr_stage16(blk, e0, sbase : uint) : void \{\n    \}\n\}\n\n" : "    def abstract khr_stage16(blk, e0, sbase : uint) : void\n\}\n\n",
        "class template K4Cm2T : KqCm2BatchT \{\n\}\n\nclass template Q8Cm2T : KqCm2BatchT \{\n\}\n\nclass template K4GemvT : KqGemvLeafT \{\n\}\n\n"]
    if (red) {
        parts |> push("class template K5Cm2T : KqCm2BatchT \{\n\}\n\nclass template K6Cm2T : KqCm2BatchT \{\n\}\n\nclass template K3Cm2T : KqCm2BatchT \{\n\}\n\nclass template K2Cm2T : KqCm2BatchT \{\n\}\n\n")
    }
    return join(parts, "")
}

//! the CUDA home's stamps of every green discrete template, so the
//! shared-template homes check sees both discrete homes stamp each
let CUDA_CLASSES_TEXT = ("options gen2\noptions disable_auto_inline\n\n" +
    "require spirv/spirv_markers\n\n" +
    "class CuArRows : ArBase \{\n\}\n\nclass CuArComb : ArCombG4T \{\n\}\n\n" +
    "class CuK4Khr : K4Cm2T \{\n\}\n\n" +
    "class CuQ8Khr : Q8Cm2T \{\n\}\n\nclass CuK4Gemv : K4GemvT \{\n    override RR = 2\n\}\n")

//! the Vulkan home's class surface over `discrete_kernels_text`'s
//! templates (the schedule widths, the e-column alias roster is the
//! kqformat fixture). Green: the row-slab stamps, one of them a
//! small-slab twin, the GEMV stamp, the inline option, the k4 and
//! q8 khr / m / s stamps (both formats alias the m stamp, so no e
//! stamp), each khr stamp with its rotated-walk alternate, both
//! ladder trios stamped. Red: no inline option; no stamp of K5; a
//! K4 e stamp the aliasing ladder never picks, its A tile and unroll
//! contradicting its BK 32; a K6 whose s stamp steps 32 while the
//! roster aliases it; no m stamp of K3, which sits on the roster; a
//! K2 stepping 64 on both columns off the roster; the khr ladders
//! hand-written, the engine's ladder skipping k5's e tile
def private vk_classes_text(red : bool) : string {
    var parts <- [((red ? "options gen2\n\n" : "options gen2\noptions disable_auto_inline\n\n") +
        "class VkArRows : ArBase \{\n\}\n\n" +
        "class VkArRowsSmall : ArBase \{\n    override ROW_CAP = 2048u\n\}\n\n" +
        "class VkArComb : ArCombG4T \{\n\}\n\n" +
        "class VkK4Gemv : K4GemvT \{\n    override RR = 2\n\}\n\n")]
    parts |> reserve(24)
    for (fmt in fixed_array((stem = "kq_batch_k4", pfx = "K4"), (stem = "q8_batch", pfx = "Q8"))) {
        parts |> push(vk_stamp("{fmt.stem}_khr_cls", "{fmt.pfx}KhrBatch", "{fmt.pfx}Cm2T", 128, 64))
        parts |> push(vk_rot_stamp(fmt.stem, fmt.pfx, "{fmt.stem}_khr_cls"))
        parts |> push(vk_stamp("{fmt.stem}_cm2m_cls", "{fmt.pfx}Cm2MBatch", "{fmt.pfx}Cm2T", 128, 64))
        parts |> push(vk_stamp("{fmt.stem}_cm2s_cls", "{fmt.pfx}Cm2SBatch", "{fmt.pfx}Cm2T", 32, 64))
    }
    if (red) {
        parts |> push("[vk_dispatch(name = \"kq_batch_k4_cm2e_cls\", kernel = \"run\")]\nclass K4Cm2EBatch : K4Cm2T \{\n    override BN = 128u\n    override BK = 32u\n    typedef AT = coopmatWgA_f16_128x64\n    typedef BT = coopmatWgB_f16_32x128\n    typedef ACC = coopmatWgAcc_f16_128x128\n    typedef ACCW = coopmatWgAcc_f32_128x128\n\}\n\n")
        parts |> push(vk_stamp("kq_batch_k6_cm2s_cls", "K6Cm2SBatch", "K6Cm2T", 32, 32, 8))
        parts |> push(vk_stamp("kq_batch_k6_cm2m_cls", "K6Cm2MBatch", "K6Cm2T", 128, 64))
        parts |> push(vk_stamp("kq_batch_k2_cm2s_cls", "K2Cm2SBatch", "K2Cm2T", 32, 64))
        parts |> push(vk_stamp("kq_batch_k2_cm2m_cls", "K2Cm2MBatch", "K2Cm2T", 128, 64))
    }
    parts |> push(vk_ladder("khr_cls_", "khr_cls", !red))
    parts |> push(vk_live_ladder(red ? "k5/cm2e_cls" : ""))
    return join(parts, "")
}

//! the kqformat fixture: three members, one off the discrete homes,
//! and the cm2 e-column aliases
def private kqformat_text(aliases : string) : string =>
    ("options gen2\n\nenum KqFmt : uint8 \{\n    q8\n    k4\n    mlx4\n\}\n\n" +
        "let KQ_CM2E_ALIASES_M = \"{aliases}\"\nlet KQ_DISCRETE_UNSTAMPED = \"mlx4\"\n")

//! the blocks fixture: the one-copy rail's roster of the two stamped
//! members
let DASLLAMA_BLOCKS_GREEN = ("options gen2\n\n" +
    "def rm_dev_serves(f : KqFmt) : bool \{\n" +
    "    return f == KqFmt.q8 || f == KqFmt.k4\n\}\n")

//! the tier's two row-stash constants: the add+rms slab pair's
//! (`dim` its value) and the small-slab twins'
def private gpu_tier_text(dim : string) : string =>
    ("options gen2\n\nlet public RDEC_AR_MAX_DIM = {dim}\n" +
        "let public RDEC_AR_SMALL_DIM = 2_048l\n")

//! the knee file's one line the gate reads: the rotated-walk
//! alternates' bit
let GPU_KNEE_TEXT = "options gen2\n\nlet VK_ALT_KHR_ROT = {VK_ROT_BIT}\n"

let DASLLAMA_MODULE_LIST = ("\"dasllama\", \"dasllama_audio_embedder\", " +
    "\"dasllama_vision_embedder\", \"dasllama_toyfam\", \"dasllama_toyvis\", " +
    "\"dasllama_image\", \"dasllama_meta\", \"dasllama_vulkan_common\", " +
    "\"dasllama_vulkan_classes\", \"dasllama_vulkan_prefill\", \"dasllama_kqformat\", " +
    "\"dasllama_blocks\", \"dasllama_gpu_kernels_discrete\", " +
    "\"dasllama_gpu_kernels_common\", \"dasllama_cuda_classes\", \"dasllama_gpu_tier\", " +
    "\"dasllama_gpu_knee\", \"dasllama_tune_scope\"\n")

//! the one vulkan_boost probe the fixture's tier calls
let VK_BOOST_TEXT = "options gen2\n\ndef public cooperative_matrix_supported(phys : int) : bool \{\n    return true\n\}\n"
//! the green common slab: its roster names the probe the tier calls
let VK_COMMON_GREEN = ("options gen2\n\ndef public vk_ext_roster(phys : int) : array<int> \{\n" +
    "    let has_cm = cooperative_matrix_supported(phys)\n    return <- [has_cm ? 1 : 0]\n\}\n")

//! a probe call plus an extension read outside the roster, which
//! names neither
let VK_COMMON_RED = ("options gen2\n\nlet CM = cooperative_matrix_supported(0)\n" +
    "let MB = device_extension_available(0, \"VK_EXT_memory_budget\")\n\n" +
    "def public vk_ext_roster(phys : int) : array<int> \{\n    return <- [1]\n\}\n")

def make_dasllama_fixture(t : T?; tree, root : string) {
    write_at(t, root, "modules/dasVulkan/daslib/vulkan_boost.das", VK_BOOST_TEXT)
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_vulkan_common.das", VK_COMMON_GREEN)
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_vulkan_classes.das", vk_classes_text(false))
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_gpu_kernels_discrete.das",
        discrete_kernels_text(false))
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_gpu_kernels_common.das",
        "options gen2\n\nrequire spirv/spirv_markers\n")
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_cuda_classes.das", CUDA_CLASSES_TEXT)
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_gpu_tier.das", gpu_tier_text("8_192l"))
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_gpu_knee.das", GPU_KNEE_TEXT)
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_vulkan_prefill.das", "options gen2\n")
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_kqformat.das", kqformat_text("q8 k4"))
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_blocks.das", DASLLAMA_BLOCKS_GREEN)
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama.das", "options gen2\n\ndef covered_fn() \{\n\}\n")
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_audio_embedder.das", "enum AudioKind \{\n    none\n    toyfam\n\}\n")
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_vision_embedder.das", "enum VisionKind \{\n    none\n    toyvis\n\}\n")
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_toyfam.das",
        "struct ToyfamThing \{\n\}\n\ntypedef ToyfamFn = int\n\n"
        + "def set_toyfam_q8(on : bool) \{\n\}\n"
        + "\n[tune_perm(name = \"toyfam\")]\ndef toyfam_gen \{\n\}\n")
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_tune_scope.das", TUNE_SCOPE_GREEN)
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_toyvis.das", "struct ToyvisTower \{\n\}\n")
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_image.das", dasllama_image_text("64l", "cur", "1"))
    write_at(t, root, "modules/dasLLAMA/dasllama/dasllama_meta.das", DASLLAMA_META_GREEN)
    write_at(t, root, "modules/dasLLAMA/.das_module", DASLLAMA_MODULE_LIST)
    write_at(t, root, "modules/dasLLAMA/REVIEW.md", "rules\n")
    write_at(t, root, "modules/dasLLAMA/KERNEL_CENSUS.das", KERNEL_CENSUS_STANDIN)
    write_at(t, root, "tutorials/dasLLAMA/01_demo.das", "covered_fn()\n// prose beside the call stays harmless\n")
    write_at(t, root, "doc/source/reference/tutorials/dasLLAMA_01_demo.rst", "``covered_fn`` narrated\n")
    var err : string
    t |> success(copy_file(path_join(tree, "modules/dasLLAMA/REVIEW.das"), path_join(root, "modules/dasLLAMA/REVIEW.das"), true, err), "copied the real dasllama gate")
}

//! the planted tree's tune scope: it covers the one module whose
//! kernel the green tree tunes
let TUNE_SCOPE_GREEN = ("options gen2\n\n"
    + "[tune_scope(name = \"toy\", covers = \"dasllama_toyfam\")]\n"
    + "struct private ToyTuneScope \{\}\n")

//! the planted tree's kernel census: the real one compiles the
//! engine, and the planted engine is text the gates read, no program
let KERNEL_CENSUS_STANDIN = ("options gen2\n\n"
    + "def check_kernel_census(write : bool; dump : string = \"\") \{\n\}\n")

// The stamp is over the fixture's OWN closure, so the shipped constants cannot match it. The
// re-stamp takes the value the finding itself prints - which is also what proves the finding
// prints a usable one.
def restamp_dasllama_gate(t : T?; root : string) {
    let gate = path_join(root, "modules/dasLLAMA/REVIEW.das")
    let probe = spawn_at(root, [gate])
    t |> equal(1, probe.rc, "the planted closure does not match the shipped stamp: {probe.out}")
    let marker = "IMAGE_LAYOUT_STAMP_HASH = "
    let at = find(probe.out, marker)
    t |> success(at >= 0, "the stamp finding prints the hash to re-stamp with: {probe.out}")
    return if (at < 0)
    let from = at + length(marker)
    let hash = slice(probe.out, from, find(probe.out, "ul", from))
    var lines : array<string>
    for (line in split(fread(gate), "\n")) {
        if (line |> starts_with("let private IMAGE_LAYOUT_STAMP_HASH = ")) {
            lines |> push("let private IMAGE_LAYOUT_STAMP_HASH = {hash}ul")
        } elif (line |> starts_with("let private IMAGE_LAYOUT_STAMP_VERSION = ")) {
            lines |> push("let private IMAGE_LAYOUT_STAMP_VERSION = 7")
        } else {
            lines |> push(line)
        }
    }
    t |> success(fwrite(gate, join(lines, "\n")), "re-stamped the fixture's gate copy")
}

[test(description = "the dasLLAMA gate is green on a covered tree, keeps the image stamp across a CRLF checkout and an out-of-closure line, and fires every stamp, census and family finding once violations are planted", timeout = 1200)]
def test_dasllama_gate_fixtures(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "modules/dasLLAMA/REVIEW.das", "review_dasllama")
    if (empty(fixture)) return
    make_dasllama_fixture(t, tree, fixture)
    restamp_dasllama_gate(t, fixture)
    // the test-root heap gate's clean controls: a root on the
    // persistent heap, a fixture module holding no test
    write_at(t, fixture, "modules/dasLLAMA/tests/test_heaped.das", "options gen2\n"
                                                                 + "options persistent_heap\n\n"
                                                                 + "[test]\ndef test_x(t : T?) \{\n"
                                                                 + "\}\n")
    write_at(t, fixture, "modules/dasLLAMA/tests/_fixture.das", "options gen2\n\ndef helper() \{\n"
                                                              + "\}\n")

    let green = spawn_at(fixture, [path_join(fixture, "modules/dasLLAMA/REVIEW.das")])
    t |> equal(0, green.rc, "covered fixture is green: {green.out}")

    // a line after a `def ... => expr` one-liner is outside the layout closure - the window
    // ends on the header, so the stamp does not move
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_image.das", dasllama_image_text("64l", "cur", "2"))
    let after_tail = spawn_at(fixture, [path_join(fixture, "modules/dasLLAMA/REVIEW.das")])
    t |> equal(0, after_tail.rc, "a line the one-liner's window must not absorb left the stamp alone: {after_tail.out}")

    // the same closure checked out with CRLF line ends stamps as the LF one does
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_image.das", replace(dasllama_image_text("64l", "cur", "2"), "\n", "\r\n"))
    let crlf = spawn_at(fixture, [path_join(fixture, "modules/dasLLAMA/REVIEW.das")])
    t |> equal(0, crlf.rc, "a CRLF checkout of the closure keeps the stamp: {crlf.out}")

    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama.das",
        "options gen2\n\ndef covered_fn() \{\n\}\n\ndef hidden_fn() \{\n\}\n\ndef bound_fn() \{\n\}\n")
    write_at(t, fixture, "tutorials/dasLLAMA/02_demo.das", "// bound_fnx is a different identifier\n// hidden_fn taught only in this comment must not count\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_audio_embedder.das", "enum AudioKind \{\n    none\n    toyfam\n    ghostfam\n\}\n")
    write_at(t, fixture, "modules/dasLLAMA/benchmarks/asr/bench_probe.das", "set_toyfam_q8(true)\nvar fn : ToyfamFn\n")
    write_at(t, fixture, "tutorials/dasLLAMA/03_vis.das", "var tw : ToyvisTower\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_unlisted.das",
        "options gen2\n\n[hint(noalias = a), tuned(fallback = \"plain\")]\n"
        + "def unlisted_gen \{\n\}\n")
    write_at(t, fixture, "modules/dasLLAMA/.das_module",
        ("\"dasllama\", \"dasllama_audio_embedder\", \"dasllama_vision_embedder\", " +
            "\"dasllama_toyfam\", \"dasllama_gone\", \"dasllama_image\", \"dasllama_meta\", " +
            "\"dasllama_vulkan_common\", \"dasllama_vulkan_classes\", " +
            "\"dasllama_vulkan_prefill\", \"dasllama_kqformat\", \"dasllama_blocks\", " +
            "\"dasllama_gpu_kernels_discrete\", \"dasllama_gpu_kernels_common\", " +
            "\"dasllama_cuda_classes\", \"dasllama_gpu_tier\", \"dasllama_gpu_knee\", " +
            "\"dasllama_tune_scope\"\n" +
            "// \"dasllama_toyvis\" commented out must not count\n"))
    // a moved layout constant and a changed layout helper, with the stamp left where it was
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_image.das", dasllama_image_text("128l", "cur + 1ul", "2"))
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_meta.das", DASLLAMA_META_RED)
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_vulkan_classes.das", vk_classes_text(true))
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_gpu_kernels_discrete.das",
        discrete_kernels_text(true))
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_gpu_tier.das", gpu_tier_text("4_096l"))
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_kqformat.das", kqformat_text("q8 k4 k6 k3"))
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_vulkan_common.das", VK_COMMON_RED)
    write_at(t, fixture, "modules/dasLLAMA/harness/hand_probe.das", "options gen2\n\nlet p = vkCreateComputePipelines(dev, null, 1u, addr(cp), null, addr(h))\n")
    // a Metal stamp family whose k9 member lacks a form, a race and
    // a dequant pass its k8 member has
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_metal_prefill.das",
        METAL_FORM_MATRIX_RED)
    write_at(t, fixture, "modules/dasLLAMA/tests/test_heapless.das", "options gen2\n\n[test]\n"
                                                                   + "def test_x(t : T?) \{\n\}\n")

    let red = spawn_at(fixture, [path_join(fixture, "modules/dasLLAMA/REVIEW.das")])
    t |> equal(1, red.rc, "planted fixture is red")
    for (needle in DASLLAMA_RED_NEEDLE_CENSUS) {
        t |> success(find(red.out, needle) >= 0, "finding fired: {needle}")
    }

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

//! two `kq_mm` stamps for k8 (t and th) beside k8's race and dequant
//! builder names, one stamp for k9 and nothing else of k9's
let METAL_FORM_MATRIX_RED = ("options gen2\n\n"
    + "[metal_dispatch(stamp = \"kq_mm:k8:t\", pso = \"g_p\")]\nclass A \{\}\n"
    + "[metal_dispatch(stamp = \"kq_mm:k8:th\", pso = \"g_p\")]\nclass B \{\}\n"
    + "[metal_dispatch(stamp = \"kq_mm:k9:t\", pso = \"g_p\")]\nclass C \{\}\n"
    + "let R = \"kq_mulmm_k8\"\nlet D = \"enc_kq_dq_k8\"\n")

let DASLLAMA_RED_NEEDLE_CENSUS <- [
    "format k9 stamps no kq_mm:th while another format of the family does",
    "format k9 stamps kq_mm twins and races none",
    "format k9 stamps dense twins and has no dev-W dequant pass",
    "dasllama_image.das: the image layout closure changed",
    "dasllama_vulkan_classes.das: a kernel class file declares `options disable_auto_inline`",
    "dasllama_gpu_kernels_discrete.das: khr_stage16 on KqCm2BatchT has a body",
    ("the add+rms row slab pair disagrees: RDEC_AR_MAX_DIM 4096 (dasllama_gpu_tier.das), " +
        "ArBase's ROW_CAP 8192"),
    ("`class template ArCombG4T`'s row stash disagrees with the add+rms slab: " +
        "RDEC_AR_MAX_DIM 4096 (dasllama_gpu_tier.das), the class's ROW_CAP default 8192"),
    "K5Cm2T has no `class K5KhrBatch : K5Cm2T`",
    "K5Cm2T has no `[vk_dispatch(name = \"kq_batch_k5_khr_cls\"` stamp",
    "khr_cls_ensure is not stamped by `kq_tile_stamp` over `tile_ensure_khr_cls(`",
    "khr_cls_set is not stamped by `kq_tile_stamp` over `tile_set_khr_cls(`",
    "khr_cls_enc is not stamped by `kq_tile_stamp` over `tile_enc_khr_cls(`",
    "K5Cm2T has no `class K5Cm2EBatch : K5Cm2T`",
    "K5Cm2T has no `[vk_dispatch(name = \"kq_batch_k5_cm2e_cls\"` stamp",
    "CM2_TILE_NONE skips k5/cm2e_cls while `class template K5Cm2T` sits on the cm2 base",
    "K6Cm2T: KQ_CM2E_ALIASES_M names k6 but its expert column steps k by 32 (its s stamp's BK), not the m stamp's 64",
    "K3Cm2T: KQ_CM2E_ALIASES_M names k3 but the file has no `class K3Cm2MBatch` for its e column to alias",
    "K2Cm2T: its expert column steps k by 64 (its s stamp's BK), so its e stamp is the m stamp byte for byte - k2 joins KQ_CM2E_ALIASES_M",
    "K4Cm2T keeps a `class K4Cm2EBatch` its ladder never picks - k4 aliases the m stamp (KQ_CM2E_ALIASES_M)",
    "kq_batch_k4_cm2e_cls: `typedef AT = coopmatWgA_f16_128x64` at BK 32 BN 128",
    "kq_batch_k4_cm2e_cls: UNR 4 at BK 32 - a stamp's unrolled block is one superblock (256 elements",
    ("dasllama_vulkan_common.das:3: the tier calls cooperative_matrix_supported here, and " +
        "vk_ext_roster (dasllama_vulkan_common.das) does not"),
    ("dasllama_vulkan_common.das:4: the tier reads VK_EXT_memory_budget here, and " +
        "vk_ext_roster (dasllama_vulkan_common.das) does not name it"),
    "hand_probe.das:3: hand-built Vulkan pipeline",
    "dasllama_meta.das:8: hand-listed Archive serializer with 2 field writes",
    "facade def hidden_fn appears in no tutorials/dasLLAMA/*.das",
    "facade def hidden_fn appears in no doc/source/reference/tutorials/dasLLAMA_*.rst",
    "facade def bound_fn appears in no tutorials/dasLLAMA/*.das",
    "bench_probe.das: names set_toyfam_q8, which the dasllama_toyfam family owns",
    "bench_probe.das: names ToyfamFn, which the dasllama_toyfam family owns",
    "03_vis.das: names ToyvisTower, which the dasllama_toyvis family owns",
    "AudioKind arm dasllama_ghostfam has no modules/dasLLAMA/dasllama/dasllama_ghostfam.das",
    "dasllama_unlisted.das: absent from modules/dasLLAMA/.das_module",
    ("dasllama_unlisted.das: `dasllama_unlisted` stamps a tuned kernel and `covers=` in " +
        "modules/dasLLAMA/dasllama/dasllama_tune_scope.das does not list it"),
    "dasllama_toyvis.das: absent from modules/dasLLAMA/.das_module",
    "names dasllama_gone, but no census dir (modules/dasLLAMA/dasllama) holds dasllama_gone.das",
    "test_heapless.das:1: a dastest root with no `options persistent_heap`"]

//! the citation, require-ban and harness-dashv gates on the same planted tree: the green run carries a clean control per gate
//! (every citation form the rule licenses, the tower file on a shape helper, the two decoder files on their containers, a harness
//! tool on the exchange module and one naming the site without dashv), the red run one plant per finding arm
[test(description = "the dasLLAMA gate passes the licensed citations and requires and flags a by-number section citation and each banned tower, decoder or exchange require", timeout = 1200)]
def test_dasllama_cite_require_gates(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "modules/dasLLAMA/REVIEW.das", "review_dasllama_bans")
    if (empty(fixture)) return
    make_dasllama_fixture(t, tree, fixture)
    restamp_dasllama_gate(t, fixture)
    let gate = path_join(fixture, "modules/dasLLAMA/REVIEW.das")

    write_at(t, fixture, "modules/dasLLAMA/ARCHITECTURE_CONTROL.md",
        "a HOW_TO_ADD_A_FORMAT.md step and another folder's modules/dasVulkan/ARCHITECTURE.md " +
        "are cited by name\nthe set is cited as `ARCHITECTURE_GPU.md#gpu-backends`, and " +
        "`ARCHITECTURE_GPU.md` names the document alone\n")
    write_at(t, fixture, "modules/dasLLAMA/harness/cite_ok.das", "options gen2\n\n// ARCHITECTURE_GPU.md#gpu-backends owns the role table\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_tower.das", "options gen2\n\nrequire dasllama/dasllama_asr_types\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_audio_io.das", "options gen2\n\nrequire audio\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_vision_io.das", "options gen2\n\nrequire stbimage\n")
    write_at(t, fixture, "modules/dasLLAMA/.das_module", "\"dasllama_tower\", \"dasllama_audio_io\", \"dasllama_vision_io\", " + DASLLAMA_MODULE_LIST)
    write_at(t, fixture, "modules/dasLLAMA/harness/exchange_ok.das", "options gen2\n\nrequire dashv\nrequire dasllama/dasllama_exchange\n")
    write_at(t, fixture, "modules/dasLLAMA/harness/site_ok.das", "options gen2\n\nlet SITE = \"https://dasllama.io\"\n")
    let green = spawn_at(fixture, [gate])
    t |> equal(0, green.rc, "the licensed citations and requires are green: {green.out}")

    write_at(t, fixture, "modules/dasLLAMA/REVIEW_BARENUM.md", "the tile rule sits in `ARCHITECTURE_GPU_VULKAN.md` 2.2b\n")
    write_at(t, fixture, "modules/dasLLAMA/harness/cite_probe.das", "options gen2\n\n// the tile rule: ARCHITECTURE_GPU_VULKAN.md sec.4\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_tower.das",
        "options gen2\n\nrequire dasllama/dasllama_audio\nrequire dasllama/dasllama_toyfam\nrequire dasllama/dasllama_kokoro\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_audio_probe.das", "options gen2\n\nrequire audio\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_vision_probe.das", "options gen2\n\nrequire stbimage\n")
    write_at(t, fixture, "modules/dasLLAMA/harness/exchange_probe.das", "options gen2\n\nrequire dashv\n\nlet SITE = \"https://dasllama.io/exchange\"\n")
    let red = spawn_at(fixture, [gate])
    t |> equal(1, red.rc, "planted fixture is red")
    let by_number = "cites an architecture section by number - the set is cited by `<doc>.md#<anchor>` (ARCHITECTURE_COMMON.md); name the heading's anchor"
    let tower_ban = "the tower helper file requires no carrier and no family file (ARCHITECTURE_MEDIA.md#tower-audio-charters)"
    for (needle in ["REVIEW_BARENUM.md:1: {by_number}",
                    "cite_probe.das:3: {by_number}",
                    "dasllama_tower.das: requires `dasllama_audio` - {tower_ban}",
                    "dasllama_tower.das: requires `dasllama_toyfam` - {tower_ban}",
                    "dasllama_tower.das: requires `dasllama_kokoro` - {tower_ban}",
                    "dasllama_audio_probe.das: requires `audio` - only dasllama_audio_io.das decodes audio containers (ARCHITECTURE_MEDIA.md#tower-audio-charters)",
                    "dasllama_vision_probe.das: requires `stbimage` - only dasllama_vision_io.das decodes images (ARCHITECTURE_MEDIA.md#tower-audio-charters)",
                    "exchange_probe.das: requires dashv and names dasllama.io - a harness tool " +
                    "reaches the sidecar exchange through dasllama/dasllama_exchange, never with " +
                    "its own HTTP call " +
                    "(ARCHITECTURE_ENGINE_SUPPORT.md#instrumentation-and-support)"]) {
        t |> success(find(red.out, needle) >= 0, "finding fired: {needle}")
    }
    for (quiet in ["ARCHITECTURE_CONTROL.md", "cite_ok.das", "dasllama_audio_io.das:", "dasllama_vision_io.das:", "exchange_ok.das", "site_ok.das"]) {
        t |> success(find(red.out, quiet) < 0, "the control drew no finding beside the plants: {quiet}")
    }

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

//! the shipped toy stamp a race stamp names: the template's three
//! constants, the stamp moving one
let LEG_SHIPPED_STAMPS = ("options gen2\n\nclass template ToyT : GkToy \{\n"
                        + "    @template_constant A : int = 1\n"
    + "    @template_constant B : bool = false   //!< a comment past the value\n"
    + "    @template_constant C : bool = false\n\}\n\n"
    + "class template OtherT : GkToy \{\n\}\n\n"
    + "[metal_dispatch(name = \"enc_toy\", pso = \"g_p\")]\nclass MetalToy : ToyT \{\n"
    + "    override B = true\n\}\n")

let LEG_RACE_GREEN = ("options gen2\n\n//! `MetalToy` with A moved\n"
                    + "[metal_dispatch(name = \"bench_toy_a2\", pso = \"g_b\",\n    tg = 32)]\n"
    + "class BenchToyA2 : ToyT \{\n    override A = 2\n    override B = true\n\}\n\n"
    + "//! a probe naming no shipped stamp\n[metal_dispatch(name = \"probe_toy\", pso = \"g_q\")]\n"
    + "class ProbeToy : ToyT \{\n    override A = 3\n    override C = true\n\}\n")

let LEG_RACE_RED = ("//! `MetalToy` with A moved and C flipped\n"
                  + "[metal_dispatch(name = \"bench_toy_ac\", pso = \"g_b2\")]\n"
    + "class BenchToyAC : ToyT \{\n    override A = 2\n    override B = true\n"
    + "    override C = true\n\}\n\n"
    + "//! `MetalToy` off another template\n"
    + "[metal_dispatch(name = \"bench_toy_other\", pso = \"g_b3\")]\n"
    + "class BenchToyOther : OtherT \{\n\}\n")

let LEG_RESIDENT = ("options gen2\n\nenum private RdecPass \{\n    codec\n    gap\n\{EXTRA\}\}\n\n"
                 + "def private rdec_pass_words(kind : RdecPass) : string \{\n"
                 + "    if (kind == RdecPass.codec) return \"a\"\n"
                 + "    if (kind == RdecPass.gap) return \"b\"\n    return \"\{kind\}\"\n\}\n")

let LEG_TESTS_DOC = ("# tests\n\nArms: `alpha beta-<tag>`.\n\n"
                   + "`test_dummy_cell`, `cell_toy` and `test_dummy_file.das` resolve.\n\n"
    + "`_resident_regions.das` - the cells, by the names the file entries use,\n"
    + "`set_gpu_resident_regions_` a lead line:\n"
    + "- the toy cell (`cell_toy`, a parenthetical): a toy;\n"
    + "- the group cells, on a shape: the inner cell (`cell_inner`), the other\n  (`cell_other`).\n"
    + "\n"
    + "`test_gpu_resident_regions_toy.das` - the toy file: the toy cell and\n"
    + "`a_knob` the group cells.\n")

def private leg_resident(extra : string) : string => replace(LEG_RESIDENT, "\{EXTRA\}", extra)

//! the leg's dasllama gates on one planted tree: the green run
//! carries a clean control per gate (a race stamp one constant off
//! the
//! stamp it names, a probe naming none, a NaN-wide running max, a
//! format-named `load_big`, a worded pass
//! reason, resolving names); the red run one plant per arm
[test(description = "the dasLLAMA leg gates are green on their controls and flag a drifted race stamp, a running max difference, an untyped load, a missing pass arm and a name that resolves to nothing", timeout = 1200)]
def test_dasllama_leg_gates(t : T?) {   // nolint:STYLE038 - one planted tree, read in gate order
    let tree = getcwd()
    let fixture = repo_fixture(t, "modules/dasLLAMA/REVIEW.das", "review_dasllama_leg")
    if (empty(fixture)) return
    make_dasllama_fixture(t, tree, fixture)
    restamp_dasllama_gate(t, fixture)
    let gate = path_join(fixture, "modules/dasLLAMA/REVIEW.das")
    write_at(t, fixture, "modules/dasLLAMA/.das_module",
        "\"dasllama_metal_kernels\", \"dasllama_load\", "
        + "\"dasllama_gpu_resident\", " + DASLLAMA_MODULE_LIST)
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_metal_kernels.das", LEG_SHIPPED_STAMPS)
    write_at(t, fixture, "modules/dasLLAMA/benchmarks/ew/bench_toy.das", LEG_RACE_GREEN)
    write_at(t, fixture, "modules/dasLLAMA/tests/_maxes.das", "options gen2\n\n"
                                                            + "def f(a, b : array<float>) \{\n"
                                                            + "    var m = 0.0\n    var p = 0.0\n"
                                                            + "    for (i in range(length(a))) \{\n"
                                                            + "        m = max(m, "
                                                            + "nan_wide_diff(a[i], b[i]))\n"
                                                            + "        p = max(p, abs(a[i]))\n"
                                                            + "    \}\n\}\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_load.das", "options gen2\n\n"
                                                                      + "def private load_big(m : "
                                                                      + "int; fmt : KqFmt = "
                                                                      + "KqFmt.q8) \{\n\}\n\n"
                                                                      + "def private walk() \{\n"
                                                                      + "    load_big(m, bytes, "
                                                                      + "\"a\", t, 0l, 32l, "
                                                                      + "scratch, 0l, "
                                                                      + "fmt_at(t.w_fmt, l))\n\}\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_gpu_resident.das", leg_resident(""))
    write_at(t, fixture, "modules/dasLLAMA/tests/CLAUDE.md", LEG_TESTS_DOC)
    write_at(t, fixture, "modules/dasLLAMA/tests/_arms.das", "options gen2\n\n"
                                                           + "def test_dummy_cell(t : T?) \{\n"
                                                           + "    if (arm_on(t, \"alpha\")) \{\n"
                                                           + "    \}\n"
                                                           + "    let s = \"arm_on(t, "
                                                           + "\\\"\{tok\}\")\"\n"
                                                           + "    if (arm_on(t, \"beta-\{tag\}\")) "
                                                           + "\{\n    \}\n\}\n\ndef cell_toy() \{\n"
                                                           + "\}\n\ndef cell_inner() \{\n\}\n\n"
                                                           + "def cell_other() \{\n\}\n")
    write_at(t, fixture, "modules/dasLLAMA/tests/test_dummy_file.das", "options gen2\n")
    write_at(t, fixture, "modules/dasLLAMA/tests/test_gpu_resident_regions_toy.das",
        "options gen2\n\ndef run() \{\n    cell_toy(t)\n    cell_inner(t)\n    cell_other(t)\n\}\n")
    let green = spawn_at(fixture, [gate])
    t |> equal(0, green.rc, "the leg gates' controls are green: {green.out}")

    write_at(t, fixture, "modules/dasLLAMA/benchmarks/ew/bench_toy.das",
             LEG_RACE_GREEN + LEG_RACE_RED)
    write_at(t, fixture, "modules/dasLLAMA/tests/_maxes.das", "options gen2\n\n"
                                                            + "def f(a, b : array<float>) \{\n"
                                                            + "    var m = 0.0\n"
                                                            + "    for (i in range(length(a))) \{\n"
                                                            + "        m = max(m, abs(a[i] - "
                                                            + "b[i]))\n    \}\n\}\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_load.das", "options gen2\n\n"
                                                                      + "def private load_big(m : "
                                                                      + "int; fmt : KqFmt = "
                                                                      + "KqFmt.q8) \{\n\}\n\n"
                                                                      + "def private walk() \{\n"
                                                                      + "    load_big(m, bytes, "
                                                                      + "\"a\", t, 0l, 32l, "
                                                                      + "scratch, 0l, "
                                                                      + "fmt_at(t.w_fmt, l))\n"
                                                                      + "    load_big(m, bytes, "
                                                                      + "\"b\", t, f(1, 2), 32l, "
                                                                      + "scratch)\n\}\n")
    write_at(t, fixture, "modules/dasLLAMA/dasllama/dasllama_gpu_resident.das",
        leg_resident("    busy\n"))
    write_at(t, fixture, "modules/dasLLAMA/tests/CLAUDE.md",
        LEG_TESTS_DOC + "\n`test_ghost_cell` and `followup_test_gaps.md`.\n")
    let red = spawn_at(fixture, [gate])
    t |> equal(1, red.rc, "planted fixture is red")
    for (needle in ["bench_toy.das:19: race stamp `BenchToyAC` names `MetalToy` and differs from "
                  + "it in 2 constants (A, C)",
                    "bench_toy.das:27: race stamp `BenchToyOther` names `MetalToy` but does not "
                  + "stamp its template `ToyT`",
                    "_maxes.das:6: a running largest difference `max(m, abs(a - b))`",
                    "dasllama_load.das:8: a `load_big` call with no format",
                    "dasllama_gpu_resident.das:6: `RdecPass.busy` has no arm in `rdec_pass_words`",
                    "CLAUDE.md:16: `test_ghost_cell` names no file and no `def`",
                    "CLAUDE.md:16: names a `followup_*.md` document"]) {
        t |> success(find(red.out, needle) >= 0, "finding fired: {needle}")
    }
    for (quiet in ["BenchToyA2", "ProbeToy",
                   "dasllama_load.das:7",
                   "RdecPass.gap",
                   "`test_dummy_cell` names", "`cell_toy` names", "`test_dummy_file.das` names"]) {
        t |> success(find(red.out, quiet) < 0, "the control drew no finding beside the plants: "
                                             + "{quiet}")
    }

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

//! one planted violation: `from` of the green text of the fixture
//! file `at` becomes `to`, and the gate's finding carries `needle`
struct GatePlant {
    at : tuple<rel : string; text : string>
    from : string
    to : string
    needle : string
}

let DASLLAMA_ENGINE = "modules/dasLLAMA/dasllama"

//! the row-stash plants: a small-slab stamp off the tier's small dim,
//! none at all, no small dim to compare, a stash default off the slab
//! constant, a stash class with no slab, ArBase's slab in a spelling
//! the gate does not read
def private dasllama_slab_plants() : array<GatePlant> {
    let classes = (rel = "{DASLLAMA_ENGINE}/dasllama_vulkan_classes.das",
        text = vk_classes_text(false))
    let discrete = (rel = "{DASLLAMA_ENGINE}/dasllama_gpu_kernels_discrete.das",
        text = discrete_kernels_text(false))
    let tier = (rel = "{DASLLAMA_ENGINE}/dasllama_gpu_tier.das", text = gpu_tier_text("8_192l"))
    let stash = "row stash disagrees with the add+rms slab: RDEC_AR_MAX_DIM 8192"
    return <- [
        GatePlant(at = classes, from = "override ROW_CAP = 2048u", to = "override ROW_CAP = 1024u",
            needle = "a small-slab twin's row stash disagrees: RDEC_AR_SMALL_DIM 2048 " +
            "(dasllama_gpu_tier.das), a stamp's `override ROW_CAP = 1024`"),
        GatePlant(at = classes, from = "    override ROW_CAP = 2048u\n", to = "",
            needle = "dasllama_vulkan_classes.das: no `override ROW_CAP = N` stamp"),
        GatePlant(at = tier, from = "let public RDEC_AR_SMALL_DIM = 2_048l\n", to = "",
            needle = "dasllama_gpu_tier.das: no `let public RDEC_AR_SMALL_DIM = N` line"),
        GatePlant(at = discrete, from = row_stash_class("ArCombG4T : GkMoeCombG4", "8192u"),
            to = row_stash_class("ArCombG4T : GkMoeCombG4", "4096u"),
            needle = "`class template ArCombG4T`'s {stash} (dasllama_gpu_tier.das), " +
            "the class's ROW_CAP default 4096"),
        GatePlant(at = discrete, from = row_stash_class("ArCombG4T : GkMoeCombG4", "8192u"),
            to = "class template ArCombG4T : GkMoeCombG4 \{\n\}\n\n",
            needle = "`class template ArCombG4T`'s {stash} (dasllama_gpu_tier.das), " +
            "the class's ROW_CAP default -1"),
        GatePlant(at = discrete, from = row_stash_class("ArBase : ResidualT", "8192u"),
            to = "class template ArBase : ResidualT \{\n    @workgroup row : float[8192]\n\}\n\n",
            needle = "dasllama_gpu_kernels_discrete.das: no `row : float[int(ROW_CAP)]` member " +
            "with a `@template_constant ROW_CAP : uint = N` inside `class template ArBase`")]
}

//! the rotated-walk alternate plants - no family bit to read, an
//! alternate missing, tied to another stamp, on another bit, no KHR
//! stamp at all
def private dasllama_alt_plants() : array<GatePlant> {
    let classes = (rel = "{DASLLAMA_ENGINE}/dasllama_vulkan_classes.das",
        text = vk_classes_text(false))
    let knee = (rel = "{DASLLAMA_ENGINE}/dasllama_gpu_knee.das", text = GPU_KNEE_TEXT)
    let untied = "has no rotated-walk alternate tied to it"
    let q8_tie = "alt_of = \"q8_batch_khr_cls\", alt_bit = "
    return <- [
        GatePlant(at = knee, from = "let VK_ALT_KHR_ROT = ", to = "let VK_ALT_ROT = ",
            needle = "dasllama_gpu_knee.das: no `let VK_ALT_KHR_ROT = N` line"),
        GatePlant(at = classes, from = vk_rot_stamp("q8_batch", "Q8", "q8_batch_khr_cls"), to = "",
            needle = "q8_batch_khr_cls {untied}"),
        GatePlant(at = classes, from = "alt_of = \"kq_batch_k4_khr_cls\"",
            to = "alt_of = \"q8_batch_khr_cls\"", needle = "kq_batch_k4_khr_cls {untied}"),
        GatePlant(at = classes, from = "{q8_tie}{VK_ROT_BIT}", to = "{q8_tie}{VK_ROT_BIT + 1}",
            needle = "q8_batch_khr_cls {untied} - the `[vk_dispatch]` line of " +
            "`q8_batch_khr_rot_cls` must carry `alt_of = \"q8_batch_khr_cls\"` and " +
            "`alt_bit = {VK_ROT_BIT}` (VK_ALT_KHR_ROT)"),
        GatePlant(at = classes, from = "_khr_cls\"", to = "_khw_cls\"",
            needle = "no `<format>_batch_khr_cls` [vk_dispatch] line")]
}

//! the member plants: a stamped member off the rail's roster, an
//! unstamped one on it, no roster, no enum, a 33rd member
def private dasllama_member_plants() : array<GatePlant> {
    let blocks = (rel = "{DASLLAMA_ENGINE}/dasllama_blocks.das", text = DASLLAMA_BLOCKS_GREEN)
    let formats = (rel = "{DASLLAMA_ENGINE}/dasllama_kqformat.das", text = kqformat_text("q8 k4"))
    let roster = "f == KqFmt.q8 || f == KqFmt.k4"
    let extra = join([for (i in range(30)); "    x{i}\n"], "")
    return <- [
        GatePlant(at = blocks, from = roster, to = "f == KqFmt.q8",
            needle = "rm_dev_serves does not name KqFmt.k4, a member the discrete homes stamp"),
        GatePlant(at = blocks, from = roster, to = "{roster} || f == KqFmt.mlx4",
            needle = ("rm_dev_serves names KqFmt.mlx4, which KQ_DISCRETE_UNSTAMPED " +
                "says no discrete home stamps")),
        GatePlant(at = blocks, from = "def rm_dev_serves(", to = "def rm_dev_reads(",
            needle = "dasllama_blocks.das: no `def rm_dev_serves(` function"),
        GatePlant(at = formats, from = "enum KqFmt", to = "enum KqForm",
            needle = "dasllama_kqformat.das: no `enum KqFmt` block"),
        GatePlant(at = formats, from = "    mlx4\n\}", to = "    mlx4\n{extra}\}",
            needle = "KqFmt has 33 members and a member set holds 32")]
}

//! each plant alone on the green tree at `root`: the gate is red, the
//! plant's finding fires once, and the file gets its green text back
def private fire_plants(t : T?; root, gate : string; plants : array<GatePlant>) {
    for (p in plants) {
        let planted = replace(p.at.text, p.from, p.to)
        t |> success(planted != p.at.text, "the plant changes {p.at.rel}: {p.needle}")
        write_at(t, root, p.at.rel, planted)
        let red = spawn_at(root, [gate])
        t |> equal(1, red.rc, "the plant is red: {p.needle}")
        t |> equal(1, count(red.out, p.needle), "finding fired once: {p.needle}\n{red.out}")
        write_at(t, root, p.at.rel, p.at.text)
    }
}

[test(description = "the dasLLAMA row-stash, rotated-alternate, rail-roster and member-count gates each fire once on their own plant alone, and the covered tree is green before the plants and after them", timeout = 1200)]
def test_dasllama_slab_alt_gates(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "modules/dasLLAMA/REVIEW.das", "review_dasllama_slab")
    if (empty(fixture)) return
    make_dasllama_fixture(t, tree, fixture)
    restamp_dasllama_gate(t, fixture)
    let gate = path_join(fixture, "modules/dasLLAMA/REVIEW.das")
    let green = spawn_at(fixture, [gate])
    t |> equal(0, green.rc, "the covered fixture is green: {green.out}")

    fire_plants(t, fixture, gate, dasllama_slab_plants())
    fire_plants(t, fixture, gate, dasllama_alt_plants())
    fire_plants(t, fixture, gate, dasllama_member_plants())

    let restored = spawn_at(fixture, [gate])
    t |> equal(0, restored.rc, "the covered fixture is green after the plants: {restored.out}")

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

let METAL_SHIM_GREEN = ("namespace das \{\n\n"
    + "    static char * err_text ( NSError * err, Context * ctx ) \{\n"
    + "        const char * msg = err ? err.localizedDescription.UTF8String : nullptr;\n"
    + "        return ctx->allocateString(msg, nullptr);\n    \}\n\n"
    + "    bool dev_unified ( MetalDevice * dev ) \{\n"
    + "        id<MTLDevice> d = (__bridge id<MTLDevice>)(void *) dev;\n"
    + "        return d.hasUnifiedMemory;\n    \}\n\n"
    + "    void * buf_contents ( MetalBuffer * buf ) \{\n        @autoreleasepool \{\n"
    + "            id<MTLBuffer> b = (__bridge id<MTLBuffer>)(void *) buf;\n"
    + "            return b.contents;\n        \}\n    \}\n\n"
    + "    char * compile_text ( NSError * e2, Context * ctx ) \{\n        @autoreleasepool \{\n"
    + "            return err_text(e2, ctx);\n        \}\n    \}\n\n"
    + "    void set_label ( MetalBuffer * buf ) \{\n"
    + "        id<MTLBuffer> b = (__bridge id<MTLBuffer>)(void *) buf;\n"
    + "        b.label = @\"x \{ y\";\n    \}\n\n")

let METAL_SHIM_RED = ("    void * raw_contents ( MetalBuffer * buf ) \{\n"
                    + "        id<MTLBuffer> b = (__bridge id<MTLBuffer>)(void *) buf;\n"
                    + "        return b.contents;   // a read outside the pool\n    \}\n\n"
    + "    NSString * dev_name ( MetalDevice * dev ) \{\n"
    + "        id<MTLDevice> d = (__bridge id<MTLDevice>)(void *) dev;\n        return [d name];\n"
    + "    \}\n\n"
    + "    static const char * leak_text ( NSError * err ) \{\n"
    + "        return err.localizedDescription.UTF8String;\n    \}\n\n"
    + "    void use_leak ( NSError * e ) \{\n        leak_text(e);\n    \}\n\n")

//! the dasMetal gate's shim check on a planted tree: the green run's
//! controls - a scalar getter outside a pool, an object getter inside
//! one, a static helper every call of which sits in a pool, a setter
//! - and the red run's plants: a dot getter and a bracket getter
//! outside a pool, a static helper called outside one
[test(description = "the dasMetal gate flags each Objective-C object read outside an @autoreleasepool in the Metal shim and leaves the pooled controls alone", timeout = 1200)]
def test_dasmetal_gate_fixtures(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "modules/dasMetal/REVIEW.das", "review_dasmetal")
    if (empty(fixture)) return
    write_at(t, fixture, "modules/dasMetal/metal/msl_emit.das", "options gen2\n")
    write_at(t, fixture, "tests/msl/uncategorized_no_aot.das", "options gen2\n")
    write_at(t, fixture, "tests/msl/_fail_closed/README.txt", "fixtures\n")
    write_at(t, fixture, "modules/dasMetal/src/dasMetal.mm", METAL_SHIM_GREEN + "\}\n")
    var err : string
    t |> success(copy_file(path_join(tree, "modules/dasMetal/REVIEW.das"),
        path_join(fixture, "modules/dasMetal/REVIEW.das"), true, err),
        "copied the real dasmetal gate")
    let gate = path_join(fixture, "modules/dasMetal/REVIEW.das")
    let green = spawn_at(fixture, [gate])
    t |> equal(0, green.rc, "the shim's controls are green: {green.out}")

    write_at(t, fixture, "modules/dasMetal/src/dasMetal.mm",
        METAL_SHIM_GREEN + METAL_SHIM_RED + "\}\n")
    let red = spawn_at(fixture, [gate])
    t |> equal(1, red.rc, "planted fixture is red")
    for (needle in ["dasMetal.mm:33: `raw_contents` reads `b.contents` outside an "
                  + "`@autoreleasepool`",
                    "dasMetal.mm:38: `dev_name` reads `d.name` outside an `@autoreleasepool`",
                    "dasMetal.mm:42: `leak_text` reads `err.localizedDescription` outside an "
                  + "`@autoreleasepool`"]) {
        t |> success(find(red.out, needle) >= 0, "finding fired: {needle}")
    }
    for (quiet in ["hasUnifiedMemory", "`buf_contents`", "`err_text`", "label"]) {
        t |> success(find(red.out, quiet) < 0, "the control drew no finding beside the plants: "
                                             + "{quiet}")
    }

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

def make_vulkan_fixture(t : T?; tree, root : string) {
    write_at(t, root, "modules/dasVulkan/daslib/vulkan_toy.das", "options gen2\n")
    write_at(t, root, "modules/dasVulkan/daslib/vulkan_toy_boost.das", "options gen2\n")
    write_at(t, root, "modules/dasVulkan/.das_module",
        "\"vulkan\", \"Module_dasVULKAN\", \"vulkan_toy\", \"vulkan_toy_boost\"\n")
    write_at(t, root, "modules/dasVulkan/REVIEW.md", "rules\n")
    var err : string
    t |> success(copy_file(path_join(tree, "modules/dasVulkan/REVIEW.das"), path_join(root, "modules/dasVulkan/REVIEW.das"), true, err), "copied the real dasvulkan gate")
}

[test(description = "the dasVulkan gate is green on a covered tree and flags a module file missing from .das_module and a listed module with no file, ignoring a commented-out entry", timeout = 1200)]
def test_vulkan_gate_fixtures(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "modules/dasVulkan/REVIEW.das", "review_vulkan")
    if (empty(fixture)) return
    make_vulkan_fixture(t, tree, fixture)

    let green = spawn_at(fixture, [path_join(fixture, "modules/dasVulkan/REVIEW.das")])
    t |> equal(0, green.rc, "covered fixture is green (category + DLL-class tokens ignored): {green.out}")

    write_at(t, fixture, "modules/dasVulkan/daslib/vulkan_unlisted.das", "options gen2\n")
    write_at(t, fixture, "modules/dasVulkan/.das_module",
        "\"vulkan\", \"Module_dasVULKAN\", \"vulkan_toy\", \"vulkan_gone\"\n// \"vulkan_toy_boost\" commented out must not count\n")

    let red = spawn_at(fixture, [path_join(fixture, "modules/dasVulkan/REVIEW.das")])
    t |> equal(1, red.rc, "planted fixture is red")
    for (needle in ["vulkan_unlisted.das: absent from modules/dasVulkan/.das_module",
                    "vulkan_toy_boost.das: absent from modules/dasVulkan/.das_module",
                    "names vulkan_gone, but no census dir (modules/dasVulkan/daslib) holds vulkan_gone.das"]) {
        t |> success(find(red.out, needle) >= 0, "finding fired: {needle}")
    }

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

// Every write here lands in a temp copy: the tracked fixture dir is only ever READ, and the
// name never reaches a traced variable a write line mentions.
let LLVM_TESTS_GREEN = "options gen2\n\nlet private WORK_DEFAULTS = \"tune_defaults\"\n\ndef private copy_one(name, dstdir : string) \{\n    let text = fread(\"\{get_this_module_dir()\}/\{name\}\")\n    fwrite(path_join(dstdir, name), text)\n\}\n\ndef private stage(work : string) \{\n    let dst = path_join(work, WORK_DEFAULTS)\n    mkdir_rec(dst)\n    copy_one(\"arm64.tune-defaults.json\", dst)\n    remove(path_join(dst, \"arm64.tune-defaults.json\"))\n\}\n\ndef private read_tracked() : string \{\n    return fread(\"\{get_this_module_dir()\}/llvm_tune_profiles_defaults/arm64.tune-defaults.json\")\n\}\n"

let LLVM_TOY_EMITTER = "options gen2\n"
let LLVM_PIN_TEST = "tests-cpp/small/test_jit_emitter_pin.cpp"
let LLVM_HASH_FILE = "modules/dasLLVM/daslib/llvm_jit_run.das"
let LLVM_TOY_PIN_TEST = ("static const char * EMITTER_FILES[] = \{\n" +
    "    \"llvm_toy.das\",   // \"llvm_commented.das\" must not count\n\};\n")

let LLVM_TUNE_FILE = "daslib/tune.das"
let LLVM_TOY_TUNE = ("options gen2\nlet private CLONE_CARRIED_ANNOTATIONS = " +
    "fixed_array<string>(\"never_fast_math\", \"hint\")\n")

def reports(t : T?; gate_output, finding : string) {
    t |> success(find(gate_output, finding) >= 0, "finding fired: {finding}\n{gate_output}")
}

def llvm_toy_pin(emitter_text : string) : string =>
    "0x{fnv1a(emitter_text, fnv1a("llvm_toy.das\n", FNV1A_SEED)):x}ul"

let private TOY_MAKER = "src/builtin/module_toy.cpp"
let private TOY_HEADER = "include/daScript/toy.h"

def private toy_maker(names, bind : string) : string => (
    "namespace das \{\n    TypeDeclPtr makeToyFlags() \{\n" +
    "        auto ft = new TypeDecl(Type::tBitfield);\n        ft->argNames = \{ {names} \};\n" +
    "        return ft;\n    \}\n    void bind() \{ {bind} \}\n\}\n")

def private toy_header(second_bit : string) : string => (
    "namespace das \{\n    struct Toy \{\n        union \{\n            struct \{\n" +
    "                bool one : 1;\n{second_bit}" +
    "                bool three : 1;\n            \};\n            uint32_t toyFlags = 0;\n" +
    "        \};\n    \};\n\}\n")

[test(description = "the src/builtin gate is green on a flag list in the order of its C++ bits and red on a missing name, an extra name, a C++ bit in the middle that the list leaves out, a bool or not, or that is padding, a bound list the gate cannot read, a bind to a field with no bits, a list no bind ties to C++ and a tree with no list", timeout = 1200)]
def test_builtin_gate_flag_names(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "src/builtin/REVIEW.das", "review_builtin")
    if (empty(fixture)) return
    var err : string
    t |> success(mkdir_rec(path_join(fixture, "src/builtin")), "fixture folder created")
    for (file in ["REVIEW.das", "review_nttp.das"]) {
        let rel = path_join("src/builtin", file)
        t |> success(copy_file(path_join(tree, rel), path_join(fixture, rel), true, err),
            "copied the real {file}")
    }
    let gate = path_join(fixture, "src/builtin/REVIEW.das")
    let bind = "addFieldEx(offsetof(Toy, toyFlags), makeToyFlags());"
    let names = "\"one\", \"two\", \"three\""
    let bits = toy_header("                bool two : 1;\n")
    write_at(t, fixture, TOY_HEADER, bits)
    write_at(t, fixture, TOY_MAKER, toy_maker(names, bind))
    let git_ok = (run_in(fixture, ["git", "init", "-q"]).rc == 0
        && run_in(fixture, ["git", "add", "-A"]).rc == 0)
    if (!git_ok) {
        t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
        t |> skip("git cannot make a repository here")
        return
    }
    let green = spawn_at(fixture, [gate])
    t |> equal(0, green.rc, "a list in bit order is green: {green.out}")

    let wide = toy_header("                bool two : 1; uint32_t newBit : 1;\n")
    let padded = toy_header("                bool : 1;\n                bool two : 1;\n")
    let unread = replace(toy_maker(names, bind), "Ptr makeToyFlags()", "Ptr makeToyFlags ()")
    let elsewhere = "addFieldEx(offsetof(Toy, noSuchField), makeToyFlags());"
    let plants <- [
        (bits, toy_maker("\"one\", \"three\"", bind),
            "{TOY_MAKER}:2: makeToyFlags calls bit 1 of Toy.toyFlags \"three\", and C++ calls"),
        (bits, toy_maker("{names}, \"four\"", bind),
            "makeToyFlags calls bit 3 of Toy.toyFlags \"four\", and C++ has no such bit"),
        (wide, toy_maker(names, bind),
            "makeToyFlags calls bit 2 of Toy.toyFlags \"three\", and C++ calls it newBit"),
        (padded, toy_maker(names, bind),
            "makeToyFlags calls bit 1 of Toy.toyFlags \"two\", and C++ calls it (unnamed)"),
        (bits, unread,
            "makeToyFlags is bound to Toy.toyFlags, and its flag names cannot be read"),
        (bits, toy_maker(names, elsewhere),
            "makeToyFlags names the bits of Toy.noSuchField, and include/daScript has no such"),
        (bits, toy_maker(names, ""),
            "makeToyFlags lists flag names, and no `offsetof(Type, field), makeToyFlags()` bind"),
        (bits, "namespace das \{\}\n", "the flag-name check compared nothing")
    ]
    for ((header, maker, want) in plants) {
        write_at(t, fixture, TOY_HEADER, header)
        write_at(t, fixture, TOY_MAKER, maker)
        let red = spawn_at(fixture, [gate])
        t |> equal(1, red.rc, "red: {want}")
        t |> success(find(red.out, want) >= 0, "{want}: {red.out}")
        t |> success(find(red.out, "REVIEW.das src/builtin: 1 finding(s)") >= 0,
            "no other finding: {red.out}")
    }
    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

def make_llvm_fixture(t : T?; tree, root : string) {
    write_at(t, root, "modules/dasLLVM/daslib/llvm_toy.das", LLVM_TOY_EMITTER)
    write_at(t, root, LLVM_HASH_FILE,
        "options gen2\nlet LLVM_JIT_EMITTER_HASH : uint64 = {llvm_toy_pin(LLVM_TOY_EMITTER)}\n")
    write_at(t, root, LLVM_PIN_TEST, LLVM_TOY_PIN_TEST)
    write_at(t, root, "modules/dasLLVM/bindings/llvm_toy_bind.das", "options gen2\n")
    write_at(t, root, LLVM_TUNE_FILE, LLVM_TOY_TUNE)
    write_at(t, root, "modules/dasLLVM/.das_module",
        "\"llvm\", \"llvm_toy\", \"llvm_toy_bind\", \"llvm_jit_run\"\n")
    write_at(t, root, "modules/dasLLVM/REVIEW.md", "rules\n")
    write_at(t, root, "modules/dasLLVM/tests/llvm_tune_profiles_defaults/arm64.tune-defaults.json", "\{\}\n")
    write_at(t, root, "modules/dasLLVM/tests/llvm_toy_profiles.das", LLVM_TESTS_GREEN)
    write_at(t, root, "modules/dasLLVM/tests/llvm_toy_laned.das", "options gen2\n[test]\ndef test_toy(t : T?) \{\}\n")
    write_at(t, root, "modules/dasLLVM/CMakeLists.txt",
        "das_lane_dastest_target(run_tests_toy COMMENT \"toy\"\n    JIT_FILES modules/dasLLVM/tests/llvm_toy_laned.das)\n")
    var err : string
    t |> success(copy_file(path_join(tree, "modules/dasLLVM/REVIEW.das"), path_join(root, "modules/dasLLVM/REVIEW.das"), true, err), "copied the real dasllvm gate")
}

[test(description = "the dasLLVM gate is green when tests only read the tracked tune-profile dir and flags each way a write reaches it, plus .das_module drift", timeout = 1200)]
def test_llvm_gate_fixtures(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "modules/dasLLVM/REVIEW.das", "review_llvm")
    if (empty(fixture)) return
    make_llvm_fixture(t, tree, fixture)

    let green = spawn_at(fixture, [path_join(fixture, "modules/dasLLVM/REVIEW.das")])
    t |> equal(0, green.rc, "temp-copy fixture is green (the tracked dir is read, never written): {green.out}")

    // one violation per way a write reaches the tracked dir, one file each so the finding's
    // path names which way fired
    write_at(t, fixture, "modules/dasLLVM/tests/llvm_red_direct.das",
        "options gen2\ndef private plant(body : string) \{\n    fwrite(\"\{get_this_module_dir()\}/llvm_tune_profiles_defaults/x.json\", body)\n\}\n")
    write_at(t, fixture, "modules/dasLLVM/tests/llvm_red_traced.das",
        "options gen2\nlet private TRACKED = \"llvm_tune_profiles_defaults\"\ndef private plant() \{\n    remove(path_join(get_this_module_dir(), TRACKED))\n\}\n")
    write_at(t, fixture, "modules/dasLLVM/tests/llvm_red_helper.das",
        "options gen2\ndef private copy_one(name, dstdir : string) \{\n    fwrite(path_join(dstdir, name), fread(name))\n\}\ndef private plant() \{\n    copy_one(\"x.json\", \"\{get_this_module_dir()\}/llvm_tune_profiles_defaults\")\n\}\n")
    write_at(t, fixture, "modules/dasLLVM/tests/llvm_red_fopen.das",
        "options gen2\ndef private plant() \{\n    fopen(\"\{get_this_module_dir()\}/llvm_tune_profiles_defaults/x.json\", \"wb\") $(f) \{\n    \}\n\}\n")
    write_at(t, fixture, "modules/dasLLVM/tests/llvm_red_unlaned.das", "options gen2\n[test]\ndef test_toy(t : T?) \{\}\n")
    write_at(t, fixture, "modules/dasLLVM/daslib/llvm_unlisted.das", "options gen2\n")
    write_at(t, fixture, "modules/dasLLVM/.das_module",
        "\"llvm\", \"llvm_toy\", \"llvm_gone\"\n// \"llvm_toy_bind\" commented out must not count\n")

    let red = spawn_at(fixture, [path_join(fixture, "modules/dasLLVM/REVIEW.das")])
    t |> equal(1, red.rc, "planted fixture is red")
    let tracked_msg = "writes or removes a path under modules/dasLLVM/tests/llvm_tune_profiles_defaults, which git tracks"
    for (needle in ["llvm_red_direct.das:3: {tracked_msg}",
                    "llvm_red_traced.das:4: {tracked_msg}",
                    "llvm_red_helper.das:6: {tracked_msg}",
                    "llvm_red_fopen.das:3: {tracked_msg}",
                    "modules/dasLLVM/tests/llvm_red_unlaned.das: declares [test] functions, but no das_lane_dastest_target in modules/dasLLVM/CMakeLists.txt names it",
                    "llvm_unlisted.das: absent from modules/dasLLVM/.das_module",
                    "llvm_toy_bind.das: absent from modules/dasLLVM/.das_module",
                    "names llvm_gone, but no census dir (modules/dasLLVM/daslib, modules/dasLLVM/bindings) holds llvm_gone.das"]) {
        t |> success(find(red.out, needle) >= 0, "finding fired: {needle}")
    }

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

[test(description = "the dasLLVM gate reports an annotation the JIT emitter reads by name that a [tune] clone does not carry, keeps one it carries or the clone's own [llvm_code] quiet, and reports a carried list it cannot find", timeout = 1200)]
def test_llvm_gate_clone_carried(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "modules/dasLLVM/REVIEW.das", "review_llvm_carry")
    if (empty(fixture)) return
    make_llvm_fixture(t, tree, fixture)
    let gate = [path_join(fixture, "modules/dasLLVM/REVIEW.das")]
    write_at(t, fixture, "modules/dasLLVM/.das_module",
        "\"llvm\", \"llvm_toy\", \"llvm_toy_bind\", \"llvm_jit_run\", " +
        "\"llvm_jit_reads\"\n")

    let carried_reads = ("options gen2\ndef private reads(fn : FunctionPtr) : bool \{\n" +
        "    return fn.annotations[0].annotation.name == \"never_fast_math\" " +
        "|| fn.annotations[0].annotation.name == \"llvm_code\"\n\}\n")
    write_at(t, fixture, "modules/dasLLVM/daslib/llvm_jit_reads.das", carried_reads)
    let quiet = spawn_at(fixture, gate)
    t |> equal(0, quiet.rc,
        "a carried name and the clone's own [llvm_code] read are quiet: {quiet.out}")

    write_at(t, fixture, "modules/dasLLVM/daslib/llvm_jit_reads.das", carried_reads +
        "def private reads_toy(fn : FunctionPtr) : bool \{\n" +
        "    return fn.annotations[0].annotation.name == \"toy_flag\"\n\}\n")
    let lacking = spawn_at(fixture, gate)
    t |> equal(1, lacking.rc, "a read the carried list lacks is red")
    reports(t, lacking.out,
        "llvm_jit_reads.das:6: the emitter reads the function annotation `toy_flag`, " +
        "and CLONE_CARRIED_ANNOTATIONS ({LLVM_TUNE_FILE}) lacks it")

    write_at(t, fixture, "modules/dasLLVM/daslib/llvm_jit_reads.das", carried_reads)
    write_at(t, fixture, LLVM_TUNE_FILE, "options gen2\n")
    let listless = spawn_at(fixture, gate)
    t |> equal(1, listless.rc, "a missing carried list is red")
    reports(t, listless.out,
        "{LLVM_TUNE_FILE}: CLONE_CARRIED_ANNOTATIONS is not where the gate reads it")

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

[test(description = "the dasLLVM gate reports an emitter pin that no longer matches the sources with the value to set, a listed source that is gone, a missing pin constant and a missing file list", timeout = 1200)]
def test_llvm_gate_emitter_pin(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "modules/dasLLVM/REVIEW.das", "review_llvm_pin")
    if (empty(fixture)) return
    make_llvm_fixture(t, tree, fixture)
    let gate = [path_join(fixture, "modules/dasLLVM/REVIEW.das")]

    let crlf = "options gen2\r\n"
    write_at(t, fixture, "modules/dasLLVM/daslib/llvm_toy.das", crlf)
    let same = spawn_at(fixture, gate)
    t |> equal(0, same.rc, "a CRLF checkout of the same source keeps the pin: {same.out}")

    let changed = "options gen2\nlet CHANGED = 1\n"
    write_at(t, fixture, "modules/dasLLVM/daslib/llvm_toy.das", changed)
    let stale = spawn_at(fixture, gate)
    t |> equal(1, stale.rc, "a changed emitter source is red")
    reports(t, stale.out, "{LLVM_HASH_FILE}:2: the JIT emitter sources changed")
    reports(t, stale.out, "set LLVM_JIT_EMITTER_HASH = {llvm_toy_pin(changed)}")

    write_at(t, fixture, LLVM_PIN_TEST, "static const char * EMITTER_FILES[] = \{\n" +
        "    \"llvm_toy.das\",\n    \"llvm_gone.das\",\n\};\n")
    let gone = spawn_at(fixture, gate)
    t |> equal(1, gone.rc, "a listed source that does not exist is red")
    reports(t, gone.out, "{LLVM_PIN_TEST}:3: EMITTER_FILES names llvm_gone.das, " +
        "and modules/dasLLVM/daslib/llvm_gone.das does not exist")
    t |> success(find(gone.out, "set LLVM_JIT_EMITTER_HASH") < 0,
        "no value is offered over a partial file set: {gone.out}")

    write_at(t, fixture, LLVM_PIN_TEST, LLVM_TOY_PIN_TEST)
    write_at(t, fixture, LLVM_HASH_FILE, "options gen2\n")
    let unpinned = spawn_at(fixture, gate)
    t |> equal(1, unpinned.rc, "a missing pin constant is red")
    reports(t, unpinned.out,
        "{LLVM_HASH_FILE}: the pin constant `let LLVM_JIT_EMITTER_HASH` is missing")

    write_at(t, fixture, LLVM_PIN_TEST, "// no list\n")
    let listless = spawn_at(fixture, gate)
    t |> equal(1, listless.rc, "a pin test with no file list is red")
    reports(t, listless.out,
        "{LLVM_PIN_TEST}: the emitter file list is not where the pin gate reads it")

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

def make_server_fixture(t : T?; tree, root : string) {
    write_at(t, root, "utils/dasllama-server/openai_server.das",
        "options gen2\n\nclass X \{\n    def onInit \{\n        GET(\"/v1/models\") <| $() \{\n        \}\n        POST(\"/gc\") <| $() \{\n        \}\n        STREAM(\"/sse\") <| $() \{\n        \}\n        ANY(\"*\") <| $() \{\n        \}\n    \}\n\}\n")
    // the flag check's inputs: one documented server flag, and the CLI's structs empty
    write_at(t, root, "utils/dasllama-server/main.das",
        "options gen2\nrequire hv\n\n[CommandLineArgs]\nstruct ServerArgs \{\n    @clarg_doc = \"Listen port\"\n    port : int\n\}\n")
    write_at(t, root, "utils/dasllama-server/cli_args.das",
        "options gen2\nmodule cli_args shared\nrequire daslib/clargs\n" +
        "[CommandLineArgs]\nstruct CommonArgs \{\n\}\n[CommandLineArgs]\nstruct SamplerArgs \{\n\}\n[CommandLineArgs]\nstruct PlayArgs \{\n\}\n" +
        "[CommandLineArgs]\nstruct CompleteArgs \{\n\}\n[CommandLineArgs]\nstruct ChatArgs \{\n\}\n[CommandLineArgs]\nstruct TranscribeArgs \{\n\}\n" +
        "[CommandLineArgs]\nstruct SpeakArgs \{\n\}\n[CommandLineArgs]\nstruct TalkArgs \{\n\}\n[CommandLineArgs]\nstruct EmbedArgs \{\n\}\n" +
        "[CommandLineArgs]\nstruct TokenizeArgs \{\n\}\n[CommandLineArgs]\nstruct BenchArgs \{\n\}\n")
    write_at(t, root, "doc/source/reference/utils/dasllama_cli.rst", "the CLI page\n")
    write_at(t, root, "utils/dasllama-server/README.md", "routes: `/v1/models` and `/gc` and `/sse`; flags: `--port`\n")
    write_at(t, root, "doc/source/reference/utils/dasllama_server.rst", "``/v1/models`` and ``/gc`` and ``/sse``; ``--port``\n")
    write_at(t, root, "utils/dasllama-server/control.html", "<script>fetch(\"/gc\")</script>\n")
    // the license check's inputs: the core CMakeLists with a doc-root notice install spelled
    // bare and one through PROJECT_SOURCE_DIR, a module main.das requires (`hv` -> modules/dasHV)
    // installing one through a DAS_*_DIR variable with a RENAME, a module nothing requires whose
    // notice the bundle does not owe, and the package rows that mirror the three owed ones
    write_at(t, root, "CMakeLists.txt", "install(FILES LICENSE $\{PROJECT_SOURCE_DIR\}/THIRD_PARTY_NOTICES.md DESTINATION $\{DAS_INSTALL_DOCDIR\})\n")
    write_at(t, root, "modules/dasHV/CMakeLists.txt", "install(FILES $\{DAS_HV_DIR\}/HV.LICENSE\n    DESTINATION $\{DAS_INSTALL_DOCDIR\} RENAME HV.LICENSE)\n")
    write_at(t, root, "modules/dasGlfw/CMakeLists.txt", "install(FILES $\{DAS_GLFW_DIR\}/GLFW.LICENSE DESTINATION $\{DAS_INSTALL_DOCDIR\})\n")
    write_at(t, root, "utils/dasllama-server/.das_package",
        "release_include_from(\"LICENSE\", \"licenses/LICENSE\")\nrelease_include_from(\"THIRD_PARTY_NOTICES.md\", \"licenses/THIRD_PARTY_NOTICES.md\")\nrelease_include_from(\"modules/dasHV/HV.LICENSE\", \"licenses/HV.LICENSE\")\n")
    var err : string
    t |> success(copy_file(path_join(tree, "utils/dasllama-server/REVIEW.das"), path_join(root, "utils/dasllama-server/REVIEW.das"), true, err), "copied the real server gate")
}

[test(description = "the dasllama-server gate is green on a consistent tree and flags route, flag and license-notice drift in each direction", timeout = 1200)]
def test_server_gate_fixtures(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "utils/dasllama-server/REVIEW.das", "review_server")
    if (empty(fixture)) return
    make_server_fixture(t, tree, fixture)

    let green = spawn_at(fixture, [path_join(fixture, "utils/dasllama-server/REVIEW.das")])
    t |> equal(0, green.rc, "consistent fixture is green: {green.out}")

    // one violation per direction - the needle list is the census
    write_at(t, fixture, "utils/dasllama-server/openai_server.das",
        "options gen2\n\nclass X \{\n    def onInit \{\n        GET(\"/v1/models\") <| $() \{\n        \}\n        POST(\"/gc\") <| $() \{\n        \}\n        STREAM(\"/sse\") <| $() \{\n        \}\n        POST(\"/vad\") <| $() \{\n        \}\n        ANY(\"/anyroute\") <| $() \{\n        \}\n        ANY(\"*\") <| $() \{\n        \}\n    \}\n\}\n")
    write_at(t, fixture, "utils/dasllama-server/README.md", "routes: `/v1/models` and `/gc` and `/sse` and `/dead`; flags: `--port`\n")
    write_at(t, fixture, "doc/source/reference/utils/dasllama_server.rst", "``/v1/models`` and ``/gc`` and ``/sse`` and ``/rstdead``\n")
    write_at(t, fixture, "utils/dasllama-server/control.html", "<script>fetch(\"/gc\");fetch(\"/nope\")</script>\n")
    // a second server flag with no help string, and the rst page losing the first
    // main.das now requires a daslang-only module (`audio/audio_boost` -> modules/dasAudio) whose
    // notice install names a variable the gate cannot resolve; the package loses the LICENSE row,
    // comments the HV row out, and gains one no install rule backs
    write_at(t, fixture, "utils/dasllama-server/main.das",
        "options gen2\nrequire hv\nrequire audio/audio_boost\n\n[CommandLineArgs]\nstruct ServerArgs \{\n    @clarg_doc = \"Listen port\"\n    port : int\n\n    @clarg_name = \"show-help\"\n    help : bool\n\}\n")
    write_at(t, fixture, "modules/dasAudio/CMakeLists.txt",
        "install(FILES $\{miniaudio_SOURCE_DIR\}/LICENSE DESTINATION $\{DAS_INSTALL_DOCDIR\} RENAME MINIAUDIO.LICENSE)\n")
    write_at(t, fixture, "utils/dasllama-server/.das_package",
        "release_include_from(\"THIRD_PARTY_NOTICES.md\", \"licenses/THIRD_PARTY_NOTICES.md\")\n// release_include_from(\"modules/dasHV/HV.LICENSE\", \"licenses/HV.LICENSE\")\nrelease_include_from(\"modules/dasHV/BOGUS.LICENSE\", \"licenses/BOGUS.LICENSE\")\n")

    let red = spawn_at(fixture, [path_join(fixture, "utils/dasllama-server/REVIEW.das")])
    t |> equal(1, red.rc, "planted fixture is red")
    for (needle in ["the bundle carries no licenses/LICENSE, which CMakeLists.txt installs at the SDK doc root - add release_include_from(\"LICENSE\", \"licenses/LICENSE\")",
                    "the bundle carries no licenses/HV.LICENSE, which modules/dasHV/CMakeLists.txt installs at the SDK doc root",
                    "release_include_from(\"modules/dasHV/BOGUS.LICENSE\", \"licenses/BOGUS.LICENSE\") ships a notice no doc-root install rule",
                    "modules/dasAudio/CMakeLists.txt: doc-root install source `$\{miniaudio_SOURCE_DIR\}/LICENSE` names a variable this gate cannot resolve",
                    "served route /vad has no `/vad` mention",
                    "served route /vad has no ``/vad`` mention",
                    "served route /anyroute has no `/anyroute` mention",
                    "README.md: documents route /dead, which the server does not register",
                    "dasllama_server.rst: documents route /rstdead, which the server does not register",
                    "the control page consumes route /nope, which the server does not register",
                    "flag --port of ServerArgs (utils/dasllama-server/main.das) has no ``--port`` mention",
                    "flag --help of ServerArgs has no @clarg_doc",
                    "flag --help of ServerArgs (utils/dasllama-server/main.das) has no `--help` mention"]) {
        t |> success(find(red.out, needle) >= 0, "finding fired: {needle}")
    }

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

[test(description = "all.das turns red on an orphan or a red gate, and main.das blocks its listing on a red gate unless --list-only, never bypassing a changed orphan gate or a changed file with no checklist above it", timeout = 1200)]
def test_all_and_main_walker_wiring(t : T?) {
    let tree = getcwd()
    let all_das = path_join(tree, "utils/internal/review-md/all.das")
    let main_das = path_join(tree, "utils/internal/review-md/main.das")
    let fixture = repo_fixture(t, "utils/internal/review-md/all.das", "review_walk")
    if (empty(fixture)) return
    let git = run_in(fixture, ["git", "init", "-q"])
    if (git.rc != 0) {
        t |> skip("git init unavailable: {git.out}")
        return
    }
    let green_gate = "options gen2\n\n[export]\ndef main() : int \{\n    return 0\n\}\n"
    let red_gate = "options gen2\n\n[export]\ndef main() : int \{\n    return 1\n\}\n"
    write_at(t, fixture, "a/REVIEW.md", "rules\n")
    write_at(t, fixture, "a/REVIEW.das", green_gate)

    let ok = spawn_at(fixture, [all_das])
    t |> equal(0, ok.rc, "green tree passes: {ok.out}")
    t |> success(find(ok.out, "1 gate(s), 0 red, 0 orphan(s)") >= 0, "summary line printed")

    write_at(t, fixture, "b/REVIEW.das", green_gate)   // gate with no checklist
    let orphaned = spawn_at(fixture, [all_das])
    t |> equal(1, orphaned.rc, "orphan turns the walk red")
    t |> success(find(orphaned.out, "b/REVIEW.das: REVIEW.das without a sibling REVIEW.md") >= 0, "orphan named")

    write_at(t, fixture, "a/REVIEW.das", red_gate)
    let failing = spawn_at(fixture, [all_das])
    t |> equal(1, failing.rc, "red gate turns the walk red")
    t |> success(find(failing.out, "1 red") >= 0, "red count in summary")

    // main.das: positional changed path, gate red -> exit 1 and no listing
    let gated = spawn_at(fixture, [main_das, "--", "a/x.das"])
    t |> equal(1, gated.rc, "red gate blocks the listing")
    t |> success(find(gated.out, "gate(s) red") >= 0, "fail-fix message printed")

    let listed = spawn_at(fixture, [main_das, "--", "a/x.das", "--list-only"])
    t |> equal(0, listed.rc, "--list-only ignores the red gate")
    t |> success(find(listed.out, "a/REVIEW.md") >= 0, "checklist listed")

    write_at(t, fixture, "a/REVIEW.das", green_gate)
    let clean = spawn_at(fixture, [main_das, "--", "a/x.das"])
    t |> equal(0, clean.rc, "green gate lets the listing through")
    t |> success(find(clean.out, "a/REVIEW.md") >= 0, "checklist listed after green gate")

    let unbound = spawn_at(fixture, [main_das, "--", "c/x.das", "--list-only"])
    t |> equal(1, unbound.rc, "a changed file no checklist binds fails the walk: {unbound.out}")
    t |> success(find(unbound.out, "no REVIEW.md above any of the 1 changed") >= 0, "said so")

    // a changed orphan REVIEW.das is a structural defect — red even under --list-only
    let orphan_hit = spawn_at(fixture, [main_das, "--", "b/REVIEW.das"])
    t |> equal(1, orphan_hit.rc, "changed orphan gate fails the walk")
    t |> success(find(orphan_hit.out, "without a sibling REVIEW.md") >= 0, "orphan named by main.das")
    let orphan_list = spawn_at(fixture, [main_das, "--", "b/REVIEW.das", "--list-only"])
    t |> equal(1, orphan_list.rc, "--list-only does not bypass the orphan check")

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

[test(description = "main.das and all.das fail outside a repository and where git names a root they cannot open, and name that root", timeout = 1200)]
def test_walkers_need_an_openable_root(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "utils/internal/review-md/all.das", "review_root_gone")
    return if (empty(fixture))
    let walks <- [["{tree}/utils/internal/review-md/main.das", "--", "a/x.das"],
        ["{tree}/utils/internal/review-md/all.das"]]
    for (walk in walks) {
        let outside = spawn_at(fixture, walk)
        t |> equal(1, outside.rc, "outside a repository: {outside.out}")
        t |> success(find(outside.out, "review-md: not inside a git repository") >= 0, outside.out)
    }
    let gone = to_generic_path(path_join(fixture, "gone"))
    t |> equal(0, run_in(fixture, ["git", "init", "-q"]).rc, "fixture is a repository")
    t |> equal(0, run_in(fixture, ["git", "config", "core.worktree", gone]).rc, "its root is gone")
    for (walk in walks) {
        let blind = spawn_at(fixture, walk)
        t |> equal(1, blind.rc, "a root that does not open: {blind.out}")
        t |> success(find(blind.out, "review-md: git names ") >= 0
            && find(blind.out, "/gone as the repository root") >= 0, "it is named: {blind.out}")
    }
    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

// The repo-root gate: shared module names over git's tracked list. The fixture is its own
// repository, so tracked / untracked is decided the way the real tree decides it.
def make_root_gate_fixture(t : T?; tree, root : string) {
    write_at(t, root, "REVIEW_COMMON.md", "contract\n")
    write_at(t, root, "CMakeLists.txt", "project(fixture)\n")
    write_at(t, root, "a/solo.das", "options gen2\nmodule solo shared public\n")
    write_at(t, root, "a/plain.das", "options gen2\nmodule dup public\n")
    write_at(t, root, "b/plain2.das", "options gen2\nmodule dup public\n")
    write_at(t, root, "b/bare.das", "options gen2\nmodule x\n")
    write_at(t, root, "b/nomod.das", "options gen2\n[export]\ndef main \{\n\}\n")
    // the tolerated pair, at the paths the gate's rows name
    write_at(t, root, "tests/module_tests/_modules/conflict/pkgA/foo.das", "options gen2\nmodule foo shared public\n")
    write_at(t, root, "tests/module_tests/_modules/conflict/pkgB/foo.das", "options gen2\nmodule foo shared public\n")
    var err : string
    t |> success(copy_file(path_join(tree, "REVIEW.das"), path_join(root, "REVIEW.das"), true, err), "copied the real gate")
    t |> equal(0, run_in(root, ["git", "init", "-q"]).rc, "fixture is a repository")
    t |> equal(0, run_in(root, ["git", "add", "-A"]).rc, "fixture files are tracked")
}

[test(description = "the root gate flags a shared module name two tracked files declare, each naming the other, ignores an untracked duplicate and a tolerated pair, and refuses to run from a subfolder", timeout = 1200)]
def test_root_gate_fixtures(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "REVIEW.das", "review_root")
    if (empty(fixture)) return
    make_root_gate_fixture(t, tree, fixture)
    let gate = path_join(fixture, "REVIEW.das")

    let green = spawn_at(fixture, [gate])
    t |> equal(0, green.rc, "one shared name per file, a non-shared twin, a bare module, a module-less file and the tolerated pair are green: {green.out}")

    // an untracked second declaration is not the tree's yet
    write_at(t, fixture, "c/y.das", "options gen2\nmodule solo shared public\n")
    let untracked = spawn_at(fixture, [gate])
    t |> equal(0, untracked.rc, "an untracked file is outside the check: {untracked.out}")

    // tracked, it is a finding on both files, each naming the other
    t |> equal(0, run_in(fixture, ["git", "add", "c/y.das"]).rc, "planted file tracked")
    let red = spawn_at(fixture, [gate])
    t |> equal(1, red.rc, "a tracked second declaration is red")
    t |> success(find(red.out, "c/y.das:2: shared module `solo` is also declared by a/solo.das:2") >= 0, "the plant names the original: {red.out}")
    t |> success(find(red.out, "a/solo.das:2: shared module `solo` is also declared by c/y.das:2") >= 0, "the original names the plant: {red.out}")

    // a third declaration of a tolerated name is not covered by the pair's rows
    t |> equal(0, run_in(fixture, ["git", "rm", "-q", "--cached", "c/y.das"]).rc, "plant untracked again")
    write_at(t, fixture, "c/foo.das", "options gen2\nmodule foo shared public\n")
    t |> equal(0, run_in(fixture, ["git", "add", "c/foo.das"]).rc, "third foo tracked")
    let third = spawn_at(fixture, [gate])
    t |> equal(1, third.rc, "a third declaration of a tolerated name is red")
    t |> success(find(third.out, "c/foo.das:2: shared module `foo`") >= 0, "the third foo is named: {third.out}")

    t |> equal(0, run_in(fixture, ["git", "rm", "-q", "--cached", "c/foo.das"]).rc, "third foo untracked again")

    // outside the repo root the gate refuses rather than scanning nothing
    let elsewhere = spawn_at(path_join(fixture, "a"), [gate])
    t |> equal(2, elsewhere.rc, "run from a subfolder is a usage error: {elsewhere.out}")

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

[test(description = "the root gate passes a CMake URL download with a positive literal INACTIVITY_TIMEOUT and flags a missing, zero, variable or valueless one at its own line", timeout = 1200)]
def test_root_gate_download_timeouts(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "REVIEW.das", "review_root_dl")
    if (empty(fixture)) return
    make_root_gate_fixture(t, tree, fixture)
    let gate = path_join(fixture, "REVIEW.das")

    // a URL download with a positive literal INACTIVITY_TIMEOUT is green, and so is every call that downloads nothing
    write_at(t, fixture, "ext/dl_ok.cmake", "ExternalProject_Add(ok_a URL https://x INACTIVITY_TIMEOUT 60)\nFetchContent_Declare(ok_b URL https://x https://y INACTIVITY_TIMEOUT 60)\nfile(DOWNLOAD https://x out INACTIVITY_TIMEOUT 60 STATUS s)\nExternalProject_Add(ok_c SOURCE_DIR d)\nFetchContent_Declare(ok_d GIT_REPOSITORY r)\nfile(GLOB g *)\nfile()\n# ExternalProject_Add(ok_e URL https://x)\n")
    t |> equal(0, run_in(fixture, ["git", "add", "ext/dl_ok.cmake"]).rc, "timed downloads tracked")
    let timed = spawn_at(fixture, [gate])
    t |> equal(0, timed.rc, "timed downloads and non-downloads are green: {timed.out}")

    // no timeout, a zero, a variable, a keyword with no value, and a lowercase command are each red at their own line
    write_at(t, fixture, "ext/dl.cmake", "ExternalProject_Add(dl_a URL https://x)\nFetchContent_Declare(dl_b URL https://x https://y)\nfile(download https://x out)\nExternalProject_Add(dl_c URL https://x INACTIVITY_TIMEOUT 0)\nFetchContent_Declare(dl_d URL https://x INACTIVITY_TIMEOUT $\{T\})\nExternalProject_Add(dl_e URL https://x INACTIVITY_TIMEOUT)\nfetchcontent_declare (dl_f URL https://x)\n")
    t |> equal(0, run_in(fixture, ["git", "add", "ext/dl.cmake"]).rc, "untimed downloads tracked")
    let untimed = spawn_at(fixture, [gate])
    t |> equal(1, untimed.rc, "untimed downloads are red")
    let expected = [
        "ext/dl.cmake:1: ExternalProject_Add downloads",
        "ext/dl.cmake:2: FetchContent_Declare downloads",
        "ext/dl.cmake:3: file(DOWNLOAD) downloads",
        "ext/dl.cmake:4: ExternalProject_Add downloads",
        "ext/dl.cmake:5: FetchContent_Declare downloads",
        "ext/dl.cmake:6: ExternalProject_Add downloads",
        "ext/dl.cmake:7: FetchContent_Declare downloads"
    ]
    for (prefix in expected) {
        t |> success(find(untimed.out, prefix) >= 0, "'{prefix}' is reported: {untimed.out}")
    }
    t |> success(find(untimed.out, "ext/dl_ok.cmake") < 0, "the timed file stays clean: {untimed.out}")
    for (line in split(untimed.out, "\n")) {
        if (line |> starts_with("ext/dl.cmake:1:")) {
            t |> success(find(line, "(ExternalProject_Add then retries it") >= 0, "a URL-list command's finding names its retry: {line}")
        } elif (line |> starts_with("ext/dl.cmake:3:")) {
            t |> success(find(line, "retries") < 0, "a file(DOWNLOAD) finding claims no retry: {line}")
        }
    }

    // a tracked file deleted from disk is skipped, not read
    t |> success(remove(path_join(fixture, "ext/dl.cmake")), "untimed file deleted from disk")
    let deleted = spawn_at(fixture, [gate])
    t |> equal(0, deleted.rc, "a tracked file missing from disk is green: {deleted.out}")

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

[test(description = "the workflows gate flags every job that sets runs-on without a job-level timeout-minutes, passes timed jobs, reusable calls and non-YAML files, and is a usage error on a root with no contract or workflows", timeout = 1200)]
def test_workflows_gate_job_timeouts(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, ".github/workflows/REVIEW.das", "review_workflows")
    if (empty(fixture)) return
    write_at(t, fixture, "REVIEW_COMMON.md", "# contract\n")
    mkdir_rec(path_join(fixture, ".github/workflows"))
    var err : string
    t |> success(copy_file(path_join(tree, ".github/workflows/REVIEW.das"), path_join(fixture, ".github/workflows/REVIEW.das"), true, err), "copied the real gate")
    let gate = path_join(fixture, ".github/workflows/REVIEW.das")

    // green: a timed job, a reusable-workflow call with no runs-on, banner comments between jobs, a runs-on
    // under a top-level key other than jobs:, and an untimed job in a file that is not .yml or .yaml
    write_at(t, fixture, ".github/workflows/ok.yml", "name: ok\non: [push]\nx-tpl:\n  t:\n    runs-on: x\njobs:\n  ####\n  timed:\n  ####\n    runs-on: ubuntu-latest\n    timeout-minutes: 10\n    steps:\n      - run: echo hi\n  reusable:\n    uses: ./.github/workflows/other.yml\n")
    write_at(t, fixture, ".github/workflows/notes.txt", "jobs:\n  txt_job:\n    runs-on: x\n")
    let green = spawn_at(fixture, [gate])
    t |> equal(0, green.rc, "timed jobs, reusable calls, non-jobs keys and non-YAML files are green: {green.out}")

    // red: only a job-level timeout-minutes counts; blank lines and column-0 comments stay inside jobs:,
    // each job sets its own key column, and a top-level key after jobs: closes the last job
    write_at(t, fixture, ".github/workflows/bad.yml", "name: bad\njobs:\n  untimed:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo hi\n\n# banner\n  scripted:\n    runs-on: ubuntu-latest\n    steps:\n      - run: |\n          timeout-minutes: 5\n  nested:\n    runs-on: ubuntu-latest\n    steps:\n      - name: x\n        timeout-minutes: 5\n  deep:\n      runs-on: ubuntu-latest\n")
    write_at(t, fixture, ".github/workflows/after.yml", "jobs:\n  after_job:\n    runs-on: x\nenv:\n  K: v\n")
    write_at(t, fixture, ".github/workflows/y.yaml", "jobs:\n  yaml_job:\n    runs-on: x\n")
    write_at(t, fixture, ".github/workflows/crlf.yml", "jobs:\r\n  crlf_job:\r\n    runs-on: ubuntu-latest\r\n")
    write_at(t, fixture, ".github/workflows/commented.yml", "jobs: # every job\n  commented_job:\n    runs-on: ubuntu-latest\n")
    let red = spawn_at(fixture, [gate])
    t |> equal(1, red.rc, "untimed jobs are red")
    let expected = [
        ".github/workflows/bad.yml:3: job `untimed`", ".github/workflows/bad.yml:9: job `scripted`",
        ".github/workflows/bad.yml:14: job `nested`", ".github/workflows/bad.yml:19: job `deep`",
        ".github/workflows/after.yml:2: job `after_job`", ".github/workflows/y.yaml:2: job `yaml_job`",
        ".github/workflows/crlf.yml:2: job `crlf_job`", ".github/workflows/commented.yml:2: job `commented_job`"
    ]
    for (finding in expected) {
        t |> success(find(red.out, "{finding} sets runs-on and no timeout-minutes") >= 0, "'{finding}' is reported: {red.out}")
    }
    t |> success(find(red.out, "ok.yml") < 0 && find(red.out, "notes.txt") < 0, "the green files stay clean: {red.out}")

    // a root missing either REVIEW_COMMON.md or the workflows folder is a usage error, not a clean scan
    write_at(t, fixture, "no_workflows/REVIEW_COMMON.md", "# contract\n")
    write_at(t, fixture, "no_contract/.github/workflows/x.yml", "jobs:\n  j:\n    runs-on: x\n")
    t |> equal(2, spawn_at(path_join(fixture, "no_workflows"), [gate]).rc, "no .github/workflows is a usage error")
    t |> equal(2, spawn_at(path_join(fixture, "no_contract"), [gate]).rc, "no REVIEW_COMMON.md is a usage error")

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

[test(description = "the doc gate is red when das2rst.das is missing or requires daslib/rst before daslib/rst_comment, and green when rst_comment comes first", timeout = 1200)]
def test_doc_gate_rst_comment_first(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "doc/REVIEW.das", "review_doc")
    if (empty(fixture)) return
    write_at(t, fixture, "doc/source/conf.py", "project = 'fixture'\n")
    var err : string
    t |> success(copy_file(path_join(tree, "doc/REVIEW.das"), path_join(fixture, "doc/REVIEW.das"), true, err), "copied the real gate")
    let gate = path_join(fixture, "doc/REVIEW.das")
    let das2rst = "doc/reflections/das2rst.das"

    let missing = spawn_at(fixture, [gate])
    t |> equal(1, missing.rc, "no das2rst.das is red")
    t |> success(find(missing.out, "{das2rst}: missing, unreadable, or has no require") >= 0, missing.out)

    write_at(t, fixture, das2rst, "options gen2\n\nrequire daslib/rst_comment public\nrequire daslib/rst\n")
    let green = spawn_at(fixture, [gate])
    t |> equal(0, green.rc, "rst_comment first is green: {green.out}")

    write_at(t, fixture, das2rst, "options gen2\n\nrequire daslib/rst\nrequire daslib/rst_comment public\n")
    let red = spawn_at(fixture, [gate])
    t |> equal(1, red.rc, "another require first is red")
    t |> success(find(red.out, "{das2rst}:3: requires daslib/rst before daslib/rst_comment") >= 0, red.out)

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

[test(description = "the daslib gate walks the //! comment reader's require closure: builtins, ast, rtti and rst_label are green, any other daslib module at any depth is red, and no reader is a usage error")]
def test_daslib_gate_reader_closure(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "daslib/REVIEW.das", "review_daslib")
    if (empty(fixture)) return
    var err : string
    t |> success(mkdir_rec(path_join(fixture, "daslib")), "fixture daslib folder created")
    t |> success(copy_file(path_join(tree, "daslib/REVIEW.das"),
            path_join(fixture, "daslib/REVIEW.das"), true, err), "copied the real gate")
    let gate = path_join(fixture, "daslib/REVIEW.das")

    t |> equal(2, spawn_at(fixture, [gate]).rc, "no daslib/rst_comment.das is a usage error")

    write_at(t, fixture, "daslib/rst_comment.das",
        "options gen2\n\nrequire daslib/ast\nrequire fio_core\nrequire strings\n"
        + "require daslib/rst_label\n")
    write_at(t, fixture, "daslib/rst_label.das",
        "options gen2\n\nrequire ast_core\nrequire rtti_core\nrequire strings\n")
    write_at(t, fixture, "daslib/ast.das",
        "options gen2\n\nrequire ast_core public\nrequire daslib/rtti public\nrequire strings\n")
    write_at(t, fixture, "daslib/rtti.das",
        "options gen2\n\nrequire rtti_core public\nrequire strings\n")
    let green = spawn_at(fixture, [gate])
    t |> equal(0, green.rc, "builtins, ast, rtti and rst_label are green: {green.out}")

    write_at(t, fixture, "daslib/rst_label.das",
        "options gen2\n\nrequire ast_core\nrequire daslib/strings_boost\n")
    let red = spawn_at(fixture, [gate])
    t |> equal(1, red.rc, "a daslib module required by the leaf is red")
    t |> success(find(red.out, "daslib/rst_label.das:4: requires daslib/strings_boost") >= 0,
        red.out)

    write_at(t, fixture, "daslib/rst_label.das", "options gen2\n\nrequire ast_core\n")
    write_at(t, fixture, "daslib/rtti.das",
        "options gen2\n\nrequire rtti_core public\nrequire daslib/algorithm\n")
    let deep = spawn_at(fixture, [gate])
    t |> equal(1, deep.rc, "a daslib module two requires down is red")
    t |> success(find(deep.out, "daslib/rtti.das:4: requires daslib/algorithm") >= 0, deep.out)

    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}

//! one tagged function of the toy kernel file: `ret` its result
//! type and body where it returns a value, `tag` further tag words
def private toy_stamp(fn, name : string; tag : string = ""; ret : string = "") : string {
    let body = empty(ret) ? "() \{\n\}" : "() : int \{\n    return {ret}\n\}"
    return "[kernel_stamp(name = \"{name}\", lens = \"[vk_dispatch]\"{tag})]\ndef {fn}{body}\n\n"
}

def private toy_stamps : string {
    let head = ("options gen2\n\nmodule toy_classes public\n\n"
        + "require dasllama/dasllama_kernel_access\n\n")
    return (head
        + toy_stamp("enc_used_cell", "used_cell") + toy_stamp("enc_used_owed", "used_owed")
        + toy_stamp("enc_used_bare", "used_bare") + toy_stamp("enc_tests_only", "tests_only")
        + toy_stamp("enc_orphan", "orphan") + toy_stamp("enc_built_only", "built_only")
        + toy_stamp("ensure_built_only", "built_only", ", compile_only = true")
        + toy_stamp("enc_built_cell", "built_cell")
        + toy_stamp("ensure_built_cell", "built_cell", ", compile_only = true")
        + toy_stamp("enc_twin", "twin", ", wg_twin_of = \"used_cell\"")
        + toy_stamp("enc_twin_owed", "twin_owed", ", wg_twin_of = \"used_owed\"")
        + toy_stamp("enc_twin_bare", "twin_bare", ", wg_twin_of = \"used_bare\"")
        + toy_stamp("enc_alt", "alt", ", alt_of = \"used_cell\"")
        + toy_stamp("enc_harness_used", "harness_used")
        + toy_stamp("enc_bench_used", "bench_used") + toy_stamp("enc_perf_used", "perf_used")
        + toy_stamp("enc_global_used", "global_used", "", "1")
        + toy_stamp("enc_model_used", "model_used")
        + "def pick_cell() \{\n    enc_used_cell()\n\}\n")
}

let private TOY_OWED = ("# planted\n\n[vulkan]\nused_owed\ntwin_owed\nalt\nharness_used\n"
    + "bench_used\nperf_used\nglobal_used\nmodel_used\nghost\norphan\nused_cell\n\n"
    + "[cuda]\n\n[metal]\nm_used\n")

let private TOY_MODULE = ("options gen2\n\nrequire daslib/fio\n\n[export]\n"
    + "def initialize(project_path : string) \{\n"
    + "    for (path in [\"dasllama_kernel_access\", \"toy_classes\", \"toy_engine\", "
    + "\"toy_metal_classes\", \"toy_metal_engine\"]) \{\n"
    + "        register_native_path(\"dasllama\", path, "
    + "\"\{project_path\}/dasllama/\{path\}.das\")\n    \}\n\}\n")

let private TOY_MODELS = ("options gen2\n\nrequire daslib/fio\n\n[export]\n"
    + "def initialize(project_path : string) \{\n"
    + "    register_native_path(\"toy\", \"toy_driver\", "
    + "\"\{project_path\}/toy/toy_driver.das\")\n\}\n")

let private TOY_RUNNER = ("options gen2\n\ndef suite_files(name : string) : array<string> \{\n"
    + "    if (name == \"kernels\") \{\n"
    + "        return <- [\"modules/dasLLAMA/tests/test_toy_kernels.das\"]\n"
    + "    \} elif (name == \"stocked\") \{\n"
    + "        return <- [\"modules/dasLLAMA/tests/test_toy_model.das\"]\n    \}\n"
    + "    var none : array<string>\n    return <- none\n\}\n")

//! a toy file that requires the toy kernel file and calls `calls`
//! from one function `fn`; `head` its lines ahead of the function
def private toy_user(fn : string; calls : array<string>; head : string = "") : string {
    let body = join([for (c in calls); "    {c}()\n"], "")
    return "options gen2\n\nrequire dasllama/toy_classes\n{head}\ndef {fn}() \{\n{body}\}\n"
}

def private toy_test(fn : string; calls : array<string>) : string {
    let body = join([for (c in calls); "    {c}()\n"], "")
    return ("options gen2\n\nrequire dastest/testing_boost\nrequire dasllama/toy_classes\n\n"
        + "[test]\ndef {fn}(t : T?) \{\n{body}\}\n")
}

//! a toy module tree for the real `KERNEL_CENSUS.das`, a project
//! root whose module descriptor names the toy engine: stamps the
//! engine, the harness, a benchmark, `performance/` and a global use,
//! one only a test references, one nothing references, one the engine
//! only builds, one a test only builds, a twin of a stamp with a cell
//! and of one without, an alternate, a Metal home that
//! compiles only where `das_metal` is built, and a test file that
//! does not compile
def private make_census_fixture(t : T?; tree, root : string) {
    let m = "modules/dasLLAMA"
    let tag_head = ("options gen2\n\nmodule dasllama_kernel_access public\n\n"
        + "require daslib/ast_boost\n\n")
    let metal_head = "options gen2\n\nmodule toy_metal_classes public\n\nrequire das_metal\n"
    write_at(t, root, "{m}/.das_module", TOY_MODULE)
    write_at(t, root, "{m}/dasllama/dasllama_kernel_access.das", tag_head
        + "[function_macro(name = \"kernel_stamp\")]\n"
        + "class KernelStampTag : AstFunctionAnnotation \{\}\n")
    write_at(t, root, "{m}/dasllama/toy_classes.das", toy_stamps())
    write_at(t, root, "{m}/dasllama/toy_engine.das", toy_user("serve",
        ["enc_used_cell", "enc_used_owed", "enc_used_bare", "ensure_built_only", "enc_built_cell"],
        "require ?das_metal dasllama/toy_metal_classes\n\nvar g_tok = enc_global_used()\n"))
    write_at(t, root, "{m}/dasllama/toy_metal_classes.das", metal_head
        + "require dasllama/dasllama_kernel_access\n\n"
        + "[kernel_stamp(name = \"m_used\", lens = \"[metal_dispatch]\")]\n"
        + "def enc_m_used() \{\n\}\n")
    write_at(t, root, "{m}/dasllama/toy_metal_engine.das", "options gen2\n\n"
        + "require dasllama/toy_metal_classes\n\ndef serve_m() \{\n    enc_m_used()\n\}\n")
    write_at(t, root, "{m}/harness/toy_harness.das", toy_user("drive", ["enc_harness_used"]))
    write_at(t, root, "{m}/benchmarks/deep/toy_bench.das", toy_user("bench", ["enc_bench_used"]))
    write_at(t, root, "{m}/performance/toy_perf.das", toy_user("perf", ["enc_perf_used"]))
    write_at(t, root, "{m}_LLM/.das_module", TOY_MODELS)
    write_at(t, root, "{m}_LLM/toy/toy_driver.das", toy_user("draw", ["enc_model_used"]))
    write_at(t, root, "{m}_LLM/tests/test_toy.das", toy_test("test_draw", ["enc_orphan"]))
    write_at(t, root, "{m}/tests/run.das", TOY_RUNNER)
    write_at(t, root, "{m}/tests/test_toy_kernels.das",
        toy_test("test_cell", ["pick_cell", "enc_tests_only", "ensure_built_cell"]))
    write_at(t, root, "{m}/tests/test_toy_model.das", toy_test("test_model", ["enc_used_bare"]))
    write_at(t, root, "{m}/tests/failed_toy.das", "options gen2\n\nthis is no program\n")
    write_at(t, root, "{m}/KERNEL_CELLS_OWED.txt", TOY_OWED)
    write_at(t, root, "{m}/census_main.das", "options gen2\n\nrequire KERNEL_CENSUS\n"
        + "require dastest/review_gate\n\n[export]\ndef main() : int \{\n"
        + "    check_kernel_census(has_value(get_command_line_arguments(), \"--write-list\"))\n"
        + "    return gate_verdict(\"toy census\")\n\}\n")
    write_at(t, root, "probe_vulkan.das",
        "options gen2\n\nrequire vulkan\n\n[export]\ndef main() \{\n\}\n")
    var err : string
    let census = "{m}/KERNEL_CENSUS.das"
    t |> success(copy_file(path_join(tree, census), path_join(root, census), true, err),
        "copied the real census")
}

[test(description = "the kernel census on a planted tree finds a stamp only tests reference, one nothing references, one the engine only builds, a used stamp with no cell off the list and one a test only builds, counts a use from the engine, a model's driver, the harness, a benchmark, performance/ and a global, a twin and an alternate through their base, a cell only in a kernel suite's file and a twin's cell through its base where an alternate's is its own, leaves out an expected-failure test and the files of a module the build lacks, flags an owed line that names no stamp, an unused one and one with a cell where its home is built, and rewrites the list to the used stamps with no cell", timeout = 1200)]
def test_kernel_census_fixture(t : T?) {
    let tree = getcwd()
    let fixture = repo_fixture(t, "modules/dasLLAMA/KERNEL_CENSUS.das", "review_kernel_census")
    if (empty(fixture)) return
    make_census_fixture(t, tree, fixture)
    let git_ok = (run_in(fixture, ["git", "init", "-q"]).rc == 0
        && run_in(fixture, ["git", "add", "-A"]).rc == 0)
    if (!git_ok) {
        t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
        t |> skip("git cannot make a repository here")
        return
    }
    let main_at = path_join(fixture, "modules/dasLLAMA/census_main.das")
    var inscope driver <- ["-project_root", fixture, main_at]
    let vulkan = spawn_at(fixture, [path_join(fixture, "probe_vulkan.das")]).rc == 0
    let red = spawn_at(fixture, driver)
    t |> equal(1, red.rc, "the planted tree is red: {red.out}")
    let unused = ("is unused - the engine, the models, the harness and the benchmarks reference "
        + "none of its functions and no model's driver compiles its source text")
    let owes = "has no kernel cell - add a [test] to a model-free kernel file that dispatches"
    for (want in ["stamp 'used_bare' {owes} it on", "stamp 'built_cell' {owes} it on",
            "stamp 'twin_bare' {owes} its base stamp 'used_bare' on",
            "stamp 'tests_only' {unused}, only tests reference it",
            "stamp 'orphan' {unused}, nothing references it",
            "stamp 'built_only' {unused}, nothing references it"]) {
        t |> success(find(red.out, want) >= 0, "{want}: {red.out}")
    }
    for (want in ["'vulkan:ghost' names no stamp of the engine",
            "'vulkan:orphan' is unused - remove the line",
            "'vulkan:used_cell' has a kernel cell now"]) {
        t |> equal(vulkan, find(red.out, want) >= 0,
            "a list line is read where its home is built - {want}: {red.out}")
    }
    let count = vulkan ? 9 : 6
    t |> success(find(red.out, "toy census: {count} finding(s)") >= 0,
        "no other finding: {red.out}")
    var inscope write_args := driver
    write_args |> push_from(["--", "--write-list"])
    let wrote = spawn_at(fixture, write_args)
    t |> equal(0, wrote.rc, "writing the list reports nothing: {wrote.out}")
    let listed = fread(path_join(fixture, "modules/dasLLAMA/KERNEL_CELLS_OWED.txt"))
    if (vulkan) {
        for (want in ["used_owed", "used_bare", "twin_owed", "twin_bare", "alt", "harness_used",
                "bench_used", "perf_used", "global_used", "model_used", "built_cell"]) {
            t |> success(find(listed, "{want}\n") >= 0, "the written list holds {want}: {listed}")
        }
        for (gone in ["ghost", "orphan", "used_cell", "tests_only", "built_only", "twin"]) {
            t |> success(find(listed, "{gone}\n") < 0, "the written list drops {gone}: {listed}")
        }
    }
    t |> success(find(listed, "[metal]\nm_used\n") >= 0, "the Metal home's line stays: {listed}")
    t |> success(find(listed, "[accelerate]") < 0,
        "a module with no stamps gets no group: {listed}")
    let after = spawn_at(fixture, driver)
    t |> equal(1, after.rc, "the unused stamps stay findings: {after.out}")
    t |> success(find(after.out, "toy census: 3 finding(s)") >= 0,
        "the three unused stamps alone: {after.out}")
    t |> success(rmdir_rec_result(fixture) is value, "fixture removed")
}
