options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_chat_template shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_tokenizer
require daslib/strings_boost
require math

//! What a model's text needs of its file, with no weight or shape beside it: every prompt is rendered, and every
//! reply read, off this alone.
struct ModelText {
    arch : string = ""              // GGUF general.architecture, resolved at load — drives the chat template
    chat_template_str : string = "" // GGUF tokenizer.chat_template (verbatim Jinja source, "" if absent) — sniffed, never executed
    tok : Tokenizer = Tokenizer()   // tokenizer loaded alongside the weights (unset unless loaded via load_model)
}

//! Encode text to token ids using the model's tokenizer.
def encode_(m : ModelText; text : string; add_special = true; parse_special = false) : array<int64> =>
    <- encode(m.tok, text, add_special, parse_special)

//! Decode a full id sequence to text using the model's tokenizer.
def decode_(m : ModelText; ids : array<int64>) : string => decode(m.tok, ids)

//! Decode a single token to text (streaming) using the model's tokenizer.
def piece_(m : ModelText; id : int64) : string => piece(m.tok, id)

//! Resolve a special-token id by its surface form (chat templates reference these by spelling).
def special_id(m : ModelText; name : string) : int64 => special_id(m.tok, name)

//! The model's BOS token id (per the tokenizer metadata).
def bos_id(m : ModelText) : int64 => bos_id(m.tok)

//! How many tokens the vocabulary holds.
def vocab_len(m : ModelText) : int64 =>
    m.tok.kind == TokKind.bpe ? long_length(m.tok.bpe.vocab) : long_length(m.tok.spm.vocab)

//! The text of `ids` with every control token spelled out, where `decode` leaves a BPE vocabulary's out of the reply.
def spell_tokens(m : ModelText; ids : array<int64>) : string {
    return decode_(m, ids) if (m.tok.kind != TokKind.bpe)
    return build_string() $(var w) {
        for (id in ids) {
            let control = id >= 0l && id < vocab_len(m) && m.tok.bpe.token_type[id] == 3l
            w |> write(control ? m.tok.bpe.vocab[id] : piece_(m, id))
        }
    }
}

// ===== Chat templates =====

//! A chat-template part: literal `text`, a `special`-token spelling (the chat layer resolves it to an
//! id), or the `content` slot the message text fills.
enum ChatPartKind {
    text
    special
    content
}

struct ChatPart {
    kind : ChatPartKind = ChatPartKind.text
    s : string = ""   // literal for `text`; special-token spelling for `special`; unused for `content`
}

//! One templated turn as an ordered part list.
struct ChatTurn {
    parts : array<ChatPart>
}

//! How a thinking family marks its reasoning span in the DECODED reply (the reply-side matcher's
//! mode; the prompt-side forms are `think_suppress` / `think_gate` / `assistant_open_think`).
enum ThinkMode {
    none            // non-thinking family, or no reply-side format declared
    symmetric       // <think> ... </think> (Qwen, GLM)
    channel_switch  // Harmony channels (gpt-oss): <|channel|>analysis ... <|channel|>final
    asymmetric      // gemma-4: <|channel>thought ... <channel|> (asymmetric brackets by design)
}

//! The token marks a reasoning budget acts on, resolved per request from the family's template and the model's vocab
//! (`think_budget_marks_`); an empty `close` means no budget can act - thinking off, or a vocab without the markers.
struct ThinkBudgetMarks {
    open : array<int64>      //!< the token sequence a reply writes to open its reasoning span (a special, or harmony's channel mark and `analysis`)
    close : array<int64>     //!< the tokens forced at the budget to end the span: a close special, or harmony's end mark + final header
    close_tok : int64 = -1l  //!< the one token the model itself writes to leave the span (the close special; harmony's end mark)
    reopen : array<int64>    //!< the markers that end the turn once the forced close is out - a span re-opened past the budget is the model rambling past its answer
    opened : bool = false    //!< the generation prompt left the reply inside the span
}

//! The family's tool-calling convention — defs render, call parse, replay, and results framing
//! all dispatch on it (`ToolMode.none` = no format declared; the server answers `tools` with an
//! honest 400 there).
enum ToolMode {
    none        // no tool format declared
    hermes      // Qwen: JSON defs in the system prose, <tool_call> marker pair, results ride user turns
    harmony     // gpt-oss: developer-turn `functions` namespace defs, commentary-channel recipient calls
    gemma4      // gemma-4: asymmetric <|tool_call> ... <tool_call|> pair
    mistral     // Mistral v0.3+: [AVAILABLE_TOOLS] defs, [TOOL_CALLS] + JSON array, [TOOL_RESULTS]
    llama_json  // Llama-3.x custom functions: the whole reply is one JSON object; results on the ipython role
    xml_function   // Qwen3.5/3.6: the tool block AHEAD of the system text, <function=NAME><parameter=K> calls inside <tool_call>, results ride user turns
}

