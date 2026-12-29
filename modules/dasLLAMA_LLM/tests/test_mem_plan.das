options gen2

require dastest/testing_boost public
require dasllama_llm/dasllama_mem_plan
require strings

let GB = 1024ul * 1024ul * 1024ul
let MB = 1024ul * 1024ul

// Llama 3.2 1B, f16 K/V. The recurrent one has round made-up costs
let LLAMA = MemCosts(max_ctx = 131072l, token = 32768ul, gpu_fixed = 1400ul * MB)
let RECR = MemCosts(max_ctx = 262144l, token = 65536ul, stream = 320ul * MB, checkpoint = 160ul * MB, gpu_fixed = 16ul * GB)

def mac(gb : int) : MemBox => MemBox(gpu = uint64(gb) * GB, host = uint64(gb) * GB, one_memory = true)
def card(gb, host : int) : MemBox => MemBox(gpu = uint64(gb) * GB, host = uint64(host) * GB)

def refuses(t : T?; p : MemPlan; word : string) {
    t |> success(find(p.why, word) >= 0, "refused with '{word}', got '{p.why}'")
}

[test(description = "A typed plan is served as typed: every stream has its full context, and an extra cache on the host takes nothing on the card; where the two share one memory, what the host holds is not there for the GPU; what a drafter keeps beside a state is counted for the extra cache's states alone")]
def test_mem_plan_typed(t : T?) {
    let p = plan_memory(LLAMA, MemAsk(ctx = 100000l, streams = 4l), mac(32))
    t |> equal(p.why, "")
    t |> equal(p.streams_bytes, 400000ul * 32768ul, "100k x 4 is room for 400k")
    t |> equal(p.extra_bytes, 0ul)
    let e = plan_memory(RECR, MemAsk(ctx = 32768l, streams = 2l, checkpoints = 3l, extra_tokens = 900000l, extra_checkpoints = 20l, extra_place = ExtraPlace.host), card(24, 128))
    t |> equal(e.why, "")
    t |> equal(e.extra_bytes, 900000ul * 65536ul + 20ul * 160ul * MB)
    t |> equal(e.host_bytes, e.extra_bytes, "a host cache takes nothing on the card")
    t |> equal(e.gpu_bytes, 16ul * GB + e.streams_bytes)
    var drafted = RECR
    drafted.beside = 50ul * MB
    let d = plan_memory(drafted, MemAsk(ctx = 32768l, streams = 2l, checkpoints = 3l, extra_tokens = 900000l, extra_checkpoints = 20l, extra_place = ExtraPlace.host), card(24, 128))
    t |> equal([d.streams_bytes, d.extra_bytes], [e.streams_bytes, e.extra_bytes + 20ul * 50ul * MB], "a drafter's part goes with the extra cache's states alone")
    // where the two share one memory, what the host holds is not there for the GPU
    var held = LLAMA
    held.host_fixed = 2ul * GB
    refuses(t, plan_memory(held, MemAsk(ctx = 32768l, streams = 5l), mac(8)), "needs")
    t |> equal(plan_memory(held, MemAsk(ctx = 32768l, streams = 5l), card(8, 8)).why, "")
}

[test(description = "What a token of context costs the host once is counted for the context served, not for the model's longest: a short typed one fits where the longest does not, and auto stops at what fits")]
def test_mem_plan_host_token(t : T?) {
    var c = LLAMA
    c.host_token = 16384ul                          // 2 GB at the model's 131072 tokens, 64 MB at 4096
    let ask = MemAsk(ctx = 4096l, streams = 1l)     // 1400 MB of model, 128 MB of K/V
    let p = plan_memory(c, ask, mac(2))
    t |> equal(p.why, "")
    t |> equal(p.host_bytes, 64ul * MB)
    refuses(t, plan_memory(c, MemAsk(ctx = 131072l, streams = 1l), mac(6)), "needs 7544 MB")
    let longest = plan_memory(c, MemAsk(streams = 1l), mac(4))
    t |> equal(longest.why, "")
    t |> equal(longest.host_bytes, uint64(longest.ctx) * 16384ul)
    let next = longest.gpu_bytes + longest.host_bytes + uint64(AUTO_CTX_STEP) * (32768ul + 16384ul)
    t |> success(longest.ctx < c.max_ctx && next > 4ul * GB / 10ul * 9ul, "auto takes every step that fits: {longest.ctx} tokens")
}

