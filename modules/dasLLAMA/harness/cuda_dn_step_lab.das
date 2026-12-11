options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap
options _dasllama_internal = true

// The fused recurrent step at a served step's shape, timed on the CUDA home over synthetic planes: `rows` streams' rows in
// one dispatch, a state slot a row, over `layers` state planes taken in turn - a dispatch then reads a state that no
// dispatch near it left in the card's cache, as a token step's thirty layers do. Microseconds a dispatch and the state
// bytes a second it reads and writes, the best of five chains, by the state's element type and the form of its reads.
//
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 bin/daslang -jit modules/dasLLAMA/harness/cuda_dn_step_lab.das -- [--nvh 32] [--rows 16] [--layers 30]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_kernels_discrete   // DnStepArgs, TokMeta
require dasllama/dasllama_convert   // cvt_f32_to_f16_sat_array
require dasllama/dasllama_math   // reserve_resize
require daslib/clargs
require _cuda_time   // cuda_time_best, hashed
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "Value heads"
    nvh : int = 32
    @clarg_doc = "Key heads"
    nkh : int = 16
    @clarg_doc = "Rows a dispatch, a state slot each, 1 to 16"
    rows : int = 16
    @clarg_doc = "State planes the dispatches of a chain take in turn"
    layers : int = 30
    @clarg_doc = "Rounds of the planes a timed chain makes"
    reps : int = 4
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
}

//! the step's stamps by the state's element type and the form of its reads
enum private StepForm {
    f32_reread
    f32_hold
    half_reread
    half_hold
    wide_reread
    wide_hold
    wide_shuf
}

let private FORM_NAMES = fixed_array("f32 state, read twice", "f32 state, held in registers", "half state, read twice", "half state, held in registers",
    "half state, eight a load, read twice", "half state, eight a load, held in registers", "half state, eight a load, held, sums by shuffles")

def private form_half(form : StepForm) : bool => form != StepForm.f32_reread && form != StepForm.f32_hold

def private form_ensure(form : StepForm) : bool {
    if (form == StepForm.f32_reread) return ensure_dn_step_sig_cls()
    if (form == StepForm.f32_hold) return ensure_dn_step_sig_hold_cls()
    if (form == StepForm.half_reread) return ensure_dn_step_sig_st16_cls()
    if (form == StepForm.half_hold) return ensure_dn_step_sig_hold_st16_cls()
    if (form == StepForm.wide_reread) return ensure_dn_step_sig_wide_st16_cls()
    if (form == StepForm.wide_hold) return ensure_dn_step_sig_wide_hold_st16_cls()
    return ensure_dn_step_sig_wide_shuf_st16_cls()
}

def private form_enc(form : StepForm; var s : void?; bufs : uint64 const[7]; var pc : DnStepArgs; wgs : int64) {
    if (form == StepForm.f32_reread) {
        enc_dn_step_sig_cls(s, bufs, pc, wgs)
    } elif (form == StepForm.f32_hold) {
        enc_dn_step_sig_hold_cls(s, bufs, pc, wgs)
    } elif (form == StepForm.half_reread) {
        enc_dn_step_sig_st16_cls(s, bufs, pc, wgs)
    } elif (form == StepForm.half_hold) {
        enc_dn_step_sig_hold_st16_cls(s, bufs, pc, wgs)
    } elif (form == StepForm.wide_reread) {
        enc_dn_step_sig_wide_st16_cls(s, bufs, pc, wgs)
    } elif (form == StepForm.wide_hold) {
        enc_dn_step_sig_wide_hold_st16_cls(s, bufs, pc, wgs)
    } else {
        enc_dn_step_sig_wide_shuf_st16_cls(s, bufs, pc, wgs)
    }
}

def private hashed_plane(n : int64; amp, off : float; seed : uint) : array<float> {
    var a : array<float>
    a |> reserve_resize(n)
    for (i in range64(n)) {
        a[i] = hashed(uint(i) + seed, amp) + off
    }
    return <- a
}

