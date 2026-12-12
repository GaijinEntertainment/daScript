options gen2
options persistent_heap
options _dasllama_internal = true   // bench_history_entries: the card read back

require dastest/testing_boost public
require user_state
require daslib/fio
require strings
require dasllama/dasllama_bench   // BenchRow
require ../../modules/dasLLAMA/performance/bench_cards.das   // bench_history_entries

// Where the server and the CLI keep what they write: the config lookup's three places and their
// order, the save path, the config write into a directory that does not exist yet, and the logs
// directory of a standalone exe against a run from the source tree. Model-free.

def private scratch(t : T?; what : string) : string {
    var terr = ""
    let tmp = temp_directory(terr)
    let dir = path_join(empty(tmp) ? "." : tmp, "dasllama_user_state_{what}_{ref_time_ticks()}")
    t |> success(mkdir_rec(dir), "scratch {dir}")
    return dir
}

[test(description = "the config is found in the working directory, then the home, then beside the program, and none is an empty path")]
def test_config_lookup(t : T?) {
    t |> run("the working directory, then the home, then beside the program; none is empty") @(t : T?) {
        let root = scratch(t, "lookup")
        let cwd = path_join(root, "cwd")
        let home = path_join(root, "home")
        let program = path_join(root, "program")
        mkdir_rec(cwd)
        mkdir_rec(home)
        mkdir_rec(program)
        let prior = getcwd()
        t |> success(chdir(cwd), "into the working directory")
        t |> equal(discover_config(program, home), "", "no config anywhere")
        fwrite(path_join(program, "dasllama-server.toml"), "")
        t |> equal(discover_config(program, home), path_join(program, "dasllama-server.toml"), "beside the program")
        fwrite(path_join(home, "dasllama-server.toml"), "")
        t |> equal(discover_config(program, home), path_join(home, "dasllama-server.toml"), "the home outranks beside the program")
        fwrite(path_join(cwd, "dasllama-server.toml"), "")
        t |> equal(discover_config(program, home), "dasllama-server.toml", "the working directory outranks both")
        t |> success(chdir(prior), "back")
        rmdir_rec(root)
    }
}

[test(description = "the save path is in the home and a write creates the missing directories")]
def test_config_save(t : T?) {
    t |> run("the save path is in the home; a write makes the missing directories") @(t : T?) {
        t |> equal(config_save_path("H/.dasllama"), path_join("H/.dasllama", "dasllama-server.toml"))
        let root = scratch(t, "save")
        let path = path_join(root, "not/yet/there/dasllama-server.toml")
        t |> success(write_config(path, "model = \"m.gguf\"\n"), "written")
        t |> equal(fread(path), "model = \"m.gguf\"\n")
        rmdir_rec(root)
    }
}

[test(description = "a standalone exe logs in the home and a run from the source tree logs in the das root")]
def test_logs_dir(t : T?) {
    t |> run("a standalone exe logs in the home, a run from the source tree in the das root") @(t : T?) {
        t |> equal(logs_dir(true, "H/.dasllama"), path_join("H/.dasllama", "logs"))
        t |> equal(logs_dir(false, "H/.dasllama"), path_join(get_das_root(), "logs"))
    }
}

[test(description = "a /bench run's card holds one das run under the tool `server_bench` - the backend, the tune tier as its flavor with any fallback count dropped, the lanes and a test a row - and no card is written where the history folder is empty")]
def test_keep_bench_card(t : T?) {
    t |> run("one das run a card, the tune tier its flavor; no folder, no card") @(t : T?) {
        var rows <- [BenchRow(test = "pp512", mean = 1200.5lf, sd = 3.0lf), BenchRow(test = "tg128", mean = 40.0lf, sd = 0.5lf)]
        let cmd = "dasllama-server /bench, in process: kv f16, jit, tune untuned (3 of 40 on fallback)"
        t |> equal(keep_bench_card("", "m/q.gguf", "cpu", "tuned", cmd, 16, rows), "", "no history folder, no card and no line")
        let root = scratch(t, "cards")
        let line = keep_bench_card(root, "m/q.gguf", "gpu:resident", "untuned (3 of 40 on fallback)", cmd, 16, rows)
        t |> success(find(line, "card: ") == 0 && find(line, "-server_bench-q.card.json") > 0, "the line names the card: {line}")
        var entries <- bench_history_entries(root)
        t |> equal(length(entries), 1, "one run in the history")
        if (length(entries) == 1) {
            t |> equal(entries[0].tool, "server_bench")
            t |> equal(entries[0].gguf, "q.gguf")
            t |> equal(entries[0].run.engine, "das")
            t |> equal(entries[0].run.backend, "gpu:resident")
            t |> equal(entries[0].run.flavor, "untuned", "the tier alone: the fallback count stays in the command")
            t |> equal(entries[0].run.cmd, cmd)
            t |> equal(entries[0].run.threads, 16)
            t |> equal(entries[0].run.tests?["pp512"]?.tok_s ?? 0.0lf, 1200.5lf)
            t |> equal(entries[0].run.tests?["tg128"]?.stddev ?? 0.0lf, 0.5lf)
        }
        let tuned = keep_bench_card(root, "m/r.gguf", "cpu", "tuned", cmd, 16, rows)
        t |> success(find(tuned, "-server_bench-r.card.json") > 0, "a second model's card: {tuned}")
        var both <- bench_history_entries(root)
        var flavors <- [for (entry in both); entry.gguf == "r.gguf" ? entry.run.flavor : ""]
        t |> success(find_index(flavors, "tuned") >= 0, "a tier with no count is the flavor whole")
        delete flavors
        delete both
        delete entries
        delete rows
        rmdir_rec(root)
    }
}
