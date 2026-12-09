options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require daslib/fio   // the temp dump directory the read test writes; the wipe cell's planted files
require ../harness/vk_spv_diff.das
require dasllama/dasllama_parity
require dasllama/dasllama_image
require dasllama/dasllama_tune
require dasllama/dasllama_core   // kernel_report, prepared_image_alignment: a host's two questions
require dasllama/dasllama_vad   // load_vad_model, vad_probs_cpu: the load from bytes
require dasllama/dasllama_math   // with_dasllama_jobque_
require _image_memory   // read_page_aligned, zero_bytes: a host's own copy of the bin
require _kv_prefix_cells   // the context file's cells on a synthetic Config
require _tower_twin   // twin_rows_held: a twin's held verdict on synthetic rows; cpu_home_refused, gpu_tower_declines
require dasllama/dasllama_qwen3a   // Qwen3aTower, qwen3a_encode: a GPU-flavored audio image on the CPU home
require dasllama/dasllama_gemma3v   // the four vision towers' GPU-flavored images on the CPU home, and their CPU images
require dasllama/dasllama_gemma4v
require dasllama/dasllama_qwen25v
require dasllama/dasllama_qwen3v
require dasllama/dasllama_tokenizer   // load_tokenizer_auto: a snapshot directory's tokenizer
require dasllama/dasllama_bpe   // set_bpe_piece_cache, bpe_piece_cache_hits: the piece cache's switch and witness
require dasllama/dasllama_unicode   // cpt_class_read, cpt_class_searched: a codepoint's class by the table and by the search
require _compares   // probe_fails, probe_counts: a verdict's failed asserts and skips counted
require strings   // find: a refusal's words; starts_with: a blind entry no other opens
require dasllama/dasllama_gpu_rail   // RailProfSums, rail_prof_lines: the homes' one profile report
require daslib/enum_trait   // every RailProfRole walked against the ledger's width
require dasllama/dasllama_env   // g_env_gpu: the knob the ledger reads with the pin off
require math
require _kernel_census   // the census files a run's processes write, merged, and the verdicts
require ?das_metal dasllama/dasllama_metal_common   // nolint:STYLE030,LINT019 - the census counter
require dasllama/dasllama_dflash   // load_dflash_drafter, dflash_mints, the lanes: a drafter's checkpoint folder as its source
require dasllama/dasllama_kqformat   // KqFmt: the folder's planes' format
require daslib/f16_cvt   // f16_to_f32, f32_to_f16: a Q8_0 block's half scale
require _gguf_writer   // write_safetensors, half_bytes: the drafter's checkpoint folder
require _scratch_dir   // scratch_path: the folder and its GGUF twin
require _dflash_fixture   // synth_dflash_head, synth_dflash_file, synth_float, mint_lane, f32_bits: the drafter fixtures' header and whole file, a lane's mint, a plane's bits
require _dflash_oracle   // df_book_row: a codebook row off the book planes
require dasllama/dasllama_convert   // quantize_kq_plane: a float tensor's Q4_K planes encoded in the test
require dasllama/dasllama_layout   // metal_kq_scale_form: the Metal form of a scale plane

// The SPIR-V dump differ (harness/vk_spv_diff.das) - the identity gate every kernel fold's
// "byte-identical" claim rests on: its four bins over two in-memory dumps, and the verdict's refusal
// of a side with nothing in it.

def private dump_of(stamps : table<string; array<uint8>>) : table<string; array<uint8>> =>
    <- clone_to_move(stamps)

[test(description = "`diff_dumps` bins stamps into same, moved (byte or length change), appeared and vanished in name order, and `dumps_identical` passes only two non-empty dumps whose every stamp matches")]
def test_vk_spv_diff_bins(t : T?) {
    t |> run("the differ bins every stamp: identical, moved, appeared, vanished - sorted by name") @(t : T?) {
        var base <- dump_of({ "b_cls_spv" => [1u8, 2u8, 3u8], "a_cls_spv" => [9u8], "gone_cls_spv" => [4u8, 4u8], "len_cls_spv" => [7u8, 7u8] })
        var fresh <- dump_of({ "b_cls_spv" => [1u8, 2u8, 3u8], "a_cls_spv" => [8u8], "new_cls_spv" => [5u8], "len_cls_spv" => [7u8, 7u8, 7u8] })
        let d <- diff_dumps(base, fresh)
        t |> equal(d.same, ["b_cls_spv"], "the byte-identical stamp is the one whose every byte matches")
        t |> equal(d.moved, ["a_cls_spv", "len_cls_spv"], "a changed byte and a changed length both read as moved, in name order")
        t |> equal(d.appeared, ["new_cls_spv"], "a stamp only the fresh dump holds appeared")
        t |> equal(d.vanished, ["gone_cls_spv"], "a stamp only the base dump holds vanished")
        t |> success(!dumps_identical(d, length(base), length(fresh)), "the verdict fails on any moved, appeared or vanished stamp")
    }
    t |> run("the verdict passes only two non-empty dumps whose every stamp matches") @(t : T?) {
        var base <- dump_of({ "a_cls_spv" => [1u8], "b_cls_spv" => [2u8, 3u8] })
        var fresh <- dump_of({ "b_cls_spv" => [2u8, 3u8], "a_cls_spv" => [1u8] })
        let d <- diff_dumps(base, fresh)
        t |> equal(d.same, ["a_cls_spv", "b_cls_spv"], "both stamps match")
        t |> success(dumps_identical(d, length(base), length(fresh)), "two matching dumps pass")
        var none : table<string; array<uint8>>
        let e <- diff_dumps(none, fresh)
        t |> equal(e.appeared, ["a_cls_spv", "b_cls_spv"], "against an empty base every fresh stamp appeared")
        let both <- diff_dumps(none, none)
        t |> success(empty(both.same) && empty(both.moved) && empty(both.appeared) && empty(both.vanished), "two empty dumps bin nothing")
        t |> success(!dumps_identical(both, 0, 0), "two empty dumps do not pass - nothing was compared")
    }
}

[test(description = "`read_dump` reads only the .spv files of a directory, keyed by stem with the file's exact bytes, and ignores other files")]
def test_vk_spv_diff_reads_a_directory(t : T?) {
    //! read_dump takes the .spv files of a directory by stem and ignores the rest
    let dir_r = create_temp_directory_result("vk_spv_diff")
    t |> success(dir_r is value, "temp dump dir created")
    if (!(dir_r is value)) return
    let dirp = unsafe(dir_r.value)
    t |> success(fwrite(path_join(dirp, "one_cls_spv.spv"), "abc"), "a stamp written")
    t |> success(fwrite(path_join(dirp, "notes.txt"), "x"), "a non-stamp written")
    var d <- read_dump(dirp)
    t |> equal(length(d), 1, "one stamp read")
    t |> success(key_exists(d, "one_cls_spv"), "the stamp is keyed by its stem")
    t |> equal(length(d["one_cls_spv"]), 3, "the stamp's bytes are the file's")
    t |> success(rmdir_rec_result(dirp) is value, "temp dump dir removed")
}

// The parity ref-cache codec (model-free — runs everywhere incl. CI): a saved cache round-trips,
// and a corrupt/truncated cache REJECTS as a whole (load returns false, output left empty) so the
// caller recomputes — a silent-zero parse here would poison every parity truth downstream.

def private probe_path(tag : string) : string {
    var terr : string
    let tmp = temp_directory(terr)   // portable (no /tmp on Windows); cwd as a last resort
    return path_join(empty(tmp) ? "." : tmp, "dasllama_parity_probe_{tag}_{ref_time_ticks()}.tsv")
}

[test(description = "Saved parity ref-cache ids (negatives and large values included) and float vals load back with the same length and bit-exact values")]
def test_parity_cache_roundtrip(t : T?) {
    t |> run("ids + vals round-trip through the ref cache") @(t : T?) {
        let ipath = probe_path("ids")
        var ids <- [1l, 42l, -7l, 1000000007l]
        save_ref_ids(ipath, ids)
        var back : array<int64>
        t |> success(load_ref_ids(ipath, back), "ids cache loads")
        t |> equal(length(back), length(ids))
        for (a, b in ids, back) {
            t |> equal(a, b)
        }
        remove(ipath)
        let vpath = probe_path("vals")
        var vals <- [0.5f, -1.25f, 3.14159274f, 1.0e-8f]
        save_ref_vals(vpath, vals)
        var vback : array<float>
        t |> success(load_ref_vals(vpath, vback), "vals cache loads")
        t |> equal(length(vback), length(vals))
        for (a, b in vals, vback) {
            t |> equal(a, b)
        }
        remove(vpath)
    }
}

