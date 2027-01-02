# dasLLAMA_LLM Architecture

The language models `utils/dasllama-server` serves, each a family folder behind one interface. `modules/dasLLAMA` is the
platform under them: kernels, tokenizers, prompt text, file and image formats, cache parts, media encoders. A family calls
the platform; the platform requires no family. A model no family here serves yet runs on the engine of `modules/dasLLAMA`,
whose `dasllama/dasllama_llm_adapter.das` makes it one more `LlmModel`. The interface, the scheduler and the memory plan
below know no family; they stand beside the families, not in the platform, while that engine is there.

- **`dasllama_llm/dasllama_llm.das`** - the interface: what the scheduler and the server ask of a served model. No
  session, config or weight crosses it. A stream belongs to the model from an ok `begin` to its `end`.
- **`dasllama_llm/dasllama_scheduler.das`** - continuous batching over an `LlmModel`, on one synchronous thread, with no HTTP.
- **`dasllama_llm/dasllama_mem_plan.das`** - context length, streams, checkpoints and extra cache against the memory there is:
  a whole plan or a refusal, from numbers alone. It allocates nothing and knows no device.
- **`dasllama_llm/dasllama_slots.das`** - which stream sits in which slot, the tokens of the rows a finished one left there,
  what a prompt starts from, which checkpoint makes room, and what a stream's next token is drawn from: its best logit, its
  largest or every one; and how many tokens the next round drafts, by how often drafts stood of late. It touches no row: a
  driver asks it and does the copies itself. A prompt that goes on with a slot's own conversation keeps the slot; one that only
  shares its opening gets a copy.
- **`dasllama_llm/dasllama_extra_cache.das`** - the conversations that lost their slot, under the slot book: rows set aside at
  load in pages of 256, places for states, shared first pages, what goes when room is short. A slot is copied there when
  another prompt takes it, not before, and a prompt starts from it only where it has more rows than any slot. Tokens and counts
  alone; a driver lays it out as one more slot, of the cache's own length. What a block drafter keeps of a conversation is
  saved beside each of its states there.
- **`dasllama_llm/dasllama_context_file.das`** - a finished conversation in a file: what the slot book knows of it, then the
  driver's own bytes, a block drafter's ring among them. The file names the weights, the home, the cache's format and the
  drafter it was made beside, and is refused by a server that differs in any of them before a slot is touched. Qwen3.5 does this on every GPU
  home; on the CPU it answers that it keeps no context file, as Llama does.
- **`llama/llama_file.das`** - a Llama file mapped and read: shape, weight planes, rope factors, words. No device. The mapping,
  the tensor checks and the image a family is served from are the platform's: `dasllama_weight_file`,
  `dasllama_metal_memory`, `dasllama_metal_weight_image`, `dasllama_cuda_weight_image`,
  `dasllama_vulkan_weight_image`, `dasllama_cpu_weight_image`, each told of planes and never of a layer or a stream.
- **`llama/llama_metal.das`** - Llama on Metal: weights read where they are mapped, one K and V buffer for every stream,
  prefill windows over several streams, one batched decode step of up to thirty-two of them. A step whose tokens the GPU finds
  by itself - the best one, or the host's own draw from the largest logits - is sent before the one ahead of it is waited for.
  A prompt starts from any row of the slot that shares the longest opening with it.
- **`qwen35/qwen35_file.das`** - a Qwen3.5 file mapped and read; which layers are deltanets, and a deltanet's decay and write
  gates as one plane of 64 rows, the least the kernels multiply. No device. A drafting head, in the file or in one of its
  own, is read for a driver that asks for it. The file is a GGUF or a checkpoint's safetensors folder, whose tensors go by
  the names a GGUF has them by; the two gates lie apart there, and the bake joins them. A folder is served from its image
  alone: in NVFP4 or MLX's formats where the home has kernels for them, and what it has in floats or FP8 as Q8_0. A file with
  routed experts is read here too, for the drivers named `qwen35moe`: all else in it is as in a dense one.
