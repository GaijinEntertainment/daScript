options gen2

require dastest/review_gate
require daslib/fio
require strings
require daslib/strings_boost

// The mechanical half of modules/dasLLAMA_LLM/REVIEW.md (contract: REVIEW_COMMON.md at the repo
// root). Run from the repo root: bin/daslang modules/dasLLAMA_LLM/REVIEW.das - exit 0 clean,
// 1 with findings.

let FAMILIES = ["llama", "qwen35"]
//! what every family and the server take their sizes from: a 32-bit field here narrows all of them
let WIDE_FILES = ["dasllama_context_file.das", "dasllama_extra_cache.das", "dasllama_llm.das", "dasllama_mem_plan.das", "dasllama_slots.das"]
//! declarations that hold no size, count or position
let NARROW_ALLOWED = ["seed : int = 0"]

let HOMES = ["cpu", "cuda", "vulkan", "metal"]
//! what loads the engine of modules/dasLLAMA whole, every home's drivers with it
let WHOLE_ENGINE = ["dasllama/dasllama", "dasllama/dasllama_core", "dasllama/dasllama_transformer"]
//! the one test that runs a family beside the shared engine
let WHOLE_ENGINE_ALLOWED = "modules/dasLLAMA_LLM/tests/test_qwen35_family.das"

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

//! a family asks the platform's tables about its file's formats: a name here is a case the next format will not have
def private check_names_no_format(dir : string) {
    dir(dir) $(f) {
        return if (!(f |> ends_with(".das")))
        let path = "{dir}/{f}"
        for (line, n in split(strip_line_comments(fread(path)), "\n"), count(1)) {
            if (line |> find("KqFmt.") >= 0) {
                gate_finding(path, n, "`{strip(line)}` names a weight format - a family asks the format tables of modules/dasLLAMA (REVIEW.md)")
            }
        }
    }
}

def private each_require(dir : string; blk : block<(path : string; n : int; name : string) : void>) {
    dir(dir) $(f) {
        return if (!(f |> ends_with(".das")))
        let path = "{dir}/{f}"
        let text = fread(path)
        for (name in das_requires(path)) {
            invoke(blk, path, find_line(text, name), name)
        }
    }
}

//! requiring the whole engine costs half a minute of compiling, and hides which of its modules a family uses
def private check_no_whole_engine(dir : string) {
    each_require(dir) $(path, n, name) {
        if (WHOLE_ENGINE |> has_value(name) && path != WHOLE_ENGINE_ALLOWED) {
            gate_finding(path, n, "requires `{name}`, the engine of modules/dasLLAMA whole - require the modules it uses (REVIEW.md)")
        }
    }
}

//! a home's tests compile no other home's driver, and what the homes share compiles none: a change to one home's runs that home's alone
def private check_drivers(dir, own : string) {
    each_require(dir) $(path, n, name) {
        return if (path == WHOLE_ENGINE_ALLOWED)
        for (home in HOMES) {
            if (home != own && name |> ends_with("_{home}")) {
                gate_finding(path, n, "requires `{name}`: only a test in tests/{home} requires a driver of the {home} home (REVIEW.md)")
            }
        }
        for (family in FAMILIES) {
            if (name == "{family}/{family}") {
                gate_finding(path, n, "requires `{name}`, every home's driver: a test in tests/<home> requires `{family}/{family}_<home>` (REVIEW.md)")
            }
        }
    }
}

[export]
def main : int {
    gate_reset()
    gate_descriptor_census("modules/dasLLAMA_LLM/.das_module", ["modules/dasLLAMA_LLM/dasllama_llm", "modules/dasLLAMA_LLM/llama", "modules/dasLLAMA_LLM/qwen35"],
        { "llama", "qwen35" })
    for (f in WIDE_FILES) {
        check_wide("modules/dasLLAMA_LLM/dasllama_llm/{f}")
    }
    for (d in FAMILIES) {
        check_names_no_format("modules/dasLLAMA_LLM/{d}")
    }
    for (d in ["dasllama_llm", "llama", "qwen35", "tests"]) {
        check_no_whole_engine("modules/dasLLAMA_LLM/{d}")
    }
    for (home in HOMES) {
        check_no_whole_engine("modules/dasLLAMA_LLM/tests/{home}")
        check_drivers("modules/dasLLAMA_LLM/tests/{home}", home)
    }
    check_drivers("modules/dasLLAMA_LLM/tests", "")
    return gate_verdict("dasLLAMA_LLM")
}