[test(description = "A ref cache with a garbage id token or a trailing-garbage float token fails to load as a whole and leaves the output empty, rather than parsing silent zeros or a prefix")]
def test_parity_cache_rejects_corruption(t : T?) {
    t |> run("a corrupt cache rejects whole (no silent zeros)") @(t : T?) {
        let ipath = probe_path("corrupt_ids")
        fopen(ipath, "wb") $(f) {
            fwrite(f, "ids 1 2 garbage 4\n")
        }
        var ids : array<int64>
        t |> success(!load_ref_ids(ipath, ids), "corrupt ids cache reports failure")
        t |> success(empty(ids), "corrupt ids cache leaves the output empty")
        remove(ipath)
        let vpath = probe_path("corrupt_vals")
        fopen(vpath, "wb") $(f) {
            fwrite(f, "vals 0.5 1.5 12abc\n")   // trailing-garbage token — to_float would silently read 12
        }
        var vals : array<float>
        t |> success(!load_ref_vals(vpath, vals), "corrupt vals cache reports failure")
        t |> success(empty(vals), "corrupt vals cache leaves the output empty")
        remove(vpath)
    }
}

// dlim_wipe is verdict- and lane-blind BY DESIGN (the batch-lifecycle owner carve-out,
// ARCHITECTURE_IMAGE.md 2.1) — but its reach must be exact: a model path wipes only that model's
// images, a directory path wipes every image in it, and non-.dlim files are never touched.

def private plant(root, name : string) {
    fopen(path_join(root, name), "wb") $(f) {
        if (f != null) {
            f |> fwrite("not a real image")
        }
    }
}

[test(description = "`dlim_wipe` on a model path removes exactly that model's .dlim images, sparing the gguf, a shared-prefix decoy and a sibling model's image, and on a directory removes every remaining .dlim and nothing else")]
def test_dlim_wipe(t : T?) {
    var terr : string
    let root = create_temp_directory("dasllama_wipe_test", terr)
    if (!empty(terr)) {
        t |> success(false, "cannot create a temp directory: {terr}")
        return
    }
    plant(root, "a.gguf")
    plant(root, "a.gguf.0xdead.dlim")
    plant(root, "a.gguf.0xbeef.dlim")
    plant(root, "a.gguf2.0xdead.dlim")   // shared-prefix decoy: must survive a wipe of a.gguf
    plant(root, "b.gguf")
    plant(root, "b.gguf.0xdead.dlim")
    t |> run("model-path wipe takes only that model's images") @(tt : T?) {
        let r = dlim_wipe(path_join(root, "a.gguf"))
        tt |> equal(2, r.removed)
        tt |> success(stat(path_join(root, "a.gguf")).is_valid, "gguf untouched")
        tt |> success(stat(path_join(root, "a.gguf2.0xdead.dlim")).is_valid, "shared-prefix sibling untouched")
        tt |> success(stat(path_join(root, "b.gguf.0xdead.dlim")).is_valid, "sibling model's image untouched")
    }
    t |> run("directory wipe takes every image, nothing else") @(tt : T?) {
        let r = dlim_wipe(root)
        tt |> equal(2, r.removed)
        tt |> success(stat(path_join(root, "a.gguf")).is_valid && stat(path_join(root, "b.gguf")).is_valid, "ggufs untouched")
        tt |> equal(0, dlim_wipe(root).removed)
    }
    var rerr : string
    rmdir_rec(root, rerr)
}

def template twice_template(x : int) : int => PH(x) + PH(x)

def private inc(x : int) : int => x + 1

def private dbl(x : int) : int => x * 2

[from_template(src = "twice_template", PH = "inc")]
def private twice_inc(x : int) : int {}

[from_template(src = "twice_template", PH = "dbl")]
def private twice_dbl(x : int) : int {}

def template scale_template(ws : float const ?; bi : int64) : float => WS(ws, bi) * 2.0

def private ws_f32(ws : float const?; bi : int64) : float {
    unsafe {
        return ws[bi]
    }
}

def private ws_half(ws : uint16 const?; bi : int64) : float {
    unsafe {
        return float(ws[bi]) * 0.5
    }
}

[from_template(src = "scale_template", WS = "ws_f32")]
def private scaled(ws : float const?; bi : int64) : float {}

[from_template(src = "scale_template", WS = "ws_half")]
def private scaled(ws : uint16 const?; bi : int64) : float {}

[test(description = "`[from_template]` renames a template's placeholder call to each stub's target, and the stub's signature types the clone so one template stamps both a float and a uint16 plane overload with their own readers")]
def test_from_template(t : T?) {
    t |> run("a placeholder call renames to the annotation's target per stub") @(t : T?) {
        t |> equal(8, twice_inc(3), "PH = inc: (3 + 1) + (3 + 1)")
        t |> equal(12, twice_dbl(3), "PH = dbl: (3 * 2) + (3 * 2)")
    }
    t |> run("the stub's signature types the clone, so one template stamps both plane overloads") @(t : T?) {
        var f = [1.5, 2.5]
        var h = [uint16(3), uint16(4)]
        unsafe {
            t |> equal(5.0, scaled(addr(f[0]), 1l), "the float plane reads its scale")
            t |> equal(4.0, scaled(addr(h[0]), 1l), "the halfword plane widens through its own reader")
        }
    }
}

[test(description = "A Silero VAD bin its host holds in memory, at an odd address, loads from the bytes and keeps none of them: its CPU probabilities on a fixed signal are the file load's bit for bit after the bytes are overwritten; a copy with 4096 bytes zeroed answers other probabilities; a buffer shorter than the header is refused by name")]
def test_vad_from_memory(t : T?) {
    t |> run("the shipped bin's bytes, one byte past a page boundary") @(t : T?) {
        let signal <- [for (i in range(10 * 512)); sin(float(i) * 0.37) * 0.1]
        with_dasllama_jobque_() {
            var inscope from_file_model <- load_vad_model(vad_model_path())
            var inscope from_file <- vad_probs_cpu(from_file_model, signal)
            t |> equal(length(from_file), 10, "ten chunks, ten probabilities")
            var raw : array<uint8>
            var size = 0ul
            let base = read_page_aligned(vad_model_path(), raw, size, 1l)
            t |> success(base != null, "the bin reads into memory")
            if (base != null) {
                let short = panic_text() {
                    var inscope cut <- load_vad_model(base, 40ul)
                }
                t |> success(find(short, "is not a model") >= 0, "forty bytes are refused by name: '{short}'")
                var inscope poisoned_raw : array<uint8>
                var poisoned_size = 0ul
                let poisoned_base = read_page_aligned(vad_model_path(), poisoned_raw, poisoned_size)
                zero_bytes(poisoned_base, poisoned_size / 2ul, 4096ul)
                var inscope poisoned <- load_vad_model(poisoned_base, poisoned_size)
                var inscope other <- vad_probs_cpu(poisoned, signal)
                var inscope from_memory_model <- load_vad_model(base, size)
                zero_bytes(base, 0ul, size)   // the load copied every tensor: the host's bytes are free
                var inscope from_memory <- vad_probs_cpu(from_memory_model, signal)
                t |> equal(length(from_memory), length(from_file), "the same chunk count")
                var same = length(from_memory) == length(from_file)
                var moved = false
                for (m, f, o in from_memory, from_file, other) {
                    same &&= m == f
                    moved ||= o != f
                }
                t |> success(same, "every chunk's probability is the file load's, bit for bit")
                t |> success(moved, "4096 bytes zeroed, the load answers other probabilities (the control)")
            }
            delete raw
        }
    }
}

[test(description = "`kernel_report` names the kernels this run stamped - a count of kernel families under the JIT, the reference kernels in a build with no tune framework - and `prepared_image_alignment` is the image page")]
def test_kernel_report(t : T?) {
    let report = kernel_report()
    to_log(LOG_INFO, "kernel report: {report}\n")
    t |> success(find(report, "kernel families - ") >= 0 || find(report, "reference kernels") >= 0,
        "the report names the stamped families or the reference kernels: '{report}'")
    t |> equal(prepared_image_alignment(), IMAGE_PAGE, "an image in memory starts on the image page")
}

//! a synthetic twin whose three clean legs ran: the device chain the CPU q8 chain, both a step off the exact chain;
//! `poisoned` its poison leg's rows where it took one
def private fx_twin(owed, poisoned : bool) : TwinRows {
    var k = TwinRows(poison_owed = owed, legs = 3)
    k.spec = TwinSpec(family = "fx", tag = "fx twin", n_layer = 2l, metric = TwinMetric.rel_l2,
        seat_family = TowerFamily.whisper)
    k.exact <- [1.0, 2.0, 3.0, 4.0]
    k.cpu <- [1.01, 2.0, 3.0, 4.0]
    k.dev <- [1.01, 2.0, 3.0, 4.0]
    if (poisoned) {
        k.zero_block = 1l
        k.poisoned <- [-4.0, 0.0, 9.0, 0.0]
    }
    return <- k
}

[test(description = "`twin_rows_held` reds a twin whose clean legs ran and whose owed input poison did not, and holds a twin that kept its poison and one that owes none")]
def test_twin_rows_owed_poison(t : T?) {
    for (owed, poisoned, fails in fixed_array(true, true, false), fixed_array(true, false, false),
            fixed_array(0, 1, 0)) {
        var inscope k <- fx_twin(owed, poisoned)
        let got = probe_fails() $(p) {
            twin_rows_held(p, k) $(legs) {
                p |> equal(legs.n_dev, 0l, "the legs' counters reach the block")
            }
        }
        t |> equal(got, fails, "owed {owed}, poisoned {poisoned}: the held verdict's failed asserts")
    }
}

