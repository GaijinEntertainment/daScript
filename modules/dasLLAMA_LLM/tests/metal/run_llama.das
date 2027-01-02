options gen2

require ../_batch.das

// The tests for a change to Llama's driver on Metal. From the root of the tree:
//   bin/daslang modules/dasLLAMA_LLM/tests/metal/run_llama.das

[export]
def main : int =>
    run_batch("Llama on Metal", ["metal/test_llama_metal.das", "test_llama_file.das"], [metal_races = true])
