# serverbench

The benches that read a chat server through its ports, on a client's clock. Each is a client of
ANY OpenAI-compatible server. The three benches load no engine module. The runner,
`model_bench_run.das`, alone starts and stops servers, and it loads the engine's bench rig for
the card it writes.

| File | What it does |
|---|---|
| `model_bench_rows.das` | The model bench's rows, flags and run file as a module: `model_bench.das` and `dasllama-cli server-bench` (`../dasllama-server/cli.das`) are the two programs that run it. |
| `model_bench.das` | The model bench (`ARCHITECTURE.md#model-bench`): a model's own prefill and decode rates through a chat server (`--url`) - the length ladder, the streams at once, the speculative arms, the rows behind a long context, a question about a picture - with every cache kept out of the clock. |
| `model_bench_run.das` | The model bench's runner (`ARCHITECTURE.md#model-bench-runner`): for each model of `model_bench.json` it starts a server, runs `model_bench.das` against it, stops it, and writes the model's card, run file and page. `--full-card` is a model's whole card in one run: its family, every arm, the wide pass and the load pass. `--load` adds the load bench's totals, and `--family-check` runs a model on the shared engine and on its family's own code and fails on a row that got slower (`ARCHITECTURE_PASSES.md`). |
| `served_bench.das` | The served-turn instrument: one client clock around streamed chat turns of ANY OpenAI-compatible server (`--url`, `--sizes 3000,9000`, `--reply`, `--reps`) - per prompt size the cold TTFT and the prefill rate it implies, the warm TTFT under the same system prompt, and the decode rate, each over all reps with its cv, a row past 3% printed VOID and a row with a failed turn refused; beside a dasllama-server row, the server's own clock for the same turns. With `--follow-up`, one more row: a short request, then the same request with one word changed, and the prompt tokens the server reused for it. With `--short`, two rows a short user message size: a fresh conversation a rep, and one kept conversation continued a message a rep, the requests back to back. With `--asr-url` and `--clip`, one row a clip for a whole transcription request, and under `--under-load` a second one timed while a chat turn decodes at `--url`. With `--image`, one row an image: the first token of a question about it, and of a second question asked again. With `--tts-url`, one row a `--tts-model` for a whole speech request beside its real-time factor. With `--scene`, a chat turn, every `--scene-asr` model and the first `--tts-model` at once, each lane's median alone beside its median in the scene. Loads no engine module. Its rows are ledger figures, never records (`ARCHITECTURE.md#served-turn-instrument`). |
| `load_bench.das` | The load bench (`ARCHITECTURE.md#load-bench`): a standing load of coding agents on ANY OpenAI-compatible chat server (`--url`, `--minutes 3`, `--agents 8`, `--context 32768`, `--system 4096`, the step ranges and shares, `--picture-agents 2`, `--seed`) - each agent a conversation of tool steps the bench answers itself, every request greedy; the run's `pp-total`, `tg-total` and counted turns, and with `--out` / `--raw` the run file and every turn. Exit 1 when a turn failed or none was counted. |

`model_bench.json` is the runner's config: a model's lengths, widths, arms and server plan.
`modules/dasLLAMA/benchmarks/data/python_context.txt` (repo root) is the frozen corpus the model
bench and the load bench cut their prompts from.
