options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// Two forms of the nvfp4 K/V bytes' decode on the CUDA home, with no model: an e2m1 code's doubled value by three compares
// (`nvfp4kv_quant2`) against a packed table of the eight magnitudes, and a scale byte's half value by early returns
// (`nvfp4kv_scale_half`) against one built with no branch. One decode loop - the mirror's shadow pass's: a scale a
// sub-block of sixteen, two codes a byte - is stamped each pair of forms; every stamp's sums are checked equal to the
// shipped pair's bit for bit before a figure prints. The data fits the card's cache, so a figure is the decode's
// arithmetic: an arm's best round, microseconds a launch between CUDA events, the arms taking turns a round.
//
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 bin/daslang -jit modules/dasLLAMA/harness/cuda_nv4_decode_lab.das -- [--blocks 4096] [--groups 16]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_math   // reserve_resize
require daslib/clargs
require _cuda_time
require _lab_cuda_nv4_decode

[CommandLineArgs]
struct Args {
    @clarg_doc = "The grid: blocks of 256 threads"
    blocks : int = 4096
    @clarg_doc = "Groups of 64 elements a thread decodes"
    groups : int = 16
    @clarg_doc = "Groups the data holds"
    ngroups : int = 4096
    @clarg_doc = "Launches a timed round"
    reps : int = 10
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
}

[export, cold_path]
def main : int {
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help) {
        print_help(get_command_info(type<Args>), "cuda_nv4_decode_lab")
        return 0
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    if (!(ensure_lab_nv4_decode() && ensure_lab_nv4_decode_q() && ensure_lab_nv4_decode_s() && ensure_lab_nv4_decode_qs())) {
        print("kernels refused: {cuda_last_error()}\n")
        return 1
    }
    var data : array<uint>
    data |> reserve_resize(int64(a.ngroups) * 9l)
    for (i in range64(long_length(data))) {
        // a group's ninth word is its four scale bytes, finite and normal as a stored row's
        data[i] = i % 9l == 8l ? ((hash32(uint(i)) & 0x0F0F0F0Fu) | 0x30303030u) : hash32(uint(i) + 0x9100u)
    }
    var s = g_cud.stream
    let ddata = buf_upload(data, s)
    let nthreads = a.blocks * 256
    let outs <- [for (_c in range(4)); cuda_mem_alloc(uint64(nthreads * 4))]
    var pc = LabNv4DecodeArgs(groups = uint(a.groups), ngroups = uint(a.ngroups))
    let launch = $(arm : int) {
        if (arm == 0) {
            enc_lab_nv4_decode(s, fixed_array(ddata, outs[0]), pc, int64(a.blocks))
        } elif (arm == 1) {
            enc_lab_nv4_decode_q(s, fixed_array(ddata, outs[1]), pc, int64(a.blocks))
        } elif (arm == 2) {
            enc_lab_nv4_decode_s(s, fixed_array(ddata, outs[2]), pc, int64(a.blocks))
        } else {
            enc_lab_nv4_decode_qs(s, fixed_array(ddata, outs[3]), pc, int64(a.blocks))
        }
    }
    var sums : array<array<uint>>
    sums |> reserve(4)
    for (arm in range(4)) {
        invoke(launch, arm)
        var h : array<uint>
        h |> reserve_resize(int64(nthreads))
        cuda_memcpy_dtoh(unsafe(addr<void?>(h[0])), outs[arm], uint64(nthreads * 4), s)
        sums |> emplace(h)
    }
    if (!cud_sync()) {
        print("the launches failed ({cuda_last_error()})\n")
        return 1
    }
    let names = fixed_array("the shipped pair", "the code off the table", "the scale with no branch", "both new forms")
    for (arm in range(1, 4)) {
        var bad = 0
        for (x, y in sums[0], sums[arm]) {
            bad += x != y ? 1 : 0
        }
        if (bad != 0) {
            print("{names[arm]}: {bad} of {nthreads} sums differ from the shipped pair's - no figure\n")
            return 1
        }
    }
    var inscope tm <- cuda_race_arms(10, 2, a.reps, 4) $(arm, _i) {
        invoke(launch, arm)
    }
    let codes = double(nthreads) * double(a.groups) * 64.0lf
    print("nvfp4 decode [{a.blocks} blocks x 256 threads, {a.groups} groups a thread = {codes / 1.0e6lf:.0f} M codes a launch, {g_cud.sm_count} SMs]; every form's sums are the shipped pair's bit for bit\n")
    for (arm in range(4)) {
        print("  {names[arm]}: {tm[arm].event:.1f} us a launch = {tm[arm].event / tm[0].event:.3f} of the shipped pair\n")
    }
    return 0
}
