options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
//! The kernels both GPU homes run, written once: a `class template` here carries a kernel's buffers, its
//! argument struct and its body, and each home stamps it under its own dispatch name.
module dasllama_gpu_kernels_common shared public
require dasllama/dasllama_lint public
require daslib/typemacro_boost
require math
require dasllama/dasllama_gpu_math   // ue4m3_half_f32: an NVFP4 codebook's sub-block scale in the selector's walk
require daslib/math_bits   // uint_bits_to_float: the bf16 word form widens each half by its bit shift
require daslib/shader_lingua_franca   // unpackHalf2x16, unpack8: the stored planes' decode helpers
require daslib/ast_boost   // [tag_function(spirv_inline)]: the helpers the SPIR-V emitter visits at their call sites, with no dasSpirv require

struct GkAxpyArgs {
    nelem : uint
    scale : float
    zero : uint    //! 1 = o's old contents ignored
}

//! o = (zero ? 0 : o) + scale * y over nelem elements, one element an invocation
[ |> template_struct_instance]
class template GkAxpy {
    @ssbo @binding = 0 @role = "readwrite" o : array<float>
    @ssbo @binding = 1 @role = "read" y : array<float>
    @kargs ka : GkAxpyArgs

    def axpy_body {
        let i = gl_GlobalInvocationID.x
        if (i < ka.nelem) {
            let base = ka.zero != 0u ? 0.0 : o[i]
            o[i] = base + ka.scale * y[i]
        }
    }
}

struct GkRopeTabArgs {
    rows : uint   //! the rows roped, row r at the tables' row r past their element bases
    qs : uint     //! x's row stride
    col : uint    //! the roped span's first column (a fused [q | k | v] row's q or k slot)
    d : uint      //! the span's width, its heads side by side
    dh : uint     //! the head size
    coff : uint   //! the cos table [pos][dh / 2]'s element base in its binding
    soff : uint   //! the sin table's element base in its binding, laid out as the cos table
}

//! the rotary embedding over a span of rows in place from per-position tables: row r turns each pair of each head by
//! the tables' angle j at row r - NEOX the pairs (j, j + dh / 2), the CPU `rope_neox_tab_rows` (the vision mrope tables),
//! else the adjacent pairs (2j, 2j + 1), the CPU `rope_rows`; one pair an invocation over rows * d / 2
[ |> template_struct_instance]
class template GkRopeTab {
    @template_constant NEOX : bool = false
    @ssbo @binding = 0 @role = "readwrite" x : array<float>
    @ssbo @binding = 1 @role = "read" cos_t : array<float>
    @ssbo @binding = 2 @role = "read" sin_t : array<float>
    @kargs pa : GkRopeTabArgs

    def pair_first(hb, j : uint) : uint {
        static_if (NEOX) {
            return hb + j
        } else {
            return hb + 2u * j
        }
    }

    def pair_partner_dist(hh : uint) : uint {
        static_if (NEOX) {
            return hh
        } else {
            return 1u
        }
    }

    def rope_tab_body {
        let gid = gl_GlobalInvocationID.x
        let half = pa.d / 2u
        if (gid < pa.rows * half) {
            let r = gid / max(half, 1u)
            let pi = gid % max(half, 1u)
            let hh = max(pa.dh / 2u, 1u)
            let j = pi % hh
            let i0 = pair_first(r * pa.qs + pa.col + (pi / hh) * pa.dh, j)
            let i1 = i0 + pair_partner_dist(hh)
            let tb = r * hh + j
            let cv = cos_t[pa.coff + tb]
            let sv = sin_t[pa.soff + tb]
            let v0 = x[i0]
            let v1 = x[i1]
            x[i0] = v0 * cv - v1 * sv
            x[i1] = v0 * sv + v1 * cv
        }
    }
}

struct GkConcatArgs {
    c : uint          //! x's row width
    rc : uint         //! the residual columns, read only under `with_res`
    rs : uint         //! the residual rows' stride: 0 broadcasts one row to every position
    f0s : uint        //! the F0 column's row stride
    ns : uint         //! the noise column's row stride
    with_res : uint   //! 1 = the residual columns follow x
    width : uint      //! the output row width, the columns past the last input zero
    rows : uint
}

//! o [rows][width] = cat(x [rows][c], res at stride rs under `with_res`, f0 at stride f0s, nd at stride ns), zero-padded to
//! width - the CPU `concat_rows`; one element an invocation
[ |> template_struct_instance]
class template GkConcat {
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "read" res : array<float>
    @ssbo @binding = 2 @role = "read" f0 : array<float>
    @ssbo @binding = 3 @role = "read" nd : array<float>
    @ssbo @binding = 4 @role = "write" o : array<float>
    @kargs ka : GkConcatArgs

    def concat_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < ka.rows * ka.width) {
            let w = max(ka.width, 1u)
            let r = gid / w
            let j = gid % w
            let rc = ka.with_res != 0u ? ka.rc : 0u
            var v = 0.0
            if (j < ka.c) {
                v = x[r * ka.c + j]
            } elif (j < ka.c + rc) {
                v = res[r * ka.rs + (j - ka.c)]
            } elif (j == ka.c + rc) {
                v = f0[r * ka.f0s]
            } elif (j == ka.c + rc + 1u) {
                v = nd[r * ka.ns]
            }
            o[gid] = v
        }
    }
}

struct GkPkRowsArgs {
    rows : uint
    width : uint   //! the floats a row copies
    ss : uint      //! src's row stride
    sc : uint      //! src's first column
    sr0 : uint     //! src's first row
    ds : uint      //! dst's row stride
    dc : uint      //! dst's first column
    dr0 : uint     //! dst's first row
}

//! `rows` rows of `width` floats from src [.][ss] at column sc, rows sr0.., into dst [.][ds] at column dc, rows dr0.. - the
//! Pocket chains' row copy (a conv's window behind its carry, a carry's tail to its head, the K and V columns into their
//! caches, the sample column out); the ELU stamp maps each value on the way (the CPU `elu_rows` before a conv); one element an invocation
[ |> template_struct_instance]
class template GkPkRows {
    @template_constant ELU : bool = false
    @ssbo @binding = 0 @role = "read" src : array<float>
    @ssbo @binding = 1 @role = "write" dst : array<float>
    @kargs pa : GkPkRowsArgs

    def pk_rows_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.rows * pa.width) {
            let w = max(pa.width, 1u)
            let r = gid / w
            let j = gid % w
            var v = src[(pa.sr0 + r) * pa.ss + pa.sc + j]
            static_if (ELU) {
                v = max(v, 0.0) + min(exp(v) - 1.0, 0.0)
            }
            dst[(pa.dr0 + r) * pa.ds + pa.dc + j] = v
        }
    }
}

struct GkSigSumArgs {
    t : uint       //! the rows
    nb : uint      //! the logits summed a row
    ls : uint      //! the logit rows' stride
    speed : float  //! the divisor of each row's sum
}

//! raw[r] = (the sum of sigmoid(logits[r][j]) over j < nb, in j order) / speed - the CPU `styletts2_durations`' raw
//! durations (the CPU divides; a reciprocal multiply rounds a raw duration apart from it); one row an invocation
[ |> template_struct_instance]
class template GkSigSum {
    @ssbo @binding = 0 @role = "read" logits : array<float>
    @ssbo @binding = 1 @role = "write" raw : array<float>
    @kargs pa : GkSigSumArgs

    def sigsum_body {
        let r = gl_GlobalInvocationID.x
        if (r < pa.t) {
            var acc = 0.0
            var j = 0u
            while (j < pa.nb) {
                acc += sigmoid_f32(logits[r * pa.ls + j])
                j++
            }
            raw[r] = acc / pa.speed
        }
    }
}

struct GkSourceArgs {
    n : uint            //! the samples, frames * up
    nlow : uint         //! the phase frames, `resize_len(n, 1 / up)`
    nh : uint           //! the harmonics
    up : uint
    sr : float
    sine_amp : float
    noise_std : float
    voiced_thr : float
    seed : uint         //! the own noise draw's key
    woff : uint         //! the source linear's weight row [nh] in the slab
    boff : uint         //! its bias [1] in the slab
}

//! the phase per frame lowc [nh][nlow] as the running sum of the increments - TORCH: the double accumulator as a two-float
//! sum carrying its rounding error, else the plain float sum; one workgroup, invocation h < nh walks its harmonic
[ |> template_struct_instance]
class template GkSrcCumsum {
    @template_constant TORCH : bool = false
    @ssbo @binding = 0 @role = "read" low : array<float>
    @ssbo @binding = 1 @role = "write" lowc : array<float>
    @kargs pa : GkSourceArgs

    def src_cumsum_body {
        let h = gl_LocalInvocationID.x
        if (h < pa.nh) {
            var acc = 0.0
            var lo = 0.0
            var k = 0u
            while (k < pa.nlow) {
                let x = low[h * pa.nlow + k]
                static_if (TORCH) {
                    tts_two_sum_add(acc, lo, x)
                } else {
                    acc += x
                }
                lowc[h * pa.nlow + k] = tts_phase_rad(acc, pa.up)
                k++
            }
        }
    }
}

//! the source's own noise draw noise_n [n][nh], `tts_hash_normal` at the seed - the captured stream's seat when no stream
//! was captured; one element an invocation
[ |> template_struct_instance]
class template GkSrcNoise {
    @ssbo @binding = 0 @role = "write" noise_n : array<float>
    @kargs pa : GkSourceArgs

    def src_noise_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.n * pa.nh) {
            noise_n[gid] = tts_hash_normal(pa.seed, gid)
        }
    }
}

struct GkStftArgs {
    n : uint        //! the signal's samples
    frames : uint
    bins : uint
    k : uint        //! the frame length, each basis row's taps
    hop : uint
    pad : uint      //! the samples padded on each side
    eps : float
    reoff : uint    //! the real basis wre [bins][k] in wn
    imoff : uint    //! the imaginary basis, the same layout
}

//! the STFT as two convs over the padded signal - REFLECT mirrors the signal past its ends, else the edge sample repeats -
//! into spec [frames][2 bins], the magnitudes sqrt(re^2 + im^2 + eps) then the phases, a zero imaginary part on the
//! negative real axis reading +pi (the CPU `magnitude_phase`); one (frame, bin) an invocation
[ |> template_struct_instance]
class template GkStft {
    @template_constant REFLECT : bool = false
    @ssbo @binding = 0 @role = "read" har : array<float>
    @ssbo @binding = 1 @role = "weight" wn : array<float>
    @ssbo @binding = 2 @role = "write" spec : array<float>
    @kargs pa : GkStftArgs

    def stft_body {
        let gid = gl_GlobalInvocationID.x
        let bins = max(pa.bins, 1u)
        if (gid < pa.frames * bins) {
            let f = gid / bins
            let b = gid % bins
            var re = 0.0
            var im = 0.0
            var tap = 0u
            while (tap < pa.k) {
                let p = int(f * pa.hop + tap) - int(pa.pad)
                var src = 0
                static_if (REFLECT) {
                    src = tts_pad_reflect(p, int(pa.n))
                } else {
                    src = clamp(p, 0, int(pa.n) - 1)
                }
                let v = har[uint(src)]
                re += wn[pa.reoff + b * pa.k + tap] * v
                im += wn[pa.imoff + b * pa.k + tap] * v
                tap++
            }
            let row = f * 2u * pa.bins
            spec[row + b] = tts_stft_mag(re, im, pa.eps)
            spec[row + pa.bins + b] = tts_stft_phase(re, im)
        }
    }
}

struct GkIstftArgs {
    tt : uint         //! the frames
    stride : uint     //! y's row width
    bins : uint
    k : uint          //! the frame length
    hop : uint
    pad : uint        //! the samples trimmed from each end
    envelope : uint   //! 1 = the summed squared window divided out where it is not negligible
    n : uint          //! the samples out
    reoff : uint      //! the real basis wre [k][bins] in wn - the transposed conv's operand layout
    imoff : uint      //! the imaginary basis, the same layout
    wnoff : uint      //! the window [k] in wn
}

//! the inverse STFT from conv_post's rows y [tt][stride] - a bin's log magnitude, then its phase - as the overlap-added
//! transposed conv, a non-negligible envelope divided out under `envelope`; one sample an invocation
[ |> template_struct_instance]
class template GkIstft {
    @ssbo @binding = 0 @role = "read" y : array<float>
    @ssbo @binding = 1 @role = "weight" wn : array<float>
    @ssbo @binding = 2 @role = "write" wave : array<float>
    @kargs pa : GkIstftArgs

    def istft_body {
        let i = gl_GlobalInvocationID.x
        if (i < pa.n) {
            let m = i + pa.pad
            let hop = max(pa.hop, 1u)
            var acc = 0.0
            var env = 0.0
            var tap = 0u
            while (tap < pa.k) {
                if (m >= tap && (m - tap) % hop == 0u) {
                    let q = (m - tap) / hop
                    if (q < pa.tt) {
                        var b = 0u
                        while (b < pa.bins) {
                            let wa = tap * pa.bins + b
                            acc += tts_istft_term(y[q * pa.stride + b], y[q * pa.stride + pa.bins + b], wn[pa.reoff + wa], wn[pa.imoff + wa])
                            b++
                        }
                        let wv = wn[pa.wnoff + tap]
                        env += wv * wv
                    }
                }
                tap++
            }
            wave[i] = (pa.envelope != 0u && env > 1e-11) ? acc / env : acc
        }
    }
}

struct GkAddScaleArgs {
    nelem : uint
    scale : float
}

//! o = (a + b) * scale over nelem elements - the residual join's 1 / sqrt(2) and the averaged stage sums; o may be a;
//! one element an invocation
[ |> template_struct_instance]
class template GkAddScale {
    @ssbo @binding = 0 @role = "read" a : array<float>
    @ssbo @binding = 1 @role = "read" b : array<float>
    @ssbo @binding = 2 @role = "write" o : array<float>
    @kargs pa : GkAddScaleArgs

    def add_scale_body {
        let i = gl_GlobalInvocationID.x
        if (i < pa.nelem) {
            o[i] = (a[i] + b[i]) * pa.scale
        }
    }
}

//! the source's resample law - TORCH: torch's taps and mix, else onnxruntime's - the base of the source stamps; the taps'
//! quotients divide through `tts_div`
[ |> template_struct_instance]
class template GkSrcLaw {
    @template_constant TORCH : bool = false

    def law_taps(n, to : uint; scale : float; var i0, i1 : uint&; var l0, l1 : float&) {
        static_if (TORCH) {
            tts_resize_taps_torch(n, to, tts_div(1.0, scale), i0, i1, l0, l1)
        } else {
            tts_resize_taps_onnx(n, tts_div(float(to) + 0.5, scale), i0, i1, l0, l1)
        }
    }

    def law_mix(x0, x1, l0, l1 : float; last : bool) : float {
        static_if (TORCH) {
            return tts_resize_mix_torch(x0, x1, l0, l1)
        } else {
            return tts_resize_mix_onnx(x0, x1, l0, l1, last)
        }
    }
}

//! the low-rate phase increments low [nh][nlow] on the stamp's resample law, the first sample's initial phases folded in;
//! one element an invocation
[ |> template_struct_instance]
class template GkSrcLow : GkSrcLaw {
    @ssbo @binding = 0 @role = "read" f0 : array<float>
    @ssbo @binding = 1 @role = "read" noise_u : array<float>
    @ssbo @binding = 2 @role = "write" low : array<float>
    @kargs pa : GkSourceArgs

    def src_low_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.nh * pa.nlow) {
            let nlow = max(pa.nlow, 1u)
            let up = max(pa.up, 1u)
            let h = gid / nlow
            var i0 = 0u
            var i1 = 0u
            var l0 = 0.0
            var l1 = 0.0
            law_taps(pa.n, gid % nlow, tts_div(1.0, float(pa.up)), i0, i1, l0, l1)
            let r0 = tts_src_rad(tts_div(f0[i0 / up] * float(h + 1u), pa.sr), noise_u[h], i0, h)
            let r1 = tts_src_rad(tts_div(f0[i1 / up] * float(h + 1u), pa.sr), noise_u[h], i1, h)
            low[gid] = law_mix(r0, r1, l0, l1, h + 1u == pa.nh)
        }
    }
}

//! the mixed source signal har [n] on the stamp's resample law: the harmonics' sines at the interpolated phases, the noise
//! rows scaled by voicing, the source linear (its weight row [nh] at woff, its bias [1] at boff in wn) and its tanh; one
//! sample an invocation
[ |> template_struct_instance]
class template GkSrcSines : GkSrcLaw {
    @ssbo @binding = 0 @role = "read" f0 : array<float>
    @ssbo @binding = 1 @role = "read" lowc : array<float>
    @ssbo @binding = 2 @role = "read" noise_n : array<float>
    @ssbo @binding = 3 @role = "weight" wn : array<float>
    @ssbo @binding = 4 @role = "write" har : array<float>
    @kargs pa : GkSourceArgs

    def src_sines_body {
        let i = gl_GlobalInvocationID.x
        if (i < pa.n) {
            var i0 = 0u
            var i1 = 0u
            var l0 = 0.0
            var l1 = 0.0
            law_taps(pa.nlow, i, float(pa.up), i0, i1, l0, l1)
            let uv = f0[i / max(pa.up, 1u)] > pa.voiced_thr ? 1.0 : 0.0
            let noise_amp = tts_noise_amp(uv, pa.noise_std, pa.sine_amp)
            var acc = wn[pa.boff]
            var h = 0u
            while (h < pa.nh) {
                let phase = law_mix(lowc[h * pa.nlow + i0], lowc[h * pa.nlow + i1], l0, l1, h + 1u == pa.nh)
                acc += tts_src_term(wn[pa.woff + h], tts_sin_big(phase) * pa.sine_amp, uv, noise_amp, noise_n[i * pa.nh + h])
                h++
            }
            har[i] = tts_tanh(acc)
        }
    }
}

let GK_ADAIN_EPS = 1e-5   //! the instance norms' eps - the body spells the literal (a kernel reads no module global); a driver holds it to its model's

struct GkAdainArgs {
    c : uint       //! the channels
    t : uint       //! the rows the statistics ran over
    hoff : uint    //! the style fc rows' base in h: gamma [c], then beta [c]
    gwoff : uint   //! the norm's scale row in wn
    gboff : uint   //! the norm's shift row in wn
    aoff : uint    //! Snake's alpha row in wn, read by the Snake stamp alone
}

//! AdaIN as the CPU `adain_affine` folds it - the column statistics, the norm's own scale and shift, then (1 + gamma) and
//! beta - followed by Snake or LeakyReLU(0.2); y may be x itself; one element an invocation over t * c
[ |> template_struct_instance]
class template GkAdain {
    @template_constant SNAKE : bool = false
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "write" y : array<float>
    @ssbo @binding = 2 @role = "read" stats : array<float>
    @ssbo @binding = 3 @role = "read" h : array<float>
    @ssbo @binding = 4 @role = "weight" wn : array<float>
    @kargs pa : GkAdainArgs

    def adain_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.t * pa.c) {
            let ci = gid % max(pa.c, 1u)
            var scale = 0.0
            var shift = 0.0
            tts_adain_affine(stats[ci], stats[pa.c + ci], float(pa.t), 1e-5, wn[pa.gwoff + ci], wn[pa.gboff + ci], h[pa.hoff + ci],
                h[pa.hoff + pa.c + ci], scale, shift)
            let v = mad(x[gid], scale, shift)
            static_if (SNAKE) {
                let a = wn[pa.aoff + ci]
                let sn = sin(a * v)
                y[gid] = mad(1.0 / a, sn * sn, v)
            } else {
                y[gid] = v > 0.0 ? v : v * 0.2
            }
        }
    }
}

struct GkDwConvRowsArgs {
    c : uint       //! the channels, one tap row each
    k : uint       //! the taps, where the stamp does not fix them
    stride : uint  //! the transposed stamp's stride
    pad_l : uint   //! the transposed stamp's cropped left edge
    dil : uint     //! the transposed stamp's dilation
    t_in : uint    //! the input rows, and the output rows of the causal and the centered stamps
    t_out : uint   //! the transposed stamp's output rows
    woff : uint    //! w [c][k]'s element base in wn, or in wh under TAP_F16
    boff : uint    //! the transposed and the biased centered stamps' bias row in wn
    bnwoff : uint  //! the centered stamp's folded BatchNorm scale row in wn
    bnboff : uint  //! the centered stamp's folded BatchNorm shift row in wn
}

//! a depthwise conv on rows, y [t_out][c] from x [t_in][c] and w [c][k] (w [k][c] under TAP_MAJOR; the carrier's f16 halfwords off `wh`
//! under TAP_F16, the bias and norm rows staying in `wn`), one element an invocation; FORM: 0 the transposed conv gathered, bias first,
//! one mad a tap (`conv1d_rows_transposed_depthwise`); 1 causal (gemma4a); 2 centered, BatchNorm folded, silu; 3 centered, bias first
[ |> template_struct_instance]
class template GkDwConvRows {
    @template_constant FORM : int = 0   //!< spelled as its literal: a template constant folds only a literal
    @template_constant K : uint = 0u    //!< the taps where the stamp fixes them, else 0 and the taps are `pa.k`
    @template_constant TAP_MAJOR : bool = false
    @template_constant TAP_F16 : bool = false
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "write" y : array<float>
    @ssbo @binding = 2 @role = "weight" wn : array<float>
    @ssbo @binding = 3 @role = "weight" @template_gate = TAP_F16 wh : array<float16>
    @kargs pa : GkDwConvRowsArgs

    def rows_out : uint {
        static_if (FORM == 0) {
            return pa.t_out
        } else {
            return pa.t_in
        }
    }

    def taps : uint => gk_fixed_or(K, pa.k)

    def src_row(t, kk : uint) : int {
        static_if (FORM == 0) {
            return conv_src_tr_row(t, kk, 0u, pa.pad_l, pa.dil, max(pa.stride, 1u), pa.t_in)
        } else {
            static_if (FORM == 1) {
                return conv_src_fwd_row(t, kk, 0u, taps() - 1u, 1u, 1u, pa.t_in)
            } else {
                return conv_src_fwd_row(t, kk, 0u, (taps() - 1u) / 2u, 1u, 1u, pa.t_in)
            }
        }
    }

    def tap(j, kk, nk : uint) : float {
        static_if (TAP_F16 && TAP_MAJOR) {
            return float(wh[pa.woff + kk * pa.c + j])
        } static_elif (TAP_F16) {
            return float(wh[pa.woff + j * nk + kk])
        } static_elif (TAP_MAJOR) {
            return wn[pa.woff + kk * pa.c + j]
        } else {
            return wn[pa.woff + j * nk + kk]
        }
    }

    def dw_conv_rows_body {
        let e = gl_GlobalInvocationID.x
        if (e < rows_out() * pa.c) {
            let c = max(pa.c, 1u)
            let t = e / c
            let j = e % c
            let nk = taps()
            var acc = 0.0
            static_if (FORM == 0 || FORM == 3) {
                acc = wn[pa.boff + j]
            }
            var kk = 0u
            while (kk < nk) {
                let src = src_row(t, kk)
                if (src >= 0) {
                    static_if (FORM == 0) {
                        acc = mad(tap(j, kk, nk), x[uint(src) * pa.c + j], acc)
                    } else {
                        acc += tap(j, kk, nk) * x[uint(src) * pa.c + j]
                    }
                }
                kk++
            }
            static_if (FORM == 2) {
                y[e] = silu_f32(acc * wn[pa.bnwoff + j] + wn[pa.bnboff + j])
            } else {
                y[e] = acc
            }
        }
    }
}

//! a bf16 pair word's low half widened to f32 by its bit shift (exact)
[tag_function(spirv_inline)]
def gk_bf16_lo(w : uint) : float => uint_bits_to_float(w << 16u)

//! a bf16 pair word's high half widened to f32 (exact)
[tag_function(spirv_inline)]
def gk_bf16_hi(w : uint) : float => uint_bits_to_float(w & 0xFFFF0000u)

//! a bf16 pair word's half widened to f32 (exact): the high one where `odd`
[tag_function(spirv_inline)]
def gk_bf16_at(w : uint; odd : bool) : float => odd ? gk_bf16_hi(w) : gk_bf16_lo(w)

//! element `e`'s index in rows of `len` elements stored `stride` apart from `base` (a side input stored position-major); a zero
//! `len` divides as one
[tag_function(spirv_inline)]
def gk_strided_at(e, base, stride, len : uint) : uint => base + (e / max(len, 1u)) * stride + e % max(len, 1u)

//! the up element an act pairs with gate element `e`: rows of `len` `stride` apart from `base` (`gk_strided_at`) where `stride` is
//! set, else the contiguous row from `base`
[tag_function(spirv_inline)]
def gk_up_at(e, base, stride, len : uint) : uint => stride != 0u ? gk_strided_at(e, base, stride, len) : base + e

//! the 32-lane block's largest-magnitude value, the first on a tie, as the CPU's strict compare keeps it (`quantize_tq4kv_row`):
//! the lanes fold by xor shuffles, a lower lane winning an equal magnitude; the lane primitives are each home's
//! `gk_subgroup_xor` / `gk_subgroup_xor_u`, and the result lands by reference, the statement form the MSL emitter splices
[ |> template_struct_instance]
class template GkBlkSignedMax {
    def blk_signed_max(lane : uint; var v : float&) {
        var amax = abs(v)
        var midx = lane
        var mask = 16u
        while (mask > 0u) {
            let oa = gk_subgroup_xor(amax, mask)
            let ov = gk_subgroup_xor(v, mask)
            let oi = gk_subgroup_xor_u(midx, mask)
            if (oa > amax || (oa == amax && oi < midx)) {
                amax = oa
                v = ov
                midx = oi
            }
            mask /= 2u
        }
    }
}

//! the tq4 rotation's butterfly passes over a workgroup's head: the shell every home's tq4 store and un-rotation share
class template GkTq4Wht : GkBlkSignedMax {
    @workgroup buf : float[512]                 //! the head: hs <= 512
    @template_constant WHT_TWO : bool = true    //!< a thread carries a second element at tid + 256: a head of 512 on 256 threads

    //! a block's tq4 scale off its signed largest-magnitude value, as `quantize_tq4kv_row` takes it
    def tq4_scale(mv : float) : float => mv / -8.0

    //! ... and a value's code under the scale's inverse
    def tq4_code(v, id : float) : int => min(15, int(v * id + 8.5))

    //! the unscaled Walsh-Hadamard transform of `buf[0 .. hs)` in place, `hs` a power of two: the five passes inside a
    //! 32-lane group fold by xor shuffles (a lane's partner is its lane xor the pass's stride), the passes across groups
    //! through the buffer, barrier-ordered; a subgroup narrower than 32 lanes takes every pass through the buffer
    def wht(hs : uint) {
        let tid = gl_LocalInvocationID.x
        let t1 = tid + 256u
        var h = 1u
        if (gl_SubgroupSize >= 32u) {
            var v0 = tid < hs ? buf[tid] : 0.0
            var v1 = 0.0
            static_if (WHT_TWO) {
                v1 = t1 < hs ? buf[t1] : 0.0
            }
            for [unroll] (sh in range(5)) {
                let hh = 1u << uint(sh)
                let o0 = gk_subgroup_xor(v0, hh)
                v0 = (tid & hh) == 0u ? v0 + o0 : o0 - v0
                static_if (WHT_TWO) {
                    let o1 = gk_subgroup_xor(v1, hh)
                    v1 = (tid & hh) == 0u ? v1 + o1 : o1 - v1
                }
            }
            if (tid < hs) {
                buf[tid] = v0
            }
            static_if (WHT_TWO) {
                if (t1 < hs) {
                    buf[t1] = v1
                }
            }
            barrier()
            h = 32u
        }
        while (h < hs) {
            let a0 = buf[tid & ~h]
            let b0 = buf[(tid & ~h) | h]
            var a1 = 0.0
            var b1 = 0.0
            static_if (WHT_TWO) {
                a1 = buf[t1 & ~h]
                b1 = buf[(t1 & ~h) | h]
            }
            barrier()
            if (tid < hs) {
                buf[tid] = (tid & h) == 0u ? a0 + b0 : a0 - b0
            }
            static_if (WHT_TWO) {
                if (t1 < hs) {
                    buf[t1] = (t1 & h) == 0u ? a1 + b1 : a1 - b1
                }
            }
            barrier()
            h *= 2u
        }
    }
}

//! the workgroup reductions every row kernel of either home shares: one barrier a reduce, every thread summing the subgroup
let GK_WG_MAX_SEED = -3.0e38   //! the workgroup max's seed (`wg_max_into` spells the literal: the MSL emitter reads no module constant in a kernel): a reduce over nothing above it reads this, under every finite lane value

//! partials in the same order, so every thread holds the same sum or max; the lane primitives are each home's
//! `gk_subgroup_add` / `gk_subgroup_max`, and the result lands by reference, the statement form the MSL emitter splices
[ |> template_struct_instance]
class template GkWgReduce {
    @workgroup part : float[128]   //! two slots of 64 subgroup partials, one slot a reduce
    @template_constant RSQRT : bool = false   //!< `wg_rms_inv_into`'s inverse norm: `rsqrt`, else the CPU's `1 / sqrt`

    //! the 32 lanes of a row folded: a butterfly over the row's aligned lane group, every lane holding the row's sum
    [tag_function(spirv_inline)]
    def row_sum_into(var s : float&) {
        var a = s
        a += gk_subgroup_xor(a, 16u)
        a += gk_subgroup_xor(a, 8u)
        a += gk_subgroup_xor(a, 4u)
        a += gk_subgroup_xor(a, 2u)
        a += gk_subgroup_xor(a, 1u)
        s = a
    }

    //! the inverse rms of the squares summed into `ss0` over `n` elements, every thread alike, its spelling the stamp's (`RSQRT`)
    [arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#gpu-kernel-pairs")]
    def wg_rms_inv_into(ss0 : float; n : uint; eps : float; slot : uint; var inv : float&) {
        var tot = 0.0
        wg_sum_into(ss0, slot, tot)
        inv = rms_inv(tot / float(n) + eps, RSQRT)
    }

    //! the workgroup sum every thread holds alike; `slot` alternates 0 / 1 between consecutive reduces; a statement with its
    //! result by reference, the form the MSL emitter inlines
    def wg_sum_into(v0 : float; slot : uint; var tot : float&) {
        let ss = gk_subgroup_add(v0)
        if (gl_SubgroupInvocationID == 0u) {
            part[slot * 64u + gl_SubgroupID] = ss
        }
        barrier()
        tot = 0.0
        var sgi = 0u
        while (sgi < gl_NumSubgroups) {
            tot += part[slot * 64u + sgi]
            sgi++
        }
    }

    //! the workgroup max every thread holds alike
    def wg_max_into(v0 : float; slot : uint; var m : float&) {
        let sm = gk_subgroup_max(v0)
        if (gl_SubgroupInvocationID == 0u) {
            part[slot * 64u + gl_SubgroupID] = sm
        }
        barrier()
        m = -3.0e38   // GK_WG_MAX_SEED spelled out: the MSL emitter reads no module constant inside a kernel body
        var sgi = 0u
        while (sgi < gl_NumSubgroups) {
            m = max(m, part[slot * 64u + sgi])
            sgi++
        }
    }
}

//! the workgroup's (value, index) maximum on the shared reductions' slots, `parti` the indices beside `part`'s slot 0
[ |> template_struct_instance]
class template GkWgArgmax : GkWgReduce {
    @workgroup parti : uint[64]

    //! every thread holds the maximum and the lowest index among equal values: each subgroup's maximum and the lowest index
    //! holding it, then the subgroups' in order; the caller barriers before the slots' next write
    def wg_argmax_into(v0 : float; i0 : uint; var bv : float&; var bi : uint&) {
        let sm = gk_subgroup_max(v0)
        let si = gk_subgroup_min_u(v0 == sm ? i0 : 0xFFFFFFFFu)
        if (gl_SubgroupInvocationID == 0u) {
            part[gl_SubgroupID] = sm
            parti[gl_SubgroupID] = si
        }
        barrier()
        var rv = part[0]
        var ri = parti[0]
        var sgi = 1u
        while (sgi < gl_NumSubgroups) {
            let gv = part[sgi]
            let gi = parti[sgi]
            if (gv > rv || (gv == rv && gi < ri)) {
                rv = gv
                ri = gi
            }
            sgi++
        }
        bv = rv
        bi = ri
    }
}

let GK_PK_ATTN_HS = 64u            //! the widest head the attention row stages (`qh`'s literal); a head of `hs` <= this, dividing it and on the 4 lattice, rides `pa.hs`
let GK_PK_ATTN_MAX_KEYS = 2048u    //! the scores a row stages, the body's literal: a longer key range declines at the driver

struct GkPkAttnArgs {
    t : uint      //! the query rows
    qs : uint     //! q's row stride
    qcol : uint   //! the query span's first column in q's rows
    d : uint      //! the heads' width, the cache rows' and o's row stride
    pos0 : uint   //! the first query's position
    ctx : uint    //! the keys a query sees at most, 0 = every key up to itself
    hs : uint     //! the head size: 64 (the 100M models) or 32 (the 2026-10 small decoders); 256 / hs parts share a column's value sum
    kvs : uint    //! the cache rows' stride (the key-value heads side by side); 0 reads as d; d / kvs query heads share a key-value head
}

//! the causal cached attention of one query row over the caches' rows (the CPU `attention_causal_rows`): query i at position
//! pos0 + i sees the keys up to itself, the last `ctx` of them when ctx is nonzero; the scaled query staged, the scores staged
//! and softmaxed in two passes, the value sum in 256 / hs parts of hs columns; a workgroup of 256 a (head, row), reductions as statement methods
[ |> template_struct_instance]
class template GkPkAttn : GkWgReduce {
    @ssbo @binding = 0 @role = "read" q : array<float>
    @ssbo @binding = 1 @role = "read" k : array<float>
    @ssbo @binding = 2 @role = "read" v : array<float>
    @ssbo @binding = 3 @role = "write" o : array<float>
    @kargs pa : GkPkAttnArgs
    @workgroup qh : float[64]     //! == GK_PK_ATTN_HS, the array's literal
    @workgroup sc : float[2048]   //! == GK_PK_ATTN_MAX_KEYS, the array's literal
    @workgroup po : float[256]
    //! a column's part `pt` of the value sum over `parts`: the keys `pt`, `pt` + parts, ... in order, eight a step with their
    //! loads in flight together, the column at `vb` in the first key's row
    def value_sum_into(vb, kvs, pt, parts, nk : uint; var acc : float&) {
        acc = 0.0
        var jj = pt
        while (jj + 7u * parts < nk) {
            let v0 = v[vb + jj * kvs]
            let v1 = v[vb + (jj + parts) * kvs]
            let v2 = v[vb + (jj + 2u * parts) * kvs]
            let v3 = v[vb + (jj + 3u * parts) * kvs]
            let v4 = v[vb + (jj + 4u * parts) * kvs]
            let v5 = v[vb + (jj + 5u * parts) * kvs]
            let v6 = v[vb + (jj + 6u * parts) * kvs]
            let v7 = v[vb + (jj + 7u * parts) * kvs]
            acc += sc[jj] * v0
            acc += sc[jj + parts] * v1
            acc += sc[jj + 2u * parts] * v2
            acc += sc[jj + 3u * parts] * v3
            acc += sc[jj + 4u * parts] * v4
            acc += sc[jj + 5u * parts] * v5
            acc += sc[jj + 6u * parts] * v6
            acc += sc[jj + 7u * parts] * v7
            jj += 8u * parts
        }
        while (jj < nk) {
            acc += sc[jj] * v[vb + jj * kvs]
            jj += parts
        }
    }

    def pk_attn_body {
        let wg = gl_WorkGroupID.x
        let t = max(pa.t, 1u)
        let h = wg / t
        let i = wg % t
        let lid = gl_LocalInvocationID.x
        let p = pa.pos0 + i
        let j0 = tts_window_start(p, pa.ctx)
        let nk = p + 1u - j0
        let hs = max(pa.hs, 1u)
        let kvs = pa.kvs == 0u ? pa.d : pa.kvs
        let kh = h / max(pa.d / kvs, 1u)
        if (lid < hs) {
            qh[lid] = q[i * pa.qs + pa.qcol + h * hs + lid] / sqrt(float(hs))
        }
        barrier()
        var m = -1.0e30
        var j = lid
        while (j < nk) {
            let krow = (j0 + j) * kvs + kh * hs
            var sdot = 0.0
            var e = 0u
            while (e < hs) {
                let k0 = k[krow + e]
                let k1 = k[krow + e + 1u]
                let k2 = k[krow + e + 2u]
                let k3 = k[krow + e + 3u]
                sdot += qh[e] * k0
                sdot += qh[e + 1u] * k1
                sdot += qh[e + 2u] * k2
                sdot += qh[e + 3u] * k3
                e += 4u
            }
            sc[j] = sdot
            m = max(m, sdot)
            j += 256u
        }
        var mall = 0.0
        wg_max_into(m, 0u, mall)
        var l = 0.0
        j = lid
        while (j < nk) {
            let pw = exp(sc[j] - mall)
            sc[j] = pw
            l += pw
            j += 256u
        }
        var lsum = 0.0
        wg_sum_into(l, 1u, lsum)
        let inv = 1.0 / lsum
        j = lid
        while (j < nk) {
            sc[j] = sc[j] * inv
            j += 256u
        }
        barrier()
        let col = lid % hs
        let vpart = lid / hs
        let parts = 256u / hs
        var vs = 0.0
        value_sum_into(j0 * kvs + kh * hs + col, kvs, vpart, parts, nk, vs)
        po[vpart * hs + col] = vs
        barrier()
        if (lid < hs) {
            var tot = 0.0
            var pp = 0u
            while (pp < parts) {
                tot += po[pp * hs + lid]
                pp++
            }
            o[i * pa.d + h * hs + lid] = tot
        }
    }
}

let GK_PK_GEMV_MAX_NIN = 4096u   //! the x the row GEMV stages, the body's literal: a wider input declines at the driver

struct GkPkGemvArgs {
    nin : uint
    nout : uint
    stride : uint   //! the weight rows' stride
    eps : float     //! the input norm's epsilon, read under NORM_IN or NORM_MOD_IN
    woff : uint     //! the weight rows [nout][stride] in wn
    boff : uint     //! the bias [nout] in wn
    xoff : uint     //! the input row in x
    yoff : uint     //! the output row in y
    moff : uint     //! the modulation rows in mod: shift [nin], scale [nin], gate [nout]
    lwoff : uint    //! the input norm's scale row in wn
    lboff : uint    //! the input norm's shift row in wn
    aoff : uint     //! the slab vector in wn: the add-SiLU's [nout], the tail's scale [nout] then shift [nout], the residual's scale [nout]
    x0off : uint    //! the tail's noise row in x0
    loff : uint     //! the tail's latent row in lat
    span : uint     //! the rope-store epilogue: the q span's width (the queries', `attn_dim`); the k and v spans share the rest of nout, (nout - span) / 2 each - the caches' row stride
    dh : uint       //! ... the head size
    p : uint        //! ... the position: the tables' row and the caches' row
    coff : uint     //! ... the cos table [pos][dh / 2] in tabs
    soff : uint     //! ... the sin table, the same layout
    x0mul : float   //! the tail: the noise row's weight in the frame - 1 where the flow steps from the noise (lsd, pointwise), 0 where the output is the frame itself (drifting)
    wsoff : uint    //! a stored-row stamp over a member in a home's own layout: its scale rows' byte in the scale plane, `woff` then its first block's byte in the quant plane; a stored-row stamp's `woff` and `stride` count its member's plane's elements
}

//! The Pocket frame's row GEMV: y [nout] = W . x [nin] + b at one row, x staged in the workgroup - as it is, under NORM_IN through a
//! LayerNorm (lw, lb), under NORM_MOD_IN through it and the adaLN modulation; EPI the epilogue (`ARCHITECTURE_GPU_SHARED_KERNELS.md`);
//! 32 lanes a row folded by shuffle, four rows a workgroup; a stamp supplies the row's dot
[ |> template_struct_instance]
class template GkPkGemv : GkWgReduce {
    @template_constant NORM_IN : bool = false       //!< the input through the LayerNorm (lw, lb) alone
    @template_constant NORM_MOD_IN : bool = false
    @template_constant MOD_IN : bool = false   //!< the modulation rows are read: the normed input or the gate epilogue
    @template_constant AUX_IN : bool = false   //!< the slab vector is read: the add-SiLU, the tail or the residual's scale
    @template_constant TAIL : bool = false     //!< the frame tail: the noise row in, the latent row out
    @template_constant ROPE_STORE : bool = false   //!< the qkv epilogue: the tables and the two caches bound
    @template_constant EPI : int = 0           //!< the epilogue, spelled as its literal: a template constant folds only a literal
    @template_constant QUAD : bool = true      //!< the f32 rows read as float4 on the four lattice (an alias of the rows' binding)
    @template_constant ROWS : int = 4          //!< the rows a workgroup takes, 32 lanes each: its threads are 32 ROWS, and x is staged once for them all
    @ssbo @binding = 0 @role = "weight" wn : array<float>
    @ssbo @binding = 0 @role = "alias" @template_gate = QUAD wn4 : array<float4>   //! the same rows as float4: the quad dot's loads
    @ssbo @binding = 1 @role = "read" x : array<float>
    @ssbo @binding = 2 @role = "readwrite" y : array<float>
    @ssbo @binding = 3 @role = "read" @template_gate = MOD_IN mod : array<float>
    @ssbo @binding = 4 @role = "read" @template_gate = TAIL x0 : array<float>
    @ssbo @binding = 5 @role = "write" @template_gate = TAIL lat : array<float>
    @ssbo @binding = 6 @role = "read" @template_gate = ROPE_STORE tabs : array<float>
    @ssbo @binding = 7 @role = "write" @template_gate = ROPE_STORE kc : array<float>
    @ssbo @binding = 8 @role = "write" @template_gate = ROPE_STORE vc : array<float>
    @kargs pa : GkPkGemvArgs
    @workgroup xs : float[int(GK_PK_GEMV_MAX_NIN)]
    @workgroup @template_gate = ROPE_STORE dq : float[32]   //! the rope-store stamp: the workgroup's dots side by side (ROWS of them, 32 at most), so an even row turns its pair

    def abstract row_dot_into(row, lane : uint; var acc : float&) : void   //! row `row`'s dot with the staged x over its 32 lanes

    //! whether the rows' base, stride and width sit on the four lattice, under `QUAD`
    [tag_function(spirv_inline)]
    def quad_rows : bool {
        static_if (QUAD) {
            return ((pa.woff | pa.stride | pa.nin) & 3u) == 0u
        } else {
            return false
        }
    }

    //! the f32 rows' dot over lanes: under `QUAD` float4 steps on the four lattice, floats otherwise
    [tag_function(spirv_inline)]
    def f32_row_dot_into(row, lane : uint; var acc : float&) {
        let wrow = pa.woff + row * pa.stride
        var a = acc
        static_if (QUAD) {
            if (quad_rows()) {
                let w4 = wrow >> 2u
                let n4 = pa.nin >> 2u
                var j = lane
                while (j < n4) {
                    let w = wn4[w4 + j]
                    let xb = j * 4u
                    a += w.x * xs[xb]
                    a += w.y * xs[xb + 1u]
                    a += w.z * xs[xb + 2u]
                    a += w.w * xs[xb + 3u]
                    j += 32u
                }
            } else {
                scalar_dot_add(wrow, lane, a)
            }
        } else {
            scalar_dot_add(wrow, lane, a)
        }
        acc = a
    }

    //! the float rows' dot over lanes onto `a`
    [tag_function(spirv_inline)]
    def scalar_dot_add(wrow, lane : uint; var a : float&) {
        var s = a
        var j = lane
        while (j < pa.nin) {
            s += wn[wrow + j] * xs[j]
            j += 32u
        }
        a = s
    }

    [tag_function(spirv_inline)]
    def aux_at(i : uint) : float {
        static_if (AUX_IN) {
            return wn[pa.aoff + i]
        } else {
            return 0.0
        }
    }

    //! the input row staged into xs through the LayerNorm (lw, lb), then under NORM_MOD_IN the adaLN modulation; the inverse norm the
    //! stamp's spelling (`RSQRT`)
    [tag_function(spirv_inline)]
    def stage_normed(tid : uint) {
        var k = tid
        var s = 0.0
        while (k < pa.nin) {
            s += x[pa.xoff + k]
            k += uint(ROWS) * 32u
        }
        var total = 0.0
        wg_sum_into(s, 0u, total)
        let mean = total / float(pa.nin)
        var vs = 0.0
        k = tid
        while (k < pa.nin) {
            let dv = x[pa.xoff + k] - mean
            vs += dv * dv
            k += uint(ROWS) * 32u
        }
        var inv = 0.0
        wg_rms_inv_into(vs, pa.nin, pa.eps, 1u, inv)
        k = tid
        while (k < pa.nin) {
            let nv = tts_ln_affine(x[pa.xoff + k], mean, inv, wn[pa.lwoff + k], wn[pa.lboff + k])
            static_if (NORM_MOD_IN) {
                xs[k] = tts_modulate(nv, mod[pa.moff + k], mod[pa.moff + pa.nin + k])
            } else {
                xs[k] = nv
            }
            k += uint(ROWS) * 32u
        }
    }

    //! workgroup `wg`'s `ROWS` rows, thread `tid` of its 32 ROWS
    [tag_function(spirv_inline)]
    def pk_gemv_body(wg, tid : uint) {
        static_if (NORM_MOD_IN || NORM_IN) {
            stage_normed(tid)
        } else {
            var k = tid
            while (k < pa.nin) {
                xs[k] = x[pa.xoff + k]
                k += uint(ROWS) * 32u
            }
        }
        barrier()
        let row = wg * uint(ROWS) + tid / 32u
        let lane = tid % 32u
        let live = row < pa.nout
        var sum = 0.0
        if (live) {
            row_dot_into(row, lane, sum)
        }
        row_sum_into(sum)
        if (live && lane == 0u) {
            let d = sum + wn[pa.boff + row]
            static_if (EPI == 0) {
                y[pa.yoff + row] = d
            }
            static_if (EPI == 1) {
                y[pa.yoff + row] = silu_f32(d)
            }
            static_if (EPI == 2) {
                y[pa.yoff + row] = y[pa.yoff + row] + mod[pa.moff + 2u * pa.nin + row] * d
            }
            static_if (EPI == 3) {
                y[pa.yoff + row] = silu_f32(d + aux_at(row))
            }
            static_if (EPI == 4) {
                let tv = d + pa.x0mul * x0[pa.x0off + row]
                y[pa.yoff + row] = tv
                lat[pa.loff + row] = tv * aux_at(row) + aux_at(pa.nout + row)
            }
            static_if (EPI == 5) {
                dq[tid / 32u] = d
            }
            static_if (EPI == 6) {
                y[pa.yoff + row] = y[pa.yoff + row] + d * aux_at(row)
            }
            static_if (EPI == 7) {
                y[pa.yoff + row] = y[pa.yoff + row] + d
            }
            static_if (EPI == 8) {
                y[pa.yoff + row] = tts_gelu_tanh(d)
            }
        }
        static_if (EPI == 5) {
            barrier()
            if (live && lane == 0u && (row & 1u) == 0u) {
                rope_store(row, dq[tid / 32u], dq[tid / 32u + 1u])
            }
        }
    }

    //! the rope-store epilogue over the pair (row, row + 1): the q span turned into y, the k span turned into the k cache's
    //! row p, the v span copied into the v cache's
    [tag_function(spirv_inline)]
    def rope_store(row : uint; r0, r1 : float) {
        static_if (ROPE_STORE) {
            let span = max(pa.span, 1u)
            let kvspan = max((pa.nout - span) / 2u, 1u)
            let dh = max(pa.dh, 2u)
            let sp = row < span ? 0u : (row < span + kvspan ? 1u : 2u)
            let c = sp == 0u ? row : (row - span) % kvspan
            if (sp < 2u) {
                let hh = dh / 2u
                let tb = pa.p * hh + (c % dh) / 2u
                let cv = tabs[pa.coff + tb]
                let sv = tabs[pa.soff + tb]
                let o0 = r0 * cv - r1 * sv
                let o1 = r0 * sv + r1 * cv
                if (sp == 0u) {
                    y[pa.yoff + c] = o0
                    y[pa.yoff + c + 1u] = o1
                } else {
                    kc[pa.p * kvspan + c] = o0
                    kc[pa.p * kvspan + c + 1u] = o1
                }
            } else {
                vc[pa.p * kvspan + c] = r0
                vc[pa.p * kvspan + c + 1u] = r1
            }
        }
    }
}

struct GkGatedRowsArgs {
    d : uint        //! the output row width; the input rows are 2 d wide, the gate in their second half
    nelem : uint    //! rows x d
}

//! the gated halves of a row, one element an invocation: FORM 0 the conv module's GLU, first . sigmoid(second) (gemma4a, the
//! FastConformers); FORM 1 the ultravox projector's swapped SwiGLU, silu(second) . first
[ |> template_struct_instance]
class template GkGatedRows {
    @template_constant FORM : int = 0
    @ssbo @binding = 0 @role = "read" h : array<float>
    @ssbo @binding = 1 @role = "write" y : array<float>
    @kargs pa : GkGatedRowsArgs

    def gated_rows_body {
        let e = gl_GlobalInvocationID.x
        if (e < pa.nelem) {
            let dd = max(1u, pa.d)
            let t = e / dd
            let c = e % dd
            let a = h[t * 2u * pa.d + c]
            let b = h[t * 2u * pa.d + pa.d + c]
            static_if (FORM == 0) {
                y[e] = sig_gate(a, b)
            } else {
                y[e] = silu_f32(b) * a
            }
        }
    }
}

struct GkGatedSpanArgs {
    d : uint        //! the output row width
    nelem : uint    //! rows x d
    astride : uint  //! the value rows' stride in `h`, from column 0
    bstride : uint  //! the gate rows' stride in `g`
    boff : uint     //! the gate rows' first column in `g`
}

//! the sigmoid gate over two strided planes, one element an invocation: y [rows][d] = h's value rows times the sigmoid of g's
//! gate rows (the Zapformer's value and output gates), ROW adding the row `r` [d] to each value row ahead of the gate (its conv
//! module's column mean)
[ |> template_struct_instance]
class template GkGatedSpan {
    @template_constant ROW : bool = false
    @ssbo @binding = 0 @role = "read" h : array<float>
    @ssbo @binding = 1 @role = "write" y : array<float>
    @ssbo @binding = 2 @role = "read" g : array<float>
    @ssbo @binding = 3 @role = "read" @template_gate = ROW r : array<float>
    @kargs pa : GkGatedSpanArgs

    def gated_span_body {
        let e = gl_GlobalInvocationID.x
        if (e < pa.nelem) {
            let dd = max(1u, pa.d)
            let t = e / dd
            let c = e % dd
            var a = h[t * pa.astride + c]
            static_if (ROW) {
                a += r[c]
            }
            y[e] = sig_gate(a, g[t * pa.bstride + pa.boff + c])
        }
    }
}

struct GkPoolRowsArgs {
    width : uint   //! the OUTPUT row's width
    total : uint   //! output elements
}

//! the whisper-class projector tails' pair pool: y [rows x width] the mean of x's row pairs [2 rows x width]
[ |> template_struct_instance]
class template GkPoolRows {
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "write" y : array<float>
    @kargs pa : GkPoolRowsArgs

    def pool_rows_body {
        let e = gl_GlobalInvocationID.x
        if (e < pa.total) {
            let w = max(1u, pa.width)
            let at = (e / w) * 2u * w + e % w
            y[e] = 0.5 * (x[at] + x[at + w])
        }
    }
}

struct GkLnReluRowsArgs {
    cout : uint    //! the channels a row normalizes over
    ldin : uint    //! x's row stride (the conv GEMM's padded width)
    ldout : uint   //! y's row stride
    rows : uint
    woff : uint    //! the weight row's base in wn
    eps : float
}

//! the subsample convs' LayerNorm over a row's channels (weight only, biased variance) then ReLU, one thread a row: y's compact
//! rows off x's padded ones, or in place at one stride (gemma4a's front on both homes)
[ |> template_struct_instance]
class template GkLnReluRows {
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "write" y : array<float>
    @ssbo @binding = 2 @role = "weight" wn : array<float>
    @kargs pa : GkLnReluRowsArgs

    def ln_relu_rows_body {
        let row = gl_GlobalInvocationID.x
        if (row < pa.rows) {
            let base = row * pa.ldin
            let n = float(max(1u, pa.cout))
            var mean = 0.0
            for (c in urange(pa.cout)) {
                mean += x[base + c]
            }
            mean /= n
            var vv = 0.0
            for (c in urange(pa.cout)) {
                let dv = x[base + c] - mean
                vv += dv * dv
            }
            let inv = rsqrt(vv / n + pa.eps)
            let obase = row * pa.ldout
            for (c in urange(pa.cout)) {
                y[obase + c] = max((x[base + c] - mean) * inv * wn[pa.woff + c], 0.0)
            }
        }
    }
}

struct GkFeatShuffleArgs {
    w : uint         //! the frequency rows a time step keeps
    ch : uint        //! the channels
    t : uint         //! the time steps
    rows_pad : uint  //! the rows written: t, or past it the GEMM's zero row pad
}

//! the subsample stack's feature rows: out[t][f + w c] = in[(t w + f) ch + c] - the [time][freq][ch] image as [time][ch][freq] rows,
//! the rows past t zero
[ |> template_struct_instance]
class template GkFeatShuffle {
    @ssbo @binding = 0 @role = "read" src : array<float>
    @ssbo @binding = 1 @role = "write" dst : array<float>
    @kargs pa : GkFeatShuffleArgs

    def feat_shuffle_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.rows_pad * pa.w * pa.ch) {
            let wc = max(1u, pa.w * pa.ch)
            let w = max(1u, pa.w)
            let t = gid / wc
            if (t >= pa.t) {
                dst[gid] = 0.0
            } else {
                let rem = gid % wc
                let c = rem / w
                let f = rem % w
                dst[gid] = src[(t * pa.w + f) * pa.ch + c]
            }
        }
    }
}

struct GkRelSinCosArgs {
    d : uint         //! the row width, the (sin, cos) pairs interleaved
    tt : uint        //! the encoder rows: the table's 2 tt - 1 rows, row w carrying the relative position tt - 1 - w
    rows_pad : uint  //! the rows written: 2 tt - 1, or past it the GEMM's zero row pad
}

//! the Transformer-XL rel-position table [ww x d]: row w = the sinusoid of tt - 1 - w at the d / 2 frequencies, (sin, cos)
//! interleaved - the CPU `rel_pos_table`'s form; the rows past 2 tt - 1 zero
[ |> template_struct_instance]
class template GkRelSinCos {
    @ssbo @binding = 0 @role = "write" tab : array<float>
    @kargs pa : GkRelSinCosArgs

    def rel_sincos_body {
        let gid = gl_GlobalInvocationID.x
        let d = max(1u, pa.d)
        if (pa.tt > 0u && gid < pa.rows_pad * pa.d) {
            let w = gid / d
            if (w >= 2u * pa.tt - 1u) {
                tab[gid] = 0.0
            } else {
                let e = gid % d
                let k = e / 2u
                let rel = float(int(pa.tt) - 1 - int(w))
                let freq = exp(-(float(k * 2u) * 9.210340371976184 / float(d)))
                let theta = freq * rel
                tab[gid] = (e & 1u) == 0u ? sin(theta) : cos(theta)
            }
        }
    }
}

struct GkDwConv2dArgs {
    iw : uint        //! the source block's width, height and channels ([ih x iw x ch], c fastest)
    ih : uint
    ih_valid : uint  //! the rows a tap may read - the length mask: the rows past them add nothing
    ch : uint
    woff : uint    //! the taps [ch x 9] in wn, (kh 3 + kw), or [9 x ch] under TAP_MAJOR
    boff : uint    //! the bias row [ch] in wn
}

//! a depthwise 3x3 conv2d with its bias (k3 s2 p1 by default: the FastConformer subsample stacks; the stamp names another
//! geometry, the pads summing to at most 3 an axis), bias first, one thread an output element; a tap off the image adds nothing
[ |> template_struct_instance]
class template GkDwConv2d {
    @template_constant TAP_MAJOR : bool = false
    @template_constant STRIDE : uint = 2u   //!< both axes' stride
    @template_constant PAD_T : uint = 1u    //!< the zero rows above the h axis
    @template_constant PAD_B : uint = 1u    //!< ... below it
    @template_constant PAD_L : uint = 1u    //!< the zero columns left of the w axis
    @template_constant PAD_R : uint = 1u    //!< ... right of it
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "write" y : array<float>
    @ssbo @binding = 2 @role = "weight" wn : array<float>
    @kargs pa : GkDwConv2dArgs

    def tap2d(c, k9 : uint) : float {
        static_if (TAP_MAJOR) {
            return wn[pa.woff + k9 * pa.ch + c]
        } else {
            return wn[pa.woff + c * 9u + k9]
        }
    }

    def dw_conv2d_body {
        let gid = gl_GlobalInvocationID.x
        let ch = max(1u, pa.ch)
        let ow = (pa.iw - (3u - PAD_L - PAD_R)) / STRIDE + 1u
        let oh = (pa.ih - (3u - PAD_T - PAD_B)) / STRIDE + 1u
        if (gid < oh * ow * pa.ch) {
            let c = gid % ch
            let o = gid / ch
            let oy = o / ow
            let ox = o % ow
            var acc = wn[pa.boff + c]
            var kh = 0u
            while (kh < 3u) {
                let iy = int(oy * STRIDE + kh) - int(PAD_T)
                if (iy >= 0 && iy < int(pa.ih_valid)) {
                    var kw = 0u
                    while (kw < 3u) {
                        let ix = int(ox * STRIDE + kw) - int(PAD_L)
                        if (ix >= 0 && ix < int(pa.iw)) {
                            acc += tap2d(c, kh * 3u + kw) * x[(uint(iy) * pa.iw + uint(ix)) * ch + c]
                        }
                        kw++
                    }
                }
                kh++
            }
            y[gid] = acc
        }
    }
}

let GK_G4A_ATTN_PAST = 12u   //! gemma4a's causal window - self and eleven past rows: `GkG4aAttn`'s PAST default spells it, each driver verifies the family's value against it
let GK_G4A_ATTN_CAP = 50.0   //! gemma4a's score soft cap, verified the same way

struct GkG4aAttnArgs {
    d : uint        //! the row width (compact [npos x d] rows)
    npos : uint
    hs : uint       //! the head width where the stamp leaves HS at 0
    pdsoff : uint   //! the per-dim query scale row's base in wn
    cap : float     //! the score soft cap
    qscale : float  //! the query scale ahead of the per-dim scale, (1 / sqrt(hs)) / log 2 - the CPU chain's log2-domain softmax
    kscale : float  //! the key scale, log(1 + e) / log 2
}

//! gemma4a's causal sliding-window attention with the layer's projected RPE table: one invocation a (query row, head), the
//! window sixteen rows at most (the score array; gemma4a's window is twelve), the head width the stamp's HS or `pa.hs`;
//! the query and key scales come from the host (`gemma4a_attn_scales`), the one rounding of them both homes share
[ |> template_struct_instance]
class template GkG4aAttn {
    @template_constant HS : uint = 0u     //!< the head width served, 0 for `pa.hs`
    @template_constant PAST : uint = 12u  //!< the causal window: `GK_G4A_ATTN_PAST`, spelled as its literal
    @ssbo @binding = 0 @role = "read" q : array<float>
    @ssbo @binding = 1 @role = "read" k : array<float>
    @ssbo @binding = 2 @role = "read" v : array<float>
    @ssbo @binding = 3 @role = "write" ao : array<float>
    @ssbo @binding = 4 @role = "read" rpe : array<float>
    @ssbo @binding = 5 @role = "weight" wn : array<float>
    @kargs pa : GkG4aAttnArgs

    def head_width : uint => gk_fixed_or(HS, pa.hs)

    def g4a_attn_body {
        let gid = gl_GlobalInvocationID.x
        let npos = max(1u, pa.npos)
        let i = gid % npos
        let h = gid / npos
        let hs = head_width()
        if (h * hs >= pa.d) {
            return
        }
        let d = pa.d
        let hoff = h * hs
        let qscale = pa.qscale
        let kscale = pa.kscale
        let j0 = i >= PAST - 1u ? i - (PAST - 1u) : 0u
        var sarr : float[16]
        var m = -1.5e38
        var j = j0
        while (j <= i) {
            let rr = (PAST - (i - j)) * d
            var cs = 0.0
            var rs = 0.0
            var n = 0u
            while (n < hs) {
                let qv = q[i * d + hoff + n] * qscale * wn[pa.pdsoff + n]
                cs += qv * (k[j * d + hoff + n] * kscale)
                rs += qv * rpe[rr + hoff + n]
                n++
            }
            let sc = softcap_exp(cs + rs, pa.cap)
            sarr[j - j0] = sc
            m = max(m, sc)
            j++
        }
        var stot = 0.0
        j = j0
        while (j <= i) {
            let p = exp(sarr[j - j0] - m)
            sarr[j - j0] = p
            stot += p
            j++
        }
        let inv = 1.0 / stot
        var n = 0u
        while (n < hs) {
            var acc = 0.0
            j = j0
            while (j <= i) {
                acc += sarr[j - j0] * v[j * d + hoff + n]
                j++
            }
            ao[i * d + hoff + n] = acc * inv
            n++
        }
    }
}

struct GkRope2dArgs {
    nheads : uint
    hs : uint       //! the head width: the compact row is nheads x hs wide, the rotated pairs per axis hs / 4
    rows : uint
}

//! the 2D neox rope over q or k rows in place, the CPU `rope_neox_2d_rows`'s form: per head the x axis rotates the
//! pairs (j, j + pairs) of its first half against the row's x table, the y axis the same pairs of its second half
//! against the y table (one packed table row is [cx | sx | cy | sy], `pairs` each) - one thread per (row, head, pair), both axes
[ |> template_struct_instance]
class template GkRope2d {
    @ssbo @binding = 0 @role = "readwrite" v : array<float>
    @ssbo @binding = 1 @role = "read" tabs : array<float>
    @kargs pa : GkRope2dArgs

    def rope2d_body {
        let gid = gl_GlobalInvocationID.x
        let pairs = pa.hs / 4u
        let d = pa.nheads * pa.hs
        let per_row = max(1u, pa.nheads * pairs)
        if (gid < pa.rows * per_row) {
            let row = gid / per_row
            let hp = gid % per_row
            let base = row * d + (hp / max(1u, pairs)) * pa.hs
            let j = hp % max(1u, pairs)
            let tb = row * 4u * pairs
            let x0 = v[base + j]
            let x1 = v[base + j + pairs]
            let cx = tabs[tb + j]
            let sx = tabs[tb + pairs + j]
            v[base + j] = x0 * cx - x1 * sx
            v[base + j + pairs] = x0 * sx + x1 * cx
            let yb = base + pa.hs / 2u
            let y0 = v[yb + j]
            let y1 = v[yb + j + pairs]
            let cy = tabs[tb + 2u * pairs + j]
            let sy = tabs[tb + 3u * pairs + j]
            v[yb + j] = y0 * cy - y1 * sy
            v[yb + j + pairs] = y0 * sy + y1 * cy
        }
    }
}

struct GkWdecAttnArgs {
    dim : uint       //! a q row's width
    tstride : uint   //! the K/V planes' positions a head
    len0 : uint      //! the keys row 0 attends; a causal dispatch adds the row index
    causal : uint
    nheads : uint
    nrows : uint
    koff : uint      //! the layer's element base in kk / vv
    voff : uint
    qboff : uint     //! the q bias row's base in wn, folded at the load
    hs : uint        //! the head width where the stamp leaves HS at 0
    scale : float    //! the score scale, 1 / sqrt(hs)
}

let WDEC_CHUNK = 256u   //! the keys a partial's workgroup covers and its `scores` extent - `GkWdecAttnPart`'s literal (a kernel reads no module global)
let WDEC_HS = 64u       //! the whisper decoder's head width, every size of the family; the drivers decline another

//! the whisper decoder's chunked attention, the partials: one workgroup a (chunk, head, row) over 256 keys - the q bias folded
//! into the dot, the chunk's scores staged, their max and exp-sum landed as the (m, s) slot, the unnormalized weighted V as the
//! slot's row; the combine below merges the chunks by log-sum-exp
[ |> template_struct_instance]
class template GkWdecAttnPart : GkWgReduce {
    @template_constant HS : uint = 0u   //!< the head width served, 0 for `pa.hs`
    @ssbo @binding = 0 @role = "read" q : array<float>
    @ssbo @binding = 1 @role = "read" kk : array<float16>
    @ssbo @binding = 2 @role = "read" vv : array<float16>
    @ssbo @binding = 3 @role = "write" pms : array<float>    //! [nch][heads][rows][2]: the chunk's max and sum
    @ssbo @binding = 4 @role = "write" py : array<float>     //! [nch][heads][rows][hs]
    @ssbo @binding = 5 @role = "weight" wn : array<float>
    @kargs pa : GkWdecAttnArgs
    @workgroup scores : float[256]

    def head_width : uint => gk_fixed_or(HS, pa.hs)

    def wdec_attn_part_body {
        let hs = head_width()
        let nhr = max(1u, pa.nheads * pa.nrows)
        let nr = max(1u, pa.nrows)
        let c = gl_WorkGroupID.x / nhr
        let rem = gl_WorkGroupID.x % nhr
        let h = rem / nr
        let r = rem % nr
        let lid = gl_LocalInvocationID.x
        let len = pa.causal != 0u ? pa.len0 + r : pa.len0
        let tb = c * 256u
        let te = min(tb + 256u, len)
        let nloc = te > tb ? te - tb : 0u
        let slot = (c * pa.nheads + h) * pa.nrows + r
        let qbase = r * pa.dim + h * hs
        let kbase = pa.koff + h * pa.tstride * hs
        let vbase = pa.voff + h * pa.tstride * hs
        var t = lid
        while (t < nloc) {
            var s = 0.0
            var j = 0u
            while (j < hs) {
                s += (q[qbase + j] + wn[pa.qboff + h * hs + j]) * float(kk[kbase + (tb + t) * hs + j])
                s += (q[qbase + j + 1u] + wn[pa.qboff + h * hs + j + 1u]) * float(kk[kbase + (tb + t) * hs + j + 1u])
                s += (q[qbase + j + 2u] + wn[pa.qboff + h * hs + j + 2u]) * float(kk[kbase + (tb + t) * hs + j + 2u])
                s += (q[qbase + j + 3u] + wn[pa.qboff + h * hs + j + 3u]) * float(kk[kbase + (tb + t) * hs + j + 3u])
                j += 4u
            }
            scores[t] = s * pa.scale
            t += gl_WorkGroupSize.x
        }
        barrier()
        var mx = -3.0e38
        t = lid
        while (t < nloc) {
            mx = max(mx, scores[t])
            t += gl_WorkGroupSize.x
        }
        var m = 0.0
        wg_max_into(mx, 0u, m)
        var ss = 0.0
        t = lid
        while (t < nloc) {
            let e = exp(scores[t] - m)
            scores[t] = e
            ss += e
            t += gl_WorkGroupSize.x
        }
        var tot = 0.0
        wg_sum_into(ss, 1u, tot)   // its barrier also lands every lane's exponentials before the output loop reads them across lanes
        if (lid == 0u) {
            pms[slot * 2u] = nloc > 0u ? m : -3.0e38
            pms[slot * 2u + 1u] = tot
        }
        var j = lid
        while (j < hs) {
            var acc = 0.0
            var tt = 0u
            while (tt < nloc) {
                acc += scores[tt] * float(vv[vbase + (tb + tt) * hs + j])
                tt++
            }
            py[slot * hs + j] = acc
            j += gl_WorkGroupSize.x
        }
    }
}

//! the Q8_0 block store every requant stamp shares - under OUT_Q8 the stamp binds `outq` and `outs`, and the store's text lives
//! (a stamp off the gate carries no such binding and none of the text): eight consecutive lanes hold a block, `blk_pass` quantizing
//! a row's blocks from `normed_at`, the stamp's value for a plane element under the row's statistics
[ |> template_struct_instance]
class template GkQ8BlockStore : GkWgReduce {
    @template_constant OUT_Q8 : bool = false   //!< the stamp quantizes its rows into Q8_0 blocks: `outq` and the block scales `outs`
    @template_constant OUT_SUM : bool = false  //!< beside the scales, each block's scale x the sum of its quants (`outsum`): the int8 GEMM's min-term feed
    @template_constant OUT_FEED : bool = false //!< beside the rows, the rows tensor leaf's feed of them (`fq`, `fs`, `fm`): up to sixteen token rows' quants in the product's lane order, their scales a (block, token slot) and, on superblocks, each 32-block's scale x quant sum - the stamp binds the three and answers `feed_units`

    def feed_units : uint => 0u   //! the blocks (Q8_0) or superblocks (Q8_K) a token row spans: a block's token row is its index over them

    //! where token row `c` of sixteen sits among a lane's four accumulator columns in the feed's float4 planes
    def feed_slot(c : uint) : uint => gk_feed_slot(c)

    [arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#q8-requant-byte-store")]
    def blk_store(b, lane8 : uint; v : float4) {
        static_if (OUT_Q8) {
            let m = q8_amax3(max(max(abs(v.x), abs(v.y)), max(abs(v.z), abs(v.w))))
            let d = m / 127.0
            let id = d != 0.0 ? 1.0 / d : 0.0
            if (lane8 == 0u) {
                outs[b] = d
            }
            let qb = b * KQ_B32_ELEMS_U + lane8 * 4u
            let q0 = q8_quant1(v.x, id)
            let q1 = q8_quant1(v.y, id)
            let q2 = q8_quant1(v.z, id)
            let q3 = q8_quant1(v.w, id)
            outq[qb] = q0
            outq[qb + 1u] = q1
            outq[qb + 2u] = q2
            outq[qb + 3u] = q3
            static_if (OUT_FEED) {   // the lane's four bytes are a 4-byte group of the product's fragment: token c's k 4t.. or its k 16 + 4t..
                let c = b / max(1u, feed_units())
                let blk = b % max(1u, feed_units())
                if (c < 16u) {
                    let fw = gk_feed_byte(blk, c, lane8 * 4u)
                    fq[fw] = q0
                    fq[fw + 1u] = q1
                    fq[fw + 2u] = q2
                    fq[fw + 3u] = q3
                    if (lane8 == 0u) {
                        fs[blk * 16u + feed_slot(c)] = d
                    }
                }
            }
            static_if (OUT_SUM) {
                var sf = float(int(q0) + int(q1) + int(q2) + int(q3))   // the eight lanes' sums fold like the amax: exact in f32
                sf += gk_subgroup_xor(sf, 1u)
                sf += gk_subgroup_xor(sf, 2u)
                sf += gk_subgroup_xor(sf, 4u)
                if (lane8 == 0u) {
                    outsum[b] = d * sf
                }
            }
        }
    }

    def normed_at(e : uint; mean, inv : float) : float => 0.0   //! the normed value at plane element `e` of the row whose statistics are `mean` and `inv`

    //! the Q8_K superblock `b` from `normed_at` under `inv`: a 32-lane subgroup the superblock, lane `lane` its eight elements from `e0`, 32 apart
    [arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#q8-requant-byte-store")]
    def sblk_store(b, lane, e0 : uint; inv : float) {
        static_if (OUT_Q8) {
            var vals : float[8]
            var m = 0.0
            for [unroll] (r in range(8)) {
                let v = normed_at(e0 + uint(r) * 32u, 0.0, inv)
                vals[r] = v
                m = max(m, abs(v))
            }
            let d = q8k_amax5(m) / 127.0
            if (lane == 0u) {
                outs[b] = d
            }
            let id = d != 0.0 ? 1.0 / d : 0.0
            static_if (OUT_FEED) {
                let c = b / max(1u, feed_units())
                let sb = b % max(1u, feed_units())
                let slot = feed_slot(c)
                if (c < 16u && lane == 0u) {
                    fs[sb * 16u + slot] = d
                }
                for [unroll] (r in range(8)) {
                    let q = q8_quant1(vals[r], id)
                    outq[e0 + uint(r) * 32u] = q
                    if (c < 16u) {   // one superblock a subgroup, so the lanes agree on c: the block's sum folds over them
                        fq[gk_feed_byte(sb * 8u + uint(r), c, lane)] = q
                        let bs = gk_subgroup_add(float(int(q)))
                        if (lane == 0u) {
                            fm[(sb * 8u + uint(r)) * 16u + slot] = d * bs
                        }
                    }
                }
            } else {
                for [unroll] (r in range(8)) {
                    outq[e0 + uint(r) * 32u] = q8_quant1(vals[r], id)
                }
            }
        }
    }

    def blk_pass_blocks : uint => 32u   //! the blocks a pass of `blk_pass` covers: eight lanes a block, so a workgroup's lanes over eight

    //! the row's `nblk` blocks from plane element `base` quantized from `normed_at` into the blocks from `qb0`, `blk_pass_blocks` a pass
    def blk_pass(base, nblk, qb0 : uint; mean, inv : float) {
        static_if (OUT_Q8) {
            let tid = gl_LocalInvocationID.x
            let lane = tid % 32u
            var b = (tid / 32u) * 4u + lane / 8u
            while (b < nblk) {
                let e = base + b * KQ_B32_ELEMS_U + (lane % 8u) * 4u
                let v = float4(normed_at(e, mean, inv), normed_at(e + 1u, mean, inv), normed_at(e + 2u, mean, inv), normed_at(e + 3u, mean, inv))
                blk_store(qb0 + b, lane % 8u, v)
                b += blk_pass_blocks()
            }
        }
    }

    def put_out(i : uint; v : float) : void {}   //! element `i` of a normed row stored in the stamp's out form

    //! the normed row from `normed_at` under `inv`, `n` wide, stored at `base` over `tg` lanes, a column a lane a step
    def store_rows(base, n, tg : uint; inv : float) {
        var j = gl_LocalInvocationID.x
        while (j < n) {
            let nj = normed_at(j, 0.0, inv)
            let ij = base + j
            put_out(ij, nj)
            j += tg
        }
    }

    //! the normed row from `normed_at` under `inv`, `n` wide, stored at `base` over `tg` lanes with four elements in flight a lane
    [arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#residual-step-fma")]
    def store_x4(base, n, tg : uint; inv : float) {
        let last = n - 1u
        var j = gl_LocalInvocationID.x
        while (j < n) {
            let j1 = min(j + tg, last)
            let j2 = min(j + 2u * tg, last)
            let j3 = min(j + 3u * tg, last)
            let n0 = normed_at(j, 0.0, inv)
            let n1 = normed_at(j1, 0.0, inv)
            let n2 = normed_at(j2, 0.0, inv)
            let n3 = normed_at(j3, 0.0, inv)
            put_out(base + j, n0)
            if (j + tg < n) {
                put_out(base + j1, n1)
            }
            if (j + 2u * tg < n) {
                put_out(base + j2, n2)
            }
            if (j + 3u * tg < n) {
                put_out(base + j3, n3)
            }
            j += 4u * tg
        }
    }
}

//! the residual step's arguments, every stamp of `GkResidualRow` reading its fields under these names
struct GkAddRmsArgs {
    dim : uint
    add_on : uint
    woff : uint      //! the norm weight row's base in wn
    eps : float
    ascale : float
    row0 : uint
    slots : uint     //! the combine twins: routed slots per position
    lstride : uint   //! the combine twins: the logits row stride (the gate logit, when `gated`, is the row's last)
    gated : uint     //! the combine twins: the shared expert's gate scales its row
    pre_on : uint    //! the add partner is rms-normed with the row at `pwoff` before the add (a gemma's post-attention / post-FFN norm)
    pwoff : uint
    no_norm : uint   //! the requant twins quantize the updated row as it is - the E-series residual feeding its per-layer-embedding gate
    dbias_on : uint  //! the combine twins: each routed row takes its expert's down bias (gpt-oss) before its routing weight scales it
    dboff : uint     //! ... this layer's row base in the down-bias plane ([ne x dim] rows a layer)
    abias_on : uint  //! the add partner carries a bias row out of wn before the add (gpt-oss's attention output bias)
    aboff : uint     //! ... that row's base in wn
}

//! The residual step's shell, a workgroup of `LANES` a row: x = (x + a) . ascale, under `pre_on` the add partner rms-normed under
//! its weight row first (the gemma sandwich), the updated row kept and its squares summed; a stamp supplies the accessors and a
//! `pa` carrying `GkAddRmsArgs`' fields under their names
[ |> template_struct_instance]
class template GkResidualRow : GkQ8BlockStore {
    @template_constant LANES : uint = 256u          //!< the workgroup's lanes, the row loops' stride; 0 = the threadgroup's own size

    def override blk_pass_blocks : uint => LANES == 0u ? 32u : LANES / 8u
    @template_constant NORM_SWITCH : bool = false   //!< the runtime `no_norm` arm of `pa`
    @template_constant PRE : bool = true            //!< the sandwich arm
    @template_constant PRE_SWITCH : bool = true     //!< `pa.pre_on` switches the sandwich arm at run time; off, a PRE stamp always norms the partner
    @template_constant X4 : bool = true             //!< four columns in flight a lane where the partner is not normed first
    @template_constant ARMS : bool = true           //!< the run-time `add_on` and `abias_on` arms; off, the stamp always adds and carries no bias row

    def abstract width : uint                         //! the row's width
    def abstract xin(i : uint) : float                //! the residual stream's element `i`, a row base folded in
    def abstract xout(i : uint; v : float) : void     //! ... written back
    def abstract partner(i : uint) : float            //! the add partner's element `i`
    def abstract stash(k : uint; v : float) : void    //! the row's column `k` kept for the re-read - a slab, or nothing where the row is re-read
    def abstract stashed(k : uint) : float            //! ... read back
    def abstract pre_partner(base, k : uint) : float  //! the sandwich form's partner column: off the stash, or recomputed

    //! column `k` stepped a lane-stride on: `LANES`, or the threadgroup's own size where the stamp leaves it 0
    [tag_function(spirv_inline)]
    def next_col(var k : uint&) {
        static_if (LANES == 0u) {
            k += gl_WorkGroupSize.x
        } else {
            k += LANES
        }
    }

    //! the next norm's weight row base in wn: `pa.woff`, or the stamp's own where its layout fixes it
    [tag_function(spirv_inline)]
    def norm_base : uint => pa.woff

    //! the add partner's post-norm weight row base in wn: `pa.pwoff`, or the stamp's own where its layout fixes it
    [tag_function(spirv_inline)]
    def pre_base : uint => pa.pwoff

    def norm_weight(e : uint) : float {
        static_if (NORM_SWITCH) {
            return pa.no_norm != 0u ? 1.0 : wn[norm_base() + e]
        } else {
            return wn[norm_base() + e]
        }
    }

    //! the add partner's element `j` of the row at `base`, its bias row added under `abias_on`
    def apart(base, j : uint) : float => partner(base + j) + (ARMS && pa.abias_on != 0u ? wn[pa.aboff + j] : 0.0)

    //! the residual add, the row stash and the sum of squares over the row at `base` into `ss`; under `pre_on` the partner is normed
    //! first (its own reduce, the stash holding it meanwhile)
    [arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#residual-step-fma")]
    def accum_row_into(base : uint; var ss : float&) {
        ss = 0.0
        static_if (PRE) {
            static_if (PRE_SWITCH) {
                if (pa.pre_on != 0u) {
                    pre_cols_into(base, ss)
                } else {
                    add_cols_into(base, ss)
                }
            } else {
                pre_cols_into(base, ss)
            }
        } else {
            add_cols_into(base, ss)
        }
    }

    //! the sandwich form over the row at `base`: the partner normed first, then off the row stash a column a round
    def pre_cols_into(base : uint; var ss : float&) {
        let dim = width()
        var ainv = 0.0
        if ((!ARMS || pa.add_on != 0u)) {
            var sa = 0.0
            var j = gl_LocalInvocationID.x
            while (j < dim) {
                let a = apart(base, j)
                stash(j, a)
                sa = mad(a, a, sa)
                next_col(j)
            }
            wg_rms_inv_into(sa, dim, pa.eps, 0u, ainv)
        }
        var k = gl_LocalInvocationID.x
        while (k < dim) {
            let v = (!ARMS || pa.add_on != 0u) ? mad(wn[pre_base() + k], pre_partner(base, k) * ainv, xin(base + k)) * pa.ascale : xin(base + k)
            keep(base, k, v, ss)
            next_col(k)
        }
    }

    //! the plain add over the row at `base`: four columns in flight a lane under `X4`
    def add_cols_into(base : uint; var ss : float&) {
        let dim = width()
        var k = gl_LocalInvocationID.x
        static_if (X4) {
            let last = dim - 1u
            while (k < dim) {
                let k1 = min(k + LANES, last)
                let k2 = min(k + 2u * LANES, last)
                let k3 = min(k + 3u * LANES, last)
                var v0 = xin(base + k)
                var v1 = xin(base + k1)
                var v2 = xin(base + k2)
                var v3 = xin(base + k3)
                if ((!ARMS || pa.add_on != 0u)) {
                    let a0 = apart(base, k)
                    let a1 = apart(base, k1)
                    let a2 = apart(base, k2)
                    let a3 = apart(base, k3)
                    v0 = (v0 + a0) * pa.ascale
                    v1 = (v1 + a1) * pa.ascale
                    v2 = (v2 + a2) * pa.ascale
                    v3 = (v3 + a3) * pa.ascale
                }
                keep(base, k, v0, ss)
                if (k + LANES < dim) {
                    keep(base, k1, v1, ss)
                }
                if (k + 2u * LANES < dim) {
                    keep(base, k2, v2, ss)
                }
                if (k + 3u * LANES < dim) {
                    keep(base, k3, v3, ss)
                }
                k += 4u * LANES
            }
        } else {
            while (k < dim) {
                let x = xin(base + k)
                let v = (!ARMS || pa.add_on != 0u) ? (x + apart(base, k)) * pa.ascale : x
                keep(base, k, v, ss)
                next_col(k)
            }
        }
    }

    //! column `k` of the row at `base` kept: written back, stashed for the re-read, its square added to `ss`
    def keep(base, k : uint; v : float; var ss : float&) {
        xout(base + k, v)
        stash(k, v)
        ss = mad(v, v, ss)
    }

    //! the row's norm inverse off its sum of squares (slot 1: the add partner's norm took slot 0) - one under `no_norm` on a
    //! NORM_SWITCH stamp (the reduce still runs: its barrier is every thread's)
    def row_inv_into(ss : float; var inv : float&) {
        wg_rms_inv_into(ss, width(), pa.eps, 1u, inv)
        static_if (NORM_SWITCH) {
            if (pa.no_norm != 0u) {
                inv = 1.0
            }
        }
    }

    //! the normed row quantized out of the stash into Q8_0 blocks from block `qb0` (the block pass over the stash's columns)
    def quant32(qb0 : uint; inv : float) {
        static_if (OUT_Q8) {
            blk_pass(0u, width() / KQ_B32_ELEMS_U, qb0, 0.0, inv)
        }
    }

    def override normed_at(e : uint; mean, inv : float) : float => norm_weight(e) * (stashed(e) * inv)
}

//! The residual step a workgroup a row over the step's planes (`GkResidualRow`), its normed row out in the stamp's form - f32
//! (`HX`: its f16 twin beside), f16, Q8_0 blocks, or none (the stream rows updated alone); the stamp supplies the row stash
[ |> template_struct_instance]
class template GkAddRmsRows : GkResidualRow {
    @ssbo @binding = 0 @role = "readwrite" xs : array<float>   //! the residual stream's rows, updated in place
    @ssbo @binding = 1 @role = "read" aa : array<float>        //! the add partner rows
    @ssbo @binding = 2 @role = "weight" wn : array<float>      //! the norms plane: the norm row at `woff`, the post norm at `pwoff`, the bias row at `aboff`
    @ssbo @binding = 3 @role = "write" @template_gate = OUT_F32 yo : array<float>
    @ssbo @binding = 3 @role = "write" @template_gate = OUT_F16 outh : array<float16>
    @ssbo @binding = 3 @role = "write" @template_gate = OUT_Q8 outq : array<int8>
    @ssbo @binding = 10 @role = "write" @template_gate = OUT_Q8 outs : array<float>   //! past every combine family's own bindings
    @ssbo @binding = 12 @role = "write" @template_gate = HX yh : array<float16>       //! the f32 row's f16 twin
    @ssbo @binding = 13 @role = "write" @template_gate = OUT_SUM outsum : array<float>   //! the blocks' scale x quant sum
    @ssbo @binding = 14 @role = "write" @template_gate = XT yt : array<float16>       //! the twin in the rows8 x table's k-slot order
    @ssbo @binding = 15 @role = "write" @template_gate = XT ys : array<float>         //! the rows8 token sums of the twin's halves
    @kargs pa : GkAddRmsArgs
    @template_constant OUT_F32 : bool = false
    @template_constant OUT_F16 : bool = false
    @template_constant HX : bool = false
    @template_constant XT : bool = false   //!< the rows8 table mode: an HX stamp at LANES 0 over a width of whole 32-blocks, at most eight rows

    def override width : uint => pa.dim
    def override xin(i : uint) : float => xs[i]
    def override xout(i : uint; v : float) : void {
        xs[i] = v
    }
    def override partner(i : uint) : float => aa[i]

    //! row `r` stepped, its normed row stored in the stamp's out form or quantized into its Q8_0 blocks
    def add_rms_row(r : uint) {
        let base = r * pa.dim
        var ss = 0.0
        accum_row_into(base, ss)
        static_if (OUT_Q8) {
            var inv = 0.0
            row_inv_into(ss, inv)
            quant32(r * (pa.dim / KQ_B32_ELEMS_U), inv)
        } else {
            static_if (OUT_F32 || OUT_F16) {
                var inv = 0.0
                row_inv_into(ss, inv)
                static_if (XT) {
                    store_table_rows(r, base, inv)
                } else {
                    store_out(base, inv)
                }
            } else {
                static_if (XT) {
                    store_table_stream(r, base)
                }
            }
        }
    }

    //! the rows8 table of the stream row `r` at `base` as the step left it (a stamp storing no norm)
    def store_table_stream(r, base : uint) {
        static_if (XT) {
            let tg = gl_WorkGroupSize.x
            var j = gl_LocalInvocationID.x
            while (j < pa.dim) {
                table_put(r, base, j, stashed(j))
                j += tg
            }
        }
    }

    //! `store_rows` over row `r` at `base` with the rows8 table beside
    def store_table_rows(r, base : uint; inv : float) {
        static_if (XT) {
            let tg = gl_WorkGroupSize.x
            var j = gl_LocalInvocationID.x
            while (j < pa.dim) {
                let v = normed_at(j, 0.0, inv)
                put_out(base + j, v)
                table_put(r, base, j, v)
                j += tg
            }
        }
    }

    //! column `j` of row `r` at `base` into the rows8 table: a subgroup's 32 lanes one aligned 32-block, the block's halves
    //! at their k-slots and their sum at the block's token slot
    def table_put(r, base, j : uint; v : float) {
        static_if (XT) {
            rows8_table_put(yt, ys, base + j, j, r, pa.dim, v, true)   //! the Metal home's, the one home that stamps `XT`
        }
    }

    //! the normed row of the row at `base` under `inv`, four columns in flight a lane under `X4`
    [arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#residual-step-fma")]
    def store_out(base : uint; inv : float) {
        static_if (X4) {
            store_x4(base, pa.dim, LANES, inv)
        } else {
            static_if (LANES == 0u) {
                let tg = gl_WorkGroupSize.x
                store_rows(base, pa.dim, tg, inv)
            } else {
                store_rows(base, pa.dim, LANES, inv)
            }
        }
    }

    //! the normed row's element `i` stored in the stamp's out form: floats to `yo` (and halves to `yh` under `HX`), halves to `outh`
    def override put_out(i : uint; v : float) : void {
        static_if (OUT_F32) {
            yo[i] = v
        }
        static_if (OUT_F16) {
            outh[i] = float16(v)
        }
        static_if (HX) {
            yh[i] = float16(v)
        }
    }
}

struct GkWdecCombArgs {
    dim : uint
    nchunks : uint
    nheads : uint
    nrows : uint
    hs : uint        //! the head width where the stamp leaves HS at 0
}

//! the chunked attention's combine over one row's head slice: the chunks' (m, s) slots merged by log-sum-exp, the lanes
//! striding the head's columns; the OUT_Q8 stamp (Vulkan's decoder feed, a head of 64 over 64 lanes) quantizes the slice into its
//! two Q8_0 blocks in place of the f32 store
[ |> template_struct_instance]
class template GkWdecAttnComb : GkQ8BlockStore {
    @template_constant HS : uint = 0u   //!< the head width served, 0 for `pa.hs`
    @ssbo @binding = 0 @role = "read" pms : array<float>
    @ssbo @binding = 1 @role = "read" py : array<float>
    @ssbo @binding = 2 @role = "write" @template_gate = "!OUT_Q8" y : array<float>
    @ssbo @binding = 6 @role = "write" @template_gate = OUT_Q8 outq : array<int8>
    @ssbo @binding = 7 @role = "write" @template_gate = OUT_Q8 outs : array<float>
    @kargs pa : GkWdecCombArgs
    @workgroup @template_gate = OUT_Q8 slice : float[64]   //! the OUT_Q8 stamp's row slice ahead of its block store: 64 lanes, a head of 64

    def head_width : uint => gk_fixed_or(HS, pa.hs)

    def wdec_attn_comb_body {
        let hs = head_width()
        let nr = max(1u, pa.nrows)
        let h = gl_WorkGroupID.x / nr
        let r = gl_WorkGroupID.x % nr
        let lid = gl_LocalInvocationID.x
        var mg = -3.0e38
        var c = 0u
        while (c < pa.nchunks) {
            mg = max(mg, pms[((c * pa.nheads + h) * pa.nrows + r) * 2u])
            c++
        }
        var tot = 0.0
        c = 0u
        while (c < pa.nchunks) {
            let slot = (c * pa.nheads + h) * pa.nrows + r
            tot = mad(pms[slot * 2u + 1u], exp(pms[slot * 2u] - mg), tot)
            c++
        }
        let inv = 1.0 / max(tot, 1.0e-30)
        var j = lid
        while (j < hs) {
            var acc = 0.0
            c = 0u
            while (c < pa.nchunks) {
                let slot = (c * pa.nheads + h) * pa.nrows + r
                acc = mad(py[slot * hs + j], exp(pms[slot * 2u] - mg), acc)
                c++
            }
            static_if (OUT_Q8) {
                slice[j] = acc * inv
            } else {
                y[r * pa.dim + h * hs + j] = acc * inv
            }
            j += gl_WorkGroupSize.x
        }
        static_if (OUT_Q8) {
            barrier()
            if (lid < hs / 4u) {
                let b0 = (r * pa.dim + h * hs) / KQ_B32_ELEMS_U
                let v = float4(slice[lid * 4u], slice[lid * 4u + 1u], slice[lid * 4u + 2u], slice[lid * 4u + 3u])
                blk_store(b0 + lid / 8u, lid % 8u, v)
            }
        }
    }
}

struct GkRestrideArgs {
    rows : uint
    rows_pad : uint //! the padded panel's row cap (the scratch's, a multiple of the l column - `tower_cap_rows`): PAD writes zero rows past `rows` up to it, the unpad reads `rows`
    nheads : uint
    hs : uint
    hsp : uint
    sstride : uint  //! the compact rows' stride and the column their heads start at (a fused [q | k | v] row: 3d and 0 / d / 2d)
    soff : uint
    boff : uint     //! the BIAS stamps: the projection's bias row in wn, added as the compact row is read
    doff : uint     //! the padded panel's element base in its binding (the pad direction)
}

//! the head restride between the compact rows [rows x heads x hs] (at `sstride` / `soff`) and the attention tile's padded panel
//! [rows_pad x heads x hsp], one thread an element of the padded space: PAD writes the panel at `doff` with zero lanes and zero rows
//! past `rows` (f16 saturated under OUT16, the BIAS stamps adding the bias row as they read); the other way reads the compact rows back
[ |> template_struct_instance]
class template GkRestride {
    @template_constant PAD : bool = true
    @template_constant OUT16 : bool = false
    @template_constant BIAS : bool = false   //! the pad adds the bias row at `boff` (the whisper-class q / k / v biases fold into the restride)
    @ssbo @binding = 0 @role = "read" src : array<float>
    @ssbo @binding = 1 @role = "write" @template_gate = "!OUT16" dst : array<float>
    @ssbo @binding = 2 @role = "write" @template_gate = OUT16 dsth : array<float16>
    @ssbo @binding = 3 @role = "weight" @template_gate = BIAS wn : array<float>
    @kargs pa : GkRestrideArgs

    def restride_body {
        let gid = gl_GlobalInvocationID.x
        let per_row = pa.nheads * pa.hsp
        let rows_out = PAD ? pa.rows_pad : pa.rows
        if (gid < rows_out * per_row) {
            let row = gid / per_row
            let hp = gid % per_row
            let head = hp / pa.hsp
            let lane = hp % pa.hsp
            let ci = row * pa.sstride + pa.soff + head * pa.hs + lane
            static_if (PAD) {
                var v = 0.0
                if (lane < pa.hs && row < pa.rows) {
                    v = src[ci]
                    static_if (BIAS) {
                        v += wn[pa.boff + head * pa.hs + lane]
                    }
                }
                static_if (OUT16) {
                    dsth[pa.doff + gid] = half_sat(v)
                } else {
                    dst[pa.doff + gid] = v
                }
            } else {
                if (lane < pa.hs) {
                    static_if (OUT16) {
                        dsth[ci] = half_sat(src[gid])
                    } else {
                        dst[ci] = src[gid]
                    }
                }
            }
        }
    }
}


struct GkMelNormArgs {
    n_mel : uint
    n_frames : uint   //! the frames the mel holds
    valid : uint      //! the real frames: the statistics run over them, the frames past them read zero
    mfloor : float    //! the LOG_IN stamp's log guard
}

//! canary's per-feature normalization of a frame-major mel in place, one thread a mel column: the column's mean and unbiased
//! deviation over the valid frames, every valid frame normalized, the tail frames zero; the LOG_IN stamp takes the log of
//! the mel sums first (Metal's mel GEMM leaves the sums, Vulkan's mel kernel the logs)
[ |> template_struct_instance]
class template GkMelNorm {
    @template_constant LOG_IN : bool = false
    @ssbo @binding = 0 @role = "readwrite" mel : array<float>
    @kargs pa : GkMelNormArgs

    def mel_norm_body {
        let j = gl_GlobalInvocationID.x
        if (j < pa.n_mel) {
            let nm = pa.n_mel
            var sum = 0.0
            for (i in urange(pa.valid)) {
                static_if (LOG_IN) {
                    let v = log(mel[i * nm + j] + pa.mfloor)
                    mel[i * nm + j] = v
                    sum += v
                } else {
                    sum += mel[i * nm + j]
                }
            }
            let mean = sum / float(max(1u, pa.valid))
            var sq = 0.0
            for (i in urange(pa.valid)) {
                let dv = mel[i * nm + j] - mean
                sq += dv * dv
            }
            let denom = sqrt(sq / max(float(pa.valid) - 1.0, 1.0)) + 1e-5
            for (i in urange(pa.valid)) {
                mel[i * nm + j] = (mel[i * nm + j] - mean) / denom
            }
            for (i in urange(pa.valid, pa.n_frames)) {
                mel[i * nm + j] = 0.0
            }
        }
    }
}

struct GkFrameWindowArgs {
    n_fft : uint    //! a frame's taps
    hop : uint
    frames : uint   //! the live frames
    rows : uint     //! the rows written, `n_fft` apart: the live frames, then zero rows (a GEMM's row pad)
    woff : uint     //! the window [n_fft]'s element base in its binding
}

//! gigaam's windowed frames off the raw samples, no center padding: row i column j = win[j] x samp[i hop + j], the CPU
//! frame loop's one product; the row pad zero; one element an invocation over rows x n_fft
[ |> template_struct_instance]
class template GkFrameWindow {
    @ssbo @binding = 0 @role = "read" samp : array<float>
    @ssbo @binding = 1 @role = "weight" win : array<float>
    @ssbo @binding = 2 @role = "write" xw : array<float>
    @kargs pa : GkFrameWindowArgs

    def frame_window_body {
        let gid = gl_GlobalInvocationID.x
        let ld = max(pa.n_fft, 1u)
        if (gid < pa.rows * ld) {
            let i = gid / ld
            let j = gid % ld
            var v = 0.0
            if (i < pa.frames) {
                v = win[pa.woff + j] * samp[i * pa.hop + j]
            }
            xw[gid] = v
        }
    }
}

let GK_MEL_LOG_MAX = 0u     //! log(max(sum, lo)): gemma4a, the whisper preprocessors
let GK_MEL_LOG_ADD = 1u     //! log(sum + lo): canary
let GK_MEL_LOG_CLAMP = 2u   //! log(clamp(sum, lo, hi)): gigaam, the CPU `MelLog.ln_clamp_f`

struct GkMelLogArgs {
    n_bins : uint
    n_mel : uint
    frames : uint                    //! a power row is `n_bins` wide
    foff : uint                    //! the filters [n_mel][n_bins]' element base in their binding
    lo : float            //! the floor
    hi : float            //! the clamp's ceiling (`GK_MEL_LOG_CLAMP` alone)
    scale : float         //! the log's scale: log10 e for a log10 store, 1 for the natural log
    frame_major : uint    //! 1 = rows [frame][mel], 0 = [mel][frame] (the whisper preprocessors)
    form : uint           //! the floor's law, a `GK_MEL_LOG_*` (the body's literals)
}

//! the log filterbank: one invocation a (frame, mel row) sums the frame's power row against the row's filter in float, the
//! CPU's `MelSum.float_dot` order, and stores the log of the floored sum times `scale`; the invocation order is the store's,
//! so either layout writes coalesced
[ |> template_struct_instance]
class template GkMelLog {
    @template_constant GIGAAM : bool = false   //!< gigaam's fixed law as literals: frame-major, the natural log of the sum clamped to gigaam's `GIGAAM_MEL_FLOOR` / `_CEIL`; the kargs' law fields unread
    @ssbo @binding = 0 @role = "read" pw : array<float>
    @ssbo @binding = 1 @role = "read" fil : array<float>   //! a seat refills its filters per call (the qwen3a / whisper mel)
    @ssbo @binding = 2 @role = "write" mel : array<float>
    @kargs pa : GkMelLogArgs

    def mel_log_body {
        let gid = gl_GlobalInvocationID.x
        let nm = max(pa.n_mel, 1u)
        let nf = max(pa.frames, 1u)
        if (gid < pa.frames * nm) {
            static_if (GIGAAM) {
                let pb = (gid / nm) * pa.n_bins
                let fb = pa.foff + (gid % nm) * pa.n_bins
                var sum = 0.0
                for (k in urange(pa.n_bins)) {
                    sum += pw[pb + k] * fil[fb + k]
                }
                mel[gid] = log(clamp(sum, 1e-9, 1e9))
            } else {
                let fm = pa.frame_major != 0u
                let j = fm ? gid % nm : gid / nf
                let f = fm ? gid / nm : gid % nf
                let pb = f * pa.n_bins
                let fb = pa.foff + j * pa.n_bins
                var sum = 0.0
                for (k in urange(pa.n_bins)) {
                    sum += pw[pb + k] * fil[fb + k]
                }
                let v = pa.form == 2u ? clamp(sum, pa.lo, pa.hi) : (pa.form == 1u ? sum + pa.lo : max(sum, pa.lo))
                mel[gid] = log(v) * pa.scale
            }
        }
    }
}

struct GkQ3aShuffleArgs {
    nch : uint          //! the conv channel count
    ncp : uint          //! a conv3 row's stride (the channels, or Metal's 64-padded ones)
    chunk_stride : uint //! a chunk's elements in y3 (16 x 13 rows of ncp, or Metal's row-padded chunk)
    npos : uint         //! the window's positions
}

let Q3A_TOK_PER_CHUNK = 13u   //! the shuffle's positions a chunk, its body's literal (a kernel reads no module global); a seat checks the family's agrees

//! the qwen3a feature rows off the third conv stage, the conv_out GEMM's feed: feat[ci][ow][h + 16 c] = y3[ci][(h x 13 + ow) x ncp + c],
//! thirteen positions a chunk; the stamp names the feed's element type `OT` (the f16 tile's halves, the f32 tile's floats)
[ |> template_struct_instance]
class template GkQ3aShuffle {
    @ssbo @binding = 0 @role = "read" y3 : array<float>
    @ssbo @binding = 1 @role = "write" feat : array<OT>
    @kargs pa : GkQ3aShuffleArgs

    def q3a_shuffle_body {
        let gid = gl_GlobalInvocationID.x
        let feat_w = max(1u, 16u * pa.nch)
        if (gid < pa.npos * feat_w) {
            let tok = 13u
            let row = gid / feat_w
            let j = gid % feat_w
            let h = j % 16u
            let c = j / 16u
            let ci = row / tok
            let ow = row % tok
            feat[gid] = OT(y3[ci * pa.chunk_stride + (h * tok + ow) * pa.ncp + c])   // nolint:PERF020,LINT019 — the f16 stamp narrows here; on the f32 stamp the cast is the identity
        }
    }
}

struct GkPatchIm2colArgs {
    w : uint          //! the canvas width in pixels
    p : uint          //! the patch side
    row_dim : uint    //! a column row's padded width; the columns past 3 x p x p read zero
    npos : uint       //! the patch rows; the rows past them up to `total` read zero (the GEMM's row pad)
    total : uint      //! the rows written x row_dim
    scale : float     //! the pixel map ahead of the conv: x . scale + shift (gemma4v's [0, 1] -> [-1, 1])
    shift : float
}

//! the vision stems' patch im2col over interleaved RGB planes [h][w][3]: row pi = patch (pi / n_cols, pi % n_cols) in row-major
//! order, column c x p x p + ky x p + kx = channel c's pixel (ky, kx) of the patch, the CPU `im2col_rgb_patches`' layout; one
//! element an invocation, the pad columns and the pad rows written zero
[ |> template_struct_instance]
class template GkPatchIm2col {
    @ssbo @binding = 0 @role = "read" src : array<float>
    @ssbo @binding = 1 @role = "write" dst : array<float>
    @kargs pa : GkPatchIm2colArgs

    def patch_im2col_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.total) {
            let pi = gid / pa.row_dim
            let j = gid % pa.row_dim
            let psq = pa.p * pa.p
            var v = 0.0
            if (pi < pa.npos && j < 3u * psq) {
                let c = j / psq
                let k = j % psq
                let n_cols = max(1u, pa.w / pa.p)
                let py = (pi / n_cols) * pa.p + k / pa.p
                let px = (pi % n_cols) * pa.p + k % pa.p
                v = src[(py * pa.w + px) * 3u + c] * pa.scale + pa.shift
            }
            dst[gid] = v
        }
    }
}

struct GkIm2col2dArgs {
    iw : uint         //! the source block's width (frames), height (mel rows / channels' rows) and channel count
    ih : uint
    cin : uint
    sstride : uint    //! a source pixel's stride: cin, or the padded channel rows a GEMM wrote
    kdp : uint        //! the column row's padded width, a tile multiple; the columns past cin x 9 read zero
    rows : uint       //! the output rows of every chunk: chunks x oh x ow
    soff : uint       //! the source's element base in its binding
}

//! the im2col of a 3x3 conv2d over a window's chunks, the conv GEMM's feed: row r = (chunk, oy, ox), column k = (ic x 3 + kh)
//! x 3 + kw - the file's weight order, so the weights need no permute; the source rows are [chunk][ih][iw][sstride]; the stamp
//! names the feed's element type `OT` and the conv's geometry (k3 s2 p1 by default; the pads sum to at most 3 an axis)
[ |> template_struct_instance]
class template GkIm2col2d {
    @template_constant STRIDE : uint = 2u   //!< both axes' stride
    @template_constant PAD_T : uint = 1u    //!< the zero rows above the h axis (an audio front's time)
    @template_constant PAD_B : uint = 1u    //!< ... below it
    @template_constant PAD_L : uint = 1u    //!< the zero columns left of the w axis (its mel bins)
    @template_constant PAD_R : uint = 1u    //!< ... right of it
    @ssbo @binding = 0 @role = "read" src : array<float>
    @ssbo @binding = 1 @role = "write" col : array<OT>
    @kargs pa : GkIm2col2dArgs

    def im2col2d_body {
        let gid = gl_GlobalInvocationID.x
        let kdp = max(1u, pa.kdp)
        if (gid < pa.rows * kdp) {
            let r = gid / kdp
            let k = gid % kdp
            var v = 0.0
            if (k < pa.cin * 9u) {
                let ow = (pa.iw - (3u - PAD_L - PAD_R)) / STRIDE + 1u
                let oh = (pa.ih - (3u - PAD_T - PAD_B)) / STRIDE + 1u
                let per_chunk = max(1u, oh * ow)
                let ci = r / per_chunk
                let rr = r % per_chunk
                let ic = k / 9u
                let kh = (k % 9u) / 3u
                let kw = k % 3u
                let iy = int((rr / ow) * STRIDE + kh) - int(PAD_T)
                let ix = int((rr % ow) * STRIDE + kw) - int(PAD_L)
                if (iy >= 0 && iy < int(pa.ih) && ix >= 0 && ix < int(pa.iw)) {
                    v = src[pa.soff + ci * (pa.ih * pa.iw * pa.sstride) + (uint(iy) * pa.iw + uint(ix)) * pa.sstride + ic]
                }
            }
            col[gid] = OT(v)   // nolint:PERF020,LINT019 — the f16 stamp narrows here; on the f32 stamp the cast is the identity
        }
    }
}

struct GkBiasActArgs {
    d : uint        //! the row width, a 4-multiple
    nelem : uint
    boff : uint     //! the bias row's base in wn
    act : uint
    xoff : uint     //! the rows' base in x (a Metal site inside a larger buffer; 0 elsewhere)
}

//! a GEMM output's bias row added in place, then the activation `pa.act` names (`act_f32`), or the shifted Swish SHIFTED names;
//! the SCALE stamp multiplies the rows by the row at `boff` instead (TtsPkRowScale's layer scale)
[ |> template_struct_instance]
class template GkBiasAct {
    @template_constant OUT16 : bool = false   //! the biased, activated rows stored as f16 into `outh` (the cm2 tile's feed), x read alone; else in place
    @template_constant BIAS : bool = true     //! the bias row added ahead of the activation; false = the activation alone (the Conformer's silu rows)
    @template_constant SCALE : bool = false   //! the row at `boff` multiplies the rows instead (a layer scale), no activation; BIAS stays true for the binding
    @template_constant SHIFTED : int = 0      //! 1 the Zapformer's SwishR, 2 its SwishL (the CPU `SWISH_R` / `SWISH_L`), `pa.act` unread; 0 `pa.act`
    @ssbo @binding = 0 @role = "readwrite" x : array<float>
    @ssbo @binding = 1 @role = "weight" @template_gate = BIAS wn : array<float>
    @ssbo @binding = 2 @role = "write" @template_gate = OUT16 outh : array<float16>
    @kargs pa : GkBiasActArgs

    def store(e : uint; v : float) : void {
        static_if (OUT16) {
            outh[e] = half_sat(v)
        } else {
            x[pa.xoff + e] = v
        }
    }

    //! one element: the bias (or the scale row) at its column, then the activation
    def bias_act_at(e : uint) {
        let c = e % max(1u, pa.d)
        var v = x[pa.xoff + e]
        static_if (SCALE) {
            v *= wn[pa.boff + c]
        } else {
            static_if (BIAS) {
                v += wn[pa.boff + c]
            }
            static_if (SHIFTED == 1) {
                v = shifted_swish_f32(v, 0.683202862739563, -0.31602001190185547, -0.012898006476461887, 0.133248575988922)
            } static_elif (SHIFTED == 2) {
                v = shifted_swish_f32(v, 0.639521598815918, -2.087040662765503, -0.021007252857089043, 0.2303316444158554)
            } else {
                v = act_f32(v, pa.act)
            }
        }
        store(e, v)
    }

    def bias_act_body {
        let e = gl_GlobalInvocationID.x * 4u
        if (e < pa.nelem) {
            bias_act_at(e)
            if (e + 1u < pa.nelem) {
                bias_act_at(e + 1u)
            }
            if (e + 2u < pa.nelem) {
                bias_act_at(e + 2u)
            }
            if (e + 3u < pa.nelem) {
                bias_act_at(e + 3u)
            }
        }
    }

}

let F16_MAX = 65504.0   //! the f16 range's edge: a plain halves feed clamps to it, so no inf reaches a tile

//! the clamp record at the half range: the plain f32 -> f16 rows (`scale` on the way in, the halves at `hoff`)
def gk_f16_rows_args(nelem : uint; scale : float = 1.0; hoff : uint = 0u) : GkClampArgs
    => GkClampArgs(nelem = nelem, lo = -F16_MAX, hi = F16_MAX, scale = scale, hoff = hoff)

struct GkClampArgs {
    nelem : uint          //! a 4-multiple (every tower width is a 64-multiple)
    lo : float
    hi : float
    scale : float         //! a multiplier ahead of the clamp (the softmax scale a K twin carries; 1 elsewhere)
    xoff : uint           //! the rows' base in x
    hoff : uint           //! the rows' base in the half plane or the copy
    rown : uint           //! the `STRIDED` stamp's row width (elements)
    hxs : uint            //! ... and its half rows' stride: a row of `rown` lands every `hxs` elements
}

//! rows clamped to [lo, hi] - in place, into `dst` (COPY: the clamp ahead of an f32 GEMM on Metal), or as halves into `outh` with
//! the bounds cut to the half range (OUT16: the f16 feed of a clamped GEMM input, or at the half range's bounds the plain
//! f32 -> f16 rows; IN16 with COPY: half rows read from `inh` widened into `dst`); four elements an invocation
[ |> template_struct_instance]
class template GkClampRows {
    @template_constant OUT16 : bool = false
    @template_constant COPY : bool = false
    @template_constant IN16 : bool = false     //!< the rows read as halves from `inh` in place of `x` (`COPY`: the f32 tile's feed off an f16 one)
    @template_constant STRIDED : bool = false  //!< the half rows land `pa.hxs` apart (`OUT16`): a consumer that reads a row a thread wants them off a page multiple
    @ssbo @binding = 0 @role = "readwrite" @template_gate = "!IN16" x : array<float>
    @ssbo @binding = 1 @role = "write" @off = "hbase" @template_gate = OUT16 outh : array<float16>   //!< `hbase`: the Metal builder's bind offset, the base `pa.hoff` counts from
    @ssbo @binding = 2 @role = "write" @template_gate = COPY dst : array<float>
    @ssbo @binding = 3 @role = "read" @template_gate = IN16 inh : array<float16>
    @kargs pa : GkClampArgs

    def store_clamped(e : uint) : void {
        static_if (IN16) {
            let w = float(inh[pa.xoff + e]) * pa.scale
            dst[pa.hoff + e] = min(max(w, pa.lo), pa.hi)   // nolint:STYLE019,LINT019 - the same
        } else {
            let v = x[pa.xoff + e] * pa.scale
            static_if (OUT16) {
                static_if (STRIDED) {
                    let row = e / pa.rown
                    outh[pa.hoff + row * pa.hxs + (e - row * pa.rown)] = half_sat(clamp(v, pa.lo, pa.hi))
                } else {
                    outh[pa.hoff + e] = half_sat(clamp(v, pa.lo, pa.hi))
                }
            } else {
                static_if (COPY) {
                    dst[pa.hoff + e] = min(max(v, pa.lo), pa.hi)   // nolint:STYLE019,LINT019 - the same
                } else {
                    x[pa.xoff + e] = min(max(v, pa.lo), pa.hi)   // nolint:STYLE019,LINT019 - the same
                }
            }
        }
    }

    def clamp_rows_body {
        let e = gl_GlobalInvocationID.x * 4u
        if (e < pa.nelem) {
            store_clamped(e)
            if (e + 1u < pa.nelem) {   //! the tail past a count off the four lattice (a whole blob's halves) stops at the count
                store_clamped(e + 1u)
            }
            if (e + 2u < pa.nelem) {
                store_clamped(e + 2u)
            }
            if (e + 3u < pa.nelem) {
                store_clamped(e + 3u)
            }
        }
    }
}

struct GkRopeKvArgs {
    qd : uint          //! the q row's width; the k projection sits at `qd` of a ksrc row, the v projection at `qd + kvd` of a vsrc row
    kvd : uint         //! the k and v rows' width (the mirror row's)
    hs : uint
    npairs_q : uint    //! the q pairs of a row; the k pairs follow them
    npairs : uint      //! the pairs a row, q's and k's
    neox : uint        //! the pair select: 0 = NORM (2j, 2j+1), else NEOX (j, j+half)
    has_bias : uint
    rot : uint         //! the rotated width of a head; the pairs past it copy through
    qrow : uint        //! a row's stride in qsrc
    kvrow : uint       //! a row's stride in ksrc and vsrc
    boff : uint        //! the layer's [q | k | v] row base in bias (read where the stamp binds the planes whole)
    cstride : uint     //! a row's stride in tcos and tsin (0: every row reads the one table row)
    ccos : uint        //! the cos row's element base in tcos; the sin row sits a half head past it (read where the stamp binds the planes whole)
    rows : uint        //! the rows a dispatch covers (0 reads as one)
    mirbase : uint     //! the layer's base in the mirror planes, ahead of a row's own (the Vulkan token block's; Metal binds the row), or the
                       //! layer index where a row table carries the per-layer stride (Metal's window form)
    ring : uint        //! a sliding layer's ring rows: a row lands at `kv_ring_row` of its position; 0 = the flat slab
    layr : uint        //! the row-table form: the rings' rows ahead of the layer in a stream's slice, past `mirbase` layers of its stride
    qhs : uint         //! a head's stride in a q row (0 reads as `hs`): 2 x hs on a gated [q | gate] row
    voff : uint        //! the window form: the v rows' element base in vsrc, a row's v at `voff` plus its `kvrow`
    pos0 : uint        //! the window form: the first row's position, its mirror row
    row0 : uint        //! the window form: the first row in the q, k/v and table planes (a segment's rows inside its window)
}

//! the rope-and-store args a home builds: the one-row defaults (one row, every stride 0, the bias row, the cos row and the mirror
//! base bound at their own offsets), and the N-row form's strides and bases where a home passes them
def gk_rope_kv_args(qd, kvd, hs, npairs_q, npairs : int64; neox, has_bias : bool; rot : int64; boff : int64 = 0l; cbase : int64 = 0l;
                    rows : int64 = 1l; kvrow : int64 = 0l; qrow : int64 = 0l; cosrow : int64 = 0l; mirbase : int64 = 0l;
                    ring : int64 = 0l) : GkRopeKvArgs
    => GkRopeKvArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(hs), npairs_q = uint(npairs_q), npairs = uint(npairs),
        neox = neox ? 1u : 0u, has_bias = has_bias ? 1u : 0u, rot = uint(rot),
        qrow = uint(qrow), kvrow = uint(kvrow), boff = uint(boff), cstride = uint(cosrow), ccos = uint(cbase),
        rows = uint(rows), mirbase = uint(mirbase), ring = uint(ring))

//! The fused rope and K/V store, an invocation a rotation pair of a row: a q pair ropes in place, a k pair ropes into the mirror
//! K row and copies its v pair into the V row, the bias rows added first, the f16 stamps clamped into the half range, the pairs
//! past `rot` copied through; a stamp's kernel hands `rope_kv_pair` the row's mirror bases, resolved its home's way
[ |> template_struct_instance]
class template GkRopeKvStore {
    @ssbo @binding = 0 @role = "readwrite" qsrc : array<float>       //! the q rows, roped in place
    @ssbo @binding = 1 @role = "read" ksrc : array<float>            //! the rows the k projection sits in
    @ssbo @binding = 2 @role = "read" @off = "vsoff" vsrc : array<float>   //! ... and the v projection
    @ssbo @binding = 3 @role = "write" @off = "koff" kd : array<KT>  //! the mirror K plane
    @ssbo @binding = 4 @role = "write" @off = "voff" vd : array<KT>  //! the mirror V plane
    @ssbo @binding = 5 @role = "weight" bias : array<float>          //! the [q | k | v] projection biases (dummy-bound without `has_bias`)
    @ssbo @binding = 6 @role = "read" @off = "toff" tcos : array<float>   //! the rope table's cos rows (the Vulkan command refills its plane a step)
    @ssbo @binding = 7 @role = "read" @off = "toff" tsin : array<float>   //! ... and sin rows (one plane on Vulkan, a half head past the cos row)
    @kargs pa : GkRopeKvArgs
    @template_constant CLAMP16 : bool = true
    @template_constant BOUND_VIEWS : bool = false   //!< the stamp binds the v projection, the bias row and the table rows at their offsets, so their element bases are zero
    @template_constant SPLIT_TABLES : bool = false  //!< the sin rows are their own plane (bound at `tsin`), not a half head past the cos rows
    @template_constant WIN_ROWS : bool = false      //!< the window's planes: a k row at its row's start and the v rows `voff` on, the sin row a rotated half past the cos row

    //! one mirror K element, clamped into the half range on the f16 stamp
    def st_k(i : uint; v : float) {
        static_if (CLAMP16) {
            kd[i] = half_sat(v)
        } else {
            kd[i] = v
        }
    }

    //! ... and one V element
    def st_v(i : uint; v : float) {
        static_if (CLAMP16) {
            vd[i] = half_sat(v)
        } else {
            vd[i] = v
        }
    }

    //! an element base inside a plane bound whole, or zero where the stamp binds the view at its offset
    def base_in_plane(e : uint) : uint {
        static_if (BOUND_VIEWS) {
            return 0u
        } else {
            return e
        }
    }

    //! the sin row's element base: a half head past the cos row in the one plane (the window's a rotated half past it), or zero
    //! in a plane of its own
    def sin_base(half : uint) : uint {
        static_if (BOUND_VIEWS || SPLIT_TABLES) {
            return 0u
        } else {
            static_if (WIN_ROWS) {
                return pa.ccos + pa.rot / 2u
            } else {
                return pa.ccos + half
            }
        }
    }

    //! the k projection's element base in row `row` of ksrc: past the q projection, or the row's start in the window's planes
    def k_row_base(row : uint) : uint {
        static_if (WIN_ROWS) {
            return row * pa.kvrow
        } else {
            return row * pa.kvrow + pa.qd
        }
    }

    //! ... and the v projection's in vsrc
    def v_row_base(row : uint) : uint {
        static_if (WIN_ROWS) {
            return pa.voff + row * pa.kvrow
        } else {
            return row * pa.kvrow + base_in_plane(pa.qd + pa.kvd)
        }
    }

    //! the one-row form a kernel over `npairs` invocations takes: pair `gid` of row 0, the mirror rows bound at their own offsets
    def rope_kv_one(gid : uint) {
        if (gid < pa.npairs) {
            rope_kv_pair(0u, gid, 0u, 0u)
        }
    }

    //! the row-table form a kernel over (`npairs` x rows) invocations takes: pair `gid` of row `row`, whose table entry `rrow` holds
    //! its mirror K and V bases, the per-layer stride `pa.mirbase` layers of which sit ahead, and its depth (the row lands at depth - 1)
    def rope_kv_tabled(gid, row : uint; rrow : uint4) {
        if (gid < pa.npairs) {
            let ahead = pa.mirbase * rrow.z + pa.layr + kv_ring_row(rrow.w - 1u, pa.ring) * pa.kvd
            rope_kv_pair(row, gid, rrow.x + ahead, rrow.y + ahead)
        }
    }

    //! the window form a kernel over (`npairs` x `rows`) invocations takes: pair `gid` of row `p`, the window's row `row0 + p`
    //! at position `pos0 + p` of the layer's mirror (`mirbase`)
    def rope_kv_window(gid, p : uint) {
        let mir = pa.mirbase + kv_ring_row(pa.pos0 + p, pa.ring) * pa.kvd
        rope_kv_pair(pa.row0 + p, gid, mir, mir)
    }

    //! pair `lp` of row `row`: a q pair in place, a k pair into the mirror row at element `mirk` of kd and its v pair at `mirv` of vd;
    //! a q pair that neither rotates nor takes a bias stays as it is
    def rope_kv_pair(row, lp, mirk, mirv : uint) {
        let isk = lp >= pa.npairs_q
        let lgid = isk ? lp - pa.npairs_q : lp
        let half = max(1u, pa.hs / 2u)
        let halfr = pa.rot / 2u
        let j = lgid % half
        let head = lgid / half
        let hbase = head * pa.hs
        let pair_rotates = j < halfr
        let i = pa.neox != 0u ? (pair_rotates ? hbase + j : hbase + pa.rot + (j - halfr)) : hbase + 2u * j
        let i2 = pa.neox != 0u ? (pair_rotates ? i + halfr : i + (half - halfr)) : i + 1u
        let cb = row * pa.cstride
        let fcr = pair_rotates ? tcos[base_in_plane(pa.ccos) + cb + j] : 1.0
        let fci = pair_rotates ? tsin[sin_base(half) + cb + j] : 0.0
        let boff = base_in_plane(pa.boff)
        if (isk) {
            let kb = k_row_base(row)
            let bk = boff + pa.qd
            let v0 = ksrc[kb + i] + (pa.has_bias != 0u ? bias[bk + i] : 0.0)
            let v1 = ksrc[kb + i2] + (pa.has_bias != 0u ? bias[bk + i2] : 0.0)
            st_k(mirk + i, v0 * fcr - v1 * fci)
            st_k(mirk + i2, v0 * fci + v1 * fcr)
            let vb = v_row_base(row)
            let bv = boff + pa.qd + pa.kvd
            st_v(mirv + i, vsrc[vb + i] + (pa.has_bias != 0u ? bias[bv + i] : 0.0))
            st_v(mirv + i2, vsrc[vb + i2] + (pa.has_bias != 0u ? bias[bv + i2] : 0.0))
        } elif (pair_rotates || pa.has_bias != 0u) {
            let qhs = pa.qhs == 0u ? pa.hs : pa.qhs
            let qb = row * pa.qrow + head * qhs
            let w = i - hbase
            let w2 = i2 - hbase
            let v0 = qsrc[qb + w] + (pa.has_bias != 0u ? bias[boff + i] : 0.0)
            let v1 = qsrc[qb + w2] + (pa.has_bias != 0u ? bias[boff + i2] : 0.0)
            qsrc[qb + w] = v0 * fcr - v1 * fci
            qsrc[qb + w2] = v0 * fci + v1 * fcr
        }
    }
}

struct GkQknRopeArgs {
    qd : uint
    kvd : uint
    hs : uint
    half : uint        //! rotation pairs a head: hs / 2, or rot / 2 on a partial-rope model (the rest of the head passes through)
    neox : uint
    nh : uint          //! the q heads; the head workgroups past them are the k heads
    layerbase : uint   //! the layer's K/V mirror base (Vulkan), or the per-layer stride a row table's layer index steps (Metal's rows form)
    qwoff : uint       //! the q norm-weight row's base in wn
    kwoff : uint
    eps : float
    qstride : uint     //! a q head's stride in qrows: 0 = hs; 2 hs on a gated-q model ([q | gate] a head, roped in place)
    boff : uint        //! the layer's row base in the bias buffer ([q | k | v] rows, one layer after another)
    hasb : uint
    cbase : uint       //! the layer's rope class's row base in the cos plane
    vfk : uint         //! V is the raw k row scaled by its own rms (a layer with no v plane: gemma-4's global layers)
    vnorm : uint       //! V is its own projection scaled by its rms, no weight (gemma-4's v-norm)
    rowwg : uint       //! head workgroups a row (q heads + k heads); 0 = the whole dispatch is row 0
    kvrow : uint       //! a row's stride in the projection plane
    qrow : uint        //! a row's stride in qrows
    cosrow : uint      //! a row's stride in the cos plane
    win : uint         //! the window form: row r sits at position `pos0 + r` in the mirror at `layerbase`, its rows `row0 + r` of the planes, its k
                       //! row at `kbase` and its v row at `vbase` past the row's start in `kvsrc` (`kvrow` apart); 0 = the token rows' form
    pos0 : uint
    row0 : uint
    kbase : uint
    vbase : uint
    nreal : uint       //! the live rows: past them a q head copies its row into its twin and a k head stores nothing; 0 = every row
    skipnorm : uint    //! the rope alone, no per-head norm
    hscale : float     //! the q twin's scale (`HX` stamps)
    ring : uint        //! a sliding layer's ring rows: a row lands at `kv_ring_row` of its position; 0 = the flat slab
    layr : uint        //! Metal's rows form: the rings' rows ahead of the layer in a stream's slice, past its `layerbase` stride
}

//! The fused per-head q/k RMSNorm, rope and K/V store, a workgroup of `LANES` a head (`ARCHITECTURE_GPU_SHARED_KERNELS.md`):
//! q roped in place, k into the mirror, its workgroup storing the V row (plain, `vnorm`, or `vfk` the k row under k's rms);
//! a stamp supplies the row's mirror bases and the sin row's read
[ |> template_struct_instance]
class template GkQknRopeKv : GkWgReduce {
    @ssbo @binding = 0 @role = "readwrite" qrows : array<float>          //! the q rows, normed and roped in place
    @ssbo @binding = 1 @role = "read" kvsrc : array<float>               //! the projection rows: [q | k | v]
    @ssbo @binding = 2 @role = "write" @off = "koff" kmir : array<KT>    //! the mirror K plane
    @ssbo @binding = 3 @role = "write" @off = "voff" vmir : array<KT>    //! the mirror V plane
    @ssbo @binding = 4 @role = "read" @off = "toff" cossin : array<float>   //! the rope table's cos rows (and on Vulkan the sin rows a half past them)
    @ssbo @binding = 5 @role = "weight" wn : array<float>                //! the q and k norm-weight rows
    @ssbo @binding = 7 @role = "weight" bias : array<float>              //! the [q | k | v] projection biases (`hasb`), else a placeholder
    @ssbo @binding = 9 @role = "write" @template_gate = HX qh : array<float16>   //! the q rows' half twin, under `hscale`
    @ssbo @binding = 10 @role = "read" vsrc : array<float>   //! the V projection rows: the [q | k | v] rows again, or the window's own V panel
    @kargs pa : GkQknRopeArgs
    @template_constant CLAMP16 : bool = true
    @template_constant LANES : uint = 256u
    @template_constant EPT : int = 1   //!< the rotation pairs a thread holds: LANES x EPT covers the widest head's, 256
    @template_constant V_WG : bool = false   //!< the V rows take workgroups of their own past the k heads; else a k head's stores its V row
    @template_constant V_IN_PLACE : bool = false   //!< the V store's target is the V source itself: a k head stores its V row only under an arm
    @template_constant HX : bool = false

    def abstract mir_base(rowi : uint) : uint2           //! row rowi's mirror K and V row bases, ahead of the head's own
    def abstract rope_sin(cb, j : uint) : float          //! pair j's sin off the cos row at cb

    //! whether head workgroup `wid` is a V row's (`V_WG`: past the q and the `nkh` k heads)
    def v_head(wid, nkh : uint) : bool {
        static_if (V_WG) {
            return wid >= pa.nh + nkh
        } else {
            return false
        }
    }

    def st_q(i : uint; v : float) {
        qrows[i] = v
        static_if (HX) {
            qh[i] = half_sat(v * pa.hscale)
        }
    }

    def st_k(i : uint; v : float) {
        static_if (CLAMP16) {
            kmir[i] = half_sat(v)
        } else {
            kmir[i] = v
        }
    }

    def st_v(i : uint; v : float) {
        static_if (CLAMP16) {
            vmir[i] = half_sat(v)
        } else {
            vmir[i] = v
        }
    }

    //! rotation pair p's two elements of a head: NEOX (p, p + half) inside the rotated span, NORM (2p, 2p + 1), and past the span
    //! the identity pairs that cover [2 half, hs)
    def pair_ix(p : uint) : uint2 => (pa.neox != 0u ? (p < pa.half ? uint2(p, p + pa.half) : uint2(p + pa.half, p + pa.hs / 2u))
        : uint2(2u * p, 2u * p + 1u))

    //! head workgroup `wid` of row `rowi`, thread `tid` holding `EPT` of the head's rotation pairs in registers
    def qkn_head(rowi, wid, tid : uint) {   // nolint:STYLE037,STYLE038 - the norm, the rotation and both stores ride the pairs' registers
        let nkh = pa.kvd / max(1u, pa.hs)
        let is_v = v_head(wid, nkh)
        let is_k = wid >= pa.nh && !is_v
        let h = is_v ? wid - pa.nh - nkh : (is_k ? wid - pa.nh : wid)
        let qstride = pa.qstride == 0u ? pa.hs : pa.qstride
        let prow = pa.win != 0u ? pa.row0 + rowi : rowi
        let qb = prow * pa.qrow + h * qstride
        let kvb = prow * pa.kvrow
        let vb = pa.qd + pa.kvd + h * pa.hs   //! the V head's offset in the projection row and in the layer's bias block
        let vi = pa.win != 0u ? pa.vbase + kvb + h * pa.hs : kvb + vb
        let vplain = is_v && pa.vfk == 0u   //! a V workgroup reading its own projection
        let rdk = is_k || (is_v && !vplain)
        let sbase = rdk ? kvb + (pa.win != 0u ? pa.kbase : pa.qd) + h * pa.hs : (vplain ? vi : qb)
        let bbase = rdk ? pa.qd + h * pa.hs : (vplain ? vb : h * pa.hs)
        let cb = prow * pa.cosrow + pa.cbase
        let mb = mir_base(rowi)
        let mk = mb.x + h * pa.hs
        let mv = mb.y + h * pa.hs
        let npair = pa.hs / 2u
        var a, b : float[EPT]
        var ss = 0.0
        for [unroll_full] (c in range(EPT)) {
            let p = tid + uint(c) * LANES
            a[c] = 0.0
            b[c] = 0.0
            if (p < npair) {
                let ix = pair_ix(p)
                a[c] = (rdk ? kvsrc[sbase + ix.x] : (vplain ? vsrc[sbase + ix.x] : qrows[sbase + ix.x])) + (pa.hasb != 0u ? bias[pa.boff + bbase + ix.x] : 0.0)
                b[c] = (rdk ? kvsrc[sbase + ix.y] : (vplain ? vsrc[sbase + ix.y] : qrows[sbase + ix.y])) + (pa.hasb != 0u ? bias[pa.boff + bbase + ix.y] : 0.0)
                ss += a[c] * a[c] + b[c] * b[c]
            }
        }
        if (pa.nreal != 0u && rowi >= pa.nreal) {   //! a pad row
            if (!is_k && !is_v) {
                for [unroll_full] (c in range(EPT)) {
                    let p = tid + uint(c) * LANES
                    if (p < npair) {
                        let ix = pair_ix(p)
                        st_q(qb + ix.x, a[c])
                        st_q(qb + ix.y, b[c])
                    }
                }
            }
            return
        }
        var inv = 1.0
        if (pa.skipnorm == 0u && (!vplain || pa.vnorm != 0u)) {
            wg_rms_inv_into(ss, pa.hs, pa.eps, 0u, inv)
        }
        let woff = is_k ? pa.kwoff : pa.qwoff
        for [unroll_full] (c in range(EPT)) {
            let p = tid + uint(c) * LANES
            if (p < npair) {
                let ix = pair_ix(p)
                if (is_v) {
                    st_v(mv + ix.x, a[c] * inv)
                    st_v(mv + ix.y, b[c] * inv)
                } else {
                    let a0 = pa.skipnorm != 0u ? a[c] : wn[woff + ix.x] * (a[c] * inv)
                    let a1 = pa.skipnorm != 0u ? b[c] : wn[woff + ix.y] * (b[c] * inv)
                    var r0 = a0
                    var r1 = a1
                    if (p < pa.half) {
                        let fcr = cossin[cb + p]
                        let fci = rope_sin(cb, p)
                        r0 = a0 * fcr - a1 * fci
                        r1 = a0 * fci + a1 * fcr
                    }
                    if (is_k) {
                        st_k(mk + ix.x, r0)
                        st_k(mk + ix.y, r1)
                    } else {
                        st_q(qb + ix.x, r0)
                        st_q(qb + ix.y, r1)
                    }
                }
            }
        }
        static_if (!V_WG) {
            if (is_k && (!V_IN_PLACE || pa.vfk != 0u || pa.vnorm != 0u)) {
                var wa, wb : float[EPT]
                var ws = 0.0
                for [unroll_full] (c in range(EPT)) {
                    let p = tid + uint(c) * LANES
                    wa[c] = 0.0
                    wb[c] = 0.0
                    if (pa.vfk != 0u) {
                        wa[c] = a[c] * inv
                        wb[c] = b[c] * inv
                    } elif (p < npair) {
                        let ix = pair_ix(p)
                        wa[c] = vsrc[vi + ix.x] + (pa.hasb != 0u ? bias[pa.boff + vb + ix.x] : 0.0)
                        wb[c] = vsrc[vi + ix.y] + (pa.hasb != 0u ? bias[pa.boff + vb + ix.y] : 0.0)
                        ws += wa[c] * wa[c] + wb[c] * wb[c]
                    }
                }
                if (pa.vfk == 0u && pa.vnorm != 0u) {
                    var vinv = 0.0
                    wg_rms_inv_into(ws, pa.hs, pa.eps, 1u, vinv)
                    for [unroll_full] (c in range(EPT)) {
                        wa[c] *= vinv
                        wb[c] *= vinv
                    }
                }
                for [unroll_full] (c in range(EPT)) {
                    let p = tid + uint(c) * LANES
                    if (p < npair) {
                        let ix = pair_ix(p)
                        st_v(mv + ix.x, wa[c])
                        st_v(mv + ix.y, wb[c])
                    }
                }
            }
        }
    }
}

struct GkRouterArgs {
    ne : uint            //! the expert rows
    dim : uint           //! the row width
    woff : uint          //! the layer's row base in the router plane (elements)
    obase : uint         //! the logits' base
    norm_on : uint       //! x read as its weightless rms under the norm row at `nwoff` (the gemma-4 router's input; `NORM` stamps)
    nwoff : uint
    eps : float
    ncols : uint         //! the x rows the dispatch serves past `col0` (0 reads as one): column c's logits at `obase + c ne`, or under a
                         //! split at `obase + c ne_split` and past `ne_split` at `obase_split + c (ne - ne_split)`
    ne_split : uint      //! the row the second output base takes over at (the deltanet beta and alpha rows in one dispatch); 0 = one base
    obase_split : uint
    col0 : uint          //! the dispatch's first column
    xs : uint            //! a column's stride in x, elements (0 = dim)
    hasb : uint          //! the bias row at `boff` added (`BIAS` stamps: gpt-oss)
    boff : uint
    yscale : float       //! every logit's scale, 0 reading as 1 (`YSCALE` stamps: the per-layer-embedding projection's 1/sqrt(dim))
}

//! the router GEMV's halfword rows (bf16, f16) step word pairs where the row width `dim` and the base `woff` sit on whole words;
//! elsewhere a row starts mid-word and a home's halfword stamp walks it (Metal's `MetalPleProjBf16HwT`; the discrete homes' f16
//! `RouterGemvF16Hw`)
def gk_half_pairs(dim, woff : int64) : bool => dim % 2l == 0l && woff % 2l == 0l

//! the discrete homes' pre-step projection rows of model dim `dim` take the halfword stamp: every row starts at a multiple of
//! `dim`, so an odd dim puts every other row mid-word
def ple_proj_hw(dim : int64) : bool => !gk_half_pairs(dim, 0l)

//! The router GEMV: expert row e's logit for every column, the row's weights read once for all of them; `ROW_WG` gives a row a workgroup
//! of `LANES`, else a subgroup; a lane steps `VW` elements a load: 1 (f32 rows, or halfwords: bf16 under `BF16`, f16 under `F16`), 2 (16-bit pairs: f16, or
//! bf16 under `BF16`), 4 (f32 rows and x as float4); `YSCALE` scales every logit by `pa.yscale`
[ |> template_struct_instance]
class template GkRouterGemv {
    @ssbo @binding = 0 @role = "weight" w : array<KT>                                 //! the rows, row-major [ne x dim] a layer, VW elements a word
    @ssbo @binding = 1 @role = "read" x : array<XT>                                   //! the columns' rows, VW elements a word
    @ssbo @binding = 2 @role = "write" logits : array<float>
    @ssbo @binding = 3 @role = "weight" @template_gate = NORM wn : array<float>       //! the norms plane: the row at `nwoff` scales x under `norm_on`
    @ssbo @binding = 4 @role = "weight" @template_gate = BIAS rb : array<float>       //! the bias rows
    @kargs pa : GkRouterArgs
    @workgroup @template_gate = ROW_WG part : float[256]   //! a subgroup's NC column partials at `sg * 8`: the dot's in 0..127, the norm's in 128..255
    @template_constant ROW_WG : bool = true
    @template_constant VW : uint = 1u
    @template_constant NC : int = 8
    @template_constant COL_CLAMP : bool = false   //!< the columns past the last read it again and store nothing, no branch in the dot; else they skip
    @template_constant NORM : bool = false
    @template_constant BIAS : bool = false
    @template_constant BF16 : bool = false   //!< VW 2: the pair is two bf16 halves, VW 1 one halfword, each widened by its bit shift (exact)
    @template_constant F16 : bool = false    //!< VW 1: the halfword is an f16
    @template_constant YSCALE : bool = false
    @template_constant XHALF : bool = false   //!< VW 1 and 2: x rounds to a half ahead of the product, as a window's f16 feed is
    @template_constant XHALF_RMS : bool = false   //!< VW 2 under NORM: the half is of x under the norm row and the column's rms both, the sum unscaled

    //! x's element i of the column at element xb (VW 1 and 2), under the norm row when `norm_on`
    [tag_function(spirv_inline)]
    def xn(xb, i : uint) : float {
        static_if (VW == 4u) {
            return 0.0
        } else {
            static_if (NORM) {
                static_if (XHALF) {
                    return float(half_sat(pa.norm_on != 0u ? x[xb + i] * wn[pa.nwoff + i] : x[xb + i]))
                } else {
                    return pa.norm_on != 0u ? x[xb + i] * wn[pa.nwoff + i] : x[xb + i]
                }
            } else {
                static_if (XHALF) {
                    return float(half_sat(x[xb + i]))
                } else {
                    return x[xb + i]
                }
            }
        }
    }

    //! word i of the row dotted with the column at xb into a scalar - an accumulator pointer down the call stalls the Vulkan driver
    [tag_function(spirv_inline)]
    def word_dot_into(wv : KT; xb, i : uint; var d : float&) {
        static_if (VW == 4u) {
            static_if (NORM) {
                let xv = x[xb / 4u + i]
                if (pa.norm_on != 0u) {
                    let e = pa.nwoff + 4u * i
                    d = dot4_seq(wv, xv * float4(wn[e], wn[e + 1u], wn[e + 2u], wn[e + 3u]))
                } else {
                    d = dot4_seq(wv, xv)
                }
            } else {
                d = dot4_seq(wv, x[xb / 4u + i])
            }
        } else {
            static_if (VW == 2u) {
                static_if (BF16) {
                    d = gk_bf16_lo(wv) * xn(xb, 2u * i) + gk_bf16_hi(wv) * xn(xb, 2u * i + 1u)
                } else {
                    d = unpackHalf2x16(wv).x * xn(xb, 2u * i) + unpackHalf2x16(wv).y * xn(xb, 2u * i + 1u)
                }
            } else {
                static_if (BF16) {
                    d = gk_bf16_lo(uint(wv)) * xn(xb, i)
                } static_elif (F16) {
                    d = unpackHalf2x16(uint(wv)).x * xn(xb, i)
                } else {
                    d = float(wv) * xn(xb, i)   // nolint:PERF020,LINT019 - KT converts; the f32 stamp's cast is free, the rule fires where it lands
                }
            }
        }
    }

    //! under `XHALF_RMS`, pair i of the row dotted with the column at xb: each x under the norm row and the column's rms `sc`
    //! where `norm_on`, in the norm kernels' order, then rounded to a half
    [tag_function(spirv_inline)]
    def pair_dot_rms_into(wv : KT; xb, i : uint; sc : float; var d : float&) {
        static_if (XHALF_RMS) {
            let e = 2u * i
            let x0 = pa.norm_on != 0u ? wn[pa.nwoff + e] * (x[xb + e] * sc) : x[xb + e]
            let x1 = pa.norm_on != 0u ? wn[pa.nwoff + e + 1u] * (x[xb + e + 1u] * sc) : x[xb + e + 1u]
            d = unpackHalf2x16(wv).x * float(half_sat(x0)) + unpackHalf2x16(wv).y * float(half_sat(x1))
        }
    }

    [tag_function(spirv_inline)]
    def bias_at(e : uint) : float {
        static_if (BIAS) {
            return pa.hasb != 0u ? rb[pa.boff + e] : 0.0
        } else {
            return 0.0
        }
    }

    //! row e's logit of column cc
    [tag_function(spirv_inline)]
    def store_logit(e, cc : uint; v : float) {
        var o = pa.obase + cc * (pa.ne_split != 0u ? pa.ne_split : pa.ne) + e
        if (pa.ne_split != 0u && e >= pa.ne_split) {
            o = pa.obase_split + cc * (pa.ne - pa.ne_split) + (e - pa.ne_split)
        }
        static_if (YSCALE) {
            logits[o] = v * (pa.yscale != 0.0 ? pa.yscale : 1.0) + bias_at(e)
        } else {
            logits[o] = v + bias_at(e)
        }
    }

    //! a column's lane partial `v` summed over the subgroup in place, and under `ROW_WG` published at slot `slot` x 128 of the slab
    [tag_function(spirv_inline)]
    def col_part_into(var v : float&; c, slot : uint) {
        v = gk_subgroup_add(v)
        static_if (ROW_WG) {
            if (gl_SubgroupInvocationID == 0u) {
                part[slot * 128u + gl_SubgroupID * 8u + c] = v
            }
        }
    }

    //! under `ROW_WG`, column c's workgroup sum off the slab, after the barrier that follows the partials
    [tag_function(spirv_inline)]
    def col_total_into(c, slot : uint; var tot : float&) {
        static_if (ROW_WG) {
            var a = 0.0
            var sgi = 0u
            while (sgi < gl_NumSubgroups) {
                a += part[slot * 128u + sgi * 8u + c]
                sgi++
            }
            tot = a
        }
    }

    //! the sum of squares of the column at element xb over the row's lanes' elements, onto `s`
    [tag_function(spirv_inline)]
    def col_sq_into(xb, lane, nl : uint; var s : float&) {
        static_if (NORM) {
            var a = 0.0
            var j = lane
            static_if (VW == 4u) {
                while (j < pa.dim / 4u) {
                    let v = x[xb / 4u + j]
                    a += dot4_seq(v, v)
                    j += nl
                }
            } else {
                while (j < pa.dim) {
                    a += x[xb + j] * x[xb + j]
                    j += nl
                }
            }
            s = a
        }
    }

    //! row e's logits over the dispatch's columns, the row's lane `lane` of `nl`; under `COL_CLAMP` every one of NC columns unrolled, else
    //! a loop over the live ones
    [tag_function(spirv_inline)]
    def router_row(e, lane, nl : uint) {   // nolint:STYLE038 - the norm, the dot, the partials and the stores share the column registers
        let cb = gl_WorkGroupID.y * uint(NC)
        let nct = max(pa.ncols, 1u)
        let ncv = min(uint(NC), nct - cb)
        let xs = pa.xs == 0u ? pa.dim : pa.xs
        let xc0 = (pa.col0 + cb) * xs
        let nw = pa.dim / VW
        let wb = (pa.woff + e * pa.dim) / VW
        var inv, acc : float[NC]
        for [unroll_full] (c in range(NC)) {
            inv[c] = 1.0
            acc[c] = 0.0
        }
        static_if (NORM) {
            if (pa.norm_on != 0u) {
                var c = 0u
                while (c < ncv) {
                    var v = 0.0
                    col_sq_into(xc0 + c * xs, lane, nl, v)
                    inv[c] = v
                    c++
                }
                c = 0u
                while (c < ncv) {
                    var v = inv[c]
                    col_part_into(v, c, 1u)
                    inv[c] = v
                    c++
                }
                static_if (ROW_WG) {
                    barrier()
                    c = 0u
                    while (c < ncv) {
                        var v = 0.0
                        col_total_into(c, 1u, v)
                        inv[c] = v
                        c++
                    }
                }
                c = 0u
                while (c < ncv) {
                    static_if (XHALF_RMS) {
                        inv[c] = rms_inv(inv[c] / float(pa.dim) + pa.eps, true)   //! the norm kernels' rsqrt, whose half twin the window reads
                    } else {
                        inv[c] = rms_inv(inv[c] / float(pa.dim) + pa.eps, false)
                    }
                    c++
                }
            }
        }
        var i = lane
        while (i < nw) {
            let wv = w[wb + i]
            static_if (COL_CLAMP) {
                for [unroll_full] (c in range(NC)) {
                    var d = 0.0
                    static_if (XHALF_RMS) {
                        pair_dot_rms_into(wv, (pa.col0 + min(cb + uint(c), nct - 1u)) * xs, i, inv[c], d)
                    } else {
                        word_dot_into(wv, (pa.col0 + min(cb + uint(c), nct - 1u)) * xs, i, d)
                    }
                    acc[c] += d
                }
            } else {
                var c = 0u
                while (c < ncv) {
                    var d = 0.0
                    static_if (XHALF_RMS) {
                        pair_dot_rms_into(wv, xc0 + c * xs, i, inv[c], d)
                    } else {
                        word_dot_into(wv, xc0 + c * xs, i, d)
                    }
                    acc[c] += d
                    c++
                }
            }
            i += nl
        }
        var c = 0u
        while (c < ncv) {
            var v = acc[c]
            col_part_into(v, c, 0u)
            acc[c] = v
            c++
        }
        static_if (ROW_WG) {
            barrier()
        }
        if (lane == 0u) {
            c = 0u
            while (c < ncv) {
                var v = acc[c]
                col_total_into(c, 0u, v)
                acc[c] = v
                static_if (XHALF_RMS) {
                    store_logit(e, pa.col0 + cb + c, acc[c])
                } else {
                    store_logit(e, pa.col0 + cb + c, acc[c] * inv[c])
                }
                c++
            }
        }
    }
}

struct GkGegluArgs {
    nelem : uint
    glo : float     //! the gate GEMM's output bounds
    ghi : float
    ulo : float     //! the up GEMM's
    uhi : float
    dlo : float     //! the down GEMM's input bounds
    dhi : float
}

//! GEGLU-quick with the gemma4v bounds: g = clamp(gelu_quick(clamp(g)) * clamp(u)) in place over the gate rows, the activation in
//! the CPU table's f16-rounded form (`gelu_quick_lut_f32`); four elements an invocation
[ |> template_struct_instance]
class template GkGeglu {
    @ssbo @binding = 0 @role = "readwrite" g : array<float>
    @ssbo @binding = 1 @role = "read" u : array<float>
    @kargs pa : GkGegluArgs

    def geglu_at(e : uint) : void {
        let gv = clamp(g[e], pa.glo, pa.ghi)
        let uv = min(max(u[e], pa.ulo), pa.uhi)   // nolint:STYLE019,LINT019 - the same
        g[e] = min(max(gelu_quick_lut_f32(gv) * uv, pa.dlo), pa.dhi)   // nolint:STYLE019,LINT019 - the same
    }

    def geglu_body {
        let e = gl_GlobalInvocationID.x * 4u
        if (e < pa.nelem) {
            geglu_at(e)
            if (e + 1u < pa.nelem) {
                geglu_at(e + 1u)
            }
            if (e + 2u < pa.nelem) {
                geglu_at(e + 2u)
            }
            if (e + 3u < pa.nelem) {
                geglu_at(e + 3u)
            }
        }
    }
}

struct GkPleActArgs {
    nelem : uint     //! the gate elements: rows x ple
    sbase : uint     //! the side rows' first element: layer l's slice of row 0
    sstride : uint   //! a side row's stride: layers x ple
    slen : uint      //! a slice's width: ple
}

//! The E-series per-layer-embedding act, an invocation an element: gelu(gate) x the side row's element (`gk_strided_at`: the side
//! rows position-major, a row's slice `sstride` past the one before); in place over the gate rows, or under `OUT` into `outp`
[ |> template_struct_instance]
class template GkPleAct {
    @ssbo @binding = 0 @role = "readwrite" @template_gate = "!OUT" g : array<float>
    @ssbo @binding = 0 @role = "read" @template_gate = OUT gin : array<float>
    @ssbo @binding = 1 @role = "read" side : array<float>
    @ssbo @binding = 2 @role = "write" @template_gate = OUT outp : array<float>
    @kargs pa : GkPleActArgs
    @template_constant OUT : bool = false   //!< the act out of place into `outp` (the f32 projection's x), else over the gate rows

    def act_elem(e : uint) {
        if (e < pa.nelem) {
            let u = side[gk_strided_at(e, pa.sbase, pa.sstride, pa.slen)]
            static_if (OUT) {
                outp[e] = gk_act_mul(gin[e], u, 1u)   //! 1u: the tanh gelu (`ACT_GELU`)
            } else {
                g[e] = gk_act_mul(g[e], u, 1u)
            }
        }
    }
}

struct GkPleFinArgs {
    ple : uint      //! a slice's width
    eps : float
    inv_sd : float  //! the projection's 1 / sqrt(dim), read by the `XSCALE` stamps
}

//! The E-series pre-step's finish, a workgroup a (row, layer) slice in place on the position-major side rows (the CPU
//! `ple_pre_finish` after its gather): side = (side + pnorm . rms(proj)) / sqrt(2); under `XSCALE` the projection rows take their
//! 1 / sqrt(dim) here, else they arrive scaled
[ |> template_struct_instance]
class template GkPleFinish : GkWgReduce {
    @ssbo @binding = 0 @role = "read" proj : array<float>     //! [rows x layers*ple] the projected rows
    @ssbo @binding = 1 @role = "weight" pnorm : array<float>  //! [ple] the projection's norm row
    @ssbo @binding = 2 @role = "readwrite" y : array<float>   //! [rows x layers*ple] the gathered side rows, in place
    @kargs pa : GkPleFinArgs
    @template_constant XSCALE : bool = false

    def proj_at(i : uint) : float {
        static_if (XSCALE) {
            return proj[i] * pa.inv_sd
        } else {
            return proj[i]
        }
    }

    def finish_slice(sl : uint) {
        let base = sl * pa.ple
        let tid = gl_LocalInvocationID.x
        var ss = 0.0
        var k = tid
        while (k < pa.ple) {
            let v = proj_at(base + k)
            ss += v * v
            k += 256u
        }
        var inv = 0.0
        wg_rms_inv_into(ss, pa.ple, pa.eps, 0u, inv)
        k = tid
        while (k < pa.ple) {
            y[base + k] = mad(pnorm[k], proj_at(base + k) * inv, y[base + k]) * 0.70710677   //! 1 / sqrt(2), the f32 the host's division rounds to
            k += 256u
        }
    }
}

let WDEC_KV_F16 = 0u   //! `GkWdecKvArgs.mode`: the resident f16 store, [heads][tstride][hs] at `dst_off`
let WDEC_KV_KX = 1u    //! ... the CPU chain's pre-scaled f32 keys, [heads][hs][tstride]
let WDEC_KV_VX = 2u    //! ... the CPU chain's f32 values, [heads][tstride][hs]

struct GkWdecKvArgs {
    rows : uint
    sstride : uint   //! a source row's width (d, or 3 d off the fused [q | k | v] row)
    soff : uint      //! the source column the head 0 starts at
    nheads : uint
    tstride : uint   //! the destination's positions a head
    p0 : uint        //! the destination position of source row 0
    dst_off : uint   //! the destination's element base (the layer's plane)
    boff : uint      //! the bias row's base in wn; read under bias_on
    bias_on : uint
    mode : uint      //! a WDEC_KV_* code
    hs : uint        //! the head width
    kscale : float   //! the keys' pre-scale, hs^-0.25 computed on the host (the family's `wdec_kscale`), so both homes round it alike
}

//! the whisper decoder's K/V stores: a source row's head slices into the resident f16 plane (OUT16; the mode's literal 0) or the CPU
//! chain's f32 layouts - the keys transposed and pre-scaled hs^-0.25 (mode 1), the values (mode 2) - the bias row folded in under
//! `bias_on`; one element an invocation
[ |> template_struct_instance]
class template GkWdecKv {
    @template_constant OUT16 : bool = false
    @ssbo @binding = 0 @role = "read" src : array<float>
    @ssbo @binding = 1 @role = "write" @template_gate = OUT16 dsth : array<float16>
    @ssbo @binding = 2 @role = "write" @template_gate = "!OUT16" dstf : array<float>
    @ssbo @binding = 3 @role = "weight" wn : array<float>
    @kargs pa : GkWdecKvArgs

    def wdec_kv_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.rows * pa.nheads * pa.hs) {
            let nh = max(1u, pa.nheads)
            let hs = max(1u, pa.hs)
            let j = gid % hs
            let hr = gid / hs
            let h = hr % nh
            let r = hr / nh
            var v = src[r * pa.sstride + pa.soff + h * hs + j]
            if (pa.bias_on != 0u) {
                v += wn[pa.boff + h * hs + j]
            }
            let t = pa.p0 + r
            static_if (OUT16) {
                dsth[pa.dst_off + (h * pa.tstride + t) * hs + j] = half_sat(v)
            } else {
                if (pa.mode == 1u) {
                    dstf[pa.dst_off + (h * hs + j) * pa.tstride + t] = v * pa.kscale
                } else {
                    dstf[pa.dst_off + (h * pa.tstride + t) * hs + j] = v
                }
            }
        }
    }
}

struct GkIm2col1dArgs {
    cin : uint          //! the input channels
    tin : uint          //! the input positions
    tout : uint         //! the output positions, the live column rows
    k : uint            //! the taps
    stride : uint
    pad_l : uint        //! the forward conv's left pad; the transposed conv's cropped left edge
    dilation : uint
    transposed : uint   //! 1 = the transposed conv's source positions
    kdim : uint         //! the column row's width: k * cin on the GEMM's 32 lattice, the columns past k * cin zero
    xoff : uint         //! x's element base
    coloff : uint       //! col's element base
    row_major : uint    //! 1 = x is row-major [tin][cin] (the tower's rows form), 0 = channel-major [cin][tin]
    r0 : uint           //! the chunk's first output row: row r of the panel is output position r0 + r
    mp : uint           //! the panel's rows: tout, or tout on the GEMM's row lattice where the tile reads the pad rows (zero)
}

//! the 1-D conv's im2col, the GEMM's feed: col [mp][kdim] at coloff, column j = tap * cin + ci (the slab's weight-row order),
//! zero where the tap falls off x, past k * cin and past tout; a forward tap reads x at (r0 + t) * stride + tap * dilation - pad_l,
//! a transposed one the position whose stride lands the tap on r0 + t; one element an invocation, four as f16 under HALF
[ |> template_struct_instance]
class template GkIm2col1d {
    @template_constant HALF : bool = false
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "write" @template_gate = "!HALF" col : array<float>
    @ssbo @binding = 2 @role = "write" @template_gate = HALF col16 : array<float16>
    @kargs pa : GkIm2col1dArgs

    //! the input position tap `tap` reads for output row r, or -1 where it falls off x
    def src_pos(r, tap : uint) : int => (pa.transposed != 0u
        ? conv_src_tr_row(r, tap, pa.r0, pa.pad_l, pa.dilation, max(pa.stride, 1u), pa.tin)
        : conv_src_fwd_row(r, tap, pa.r0, pa.pad_l, pa.dilation, pa.stride, pa.tin))

    def put16(e : uint; v : float) {
        static_if (HALF) {
            col16[pa.coloff + e] = half_sat(v)
        }
    }

    //! column j of output row r: the source element the tap reads, zero off x, past k * cin and past tout
    def elem_into(r, j : uint; var v : float&) {
        v = 0.0
        if (r < pa.tout && j < pa.k * pa.cin) {
            let cin = max(pa.cin, 1u)
            let tap = j / cin
            let st = src_pos(r, tap)
            if (st >= 0) {
                let ci = j % cin
                v = pa.row_major != 0u ? x[pa.xoff + uint(st) * pa.cin + ci] : x[pa.xoff + ci * pa.tin + uint(st)]
            }
        }
    }

    def im2col1d_body {
        let kdim = max(pa.kdim, 1u)
        let cin = max(pa.cin, 1u)
        static_if (HALF) {
            // four columns an invocation: on a cin four-lattice they share one tap and source position, one 16-byte read
            let e = gl_GlobalInvocationID.x * 4u
            if (e < pa.mp * kdim) {
                let r = e / kdim
                let j0 = e % kdim
                if (pa.cin % 4u == 0u) {
                    var v0 = 0.0
                    var v1 = 0.0
                    var v2 = 0.0
                    var v3 = 0.0
                    if (r < pa.tout && j0 < pa.k * pa.cin) {
                        let tap0 = j0 / cin
                        let st = src_pos(r, tap0)
                        if (st >= 0) {
                            let ci0 = j0 % cin
                            if (pa.row_major != 0u) {
                                let b = pa.xoff + uint(st) * pa.cin + ci0
                                v0 = x[b]
                                v1 = x[b + 1u]
                                v2 = x[b + 2u]
                                v3 = x[b + 3u]
                            } else {
                                let b = pa.xoff + ci0 * pa.tin + uint(st)
                                v0 = x[b]
                                v1 = x[b + pa.tin]
                                v2 = x[b + 2u * pa.tin]
                                v3 = x[b + 3u * pa.tin]
                            }
                        }
                    }
                    put16(e, v0)
                    put16(e + 1u, v1)
                    put16(e + 2u, v2)
                    put16(e + 3u, v3)
                } else {
                    for [unroll_full] (q in range(4)) {
                        var v = 0.0
                        elem_into(r, j0 + uint(q), v)
                        put16(e + uint(q), v)
                    }
                }
            }
        } else {
            let gid = gl_GlobalInvocationID.x
            if (gid < pa.mp * kdim) {
                var v = 0.0
                elem_into(gid / kdim, gid % kdim, v)
                col[pa.coloff + gid] = v
            }
        }
    }
}

struct GkRowGatherArgs {
    c : uint         //! the row width
    rows : uint      //! the output rows
    aoff : uint      //! the gathered rows' element base in a
    boff : uint      //! the [rows x c] add plane's element base in b, read under add_b
    coff : uint      //! the [c] add row's element base in cvec, read under add_c
    out_off : uint   //! the output rows' element base
    add_b : uint
    add_c : uint
    scale : float    //! the gathered row's scale (the greedy chain's embed scale; 1 elsewhere)
}

//! out[r][j] = scale * a[idx[r]][j] (+ b[r][j] under add_b) (+ cvec[j] under add_c), added in that order: a stem's window-sort
//! reorder and the nearest-x2 upsample with the adds off, the PL-BERT embedding sum (the CPU `styletts2_albert`) with the position
//! and type rows on, the greedy chain's one-row gather from the fp32 token table under the embed scale; one element an invocation
[ |> template_struct_instance]
class template GkRowGather {
    @ssbo @binding = 0 @role = "read" a : array<float>
    @ssbo @binding = 1 @role = "read" idx : array<uint>
    @ssbo @binding = 2 @role = "weight" b : array<float>
    @ssbo @binding = 3 @role = "weight" cvec : array<float>
    @ssbo @binding = 4 @role = "write" out : array<float>
    @kargs pa : GkRowGatherArgs

    def row_gather_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.rows * pa.c) {
            let c = max(pa.c, 1u)
            let r = gid / c
            let ci = gid % c
            var v = a[pa.aoff + idx[r] * pa.c + ci] * pa.scale
            if (pa.add_b != 0u) {
                v += b[pa.boff + gid]
            }
            if (pa.add_c != 0u) {
                v += cvec[pa.coff + ci]
            }
            out[pa.out_off + gid] = v
        }
    }
}

struct GkBiasGateArgs {
    d : uint        //! the row width
    nelem : uint
    goff : uint     //! the gate bias row's base in wn
    uoff : uint     //! the up bias row's base in wn
}

//! a gated hidden from two GEMM outputs with their bias rows: g = silu(g + bg) . (u + bu), in place over g (OUT32) or as saturated
//! halves (OUT16, the f16 tile's feed); four elements an invocation, each guarded against the count
[ |> template_struct_instance]
class template GkBiasGate {
    @template_constant OUT16 : bool = false
    @ssbo @binding = 0 @role = "readwrite" g : array<float>
    @ssbo @binding = 1 @role = "read" u : array<float>
    @ssbo @binding = 2 @role = "weight" wn : array<float>
    @ssbo @binding = 3 @role = "write" @template_gate = OUT16 outh : array<float16>
    @kargs pa : GkBiasGateArgs

    def gate_at(e : uint) {
        //! the gate's activation is `BIAS_ACT_SILU` spelled as its literal (a kernel body reads no host global; the MSL lens refuses one): every tower this stamps for gates its hidden so
        let c = e % max(1u, pa.d)
        let v = act_f32(g[e] + wn[pa.goff + c], 3u) * (u[e] + wn[pa.uoff + c])
        static_if (OUT16) {
            outh[e] = half_sat(v)
        } else {
            g[e] = v
        }
    }

    def bias_gate_body {
        let e = gl_GlobalInvocationID.x * 4u
        if (e < pa.nelem) {
            gate_at(e)
            if (e + 1u < pa.nelem) {
                gate_at(e + 1u)
            }
            if (e + 2u < pa.nelem) {
                gate_at(e + 2u)
            }
            if (e + 3u < pa.nelem) {
                gate_at(e + 3u)
            }
        }
    }
}

struct GkWinAttnArgs {
    nheads : uint
    hs : uint       //! the head width (read on a stamp whose HS is 0)
    scale : float
}

//! the block-diagonal window attention of the qwen2.5 ViT over compact [npos x nheads . hs] rows, plain f32 softmax, no mask: one
//! workgroup a (window, head), 256 threads = 64 query rows x 4 lanes - the lanes split the keys for the scores and the head's
//! dims for the output; window w's rows are wlo[w] .. wlo[w + 1], 64 at most, the score block staged in workgroup memory
[ |> template_struct_instance]
class template GkWinAttn {
    @template_constant HS : uint = 0u   //! the head width the stamp is pinned to; 0 reads it from the arguments
    @ssbo @binding = 0 @role = "read" q : array<float>
    @ssbo @binding = 1 @role = "read" k : array<float>
    @ssbo @binding = 2 @role = "read" v : array<float>
    @ssbo @binding = 3 @role = "write" att : array<float>
    @ssbo @binding = 4 @role = "read" wlo : array<uint>
    @workgroup sc : float[4096]
    @kargs pa : GkWinAttnArgs

    def win_attn_body {
        let wid = gl_WorkGroupID.x
        let hs = gk_fixed_or(HS, pa.hs)
        let nheads = max(1u, pa.nheads)
        let d = nheads * hs
        let w = wid / nheads
        let hh = wid - w * nheads
        let lo = wlo[w]
        let cnt = wlo[w + 1u] - lo
        let tid = gl_LocalInvocationID.x
        let r = tid >> 2u
        let lane = tid & 3u
        let live = r < cnt
        let qb = (lo + r) * d + hh * hs
        if (live) {
            var j = lane
            while (j < cnt) {
                let kb = (lo + j) * d + hh * hs
                var s = 0.0
                var i = 0u
                while (i < hs) {
                    s += q[qb + i] * k[kb + i]
                    i++
                }
                sc[r * 64u + j] = s * pa.scale
                j += 4u
            }
        }
        barrier()
        if (live) {
            var m = -3.4028235e38
            var j = 0u
            while (j < cnt) {
                m = max(m, sc[r * 64u + j])
                j++
            }
            j = lane
            while (j < cnt) {
                sc[r * 64u + j] = exp(sc[r * 64u + j] - m)
                j += 4u
            }
        }
        barrier()
        if (live) {
            var l = 0.0
            var j = 0u
            while (j < cnt) {
                l += sc[r * 64u + j]
                j++
            }
            let inv = 1.0 / l
            var dd = lane
            while (dd < hs) {
                var acc = 0.0
                j = 0u
                while (j < cnt) {
                    acc += sc[r * 64u + j] * v[(lo + j) * d + hh * hs + dd]
                    j++
                }
                att[qb + dd] = acc * inv
                dd += 4u
            }
        }
    }
}

struct GkPosAdd2DArgs {
    dim : uint
    ncols : uint         //! the patch grid's width in rows
    pos_entries : uint   //! the x rows of the table; the y rows follow them
    total : uint
    tboff : uint         //! the table's element base in tbl
}

//! the gemma4uv 2-axis position add: row p gains its x-table row (p % ncols) and its y-table row (pos_entries + p / ncols), one
//! element an invocation, the CPU loop's (row + ex) + ey order
[ |> template_struct_instance]
class template GkPosAdd2D {
    @ssbo @binding = 0 @role = "readwrite" x : array<float>
    @ssbo @binding = 1 @role = "weight" tbl : array<float>
    @kargs pa : GkPosAdd2DArgs

    def pos_add_2d_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.total) {
            let p = gid / pa.dim
            let i = gid % pa.dim
            let ex = tbl[pa.tboff + (p % pa.ncols) * pa.dim + i]
            let ey = tbl[pa.tboff + (pa.pos_entries + p / pa.ncols) * pa.dim + i]
            x[gid] = (x[gid] + ex) + ey
        }
    }
}

struct GkStemAsmArgs {
    dim : uint
    pw : uint      //! the patch grid's width
    total : uint
    boff : uint    //! the conv bias row's element base in b
    poff : uint    //! the position rows' element base in pos
}

//! the qwen3v stem assemble: residual row r of the merge-adjacent walk (2x2 partners adjacent, groups row-major) gathers its
//! natural-order conv row plus the conv bias plus that row's position, one element an invocation, the CPU stem's (crow + bp) + prow order
[ |> template_struct_instance]
class template GkStemAsm {
    @ssbo @binding = 0 @role = "read" xn : array<float>
    @ssbo @binding = 1 @role = "weight" b : array<float>
    @ssbo @binding = 2 @role = "read" pos : array<float>
    @ssbo @binding = 3 @role = "write" x : array<float>
    @kargs pa : GkStemAsmArgs

    def stem_asm_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.total) {
            let r = gid / pa.dim
            let i = gid % pa.dim
            let g = r / 4u
            let sub = r % 4u
            let gcols = max(1u, pa.pw / 2u)
            let src = ((g / gcols) * 2u + sub / 2u) * pa.pw + (g % gcols) * 2u + sub % 2u
            x[gid] = (xn[src * pa.dim + i] + b[pa.boff + i]) + pos[pa.poff + src * pa.dim + i]
        }
    }
}

struct GkPool2dArgs {
    width : uint   //! a row's width
    gw : uint      //! the source grid's width, in rows
    k : uint       //! the pool's side
    total : uint   //! output elements
}

//! a vision tail's mean pool: y [oh*ow x width] the mean of each k x k block of the row grid x [gh*gw x width], one element an invocation
[ |> template_struct_instance]
class template GkPool2d {
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "write" y : array<float>
    @kargs pa : GkPool2dArgs

    def pool_2d_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.total) {
            let o = gid / pa.width
            let c = gid % pa.width
            let ow = max(1u, pa.gw / max(1u, pa.k))
            let oy = o / ow
            let ox = o % ow
            var sum = 0.0
            var dy = 0u
            while (dy < pa.k) {
                var dx = 0u
                while (dx < pa.k) {
                    sum += x[((oy * pa.k + dy) * pa.gw + ox * pa.k + dx) * pa.width + c]
                    dx++
                }
                dy++
            }
            y[gid] = sum / float(pa.k * pa.k)
        }
    }
}

struct GkAffineRowsArgs {
    width : uint   //! a row's width
    total : uint
    scale : float
    boff : uint    //! the standardize bias row's element base in b, the scale row's in m
    moff : uint
    std : uint     //! 0: the rows take the scale alone (a tower with no standardize rows)
}

//! a vision tail's row standardize, in place: x = (x * scale - b[c]) * m[c] over rows of `width` (x * scale alone under `std` = 0),
//! one element an invocation
[ |> template_struct_instance]
class template GkAffineRows {
    @ssbo @binding = 0 @role = "readwrite" x : array<float>
    @ssbo @binding = 1 @role = "weight" b : array<float>
    @ssbo @binding = 2 @role = "weight" m : array<float>
    @kargs pa : GkAffineRowsArgs

    def affine_rows_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.total) {
            let c = gid % pa.width
            let v = x[gid] * pa.scale
            x[gid] = pa.std != 0u ? (v - b[pa.boff + c]) * m[pa.moff + c] : v
        }
    }
}

struct GkPostAddLnArgs {
    d : uint
    rows : uint
    woff : uint     //! the branch's post-norm weight row's base in wn, its output bias row at boff
    boff : uint
    eps : float
    ln_on : uint
    lnoff : uint    //! the layernorm's weight row's base in wn, its bias row at lnboff
    lnboff : uint
    ascale : float  //! the post-add's residual weight (canary's macaron halves add 0.5 of the branch)
    xboff : uint    //! the normed rows' element base in xb / xbh (a Metal site inside a larger buffer; 0 elsewhere)
}

//! the rms rows alone (the ADD-off RMS stamps): `rows` of width `d` against the weight row at `woff` in the norms plane
def gk_rms_args(d, rows : uint; eps : float; woff : uint) : GkPostAddLnArgs => gk_ln_args(d, rows, eps, woff, 0u)

//! the biased residual seam: x += y + the bias row at `boff`, then under `ln_on` the next pre-norm against the rows at `lnoff` / `lnboff`
def gk_add_ln_args(d, rows : uint; eps : float; boff : uint; ln_on : bool; lnoff, lnboff : uint) : GkPostAddLnArgs
    => GkPostAddLnArgs(d = d, rows = rows, woff = 0u, boff = boff, eps = eps, ln_on = ln_on ? 1u : 0u, lnoff = lnoff, lnboff = lnboff, ascale = 1.0, xboff = 0u)

//! the post-normed residual seam (the gemma towers): x += rms(y) . the post-norm row at `woff`, then under `ln_on` the next rms against the row at `lnoff`
def gk_add_post_rms_args(d, rows : uint; eps : float; woff : uint; ln_on : bool; lnoff : uint) : GkPostAddLnArgs
    => GkPostAddLnArgs(d = d, rows = rows, woff = woff, boff = 0u, eps = eps, ln_on = ln_on ? 1u : 0u, lnoff = lnoff, lnboff = 0u, ascale = 1.0, xboff = 0u)

//! the layernorm alone (the ADD-off stamps): `rows` of width `d`, the weight row at `lnoff` and the bias row at `lnboff` in the norms plane
def gk_ln_args(d, rows : uint; eps : float; lnoff, lnboff : uint; xboff : uint = 0u) : GkPostAddLnArgs
    => GkPostAddLnArgs(d = d, rows = rows, woff = 0u, boff = 0u, eps = eps, ln_on = 1u, lnoff = lnoff, lnboff = lnboff, ascale = 0.0, xboff = xboff)

//! the residual seam of a block, one workgroup a row: x[r] += ascale . branch (y + bias under BIAS, rmsnorm(y) . wpost under POST_NORM, y
//! as it is), then under `ln_on` the next pre-norm - layernorm or rms (RMS) of x[r] against the rows at lnoff / lnboff - into xb, xbh (OUT16) or
//! Q8_0 blocks (OUT_Q8); ADD off is the norm alone (always on); xb may alias x - a lane re-reads only its own elements after both reduces
[ |> template_struct_instance]
class template GkPostAddLn : GkQ8BlockStore {
    @template_constant ADD : bool = true   //! the seam's add before the norm
    @template_constant RMS : bool = false   //! the next pre-norm is the weighted rms (qwen25v, the gemma towers), not the layernorm
    @template_constant POST_NORM : bool = false  //! the branch rows carry their post-norm before the add
    @template_constant BIAS : bool = true   //! the branch rows carry their output bias before the add
    @template_constant OUT16 : bool = false   //! the normed rows as f16 (the cm2 tile's feed), else f32
    @template_constant OUT32 : bool = true
    @ssbo @binding = 0 @role = "readwrite" x : array<float>
    @ssbo @binding = 1 @role = "read" @template_gate = ADD y : array<float>
    @ssbo @binding = 2 @role = "write" @template_gate = OUT32 xb : array<float>
    @ssbo @binding = 3 @role = "weight" wn : array<float>
    @ssbo @binding = 4 @role = "write" @template_gate = OUT16 xbh : array<float16>
    @ssbo @binding = 6 @role = "write" @template_gate = OUT_Q8 outq : array<int8>
    @ssbo @binding = 7 @role = "write" @template_gate = OUT_Q8 outs : array<float>
    @kargs pa : GkPostAddLnArgs

    def store(i : uint; v : float) : void {
        static_if (OUT16) {
            xbh[pa.xboff + i] = half_sat(v)
        } else {
            static_if (OUT32) {
                xb[pa.xboff + i] = v
            }
        }
    }

    //! the branch's element `i` of the row at `base` as the add takes it
    def branch(base, i : uint; inv_post : float) : float {
        static_if (!ADD) {
            return 0.0
        } else {
            static_if (POST_NORM) {
                return (y[base + i] * inv_post) * wn[pa.woff + i]
            } else {
                static_if (BIAS) {
                    return y[base + i] + wn[pa.boff + i]
                } else {
                    return y[base + i]
                }
            }
        }
    }

    [tag_function(spirv_inline)]
    def inv_norm(ms : float) : float {
        static_if (RSQRT) {
            return rsqrt(ms)
        } else {
            return 1.0 / sqrt(ms)
        }
    }

    //! the branch's post-norm inverse over the row at `base` (slot 0), 1 on a stamp without the post-norm
    def post_inv_into(base : uint; var inv : float&) {
        static_if (POST_NORM) {
            var ss = 0.0
            var i = gl_LocalInvocationID.x
            while (i < pa.d) {
                let v = y[base + i]
                ss += v * v
                i += 256u
            }
            var sw = 0.0
            wg_sum_into(ss, 0u, sw)
            inv = inv_norm(sw / float(pa.d) + pa.eps)
        } else {
            inv = 1.0
        }
    }

    def post_add_ln_body {
        let base = gl_WorkGroupID.x * pa.d
        let tid = gl_LocalInvocationID.x
        var inv_post = 1.0
        post_inv_into(base, inv_post)
        var s1 = 0.0
        var i = tid
        static_if (ADD) {
            while (i < pa.d) {
                let xv = mad(pa.ascale, branch(base, i, inv_post), x[base + i])
                x[base + i] = xv
                static_if (RMS) {
                    s1 += xv * xv
                } else {
                    s1 += xv
                }
                i += 256u
            }
        } else {
            while (i < pa.d) {
                let xv = x[base + i]
                static_if (RMS) {
                    s1 += xv * xv
                } else {
                    s1 += xv
                }
                i += 256u
            }
        }
        let ln_on = ADD ? pa.ln_on != 0u : true
        if (ln_on) {
            static_if (RMS) {
                var sw = 0.0
                wg_sum_into(s1, POST_NORM ? 1u : 0u, sw)
                let inv = inv_norm(sw / float(pa.d) + pa.eps)
                i = tid
                while (i < pa.d) {
                    store(base + i, (x[base + i] * inv) * wn[pa.lnoff + i])
                    i += 256u
                }
            } else {
                var s1w = 0.0
                wg_sum_into(s1, 0u, s1w)
                let mean = s1w / float(pa.d)
                var s2 = 0.0
                i = tid
                while (i < pa.d) {
                    let dv = x[base + i] - mean
                    s2 = mad(dv, dv, s2)
                    i += 256u
                }
                var s2w = 0.0
                wg_sum_into(s2, 1u, s2w)
                let inv = inv_norm(s2w / float(pa.d) + pa.eps)
                static_if (OUT_Q8) {
                    static_if (ADD) {
                        memoryBarrierBuffer()   // every lane's in-place x writes visible before the block pass reads the row across lanes
                        barrier()
                    }
                    blk_pass(base, pa.d / KQ_B32_ELEMS_U, gl_WorkGroupID.x * (pa.d / KQ_B32_ELEMS_U), mean, inv)
                } else {
                    i = tid
                    while (i < pa.d) {
                        store(base + i, mad((x[base + i] - mean) * inv, wn[pa.lnoff + i], wn[pa.lnboff + i]))
                        i += 256u
                    }
                }
            }
        }
    }

    def override normed_at(e : uint; mean, inv : float) : float => mad((x[e] - mean) * inv, wn[pa.lnoff + e % max(1u, pa.d)], wn[pa.lnboff + e % max(1u, pa.d)])
}

struct GkHcInitArgs {
    dim : uint
    hc : uint
    rows : uint
}

//! the wide residual opens as hc copies of every embedded row, one element an invocation
[ |> template_struct_instance]
class template GkHcInit {
    @ssbo @binding = 0 @role = "read" x : array<float>     //! the embedded rows [rows x dim]
    @ssbo @binding = 1 @role = "write" res : array<float>  //! the wide rows [rows x hc x dim]
    @kargs pa : GkHcInitArgs

    def hc_init_body {
        let e = gl_GlobalInvocationID.x
        let hcd = pa.hc * pa.dim
        if (e < pa.rows * hcd) {
            let r = e / hcd
            let i = (e - r * hcd) % max(1u, pa.dim)
            res[e] = x[r * pa.dim + i]
        }
    }
}

struct GkCat2Args {
    d : uint
    rows : uint    //! the cat rows written, each [a row ; b row] at 2d
    rep : uint     //! the streams a position spans (0 reads as one): cat row r is position p's stream c
    smaj : uint    //! the cat rows stream-major (r = c * np + p), else position-major (r = p * rep + c)
    np : uint      //! the positions, under `smaj`
    a0 : uint      //! a's first row, its rows `as_` apart (0 = d): every stream of a position reads the position's a row
    as_ : uint
    b0 : uint      //! b's first row: position p's stream c reads b row `b0 + p * rep + c`
}

//! the MTP head's eh_proj input: every cat row the concatenation [a row ; b row], one element pair an invocation - the
//! prompt warm's and the draft prelude's cat on both homes
[ |> template_struct_instance]
class template GkCat2 {
    @ssbo @binding = 0 @role = "write" y : array<float>
    @ssbo @binding = 1 @role = "read" a : array<float>
    @ssbo @binding = 2 @role = "read" b : array<float>
    @kargs pa : GkCat2Args

    def cat2_body {
        let e = gl_GlobalInvocationID.x
        if (e < pa.rows * pa.d) {
            let r = e / pa.d
            let i = e - r * pa.d
            let rep = max(pa.rep, 1u)
            let p = pa.smaj != 0u ? r % max(pa.np, 1u) : r / rep
            let c = pa.smaj != 0u ? r / max(pa.np, 1u) : r % rep
            let ast = pa.as_ == 0u ? pa.d : pa.as_
            y[r * 2u * pa.d + i] = a[(pa.a0 + p) * ast + i]
            y[r * 2u * pa.d + pa.d + i] = b[(pa.b0 + p * rep + c) * pa.d + i]
        }
    }
}

struct GkHcNormArgs {
    dim : uint
    hc : uint     //! the residual streams: workgroup g norms stream g % hc of row row0 + g / hc
    woff : uint   //! the site's gamma rows in wn: stream c's at woff + c * dim
    row0 : uint   //! the first wide row read; the normed rows land from row 0 (the head mixer norms the window's last row alone)
    eps : float
}

//! the grouped rms of the wide residual rows: stream c of a row normalizes over dim and scales by gamma row c - one workgroup
//! a stream row, the CPU `rmsnorm`'s (x . inv) . w order; the inverse norm's spelling is the stamp's (`RSQRT`)
[ |> template_struct_instance]
class template GkHcNorm : GkWgReduce {
    @ssbo @binding = 0 @role = "read" res : array<float>    //! the wide rows, [rows x hc x dim]
    @ssbo @binding = 1 @role = "write" xn : array<float>    //! the normed streams, the same layout
    @ssbo @binding = 2 @role = "weight" wn : array<float>
    @kargs pa : GkHcNormArgs
    @template_constant TG : uint = 256u   //!< the workgroup's lanes, the row loops' stride

    def hc_norm_body {
        let g = gl_WorkGroupID.x
        let src = pa.row0 * pa.hc * pa.dim + g * pa.dim
        let base = g * pa.dim
        let wb = pa.woff + (g % max(1u, pa.hc)) * pa.dim
        let tid = gl_LocalInvocationID.x
        var ss = 0.0
        var i = tid
        while (i < pa.dim) {
            let v = res[src + i]
            ss += v * v
            i += TG
        }
        var inv = 0.0
        wg_rms_inv_into(ss, pa.dim, pa.eps, 0u, inv)
        i = tid
        while (i < pa.dim) {
            xn[base + i] = (res[src + i] * inv) * wn[wb + i]
            i += TG
        }
    }
}

//! a float pair as two half floats rounded to nearest (ties away from zero): `packHalf2x16` alone leaves rounding to the device's compiler, and AMD's truncates
def half2_rtn(v : float2) : uint => packHalf2x16(uint_bits_to_float((float_bits_to_uint(v) + uint2(0x1000u)) & uint2(0xFFFFE000u)))

let HCN_W = 5   //! the register form of the fused norm: the 16-byte words of a stream row a lane holds (`hc_norm_fuse_reg_body`)

struct GkHcFuseArgs {
    dim : uint
    hc : uint     //! the residual streams, four at most: workgroup g norms stream g % hc of row g / hc
    woff : uint   //! the site's gamma rows in wn: stream c's at woff + c * dim
    ioff : uint   //! the site's scatter rows in winj: logit j's at ioff + j * hc * dim
    xs : uint     //! the half-float rows' stride (elements): hc * dim, or more where the tile that reads them wants its rows apart
    eps : float
}

let MFOLD_W = 5   //! the half-float fold: the 16-byte words of a down row a lane holds (`MoeFold16T`, 64 lanes)

struct GkMoeFold16Args {
    n : uint   //! the row width: 8 x 64 x `MFOLD_W`
    k : uint   //! the slots a position
}

struct GkHcScatNormArgs {
    dim : uint
    hc : uint
    woff : uint      //! the norm's: `GkHcFuseArgs`' fields of the mixer site that reads the streams next
    ioff : uint
    xs : uint
    eps : float
    moe_on : uint    //! the scatter's: `GkHcCombArgs`' fields of the block whose output lands
    sh_on : uint
    gated : uint
    lstride : uint
}

struct GkHcMixArgs {
    dim : uint
    hc : uint
    rows : uint
}

struct GkHcMixFArgs {
    dim : uint
    hc : uint
    rows : uint
    xs : uint   //! the half-float rows' stride (elements)
}

//! the mixer's tail: the block input row xb = the mean over the streams of the normed stream gated by the sigmoid of its
//! up-projection row (the CPU `hc_mix_tail`'s x . sigmoid(g) and its 1 / hc scale), one element an invocation over the rows
[ |> template_struct_instance]
class template GkHcMix {
    @ssbo @binding = 0 @role = "read" xn : array<float>     //! the normed streams [rows x hc x dim]
    @ssbo @binding = 1 @role = "read" gate : array<float>   //! the up projection [rows x hc x dim]
    @ssbo @binding = 2 @role = "write" xb : array<float>    //! the block input rows [rows x dim]
    @kargs pa : GkHcMixArgs

    def hc_mix_body {
        let e = gl_GlobalInvocationID.x
        if (e < pa.rows * pa.dim) {
            let r = e / pa.dim
            let i = e - r * pa.dim
            let rb = r * pa.hc * pa.dim
            var acc = 0.0
            var c = 0u
            while (c < pa.hc) {
                let x = rb + c * pa.dim + i
                acc += xn[x] * sigmoid_f32(gate[x])
                c++
            }
            xb[e] = acc * (1.0 / float(pa.hc))
        }
    }
}

//! a hyper-connection trunk's layer output rows as the block drafter reads them: the plain mean over the streams of each wide
//! row, one element an invocation over the rows (`ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-hc-capture`)
[ |> template_struct_instance]
class template GkHcStreamMean {
    @ssbo @binding = 0 @role = "read" res : array<float>    //! the wide rows [rows x hc x dim]
    @ssbo @binding = 1 @role = "write" @off = "doff" dst : array<float>   //! the mean rows [rows x dim], a capture slot of its plane
    @kargs pa : GkHcMixArgs

    def hc_stream_mean_body {
        let e = gl_GlobalInvocationID.x
        if (e < pa.rows * pa.dim) {
            let r = e / pa.dim
            let i = e - r * pa.dim
            let rb = r * pa.hc * pa.dim
            var acc = 0.0
            var c = 0u
            while (c < pa.hc) {
                acc += res[rb + c * pa.dim + i]
                c++
            }
            dst[e] = acc * (1.0 / float(pa.hc))
        }
    }
}

struct GkHcCombArgs {
    dim : uint
    hc : uint
    moe_on : uint    //! the block output is the routed sum in `acc`, plus the shared expert's row under `sh_on` (the `MOE` stamp's)
    sh_on : uint     //! ... the shared row `outr` at its gate joins the routed sum (0 = a routed block with no shared expert)
    gated : uint     //! ... the gate: the sigmoid of the router logit at the row's last column, `lstride - 1` (0 = the shared row at unit weight)
    rows : uint      //! the rows scattered, from `row0` (a window's last-layer slice scatters the rows the classifier reads)
    row0 : uint
    lstride : uint   //! the logits row stride (elements)
}

//! the scatter of a block's output into the streams: res_c += out x 2 sigmoid(inject_c / hc), one element an invocation over
//! the rows; on the `MOE` stamp a MoE layer's output row is the routed experts' sum landed in `acc`, plus the shared expert's
//! row at its gate
[ |> template_struct_instance]
class template GkHcCombine {
    @ssbo @binding = 0 @role = "readwrite" res : array<float>                   //! the wide residual [rows x hc x dim], updated in place
    @ssbo @binding = 1 @role = "read" outr : array<float>                       //! the block output rows [rows x dim]
    @ssbo @binding = 2 @role = "read" inj : array<float>                        //! the site's hc scatter logits [rows x hc]
    @ssbo @binding = 3 @role = "read" @template_gate = MOE acc : array<float>   //! the routed sums [rows x dim], read under `moe_on`
    @ssbo @binding = 4 @role = "read" @template_gate = MOE logits : array<float>   //! the router logits rows, read under `gated`
    @kargs pa : GkHcCombArgs
    @template_constant MOE : bool = false

    def hc_combine_body {
        let g = gl_GlobalInvocationID.x
        let hcd = pa.hc * pa.dim
        if (g < pa.rows * hcd) {
            let r = pa.row0 + g / hcd
            let ee = g % hcd
            let c = ee / pa.dim
            let i = ee - c * pa.dim
            let w = 2.0 / (1.0 + exp(-inj[r * pa.hc + c] / float(pa.hc)))
            var v = outr[r * pa.dim + i]
            static_if (MOE) {
                if (pa.moe_on != 0u) {
                    let gt = pa.gated != 0u ? sigmoid_f32(logits[r * pa.lstride + pa.lstride - 1u]) : 1.0
                    v = acc[r * pa.dim + i] + (pa.sh_on != 0u ? v * gt : 0.0)
                }
            }
            res[r * hcd + ee] += v * w
        }
    }
}

struct GkPleGateArgs {
    dim : uint
    hc : uint
    nrows : uint    //! the conv ring's rows: (taps - 1) x dilation + 1
    rows : uint     //! the Vulkan stamp's row form: 0 = the recorded token's row into its ring slot, else a window's rows into the panel
    pos0 : uint     //! the position of row 0
    eps : float
    inv_sq : float  //! 1 / sqrt(dim): the key . query dot's scale, the CPU chain's own
    direct : uint   //! the Metal stamp's: 1 = row r's conv input into panel row r, 0 = into the ring slot of position pos0 + r
    roff : uint     //! the element bases of the residual, key, value, gated and conv-input rows (a joint verify's stream; 0 elsewhere)
    koff : uint
    voff : uint
    goff : uint
    coff : uint
}

//! The n-gram side input's gate, one workgroup a stream row: the normed key against the normed residual stream, the signed square
//! root of their scaled dot through a sigmoid, the value row scaled by it into `gated`, and the grouped-normed gated row as the
//! conv input row, landed where the stamp's `cin_base` / `cin_store` put it; `wn` holds the key, query and conv-input norm rows
[ |> template_struct_instance]
class template GkPleGate : GkWgReduce {
    @ssbo @binding = 0 @role = "read" key : array<float>      //! the key projections [rows x hc x dim]
    @ssbo @binding = 1 @role = "read" res : array<float>      //! the wide residual [rows x hc x dim]
    @ssbo @binding = 2 @role = "read" val : array<float>      //! the value projections [rows x dim]
    @ssbo @binding = 3 @role = "write" gated : array<float>   //! val x the stream's gate, [rows x hc x dim]
    @ssbo @binding = 5 @role = "weight" wn : array<float>     //! [key norms | query norms | conv-input norms | conv taps]
    @kargs pa : GkPleGateArgs
    @template_constant TG : uint = 256u   //!< the workgroup's lanes, the row loops' stride

    def abstract cin_base(r, c : uint) : uint             //! the element base of stream c's conv input row of row r
    def abstract cin_store(e : uint; v : float) : void    //! ... one element of it

    def ple_gate_body {
        let wg = gl_WorkGroupID.x
        let r = wg / max(1u, pa.hc)
        let c = wg - r * pa.hc
        let base = wg * pa.dim
        let vbase = r * pa.dim
        let hcd = pa.hc * pa.dim
        let tid = gl_LocalInvocationID.x
        var sk = 0.0
        var sq = 0.0
        var i = tid
        while (i < pa.dim) {
            let kv = key[pa.koff + base + i]
            let qv = res[pa.roff + base + i]
            sk += kv * kv
            sq += qv * qv
            i += TG
        }
        var ink = 0.0
        wg_rms_inv_into(sk, pa.dim, pa.eps, 0u, ink)
        var inq = 0.0
        wg_rms_inv_into(sq, pa.dim, pa.eps, 1u, inq)
        let cb = c * pa.dim
        var pd = 0.0
        i = tid
        while (i < pa.dim) {
            let kn = (key[pa.koff + base + i] * ink) * wn[cb + i]
            let qn = (res[pa.roff + base + i] * inq) * wn[hcd + cb + i]
            pd += kn * qn
            i += TG
        }
        var sd = 0.0
        wg_sum_into(pd, 0u, sd)
        let sv = sd * pa.inv_sq
        let mag = sqrt(max(abs(sv), 1.0e-6))
        let sg = sv > 0.0 ? mag : (sv < 0.0 ? -mag : 0.0)
        let g = sigmoid_f32(sg)
        var sg2 = 0.0
        i = tid
        while (i < pa.dim) {
            let gv = val[pa.voff + vbase + i] * g
            gated[pa.goff + base + i] = gv
            sg2 += gv * gv
            i += TG
        }
        var ing = 0.0
        wg_rms_inv_into(sg2, pa.dim, pa.eps, 1u, ing)
        let cbase = cin_base(r, c)
        i = tid
        while (i < pa.dim) {
            cin_store(cbase + i, ((val[pa.voff + vbase + i] * g) * ing) * wn[2u * hcd + cb + i])
            i += TG
        }
    }
}

struct GkPleConvArgs {
    dim : uint
    hc : uint
    kern : uint     //! the conv's taps
    dil : uint      //! ... dilated by the n-gram size
    rows : uint     //! the rows (the Vulkan stamp's 0 = the recorded token's row off its token block)
    pos0 : uint     //! the position of row 0
    direct : uint   //! the Metal stamp's: 1 = a tap at or past pos0 reads the window panel, 0 = every tap the ring
    roff : uint     //! the element bases of the residual, gated, panel and ring rows (a joint verify's stream; 0 elsewhere)
    goff : uint
    coff : uint
    ringoff : uint
    each : uint     //! the Vulkan stamp's: 1 = the rows are tokens of their own regions - row r at its token block's position, its taps off its region's ring but its own position's, which the panel holds
}

//! The side input's landing, one element an invocation over the rows: the dilated depthwise causal conv (a tap before the sequence
//! reads zero) over the taps the stamp's `tap` reads off its ring and panel, its silu and the gated value added to the residual
//! stream in the CPU chain's order, (res + gated) + silu(conv); the taps sit in `wn` past the three norm rows
[ |> template_struct_instance]
class template GkPleConv {
    @ssbo @binding = 0 @role = "readwrite" res : array<float>   //! the wide residual [rows x hc x dim], updated in place
    @ssbo @binding = 1 @role = "read" gated : array<float>
    @ssbo @binding = 3 @role = "weight" wn : array<float>       //! [key norms | query norms | conv-input norms | conv taps]
    @kargs pa : GkPleConvArgs

    def abstract row_pos(r : uint) : int                     //! row r's position
    def abstract tap(e : uint; src_pos : int; nrows : uint) : float   //! channel e's conv input at position src_pos, off a ring of nrows rows or the panel

    def ple_conv_body {
        let g = gl_GlobalInvocationID.x
        let hcd = pa.hc * pa.dim
        let nrows = max(1u, (pa.kern - 1u) * pa.dil + 1u)
        let conv_off = 3u * hcd
        if (g < max(pa.rows, 1u) * hcd) {
            let r = g / hcd
            let e = g - r * hcd
            let pos = row_pos(r)
            var co = 0.0
            var k = 0u
            while (k < pa.kern) {
                let src_pos = pos - int((pa.kern - 1u - k) * pa.dil)
                if (src_pos >= 0) {
                    co += wn[conv_off + e * pa.kern + k] * tap(e, src_pos, nrows)
                }
                k++
            }
            res[pa.roff + g] = (res[pa.roff + g] + gated[pa.goff + g]) + silu_f32(co)
        }
    }
}

struct GkClsEpiArgs {
    vocab : uint
    cap : float     //! the final logit softcap; 0 = none
    nsupp : uint    //! suppressed token ids in `supp`
    rows : uint     //! logits rows in `y`, `vocab` apart
}

//! The classifier tail's epilogue in place, an invocation a logit over `rows` rows: the final logit softcap (`softcap_exp`), then
//! the checkpoint's suppressed ids pinned to -1e30 - after the cap, so the pin survives it; each logit scans the few ids
[ |> template_struct_instance]
class template GkClsEpilogue {
    @ssbo @binding = 0 @role = "readwrite" y : array<float>   //! the logits rows
    @ssbo @binding = 1 @role = "weight" supp : array<uint>    //! the suppressed ids (a placeholder when nsupp is 0)
    @kargs pa : GkClsEpiArgs

    def epi_body {
        //! the kernel every home stamps: an invocation a logit
        epi_elem(gl_GlobalInvocationID.x)
    }

    def epi_elem(gid : uint) {
        if (gid < pa.vocab * pa.rows) {
            let id = pa.nsupp > 0u ? gid % pa.vocab : 0u   //! the row's id, wanted by the pins alone
            var v = y[gid]
            if (pa.cap > 0.0) {
                v = softcap_exp(v, pa.cap)
            }
            var j = 0u
            while (j < pa.nsupp) {
                if (supp[j] == id) {
                    v = -1.0e30
                }
                j++
            }
            y[gid] = v
        }
    }
}

struct GkClsSelArgs {
    vocab : uint
    row0 : uint     //! the landing row the dispatch's first row lands in (the single row's alternating slot; the rows dispatch at 0)
}

//! the workgroup exclusive scan over `WG` threads (`scan` one slot a thread) on the shared reduce base: the Vulkan row kernels
//! that count and the selection's crossing-bin scan
[ |> template_struct_instance]
class template GkWgScan : GkWgReduce {
    @template_constant WG : uint = 256u   //!< the workgroup's threads
    @workgroup scan : uint[int(WG)]

    //! the exclusive prefix over the `WG` threads' v into `cum`; scan[WG - 1] holds the total after the call
    def excl_scan_into(v : uint; var cum : uint&) {
        let tid = gl_LocalInvocationID.x
        barrier()   //! the previous scan's readers are done with scan
        scan[tid] = v
        barrier()
        var off = 1u
        while (off < WG) {
            var add = 0u
            if (tid >= off) {
                add = scan[tid - off]
            }
            barrier()
            scan[tid] += add
            barrier()
            off = off * 2u
        }
        cum = scan[tid] - v
    }
}

let QSA_TOK_WORDS = 8u   //! a row's words in the token block the indexer kernels read as words: the position first (`TokMeta`)

let QSA_SEL_WG = 256u    //! the selection's threads a row: a row's score blocks and its mask words divide over them

let QSA_SEL_REG = 128u   //! the scores a selection thread holds in registers: four mask words' blocks

let QSA_SEL_BINS = 2048u   //! the selection histogram's bins: eight a thread

let QSA_SEL_BIN_SHIFT = 15u   //! a selection bin's width in float bit patterns: 256 bins an octave, the histogram reaching eight octaves under the row's largest score
let QSA_SEL_CAND = 64u    //! the scores of the bar's bin the selection ranks; a fuller bin takes the pass search

//! the QSA indexer's kernels' push (`ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa`)
struct GkQsaArgs {
    dim : uint      //! the block input's width
    hs : uint       //! an indexer key's width
    nh : uint       //! the indexer's query heads
    ratio : uint    //! the cells a block
    keep : uint     //! the blocks a query keeps
    rows : uint     //! the rows of the dispatch
    wbase : uint    //! the layer's first element in the projection weights: `hs` key rows then `nh * hs` query rows, `dim` each
    nbase : uint    //! the layer's first element in the gains: the key's `hs`, then the query's
    rbase : uint    //! the layer's first element in the region's raw-key rows, `hs` a position
    pbase : uint    //! ... and in its pooled-key rows, `hs` a block
    prow : uint     //! a row's stride in the projected rows: `hs + nh * hs`
    cap : uint      //! the blocks a row's scores hold, `QSA_SEL_WG` times a multiple of 32
    wtok : uint     //! 1 = a row's position is its token block's; 0 = the rows are a window's, row `r` at `pos0 + r`
    pos0 : uint
    row0 : uint     //! the scores and the picks: the dispatch's first row in the projected rows and in the masks (a window scores its rows a chunk at a time)
    treg : uint     //! 1 = a row's region is its token block's (the rows of several streams in one step): its key rows sit `rstride` and `pstride` a region past `rbase` and `pbase`, the region its mirror offset over `mir_units`
    mir_units : uint
    rstride : uint
    pstride : uint
    kvlen : uint    //! the bias plane's keys a row (`QsaBiasT`)
    half : uint     //! the rotated pairs of a key: the model's rope width over two
    eps : float
    wscale : float  //! a score's scale, 1 / sqrt(hs)
    mscale : float  //! the rope's magnitude scale
    lw : uint       //! the picks' list (`QsaListT`): a row's words - its count, then its blocks
}

let QSA_BIAS_DROP = -1.0e30   //! a dropped key's bias: under every score and the cm2 QSA stamps' running max seed, above the cm2 tile's floor

//! The classifier tail's selection on the template both homes stamp, a workgroup of `WG` threads a row: the row's largest `K`
//! logits with the ties at the K-th, its max and softmax denominator at the row's temperature, and the recent-window logits the
//! ask lists, in the `SEL_*` layout of `dasllama_gpu_tier.das` (`ARCHITECTURE_GPU_VULKAN_LANDING.md#logits-selection-landing`)
[ |> template_struct_instance]
class template GkClsSelect : GkWgScan {
    override WG = 1024u                        //!< the threads a row: a 262144-wide row is 256 strided loads a thread, 32 warps hide their latency
    @template_constant K : uint = 1024u        //!< SEL_K: the survivors a row lands, the host sampler's candidate cap
    @template_constant CAP : uint = 2048u      //!< the landing's slots a row: the K survivors and the ties at the K-th
    @template_constant RECENT : uint = 128u    //!< SEL_RECENT: the recent-window ids a row's ask lists
    @template_constant WORDS : uint = 132u     //!< SEL_WORDS: one row's ask words - the temperature's bits, the id count, two pads, the ids
    @template_constant HDR : uint = 4u         //!< SEL_HDR: one row's landed header - the count, the overflow flag, the max's bits, the denominator's bits
    @ssbo @binding = 0 @role = "read" y : array<float>          //! the logits rows
    @ssbo @binding = 1 @role = "read" sel : array<uint>         //! the rows' ask words (`WORDS` a row, host-poked a step)
    @ssbo @binding = 2 @role = "write" hdr : array<uint>        //! the rows' landed headers (`HDR` a row)
    @ssbo @binding = 3 @role = "write" sel_id : array<uint>     //! the survivors' ids (`CAP` a row)
    @ssbo @binding = 4 @role = "write" sel_val : array<float>   //! ... and their logits
    @ssbo @binding = 5 @role = "write" rec_val : array<float>   //! the recent-window logits (`RECENT` a row)
    @kargs pa : GkClsSelArgs
    @workgroup hist : uint[2048]       //! the radix histogram: 11 bits a pass, the literal the two passes' bin count
    @workgroup cross_bin : uint[1]     //! a pass's crossing bin, the one crossing thread's write
    @workgroup cross_above : uint[1]   //! ... and the count above it
    @workgroup slots_used : uint[1]    //! the compaction's slot counter

    //! the float's order-preserving key over its bits: a larger logit is a larger key (a negative flips every bit, a positive its sign)
    def key_of_into(v : float; var k : uint&) {
        let b = float_bits_to_uint(sel_lane_val(v))
        k = b ^ ((0u - (b >> 31u)) | 0x80000000u)
    }

    def hist_clear {
        var b = gl_LocalInvocationID.x
        while (b < 2048u) {
            hist[b] = 0u
            b += WG
        }
    }

    //! called uniformly - the pass's bin test is `on`, never a branch around the call - since lane 0 adds for every lane sharing its bin
    def hist_add(b : uint; on : bool) {
        let b0 = gk_subgroup_bcast0_u(b)
        let same = on && b == b0
        let cnt = gk_subgroup_add(same ? 1.0 : 0.0)
        if (gl_SubgroupInvocationID == 0u) {
            if (cnt > 0.0) {
                let _c = atomicAdd(hist[b0], uint(cnt))
            }
        } elif (on && !same) {
            let _c = atomicAdd(hist[b], 1u)
        }
    }


    //! the bin, counted from the top of `per * WG` bins, at which the elements above reach `need`: every thread owns `per` bins
    //! (thread 0 the top block), the counts above its block scanned in, the one thread whose block holds the crossing writing it
    def find_top_crossing_bin(need, per : uint) {
        let tid = gl_LocalInvocationID.x
        let j = WG - 1u - tid
        var c = 0u
        var b = 0u
        while (b < per) {
            c += hist[j * per + b]
            b++
        }
        var cum = 0u
        excl_scan_into(c, cum)
        b = per
        while (b > 0u) {
            b--
            let h = hist[j * per + b]
            if (cum < need && cum + h >= need) {
                cross_bin[0] = j * per + b
                cross_above[0] = cum
            }
            cum += h
        }
        barrier()
    }

    def select_row {
        let tid = gl_LocalInvocationID.x
        let base = gl_WorkGroupID.x * pa.vocab
        let temp = uint_bits_to_float(sel[gl_WorkGroupID.x * WORDS])   //! the ask words sit at the dispatch row; `row0` moves the landing slot alone
        let inv = temp > 0.0 ? 1.0 / temp : 1.0
        let need = min(K, pa.vocab)
        hist_clear()
        barrier()
        let nit = (pa.vocab + (WG - 1u)) / WG   //! the strides a thread walks, every lane alike, so the subgroup ops inside stay uniform (the divisor is the template's literal)
        var m = -3.4e38
        var it = 0u
        var k = 0u
        while (it < nit) {
            let i = tid + it * WG
            let on = i < pa.vocab
            let yv = y[base + (on ? i : 0u)]
            let v = sel_lane_val(yv)
            if (on) {
                m = max(m, v)
            }
            key_of_into(v, k)
            hist_add(k >> 21u, on)
            it++
        }
        var rmax = 0.0
        wg_max_into(m, 0u, rmax)
        if (rmax <= -3.0e38) {   //! a row with nothing above the lowest finite reads the lowest finite, as the host does (the reduce's seed spelled out)
            rmax = -3.4e38
        }
        find_top_crossing_bin(need, 2u)
        let b1 = cross_bin[0]
        let above1 = cross_above[0]
        barrier()
        hist_clear()
        barrier()
        var ssum = 0.0
        it = 0u
        while (it < nit) {
            let i = tid + it * WG
            let on = i < pa.vocab
            let yv = y[base + (on ? i : 0u)]
            let v = sel_lane_val(yv)
            if (on) {
                ssum += exp(max((v - rmax) * inv, -80.0))
            }
            key_of_into(v, k)
            hist_add((k >> 10u) & 2047u, on && (k >> 21u) == b1)
            it++
        }
        var rden = 0.0
        wg_sum_into(ssum, 1u, rden)
        find_top_crossing_bin(need - above1, 2u)
        let hi22 = (b1 << 11u) | cross_bin[0]
        let above2 = cross_above[0]
        barrier()
        hist_clear()
        barrier()
        it = 0u
        while (it < nit) {
            let i = tid + it * WG
            let on = i < pa.vocab
            let yv = y[base + (on ? i : 0u)]
            key_of_into(yv, k)
            hist_add(k & 1023u, on && (k >> 10u) == hi22)
            it++
        }
        barrier()
        find_top_crossing_bin(need - above1 - above2, 1u)
        land((hi22 << 10u) | cross_bin[0], rmax, rden)
    }

    def land(thr : uint; rmax, rden : float) {
        let row = gl_WorkGroupID.x + pa.row0
        let tid = gl_LocalInvocationID.x
        let base = gl_WorkGroupID.x * pa.vocab
        if (tid == 0u) {
            slots_used[0] = 0u
        }
        barrier()
        var i = tid
        var k = 0u
        while (i < pa.vocab) {
            break if (slots_used[0] > CAP)   //! an overflowing row (every id tied) stops counting past the cap, instead of serializing a quarter million adds on one counter
            let yv = y[base + i]
            let v = sel_lane_val(yv)
            key_of_into(v, k)
            if (k >= thr) {
                let slot = atomicAdd(slots_used[0], 1u)
                if (slot < CAP) {
                    sel_id[row * CAP + slot] = i
                    sel_val[row * CAP + slot] = v
                }
            }
            i += WG
        }
        let ask = gl_WorkGroupID.x * WORDS
        let nrec = min(sel[ask + 1u], RECENT)
        if (tid < nrec) {
            let id = sel[ask + 4u + tid]
            var rv = -3.4e38
            if (id < pa.vocab) {
                let yr = y[base + id]
                rv = sel_lane_val(yr)
            }
            rec_val[row * RECENT + tid] = rv
        }
        barrier()
        if (tid == 0u) {
            let n = slots_used[0]
            hdr[row * HDR] = min(n, CAP)
            hdr[row * HDR + 1u] = n > CAP ? 1u : 0u
            hdr[row * HDR + 2u] = float_bits_to_uint(rmax)
            hdr[row * HDR + 3u] = float_bits_to_uint(rden)
        }
    }
}

let GK_NO_DSCALE = 0xFFFFFFFFu   //! `GkTopKArgs.dsoff`'s "no per-expert down scale" sentinel

struct GkTopKArgs {
    ne : uint
    k : uint
    norm : uint      //! renormalize the selected weights to sum 1
    wscale : float   //! 0 or 1 = none
    base1 : uint     //! the gate stack's expert-0 weight block (stack-relative, in the plane's units) - the Vulkan decode's slot records
    stride1 : uint   //! ... blocks per expert
    base3 : uint
    stride3 : uint
    base2 : uint
    stride2 : uint
    xnb2 : uint      //! the down feed's blocks per hidden row: slot s reads row s (gate/up read their row's feed)
    dsoff : uint     //! this layer's row base in the per-expert down-scale plane (gemma-4: ffn_down_exps.scale folds into the routing weight); GK_NO_DSCALE = none
    lstride : uint   //! the logits row stride (elements): row p's logits sit at p * lstride
    xnb1 : uint      //! the feed's blocks per row - one feed row serves the gate and the up: row p's slots read it at p * xnb1
    rbias_on : uint  //! the router bias (gpt-oss): logit e takes rb[rboff + e] before the pick
    rboff : uint     //! ... this layer's row base in the router-bias plane ([ne] a layer)
    raw : uint       //! select on the raw logits, no softmax (the Metal stamp's gpt-oss softmax_weight: the softmax runs over the picks)
}

//! a `GkTopKArgs` with the routing fields both homes fill alike - the pick (`ne`, `k`, the renormalize, the weight scale), the
//! logits row stride, the router bias row base and the down-scale row base; the caller adds its planes' bases and strides
def gk_topk_routing(ne, k : int64; norm_topk : bool; wscale : float; lstride : int64; router_bias : bool; rboff, dsoff : uint) : GkTopKArgs =>
    GkTopKArgs(ne = uint(ne), k = uint(k), norm = norm_topk ? 1u : 0u, wscale = wscale, lstride = uint(lstride), rbias_on = router_bias ? 1u : 0u, rboff = rboff, dsoff = dsoff)

//! The router's select over one row of `ne` logits: the softmax (max, exp floored at -80, sum) unless `raw`, then k picks of the
//! largest, the lowest expert on a tie, landing in `pick` / `pickw` for the stamp to write; lane `tid` holds experts tid + i x
//! LANES for i < DEPTH (a workgroup of LANES lanes - one simdgroup on Metal, 256 on Vulkan); `pick_weight_into` is the renorm
[ |> template_struct_instance]
class template GkTopKRow : GkWgArgmax {
    @kargs pa : GkTopKArgs
    @template_constant LANES : uint = 256u   //!< the workgroup's lanes
    @template_constant DEPTH : int = 1       //!< the logits a lane holds
    @template_constant DSCALE : bool = false   //!< the per-expert down scale row folds into the picked weights where `dsoff` names one
    @template_constant DSOFF_SWITCH : bool = true   //!< `pa.dsoff` names the row or `GK_NO_DSCALE` at run time; off, a DSCALE stamp always scales
    @workgroup pick : uint[64]
    @workgroup pickw : float[64]

    //! row `p`'s logit of expert `e` as the select reads it; a stamp reads the row's plane
    def abstract logit_at(p, e : uint) : float

    //! expert `e`'s down scale in the layer's row at `dsoff`; a DSCALE stamp reads its plane
    def abstract down_scale(e : uint) : float

    [arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#vk-topk-depth")]
    def select_row(row, ne, k : uint; raw : bool) {
        let tid = gl_LocalInvocationID.x
        var lg : float[DEPTH]
        var lmax = -3.0e38
        for [unroll_full] (i in range(DEPTH)) {
            let e = tid + uint(i) * LANES
            lg[i] = e < ne ? logit_at(row, e) : -3.0e38
            lmax = max(lmax, lg[i])
        }
        if (!raw) {
            var wmax = 0.0
            static_if (LANES <= 32u) {
                wmax = gk_subgroup_max(lmax)
            } else {
                wg_max_into(lmax, 0u, wmax)
            }
            var esum = 0.0
            for [unroll_full] (i in range(DEPTH)) {
                let ev = tid + uint(i) * LANES < ne ? exp(max(lg[i] - wmax, -80.0)) : 0.0
                lg[i] = ev
                esum += ev
            }
            var wsum = 0.0
            static_if (LANES <= 32u) {
                wsum = gk_subgroup_add(esum)
            } else {
                wg_sum_into(esum, 1u, wsum)
            }
            for [unroll_full] (i in range(DEPTH)) {
                lg[i] = tid + uint(i) * LANES < ne ? lg[i] / wsum : -3.0e38
            }
        }
        var j = 0u
        while (j < k) {
            var p = lg[0]
            var idx = tid
            for [unroll_full] (i in range(1, DEPTH)) {
                if (lg[i] > p) {   //! strictly: a tie keeps the lower expert
                    p = lg[i]
                    idx = tid + uint(i) * LANES
                }
            }
            var bsel = 0u
            static_if (LANES <= 32u) {   //! one subgroup: its pick is the workgroup's, every lane holds it
                let vm = gk_subgroup_max(p)
                bsel = gk_subgroup_min_u(p == vm ? idx : 0xFFFFFFFFu)
                if (tid == 0u) {
                    pick[j] = bsel
                    pickw[j] = vm
                }
            } else {
                var bv = 0.0
                wg_argmax_into(p, idx, bv, bsel)
                if (tid == 0u) {
                    pick[j] = bsel
                    pickw[j] = bv
                }
                barrier()
            }
            for [unroll_full] (i in range(DEPTH)) {
                if (tid + uint(i) * LANES == bsel) {
                    lg[i] = -3.0e38
                }
            }
            j++
        }
    }

    //! the k picks' weight sum their renorm divides by, floored (`moe_renorm_sum`), into `ws`
    def pick_wsum_into(k : uint; var ws : float&) {
        ws = 0.0
        var i = 0u
        while (i < k) {
            ws += pickw[i]
            i++
        }
        ws = moe_renorm_sum(ws)
    }

    //! pick jj (expert `ex`)'s routing weight into `wj`: renormalized over the sum `ws` when norm is set, then scaled
    def pick_weight_into(jj, ex, norm : uint; ws, wscale : float; var wj : float&) {
        wj = pickw[jj]
        if (norm != 0u) {
            wj /= ws
        }
        scale_weight(ex, wscale, wj)
    }

    //! a picked weight of expert `ex` under the model's global scale, then its down scale - the CPU select's order
    [arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#moe-wscale")]
    def scale_weight(ex : uint; wscale : float; var wj : float&) {
        if (wscale != 0.0 && wscale != 1.0) {
            wj *= wscale
        }
        static_if (DSCALE) {
            static_if (DSOFF_SWITCH) {
                if (pa.dsoff != 0xFFFFFFFFu) {   //! GK_NO_DSCALE: the Metal emitter reads no module global
                    wj *= down_scale(ex)
                }
            } else {
                wj *= down_scale(ex)
            }
        }
    }
}

struct GkQkRmsArgs {
    hs : uint
    nh : uint        //! the q head groups (first)
    nkvh : uint      //! the k head groups after them
    qstride : uint   //! a row's stride in qrows
    kstride : uint   //! ... and in krows
    qbase : uint     //! the q rows' element base in qrows
    kbase : uint     //! the k rows' base in krows
    kwd : uint       //! the k groups' write displacement past their read rows: 0 in place, else where a pre-norm K row lands normed (the Metal no-wv V fill)
    qwoff : uint     //! the q and k norm weight rows' bases in wn
    kwoff : uint
    eps : float
    qhs : uint       //! a q head's stride: hs, or 2 * hs on a gated model (0 reads as hs)
    vfk : uint       //! the k groups also write the V row: the raw k row scaled by its rms (a layer with no v plane)
    vnorm : uint     //! nkvh more groups norm the V rows in place, weightless (gemma-4's v-norm)
    vbase : uint     //! the V rows' base in krows (kstride apart), read under vnorm and written under vfk
}

//! The per-head RMSNorm of the q and k rows between the projections and rope (the qk-norm models), one workgroup a head row of
//! 256 lanes, in place: a head past 256 (gemma-4's global layers, 512) gives each lane a second element at lane + 256; under
//! `vfk` the k groups write V beside their norm, under `vnorm` the groups past the k ones scale the V rows by their own rms
[ |> template_struct_instance]
class template GkQkRms : GkWgReduce {
    @ssbo @binding = 0 @role = "readwrite" qrows : array<float>   //! the q rows, normed in place
    @ssbo @binding = 1 @role = "readwrite" krows : array<float>   //! the k rows, normed in place (the V rows sit at vbase in the same buffer)
    @ssbo @binding = 2 @role = "weight" wn : array<float>         //! the q/k norm weight rows
    @kargs pa : GkQkRmsArgs

    //! head group `hh` of row `r`: the q groups, then the k groups, then under `vnorm` the V groups
    def qk_rms_group(r, hh : uint) {   // nolint:STYLE037 - one head-row's norm: the q, k and v group selects and the two-element wide arm, one pass
        let is_q = hh < pa.nh
        let is_v = hh >= pa.nh + pa.nkvh
        let qhs = pa.qhs == 0u ? pa.hs : pa.qhs
        let kh = is_v ? hh - pa.nh - pa.nkvh : hh - pa.nh
        let rb = is_q ? pa.qbase + r * pa.qstride + hh * qhs : (is_v ? pa.vbase + r * pa.kstride + kh * pa.hs : pa.kbase + r * pa.kstride + kh * pa.hs)
        let wb = (is_q || is_v) ? rb : rb + pa.kwd
        let woff = is_q ? pa.qwoff : pa.kwoff
        let tid = gl_LocalInvocationID.x
        let t1 = tid + 256u
        let two = t1 < pa.hs
        var v = 0.0
        var v1 = 0.0
        if (tid < pa.hs) {
            v = is_q ? qrows[rb + tid] : krows[rb + tid]
        }
        if (two) {
            v1 = is_q ? qrows[rb + t1] : krows[rb + t1]
        }
        let ss = tid < pa.hs ? v * v + v1 * v1 : 0.0
        var inv = 0.0
        wg_rms_inv_into(ss, pa.hs, pa.eps, 0u, inv)
        if (tid < pa.hs) {
            let w = is_v ? 1.0 : wn[woff + tid]
            if (is_q) {
                qrows[wb + tid] = w * (v * inv)
            } else {
                krows[wb + tid] = w * (v * inv)
            }
        }
        if (two) {
            let w = is_v ? 1.0 : wn[woff + t1]
            if (is_q) {
                qrows[wb + t1] = w * (v1 * inv)
            } else {
                krows[wb + t1] = w * (v1 * inv)
            }
        }
        if (pa.vfk != 0u && !is_q) {
            let vb = pa.vbase + r * pa.kstride + kh * pa.hs
            if (tid < pa.hs) {
                krows[vb + tid] = v * inv
            }
            if (two) {
                krows[vb + t1] = v1 * inv
            }
        }
    }
}

struct GkDnConvArgs {
    npos : uint       //! the window's rows (the Metal groups' own counts ride the group table)
    cd : uint         //! conv width (channels)
    kd : uint         //! q/k region width: 2 kd channels L2-normed in ds blocks
    ds : uint         //! d_state, the norm block
    dconv : uint      //! conv taps + 1
    hist_mode : uint  //! 1 = per-channel history rows, else per-position
    taps_off : uint   //! the taps' and the history's float offsets in their planes
    hist_off : uint
    eps : float
    qscale : float
    row0 : uint       //! the dispatch's first row: a segmented window convolves a segment's rows over its own region's history
}

//! The deltanet causal conv + SiLU with the q/k L2 norm and q pre-scale folded in: a workgroup `PB` positions of 256 channels,
//! the taps a register ring of `RING` (the leading `RING - dconv` weigh zero), a head's squares an xor fold over its 32-lane
//! block and the blocks' partials off the slab; the rows, their history and the taps are the stamp's
[ |> template_struct_instance]
class template GkDnConv {
    @ssbo @binding = 0 @role = "read" src : array<float>    //! the projected rows, position-major
    @ssbo @binding = 1 @role = "write" outr : array<float>  //! the conv rows, normed
    @kargs pa : GkDnConvArgs
    @workgroup part : float[256]   //! the eight 32-lane blocks' per-position sums of squares
    @template_constant RING : int = 4
    @template_constant PB : int = 32

    def abstract seg_row0 : uint
    def abstract seg_npos : uint
    //! channel ch's history row hidx (0 the oldest of `taps`)
    def abstract hist_at(ch, taps, hidx : uint) : float
    def abstract tap_at(ch, j : uint) : float

    //! channel ch's input at segment row sp: a row, or the history row sp + taps below the segment (both reads in bounds, the
    //! select's arms evaluated alike)
    def xrow(sp : int; ch, taps : uint) : float => (sp >= 0 ? src[(seg_row0() + uint(max(sp, 0))) * pa.cd + ch]
        : hist_at(ch, taps, uint(max(sp + int(taps), 0))))

    def dn_conv_body(wgx, lid : uint) {   // nolint:STYLE037 - the tap ring, the per-position fold and the slab's head sums ride one block's registers
        let npos = seg_npos()
        let cblocks = (pa.cd + 255u) / 256u
        let p0 = (wgx / cblocks) * uint(PB)
        let ch = (wgx % cblocks) * 256u + lid
        let live = ch < pa.cd
        let cch = live ? ch : 0u
        let taps = pa.dconv - 1u
        let lead = uint(RING) - pa.dconv
        var wt, xr : float[RING]
        for [unroll_full] (j in range(RING)) {
            wt[j] = uint(j) >= lead ? tap_at(cch, uint(j) - lead) : 0.0
            let sp = int(p0) - (RING - 1) + j
            xr[j] = j < RING - 1 ? xrow(sp, cch, taps) : 0.0
        }
        let normed = live && ch < 2u * pa.kd
        var y, s : float[PB]
        for [unroll] (i in range(PB)) {
            let p = p0 + uint(i)
            let sp = int(p)
            xr[RING - 1] = p < npos ? xrow(sp, cch, taps) : 0.0
            var acc = 0.0
            for [unroll_full] (j in range(RING)) {
                acc += wt[j] * xr[j]
            }
            y[i] = (live && p < npos) ? silu_f32(acc) : 0.0
            for [unroll_full] (j in range(RING - 1)) {
                xr[j] = xr[j + 1]
            }
            //! the head's sum of squares over an aligned 32-lane block (ds lanes below 32): the fold's masks stay inside the block on any subgroup width
            var v = normed ? y[i] * y[i] : 0.0
            if (pa.ds > 16u) {
                v += gk_subgroup_xor(v, 16u)
            }
            v += gk_subgroup_xor(v, 8u)
            v += gk_subgroup_xor(v, 4u)
            v += gk_subgroup_xor(v, 2u)
            v += gk_subgroup_xor(v, 1u)
            s[i] = v
        }
        let blk = lid >> 5u   //! the lane block by the invocation id, never the subgroup: a 64-lane subgroup is two blocks
        if ((lid & 31u) == 0u) {
            for [unroll] (i in range(PB)) {
                part[blk * uint(PB) + uint(i)] = s[i]
            }
        }
        barrier()
        let blocks_per_head = pa.ds > 32u ? pa.ds / 32u : 1u
        let wb = (blk / blocks_per_head) * blocks_per_head
        let qs = ch < pa.kd ? pa.qscale : 1.0
        for [unroll] (i in range(PB)) {
            let p = p0 + uint(i)
            var tot = s[i]
            if (blocks_per_head > 1u) {
                tot = 0.0
                var ww = 0u
                while (ww < blocks_per_head) {
                    tot += part[(wb + ww) * uint(PB) + uint(i)]
                    ww++
                }
            }
            let sc = normed ? (1.0 / max(sqrt(tot), pa.eps)) * qs : 1.0
            if (live && p < npos) {
                outr[(seg_row0() + p) * pa.cd + ch] = y[i] * sc
            }
        }
    }
}

struct GkDnGateArgs {
    nvh : uint
    di : uint
    ds : uint
    o_off : uint       //! the raw o rows' base in orows (the Vulkan work surface's o region; the Metal window's first row)
    z_off : uint       //! the z rows' base in zrows
    wnorm_off : uint   //! the out-norm weight row's base in wn
    eps : float
    hxs : uint         //! the `HXP` stamp's: the half-float rows' stride in `ohp` (elements)
}

//! The deltanet gated out-norm in place, one subgroup a (value head, row): the head's rms over ds, the out-norm weight row,
//! the z gate (`dn_zgate`, sigmoid under `ZSIG`); the lanes stride the head by the subgroup's width, the inverse norm's
//! spelling the stamp's (`RSQRT`)
[ |> template_struct_instance]
class template GkDnGate {
    @ssbo @binding = 0 @role = "read" zrows : array<float>        //! the z gate rows [rows x di]
    @ssbo @binding = 1 @role = "readwrite" orows : array<float>   //! the raw o rows [rows x di], gated in place
    @ssbo @binding = 2 @role = "weight" wn : array<float>         //! the shared out-norm weight row [ds]
    @ssbo @binding = 3 @template_gate = HX oh : array<float16>    //! the gated rows as halves (the Metal window's out projection reads them)
    @ssbo @binding = 3 @role = "write" @template_gate = HXP ohp : array<float16>   //! the gated rows as halves alone, a row at stride `pa.hxs`: the raw rows stay as the scan left them
    @template_constant HXP : bool = false
    @ssbo @binding = 0 @role = "alias" @template_gate = ZH zh : array<float16>      //! the z gate rows as halves (`ZH`: the z GEMM's half-float store)
    @template_constant ZH : bool = false

    def z_at(i : uint) : float {
        static_if (ZH) {
            return float(zh[i])
        } else {
            return zrows[i]
        }
    }
    @kargs pa : GkDnGateArgs
    @template_constant ZSIG : bool = false
    @template_constant RSQRT : bool = false
    @template_constant HX : bool = false

    def dn_gate_head(h, p : uint) {
        //! a lane holds four elements: a head of up to four times the subgroup's width
        let lane = gl_SubgroupInvocationID
        let ob = pa.o_off + p * pa.di + h * pa.ds
        let zb = pa.z_off + p * pa.di + h * pa.ds
        var v : float[4]
        var ss = 0.0
        for [unroll_full] (c in range(4)) {
            let e = lane + uint(c) * gl_SubgroupSize
            v[c] = e < pa.ds ? orows[ob + e] : 0.0
            ss += v[c] * v[c]
        }
        let inv = rms_inv(gk_subgroup_add(ss) / float(pa.ds) + pa.eps, RSQRT)
        for [unroll_full] (c in range(4)) {
            let e = lane + uint(c) * gl_SubgroupSize
            if (e < pa.ds) {
                let g = ((v[c] * inv) * wn[pa.wnorm_off + e]) * dn_zgate(z_at(zb + e), ZSIG)
                static_if (HXP) {
                    ohp[p * pa.hxs + h * pa.ds + e] = half_sat(g)
                } else {
                    orows[ob + e] = g
                    static_if (HX) {
                        oh[ob + e] = half_sat(g)
                    }
                }
            }
        }
    }
}

struct GkMoeCombArgs {
    n : uint         //! the row width
    k : uint         //! the slots a row
    r0 : uint        //! the slot-row window [r0, r1) a dispatch sums: r0 0 starts the sum, else it adds onto `acc_rows`
    r1 : uint
    wstride : uint   //! a row's stride in `slot_w` (0 reads as k; the Metal selection rows' 2k)
    woff : uint      //! the weights' base in a row (the Metal selection rows' k, past the picks)
    gstride : uint   //! the shared expert's gate logit: a row's stride in `gate` and its index there (`SH` stamps)
    goff : uint      //! ... and under `BYROW` the dispatch's first chunk row of `down_rows` (a bundle's region base)
    eps : float      //! the gemma-4 step's (`GkMoeCombG4`): the norms' epsilon
    ascale : float   //! ... the layer's output scale over the updated residual
    presummed : uint //! ... the routed rows arrive summed under their weights, one row a position (the down GEMV folded them)
    rpost_off : uint //! ... the norms plane's rows: the routed post norm, the dense post norm, the post-FFN norm, the next norm
    dpost_off : uint
    spost_off : uint
    nwoff : uint
}

//! The routed experts' combine, row p's element i its k slots' down rows under their weights in slot order (the CPU axpy chain's);
//! `WINDOW` skips a slot outside the dispatch's window or at zero weight, `GATHERED` reads the slot rows at `slot_idx`, `SH` adds the
//! shared expert's row under its gate logit's sigmoid (`ARCHITECTURE_GPU_SHARED_KERNELS.md`)
[ |> template_struct_instance]
class template GkMoeCombine : GkQ8BlockStore {
    @ssbo @binding = 0 @role = "readwrite" acc_rows : array<float>                     //! [rows x n] the combined rows (in and out)
    @ssbo @binding = 1 @role = "read" @template_gate = GATHERED slot_idx : array<uint>  //! row -> its k slot rows
    @ssbo @binding = 2 @role = "read" slot_w : array<float>                            //! ... and their routing weights
    @ssbo @binding = 3 @role = "read" down_rows : array<float>                         //! the slots' down-GEMM rows
    @ssbo @binding = 4 @role = "read" @template_gate = SH sh_rows : array<float>        //! [rows x n] the shared expert's rows
    @ssbo @binding = 5 @role = "read" @template_gate = SH gate : array<float>           //! its raw gate logits
    @ssbo @binding = 6 @role = "read" @template_gate = BYROW bkt_grid : array<uint>     //! bucket row -> its grid entry (the slot map's inverse)
    @kargs pa : GkMoeCombArgs
    @template_constant GATHERED : bool = true
    @template_constant SH : bool = false
    @template_constant WINDOW : bool = true   //!< the [r0, r1) window, the accumulate and the zero-weight skip (the Vulkan chunked chain); off, every slot sums from zero
    @template_constant BYROW : bool = false   //!< a workgroup a bucket row of the window, adding its weighted down row onto its position's row (the per-expert chain)
    @template_constant SLOT_X4 : bool = true  //!< off the window, four slots' loads in flight a step (the sum's order the same)

    def slot_row(p, j : uint) : uint {
        static_if (GATHERED) {
            return slot_idx[p * pa.k + j]
        } else {
            return p * pa.k + j
        }
    }

    //! the sum's start at element `e`: zero, or under `WINDOW` past the first chunk the accumulated row
    def acc_start(e : uint) : float {
        static_if (WINDOW) {
            return pa.r0 == 0u ? 0.0 : acc_rows[e]
        } else {
            return 0.0
        }
    }

    //! row p's k slots at element i added onto `acc` under their weights, in slot order
    [tag_function(spirv_inline)]
    def slot_sum_into(p, i : uint; var acc : float&) {
        let n = pa.n
        let k = pa.k
        let wb = p * (pa.wstride == 0u ? k : pa.wstride) + pa.woff
        var j = 0u
        static_if (!WINDOW && SLOT_X4) {
            while (j + 4u <= k) {
                let d0 = down_rows[slot_row(p, j) * n + i]
                let d1 = down_rows[slot_row(p, j + 1u) * n + i]
                let d2 = down_rows[slot_row(p, j + 2u) * n + i]
                let d3 = down_rows[slot_row(p, j + 3u) * n + i]
                acc += slot_w[wb + j] * d0
                acc += slot_w[wb + j + 1u] * d1
                acc += slot_w[wb + j + 2u] * d2
                acc += slot_w[wb + j + 3u] * d3
                j += 4u
            }
        }
        while (j < k) {
            let jb = slot_row(p, j)
            let wj = slot_w[wb + j]
            static_if (WINDOW) {
                if (jb >= pa.r0 && jb < pa.r1 && wj != 0.0) {
                    acc += wj * down_rows[(jb - pa.r0) * n + i]
                }
            } else {
                acc += wj * down_rows[jb * n + i]
            }
            j++
        }
    }

    def comb_elem(p, i : uint) {
        let n = pa.n
        var acc = acc_start(p * n + i)
        slot_sum_into(p, i, acc)
        static_if (SH) {
            acc += sig_gate(sh_rows[p * n + i], gate[p * pa.gstride + pa.goff])
        }
        acc_rows[p * n + i] = acc
    }

    // the by-row form: dispatch row `b` adds chunk row `goff + b`'s weighted down row onto its position's row; a dispatch's rows are one expert's, so no two touch one position; the weights come packed, a position's k in a row
    def comb_row_elem(b, i : uint) {
        static_if (BYROW) {
            let n = pa.n
            let k = max(1u, pa.k)
            let g = bkt_grid[pa.r0 + b]
            let p = g / k
            acc_rows[p * n + i] += slot_w[g] * down_rows[(pa.goff + b) * n + i]
        }
    }

    //! the workgroup's row over its elements, 256 lanes striding: a position's row, or under `BYROW` a window row's onto its position
    [tag_function(spirv_inline)]
    def comb_body {
        var i = gl_LocalInvocationID.x
        while (i < pa.n) {
            static_if (BYROW) {
                comb_row_elem(gl_WorkGroupID.x, i)
            } else {
                comb_elem(gl_WorkGroupID.x, i)
            }
            i += 256u
        }
    }
}

//! The gemma-4 MoE layer's residual step, a workgroup a row (the CPU `gemma4_moe_ffn`'s tail): the routed sum and the dense row
//! each under its post norm, their sum under the post-FFN norm, x = (x + that) . ascale, then x's next norm out in the stamp's
//! form - f32 (`HX`: its f16 twin beside), f16, Q8_0 blocks, or none; the stamp supplies the row stash and its lanes (`TG`)
[ |> template_struct_instance]
class template GkMoeCombG4 : GkMoeCombine {
    @ssbo @binding = 6 @role = "read" dense : array<float>      //! [rows x n] the dense branch's down rows
    @ssbo @binding = 7 @role = "weight" wn : array<float>       //! the norms plane
    @ssbo @binding = 8 @role = "write" @template_gate = OUT_F32 yo : array<float>
    @ssbo @binding = 8 @role = "write" @template_gate = OUT_F16 outh : array<float16>
    @ssbo @binding = 8 @role = "write" @template_gate = OUT_Q8 outq : array<int8>
    @ssbo @binding = 9 @role = "write" @template_gate = OUT_Q8 outs : array<float>
    @ssbo @binding = 10 @role = "write" @template_gate = HX yh : array<float16>
    @template_constant TG : uint = 256u          //!< the workgroup's lanes, the row loops' stride
    @template_constant OUT_F32 : bool = false
    @template_constant OUT_F16 : bool = false
    @template_constant HX : bool = false
    @template_constant OUT_X4 : bool = false     //!< the next norm's stores four elements in flight a lane
    @template_constant PRESUM_SWITCH : bool = true   //!< `pa.presummed` picks the summed rows at run time; off, the stamp sums the slots
    override WINDOW = false

    def abstract stash(k : uint; v : float) : void   //! column `k` of the row kept for the lane's own re-read
    def abstract stashed(k : uint) : float

    //! the routed rows of row `p` at element `k`
    def routed_into(p, k : uint; var r : float&) {
        static_if (PRESUM_SWITCH) {
            if (pa.presummed != 0u) {
                r = down_rows[p * pa.n + k]
            } else {
                r = 0.0
                slot_sum_into(p, k, r)
            }
        } else {
            r = 0.0
            slot_sum_into(p, k, r)
        }
    }

    //! the norms plane's row bases - the routed post norm, the dense post norm, the post-FFN norm, the next norm: `pa`'s, or the
    //! stamp's own where its layout fixes them
    [tag_function(spirv_inline)]
    def rpost_base : uint => pa.rpost_off

    [tag_function(spirv_inline)]
    def dpost_base : uint => pa.dpost_off

    [tag_function(spirv_inline)]
    def spost_base : uint => pa.spost_off

    [tag_function(spirv_inline)]
    def next_base : uint => pa.nwoff

    def override normed_at(e : uint; mean, inv : float) : float => wn[next_base() + e] * (stashed(e) * inv)

    //! row `r`'s step: four reductions over the stash (slots 0, 1, 0, then the next norm's 1 - each reduce's barrier sits every
    //! thread past the readers of the slot the next one writes)
    [arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#moe-g4-combine")]
    def comb_g4_row(r : uint) {
        let n = pa.n
        let base = r * n
        let tid = gl_LocalInvocationID.x
        var sr = 0.0
        var k = tid
        while (k < n) {
            var rv = 0.0
            routed_into(r, k, rv)
            stash(k, rv)
            sr += rv * rv
            k += TG
        }
        var inv_r = 0.0
        wg_rms_inv_into(sr, n, pa.eps, 0u, inv_r)
        var sd = 0.0
        k = tid
        while (k < n) {
            let a = dense[base + k]
            sd += a * a
            k += TG
        }
        var inv_d = 0.0
        wg_rms_inv_into(sd, n, pa.eps, 1u, inv_d)
        var sc = 0.0
        k = tid
        while (k < n) {
            let c = wn[rpost_base() + k] * (stashed(k) * inv_r) + wn[dpost_base() + k] * (dense[base + k] * inv_d)
            stash(k, c)
            sc += c * c
            k += TG
        }
        var inv_c = 0.0
        wg_rms_inv_into(sc, n, pa.eps, 0u, inv_c)
        var ss = 0.0
        k = tid
        while (k < n) {
            let vv = (acc_rows[base + k] + wn[spost_base() + k] * (stashed(k) * inv_c)) * pa.ascale
            acc_rows[base + k] = vv
            stash(k, vv)
            ss += vv * vv
            k += TG
        }
        store_next(r, ss)
    }

    //! row `r`'s next norm out of the residual's sum of squares `ss`, in the stamp's form (Q8_0 blocks, or the element stores)
    def store_next(r : uint; ss : float) {
        let n = pa.n
        static_if (OUT_F32 || OUT_F16 || OUT_Q8) {
            var inv = 0.0
            wg_rms_inv_into(ss, n, pa.eps, 1u, inv)
            static_if (OUT_Q8) {
                blk_pass(0u, n / KQ_B32_ELEMS_U, r * (n / KQ_B32_ELEMS_U), 0.0, inv)
            } else {
                let base = r * n
                static_if (OUT_X4) {
                    store_x4(base, n, TG, inv)
                } else {
                    store_rows(base, n, TG, inv)
                }
            }
        }
    }

    //! element `i` of the next norm stored in the stamp's out forms
    def override put_out(i : uint; v : float) : void {
        static_if (OUT_F32) {
            yo[i] = v
        }
        static_if (OUT_F16) {
            outh[i] = float16(v)
        }
        static_if (HX) {
            yh[i] = float16(v)
        }
    }
}

// ===== the silero VAD (the CPU `vad_chunk_prob` of dasllama_vad.das is the specification) =====

let GK_VAD_CHUNK = 512l    //! the samples a chunk consumes, the bodies' literal: `x` holds the 64-sample context, then the chunks
let GK_VAD_HIDDEN = 128l   //! the LSTM's width, the bodies' literal
let GK_VAD_CONTEXT = 64l   //! the samples of the stream's context ahead of a call's chunks, the bodies' literal

//! the VAD's element offsets in its one weight slab (`vad_build_slab`'s layout) and the chunk count of the dispatch; the
//! row-major planes sit transposed, k-major, so a dot's lanes read consecutive rows
struct GkVadArgs {
    n : uint      //! the chunks
    stft : uint   //! the windowed DFT basis [256][258]: a sample's 129 real channels, then its 129 imaginary ones
    c1w : uint    //! the four convs' taps [cin][3][cout] and their bias rows
    c1b : uint
    c2w : uint
    c2b : uint
    c3w : uint
    c3b : uint
    c4w : uint
    c4b : uint
    ih : uint     //! the LSTM's input weights [128][512], gate order i, f, g, o along a row
    hh : uint     //! its recurrence [128][512]
    lb : uint     //! its summed gate bias [512]
    fw : uint     //! the decoder row [128]
    fb : uint     //! the decoder bias
}

//! the VAD kernels' words for `nch` chunks off the slab's tensor offsets (the model's `VadSlabOffs`), both homes' seats' one form
def gk_vad_args(o : auto(O); nch : int64) : GkVadArgs {
    return GkVadArgs(n = uint(nch), stft = uint(o.stft), c1w = uint(o.c1w), c1b = uint(o.c1b), c2w = uint(o.c2w), c2b = uint(o.c2b),
        c3w = uint(o.c3w), c3b = uint(o.c3b), c4w = uint(o.c4w), c4b = uint(o.c4b), ih = uint(o.ih), hh = uint(o.hh), lb = uint(o.lb),
        fw = uint(o.fw), fb = uint(o.fb))
}

//! a VAD seat's call the kernels serve: samples to step, the model's slab, the stream's h, c and context at the kernels' widths
def gk_vad_shape_ok(m : auto(M); st : auto(S); n : int64) : bool
    => (n > 0l && !empty(m.slab) && long_length(st.h) == GK_VAD_HIDDEN && long_length(st.c) == GK_VAD_HIDDEN
        && long_length(st.context) == 64l)

//! the encoder's input at `xp`, both seats' staging: the stream's 64-sample context, the `n` samples at `src`, then zeros to
//! the end of the `nch` chunks
def gk_vad_stage(var xp : float?; st : auto(S); src : float const?; n, nch : int64) {
    unsafe {
        memcpy(xp, addr(st.context[0]), 256ul)
        memcpy(xp + 64, src, uint64(n * 4l))
        for (i in range64(64l + n, 64l + nch * GK_VAD_CHUNK)) {
            xp[i] = 0.0
        }
    }
}

//! a chunk's encoder, a workgroup of 128 a chunk: the window (context ++ chunk, reflected right by 64), its 129 x 4 STFT
//! magnitudes, the four k3 pad-1 convs + ReLU (strides 1, 2, 2, 1; taps summed from the bias in (cin, tap) order, the CPU's),
//! and the LSTM's input gates W_ih . feat into gx [n][512] - no recurrence, so every chunk of a clip is one dispatch
[ |> template_struct_instance]
class template GkVadEnc {
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "weight" wn : array<float>
    @ssbo @binding = 2 @role = "write" gx : array<float>
    @kargs pa : GkVadArgs
    @workgroup win : float[640]
    @workgroup mag : float[516]   //! [129][4]
    @workgroup e1 : float[512]    //! [128][4]
    @workgroup e2 : float[128]    //! [64][2]
    @workgroup e3 : float[64]
    @workgroup feat : float[128]

    def vad_enc_body {
        let n = gl_WorkGroupID.x
        let lid = gl_LocalInvocationID.x
        let xb = n * 512u
        var p = lid
        while (p < 640u) {
            win[p] = x[xb + (p < 576u ? p : 1150u - p)]
            p += 128u
        }
        barrier()
        stft_mags(lid)
        barrier()
        conv1(lid)
        barrier()
        conv2(lid)
        barrier()
        conv3(lid)
        barrier()
        conv4(lid)
        barrier()
        in_gates(n, lid)
    }

    //! the 129 x 4 magnitudes, a lane a bin over the four frames
    def stft_mags(lid : uint) {
        var fb = lid
        while (fb < 129u) {
            var r0 = 0.0
            var r1 = 0.0
            var r2 = 0.0
            var r3 = 0.0
            var i0 = 0.0
            var i1 = 0.0
            var i2 = 0.0
            var i3 = 0.0
            var k = 0u
            while (k < 256u) {
                let wr = wn[pa.stft + k * 258u + fb]
                let wi = wn[pa.stft + k * 258u + 129u + fb]
                let s0 = win[k]
                let s1 = win[128u + k]
                let s2 = win[256u + k]
                let s3 = win[384u + k]
                r0 += wr * s0
                r1 += wr * s1
                r2 += wr * s2
                r3 += wr * s3
                i0 += wi * s0
                i1 += wi * s1
                i2 += wi * s2
                i3 += wi * s3
                k++
            }
            mag[fb * 4u] = sqrt(r0 * r0 + i0 * i0)
            mag[fb * 4u + 1u] = sqrt(r1 * r1 + i1 * i1)
            mag[fb * 4u + 2u] = sqrt(r2 * r2 + i2 * i2)
            mag[fb * 4u + 3u] = sqrt(r3 * r3 + i3 * i3)
            fb += 128u
        }
    }

    //! conv1, 129 -> 128 over the four frames at stride 1, a lane an output channel
    def conv1(lid : uint) {
        var ot = 0
        while (ot < 4) {
            var acc = wn[pa.c1b + lid]
            var ic = 0u
            while (ic < 129u) {
                var kk = 0
                while (kk < 3) {
                    let src = ot + kk - 1
                    if (src >= 0 && src < 4) {
                        acc += wn[pa.c1w + (ic * 3u + uint(kk)) * 128u + lid] * mag[ic * 4u + uint(src)]
                    }
                    kk++
                }
                ic++
            }
            e1[lid * 4u + uint(ot)] = max(acc, 0.0)
            ot++
        }
    }

    //! conv2, 128 -> 64 at stride 2 onto two frames, a lane an (output channel, frame)
    def conv2(lid : uint) {
        let oc2 = lid % 64u
        let ot2 = int(lid / 64u)
        var acc2 = wn[pa.c2b + oc2]
        var ic2 = 0u
        while (ic2 < 128u) {
            var kk = 0
            while (kk < 3) {
                let src = ot2 * 2 + kk - 1
                if (src >= 0 && src < 4) {
                    acc2 += wn[pa.c2w + (ic2 * 3u + uint(kk)) * 64u + oc2] * e1[ic2 * 4u + uint(src)]
                }
                kk++
            }
            ic2++
        }
        e2[oc2 * 2u + uint(ot2)] = max(acc2, 0.0)
    }

    //! conv3, 64 -> 64 at stride 2 onto one frame (the left pad tap skipped), the first 64 lanes
    def conv3(lid : uint) {
        if (lid < 64u) {
            var acc3 = wn[pa.c3b + lid]
            var ic3 = 0u
            while (ic3 < 64u) {
                acc3 += wn[pa.c3w + (ic3 * 3u + 1u) * 64u + lid] * e2[ic3 * 2u]
                acc3 += wn[pa.c3w + (ic3 * 3u + 2u) * 64u + lid] * e2[ic3 * 2u + 1u]
                ic3++
            }
            e3[lid] = max(acc3, 0.0)
        }
    }

    //! conv4, 64 -> 128 over one frame (the centre tap alone in range), a lane an output channel
    def conv4(lid : uint) {
        var acc4 = wn[pa.c4b + lid]
        var ic4 = 0u
        while (ic4 < 64u) {
            acc4 += wn[pa.c4w + (ic4 * 3u + 1u) * 128u + lid] * e3[ic4]
            ic4++
        }
        feat[lid] = max(acc4, 0.0)
    }

    //! chunk `n`'s input gates W_ih . feat, a lane a row of each gate
    def in_gates(n, lid : uint) {
        var g0 = 0.0
        var g1 = 0.0
        var g2 = 0.0
        var g3 = 0.0
        var i = 0u
        while (i < 128u) {
            let f = feat[i]
            let wr = pa.ih + i * 512u + lid
            g0 += wn[wr] * f
            g1 += wn[wr + 128u] * f
            g2 += wn[wr + 256u] * f
            g3 += wn[wr + 384u] * f
            i++
        }
        gx[n * 512u + lid] = g0
        gx[n * 512u + 128u + lid] = g1
        gx[n * 512u + 256u + lid] = g2
        gx[n * 512u + 384u + lid] = g3
    }
}

//! the VAD's recurrence and decoder over every chunk in one workgroup of 1024 (gate order i, f, g, o: c = f c + i g,
//! h = o tanh c; probs[step] = sigmoid(final_w . relu(h) + final_b)); h and c enter from st [h | c] and leave there, so a
//! stream carries them across calls
[ |> template_struct_instance]
class template GkVadLstm {
    @template_constant PTR_LOADS : bool = false   //!< the recurrent rows read off a pointer taken once (the Metal home; SPIR-V takes no address)
    @ssbo @binding = 0 @role = "read" gx : array<float>
    @ssbo @binding = 1 @role = "weight" wn : array<float>
    @ssbo @binding = 2 @role = "readwrite" st : array<float>
    @ssbo @binding = 3 @role = "write" probs : array<float>
    @kargs pa : GkVadArgs
    @workgroup hsh : float[128]
    @workgroup gsh : float[1024]   //! a gate row's two half dots, the first halves then the second
    @workgroup dpart : float[128]  //! the decoder's per-subgroup sums over the cell lanes, one a subgroup

    [arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#gpu-kernel-pairs")]
    def vad_lstm_body {
        let lid = gl_LocalInvocationID.x
        var cst = 0.0
        if (lid < 128u) {
            hsh[lid] = st[lid]
            cst = st[128u + lid]
        }
        let hb = (lid / 512u) * 64u
        var w : float[64]
        let wb = pa.hh + hb * 512u + lid % 512u
        static_if (PTR_LOADS) {
            let wp = unsafe(addr(wn[wb]))
            for [unroll_full] (k in range(64)) {
                w[k] = unsafe(wp[uint(k) * 512u])
            }
        } else {
            for [unroll_full] (k in range(64)) {
                w[k] = wn[wb + uint(k) * 512u]
            }
        }
        let j = lid % 128u   //! the hidden unit a cell lane folds; every lane reads its unit's constants, the first 128 use them
        let bi = wn[pa.lb + j]
        let bf = wn[pa.lb + 128u + j]
        let bg = wn[pa.lb + 256u + j]
        let bo = wn[pa.lb + 384u + j]
        let fwj = wn[pa.fw + j]
        let fb = wn[pa.fb]
        barrier()
        var step = 0u
        while (step < pa.n) {
            let gb = step * 512u + j
            let xi = gx[gb]
            let xf = gx[gb + 128u]
            let xg = gx[gb + 256u]
            let xo = gx[gb + 384u]
            var a0 = 0.0
            var a1 = 0.0
            var a2 = 0.0
            var a3 = 0.0
            for [unroll_full] (k in range(16)) {
                a0 += w[4 * k] * hsh[hb + uint(4 * k)]
                a1 += w[4 * k + 1] * hsh[hb + uint(4 * k + 1)]
                a2 += w[4 * k + 2] * hsh[hb + uint(4 * k + 2)]
                a3 += w[4 * k + 3] * hsh[hb + uint(4 * k + 3)]
            }
            gsh[lid] = (a0 + a1) + (a2 + a3)
            barrier()
            if (lid < 128u) {
                let gi = xi + (gsh[j] + gsh[512u + j]) + bi
                let gf = xf + (gsh[128u + j] + gsh[640u + j]) + bf
                let gg = xg + (gsh[256u + j] + gsh[768u + j]) + bg
                let go = xo + (gsh[384u + j] + gsh[896u + j]) + bo
                cst = sigmoid_f32(gf) * cst + sigmoid_f32(gi) * tts_tanh(gg)
                let hn = sigmoid_f32(go) * tts_tanh(cst)
                hsh[j] = hn
                let ds = gk_subgroup_add(fwj * max(hn, 0.0))
                if (gl_SubgroupInvocationID == 0u) {
                    dpart[gl_SubgroupID] = ds
                }
            }
            barrier()
            if (lid == 0u) {
                var tot = 0.0
                var sg = 0u
                while (sg * gl_SubgroupSize < 128u) {
                    tot += dpart[sg]
                    sg++
                }
                probs[step] = sigmoid_f32(tot + fb)
            }
            step++
        }
        if (lid < 128u) {
            st[lid] = hsh[lid]
            st[128u + lid] = cst
        }
    }
}

// ===== the transducer greedy decode (parakeet, GigaAM): a round's predictor step, joint window and pick =====

let GK_RNNT_MAX_PD = 1024u     //! the predictor width the gate rows stage (`xs` / `hs`'s literal): a wider one declines at the driver
let GK_RNNT_FRAMES = 8u        //! the frames a round's joint scores, the bodies' literal 8: the drivers size the logit rows by it
let GK_RNNT_MAX_HID = 6144u    //! the joint's staged hidden rows, the frames by the joint width: a joint past 768 declines at the driver
let GK_RNNT_MAX_DUR = 16u      //! the TDT duration table the state carries
let GK_RNNT_ST_DUR = 16u       //! the state word the duration table starts at (the pick's literal 16)
let GK_RNNT_ST_WORDS = 32u     //! the state's words: t, emitted, done, need, the h parity, the tokens, the predictor steps, the rounds, then the table
let GK_RNNT_TOK_WORDS = 8u     //! a token record's words: id, duration index, duration, frame, p's bits, plog's bits, two pads

//! a frame's logit row stride over `n_logits`: whole 256-logit blocks
def gk_rnnt_lstride(n_logits : uint) : uint => ((n_logits + 255u) / 256u) * 256u

//! layer `layer`'s input gate rows [4 pd][pd] in the halves, packed i, f, o, g; its recurrence rows follow, the same layout
def gk_rnnt_wih(layer, pd : uint) : uint => layer * 8u * pd * pd

//! joint.pred's rows [jd][pd] in the halves, behind the `nl` layers' gate rows
def gk_rnnt_wjp(nl, pd : uint) : uint => nl * 8u * pd * pd

struct GkRnntArgs {
    pd : uint         //! the predictor's width
    jd : uint         //! the joint's hidden width
    nl : uint         //! the predictor's layers
    layer : uint      //! the layer a gate stamp steps
    n_tok : uint      //! the token logits, the blank among them; a row's logits are the tokens', then the durations'
    n_dur : uint
    n_frames : uint
    blank : uint
    max_sym : uint    //! the tokens a frame emits before the decode moves on, where the duration is 0
    cap : uint        //! the token records the output holds
    boff : uint       //! the gate stamp's bias rows [4 pd] in wf, the projection stamp's bias [jd]
    embed : uint      //! the token table [n_tok][pd] in wf
    jnb : uint        //! the joint net's bias [n_logits] in wf
    jeb : uint        //! the encoder projection's bias [jd] in wf, added where `eb_on`
    eb_on : uint      //! 0 = the encoder projection arrives biased
}

//! The transducer's predictor step (the CPU `rnnt_step_stage`'s gates and projection) under the state's `need` word: GATES one
//! LSTM layer, a 32-lane group a gate element's four rows and its cell in the CPU's float4 forms, the hidden into the pair's
//! other half; else joint.pred over the last layer's new hidden (`ARCHITECTURE_MEDIA_ASR.md#rnnt-device-decode`)
[ |> template_struct_instance]
class template GkRnntPred : GkWgReduce {
    @template_constant GATES : bool = true   //!< an LSTM layer's gates and cell; else joint.pred's projection
    @ssbo @binding = 0 @role = "read" st : array<uint>
    @ssbo @binding = 1 @role = "weight" wh : array<float16>
    @ssbo @binding = 2 @role = "weight" wf : array<float>
    @ssbo @binding = 3 @role = "read" @template_gate = GATES xin : array<float>   //! the first layer's input: the emitted token's embedding row, or zeros
    @ssbo @binding = 4 @role = "readwrite" hb : array<float>      //! the hidden pair [2][nl][pd]
    @ssbo @binding = 5 @role = "readwrite" @template_gate = GATES cb : array<float>    //! the cells [nl][pd]
    @ssbo @binding = 6 @role = "write" @template_gate = "!GATES" pred : array<float>   //! joint.pred's output [jd]
    @kargs pa : GkRnntArgs
    @workgroup xs : float[int(GK_RNNT_MAX_PD)]
    @workgroup @template_gate = GATES hs : float[int(GK_RNNT_MAX_PD)]

    //! the layer's input and its old hidden staged (GATES), or the last layer's new hidden
    def stage_rows(tid, cur, nxt : uint) {
        let pd = pa.pd
        var k = tid
        static_if (GATES) {
            if (pa.layer == 0u) {
                while (k < pd) {
                    xs[k] = xin[k]
                    hs[k] = hb[(cur * pa.nl) * pd + k]
                    k += 256u
                }
            } else {
                while (k < pd) {
                    xs[k] = hb[(nxt * pa.nl + pa.layer - 1u) * pd + k]
                    hs[k] = hb[(cur * pa.nl + pa.layer) * pd + k]
                    k += 256u
                }
            }
        } else {
            while (k < pd) {
                xs[k] = hb[(nxt * pa.nl + pa.nl - 1u) * pd + k]
                k += 256u
            }
        }
    }

    //! the dot of half row `wr` with the staged `xs` over a group's 32 lanes, folded
    def row_dot_into(wr, lane : uint; var s : float&) {
        let pd = pa.pd
        var a = 0.0
        var k = lane
        while (k < pd) {
            a += float(wh[wr + k]) * xs[k]
            k += 32u
        }
        row_sum_into(a)
        s = a
    }

    //! group `grp`'s gate element: its four gate rows of both matrices in one walk (eight loads a step in flight), folded, then
    //! the cell and the new hidden
    def gate_element(grp, lane, nxt : uint) {
        static_if (GATES) {
            let pd = pa.pd
            let j = min(grp, pd - 1u)
            let gs = pd * pd
            let ri = gk_rnnt_wih(pa.layer, pd) + j * pd
            let rh = ri + 4u * gs
            var si = 0.0
            var sf = 0.0
            var so = 0.0
            var sg = 0.0
            var k = lane
            while (k < pd) {
                let x = xs[k]
                let h = hs[k]
                si += float(wh[ri + k]) * x + float(wh[rh + k]) * h
                sf += float(wh[ri + gs + k]) * x + float(wh[rh + gs + k]) * h
                so += float(wh[ri + 2u * gs + k]) * x + float(wh[rh + 2u * gs + k]) * h
                sg += float(wh[ri + 3u * gs + k]) * x + float(wh[rh + 3u * gs + k]) * h
                k += 32u
            }
            row_sum_into(si)
            row_sum_into(sf)
            row_sum_into(so)
            row_sum_into(sg)
            if (grp < pd && lane == 0u) {
                let ia = si + wf[pa.boff + j]
                let fa = sf + wf[pa.boff + pd + j]
                let oa = so + wf[pa.boff + 2u * pd + j]
                let ga = sg + wf[pa.boff + 3u * pd + j]
                let ig = 1.0 / (1.0 + exp(clamp(-ia, -80.0, 80.0)))
                let fg = 1.0 / (1.0 + exp(clamp(-fa, -80.0, 80.0)))
                let og = 1.0 / (1.0 + exp(clamp(-oa, -80.0, 80.0)))
                let cg = 1.0 - 2.0 / (1.0 + exp(clamp(2.0 * ga, -80.0, 80.0)))
                let ci = pa.layer * pd + j
                let cn = fg * cb[ci] + ig * cg
                cb[ci] = cn
                hb[(nxt * pa.nl + pa.layer) * pd + j] = og * (1.0 - 2.0 / (1.0 + exp(clamp(2.0 * cn, -80.0, 80.0))))
            }
        }
    }

    def pred_body {
        if (st[3] != 0u && st[2] == 0u) {
            let tid = gl_LocalInvocationID.x
            let cur = st[4]
            let nxt = 1u - cur
            stage_rows(tid, cur, nxt)
            barrier()
            let grp = gl_WorkGroupID.x * 8u + tid / 32u
            let lane = tid % 32u
            static_if (GATES) {
                gate_element(grp, lane, nxt)
            } else {
                let row = min(grp, pa.jd - 1u)
                var s = 0.0
                row_dot_into(gk_rnnt_wjp(pa.nl, pa.pd) + row * pa.pd, lane, s)
                if (grp < pa.jd && lane == 0u) {
                    pred[row] = s + wf[pa.boff + row]
                }
            }
        }
    }
}

//! The transducer's joint over 8 frames from the state's `t` (the CPU `rnnt_joint_block`): relu((encp + b) + pred) staged
//! [jd][8], a workgroup a 64-logit slice, its eight 32-lane groups an eighth of the half columns each, a lane two adjacent
//! logits; the eighths summed onto the bias, a frame past the clip writing nothing
[ |> template_struct_instance]
class template GkRnntJoint {
    @ssbo @binding = 0 @role = "read" st : array<uint>
    @ssbo @binding = 1 @role = "read" encp : array<float>   //! the encoder projection [n_frames][jd]
    @ssbo @binding = 2 @role = "weight" wf : array<float>
    @ssbo @binding = 3 @role = "read" pred : array<float>
    @ssbo @binding = 4 @role = "weight" jw : array<float16>   //! the joint net's columns [block][jd][256]
    @ssbo @binding = 5 @role = "write" lg : array<float>      //! the window's logit rows [8][lstride]
    @kargs pa : GkRnntArgs
    @workgroup hid : float[int(GK_RNNT_MAX_HID)]   //! the staged hidden [jd][8], then the eighths' partials [8][8][64]

    //! column `j`'s weight `w` scaled by every frame's hidden onto the frames' sums
    def col_fma(w : float; j : uint; var a0, a1 : float4&) {
        let h = j * 8u
        a0 += float4(hid[h], hid[h + 1u], hid[h + 2u], hid[h + 3u]) * w
        a1 += float4(hid[h + 4u], hid[h + 5u], hid[h + 6u], hid[h + 7u]) * w
    }

    def stage_hidden(tid, t0, nf : uint) {
        let jd = pa.jd
        var e = tid
        if (pa.eb_on != 0u) {
            while (e < 8u * jd) {
                let j = e / 8u
                let f = e % 8u
                var v = 0.0
                if (f < nf) {
                    v = (encp[(t0 + f) * jd + j] + wf[pa.jeb + j]) + pred[j]
                }
                hid[e] = max(v, 0.0)
                e += 256u
            }
        } else {
            while (e < 8u * jd) {
                let j = e / 8u
                let f = e % 8u
                var v = 0.0
                if (f < nf) {
                    v = encp[(t0 + f) * jd + j] + pred[j]
                }
                hid[e] = max(v, 0.0)
                e += 256u
            }
        }
    }

    def joint_body {
        if (st[2] == 0u) {
            let tid = gl_LocalInvocationID.x
            let t0 = st[0]
            let jd = pa.jd
            let nf = min(8u, pa.n_frames - t0)
            let n_logits = pa.n_tok + pa.n_dur
            stage_hidden(tid, t0, nf)
            barrier()
            let q = tid / 32u
            let li = tid % 32u
            let blk = gl_WorkGroupID.x / 4u
            let col = (gl_WorkGroupID.x % 4u) * 64u + li * 2u
            let jq = (jd + 7u) / 8u
            let j0 = min(q * jq, jd)
            let j1 = min(j0 + jq, jd)
            var a0 = float4(0.0, 0.0, 0.0, 0.0)
            var a1 = float4(0.0, 0.0, 0.0, 0.0)
            var b0 = float4(0.0, 0.0, 0.0, 0.0)
            var b1 = float4(0.0, 0.0, 0.0, 0.0)
            let wb = blk * jd * 256u + col
            var j = j0
            while (j + 4u <= j1) {   //! eight column loads in flight a step
                let c0 = wb + j * 256u
                let w0 = float(jw[c0])
                let v0 = float(jw[c0 + 1u])
                let w1 = float(jw[c0 + 256u])
                let v1 = float(jw[c0 + 257u])
                let w2 = float(jw[c0 + 512u])
                let v2 = float(jw[c0 + 513u])
                let w3 = float(jw[c0 + 768u])
                let v3 = float(jw[c0 + 769u])
                col_fma(w0, j, a0, a1)
                col_fma(v0, j, b0, b1)
                col_fma(w1, j + 1u, a0, a1)
                col_fma(v1, j + 1u, b0, b1)
                col_fma(w2, j + 2u, a0, a1)
                col_fma(v2, j + 2u, b0, b1)
                col_fma(w3, j + 3u, a0, a1)
                col_fma(v3, j + 3u, b0, b1)
                j += 4u
            }
            while (j < j1) {
                let c0 = wb + j * 256u
                let w = float(jw[c0])
                let v = float(jw[c0 + 1u])
                col_fma(w, j, a0, a1)
                col_fma(v, j, b0, b1)
                j++
            }
            barrier()
            let pb = q * 512u + li * 2u
            part_store(pb, a0, b0, 0u)
            part_store(pb, a1, b1, 4u)
            barrier()
            var o = tid
            while (o < 512u) {
                let f = o / 64u
                let c = o % 64u
                let i = blk * 256u + (gl_WorkGroupID.x % 4u) * 64u + c
                var s = wf[pa.jnb + min(i, n_logits - 1u)]
                var g = 0u
                while (g < 8u) {
                    s += hid[g * 512u + f * 64u + c]
                    g++
                }
                if (i < n_logits && f < nf) {
                    lg[f * gk_rnnt_lstride(n_logits) + i] = s
                }
                o += 256u
            }
        }
    }

    //! a lane's two logits' sums of four frames from `f0` laid in the partials [8 groups][8 frames][64 logits] at `pb`
    def part_store(pb : uint; a, b : float4; f0 : uint) {
        hid[pb + f0 * 64u] = a.x
        hid[pb + f0 * 64u + 1u] = b.x
        hid[pb + (f0 + 1u) * 64u] = a.y
        hid[pb + (f0 + 1u) * 64u + 1u] = b.y
        hid[pb + (f0 + 2u) * 64u] = a.z
        hid[pb + (f0 + 2u) * 64u + 1u] = b.z
        hid[pb + (f0 + 3u) * 64u] = a.w
        hid[pb + (f0 + 3u) * 64u + 1u] = b.w
    }
}

//! The transducer's greedy pick over the joint's window, one workgroup of `WG` (the CPU `rnnt_greedy` loop body): blanks advance
//! inside the window, a token lands its record, lays its embedding row and asks the next predictor step, a spent window leaves the
//! predictor standing; thread 0 writes the state words (`ARCHITECTURE_MEDIA_ASR.md#rnnt-device-decode`)
[ |> template_struct_instance]
class template GkRnntPick : GkWgArgmax {
    @template_constant WG : uint = 256u   //!< the workgroup's threads, a multiple of 32 up to 1024
    @ssbo @binding = 0 @role = "readwrite" st : array<uint>
    @ssbo @binding = 1 @role = "read" lg : array<float>
    @ssbo @binding = 2 @role = "weight" wf : array<float>
    @ssbo @binding = 3 @role = "write" xin : array<float>
    @ssbo @binding = 4 @role = "write" toks : array<uint>   //! the token records [cap][8]
    @kargs pa : GkRnntArgs

    //! the duration index: the argmax of exp(logit - mx) as the CPU's float rounds it - a normal value, a subnormal (its
    //! multiple of 2^-149, compared above zero and below every normal), or zero - the first index of a tie
    def dur_pick_into(row : uint; mx : float; var bdur : uint&) {
        var bt = 0u
        var bk = 0.0
        var d = 0u
        while (d < pa.n_dur) {
            let x = lg[row + pa.n_tok + d] - mx
            var tier = 0u
            var key = 0.0
            if (x >= -87.33654) {
                tier = 2u
                key = exp(x)
            } elif (x >= -103.97208) {
                tier = 1u
                key = floor(exp(x + 103.27893) + 0.5)
            }
            if (d == 0u || tier > bt || (tier == bt && key > bk)) {
                bt = tier
                bk = key
                bdur = d
            }
            d++
        }
    }

    //! the token's record and the row's log-sums: thread 0 writes it
    def land_token(row, best, bdur, dur, t, ntok : uint; bv, mx : float) {
        let tid = gl_LocalInvocationID.x
        let cut = mx - 32.0
        var tm = 0.0
        var al = 0.0
        var i = tid
        while (i < pa.n_tok + pa.n_dur) {
            let v = lg[row + i]
            if (v > cut) {
                let e = exp(v - mx)
                al += e
                if (i < pa.n_tok) {
                    tm += e
                }
            }
            i += WG
        }
        var tok_mass = 0.0
        wg_sum_into(tm, 0u, tok_mass)
        barrier()
        var lse = 0.0
        wg_sum_into(al, 1u, lse)
        barrier()
        if (tid == 0u && ntok < pa.cap) {
            let plog = bv - (log(lse) + mx)
            let p = exp(plog) / (tok_mass / lse)
            let r = ntok * 8u
            toks[r] = best
            toks[r + 1u] = bdur
            toks[r + 2u] = dur
            toks[r + 3u] = t
            toks[r + 4u] = float_bits_to_uint(p)
            toks[r + 5u] = float_bits_to_uint(plog)
        }
    }

    def pick_body {
        let tid = gl_LocalInvocationID.x
        if (st[2] == 0u) {
            let t0 = st[0]
            let need_was = st[3]
            var t = t0
            var emitted = st[1]
            var ntok = st[5]
            var need = 0u
            var done = 0u
            var tok = 0u
            var go = true
            while (go) {
                if (t >= pa.n_frames) {
                    done = 1u
                    go = false
                } elif (t - t0 >= 8u) {
                    go = false
                } else {
                    let row = (t - t0) * gk_rnnt_lstride(pa.n_tok + pa.n_dur)
                    var best_v = 0.0
                    var best = 0u
                    var mx = 0.0
                    row_pick_into(row, best_v, best, mx)
                    var bdur = 0u
                    var dur = 0u
                    if (pa.n_dur > 0u) {
                        dur_pick_into(row, mx, bdur)
                        dur = st[16u + bdur]
                    }
                    if (best == pa.blank) {
                        t += max(dur, 1u)
                        emitted = 0u
                    } else {
                        land_token(row, best, bdur, dur, t, ntok, best_v, mx)
                        ntok++
                        if (dur > 0u) {
                            t += dur
                            emitted = 0u
                        } else {
                            emitted++
                            if (emitted >= pa.max_sym) {
                                t++
                                emitted = 0u
                            }
                        }
                        need = 1u
                        tok = best
                        go = false
                        if (t >= pa.n_frames) {
                            done = 1u
                        }
                    }
                }
            }
            if (need != 0u) {
                var k = tid
                while (k < pa.pd) {
                    xin[k] = wf[pa.embed + tok * pa.pd + k]
                    k += WG
                }
            }
            barrier()
            if (tid == 0u) {
                store_state(t, emitted, done, need, need_was, ntok)
            }
        }
    }

    //! frame row `row`'s token argmax (the lowest index of a tie) and, where a duration or a token reads it, its maximum over
    //! the whole row, durations included
    def row_pick_into(row : uint; var best_v : float&; var best : uint&; var mx : float&) {
        let tid = gl_LocalInvocationID.x
        var bv = -3.4e38
        var bi = 0u   //! a row with no token above the seed (all NaN) picks token 0, as the CPU's `rnnt_row_max`
        var m = -3.4e38
        var i = tid
        while (i < pa.n_tok + pa.n_dur) {
            let v = lg[row + i]
            if (i < pa.n_tok && v > bv) {
                bv = v
                bi = i
            }
            m = max(m, v)
            i += WG
        }
        wg_argmax_into(bv, bi, best_v, best)
        barrier()
        if (pa.n_dur > 0u || best != pa.blank) {   //! a blank of a plain RNN-T reads no row maximum
            wg_max_into(m, 0u, mx)
            barrier()
        }
    }

    //! the round's state words: the predictor parity flipped and the step counted where this round ran one
    def store_state(t, emitted, done, need, need_was, ntok : uint) {
        st[0] = t
        st[1] = emitted
        st[2] = done
        st[3] = need
        if (need_was != 0u) {
            st[4] = 1u - st[4]
            st[6] = st[6] + 1u
        }
        st[5] = ntok
        st[7] = st[7] + 1u
    }
}

//! the picks' shared scan: a row of `lg` plus a bias row of `wb`, its workgroup argmax with the lowest index of a tie
[ |> template_struct_instance]
class template GkBiasedArgmax : GkWgArgmax {
    @ssbo @binding = 0 @role = "read" lg : array<float>      //! the logit rows
    @ssbo @binding = 1 @role = "weight" wb : array<float>    //! the plane holding the bias row

    def biased_argmax(row, n, boff : uint; var mx : float&; var best : uint&) {
        var bv = -3.4e38
        var bi = 0u
        var i = gl_LocalInvocationID.x
        while (i < n) {
            let v = lg[row + i] + wb[boff + i]
            if (v > bv) {
                bv = v
                bi = i
            }
            i += 256u
        }
        wg_argmax_into(bv, bi, mx, best)
    }
}

// ===== the CTC head's pick (GigaAM's CTC carrier): the head GEMM's rows land here =====

struct GkCtcPickArgs {
    nc : uint     //! the classes, the blank among them
    ldl : uint    //! a frame's logit row stride
    boff : uint   //! the head's bias [nc] in `wb`
}

//! The CTC head's pick over the head GEMM's unbiased logit rows, a workgroup of 256 a frame (the CPU `gg_decode_ctc`'s row
//! loop): the biased row's argmax, the lowest index of a tie (an all-NaN row picks 0), and -log of the row's sum of
//! exp(logit - max), the emitted token's plog; the host collapses the repeats and the blanks off the records
[ |> template_struct_instance]
class template GkCtcPick : GkBiasedArgmax {
    @ssbo @binding = 2 @role = "write" pk : array<uint>      //! a frame's record [rows][2]: the class, plog's bits
    @kargs pa : GkCtcPickArgs

    def ctc_pick_body {
        let tid = gl_LocalInvocationID.x
        let row = gl_WorkGroupID.x * pa.ldl
        var mx = 0.0
        var best = 0u
        biased_argmax(row, pa.nc, pa.boff, mx, best)
        barrier()
        var s = 0.0
        var i = tid
        while (i < pa.nc) {
            s += exp((lg[row + i] + wb[pa.boff + i]) - mx)
            i += 256u
        }
        var tot = 0.0
        wg_sum_into(s, 1u, tot)
        if (tid == 0u) {
            let r = gl_WorkGroupID.x * 2u
            pk[r] = best
            pk[r + 1u] = float_bits_to_uint(-log(tot))
        }
    }
}

// ===== the Bergamot translation family's step (dasllama_nmt.das): the embed, the SSRU cell, the greedy pick =====

let NMT_ST_T = 0u       //! the greedy state's words, the kernels' literals: the step about to run (the next embed's position)
let NMT_ST_PREV = 1u    //! ... the token it embeds, `NMT_NO_TOKEN` at step 0 (a zero embedding)
let NMT_ST_DONE = 2u    //! ... set once the end token or the length cap is reached; the pick then writes nothing
let NMT_ST_NTOK = 3u    //! ... the tokens recorded
let NMT_ST_WORDS = 4u
let NMT_NO_TOKEN = 0xFFFFFFFFu

struct GkNmtEmbedArgs {
    d : uint
    rows : uint
    emb_off : uint   //! the embedding table's base in its home's weight: the split quants' element, Metal's block-blob byte
    scale : float    //! sqrt(d)
    from_state : uint   //! 1: one row, its token and position off the greedy state words in `ids`; 0: row r is `ids[r]` at position r
}

//! The Bergamot family's embedding rows off the q8 image's one token table, the classifier's Q8_0 rows: the token's row
//! dequantized times sqrt(d) (a zero row for `NMT_NO_TOKEN`) plus the position's sinusoid row, one element an invocation; the
//! CPU `nmt_embed_row`. `q8_at` reads the discrete homes' split rows, Metal's stamp overrides it for its 34-byte blocks
[ |> template_struct_instance]
class template GkNmtEmbedQ8 {
    @ssbo @binding = 0 @role = "read" ids : array<uint>
    @ssbo @binding = 1 @role = "weight" wq : array<int8>      //! the row-major quants (Metal: the block blob's bytes)
    @ssbo @binding = 2 @role = "weight" wsh : array<float16>  //! a halfword scale a 32-element block (Metal: the same blob's halves)
    @ssbo @binding = 3 @role = "read" pos : array<float>      //! [positions][d]
    @ssbo @binding = 4 @role = "write" x : array<float>
    @kargs pa : GkNmtEmbedArgs

    //! element `e` of the table, dequantized
    def q8_at(e : uint) : float => float(int(wq[pa.emb_off + e])) * float(wsh[(pa.emb_off + e) / 32u])

    def nmt_embed_q8_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.rows * pa.d) {
            let r = gid / max(1u, pa.d)
            let i = gid % max(1u, pa.d)
            let id = pa.from_state != 0u ? ids[1u] : ids[r]
            let p = pa.from_state != 0u ? ids[0u] : r
            var v = 0.0
            if (id != NMT_NO_TOKEN) {
                let e = id * pa.d + i
                v = q8_at(e) * pa.scale
            }
            x[gid] = v + pos[p * pa.d + i]
        }
    }
}

struct GkNmtSsruArgs {
    d : uint
    bf_off : uint     //! the forget gate's bias row in `wn`
    cell_off : uint   //! the layer's cell row in `cell`
}

//! The SSRU block's recurrence over the stacked GEMM row [x W | x Wf]: f = sigmoid(x Wf + bf), c = f c + (1 - f) x W, the
//! output relu(c); one element an invocation, the CPU `nmt_decode_step`'s loop
[ |> template_struct_instance]
class template GkNmtSsru {
    @ssbo @binding = 0 @role = "read" h : array<float>
    @ssbo @binding = 1 @role = "weight" wn : array<float>
    @ssbo @binding = 2 @role = "readwrite" cell : array<float>
    @ssbo @binding = 3 @role = "write" o : array<float>
    @kargs pa : GkNmtSsruArgs

    def nmt_ssru_body {
        let i = gl_GlobalInvocationID.x
        if (i < pa.d) {
            let f = sigmoid_f32(h[pa.d + i] + wn[pa.bf_off + i])
            let c = f * cell[pa.cell_off + i] + (1.0 - f) * h[i]
            cell[pa.cell_off + i] = c
            o[i] = max(c, 0.0)
        }
    }
}

struct GkNmtPickArgs {
    nv : uint     //! the vocabulary
    boff : uint   //! the output bias row in `wb`
    eos : uint
    cap : uint    //! the steps a sentence takes at most
}

//! The greedy step's end in one workgroup of 256: the argmax of the classifier row plus its bias (the lowest index of a tie),
//! then lane 0 records the token and advances the state words - the end token or the cap marks the sentence done, and a
//! done sentence's later steps write nothing; the CPU `nmt_translate_ids` loop
[ |> template_struct_instance]
class template GkNmtPick : GkBiasedArgmax {
    @ssbo @binding = 2 @role = "readwrite" st : array<uint>
    @ssbo @binding = 3 @role = "write" toks : array<uint>
    @kargs pa : GkNmtPickArgs

    def nmt_pick_body {
        let tid = gl_LocalInvocationID.x
        var mx = 0.0
        var best = 0u
        biased_argmax(0u, pa.nv, pa.boff, mx, best)
        if (tid == 0u && st[2u] == 0u) {
            let t = st[0u]
            if (best == pa.eos) {
                st[2u] = 1u
                st[3u] = t
            } else {
                toks[t] = best
                st[3u] = t + 1u
                st[1u] = best
                st[0u] = t + 1u
                if (t + 1u >= pa.cap) {
                    st[2u] = 1u
                }
            }
        }
    }
}

// ===== the block drafter's pass (DFlash, DFlash2): the kernels every home stamps =====

//! the dynamic two-tap grouped convolution's arguments; `side` 0 is the sublayer's input, 1 its output
struct GkDflashConvArgs {
    dim : uint
    g : uint       //! channels a dynamic coefficient
    side : uint
    convk : uint   //! taps
    rows : uint
    blk : uint     //! rows a block where the panel holds several blocks (0 = one): a block's first row has no predecessor
    boff : uint    //! the layer's base coefficients in `base`, [side][tap][dim]
}

//! row t of `y` = (base[side][0] + dyn[t][side][0]) * x[t] + (base[side][1] + dyn[t][side][1]) * x[t - 1], a dynamic coefficient a
//! group of `g` channels, a row of `dyn` [2 sides][convk taps][dim / g]; out of place, since row t reads row t - 1 as it was.
//! A thread an element, 256 a workgroup
[ |> template_struct_instance]
class template GkDflashConv {
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "write" y : array<float>
    @ssbo @binding = 2 @role = "read" dyn : array<float>
    @ssbo @binding = 3 @role = "weight" base : array<float>
    @kargs pa : GkDflashConvArgs

    def dflash_conv_body {
        let gid = gl_GlobalInvocationID.x
        if (gid < pa.rows * pa.dim) {
            let t = gid / max(1u, pa.dim)
            let c = gid % max(1u, pa.dim)
            let gi = c / max(1u, pa.g)
            let ng = pa.dim / max(1u, pa.g)
            let projw = 2u * pa.convk * ng
            let tap0 = pa.side * pa.convk
            var o = (base[pa.boff + tap0 * pa.dim + c] + dyn[t * projw + tap0 * ng + gi]) * x[gid]
            if ((pa.blk == 0u ? t : t % max(1u, pa.blk)) > 0u) {
                o += (base[pa.boff + (tap0 + 1u) * pa.dim + c] + dyn[t * projw + (tap0 + 1u) * ng + gi]) * x[gid - pa.dim]
            }
            y[gid] = o
        }
    }
}

let GK_DFLASH_HS = 256u   //! the widest head the drafter's row kernels stage (`sh` and `qs`'s literal)

//! the head norm and rope's arguments: rows `xs` floats apart in from `xoff`, `ys` apart out from `yoff`, row 0 at position `pos0`
struct GkDflashQknArgs {
    hs : uint
    nheads : uint
    xs : uint
    ys : uint
    pos0 : uint
    xoff : uint
    woff : uint    //! the head's norm weights in `w`, [hs]
    yoff : uint
    eps : float
}

//! a head of every row rms-normed under `w` and rotated (the NEOX pairs i, i + hs/2) at the row's position: a workgroup of 256
//! a (head, row), the workgroup's id the head past `nheads` times the row; `y` is a plane of its own or the ring where a
//! commit's K rows land, never `x`
[ |> template_struct_instance]
class template GkDflashQkn : GkWgReduce {
    @ssbo @binding = 0 @role = "read" x : array<float>
    @ssbo @binding = 1 @role = "weight" w : array<float>
    @ssbo @binding = 2 @role = "weight" invf : array<float>   //! [hs/2] the rope's inverse frequencies
    @ssbo @binding = 3 @role = "write" y : array<float>
    @kargs pa : GkDflashQknArgs
    @workgroup sh : float[256]   //! == GK_DFLASH_HS, the array's literal

    def dflash_qkn_body {
        let wg = gl_WorkGroupID.x
        let h = wg % max(1u, pa.nheads)
        let t = wg / max(1u, pa.nheads)
        let i = gl_LocalInvocationID.x
        let hs = pa.hs
        var v = 0.0
        if (i < hs) {
            v = x[pa.xoff + t * pa.xs + h * hs + i]
        }
        var inv = 0.0
        wg_rms_inv_into(v * v, hs, pa.eps, 0u, inv)
        if (i < hs) {
            sh[i] = v * inv * w[pa.woff + i]
        }
        barrier()
        let half = hs / 2u
        if (i < half) {
            let a = sh[i]
            let b = sh[i + half]
            let ang = float(pa.pos0 + t) * invf[i]
            let c = cos(ang)
            let s = sin(ang)
            let d = pa.yoff + t * pa.ys + h * hs
            y[d + i] = a * c - b * s
            y[d + half + i] = a * s + b * c
        }
    }
}

let GK_DFLASH_ATTN_KEYS = 2304u   //! the keys a (row, head) attends at most: a window of 2048 and the block's rows

//! the block attention's arguments: the ring's positions `lo .. lo + nctx - 1` then the block's `rows` at `pos0 ..`
struct GkDflashAttnArgs {
    rows : uint
    pos0 : uint
    lo : uint
    nctx : uint
    w : uint       //! the window: a key |q - k| >= w is masked
    hs : uint
    nheads : uint
    grp : uint     //! q heads a kv head
    scale : float
    rbase : uint   //! the block's first row of the q, K, V and output panels (several blocks a panel)
    koff : uint    //! the layer's ring K in `rk`, [w][nheads / grp][hs]
    voff : uint    //! ... and its ring V in `rv`
    causal : uint  //! 1: a key past the query's own position is masked (a causal drafter); 0: the block attends both ways
}

let GK_DFLASH_ATTN_TILE = 256u   //! the keys a tile workgroup scores, a lane a key (`sc`'s literal)

//! the tiles the `nkeys` keys of a (head, row) split into
def public gk_dflash_attn_tiles(nkeys : int64) : int64 => (nkeys + int64(GK_DFLASH_ATTN_TILE) - 1l) / int64(GK_DFLASH_ATTN_TILE)

//! the floats of the tiles' partials plane over `rows` rows of `n_heads` heads `hs` wide attending `keys` keys at most (the
//! windowed cap where none is named): a tile's max, its weights' sum and its weighted V row
def public gk_dflash_attn_partials(rows, n_heads, hs : int64; keys : int64 = int64(GK_DFLASH_ATTN_KEYS)) : int64
    => rows * n_heads * gk_dflash_attn_tiles(keys) * (hs + 2l)

let GK_DFLASH_ATTN_Q = 8u   //! the (row, head) queries of one K/V head a tile workgroup scores off one read of its keys

//! the tile dispatch's workgroups over `tiles` key tiles: a (kv head, chunk of GK_DFLASH_ATTN_Q queries, key tile) each
def public gk_dflash_attn_tile_wgs(rows, n_heads, grp, tiles : int64) : int64
    => n_heads / grp * ((rows * grp + int64(GK_DFLASH_ATTN_Q) - 1l) / int64(GK_DFLASH_ATTN_Q)) * tiles

[ |> template_struct_instance]
class template GkDflashAttnTile : GkWgReduce {
    @ssbo @binding = 0 @role = "read" q : array<float>    //! [rows][nheads][hs]
    @ssbo @binding = 1 @role = "read" kb : array<float>   //! the block's K, [rows][nheads / grp][hs]
    @ssbo @binding = 2 @role = "read" vb : array<float>
    @ssbo @binding = 3 @role = "read" rk : array<float16>   //! the rings' K as halves, a layer's at `koff`
    @ssbo @binding = 4 @role = "read" rv : array<float16>
    @ssbo @binding = 5 @role = "write" tp : array<float>  //! [rows][nheads][tiles][2 + hs]: a tile's max, its weights' sum, its weighted V
    @kargs pa : GkDflashAttnArgs
    @workgroup qs : float[2048]   //! the chunk's query rows, GK_DFLASH_ATTN_Q x GK_DFLASH_HS (the array's literal)
    @workgroup sc : float[2048]   //! ... their weights over the tile's keys, GK_DFLASH_ATTN_Q x GK_DFLASH_ATTN_TILE
    @workgroup va : float[2048]   //! ... and their weighted V stripes

    [arch(at="../ARCHITECTURE_GPU_SHARED_DRAFTER.md#dflash-attn-tiles")]
    def dflash_attn_tile_body {   // nolint:STYLE037,STYLE038 — a chunk's queries, its scores over a tile and their V stripes share one workgroup's staging
        let tiles = max(1u, (pa.nctx + pa.rows + 255u) / 256u)
        let grp = max(1u, pa.grp)
        let nq = pa.rows * grp   // a K/V head's queries: row t's head g of the group at t * grp + g
        let chunks = max(1u, (nq + 7u) / 8u)   // 8 == GK_DFLASH_ATTN_Q, the literal a kernel body carries
        let wg = gl_WorkGroupID.x
        let tile = wg % tiles
        let c0 = ((wg / tiles) % chunks) * 8u
        let kvh = wg / tiles / chunks
        let i = gl_LocalInvocationID.x
        let hs = pa.hs
        let kvd = (pa.nheads / grp) * hs
        let kh = kvh * hs
        if (i < hs) {
            for [unroll] (u in range(8)) {
                let qi = c0 + uint(u)
                var qv = 0.0
                if (qi < nq) {
                    qv = q[(pa.rbase + qi / grp) * pa.nheads * hs + (kvh * grp + qi % grp) * hs + i]
                }
                qs[uint(u) * 256u + i] = qv
            }
        }
        barrier()
        let j = tile * 256u + i
        let ring = j < pa.nctx
        let kpos = ring ? int(pa.lo + j) : int(pa.pos0 + j) - int(pa.nctx)
        let inkeys = j < pa.nctx + pa.rows
        var dot : float[8]
        for [unroll] (u in range(8)) {
            dot[u] = 0.0
        }
        if (inkeys) {
            var e = 0u
            if (ring) {
                let kb0 = pa.koff + (uint(kpos) % max(1u, pa.w)) * kvd + kh
                while (e < hs) {
                    let kv = float(rk[kb0 + e])
                    for [unroll] (u in range(8)) {
                        dot[u] += qs[uint(u) * 256u + e] * kv
                    }
                    e++
                }
            } else {
                let kb0 = (pa.rbase + j - pa.nctx) * kvd + kh
                while (e < hs) {
                    let kv = kb[kb0 + e]
                    for [unroll] (u in range(8)) {
                        dot[u] += qs[uint(u) * 256u + e] * kv
                    }
                    e++
                }
            }
        }
        var mall, tot : float[8]
        for [unroll] (u in range(8)) {
            let qi = c0 + uint(u)
            let qpos = int(pa.pos0 + qi / grp)
            let seen = pa.causal == 0u || kpos <= qpos
            let s = (inkeys && seen && qi < nq && qpos - kpos < int(pa.w) && kpos - qpos < int(pa.w)) ? dot[u] * pa.scale : -3.0e38
            var m = 0.0
            wg_max_into(s, 0u, m)
            mall[u] = m
            let p = s <= -1.0e38 ? 0.0 : exp(s - m)
            sc[uint(u) * 256u + i] = p
            var tsum = 0.0
            wg_sum_into(p, 1u, tsum)   // its barrier also lands every lane's weight before the value loop reads them across lanes
            tot[u] = tsum
        }
        let stripes = max(1u, 256u / max(1u, hs))
        let c = i % max(1u, hs)
        let st = i / max(1u, hs)
        var acc : float[8]
        for [unroll] (u in range(8)) {
            acc[u] = 0.0
        }
        if (st < stripes) {
            var k = st
            while (k < 256u) {
                let jk = tile * 256u + k
                if (jk < pa.nctx + pa.rows) {
                    var v = 0.0
                    if (jk < pa.nctx) {
                        v = float(rv[pa.voff + ((pa.lo + jk) % max(1u, pa.w)) * kvd + kh + c])
                    } else {
                        v = vb[(pa.rbase + jk - pa.nctx) * kvd + kh + c]
                    }
                    for [unroll] (u in range(8)) {
                        acc[u] += sc[uint(u) * 256u + k] * v
                    }
                }
                k += stripes
            }
        }
        for [unroll] (u in range(8)) {
            va[uint(u) * 256u + i] = acc[u]
        }
        barrier()
        for [unroll] (u in range(8)) {
            let qi = c0 + uint(u)
            if (qi < nq) {
                let base = (((qi / grp) * pa.nheads + kvh * grp + qi % grp) * tiles + tile) * (hs + 2u)
                if (i == 0u) {
                    tp[base] = mall[u]
                    tp[base + 1u] = tot[u]
                }
                if (i < hs) {
                    var sum = 0.0
                    var sx = 0u
                    while (sx < stripes) {
                        sum += va[uint(u) * 256u + sx * hs + i]
                        sx++
                    }
                    tp[base + 2u + i] = sum
                }
            }
        }
    }
}

[ |> template_struct_instance]
class template GkDflashAttnMerge {
    @ssbo @binding = 0 @role = "read" tp : array<float>   //! [rows][nheads][tiles][2 + hs]
    @ssbo @binding = 1 @role = "write" o : array<float>   //! [rows][nheads][hs]
    @kargs pa : GkDflashAttnArgs

    [arch(at="../ARCHITECTURE_GPU_SHARED_DRAFTER.md#dflash-attn-tiles")]
    def dflash_attn_merge_body {
        let tiles = max(1u, (pa.nctx + pa.rows + 255u) / 256u)
        let hr = gl_WorkGroupID.x
        let h = hr % max(1u, pa.nheads)
        let t = hr / max(1u, pa.nheads)
        let i = gl_LocalInvocationID.x
        let hs = pa.hs
        if (i < hs) {
            let stride = hs + 2u
            var mall = -3.0e38
            var tl = 0u
            while (tl < tiles) {
                mall = max(mall, tp[(hr * tiles + tl) * stride])
                tl++
            }
            var tot = 0.0
            var acc = 0.0
            tl = 0u
            while (tl < tiles) {
                let b = (hr * tiles + tl) * stride
                let m = tp[b]
                if (m > -1.0e38) {
                    let wt = exp(m - mall)
                    tot += tp[b + 1u] * wt
                    acc += tp[b + 2u + i] * wt
                }
                tl++
            }
            o[(pa.rbase + t) * (pa.nheads * hs) + h * hs + i] = acc / tot
        }
    }
}

let public GK_DFLASH_SEL_K = 32        //! the candidates a position the device selector keeps at most
let public GK_DFLASH_SEL_SPAN = 4096   //! the logits a slice workgroup of the top-k reads

//! the top-k's arguments: rows `vocab` entries wide, `k` candidates a list
struct GkDflashTopkArgs {
    vocab : uint
    k : uint
}

//! the slices a row of `vocab` logits splits into
def public gk_dflash_topk_slices(vocab : int64) : int64 => (vocab + int64(GK_DFLASH_SEL_SPAN) - 1l) / int64(GK_DFLASH_SEL_SPAN)

//! the two stages' arguments over rows of `vocab` logits at `k` a list: the slices', then the merge's over the slices' lists
def public gk_dflash_topk_args(vocab, k : int64) : tuple<slices : GkDflashTopkArgs; merge : GkDflashTopkArgs>
    => (slices = GkDflashTopkArgs(vocab = uint(vocab), k = uint(k)), merge = GkDflashTopkArgs(vocab = uint(gk_dflash_topk_slices(vocab) * k), k = uint(k)))

//! The `k` best entries of a run under (value desc, id asc), best first, the host's `dflash_top_k_row` id for id: NaN never
//! enters, an unfilled slot holds the all-ones id under -3.4e38. The slice stage reads a row's logits, a workgroup a
//! (row, slice); the merge stage the slices' lists (the id beside the value), a workgroup a row
[ |> template_struct_instance]
class template GkDflashTopk : GkWgArgmax {
    @ssbo @binding = 0 @role = "read" lg : array<float>     //! the values
    @ssbo @binding = 1 @role = "read" sid : array<uint>     //! the merge's ids beside them
    @ssbo @binding = 2 @role = "write" oid : array<uint>    //! the lists' ids
    @ssbo @binding = 3 @role = "write" oval : array<float>  //! ... and values
    @kargs pa : GkDflashTopkArgs

    //! the best `k` of entries `lo .. hi` past `base` into the list at `obase`; `ids` reads each entry's id from `sid`
    def top_k_list(base, lo, hi, obase : uint; ids : bool) {
        let lid = gl_LocalInvocationID.x
        let last = pa.k - 1u
        var lv : float[32]
        var li : uint[32]
        var q = 0u
        while (q < pa.k) {
            lv[q] = -3.4e38
            li[q] = 0xFFFFFFFFu
            q++
        }
        var j = lo + lid
        while (j < hi) {
            let v = lg[base + j]
            let id = ids ? sid[base + j] : j
            if (v > lv[last] || (v == lv[last] && id < li[last])) {
                var p = last
                while (p > 0u && (v > lv[p - 1u] || (v == lv[p - 1u] && id < li[p - 1u]))) {
                    lv[p] = lv[p - 1u]
                    li[p] = li[p - 1u]
                    p--
                }
                lv[p] = v
                li[p] = id
            }
            j += 256u
        }
        var h = 0u
        var r = 0u
        while (r < pa.k) {
            var bv = -3.4e38
            var bi = 0xFFFFFFFFu
            if (h < pa.k) {
                bv = lv[h]
                bi = li[h]
            }
            var wv = 0.0
            var wi = 0u
            wg_argmax_into(bv, bi, wv, wi)
            if (lid == 0u) {
                oid[obase + r] = wi
                oval[obase + r] = wv
            }
            barrier()
            if (h < pa.k && li[h] == wi) {
                h++
            }
            r++
        }
    }

    //! the first stage, a workgroup a slice of 4096 (GK_DFLASH_SEL_SPAN) of a row's logits: the slice's list, at slot
    //! `gk_dflash_topk_slices(vocab)` * row + slice
    def topk_slices_body {
        let nsl = max(1u, (pa.vocab + 4095u) / 4096u)
        let row = gl_WorkGroupID.x / nsl
        let sl = gl_WorkGroupID.x % nsl
        let lo = sl * 4096u
        top_k_list(row * pa.vocab, lo, min(lo + 4096u, pa.vocab), (row * nsl + sl) * pa.k, false)
    }

    //! the second stage, a workgroup a row: its slices' lists (`vocab` = slices x k entries) merged into the row's list
    def topk_merge_body {
        let row = gl_WorkGroupID.x
        top_k_list(row * pa.vocab, 0u, pa.vocab, row * pa.k, true)
    }
}

//! the walk's arguments: a codebook's format is 0 (Q8_0 rows), 4, 5, 6 or 9 (Q4_K, Q5_K, Q6_K, NVFP4 superblocks); its rows start `pq0` /
//! `nq0` bytes into its quant binding (an even byte: a Q8_0 block's scale reads as a half), a superblock codebook's scale rows at
//! its scale binding's start in the CPU form
struct GkDflashWalkArgs {
    rank : uint
    k : uint
    nd : uint
    pfmt : uint
    nfmt : uint
    pq0 : uint
    nq0 : uint
    temp : float   //! the sampled stamp's drafter temperature (above 0)
    tbase : uint   //! the anchor's index in `tok` (a stream's block in a joint pass)
    rbase : uint   //! the walk's first row of `hsel` / `cid` / `cval`: stream b's b nd, its anchor at b (nd + 1) of `ids`, the picks past it
    cbase : uint   //! the `CONF` stamp: the word of `ids` position 0's confidence lands at, the positions' after it
}

//! The selector's walk in one workgroup of 256, the kernel every home stamps: A[pred] staged, every (A[pred][i] * h_r[i]) * B[cand][i] staged, a lane a candidate
//! summing logit + its products in ascending i over codebooks in the host's dequant arithmetic; the pick the first best slot
//! (`dflash_walk`'s), or under `SOFT` one LCG draw from the candidates' softmax at `temp`, q landed (`dflash_soft_pick`'s)
[ |> template_struct_instance]
class template GkDflashWalk {
    @template_constant SOFT : bool = false
    @template_constant CONF : bool = false   //!< each pick's confidence lands too, a float's bits at ids[cbase + r]: the pick's share of its position's scored slots' softmax (`dflash_pick_conf`)
    @ssbo @binding = 0 @role = "read" tok : array<uint>       //! the anchor at 0
    @ssbo @binding = 1 @role = "read" hsel : array<float>     //! [nd][rank]
    @ssbo @binding = 2 @role = "read" cid : array<uint>       //! [nd][k]
    @ssbo @binding = 3 @role = "read" cval : array<float>
    @ssbo @binding = 4 @role = "weight" pq : array<int8>      //! the predecessor codebook's quant bytes
    @ssbo @binding = 5 @role = "weight" pqh : array<float16>  //! ... the same bytes as halves (a Q8_0 block's scale)
    @ssbo @binding = 6 @role = "weight" ps : array<int8>      //! ... its scale rows (a superblock codebook)
    @ssbo @binding = 7 @role = "weight" psh : array<float16>
    @ssbo @binding = 8 @role = "weight" nq : array<int8>      //! the successor codebook's
    @ssbo @binding = 9 @role = "weight" nqh : array<float16>
    @ssbo @binding = 10 @role = "weight" ns : array<int8>
    @ssbo @binding = 11 @role = "weight" nsh : array<float16>
    @ssbo @binding = 12 @role = "write" ids : array<uint>     //! [nd + 1] the anchor, then the picks
    @kargs ka : GkDflashWalkArgs
    @ssbo @binding = 13 @role = "readwrite" @template_gate = SOFT qo : array<float>   //! [nd][k] each position's q, an empty slot at 0
    @ssbo @binding = 14 @role = "readwrite" @template_gate = SOFT rng : array<int>   //! the stream's LCG state; a draw steps the first
    @workgroup arow : float[1024]
    @workgroup prod : float[4096]
    @workgroup scs : float[32]
    @workgroup pick : uint[1]

    //! position `r`'s q over its scored slots - their softmax at `temp` off the first best `best`, or a point mass on it where
    //! every slot is empty - and its draw: one LCG step, the cdf walked to the slot it crosses (the last live slot past the end)
    def soft_pick(r, best : uint; var pk : uint&) {
        pk = best
        static_if (SOFT) {
            let qb = r * ka.k
            var j = 0u
            while (j < ka.k) {
                qo[qb + j] = 0.0
                j++
            }
            if (cid[qb + best] == 0xFFFFFFFFu) {
                qo[qb + best] = 1.0
            } else {
                let inv = 1.0 / ka.temp
                var sum = 0.0
                j = 0u
                while (j < ka.k) {
                    if (cid[qb + j] != 0xFFFFFFFFu) {
                        let e = exp(max((scs[j] - scs[best]) * inv, -80.0))
                        qo[qb + j] = e
                        sum += e
                    }
                    j++
                }
                let inv_sum = 1.0 / sum
                j = 0u
                while (j < ka.k) {
                    qo[qb + j] = qo[qb + j] * inv_sum
                    j++
                }
                var x = rng[0]
                x = int(uint(x) * 214013u + 2531011u)
                rng[0] = x
                let u = float((x >> 16) & 32767) * (1.0 / 32767.0)
                var cdf = 0.0
                var hit = false
                j = 0u
                while (j < ka.k && !hit) {
                    let qj = qo[qb + j]
                    if (qj > 0.0) {
                        pk = j
                        cdf += qj
                        hit = u < cdf
                    }
                    j++
                }
            }
        }
    }

    //! under `CONF`, position `r`'s pick `pk`'s confidence into ids[cbase + r]: its share of the softmax over the position's
    //! scored slots
    def land_conf(r, pk : uint) {
        static_if (CONF) {
            var z = 0.0
            var jc = 0u
            while (jc < ka.k) {
                if (cid[(ka.rbase + r) * ka.k + jc] != 0xFFFFFFFFu) {
                    z += exp(max(scs[jc] - scs[pk], -80.0))
                }
                jc++
            }
            ids[ka.cbase + r] = float_bits_to_uint(z > 0.0 ? 1.0 / z : 0.0)
        }
    }

    //! the predecessor codebook's planes at an address: a quant byte, a scale-row byte (unsigned), the quant bytes' half, a scale-row half
    def prev_q(i : uint) : uint => uint(int(pq[i])) & 255u

    def prev_s(i : uint) : uint => uint(int(ps[i])) & 255u

    def prev_qh(i : uint) : float => float(pqh[i])

    def prev_sh(i : uint) : float => float(psh[i])

    //! ... and the successor codebook's
    def next_q(i : uint) : uint => uint(int(nq[i])) & 255u

    def next_s(i : uint) : uint => uint(int(ns[i])) & 255u

    def next_qh(i : uint) : float => float(nqh[i])

    def next_sh(i : uint) : float => float(nsh[i])

    def walk_body {
        let lid = gl_LocalInvocationID.x
        let nt = 256u   // the workgroup's lanes on every home
        if (lid == 0u) {
            pick[0] = tok[ka.tbase]
            ids[ka.rbase + ka.rbase / max(1u, ka.nd)] = tok[ka.tbase]
        }
        barrier()
        var r = 0u
        while (r < ka.nd) {
            let pred = pick[0]
            var i = lid
            while (i < ka.rank) {
                let pa = gk_dflash_cb_at(ka.pfmt, ka.rank, ka.pq0, pred, i)
                let ph = gk_dflash_cb_at_h(ka.pfmt, ka.rank, ka.pq0, pred, i)
                arow[i] = gk_dflash_cb_val(ka.pfmt, ka.rank, pred, i, uint4(prev_q(pa.x), prev_q(pa.y), prev_s(pa.z), prev_s(pa.w)), prev_s(ph.x),
                    float4(0.0, prev_qh(ph.y), prev_sh(ph.z), prev_sh(ph.w)))
                i += nt
            }
            barrier()
            var x = lid
            while (x < ka.k * ka.rank) {
                let j = x / max(1u, ka.rank)
                let e = x % max(1u, ka.rank)
                let cand = cid[(ka.rbase + r) * ka.k + j]
                if (cand != 0xFFFFFFFFu) {
                    let na = gk_dflash_cb_at(ka.nfmt, ka.rank, ka.nq0, cand, e)
                    let nh = gk_dflash_cb_at_h(ka.nfmt, ka.rank, ka.nq0, cand, e)
                    let b = gk_dflash_cb_val(ka.nfmt, ka.rank, cand, e, uint4(next_q(na.x), next_q(na.y), next_s(na.z), next_s(na.w)), next_s(nh.x),
                        float4(0.0, next_qh(nh.y), next_sh(nh.z), next_sh(nh.w)))
                    let ah = arow[e] * hsel[(ka.rbase + r) * ka.rank + e]
                    prod[x] = ah * b
                }
                x += nt
            }
            barrier()
            if (lid < ka.k) {
                var s = -3.4e38
                if (cid[(ka.rbase + r) * ka.k + lid] != 0xFFFFFFFFu) {
                    s = cval[(ka.rbase + r) * ka.k + lid]
                    var e = 0u
                    while (e < ka.rank) {
                        s = s + prod[lid * ka.rank + e]
                        e++
                    }
                }
                scs[lid] = s
            }
            barrier()
            if (lid == 0u) {
                var best = 0u
                var bests = -3.0e38
                var j = 0u
                while (j < ka.k) {
                    if (cid[(ka.rbase + r) * ka.k + j] != 0xFFFFFFFFu && scs[j] > bests) {
                        bests = scs[j]
                        best = j
                    }
                    j++
                }
                var pk = best
                static_if (SOFT) {
                    soft_pick(r, best, pk)
                }
                land_conf(r, pk)
                let w = cid[(ka.rbase + r) * ka.k + pk]
                pick[0] = w
                ids[ka.rbase + ka.rbase / max(1u, ka.nd) + r + 1u] = w
            }
            barrier()
            r++
        }
    }
}

struct TtsElemArgs {
    nelem : uint   //! the elements mapped
    off : uint     //! their element base in x
    slope : float  //! the leaky stamp's negative slope
}

//! an in-place elementwise map of x[off .. off + nelem), four elements an invocation; a stamp supplies `act`
[ |> template_struct_instance]
class template TtsElemT {
    @ssbo @binding = 0 x : array<float>
    @kargs pa : TtsElemArgs

    def abstract act(v : float) : float   //! the map of one element

    def elem_body {
        let e = gl_GlobalInvocationID.x * 4u
        let b = pa.off + e
        if (e + 4u <= pa.nelem) {
            let x0 = x[b]
            let x1 = x[b + 1u]
            let x2 = x[b + 2u]
            let x3 = x[b + 3u]
            let v0 = act(x0)
            let v1 = act(x1)
            let v2 = act(x2)
            let v3 = act(x3)
            x[b] = v0
            x[b + 1u] = v1
            x[b + 2u] = v2
            x[b + 3u] = v3
        } else {
            var i = e
            while (i < pa.nelem) {
                let xi = x[pa.off + i]
                let vi = act(xi)
                x[pa.off + i] = vi
                i++
            }
        }
    }
}

//! the CPU `gelu`'s tanh form in f32 (not the f16 LUT form `act_f32` spells - its roundings would move the front end's
//! durations); the clamp keeps a device tanh off its exp overflow and changes no f32 result
[ |> template_struct_instance]
class template TtsGeluTanhT : TtsElemT {
    def override act(v : float) : float => tts_gelu_tanh(v)
}

//! the CPU `leaky_relu`: v > 0 ? v : v * slope
[ |> template_struct_instance]
class template TtsLeakyT : TtsElemT {
    def override act(v : float) : float => v > 0.0 ? v : v * pa.slope
}

struct TtsAttnArgs {
    t : uint       //! the rows, queries and keys alike
    d : uint       //! the planes' row stride
    hs : uint      //! the head size
    heads : uint
    scale : float  //! the score scale, 1 / sqrt(hs)
    qoff : uint    //! each plane's element base
    koff : uint
    voff : uint
    ooff : uint
}

let TTS_ATTN_TCAP = 512u   //! the staged score row's capacity

//! bidirectional multi-head attention (`GkWgReduce`) in f32 over q, k, v [t][d] into out - the CPU `attention_rows`, a workgroup a
//! (query row, head): the scaled dots, the softmax (exp clamped at -80), the value sum, 256 / hs invocations a value column.
//! The driver dispatches it at t <= TTS_ATTN_TCAP (the staged score row) and hs 64 or 128 (the value split's lattice)
[ |> template_struct_instance]
class template TtsAttnT : GkWgReduce {
    @ssbo @binding = 0 q : array<float>
    @ssbo @binding = 1 k : array<float>
    @ssbo @binding = 2 v : array<float>
    @ssbo @binding = 3 out : array<float>
    @kargs pa : TtsAttnArgs
    @workgroup sc : float[int(TTS_ATTN_TCAP)]   //! the row's scores, then its exp weights
    @workgroup vpart : float[256]                //! the value sums' partials, one an invocation

    //! the scaled dot of the query row at `qb` and the key row at `kb`, one mad a column in column order; a statement with
    //! its result by reference, the form the MSL emitter inlines
    def score_into(qb, kb : uint; var s : float&) {
        var acc = 0.0
        var e = 0u
        while (e < pa.hs) {
            acc = mad(q[qb + e], k[kb + e], acc)
            e++
        }
        s = acc * pa.scale
    }

    def attn_body {
        let tid = gl_LocalInvocationID.x
        let t = max(pa.t, 1u)
        let hs = max(pa.hs, 1u)
        let h = gl_WorkGroupID.x / t
        let i = gl_WorkGroupID.x % t
        let col = h * pa.hs
        let qb = pa.qoff + i * pa.d + col
        var m0 = -3.0e38
        var j = tid
        while (j < pa.t) {
            let kb = pa.koff + j * pa.d + col
            var s = 0.0
            score_into(qb, kb, s)
            sc[j] = s
            m0 = max(m0, s)
            j += 256u
        }
        var m = 0.0
        wg_max_into(m0, 0u, m)
        var l0 = 0.0
        j = tid
        while (j < pa.t) {
            let p = exp(max(sc[j] - m, -80.0))
            sc[j] = p
            l0 += p
            j += 256u
        }
        var lsum = 0.0
        wg_sum_into(l0, 1u, lsum)
        let inv = 1.0 / lsum
        let parts = 256u / hs
        let vb = pa.voff + col + tid % hs
        var acc = 0.0
        j = tid / hs
        while (j < pa.t) {
            acc = mad(sc[j] * inv, v[vb + j * pa.d], acc)
            j += parts
        }
        vpart[tid] = acc
        barrier()
        if (tid < pa.hs) {
            var o = vpart[tid]
            var pp = 1u
            while (pp < parts) {
                o += vpart[pp * pa.hs + tid]
                pp++
            }
            out[pa.ooff + i * pa.d + col + tid] = o
        }
    }
}

//! the attention's workgroup count: one a (query row, head)
def tts_attn_wgs(t, heads : int64) : int64 => t * heads

struct TtsStatsArgs {
    t : uint      //! the rows
    c : uint      //! the channels, x's row width
    nblk : uint   //! the blocks: ceil(t / TTS_STATS_ROWS)
    poff : uint   //! the block partials' element base in `part`: [nblk][c]
}

let TTS_STATS_ROWS = 128u   //! the rows a column-statistics block sums, the kernel body's literal

//! the block partials of the instance norm's column statistics of x [t][c] (the CPU `column_stats`'s two passes): workgroup
//! `blk` sums its rows of every channel, a lane a channel - the plain sum, or under SQ the squared deviations from the
//! mean `stats[ch]` holds - into part[poff + blk c + ch]; wgs = nblk
[ |> template_struct_instance]
class template TtsColPartT {
    @template_constant SQ : bool = false
    @ssbo @binding = 0 x : array<float>
    @ssbo @binding = 1 @template_gate = SQ stats : array<float>
    @ssbo @binding = 2 part : array<float>
    @kargs pa : TtsStatsArgs

    def colpart_body {
        let blk = gl_WorkGroupID.x
        let r0 = blk * 128u   // TTS_STATS_ROWS spelled out: the MSL emitter reads no module constant inside a kernel body
        let r1 = min(r0 + 128u, pa.t)
        var ch = gl_LocalInvocationID.x
        while (ch < pa.c) {
            var m = 0.0
            static_if (SQ) {
                m = stats[ch]
            }
            var s = 0.0
            var r = r0
            while (r < r1) {
                let v = x[r * pa.c + ch]
                static_if (SQ) {
                    let dv = v - m
                    s += dv * dv
                } else {
                    s += v
                }
                r++
            }
            part[pa.poff + blk * pa.c + ch] = s
            ch += 256u
        }
    }
}

//! the partials folded a channel a lane: stats[ch] = the mean, or under SQ stats[c + ch] = the sum of squared deviations
[ |> template_struct_instance]
class template TtsColReduceT {
    @template_constant SQ : bool = false
    @ssbo @binding = 0 part : array<float>
    @ssbo @binding = 1 stats : array<float>
    @kargs pa : TtsStatsArgs

    def colreduce_body {
        let ch = gl_GlobalInvocationID.x
        if (ch < pa.c) {
            var s = 0.0
            var blk = 0u
            while (blk < pa.nblk) {
                s += part[pa.poff + blk * pa.c + ch]
                blk++
            }
            static_if (SQ) {
                stats[pa.c + ch] = s
            } else {
                stats[ch] = s / float(pa.t)
            }
        }
    }
}

//! the column statistics' blocks over `t` rows
def tts_stats_blocks(t : int64) : int64 => (t + int64(TTS_STATS_ROWS) - 1l) / int64(TTS_STATS_ROWS)

//! the stats rows a seat holds for `c_max` channels over `t_max` rows: the mean and squared-deviation rows, then the partials
def tts_stats_floats(t_max, c_max : int64) : int64 => 2l * c_max + tts_stats_blocks(t_max) * c_max

struct TtsFoldArgs {
    tin : uint       //! the conv's input rows
    tout : uint      //! ... and its output rows
    cout : uint      //! the output channels
    k : uint         //! the taps
    stride : uint
    pad_l : uint
    dilation : uint
    loff : uint      //! the lift rows' element base: [tin][k * cout], row stride `lstride`
    lstride : uint
    ooff : uint      //! the output rows' element base, row stride `ostride`
    ostride : uint
}

//! a transposed conv's overlap-add over its lift rows: lift [ti][tap * cout + co] holds input row ti against the conv's lift
//! matrix (row tap * cout + co over the inputs), and out[to][co] sums the taps whose input row lands on `to` - to = ti * stride +
//! tap * dilation - pad_l - in tap order; one output element an invocation
[ |> template_struct_instance]
class template TtsFoldT {
    @ssbo @binding = 0 @role = "read" lift : array<float>
    @ssbo @binding = 1 @role = "write" o : array<float>
    @kargs pa : TtsFoldArgs

    def fold_body {
        let e = gl_GlobalInvocationID.x
        let to = e / max(pa.cout, 1u)
        let co = e % max(pa.cout, 1u)
        if (to < pa.tout) {
            var acc = 0.0
            var tap = 0u
            while (tap < pa.k) {
                let at = to + pa.pad_l
                let back = tap * pa.dilation
                let stride = max(pa.stride, 1u)
                if (at >= back && (at - back) % stride == 0u) {
                    let ti = (at - back) / stride
                    if (ti < pa.tin) {
                        acc += lift[pa.loff + ti * pa.lstride + tap * pa.cout + co]
                    }
                }
                tap++
            }
            o[pa.ooff + to * pa.ostride + co] = acc
        }
    }
}

struct TtsLstmArgs {
    t : uint          //! the steps
    hidden : uint     //! H, at most `TTS_LSTM_LANES`
    goff : uint       //! the input gates' element base: [t][4H] rows in gate order i, f, g, o
    gstride : uint    //! ... and their row stride (4H on the GEMM's 64 lattice)
    hhoff : uint      //! the recurrence's element base: w_hh transposed [H][4H], element (i, g H + j) = w_hh[(g H + j) H + i]
    hoff : uint       //! the h rows' element base
    hstride : uint    //! ... and their row stride: 2H where the two directions share a row
    backward : uint   //! 1 = the steps walk t - 1 down to 0
}

let TTS_LSTM_LANES = 256u   //! the hidden units a direction's workgroup holds (four invocations each): a direction past it declines at the driver

//! one LSTM direction end to end in one workgroup (the CPU `lstm_direction`): four invocations a hidden unit, one a gate, each
//! taking its gate's input row plus the dot of the recurrence with h_prev over four accumulators; the unit's first lane folds
//! them into c and h. h lives in `hs` between steps, c in that lane; past `TTS_LSTM_LANES` hidden units the driver declines
[ |> template_struct_instance]
class template TtsLstmDirT {
    @template_constant WQ8 : bool = false   //! the recurrence as its stored Q8_0 plane [4H][H] (`hhoff` its first element; H on the 32 lattice): row g H + j is the lane's own, widened a block at a time under the same four accumulators
    @ssbo @binding = 0 gates : array<float>
    @ssbo @binding = 1 @role = "weight" @template_gate = "!WQ8" whh : array<float>
    @ssbo @binding = 1 @role = "weight" @template_gate = WQ8 whq : array<uint>
    @ssbo @binding = 2 h : array<float>
    @ssbo @binding = 3 @role = "weight" @template_gate = WQ8 whs : array<uint>   //! the plane's f16 scales, a block each, two a word
    @kargs pa : TtsLstmArgs
    @workgroup hs : float[int(TTS_LSTM_LANES)]
    @workgroup gs : float[int(TTS_LSTM_LANES) * 4]   //! a step's four gate dots a unit, the unit's lanes side by side

    def lstm_dir_body {
        let lane = gl_LocalInvocationID.x
        let j = lane >> 2u
        let g = lane & 3u
        let hd = pa.hidden
        let live = j < hd
        let lead = live && g == 0u
        if (lead) {
            hs[j] = 0.0
        }
        var cst = 0.0
        let t_first = pa.backward != 0u ? pa.t - 1u : 0u
        let w4 = 4u * hd
        let col = pa.hhoff + g * hd + j
        var step = 0u
        while (step < pa.t) {
            barrier()
            var acc = 0.0
            if (live) {
                var a0 = 0.0
                var a1 = 0.0
                var a2 = 0.0
                var a3 = 0.0
                var i = 0u
                static_if (WQ8) {
                    let e0 = pa.hhoff + (g * hd + j) * hd
                    while (i < hd) {
                        let blk = (e0 + i) / 32u
                        let d = q40_d_of(whs[blk / 2u], blk)
                        var kk = 0u
                        while (kk < 32u) {
                            let q = whq[(e0 + i + kk) / 4u]
                            a0 = mad(d * kv_q8_quant(q, 0), hs[i + kk], a0)
                            a1 = mad(d * kv_q8_quant(q, 1), hs[i + kk + 1u], a1)
                            a2 = mad(d * kv_q8_quant(q, 2), hs[i + kk + 2u], a2)
                            a3 = mad(d * kv_q8_quant(q, 3), hs[i + kk + 3u], a3)
                            kk += 4u
                        }
                        i += 32u
                    }
                } else {
                    while (i + 3u < hd) {
                        a0 = mad(whh[col + i * w4], hs[i], a0)
                        a1 = mad(whh[col + (i + 1u) * w4], hs[i + 1u], a1)
                        a2 = mad(whh[col + (i + 2u) * w4], hs[i + 2u], a2)
                        a3 = mad(whh[col + (i + 3u) * w4], hs[i + 3u], a3)
                        i += 4u
                    }
                    while (i < hd) {
                        a0 = mad(whh[col + i * w4], hs[i], a0)
                        i++
                    }
                }
                acc = (a0 + a1) + (a2 + a3)
            }
            gs[lane] = acc
            barrier()
            if (lead) {
                let ti = pa.backward != 0u ? t_first - step : t_first + step
                let gb = pa.goff + ti * pa.gstride + j
                let gi = sigmoid_f32(gates[gb] + gs[lane])
                let gf = sigmoid_f32(gates[gb + hd] + gs[lane + 1u])
                let gg = tts_tanh(gates[gb + 2u * hd] + gs[lane + 2u])
                let go = sigmoid_f32(gates[gb + 3u * hd] + gs[lane + 3u])
                cst = gf * cst + gi * gg
                let hn = go * tts_tanh(cst)
                hs[j] = hn
                h[pa.hoff + ti * pa.hstride + j] = hn
            }
            step++
        }
    }
}

//! the Pocket frame's row GEMV (`GkPkGemv`) over f32 weight rows, the inverse norm `1 / sqrt`
[ |> template_struct_instance]
class template TtsPkGemvF32T : GkPkGemv {
    [tag_function(spirv_inline)]
    def override row_dot_into(row, lane : uint; var acc : float&) {
        f32_row_dot_into(row, lane, acc)
    }
}

[tag_function(spirv_inline)]
def k6_terms_of(scw, dw, blk : uint; off : float) : float4 {
    //! Q6_K / Q3_K: sub-block `blk`'s fold terms (A_lo, B_lo, A_hi, B_hi) off the scale word `scw` that holds its two per-16 int8
    //! sub-scales and the word `dw` that holds the row's d: each half's d x sub-scale, and its term at quant offset `off`
    let s4 = int4(unpack8(int(scw)))
    let slo = float((blk % 2u) == 0u ? s4.x : s4.z)
    let shi = float((blk % 2u) == 0u ? s4.y : s4.w)
    let dd = unpackHalf2x16(dw).x
    return float4(dd * slo, -off * dd * slo, dd * shi, -off * dd * shi)
}

[tag_function(spirv_inline)]
def k45_terms_of(dmw, scw, mnw, blk : uint) : float4 {
    //! Q4_K / Q5_K: sub-block `blk`'s fold terms (A, B, A, B) - d x scale and -(dmin x min) - off the word that packs the row's
    //! d and dmin and the words that hold its scale and its min byte
    let sm = k4_scale_min(unpackHalf2x16(dmw), scw, mnw, blk)
    return float4(sm.x, -sm.y, sm.x, -sm.y)
}

//! ... the raw nibble codes (MXFP4's: `mx4_sdot` decodes them against x)
[tag_function(spirv_inline)]
def blk32_nib_quad(w : uint4; sh : uint) : uint4 => uint4(nib_word(w.x, sh), nib_word(w.y, sh), nib_word(w.z, sh), nib_word(w.w, sh))

[tag_function(spirv_inline)]
def k6_sub_quad(wv, qh : uint4; blk, sh : uint) : uint4 {
    //! Q6_K: sub-block `blk`'s quants off its nibble quad `wv` and the high-bit quad of its half (`qh`) - the low sixteen at `sh` 0,
    //! the high at 4
    return k6_quad(blk32_nib_quad(wv, sh), qh, (blk % 4u) * 2u)
}

struct F32GemmArgs {
    n : uint        //! K: the columns multiplied, a 32-multiple (the slab pads a row to 32 with zeros)
    d : uint        //! M: the weight rows, the output width
    rows : uint     //! N: the positions
    woff : uint     //! the weight rows' element base in w
    wstride : uint  //! the weight row stride (elements)
    boff : uint     //! the bias row's element base in b (the BIAS stamp)
    xoff : uint     //! the x rows' element base
    xstride : uint  //! the x row stride (elements)
    yoff : uint     //! the y rows' element base
    ystride : uint  //! the y row stride (elements)
    tcin : uint     //! a stored member over a transposed conv's lift [tap * d + row][tcin]: the conv's inputs; 0 = the rows as [d][n]
}

let F32G_NO_BIAS = 0xFFFFFFFFu   //! a stored member's `boff` that names no bias row

//! y[rows x d] = x[rows x n] w[d x n]^T in f32, every product one mad in k order - the exact feed durations and phases need:
//! workgroup tiles of 64 positions x 64 rows, no f16 staging; the BIAS stamp adds the bias row at the store. A stored member
//! (`WSTORED`) reads the plane as the file holds it, in the shared device layout, and widens each weight as the CPU reader does
[ |> template_struct_instance]
class template F32GemmT {
    @template_constant BIAS : bool = false
    @template_constant BF16W : bool = false   //! the weight rows as bf16 pairs a word - the file's bf16 planes read as stored, each widened by its bit shift
    @template_constant WSTORED : bool = false //! a stored member: its stamp names the format (`WQ8`, `WK4`, `WK5`, `WK6` or `WF16`) and sets `WWORDS`, and `WQ4` / `WSC` as the format reads them
    @template_constant WQ8 : bool = false     //! Q8_0 blocks: the quants row-major, an f16 scale a block
    @template_constant WK4 : bool = false     //! Q4_K superblocks in the discrete homes' device layout ...
    @template_constant WK5 : bool = false     //! ... Q5_K ...
    @template_constant WK6 : bool = false     //! ... Q6_K
    @template_constant WF16 : bool = false    //! half floats
    @template_constant WWORDS : bool = false  //! the weight plane is read as words: the bf16 pairs, or a stored member's quants or halves
    @template_constant WQ4 : bool = false     //! a K-quant member: the quant plane as 16-byte words, a 32-wide sub-block each
    @template_constant WSC : bool = false     //! a quant member: the scale plane at binding 4
    @ssbo @binding = 0 @role = "weight" @template_gate = "!WWORDS" w : array<float>
    @ssbo @binding = 0 @role = "weight" @template_gate = WWORDS ww : array<uint>
    @ssbo @binding = 0 @role = "alias" @template_gate = WQ4 ww4 : array<uint4>
    @ssbo @binding = 4 @role = "weight" @template_gate = WSC wsu : array<uint>   //! Q8_0: an f16 scale a block, two a word; K-quant: the device's five-word scale row a superblock
    @ssbo @binding = 1 x : array<float>
    @ssbo @binding = 2 y : array<float>
    @ssbo @binding = 3 @role = "weight" @template_gate = BIAS b : array<float>
    @kargs pa : F32GemmArgs
    @workgroup xs : float[int(F32G_TP * F32G_LD)]
    @workgroup ws : float[int(F32G_TD * F32G_LD)]
    // the bodies spell the F32G_* constants as literals: the MSL emitter reads no module constant

    // stage slot `s` (row s / BK, k s % BK) of the x rows from `p0` at step `kb`; zero past the rows or past n
    def stage_x(p0, kb, s : uint) {
        let row = s / 32u
        let kk = s % 32u
        var v = 0.0
        if (p0 + row < pa.rows && kb + kk < pa.n) {
            v = x[pa.xoff + (p0 + row) * pa.xstride + kb + kk]
        }
        xs[row * 33u + kk] = v
    }

    def stage_w(o0, kb, s : uint) {
        let row = s / 32u
        let kk = s % 32u
        var v = 0.0
        if (o0 + row < pa.d && kb + kk < pa.n) {
            let i = pa.woff + (o0 + row) * pa.wstride + kb + kk
            static_if (BF16W) {
                v = gk_bf16_at(ww[i / 2u], i % 2u != 0u)
            } else {
                static_if (!WWORDS) {
                    v = w[i]
                }
            }
        }
        ws[row * 33u + kk] = v
    }

    //! a stored member's eight weights k = kb + part * 8 .. + 7 of weight row o0 + row, one block's scale and quant words
    //! serving them: w = A q + B as the CPU reader widens the member (a half as its float)
    def stage_w8(o0, kb, row, part : uint) {
        static_if (WSTORED) {
            let at = row * 33u + part * 8u
            if (o0 + row >= pa.d) {
                for (i in range(8)) {
                    ws[at + uint(i)] = 0.0
                }
            } else {
                var e = pa.woff + (o0 + row) * pa.wstride + kb
                if (pa.tcin != 0u) {
                    e = pa.woff + ((kb / pa.tcin) * pa.d + o0 + row) * pa.wstride + kb % pa.tcin
                }
                static_if (WF16) {
                    let h = (e + part * 8u) / 2u
                    for (i in range(4)) {
                        let v = unpackHalf2x16(ww[h + uint(i)])
                        ws[at + uint(i) * 2u] = v.x
                        ws[at + uint(i) * 2u + 1u] = v.y
                    }
                } else {
                    var q : uint2
                    var terms : float4
                    static_if (WQ8) {
                        let blk = e / 32u
                        let d = q40_d_of(wsu[blk / 2u], blk)
                        terms = float4(d, 0.0, d, 0.0)
                        q = uint2(ww[(e + part * 8u) / 4u], ww[(e + part * 8u) / 4u + 1u])
                    }
                    static_if (WK4 || WK5) {
                        let wsb = e / 256u
                        let blk = (e % 256u) / 32u
                        static_if (WK5) {
                            let wv = ww4[wsb * 10u + blk]
                            let qh = ww[wsb * 40u + 32u + blk]
                            q = gk_w8_pick(k5_quad(wv, qh, 0u), k5_quad(wv, qh, 4u), part)
                        } else {
                            let wv = ww4[wsb * 8u + blk]
                            q = gk_w8_pick(blk32_nib_quad(wv, 0u), blk32_nib_quad(wv, 4u), part)
                        }
                        terms = k45_terms_of(wsu[wsb * 5u], wsu[wsb * 5u + 1u + blk / 4u], wsu[wsb * 5u + 3u + blk / 4u], blk)
                    }
                    static_if (WK6) {
                        let wsb = e / 256u
                        let blk = (e % 256u) / 32u
                        let qh = wsb * 12u + 8u + (blk / 4u) * 2u
                        let wv = ww4[wsb * 12u + blk]
                        q = gk_w8_pick(k6_sub_quad(wv, ww4[qh], blk, 0u), k6_sub_quad(wv, ww4[qh + 1u], blk, 4u), part)
                        terms = k6_terms_of(wsu[wsb * 5u + blk / 2u], wsu[wsb * 5u + 4u], blk, 32.0)
                    }
                    let a = part < 2u ? terms.x : terms.z
                    let c = part < 2u ? terms.y : terms.w
                    for (i in range(8)) {
                        ws[at + uint(i)] = a * gk_w8_quant(q.x, q.y, uint(i)) + c
                    }
                }
            }
        }
    }

    def stage(p0, o0, kb, tid : uint) {
        var s = tid
        while (s < 64u * 32u) {
            stage_x(p0, kb, s)
            static_if (!WSTORED) {
                stage_w(o0, kb, s)
            }
            s += 256u
        }
        static_if (WSTORED) {
            stage_w8(o0, kb, tid / 4u, tid % 4u)
        }
    }

    def store(p, o : uint; v : float) {
        if (p < pa.rows && o < pa.d) {
            var out = v
            static_if (BIAS) {
                static_if (WSTORED) {
                    if (pa.boff != 0xFFFFFFFFu) {
                        out += b[pa.boff + o]
                    }
                } else {
                    out += b[pa.boff + o]
                }
            }
            y[pa.yoff + p * pa.ystride + o] = out
        }
    }

    def store4(p, o : uint; v0, v1, v2, v3 : float) {
        store(p, o, v0)
        store(p, o + 1u, v1)
        store(p, o + 2u, v2)
        store(p, o + 3u, v3)
    }

    def f32_gemm_body {
        let tid = gl_LocalInvocationID.x
        let dgroups = max((pa.d + 64u - 1u) / 64u, 1u)
        let p0 = (gl_WorkGroupID.x / dgroups) * 64u
        let o0 = (gl_WorkGroupID.x % dgroups) * 64u
        let tp = (tid / 16u) * 4u
        let to = (tid % 16u) * 4u
        var a00 = 0.0
        var a01 = 0.0
        var a02 = 0.0
        var a03 = 0.0
        var a10 = 0.0
        var a11 = 0.0
        var a12 = 0.0
        var a13 = 0.0
        var a20 = 0.0
        var a21 = 0.0
        var a22 = 0.0
        var a23 = 0.0
        var a30 = 0.0
        var a31 = 0.0
        var a32 = 0.0
        var a33 = 0.0
        var kb = 0u
        while (kb < pa.n) {
            stage(p0, o0, kb, tid)
            barrier()
            var kk = 0u
            while (kk < 32u) {
                let x0 = xs[tp * 33u + kk]
                let x1 = xs[(tp + 1u) * 33u + kk]
                let x2 = xs[(tp + 2u) * 33u + kk]
                let x3 = xs[(tp + 3u) * 33u + kk]
                let w0 = ws[to * 33u + kk]
                let w1 = ws[(to + 1u) * 33u + kk]
                let w2 = ws[(to + 2u) * 33u + kk]
                let w3 = ws[(to + 3u) * 33u + kk]
                a00 = mad(x0, w0, a00)
                a01 = mad(x0, w1, a01)
                a02 = mad(x0, w2, a02)
                a03 = mad(x0, w3, a03)
                a10 = mad(x1, w0, a10)
                a11 = mad(x1, w1, a11)
                a12 = mad(x1, w2, a12)
                a13 = mad(x1, w3, a13)
                a20 = mad(x2, w0, a20)
                a21 = mad(x2, w1, a21)
                a22 = mad(x2, w2, a22)
                a23 = mad(x2, w3, a23)
                a30 = mad(x3, w0, a30)
                a31 = mad(x3, w1, a31)
                a32 = mad(x3, w2, a32)
                a33 = mad(x3, w3, a33)
                kk++
            }
            barrier()
            kb += 32u
        }
        let p = p0 + tp
        let o = o0 + to
        store4(p, o, a00, a01, a02, a03)
        store4(p + 1u, o, a10, a11, a12, a13)
        store4(p + 2u, o, a20, a21, a22, a23)
        store4(p + 3u, o, a30, a31, a32, a33)
    }
}

//! the f32 tile's arguments over [rows x n] -> [rows x dout]: the weight rows at `woff` with a stride of n, the bias row at `boff`, the output rows at `yoff`
def f32_gemm_args(n, dout, rows : int64; woff : int64 = 0l; boff : int64 = 0l; yoff : int64 = 0l) : F32GemmArgs
    => F32GemmArgs(n = uint(n), d = uint(dout), rows = uint(rows), woff = uint(woff), wstride = uint(n), boff = uint(boff), xoff = 0u, xstride = uint(n), yoff = uint(yoff), ystride = uint(dout))

//! the Pocket frame's row GEMV (`GkPkGemv`) over weight rows read as the file holds them - the member `WFMT` names, in the
//! shared device layout - each weight widened as the CPU reader widens it (w = A q + B, a half as its float); a stamp a member
[ |> template_struct_instance]
class template TtsPkGemvStoredT : GkPkGemv {
    override QUAD = false
    @template_constant WFMT : int = 1   //!< the member the weight rows are held in, spelled as its literal: 1 Q8_0, 2 Q4_K, 3 Q5_K, 4 Q6_K, 5 half floats
    @ssbo @binding = 9 @role = "weight" swq : array<uint>      //! the member's quant plane (the halves' own plane), as words
    @ssbo @binding = 9 @role = "alias" swq4 : array<uint4>     //! ... as 16-byte words: a K-quant sub-block each
    @ssbo @binding = 10 @role = "weight" sws : array<uint>     //! its scale plane: Q8_0's f16 a block, two a word; a K-quant's five-word row a superblock

    //! Row `row`'s dot over the staged x, a lane decoding a word of the plane a step: a K-quant lane one word of a sub-block's
    //! quant quad (four low-nibble and four high-nibble weights), the 32 lanes a superblock; a Q8_0 lane four quants, four
    //! blocks a step; a half lane a word's two halves. A row starts on its member's unit and spans whole ones
    [tag_function(spirv_inline)]
    def override row_dot_into(row, lane : uint; var acc : float&) {
        stored_dot_into(row, lane, acc)
    }

    [tag_function(spirv_inline)]
    def stored_dot_into(row, lane : uint; var acc : float&) {
        let e0 = pa.woff + row * pa.stride
        var a = acc
        static_if (WFMT == 5) {
            var j = lane * 2u
            while (j < pa.nin) {
                let v = unpackHalf2x16(swq[(e0 + j) / 2u])
                a += v.x * xs[j] + v.y * xs[j + 1u]
                j += 64u
            }
        } else {
            static_if (WFMT == 1) {
                let w = lane & 7u
                var j = (lane >> 3u) * 32u
                while (j < pa.nin) {
                    let blk = (e0 + j) / 32u
                    let d = q40_d_of(sws[blk / 2u], blk)
                    let q = swq[(e0 + j) / 4u + w]
                    let xb = j + w * 4u
                    a += d * (kv_q8_quant(q, 0) * xs[xb] + kv_q8_quant(q, 1) * xs[xb + 1u] + kv_q8_quant(q, 2) * xs[xb + 2u] + kv_q8_quant(q, 3) * xs[xb + 3u])
                    j += 128u
                }
            } else {
                let blk = lane >> 2u
                let wp = lane & 3u
                var sbe = 0u
                while (sbe < pa.nin) {
                    let wsb = (e0 + sbe) / 256u
                    var lo = uint4(0u)
                    var hi = uint4(0u)
                    var terms = float4(0.0)
                    static_if (WFMT == 4) {
                        let qh = wsb * 12u + 8u + (blk / 4u) * 2u
                        let wv = swq4[wsb * 12u + blk]
                        lo = k6_sub_quad(wv, swq4[qh], blk, 0u)
                        hi = k6_sub_quad(wv, swq4[qh + 1u], blk, 4u)
                        terms = k6_terms_of(sws[wsb * 5u + blk / 2u], sws[wsb * 5u + 4u], blk, 32.0)
                    } else {
                        static_if (WFMT == 3) {
                            let wv = swq4[wsb * 10u + blk]
                            let qh = swq[wsb * 40u + 32u + blk]
                            lo = k5_quad(wv, qh, 0u)
                            hi = k5_quad(wv, qh, 4u)
                        } else {
                            let wv = swq4[wsb * 8u + blk]
                            lo = blk32_nib_quad(wv, 0u)
                            hi = blk32_nib_quad(wv, 4u)
                        }
                        terms = k45_terms_of(sws[wsb * 5u], sws[wsb * 5u + 1u + blk / 4u], sws[wsb * 5u + 3u + blk / 4u], blk)
                    }
                    let ql = gk_quad_word(lo, wp)
                    let qu = gk_quad_word(hi, wp)
                    let xb = sbe + blk * 32u + wp * 4u
                    a += ((terms.x * kv_q8_quant(ql, 0) + terms.y) * xs[xb] + (terms.x * kv_q8_quant(ql, 1) + terms.y) * xs[xb + 1u]
                        + (terms.x * kv_q8_quant(ql, 2) + terms.y) * xs[xb + 2u] + (terms.x * kv_q8_quant(ql, 3) + terms.y) * xs[xb + 3u])
                    a += ((terms.z * kv_q8_quant(qu, 0) + terms.w) * xs[xb + 16u] + (terms.z * kv_q8_quant(qu, 1) + terms.w) * xs[xb + 17u]
                        + (terms.z * kv_q8_quant(qu, 2) + terms.w) * xs[xb + 18u] + (terms.z * kv_q8_quant(qu, 3) + terms.w) * xs[xb + 19u])
                    sbe += 256u
                }
            }
        }
        acc = a
    }
}
