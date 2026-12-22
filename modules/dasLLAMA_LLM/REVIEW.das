options gen2

require dastest/review_gate
require daslib/fio
require strings
require daslib/strings_boost

// The mechanical half of modules/dasLLAMA_LLM/REVIEW.md (contract: REVIEW_COMMON.md at the repo
// root). Run from the repo root: bin/daslang modules/dasLLAMA_LLM/REVIEW.das - exit 0 clean,
// 1 with findings.

//! what every family and the server take their sizes from: a 32-bit field here narrows all of them
let WIDE_FILES = ["dasllama_llm.das", "dasllama_mem_plan.das"]
//! declarations that hold no size, count or position
let NARROW_ALLOWED = ["seed : int = 0"]

def private check_wide(path : string) {
    let text = fread(path)
    if (empty(text)) {
        gate_finding(path, "is empty or gone: the 64-bit check read nothing")
        return
    }
    for (line, n in split(strip_line_comments(text), "\n"), count(1)) {
        if ((contains_word(line, "int") || contains_word(line, "uint")) && !(NARROW_ALLOWED |> has_value(strip(line)))) {
            gate_finding(path, n, "`{strip(line)}` holds a 32-bit integer - sizes, counts, positions and times are int64 or uint64 here (REVIEW.md)")
        }
    }
}

[export]
def main : int {
    gate_reset()
    gate_descriptor_census("modules/dasLLAMA_LLM/.das_module", ["modules/dasLLAMA_LLM/dasllama_llm"])
    for (f in WIDE_FILES) {
        check_wide("modules/dasLLAMA_LLM/dasllama_llm/{f}")
    }
    return gate_verdict("dasLLAMA_LLM")
}
