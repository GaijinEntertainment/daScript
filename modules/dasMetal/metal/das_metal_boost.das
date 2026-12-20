options gen2
options indenting = 4

// Host sugar over the das_metal binding (Apple-only — this file requires the C++ module, so
// consumers guard with `require ?das_metal metal/das_metal_boost` + static_if
// builtin_module_exists(das_metal)). v1 covers what the behavioral gate needs: scoped device
// access, the source->pipeline chain with intermediate handles released, a one-line 1D dispatch,
// and the leak assert.

module das_metal_boost shared public

require das_metal public
require math
require daslib/fio

//! upload a das array into a fresh shared-memory MTLBuffer
def public buf_upload(dev; arr : array<auto(TT)>) : auto {
    var buf = metal_new_buffer(dev, uint64(long_length(arr)) * uint64(typeinfo sizeof(arr[0])))
    buf_store(buf, arr)
    return buf
}

//! a das array's elements into an existing shared-memory MTLBuffer
def public buf_store(buf; arr : array<auto(TT)>) {
    var p = unsafe(reinterpret<TT -const?>(metal_buffer_contents(buf)))
    for (k in range(length(arr))) {
        unsafe(p[k]) = arr[k]
    }
}

//! a fresh shared-memory MTLBuffer holding `nn` copies of `value` (zero-fill or sentinel-fill)
def public buf_fill(dev; nn : int; value : auto(TT)) : auto {
    var buf = metal_new_buffer(dev, uint64(nn) * uint64(typeinfo sizeof(value)))
    var p = unsafe(reinterpret<TT -const?>(metal_buffer_contents(buf)))
    for (k in range(nn)) {
        unsafe(p[k]) = value
    }
    return buf
}

//! copy `nn` elements of a shared-memory MTLBuffer into a fresh das array (`t` fixes TT; the
//! parameter position appends const to TT, so every use strips it back with -const)
[unused_argument(t)]
def public buf_download(buf; nn : int; t : type<auto(TT)>) : array<TT -const> {
    var p = unsafe(reinterpret<TT -const?>(metal_buffer_contents(buf)))
    var res : array<TT -const>
    res |> reserve(nn)   //! a read past the unreserved limit asks first
    res |> resize(nn)
    for (k in range(nn)) {
        res[k] = unsafe(p[k])
    }
    return <- res
}

//! Scoped system-default device: creates, invokes, releases. `dev` is null when the box has no
//! Metal device — the block decides whether that is a skip or a failure.
def public with_metal_device(blk : block<(dev : MetalDevice?) : void>) {
    let dev = metal_create_system_default_device()
    invoke(blk, dev)
    if (dev != null) {
        metal_release(dev)
    }
}

//! MSL source -> compute pipeline (library and function handles released on the way; the pipeline
//! keeps what it needs). Returns null with `error` filled on any failure — including an entry
//! point missing from a successfully compiled library.
def public pipeline_from_source(dev : MetalDevice?; source, entry : string; fastmath : bool; var error : string&) : MetalComputePipeline? {
    let lib = metal_new_library_from_source(dev, source, fastmath, error)
    if (lib == null) {
        return null
    }
    let fn = metal_new_function(lib, entry)
    if (fn == null) {
        metal_release(lib)
        error = "kernel entry point `{entry}` not found in compiled library"
        return null
    }
    var pso = metal_new_compute_pipeline(dev, fn, error)
    metal_release(fn)
    metal_release(lib)
    return pso
}

//! One 1D dispatch: encode pipeline + buffers (bound to [[buffer(0..N-1)]] in array order),
//! dispatch ceil(threads/threads_per_group) threadgroups, commit, wait. Returns false with
//! `error` filled when the command buffer reports a GPU-side failure.
def public run_compute_1d(queue : MetalCommandQueue?; pso : MetalComputePipeline?; buffers : array<MetalBuffer?>; threads, threads_per_group : uint; var error : string&; tgmem : uint64 = 0ul;
                          kargs : void? = null; kargs_len : uint64 = 0ul; kargs_slot : int = -1) : bool {
    let cb = metal_new_command_buffer(queue)
    let enc = metal_new_compute_encoder(cb)
    metal_set_pipeline(enc, pso)
    for (buf, index in buffers, range(length(buffers))) {
        metal_set_buffer(enc, buf, 0ul, index)
    }
    if (kargs != null && kargs_slot >= 0) {
        metal_set_bytes(enc, kargs, kargs_len, kargs_slot)
    }
    if (tgmem > 0ul) {
        metal_set_threadgroup_memory_length(enc, tgmem, 0)
    }
    let groups = (threads + threads_per_group - 1u) / threads_per_group
    metal_dispatch_threadgroups(enc, uint3(groups, 1u, 1u), uint3(threads_per_group, 1u, 1u))
    metal_end_encoding(enc)
    metal_commit(cb)
    metal_wait_until_completed(cb)
    error = metal_command_buffer_error(cb)
    metal_release(enc)
    metal_release(cb)
    return empty(error)
}

