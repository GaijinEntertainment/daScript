options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap   // each test frees its model/scheduler before the next loads
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_llm_adapter   // the scheduler over a loaded Model
require dasllama/dasllama   // Model, gpu_device_sessions: the regions refusal's planes-trimmed shell
require strings

// The model-free half of a scheduler over a `Model`; its model cells are `_scheduler_cells.das`'s, on their models' blocks.

[test(description = "`idle_chunk_default` on a GPU is the larger of the 2048-token floor and the driver's prompt window, and on the CPU is the default chunk whatever the window")]
def test_idle_chunk_follows_the_window(t : T?) {
    t |> run("the idle chunk on a GPU is the wider of the 2048 floor and the driver's prompt window; the CPU's is one window") @(t : T?) {
        t |> equal(idle_chunk_default(true, 4096l), 4096l, "the wide window picks the chunk: a 3k prompt sweeps the expert stacks once")
        t |> equal(idle_chunk_default(true, 2048l), GPU_IDLE_CHUNK_TOKENS, "the narrow window is the floor")
        t |> equal(idle_chunk_default(true, 512l), GPU_IDLE_CHUNK_TOKENS, "a window under the floor never lowers it")
        t |> equal(idle_chunk_default(false, 4096l), DEFAULT_CHUNK_TOKENS, "the CPU's idle chunk is one window whatever a device would say")
    }
}

[test(description = "A Metal-image scheduler's device fit: `device_fit_why` refuses streams whose weights, regions and recurrent states pass the working set, naming the bytes, and `device_pool_choice` keeps the host pool on, off, or - auto - where it fits beside them")]
def test_scheduler_device_fit(t : T?) {
    let mib = 1048576ul
    let fit = DeviceFit(working_set = 1000ul * mib, image = 400ul * mib, regions = 500ul * mib, states = 50ul * mib)
    t |> equal(device_fit_why(fit, 8l, 4096l, KVDtype.f16), "", "weights, regions and states under the working set: served")
    let over = DeviceFit(working_set = 1000ul * mib, slices = 12l, image = 400ul * mib, regions = 600ul * mib, states = 50ul * mib)
    let why = device_fit_why(over, 8l, 4096l, KVDtype.f16)
    t |> success(find(why, "8 stream(s) of 4096 rows of f16 K/V in 12 region(s)") == 0 && find(why, "600 MiB of regions") >= 0 && find(why, "1050 MiB, past the device's working set of 1000 MiB") >= 0,
        "past the working set: refused with the bytes named: {why}")
    t |> equal(device_fit_why(DeviceFit(image = 1ul << 40ul), 8l, 4096l, KVDtype.f16), "", "a device that names no working set refuses nothing")
    let wide = DeviceFit(working_set = 1000ul * mib, buffer_max = 520ul * mib, slices = 12l, image = 400ul * mib, regions = 500ul * mib, states = 50ul * mib)
    let past = device_fit_why(wide, 8l, 4096l, KVDtype.f16)
    t |> success(find(past, "550 MiB of regions and recurrent state, past the device's largest buffer of 520 MiB") >= 0,
        "under the working set but past the largest buffer, which holds the arena: refused by name: {past}")
    var room = fit
    room.buffer_max = 550ul * mib
    t |> equal(device_fit_why(room, 8l, 4096l, KVDtype.f16), "", "... the arena at the largest buffer: served (the control)")
    t |> success(device_pool_choice(DevicePoolMode.auto_fit, fit, 40ul * mib), "auto: a pool that fits beside them is kept")
    t |> success(!device_pool_choice(DevicePoolMode.auto_fit, fit, 60ul * mib), "auto: a pool past the working set is not kept")
    t |> success(device_pool_choice(DevicePoolMode.on, fit, 60ul * mib), "on: the pool is kept past the working set")
    t |> success(!device_pool_choice(DevicePoolMode.off, fit, 0ul), "off: no pool, however small")
    t |> success(device_pool_choice(DevicePoolMode.auto_fit, DeviceFit(image = 1ul << 40ul), 1ul << 40ul), "auto: a device that names no working set keeps the pool")
    let pin = get_device_pool_pin_()
    for (spelled, mode in ["0", "false", "off", "no", "OFF", "1", "on", "true", "yes", "auto", "AUTO"],
            [DevicePoolMode.off, DevicePoolMode.off, DevicePoolMode.off, DevicePoolMode.off, DevicePoolMode.off,
             DevicePoolMode.on, DevicePoolMode.on, DevicePoolMode.on, DevicePoolMode.on, DevicePoolMode.auto_fit, DevicePoolMode.auto_fit]) {
        set_device_pool_pin_(spelled)
        t |> equal(device_pool_mode(), mode, "DASLLAMA_DEVICE_POOL={spelled} reads as {mode}")
    }
    set_device_pool_pin_(pin)
}

