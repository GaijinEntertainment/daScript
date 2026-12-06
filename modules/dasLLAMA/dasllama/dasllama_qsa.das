options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_qsa shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common
require dasllama/dasllama_math
require dasllama/dasllama_par
require dasllama/dasllama_convert   // cvt_f32_to_f16 / cvt_f16_to_f32 - the indexer rows pass through half floats
require math

require daslib/sort_boost   // nth_element: the keep-th largest score

def private qsa_through_f16(var s : Session; var dst : float?; src : float const?; n : int64) {
    unsafe {
        cvt_f32_to_f16(addr(s.qsa_half_row[0]), src, n)
        cvt_f16_to_f32(dst, addr<uint16 const?>(s.qsa_half_row[0]), n)
    }
}

def private qsa_rope(c : Config; t : Model; var v : float?; pos, n : int64) {
    let rot = c.rope_dim > 0l ? c.rope_dim : c.head_size
    let has_ff = !empty(t.rope_freqs)
    unsafe {
        let ffp = has_ff ? addr<float const?>(t.rope_freqs[0]) : null
        rope_scaled_neox_part(v, pos, c.indexer_head_size, rot, n, c.rope_freq_base, c.rope_freq_scale, has_ff, ffp, c.rope_mscale)
    }
}

//! block `b`'s pooled key of layer `l` left in `kbuf`: the mean of the block's raw keys at `raw` (a key after a key), normed
//! under the layer's gain, rotated at the block's first position
[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def private qsa_pool_core(t : Model; var kbuf : array<float>; l, b : int64; raw : float const?) {
    let c = t.config
    let hs = c.indexer_head_size
    let ratio = c.indexer_ratio
    unsafe {
        var kp = addr(kbuf[0])
        for (i in range64(hs)) {
            kp[i] = 0.0
        }
        for (m in range64(ratio)) {
            axpy(kp, raw + m * hs, 1.0, hs)
        }
        let inv = 1.0 / float(ratio)
        for (i in range64(hs)) {
            kp[i] *= inv
        }
        rms_batch(kbuf, kbuf, t, t.idx_kn_offs[l], hs, 1l)
        qsa_rope(c, t, kp, b * ratio, hs)
    }
}

[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def private qsa_pool_block(t : Model; var s : Session; l, slot, b : int64) {
    let c = t.config
    let hs = c.indexer_head_size
    unsafe {
        qsa_pool_core(t, s.qsa_k, l, b, addr<float const?>(s.qsa_raw[(slot * s.qsa_seq + b * c.indexer_ratio) * hs]))
        qsa_through_f16(s, addr(s.qsa_pool[(slot * s.qsa_blocks + b) * hs]), addr<float const?>(s.qsa_k[0]), hs)
    }
}

var private @scratch g_qsa_members : array<float>   //!< a block's raw keys widened for `qsa_pool_halves`
var private @scratch g_qsa_kbuf : array<float>      //!< ... and its pooled key

//! Block `b`'s pooled key of layer `l` as halves into `dst`, off the block's raw keys as a device plane stores them (`raw`,
//! a key after a key, halves): the pool a home runs on the host where its planes are host-visible memory
[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def qsa_pool_halves(t : Model; l, b : int64; raw : uint16 const?; var dst : uint16?) {
    let c = t.config
    let hs = c.indexer_head_size
    g_qsa_members |> resize(c.indexer_ratio * hs)
    g_qsa_kbuf |> resize(hs)
    unsafe {
        cvt_f16_to_f32(addr(g_qsa_members[0]), raw, c.indexer_ratio * hs)
        qsa_pool_core(t, g_qsa_kbuf, l, b, addr<float const?>(g_qsa_members[0]))
        cvt_f32_to_f16(dst, addr<float const?>(g_qsa_kbuf[0]), hs)
    }
}

[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def private qsa_put_key(t : Model; var s : Session; l, slot, pos : int64; kp : float const?) {
    let c = t.config
    let hs = c.indexer_head_size
    if (pos >= s.qsa_seq) {
        panic("dasLLAMA: the indexer's rows hold {s.qsa_seq} positions, position {pos} is past them")
    }
    qsa_through_f16(s, unsafe(addr(s.qsa_raw[(slot * s.qsa_seq + pos) * hs])), kp, hs)
    if (pos <= s.qsa_rows[slot] || slot >= s.qsa_trunk) {   //! the draft head's rows are best effort, like its K/V rows: a row it skipped keeps a stale key
        s.qsa_rows[slot] = pos + 1l
    }
    if ((pos + 1l) % c.indexer_ratio == 0l && s.qsa_rows[slot] == pos + 1l) {
        qsa_pool_block(t, s, l, slot, pos / c.indexer_ratio)
    }
}

//! the cells the query `qp` at `pos` picks, listed in `s.qsa_cells` in position order; returns their count
[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def private qsa_pick(t : Model; var s : Session; slot, pos : int64; qp : float const?) : int64 {
    let c = t.config
    let hs = c.indexer_head_size
    let ratio = c.indexer_ratio
    let seen = (pos + 1l) / ratio
    let keep = c.indexer_top_k / ratio
    if (s.qsa_rows[slot] < pos + 1l) {
        panic("dasLLAMA: the indexer's rows of this session end at position {s.qsa_rows[slot]}, the query sits at {pos} - a context taken over from another session or a file carries no indexer rows")
    }
    let wscale = 1.0 / sqrt(float(hs))
    unsafe {
        var sc = addr(s.qsa_score[0])
        var tmp = addr(s.qsa_select_scores[0])
        let pool = addr<float const?>(s.qsa_pool[slot * s.qsa_blocks * hs])
        for (b in range64(seen)) {
            var acc = 0.0
            for (h in range64(c.indexer_n_head)) {
                acc += max(dot(qp + h * hs, pool + b * hs, hs), 0.0)
            }
            sc[b] = acc * wscale
            tmp[b] = sc[b]
        }
        var ranked <- temp_array(tmp, seen, type<float>)   // the selection reorders its copy of the scores
        nth_element(ranked, int(seen - keep))
        let bar = tmp[seen - keep]
        var above = 0l
        for (b in range64(seen)) {
            if (sc[b] > bar) {
                above++
            }
        }
        var at_bar = keep - above
        var n = 0l
        for (b in range64(seen)) {
            let take = sc[b] > bar || (sc[b] == bar && at_bar > 0l)
            if (!take) {
                continue
            }
            if (sc[b] == bar) {
                at_bar--
            }
            for (m in range64(ratio)) {
                s.qsa_cells[n] = b * ratio + m
                n++
            }
        }
        for (cell in range64(seen * ratio, pos + 1l)) {
            s.qsa_cells[n] = cell
            n++
        }
        return n
    }
}

//! one query row attends to the `n` cells of `s.qsa_cells` alone: `qrow` its roped heads, `orow` the heads' outputs
[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def private qsa_attend(var s : Session; kcl, vcl : uint8 const?; n, head_size, kv_dim, n_heads, kv_mul : int64; scale : float;
                       qrow : float const?; var orow : float?) {
    let kdt = s.kv_dtype_k
    let vdt = s.kv_dtype_v
    unsafe {
        var kf = addr(s.qsa_kf[0])
        var vf = addr(s.qsa_vf[0])
        var att = addr(s.qsa_att[0])
        let width = long_length(s.qsa_cells)
        for (g in range64(n_heads / kv_mul)) {
            for (i in range64(n)) {
                let row = kv_phys_row(s, s.qsa_cells[i])
                kv_load_row(kcl, kdt, kv_dim, row, g * head_size, head_size, kf + i * head_size)
                kv_load_row(vcl, vdt, kv_dim, row, g * head_size, head_size, vf + i * head_size)
            }
            let lanes = min(int(kv_mul), lanes_for_work(2l * n * head_size * kv_mul, g_gemv_lane_cap))
            maybe_parallel_for(0, int(kv_mul), lanes) $(rb, re) {
                unsafe {
                    for (m in range(rb, re)) {
                        let hh = g * kv_mul + int64(m)
                        var arow = att + hh * width
                        for (i in range64(n)) {
                            arow[i] = dot(qrow + hh * head_size, kf + i * head_size, head_size) * scale
                        }
                        softmax(arow, n)
                        var o = orow + hh * head_size
                        for (i in range64(head_size)) {
                            o[i] = 0.0
                        }
                        for (i in range64(n)) {
                            axpy(o, vf + i * head_size, arow[i], head_size)
                        }
                    }
                }
            }
        }
    }
}

var private @scratch g_qsa_runs : array<KVRun>

//! page rows [j0, j1) of a pool's indexer plane - a position after a position, a key a slot - between `page` and the scratch
//! `keys`, which holds positions [p0, p0 + n) a slot after a slot
def private qsa_page_rows(var page : uint8?; var keys : uint16?; j0, j1, p0, n, slots, hs : int64; to_page : bool) {
    for (j in range64(j0, j1)) {
        for (slot in range64(slots)) {
            unsafe {
                var at_page = reinterpret<void?>(page + ((j - j0) * slots + slot) * hs * 2l)
                var at_keys = reinterpret<void?>(keys + (slot * n + j - p0) * hs)
                if (to_page) {
                    memcpy(at_page, at_keys, hs * 2l)
                } else {
                    memcpy(at_keys, at_page, hs * 2l)
                }
            }
        }
    }
}

//! Positions [p0, p1) of `host`'s raw indexer keys into the scratch `keys` (a slot after a slot, halves), or out of it under
//! `land`: a flat session's own rows, or a paged one's plane of its pool
def qsa_host_keys(t : Model; var host : Session; p0, p1 : int64; var keys : uint16?; land : bool) {
    let c = t.config
    if (host.kv_pool == null) {
        if (land) {
            qsa_host_rows_in(t, host, p0, p1, keys)
        } else {
            qsa_host_rows_out(c, host, p0, p1, keys)
        }
        return
    }
    var pool & = unsafe(*host.kv_pool)
    let pr = pool.page_rows
    let qb = kv_pool_qsa_blob(pool)
    let kb = pool.krow_bytes[qb]
    g_qsa_runs |> resize((p1 - p0 + pr - 1l) / pr + 1l)
    let nruns = kv_runs(host, p0, p1, g_qsa_runs)
    for (i in range64(nruns)) {
        let run = g_qsa_runs[i]
        var page = unsafe(addr(pool.kblobs[qb][run.row0 * kb]))
        qsa_page_rows(page, keys, run.j0, run.j1, p0, p1 - p0, qsa_slot_count(c), c.indexer_head_size, land)
    }
}

[cold_path]
//! whether the session holds its own indexer rows of every trunk slot through position `hi`
def qsa_host_rows_hold(s : Session; hi : int64) : bool {
    return false if (empty(s.qsa_rows) || hi > s.qsa_seq)
    for (slot in range64(s.qsa_trunk)) {
        return false if (s.qsa_rows[slot] < hi)
    }
    return true
}

//! the session's raw keys of positions [lo, hi) into `keys` as halves, a slot after a slot (`[slot][hi - lo][key width]`)
def qsa_host_rows_out(c : Config; s : Session; lo, hi : int64; var keys : uint16?) {
    let hs = c.indexer_head_size
    let n = hi - lo
    for (slot in range64(long_length(s.qsa_rows))) {
        unsafe {
            cvt_f32_to_f16(keys + slot * n * hs, addr<float const?>(s.qsa_raw[(slot * s.qsa_seq + lo) * hs]), n * hs)
        }
    }
}

//! raw keys of positions [lo, hi) landed in the session from `keys` (`qsa_host_rows_out`'s layout): the rows marked the
//! session's own where they join what it holds, and the blocks they complete pooled
[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def qsa_host_rows_in(t : Model; var s : Session; lo, hi : int64; keys : uint16 const?) {
    let c = t.config
    let hs = c.indexer_head_size
    let n = hi - lo
    if (hi > s.qsa_seq) {
        panic("dasLLAMA: the indexer's rows hold {s.qsa_seq} positions, position {hi - 1l} is past them")
    }
    for (l in range64(long_length(s.qsa_slot))) {
        let slot = s.qsa_slot[l]
        continue if (slot < 0l)
        unsafe {
            cvt_f16_to_f32(addr(s.qsa_raw[(slot * s.qsa_seq + lo) * hs]), keys + slot * n * hs, n * hs)
        }
        continue if (lo > s.qsa_rows[slot] && slot < s.qsa_trunk)
        s.qsa_rows[slot] = max(s.qsa_rows[slot], hi)
        for (b in range64(lo / c.indexer_ratio, hi / c.indexer_ratio)) {
            qsa_pool_block(t, s, l, slot, b)
        }
    }
}

//! layer `l`'s f32 projection rows are in the model: an image of a GPU home holds them as that home's halves alone
def private qsa_host_proj_or_panic(t : Model; l : int64) {
    if (t.idx_k_offs[l] < 0l) {
        panic("dasLLAMA: an indexer layer runs on the CPU rails of a model whose image holds the indexer's projection rows as its GPU home's halves alone - the home serves the layer, or the load is the CPU home's")
    }
}

def private qsa_rows_absent_panic {
    panic("dasLLAMA: an indexer layer runs on a session that holds no indexer rows - a paged host cache serves no indexer model; start the server flat (--flat) or serve the model on the device")
}

//! the token's key off `s.xb` into the rows; past the dense rows its picks attend from `s.q` into `s.xb` - false = every key
[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def qsa_decode(t : Model; var s : Session; l, pos : int64; kcl, vcl : uint8 const?; head_size, kv_dim, n_heads, kv_mul : int64;
               scale : float) : bool {
    let c = t.config
    let hs = c.indexer_head_size
    if (empty(s.qsa_slot)) {
        qsa_rows_absent_panic()
    }
    let slot = s.qsa_slot[l]
    qsa_host_proj_or_panic(t, l)
    mm_fblob(s.qsa_k, t, t.idx_k_offs[l], s.xb, c.dim, hs)
    qsa_put_key(t, s, l, slot, pos, unsafe(addr<float const?>(s.qsa_k[0])))
    if (pos < qsa_dense_rows(c)) return false
    let qw = c.indexer_n_head * hs
    mm_fblob(s.qsa_q, t, t.idx_q_offs[l], s.xb, c.dim, qw)
    rms_batch(s.qsa_q, s.qsa_q, t, t.idx_qn_offs[l], hs, c.indexer_n_head)
    unsafe {
        qsa_rope(c, t, addr(s.qsa_q[0]), pos, qw)
        let n = qsa_pick(t, s, slot, pos, addr<float const?>(s.qsa_q[0]))
        qsa_attend(s, kcl, vcl, n, head_size, kv_dim, n_heads, kv_mul, scale, addr<float const?>(s.q[0]), addr(s.xb[0]))
    }
    return true
}

//! the window's keys off `s.xb_b` into the rows, its queries past the dense rows into `s.qsa_q_b`; returns the leading dense rows
[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def qsa_window_keys(t : Model; var s : Session; l, npos, start_pos : int64) : int64 {
    let c = t.config
    let hs = c.indexer_head_size
    let qw = c.indexer_n_head * hs
    if (empty(s.qsa_slot)) {
        qsa_rows_absent_panic()
    }
    let slot = s.qsa_slot[l]
    qsa_host_proj_or_panic(t, l)
    mm_fblob_b(s.qsa_k_b, t, t.idx_k_offs[l], s.xb_b, c.dim, hs, npos)
    for (p in range64(npos)) {
        qsa_put_key(t, s, l, slot, start_pos + p, unsafe(addr<float const?>(s.qsa_k_b[p * hs])))
    }
    let dense = clamp(qsa_dense_rows(c) - start_pos, 0l, npos)
    if (dense < npos) {
        mm_fblob_b(s.qsa_q_b, t, t.idx_q_offs[l], s.xb_b, c.dim, qw, npos)
        rms_batch(s.qsa_q_b, s.qsa_q_b, t, t.idx_qn_offs[l], hs, npos * c.indexer_n_head)
        for (p in range64(dense, npos)) {
            qsa_rope(c, t, unsafe(addr(s.qsa_q_b[p * qw])), start_pos + p, qw)
        }
    }
    return dense
}

//! the window's rows from `dense` on attend to their picks: `s.q_b` the roped heads, `s.xb_b` the outputs
[arch(at = "../ARCHITECTURE_ENGINE.md#qsa")]
def qsa_window_attend(t : Model; var s : Session; l, dense, npos, start_pos : int64; kcl, vcl : uint8 const?;
                      head_size, kv_dim, n_heads, kv_mul : int64; scale : float) {
    let c = t.config
    let qw = c.indexer_n_head * c.indexer_head_size
    let qd = n_heads * head_size
    let slot = s.qsa_slot[l]
    unsafe {
        for (p in range64(dense, npos)) {
            let n = qsa_pick(t, s, slot, start_pos + p, addr<float const?>(s.qsa_q_b[p * qw]))
            qsa_attend(s, kcl, vcl, n, head_size, kv_dim, n_heads, kv_mul, scale, addr<float const?>(s.q_b[p * qd]), addr(s.xb_b[p * qd]))
        }
    }
}
