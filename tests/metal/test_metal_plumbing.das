options gen2
options indenting = 4

// Phase-5 host plumbing gate: the pipeline cache compiles a source once (second lookup allocates
// no new Metal objects), the buffer pool reuses released buffers (re-acquire allocates nothing),
// and with_compute_encoder batches several dispatches into one synchronous submit (default hazard
// tracking orders same-buffer dispatches). The live-object counter is the observable for both
// caching claims — Metal objects are invisible to every das leak detector.

require dastest/testing_boost public
require metal/msl_shader
require _metal_common  // nolint:STYLE030,LINT019 — used only inside the Apple static_if half; off-Apple lint sees the branch compiled out
require daslib/fio   // nolint:STYLE030,LINT019 — the use sites sit in the das_metal static_if half; the linux lint flavor sees the require as unused
require daslib/strings_boost

let N = 64
let TPG = 32u

class IncKernel {
    @ssbo @binding = 0 dat : array<uint>

    [metal_kernel(name="plumb_inc_msl"), marker(no_coverage)]
    def plumb_inc {
        let i = gl_GlobalInvocationID.x
        dat[i]++
    }
}

//! `dispatches` increments in ONE submit - on the default encoder the hazard tracking orders them, on the
//! concurrent one the caller owns the hazards (none here); every element reads k + `times` after it, and
//! both time windows are reported.
def private inc_leg(t : T?; queue; pso1; ba; pu; dispatches : int; concurrent : bool; times : uint) {
    let tag = concurrent ? "concurrent" : "tracked"
    var derr : string
    var gpu_ms = 0.0lf
    var enc_ms = 0.0lf
    let ran = with_compute_encoder_timed(queue, derr, gpu_ms, enc_ms, concurrent) $(enc) {
        metal_set_pipeline(enc, pso1)
        metal_set_buffer(enc, ba, 0ul, 0)
        for (_d in range(dispatches)) {
            metal_dispatch_threadgroups(enc, uint3(uint(N) / TPG, 1u, 1u), uint3(TPG, 1u, 1u))
        }
    }
    t |> success(ran, "with_compute_encoder_timed ({tag}): {derr}")
    t |> success(gpu_ms > 0.0lf && enc_ms > 0.0lf, "the {tag} submit reports its GPU and encode windows: gpu={gpu_ms} ms, encode={enc_ms} ms")
    var bad = 0
    for (k in range(N)) {
        if (unsafe(pu[k]) != uint(k) + times) {
            bad++
        }
    }
    t |> equal(bad, 0, "{tag}: every element incremented {times} times")
}

