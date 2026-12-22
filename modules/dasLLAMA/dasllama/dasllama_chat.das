options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_chat shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_transformer   // the umbrella fires each arch [init] registration; requiring dasllama_common directly would drop them
require dasllama/dasllama_chat_text public   // the conversation as text: prompts, replies, tool calls
require dasllama/dasllama_audio      // AudioTower + encoder: chat sessions can carry an audio tower
require dasllama/dasllama_vision     // VisionImage + geometry/letterbox/normalize for the image turn
require dasllama/dasllama_vision_embedder   // VisionEmbedder: chat sessions can carry a vision arm of any family
require daslib/strings_boost  // join() to assemble a segment / the streamed reply in O(n)

// The chat layer (layer 2). One engine drives every model: create_chat resolves the arch's chat
// template (from the transformer's registry), add_user queues a message, respond renders the turn,
// prefills it, streams the reply, and keeps the whole conversation in the session's KV cache. The
// per-model chat format is data — a ChatTemplate part list — so there is no per-model code here.

//! A chat conversation over a model: its text, the KV-cache session, and the media arms. A session created with
//! an audio tower (``create_chat(model, tower)``) also owns the tower + encoder scratch and can take ``add_user_audio``.
struct ChatSession : ChatText {
    session : Session = Session()
    tower : AudioTower = AudioTower()     // d_model == 0 => text-only chat
    enc : EncoderState = EncoderState()   // encoder scratch (sized once at create)
    embedder : VisionEmbedder = VisionEmbedder()   // kind == none => no vision arm
    embedder_scratch : VisionState = VisionState()
}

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

//! Start a conversation over `model`. `system` is the system prompt (empty = none); `max_new` caps
//! each reply; `kv_dtype` is the session's KV-cache codec (automatic default, f32 = bit-exact reference).
//! A model can drive many independent ChatSessions.
def create_chat_(model : Model; system : string = ""; max_new : int64 = 256l; kv_dtype : KVDtype = KVDtype.automatic) : ChatSession {
    var c = ChatSession()
    open_chat_text(model, c, system, max_new)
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
    consume_pending(c)
    var inscope close : array<int64>
    render_parts(m, c.close_parts, "", close)
    eval_(m, c.session, close)
    c.history |> push(Message(role = Role.assistant, content = text))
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
    let prompt_opened = prompt_opens_think(c)   //! read before the consume below clears the pending turn it looks at
    consume_pending(c)
    let reply = join(reply_parts, "")
    // a reply ENDING in a tool call leaves the model turn open - the responses continue it
    let reply_ends_open = empty(c.tools_json) ? false : track_reply_calls(c, reply, prompt_opened)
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
