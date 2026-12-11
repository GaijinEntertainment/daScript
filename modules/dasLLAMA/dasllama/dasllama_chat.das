options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_chat shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_transformer   // the umbrella fires each arch [init] registration; requiring dasllama_common directly would drop them
require dasllama/dasllama_tokenizer  // TokKind — disambiguate the "llama" chat template by backend
require dasllama/dasllama_audio      // AudioTower + encoder: chat sessions can carry an audio tower
require dasllama/dasllama_vision     // VisionImage + geometry/letterbox/normalize for the image turn
require dasllama/dasllama_vision_embedder   // VisionEmbedder: chat sessions can carry a vision arm of any family
require dasllama/dasllama_tools public   // the per-ToolMode wire codecs; public: parse_calls_ returns its ToolReply
require daslib/strings_boost  // join() to assemble a segment / the streamed reply in O(n)
require math   // min/max in the reply-side reasoning matcher

// The chat layer (layer 2). One engine drives every model: create_chat resolves the arch's chat
// template (from the transformer's registry), add_user queues a message, respond renders the turn,
// prefills it, streams the reply, and keeps the whole conversation in the session's KV cache. The
// per-model chat format is data — a ChatTemplate part list — so there is no per-model code here.

//! Who authored a message.
enum Role {
    system
    user
    assistant
    tool
}

//! One conversation turn.
struct Message {
    role : Role = Role.user
    content : string = ""
}

//! A chat conversation over a model: the KV-cache session, the resolved chat template, and the
//! running transcript. A session created with an audio tower (``create_chat(model, tower)``) also
//! owns the tower + encoder scratch and can take ``add_user_audio``.
struct ChatSession {
    session : Session = Session()
    tmpl : ChatTemplate = ChatTemplate()
    close_parts : array<ChatPart>   // how a turn terminates (the user template after its content slot)
    stop_ids : array<int64>         // resolved stop-token ids
    stop_ids_nothink : array<int64> // extra stops in force only while thinking is OFF (tmpl.stop_nothink)
    system : string = ""
    tools_json : array<string>      // verbatim tool JSONs; non-empty => the family's defs block renders on the first turn
    last_call_names : array<string> // the last replayed/emitted call names — pairs results to calls positionally
    pending_results : array<string> // raw tool results awaiting the next render (non-hermes modes frame at render)
    pending_result_names : array<string> // each pending result's function name (tool_call_id mapped back); empty/missing slot falls back to last_call_names
    turn_open : bool = false        // gemma4: the model turn is open after a call — results continue it; anything else closes it first
    pending : string = ""           // the user text awaiting the next respond()
    has_pending : bool = false
    pending_is_tool : bool = false  // pending is a tool-results block: marker-split at render
    first : bool = true             // first turn emits add_bos + the system turn
    max_new : int64 = 256l          // per-reply token budget
    enable_thinking : bool = true   // init from tmpl.think_default; off + a think_suppress form => instruct mode
    preserve_thinking : bool = false   //! a replayed assistant turn renders its think block, the tokens the model generated there
    reasoning_effort : string = ""  //! harmony's `Reasoning:` line when set (`low` | `medium` | `high`); "" follows the thinking flag - `medium` on, `low` off (the template has no off)
    first_opening : int64 = 0l      //! the tokens of the conversation's opening (BOS, prelude, the system turn) a replayed first turn rendered; 0 until one did
    system_head_at : int64 = 0l     //! the tokens of that opening shared beyond its system prompt and tool set: the system text or the tool block, whichever the template writes first (`system_head_opening_`); 0 until a first turn replayed
    think_vocab : bool = false      // the vocab carries the reply-side reasoning markers (resolved at create)
    gate_ok : bool = false          // the think_gate specials resolve in the vocab (true when no gate declared)
    gate_rendered : bool = false    // a consumed turn actually rendered the gate — thinking is armed for the session
    history : array<Message>
    tower : AudioTower = AudioTower()     // d_model == 0 => text-only chat
    enc : EncoderState = EncoderState()   // encoder scratch (sized once at create)
    audio_rows : array<float>             // encoded soft tokens awaiting the next respond()
    n_audio_rows : int64                  // row count in audio_rows (each tower.proj_dim wide)
    embedder : VisionEmbedder = VisionEmbedder()   // kind == none => no vision arm
    embedder_scratch : VisionState = VisionState()
    @pool @exact_size image_rows : array<float>             // encoded image soft tokens awaiting the next respond()
    n_image_rows : int64                  // row count in image_rows (each vision.proj_dim wide)
    image_grid : int2                     // the merged nx×ny when the family ropes with grid positions (qwen mrope); (0,0) = sequential
    pending_spans : array<MediaMark>      // media the pending user turn carries INLINE: each span's positions render among the turn's tokens
}

//! One media span a user turn carries inline: `n_rows` positions keyed by the media's content hash, spliced after
//! `text_before` bytes of the turn's text under the family's image or audio markers (none for a bare span).
struct MediaMark {
    key : uint64
    n_rows : int64
    text_before : int
    is_image : bool
    bare : bool
}

//! The prompt entry that stands for row `row` of the media keyed `key`: never a vocab id (below zero), the same for the
//! same media at the same row, so a prefix match runs across a span as it does across text.
def media_position_id(key : uint64; row : int64) : int64 {
    let h = hash_combine64(key, uint64(row))
    return -2l - int64(h >> 2ul)
}

//! whether a prompt entry stands for a media row rather than a token
def is_media_position(id : int64) : bool => id < -1l

// Stated rather than inferred: the tower holds borrowed planes, and a generated teardown
// would force every module that deletes a ChatSession to see the plane finalizers too.
// Each field's own finalizer does the real work — this only names them in one place.
def finalize(var c : ChatSession) {
    delete c.session
    delete c.tmpl
    delete c.close_parts
    delete c.stop_ids
    delete c.stop_ids_nothink
    delete c.tools_json
    delete c.last_call_names
    delete c.pending_results
    delete c.pending_result_names
    delete c.history
    delete c.tower
    delete c.enc
    delete c.audio_rows
    delete c.embedder
    delete c.embedder_scratch
    delete c.image_rows
    delete c.pending_spans
}

// ===== Chat-template resolution =====

// The Zephyr / TinyLlama-chat template. Its <|system|>/<|user|>/<|assistant|> markers are plain
// SentencePiece text (not vocab tokens — only </s> is a real id), so they render as text segments.
def private zephyr_chat_template() : ChatTemplate {
    var ct = ChatTemplate()
    ct.add_bos = true   // <s>
    ct.system.parts <- [chat_text("<|system|>\n"), chat_content(), chat_special("</s>")]
    ct.user.parts <- [chat_text("\n<|user|>\n"), chat_content(), chat_special("</s>")]
    ct.assistant_open.parts <- [chat_text("\n<|assistant|>\n")]
    ct.stop <- ["</s>"]
    return <- ct
}

// The Mistral-Instruct template (v0.3). [INST] / [/INST] are control tokens in the v0.3 vocab, so
// they render as specials. No system role — the renderer folds it into the first user turn.
def private mistral_instruct_template() : ChatTemplate {
    var ct = ChatTemplate()
    ct.add_bos = true   // <s>
    ct.user.parts <- [chat_special("[INST]"), chat_text(" "), chat_content(), chat_text(" "), chat_special("[/INST]")]
    ct.assistant_close.parts <- [chat_special("</s>")]   // [INST] wraps USER turns; assistant turns end with EOS
    ct.tool_mode = ToolMode.mistral   // the v0.3+ vocab carries the [TOOL_CALLS]-family control tokens
    ct.tool_call_open = "["   // the call array's bracket: a live stream holds back from it - the [TOOL_CALLS] control token itself never reaches the decoded text
    ct.stop <- ["</s>"]
    return <- ct
}

// The Mistral v7-tekken template (Voxtral, Mistral-Small-3.x): [INST]content[/INST] with NO
// spacing, [SYSTEM_PROMPT]…[/SYSTEM_PROMPT] system role. Detected BY NAME ("mistral-v7-tekken"),
// not Jinja. Audio spans open with [BEGIN_AUDIO] and have no closing marker (the voxtral shape).
def private mistral_v7_tekken_template() : ChatTemplate {
    var ct = ChatTemplate()
    ct.add_bos = true   // <s>
    ct.system.parts <- [chat_special("[SYSTEM_PROMPT]"), chat_content(), chat_special("[/SYSTEM_PROMPT]")]
    ct.user.parts <- [chat_special("[INST]"), chat_content(), chat_special("[/INST]")]
    ct.assistant_close.parts <- [chat_special("</s>")]   // assistant turns close with EOS, not [/INST]
    ct.audio_pre.parts <- [chat_special("[BEGIN_AUDIO]")]
    ct.tool_mode = ToolMode.mistral   // the tekken vocab carries the v0.3 [TOOL_CALLS] family; a vocab without it demotes at create
    ct.tool_call_open = "["
    ct.stop <- ["</s>"]
    return <- ct
}

// Name a template kind by sniffing the GGUF's embedded Jinja source for each family's distinctive
// marker — detection only, the Jinja is never executed. Resolves fine-tunes and arch-name
// collisions (a Mistral GGUF is arch "llama" but spells [INST]); checked most-specific first.
def private detect_chat_kind(src : string) : string {
    return "llama" if (contains(src, "<|start_header_id|>"))            // Llama-3 instruct
    return "gpt-oss" if (contains(src, "<|channel|>"))                  // gpt-oss Harmony channel format
    return "qwen2" if (contains(src, "<|im_start|>"))                   // ChatML (Qwen family, TinyLlama v0.3, ...)
    return "gemma4" if (contains(src, "<|turn>"))                       // Gemma-4 channel-based turn format
    return "gemma2" if (contains(src, "<start_of_turn>"))               // Gemma (2 and 3 share the turn shape)
    return "phi3" if (contains(src, "<|end|>"))                         // Phi-3
    // v7-tekken BY NAME (Voxtral stores the upstream alias, not Jinja), or by SHAPE (Medium 3.5)
    return "mistral-v7-tekken" if (contains(src, "v7-tekken") || contains(src, "[SYSTEM_PROMPT]"))
    return "mistral-instruct" if (contains(src, "[INST]"))              // Mistral instruct
    return "glm4moe" if (contains(src, "[gMASK]<sop>"))                 // GLM-4.5 family (spells <|user|> too — before Zephyr)
    return "zephyr" if (contains(src, "<|user|>"))                      // Zephyr / TinyLlama-chat
    return ""
}

def private chat_template_of_kind(kind : string) : ChatTemplate {
    return <- mistral_v7_tekken_template() if (kind == "mistral-v7-tekken")
    return <- mistral_instruct_template() if (kind == "mistral-instruct")
    return <- zephyr_chat_template() if (kind == "zephyr")
    return <- arch_chat(kind)
}

//! the literal system text of the first `opener` ... `<|im_end|>` span of a template that holds no Jinja expression;
//! `quoted`: the span sits inside a string literal, where a quote ends the literal and an expression follows
def private chatml_literal_system(src, opener : string; quoted : bool) : string {
    var text = ""
    peek_data(src) $(d) {
        var at = find(d, opener)
        while (at >= 0) {
            let from = at + length(opener)
            let to = find(d, "<|im_end|>", from)
            break if (to < 0)
            text = chatml_literal(src, from, to, quoted)
            break if (!empty(text))
            at = find(d, opener, at + 1)
        }
    }
    return text
}

//! `src[from, to)` where it is literal text, "" where a Jinja expression sits in it (the caller's own system turn)
def private chatml_literal(src : string; from, to : int; quoted : bool) : string {
    let text = slice(src, from, to)
    let expr = find(text, "\{") >= 0 || (quoted && (find(text, "'") >= 0 || find(text, "\"") >= 0))
    return expr ? "" : text
}

//! The system text a ChatML template states for a conversation that opens with no system message, "" where it
//! states none; the newline after the role is written out in a template's text and escaped in its string literals
def private chatml_default_system(src : string) : string {
    let plain = chatml_literal_system(src, "<|im_start|>system\n", false)
    return empty(plain) ? chatml_literal_system(src, "<|im_start|>system\\n", true) : plain
}

//! `src` from `at` up to the next `stop`, "" where either is missing
def private text_between(src, open, stop : string) : string {
    let at = find(src, open)
    return "" if (at < 0)
    let from = at + length(open)
    let to = find(src, stop, from)
    return to < 0 ? "" : slice(src, from, to)
}

//! The header a Llama-3.1+ template writes into every system turn, read off the template: its knowledge-cutoff line,
//! and the date line's fixed date where the template has no clock to ask. A template with no such header (Llama-3.0)
//! leaves the fields as they stand.
def private llama_system_header(src : string; var ct : ChatTemplate) {
    let cutoff = text_between(src, "Cutting Knowledge Date: ", "\\n")
    return if (empty(cutoff) || find(src, "Today Date: ") < 0)
    ct.system_lead = "Cutting Knowledge Date: {cutoff}\n"
    ct.system_dated = true
    ct.system_date = find(src, "strftime_now") >= 0 ? "" : text_between(src, "set date_string = \"", "\"")
}