[test(description = "The pipeline cache, buffer pool and multi-dispatch encoder work together.")]
def test_host_plumbing(t : T?) {
    t |> run("pipeline cache + buffer pool + multi-dispatch encoder") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_device() $(dev : MetalDevice?) {
                if (dev == null) {
                    feint("no Metal device on this box; plumbing checks skipped\n")
                    return
                }
                let base = metal_live_object_count()    // the device handle itself

                // pipeline cache: two lookups, one compile — the second adds no objects
                var pc : MetalPipelineCache
                var perr : string
                var pso1 = pipeline_cached(pc, dev, plumb_inc_msl, plumb_inc_msl_entry, plumb_inc_msl_fastmath, perr)
                t |> success(pso1 != null, "pipeline_cached compiles: {perr}")
                let after_first = metal_live_object_count()
                var pso2 = pipeline_cached(pc, dev, plumb_inc_msl, plumb_inc_msl_entry, plumb_inc_msl_fastmath, perr)
                t |> success(pso2 != null, "pipeline_cached hits")
                t |> equal(metal_live_object_count(), after_first)      // hit allocated nothing

                // buffer pool: acquire two, release both, re-acquire — no new allocations
                var pool : MetalBufferPool
                var ba = pool_acquire(pool, dev, uint64(N * 4))
                var bb = pool_acquire(pool, dev, uint64(N * 4))
                let after_bufs = metal_live_object_count()
                pool_release(pool, ba, uint64(N * 4))
                pool_release(pool, bb, uint64(N * 4))
                ba = pool_acquire(pool, dev, uint64(N * 4))
                bb = pool_acquire(pool, dev, uint64(N * 4))
                t |> equal(metal_live_object_count(), after_bufs)       // both reused from the pool
                // the untracked twin: its own pool, the same recycle
                var upool : MetalBufferPool
                var bu = pool_acquire_untracked(upool, dev, uint64(N * 4))
                t |> success(bu != null, "pool_acquire_untracked hands out a buffer")
                let after_untracked = metal_live_object_count()
                pool_release(upool, bu, uint64(N * 4))
                bu = pool_acquire_untracked(upool, dev, uint64(N * 4))
                t |> equal(metal_live_object_count(), after_untracked)  // reused from its own pool

                var pu = unsafe(reinterpret<uint?>(metal_buffer_contents(ba)))
                for (k in range(N)) {
                    unsafe(pu[k]) = uint(k)
                }
                var queue = metal_new_command_queue(dev)
                inc_leg(t, queue, pso1, ba, pu, 3, false, 3u)
                for (iteration in range(16)) {
                    inc_leg(t, queue, pso1, ba, pu, 1, true, uint(iteration) + 4u)
                }

                // teardown: caller releases what it holds, drains give the rest back
                pool_release(pool, ba, uint64(N * 4))
                pool_release(pool, bb, uint64(N * 4))
                pool_drain(pool)
                pool_release(upool, bu, uint64(N * 4))
                pool_drain(upool)
                cache_drain(pc)
                metal_release(queue)
                t |> equal(metal_live_object_count(), base)
            }
            t |> equal(metal_live_object_count(), 0l)
        } else {
            feint("das_metal is not built on this platform; nothing to check\n")
        }
    }
}

[test(description = "The residency heartbeat arms, witnesses and unregisters on release, and the submit trace branch runs.")]
def test_residency_heartbeat(t : T?) {
    t |> run("residency heartbeat: arm, witness, unregister-on-release; submit trace branch") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_device() $(dev : MetalDevice?) {
                if (dev == null) {
                    feint("no Metal device on this box; heartbeat checks skipped\n")
                    return
                }
                var rset = metal_new_residency_set(dev)
                if (rset == null) {
                    feint("MTLResidencySet unavailable (macOS < 15); heartbeat checks skipped\n")
                    return
                }
                metal_residency_set_commit(rset)
                metal_residency_set_request(rset)
                let sets0 = metal_residency_heartbeat_sets()
                let ticks0 = metal_residency_heartbeat_ticks()
                metal_residency_set_heartbeat(rset, 60)
                t |> success(metal_residency_heartbeat_live(), "the heartbeat is armed after a kick")
                t |> equal(metal_residency_heartbeat_sets(), sets0 + 1l, "the kick registered the set")
                metal_residency_set_heartbeat(rset, 60)
                t |> equal(metal_residency_heartbeat_sets(), sets0 + 1l, "a second kick does not register a duplicate")
                let ts = ref_time_ticks()
                while (get_time_usec(ts) < 30000) {}   // clock: control - bounds the tick window, never a reported figure
                t |> success(metal_residency_heartbeat_ticks() > ticks0, "the loop requested residency ({metal_residency_heartbeat_ticks() - ticks0} passes in the window)")
                metal_release(rset)
                t |> equal(metal_residency_heartbeat_sets(), sets0, "release unregistered the set from the heartbeat collection")
                // the loop keeps ticking on what remains — surviving 5 ms ticks past the
                // release is the no-use-after-free witness
                let ts2 = ref_time_ticks()
                while (get_time_usec(ts2) < 30000) {}   // clock: control
                t |> success(metal_residency_heartbeat_live(), "the loop survives ticks past the release (countdown intact)")
                // the submit-split trace branch: one traced empty submit through the chokepoint
                var queue = metal_new_command_queue(dev)
                var terr : string
                var tms = 0.0lf
                metal_submit_trace = true
                let tran = with_compute_encoder_timed(queue, terr, tms) $(enc : MetalComputeEncoder?) {}
                metal_submit_trace = false
                t |> success(tran, "a traced submit completes: {terr}")
                metal_release(queue)
            }
            t |> equal(metal_live_object_count(), 0l)
        } else {
            feint("das_metal is not built on this platform; nothing to check\n")
        }
    }
}

