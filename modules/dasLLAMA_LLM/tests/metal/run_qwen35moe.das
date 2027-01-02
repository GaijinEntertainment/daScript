options gen2

require ../_batch.das

// The tests for a change to the Metal driver of Qwen3.5 with routed experts. From the root of the tree:
//   bin/daslang modules/dasLLAMA_LLM/tests/metal/run_qwen35moe.das

[export]
def main : int {
    // the driver twice: with the GPU's matrix unit, where it has one, and as a Mac without one runs it
    return run_batch("Qwen3.5 with routed experts on Metal", ["metal/test_qwen35moe_metal.das", "DASLLAMA_METAL_TENSOR=0 DASLLAMA_METAL_ROWS_MT=0 DASLLAMA_METAL_ATTN_ALL=0 metal/test_qwen35moe_metal.das", "test_qwen35_file.das"],
        ["Qwen3.6-35B-A3B-UD-IQ2_XXS.gguf", "Qwen3.6-35B-A3B-MTP-IQ4_XS-pure.gguf", "Qwen3.6-35B-A3B-4L-MLX-4bit-local", "Qwen3.6-35B-A3B-4L-MTP-MLX-4bit-local", "mmproj-Qwen3.6-35B-A3B-F16.gguf"])
}