- **`qwen35/qwen35_metal.das`** - Qwen3.5 on Metal, driven as Llama is. A slot is its K and V planes, two states and its
  checkpoints: a step reads one state and writes the other, so a step sent ahead and dropped leaves the state it started from.
  A state stands after one row alone, so a prompt starts from a slot's last row or a checkpoint, never between them. A window
  leaves up to four of a stream's checkpoints on its way: a deltanet scans up to each, and from there on.
  Up to four streams that decode take rounds together where there is a drafting head: the head drafts up to three tokens or
  as many as the settings say, each off the one before it, and one pass of the model scores every stream's. The streams share
  that pass's eight rows, or sixteen where a block drafter drafts for three or four of them. A round drafts on
  for a stream as long as its last draft stands at least one time in seven, by how often they stood of late. A draft is one of
  the 98,304 lowest token ids: reading the whole output table for each costs more than the rare tokens past them bring. A
  draft stands where
  the stream's own draw from the row ahead of it is that token, so the reply is the one it gives with no drafts. What the
  deltanets read in a round waits on a tape, and the rows that were kept are folded into the state ahead of the next pass.
  A pass over more than four streams, thirty-two at the most, is a plain step, where a round gives less; it keeps the head's
  own rows current for the streams that are left.
  A GPU with no matrix unit is served too, by other kernels for the same passes. Where a round's rows cost those kernels
  nearly a step each, only a stream that decodes alone has drafts, three at most, unless the settings say how many.
- **`qwen35/qwen35_dflash.das`** - a block drafter's file (DFlash2) mapped and read, what of it this family does not run, and
  which of a stream's rows its window still holds. No device.
- **`qwen35/qwen35_dflash_metal.das`** - the block drafter on Metal. Where a file of one is named it drafts a round in place of
  the head: seven tokens in one pass, off the rows some of the model's layers left behind. A slot keeps the drafter's keys and
  values of its last 2048 rows in a ring at its end. The pass that writes them is sent behind the one that made the rows, and
  nothing waits for it. Of a prompt only the rows its end still reaches are kept. The extra cache keeps
  the ring too. The drafter's weights are an image of
  their own beside its file. Of several streams the blocks go through its layers together, as many as its weights' kernels
  multiply at once.
- **`qwen35/qwen35_dflash_vulkan.das`** - the block drafter on Vulkan, which drafts and keeps its rings as on Metal. All streams'
  rings of keys lie in one buffer and those of values in another, beside the model's own rows, and of several streams the
  blocks go through one after another. A round waits for the drafter's word on how sure it is of each draft, and scores the
  first and those behind it while the odds that all so far stand are 0.15 or more.
- **`qwen35/qwen35_dflash_cuda.das`** - the block drafter on CUDA: rings, wait and cut as on Vulkan, with all streams' rings in
  one buffer. The copies of the rows it reads are part of the model's captured graphs, where there is one; its own launches
  are not, as where they read and write moves with every round.
  Where a round may have thirty-two rows, the blocks of several streams go through its layers together, up to sixty-four rows
  a pass; else they go one after another.
- **`qwen35/qwen35_tower.das`** - a picture tower's file (qwen3vl_merger) mapped and read, what of it this family does not run,
  the rows a picture of a size takes, and where they stand in the trunk's rope: a picture's rows turn by its place, by how far
  down and by how far across, and the text behind goes on from its longer side. No device.
- **`qwen35/qwen35_tower_metal.das`** - the tower on Metal: a picture's patches through its layers, each over all, and every
  four of them into one row of the trunk's. The settings name its file, and its weights are an image of half floats beside it.
  A picture is encoded in the pass that first reads a row of it and never again while its rows stand in a slot or the extra
  cache. Its work goes where a prompt's window has its own, room the largest picture may make wider; the last picture's rows
  have a place of their own. The other streams wait for it.
- **`qwen35/qwen35_tower_vulkan.das`** - the tower on a Vulkan card, off an image of Q8_0 weights beside its file. The host cuts
  a picture into its patches and lays them in the order of the tower's rows, so a layer takes them in slices no longer than a
  prompt's window, each slice over the whole picture. A picture is several commands, each short enough for the watchdog of a
  card that shares the host's memory. When a picture is encoded, and where its work and its rows lie, is as on Metal.
- **`qwen35/qwen35_tower_cuda.das`** - the tower on an NVIDIA card, off an image of Q8_0 weights beside its file. The host cuts
  and orders the patches as for a Vulkan card. The slices are twice a prompt's window, since a short last slice leaves the
  card's cores idle, so the tower has multiply tables of its own. When a picture is encoded, and where its work and its rows
  lie, is as on Metal.
- **`qwen35/qwen35_tower_cpu.das`** - the tower on the CPU, off an image beside its file: Q8_0 weights, but for the two planes
  that take the pixels in, whose accuracy 8 bits would cost, and which stay floats. A layer's attention is one fork of the job
  threads over the whole picture, and the rest of the layer goes in slices. When a picture is encoded is as on Metal; the room
  for the largest one is set aside at the load, beside a prompt's window.