//! `src` run as a child program of this daslang binary: its exit
//! code and output, or a failed assert and rc 0 where the temp folder
//! cannot be made - a panic is seen only from a CHILD
def private child_run(t : T?; tag, src : string) : tuple<rc : int; out : string> {
    let dir_r = create_temp_directory_result(tag)
    if (!(dir_r is value)) {
        t |> success(false, "{tag}: temp dir failed")
        return (rc = 0, out = "")
    }
    let dir = unsafe(dir_r.value)
    let path = path_join(dir, "prog.das")
    t |> success(fwrite(path, src), "{tag}: fixture written")
    let argv <- get_command_line_arguments()
    let bare = find(to_generic_path(argv[0]), "/") < 0
    let self = bare ? argv[0] : get_full_file_name(normalize(argv[0]))
    var out : string
    let rc = run_and_capture([self, path], out, 120.0)
    rmdir_rec_result(dir)
    return (rc = rc, out = out)
}

//! a child program requiring the boost layer whose `main` runs
//! `body`, then prints UNREACHED
def private panic_fixture(body : string) : string {
    return build_string() $(var w) {
        w |> write("options gen2\n")
        w |> write("require metal/das_metal_boost\n")
        w |> write("[export]\n")
        w |> write("def main \{\n")
        w |> write(body)
        w |> write("    print(\"UNREACHED\\n\")\n")
        w |> write("\}\n")
    }
}

[test(description = "pool_release refuses a null buffer instead of letting it surface later as an unrelated bind.", timeout = 1200)]
def test_pool_release_null_guard(t : T?) {
    t |> run("pool_release refuses a null buffer (a null in a free list surfaces later as an unrelated bind)") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let decl = "    var pool : MetalBufferPool\n    var nb : MetalBuffer?\n"
            let body = "{decl}    pool_release(pool, nb, 16ul)\n"
            let r = child_run(t, "metal_pool_null", panic_fixture(body))
            t |> success(r.rc != 0, "the null release must panic the child (rc={r.rc})")
            let said = slice(r.out, 0, 300)
            t |> success(find(r.out, "pool_release") >= 0, "the panic names the guard: {said}")
            t |> success(find(r.out, "UNREACHED") < 0, "the child never survives the release")
        } else {
            feint("das_metal is not built on this platform; nothing to check\n")
        }
    }
}

