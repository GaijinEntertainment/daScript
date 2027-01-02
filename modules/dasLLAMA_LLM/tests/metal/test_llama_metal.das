options gen2
options stack = 1048576
options persistent_heap   // what one test maps goes before the next maps its own
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_common   // pin_metal_tensor_crowns
require dasllama/dasllama_chat_template   // ModelText, encode_, decode_
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_mul   // step_tile_crown
require dasllama/dasllama_metal_prefill   // AttnSplitBackEnd, attn_flash_crown
require llama/llama_metal
require daslib/fio
require daslib/jobque_boost
require ../_made_llama.das

// Llama's driver on Metal, with no model: what it refuses.

[test(description = "a file whose heads are of a size the kernels do not have is refused, with the sizes they have")]
def test_made_file_refused(t : T?) {
    let made = path_join(test_temp_dir(), "made_heads.gguf")
    var inscope tensors <- made_tensors()
    tensors |> pop()
    write_file(t, made, tensors, MadeKeys())
    var inscope f <- open_llama(made, false)
    t |> equal(refuse_llama_metal(f), "a head of 16 values: 64 and 128 are served")
    unmap(f.weights)
}