//! Per-arch chat template. `user` frames a user message; `assistant_open` is the generation prompt;
//! `stop` lists the special-token spellings that end a turn. `system` is empty for arches with no
//! system role (folded into the first user turn, e.g. Gemma).
struct ChatTemplate {
    add_bos : bool = false                    // prepend the tokenizer BOS at conversation start
    prelude : ChatTurn = ChatTurn()           // conversation-start parts after BOS (glm4moe: [gMASK]<sop>)
    system : ChatTurn = ChatTurn()
    default_system : string = ""              // the system text the model's own template states for a conversation that opens with none
    system_lead : string = ""                 // text the template writes ahead of every system turn's content (Llama-3.1+: the knowledge-cutoff line)
    system_dated : bool = false               // the template follows `system_lead` with a "Today Date:" line, so a system turn renders on every conversation
    system_date : string = ""                 // that line's date where the template fixes one; "" = the day the turn renders
    user : ChatTurn = ChatTurn()
    assistant_open : ChatTurn = ChatTurn()
    assistant_close : ChatTurn = ChatTurn()   // empty = derive from the user turn's tail parts
    think_suppress : ChatTurn = ChatTurn()    // appended to the generation prompt when thinking is off
                                              // (Qwen3-style empty think block; empty = no suppress form)
    // reply-side reasoning format (split_reasoning_/think_feed_ in the chat layer)
    think_mode : ThinkMode = ThinkMode.none
    think_open : string = ""                  // reasoning opener as decoded in the reply (symmetric/asymmetric)
    think_close : string = ""                 // closer; channel_switch carries Harmony's markers in the mode itself
    think_default : bool = true               // per-family; THINKING.md's table is the roster
    think_gate : ChatTurn = ChatTurn()        // spliced before the system content when thinking is ON (gemma-4 <|think|>)
    assistant_open_think : ChatTurn = ChatTurn()   // replaces assistant_open when thinking is ON (gemma-4 bare header)
    audio_pre : ChatTurn = ChatTurn()
    audio_post : ChatTurn = ChatTurn()
    image_pre : ChatTurn = ChatTurn()    // opens the image soft-token span (gemma-4: <|image>)
    image_post : ChatTurn = ChatTurn()   // closes it (gemma-4: <image|>); empty = family has no image arm
    stop : array<string>
    stop_nothink : array<string>   // extra stops when thinking is OFF (gemma-4: a channel marker in an instruct turn is framing noise — the turn is over)
    // tool-calling format (ToolMode.none = the family declares none; see hermes_tools)
    tool_mode : ToolMode = ToolMode.none
    tool_sys_prelude : string = ""    // opens the tool-definitions block in the system turn (marker modes)
    tool_sys_epilogue : string = ""   // closes the block + the call-format instructions
    tool_call_open : string = ""      // marker opening one call in assistant output
    tool_call_close : string = ""
    tool_resp_open : string = ""      // wraps one tool result in the reply turn
    tool_resp_close : string = ""
    tool_result : ChatTurn = ChatTurn()   //! one tool result's own turn (Qwen4's `tool` role); empty = the tool mode's framing
    call_tight : bool = false         //! replayed call blocks follow the content and one another with nothing between (Qwen4)
    trim_replay : bool = false        //! a replayed assistant turn's content is written without its edge whitespace (Qwen4)
    effort_lead : string = ""         //! opens every conversation as a system turn of its own, ahead of the reasoning level and a period (Qwen4); the tool block rides that turn, the caller's system text a system turn after it
    think_block_always : bool = false //! a replayed assistant turn writes its think block whether or not its reasoning is kept
    preserve_default : bool = false   //! a replayed turn keeps its reasoning unless the caller says otherwise
}

