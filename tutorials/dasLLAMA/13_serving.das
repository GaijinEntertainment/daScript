options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)

require dasllama/dasllama
require dasllama/dasllama_llm_adapter
require daslib/jobque_boost
require daslib/fio
require strings

// Tutorial dasLLAMA-13: Serving Many Conversations
//
// This tutorial covers:
//   - The raw mechanism: paged KV sessions, one eval_segments prefill over every
//     stream's prompt, one hand-rolled eval_batch step
//   - The continuous-batching scheduler: create_scheduler / submit / scheduler_step
//   - Batched vs sequential wall-clock for the same four conversations
//   - The prefix cache: a repeated system prompt skips its own prefill
//   - Stateless requests: rendered token prompts hold no KV memory
//   - Multi-model GPU serving: the tier want/arm calls and the slot dance
//     (capture, rearm, hydrate, drop, the resident-prefill pin)
//   - Streams served from the device: device-home sessions, their K/V regions,
//     park and adopt, the counter of calls the device did not serve
//   - A block drafter (DFlash / DFlash2): attach_block_drafter,
//     generate_drafted
//
// Prerequisites: tutorials 02 and 04.
//
// Run: daslang.exe -jit tutorials/dasLLAMA/13_serving.das -- <path/to/model.gguf>
// Section 6 takes --drafter <drafter.gguf> ahead of the model's path.

let SYSTEM = ("You are a concise, knowledgeable assistant. Answer in at most two short " +
    "sentences, plain language, no lists. If a question has a factual answer, give the " +
    "fact first and add one supporting detail only when it helps.")
let QUESTIONS = fixed_array("What is the capital of France?",
    "Name the largest planet in the solar system.",
    "What does a compiler do?",
    "Which ocean is the deepest?")
let QUESTIONS2 = fixed_array("What is the capital of Japan?",
    "Name the smallest planet in the solar system.",
    "What does a linker do?",
    "Which desert is the largest?")
let MAX_NEW = 32l
let STREAMS = 4l   // conversations served at once: the scheduler's stream slots, and in section 5 the GPU's K/V regions

// Resolve the model path: last command-line argument ending in .gguf, else $DASLLAMA_MODEL.
def model_path() : string {
    let cmd <- get_command_line_arguments()
    if (!empty(cmd) && ends_with(cmd[length(cmd) - 1], ".gguf")) {
        return cmd[length(cmd) - 1]
    }
    return get_env_variable("DASLLAMA_MODEL")
}

// The block drafter's path: the argument after --drafter, else "".
def drafter_path() : string {
    let cmd <- get_command_line_arguments()
    for (i in range(length(cmd) - 1)) {
        return cmd[i + 1] if (cmd[i] == "--drafter")
    }
    return ""
}

// ──────────────────────────────────────────────────────────────────────────
// Section 1 — The raw mechanism: one batched step by hand
// ──────────────────────────────────────────────────────────────────────────
//
// Serving B conversations means B sessions over ONE model. Three primitives make
// that cheap. A paged KV pool (tutorial 04 sized one session's cache; here
// sessions allocate pages on demand instead of full slabs). eval_segments: every
// stream's prompt chunk as ONE prefill — where the serving GPU prefills, the
// chunks share one window, so two tails cost about one; elsewhere each runs as
// eval would. And eval_batch: one decode step for ALL sessions in one pass of
// the weights — B matrix-vector products fuse into one matrix-matrix product,
// which is exactly where the throughput comes from. This section is what a
// scheduler's tick IS.

