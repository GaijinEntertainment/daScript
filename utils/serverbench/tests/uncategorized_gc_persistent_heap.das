options gen2
options persistent_heap
options gc

require dastest/testing_boost public
require daslib/fio
require strings
require daslib/json_boost
require ../model_bench_rows.das
require ../_model_bench.das   // the run file and what is read off it
require ../../../tests/dasHV/_dashv_test_common.das   // with_test_server
require ../../../modules/dasLLAMA/tests/_fake_chat_server.das

//! the arguments of an eyeball run against `url`, the run file at `out`: the shipped config and corpus, no timed cell
def private eyeball_args(url, out : string) : array<string> =>
    <- ["--url", url, "--model-id", "fakesized", "--only", "eyeball", "--out", out]

[test(description = "A model bench run off an argument list, as dasllama-cli server-bench starts it, runs on the shipped config and corpus and writes its run file, and refuses a flag glued to its value, a value that does not parse and a missing --url; its help is under the name it is asked by")]
def test_bench_main(t : T?) {
    with_test_server(type<FakeChatServer>) $(base_url) {
        let out = path_join(test_temp_dir(), "bench_main_{ref_time_ticks()}.json")
        t |> equal(bench_main(eyeball_args(base_url, out), "bench"), 0, "a run off its arguments")
        var res : RunOut
        t |> success(sscan_json(fread(out), res) && !empty(res.eyeball), "its run file carries the replies")
        delete res
        remove(out)
        var glued <- eyeball_args(base_url, out)
        glued |> push("--reps 3")
        t |> equal(bench_main(glued, "bench"), 1, "the same run with a flag glued to its value is refused")
        var unparsed <- eyeball_args(base_url, out)
        unparsed |> push_from(["--reps", "x"])
        t |> equal(bench_main(unparsed, "bench"), 1, "... and so is a value that does not parse")
        t |> success(!stat(out).is_valid, "neither refused run wrote a file")
    }
    t |> equal(bench_main(["--only", "eyeball"], "bench"), 1, "no --url: the help, and a failed run")
    t |> equal(bench_main(["--show-help"], "bench"), 0, "the help alone exits clean")
    let help = bench_help("dasllama-cli server-bench")
    t |> success(find(help, "dasllama-cli server-bench") >= 0 && find(help, "--url") >= 0 && find(help, "--only") >= 0, "the help is under the name it is asked by and lists the bench's flags")
}