[test(description = "A context file carries a cached prefix between caches: a dense session's rows, and a recurrent checkpoint's rows and state, restore bit for bit into a pool of another page size - a recurrent request's every checkpoint, the stop its prefill left and its finished turn, each with its own state - where a prompt opening with the file's tokens attaches all of them, and the save leaves the cache holding the context; a context the cache does not hold, a path that does not open either way, a file that is not a context file, another model's, another codec's, one past the server's context, a cut one, one naming a token past the vocabulary, a dense file offered to a recurrent model, a file cut inside a checkpoint, a checkpoint of another model's shape and one the cache declines each refuse by name and leave no page held")]
def test_prefix_context_file(t : T?) {
    let c = mk_config(2l, 4l, 2l, 16l, 32l)
    let dense_path = path_join(test_temp_dir(), "dasllama_ctx_dense.bin")
    let state_path = path_join(test_temp_dir(), "dasllama_ctx_state.bin")
    t |> run("a dense context: saved off one pool, restored into a pool of another page size, attached whole with the donor's bytes") @(t : T?) {
        context_dense_cell(t, c, dense_path)
    }
    t |> run("a recurrent checkpoint: its rows and its state come back, the state standing at the checkpoint") @(t : T?) {
        context_recurrent_cell(t, c, state_path)
    }
    t |> run("a recurrent file cut inside a checkpoint, and one whose checkpoint is another model's, refuse by name") @(t : T?) {
        context_cut_cells(t, c, state_path)
    }
    t |> run("the refusals, each by name, none leaving a page held") @(t : T?) {
        context_refusal_cells(t, c, dense_path, state_path)
    }
    t |> run("a save picks the checkpoints its tokens open with, shortest first, whatever order the cache holds them in") @(t : T?) {
        context_pick_cell(t, c, path_join(test_temp_dir(), "dasllama_ctx_pick.bin"))
    }
}

[test(description = "The homes' one profile report charges a stamp to its role, prints the chain's line under the home's tag and a line a stamped role in role order with its share, leaves an unstamped role out, keeps the reported ledger as the last, and every profile role fits the ledger's width")]
def test_rail_prof_report(t : T?) {
    var s : RailProfSums
    rail_prof_add(s, RailProfRole.tts_lstm, 50.0lf)
    rail_prof_add(s, RailProfRole.tts_gemm, 30.0lf)
    rail_prof_add(s, RailProfRole.tts_gemm, 20.0lf)
    var inscope lines <- rail_prof_lines(s, "cuda", "decode", 3l, 128l, 900)
    t |> equal(length(lines), 3)
    let head = "cuda tower decode gpu: 3 blocks x 128 rows, 3 stamps"
    t |> equal(lines[0], "{head}, 100 us on the device, 900 us host wall")
    t |> equal(lines[1], "  tts_gemm: 50 us over 2 stamps (50%)")
    t |> equal(lines[2], "  tts_lstm: 50 us over 1 stamps (50%)")
    var inscope none <- rail_prof_lines(RailProfSums(), "vk", "albert", 1l, 1l, 0)
    t |> equal(length(none), 1)   // control: an empty ledger prints its chain line alone
    rail_prof_report(s, "cuda", "decode", 3l, 128l, 900)
    t |> equal(rail_prof_last().stamps, 3)
    t |> equal(rail_prof_last().n[int(RailProfRole.tts_gemm)], 2)
    for (r in type<RailProfRole>) {
        t |> success(int(r) < RAIL_PROF_ROLES, "{r} fits the ledger's {RAIL_PROF_ROLES} roles")
    }
    let was = set_rail_prof_pin(true)
    t |> success(rail_prof_on(), "the pin turns the ledger on")
    set_rail_prof_pin(false)
    t |> equal(rail_prof_on(), g_env_gpu.gpu_prof)   // the pin off, the knob decides
    set_rail_prof_pin(was)
}

//! a census file of `name` in `folder`, written as a process writes
//! one
def private census_file_at(folder, name : string; cov : table<string; int64>) {
    fopen(path_join(folder, name), "wb") $(f) {
        fwrite(f, sprint_json(cov, false))
    }
}

var private g_census_verdict_ran = true   //! whether the skip case's verdict call answered true

[test(description = "A home's census files merge into one table - every key summed over the files, the keys' union, a note flag set in one file set in the merge - with another home's file and a file of no home left out; the verdict gets the merged table and the whole flag the run passes; a named folder holding no file of a home reads as a failed verdict; an unset folder skips loudly and its verdict never runs")]
def test_kernel_census_merge(t : T?) {
    let folder = path_join(test_temp_dir(), "kernel_census")
    mkdir_rec(folder)
    census_file_at(folder, "metal_1.json", { "k_a" => 2l, "k_b" => 0l, "@metal_crown.x" => 1l })
    census_file_at(folder, "metal_2.json", { "k_a" => 3l, "k_c" => 5l, "@vk_routed" => 2l })
    census_file_at(folder, "vulkan_1.json", { "k_a" => 100l })
    census_file_at(folder, "notes.json", { "k_a" => 1000l })
    var inscope m <- kernel_census_merged(folder, CENSUS_METAL)
    t |> equal(m.files, 2, "the two Metal files merge")
    t |> equal(m.cov?["k_a"] ?? -1l, 5l, "a key both files hold sums; no other file adds to it")
    t |> equal(m.cov?["k_c"] ?? -1l, 5l, "a key one file holds keeps its count")
    t |> success(key_exists(m.cov, "k_b"), "a kernel at zero stays a key: the union")
    t |> equal(m.cov?["@metal_crown.x"] ?? 0l, 1l, "a flag one file set is set")
    t |> equal(m.cov?["@vk_routed"] ?? 0l, 2l, "a note sums")
    var wholes : array<bool>
    for (whole in [false, true]) {
        with_kernel_census(t, folder, CENSUS_METAL, whole) $(cov, got) {
            t |> equal(cov?["k_a"] ?? -1l, 5l, "the verdict reads the merged table")
            wholes |> push(got)
        }
    }
    t |> equal(wholes, [false, true], "the verdict gets the whole flag the run passes")
    var inscope none <- kernel_census_merged(folder, "cuda")
    t |> equal(none.files, 0, "a home with no census file in the folder merges none")
    t |> equal(census_read_of(folder, none.files, true), CensusRead.fail_empty,
        "a home with no census file in a whole run's folder fails the verdict")
    t |> run("an unset census folder skips loudly") @(t : T?) {
        g_census_verdict_ran = with_kernel_census(t, "", CENSUS_METAL, false) $(_cov, _whole) {
            t |> failure("the verdict ran with no census folder")
        }
    }
    t |> success(!g_census_verdict_ran, "the skip answers false")
}

[test(description = "A census folder holding no file of the home fails the verdict of a whole run through `with_kernel_census` itself and skips a narrowed run's, and a failure too is a census file that does not parse: it adds no key, counts as no file, and is named in the failure")]
def test_kernel_census_fail_and_corrupt(t : T?) {
    let folder = path_join(test_temp_dir(), "kernel_census_corrupt")
    mkdir_rec(folder)
    var ran = false
    let whole = probe_counts() $(p) {
        ran = with_kernel_census(p, folder, CENSUS_METAL, true) $(_cov, _whole) {
            p |> failure("the verdict ran over an empty folder")
        }
    }
    t |> equal(whole, int2(1, 0), "a whole run's empty folder is one failure, the verdict unrun")
    t |> success(!ran, "and the read answers false")
    let narrowed = probe_counts() $(p) {
        ran = with_kernel_census(p, folder, CENSUS_METAL, false) $(_cov, _whole) {
            p |> failure("the verdict ran over an empty folder")
        }
    }
    t |> equal(narrowed, int2(0, 1), "a narrowed run's empty folder is one skip, the verdict unrun")
    t |> success(!ran, "and that read answers false too")
    census_file_at(folder, "metal_1.json", { "k_a" => 2l })
    t |> success(fwrite(path_join(folder, "metal_2.json"), "\{\"k_a\": 40, oops"), "a cut file is planted")
    var inscope m <- kernel_census_merged(folder, CENSUS_METAL)
    t |> equal(m.files, 1, "the corrupt file counts as no file")
    t |> equal(m.cov?["k_a"] ?? -1l, 2l, "and adds no key")
    t |> equal(length(m.corrupt), 1, "and is named as corrupt")
    var judged = false
    let cut = probe_fails() $(p) {
        judged = with_kernel_census(p, folder, CENSUS_METAL, false) $(_cov, _whole) {
            p |> failure("the verdict ran over an undercounted census")
        }
    }
    t |> equal(cut, 1, "a corrupt file beside a good one is one failure, the verdict unrun")
    t |> success(!judged, "and the read answers false")
}