//! The chat template for a loaded model: sniff the GGUF's embedded `tokenizer.chat_template`
//! first, falling back to the arch heuristic. GGUF general.architecture is "llama" for both
//! Llama-3 (BPE) and Llama-2 (SentencePiece), so the fallback disambiguates by tokenizer backend.
def chat_template(m : Model) : ChatTemplate {
    let kind = detect_chat_kind(m.chat_template_str)
    if (!empty(kind)) {
        var ct <- chat_template_of_kind(kind)
        if (kind == "gemma4" && find(m.chat_template_str, "thought\\n<channel|>") < 0) {
            // the E-series template opens a non-thinking model turn bare, where the larger models' closes an empty
            // thought channel first: with that channel ahead of it an E-series model writes its reasoning as the answer
            ct.assistant_open.parts := ct.assistant_open_think.parts
        }
        if (kind == "llama") {
            llama_system_header(m.chat_template_str, ct)
        }
        if (kind == "qwen2" && contains(m.chat_template_str, QWEN4_LEVEL_LINE)) {
            qwen4_chat(ct)
        } elif (kind == "qwen2") {
            ct.default_system = chatml_default_system(m.chat_template_str)
            //! the Qwen3.5/3.6 template: <function=NAME> call blocks and the tools ahead of the system text as `tojson` lines; the
            //! Qwen3-Coder template writes the same call blocks but its tools as `<function>\n<name>` XML after the system text
            if (contains(m.chat_template_str, "<parameter=") && !contains(m.chat_template_str, "<function>\n<name>")) {
                xml_function_tools(ct)
            }
            let gen = rfind(m.chat_template_str, "add_generation_prompt")
            if (gen >= 0) {
                let tail = slice(m.chat_template_str, gen)
                let hybrid = contains(tail, "enable_thinking")
                if (!hybrid) {
                    ct.think_suppress.parts |> clear()
                    if (!contains(tail, "<think>")) {
                        ct.think_mode = ThinkMode.none
                        ct.think_default = false
                        ct.think_open = ""
                        ct.think_close = ""
                    }
                }
            }
        }
        return <- ct
    }
    if (m.arch == "llama" && m.tok.kind == TokKind.spm) {
        return <- zephyr_chat_template()
    }
    return <- arch_chat(m.arch)
}

// ===== Renderer: ChatTemplate part list -> token ids =====

// Encode each maximal run of text/content between special tokens as ONE segment — matches how
// upstream tokenizes a templated prompt (BPE/SPM merges do not cross special-token boundaries).
def private render_parts(m : Model; parts : array<ChatPart>; content : string; var out : array<int64>) {
    var seg : array<string>   // the current text run, flushed (encoded as one segment) at each special
    for (p in parts) {
        if (p.kind == ChatPartKind.special) {
            if (!empty(seg)) {
                out |> push_from(encode_(m, join(seg, ""), false, false))
                seg |> clear()
            }
            let id = special_id(m, p.s)
            if (id < 0l) {
                panic("dasLLAMA chat: template special token '{p.s}' not in the model vocab")
            }
            out |> push(id)
        } elif (p.kind == ChatPartKind.content) {
            seg |> push(content)
        } else {
            seg |> push(p.s)
        }
    }
    if (!empty(seg)) {
        out |> push_from(encode_(m, join(seg, ""), false, false))
    }
}

// Split `s` into template parts at every marker that resolves in the vocab — HF added-token
// splitting: vocab markers tokenize as their ids, the prose around them as text (encode() does
// not match added tokens inline). Markers absent from the vocab stay in the text run.
def private split_on_markers(m : Model; s : string; markers; var parts : array<ChatPart>) {
    peek_data(s) $(d) {
        var pos = 0
        let n = length(d)
        while (pos < n) {
            var best = -1
            var best_mark = ""
            for (mk in markers) {
                if (!empty(mk) && special_id(m, mk) >= 0l) {
                    let f = find(d, mk, pos)
                    if (f >= 0 && (best < 0 || f < best)) {
                        best = f
                        best_mark = mk
                    }
                }
            }
            if (best < 0) {
                break
            }
            if (best > pos) {
                parts |> push(chat_text(slice(d, pos, best)))
            }
            parts |> push(chat_special(best_mark))
            pos = best + length(best_mark)
        }
        if (pos < n) {
            parts |> push(chat_text(slice(d, pos, n)))
        }
    }
}

// The hermes marker set: the call/response pair from the template's tool fields.
def private split_on_tool_markers(m : Model; c : ChatSession; s : string; var parts : array<ChatPart>) {
    split_on_markers(m, s, fixed_array(c.tmpl.tool_call_open, c.tmpl.tool_call_close,
                                       c.tmpl.tool_resp_open, c.tmpl.tool_resp_close), parts)
}

// Render a turn with its content slot replaced by pre-split parts.
def private render_parts_spliced(m : Model; turn_parts : array<ChatPart>; spliced : array<ChatPart>; var out : array<int64>) {
    var parts : array<ChatPart>
    parts |> reserve(length(turn_parts) + length(spliced))
    for (p in turn_parts) {
        if (p.kind == ChatPartKind.content) {
            parts |> push_from(spliced)
        } else {
            parts |> push(p)
        }
    }
    render_parts(m, parts, "", out)
    delete parts
}

// The vocab carries the reply-side reasoning markers — resolved once at create. A thinking
// declaration on a vocab without the markers (qwen2/2.5 share chatml_chat) stays INERT: the
// reply matcher must not arm, or a literal "<think>" echo reclassifies a non-thinking reply.
def private think_vocab_ok(m : Model; tmpl : ChatTemplate) : bool {
    if (tmpl.think_mode == ThinkMode.none) {
        return false
    }
    if (tmpl.think_mode == ThinkMode.channel_switch) {
        return special_id(m, HARMONY_CH) >= 0l
    }
    if (tmpl.think_mode == ThinkMode.symmetric) {
        return special_id(m, tmpl.think_open) >= 0l && special_id(m, tmpl.think_close) >= 0l
    }
    return special_id(m, tmpl.think_close) >= 0l   // asymmetric: the closer special fingerprints the family
}

// The tool mode's CONTROL specials resolve in the vocab — once at create (think_vocab_ok's twin).
// Missing ones (a v0.1 [INST] tune without the v0.3 [TOOL_CALLS] family) demote to ToolMode.none:
// renders would panic, the server 400s honestly. Hermes needs none — its markers degrade to text.
def private tool_vocab_ok(m : Model; tmpl : ChatTemplate) : bool {
    let mode = tmpl.tool_mode
    if (mode == ToolMode.harmony) {
        return (special_id(m, "<|start|>") >= 0l && special_id(m, "<|channel|>") >= 0l
            && special_id(m, "<|message|>") >= 0l && special_id(m, "<|end|>") >= 0l
            && special_id(m, "<|call|>") >= 0l)
    }
    if (mode == ToolMode.gemma4) {
        return (special_id(m, "<|tool>") >= 0l && special_id(m, "<tool|>") >= 0l
            && special_id(m, "<|tool_call>") >= 0l && special_id(m, "<tool_call|>") >= 0l
            && special_id(m, "<|tool_response>") >= 0l && special_id(m, "<tool_response|>") >= 0l)
    }
    if (mode == ToolMode.mistral) {
        return (special_id(m, "[TOOL_CALLS]") >= 0l && special_id(m, "[TOOL_RESULTS]") >= 0l
            && special_id(m, "[/TOOL_RESULTS]") >= 0l && special_id(m, "[AVAILABLE_TOOLS]") >= 0l
            && special_id(m, "[/AVAILABLE_TOOLS]") >= 0l)
    }
    if (mode == ToolMode.llama_json) {
        return (special_id(m, "<|start_header_id|>") >= 0l && special_id(m, "<|end_header_id|>") >= 0l
            && special_id(m, "<|eot_id|>") >= 0l)
    }
    return true
}

def private parts_vocab_ok(m : Model; parts : array<ChatPart>) : bool {
    for (p in parts) {
        if (p.kind == ChatPartKind.special && special_id(m, p.s) < 0l) {
            return false
        }
    }
    return true
}

def private gate_vocab_ok(m : Model; tmpl : ChatTemplate) : bool => parts_vocab_ok(m, tmpl.think_gate.parts)

//! True when every image span marker resolves in the vocab — probe it at create (the way
//! `create_chat(model, embedder)` does), so a stripped checkpoint fails there instead of
//! panicking mid-render on a serving thread.
def image_vocab_ok(m : Model; tmpl : ChatTemplate) : bool => (
    parts_vocab_ok(m, tmpl.image_pre.parts) && parts_vocab_ok(m, tmpl.image_post.parts))

//! ``image_vocab_ok``'s AUDIO twin: every audio span marker resolves in the vocab.
def audio_vocab_ok(m : Model; tmpl : ChatTemplate) : bool => (
    parts_vocab_ok(m, tmpl.audio_pre.parts) && parts_vocab_ok(m, tmpl.audio_post.parts))

// The thinking gate (gemma-4's <|think|> opening the system turn) renders THIS turn: first turn,
// thinking on, gate declared with its specials in the vocab, and a system turn to carry it.
def private think_gate_now(c : ChatSession) : bool {
    return (c.first && c.enable_thinking && c.gate_ok
        && !empty(c.tmpl.think_gate.parts) && !empty(c.tmpl.system.parts))
}

// The NEXT turn is a THINKING turn: toggle on, the vocab carries the reply markers, and — for
// gate families (gemma-4) — the gate rendered on a consumed turn or renders this turn. A gate
// that never entered the context (mid-conversation toggle) stays instruct.
def private think_turn_active_(c : ChatSession) : bool {
    if (!c.enable_thinking || !c.think_vocab) {
        return false
    }
    if (empty(c.tmpl.think_gate.parts)) {
        return true
    }
    return c.gate_rendered || think_gate_now(c)
}

// The assistant opener: on a GENERATION prompt of a thinking turn the arch's alternate opener when it declares one
// (gemma-4's bare model header; Qwen3.5/3.6's header with the think block opened), else the standard opener - a
// replayed turn always takes the standard one, its think block riding the replay text
def private render_assistant_open(m : Model; c : ChatSession; var out : array<int64>; generation : bool = true) {
    if (generation && think_turn_active_(c) && !empty(c.tmpl.assistant_open_think.parts)) {
        render_parts(m, c.tmpl.assistant_open_think.parts, "", out)
    } else {
        render_parts(m, c.tmpl.assistant_open.parts, "", out)
    }
}

// The system-turn content on the first turn: the user system prompt, and — for the HERMES tool
// mode — the tool block wrapping the verbatim tool JSONs (one per line, the Qwen shape). The
// other modes place their definitions elsewhere (developer turn, <|tool> blocks, user prefix).
def private system_content(c : ChatSession; with_tools : bool = true; with_text : bool = true) : string {
    let said = !with_text ? "" : (empty(c.system) ? c.tmpl.default_system : c.system)
    let base = c.tmpl.system_dated ? dated_system(c, said) : said
    let mode = c.tmpl.tool_mode
    if (empty(c.tools_json) || !with_tools || (mode != ToolMode.hermes && mode != ToolMode.xml_function)) {
        return base
    }
    return tools_under_text(c, base) if (mode != ToolMode.xml_function)
    // the tool block opens the turn, a definition a line in the template's `tojson` shape, the system text after it
    var parts : array<string>
    parts |> reserve(length(c.tools_json) + 2)
    parts |> push(c.tmpl.tool_sys_prelude)
    parts |> push_from(c.tools_json)
    parts |> push(empty(base) ? c.tmpl.tool_sys_epilogue : "{c.tmpl.tool_sys_epilogue}\n\n{base}")
    let s = join(parts, "\n")
    delete parts
    return s
}

//! the tool block under `lead`: the text, two newlines, the block's opener, a definition a line, its closer; the block alone
//! where `lead` is empty
def private tools_under_text(c : ChatSession; lead : string) : string {
    var parts : array<string>
    parts |> reserve(length(c.tools_json) + 2)
    parts |> push(empty(lead) ? c.tmpl.tool_sys_prelude : "{lead}\n\n{c.tmpl.tool_sys_prelude}")
    parts |> push_from(c.tools_json)
    parts |> push(c.tmpl.tool_sys_epilogue)
    let s = join(parts, "\n")
    delete parts
    return s
}

var private g_chat_date = ""   //! the date a dated system turn states in place of today's (`set_chat_date_`)

//! Pin the date a dated system turn states ("26 Jul 2024"); "" returns it to the day the turn renders. For a caller
//! whose prompt must not move with the calendar: a test's pinned stream, a benchmark's fixed prompt.
def set_chat_date_(date : string) {
    g_chat_date = date
}

