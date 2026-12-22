options gen2

require dastest/review_gate

// The mechanical half of modules/dasLLAMA_LLM/REVIEW.md (contract: REVIEW_COMMON.md at the repo
// root). Run from the repo root: bin/daslang modules/dasLLAMA_LLM/REVIEW.das - exit 0 clean,
// 1 with findings.

[export]
def main : int {
    gate_reset()
    gate_descriptor_census("modules/dasLLAMA_LLM/.das_module", ["modules/dasLLAMA_LLM/dasllama_llm"])
    return gate_verdict("dasLLAMA_LLM")
}