[test(description = "The device's recommended working set reads positive, and a null device panics.", timeout = 1200)]
def test_working_set_size(t : T?) {
    t |> run("the system device's recommended working set") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_device() $(dev : MetalDevice?) {
                if (dev == null) {
                    t |> skip("no Metal device on this box")
                    return
                }
                let ws = metal_device_recommended_max_working_set_size(dev)
                t |> success(ws > 0ul, "the working set is positive ({ws} bytes)")
            }
            t |> equal(metal_live_object_count(), 0l)
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
    t |> run("a null device is refused by panic") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let read = "    let ws = metal_device_recommended_max_working_set_size(nd)\n"
            let body = "    var nd : MetalDevice?\n{read}    print(\"ws=\{ws\}\\n\")\n"
            let r = child_run(t, "metal_ws_null", panic_fixture(body))
            t |> success(r.rc != 0, "the null device must panic the child (rc={r.rc})")
            let said = slice(r.out, 0, 300)
            t |> success(find(r.out, "null device") >= 0, "the panic names the null device: {said}")
            t |> success(find(r.out, "UNREACHED") < 0, "the child never survives the read")
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

//! uints in the read: 80 MB, past an unreserved array's 64 MB
let DOWNLOAD_PAST_UNRESERVED = 20 * 1024 * 1024

[test(description = "buf_download reads a buffer past the unreserved-size limit whole: its length and its first, middle and last elements as written, and no Metal object left alive after.")]
def test_buf_download_large(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_metal_device() $(dev : MetalDevice?) {
            if (dev == null) {
                t |> skip("no Metal device on this box")
                return
            }
            let n = DOWNLOAD_PAST_UNRESERVED
            var buf = buf_fill(dev, n, 7u)
            var p = unsafe(reinterpret<uint?>(metal_buffer_contents(buf)))
            unsafe {
                p[0] = 11u
                p[n / 2] = 22u
                p[n - 1] = 33u
            }
            var got <- buf_download(buf, n, type<uint>)
            t |> equal(length(got), n, "every element came back")
            let ends = got[0] == 11u && got[n / 2] == 22u && got[n - 1] == 33u
            t |> success(ends && got[1] == 7u, "the elements are the buffer's")
            delete got
            metal_release(buf)
        }
        t |> equal(metal_live_object_count(), 0l)
    } else {
        t |> skip("das_metal is not built on this platform")
    }
}

let RELEASE_PROBE_BYTES = 256ul * 1024ul * 1024ul
let RELEASE_SLACK_BYTES = 64ul * 1024ul * 1024ul

//! a buffer whose contents the host wrote gives its pages back at
//! release: three write-release cycles of 256 MB leave the
//! process footprint within 64 MB of where it started, where a buffer
//! the binding left alive adds 256 MB a cycle
[test(description = "A released buffer's pages leave the process footprint.")]
def test_buffer_release_returns_memory(t : T?) {
    t |> run("a released buffer's pages leave the process footprint") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_device() $(dev : MetalDevice?) {
                if (dev == null) {
                    feint("no Metal device; nothing to check\n")
                    return
                }
                let base = metal_footprint_settled()
                t |> success(base > 0ul, "the footprint reads ({base} bytes)")
                for (c in range(3)) {
                    var b = metal_new_buffer_untracked(dev, RELEASE_PROBE_BYTES)
                    unsafe(memset8(metal_buffer_contents(b), 1u8, int(RELEASE_PROBE_BYTES)))
                    metal_release(b)
                    let now = metal_footprint_settled()
                    t |> success(now < base + RELEASE_SLACK_BYTES,
                        "cycle {c}: the footprint returns within 64 MB of its start "
                            + "({int64(now) / 1048576l - int64(base) / 1048576l} MB above it)")
                }
            }
            t |> equal(metal_live_object_count(), 0l)
        } else {
            feint("das_metal is not built on this platform; nothing to check\n")
        }
    }
}

//! The pool's size buckets on the host, no device: 256 at least,
//! else the next power of two - a size on a power keeps it, one
//! past it takes the next.
[test(description = "pool_bucket returns at least 256 and the next power of two above the request.")]
def test_pool_bucket(t : T?) {
    t |> run("pool_bucket: 256 at least, the next power of two above") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            t |> equal(pool_bucket(0ul), 256ul, "0 bytes take the 256 floor")
            t |> equal(pool_bucket(1ul), 256ul, "1 byte takes the 256 floor")
            t |> equal(pool_bucket(256ul), 256ul, "256 bytes sit on the floor")
            t |> equal(pool_bucket(257ul), 512ul, "257 bytes take the next power")
            t |> equal(pool_bucket(1ul << 20ul), 1ul << 20ul, "a power of two keeps its size")
            let past = (1ul << 20ul) + 1ul
            t |> equal(pool_bucket(past), 1ul << 21ul, "a power of two plus one takes the next")
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}