[export, cold_path]
def main : int {   // nolint:STYLE038 — one linear measurement sweep
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help) {
        print_help(get_command_info(type<Args>), "cuda_dn_step_lab")
        return 0
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    let ds = 128
    let nvh = a.nvh
    let nkh = a.nkh
    let rows = clamp(a.rows, 1, 16)
    let layers = max(a.layers, 1)
    let kd = nkh * ds
    let cd = 2 * kd + nvh * ds
    let di = nvh * ds
    let dconv = 4
    let taps = dconv - 1
    let beta_off = 16
    let g_off = beta_off + rows * nvh
    let a_off = g_off + rows * nvh
    let dt_off = a_off + nvh
    let taps_off = dt_off + nvh
    let wnorm_off = taps_off + cd * dconv
    let hist_off = wnorm_off + ds
    let sm_n = hist_off + rows * 2 * cd * taps
    let state_n = int64(rows) * int64(nvh) * int64(ds * ds)
    var s = g_cud.stream
    var projh <- hashed_plane(int64(rows) * int64(cd + di), 0.3, 0.0, 7u)
    var sth <- hashed_plane(state_n, 0.04, 0.0, 11u)
    var smh <- hashed_plane(int64(sm_n), 0.4, 0.0, 13u)
    for (i in range(nvh)) {
        smh[a_off + i] = -0.4
    }
    var halves <- cvt_f32_to_f16_sat_array(sth)
    var tok <- [for (i in range(rows)); TokMeta(parity = 1u, dnslot = uint(i))]
    let dproj = buf_upload(projh, s)
    let dsm = buf_upload(smh, s)
    let dos = buf_fill(rows * di / 32, 0.0, s)
    let doq = buf_fill(rows * di / 4, 0u, s)
    let dtok = buf_upload(tok, s)
    let dof = buf_fill(rows * di, 0.0, s)
    print("{rows} rows of {nvh} value heads of {ds} over {nkh} key heads, {layers} state planes: a plane is {double(state_n) * 4.0lf / 1048576.0lf:.0f} MB of floats, {double(state_n) * 2.0lf / 1048576.0lf:.0f} MB of halves\n")
    for (fi in range(7)) {
        let form = unsafe(reinterpret<StepForm>(fi))
        if (!form_ensure(form)) {
            print("{FORM_NAMES[fi]}: the stamp did not compile\n")
            continue
        }
        let half = form_half(form)
        var planes <- [for (_l in range(layers)); half ? buf_upload(halves, s) : buf_upload(sth, s)]
        var pc = DnStepArgs(cd = uint(cd), kd = uint(kd), nkh = uint(nkh), ds = uint(ds), dconv = uint(dconv),
            beta_off = uint(beta_off), g_off = uint(g_off), taps_off = uint(taps_off), wnorm_off = uint(wnorm_off),
            a_off = uint(a_off), dt_off = uint(dt_off), hist_off = uint(hist_off), eps = 0.00001, qscale = 0.088,
            out_f32 = 1u, beta_row_stride = uint(nvh), row0 = 0u)
        let us = cuda_time_best(a.reps * layers) $(i) {
            form_enc(form, s, fixed_array(dproj, planes[i % layers], dsm, dos, doq, dtok, dof), pc, int64(nvh * rows))
        }
        let bytes = double(state_n) * (half ? 2.0lf : 4.0lf) * 2.0lf
        print("{FORM_NAMES[fi]}: {us:.1f} us a dispatch, {bytes / us / 1000.0lf:.0f} GB/s of state read and written\n")
        for (b in planes) {
            cuda_mem_free(b)
        }
        delete planes
    }
    for (b in [dproj, dsm, dos, doq, dtok, dof]) {
        cuda_mem_free(b)
    }
    delete projh
    delete sth
    delete smh
    delete halves
    delete tok
    return 0
}