//! run_compute_1d with a kargs STRUCT bound inline at `kargs_slot` — the host twin of the
//! emitter's `@uniform ka : KArgs`. One bind for the whole struct; das and MSL agree byte for
//! byte because kargs fields are 4-byte scalars.
def public run_compute_1d_kargs(queue : MetalCommandQueue?; pso : MetalComputePipeline?; buffers : array<MetalBuffer?>;
                                var ka : auto(KA); kargs_slot : int; threads, threads_per_group : uint;
                                var error : string&; tgmem : uint64 = 0ul) : bool {
    return run_compute_1d(queue, pso, buffers, threads, threads_per_group, error, tgmem,
        unsafe(addr<void?>(ka)), uint64(typeinfo sizeof(type<KA>)), kargs_slot)
}

//! The leak gate: call at the end of every tests/metal file — Metal objects are invisible to all
//! six das leak detectors, so the shim-side counter is the only witness.
def public assert_no_metal_leaks {
    let live = metal_live_object_count()
    if (live != 0l) {
        panic("metal_live_object_count() == {live} - every handle must be metal_release()d\n{metal_live_object_report()}")
    }
}

//! The failing-gate companion: logs the per-creation-site live-object report when the count is
//! non-zero, then returns the count — `t |> equal(metal_log_leaks_if_any(), 0l)` keeps a dastest
//! leak gate one line while a red run names its leaks.
def public metal_log_leaks_if_any : int64 {
    let live = metal_live_object_count()
    if (live != 0l) {
        to_log(LOG_ERROR, "metal live objects:\n{metal_live_object_report()}")
    }
    return live
}

// ===== host perf plumbing (Phase 5) =====

//! Pipeline cache: source-text compiles are the dominant per-pipeline cost, so a driver that
//! dispatches the same kernels every call keeps them here. Keyed by entry + fastmath + source
//! (the source participates so two kernels sharing an entry name cannot collide). Drain releases
//! everything — the cache owns its pipelines.
struct public MetalPipelineCache {
    @scratch cache : table<string; MetalComputePipeline?>   // compile-once PSO residency; steady-state [] is a hit
}

def public pipeline_cached(var pc : MetalPipelineCache; dev : MetalDevice?; source, entry : string; fastmath : bool; var error : string&) : MetalComputePipeline? {
    let key = "{entry}|{fastmath}|{source}"
    if (key_exists(pc.cache, key)) {
        return pc.cache[key]
    }
    var pso = pipeline_from_source(dev, source, entry, fastmath, error)
    if (pso != null) {
        pc.cache[key] = pso
    }
    return pso
}

def public cache_drain(var pc : MetalPipelineCache) {
    for (pso in values(pc.cache)) {
        if (pso != null) {
            metal_release(pso)
        }
        pso = null                  // handle values must not be finalized by the table delete
    }
    unsafe {
        delete pc.cache
    }
}

//! Buffer pool: size-bucketed free lists over metal_new_buffer (buckets are the next power of
//! two, so `bytes` at release must equal `bytes` at acquire for the buffer to re-file into its
//! bucket — deterministic for fixed-shape drivers). Acquired buffers stay owned by the caller
//! until released back; drain frees the free lists only.
struct public MetalBufferPool {
    @pool free_bufs : table<uint64; array<MetalBuffer?>>   // size-bucketed free lists; recycle is the design
}

//! The buffer size a pool acquire of `bytes` allocates: the next
//! power of two, 256 at least.
def public pool_bucket(bytes : uint64) : uint64 {
    var b = 256ul                   // floor keeps tiny uniforms from fragmenting buckets
    while (b < bytes) {
        b *= 2ul
    }
    return b
}

def private pool_acquire_common(var pool : MetalBufferPool; dev : MetalDevice?; bytes : uint64; untracked : bool) : MetalBuffer? {
    let bucket = pool_bucket(bytes)
    var lst & = unsafe(pool.free_bufs[bucket])
    if (!empty(lst)) {
        var buf = lst[length(lst) - 1]
        lst |> pop()
        return buf
    }
    var nb = untracked ? metal_new_buffer_untracked(dev, bucket) : metal_new_buffer(dev, bucket)
    if (nb == null) {
        panic("pool_acquire{untracked ? "_untracked" : ""}: buffer allocation failed ({bucket} bytes) - the failure names itself here, not at a later bind")
    }
    return nb
}

def public pool_acquire(var pool : MetalBufferPool; dev : MetalDevice?; bytes : uint64) : MetalBuffer? => pool_acquire_common(pool, dev, bytes, false)

//! The UNTRACKED-pool twin, for GPU-read-only pool data the CPU fills before commit (uniforms,
//! lookup tables): skips the command-buffer scheduler's per-resource hazard analysis. Keep a
//! SEPARATE MetalBufferPool for these — tracked and untracked buffers must not mix in one pool.
def public pool_acquire_untracked(var pool : MetalBufferPool; dev : MetalDevice?; bytes : uint64) : MetalBuffer? => pool_acquire_common(pool, dev, bytes, true)

def public pool_release(var pool : MetalBufferPool; var buf : MetalBuffer?; bytes : uint64) {
    if (buf == null) {
        panic("pool_release: null buffer - a null in a free list surfaces later as an unrelated null bind")
    }
    pool.free_bufs[pool_bucket(bytes)] |> push(buf)
}