//! A Llama-3.1+ system turn's content: the environment line a tool-carrying turn opens with, the template's lead
//! (its knowledge-cutoff line), the date line, then the caller's system text.
def private dated_system(c : ChatSession; said : string) : string {
    let date = !empty(g_chat_date) ? g_chat_date : (!empty(c.tmpl.system_date) ? c.tmpl.system_date : format_time(get_clock(), "%d %b %Y"))   // clock: control — the date the turn states, not timing
    return "{empty(c.tools_json) ? "" : "Environment: ipython\n"}{c.tmpl.system_lead}Today Date: {date}\n\n{strip(said)}"
}

//! the level a conversation's opening states: `off` on a turn that does not think, else the level set - `minimal` reads as
//! `low`, `medium` and no level as the template's own default, `high`
def private effort_level_(c : ChatSession) : string {
    return "off" if (!think_turn_active_(c))
    let e = c.reasoning_effort
    return e == "xhigh" || e == "low" ? e : "high"
}

//! The opening of a template that states the reasoning level (`effort_lead`): a system turn with the level line and, two
//! newlines under it, the tool block; then the caller's system text as a system turn of its own.
def private render_effort_opening(m : Model; c : ChatSession; var out : array<int64>; with_tools, with_text : bool) {
    let line = "{c.tmpl.effort_lead}{effort_level_(c)}."
    if (empty(c.tools_json) || !with_tools || c.tmpl.tool_mode == ToolMode.none) {
        render_parts(m, c.tmpl.system.parts, line, out)
    } else {
        var sp : array<ChatPart>
        split_on_tool_markers(m, c, tools_under_text(c, line), sp)
        render_parts_spliced(m, c.tmpl.system.parts, sp, out)
        delete sp
    }
    if (with_text && !empty(c.system)) {
        render_parts(m, c.tmpl.system.parts, c.system, out)
    }
}

// The first-turn system block, shared by the text and audio prompt paths: the think gate spliced
// before the content, tool markers split where declared. Returns the text to FOLD into the user
// turn instead when the family has no system role (gemma-2/3); "" = rendered or nothing to do.
def private render_system_turn(m : Model; c : ChatSession; var out : array<int64>; with_tools : bool = true; with_text : bool = true) : string {
    if (!empty(c.tmpl.effort_lead)) {
        render_effort_opening(m, c, out, with_tools, with_text)
        return ""
    }
    let tool_mode = empty(c.tools_json) || !with_tools ? ToolMode.none : c.tmpl.tool_mode
    let harmony = c.tmpl.tool_mode == ToolMode.harmony   //! the family's, tools or none: its system turn is the template's own text, the user's prompt a developer turn
    var sys = system_content(c, with_tools, with_text)
    if (harmony) {
        sys = harmony_system_body(harmony_reasoning_level(c), tool_mode == ToolMode.harmony)
    }
    let gate = think_gate_now(c)   // gate implies a declared system turn — it renders even with no prompt text
    let force = harmony || tool_mode == ToolMode.gemma4
    if (!gate && !force && (empty(sys) || empty(c.tmpl.system.parts))) {
        return sys
    }
    var sp : array<ChatPart>
    if (gate) {
        sp := c.tmpl.think_gate.parts
    }
    if (tool_mode == ToolMode.hermes || tool_mode == ToolMode.xml_function) {
        // the tool block quotes the call markers (format instructions) — marker-split
        split_on_tool_markers(m, c, sys, sp)
    } else {
        if (!empty(sys)) {
            sp |> push(chat_text(sys))
        }
        if (tool_mode == ToolMode.gemma4) {
            // one <|tool>declaration:...<tool|> block per tool, quote tokens as specials
            sp |> reserve(length(sp) + length(c.tools_json) * 8)
            for (tj in c.tools_json) {
                sp |> push(chat_special("<|tool>"))
                split_on_markers(m, gemma4_tool_declaration(tj), fixed_array("<|\"|>"), sp)
                sp |> push(chat_special("<tool|>"))
            }
        }
    }
    render_parts_spliced(m, c.tmpl.system.parts, sp, out)
    delete sp
    if (harmony && (!empty(c.system) || tool_mode == ToolMode.harmony)) {
        // the developer turn: # Instructions (the user system prompt) + # Tools (the namespace), each when there is one
        let dev = build_string() $(w) {
            if (!empty(c.system)) {
                w |> write("# Instructions\n\n{c.system}")
            }
            if (tool_mode == ToolMode.harmony) {
                w |> write("{empty(c.system) ? "" : "\n\n"}# Tools\n\n{harmony_tools_namespace(c.tools_json)}")
            }
        }
        var dp <- [chat_special("<|start|>"), chat_text("developer"), chat_special("<|message|>"),
                   chat_text(dev), chat_special("<|end|>")]
        render_parts(m, dp, "", out)
        delete dp
    }
    return ""
}

// The hermes user-turn framing of the queued results (what add_tool_results_ puts in c.pending).
def private hermes_results_text(c : ChatSession) : string {
    var parts : array<string>
    parts |> reserve(length(c.pending_results))
    for (r in c.pending_results) {
        parts |> push("{c.tmpl.tool_resp_open}\n{r}\n{c.tmpl.tool_resp_close}")
    }
    let s = join(parts, "\n")
    delete parts
    return s
}

//! Answers the opening's length (a first turn's BOS, prelude, system turn); CONST on `c`: render_turn_ re-renders, so renders match.
// A conversation's opening: BOS, the prelude (glm4moe: [gMASK]<sop>) and the system turn, with or without the tool
// block, with or without the system text. Answers the text a template with no system role folds into the first user turn.
def private render_opening(m : Model; c : ChatSession; var out : array<int64>; with_tools : bool = true; with_text : bool = true) : string {
    if (c.tmpl.add_bos) {
        out |> push(bos_id(m))
    }
    if (!empty(c.tmpl.prelude.parts)) {
        render_parts(m, c.tmpl.prelude.parts, "", out)
    }
    return render_system_turn(m, c, out, with_tools, with_text)
}

//! The tokens of a first turn's opening shared beyond its system prompt and tool set: whichever the template writes
//! first - the system text ahead of a Hermes tool block, the tool block ahead of a Qwen3.5/3.6 system text - rendered
//! without the tools and without the text, each matched against the whole. The whole opening with no tools in the turn; 0 after the first turn.
def private system_head_opening_(m : Model; c : ChatSession) : int64 {
    if (!c.first) {
        return 0l
    }
    var full, bare, tools : array<int64>
    render_opening(m, c, full, true)
    if (empty(c.tools_json)) {
        return long_length(full)
    }
    render_opening(m, c, bare, false)
    render_opening(m, c, tools, true, false)
    return max(common_prefix_len(full, bare), common_prefix_len(full, tools))   //! token lists, never texts: a tokenizer may merge at a junction
}

//! the turn's tokens appended to `out`; `opening` the first turn's opening (0 after it), `messages_end` the count through
//! the turn's close, ahead of the generation prompt
def private render_prompt(m : Model; c : ChatSession; var out : array<int64>; with_assistant_open : bool = true; generation : bool = true) : tuple<opening : int64; messages_end : int64> {
    let base = long_length(out)
    var user_content = c.pending
    if (c.first) {
        let fold = render_opening(m, c, out)
        if (!empty(fold)) {
            user_content = "{fold}\n\n{c.pending}"   // no system role (Gemma): fold into the first user turn
        }
        if (!empty(c.tools_json)) {
            if (c.tmpl.tool_mode == ToolMode.mistral) {
                // defs segment BEFORE the first [INST] (canonical: before the LAST — see tool_formats_plan.md)
                var dp : array<ChatPart>
                split_on_markers(m, mistral_defs_text(c.tools_json), fixed_array("[AVAILABLE_TOOLS]", "[/AVAILABLE_TOOLS]"), dp)
                render_parts(m, dp, "", out)
                delete dp
            } elif (c.tmpl.tool_mode == ToolMode.llama_json) {
                user_content = "{llama_json_defs_text(c.tools_json)}\n\n{user_content}"
            }
        }
    }
    let opening = c.first ? long_length(out) - base : 0l
    let mode = c.tmpl.tool_mode
    // results a later add_user displaced ([…, tool, user]): their turn renders first, in transcript order
    if (!empty(c.pending_results) && !c.pending_is_tool) {
        if (!empty(c.tmpl.tool_result.parts)) {
            render_result_turns(m, c, out)
        } elif (mode == ToolMode.hermes || mode == ToolMode.xml_function || mode == ToolMode.none) {
            var rp : array<ChatPart>
            split_on_tool_markers(m, c, hermes_results_text(c), rp)
            render_parts_spliced(m, c.tmpl.user.parts, rp, out)
            delete rp
        } else {
            render_tool_results(m, c, out)
        }
    }
    // an open model turn not continued by results (gemma4 calls answered with user text) closes now
    if (c.turn_open && !c.pending_is_tool) {
        render_parts(m, c.close_parts, "", out)
    }
    if (c.pending_is_tool && !empty(c.tmpl.tool_result.parts)) {
        render_result_turns(m, c, out)
    } elif (c.pending_is_tool && mode != ToolMode.hermes && mode != ToolMode.xml_function && mode != ToolMode.none) {
        render_tool_results(m, c, out)   // these modes frame their own results turn, no user frame
    } elif (c.pending_is_tool) {
        // hermes/xml_function/none results ride the user turn frames, marker-split (none: empty markers = plain text)
        var tp : array<ChatPart>
        split_on_tool_markers(m, c, user_content, tp)
        render_parts_spliced(m, c.tmpl.user.parts, tp, out)
        delete tp
    } elif (!empty(c.pending_spans)) {
        render_user_spans(m, c, user_content, out)
    } else {
        render_parts(m, c.tmpl.user.parts, user_content, out)
    }
    let messages_end = long_length(out) - base
    if (c.pending_is_tool && mode == ToolMode.gemma4) {
        if (think_turn_active_(c)) {
            //! the open model turn: a thinking turn's generation re-opens the thought channel (canonical); a replayed turn writes its content straight after the response block
            if (generation) {
                var gp <- [chat_special("<|channel>"), chat_text("thought\n")]
                render_parts(m, gp, "", out)
                delete gp
            }
        } elif (with_assistant_open) {
            //! off the canonical template, which leaves the turn open after the response block with nothing to follow: an
            //! E-series model then ends the turn at once (`<turn|>` is its greedy pick on every such prompt); closed and
            //! reopened as a new model turn it answers
            render_parts(m, c.close_parts, "", out)
            render_assistant_open(m, c, out, generation)
        }
    } elif (with_assistant_open) {
        render_assistant_open(m, c, out, generation)
    }
    return (opening = opening, messages_end = messages_end)
}

//! The user turn with its media spans inline: the turn's text cut at each span's offset, the span's marker pair around
//! its position ids. A text chunk breaks at a span, so no BPE merge crosses one; text a family folds ahead of the
//! user text (a system prompt with no role of its own) rides ahead of the first span.
def private render_user_spans(m : Model; c : ChatSession; user_content : string; var out : array<int64>) {
    var inscope lead, after : array<ChatPart>
    var seen = false
    for (p in c.tmpl.user.parts) {
        if (p.kind == ChatPartKind.content) {
            seen = true
        } elif (seen) {
            after |> push(p)
        } else {
            lead |> push(p)
        }
    }
    let folded = length(user_content) - length(c.pending)
    var cur = 0
    for (sp in c.pending_spans) {
        let cut = folded + clamp(sp.text_before, cur - folded, length(c.pending))
        if (cut > cur) {
            lead |> push(chat_content())
        }
        if (!sp.bare) {
            lead |> push_from(sp.is_image ? c.tmpl.image_pre.parts : c.tmpl.audio_pre.parts)
        }
        render_user_span_text(m, lead, user_content, cur, cut, out)
        out |> reserve(long_length(out) + sp.n_rows)
        for (r in range64(sp.n_rows)) {
            out |> push(media_position_id(sp.key, r))
        }
        lead |> clear()
        if (!sp.bare) {
            lead |> push_from(sp.is_image ? c.tmpl.image_post.parts : c.tmpl.audio_post.parts)
        }
        cur = cut
    }
    lead |> push(chat_content())
    lead |> push_from(after)
    render_user_span_text(m, lead, user_content, cur, length(user_content), out)
}

//! `parts` rendered over `text[from, to)`
def private render_user_span_text(m : Model; parts : array<ChatPart>; text : string; from, to : int; var out : array<int64>) {
    render_parts(m, parts, to > from ? slice(text, from, to) : "", out)
}

//! each pending tool result as a turn of its own, in the template's `tool_result` frame
def private render_result_turns(m : Model; c : ChatSession; var out : array<int64>) {
    for (r in c.pending_results) {
        render_parts(m, c.tmpl.tool_result.parts, r, out)
    }
}