[test(description = "What a token of context costs the GPU once is counted on the GPU for the context served, whatever the streams")]
def test_mem_plan_gpu_token(t : T?) {
    var c = LLAMA
    let without = plan_memory(c, MemAsk(ctx = 4096l, streams = 3l), card(24, 64))
    c.gpu_token = 4096ul
    let p = plan_memory(c, MemAsk(ctx = 4096l, streams = 3l), card(24, 64))
    t |> equal([p.gpu_bytes, p.host_bytes, p.streams_bytes], [without.gpu_bytes + 16ul * MB, without.host_bytes, without.streams_bytes])
}

[test(description = "Each refusal names its reason: a value out of range, a cache that could not be used, memory short on the card or the host, a count whose bytes would wrap")]
def test_mem_plan_refusals(t : T?) {
    refuses(t, plan_memory(LLAMA, MemAsk(ctx = 131073l), mac(64)), "past the model's")
    refuses(t, plan_memory(LLAMA, MemAsk(ctx = 0l), mac(64)), "not a length")
    refuses(t, plan_memory(LLAMA, MemAsk(streams = 0l), mac(64)), "not a count")
    refuses(t, plan_memory(LLAMA, MemAsk(extra_tokens = -5l), mac(64)), "negative")
    refuses(t, plan_memory(LLAMA, MemAsk(checkpoints = 2l), mac(64)), "restarts from any token")
    refuses(t, plan_memory(RECR, MemAsk(extra_checkpoints = 2l), mac(64)), "no extra cache tokens")
    refuses(t, plan_memory(RECR, MemAsk(extra_place = ExtraPlace.host), card(24, 64)), "no extra cache tokens")
    refuses(t, plan_memory(LLAMA, MemAsk(extra_tokens = EXTRA_PAGE - 1l), mac(64)), "holds nothing")
    refuses(t, plan_memory(LLAMA, MemAsk(extra_tokens = 1000l, extra_place = ExtraPlace.host), mac(64)), "one memory")
    refuses(t, plan_memory(LLAMA, MemAsk(ctx = 100000l, streams = 4l), mac(8)), "needs 13900 MB, has 8192 MB")
    refuses(t, plan_memory(LLAMA, MemAsk(ctx = 8192l, extra_tokens = 900000l), mac(16)), "MB of memory holds")
    refuses(t, plan_memory(RECR, MemAsk(ctx = 8192l, streams = 1l, extra_tokens = 500000l, extra_place = ExtraPlace.host), card(24, 32)), "on the host")
    refuses(t, plan_memory(RECR, MemAsk(ctx = 8192l, checkpoints = 20l), card(24, 64)), "needs")
    refuses(t, plan_memory(RECR, MemAsk(), card(18, 64)), "no context fits")
    refuses(t, plan_memory(RECR, MemAsk(streams = 5l), card(21, 64)), "only 1024 tokens")
    refuses(t, plan_memory(RECR, MemAsk(), card(8, 64)), "no context fits")
    refuses(t, plan_memory(RECR, MemAsk(extra_tokens = 1000l, extra_checkpoints = 0l), mac(64)), "restarts only from one")
    for (huge in [1000000000000000l, 9000000000000000000l]) {   // a product of these wraps, and a wrapped one looks small
        refuses(t, plan_memory(LLAMA, MemAsk(streams = huge), mac(64)), "streams are more than")
        refuses(t, plan_memory(LLAMA, MemAsk(ctx = 8192l, extra_tokens = huge), mac(64)), "tokens is more than")
        refuses(t, plan_memory(RECR, MemAsk(checkpoints = huge), mac(64)), "checkpoints a stream are more than")
        refuses(t, plan_memory(RECR, MemAsk(extra_tokens = 1000l, extra_checkpoints = huge), mac(64)), "extra cache checkpoints are more than")
    }
}

[test(description = "Auto takes the model's whole context where it fits, and gives up checkpoints ahead of a typed context or a good one, unless they are typed")]
def test_mem_plan_auto(t : T?) {
    let roomy = plan_memory(RECR, MemAsk(), mac(128))
    t |> equal(roomy.ctx, 262144l, "all of the model's context where it fits")
    t |> equal(roomy.checkpoints, 4l)
    let tight = plan_memory(RECR, MemAsk(ctx = 16384l), card(23, 64))
    t |> equal(tight.why, "")
    t |> equal(tight.checkpoints, 2l, "a typed context stays, auto gives up checkpoints")
    // 4 streams, 3.3 GB past the model and the states: 4 checkpoints each leave room for 13312 tokens, one each for more than 20000
    let short = plan_memory(RECR, MemAsk(), MemBox(gpu = 23ul * GB, host = 64ul * GB, spared = true))
    t |> equal(short.why, "")
    t |> success(short.checkpoints < 4l && short.ctx > 13312l, "an auto context short of {AUTO_GOOD_CTX} takes the checkpoints' room: {short.ctx} tokens, {short.checkpoints} checkpoints")
    let kept = plan_memory(RECR, MemAsk(checkpoints = 4l), MemBox(gpu = 23ul * GB, host = 64ul * GB, spared = true))
    t |> success(kept.checkpoints == 4l && kept.ctx < short.ctx, "typed checkpoints stay: {kept.ctx} tokens")
}

