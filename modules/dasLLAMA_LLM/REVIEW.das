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
//! the one test that compiles every home's driver
let EVERY_HOME = "modules/dasLLAMA_LLM/tests/test_qwen35_family.das"
//! how a test finds the folder models stand in
let MODEL_FOLDER = ["models_dir_resolved", "models_dir", "DASLLAMA_MODELS_DIR"]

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

//! every line of code of the `.das` files of `dir`, its comments left out
def private each_line(dir : string; blk : block<(path : string; n : int; line : string) : void>) {
    dir(dir) $(f) {
        return if (!(f |> ends_with(".das")))
        let path = "{dir}/{f}"
        for (line, n in split(strip_line_comments(fread(path)), "\n"), count(1)) {
            invoke(blk, path, n, line)
        }
    }
}

//! a family asks the platform's tables about its file's formats: a name here is a case the next format will not have
def private check_names_no_format(dir : string) {
    each_line(dir) $(path, n, line) {
        if (line |> find("KqFmt.") >= 0) {
            gate_finding(path, n, "`{strip(line)}` names a weight format - a family asks the format tables of modules/dasLLAMA (REVIEW.md)")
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
        if (WHOLE_ENGINE |> has_value(name)) {
            gate_finding(path, n, "requires `{name}`, the engine of modules/dasLLAMA whole - require the modules it uses (REVIEW.md)")
        }
    }
}

//! a home's tests compile no other home's driver, and what the homes share compiles none: a change to one home's runs that home's alone
def private check_drivers(dir, own : string) {
    each_require(dir) $(path, n, name) {
        return if (path == EVERY_HOME)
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

//! a test here opens no model: what a model says is on its card, and a test that loads one is paid for at every change
def private check_opens_no_model(dir : string) {
    each_line(dir) $(path, n, line) {
        for (word in MODEL_FOLDER) {
            if (contains_word(line, word)) {
                gate_finding(path, n, "`{strip(line)}` finds the folder of the models, and no test of dasLLAMA_LLM opens a model - a kernel is tested without one in modules/dasLLAMA/tests, a model by its card on the server bench (REVIEW.md)")
            }
        }
    }
}

//! a Metal batch races the box's kernels ahead of its files, out of the time its tests have
def private check_metal_batches_race(dir : string) {
    dir(dir) $(f) {
        return if (!(f |> starts_with("run_") && f |> ends_with(".das")))
        if (find(strip_line_comments(fread("{dir}/{f}")), "metal_races = true") < 0) {
            gate_finding("{dir}/{f}", "a batch of tests/metal passes `metal_races = true` to `run_batch`: its tests wait for no race (REVIEW.md)")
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
        check_opens_no_model("modules/dasLLAMA_LLM/tests/{home}")
    }
    check_drivers("modules/dasLLAMA_LLM/tests", "")
    check_opens_no_model("modules/dasLLAMA_LLM/tests")
    check_metal_batches_race("modules/dasLLAMA_LLM/tests/metal")
    return gate_verdict("dasLLAMA_LLM")
}