[test(description = "A census reset under a named folder keeps the dispatches before it in the process's sum, which `kernel_census_write_in` writes with the notes and the dispatches since into one file a home that merges back; a reset with no folder drops them, and a home the build lacks writes no file")]
def test_kernel_census_write(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let folder = path_join(test_temp_dir(), "kernel_census_write")
        var why : string
        rmdir_rec(folder, why)
        g_kcov_folded["fx_kernel"] = 3l
        kernel_census_reset_metal_in(folder)
        t |> equal(metal_kernel_coverage()?["fx_kernel"] ?? 0l, 0l, "the reset clears the engine's count")
        g_kcov_folded["fx_kernel"] = 2l
        kernel_census_note_add("@fx_note", 4l)
        kernel_census_write_in(folder)
        kernel_census_write_in(folder)
        var inscope m <- kernel_census_merged(folder, CENSUS_METAL)
        t |> equal(m.files, 1, "one file a home, written over")
        t |> equal(m.cov?["fx_kernel"] ?? -1l, 5l, "the dispatches before the reset and since")
        t |> equal(m.cov?["@fx_note"] ?? -1l, 4l, "the notes beside them")
        static_if (!typeinfo builtin_module_exists(vulkan)) {
            var inscope vk <- kernel_census_merged(folder, CENSUS_VULKAN)
            t |> equal(vk.files, 0, "a home the build lacks writes no file")
        }
        g_kcov_folded["fx_kernel"] = 7l
        kernel_census_reset_metal_in("")
        g_kcov_folded["fx_other"] = 1l
        kernel_census_write_in(folder)
        var inscope dropped <- kernel_census_merged(folder, CENSUS_METAL)
        t |> equal(dropped.cov?["fx_kernel"] ?? -1l, 3l, "a reset with no folder drops its dispatches")
        kernel_census_reset_metal_in("")
        kernel_census_notes_reset()
    } else {
        t |> skip("das_metal is not built: no census counter to drive")
    }
}

//! `n` kernels counted once each, named apart from every census
//! entry, beside every one of `blinds` at zero
def private planted(blinds : array<string>; n : int) : table<string; int64> {
    var cov <- {for (b in blinds); b => 0l}
    for (i in range(n)) {
        cov["fx_kernel_{i}"] = 1l
    }
    return <- cov
}

//! the first of `entries` that no other entry opens and that opens
//! none, of the ones `keep` holds: its hits count for itself alone
def private lone_entry(entries : array<string>; keep : block<(e : string) : bool>) : string {
    for (e in entries) {
        continue if (!invoke(keep, e))
        var alone = true
        for (o in entries) {
            alone &&= o == e || (!starts_with(o, e) && !starts_with(e, o))
        }
        return e if (alone)
    }
    return ""
}

//! the Metal verdict's failed asserts and skips on `cov`
def private metal_probe(cov : table<string; int64>; whole : bool) : int2 {
    return probe_counts() $(p) {
        metal_census_verdict(p, cov, whole)
    }
}

[test(description = "The Metal census verdict on planted tables: a blind entry a cell dispatched fails, a crown-conditional one is skipped under its `@metal_crown.` note and fails without it, the floor of 40 dispatched kernels asserts only on a whole run and counts no note key")]
def test_metal_census_verdict_branches(t : T?) {
    var inscope crowns <- metal_census_crown_entries()
    var inscope blinds <- metal_census_blind_entries()
    let plain = lone_entry(blinds) $(e) => !key_exists(crowns, e)
    let crowned = lone_entry(blinds) $(e) => key_exists(crowns, e)
    t |> success(!empty(plain) && !empty(crowned), "a plain and a crowned blind entry stand alone")
    var inscope floor <- planted(blinds, 40)
    t |> equal(metal_probe(floor, true), int2(0, 0), "40 kernels on a whole run hold the floor")
    var inscope short <- planted(blinds, 39)
    t |> equal(metal_probe(short, true).x, 1, "39 kernels on a whole run fail the floor")
    t |> equal(metal_probe(short, false).x, 0, "a run that is not whole asserts no floor")
    short["@fx_note"] = 1l
    t |> equal(metal_probe(short, true).x, 1, "a note key is no dispatched kernel")
    var inscope hit <- clone_to_move(floor)
    hit[plain] = 2l
    t |> equal(metal_probe(hit, false).x, 1, "a dispatched blind entry fails: {plain}")
    var inscope crown_hit <- clone_to_move(floor)
    crown_hit[crowned] = 2l
    t |> equal(metal_probe(crown_hit, false), int2(1, 0), "a crowned entry dispatched off its crown fails")
    crown_hit["@metal_crown.{crowns?[crowned] ?? ""}"] = 1l
    t |> equal(metal_probe(crown_hit, false), int2(0, 1), "under its crown's note it skips: {crowned}")
}

//! the Vulkan verdict's failed asserts on `cov`
def private vk_fails(cov : table<string; int64>; whole : bool) : int {
    return probe_counts($(p) {
        vulkan_census_verdict(p, cov, whole)
    }).x
}

//! the Vulkan verdict's failed asserts and skips on `cov`
def private vk_probe(cov : table<string; int64>; whole : bool) : int2 {
    return probe_counts($(p) {
        vulkan_census_verdict(p, cov, whole)
    })
}

[test(description = "The Vulkan census verdict on planted tables: a dispatched blind entry fails, a pick-conditional entry is held to a dispatch only where its pick's note holds (`@vk_int8_columns` read over every routed row, `@vk_khr_row_stride` over every DeltaNet row) and skips where its pick holds and a carrier row did not run, a device pick's entry fails dispatched without the pick's `@vk_device.` note and under it is held to a dispatch on a whole run and skips on any other - and the floor of 24 asserts only on a whole run and counts no note key")]
def test_vulkan_census_verdict_branches(t : T?) {
    var inscope blinds <- vulkan_census_blind_entries()
    var inscope picks <- vulkan_census_pick_entries()
    var inscope device_picks <- vulkan_census_device_picks()
    var carrier_entries = 0
    var first_pick_entries = 0
    for (p in values(picks)) {
        carrier_entries += find_index(device_picks, p) < 0 ? 1 : 0
        first_pick_entries += p == device_picks[0] ? 1 : 0
    }
    t |> success(carrier_entries > 0 && first_pick_entries > 0, "the carrier picks and the first device pick each name an entry")
    var inscope floor <- planted(blinds, 24)
    t |> equal(vk_fails(floor, true), 0, "24 kernels on a whole run hold the floor")
    var inscope short <- planted(blinds, 23)
    t |> equal(vk_fails(short, true), 1, "23 kernels on a whole run fail the floor")
    t |> equal(vk_fails(short, false), 0, "a run that is not whole asserts no floor")
    short["@vk_routed"] = 4l
    t |> equal(vk_fails(short, true), 1, "a note key is no dispatched kernel")
    let plain = lone_entry(blinds) $(e) => !key_exists(picks, e)
    var inscope hit <- clone_to_move(floor)
    hit[plain] = 2l
    t |> equal(vk_fails(hit, false), 1, "a dispatched blind entry fails: {plain}")
    var inscope served <- clone_to_move(floor)
    for (k in keys(picks)) {
        served[k] = 1l
    }
    served["@vk_routed"] = 4l
    served[NOTE_VK_DELTANET] = 2l
    t |> equal(vk_fails(served, false), length(picks), "no pick holds: every conditional entry dispatched fails")
    for (pick in device_picks) {
        served["{NOTE_VK_DEVICE}{pick}"] = pick == device_picks[0] ? 0l : 1l
    }
    t |> equal(vk_fails(served, true), carrier_entries + first_pick_entries, "a device pick with no note holds nothing: its dispatched entries fail ({device_picks[0]})")
    served["{NOTE_VK_DEVICE}{device_picks[0]}"] = 1l
    t |> equal(vk_fails(served, true), carrier_entries, "every device pick holds: its entries may dispatch, the carrier picks' still fail")
    served["@vk_int8_columns"] = 1l
    t |> equal(vk_fails(served, true), 1, "the int8 columns hold: every conditional entry but the KHR row stride's may dispatch")
    served[NOTE_VK_KHR_ROW_STRIDE] = 1l
    t |> equal(vk_fails(served, true), 0, "both picks hold: every conditional entry may dispatch")
    let first_pick_entry = lone_entry(blinds) $(e) => (picks?[e] ?? "") == device_picks[0]
    served[first_pick_entry] = 0l
    t |> equal(vk_probe(served, true), int2(1, 0), "a device pick that holds asks a dispatch of its entry on a whole run: {first_pick_entry}")
    t |> equal(vk_probe(served, false), int2(0, length(picks) - carrier_entries), "... and on a run that is not whole every device pick's entry skips")
    served[first_pick_entry] = 1l
    let khr_entry = "tower_clamp_cvt_s_cls_spv"
    t |> equal(picks?[khr_entry] ?? "", "the KHR row stride", "{khr_entry} is conditional on the KHR row stride")
    served[khr_entry] = 0l
    t |> equal(vk_fails(served, true), 1, "the KHR row stride holds over both DeltaNet rows and none dispatched its entry: it fails")
    served[NOTE_VK_DELTANET] = 1l
    t |> equal(vk_probe(served, true), int2(0, 1), "a DeltaNet row did not run: the entry skips")
}

