# serverbench Architecture - pictures, the standing load, one engine against another

Companion to `ARCHITECTURE.md`; a section is cited by its anchor. This document carries the model bench's picture rows
(`#picture-rows`), the check behind the ladder's and the waves' rows (`#row-check`), the runner's load pass (`#load-pass`) and its check of a
model family's own code against the shared engine (`#family-check`).

### The picture rows {#picture-rows}

A model whose config entry names a `projector` gets one row a size of the entry's `pictures` (`image640x480`). Each timed turn
is one user message, a picture and a question about it, and the picture is drawn for that turn alone (`bench_picture`): a large
square of one of four colors, its small marks placed by a number no two turns share, so no server holds its rows from an earlier
turn. The question asks for the color, and a reply that does not name it refuses the cell: a server that feeds the model wrong
rows answers as fast as one that feeds it right ones. A refused size ends the rows, since the next one is larger.

The row's rate is the prompt's tokens over the time to the first text on the client's clock, so the picture's decode, its encode
and its prefill are all in it. `encode_ms` beside it is the server's own time for the encode (`timings.encode_ms`), where it
reports one. The two are read together: a slow row with a fast encode is a slow prefill.

The projector goes to the starts that send pictures, the plain one and the load pass; the other starts keep its memory for the
context. Our server gets one under `--family` alone: the shared engine refuses a projector beside some models on some cards, so a
default run of ours has no picture row.

### The load pass {#load-pass}

`--load` starts the entry's `load_server` and runs `load_bench.das` against it with the entry's `load`: its agents, its minutes and
how many of the agents send pictures. The load bench writes its two rates as rows of a run file, `load-pp@<agents>` and
`load-tg@<agents>`, so the pass is a file, a card row and a page section as any other, and two servers' totals stand side by side.

An agent that sends pictures opens every conversation on one of its own and sends it again with every later turn, as a chat client
does. The server's cache is what keeps the later turns cheap: a turn that encodes its picture again shows in the count of encoded
turns the run prints.

### The family check {#family-check}

A model family runs on its own code where our server is started with `--family`. A server started without it may pick a family by
the file, so the runner then gives ours `--family none`, and the shared engine serves the same file; a `--server-tree` whose
server picks none, and does not know the word, is given nothing.
`--family` gives our server the entry's `family`, and the card's engine is then `das <family>`, apart from the shared engine's `das`.
`--as-reference` writes any run's files in the reference's place (`.ref`), so the page reads two of our own runs, or a third server
of `--server-arg` and ours, as it reads ours and llama-server's.

`--family-check` is the two together: the shared engine's run as the reference, the family's run beside it, each with the load
pass, then a line a row whose rate is under nine tenths of the shared engine's (`slower_rows`, by the rate the page shows). The
shared engine gets no projector, so neither side's load pass sends pictures: the two totals are of one load. Both sides' files go
to `family_check/` under the run's folder, emptied of the entry's earlier run files first, so a reference another server left or a
pass this check does not run is not compared. A run fails on a slower row, on a side that failed, and where the two sides share no
row, since a check that compared nothing has passed nothing.

### The row check {#row-check}

A rate says nothing of a prompt that was not read, of a stream that got another stream's reply, or of a reply that came apart.
So behind the timed turns of a length, a width and a drafter the bench sends one more turn a stream at the same three, untimed.
Each stream's prompt states a two-word phrase of its own a tenth of the way in, and asks for a count from 1 to 20 and then the
phrase. A row whose replies are not all right carries the flag `broken`, and the run refuses it by name and ends in exit 1. The
prompt is a fresh one, so the check of a long row costs one more reading of it. An entry whose model is too small to find a
phrase in a text (`count_alone`) is asked for the count alone. The wide pass's one-stream cells are the base of its waves and no
rows, so they ask nothing; nor do the rows of the picture, behind, shared-base and load passes.