def public pool_drain(var pool : MetalBufferPool) {
    for (lst in values(pool.free_bufs)) {
        for (buf in lst) {
            metal_release(buf)
        }
        lst |> clear()              // handles were released above — empty lists finalize safely
    }
    unsafe {
        delete pool.free_bufs
    }
}

let private SETTLE_MS = 100u
let private SETTLE_BYTES = 16ul * 1024ul * 1024ul
let private SETTLE_READS = 30

//! The process footprint (`metal_process_footprint`) once the device
//! has landed the frees a release defers: read until two
//! reads 100 ms apart differ by under 16 MB, at most 3 s.
def public metal_footprint_settled() : uint64 {
    var prev = metal_process_footprint()
    for (_r in range(SETTLE_READS)) {
        sleep(SETTLE_MS)
        let now = metal_process_footprint()
        let moved = now > prev ? now - prev : prev - now
        prev = now
        return now if (moved < SETTLE_BYTES)
    }
    return prev
}

//! One command buffer + one compute encoder around `blk`: encode any number of set_pipeline /
//! set_buffer / dispatch calls, then end + commit + wait once. Metal's default hazard tracking
//! orders same-buffer dispatches within the encoder. Returns false with `error` filled when the
//! command buffer reports a GPU-side failure.
def public with_compute_encoder(queue : MetalCommandQueue?; var error : string&; blk : block<(enc : MetalComputeEncoder?) : void>) : bool {
    var gpu_ms = 0.0lf
    return with_compute_encoder_timed(queue, error, gpu_ms, blk)
}

//! The timed twin: `gpu_ms` gets the command buffer's GPU execution time (GPUEndTime −
//! GPUStartTime, milliseconds) — the honest GPU-busy number, as opposed to the host wall time
//! around commit+wait which folds in scheduling and readback.
def public with_compute_encoder_timed(queue : MetalCommandQueue?; var error : string&; var gpu_ms : double&; blk : block<(enc : MetalComputeEncoder?) : void>) : bool {
    var encode_ms = 0.0lf
    return with_compute_encoder_timed(queue, error, gpu_ms, encode_ms, blk)
}

//! The submission-split trace: when armed, every timed submission logs its command buffer's
//! full timestamp split — drv (kernelStart→kernelEnd: the kernel-side driver window, where the
//! tracked-set residency pass and page re-wiring live), queue (kernelEnd→GPUStart) and gpu
//! (GPUStart→GPUEnd). The post-CPU-window residency ramp shows up ONLY in drv, so this is the
//! instrument that tells set collection from execution cost. Off = one bool test per submission.
var public metal_submit_trace = false

[cold_path]   // the trace flag's opt-in leg
def public submit_trace_log(cb : MetalCommandBuffer?; gpu_ms, encode_ms : double) {
    let ks = metal_command_buffer_kernel_start_time(cb)
    let ke = metal_command_buffer_kernel_end_time(cb)
    let gs = metal_command_buffer_gpu_start_time(cb)
    to_log(LOG_INFO, "metal submit: drv {(ke - ks) * 1000.0lf} ms, queue {(gs - ke) * 1000.0lf} ms, gpu {gpu_ms} ms, encode {encode_ms} ms\n")
}

//! The 4-out twin: also reports the host-side ENCODE time — the CPU cost of building the command
//! buffer, measured from block entry through end_encoding (captured just before commit) — for the
//! encode-CPU vs GPU-window split. The metal_commit hand-off itself falls in neither number.
def public with_compute_encoder_timed(queue : MetalCommandQueue?; var error : string&; var gpu_ms : double&; var encode_ms : double&; blk : block<(enc : MetalComputeEncoder?) : void>) : bool =>
    with_compute_encoder_timed(queue, error, gpu_ms, encode_ms, false, blk)

//! The concurrent-dispatch twin: `concurrent` opens the encoder with concurrent dispatch, where the caller
//! sequences its own hazards.
def public with_compute_encoder_timed(queue : MetalCommandQueue?; var error : string&; var gpu_ms : double&; var encode_ms : double&; concurrent : bool; blk : block<(enc : MetalComputeEncoder?) : void>) : bool {
    let cb = metal_new_command_buffer(queue)
    let enc = concurrent ? metal_new_compute_encoder_concurrent(cb) : metal_new_compute_encoder(cb)
    let ts_enc = ref_time_ticks()
    invoke(blk, enc)
    metal_end_encoding(enc)
    encode_ms = double(get_time_nsec(ts_enc)) / 1000000.0lf
    metal_commit(cb)
    metal_wait_until_completed(cb)
    error = metal_command_buffer_error(cb)
    gpu_ms = (metal_command_buffer_gpu_end_time(cb) - metal_command_buffer_gpu_start_time(cb)) * 1000.0lf
    if (metal_submit_trace) {
        submit_trace_log(cb, gpu_ms, encode_ms)
    }
    metal_release(enc)
    metal_release(cb)
    return empty(error)
}