// The pending tool results in the family's own framing (everything but hermes): harmony/llama
// result turns, gemma-4's in-turn response blocks, mistral's bracket pair. Explicit names
// (tool_call_id mapped back) win; missing ones pair to the last call set positionally, then `unknown`.
def private render_tool_results(m : Model; c : ChatSession; var out : array<int64>) {
    var bp : array<ChatPart>
    bp |> reserve(length(c.pending_results) * 8)
    var idx = 0
    for (r in c.pending_results) {
        var name = "unknown"
        if (idx < length(c.pending_result_names) && !empty(c.pending_result_names[idx])) {
            name = c.pending_result_names[idx]
        } elif (idx < length(c.last_call_names)) {
            name = c.last_call_names[idx]
        }
        idx ++
        if (c.tmpl.tool_mode == ToolMode.harmony) {
            bp |> push(chat_special("<|start|>"))
            bp |> push(chat_text(harmony_result_header(name)))
            bp |> push(chat_special("<|channel|>"))
            bp |> push(chat_text("commentary"))
            bp |> push(chat_special("<|message|>"))
            bp |> push(chat_text(json_value_or_quoted(r)))
            bp |> push(chat_special("<|end|>"))
        } elif (c.tmpl.tool_mode == ToolMode.gemma4) {
            bp |> push(chat_special("<|tool_response>"))
            split_on_markers(m, gemma4_response_dsl(name, r), fixed_array("<|\"|>"), bp)
            bp |> push(chat_special("<tool_response|>"))
        } elif (c.tmpl.tool_mode == ToolMode.mistral) {
            bp |> push(chat_special("[TOOL_RESULTS]"))
            bp |> push(chat_text(r))
            bp |> push(chat_special("[/TOOL_RESULTS]"))
        } else {   // llama_json: the ipython role turn, string results JSON-quoted
            bp |> push(chat_special("<|start_header_id|>"))
            bp |> push(chat_text("ipython"))
            bp |> push(chat_special("<|end_header_id|>"))
            bp |> push(chat_text("\n\n{json_value_or_quoted(r)}"))
            bp |> push(chat_special("<|eot_id|>"))
        }
    }
    render_parts(m, bp, "", out)
    delete bp
}

//! Render an AUDIO turn's prefill as two spans around the soft-token splice point — the text
//! chunks break at the media boundary so BPE merges never cross the media (the llama-mtmd-cli
//! shape). Public with ``create_chat_renderer_``: the render-only seam.
def render_prompt_audio(m : Model; c : ChatSession; var head : array<int64>; var tail : array<int64>; text_before : int = 0) {
    render_prompt_media(m, c, c.tmpl.audio_pre.parts, c.tmpl.audio_post.parts, head, tail, text_before)
}

//! Render an IMAGE turn's prefill: same two-span contract as ``render_prompt_audio`` (gemma-4:
//! `<|image>` … `<image|>`).
def render_prompt_image(m : Model; c : ChatSession; var head : array<int64>; var tail : array<int64>; text_before : int = 0) {
    render_prompt_media(m, c, c.tmpl.image_pre.parts, c.tmpl.image_post.parts, head, tail, text_before)
}

//! Two spans around the media splice (head before, tail after): the text chunks break at the media, so no BPE merge
//! crosses it. `text_before` bytes of the pending user text render ahead of the media: 0 puts it at the head of the turn.
def private render_prompt_media(m : Model; c : ChatSession; pre_parts, post_parts : array<ChatPart>;
                                var head : array<int64>; var tail : array<int64>; text_before : int = 0) {
    if (c.first && c.tmpl.add_bos) {
        head |> push(bos_id(m))
    }
    if (c.first && !empty(c.tmpl.prelude.parts)) {   // conversation-start prelude (glm4moe: [gMASK]<sop>)
        render_parts(m, c.tmpl.prelude.parts, "", head)
    }
    var user_content = c.pending
    if (c.first) {
        let fold = render_system_turn(m, c, head)
        if (!empty(fold)) {
            user_content = "{fold}\n\n{c.pending}"
        }
    }
    var before, after : array<ChatPart>
    var seen = false
    for (p in c.tmpl.user.parts) {
        if (p.kind == ChatPartKind.content) {
            seen = true
        } elif (seen) {
            after |> push(p)
        } else {
            before |> push(p)
        }
    }
    // the folded system text, where the family folds one, rides ahead of the user text
    let lead = text_before > 0 ? length(user_content) - length(c.pending) + min(text_before, length(c.pending)) : 0
    if (lead > 0) {
        before |> push(chat_content())
    }
    render_parts(m, before, lead > 0 ? slice(user_content, 0, lead) : "", head)
    render_parts(m, pre_parts, "", head)
    if (lead > 0) {
        user_content = slice(user_content, lead)
    }
    var tail_parts := post_parts
    tail_parts |> push(chat_content())
    if (think_turn_active_(c) && !empty(c.tmpl.assistant_open_think.parts)) {
        tail_parts |> push_from(after, c.tmpl.assistant_open_think.parts)
    } else {
        tail_parts |> push_from(after, c.tmpl.assistant_open.parts)
    }
    render_parts(m, tail_parts, user_content, tail)
    delete before
    delete after
    delete tail_parts
}

// ===== Public API =====

// Consume the pending user turn once its render is done — a leftover pending text OR queued
// media rows would silently re-inject into a later turn (the media renderers read c.pending
// gated only on the row counts).
def private consume_pending_(var c : ChatSession) {
    if (think_gate_now(c)) {   // this consumed turn rendered the gate — thinking arms for the session
        c.gate_rendered = true
    }
    c.first = false
    c.has_pending = false
    c.pending = ""
    c.pending_is_tool = false
    c.pending_results |> clear()       // the render this consumption follows included them
    c.pending_result_names |> clear()
    c.audio_rows |> clear()            // queued media dies with the turn it was queued for —
    c.n_audio_rows = 0l                // an assistant-path consume must not leave rows armed
    c.image_rows |> clear()
    c.n_image_rows = 0l
    c.image_grid = int2(0)
    c.pending_spans |> clear()
    c.turn_open = false                // ditto the leaked-turn close; re-set AFTER consume where a call leaves it open
}

//! `create_chat_`'s RENDER-ONLY twin: resolves the chat template, stop ids, and turn close
//! exactly like `create_chat_`, but creates NO KV session — a queued request can render its
//! whole prompt holding tokens only, no cache memory. Do not eval/respond on it.
def create_chat_renderer_(model : Model; system : string = ""; max_new : int64 = 256l) : ChatSession {
    var c = ChatSession(tmpl <- chat_template(model), system = system, max_new = max_new)
    if (!empty(c.tmpl.image_pre.parts) && !image_vocab_ok(model, c.tmpl)
            && special_id(model, "<|vision_bos|>") >= 0l && special_id(model, "<|vision_eos|>") >= 0l) {
        // Qwen2.5-Omni spells the SAME marker ids <|vision_bos|>/<|vision_eos|> where the VL
        // vocabs spell <|vision_start|>/<|vision_end|> - resolve by the vocab HERE so every
        // render path serves them (upstream hardcodes the VL spelling and feeds plain text there)
        c.tmpl.image_pre.parts <- [chat_special("<|vision_bos|>")]
        c.tmpl.image_post.parts <- [chat_special("<|vision_eos|>")]
    }
    c.enable_thinking = c.tmpl.think_default
    c.preserve_thinking = c.tmpl.preserve_default
    c.think_vocab = think_vocab_ok(model, c.tmpl)
    c.gate_ok = gate_vocab_ok(model, c.tmpl)
    if (!tool_vocab_ok(model, c.tmpl)) {
        c.tmpl.tool_mode = ToolMode.none   // missing control specials: the honest declaration is none
        c.tmpl.tool_call_open = ""   //! and no marker with it: the none mode's marker split and parse read these as empty
        c.tmpl.tool_call_close = ""
    }
    for (sp in c.tmpl.stop) {
        let id = special_id(model, sp)
        if (id >= 0l) {
            c.stop_ids |> push(id)
        }
    }
    for (sp in c.tmpl.stop_nothink) {
        let id = special_id(model, sp)
        if (id >= 0l) {
            c.stop_ids_nothink |> push(id)
        }
    }
    // how the assistant turn terminates: the template's explicit assistant_close, else the
    // user-template parts after the content slot (right for chatml/llama-3-style templates)
    if (!empty(c.tmpl.assistant_close.parts)) {
        c.close_parts := c.tmpl.assistant_close.parts
    } else {
        var seen = false
        for (p in c.tmpl.user.parts) {
            if (p.kind == ChatPartKind.content) {
                seen = true
            } elif (seen) {
                c.close_parts |> push(p)
            }
        }
    }
    return <- c
}

//! Start a conversation over `model`. `system` is the system prompt (empty = none); `max_new` caps
//! each reply; `kv_dtype` is the session's KV-cache codec (automatic default, f32 = bit-exact reference).
//! A model can drive many independent ChatSessions.
def create_chat_(model : Model; system : string = ""; max_new : int64 = 256l; kv_dtype : KVDtype = KVDtype.automatic) : ChatSession {
    var c <- create_chat_renderer_(model, system, max_new)
    c.session <- create_session_(model, kv_dtype, kv_dtype)
    return <- c
}

//! Start an AUDIO-CAPABLE conversation: like create_chat, but takes ownership of an audio tower
//! (moved in) so ``add_user_audio`` can splice soft tokens into its turns. A mismatched
//! decoder/mmproj pair panics here, not at respond time.
def create_chat_(model : Model; var tower : AudioTower; system : string = ""; max_new : int64 = 256l; kv_dtype : KVDtype = KVDtype.automatic) : ChatSession {
    if (tower.proj_dim != model.config.dim) {
        panic("dasLLAMA chat: mmproj projects to {tower.proj_dim} but the decoder is {model.config.dim}-wide - mismatched pair")
    }
    var c <- create_chat_(model, system, max_new, kv_dtype)
    c.enc <- make_encoder_state(tower)
    c.tower <- tower
    return <- c
}

//! Start a VISION-CAPABLE conversation: takes ownership of a vision embedder (moved in; any family
//! `load_vision_embedder` serves) so ``add_user_image`` can splice image soft tokens into its turns.
//! A mismatched decoder/mmproj pair or a family with no image markers panics here, not at respond.
def create_chat_(model : Model; var embedder : VisionEmbedder; system : string = ""; max_new : int64 = 256l; kv_dtype : KVDtype = KVDtype.automatic) : ChatSession {
    if (embedder.kind == VisionKind.none) {
        panic("dasLLAMA chat: create_chat(model, embedder) needs a loaded vision embedder - this one has no vision arm")
    }
    if (vision_proj_dim(embedder) != model.config.dim) {
        panic("dasLLAMA chat: mmproj projects to {vision_proj_dim(embedder)} but the decoder is {model.config.dim}-wide - mismatched pair")
    }
    if (vision_deepstack(embedder) != model.config.n_deepstack) {
        panic("dasLLAMA chat: mmproj carries {vision_deepstack(embedder)} deepstack slices but the decoder expects {model.config.n_deepstack} - mismatched pair")
    }
    if (model.config.recr_mask != 0ul) {
        panic("dasLLAMA chat: a non-causal image span cannot apply to recurrent layers - this architecture has no vision arm")
    }
    var c <- create_chat_(model, system, max_new, kv_dtype)
    if (empty(c.tmpl.image_pre.parts)) {
        panic("dasLLAMA chat: this model's chat template declares no image span markers - it has no vision arm")
    }
    if (!image_vocab_ok(model, c.tmpl)) {
        // the renderer already tried the vocab-spelling fallback - nothing resolves this pair
        panic("dasLLAMA chat: an image span marker is missing from this checkpoint's vocab - it has no vision arm")
    }
    c.embedder <- embedder
    return <- c
}


//! Queue an image for the next respond() — geometry, letterbox and embedder run NOW, spliced at
//! the head of the next user turn (before its text). ONE image per turn in v1: a second call
//! before respond() panics. Call inside with_job_que() (the embedder threads its GEMMs).
def add_user_image_(var c : ChatSession; img : VisionImage) {
    if (c.embedder.kind == VisionKind.none) {
        panic("dasLLAMA chat: this chat has no vision embedder - create it with create_chat(model, embedder)")
    }
    if (c.n_image_rows > 0l) {
        panic("dasLLAMA chat: one image per turn in v1 - respond() before adding another")
    }
    if (c.n_audio_rows > 0l) {
        panic("dasLLAMA chat: audio already queued this turn - one media kind per turn")
    }
    c.n_image_rows = encode_image_(c.embedder, c.embedder_scratch, img, "turn{length(c.history)}", c.image_rows)
    c.image_grid = vision_mrope_grid(c.embedder, c.embedder_scratch)
}