//! Chat-template part builders (for arch registration + the chat engine). `chat_text` is literal
//! text; `chat_special` is a special-token spelling the renderer resolves to an id; `chat_content`
//! is the slot the message text fills.
def chat_text(s : string) : ChatPart => ChatPart(kind = ChatPartKind.text, s = s)
def chat_special(s : string) : ChatPart => ChatPart(kind = ChatPartKind.special, s = s)
def chat_content() : ChatPart => ChatPart(kind = ChatPartKind.content, s = "")

//! Install the ChatML turns every ``<|im_start|>`` GGUF maps to, including empty-think suppression.
//! Template resolution removes unsupported reasoning forms; suppression also requires the think
//! specials in the vocab.
def chatml_chat(var ct : ChatTemplate) {
    ct.system.parts <- [chat_special("<|im_start|>"), chat_text("system\n"), chat_content(), chat_special("<|im_end|>"), chat_text("\n")]
    ct.user.parts <- [chat_special("<|im_start|>"), chat_text("user\n"), chat_content(), chat_special("<|im_end|>"), chat_text("\n")]
    ct.assistant_open.parts <- [chat_special("<|im_start|>"), chat_text("assistant\n")]
    ct.think_suppress.parts <- [chat_special("<think>"), chat_text("\n\n"), chat_special("</think>"), chat_text("\n\n")]
    ct.think_mode = ThinkMode.symmetric   // reply-side: <think> ... </think>, thinking fine-tunes only
    ct.think_open = "<think>"
    ct.think_close = "</think>"
    // qwen vision (<|vision_start|> ... embeddings ... <|vision_end|>). Declared on the
    // SHARED ChatML shape like gemma3's on gemma_chat: a text-only vocab lacks the markers and
    // the chat layer's image_vocab_ok gate refuses the pair there.
    ct.image_pre.parts <- [chat_special("<|vision_start|>")]
    ct.image_post.parts <- [chat_special("<|vision_end|>")]
    ct.stop <- ["<|im_end|>", "<|endoftext|>"]
}

//! Install the Gemma turn set (``<start_of_turn>``/``<end_of_turn>``, BOS at conversation start,
//! no system role — the chat layer folds it into the first user turn; pair with
//! ``lcaps.system_prompt = false``). gemma4's channel-based format diverges and stays in its file.
def gemma_chat(var ct : ChatTemplate) {
    ct.add_bos = true   // BOS = <bos>
    ct.user.parts <- [chat_special("<start_of_turn>"), chat_text("user\n"), chat_content(), chat_special("<end_of_turn>"), chat_text("\n")]
    ct.assistant_open.parts <- [chat_special("<start_of_turn>"), chat_text("model\n")]
    // gemma3 vision (<start_of_image> ... 256 embeddings ... <end_of_image>). Declared on
    // the SHARED shape because template detection cannot tell gemma3 from gemma2; a text-only
    // vocab lacks the markers and the chat layer's image_vocab_ok gate refuses the pair there.
    ct.image_pre.parts <- [chat_special("<start_of_image>")]
    ct.image_post.parts <- [chat_special("<end_of_image>")]
    ct.stop <- ["<end_of_turn>", "<eos>"]
}

let private HERMES_TOOLS_PRELUDE = "# Tools\n\nYou may call one or more functions to assist with the user query.\n\nYou are provided with function signatures within <tools></tools> XML tags:\n<tools>"   //! opens the tool block of the Hermes and the Qwen4 forms
let QWEN4_EFFORT_LEAD = "Reasoning effort is set to "   //! the line a Qwen4 template opens every conversation with, ahead of the level
//! ... as a Qwen4 template spells it: the lead joined to the level, a system turn at every level. A template that carries the
//! lead inside whole sentences alone states a level only while it thinks, and is no Qwen4 template
let QWEN4_LEVEL_LINE = "'{QWEN4_EFFORT_LEAD}' + effort"

//! Install the Hermes-style tool-calling format (the Qwen2.5/Qwen3 chat template's tool block):
//! ``<tools>`` JSON definitions in the system turn, ``<tool_call>`` JSON calls in assistant
//! output, ``<tool_response>`` results riding user turns.
def hermes_tools(var ct : ChatTemplate) {
    ct.tool_mode = ToolMode.hermes
    ct.tool_sys_prelude = HERMES_TOOLS_PRELUDE
    ct.tool_sys_epilogue = "</tools>\n\nFor each function call, return a json object with function name and arguments within <tool_call></tool_call> XML tags:\n<tool_call>\n\{\"name\": <function-name>, \"arguments\": <args-json-object>}\n</tool_call>"
    ct.tool_call_open = "<tool_call>"
    ct.tool_call_close = "</tool_call>"
    ct.tool_resp_open = "<tool_response>"
    ct.tool_resp_close = "</tool_response>"
}

