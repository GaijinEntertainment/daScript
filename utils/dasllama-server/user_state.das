options gen2
options indenting = 4
options _dasllama_internal = true   // dasllama_home_dir rides the env rail, as model_catalog's models dir does

module user_state shared public

require dasllama/dasllama_env   // dasllama_home_dir, bench_history_root
require dasllama/dasllama_bench   // BenchRow
require ../../modules/dasLLAMA/performance/bench_cards.das   // write_bench_card, the record's structs
require ../../modules/dasLLAMA/performance/box_ident.das   // box_name
require dashv/dashv_boost       // hv_set_log_file
require daslib/logger
require daslib/fio
require strings

//! Where the server and the CLI keep what they write, so an install directory can stay read-only:
//! everything under the per-user `~/.dasllama` (`dasllama_home_dir`).

let CONFIG_NAME = "dasllama-server.toml"

//! The config a program reads with no `--config`: in the working directory, else in `home`
//! (`~/.dasllama`), else beside the program (`program_dir`); "" when none exists.
def discover_config(program_dir, home : string) : string =>
    dasllama_find_config(CONFIG_NAME, home, program_dir)

def discover_config(program_dir : string) : string =>
    discover_config(program_dir, dasllama_home_dir())

//! A finished /bench run's card under `root` - one das run, `rows` its tests, its flavor the tier
//! `tune` opens with - and the line that says where it is; "" where `root` is empty.
def keep_bench_card(root, gguf, backend, tune, cmd : string; threads : int; rows : array<BenchRow>) : string {
    let box = box_name()
    let tier_end = find(tune, " ")
    let flavor = tier_end < 0 ? tune : slice(tune, 0, tier_end)
    var run = BenchRun(engine = "das", backend = backend, flavor = flavor, box = box, threads = threads,
        date = format_time(get_clock(), "%Y-%m-%d"), cmd = cmd)
    for (row in rows) {
        run.tests |> insert(row.test, BenchTest(tok_s = row.mean, stddev = row.sd))
    }
    var models : array<BenchModel>
    var model = BenchModel(gguf = base_name(gguf))
    model.runs |> emplace(run)
    models |> emplace(model)
    let card = write_bench_card(root, box, "server_bench", gguf, "", sprint_json(models, true))
    delete models
    return empty(card) ? "" : bench_card_line(card)
}

def keep_bench_card(gguf, backend, tune, cmd : string; threads : int; rows : array<BenchRow>) : string =>
    keep_bench_card(bench_history_root(), gguf, backend, tune, cmd, threads, rows)

//! The config the control page saves when no `--config` named one, under `home`.
def config_save_path(home : string) : string => path_join(home, CONFIG_NAME)

def config_save_path() : string => config_save_path(dasllama_home_dir())

//! Write a config's text to `path`, making its directory first; false when it could not.
def write_config(path, text : string) : bool {
    mkdir_rec(dir_name(path))
    return fwrite(path, text)
}

//! Where a program's logs go: a standalone exe logs under `<dasllama home>/logs`, a JIT run from
//! the SDK under the das root's `logs/`, as every daslang tool does.
def logs_dir(standalone : bool; dasllama_home : string) : string =>
    standalone ? path_join(dasllama_home, "logs") : path_join(get_das_root(), "logs")

//! Open `tool`'s log (teed to the console when `tee`) in `logs_dir`, created when missing; a
//! standalone exe also moves libhv's daily log there from the working directory. Returns the
//! log's path.
def open_logs(tool : string; tee : bool) : string {
    let standalone = is_standalone_exe()
    let dir = logs_dir(standalone, dasllama_home_dir())
    mkdir_rec(dir)
    if (tee) {
        logger_init_tee(tool)
    } else {
        logger_init(tool)
    }
    if (standalone) {
        logger_set_path(path_join(dir, "{tool}.log"))
        hv_set_log_file(path_join(dir, "libhv"))
    }
    return logger_get_path()
}