//! Queue PRE-ENCODED image soft-token rows (what `encode_image` emits — deepstack models:
//! ``(1+n)·dim``-wide, length-checked) with the family's mrope `grid` ((0,0) = sequential) for
//! the next respond(). MOVES `rows`; works on a plain chat — no embedder needed.
def add_user_image_rows_(m : Model; var c : ChatSession; var rows : array<float>; n_rows : int64; grid : int2) {
    if (c.n_image_rows > 0l) {
        panic("dasLLAMA chat: one image per turn in v1 - respond() before adding another")
    }
    if (c.n_audio_rows > 0l) {
        panic("dasLLAMA chat: audio already queued this turn - one media kind per turn")
    }
    if (empty(c.tmpl.image_pre.parts) || !image_vocab_ok(m, c.tmpl)) {
        panic("dasLLAMA chat: this model's chat template declares no usable image span markers - it has no vision arm")
    }
    let rw = m.config.dim * (1l + m.config.n_deepstack)
    if (long_length(rows) != n_rows * rw) {
        panic("dasLLAMA chat: {n_rows} image rows need {n_rows * rw} floats ({m.config.n_deepstack} deepstack slices at dim {m.config.dim}), got {length(rows)}")
    }
    c.image_rows <- rows
    c.n_image_rows = n_rows
    c.image_grid = grid
}

//! Mark the pending user turn as carrying a media span INLINE: it renders with `n_rows` position ids
//! (`media_position_id` over `key`) `text_before` bytes into its text. Spans queue in text order; their rows are the
//! caller's to eval where the ids stand. Panics where the template has no markers for the kind and the span is not bare.
def add_user_span_(m : Model; var c : ChatSession; key : uint64; n_rows : int64; text_before : int; is_image, bare : bool) {
    if (n_rows <= 0l) {
        panic("dasLLAMA chat: a media span of {n_rows} rows")
    }
    if (is_image && (empty(c.tmpl.image_pre.parts) || !image_vocab_ok(m, c.tmpl))) {
        panic("dasLLAMA chat: this model's chat template declares no usable image span markers - it has no vision arm")
    }
    if (!is_image && !bare && (empty(c.tmpl.audio_pre.parts) || !audio_vocab_ok(m, c.tmpl))) {
        panic("dasLLAMA chat: this model's chat template declares no usable audio span markers - it has no audio arm")
    }
    if (!empty(c.pending_spans) && c.pending_spans[length(c.pending_spans) - 1].text_before > text_before) {
        panic("dasLLAMA chat: media spans queue in text order - a span at {text_before} after one at {c.pending_spans[length(c.pending_spans) - 1].text_before}")
    }
    c.pending_spans |> push(MediaMark(key = key, n_rows = n_rows, text_before = text_before, is_image = is_image, bare = bare))
}

//! Queue PRE-ENCODED audio soft-token rows (what `encode_audio` emits — `dim`-wide, length-checked) for the next
//! respond(). MOVES `rows`; works on a plain chat, no tower needed. `bare` is the encoder's `audio_span_bare`: its
//! rows take no span marker, so the template owes none.
def add_user_audio_rows_(m : Model; var c : ChatSession; var rows : array<float>; n_rows : int64; bare : bool = false) {
    if (c.n_image_rows > 0l) {
        panic("dasLLAMA chat: an image is already queued this turn - one media kind per turn")
    }
    if (!bare && (empty(c.tmpl.audio_pre.parts) || !audio_vocab_ok(m, c.tmpl))) {
        panic("dasLLAMA chat: this model's chat template declares no usable audio span markers - it has no audio arm")
    }
    if (long_length(rows) != n_rows * m.config.dim) {
        panic("dasLLAMA chat: {n_rows} audio rows need {n_rows * m.config.dim} floats (dim {m.config.dim}), got {length(rows)}")
    }
    if (c.n_audio_rows > 0l) {   // a second clip in the same turn appends its rows
        c.audio_rows |> push_from(rows)
        delete rows
    } else {
        c.audio_rows <- rows
    }
    c.n_audio_rows += n_rows
}

//! Queue audio (16 kHz mono f32 PCM) for the next respond() — encoded to soft tokens NOW,
//! spliced at the head of the next user turn (before its text). Composes with add_user in the
//! same turn; call inside with_job_que() (the encoder threads its kernels).
def add_user_audio_(var c : ChatSession; samples : array<float> | #) {
    if (c.tower.d_model == 0l) {
        panic("dasLLAMA chat: this chat has no audio tower - create it with create_chat(model, tower)")
    }
    if (c.n_image_rows > 0l) {
        panic("dasLLAMA chat: an image is already queued this turn - one media kind per turn")
    }
    let chunks <- log_mel_chunks(samples, c.tower.n_mel)
    let rows = audio_tokens_per_chunk(c.tower)
    let dim = c.tower.proj_dim
    c.audio_rows |> reserve(int((c.n_audio_rows + long_length(chunks) * rows) * dim))
    for (chunk in chunks) {
        audio_encode(c.tower, c.enc, chunk)
        for (i in range64(rows * dim)) {
            c.audio_rows |> push(c.enc.out[i])
        }
    }
    c.n_audio_rows += long_length(chunks) * rows
}

// The empty think block that turns a hybrid thinking model into an instruct model (Qwen3's
// enable_thinking=false). GENERATION prompt only — replayed history carries no think blocks.
// Skips silently when thinking is on or the vocab lacks the think specials.
def private render_think_suppress(m : Model; c : ChatSession; var out : array<int64>) {
    if (c.enable_thinking || empty(c.tmpl.think_suppress.parts)) {
        return
    }
    for (p in c.tmpl.think_suppress.parts) {
        if (p.kind == ChatPartKind.special && special_id(m, p.s) < 0l) {
            return
        }
    }
    render_parts(m, c.tmpl.think_suppress.parts, "", out)
}

//! Render the next turn's prefill token ids — BOS + system on the first turn, then the user turn and
//! the generation prompt — WITHOUT running the model. For inspection, token counting, and tests.
def render_turn_(m : Model; c : ChatSession) : array<int64> {
    var turn <- render_turn_marked_(m, c)
    return <- turn.toks
}

//! A rendered turn and the length of its opening: the leading tokens the pending turn's own text does not reach.
struct RenderedTurn {
    toks : array<int64>
    opening : int64
    system_head : int64   //! the opening's tokens shared beyond its system prompt and tool set: the system text or the tool block, whichever comes first (0 after the first turn)
    messages_end : int64  //! the tokens through the pending turn's close, ahead of the generation prompt: where the conversation's next request still matches, whatever its replayed assistant turn renders
}

//! `render_turn_` with the opening marked: BOS, prelude and the system turn on a conversation's first turn, nothing after it.
def render_turn_marked_(m : Model; c : ChatSession) : RenderedTurn {
    var toks : array<int64>
    let marks = render_prompt(m, c, toks)
    render_think_suppress(m, c, toks)
    return <- RenderedTurn(toks <- toks, opening = marks.opening, system_head = system_head_opening_(m, c), messages_end = marks.messages_end)
}

//! `render_turn_`'s IMAGE twin: the turn's prefill as the two token spans that bracket the image
//! soft-token splice — `head` before the rows, `tail` (generation prompt, think-suppress) after.
//! Render-only: no KV, no embedder — the rows come from `encode_image` on the caller's own.
def render_turn_image_(m : Model; c : ChatSession; var head : array<int64>; var tail : array<int64>; text_before : int = 0) {
    render_prompt_image(m, c, head, tail, text_before)
    render_think_suppress(m, c, tail)
}

//! `render_turn_`'s AUDIO twin: the same two-span contract around the audio soft-token splice
//! (the template's audio span markers). The rows come from the family's audio encoder.
def render_turn_audio_(m : Model; c : ChatSession; var head : array<int64>; var tail : array<int64>; text_before : int = 0) {
    render_prompt_audio(m, c, head, tail, text_before)
    render_think_suppress(m, c, tail)
}

//! Render the tokens that TERMINATE an assistant turn — the template's explicit assistant_close,
//! else the user template's post-content parts — exactly what respond_/add_assistant_ eval after
//! the reply. For schedulers that close a finished stream's turn themselves.
def render_close_(m : Model; c : ChatSession) : array<int64> {
    var out : array<int64>
    render_parts(m, c.close_parts, "", out)
    return <- out
}

//! `add_assistant_`'s render half: appends the exact token stream a KNOWN reply prefills to
//! `out` WITHOUT running the model, advancing the transcript like `add_assistant_`. Replays a
//! stateless request's history on a `create_chat_renderer_` chat with no KV memory.
def render_assistant_(m : Model; var c : ChatSession; text : string; var out : array<int64>; reasoning : string = "") {
    if (!c.has_pending) {
        return
    }
    if (c.first) {
        c.system_head_at = system_head_opening_(m, c)
    }
    note_opening(c, render_prompt(m, c, out, true, false).opening)
    render_think_replay(m, c, reasoning, out)
    out |> push_from(encode_(m, chat_replay_content(c, text), false, false))
    consume_pending_(c)
    render_parts(m, c.close_parts, "", out)
    c.history |> push(Message(role = Role.assistant, content = text))
}

//! Render the pending user turn ALONE - the opening on a first turn, the turn, no generation prompt - and consume
//! it, so a user message that follows another renders as its own turn, as every template writes consecutive user
//! messages. A no-op with nothing pending.
def render_user_(m : Model; var c : ChatSession; var out : array<int64>) {
    if (!c.has_pending) {
        return
    }
    if (c.n_image_rows > 0l || c.n_audio_rows > 0l) {
        panic("render_user: the pending turn carries queued media rows, which only a generating turn renders - the server's spans ride render_user, rows do not")
    }
    if (c.first) {
        c.system_head_at = system_head_opening_(m, c)
    }
    note_opening(c, render_prompt(m, c, out, false).opening)
    consume_pending_(c)
}

// a replayed first turn's opening (render_prompt's count on a first turn, 0 after) kept for the caller: the shared
// prefix a prefill checkpoints at
def private note_opening(var c : ChatSession; opening : int64) {
    if (opening > 0l) {
        c.first_opening = opening
    }
}

//! A replayed assistant turn's content as its template writes it: without its edge whitespace on a form that trims it
def chat_replay_content(c : ChatSession; text : string) : string => c.tmpl.trim_replay ? strip(text) : text

// The think block a replayed assistant turn carries under preserve_thinking: the template's empty-block form with the
// turn's reasoning between its markers - inside the text the form keeps there (ChatML's "\n\n" splits around it), bare
// where it keeps none (GLM). Skips where the template has no suppress form or the vocab lacks the markers.
def private render_think_replay(m : Model; c : ChatSession; reasoning_in : string; var out : array<int64>) {
    if ((!c.preserve_thinking && !c.tmpl.think_block_always) || c.tmpl.think_mode != ThinkMode.symmetric || empty(c.tmpl.think_suppress.parts) || !c.think_vocab) {
        return
    }
    let reasoning = c.preserve_thinking ? strip(reasoning_in) : ""   //! the template strips the reasoning's edge newlines before it writes the block
    if (empty(reasoning)) {
        render_parts(m, c.tmpl.think_suppress.parts, "", out)
        return
    }
    var parts : array<ChatPart>
    parts |> reserve(length(c.tmpl.think_suppress.parts) + 2)
    var inside = false
    var placed = false
    for (p in c.tmpl.think_suppress.parts) {
        if (p.kind == ChatPartKind.special && p.s == c.tmpl.think_open) {
            parts |> push(p)
            inside = true
        } elif (p.kind == ChatPartKind.special && p.s == c.tmpl.think_close) {
            if (!placed) {
                parts |> push(chat_text(reasoning))
                placed = true
            }
            parts |> push(p)
            inside = false
        } elif (inside && p.kind == ChatPartKind.text) {
            let half = length(p.s) / 2
            parts |> push(chat_text("{slice(p.s, 0, half)}{reasoning}{slice(p.s, half)}"))
            placed = true
        } else {
            parts |> push(p)
        }
    }
    render_parts(m, parts, "", out)
    delete parts
}

//! Toggle reasoning for a hybrid thinking model: `false` renders the template's think_suppress
//! block on every generation prompt (the Jinja enable_thinking=false form); a no-op for templates
//! with no suppress form or vocabs without the think specials.
def set_thinking_(var c : ChatSession; on : bool) {
    c.enable_thinking = on
}

//! `true` makes every replayed assistant turn carry its think block (`render_assistant_`'s `reasoning`, the
//! empty block when it is ""), so a replayed transcript renders the tokens the model generated; a no-op for
//! the templates `set_thinking_` is a no-op for.
def set_preserve_thinking_(var c : ChatSession; on : bool) {
    c.preserve_thinking = on
}