def section_raw(m : Model) {
    var pool <- create_kv_pool(m, 16l)
    var ws <- create_batch_workspace(m)
    print("the GPU driver holds a session's K/V for {device_kv_max_rows(m)} rows of this model\n")   // a blob-only model's session past it has no CPU to fall back to: a server sizes its context by it
    var s0 = create_session(m, pool)
    var s1 = create_session(m, pool)
    var s2 = create_session(m, pool)
    var rows <- [unsafe(addr(s0)), unsafe(addr(s1)), unsafe(addr(s2))]
    var prompts : array<array<int64>>
    prompts |> reserve(3)
    for (i in range(3)) {
        prompts |> emplace(encode(m, QUESTIONS[i]))
    }
    eval_segments(m, rows, prompts)   // ONE prefill over all three prompts, each at its own stream's position
    print("one eval_segments call prefilled 3 streams: n_past {s0.n_past}, {s1.n_past}, {s2.n_past}\n")
    var toks : array<int64>
    toks |> resize(3)
    for (i in range(3)) {
        toks[i] = sample(*rows[i], SamplingParams())
    }
    eval_batch(m, ws, rows, toks)   // ONE weight pass advances all three
    print("one eval_batch step advanced 3 streams; sampled token ids {toks}\n")
    let pages_used = pool.capacity_groups - long_length(pool.free_groups)
    print("\n{pages_used} KV pages checked out; the pool backs them with {kv_pool_bytes(pool) / 1024l} KB\n\n")
    for (i in range(3)) {
        release_kv_pages(*rows[i])
    }
    delete s0
    delete s1
    delete s2
    delete pool
    delete ws
}

// Render one request with NO session: a queued request holds tokens only, so a
// deep queue costs no KV memory. The renderer chat supplies the same template,
// stop ids, and turn close that a live chat would. The stops come as two
// lists: the template's own (turn_stop_ids) end the stream outright, and the
// thinking-off extras of a non-thinking turn ride the guard (make_nothink_guard)
// - a channel marker before the reply's first content piece is a leading
// thought the reply matcher splits, one after content ends the stream.
def render_request(m : Model; id : int64; question : string) : PendingReq {
    var chat = create_chat_renderer(m, SYSTEM, MAX_NEW)
    add_user(chat, question)
    var r <- PendingReq(id = id, max_new = MAX_NEW)
    r.prompt <- render_turn(m, chat)
    r.close_toks <- render_close(m, chat)
    r.stop_ids <- turn_stop_ids(chat)
    r.nothink <- make_nothink_guard(chat)
    return <- r
}

// ──────────────────────────────────────────────────────────────────────────
// Section 2 — The scheduler; Section 3 — the prefix cache
// ──────────────────────────────────────────────────────────────────────────
//
// dasllama_scheduler is the production shape of section 1: scheduler_step
// admits queued requests, and a tick is then one bounded prefill call
// over every prefilling stream's next chunk (the eval_segments of
// section 1) while a prompt is left, and one batched decode step over
// every live stream once none is: prompts go in back to back, replies
// decode in one batch. create_scheduler's prefill_decode_steps above
// 0 runs that many decode steps between two prefill calls instead,
// so a long prompt stalls the others by a chunk, not by its whole
// length. Results come back as SchedEvents. The
// digit stream printed below is the stream id of each generated piece — the
// interleaving IS continuous batching, visible.
//
// With page_rows set, finished streams donate their KV pages to a prefix
// cache. The four prompts share one system turn, so every round after the
// first attaches those pages instead of prefilling them: watch n_cached.

def run_round(m : Model; var sch : Scheduler; id_base : int64; tag : string;
              questions : string[4]) : int64 {
    for (i in range(4)) {
        var req <- render_request(m, id_base + int64(i), questions[i])
        if (!submit(m, sch, req)) {
            panic("queue full — max_queue is 32, four requests cannot fill it")
        }
    }
    var events : array<SchedEvent>
    let t0 = ref_time_ticks()
    while (scheduler_step(m, sch, events)) {
        for (ev in events) {
            if (ev.kind == SchedEventKind.piece) {
                print("{ev.stream - id_base + 1l}")   // one digit per generated piece
            } else {
                print("\n[{tag} stream {ev.stream - id_base + 1l}] {ev.finish}: {ev.n_gen} tok, ttft {ev.ttft_us / 1000l}ms, cached {ev.n_cached} of {ev.n_prompt} prompt tokens\n")
            }
        }
        events |> clear()
    }
    let wall = get_time_nsec(t0) / 1000l
    print("[{tag}] wall {wall / 1000l}ms\n\n")
    delete events
    return wall
}