[test(description = "A scheduler over a model that holds no weight plane on the host is refused at creation, by name, where its streams outnumber the armed driver's device regions - the text the server's slot refusal gives, with the library's remedy; one stream, or a model that holds its planes, is served")]
def test_scheduler_regions_refusal(t : T?) {
    var shell = Model()
    shell.arch = "llama"
    shell.planes_trimmed = true
    let regions = gpu_device_sessions()
    let why = scheduler_regions_why(shell, regions + 2l)
    t |> success(find(why, "its {regions + 2l} streams cannot each hold a device region ({regions} regions): load it with a region a stream") == 0
        && find(why, "set_device_kv") >= 0, "the refusal names the streams, the regions and the calls: {why}")
    t |> equal(scheduler_regions_why(shell, 1l), "", "one stream is served")
    t |> equal(streams_regions_why(4l, 1l, "serve fewer"), "its 4 streams cannot each hold a device region (1 regions): serve fewer", "the shared sentence, the caller's remedy last")
    t |> equal(streams_regions_why(2l, 2l, "serve fewer"), "", "a region a stream: no refusal")
    let refused = panic_text() $ {
        var sch <- create_scheduler(shell, regions + 2l)
        delete sch
    }
    t |> success(find(refused, "dasllama_scheduler: a llama model that holds no weight plane on the host - its ") >= 0, "create_scheduler refuses the shape at creation: {refused}")
    shell.planes_trimmed = false
    t |> equal(scheduler_regions_why(shell, regions + 2l), "", "a model that holds its planes is not this rule's")
    delete shell
}

[test(description = "`cache_drop` forgets a finished turn parked in a device region and the context `context_save` would write, not the host pages alone, and says what it let go of")]
def test_scheduler_cache_drop(t : T?) {
    var eng <- LlmEngine()
    eng.parked |> emplace(ParkedKv(claim = 0l, tokens <- [1l, 2l, 3l]))
    eng.last_toks <- [1l, 2l, 3l]
    let gone = cache_drop(eng)
    t |> equal(gone.parked, 1l)
    t |> equal(gone.context, 3l)
    t |> equal(length(eng.parked), 0, "no parked turn is left to match the next prompt")
    t |> equal(length(eng.last_toks), 0)
    delete eng
}

[test(description = "The chunk beside a decoding stream is a Metal-served model's whole window, a discrete GPU's wide one and the CPU's short one")]
def test_chunk_default_by_home(t : T?) {
    t |> equal(chunk_default(true, true), METAL_IDLE_CHUNK_TOKENS, "Metal: its whole window")
    t |> equal(chunk_default(true, false), GPU_CHUNK_TOKENS, "a discrete GPU: the wide window")
    t |> equal(GPU_CHUNK_TOKENS, 4096l, "which is 4096 rows")
    t |> equal(chunk_default(false), CPU_CHUNK_TOKENS, "the CPU: the short chunk")
}