- **`qwen35/qwen35_cuda.das`** - Qwen3.5 on an NVIDIA card. Every weight is on the card, landed from the image; a file is not
  served without one. A slot has one state, stepped where it lies, and two images of the rows its convolutions reach back to.
  A decode step is one captured graph, waited for before the next is sent; one stream's step over many keys walks them with the
  prompt's attention kernel. A window leaves up to four of a stream's checkpoints on its way: a deltanet scans up to each,
  and its state is copied before it goes on. The last layer of a window runs on the rows that end a prompt alone, or on all
  of them where the drafting head or the block drafter reads it.
  A decode step takes up to sixteen streams, or thirty-two where the model serves more than sixteen, and a window ends as
  many prompts as a step has rows: its last layer runs on those rows as a step does.
  Up to sixteen rows that a call feeds, of all its streams together, go as the rows of one decode step: a window of so few
  takes as long as one of thirty-two. They are scanned as a round's are, and like a round's those of one stream read its keys
  once between them where the keys are many. Where tokens are drafted, over a picture's rows and around a checkpoint inside
  them, they stay a window's.
  Up to eight streams that decode take rounds together, eight rows for each and thirty-two a pass at the most, their drafts
  shared out as on Vulkan. Where a format has no kernel for so many rows at once, a pass has eight in all and up to four
  streams share them, or two behind a block drafter; more take plain steps.
  A round over a cache of halves reads each stream's many keys once for all of its rows, with the prompt's attention kernel;
  over one of blocks each row walks them.
  A round leaves the streams' states as they were: a deltanet scans each stream's rows together, as it does a prompt's, and
  they wait in the window's scratch until the ones kept are scanned into the state. The round of a stream alone is one
  captured graph, which reads a copy of its state, since a graph's addresses stand; the launches of several streams' go out
  one by one, each off its own stream's state. The kernels of a one-row step, of one of several rows and of a round each
  round otherwise, so a reply with drafts can part from the one without where two tokens all but tie.
  Off Windows the deltanets of a round's streams are sent on a queue for each stream, so the card scans them side by side.
  The extra cache is one block that no kernel reads, on the card or in main memory, a state there with all that goes with it.
- **`qwen35/qwen35_card.das`** - what the drivers for a card with memory of its own hold alike: the sizes of a pass, what a
  stream keeps and where a deltanet's numbers lie, the plan, which of a prompt's rows a block drafter keeps, how many of its
  drafts a round scores, and what a file must be. No device and no launch.
- **`qwen35/qwen35_vulkan.das`** - Qwen3.5 on a Vulkan card, laid out as on CUDA, and a window leaves checkpoints as
  there. It is recorded as it comes and sent in a few commands, so the card starts on the first layers while the host records
  the rest; on a card that shares the host's memory a full window's command is one layer, short enough for its watchdog. A
  decode step is recorded once for each shape of step and sent again. A layer's keys, and its values, are a buffer of
  their own, so a buffer the card's kernels cannot reach whole refuses the plan.
  Up to four streams that decode take rounds together, as on Metal, eight rows a pass, or sixteen where a block drafter drafts
  for three or four of them: their drafts are shared out one at a time until the pass is full. The head's drafts are one
  command; the pass that scores every stream's, with the head's own rows for them behind it, is the next; a block drafter's
  drafts are a command ahead of both. A deltanet scans each stream's rows from the state that stands and leaves it as it was,
  and the rows that were kept are scanned into it once the picks are read. The head drafts on while its last draft stands at
  least one time in four.
  A window of few rows multiplies as a decode step does, which takes longer with each row where a window hardly does. Where
  the two cross moves with the model, its formats and the card, so a model's first load on a card races whole windows of up
  to thirty-two rows both ways, and the box's file keeps up to how many go as a step's.
  A window starts by clearing the value rows just past each prompt's end. The KHR attention loads them with the last ones and
  weighs them at nothing, but the matrix cores round a row by the one beside it: a reply would turn on what the slot held.
  The extra cache lies in buffers of its own, which no kernel reads: on the card, or in main memory where the settings say
  so. A state there is one piece with what goes with it, the drafter's ring among it.
- **`qwen35/qwen35_cpu.das`** - Qwen3.5 on the CPU, all of it in host memory. A prompt's window, of several streams side by
  side, and a decode step are one pass: some rows through every layer. A slot has one state, stepped where it lies, and a
  window leaves up to four of a stream's checkpoints on its way. A last layer that is an attention stores every row's K and
  V, and goes on with only the rows whose logits are wanted. The plan may use three quarters of the memory that is free at
  the load.
- **`qwen35/qwen35moe_cpu.das`** - Qwen3.5 with routed experts on the CPU, driven as the dense model is there. A row's
  feed-forward is its experts, which the platform picks and multiplies, and one that all rows share. That one takes three rounds of
  the job threads even in one stream's step: of its 512 values a superblock format has two blocks to quantize, too few for the one
  round the dense model's takes; in Q8_0 the two ways take the same time.