// The same four conversations one at a time — the shape tutorials 01-11 used.
def sequential_round(m : Model) : int64 {
    let t0 = ref_time_ticks()
    for (i in range(4)) {
        var chat = create_chat(m, SYSTEM, MAX_NEW)
        add_user(chat, QUESTIONS[i])
        respond(m, chat, SamplingParams()) $(_piece) => true
    }
    let wall = get_time_nsec(t0) / 1000l
    print("[sequential] wall {wall / 1000l}ms\n\n")
    return wall
}

// ──────────────────────────────────────────────────────────────────────────
// Section 4 — Multi-model GPU serving: the slot dance
// ──────────────────────────────────────────────────────────────────────────
//
// A server holding several models has ONE GPU tier: the engine's tier state
// (routing marks + resident-driver state) is per-process, not per-model. So a
// multi-model host runs a small dance around every load and every switch. On
// a CPU-only box every step below is a cheap no-op that reports "cpu" — the
// calls are the contract; run this with the vulkan backend to watch the tier
// actually move. (In a real host the want/arm pair runs BEFORE load_model;
// this section runs after it so it can share the model the rest of the
// tutorial loaded, which is why every step here is a no-op re-arm.)
//
// At load time we request a tier BEFORE the load: set_gpu_tier_want records
// the request (the programmatic form of the DASLLAMA_GPU_* env vars; a zero
// want keeps the load off the device), moe_gpu_tier_arm arms it so a backend
// can install its hooks, and moe_gpu_weight_budget says how many bytes of
// weights the armed backend will hold resident. gpu_tier_status is the
// running snapshot the server's GPU badge reads.
//
// After the load, the arm outcome belongs to THAT model. gpu_slot_capture
// moves it into a GpuModelMarks holder (gpu_model_marks_init makes an empty
// one) and classifies what the model got: "cpu" or "gpu:resident"
// (the whole-model driver serves it on the device).
//
// A switch has two halves, and the ORDER is the contract. Switch-out first:
// moe_gpu_hydrate_session pulls each live session's KV back to host memory
// (the device mirror dies with the drop), moe_gpu_drop_model frees the
// outgoing model's whole device state, moe_gpu_model_marks_save banks what is
// left in its slot. Only then switch-in: restore the incoming model's marks
// and gpu_slot_rearm — want, arm, resident upload (bake-slice path for a mapped
// vulkan flavor). Re-arming onto a device that still holds a model is the bug
// this order exists to prevent.

def section_gpu_slots(m : Model) {
    // step zero, before any want: which backends can this box serve on at all?
    // kernel_backend_available runs the backend's own witness (the vulkan one
    // enumerates devices once and caches) - a defaults-first host picks its
    // backend from these two facts instead of making the user configure one
    print("backends here: metal={kernel_backend_available("metal")}, vulkan={kernel_backend_available("vulkan")}\n")
    // a discrete card has two homes for the whole-model driver, vulkan
    // and cuda, and one of them holds the tier's seats a process:
    // gpu_home names it (the environment's DASLLAMA_CUDA until a program
    // moves it), gpu_homes lists the homes this build carries, and
    // set_gpu_home moves the tier before it arms - a name the build
    // lacks, or a tier already armed elsewhere, answers false
    print("gpu home: {gpu_home()} of {gpu_homes()};"
        + " moved to cuda: {set_gpu_home("cuda")}\n")
    set_gpu_tier_want(GpuTierWant(auto_tier = true))
    let armed = moe_gpu_tier_arm()
    let tier = gpu_tier_status()
    print("tier want armed: {armed}; resident weight budget {moe_gpu_weight_budget()} bytes; device '{tier.device}'\n")

    var slot_a = gpu_model_marks_init()
    let outcome = gpu_slot_capture(slot_a)   // after A's load: A's tier state moves into the slot
    print("model A captured as '{outcome}'\n")

    // switch A OUT: KV home first, then drop, then bank the slot
    var s = create_session(m)
    moe_gpu_hydrate_session(m, s)
    moe_gpu_drop_model()
    delete s
    moe_gpu_model_marks_save(slot_a)

    // switch A back IN: marks install, then the re-arm onto the now-empty device
    moe_gpu_model_marks_restore(slot_a)
    let rearmed = gpu_slot_rearm(GpuTierWant(auto_tier = true), m)
    print("A switched in: '{rearmed}'\n")

    // the serving pin: a multi-stream scheduler turns the resident prefill arm OFF
    // for good — a host-cached stream's chunked prefill would leave device-only KV
    // that a second stream's steal strands (dasllama-server does exactly this)
    set_resident_prefill_allowed(false)
    print("resident prefill for host-cached streams: {resident_prefill_allowed()}\n")
}

