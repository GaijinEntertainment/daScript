options gen2

require ../_batch.das

// The tests for a change to the CPU driver of Qwen3.5 with routed experts. From the root of the tree:
//   bin/daslang modules/dasLLAMA_LLM/tests/cpu/run_qwen35moe.das

[export]
def main : int =>
    run_batch("Qwen3.5 with routed experts on the CPU", ["cpu/test_qwen35moe_cpu.das", "test_qwen35_file.das"],
        ["Qwen3.6-35B-A3B-UD-IQ2_XXS.gguf", "mmproj-Qwen3.6-35B-A3B-F16.gguf"])
