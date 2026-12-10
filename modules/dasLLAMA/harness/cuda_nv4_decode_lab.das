options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// The nvfp4 K/V bytes' decode on the CUDA home, with no model: the shipped pair - an e2m1 code's doubled value off the
// packed table of the eight magnitudes (`nvfp4kv_quant2`) and a scale byte's half value built with no branch
// (`nvfp4kv_scale_half`) - in one decode loop of the mirror's shadow pass's shape: a scale a sub-block of sixteen, two
// codes a byte. The data fits the card's cache, so the figure is the decode's arithmetic: the best round, microseconds a
// launch between CUDA events.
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
    if (!ensure_lab_nv4_decode()) {
        print("kernel refused: {cuda_last_error()}\n")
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
    let dout = cuda_mem_alloc(uint64(nthreads * 4))
    var pc = LabNv4DecodeArgs(groups = uint(a.groups), ngroups = uint(a.ngroups))
    enc_lab_nv4_decode(s, fixed_array(ddata, dout), pc, int64(a.blocks))
    if (!cud_sync()) {
        print("the launch failed ({cuda_last_error()})\n")
        return 1
    }
    var inscope tm <- cuda_race_arms(10, 2, a.reps, 1) $(_arm, _i) {
        enc_lab_nv4_decode(s, fixed_array(ddata, dout), pc, int64(a.blocks))
    }
    let codes = double(nthreads) * double(a.groups) * 64.0lf
    print("nvfp4 decode [{a.blocks} blocks x 256 threads, {a.groups} groups a thread = {codes / 1.0e6lf:.0f} M codes a launch, {g_cud.sm_count} SMs]: {tm[0].event:.1f} us a launch\n")
    return 0
}