let private VENDOR_AMD = 0x1002u      //! `VkPhysicalDeviceProperties.vendorID` of an AMD device
let private VENDOR_NVIDIA = 0x10DEu   //! ... and of an NVIDIA one

[test(description = "The Vulkan census's device picks by a device's facts: an AMD device with KHR cooperative matrices alone at a 32-lane subgroup under a 32768 B shared-memory cap answers every pick and at a 64-lane subgroup every pick but the KHR mode's, an NVIDIA cm2 device at 49152 B none, an NVIDIA device with no cooperative matrices none, and an NVIDIA device with no cm2 at 36000 B - under the KHR flash tile's footprint, over the row slab's - the KHR-only pick and the flash tile's cap alone")]
def test_vulkan_census_device_answers(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        var inscope picks <- vulkan_census_device_picks()
        var inscope amd <- vulkan_census_device_answers(true, false, 32l, VENDOR_AMD, 32768u)
        t |> equal(length(amd), length(picks), "an AMD KHR-only device at 32768 B answers every device pick")
        var inscope wave64 <- vulkan_census_device_answers(true, false, 64l, VENDOR_AMD, 32768u)
        t |> success(length(wave64) == length(picks) - 1 && find_index(wave64, "a KHR-only device") < 0, "... and at a 64-lane subgroup every pick but the KHR mode's, which the driver leaves for the sdot4 tile")
        var inscope cm2 <- vulkan_census_device_answers(true, true, 32l, VENDOR_NVIDIA, 49152u)
        t |> equal(length(cm2), 0, "an NVIDIA cm2 device at 49152 B answers none")
        var inscope khr <- vulkan_census_device_answers(true, false, 32l, VENDOR_NVIDIA, 36000u)
        t |> equal(length(khr), 2, "a KHR-only device of another vendor at 36000 B answers two picks")
        t |> success(length(khr) == 2 && khr[0] == "a KHR-only device" && khr[1] == "a shared-memory cap under the KHR flash tile's", "... its mode and the flash tile's cap")
        var inscope plain <- vulkan_census_device_answers(false, false, 32l, VENDOR_NVIDIA, 49152u)
        t |> equal(length(plain), 0, "a device with no cooperative matrices at 49152 B answers none: it is no KHR-only device")
    } else {
        t |> skip("dasVulkan is not built: no device pick to answer")
    }
}

[test(description = "qwen3a_encode on a GPU-flavored tower asked on the CPU home refuses by name before it sizes the CPU chain's cblob requant image")]
def test_qwen3a_gpu_image_no_cpu_requant(t : T?) {
    let tw = Qwen3aTower(core = AudioTower(n_mel = 128l, d_model = 32l, n_head = 2l, n_ctx = QWEN3A_TOK_PER_CHUNK,
        dev_backend = TowerDev.metal), n_ch = 4l, proj_dim = 32l, cq8 = true)
    var inscope s <- make_encoder_state(tw.core)
    var inscope cs = Qwen3aConvState()
    var inscope win = MelChunk(n_mel = 128l, n_len = QWEN3A_CHUNK)
    win.data |> resize(128l * QWEN3A_CHUNK)
    cpu_home_refused(t, "qwen3a") $ {
        qwen3a_encode(tw, s, cs, win)
    }
    t |> equal(long_length(cs.xq), 0l, "the refused encode sized no cblob requant image")
}

[test(description = "A GPU-flavored gemma3v image asked on the CPU home refuses by name having sized the residual rows a device chain lands and none of the CPU block scratch")]
def test_gemma3v_gpu_image_no_cpu_scratch(t : T?) {
    let tw = Gemma3vTower(image_px = 28l, patch = 14l, patch_dim = 588l, merge = 2l, n_embd = 8l, n_head = 2l, n_ff = 8l,
        ff_pad = 8l, proj_dim = 8l, dev_backend = TowerDev.metal)
    var inscope st = Gemma3vState()
    var inscope planes : array<float>
    planes |> resize(28l * 28l * 3l)
    var inscope out : array<float>
    cpu_home_refused(t, "gemma3v") $ {
        gemma3v_encode(tw, st, planes, 28l, 28l, out)
    }
    t |> equal(long_length(st.x), 4l * tw.n_embd, "the residual rows sized for a device chain's landing")
    t |> success(empty(st.xb) && empty(st.xb2) && empty(st.qq) && empty(st.h), "no CPU block scratch on the GPU image")
}

[test(description = "A GPU-flavored gemma4v image asked on the CPU home refuses by name having sized the residual rows a device chain lands and none of the CPU block scratch")]
def test_gemma4v_gpu_image_no_cpu_scratch(t : T?) {
    let tw = Gemma4vTower(patch = 16l, patch_dim = 768l, merge = 3l, pos_entries = 3l, n_embd = 8l, n_head = 2l, n_ff = 8l,
        proj_dim = 8l, dev_backend = TowerDev.metal)
    var inscope st = Gemma4vState()
    var inscope planes : array<float>
    planes |> resize(48l * 48l * 3l)
    var inscope out : array<float>
    cpu_home_refused(t, "gemma4v") $ {
        gemma4v_encode(tw, st, planes, 48l, 48l, out)
    }
    t |> equal(long_length(st.x), 9l * tw.n_embd, "the residual rows sized for a device chain's landing")
    t |> success(empty(st.xb) && empty(st.xb2) && empty(st.qq) && empty(st.hg) && empty(st.hu), "no CPU block scratch on the GPU image")
}

[test(description = "A GPU-flavored qwen25v image asked on the CPU home refuses by name having sized the merger rows a device chain lands and none of the CPU block scratch")]
def test_qwen25v_gpu_image_no_cpu_scratch(t : T?) {
    let tw = Qwen25vTower(patch = 14l, patch_dim = 588l, merge = 2l, win_px = 28l, n_embd = 8l, n_head = 2l, n_ff = 8l,
        ff_pad = 8l, proj_dim = 8l, dev_backend = TowerDev.metal)
    var inscope st = Qwen25vState()
    var inscope planes : array<float>
    planes |> resize(28l * 28l * 3l)
    var inscope out : array<float>
    cpu_home_refused(t, "qwen25v") $ {
        qwen25v_encode(tw, st, planes, 28l, 28l, out)
    }
    t |> equal(long_length(st.mout), tw.proj_dim, "the merger rows sized for a device chain's landing")
    t |> success(empty(st.x) && empty(st.xn) && empty(st.qq) && empty(st.hg) && empty(st.m0), "no CPU block scratch on the GPU image")
}

[test(description = "A GPU-flavored deepstack qwen3v image asked on the CPU home refuses by name having sized none of the CPU block or deepstack-tap scratch")]
def test_qwen3v_gpu_image_no_cpu_scratch(t : T?) {
    let tw = Qwen3vTower(patch = 16l, patch_dim = 768l, merge = 2l, pos_side = 2l, n_embd = 8l, n_head = 2l, n_ff = 8l,
        ff_pad = 8l, proj_dim = 8l, n_deepstack = 1l, dev_backend = TowerDev.metal)
    var inscope st = Qwen3vState()
    var inscope planes : array<float>
    planes |> resize(32l * 32l * 3l)
    var inscope out : array<float>
    cpu_home_refused(t, "qwen3v") $ {
        qwen3v_encode(tw, st, planes, 32l, 32l, out)
    }
    t |> equal(long_length(st.ds_slice), tw.proj_dim, "the merger staging sized for a device chain's landing")
    t |> success(empty(st.x) && empty(st.xn) && empty(st.qkv) && empty(st.hu) && empty(st.m0) && empty(st.ds_mid), "no CPU block or deepstack-tap scratch on the GPU image")
}

def private metal_chain_declines_cpu_image(t : T?; what : string; encode : block<() : void>) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope d0 <- gpu_tower_declines(TowerFamily.vision)
        let f0 = d0?["flavor"] ?? 0l
        try {
            invoke(encode)
        } recover {
            to_log(LOG_INFO, "{what}: the empty CPU image's encode stopped past the Metal chain's decline\n")
        }
        var inscope d1 <- gpu_tower_declines(TowerFamily.vision)
        t |> equal((d1?["flavor"] ?? 0l) - f0, 1l, "{what}: the Metal chain declined the CPU image on its home, not its quant")
    } else {
        t |> skip("the Metal block chain's home check - no das_metal in this build")
    }
}

[test(description = "On a das_metal build a CPU-home gemma3v image that is not q8, encoded outside the CPU-home scope, is declined by the Metal block chain on its home - one flavor decline counted - whatever its quant")]
def test_gemma3v_metal_chain_declines_cpu_image(t : T?) {
    let tw = Gemma3vTower(image_px = 28l, patch = 14l, patch_dim = 588l, merge = 2l, n_embd = 64l, n_head = 1l, n_ff = 64l, ff_pad = 64l, proj_dim = 64l)
    var inscope st = Gemma3vState()
    var inscope planes : array<float>
    planes |> resize(28l * 28l * 3l)
    var inscope out : array<float>
    metal_chain_declines_cpu_image(t, "gemma3v") $ {
        gemma3v_encode(tw, st, planes, 28l, 28l, out)
    }
}

