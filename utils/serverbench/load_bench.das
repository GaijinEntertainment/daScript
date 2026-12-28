options gen2
options indenting = 4

// load_bench - how much a chat server gets through under a standing load of coding agents, read through any
// OpenAI-compatible chat server: dasllama-server, or a third-party server beside it on the same box.
//
//   bin/daslang utils/serverbench/load_bench.das -- --url http://127.0.0.1:8080 [--minutes 3] [--agents 8]
//       [--context 32768] [--system 4096] [--chunk-min 400] [--chunk-max 12000] [--reply-min 300] [--reply-max 4000]
//       [--terminal-min 40] [--terminal-max 2500] [--note-min 60] [--note-max 1500] [--step-tokens 4096] [--read-share 6] [--terminal-share 88]
//       [--write-share 6] [--no-thinking] [--seed 1] [--model-id <id>] [--corpus <file> ...] [--out <run.json>]
//       [--raw <turns.jsonl>] [--label <label>] [--picture-agents 2] [--picture 1024x768] [--rows <tests.json>]
//
// An agent runs one conversation at a time and sends its next turn the moment the last reply ends, so the server is
// never idle. A conversation opens on the system prompt, the same `system` tokens for every agent, and three tools the
// bench answers itself: `read_file`, `terminal` and `write_file`. Every turn is one step of the agent's script, its
// kind and its lengths drawn from the agent's seed, so two runs under one seed ask for the same work in the same order:
// a read is a short call answered by a chunk of the corpus, a terminal step a short call answered by a shorter one, a
// write a call that carries a whole file and is answered in a line. Every step asks for a note ahead of its call - what
// the last result means for the task, in a drawn number of words - which stands for the reasoning a working agent
// writes between its calls; the model may think beside it (`--no-thinking` asks it not to). A reply's tokens are its
// reasoning, its note and its call, and the conversation carries the note and the call on. Every length is drawn
// log-uniform within its range, so short ones are common and long ones rare, as a session's are. The request leaves the
// choice of tool to the model (`tool_choice: auto`) and the text names the step - the task opens on the first, each
// answer closes on the next. A reply that calls no tool, or is cut at its token cap, still gets the step's text, as a
// user message, so the prompt tokens a script asks for do not depend on the model; the run counts those turns
// (`off script`, `cut`).
// `--picture-agents` of the agents open every conversation on a picture, a new one each: every later turn of the conversation sends
// it again, as a chat client does, and the server's cache is to hold its rows.
// Every request asks for greedy decoding, so two servers of one model are asked for the same replies.
// A conversation that has no room under `context` for its next step ends, and the agent opens a new one.
// The run lasts `minutes`: no turn starts past the window, and a turn in flight at its end runs out and counts in
// part - its prompt where its first reply text came inside the window, and the share of its reply that fell inside it,
// by time from that first text. The run's answer is three totals - `pp-total`, the prompt tokens the server prefilled
// (a turn's prompt tokens less the ones its usage chunk reports cached), `tg-total`, the reply tokens, and the turns
// that ended inside the window. Token counts are the server's own, off each turn's closing usage chunk.
// No turn is a warmup: every turn of the window counts, and the turns ahead of it are untimed - the calibration turns,
// and one turn alone on the system prompt and the tool list, so the agents' first turns read that opening off the
// server's cache and `--system` can stand for a long context every conversation runs behind. A run with a failed turn
// prints the failure and no totals, as does one where a conversation's first turn prefilled the opening again. Exit 1
// when a turn failed, an opening was prefilled again, or no turn was counted.
// ARCHITECTURE.md#load-bench names what its totals are.

require daslib/clargs
require daslib/strings_boost
require daslib/fio
require daslib/jobque_boost   // the agents' threads: each takes its job off a Stream and sends its turns back over a channel
require daslib/random
require daslib/json_boost
require strings
require math
require openai/openai_chat
require _served_turn   // stream_marked: the streamed turn, the served instruments' one
require _corpus        // corpus_text: the text the chunks are cut from
require _model_bench   // the run file its rates go to as rows, picture_size
require _pictures   // bench_picture
require _shared_base   // joined_files: the named corpus files read whole; the sampled ruler of a long text

[CommandLineArgs]
struct LoadArgs {
    @clarg_short = "u"
    @clarg_doc = "Base URL of the chat server under load, e.g. http://127.0.0.1:8080"
    url : string

    @clarg_doc = "Minutes the load runs"
    minutes : float = 3.0

    @clarg_doc = "Agents sending at once; more than the server's streams keeps a request waiting"
    agents : int = 8

    @clarg_doc = "The longest a conversation grows, in tokens: the next turn opens a new conversation where it would pass this"
    context : int = 32768

    @clarg_doc = "The system prompt every conversation opens on, in tokens"
    system : int = 4096

    @clarg_name = "chunk-min"
    @clarg_doc = "The shortest file a read returns, in tokens"
    chunk_min : int = 400

