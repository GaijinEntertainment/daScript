options gen2
options stack = 1048576
options persistent_heap   // a model's memory goes before the next one loads
options _dasllama_internal = true

require dastest/testing_boost public
require ../_made_tower.das
require ../_qwen35_chats.das
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_cpu_mul
require dasllama/dasllama_cpu_weight_image   // cpu_image_kind
require dasllama/dasllama_math   // with_dasllama_jobque_
require qwen35/qwen35_card   // prompt_rope
require qwen35/qwen35_cpu
require qwen35/qwen35_file
require qwen35/qwen35_tower
require qwen35/qwen35_tower_cpu

// Qwen3.5 on the CPU: the checks every home answers to, and what this driver alone has. The driver of no card is compiled here.

class private OnCpu : Qwen35Home {
    def override const name : string => "cpu"
    def override const away : string => ""
    def override const near_tie(_in_4_bits : bool) : float => 0.0
    def override const refuses(path : string; how : LlmSettings) : string => refuses_qwen35_cpu(path, how)
    def override const image_name(path : string; how : LlmSettings) : string => qwen35_cpu_image(path, how)
    def override const image_ready(path : string; how : LlmSettings) : bool => qwen35_cpu_image_ready(path, how)
    def override const bake(path : string; how : LlmSettings) : string => bake_qwen35_cpu(path, how)
    def override const load(path : string; how : LlmSettings; var why : string&) : LlmModel? => load_qwen35_cpu(path, how, why)
}

[init]
def private this_home {
    g_home = new OnCpu()
}

def private ends_beside_one_that_does_not(t : T?; var m : LlmModel?; words : ModelText) {
    let own = unsafe(reinterpret<Qwen35Cpu?>(m))
    let short_one <- encode_(words, "The capital of France is")
    let long_one <- encode_(words, TALE)
    let n = long_length(short_one)
    t |> success(opens(m, 0l, short_one, true).state == BeginState.ok, "the first stream begins")
    var inscope alone <- [PrefillAsk(id = 0l, rows = n)]
    m->prefill(alone)
    var inscope want := own.book.slots[held(own.book, 0l)].s.logits
    m->end(0l, StreamEnd())
    t |> success(opens(m, 1l, long_one, true).state == BeginState.ok && opens(m, 2l, short_one, true).state == BeginState.ok, "two more begin")
    var inscope beside <- [PrefillAsk(id = 1l, rows = 9l), PrefillAsk(id = 2l, rows = n)]
    m->prefill(beside)
    var far, control = 0.0
    for (x, y, i in own.book.slots[held(own.book, 2l)].s.logits, want, count()) {
        far = max(far, abs(x - y))
        control = max(control, abs(x - want[(i + 1) % length(want)]))
    }
    t |> success(control > 1.0, "the control: the logits beside are out by {control}")
    t |> success(far < 0.05, "the logits are out by {far}")
}

[test(description = "eight streams of 4096 tokens say what each says alone, in any windows, far into a context, after a step nobody takes and from whatever is kept of others", timeout = 240)]
def test_eight_streams(t : T?) {
    eight_streams(t, [("a prompt read to its end beside another that is not says of its last row what it says alone", @@ends_beside_one_that_does_not)])
}

[test(description = "a file in Q4_K_M says what each of eight streams says alone, whatever the windows", timeout = 120)]
def test_another_format(t : T?) {
    eight_of_q4_k(t)
}

[test(description = "twenty streams, more than a step's kernels or a window's take, say what each says among eight", timeout = 120)]
def test_twenty_streams(t : T?) {
    twenty_streams(t)
}

[test(description = "with its cache as q8_0, tq4 or nvfp4 the model says what it should, near and far into a context, and the bytes are as planned", timeout = 240)]
def test_cache_formats(t : T?) {
    cache_formats(t)
}

[test(description = "with one slot and an extra cache, in each format of the cache, a conversation that lost the slot comes back and says what it says fresh", timeout = 240)]
def test_extra_cache(t : T?) {
    extra_cache(t)
}

[test(description = "a model with its tower says what is in a picture, however windows cut it, and asks for a picture only where its rows are gone", timeout = 240)]
def test_pictures(t : T?) {
    pictures(t)
}

[test(description = "a tower's file with no image is what is still to bake; the driver bakes it, and refuses the model for a tower that sees for another", timeout = 60)]
def test_tower_image(t : T?) {
    tower_image(t, cpu_image_kind("qwen35", 1ul).home)
}

[test(description = "a file and a tower that are not there are refused by name", timeout = 60)]
def test_refusals(t : T?) {
    refusals(t, [drafts = false])
}

[test(description = "an extra cache in main memory is refused with the reason: there is one memory for it all", timeout = 60)]
def test_extra_host_refused(t : T?) {
    extra_host_refused(t)
}