// ──────────────────────────────────────────────────────────────────────────
// Section 5 — Streams served from the device
// ──────────────────────────────────────────────────────────────────────────
//
// A session normally keeps its K/V cache in host memory, and a GPU that serves
// it copies rows over the bus. The vulkan whole-model driver can hold the cache
// itself: it splits its K/V memory into REGIONS, one per stream, and a
// DEVICE-HOME session (create_device_session) lives in one region and has no
// host cache at all. Two calls before load_model size this:
// set_gpu_resident_regions says how many streams we serve, set_gpu_ctx_max caps
// the positions one region holds. set_gpu_ctx_strict makes that cap the context
// ASKED: the driver holds it for every region or the load
// fails naming the room (a MoE moves the experts the card
// cannot hold to the host first) instead of quietly
// shortening it. gpu_ctx_pins reads both pins back, so a rig
// puts them where it found them. set_gpu_kv_dtype picks the
// codec the driver holds that
// cache in, which is the codec its sessions are made in:
// auto where none is asked (f16, or q8_0 on a CPU with no hardware
// half-float convert, or nvfp4 for a Qwen4 model where it is served),
// q8_0 about half the f16 bytes and tq4 about a quarter, room a
// longer context takes.
// gpu_kv_dtype_pin reads back what was asked and whether anyone asked at all;
// reset_gpu_kv_dtype takes the ask away, and the environment decides again.
// set_gpu_host_layers(n) serves the first n routed layers' experts of
// a plain MoE on the host whatever the card holds - device memory
// traded for speed, the in-process DASLLAMA_GPU_HOST_LAYERS; 0 leaves
// the split to the card, and a negative n lifts the pin.
// gpu_host_layers_pin reads it back (-1 = none).
//
// After the load, gpu_device_sessions answers how many regions the driver armed
// (0 on a CPU box and on Metal, where each scheduler makes the
// regions for its own streams). gpu_resident_decline
// says why the driver does not serve, gpu_device_session_ctx the positions per
// region, gpu_device_session_dtype the K/V codec a device-home session carries.
// gpu_resident_experts_host says the driver serves a MoE whose routed experts
// sum on the CPU between the device's segments (the card does not hold them):
// a slower form, and one whose speculative round a server leaves off.
//
// A finished session calls gpu_device_kv_park before its delete. The region is
// free for the next stream, and park answers a CLAIM: a number that names the
// rows until another session takes the region. gpu_device_kv_adopt hands those
// rows to a fresh session, so the next turn of a conversation prefills only its
// new tokens. gpu_device_prefill_continues says whether this model may do that
// (true for every model the driver serves; a recurrent model's state
// rides the rows).
//
// gpu_cpu_passes is the honesty counter: every call the GPU
// path did not serve, by reason. The model on the GPU keeps
// no weights in host memory, so such a call stops with an
// error that names the reason. A run that gets here lists
// none.

