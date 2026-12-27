options gen2

module _bench_fixture public

//! What the model bench's cells share: the config they run under, the runner's flags for the fake server as a child, a run's folder.

require dastest/testing_boost public
require daslib/fio
require daslib/command_line
require strings
require daslib/strings_boost
require ../_model_bench.das
require ../model_bench_run.das
require ../../../modules/dasLLAMA/tests/_daslang_argv.das

//! a config the driver and runner cells run under: three lengths, widths of one and two, a wide pass of two and four, replies
//! of three tokens (the fake's reply), an entry `stub` with one arm `x`
let BENCH_TEST_CONFIG = ("\{\"defaults\":\{\"lengths\":[0,400,800],\"widths\":[1,2],\"wide_widths\":[2,4],\"width_lengths\":[0,400],\"reply_tokens\":3,\"arm_reply_tokens\":3," +
    "\"reps\":1,\"cell_seconds\":120,\"cliff_share\":0.6,\"stall_times\":10,\"unfair_times\":2,\"arms\":[\"off\",\"x\"],\"server\":\{\"ctx\":4096,\"streams\":2}," +
    "\"wide_server\":\{\"ctx\":2048,\"streams\":4}},\"arm_flags\":\{\"x\":\{\"das\":[\"--arm-mark\"],\"llama\":[\"--spec\",\"\{drafter\}\"]}},\"models\":\{\"stub\":\{\"drafter\":\"d.gguf\"}}}")

//! `BENCH_TEST_CONFIG`, its reply `reply` tokens, written under the test's temp folder; its path
def bench_test_config(t : T?; name : string; reply : int = 3) : string {
    let path = path_join(test_temp_dir(), "{name}_{ref_time_ticks()}.json")
    let text = replace(BENCH_TEST_CONFIG, "\"reply_tokens\":3,\"arm_reply_tokens\"", "\"reply_tokens\":{reply},\"arm_reply_tokens\"")
    t |> success(fwrite(path, text), "the config is written at {path}")
    return path
}

//! the row names of `res`, sorted
def row_names(res : RunOut) : array<string> {
    var names <- [for (name in keys(res.tests)); name]
    sort(names)
    return <- names
}

let RUNNER_TEST_PORT = 18171   //! the port the runner's child servers take in these cells; 18097-18160 belong to the server suites

//! the runner's flags for the fake as its server: the stub entry under `dir`, `more` after the fake's own arguments
def runner_args(dir, config : string; more : array<string>) : RunnerArgs {
    var args <- RunnerArgs(models_dir = dir, out_dir = dir, history_dir = dir, config = config, quick = true, boot_seconds = 120,
        port = RUNNER_TEST_PORT, server_engine = "fake")
    args.model <- ["stub"]
    let fake = path_join(get_das_root(), "modules/dasLLAMA/tests/_fake_chat_root.das")
    args.server_arg <- daslang_argv(get_das_exe(), [fake, "-dasroot", get_das_root(), "--", "--word-ms", "20",
        "--port", "\{port\}", "--name", "\{gguf\}"])
    args.server_arg |> push_from(more)
    return <- args
}

//! a folder of its own for a runner test, the stub model's and its drafter's files in it
def runner_test_dir(name : string) : string {
    let dir = path_join(test_temp_dir(), "{name}_{ref_time_ticks()}")
    mkdir_rec(dir)
    fwrite(path_join(dir, "stub.gguf"), "x")
    fwrite(path_join(dir, "d.gguf"), "x")
    return dir
}

def runner_test_done(dir, config_path : string) {
    remove(config_path)
    var err = ""
    rmdir_rec(dir, err)
}

//! the lines of `page` that open a row named `name`, joined; "" where it has none
def row_lines_of(page, name : string) : string {
    var lines <- split(page, "\n")
    var hits <- [for (l in lines); l; where starts_with(l, "| {name} ")]
    let text = join(hits, "\n")
    delete lines
    delete hits
    return text
}
