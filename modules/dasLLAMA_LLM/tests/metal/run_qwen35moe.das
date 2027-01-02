options gen2

require ../_batch.das

// The tests for a change to the Metal driver of Qwen3.5 with routed experts. From the root of the tree:
//   bin/daslang modules/dasLLAMA_LLM/tests/metal/run_qwen35moe.das

[export]
def main : int =>
    run_batch("Qwen3.5 with routed experts on Metal", ["metal/test_qwen35moe_metal.das", "test_qwen35_file.das"], [metal_races = true])