//! The reasoning level for the next render. Harmony: the one set, else `medium` on a thinking turn and `low` off one (it has no
//! off); `minimal`, `none`, `off` read as `low`, `xhigh` as `high`. Qwen4: `xhigh`, `high` (its default, what `medium` reads as)
//! or `low`; `none` and `off` end thinking. "" returns to the flag; any other text panics.
def set_reasoning_effort_(var c : ChatSession; effort : string) {
    if (effort == "none" || effort == "off") {
        c.reasoning_effort = "low"
        if (!empty(c.tmpl.effort_lead)) {
            c.enable_thinking = false   //! a template that states the level has `off` among its levels: the turn does not think
        }
    } elif (effort == "minimal") {
        c.reasoning_effort = "low"
    } elif (effort == "" || effort == "low" || effort == "medium" || effort == "high" || effort == "xhigh") {
        c.reasoning_effort = effort
    } else {
        panic("set_reasoning_effort: '{effort}' is not a reasoning level - off, low, medium, high or xhigh")
    }
}

def harmony_reasoning_level(c : ChatSession) : string {
    if (!empty(c.reasoning_effort)) {
        return c.reasoning_effort == "xhigh" ? "high" : c.reasoning_effort
    }
    return think_turn_active_(c) ? "medium" : "low"
}

//! Every stop id for the NEXT generation as one list: the template's stops plus the thinking-off
//! extras of a non-thinking turn (`nothink_stop_ids_`). The generation loops split the two:
//! the template's stops end the turn outright, the extras go through `nothink_stop_here_`.
def effective_stop_ids_(c : ChatSession) : array<int64> {
    var out := c.stop_ids
    out |> push_from(nothink_stop_ids_(c))
    return <- out
}

//! The template's own stop ids for the NEXT generation: a token among them ends the turn outright.
def turn_stop_ids_(c : ChatSession) : array<int64> => <- clone_to_move(c.stop_ids)

//! The template's thinking-off extras (gemma-4's channel markers) while the next turn is NOT a
//! thinking turn; empty on a thinking turn.
def private nothink_stop_ids_(c : ChatSession) : array<int64> {
    var out : array<int64>
    if (!think_turn_active_(c)) {
        out := c.stop_ids_nothink
    }
    return <- out
}

//! The instruct-mode stop guard over a turn's channel markers: a marker before the first content
//! piece opens a leading thought the reply matcher splits, a marker after content ends the turn.
struct NothinkStopGuard {
    ids : array<int64>       // the thinking-off extras; empty = every token passes
    ts : ThinkStream = ThinkStream()   // the family's reply matcher, armed, tracking whether content began
    content_seen : bool = false
}

//! The guard for `c`'s NEXT turn: armed on an instruct-shaped turn of a family with `stop_nothink`.
def make_nothink_guard_(c : ChatSession) : NothinkStopGuard =>
    <- make_nothink_guard_(c.tmpl, nothink_stop_ids_(c))

//! The low-level form: the template's reply matcher over `ids` (tests hand the ids in directly).
def make_nothink_guard_(tmpl : ChatTemplate; ids : array<int64>) : NothinkStopGuard {
    var g = NothinkStopGuard()
    g.ids := ids
    if (!empty(g.ids)) {
        g.ts = make_think_stream_(tmpl, true)
    }
    return <- g
}

//! true = `id` ends the turn: a guarded marker sampled after content. Every other token passes
//! through the matcher, which is how a leading `<|channel>thought…<channel|>` block stays reasoning
//! rather than a stop - an E-series model opens a media turn with one even in instruct mode.
def nothink_stop_here_(var g : NothinkStopGuard; id : int64; piece : string) : bool {
    if (empty(g.ids)) {
        return false
    }
    if (g.content_seen && find_index(g.ids, id) >= 0) {
        return true
    }
    var rsn = ""
    var cnt = ""
    think_feed_(g.ts, piece, rsn, cnt)
    if (!empty(strip(cnt))) {
        g.content_seen = true
    }
    return false
}

//! Queue a user message for the next respond().
def add_user_(var c : ChatSession; text : string) {
    c.pending = text
    c.has_pending = true
    c.pending_is_tool = false
    c.history |> push(Message(role = Role.user, content = text))
}

//! Declare the conversation's tools (verbatim JSON objects, one per tool — the OpenAI ``tools[]``
//! entries, moved in). The first rendered turn then carries the family's tool block in its system
//! turn. Families with no tool format (``tmpl.tool_call_open`` empty) ignore them.
def set_tools_(var c : ChatSession; var tools : array<string>) {
    c.tools_json <- tools
}

//! Queue TOOL RESULTS as the next pending turn — the reply to an assistant turn that called
//! tools. The family's ToolMode frames them at render: hermes rides the user turn, harmony and
//! llama use their own result turns, gemma-4 continues the model turn, mistral its brackets.
def add_tool_results_(var c : ChatSession; results : array<string>) {
    c.pending_results |> clear()
    c.pending_result_names |> clear()
    c.pending_results |> reserve(length(results))
    c.history |> reserve(length(c.history) + length(results))
    for (r in results) {
        c.pending_results |> push(r)
        c.history |> push(Message(role = Role.tool, content = r))
    }
    c.pending = hermes_results_text(c)   // the hermes user-turn frame (unused by the other modes)
    c.has_pending = true
    c.pending_is_tool = true
}

//! ``add_tool_results_`` with each result's function NAME known (the server maps ``tool_call_id``
//! back to the assistant turn's call names): the name-spelling framings (harmony, gemma-4) pair
//! results correctly even out of call order. An empty name slot falls back to the last call set.
def add_tool_results_(var c : ChatSession; results : array<string>; names : array<string>) {
    add_tool_results_(c, results)
    c.pending_result_names := names
}

//! `render_assistant_`'s tool-calling twin: replay an assistant turn that emitted tool calls.
//! ``calls`` are verbatim ``\{"name":…,"arguments":…}`` JSON objects; ``text`` is any content
//! alongside. Precondition: a pending user or tool turn; a no-op otherwise.
def render_assistant_calls_(m : Model; var c : ChatSession; text : string; calls : array<string>; var out : array<int64>; reasoning : string = "") {   // nolint:STYLE038 — one arm per tool wire format, each a few parts; splitting hides the menu
    if (!c.has_pending) {
        return
    }
    if (c.first) {
        c.system_head_at = system_head_opening_(m, c)
    }
    note_opening(c, render_prompt(m, c, out, true, false).opening)
    render_think_replay(m, c, reasoning, out)
    let body = chat_replay_content(c, text)
    c.last_call_names |> clear()
    c.last_call_names |> reserve(length(calls))
    var tcs : array<ToolCall>
    tcs |> reserve(length(calls))
    for (cj in calls) {
        tcs |> emplace(tool_call_of_json(cj))
        c.last_call_names |> push(tcs[length(tcs) - 1].name)
    }
    let mode = c.tmpl.tool_mode
    var close_turn = true
    var bp : array<ChatPart>
    bp |> reserve(length(tcs) * 8 + 2)
    if (mode == ToolMode.harmony) {
        // ` to=functions.NAME<|channel|>commentary json<|message|>{args}` closed by <|call|>
        for (tc in tcs) {
            bp |> push(chat_text(harmony_call_header(tc.name)))
            bp |> push(chat_special("<|channel|>"))
            bp |> push(chat_text("commentary json"))
            bp |> push(chat_special("<|message|>"))
            bp |> push(chat_text(tc.args))
            bp |> push(chat_special("<|call|>"))
        }
        close_turn = false   // <|call|> IS the turn terminator
    } elif (mode == ToolMode.gemma4) {
        for (tc in tcs) {
            bp |> push(chat_special("<|tool_call>"))
            split_on_markers(m, gemma4_call_dsl(tc.name, tc.args), fixed_array("<|\"|>"), bp)
            bp |> push(chat_special("<tool_call|>"))
        }
        close_turn = false   // the model turn stays open — the tool responses continue it
    } elif (mode == ToolMode.mistral) {
        if (!empty(body)) {
            bp |> push(chat_text(body))
        }
        split_on_markers(m, mistral_calls_text(tcs), fixed_array("[TOOL_CALLS]"), bp)
    } elif (mode == ToolMode.llama_json) {
        // the whole turn body is the ONE call object (content on a call message drops, per canonical)
        if (!empty(tcs)) {
            bp |> push(chat_text(llama_json_call_text(tcs[0].name, tcs[0].args)))
        }
    } elif (mode == ToolMode.xml_function) {
        // the <function=NAME> blocks, two newlines under any content
        let blocks = xml_function_calls_text(tcs, c.tmpl.call_tight ? "" : "\n")
        split_on_tool_markers(m, c, empty(body) || c.tmpl.call_tight ? "{body}{blocks}" : "{body}\n\n{blocks}", bp)
    } else {
        // hermes: marker-wrapped verbatim call JSONs, content alongside
        var parts : array<string>
        parts |> reserve(length(calls) + 1)
        if (!empty(body)) {
            parts |> push(body)
        }
        for (cj in calls) {
            parts |> push("{c.tmpl.tool_call_open}\n{cj}\n{c.tmpl.tool_call_close}")
        }
        split_on_tool_markers(m, c, join(parts, "\n"), bp)
        delete parts
    }
    render_parts(m, bp, "", out)
    delete bp
    delete tcs
    consume_pending_(c)
    if (close_turn) {
        render_parts(m, c.close_parts, "", out)
    } elif (mode == ToolMode.gemma4) {
        c.turn_open = true   // the open model turn: results continue it, anything else closes it first
    }
    var hist : array<string>
    hist |> reserve(length(calls) + 1)
    if (!empty(text)) {
        hist |> push(text)
    }
    hist |> push_from(calls)
    c.history |> push(Message(role = Role.assistant, content = join(hist, "\n")))
    delete hist
}

//! Inject a KNOWN assistant reply into the conversation WITHOUT generating: prefills the pending
//! user turn and this text into the KV cache, then closes the turn — like respond() but with a
//! given reply. Precondition: a user message is pending; text turns only, no pending audio.
def add_assistant_(m : Model; var c : ChatSession; text : string) {
    if (!c.has_pending) {
        return
    }
    // in lockstep with render_assistant_ (rendered ≡ evaled; test_chat's render-seam case proves
    // it) — but evaled as the SAME three spans as always, so flash-prefill numerics never shift
    var pre : array<int64>
    render_prompt(m, c, pre)   // user turn + the assistant-open generation prompt
    eval_(m, c.session, pre)
    let body <- encode_(m, chat_replay_content(c, text), false, false)
    eval_(m, c.session, body)
    consume_pending_(c)
    var inscope close : array<int64>
    render_parts(m, c.close_parts, "", close)
    eval_(m, c.session, close)
    c.history |> push(Message(role = Role.assistant, content = text))
}

//! `reply` with a leading `<think>…</think>` reasoning block removed (the Qwen3 thinking format):
//! the symmetric matcher drained over the whole reply - a reply that does not open with `<think>`
//! passes through unchanged, an unterminated block strips to empty (the reasoning never reached an answer).
def strip_think(reply : string) : string {
    var ts = ThinkStream(mode = ThinkMode.symmetric, open_mark = "<think>", close_mark = "</think>", state = TS_START)
    return think_drain_(ts, reply).content
}

// ===== Reply-side reasoning matcher (per-arch, streaming-capable) =====

// gpt-oss Harmony markers — the channel_switch grammar is the format, not per-arch data.
let private HARMONY_CH = "<|channel|>"
let private HARMONY_MSG = "<|message|>"
let private HARMONY_END = "<|end|>"

// ThinkStream.state values (shared by every mode; HEADER/BETWEEN are channel_switch-only).
// Public: the ThinkStream field default references them, so cross-module construction needs them.
let TS_START = 0     // deciding whether the reply opens with the reasoning opener
let TS_REASON = 1    // inside the reasoning span
let TS_WS = 2        // swallowing whitespace between the closer and the content
let TS_CONTENT = 3   // past the reasoning: everything passes through
let TS_HEADER = 4    // channel_switch: reading a channel header up to <|message|>
let TS_BETWEEN = 5   // channel_switch: framing glue between <|end|> and the next header

//! One reply split at its reasoning boundary (`split_reasoning_`).
struct ThinkSplit {
    reasoning : string = ""
    content : string = ""
}

//! Incremental reasoning/content splitter for a streamed reply: `make_think_stream_` builds it,
//! `think_feed_` yields per-piece deltas, `think_finish_` flushes the tail at end-of-generation.
//! An unarmed stream (`ThinkMode.none`) passes everything to content.
struct ThinkStream {
    mode : ThinkMode = ThinkMode.none
    open_mark : string = ""
    close_mark : string = ""
    state : int = TS_CONTENT   // pass-through by default — only make_think_stream_ arms TS_START
    hold : string = ""      // undecided tail: leading whitespace, a partial marker, or header glue
    hdr : string = ""       // channel_switch: the channel header accumulating up to <|message|>
    consumed : bool = false // a reasoning span was entered — the drain's strip rule keys on this
}

