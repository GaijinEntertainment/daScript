options gen2

require ../_batch.das

// The tests for a change to Qwen3.5's driver on Metal. From the root of the tree:
//   bin/daslang modules/dasLLAMA_LLM/tests/metal/run_qwen35.das

[export]
def main : int {
    // the driver twice: with the GPU's matrix unit, where it has one, and as a Mac without one runs it
    return run_batch("Qwen3.5 on Metal", ["metal/test_qwen35_metal.das", "DASLLAMA_METAL_TENSOR=0 DASLLAMA_METAL_ROWS_MT=0 DASLLAMA_METAL_ATTN_ALL=0 metal/test_qwen35_metal.das", "test_qwen35_file.das", "test_qwen35_tower.das"],
        ["Qwen3.5-0.8B-Q8_0.gguf", "Qwen3.5-0.8B-Q4_K_M.gguf", "Qwen3.5-0.8B-MTP-Q8_0.gguf", "Qwen3.5-0.8B-4bit", "mmproj-Qwen3.5-0.8B-F16.gguf"])
}
