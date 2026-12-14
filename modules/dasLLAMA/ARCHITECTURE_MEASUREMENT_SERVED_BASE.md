# dasLLAMA Architecture - streams on one shared base

Companion to `ARCHITECTURE_MEASUREMENT_SERVED.md`; a section is cited by its anchor. This document
carries the model bench's shared-base pass (`#shared-base-pass`), the runner's card pass that starts
a server for each of its cells (`#card-pass`), and the load bench's long system prompt
(`#load-bench-base`). The bench's other rows, its runner and the load bench's totals stay in
`ARCHITECTURE_MEASUREMENT_SERVED.md`.

### The shared-base pass {#shared-base-pass}

The pass reads a server at many streams deep in a long context without paying the context's prefill
a stream (`model_bench.das --shared-base <tokens>`). Every stream opens on one base, sent as the
system message, so a server's prefix cache holds it once and every stream reads it from there: a
recurrent model's prefill leaves a checkpoint where the system opening ends
(`ARCHITECTURE_ENGINE_SERVING.md#prefix-recurrent-checkpoints`), and a base sent in a user message
has no such stop.

One turn alone prefills the base before any wave goes (`shared_base_prime`): a server admits the
streams of a wave together, so a wave sent first prefills the base once a stream. That turn is the
cold row (`cold<base>@<streams>`); it records no row where the server already held the base. Then a
wave a rep sends every stream the base, 4096 more tokens under its own id and its own task
(`based_message`): `pp4096+<base>@<streams>` is the streams' tokens past the cache over the time to
the wave's last first text - a stream's attach of the cached base is inside that time - and
`tg<reply>+4096+<base>@<streams>` is their decode rates summed, with the wave's end beside it. A row
carries the prompt tokens a stream read off the cache. A stream whose base did not come off the
cache refuses the cell (`refusal_of`), so a row never times a server that prefilled the base again.
The name carries the streams even at one: the base is the server's, and a one-stream cell is a
server start of its own.

The base is the `--base-corpus` files read whole and cut into numbered sections of about 4096
characters (`harness/_shared_base.das`), each under a head line that names it and each starting on
a whole line (`section_at`): a model asked to quote a section that opens mid-word writes the word
whole, and the quote then reads wrong. The pass repeats no text - files
shorter than the base refuse it - because an indexer layer picks a row's key blocks by score, and
copies of one text score alike. A stream's task opens on a quote of one section's first lines, and
the streams' sections spread over the base's depth (`quoted_section`), so each stream reads keys from
its own part of the context; the task then asks for a long module of the stream's own
(`wave_module`), because a model ends a quote where it likes and a reply that stops short of its
length refuses the cell. The system text opens on one line that calls the files the user's own
reference material and asks for word-for-word quotes (`BASE_LEAD`): a model asked to quote its
system text may answer that it cannot. A reply the model still ended by itself steps with the wave's rows
until it ends, so it counts at its own rate (`wave_short`), one such reply in sixteen at the most; the decode row carries
the flag `short` and its line the count. A wave past that share, or with a reply too short to have a rate, runs again
under new ids, three times at the most (`WAVE_RETAKES`), since it steps fewer rows than its cell names; the line says
how many ran again. A reply that opens on its section's text, white space apart, is
counted right (`quotes_section`); the decode row carries the count beside the replies asked
(`quotes_right`, `quotes`). A wrong quote refuses nothing: the reference's count on the same prompts
says whether the model or the server misread the base.

The base's length is the server's own count. A source file's comments and its code do not make one
token density, so samples along the base, an untimed turn each, give the characters a token
(`base_ruler`, `base_cut`): a short base is read whole, a sample a tile, a long one a quarter
sampled, and no two samples overlap - an overlap counts the text's densest part twice. The ruler
takes two rounds, the second over the span the first gave, because the first spans a guess the
task corpus's density makes. The turn that prefills the base reports its tokens, and a turn of the same question over the lead
alone reports the turn's own - its template, the lead, the question; a base whose tokens, the
turn's own taken off, sit past three hundredths
off the count its rows are named by is refused. An added text is sized by turns of its own ahead of the base's
(`sized_adds`), the first over the texts' whole stride and each next over the cut the one before gave, a turn the server
refuses halving the cut: cut by the base's characters a token, a text over a table of bytes runs to four times its 4096
tokens and takes a stream past its context - as is one that leaves the timed turn no room under
`--ctx`. Under `--arm` the pass records the decode row alone, in the arm's long reply, and
`--arm off` the plain row it is read against.

### The card pass {#card-pass}

A card is a profile of the config (`harness/model_bench.json`, `cards`): the cells one card holds, in
explicit numbers - the streams, the context a stream and the base's tokens. The runner's `--card
<name>` starts a server a cell (`run_card`) and runs the shared-base pass against it; `--only card`
runs that pass alone. The numbers are explicit so a row keeps its name from run to run: a cell that
does not fit its card fails at the server's start and is never shortened. A cell that asks for the
arms (`arms`) gets one more start an arm and the plain long-reply rows beside them. The pass is off
unless a run names a card, so a standard run on a small box never opens a context of that size.

The base's text is two source files under the models directory (`CARD_CORPUS`), each a test fixture
pinned at a commit with its size and hash (`performance/model_specs.das`), so every box cuts the
same base from the same bytes and no run repeats a file to reach a million tokens. A plain card
start runs with speculation off (`--mtp=false`), as the behind pass does. An entry's `file` names
its model under the models directory where it is not `<entry>.gguf` - a file in a folder, or a
checkpoint's folder (`model_path`).

### The load bench's long system prompt {#load-bench-base}

The load bench reaches a long context the same way. A conversation grows about a step's tokens a
turn, so a run of minutes never climbs to a context of a million tokens from a short opening;
`--system` sets the opening every conversation shares, and near the target every conversation runs
its turns behind that base and opens again on it when it reaches `--context`. One turn alone
prefills the opening before the window starts (`prime_system`), outside every total, so the agents'
first turns read it off the cache and do not prefill it once an agent. A conversation whose first
turn reads under half the primed opening's tokens off the cache, at a server that reports its cached
tokens, refuses the run (`unshared_openings`) - its own first message is its own prefill: its totals would count the opening's prefill as the agents' work. `--corpus` takes the files the opening and
the chunks are cut from, and a system prompt longer than their text refuses the run.
