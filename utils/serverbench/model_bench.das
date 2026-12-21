options gen2
options indenting = 4

// model_bench - the model bench as a script; its rows, flags and exit codes are `model_bench_rows.das`'s.
//
//   bin/daslang utils/serverbench/model_bench.das -- --url http://127.0.0.1:8080 [flags]

require daslib/clargs   // get_user_args
require model_bench_rows

[export]
def main : int => bench_main(get_user_args(), "model_bench")