[test(description = "Auto keeps a tenth of the card free, and none where the home kept its own share already: a model that nearly fills the card is served")]
def test_mem_plan_spared(t : T?) {
    let ask = MemAsk(streams = 1l, checkpoints = 0l)
    refuses(t, plan_memory(RECR, ask, MemBox(gpu = 17ul * GB, host = 64ul * GB)), "a tenth kept free")
    let p = plan_memory(RECR, ask, MemBox(gpu = 17ul * GB, host = 64ul * GB, spared = true))
    t |> equal(p.why, "")
    t |> success(p.gpu_bytes > 16ul * GB && p.gpu_bytes <= 17ul * GB, "within the card")
}

[test(description = "A plan whose counts each fit and whose product is past 64 bits is refused as too big, with a typed context and with auto")]
def test_mem_plan_product_past_64_bits(t : T?) {
    let wide = MemCosts(max_ctx = 268435456l, token = 65536ul)
    refuses(t, plan_memory(wide, MemAsk(ctx = 268435456l, streams = 1048576l), mac(64)), "needs")   // 2^64 bytes: wrapped, it reads 0
    refuses(t, plan_memory(wide, MemAsk(streams = 1048576l), mac(64)), "no context fits")
    refuses(t, plan_memory(MemCosts(max_ctx = 9223372036854775807l, token = 65536ul), MemAsk(ctx = 9223372036854775807l), mac(64)), "needs")
    let free = plan_memory(MemCosts(max_ctx = 9223372036854775807l, token = 65536ul), MemAsk(streams = 1l), mac(64))
    t |> equal(free.why, "", "auto finds what fits under a limit of any size")
    t |> equal(free.gpu_bytes <= 64ul * GB && free.ctx >= AUTO_GOOD_CTX, true)
}

//! every mix of asks over many machines
[test(description = "Over every mix of asks and machines a served plan keeps each typed value and fits, and auto leaves no context step unused")]
def test_mem_plan_rules(t : T?) {
    var served, refusals = 0
    for (dense in [true, false]) {
        let c = dense ? LLAMA : RECR
        for (gb in range(1, 130)) {
            for (one in [true, false]) {
                let box = one ? mac(gb) : card(gb, 64)
                for (ctx in [AUTO, 1000l, 32768l, 131072l]) {
                    for (streams in [AUTO, 1l, 7l]) {
                        for (ck in [AUTO, 0l, 3l]) {
                            for (extra in [0l, 200000l]) {
                                for (place in [ExtraPlace.gpu, ExtraPlace.host]) {
                                    let a = MemAsk(ctx = ctx, streams = streams, checkpoints = ck, extra_tokens = extra, extra_place = place)
                                    let p = plan_memory(c, a, box)
                                    if (!empty(p.why)) {
                                        refusals++
                                        continue
                                    }
                                    served++
                                    t |> success((ctx == AUTO || p.ctx == ctx) && (streams == AUTO || p.streams == streams)
                                        && (ck == AUTO || p.checkpoints == ck) && p.extra_tokens == extra, "a typed value changed")
                                    t |> success(p.gpu_bytes + (one ? p.host_bytes : 0ul) <= box.gpu && p.host_bytes <= box.host, "a served plan does not fit")
                                    t |> success(p.ctx >= 1l && p.ctx <= c.max_ctx)
                                    if (ctx == AUTO && p.ctx < c.max_ctx) {     // auto left no step unused
                                        let more = p.gpu_bytes + (one ? p.host_bytes : 0ul) + uint64(p.streams * AUTO_CTX_STEP) * c.token
                                        t |> success(more > box.gpu / 10ul * 9ul, "auto could go longer")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    t |> success(served > 1000 && refusals > 1000, "both answers are walked: {served} served, {refusals} refused")
}