//! the prompts of `ids`, of one length, read 33 rows of each at a time, side by side; `seen` behind each window
def private read_cut(var m : Qwen35Cpu?; ids : array<int64>; seen : block<(at, n : int64) : void>) {
    let rows = long_length(m.book.slots[held(m.book, ids[0])].ask.prompt)
    var at = 0l
    while (at < rows) {
        let n = min(33l, rows - at)
        var inscope asks <- [for (id in ids); PrefillAsk(id = id, rows = n)]
        m->prefill(asks)
        invoke(seen, at, n)
        at += n
    }
}

[test(description = "a prompt cut inside a picture has the rope's rows of a whole one bit for bit and encodes the picture once, and two such prompts in turn, each of whose windows encodes its picture again, end as each does alone", timeout = 60)]
def test_cut_pictures(t : T?) {
    with_model(t, MODEL, LlmSettings(ctx = 1024l, streams = 2l, tower = TOWER, picture_cap = 128l)) $(var m; words) {
        var own = unsafe(reinterpret<Qwen35Cpu?>(m))
        t |> equal(m->picture_grid(4096l, 4096l), int2(11, 11), "no larger than the settings let it")
            let rope = own.shape.rope
        let half = rope / 2l
        let turns <- [for (i in range64(512l * rope)); i % rope < half ? own.cosines[i / rope * half + i % rope] : own.sines[i / rope * half + i % rope - half]]
        let colours = [uint3(230u, 20u, 20u), uint3(20u, 200u, 40u)]
        let none : array<int64>
        var alone : array<array<float>>
        for (id in [0l, 1l]) {
            var ask <- ask_of_picture(m, id, words, colours[id], colours[1l - id], none)
            let first = ask.spans[0].at
            t |> equal(m->begin(ask).state, BeginState.ok)
            read_cut(own, [id]) $(at, n) {
                var inscope want : array<float>
                want |> resize(n * rope)
                prompt_rope(unsafe(addr(want[0])), turns, rope, own.book.slots[held(own.book, id)].ask.spans, at, n)
                var off = 0
                for (i in range64(n * rope)) {
                    let j = i % rope
                    off += want[i] == (j < half ? own.s.cosines[i / rope * half + j] : own.s.sines[i / rope * half + j - half]) ? 0 : 1
                }
                t |> equal(off, 0, "the rope's rows from {at} on")
                if (at <= first && first < at + n) {
                    own.tower.made[0] = 77.0          // in the prompt already
                }
            }
            t |> equal(own.tower.made[0], 77.0, "encoded once")
            alone |> push_clone(own.book.slots[held(own.book, id)].s.logits)
            m->end(id, StreamEnd())
        }
        for (id in [0l, 1l]) {
            var ask <- ask_of_picture(m, id, words, colours[id], colours[1l - id], none)
            t |> equal(m->begin(ask).state, BeginState.ok)
        }
        read_cut(own, [0l, 1l]) $(_at, _n) {}
        for (id in [0l, 1l]) {
            var miss, size = 0.0
            for (a, b in own.book.slots[held(own.book, id)].s.logits, alone[id]) {
                miss += (a - b) * (a - b)
                size += b * b
            }
            t |> success(miss < 0.0025 * size, "stream {id}, in turn with the other: off by {sqrt(miss / size)}")       // windows of other lengths alone round it by 0.024
        }
    }
}

//! the made tower on the CPU against the same math in floats
def private run_cpu_tower(t : T?; path : string; s : TowerShape; large : bool) {
    let how = LlmSettings(home = "cpu", tower = path, picture_cap = 512l)
    let trunk = Qwen35Shape(dim = s.out, rope = 64l)
    let box = cpu_box()
    var inscope own <- open_tower(path, trunk)
    var inscope f <- open_tower_cpu(how, trunk)
    t |> equal(f.why, "")
    t |> success(!qwen35_tower_cpu::tower_image_ready(box, f), "nothing baked yet")
    t |> equal(qwen35_tower_cpu::bake_tower(box, f), "", "baked")
    t |> success(qwen35_tower_cpu::tower_image_ready(box, f), "its image stands")
    t |> equal(qwen35_tower_cpu::serve_tower(box, f), "", "served")
    var tower = new Qwen35TowerCpu(shape = f.shape, cap = cap_of(how), slice = 256l)
    tower.file <- f
    tower->lay(box)
    let room = tower->room_bytes()
    check_pictures(t, own, tower.cap, large) $(picture : VisionImage; grid : int2) : float const? {
        tower->encode(picture, grid)
        t |> equal(tower->room_bytes(), room, "a picture works in what the load made")
        return unsafe(addr(tower.made[0]))
    }
    unmap(own.weights)
    unsafe {
        delete tower
    }
}

[test(description = "on the CPU a picture's rows are those plain floats make of the same file, for heads of two widths, a feed-forward narrower than a row and one of no whole blocks, small pictures, larger ones, and one that is no whole blocks", timeout = 120)]
def test_made_tower_rows(t : T?) {
    with_dasllama_jobque_() {
        apply_box_profile_runtime()
        each_made_tower(t) $(path; s; large) {
            run_cpu_tower(t, path, s, large)
        }
    }
}