//! The reply matcher for `tmpl`, armed (`thinking` = the caller's own arming decision — the
//! low-level form for tests; sessions use the ChatSession overload below, which folds in the
//! vocab and gate state). Unarmed or `ThinkMode.none` streams pass everything to content.
def make_think_stream_(tmpl : ChatTemplate; thinking : bool) : ThinkStream {
    if (!thinking || tmpl.think_mode == ThinkMode.none) {
        return ThinkStream()
    }
    return ThinkStream(mode = tmpl.think_mode, open_mark = tmpl.think_open, close_mark = tmpl.think_close,
                       state = TS_START)
}

//! The reply matcher for `c`'s NEXT turn: armed on a thinking turn (`think_turn_active_`), on an instruct turn of a
//! family whose channel markers are guarded stops (`stop_nothink`) - the tolerated leading thought splits like any
//! other - and on every turn of a Harmony family, whose reply opens its channels at any reasoning level.
def make_think_stream_(c : ChatSession) : ThinkStream {
    let harmony = c.tmpl.think_mode == ThinkMode.channel_switch && c.think_vocab
    var ts = make_think_stream_(c.tmpl, think_turn_active_(c) || !empty(c.stop_ids_nothink) || harmony)
    open_think_if_prompted_(c, ts)
    return ts
}

//! The marks a reasoning budget acts on for this turn (`ThinkBudgetMarks`): the family's open token and the forced close
//! sequence, and whether the generation prompt already opened the span. Harmony's forced close is the end mark followed by
//! the final channel's header, so the reply continues as the answer; every other thinking family closes on one special.
def think_budget_marks_(m : Model; c : ChatSession) : ThinkBudgetMarks {
    var marks = ThinkBudgetMarks()
    if (!think_turn_active_(c) || c.tmpl.think_mode == ThinkMode.none) {
        return <- marks
    }
    marks.opened = prompt_opens_think_(c)
    if (c.tmpl.think_mode == ThinkMode.channel_switch) {
        let ch = special_id(m, HARMONY_CH)
        let msg = special_id(m, HARMONY_MSG)
        let fin = special_id(m, HARMONY_END)
        let start = special_id(m, "<|start|>")
        if (ch < 0l || msg < 0l || fin < 0l || start < 0l) {
            return <- marks
        }
        //! the reasoning channel's whole header opens the span - the channel mark alone also opens the answer's channel, and
        //! the message mark closes the header, so the budget counts the reasoning and none of its framing
        marks.open <- [ch]
        marks.open |> push_from(encode_(m, "analysis", false, false))
        marks.open |> push(msg)
        marks.close_tok = fin
        marks.close <- [fin, start]
        marks.close |> push_from(encode_(m, "assistant", false, false))
        marks.close |> push(ch)
        marks.close |> push_from(encode_(m, "final", false, false))
        marks.close |> push(msg)
        marks.reopen <- [ch]   //! a channel re-opened past the forced final header ends the turn
        return <- marks
    }
    //! the markers as the model writes them: a special, or a special followed by a word (gemma-4's `<|channel>thought`) -
    //! looked up by name, since the tokenizer's special parse does not see an asymmetric bracket like `<channel|>`
    let close = special_id(m, c.tmpl.think_close)
    if (close < 0l) {
        return <- marks
    }
    var open_seq <- marker_tokens_(m, c.tmpl.think_open)
    if (!empty(open_seq)) {
        marks.open <- open_seq
    }
    marks.close_tok = close
    //! what ends the turn once the forced close is out: the family's channel markers where it declares them (gemma-4's
    //! instruct-mode stops), else the open special alone - a thought re-opened past the budget never reaches an answer
    if (!empty(c.stop_ids_nothink)) {
        marks.reopen := c.stop_ids_nothink
    } elif (length(marks.open) == 1) {
        marks.reopen <- [marks.open[0]]
    }
    //! a bare close mid-thought leaves a symmetric family reasoning on in its content and closing again at the end; the
    //! sentence the Qwen3 recipe inserts at a spent budget turns the thought into its conclusion, and the blank line after
    //! the close is the template's own spacing before an answer
    if (c.tmpl.think_mode == ThinkMode.symmetric) {
        marks.close <- encode_(m, THINK_BUDGET_SPENT, false, false)
    }
    marks.close |> push(close)
    marks.close |> push_from(encode_(m, "\n\n", false, false))
    return <- marks
}

//! a marker's tokens: its longest leading prefix that names a special, then the rest as plain text; empty when no prefix is one
def private marker_tokens_(m : Model; text : string) : array<int64> {
    var toks : array<int64>
    peek_data(text) $(d) {
        var n = length(d)
        while (n > 0) {
            let id = special_id(m, slice(d, 0, n))
            if (id >= 0l) {
                toks |> push(id)
                if (n < length(d)) {
                    toks |> push_from(encode_(m, slice(d, n), false, false))
                }
                break
            }
            n--
        }
    }
    return <- toks
}

//! what the forced close says ahead of a symmetric family's close marker, in the thought's own voice (the Qwen3 recipe)
let private THINK_BUDGET_SPENT = "\n\nConsidering the limited time by the user, I have to give the solution based on the thinking directly now.\n"

//! the generation prompt of a thinking turn ends inside the think block: on a template whose thinking opener carries the
//! marker (Qwen3.5/3.6's `<|im_start|>assistant\n<think>\n`), and on gemma-4's continuation after a tool response, which
//! re-opens the thought channel - the reply then opens with reasoning and never writes the opener
def private prompt_opens_think_(c : ChatSession) : bool {
    if (!think_turn_active_(c)) {
        return false
    }
    if (c.pending_is_tool && c.tmpl.tool_mode == ToolMode.gemma4) {
        return true
    }
    if (c.tmpl.think_mode != ThinkMode.symmetric) {
        return false
    }
    for (p in c.tmpl.assistant_open_think.parts) {
        if (p.kind == ChatPartKind.special && p.s == c.tmpl.think_open) {
            return true
        }
    }
    return false
}

//! a splitter for a reply whose prompt opened the think block starts inside the reasoning span
def private open_think_if_prompted_(c : ChatSession; var ts : ThinkStream) {
    if (prompt_opens_think_(c)) {
        ts.state = TS_REASON
        ts.consumed = true
    }
}

// Longest k < length(mark) where the view's tail from `from` ends with mark's first k characters —
// the hold-back length that keeps a marker split across feed boundaries matchable.
def private tail_prefix_len(d : array<uint8> const#; from : int; mark : string) : int {
    let n = length(d)
    var k = min(n - from, length(mark) - 1)
    while (k > 0) {
        if (starts_with(d, n - k, mark, uint(k))) {
            return k
        }
        k --
    }
    return 0
}

// One whitespace-or-marker probe at TS_START, scanning the view from `from`: -1 = need more input,
// 0 = no opener (content), 1 = opener matched at `cut` (first index past it, leading whitespace included).
def private probe_opener(d : array<uint8> const#; from : int; mark : string; var cut : int&) : int {
    let n = length(d)
    let start = skip_white_space(d, from)
    if (start >= n) {
        return -1
    }
    let m = length(mark)
    let avail = min(n - start, m)
    if (!starts_with(d, start, mark, uint(avail))) {
        return 0
    }
    if (avail < m) {
        return -1
    }
    cut = start + m
    return 1
}

// The whole-string probe: think_finish_ probes a held tail once, outside any loop.
def private probe_opener(work : string; mark : string; var cut : int&) : int {
    var res = -1
    peek_data(work) $(d) {
        res = probe_opener(d, 0, mark, cut)
    }
    return res
}

// Route one channel header by its NAME token — the text up to the first space, since Harmony
// headers carry recipients (`commentary to=functions.finalize_report`): only the `final` channel
// is content; `analysis`, `commentary`, and anything unrecognized classify as reasoning.
def private harmony_header_is_content(hdr : string) : bool {
    let name = strip(hdr)
    let sp = find(name, " ")
    return (sp < 0 ? name : slice(name, 0, sp)) == "final"
}

def private think_feed_symmetric(var ts : ThinkStream; work : string; var rp, cp : array<string>) {
    peek_data(work) $(d) {
        let n = length(d)
        var pos = 0   // the undecided remainder is d[pos, n) — consuming advances the cursor, never re-slices
        while (pos < n) {
            if (ts.state == TS_START) {
                var cut = 0
                let r = probe_opener(d, pos, ts.open_mark, cut)
                if (r < 0) {
                    ts.hold = slice(d, pos, n)
                    return
                }
                if (r == 0) {
                    ts.state = TS_CONTENT
                    continue
                }
                // asymmetric openers spell an optional trailing newline (gemma-4's `thought\n`)
                if (ts.mode == ThinkMode.asymmetric && cut < n && d[cut] == uint8('\n')) {
                    cut ++
                } elif (ts.mode == ThinkMode.asymmetric && cut >= n) {
                    ts.hold = slice(d, pos, n)   // the optional newline may still arrive with the next piece
                    return
                }
                pos = cut
                ts.state = TS_REASON
                ts.consumed = true
            } elif (ts.state == TS_REASON) {
                let f = find(d, ts.close_mark, pos)
                if (f >= 0) {
                    rp |> push(slice(d, pos, f))
                    pos = f + length(ts.close_mark)
                    ts.state = TS_WS
                } else {
                    let h = tail_prefix_len(d, pos, ts.close_mark)
                    rp |> push(slice(d, pos, n - h))
                    ts.hold = slice(d, n - h, n)
                    return
                }
            } elif (ts.state == TS_WS) {
                let start = skip_white_space(d, pos)
                if (start >= n) {
                    return   // still whitespace: drop it (content leading-trim)
                }
                pos = start
                ts.state = TS_CONTENT
            } else {
                cp |> push(slice(d, pos, n))
                return
            }
        }
    }
}

def private think_feed_channel(var ts : ThinkStream; work : string; var rp, cp : array<string>) {
    peek_data(work) $(d) {
        let n = length(d)
        var pos = 0   // the undecided remainder is d[pos, n) — consuming advances the cursor, never re-slices
        while (pos < n) {
            if (ts.state == TS_START) {
                var cut = 0
                let r = probe_opener(d, pos, HARMONY_CH, cut)
                if (r < 0) {
                    ts.hold = slice(d, pos, n)
                    return
                }
                if (r == 0) {
                    ts.state = TS_CONTENT
                    continue
                }
                pos = cut
                ts.state = TS_HEADER
                ts.hdr = ""
                ts.consumed = true
            } elif (ts.state == TS_HEADER) {
                let f = find(d, HARMONY_MSG, pos)
                if (f < 0) {
                    let h = tail_prefix_len(d, pos, HARMONY_MSG)
                    ts.hdr = "{ts.hdr}{slice(d, pos, n - h)}"   // headers are a few chars; no O(n^2) risk
                    ts.hold = slice(d, n - h, n)
                    return
                }
                ts.hdr = "{ts.hdr}{slice(d, pos, f)}"
                pos = f + length(HARMONY_MSG)
                ts.state = harmony_header_is_content(ts.hdr) ? TS_CONTENT : TS_REASON
                ts.hdr = ""
            } elif (ts.state == TS_REASON) {
                var fe = find(d, HARMONY_END, pos)
                var flen = length(HARMONY_END)
                // a bare <|start|> re-header also ends the segment — the stream can suppress <|end|>
                let fs = find(d, "<|start|>", pos)
                if (fs >= 0 && (fe < 0 || fs < fe)) {
                    fe = fs
                    flen = length("<|start|>")
                }
                let fc = find(d, HARMONY_CH, pos)
                if (fe >= 0 && (fc < 0 || fe <= fc)) {
                    rp |> push(slice(d, pos, fe))
                    pos = fe + flen
                    ts.state = TS_BETWEEN
                } elif (fc >= 0) {
                    rp |> push(slice(d, pos, fc))
                    pos = fc + length(HARMONY_CH)
                    ts.state = TS_HEADER
                    ts.hdr = ""
                } else {
                    var h = max(tail_prefix_len(d, pos, HARMONY_END), tail_prefix_len(d, pos, HARMONY_CH))
                    h = max(h, tail_prefix_len(d, pos, "<|start|>"))
                    rp |> push(slice(d, pos, n - h))
                    ts.hold = slice(d, n - h, n)
                    return
                }
            } elif (ts.state == TS_BETWEEN) {
                // framing glue (<|start|>assistant etc.) up to the next channel header is dropped
                let f = find(d, HARMONY_CH, pos)
                if (f < 0) {
                    let h = tail_prefix_len(d, pos, HARMONY_CH)
                    ts.hold = slice(d, n - h, n)   // the glue before it is framing, not content
                    return
                }
                pos = f + length(HARMONY_CH)
                ts.state = TS_HEADER
                ts.hdr = ""
            } else {
                if (!channel_content_arm(ts, d, pos, cp)) {
                    return
                }
            }
        }
    }
}