def section_device_streams(m : Model; var sch : Scheduler) {
    let regions = gpu_device_sessions()
    if (regions == 0l && sch.eng.device_kv) {
        // a Metal model: the scheduler made a region for each stream
        print("the scheduler serves device-home streams, ")
        print("each stream's K/V in a region of its own\n")
        return
    }
    if (regions == 0l) {
        let why = gpu_resident_decline()
        print("no device-home sessions on this box: {empty(why) ? "no GPU was asked for" : why}\n")
        return
    }
    print("the device holds {regions} streams, {gpu_device_session_ctx()} positions each, K/V in {gpu_device_session_dtype()}\n")
    if (gpu_resident_experts_host()) {
        print("the routed experts sum on the CPU between the device's segments\n")
    }
    print("it prefills {gpu_device_prefill_window()} positions a window: a prompt in chunks hands it at least that many at a time\n")

    // turn one: prefill, then park
    var first <- create_device_session(m, gpu_device_session_dtype())
    let turn1 <- encode(m, "{SYSTEM} {QUESTIONS[0]}")
    eval(m, first, turn1)
    let held = first.n_past
    let claim = gpu_device_kv_park(first)   // before every device-home delete
    delete first

    // turn two is turn one's tokens plus new ones: adopt the rows, prefill the rest
    var second <- create_device_session(m, gpu_device_session_dtype())
    let rest <- encode(m, " {QUESTIONS[1]}", false)
    if (gpu_device_prefill_continues(m) && gpu_device_kv_adopt(second, claim, held)) {
        eval(m, second, rest)
        print("turn two adopted {held} rows and prefilled {length(rest)} new tokens\n")
    } else {
        var turn2 := turn1
        turn2 |> push_from(rest)
        eval(m, second, turn2)
    }
    gpu_device_kv_park(second)
    delete second

    // the scheduler does all of the above per stream once it is in device mode;
    // a Metal model's scheduler starts in it; elsewhere only an idle
    // scheduler switches, and only when every stream gets a region
    let on = sch.eng.device_kv || set_device_kv(sch, regions >= STREAMS)
    print("scheduler device mode: {on}\n")
    set_device_kv(sch, false)

    let passes <- gpu_cpu_passes()
    print("calls the device did not serve: {passes}\n")
}

// ──────────────────────────────────────────────────────────────────
// Section 6 — A block drafter
// ──────────────────────────────────────────────────────────────────
//
// A DFlash / DFlash2 drafter is a small second model made for one
// trunk: it proposes a block of tokens at once, the trunk verifies
// the block in one step and keeps the run it agrees with. The reply
// is the trunk's own - a rejected draft costs time, never a token.
// attach_block_drafter answers "" where the drafter attached and the
// reason where it did not (a drafter made for another trunk, a home
// with no device arm). From then on a scheduler created with mtp on
// speculates through it, respond drafts its text turns, and
// generate_drafted is generate with the rounds inside. One block
// drafter is attached a process.
//
// A DFlash2 drafter scores each draft with a confidence. Under
// set_block_drafter_confidence(cut) a greedy round keeps its drafts
// while their confidences multiply to the cut or more, and verifies
// only those - a draft the drafter doubts costs no verify row.
// block_drafter_confidence reads the cut; 0 means none is set.
//
// A trunk with a draft head of its own (a Qwen -MTP- file) prepares
// its device verify for that head's short round. Asked before the
// load, set_gpu_resident_block_rounds(true) has the device prepare
// the drafter's whole round instead. It takes more device memory, so
// main asks only when a drafter was named.

def section_block_drafter(m : Model; drafter : string) {
    print("\n=== 6. a block drafter ===\n")
    if (empty(drafter)) {
        print("no --drafter given: skipped\n")
        return
    }
    let why = attach_block_drafter(m, drafter)
    if (!empty(why)) {
        print("the drafter is not attached: {why}\n")
        return
    }
    print("attached: {block_drafter_attached(m)}\n")
    set_block_drafter_confidence(0.5)
    print("confidence cut: {block_drafter_confidence()}\n")
    var s = make_run_state(m.config, KVDtype.f16, KVDtype.f16)
    let prompt <- encode(m, QUESTIONS[0], true)
    var no_stops : array<int64>   // the ids the block below would end on: none
    let greedy = SamplingParams(temp = 0.0)
    let n = generate_drafted(m, s, prompt, greedy, MAX_NEW, no_stops) $(_id, piece) {
        print(piece)
        return true
    }
    print("\n{n} tokens, the trunk's own\n")
    delete s
    detach_block_drafter()   // plain decode serves from here
    print("attached: {block_drafter_attached(m)}\n")
}