    @clarg_name = "chunk-max"
    @clarg_doc = "The longest file a read returns, in tokens"
    chunk_max : int = 12000

    @clarg_name = "terminal-min"
    @clarg_doc = "The shortest output a terminal step returns, in tokens"
    terminal_min : int = 40

    @clarg_name = "terminal-max"
    @clarg_doc = "The longest output a terminal step returns, in tokens"
    terminal_max : int = 2500

    @clarg_name = "reply-min"
    @clarg_doc = "The shortest file a write asks for, in tokens"
    reply_min : int = 300

    @clarg_name = "reply-max"
    @clarg_doc = "The longest file a write asks for, in tokens"
    reply_max : int = 4000

    @clarg_name = "note-min"
    @clarg_doc = "The shortest note a step asks for ahead of its call, in tokens"
    note_min : int = 60

    @clarg_name = "note-max"
    @clarg_doc = "The longest note a step asks for ahead of its call, in tokens"
    note_max : int = 1500

    @clarg_name = "step-tokens"
    @clarg_doc = "The token cap of a step's reply, its reasoning and its call together: a bound on a reply that runs away, not a length asked for"
    step_tokens : int = 4096

    @clarg_name = "no-thinking"
    @clarg_doc = "Ask the model not to reason ahead of its calls (chat_template_kwargs.enable_thinking false)"
    no_thinking : bool

    @clarg_name = "read-share"
    @clarg_doc = "The reads' weight among the steps"
    read_share : int = 6

    @clarg_name = "terminal-share"
    @clarg_doc = "The terminal steps' weight among the steps"
    terminal_share : int = 88

    @clarg_name = "write-share"
    @clarg_doc = "The writes' weight among the steps"
    write_share : int = 6

    @clarg_doc = "The seed the turns' lengths are drawn from"
    seed : int = 1

    @clarg_name = "model-id"
    @clarg_doc = "The request's \"model\" field (default: none - the server's own default model)"
    model_id : string

    @clarg_doc = "A file of the text the system prompt and the chunks are cut from, read whole (repeatable, in order; default: benchmarks/data/python_context.txt). A system prompt longer than the text refuses the run"
    corpus : array<string>

    @clarg_doc = "Write the run - its settings and its totals - to this file"
    out : string

    @clarg_doc = "Append every turn to this file, one JSON object a line"
    raw : string

    @clarg_doc = "Write the run's two rates to this file as the model bench's rows, load-pp@<agents> and load-tg@<agents>"
    rows : string

    @clarg_name = "picture-agents"
    @clarg_doc = "How many of the agents open every conversation on a picture (default: none)"
    picture_agents : int

    @clarg_doc = "That picture's size"
    picture : string = "1024x768"