[test(description = "On a das_metal build a CPU-home gemma4v image of bf16 blocks, not q8, encoded outside the CPU-home scope, is declined by the Metal block chain on its home - one flavor decline counted - whatever its quant")]
def test_gemma4v_metal_chain_declines_cpu_image(t : T?) {
    let tw = Gemma4vTower(patch = 16l, patch_dim = 768l, merge = 3l, pos_entries = 3l, n_embd = 64l, n_head = 1l, n_ff = 64l,
        proj_dim = 64l, blk_bf16 = true, layer_w = 8l, layer_w_stride = 8l)
    var inscope st = Gemma4vState()
    var inscope planes : array<float>
    planes |> resize(48l * 48l * 3l)
    var inscope out : array<float>
    metal_chain_declines_cpu_image(t, "gemma4v") $ {
        gemma4v_encode(tw, st, planes, 48l, 48l, out)
    }
}

[test(description = "On a das_metal build a CPU-home qwen3v image that is not q8, encoded outside the CPU-home scope, is declined by the Metal block chain on its home - one flavor decline counted - whatever its quant")]
def test_qwen3v_metal_chain_declines_cpu_image(t : T?) {
    let tw = Qwen3vTower(patch = 16l, patch_dim = 768l, merge = 2l, pos_side = 2l, n_embd = 64l, n_head = 1l, n_ff = 64l, ff_pad = 64l, proj_dim = 64l)
    var inscope st = Qwen3vState()
    var inscope planes : array<float>
    planes |> resize(32l * 32l * 3l)
    var inscope out : array<float>
    metal_chain_declines_cpu_image(t, "qwen3v") $ {
        qwen3v_encode(tw, st, planes, 32l, 32l, out)
    }
}

def private write_tokenizer_snapshot(dir : string) : bool {
    let config = "\{\"model_type\":\"llama\",\"vocab_size\":4,\"eos_token_id\":[3]\}"
    let tokenizer = ("\{\"model\":\{\"type\":\"BPE\",\"vocab\":\{\"a\":0,\"b\":1,\"ab\":2\},\"merges\":[\"a b\"]\},"
        + "\"added_tokens\":[\{\"id\":3,\"content\":\"<|end|>\",\"special\":true\}],"
        + "\"pre_tokenizer\":\{\"type\":\"Split\",\"pattern\":\{\"Regex\":\"\\\\p\{N\}\{1,3\}\"\}\}\}")
    let config_tok = "\{\"bos_token\":\"<|end|>\",\"add_bos_token\":false\}"
    return (fwrite(path_join(dir, "config.json"), config) && fwrite(path_join(dir, "tokenizer.json"), tokenizer)
        && fwrite(path_join(dir, "tokenizer_config.json"), config_tok))
}

[test(description = "A snapshot directory holding config.json, tokenizer.json and tokenizer_config.json and no weight file loads as a byte-level BPE tokenizer: llama3's split regex names llama-bpe, the merge joins its pair, the added token is control and the specials read off the two configs")]
def test_tokenizer_snapshot_without_weights(t : T?) {
    let dir = path_join(test_temp_dir(), "dasllama_tokenizer_snapshot")
    mkdir_rec(dir)
    t |> success(write_tokenizer_snapshot(dir), "the snapshot's three files are written")
    var tk <- load_tokenizer_auto(dir)
    t |> equal(tk.kind, TokKind.bpe, "a snapshot tokenizer is byte-level BPE")
    t |> equal(tk.bpe.pre, "llama-bpe", "llama3's three-digit split names llama-bpe")
    t |> equal(length(tk.bpe.vocab), 4, "three pieces and the added token")
    t |> equal(tk.bpe.token_type[3], 3l, "the special added token is control")
    t |> equal(tk.bpe.bos_id, 3l, "BOS off tokenizer_config.json's spelling")
    t |> equal(tk.bpe.eos_id, 3l, "EOS off config.json's list")
    t |> success(!tk.bpe.add_bos, "add_bos_token false")
    var inscope ids <- encode(tk, "ab", false)
    t |> equal(length(ids), 1, "the merge joins a and b: {ids}")
    t |> equal(ids[0], 2l, "into the piece ab")
    delete tk
}

[test(description = "The piece cache of the byte-level BPE encode answers a piece seen before with the ids its merge made: a text of repeated pieces encodes to the same ids with the cache on and off, its hits rising only when on; a second tokenizer's encode reads none of the first one's pieces")]
def test_bpe_piece_cache(t : T?) {
    let dir = path_join(test_temp_dir(), "dasllama_tokenizer_piece_cache")
    mkdir_rec(dir)
    t |> success(write_tokenizer_snapshot(dir), "the snapshot's three files are written")
    var tk <- load_tokenizer_auto(dir)
    var tk2 <- load_tokenizer_auto(dir)
    let text = "ab abab b a ab abab b a ab 123 ab abab"
    let was = get_bpe_piece_cache()
    set_bpe_piece_cache(false)
    let h0 = bpe_piece_cache_hits()
    var inscope plain <- encode(tk, text, false)
    t |> equal(bpe_piece_cache_hits() - h0, 0l, "off, no piece is answered from the cache")
    set_bpe_piece_cache(true)
    let h1 = bpe_piece_cache_hits()
    var inscope first <- encode(tk, text, false)
    let within = bpe_piece_cache_hits() - h1
    var inscope again <- encode(tk, text, false)
    let across = bpe_piece_cache_hits() - h1 - within
    t |> success(!empty(plain) && within > 0l && across > within, "on, the repeated pieces hit inside one text ({within}) and every piece of the same text again ({across})")
    t |> success(length(plain) == length(first) && length(plain) == length(again), "the three encodes make as many ids ({length(plain)})")
    var same = length(plain) == length(first) && length(plain) == length(again)
    for (i in range(same ? length(plain) : 0)) {
        same &&= plain[i] == first[i] && plain[i] == again[i]
    }
    t |> success(same, "the cached encodes' ids are the merged ones")
    let h2 = bpe_piece_cache_hits()
    var inscope other <- encode(tk2, "ab", false)
    t |> equal(bpe_piece_cache_hits() - h2, 0l, "another tokenizer's first piece is merged, not read from the first one's cache")
    t |> success(length(other) == 1 && other[0] == 2l, "... into the piece ab")
    set_bpe_piece_cache(was)
    delete tk
    delete tk2
}

[test(description = "A codepoint's class - letter, number, mark, whitespace - read off the low table equals the class the range search and the whitespace list give, for every codepoint; the classes of a letter, a digit, a space and a combining mark differ, and a codepoint past the table reads its range")]
def test_unicode_class_table(t : T?) {
    var off = 0
    var first = -1
    for (c in range(0x110000)) {
        if (cpt_class_read(c) != cpt_class_searched(c)) {
            off++
            first = first < 0 ? c : first
        }
    }
    t |> equal(off, 0, "every codepoint's class is the searched one (the first that differs: {first})")
    t |> success(cpt_is_letter('a') && !cpt_is_number('a') && !cpt_is_whitespace('a'), "a is a letter")
    t |> success(cpt_is_number('7') && !cpt_is_letter('7'), "7 is a number")
    t |> success(cpt_is_whitespace(' ') && cpt_is_whitespace(12288) && !cpt_is_letter(' '), "the space and the ideographic space are whitespace")
    t |> success(cpt_is_mark(769) && !cpt_is_letter(769), "the combining acute is a mark")
    t |> success(cpt_is_letter(19968) && cpt_is_number(120782) && !cpt_is_whitespace(19968), "past the table a CJK ideograph is a letter and a mathematical digit a number")
}

