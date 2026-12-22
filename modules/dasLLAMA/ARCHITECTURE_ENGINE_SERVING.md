# dasLLAMA Architecture - serving and prefix-cache charters

Companion to `ARCHITECTURE.md` beside `ARCHITECTURE_ENGINE.md`; a section is cited by its
anchor.

### Serving {#scheduler-step}

- **`dasllama_scheduler.das`** - the continuous-batching scheduler over an `LlmModel` (`dasllama_llm.das`), real or fake;
  `dasllama_llm_adapter.das` makes one of a `Model`, its sessions and prompt cache in `dasllama_llm_engine.das`. One synchronous thread: each
  `scheduler_step` reaps the streams that finished on an earlier tick (`reap_finished` - the
  finished turn's close tokens eval, its snapshot and its donation run only once the caller has
  drained the finished event, so they never sit between a reply's last token and its finish on the
  wire; the reap runs ahead of admission, so the slot a finished stream frees goes to a queued
  request on the same tick), admits queued requests while no admitted stream is prefilling with a
  SHARED checkpoint stop still ahead of it - the opening's head, the system opening, a stable
  opening that is no tail (a request admitted then would prefill the opening that stop is
  about to leave for it; admitted after the stop it attaches the checkpoint, the opening two
  requests of one minute share, instead of prefilling it again - and a prefilling stream past its
  shared stops, with only its own conversation's stops ahead, or with none, holds nothing back,
  since the newcomer's chunks ride the same windows; a
  queued request holds no session - its KV memory exists from admission on, and in paged mode
  admission attaches the longest prefix-cache hit, whose positions never prefill), runs one `eval_batch` decode step over every
  decoding stream (a self-speculative scheduler instead ticks every stream's round through
  `mtp_spec_eval_batch`, one joint verify where a driver seats one, and counts the tick as a
  batched step only when every stream's rows rode it; in device mode every seat of the round - the
  draft, its verify, a rejected round's rollback, the continuation's seam row - runs on the device
  over the stream's region, so the server homes a speculating slot's streams there only where the
  armed driver serves them all, `gpu_resident_mtp_device_home`), and ONE
  prefill call over every prefilling stream's next text chunk, the two in the order `#prefill-first`
  states (`prefill_tick`: the segments of one
  window through `eval_segments`, FCFS inside the quantum - the first stream's chunk whole, the next
  streams' rows while the quantum leaves room - so two prompts' tails cost about one window where
  the GPU serves segments (`ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-segments`) and run one after
  the other elsewhere; a stream with a media span ahead takes no segment, and when the first
  prefilling stream is one, or the scheduler is device-home on a model the driver's segmented window
  declines (`gpu_device_prefill_segments`: a per-layer-embedding model whose side rows the device does
  not gather, a hyper-connection model, routed experts on the host, or a block-codec mirror - each stream's chunk would cost its own window
  and the tick would cut the next stream's prompt short for nothing), the tick is that stream's own
  call, `prefill_one_chunk`) - the quantum `chunk_tokens` while a stream decodes between two calls (`prefill_decode_steps`
  above 0), since the call is the stall every decoding stream waits out, and at least `idle_chunk_tokens`
  where none does, since a prefill window's cost is mostly fixed and nothing waits on it; `chunk_defaults` names
  both sizes per serving backend (the chunk the whole 4096-row window where a GPU prefills - on Metal a 512-row window costs half as much again a row, and sixteen prompts together prefill at 5700 tok/s under it against 3400 - and 64 on the CPU, whose chunk costs its token count, so the stall follows it down; a prompt past one window sends its odd part first, `window_take`, so the short window runs where the fewest keys lie behind it; idle 512
  on the CPU and on a GPU the wider of 2048 and the driver's prompt window, `idle_chunk_default` - on Metal one 4096-row window a call
  (`METAL_IDLE_CHUNK_TOKENS`), and on Vulkan a window streams the routed layers' expert stacks through the device once, so a chunk
  under the window streams them again per chunk: a 3k prompt in two 2048 chunks sweeps twice where the 4096 window sweeps once); paged serving donates finished streams'
  KV pages to the prefix cache, device mode parks their regions (the pool's address room: `#kv-pool-reserve`). A finished turn's close - its
  closing tokens evaled ahead of the donation or the park - runs where `turn_closes` says so: the scheduler's own `turn_close` where it names one, else by the stream's
  kind - on for a paged stream, off for a device-home one, whose next request attaches no further for the close and waits
  behind it - and never under `DASLLAMA_TURN_CLOSE=0`. Without it a paged stream files nothing at its turn's end and a
  device-mode park leaves the region's rows as they stand, so the conversation's next turn prefills the closing tokens in
  its own window. A prompt is one position stream: a media
  span's rows stand in it as ids of the media's content (`media_position_id`), so the prefix cache matches,
  attaches and donates across an image or a clip as across text. A span evals as one body, and up to
  a chunk of the text either side of it rides that body (`prefill_media_body`) - a prefill call's cost is mostly
  fixed, so a turn's opening, its media and its closing text are one call where three would each pay the floor. On a
  gemma-4 E-series decoder the body carries each row's token id (`Session.embd_ids`, 0 for a media row): a text row
  takes its own token's per-layer input and only the media rows the padding token's. A decoder with an n-gram side
  input carries them too, a media row standing as the model's embedding-row token (`ple_embd_token`), and the embedding
  prefill runs the arch's pre-stack step over them as the token prefill does (`embd_pre_stack`); a body with no ids reads
  every row as an embedding row.
  A span attaches
  whole - a hit ending inside one counts as no hit - and a hit past a grid-roped span restores the span's
  rope advance on the session. A request may leave a span's rows out where it counts on the cache to hold
  the span (`prefix_match_len` is the probe for that); if the cache has lost it by admission the stream
  finishes `media_lost` and its caller brings the rows. A request may carry a `TokenConstraint`
  (`PendingReq.constraint`, a `TokenConstraintBox`); the stream takes it over at admission, points
  its session at it, and frees it with the stream. A constrained stream never joins a speculative
  round and never asks the device for its pick: both would commit tokens the constraint has not
  seen. On a self-speculative scheduler the round skips such streams and they take one plain
  `eval_batch` step after it, in a batch of their own; a stream outside its tool call under
  `mtp_calls_only` is skipped the same way (`#mtp-calls-only`). A stream whose constraint admits no token
  finishes `constraint` with nothing emitted for that step. A request's stop strings (`PendingReq.stop_strs`)
  end the stream where one's text begins, finish `stop`, through a hold on the piece stream: a token's text
  that could still begin a stop string waits in `Stream.stop_hold` (`stop_scan`), rides the next piece event once
  it cannot, and flushes as a piece of its own when the stream finishes another way - so no emitted byte is ever
  taken back, and a stop string split across tokens still cuts. Results flow out as `SchedEvent`s - no HTTP here.
  `utils/dasllama-server` owns the writers; `tutorials/dasLLAMA/13_serving.das` is the
  teaching consumer; `tests/test_scheduler.das` gates it against `generate()` references.
  The step clears its gather arrays (`batch_rows`, `batch_toks`, `batch_idx`) at the end of its
  decode step, before the tick's prefill chunk and before the next tick's reap: `batch_rows` holds
  borrowed pointers into the sessions the reap deletes, and a validating heap collect between
  steps walks every pointer the array still holds. `prefill_tick` clears `seg_rows` before it
  returns for the same reason: it holds borrowed pointers into the streams' sessions, and
  admission and the reap move the streams.

### The prefix cache's partial page {#prefix-tail-page}

The page cache shares the whole pages a prompt matches and COPIES the one page after them for the
leading rows the prompt shares with it. `prefix_insert_` enters a donation's pages whole and its last
page partial (keyed by the hash of the history each closes), and links each entry to the pages that
followed it, a donation each (`PrefixEntry.nexts`). `prefix_attach_` walks the whole pages by hash,
then takes, of the pages linked past the last hit, the one sharing the most leading rows with the
prompt, short of the prompt's last token; the taker gets `kv_pool_copy_group` of it and writes
the page's remaining rows itself, the donor's page staying the cache's hold alone. A conversation's
next turn therefore attaches all of the history it repeats, not its whole pages - the served turn's
shape is a reply that filled the page the prompt ends in: with 64-row pages, whole pages alone leave a
turn 57 to 76 tokens to prefill through a 128-expert MoE where the reference prefills the turn's own 19. A link is weak: an evicted page's key
misses, and a page reaching nothing cached past it attaches nothing partial. A prompt no whole
page serves reads the same kind of list off the cache itself - the key of every donation's first
page (`PrefixCache.roots`) - and copies the first page it shares the most leading rows with. The
match is therefore the longest common prefix of the prompt and a cached history at any length - a
request that repeats an earlier one's opening and changes a word reuses the rows before the word,
under a page or past it.

### The reasoning budget {#think-budget}

A request's `thinking_budget` (`PendingReq.think_budget`, the server's field of that name; 0 = none)
is the number of reasoning tokens a thinking reply may spend before the scheduler closes the span
for it. The scheduler reads tokens, not text, so the span's bounds come with the request as token
marks (`ThinkBudgetMarks`, `think_budget_marks_`): the token SEQUENCE a reply writes to open the
span (the family's open marker encoded with its specials parsed - Qwen's `<think>` is one token,
gemma-4's `<|channel>thought` the channel mark and a word, harmony's the channel mark and
`analysis`, which the answer's `final` channel does not match), the one token the model writes to
leave it (`close_tok`: the close special, harmony's `<|end|>`), the tokens the budget forces, and
whether the generation prompt already opened it (Qwen3.5/3.6's opener ends inside the block;
gemma-4's continuation after a tool result re-opens the channel). A stream matches the open
sequence token by token (`think_budget_track`, `Stream.think_open_at`), counts every token it emits
inside the span, leaves on `close_tok` - never on a token of the forced close, whose first token a
symmetric family's reasoning writes freely - and, at the budget, queues the forced close as
`Stream.forced`: the steps that follow emit it in the sample's place, the sample still drawn so a
device pick landed for the step is consumed and the sampler's state advances as on every other
step (`sample_advance`). The length cap drawing within the forced close's length forces it early,
so the close lands inside `max_tokens`; a cap already shorter than the forced close keeps the
model's own close marker alone, so the span still ends. The forced close is the family's own - a symmetric family's
close special after the sentence the Qwen3 recipe inserts at a spent budget (a bare close
mid-thought leaves the model reasoning on in its content and closing again at the end), gemma-4's
`<channel|>`, harmony's `<|end|>` followed by the final channel's header, each followed by the
template's blank line - so the server's reply-side splitter reads it as the model's and the answer
begins as content. Once the forced close is out, the marks' `reopen` tokens arm the stream's
instruct-mode marker guard (`Stream.nothink`, its content already seen): a span the model re-opens
past the budget - gemma-4's channel markers, harmony's channel mark, a symmetric family's open
special - ends the turn as a
marker after content does in instruct mode, since a thought re-opened after the cut never reaches an
answer. The marks are looked up by name, not through the tokenizer's special parse, which does not
see an asymmetric bracket such as `<channel|>`. A stream with a forced close pending
leaves the speculative round for a plain step, as a constrained stream does: the round's drafts
would run past the close. A budget on a turn that does not think, or on a vocab without the
markers, has empty marks and acts on nothing. `PendingReq.think_repeat_stop` forces the same close
where the span's second repeated one-line paragraph ends (`think_repeat_feed`), with no budget set.

### Prefill ahead of decode {#prefill-first}

While a stream is on its prompt a tick is that prompt's prefill call and nothing else: no stream
decodes, and a stream whose prompt is in does not start (`Stream.start_held`). The first tick with no
prompt left starts every held stream - each samples its first token from its own window's logits,
which its session holds - and ends there, so the first tokens reach the wire ahead of the first
decode step; from then on a tick is one batched decode step. A stream is held to the next tick even
where no other prompt is left at its window's end: a request that came in under the window is admitted
at that tick's start, ahead of the start. The order is a loaded server's: a wave's prompts cost their
windows back to back, and the decode that follows carries every stream of the wave in one batch from
its first step. It costs the first token of a stream that was ready early, and the tokens of the
streams already decoding when a prompt arrives, which wait out its prefill.

`create_scheduler`'s `prefill_decode_steps` above 0 (the server's `prefill_decode_steps` key) is the
other order: that many decode ticks run between two prefill calls while a stream is on its prompt
(`Scheduler.steps_since_prefill`), a stream starts at its window's end, and a decode tick that emitted an
event ends ahead of the call it owes (`chunk_owed`), so the caller drains a token to the wire before
another stream's window. At 1 a decode tick and a prefill call alternate.

### Speculative rounds inside a tool call only {#mtp-calls-only}

A speculating scheduler created with `mtp_calls_only` runs a stream's round only on a tick the stream
enters inside a tool call; every other step of the reply is plain. The policy is for a model whose
round pays on a call's fixed shape and not on free prose. The call's bounds come with the request as two tokens
(`PendingReq.call_open_tok`, `call_close_tok`): the one token the family writes to open a call and
the one that closes it, which the server looks up by name from the template's `tool_call_open` and
`tool_call_close`. A stream sets `Stream.in_call` on the open token and clears it on the close
(`call_span_track`), a round's accepted drafts included. A tick rules on each stream once, at its
start (`round_skips` into `Stream.round_skip`): a stream outside a call is one more stream the round
skips, and it takes the tick's plain step beside the constrained and forced-close streams, with its
sampler's selection ask as on a plain tick. A stream whose round closes its call takes its next
plain step on the next tick. A stream missing either
token - a family whose call does not sit between two single tokens, a raw completion - is never
inside a call and drafts nothing. A plain step of a speculating scheduler lands the trunk's carry
row for the draft head, so a call's first round starts warm; the head's own K/V rows for the plain
stretch stay unwritten, and a round reads them as they stand.

### The prefix cache on a recurrent model {#prefix-recurrent-checkpoints}

A deltanet hybrid's K/V pages continue nothing alone: its recurrent state exists at one position only, so `dasllama_prefix.das` caches a CHECKPOINT (`PrefixState`) - the evaled tokens, their page groups, and a `DnSnapshot` (`dn_snapshot_take`: the state brought to the host through `dn_state_to_host`, where a device driver registers its mirror's copy-down; the n-gram ring; the draft head's carry). A prompt attaches the deepest checkpoint whose every token opens it: the pages below the last row's are shared, the last row's page is copied even when whole (the draft head rewrites row n - 1 for the token that follows), the snapshot is restored. Because the position is exact, the prefill LEAVES the state at every stop inside its window: the scheduler names the window's interior stops on the session (`window_stops`, `Session.dn_stops`), the recurrent prefill answers one snapshot a stop (`Session.dn_captures` - the CPU chunked scan ends a scan chunk at the stop's row and copies the head states and the taps input rows there, the Metal window writes them into a capture arena off its group table (`ARCHITECTURE_GPU_MTP.md#dn-group-stages`), the Vulkan window into the region's checkpoint rows (`ARCHITECTURE_GPU_VULKAN_WINDOW.md#vk-prefill-dn-block`)), and the scheduler files them after the one window (`file_captures`): a capture is filed as the same stop at a window's end would be - of the same kind, a `tail` at the request's own stable opening or at the last message's close, an `opening` elsewhere - into the prefix cache for a host-cached stream, and left in its region's checkpoint row and queued for the host pool for a device-home one. A capture holds no draft carry (`DnSnapshot.mtp_h` empty: a window computes the head's hidden row at its last row alone), so a speculating stream attached at one runs its first round cold (`mtp_round_cold_why`) and drafts from the next. A window that leaves a stop unfilled is refused (`dn_capture_check`), since an unfilled snapshot holds no state of its position and a checkpoint of it would hand a wrong state to every prompt that attached it; a stop at the window's end is the live state. The stops (`prefix_checkpoint_at`) sit at the caller's stable opening (`PendingReq.stable_at`, the server's `render_turn_marked` - every earlier turn plus the last turn's opening, where the requests sharing that history part: on the house assistant's traffic the note ahead of the phrase, which every request of the minute carries), else at the longest opening an earlier checkpoint shares; then, a page or more past that, at the last message's close, ahead of the generation prompt (`PendingReq.messages_end_at`, the server's `RenderedTurn.messages_end`; `Stream.ckpt_end_at`; a caller naming none gets the prompt's end less one token): the same prompt asked again and the conversation's follow-up both match there, where a generation prompt the client replays otherwise - the think block a thinking-off turn opens - would end the match a few tokens short of a stop at the prompt's end, and a checkpoint needs its every token; and earlier at the opening every request on the same system prompt and tool set shares (`PendingReq.system_at`, the server's `ChatSession.first_opening`), and earlier still at the opening's shared head (`PendingReq.system_head_at`, `system_head_opening_`: the opening rendered without the tools and without the system text, each matched token by token against the whole, the longer match the head - the system text ahead of a Hermes tool block, the tool block ahead of a Qwen3.5/3.6 system text) - each stop a page or more past the hit and a page or more under the next - so a new conversation attaches the system text another conversation prefilled whatever tools it declares, or the tool block whatever system prompt it carries. A window that holds no more stops than a region keeps checkpoint rows (`gpu_device_kv_checkpoint_rows`: four, or the fewer the resident plan picks) ends at no stop, so there the stops add no window and a cold prompt runs one window a chunk; a window that would hold more ends at the first stop past that count, which the window's end files as its live state (`take_within_rows`), and the next window takes the rest. A finished turn leaves one more past its close tokens, which the conversation's next turn attaches: the close evals the template's close tokens after the reply (`close_turn`), and a stop a speculative verify already evaled (`Stream.stop_row_tok`: an accepted draft the stream finished on, its row standing) counts as the close's first token, so only the close tokens past it are evaled; a stop off the template's close ends the evaled history there, and no finished-turn checkpoint is left (`donate_stream` logs why), since close rows past a token the next turn's prompt does not carry would be rows the prompt never matches. The two kinds are kept apart (`PrefixStateKind`): a stop at a shared position - the system text, the system opening, an opening an earlier checkpoint shares - is an `opening`, which other requests share; the stop at the request's own stable opening (`Stream.ckpt_at_tail`) and the finished turn are `tail`s, which only that conversation's next turn extends; and a tail another request later stops at becomes an opening. Kinding the stable stop as an opening is the defect the budget then shows: every conversation's own history counts as shared, and the tails-first order protects nothing. `max_state_bytes` (`--prefix-state-mb`; the server's default is a quarter of the box's RAM, `prefix_state_budget_mb`; a serving box's prompt cache is budgeted this way elsewhere too) bounds their bytes - every snapshot's arrays plus the rows of every held page counted ONCE (`prefix_state_charge`, kept in `PrefixCache.state_bytes` as each checkpoint stands and drops, a page charged as the first checkpoint takes it and freed as the last lets it go, `PrefixCache.state_holds`: the checkpoints of one conversation share every page under their fork, and `PrefixState.nbytes`, a checkpoint's own figure, would charge those pages once per checkpoint; the pool grows on demand, so the held pages are memory the budget alone bounds) - and `max_states` (`DEFAULT_PREFIX_STATES`, 16, for a library caller; the server's default is its byte budget over one checkpoint's recurrent state, 256 to 1024 (`slot_prefix_states`), `--prefix-states` setting it by hand) caps their count; past either, the tail used longest ago goes first, and an opening only when no tail stands; the newest checkpoint stands even when it alone passes the byte budget.

### A cached context as a file {#context-file}

**A context file is one request's prefix-cache donation on disk: the token ids, every K/V plane's rows in the pool's
codec, and on a recurrent model every checkpoint along them, each with its state.** A request leaves a recurrent model
more than one checkpoint - the stops its prompt's prefill filed and its finished turn - and they serve different next
requests: a prompt that extends the same prompt attaches a stop, the conversation's next turn the finished turn. Their
rows are one run (a checkpoint holds its session's own pages, and the one row a later writer rewrites, the draft head's at
a checkpoint's last position, is rewritten by whoever continues from it), so `prefix_file_save_` writes the rows of the
longest once and each checkpoint's position, kind and state after them; on a dense model it attaches the longest cached
prefix to a carrier session of the pool, as an admitted request would, and writes the carrier's rows. `prefix_file_restore_`
fills a fresh carrier from the file and donates it as the recording request did (`prefix_insert_` a checkpoint, or once
for a dense page chain), so the next prompt opening with those tokens attaches and prefills only its tail. Neither path
is a second cache: the file holds what the `PrefixState`s or the page chain hold, flattened to position order, so it does
not depend on the pool's page size. The rows
are the host codec's, not a backend's, so a file recorded on one GPU home restores on another and on the CPU; a
device-home stream gets them the way it gets any pool hit (`#device-home-pool`). The header refuses a file of another
model's geometry or weights (a mark of the recording model's final norm, `context_model_mark`), another K/V codec or a
longer context than the server's, and a file cut short, each by name; the restore reads every checkpoint's words and the
file's length before it donates the first, so a file that refuses leaves the cache as it stood. A
restored state carries the rounding of the build that recorded it: it serves speed measurement of what follows a long
context, never a correctness compare against a fresh prefill.

The scheduler saves and restores a context only while it is idle - paged serving on, no stream admitted and none queued -
and never on device-home streams that keep no host pool (`DASLLAMA_DEVICE_POOL=off`), whose rows live on the GPU alone
(`context_file_why`). `context_save` writes the context the last finished request left - its prompt, its reply and the
turn's close where it ran (`Scheduler.last_toks`) - after the rows a device-home region alone holds come down into the pool
(`flush_parked` over every parked claim); `context_restore` sets `last_toks` to the file's ids, so a save after a restore
writes the same context back.

### A session's K/V buffers start unfilled {#kv-slab-start}

A flat session (`make_run_state`) sizes its K and V slabs for the model's whole context, and a reader reads rows a store
wrote - a prompt whose draft head no warm reached stores its head rows as zeros
(`ARCHITECTURE_GPU_VULKAN_MTP.md#resident-head-prompt-warm`) - so the slabs take no fill: `kv_slab_start` reserves and sizes them with no write, and the OS backs a page when a
row first lands on it. The session's resident memory follows the positions it stored, not the context its file declares.
`KvInit` names the three starts (`set_kv_init`, `DASLLAMA_KV_INIT`): `unfilled`, the default; `zero`, every byte 0; `poison`,
every byte 0xFF - a NaN in the f32 and f16 codecs and in a block codec's scale, so a read of a row no store wrote reaches the
logits as NaN. A paged session's blobs grow the same way, the bytes a growth adds started as the knob asks (`kv_blob_grow`
through `kv_bytes_start`, which both share and which says the start once where it writes). The test runner's
`--poison-kv` runs a suite under the poison start: the run that holds a reader to written rows.

### The paged pool's reserve {#kv-pool-reserve}

A paged pool keeps a layer's pages in one array, so a growth past the array's capacity moves it: a copy of every cached
page, on the scheduler's thread, inside one request's first token (2.2 GB where a 27B's pool passes 32768 positions). The
scheduler therefore reserves the pool's address room when it is made - every stream's context plus the cache's retention
(`kv_pool_reserve`) - and a growth stops at the reserve while under it (`kv_pool_grow`), since a doubling past a reserve
that is no power of two would move the array for room the pool never asks for. The reserve is the whole ask
(`kv_reserve_groups`): address room is untouched memory, and a page commits when a group is first written. Windows alone
charges room as it is reserved, so there the reserve stops at `KV_POOL_COMMIT_RESERVE_BYTES` and a pool past it moves
on its doublings.

### The host pool behind device-home streams {#device-home-pool}

A device-home stream's openings live on the card in two places only: the parked claim a region keeps for the finished stream,
and the region's `RDEC_DN_SNAPS` checkpoint rows (`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md`, the device-home checkpoints). Both
die when another stream takes the region or a newer checkpoint takes the row, so the card holds as many openings as it has
regions - four on a four-stream slot - where a host-cached slot's prefix cache holds what a quarter of the box's RAM holds.
A workload that keeps more openings alive than that (a shared system prompt per channel, a tool block, several conversations
a minute) loses them on the card and keeps them on the host, so the card's cache is the smaller one exactly when the card is
the faster tier. The pool closes that: a paged scheduler in device mode keeps the same `PrefixCache` over its `KVPool` that
its host-cached streams use, and a device-home stream's openings enter it as copies. Live streams stay device-home - nothing
crosses the bus per token; the pool holds the parked and the evicted state. A hyper-connection model's streams are admitted
like any other's: its n-gram conv ring rides the region's checkpoint rows and the snapshots peeked off them
(`ARCHITECTURE_GPU_VULKAN_RESIDENCY.md`, the device-home checkpoints), and the pre-step's id window, which no device row holds,
is seeded from the tokens the scheduler keeps (`ple_window_seed`) at adoption (`parked_adopt`) and when a snapshot is filed
(`pool_keep`). An indexer model's pool holds the raw indexer keys as one more plane a page (`KVPool.qsa_plane`): an opening's
export writes them beside its K/V rows and its import brings them up (`ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa`).
A model that holds no weight plane on the host serves a stream from a device region alone, so a scheduler over it takes no
more streams than the armed driver's regions: `create_scheduler` refuses that shape at creation, by name
(`scheduler_regions_why`), in the sentence dasllama-server's slot refusal gives (`streams_regions_why`), and one stream on a
host-cached session in the mirror codec stays served. Ahead of each engine call for a stream of a model the driver holds - the whole prompt at its admission, each decode step - the scheduler asks the driver (`eval_unserved_why`, `ARCHITECTURE_GPU_VULKAN_RESIDENCY.md#resident-pass-hydrate`): a stream the driver would pass finishes "unserved", the driver's reason its finished event's text, with no call made and nothing of it kept for a later turn (`finish_unserved`), and the streams beside it step on; a turn's closing tokens the driver would pass are not evaled (`close_turn`).

- **Down.** A copy is made when the card is about to lose the state, not before: nothing crosses the bus before a stream's
  first token, and a conversation that goes on in its own region copies nothing. Each checkpoint stop the region keeps
  (`gpu_device_kv_checkpoint`, a device copy into a checkpoint row) is recorded on the stream (`Stream.pool_stops`) - an opening
  at or under the request's shared opening (`Stream.ckpt_shared_to`: the system text's head, the system opening), a tail past
  it. At the park the openings go into the cache (`pool_export_live`; every request on a system prompt leaves one, so after
  the first it is a touch), and the tails - the conversation's own stops and its finished turn, a dense model's rows - stay
  listed on the parked claim (`ParkedKv.tails`). They go into the cache when the region is about to change hands
  (`flush_parked`, `pool_export_parked`, read off the parked region's slots and rows): before another conversation on the
  claim's opening rewrites the claim's rows past it (an adopter short of the claim's first tail; the conversation's own next
  turn, past that tail, supersedes them), before a fresh or pooled session binds the least recently used regions
  (`flush_victims`, `gpu_device_kv_victim_claims`: one region for each stream admitted but not yet in one), and before a claim
  drops out of the parked list. A tail a later stop of the same conversation overwrites in the region's checkpoint rows is not
  copied: the conversation's newer tail extends it. The rows come down into a carrier session's pages (`Scheduler.pool_host`, a paged session of the pool that
  holds pages only while a move runs) through `gpu_device_kv_export`, every page run of every layer in one submit through the
  driver's staging (`rdec_kv_xfer`; run by run, a submit each, the 35B's pooled opening is a few hundred submits); only the rows
  past the pages the cache already holds of the same tokens are read (`prefix_share_pages`: a checkpoint's whole pages under the
  longest opening it shares, or the page chain's), so a conversation's later stops cost their own rows and the shared system
  prompt's pages are held once. The state is copied off the region - the slots where it stands at the position, else the
  checkpoint row its stop saved - in one submit, the region left as it stands (`gpu_device_kv_snapshot`,
  `gpu_device_kv_parked_snapshot`, `rdec_dn_peek`: a flush would hand a live stream's slots back and its next chunk would take
  them up again), and enters through `prefix_insert_snapshot`. A checkpoint the cache already holds is touched instead
  (`prefix_state_touch`), so nothing is read. The copies out of the driver's staging run a layer, or a page run, a lane
  (one thread's memcpy is the move's floor), into the arrays of a checkpoint the cache dropped where one waits
  (`PrefixCache.spare`, two at most, outside the budget: a full pool drops one a copy, and fresh arrays are fresh pages to
  fault in).
- **Up.** At admission (`device_attach`) the parked claim sharing the longest opening is weighed against the cache's longest
  (`prefix_state_match_len`, `prefix_match_len`); the device's is taken where it is as long - it costs no copy - and the pool's
  where it is longer: `prefix_attach_state_split` shares the checkpoint's pages into the carrier and lends its state to the
  scheduler's block, where `gpu_device_kv_import` binds a region to the session, takes the rows up and uploads the state from
  the checkpoint's arrays into the region's slots as the session's own (`gpu_device_dn_import_`) - a discrete home's session has
  no host array for it (`ARCHITECTURE_GPU_VULKAN_DECODE.md#dn-step-owner`). A dense model attaches pages the usual way (`prefix_attach`) into the carrier.
- **Budget.** The pool is the host cache, so its bounds are `--prefix-state-mb` and `--prefix-states` with their accounting -
  every snapshot plus each held page once - and their order: tails used longest ago first, openings only when no tail stands
  (`#prefix-recurrent-checkpoints`). A dense model's pages fall under `prefix_groups`. The server's quarter of RAM is the
  RAM the process may hold: under a container's memory limit (the cgroup's `memory.max`, v1's `memory.limit_in_bytes`) that
  limit, not the host's total, since a pool sized past it makes every new snapshot's pages wait on the container's reclaim.
- **Where it stands aside.** The pool serves a paged scheduler whose pool codec is the mirror's (the rows move as bytes), with
  no n-gram side input (its ring can sit on the device), on a model whose device prefill continues past zero, and under a
  speculating scheduler only where the driver runs the whole round on the device (`device_pool_on`,
  `gpu_resident_mtp_device_home`). The draft head's K/V rows ride every move beside the trunk's (`rdec_cache_rows`): an
  opening of `n` tokens goes down with the head's rows under `n` that the region holds - every row but the position's own,
  which the round's seam re-warms - and stays on the card alone where the region holds fewer (`rdec_pool_head_rows`); an opening that comes up counts
  the region's head rows to `n - 1` (`gpu_device_kv_import_`). A head nothing speculates on (`get_mtp_spec` off) rides
  no move: its rows are never warmed, and the pool serves the plain scheduler as before. `DASLLAMA_DEVICE_POOL=off` keeps the card's claims and rows alone,
  `auto` the Metal home's pool where it fits (`ARCHITECTURE_GPU_METAL_KV_REGION.md#kv-prefix-copy`). `gpu_device_kv_pool_moves` counts the rows each direction moved and the wall it took, the upload cost's reading.