- **`qwen35/qwen35moe_metal.das`** - Qwen3.5 with routed experts on Metal, driven as the dense model is there, by the same head or
  block drafter. The platform takes the rows through the experts (`dasllama_metal_routed`): a window's in expert order, by tiles,
  and the few of a step or a round as they lie, by kernels that look up each row's experts. Of a stream that a block drafter
  drafts for alone, the drafts it is not sure of go through no experts where a kernel can leave them out. A router is kept as
  half floats, so every file of this model is served from an image. A last bit that rounds the other way can have a row go through another
  expert, so a reply can part where two tokens all but tie, from the one with other windows as from the one with no drafts.
  Kernels that take a row's norm, its multiply and the sum behind it in one launch wait less and compute more, and which of
  the two weighs more goes by the GPU and by the model: on an M5 Max they win for Qwen3.5-0.8B in MLX's 4 bits and lose for it in
  Q4_K_M, and on an M1 Max they lose for a step of one row, and with experts for one of two rows too. So at a model's first load on
  a box both Metal drivers time their own step both ways, at one row and, where the format has such kernels, at two (`settle_fused`).
- **`qwen35/qwen35.das`** - the family the server finds by name, or by the file where a start names none and serves that model alone:
  an automatic plan takes the memory there is, so a second model finds none. Each call goes to the driver of the home the settings name.
- **`tests/<home>/`** - what one home's driver is tested for without a trained model, a file for each family: `cpu`, `cuda`,
  `vulkan` or `metal`. Its refusals and its image are tested on files made up for the test, its tower on a made one against the
  same math in plain floats, and what it decides from numbers as a function of those numbers. A file requires no other home's
  driver, and `run_<family>.das` beside it is the batch: that file, the family's tests of its files, the dense model's of its
  tower, and on the CPU the family's own test, which compiles the CPU's drivers:
  `bin/daslang modules/dasLLAMA_LLM/tests/<home>/run_<family>.das`. Each file has a process
  of its own, without the device modules it has no use for. One that passed and has not changed is not run again; `--rerun` runs it.
  A batch has 120 s for all its files, their compile too, and is red past them. A Metal batch first runs the program of the
  platform's suite that races what the box's tune file lacks: those seconds are said and are none of the 120.
  Metal's batch of Qwen3.5 runs its driver's file twice: as the GPU is, and as one whose races and probes all went against the
  matrix unit (`DASLLAMA_METAL_TENSOR=0`, `DASLLAMA_METAL_ROWS_MT=0`, `DASLLAMA_METAL_ATTN_ALL=0`).
- **A trained model has no test here.** The kernels a driver calls have their own tests in `modules/dasLLAMA/tests`, on made-up
  data; that a model loads, answers, and answers the same alone, among other chats and with drafts is read off its card on the
  server bench (`utils/serverbench`), which a change to a driver ends with.
- **`tests/test_qwen35_family.das`** - what the family says over its homes: the one test that compiles every driver.
- **`tests/_fake_llm.das`** - an `LlmModel` whose every token hashes all the tokens its stream was fed, so a lost, repeated or
  crossed token changes the reply. The scheduler's tests and the server's `test_fake_server.das` run on it.
- **`tests/_made_dflash.das`** - writes a block drafter's file for a model of any size: one that drafts the token the last rows
  call for most, or one of hashed weights. The drafters there are fit the 27B alone.
- **`tests/_made_llama.das`**, **`_made_qwen35.das`** - write a small model's file of zero weights, and what can be wrong with one, a
  thing at a time.
- **`tests/_made_folder.das`** - writes a small model's safetensors folder in halves, in NVFP4 with FP8 beside it or in MLX's 4 bits,
  those two with routed experts too, and a block drafter's, each weight a value its test can name.
- **`tests/_made_tower.das`** - writes a picture tower's file of any size from hashed weights, and has the rows the same math in
  plain floats makes of a picture.

## Prefill ahead of decode {#prefill-first}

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
another stream's window. At 1 a decode tick and a prefill call alternate. A picture's rows are read in calls of the same
length where the model says it can stop inside one (`LlmInfo.cuts_media`), so decode ticks come between them too; for any
other model the whole picture is one call.

## The reasoning budget {#think-budget}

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

## Speculative rounds inside a tool call only {#mtp-calls-only}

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
row for the draft head, so a call's first round starts warm. The head's own K/V rows for the plain
stretch are written by the `qwen35` family; the engine of `modules/dasLLAMA` leaves them unwritten, and
its round reads them as they stand.