// TS_CONTENT (channel mode): content runs to the NEXT header, so post-final framing re-enters the
// grammar instead of streaming raw — the finish parser segments on the same "<|start|>" needle.
// False = the tail is held back, stop feeding.
def private channel_content_arm(var ts : ThinkStream; d : array<uint8> const#; var pos : int&; var cp : array<string>) : bool {
    let n = length(d)
    let fs = find(d, "<|start|>", pos)
    let fc = find(d, HARMONY_CH, pos)
    var f = fs
    if (fc >= 0 && (f < 0 || fc < f)) {
        f = fc
    }
    if (f < 0) {
        let h = max(tail_prefix_len(d, pos, "<|start|>"), tail_prefix_len(d, pos, HARMONY_CH))
        cp |> push(slice(d, pos, n - h))
        ts.hold = slice(d, n - h, n)
        return false
    }
    cp |> push(slice(d, pos, f))
    if (f == fc) {
        pos = f + length(HARMONY_CH)
        ts.state = TS_HEADER
        ts.hdr = ""
    } else {
        pos = f + length("<|start|>")
        ts.state = TS_BETWEEN   // the role token is framing glue up to the next <|channel|>
    }
    return true
}

//! Feed one decoded piece through the splitter. The out-strings are OVERWRITTEN with this piece's
//! reasoning/content deltas (either may come back empty — e.g. while a partial marker is held).
//! Pieces may split markers at any byte; the stream holds partial matches back across calls.
def think_feed_(var ts : ThinkStream; piece : string; var reasoning, content : string&) {
    let work = empty(ts.hold) ? piece : "{ts.hold}{piece}"
    ts.hold = ""
    var rp, cp : array<string>
    if (ts.mode == ThinkMode.channel_switch) {
        think_feed_channel(ts, work, rp, cp)
    } else {
        think_feed_symmetric(ts, work, rp, cp)
    }
    reasoning = join(rp, "")
    content = join(cp, "")
    delete rp
    delete cp
}

//! Flush the splitter at end-of-generation, OVERWRITING the out-strings with the final deltas:
//! an unclosed reasoning span stays reasoning (the truncated-tail rule); an opener probe that
//! never completed was ordinary content; whitespace/framing tails (TS_WS/HEADER/BETWEEN) drop.
def think_finish_(var ts : ThinkStream; var reasoning, content : string&) {
    reasoning = ""
    content = ""
    if (ts.state == TS_REASON) {
        reasoning = ts.hold
    } elif (ts.state == TS_CONTENT) {
        content = ts.hold
    } elif (ts.state == TS_START && !empty(ts.hold)) {
        // EOG mid-probe: a COMPLETED opener means generation truncated at the opener — the tail
        // past it (gemma-4's undecided optional newline hold) is reasoning; an incomplete opener
        // was ordinary content all along
        var cut = 0
        let mark = ts.mode == ThinkMode.channel_switch ? HARMONY_CH : ts.open_mark
        if (probe_opener(ts.hold, mark, cut) == 1) {
            reasoning = ts.mode == ThinkMode.channel_switch ? "" : slice(ts.hold, cut, length(ts.hold))
            ts.consumed = true   // generation truncated AT the opener — a reasoning span was entered
        } else {
            content = ts.hold
        }
    }
    ts.hold = ""
    ts.hdr = ""
    ts.state = TS_CONTENT
}

//! Drain a COMPLETE reply through `ts` — feed, finish, and the strip rule in one place: both
//! halves strip when a reasoning span was CONSUMED (an empty think block strips too — the
//! `strip_think` parity rule). The one engine behind `split_reasoning_` and the server.
def think_drain_(var ts : ThinkStream; full : string) : ThinkSplit {
    var res = ThinkSplit()
    think_feed_(ts, full, res.reasoning, res.content)
    var rtail = ""
    var ctail = ""
    think_finish_(ts, rtail, ctail)
    res.reasoning = "{res.reasoning}{rtail}"
    res.content = "{res.content}{ctail}"
    if (ts.consumed) {
        res.reasoning = strip(res.reasoning)
        res.content = strip(res.content)
    }
    return res
}

//! Split a complete reply at its reasoning boundary per the template's reply-side format —
//! `strip_think`'s per-arch generalization (see think_drain_ for the strip rule).
def split_reasoning_(tmpl : ChatTemplate; reply : string) : ThinkSplit {
    var ts = make_think_stream_(tmpl, true)
    return think_drain_(ts, reply)
}

//! `split_reasoning_` for a reply `c`'s own generation prompt asked for: inside the think block when the prompt opened it
def split_reasoning_(c : ChatSession; reply : string) : ThinkSplit => <- split_reasoning_(c, reply, prompt_opens_think_(c))

//! `split_reasoning_` with the prompt's think opening decided by the caller - `respond_` reads it BEFORE it consumes
//! the pending turn, which the decision reads (a gemma-4 tool continuation)
def private split_reasoning_(c : ChatSession; reply : string; prompt_opened : bool) : ThinkSplit {
    var ts = make_think_stream_(c.tmpl, true)
    if (prompt_opened) {
        ts.state = TS_REASON
        ts.consumed = true
    }
    return think_drain_(ts, reply)
}

//! Parse a complete reply per the family's wire format into (reasoning, content, calls): harmony
//! fills all three in one walk; hermes/none/gemma-4 split reasoning first and parse calls from the
//! content half; mistral and llama-3 parse their JSON call shapes. Buffered twin of the server parse.
def parse_calls_(c : ChatSession; reply : string) : ToolReply => <- parse_calls_(c, reply, prompt_opens_think_(c))

def private parse_calls_(c : ChatSession; reply : string; prompt_opened : bool) : ToolReply {
    let mode = c.tmpl.tool_mode
    if (mode == ToolMode.harmony) {
        return <- harmony_parse(reply)
    }
    if (mode == ToolMode.mistral) {
        return <- mistral_parse(reply)
    }
    if (mode == ToolMode.llama_json) {
        return <- llama_json_parse(reply)
    }
    let sp = split_reasoning_(c, reply, prompt_opened)
    if (mode == ToolMode.gemma4) {
        var tr <- gemma4_parse(sp.content)
        tr.reasoning = sp.reasoning
        return <- tr
    }
    if (mode == ToolMode.xml_function) {
        var tr <- xml_function_parse(sp.content, tool_param_types(c.tools_json))
        tr.reasoning = sp.reasoning
        return <- tr
    }
    // hermes + none: the marker scan (none's empty markers = everything is content)
    var tr <- marker_parse(sp.content, c.tmpl.tool_call_open, c.tmpl.tool_call_close)
    tr.reasoning = sp.reasoning
    return <- tr
}

// Extract the reply's calls per the family's wire format into last_call_names (the next result
// turn pairs to them). Returns true when a gemma-4 reply ENDED in a call block — the model turn
// stays open awaiting the responses. Hermes results ride user turns: no name pairing needed.
def private track_reply_calls_(var c : ChatSession; reply : string; prompt_opened : bool) : bool {
    let mode = c.tmpl.tool_mode
    if (mode == ToolMode.none || mode == ToolMode.hermes || mode == ToolMode.xml_function) {
        return false
    }
    var tr <- parse_calls_(c, reply, prompt_opened)
    c.last_call_names |> clear()
    c.last_call_names |> reserve(length(tr.calls))
    for (tc in tr.calls) {
        c.last_call_names |> push(tc.name)
    }
    let open = mode == ToolMode.gemma4 && !empty(tr.calls) && ends_with(strip(reply), "<tool_call|>")
    delete tr
    return open
}

//! Generate the assistant's reply to the queued user message: render the turn, prefill it, then
//! stream tokens through `blk(piece)` (return false to stop early) until a stop token or the
//! budget. Terminates the turn; history stores the reply reasoning-stripped (split_reasoning_).
def respond_(m : Model; var c : ChatSession; params : SamplingParams;
             blk : block<(piece : string) : bool>) : string {
    if (!c.has_pending && c.n_audio_rows == 0l && c.n_image_rows == 0l) {
        return ""
    }
    return respond_media_or_text_(m, c, params, blk)
}

// the media-quantum embd rows: head/tail text around the spliced media. Deepstack decoders
// take (1+n)·dim-wide rows — text tails stay zero (the eval seam splits slice 0 and adds the
// rest per layer); audio rows are dim-wide on every family, zero-tailed like text.
def private assemble_media_embd(m : Model; var c : ChatSession; head, tail : array<int64>;
                                is_image : bool; var embd : array<float>) {
    let dim = m.config.dim
    if (is_image) {   // the embedder's rows match the decoder's stride (the create_chat pair check)
        media_body_rows_(m, c.session, head, c.image_rows, c.n_image_rows, dim * (1l + m.config.n_deepstack), tail, embd)
    } else {
        media_body_rows_(m, c.session, head, c.audio_rows, c.n_audio_rows, dim, tail, embd)
    }
}

//! One generated token of a respond: false ends the turn - the template's own stop, or a
//! guarded channel marker after content - else the piece joins the reply and the caller's block.
def private admit_piece_(stops : array<int64>; var guard : NothinkStopGuard; var reply_parts : array<string>;
                         blk : block<(piece : string) : bool>; id : int64; piece : string) : bool {
    for (sid in stops) {
        return false if (id == sid)
    }
    return false if (nothink_stop_here_(guard, id, piece))
    reply_parts |> push(piece)
    return invoke(blk, piece)
}

def private respond_media_or_text_(m : Model; var c : ChatSession; params : SamplingParams;
                                   blk : block<(piece : string) : bool>) : string {
    // local clones so the streaming callback captures no part of `c` (c.session is passed to generate)
    var inscope stops := c.stop_ids
    var inscope guard <- make_nothink_guard_(c)
    var inscope reply_parts : array<string>
    var stop_row = -1l   //! the stop a drafted round evaled before the turn ended on it: its row stands in the session
    if (c.n_audio_rows > 0l || c.n_image_rows > 0l) {
        // media turn: spans around the splice; ONE kind per turn (the add_user_* pair enforces it)
        let is_image = c.n_image_rows > 0l
        var inscope head, tail : array<int64>
        if (is_image) {
            render_prompt_image(m, c, head, tail)
        } else {
            render_prompt_audio(m, c, head, tail)
        }
        render_think_suppress(m, c, tail)
        let n_head = long_length(head)
        let n_media = is_image ? c.n_image_rows : c.n_audio_rows
        let npos = n_head + n_media + long_length(tail)
        var inscope embd : array<float>
        assemble_media_embd(m, c, head, tail, is_image, embd)
        // image span = non-causal; audio is causal - empty span
        let span_lo = is_image ? n_head : 0l
        let span_hi = is_image ? n_head + n_media : 0l
        generate_embd_(m, c.session, embd, npos, params, c.max_new, span_lo, span_hi, is_image ? c.image_grid : int2(0)) $(id, piece) {
            return admit_piece_(stops, guard, reply_parts, blk, id, piece)
        }
        c.audio_rows |> clear()
        c.n_audio_rows = 0l
        c.image_rows |> clear()
        c.n_image_rows = 0l; c.image_grid = int2(0)
    } else {
        var inscope pre : array<int64>
        render_prompt(m, c, pre)
        render_think_suppress(m, c, pre)
        if (mtp_block_attached(m)) {   //! a block drafter's rounds: every id the turn may end on is a stop the round's walk ends at
            var inscope round_stops := stops
            round_stops |> push_from(guard.ids)
            generate_drafted_(m, c.session, pre, params, c.max_new, round_stops, stop_row) $(id, piece) {
                return admit_piece_(stops, guard, reply_parts, blk, id, piece)
            }
        } else {
            generate_(m, c.session, pre, params, c.max_new) $(id, piece) {
                return admit_piece_(stops, guard, reply_parts, blk, id, piece)
            }
        }
    }
    let prompt_opened = prompt_opens_think_(c)   //! read before the consume below clears the pending turn it looks at
    consume_pending_(c)
    let reply = join(reply_parts, "")
    // a reply ENDING in a tool call leaves the model turn open - the responses continue it
    let reply_ends_open = empty(c.tools_json) ? false : track_reply_calls_(c, reply, prompt_opened)
    if (reply_ends_open) {
        c.turn_open = true
    } else {
        // close the assistant turn; a stop a drafted round evaled is the close's first id already, or stands in its place
        var close : array<int64>
        render_parts(m, c.close_parts, "", close)
        if (stop_row < 0l) {
            eval_(m, c.session, close)
        } elif (length(close) > 1 && close[0] == stop_row) {
            var inscope rest <- [for (i in range(1, length(close))); close[i]]
            eval_(m, c.session, rest)
        }
    }
    // history holds only the answer - reasoning spans strip (legacy <think> strip on undeclared)
    let stored = (c.tmpl.think_mode == ThinkMode.none ? strip_think(reply)
        : split_reasoning_(c, reply, prompt_opened).content)
    c.history |> push(Message(role = Role.assistant, content = stored))
    return reply
}
