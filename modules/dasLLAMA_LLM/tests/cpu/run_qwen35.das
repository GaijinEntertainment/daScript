options gen2

require ../_batch.das

// The tests for a change to Qwen3.5's driver on the CPU. From the root of the tree:
//   bin/daslang modules/dasLLAMA_LLM/tests/cpu/run_qwen35.das

[export]
def main : int {
    return run_batch("Qwen3.5 on the CPU", ["cpu/test_qwen35_cpu.das", "test_qwen35_file.das", "test_qwen35_tower.das"],
        ["Qwen3.5-0.8B-Q8_0.gguf", "Qwen3.5-0.8B-Q4_K_M.gguf", "mmproj-Qwen3.5-0.8B-F16.gguf"])
}
