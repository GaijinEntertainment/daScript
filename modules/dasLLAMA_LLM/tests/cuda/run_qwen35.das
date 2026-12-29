options gen2

require ../_batch.das

// The tests for a change to Qwen3.5's driver on CUDA. From the root of the tree:
//   bin/daslang modules/dasLLAMA_LLM/tests/cuda/run_qwen35.das

[export]
def main : int {
    return run_batch("Qwen3.5 on an NVIDIA card", ["cuda/test_qwen35_cuda.das", "test_qwen35_file.das", "test_qwen35_tower.das"],
        ["Qwen3.5-0.8B-Q8_0.gguf", "Qwen3.5-0.8B-Q4_K_M.gguf", "Qwen3.5-0.8B-MTP-Q8_0.gguf", "mmproj-Qwen3.5-0.8B-F16.gguf"])
}