    @clarg_doc = "Row label (default: the URL)"
    @clarg_name = "label"
    row_label : string

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

let TURN_TIMEOUT_S = 900       //! a turn the server holds past this is cut off and counted failed
let TURN_ROOM = 512            //! tokens kept free under the context cap: the chat template's own, the tool list, and a chunk cut a little long
let PICTURE_PIXELS_A_TOKEN = 1024   //! the pixels of one prompt token of a picture; most models put more in one
let TOKENS_A_LINE = 20         //! the file a write asks for, in lines: its tokens over this
let WORDS_A_TOKEN = 0.7        //! the note a step asks for, in words: its tokens times this
let PROBE_TOKENS = 8           //! a calibration turn's reply
let PRIME_TOKENS_A_SECOND = 200  //! the slowest prefill the turn that primes the system prompt is given time for

let SUBJECTS = fixed_array(
    "a token-bucket rate limiter with per-key buckets and a thread-safe wrapper",
    "an LRU cache with time-to-live entries and hit and miss counters",
    "a trie-backed autocomplete index with prefix search and ranked results",
    "an interval tree with overlap queries and a merge of touching intervals",
    "a retrying job queue with priorities, exponential backoff and a dead-letter list",
    "a consistent-hash ring with virtual nodes and a rebalancing report",
    "a text diff tool with a longest-common-subsequence core and unified output",
    "a matrix library with multiplication, LU decomposition and a linear solver")

//! what an agent's thread is told, over the stream
struct AgentJob {
    url : string
    model_id : string
    corpus : array<string>      //! the corpus files, none for the default: each thread reads its own copy
    agent : int
    seed : int
    window_us : int64
    context : int
    system_chars : int
    chunk_min : int
    chunk_max : int
    terminal_min : int
    terminal_max : int
    reply_min : int
    reply_max : int
    note_min : int
    note_max : int
    step_tokens : int
    thinking : bool
    read_share : int
    terminal_share : int
    write_share : int
    chars_per_token : float
    picture : int2              //! the size of the one its conversations open on; 0 = none
}

enum StepKind {
    read
    terminal
    write
}

//! one step of an agent's script
struct Step {
    kind : StepKind
    result_tokens : int         //! the text the bench answers the step with: a read's file, a terminal step's output, 0 for a write
    lines : int                 //! a write's file, in lines
    note_tokens : int           //! the note asked for ahead of the call
}

//! one turn as its agent saw it, times in microseconds from the load's start
struct LoadTurn {
    agent : int
    conversation : int
    step : int                  //! the turn's place in its conversation, from 0
    kind : StepKind             //! the step the script asked for
    called : string             //! the tool the reply called first, "" for none
    cut : bool                  //! the reply ended at its token cap
    start_us : int64
    end_us : int64
    ttft_us : int64             //! send -> the first reply text; -1 when none came
    prompt_tokens : int64
    cached_tokens : int64       //! -1: the server reported none
    completion_tokens : int64
    asked_tokens : int          //! the reply's token cap
    note_tokens : int           //! the note the step asked for
    encode_ms : float           //! the server's own time for the encode of the turn's pictures
    reasoning_chars : int       //! the reply's reasoning, in characters: 0 from a model that did not think
    ended_on : string           //! the last words of the reply, of its reasoning where nothing came after it
    finish : string
    error : string              //! the transport or HTTP failure, "" for a turn that streamed
}

//! the run's answer
struct LoadTotals {
    turns : int                 //! ended inside the window
    late : int                  //! in flight at the window's end: counted in part
    late_prefilled : int64      //! what of them the window holds
    late_generated : int64
    failed : int
    conversations : int         //! opened by a counted turn
    prefilled : int64           //! pp-total
    cached : int64
    generated : int64           //! tg-total
    reads : int
    terminals : int
    writes : int
    off_script : int            //! counted turns whose reply did not call the step's tool
    cuts : int                  //! counted turns whose reply ended at its token cap
    uncounted_cache : int       //! counted turns whose usage chunk carried no cached count: their whole prompt reads as prefilled
    thought : int               //! counted turns whose reply carried reasoning
    reasoning_chars : int64     //! the counted turns' reasoning, in characters
    encodes : int               //! counted turns the server encoded a picture for, and the time it took for all of them
    encode_ms : float
}

//! the run file: how it ran and what it got through
struct LoadRun {
    cmd : string
    url : string
    row_label : string
    minutes : float
    agents : int
    context : int
    system : int
    chunk_min : int
    chunk_max : int
    terminal_min : int
    terminal_max : int
    reply_min : int
    reply_max : int
    note_min : int
    note_max : int
    step_tokens : int
    thinking : bool
    read_share : int
    terminal_share : int
    write_share : int
    seed : int
    chars_per_token : float
    primed_tokens : int64       //! the prompt tokens of the turn that prefilled the system prompt ahead of the window
    totals : LoadTotals
    pp_per_s : float
    tg_per_s : float
}

//! what one streamed turn came back with
struct TurnReply {
    turn : LoadTurn
    reply : string
    calls : array<ToolCall>
}

def tool_of(name, description, parameters : string) : Tool
    => Tool(_type = "function", _function = FunctionDef(name = name, description = description, parameters = parameters))

def agent_tools() : array<Tool> {
    return <- [
        tool_of("read_file", "Read a file of the code base.", "\{\"type\":\"object\",\"properties\":\{\"path\":\{\"type\":\"string\"}},\"required\":[\"path\"]}"),
        tool_of("terminal", "Run a shell command and return its output.", "\{\"type\":\"object\",\"properties\":\{\"command\":\{\"type\":\"string\"}},\"required\":[\"command\"]}"),
        tool_of("write_file", "Write a file of the code base.", "\{\"type\":\"object\",\"properties\":\{\"path\":\{\"type\":\"string\"},\"content\":\{\"type\":\"string\"}},\"required\":[\"path\",\"content\"]}")
    ]
}

def send_turn(url, model_id : string; var messages : array<ChatMessage>; budget : int; tools, thinking : bool; timeout_s : int = TURN_TIMEOUT_S) : TurnReply {
    var served <- TurnReply(turn = LoadTurn(cached_tokens = -1l, ttft_us = -1l, asked_tokens = budget))
    var req <- ChatCompletionRequest(model = model_id, max_tokens = budget, greedy = true, messages <- messages,
                                     stream_options = StreamOptions(include_usage = true),
                                     chat_template_kwargs = thinking ? "\{\"enable_thinking\":true}" : "\{\"enable_thinking\":false}",
                                     cache_prompt = "true")
    if (tools) {
        req.tools <- agent_tools()
        req.tool_choice = "auto"
    }
    var got <- stream_marked(url, req, timeout_s)
    delete req
    served.turn.prompt_tokens = int64(got.res.usage.prompt_tokens)
    served.turn.completion_tokens = int64(got.res.usage.completion_tokens)
    served.turn.cached_tokens = int64(got.res.usage.prompt_tokens_details.cached_tokens)
    served.turn.finish = got.res.finish_reason
    served.turn.cut = got.res.finish_reason == "length"
    served.turn.ttft_us = got.marks.first_us
    if (!got.res.ok) {
        served.turn.error = "{got.res.error.kind} {got.res.error.status} {got.res.error.message}"
    } elif (served.turn.prompt_tokens == 0l) {
        served.turn.error = "the stream carried no usage chunk (stream_options.include_usage)"
    }
    served.turn.reasoning_chars = length(got.res.reasoning)
    served.turn.ended_on = text_end(empty(got.res.content) ? got.res.reasoning : got.res.content, ANSWER_HEAD_CHARS)
    served.turn.encode_ms = got.res.timings.encode_ms
    served.reply = clone_string(got.res.content)
    served.calls <- got.res.tool_calls
    if (!empty(served.calls)) {
        served.turn.called = served.calls[0]._function.name
    }
    delete got
    return <- served
}

def drawn_uniform(var seed : int4&; lo, hi : int) : int => hi <= lo ? lo : lo + random_big_int(seed) % (hi - lo + 1)

def drawn_log_uniform(var seed : int4&; lo, hi : int) : int
    => hi <= lo ? lo : clamp(int(exp(log(float(lo)) + random_float(seed) * (log(float(hi)) - log(float(lo))))), lo, hi)

def drawn_chunk(var seed : int4&; base : string; chars : int) : string {
    let take = min(chars, length(base))
    let at = drawn_uniform(seed, 0, length(base) - take)
    return slice(base, at, at + take)
}

def drawn_step(var seed : int4&; job : AgentJob) : Step {
    let pick = drawn_uniform(seed, 1, job.read_share + job.terminal_share + job.write_share)
    if (pick <= job.read_share) {
        return Step(kind = StepKind.read, result_tokens = drawn_log_uniform(seed, job.chunk_min, job.chunk_max), note_tokens = drawn_log_uniform(seed, job.note_min, job.note_max))
    }
    if (pick <= job.read_share + job.terminal_share) {
        return Step(kind = StepKind.terminal, result_tokens = drawn_log_uniform(seed, job.terminal_min, job.terminal_max), note_tokens = drawn_log_uniform(seed, job.note_min, job.note_max))
    }
    return Step(kind = StepKind.write, lines = max(1, drawn_log_uniform(seed, job.reply_min, job.reply_max) / TOKENS_A_LINE), note_tokens = drawn_log_uniform(seed, job.note_min, job.note_max))
}

def tool_name_of(kind : StepKind) : string
    => kind == StepKind.read ? "read_file" : (kind == StepKind.terminal ? "terminal" : "write_file")

def system_text(base : string; chars : int) : string
    => "You are a coding agent at work in the code base below. You work in steps: each step asks for a note and names one tool call, and you answer it with the note, then that one call.\n\n{text_head(base, chars)}"

def step_ask(job : AgentJob; conversation, n : int; step : Step) : string {
    let tag = "a{job.agent}_c{conversation}_s{n}"
    let words = max(10, int(float(step.note_tokens) * WORDS_A_TOKEN))
    let about = n == 0 ? "how you will go about the work" : "what the last result means for the work and what you will do about it"
    let note = "first say in about {words} words {about}, then "
    if (step.kind == StepKind.read) {
        return "{note}call read_file on `src/{tag}.py`."
    }
    if (step.kind == StepKind.terminal) {
        return "{note}call terminal to run `pytest tests/test_{tag}.py -q`."
    }
    let subject = SUBJECTS[(job.agent + conversation + n) % length(SUBJECTS)]
    return "{note}call write_file to create `src/{tag}.py`: a Python module of about {step.lines} lines that implements {subject}."
}

def step_result(var seed : int4&; job : AgentJob; base : string; step : Step) : string {
    return "ok: the file is written." if (step.kind == StepKind.write)
    let text = drawn_chunk(seed, base, int(float(step.result_tokens) * job.chars_per_token))
    return step.kind == StepKind.read ? text : "exit code 1\n{text}"
}

//! the text the system prompt and the chunks are cut from: the named files read whole and joined, else the default
//! corpus; "" where one does not read
def load_text(corpus : array<string>) : string
    => empty(corpus) ? corpus_text(path_join(get_das_root(), "modules/dasLLAMA/benchmarks/data/python_context.txt")) : joined_files(corpus)

//! the picture an agent's conversation opens on, one of its own
def conversation_picture(job : AgentJob; conversation : int) : string
    => bench_picture(job.picture.x, job.picture.y, job.seed * 7919 + job.agent * 1000 + conversation, conversation).url

def run_agent(job : AgentJob; landed : block<(turn : LoadTurn) : void>) {
    var seed = random_seed(job.seed * 7919 + job.agent)
    let base = load_text(job.corpus)
    let system = system_text(base, job.system_chars)
    let t0 = ref_time_ticks()
    var conversation = 0
    while (get_time_nsec(t0) / 1000l < job.window_us) {
        var step = drawn_step(seed, job)
        var messages <- [ChatMessage(role = "system", content = system),
            ChatMessage(role = "user", content = "Agent {job.agent}, session {job.seed}-{conversation}. Work through the steps, one tool call a step. Step 0: {step_ask(job, conversation, 0, step)}")]
        if (job.picture.x > 0) {
            messages[1].image_url = conversation_picture(job, conversation)
        }
        var n = 0
        while (get_time_nsec(t0) / 1000l < job.window_us) {
            var sent := messages
            let start_us = get_time_nsec(t0) / 1000l
            var served <- send_turn(job.url, job.model_id, sent, job.step_tokens, [tools = true, thinking = job.thinking])
            served.turn.agent = job.agent
            served.turn.conversation = conversation
            served.turn.step = n
            served.turn.kind = step.kind
            served.turn.note_tokens = step.note_tokens
            served.turn.start_us = start_us
            served.turn.end_us = get_time_nsec(t0) / 1000l
            landed |> invoke(served.turn)
            let failed = !empty(served.turn.error)
            let used = int(served.turn.prompt_tokens + served.turn.completion_tokens)
            let next = drawn_step(seed, job)
            let result = step_result(seed, job, base, step)
            let room = used + step.result_tokens + job.step_tokens + TURN_ROOM <= job.context
            if (!failed && room) {
                let closing = "{result}\n\nStep {n + 1}: {step_ask(job, conversation, n + 1, next)}"
                if (!empty(served.calls) && !served.turn.cut) {
                    let call_id = empty(served.calls[0].id) ? "call_{n}" : served.calls[0].id
                    served.calls[0].id = call_id
                    served.calls |> resize(1)
                    messages |> emplace(ChatMessage(role = "assistant", content = served.reply, tool_calls <- served.calls))
                    messages |> emplace(ChatMessage(role = "tool", tool_call_id = call_id, content = closing))
                } else {
                    messages |> emplace(ChatMessage(role = "assistant", content = empty(served.reply) ? "(no call)" : served.reply))
                    messages |> emplace(ChatMessage(role = "user", content = closing))
                }
            }
            delete served
            break if (failed || !room)
            step = next
            n++
        }
        delete messages
        conversation++
    }
}

//! every agent's turns, each agent on a thread of its own; all start together
def run_agents(var jobs_in : array<AgentJob>) : array<LoadTurn> {
    let count = length(jobs_in)
    var turns : array<LoadTurn>
    with_stream() $(var jobs : Stream?) {
        for (job in jobs_in) {
            jobs |> push_archive(job)
        }
        with_channel(count) $(out) {
            with_atomic32() $(armed) {
                with_atomic32() $(go) {
                    for (i in range(count)) {
                        new_thread() @() {
                            jobs |> pop_archive() $(var job : AgentJob) {
                                armed |> inc
                                while (go |> get == 0) {
                                    sleep(1u)
                                }
                                run_agent(job) $(turn) {
                                    out |> push_clone(turn)
                                }
                            }
                            jobs |> release
                            out |> notify_and_release
                        }
                        while (armed |> get <= i) {   // one thread at the stream at a time: each takes its job before the next starts
                            sleep(1u)
                        }
                    }
                    go |> set(1)
                    out |> for_each_clone() $(turn : LoadTurn#) {
                        var landed : LoadTurn
                        landed := turn
                        // the turn's strings live in its thread's heap, which goes with the thread: each is copied into this one
                        landed.called = clone_string(turn.called)
                        landed.finish = clone_string(turn.finish)
                        landed.error = clone_string(turn.error)
                        landed.ended_on = clone_string(turn.ended_on)
                        turns |> emplace(landed)
                    }
                }
            }
        }
    }
    return <- turns
}

[arch(at="ARCHITECTURE.md#load-bench")]
def reply_share(turn : LoadTurn; window_us : int64) : float {
    return (turn.end_us <= window_us ? 1.0 : 0.0) if (turn.ttft_us < 0l)   // a reply of a tool call alone carries no text mark
    let first_us = turn.start_us + turn.ttft_us
    return 0.0 if (first_us >= window_us)
    return turn.end_us <= window_us || turn.end_us <= first_us ? 1.0 : float(window_us - first_us) / float(turn.end_us - first_us)
}

[arch(at="ARCHITECTURE.md#load-bench")]
def totals_of(turns : array<LoadTurn>; window_us : int64) : LoadTotals {
    var totals = LoadTotals()
    for (turn in turns) {
        if (!empty(turn.error)) {
            totals.failed++
            continue
        }
        let share = reply_share(turn, window_us)
        let fresh = share > 0.0 ? turn.prompt_tokens - max(turn.cached_tokens, 0l) : 0l
        let generated = int64(float(turn.completion_tokens) * share)
        totals.cached += share > 0.0 ? max(turn.cached_tokens, 0l) : 0l
        totals.prefilled += fresh
        totals.generated += generated
        if (turn.end_us > window_us) {
            totals.late++
            totals.late_prefilled += fresh
            totals.late_generated += generated
            continue
        }
        totals.turns++
        totals.conversations += turn.step == 0 ? 1 : 0
        totals.reads += turn.kind == StepKind.read ? 1 : 0
        totals.terminals += turn.kind == StepKind.terminal ? 1 : 0
        totals.writes += turn.kind == StepKind.write ? 1 : 0
        totals.off_script += turn.called != tool_name_of(turn.kind) ? 1 : 0
        totals.cuts += turn.cut ? 1 : 0
        totals.thought += turn.reasoning_chars > 0 ? 1 : 0
        totals.reasoning_chars += int64(turn.reasoning_chars)
        totals.encodes += turn.encode_ms > 0.0 ? 1 : 0
        totals.encode_ms += turn.encode_ms
        totals.uncounted_cache += turn.cached_tokens < 0l ? 1 : 0
    }
    return totals
}

//! the conversations whose first turn read under half the opening the run primed (`primed` prompt tokens) off the
//! cache, at a server that reports its cache: it did not serve them the opening it held. The turn's own first message
//! is its own prefill
[arch(at="ARCHITECTURE_BASE.md#load-bench-base")]
def unshared_openings(turns : array<LoadTurn>; primed : int64) : int {
    var unshared = 0
    for (turn in turns) {
        let counted = empty(turn.error) && turn.step == 0 && turn.cached_tokens >= 0l
        unshared += counted && turn.cached_tokens < primed / 2l ? 1 : 0
    }
    return unshared
}

//! the opening turn's prompt tokens, and why the server did not serve it ("" when it did)
[arch(at="ARCHITECTURE_BASE.md#load-bench-base")]
def prime_system(url, model_id, system : string; thinking : bool; timeout_s : int) : tuple<tokens : int64; why : string> {
    var opening <- [ChatMessage(role = "system", content = system), ChatMessage(role = "user", content = BASE_READY)]
    var served <- send_turn(url, model_id, opening, PROBE_TOKENS, [tools = true, thinking = thinking, timeout_s = timeout_s])
    let primed = (tokens = served.turn.prompt_tokens, why = served.turn.error)
    delete served
    return primed
}

//! The system prompt of `chars` characters prefilled ahead of the window (`prime_system`): its prompt tokens, and why
//! the run cannot start - a prompt longer than the corpus's text, or a turn the server did not serve
def primed_opening(args : LoadArgs; base : string; chars : int) : tuple<tokens : int64; why : string> {
    return (tokens = 0l, why = "a system prompt of {args.system} tokens takes {chars} characters, and the corpus holds {length(base)}") if (chars > length(base))
    let primed = prime_system(args.url, args.model_id, system_text(base, chars), !args.no_thinking, max(TURN_TIMEOUT_S, args.system / PRIME_TOKENS_A_SECOND))
    return (tokens = primed.tokens, why = empty(primed.why) ? "" : "the turn that prefills the system prompt failed - {primed.why}")
}

def unfit_why(args : LoadArgs) : string {
    return "--minutes, --agents, --context and --system take a number above 0" if (args.minutes <= 0.0 || args.agents <= 0 || args.context <= 0 || args.system <= 0)
    return "--chunk-min..--chunk-max, --terminal-min..--terminal-max, --reply-min..--reply-max and --note-min..--note-max are each a range of numbers above 0" if (args.chunk_min <= 0 || args.chunk_max < args.chunk_min || args.terminal_min <= 0 || args.terminal_max < args.terminal_min || args.reply_min <= 0 || args.reply_max < args.reply_min || args.note_min <= 0 || args.note_max < args.note_min)
    return "--step-tokens takes a number above 0" if (args.step_tokens <= 0)
    return "--picture-agents takes 0 to --agents, and --picture a size, 1024x768 one" if (args.picture_agents < 0 || args.picture_agents > args.agents || picture_size(args.picture).x == 0)
    return "--read-share, --terminal-share and --write-share take numbers of 0 or more, one of them above 0" if (args.read_share < 0 || args.terminal_share < 0 || args.write_share < 0 || args.read_share + args.terminal_share + args.write_share == 0)
    let size = picture_size(args.picture)
    let picture_tokens = args.picture_agents > 0 ? size.x * size.y / PICTURE_PIXELS_A_TOKEN : 0
    let first = args.system + picture_tokens + max(args.chunk_max, args.terminal_max) + 2 * args.step_tokens + TURN_ROOM
    return "a conversation's first two steps can take {first} tokens, past --context {args.context}" if (first > args.context)
    return ""
}

//! characters a token of `base` at the server, off two untimed turns; 0 with `why` when they failed. Where a system
//! prompt of `system` tokens is longer than the fewest samples a ruler takes, the ratio is read again along it
//! (`sampled_chars_per_token`), `RULER_ROUNDS` rounds: each over the span the ratio before it gives the prompt
def chars_per_token_at(url, model_id, base : string; system : int = 0) : tuple<ratio : float; why : string> {
    var short <- [ChatMessage(role = "user", content = "Say hi.")]
    var long <- [ChatMessage(role = "user", content = "Say hi.\n\n{text_head(base, CALIBRATION_CHARS)}")]
    var a <- send_turn(url, model_id, short, PROBE_TOKENS, [tools = false, thinking = false])
    var b <- send_turn(url, model_id, long, PROBE_TOKENS, [tools = false, thinking = false])
    let failed = !empty(a.turn.error) || !empty(b.turn.error) || b.turn.prompt_tokens <= a.turn.prompt_tokens
    var why = failed ? "{a.turn.error} {b.turn.error} ({a.turn.prompt_tokens} and {b.turn.prompt_tokens} prompt tokens)" : ""
    var ratio = failed ? 0.0 : float(min(CALIBRATION_CHARS, length(base))) / float(b.turn.prompt_tokens - a.turn.prompt_tokens)
    let bare = a.turn.prompt_tokens
    delete a
    delete b
    let long_prompt = !failed && int(float(system) * ratio) > RULER_MIN_SAMPLES * CALIBRATION_CHARS
    for (_round in range(long_prompt ? RULER_ROUNDS : 0)) {
        break if (ratio <= 0.0)
        ratio = spread_chars_per_token(url, model_id, base, min(int(float(system) * ratio), length(base)), bare)
        why = ratio > 0.0 ? "" : "a turn that samples the system prompt's text failed"
    }
    return (ratio = ratio, why = why)
}

//! the characters a token over `base`'s first `span` characters, a sample of `CALIBRATION_CHARS` an untimed turn;
//! `bare` is a turn's prompt tokens with no sample in it. 0 where a turn failed
def private spread_chars_per_token(url, model_id, base : string; span : int; bare : int64) : float {
    let samples = ruler_samples(span, CALIBRATION_CHARS)
    return sampled_chars_per_token(samples) $(j : int) : tuple<chars : int; tokens : int64> {
        let at = sample_start(j, samples, span, CALIBRATION_CHARS)
        var one <- [ChatMessage(role = "user", content = "Say hi.\n\n{slice(base, at, at + CALIBRATION_CHARS)}")]
        var got <- send_turn(url, model_id, one, PROBE_TOKENS, [tools = false, thinking = false])
        let tokens = empty(got.turn.error) ? got.turn.prompt_tokens - bare : 0l
        delete got
        return (chars = CALIBRATION_CHARS, tokens = tokens)
    }
}

//! the run's two rates as a run file of the model bench
[arch(at = "ARCHITECTURE_PASSES.md#load-pass")]
def bench_rows(run : LoadRun) : RunOut {
    var out = RunOut(bench = Provenance(cmd = run.cmd, url = run.url, entry = run.row_label, reps = 1))
    return <- out if (run.totals.turns == 0)
    out.tests <- { "load-pp@{run.agents}" => TestRow(tok_s = double(run.pp_per_s), reps = 1), "load-tg@{run.agents}" => TestRow(tok_s = double(run.tg_per_s), reps = 1) }
    return <- out
}

def private print_totals(run : LoadRun; args : LoadArgs) {
    let totals = run.totals
    let row = run.row_label
    print("{row}  turns: {totals.turns} in the window over {totals.conversations} conversations ({totals.reads} reads, {totals.terminals} terminal, {totals.writes} writes), {totals.off_script} off script, {totals.cuts} cut, {totals.failed} failed\n")
    print("{row}  in flight at the window's end: {totals.late} turn(s), {totals.late_prefilled} prefilled and {totals.late_generated} generated tokens of the totals\n")
    print("{row}  pp-total: {totals.prefilled} tokens prefilled ({run.pp_per_s:.0f} tok/s), {totals.cached} more off the cache\n")
    print("{row}  tg-total: {totals.generated} tokens generated ({run.tg_per_s:.1f} tok/s), {totals.thought} turn(s) with reasoning, {totals.reasoning_chars} characters of it\n")
    if (args.picture_agents > 0) {
        print("{row}  pictures: {args.picture_agents} agent(s) send one of {args.picture}, encoded at {totals.encodes} counted turn(s) in {totals.encode_ms:.0f} ms\n")
    }
    if (totals.uncounted_cache > 0) {
        print("{row}  NOTE: {totals.uncounted_cache} turn(s) carried no cached count - their whole prompt reads as prefilled\n")
    }
}

def run_load(args : LoadArgs) : int {
    let unfit = unfit_why(args)
    if (!empty(unfit)) {
        print("error: {unfit}\n")
        return 1
    }
    let base = load_text(args.corpus)
    if (empty(base)) {
        print("error: no text in the corpus {empty(args.corpus) ? "(the default one)" : join(args.corpus, ", ")}\n")
        return 1
    }
    let ruler = chars_per_token_at(args.url, args.model_id, base, args.system)
    if (ruler.ratio <= 0.0) {
        print("error: the calibration turns at {args.url} failed - {ruler.why}\n")
        return 1
    }
    let row = empty(args.row_label) ? args.url : args.row_label
    let window_us = int64(args.minutes * 60.0e6)
    let system_chars = int(float(args.system) * ruler.ratio)
    let primed = primed_opening(args, base, system_chars)
    if (!empty(primed.why)) {
        print("error: {primed.why}\n")
        return 1
    }
    print("load_bench: {row}, the system prompt and the tool list are {primed.tokens} prompt tokens, prefilled ahead of the window\n")
    print("load_bench: {row}, {args.agents} agents for {args.minutes:.1f} min, context {args.context}, system {args.system}, read {args.chunk_min}-{args.chunk_max}, terminal {args.terminal_min}-{args.terminal_max}, write {args.reply_min}-{args.reply_max}, note {args.note_min}-{args.note_max}, shares {args.read_share}/{args.terminal_share}/{args.write_share}, thinking {args.no_thinking ? "off" : "on"}, seed {args.seed}, {ruler.ratio:.3f} chars per token\n")
    var jobs <- [for (i in range(args.agents)); AgentJob(url = args.url, model_id = args.model_id, corpus := args.corpus, agent = i, seed = args.seed,
        window_us = window_us, context = args.context, system_chars = system_chars,
        chunk_min = args.chunk_min, chunk_max = args.chunk_max, terminal_min = args.terminal_min, terminal_max = args.terminal_max,
        reply_min = args.reply_min, reply_max = args.reply_max, note_min = args.note_min, note_max = args.note_max,
        step_tokens = args.step_tokens, thinking = !args.no_thinking,
        read_share = args.read_share, terminal_share = args.terminal_share, write_share = args.write_share, chars_per_token = ruler.ratio,
        picture = i < args.picture_agents ? picture_size(args.picture) : int2(0))]
    var turns <- run_agents(jobs)
    delete jobs
    if (!empty(args.raw)) {
        fopen(args.raw, "ab") $(f) {
            if (f != null) {
                for (turn in turns) {
                    f |> fwrite("{sprint_json(turn, false)}\n")
                }
            }
        }
    }
    let totals = totals_of(turns, window_us)
    let unshared = unshared_openings(turns, primed.tokens)
    for (turn in turns) {
        if (!empty(turn.error)) {
            print("{row}  FAILED agent {turn.agent} conversation {turn.conversation} step {turn.step}: {turn.error}\n")
        }
    }
    delete turns
    if (totals.failed > 0) {
        print("{row}  REFUSED: {totals.failed} turn(s) failed - the run reports no totals\n")
        return 1
    }
    if (unshared > 0) {
        print("{row}  REFUSED: {unshared} conversation(s) prefilled the system prompt again where the server held it - the run reports no totals\n")
        return 1
    }
    let seconds = args.minutes * 60.0
    let run = LoadRun(cmd = join(get_command_line_arguments(), " "), url = args.url, row_label = row, minutes = args.minutes,
        agents = args.agents, context = args.context, system = args.system, chunk_min = args.chunk_min, chunk_max = args.chunk_max,
        terminal_min = args.terminal_min, terminal_max = args.terminal_max, reply_min = args.reply_min, reply_max = args.reply_max,
        note_min = args.note_min, note_max = args.note_max, step_tokens = args.step_tokens, thinking = !args.no_thinking,
        read_share = args.read_share, terminal_share = args.terminal_share, write_share = args.write_share, seed = args.seed, chars_per_token = ruler.ratio,
        primed_tokens = primed.tokens, totals = totals,
        pp_per_s = float(totals.prefilled) / seconds, tg_per_s = float(totals.generated) / seconds)
    print_totals(run, args)
    if (!empty(args.out) && !fwrite(args.out, sprint_json(run, true))) {
        print("error: cannot write {args.out}\n")
        return 1
    }
    if (!empty(args.rows) && !fwrite(args.rows, sprint_json(bench_rows(run), true))) {
        print("error: cannot write {args.rows}\n")
        return 1
    }
    return totals.turns == 0 ? 1 : 0
}

[export]
def main : int {
    var r <- parse_args(type<LoadArgs>)
    if (r |> is_err) {
        print("error: {r |> unwrap_err}\n\n")
        print_help(get_command_info(type<LoadArgs>), "load_bench")
        return 1
    }
    let args <- r |> move_unwrap
    if (args.help || empty(args.url)) {
        print_help(get_command_info(type<LoadArgs>), "load_bench")
        return args.help ? 0 : 1
    }
    let stray = unclaimed_flag_refusal(get_user_args(), get_command_info(type<LoadArgs>), "`load_bench --help`")
    if (!empty(stray)) {   // a mistyped flag would run another load under the asked one's name
        print("error: {stray}\n")
        return 1
    }
    return run_load(args)
}