//! how many leading elements `a` and `b` share
def common_prefix_len(a, b : array<int64>) : int64 {
    let cap = min(long_length(a), long_length(b))
    var n = 0l
    while (n < cap && a[n] == b[n]) {
        n ++
    }
    return n
}

//! Install the Qwen3.5/3.6 tool format: the ``<tools>`` JSON definitions open the system turn AHEAD of the system text
//! under a fixed instruction, a call is ``<tool_call>\n<function=NAME>\n<parameter=K>\nvalue\n</parameter>\n</function>\n</tool_call>``,
//! results ride user turns as with Hermes, and a thinking turn's generation prompt ends in an open ``<think>`` line.
def xml_function_tools(var ct : ChatTemplate) {
    hermes_tools(ct)   // the same four markers; the mode, the instruction text and the opener differ
    ct.tool_mode = ToolMode.xml_function
    ct.tool_sys_prelude = "# Tools\n\nYou have access to the following functions:\n\n<tools>"
    ct.tool_sys_epilogue = "</tools>\n\nIf you choose to call a function ONLY reply in the following format with NO suffix:\n\n<tool_call>\n<function=example_function_name>\n<parameter=example_parameter_1>\nvalue_1\n</parameter>\n<parameter=example_parameter_2>\nThis is the value for the second parameter\nthat can span\nmultiple lines\n</parameter>\n</function>\n</tool_call>\n\n<IMPORTANT>\nReminder:\n- Function calls MUST follow the specified format: an inner <function=...></function> block must be nested within <tool_call></tool_call> XML tags\n- Required parameters MUST be specified\n- You may provide optional reasoning for your function call in natural language BEFORE the function call, but NOT after\n- If there is no function call available, answer the question like normal with your current knowledge and do not tell the user about function calls\n</IMPORTANT>"
    ct.assistant_open_think.parts <- [chat_special("<|im_start|>"), chat_text("assistant\n"), chat_special("<think>"), chat_text("\n")]
}

//! Install the Qwen4 chat form over the ChatML turns: a first system turn that states the reasoning level and carries the
//! tool block, the think block opened bare on every assistant turn (closed at once on a turn that does not think, and
//! written on every replayed turn), the Qwen3.5/3.6 call blocks tight under the content, and a tool result a turn of its own.
def qwen4_chat(var ct : ChatTemplate) {
    xml_function_tools(ct)
    ct.tool_sys_prelude = HERMES_TOOLS_PRELUDE
    ct.tool_sys_epilogue = "</tools>\n\nIf you choose to call a function, use exactly this format:\n<tool_call>\n<function=\{function-name}>\n<parameter=\{parameter-name}>\n\{parameter-value}\n</parameter>\n</function>\n</tool_call>"
    ct.tool_result.parts <- [chat_special("<|im_start|>"), chat_text("tool\n"), chat_content(), chat_text("\n"), chat_special("<|im_end|>"), chat_text("\n")]
    ct.call_tight = true
    ct.trim_replay = true
    ct.effort_lead = QWEN4_EFFORT_LEAD
    ct.default_system = ""
    ct.assistant_open_think.parts <- [chat_special("<|im_start|>"), chat_text("assistant\n"), chat_special("<think>")]
    ct.think_suppress.parts <- [chat_special("<think>"), chat_special("</think>")]
    ct.think_block_always = true
    ct.preserve_default = true
}

var private g_chat_templates : table<string; ChatTemplate>

//! Keep `ct` as the chat template of architecture `name` (moved in). Called from [init].
def register_chat_template(name : string; var ct : ChatTemplate) {
    g_chat_templates[name] <- ct
}

//! A clone of `name`'s chat template, an empty one where none is registered (the chat layer / tests consume this).
def arch_chat(name : string) : ChatTemplate {
    var out = ChatTemplate()
    g_chat_templates |> get(name) $(ct) {
        out := ct
    }
    return <- out
}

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

//! The chat template for a model: sniff the GGUF's embedded `tokenizer.chat_template`
//! first, falling back to the arch heuristic. GGUF general.architecture is "llama" for both
//! Llama-3 (BPE) and Llama-2 (SentencePiece), so the fallback disambiguates by tokenizer backend.
def chat_template(m : ModelText) : ChatTemplate {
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