//! the one-layer fixture as its checkpoint folder writes it: each tensor's folder name, GGUF name and folder shape (`d1`, `d2`
//! 0 where the shape ends) - the GGUF's dims are the shape reversed
def private folder_tensors() {
    return <- [(hf = "fc.weight", gg = "fc.weight", d0 = 256, d1 = 256, d2 = 0),
        (hf = "candidate_selector.hidden_projection.weight", gg = "selector_hidden.weight", d0 = 256, d1 = 256, d2 = 0),
        (hf = "candidate_selector.predecessor_codebook", gg = "selector_predecessor.weight", d0 = 4, d1 = 256, d2 = 0),
        (hf = "candidate_selector.successor_codebook", gg = "selector_successor.weight", d0 = 4, d1 = 256, d2 = 0),
        (hf = "hidden_norm.weight", gg = "enc.output_norm.weight", d0 = 256, d1 = 0, d2 = 0),
        (hf = "norm.weight", gg = "output_norm.weight", d0 = 256, d1 = 0, d2 = 0),
        (hf = "layers.0.self_attn.q_proj.weight", gg = "blk.0.attn_q.weight", d0 = 256, d1 = 256, d2 = 0),
        (hf = "layers.0.self_attn.k_proj.weight", gg = "blk.0.attn_k.weight", d0 = 128, d1 = 256, d2 = 0),
        (hf = "layers.0.self_attn.v_proj.weight", gg = "blk.0.attn_v.weight", d0 = 128, d1 = 256, d2 = 0),
        (hf = "layers.0.self_attn.o_proj.weight", gg = "blk.0.attn_output.weight", d0 = 256, d1 = 256, d2 = 0),
        (hf = "layers.0.mlp.gate_proj.weight", gg = "blk.0.ffn_gate.weight", d0 = 256, d1 = 256, d2 = 0),
        (hf = "layers.0.mlp.up_proj.weight", gg = "blk.0.ffn_up.weight", d0 = 256, d1 = 256, d2 = 0),
        (hf = "layers.0.mlp.down_proj.weight", gg = "blk.0.ffn_down.weight", d0 = 256, d1 = 256, d2 = 0),
        (hf = "layers.0.attention_conv.kernel_projection.weight", gg = "blk.0.attn_conv_proj.weight", d0 = 16, d1 = 256, d2 = 0),
        (hf = "layers.0.mlp_conv.kernel_projection.weight", gg = "blk.0.ffn_conv_proj.weight", d0 = 16, d1 = 256, d2 = 0),
        (hf = "layers.0.attention_conv.base_kernel", gg = "blk.0.attn_conv_base", d0 = 2, d1 = 2, d2 = 256),
        (hf = "layers.0.mlp_conv.base_kernel", gg = "blk.0.ffn_conv_base", d0 = 2, d1 = 2, d2 = 256),
        (hf = "layers.0.input_layernorm.weight", gg = "blk.0.attn_norm.weight", d0 = 256, d1 = 0, d2 = 0),
        (hf = "layers.0.post_attention_layernorm.weight", gg = "blk.0.ffn_norm.weight", d0 = 256, d1 = 0, d2 = 0),
        (hf = "layers.0.self_attn.q_norm.weight", gg = "blk.0.attn_q_norm.weight", d0 = 128, d1 = 0, d2 = 0),
        (hf = "layers.0.self_attn.k_norm.weight", gg = "blk.0.attn_k_norm.weight", d0 = 128, d1 = 0, d2 = 0)]
}

//! tensor `seed`'s `n` fixture values, each a multiple of 1/64 inside [-2, 2): exact as a BF16 half and as an f32
def private folder_values(seed, n : int) : array<float>
    => <- [for (i in range(n)); float(int(((uint(i) + uint(seed) * 7919u + 7u) * 2654435761u) >> 24u) - 128) / 64.0]

let private FOLDER_CONFIG = "\{\"architectures\":[\"DFlash2DraftModel\"],\"hidden_size\":256,\"intermediate_size\":256,\"num_hidden_layers\":1,\"num_attention_heads\":2,\"num_key_value_heads\":1,\"head_dim\":128,\"rms_norm_eps\":1e-06,\"rope_parameters\":\{\"rope_theta\":1000000\},\"sliding_window\":2048,\"use_sliding_window\":true,\"layer_types\":[\"sliding_attention\"],\"dflash_config\":\{\"block_size\":8,\"mask_token_id\":3,\"target_layer_ids\":[0],\"conv_group_size\":64,\"conv_kernel_size\":2,\"selector_rank\":256,\"selector_top_k\":4\}\}"

//! the fixture as a checkpoint folder `name` in the scratch folder, every tensor BF16: its path back ("" = not written).
//! `moved` adds a half to one fc weight; `stray` adds a tensor the drafter reads under no name
def private synth_dflash_folder(name : string; moved : bool = false; stray : bool = false) : string {
    let folder = scratch_path(name)
    mkdir(folder)
    var ts : array<tuple<name : string; dtype : string; shape : string; data : array<uint8>>>
    for (te, i in folder_tensors(), count()) {
        var vals <- folder_values(i, te.d0 * max(te.d1, 1) * max(te.d2, 1))
        if (moved && i == 0) {
            vals[5] += 0.5
        }
        let shape = te.d2 > 0 ? "[{te.d0},{te.d1},{te.d2}]" : (te.d1 > 0 ? "[{te.d0},{te.d1}]" : "[{te.d0}]")
        ts |> emplace((name = te.hf, dtype = "BF16", shape = shape, data <- half_bytes(vals, true)))
        delete vals
    }
    if (stray) {
        ts |> emplace((name = "layers.0.side_gain.weight", dtype = "BF16", shape = "[4]", data <- half_bytes([1.0, 1.0, 1.0, 1.0], true)))
    }
    let ok = write_safetensors(path_join(folder, "model.safetensors"), ts) && fwrite(path_join(folder, "config.json"), FOLDER_CONFIG)
    delete ts
    return ok ? folder : ""
}

//! the same fixture as a `dflash` GGUF `name` in the scratch folder, every tensor F32 under its GGUF name: its path back
def private synth_dflash_twin(name : string) : string {
    var tens <- folder_tensors()
    var b : array<uint8>
    synth_dflash_head(b, uint64(long_length(tens)))
    var off = 0l
    for (te in tens) {
        var dims <- te.d2 > 0 ? [uint64(te.d2), uint64(te.d1), uint64(te.d0)] : (te.d1 > 0 ? [uint64(te.d1), uint64(te.d0)] : [uint64(te.d0)])
        gguf_tensor_info(b, te.gg, dims, GGML_TYPE_F32, uint64(off))
        delete dims
        off += (int64(te.d0) * int64(max(te.d1, 1)) * int64(max(te.d2, 1)) * 4l + 31l) & ~31l
    }
    gguf_pad_data(b)
    let data0 = long_length(b)
    b |> resize(data0 + off)
    off = 0l
    for (te, i in tens, count()) {
        var vals <- folder_values(i, te.d0 * max(te.d1, 1) * max(te.d2, 1))
        unsafe {
            memcpy(addr(b[data0 + off]), addr(vals[0]), length(vals) * 4)
        }
        off += (long_length(vals) * 4l + 31l) & ~31l
        delete vals
    }
    let p = path_join(scratch_path("."), name)
    fopen(p, "wb") $(f) {
        fwrite(f, b)
    }
    delete b
    delete tens
    return p
}

[test(description = "A block drafter's checkpoint folder (config.json beside a BF16 model.safetensors) is a source of the drafter's image: its CPU lane mints once into an image beside the folder and maps back with no mint; every plane, codebook and float row is the same fixture's F32 GGUF twin's bit for bit, with the folder's target layer 0 the trunk's first; the first fc block is the Q8_0 rule over its floats (the scale the block's largest magnitude over 127 as a half, every quant within half a scale plus the half's own rounding); a folder with one fc weight moved mints other planes (control); a folder carrying a tensor the loader reads under no name is refused with no panic.")]
def test_dflash_folder_source(t : T?) {
    let folder = synth_dflash_folder("folder_dflash")
    t |> success(!empty(folder), "wrote the drafter folder")
    return if (empty(folder))
    var mints = 0l
    var f <- mint_lane(folder, DFLASH_LANE_CPU, mints)
    t |> success(f.ok, "the folder loads: '{f.why}'")
    return if (!f.ok)
    t |> equal(mints, 1l, "the folder's first load mints")
    t |> success(stat(image_path_for(folder, DFLASH_LANE_CPU)).is_valid, "... its image beside the folder")
    var g <- mint_lane(synth_dflash_twin("folder_dflash_twin.gguf"), DFLASH_LANE_CPU, mints)
    t |> success(g.ok, "the F32 GGUF twin loads: '{g.why}'")
    if (g.ok) {
        t |> success(f.fc.fmt == KqFmt.q8 && f.wq[0].fmt == KqFmt.q8 && f.sel_prev.fmt == KqFmt.q8, "a float tensor serves as Q8_0")
        t |> success(length(f.blob) == length(g.blob) && mismatch_exact(f.blob, g.blob, 0, 0, length(g.blob)) == 0, "the GEMV planes are the twin's ({length(f.blob)} bytes)")
        t |> success(length(f.book_q) == length(g.book_q) && mismatch_exact(f.book_q, g.book_q, 0, 0, length(g.book_q)) == 0, "the codebooks are the twin's ({length(f.book_q)} bytes)")
        var fbits <- f32_bits(f.fblob)
        var gbits <- f32_bits(g.fblob)
        t |> success(length(fbits) == length(gbits) && first_mismatch(fbits, gbits) < 0, "the norms and conv bases are the twin's ({length(fbits)} floats)")
        delete fbits
        delete gbits
        t |> success(f.dim == g.dim && f.hidden == g.hidden && f.n_heads == g.n_heads && f.n_kv == g.n_kv && f.hs == g.hs && f.nblock == g.nblock
            && f.conv_k == g.conv_k && f.conv_g == g.conv_g && f.rank == g.rank && f.topk == g.topk && f.window == g.window && f.mask_id == g.mask_id
            && f.vocab == g.vocab && f.eps == g.eps && f.theta == g.theta, "the geometry, the block, the selector and the rope read as the twin's")
        t |> equal(f.target_layers[0], 0l, "the folder's target layer id 0 is the trunk's first layer, as the twin's 1")
    }
    //! the Q8_0 rule on fc's first block: two scale bytes, then 32 quants
    var vals <- folder_values(0, 32)
    var amax = 0.0
    for (v in vals) {
        amax = max(amax, abs(v))
    }
    let half = uint(f.blob[f.fc.off]) | (uint(f.blob[f.fc.off + 1l]) << 8u)
    let scale = f16_to_f32(half)
    t |> equal(half, f32_to_f16(amax / 127.0), "the block's scale is its largest magnitude over 127, as a half")
    var far = 0.0
    for (v, i in vals, count()) {
        let q = int(f.blob[f.fc.off + 2l + int64(i)])
        far = max(far, nan_wide_diff(float(q < 128 ? q : q - 256) * scale, v))
    }
    let bound = 0.5 * (amax / 127.0) + 127.0 * abs(scale - amax / 127.0) + 1.0e-6   //! the quants round under the unrounded scale; the stored half then moves each by at most 127 of its own rounding
    t |> success(far <= bound, "every quant sits within half a scale of its float, the stored half's rounding allowed (furthest {far}, bound {bound})")
    var far_off = 0.0   //! the control: the quants against their floats in reverse order
    for (i in range(32)) {
        let q = int(f.blob[f.fc.off + 2l + int64(i)])
        far_off = max(far_off, nan_wide_diff(float(q < 128 ? q : q - 256) * scale, vals[31 - i]))
    }
    t |> success(is_finite(scale) && far_off > bound, "control: the quants against their floats reversed land outside the bound (furthest {far_off})")
    delete vals
    let m0 = dflash_mints()
    var warm <- load_dflash_drafter(folder, DFLASH_LANE_CPU)
    t |> success(warm.ok && dflash_mints() == m0, "the folder's image maps back with no mint")
    var moved <- mint_lane(synth_dflash_folder("folder_dflash_moved", true), DFLASH_LANE_CPU, mints)
    t |> success(moved.ok && mismatch_exact(moved.blob, f.blob, 0, 0, length(f.blob)) != 0, "control: one fc weight moved, the planes differ")
    var odd <- mint_lane(synth_dflash_folder("folder_dflash_stray", false, true), DFLASH_LANE_CPU, mints)
    t |> success(!odd.ok && find(odd.why, "folder_dflash_stray") >= 0, "a folder with a tensor the loader reads under no name is refused by its path: '{odd.why}'")
    delete f
    delete g
    delete warm
    delete moved
    delete odd
}