[export]
def main() {
    let path = model_path()
    if (empty(path)) {
        print("usage: daslang -jit tutorials/dasLLAMA/13_serving.das -- <model.gguf>\n")
        return
    }
    set_gpu_resident_regions(STREAMS)   // section 5: a K/V region per stream, asked for before the load
    let pins = gpu_ctx_pins()      // whatever an earlier run of this process pinned
    set_gpu_ctx_max(8192l)         // and at most this many positions in a region
    set_gpu_ctx_strict(false)      // a cap, not a demand: a card short of room shortens it and says so
    let kv_pin = gpu_kv_dtype_pin()
    set_gpu_kv_dtype(KVDtype.f16)  // the device cache in the sessions' codec; q8_0 or tq4 here takes sessions made in it
    let host_pin = gpu_host_layers_pin()   // -1: nobody pinned, DASLLAMA_GPU_HOST_LAYERS decides
    // a plain MoE's experts where the card holds them; n here moves
    // the first n layers' to the host
    set_gpu_host_layers(0l)
    // section 6: the drafter's whole round, where one was named
    set_gpu_resident_block_rounds(!empty(drafter_path()))
    var m <- load_model(path, QuantMode.q8)
    set_gpu_resident_block_rounds(false)   // the next load: no ask
    set_gpu_ctx_max(pins.ctx_max)   // the pins back, for whoever loads next in this process
    set_gpu_ctx_strict(pins.strict)
    set_gpu_host_layers(host_pin)   // -1 lifts the pin again
    if (kv_pin.pinned) {
        set_gpu_kv_dtype(kv_pin.dt)
    } else {
        reset_gpu_kv_dtype()   // nobody had asked: DASLLAMA_GPU_KV decides the next load again
    }
    allow_cpu_prefill()   // a CPU tutorial, said explicitly — on a Mac, set_metal_mode(MetalMode.when_available) picks the GPU rails instead
    with_job_que() {
        setup_dasllama_jobque()
        section_raw(m)

        let drafter = mtp_drafter_sidecar(path)   // a gemma-4 model ships its assistant drafter beside it (mtp-<stem>-Q8_0.gguf), "" elsewhere
        if (!empty(drafter) && attach_mtp_drafter(m, drafter)) {   // false where the drafter was made for another target
            print("the assistant drafter {drafter} speculates for this model\n")
        }
        var sch <- create_scheduler(m, STREAMS, 32l, 64l, 16l, 0l, KVDtype.f16, mtp_capable(m))   // paged KV, prefix cache on, speculative where the model can
        let batched = run_round(m, sch, 1l, "batched, cold", QUESTIONS)
        let seq = sequential_round(m)
        print("four conversations: batched {batched / 1000l}ms vs sequential {seq / 1000l}ms\n\n")

        run_round(m, sch, 11l, "batched, warm prefix", QUESTIONS2)
        // four NEW questions over the same system prompt: the warm round's n_cached
        // is the shared system turn's pages — donated by round one, attached instead
        // of prefilled, so only each question's tail pays prefill

        section_device_streams(m, sch)
        delete sch
        if (mtp_capable(m)) {
            // the assistant's tally so far: its rounds, the verifies
            // that carried two streams or more, and where the time
            // went
            let st = mtp_drafter_stats(m)
            print("drafter: {st.rounds} rounds, {st.joint} joint, draft {st.draft_us / 1000l}ms, "
                + "verify {st.verify_us / 1000l}ms, plain {st.cold_us / 1000l}ms\n")
        }
        // plain decode serves from here; a model with no drafter
        // attached is left as it was
        detach_mtp_drafter(m)
        // the find-and-attach pair above in one call: the drafter's
        // path, "" where none sits beside the model or every driver
        // refused it
        let again = attach_mtp_sidecar(m, path)
        if (!empty(again)) {
            print("attached again in one call: {again}\n")
            detach_mtp_drafter(m)
        }

        section_gpu_slots(m)
        section_block_drafter(m, drafter_path())
    }
    // From here the OpenAI-compatible server is the same module with more streams:
    // utils/dasllama-server drives this exact scheduler under HTTP + SSE.
}
