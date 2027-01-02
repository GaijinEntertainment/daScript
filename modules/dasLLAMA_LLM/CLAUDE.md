# dasLLAMA_LLM module instructions

The LLM families of dasLLAMA, one folder each, over the interface and the scheduler in `dasllama_llm/`. `ARCHITECTURE.md` says how
it is built and which file owns what; `REVIEW.md` binds a diff. Kernels, tokenizers and file formats are `modules/dasLLAMA`'s.

## Which tests a change runs

A home is `cpu`, `cuda`, `vulkan` or `metal`. **A file whose name ends in a home reaches that home alone: run that home's batch and no
other's.** From the root of the tree, on a box with the hardware and the models in `DASLLAMA_MODELS_DIR`:

| The change is in | Run |
|---|---|
| `qwen35/qwen35_<home>.das`, `qwen35_tower_<home>.das`, `qwen35_dflash_<home>.das` | `bin/daslang modules/dasLLAMA_LLM/tests/<home>/run_qwen35.das` |
| `qwen35/qwen35moe_<home>.das` | `bin/daslang modules/dasLLAMA_LLM/tests/<home>/run_qwen35moe.das`: the whole 35B, in the smallest format it is published in, and on Metal one with a drafting head too |
| `qwen35/qwen35_card.das`, `qwen35_file.das`, `qwen35_tower.das`, `qwen35_dflash.das` | `run_qwen35.das` on all four homes; for `qwen35_file.das` and the tower `run_qwen35moe.das` too, where a home has one |
| `qwen35/qwen35.das`, or what the engine of `modules/dasLLAMA` drops between two models | `modules/dasLLAMA_LLM/tests/test_qwen35_family.das` |
| `llama/` | `bin/daslang modules/dasLLAMA_LLM/tests/metal/run_llama.das` |
| `dasllama_llm/dasllama_scheduler.das` | `modules/dasLLAMA_LLM/tests/test_scheduler.das`, `utils/dasllama-server/test_fake_server.das` |
| the rest of `dasllama_llm/` | its own test in `modules/dasLLAMA_LLM/tests/`, then one home's batch of each family |
| a kernel or a helper in `modules/dasLLAMA` | its own test there, then the batches of the homes whose drivers call it |

One test file: `bin/daslang -jit dastest/dastest.das -- --test <file>`.

A batch runs each file in a process that leaves out the device modules the file has no use for, and skips a file that passed and has not
changed since. A model file that is not there makes it red, and so does a card, unless the file is on record as passed. It does not see a
new GPU driver, another card or none: `--rerun` after such a change.