//! the largest distance of codebook `w`'s first four rows in `dr`'s book planes from the float drafter's matrix `ti`
def private book_float_gap(dr : DflashDrafter; w : DflashW; ti : int) : float {
    var worst = 0.0
    for (row in range(4)) {
        var inscope got <- df_book_row(dr, w, 256, row)
        for (i in range(256)) {
            worst = max(worst, nan_wide_diff(got[i], synth_float(ti, int64(row * 256 + i))))
        }
    }
    return worst
}

//! the float fc projection's Q4_K planes as the test encodes them: its quants, its scale rows in the engine's form
def private fc_k4_planes() : tuple<q : array<uint8>; s : array<uint8>> {
    let n = 256l * 256l
    var inscope vals <- [for (e in range64(n)); synth_float(SYNTH_FC, e)]
    let nsb = n / KQ_SB_ELEMS
    var q, s : array<uint8>
    q |> resize(nsb * kq_qsb(KqFmt.k4))
    s |> resize(nsb * kq_ssb(KqFmt.k4))
    quantize_kq_plane(KqFmt.k4, vals, n, q, s, 0l)
    return (q <- q, s <- s)
}

[test(description = "A drafter file whose matrices are floats mints them as Q4_K on the Metal lane and as Q8_0 on the CPU lane: each lane's tags; the Metal lane's fc quants the floats' Q4_K encode and its scale rows that encode's Metal form, not the engine's (control); the Metal lane's codebook rows within a 4-bit step of the floats where the CPU lane's sit within an 8-bit one, both outside their step against another tensor's floats (control); the Metal image mapping back with no second mint; and a float FFN 288 wide - a down projection off whole superblocks - minting that projection as Q8_0 on the Metal lane beside Q4_K planes")]
def test_dflash_float_lanes(t : T?) {
    let p = synth_dflash_file("float_lanes_dflash.gguf", false, true)
    var mints = 0l
    var cpu <- mint_lane(p, DFLASH_LANE_CPU, mints)
    t |> success(cpu.ok, "the float drafter loads on the CPU lane: '{cpu.why}'")
    var metal <- mint_lane(p, DFLASH_LANE_METAL, mints)
    t |> success(metal.ok, "... and on the Metal lane: '{metal.why}'")
    if (cpu.ok && metal.ok) {
        t |> success(cpu.float_fmt == KqFmt.q8 && cpu.fc.fmt == KqFmt.q8 && cpu.sel_prev.fmt == KqFmt.q8 && cpu.wq[0].fmt == KqFmt.q8 && cpu.w1[0].fmt == KqFmt.q8,
            "the CPU lane's float matrices are Q8_0")
        t |> success((metal.float_fmt == KqFmt.k4 && metal.fc.fmt == KqFmt.k4 && metal.sel_h.fmt == KqFmt.k4 && metal.sel_prev.fmt == KqFmt.k4
            && metal.sel_next.fmt == KqFmt.k4 && metal.wq[0].fmt == KqFmt.k4 && metal.w1[0].fmt == KqFmt.k4 && metal.w2[0].fmt == KqFmt.k4), "the Metal lane's are Q4_K")
        t |> success(!empty(metal.kq[int(KqFmt.k4)].q) && empty(metal.blob), "its GEMV planes ride the Q4_K planes, none the Q8_0 blob")
        var inscope enc <- fc_k4_planes()
        var inscope form := enc.s
        metal_kq_scale_form(KqFmt.k4, form)
        let sb0 = int(metal.fc.off / KQ_SB_ELEMS)
        let kq & = metal.kq[int(KqFmt.k4)]
        let q0 = sb0 * int(kq_qsb(KqFmt.k4))
        let s0 = sb0 * int(KQ_STRIP_BYTES)
        let s0_engine = sb0 * int(kq_ssb(KqFmt.k4))
        t |> success(q0 + length(enc.q) <= length(kq.q) && mismatch_exact(kq.q, enc.q, q0, 0, length(enc.q)) == 0, "the fc quants are the floats' Q4_K encode")
        let in_form = s0 + length(form) <= length(kq.s) ? mismatch_exact(kq.s, form, s0, 0, length(form)) : -1
        t |> equal(in_form, 0, "the fc scale rows are that encode's Metal form ({length(form)} bytes at {s0})")
        let in_engine = s0_engine + length(enc.s) <= length(kq.s) ? mismatch_exact(kq.s, enc.s, s0_engine, 0, length(enc.s)) : length(enc.s)
        t |> success(in_engine != 0, "control - the plane does not hold the engine's form of the rows ({in_engine} bytes differ)")
        let gap4 = book_float_gap(metal, metal.sel_prev, SYNTH_PREDECESSOR)
        let gap8 = book_float_gap(cpu, cpu.sel_prev, SYNTH_PREDECESSOR)
        t |> success(gap4 <= 0.1, "the Metal lane's codebook rows sit within a 4-bit step of the floats ({gap4})")
        t |> success(gap8 <= 0.006, "the CPU lane's within an 8-bit step ({gap8})")
        t |> success(gap4 > 4.0 * gap8, "the control - the 4-bit rows sit farther off the floats than the 8-bit ones ({gap4} against {gap8})")
        let off4 = book_float_gap(metal, metal.sel_prev, SYNTH_PREDECESSOR + 1)
        let off8 = book_float_gap(cpu, cpu.sel_prev, SYNTH_PREDECESSOR + 1)
        t |> success(off4 > 0.1 && off8 > 0.006, "the control - against the successor codebook's floats both lanes miss their step ({off4}, {off8})")
        let img = image_path_for(p, DFLASH_LANE_METAL)
        let m0 = dflash_mints()
        var warm <- load_dflash_drafter(img, DFLASH_LANE_METAL)
        t |> equal(dflash_mints() - m0, 0l, "the Metal image maps back with no mint")
        t |> success(warm.float_fmt == KqFmt.k4 && mismatch_exact(warm.book_q, metal.book_q) == 0, "... with the mint's format and planes")
        delete warm
    }
    delete cpu
    delete metal
    let pr = synth_dflash_file("float_ffn288_dflash.gguf", false, true, 288ul)
    var ragged <- mint_lane(pr, DFLASH_LANE_METAL, mints)
    t |> success(ragged.ok, "the float drafter with an FFN 288 wide loads on the Metal lane: '{ragged.why}'")
    if (ragged.ok) {
        t |> success(ragged.w2[0].fmt == KqFmt.q8 && !empty(ragged.blob), "its down projection, rows of 288, mints as Q8_0 into the blob")
        t |> success(ragged.w1[0].fmt == KqFmt.k4 && ragged.fc.fmt == KqFmt.k4, "the control - its rows of 256 mint as Q4_K")
    }
    delete ragged
    for (src in [p, pr]) {
        for (lane in fixed_array(DFLASH_LANE_CPU, DFLASH_LANE_METAL)) {
            remove(image_path_for(src, lane))
        }
        remove(src)
    }
}
