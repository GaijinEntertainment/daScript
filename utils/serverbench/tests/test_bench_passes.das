options gen2
options persistent_heap
options gc

require dastest/testing_boost public
require daslib/fio
require strings
require daslib/strings_boost
require daslib/json_boost
require ../model_bench_rows.das
require ../model_bench_run.das
require ../model_bench_compare.das
require ../load_bench.das
require ../served_bench.das
require ../_served_turn.das
require ../_model_bench.das
require ../_model_bench_report.das
require ../_model_bench_files.das
require ../_pictures.das
require _bench_fixture
require ../../../tests/dasHV/_dashv_test_common.das   // with_test_server
require ../../../modules/dasLLAMA/tests/_fake_chat_server.das

// The passes past the model bench's text rows: a question about a picture, a standing load, a family against the shared engine.

[test(description = "Against a fake chat server a load run whose first agent sends pictures has one in every turn of that agent's conversations and in none of the other's, reads the server's encode time off each, writes every turn's last words to the raw file and the run's two rates as rows; every conversation of an agent opens on a picture of its own; picture settings that cannot run are refused", timeout = 600)]
def test_load_bench_pictures(t : T?) {
    with_test_server(type<FakeChatServer>) $(url) {
        let raw = path_join(test_temp_dir(), "load_pictures_{ref_time_ticks()}.jsonl")
        let rows = path_join(test_temp_dir(), "load_pictures_{ref_time_ticks()}.json")
        t |> equal(run_load(LoadArgs(url = url, model_id = "fakesized", minutes = 0.03, agents = 2, picture_agents = 1, picture = "96x64", raw = raw, rows = rows)), 0)
        var firsts, seen, later, others = 0
        for (line in split(fread(raw), "\n")) {
            continue if (empty(line))
            var turn : LoadTurn
            t |> success(sscan_json(line, turn), "a raw line reads back")
            t |> equal(turn.ended_on, "one two three", "the reply's last words outlive the agent's thread")
            if (turn.agent == 0) {
                firsts += turn.step == 0 ? 1 : 0
                later += turn.step > 0 ? 1 : 0
                seen += turn.encode_ms > 0.0 ? 1 : 0
            } else {
                others += turn.encode_ms > 0.0 ? 1 : 0
            }
        }
        t |> success(firsts > 0 && later > 0, "the agent opened {firsts} conversation(s) and went on with {later} turn(s)")
        t |> equal(seen, firsts + later, "every turn of its conversations carried the picture")
        t |> equal(others, 0, "control: the other agent sent none")
        var res : RunOut
        t |> success(sscan_json(fread(rows), res), "the rows' file reads as the model bench's run file")
        t |> success((res.tests?["load-pp@2"]?.tok_s ?? 0.0lf) > 0.0lf && (res.tests?["load-tg@2"]?.tok_s ?? 0.0lf) > 0.0lf && length(res.tests) == 2, "both rates, under the agents' count")
        delete res
        remove(raw)
        remove(rows)
    }
    let one = conversation_picture(AgentJob(picture = int2(64, 48), seed = 1, agent = 1), 0)
    t |> equal(conversation_picture(AgentJob(picture = int2(64, 48), seed = 1, agent = 1), 0), one, "control: one conversation, one picture")
    t |> success(conversation_picture(AgentJob(picture = int2(64, 48), seed = 1, agent = 1), 4) != one, "a later conversation of the same color has another")
    t |> success(conversation_picture(AgentJob(picture = int2(64, 48), seed = 1, agent = 2), 0) != one, "... and so has another agent's")
    var args = LoadArgs(picture_agents = 9)
    t |> success(find(unfit_why(args), "--picture-agents") == 0, "more picture agents than agents: {unfit_why(args)}")
    args.picture_agents = 2
    t |> equal(unfit_why(args), "", "control: two of the eight")
    args.picture = "wide"
    t |> success(find(unfit_why(args), "--picture") == 0, "a picture of no size")
    args.picture = "8192x4096"
    t |> success(find(unfit_why(args), "past --context") > 0, "a picture whose tokens leave the conversation no room: {unfit_why(args)}")
}

//! `BENCH_TEST_CONFIG` with the entry's projector, picture sizes, family and a load pass of two agents, one sending pictures
let PICTURE_TEST_CONFIG = replace(replace(BENCH_TEST_CONFIG, "\"drafter\":\"d.gguf\"", "\"drafter\":\"d.gguf\",\"projector\":\"p.gguf\",\"family\":\"fam\""),
    "\"wide_server\":", "\"pictures\":[\"64x48\",\"128x96\"],\"load\":\{\"agents\":2,\"minutes\":0.03,\"picture_agents\":1},\"load_server\":\{\"ctx\":32768,\"streams\":2},\"wide_server\":")

[test(description = "Against a fake server that names the color in the middle of the picture it is sent, a model bench run times a row a picture size of an entry with a projector, each with its first text and the server's encode time, runs them alone under --only image, refuses the size where the server names another color and tries no larger one, and runs none for an entry with no projector or an arm", timeout = 600)]
def test_model_bench_pictures(t : T?) {
    let config = path_join(test_temp_dir(), "model_bench_pictures_{ref_time_ticks()}.json")
    fwrite(config, PICTURE_TEST_CONFIG)
    let plain_config = bench_test_config(t, "model_bench_no_projector")
    with_test_server(type<FakeChatServer>) $(base_url) {
        let raw = path_join(test_temp_dir(), "model_bench_pictures_{ref_time_ticks()}.jsonl")
        var alone, whole, blind, none, arm : RunOut
        t |> equal(run_bench(BenchArgs(url = base_url, model_id = "fakesized", config = config, entry = "stub", only = "image", reps = 5, raw = raw), alone), 0)
        var names <- row_names(alone)
        t |> equal(join(names, " "), "image128x96 image64x48", "--only image: a row a size, and no other")
        let row = alone.tests?["image64x48"] ?? TestRow()
        t |> success(row.tok_s > 0.0lf && row.ttft_ms > 0.0lf && row.prompt_tokens > 0l, "a rate, the time to the first text and the prompt's tokens")
        t |> equal(row.encode_ms, double(FAKE_ENCODE_MS), "the server's own time for the encode")
        t |> equal(count(fread(raw), "\"cell\":\"image64x48\""), 5, "a turn a rep, the untimed one apart; five in a row walk through every color")
        t |> equal(run_bench(BenchArgs(url = base_url, model_id = "fakesized", config = config, entry = "stub"), whole), 0)
        t |> success(key_exists(whole.tests, "image64x48") && key_exists(whole.tests, "pp400"), "a whole run holds them beside the text rows")
        t |> equal(run_bench(BenchArgs(url = base_url, model_id = "fakesized-fakeblind", config = config, entry = "stub", only = "image"), blind), 1, "a server that names another color")
        t |> success(empty(blind.tests) && length(blind.refused) == 1 && blind.refused[0].cell == "image64x48" && find(blind.refused[0].why, "holds none of") >= 0, "... is refused at the smallest size, and sent no larger one")
        run_bench(BenchArgs(url = base_url, model_id = "fakesized", config = config, entry = "stub", only = "image", no_pictures = true), none)
        t |> success(empty(none.tests) && empty(none.refused), "--no-pictures: none either")
        run_bench(BenchArgs(url = base_url, model_id = "fakesized", config = plain_config, entry = "stub", only = "image"), none)
        t |> success(empty(none.tests) && empty(none.refused), "an entry with no projector: no picture row, nothing refused")
        run_bench(BenchArgs(url = base_url, model_id = "fakesized", config = config, entry = "stub", arm = "x"), arm)
        var arm_names <- row_names(arm)
        t |> equal(join(arm_names, " "), "tg3+400:x tg3+400@2:x tg3:x tg3@2:x", "an arm's run holds none")
        delete names
        delete arm_names
        delete alone
        delete whole
        delete blind
        delete none
        delete arm
        remove(raw)
    }
    remove(config)
    remove(plain_config)
}

[test(description = "A drawn picture is told by its number and its color, the next color a step on; a picture's size reads off its text; a picture row and a load row read back by name into sections of the page; `slower_rows` names the rows both sides hold whose rate, the one the page shows, is under nine tenths of the other's; and an entry's load plan lies over the defaults, -1 picture agents for none")]
def test_picture_and_load_rows(t : T?) {
    t |> run("a drawn picture") @(t : T?) {
        let one = bench_picture(64, 48, 1, 0)
        t |> equal(bench_picture(64, 48, 1, 0).url, one.url, "one number, one picture")
        t |> success(bench_picture(64, 48, 2, 0).url != one.url, "another number is another picture of the same color")
        t |> success(bench_picture(64, 48, 1, 1).color != one.color && bench_picture(64, 48, 1, 4).color == one.color, "four colors, one after another")
    }
    t |> run("a size") @(t : T?) {
        t |> equal(picture_size("640x480"), int2(640, 480))
        t |> equal(picture_size("8192x8192"), int2(8192, 8192), "the largest")
        for (text in ["", "640", "640x", "0x480", "640x-1", "axb", "1x2x3", "8193x8", "50000x50000"]) {
            t |> equal(picture_size(text), int2(0), "'{text}' is none")
        }
    }
    t |> run("the rows' names") @(t : T?) {
        let seen = row_key("image640x480")
        t |> success(seen.known && seen.pictured && seen.length == 640 * 480 && !seen.loaded, "a picture row by its pixels")
        let load = row_key("load-tg@8")
        t |> success(load.known && load.loaded && load.decode && load.width == 8 && !row_key("load-pp@8").decode, "a load row by its agents")
        t |> success(!row_key("image640").known && !row_key("load-xx@8").known && !row_key("load-pp@").known, "control: a name of another shape is not known")
    }
    t |> run("the page and the slower rows") @(t : T?) {
        var ours, theirs : ReportSide
        ours.run.tests <- { "image640x480" => TestRow(tok_s = 500.0lf, prompt_tokens = 330l, ttft_ms = 660.0lf, encode_ms = 104.0lf),
            "image1024x1024" => TestRow(tok_s = 450.0lf), "load-pp@8" => TestRow(tok_s = 90.0lf), "load-tg@8" => TestRow(tok_s = 50.0lf), "pp4096" => TestRow(tok_s = 100.0lf) }
        theirs.run.tests <- { "image640x480" => TestRow(tok_s = 250.0lf, prompt_tokens = 330l, ttft_ms = 1320.0lf), "load-pp@8" => TestRow(tok_s = 101.0lf),
            "load-tg@8" => TestRow(tok_s = 55.0lf), "pp4096" => TestRow(tok_s = 100.0lf) }
        let page = model_report("m", ours, theirs)
        let at = [find(page, "## Prefill"), find(page, "## A question about a picture"), find(page, "## A standing load of agents")]
        t |> success(at[0] >= 0 && at[0] < at[1] && at[1] < at[2], "the pictures and the load each have a section, past the text rows")
        t |> success(find(page, "| image640x480 ") < find(page, "| image1024x1024 "), "the pictures by size, not by spelling")
        let row = row_lines_of(page, "image640x480")
        t |> success(find(row, "| 0.66 / 1.32 ") >= 0 && find(row, "| 0.10 / - ") >= 0 && find(row, "| 2.00 ") >= 0, "a picture row's first text, encode and rate against the other side's: {row}")
        t |> success(find(row_lines_of(page, "load-tg@8"), "| 8 ") >= 0, "a load row names its agents")
        let found = slower_rows(ours.run, theirs.run)
        t |> equal(found.compared, 4, "the row one side lacks is compared with nothing")
        t |> success(length(found.slower) == 1 && find(found.slower[0], "load-pp@8: ") == 0 && find(found.slower[0], "0.89") >= 0, "under nine tenths is slower, 50 of 55 is not: {join(found.slower, "; ")}")
        delete ours
        delete theirs
    }
    t |> run("the rate a row is read by") @(t : T?) {
        var ours, theirs : RunOut
        ours.tests <- { "tg100@4" => TestRow(tok_s = 100.0lf, done_ms = 2000.0lf), "tg100@4+6000" => TestRow(tok_s = 100.0lf, done_ms = 2000.0lf) }
        theirs.tests <- { "tg100@4" => TestRow(tok_s = 100.0lf, done_ms = 1000.0lf), "tg100@4+6000" => TestRow(tok_s = 100.0lf, done_ms = 1000.0lf) }
        let found = slower_rows(ours, theirs)
        t |> success(found.compared == 2 && length(found.slower) == 1 && find(found.slower[0], "tg100@4: 200.0 against 400.0") == 0, "a wave by its end, a shared-base row by its own rate, as on the page: {join(found.slower, "; ")}")
        delete ours
        delete theirs
    }
    t |> run("an entry's load plan") @(t : T?) {
        var config : BenchConfig
        t |> success(sscan_json("\{\"defaults\":\{\"load\":\{\"agents\":8,\"minutes\":3,\"picture_agents\":2}},\"models\":\{\"as_is\":\{},\"four\":\{\"load\":\{\"agents\":4}},\"text\":\{\"load\":\{\"picture_agents\":-1}}}}", config), "the config parses")
        for (entry, agents, seeing in ["as_is", "four", "text"], [8, 4, 8], [2, 2, -1]) {
            var picked <- settings_of(config, entry)
            t |> success(picked.s.load.agents == agents && picked.s.load.picture_agents == seeing && picked.s.load.minutes == 3.0, "{entry}: {picked.s.load.agents} agents, {picked.s.load.picture_agents} with pictures")
            picked.s.projector = "p.gguf"
            var line <- load_argv(RunnerArgs(), "stem", 8911, picked.s, true)
            t |> equal(find(join(line, " "), "--picture-agents") >= 0, seeing > 0, "{entry}: the load bench's command line")
            delete line
            delete picked
        }
        delete config
    }
}

[test(description = "A family check runs the entry on the shared engine in the reference's place and on the family's own code, both in a folder of their own, with the load pass unless --only names what to run, and with no picture agents on either side")]
def test_family_check_sides(t : T?) {
    t |> equal(family_check_why(RunnerArgs(family_check = true)), "")
    t |> equal(family_check_why(RunnerArgs(llama_server = "l", as_reference = true)), "", "a run that is no check takes them")
    for (one in [RunnerArgs(family_check = true, server_arg <- ["s"]), RunnerArgs(family_check = true, llama_server = "l"), RunnerArgs(family_check = true, as_reference = true)]) {
        t |> success(find(family_check_why(one), "starts both sides itself") >= 0, "a flag that names a server or a side: both sides would be the one it names")
    }
    let entry = Settings(family = "fam", load = LoadPlan(agents = 8, picture_agents = 2))
    var check <- family_check_of(RunnerArgs(out_dir = "runs"), entry)
    t |> success(!check.shared_engine.family && check.shared_engine.as_reference, "the shared engine, in the reference's place")
    t |> success(check.family.family && !check.family.as_reference, "the family, in ours")
    t |> success(check.shared_engine.load && check.family.load, "both with the load pass")
    t |> success(check.entry.load.agents == 8 && check.entry.load.picture_agents == 0, "the entry's agents, none sending pictures")
    t |> success(check.family.out_dir == path_join("runs", "family_check") && check.shared_engine.out_dir == check.family.out_dir, "one folder for both, apart from the runs'")
    var some <- family_check_of(RunnerArgs(only = "pp"), entry)
    t |> success(!some.shared_engine.load && !some.family.load, "--only names what runs: no load pass past it")
    delete some
    delete check
}

[test(description = "The runner starts every server whose rows are plain with its drafting off, one argument, gives a drafter's start nothing, the behind pass its slot folder, and a reference server none of our flags")]
def test_plain_starts(t : T?) {
    let out = path_join(test_temp_dir(), "model_bench_pass_flags_{ref_time_ticks()}")
    var behind, ultra, off, theirs, armed, alone : array<string>
    pass_flags(RunnerArgs(), "x", out, armed, true)
    t |> equal(join(armed, " "), "--slot-save-path {path_join(out, "slots")}", "an arm's start of the behind pass: the slot folder, its draft head left on")
    delete armed
    pass_flags(RunnerArgs(), "behind", out, behind)
    pass_flags(RunnerArgs(), "ultralong", out, ultra)
    pass_flags(RunnerArgs(), "off", out, off)
    pass_flags(RunnerArgs(llama_server = "llama-server", slot_dir = "slots-here"), "behind", out, theirs)
    t |> equal(join(behind, " "), "--mtp=false --slot-save-path {path_join(out, "slots")}", "the behind pass on ours")
    t |> success(stat(path_join(out, "slots")).is_dir, "... its slot folder made")
    t |> equal(join(ultra, " "), "--mtp=false", "the ultralong pass on ours")
    t |> equal(join(off, " "), "--mtp=false", "the plain start: no drafter, whatever the file has")
    for (start in ["wide", "load"]) {
        var plain : array<string>
        pass_flags(RunnerArgs(), start, out, plain)
        t |> equal(join(plain, " "), "--mtp=false", "the {start} start's rows are plain ones too")
        delete plain
    }
    pass_flags(RunnerArgs(), "nextn", out, alone)
    t |> success(empty(alone), "control: an arm's start adds nothing")
    t |> equal(join(theirs, " "), "--slot-save-path slots-here", "the behind pass on the reference: the named slot folder alone")
    var err = ""
    rmdir_rec(out, err)
    delete behind
    delete ultra
    delete off
    delete alone
    delete theirs
}

[test(description = "The ultralong pass's lengths under a context, the deepest leaving a 64th of it and 512 tokens at least, the behind pass's bases, which leave a timed turn's room besides, and a corpus repeated to a prompt's length")]
def test_longest_prompts(t : T?) {
    var at_128k <- ultralong_lengths(131072)
    var at_256k <- ultralong_lengths(262144)
    var at_32k <- ultralong_lengths(32768)
    var at_none <- ultralong_lengths(400)
    t |> success(length(at_128k) == 2 && at_128k[0] == 65536 && at_128k[1] == 129024, "a context of 131072: 65536 and the context less a 64th")
    t |> success(length(at_256k) == 3 && at_256k[1] == 131072 && at_256k[2] == 258048, "a context of 262144 holds the 131072 row too, and its deepest has 4096 to miss by")
    t |> success(length(at_32k) == 1 && at_32k[0] == 32256, "a context under 65536: the context less 512, the least it leaves, alone")
    t |> success(empty(at_none), "a context under the tail holds no row")
    let twice = repeated_corpus("alpha", 9)
    t |> success(length(twice) >= 9 && starts_with(twice, "alpha") && find(twice, "copy 2") > 0 && find(twice, "copy 3") < 0, "the corpus, then one marked copy: {twice}")
    t |> equal(repeated_corpus("alpha", 3), "alpha", "a corpus long enough is itself")
    delete at_128k
    delete at_256k
    delete at_32k
    delete at_none
    var at_140k <- behind_lengths(140000)
    var at_70k <- behind_lengths(70737)
    var at_short <- behind_lengths(36000)
    t |> success(length(at_140k) == 4 && at_140k[0] == 32768 && at_140k[2] == 131072 && at_140k[3] == 133717, "a context of 140000 holds every base and the deepest that fits: {at_140k}")
    t |> success(length(at_70k) == 2 && at_70k[1] == 65536, "a base needs the timed turn's 4096 and the tail's 1105 after it: 70737 just holds 65536, once")
    t |> success(length(at_short) == 1 && at_short[0] == 31342, "a context of 36000 holds its deepest base alone: {at_short}")
    var no_base <- behind_lengths(4000)
    t |> success(empty(no_base), "a context under the timed turn holds no base")
    delete no_base
    delete at_140k
    delete at_70k
    delete at_short
}

[test(description = "Behind a row's timed turns each stream gives back the phrase of its own prompt and counts to twenty: the row carries the verdict and a reply; where a server loses the head of its prompts every row stands flagged and the run is refused; an entry asked for the count alone is not held to the phrase", timeout = 600)]
def test_row_checks(t : T?) {
    let config = bench_test_config(t, "model_bench_row_checks")
    with_test_server(type<FakeChatServer>) $(base_url) {
        var codes : table<string>
        for (i in range(64)) {
            codes |> insert(check_code(i))
        }
        t |> equal(length(codes), 64, "64 streams have 64 codes")
        let asked = check_prompt("0123456789abcdefghij", "n1", "ivory anchor", 20)
        t |> success(find(asked, "01\n\nThe secret phrase is: ivory anchor.\n\n23456789abcdefghij\n\nThe task: ") > 0, "the code stands a tenth into the context: {asked}")
        let count_on = "1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20"
        t |> equal(check_why("ivory anchor", BenchTurn(ttft_us = 1000l, answer = "{count_on}\nIvory anchor")), "", "the count and the code, in any case")
        t |> success(find(check_why("ivory anchor", BenchTurn(ttft_us = 1000l, answer = "{count_on}\nolive garden")), "holds none of: ivory anchor") >= 0, "another stream's code")
        t |> success(find(check_why("ivory anchor", BenchTurn(ttft_us = 1000l, answer = "1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, ivory anchor")), "do not run on") >= 0, "a count that breaks off")
        t |> success(text_end("abcdef", 3) == "def" && text_end("ab", 3) == "ab", "a reply's end")
        var res : RunOut
        t |> equal(run_bench(BenchArgs(url = base_url, model_id = "fakesized", config = config, entry = "stub"), res), 0, "every row's check reads right")
        for (name, row in keys(res.tests), values(res.tests)) {
            t |> success(row.check == "ok" && find(row.check_reply, "19, 20 ") >= 0 && find(row.flags, "broken") < 0, "{name} carries its check: {row.check}, {row.check_reply}, flags '{row.flags}'")
        }
        var lost : RunOut
        t |> equal(run_bench(BenchArgs(url = base_url, model_id = "fakesized-fakelost", config = config, entry = "stub"), lost), 1, "a server that loses the head of its prompts")
        t |> success(length(lost.tests) == length(res.tests) && length(lost.refused) == 5, "every row stands with its rate, a refusal a check: {length(lost.tests)} rows, {length(lost.refused)} refused")
        for (name, row in keys(lost.tests), values(lost.tests)) {
            t |> success(find(row.check, "holds none of") >= 0 && find(row.flags, "broken") >= 0 && row.tok_s > 0.0lf, "{name} is flagged: {row.check}, flags '{row.flags}'")
        }
        let counting = path_join(test_temp_dir(), "model_bench_counting_{ref_time_ticks()}.json")
        t |> success(fwrite(counting, fread(config) |> replace("\"stub\":\{", "\"stub\":\{\"count_alone\":true,")))
        var counted : RunOut
        t |> equal(run_bench(BenchArgs(url = base_url, model_id = "fakesized-fakelost", config = counting, entry = "stub"), counted), 0, "a model asked for the count alone is not held to the code")
        remove(counting)
        delete counted
        delete codes
        delete res
        delete lost
    }
    remove(config)
}

[test(description = "A check that asks for the count alone reads a reply with no phrase as right, and one whose count breaks, that never came or that never left its reasoning as wrong; an entry of the config asks for it by its own word")]
def test_count_alone(t : T?) {
    let count = "1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20"
    let turn = BenchTurn(ttft_us = 1000l, answer = count, completion_tokens = 60l)
    t |> equal(check_why("", turn), "", "the count alone is what a small model is asked for")
    t |> success(!empty(check_why("amber anchor", turn)), "control: a model asked for the phrase has to give it")
    t |> success(find(check_why("", BenchTurn(ttft_us = 1000l, answer = "1, 2, 3, 5, 5", completion_tokens = 9l)), "do not run on") >= 0, "a count that breaks is wrong")
    t |> equal(check_why("", BenchTurn(error = "http 500 down")), "http 500 down", "a reply that never came is told as that")
    t |> success(find(check_why("", BenchTurn(ttft_us = 1000l, completion_tokens = 128l)), "128 tokens were reasoning") >= 0, "and one that never left its reasoning")
    t |> success(find(check_prompt("some text of a file", "n", "", 19), "secret") < 0, "it is not asked for a phrase it was not given")
    var config : BenchConfig
    t |> success(sscan_json("\{\"defaults\":\{},\"models\":\{\"small\":\{\"count_alone\":true},\"big\":\{}}}", config))
    var small <- settings_of(config, "small")
    var big <- settings_of(config, "big")
    t |> success(small.s.count_alone && !big.s.count_alone, "an entry's own word")
    delete small
    delete big
    delete config
}

[test(description = "A drafter's wave on the page: its reply tokens over the wave's end, over the plain wave's of as many streams, and the drafts that stood")]
def test_drafter_wave_on_page(t : T?) {
    var ours, theirs : ReportSide
    ours.engine = "das"
    theirs.engine = "other"
    ours.run.tests |> insert("tg128@4", TestRow(tok_s = 80.0lf, done_ms = 7100.0lf))
    theirs.run.tests |> insert("tg128@4", TestRow(tok_s = 90.0lf, done_ms = 9000.0lf))
    ours.run.tests |> insert("tg128@4:x", TestRow(tok_s = 200.0lf, done_ms = 3550.0lf, draft_n = 200l, draft_n_accepted = 150l))
    theirs.run.tests |> insert("tg128@4:x", TestRow(tok_s = 95.0lf, done_ms = 6000.0lf, draft_n = 200l, draft_n_accepted = 80l, check = "stream 1: lost"))
    let row = row_lines_of(model_report("stub", ours, theirs), "tg128@4:x")
    t |> success(find(row, "| 144.2 / 85.3 ") >= 0 && find(row, "| 2.00x / 1.50x ") >= 0 && find(row, "| 75% / 40% ") >= 0, "the two rates, each over its plain wave: {row}")
    t |> success(find(row, "| - / BROKEN ") >= 0, "a side whose replies read wrong: {row}")
    delete ours
    delete theirs
}

[test(description = "Every reply that reads right and is not the plain start's one-stream reply to the same ask is noted and counted, a drafting server's wave that repeats its own one-stream reply among them; one that is the plain reply loses a note it came with; a reply that reads wrong, and one the plain start never gave, are left as they are; the page lists what is noted")]
def test_replies_apart_on_page(t : T?) {
    var ours, theirs : ReportSide
    ours.engine = "das"
    theirs.engine = "other"
    ours.run.eyeball <- [EyeballReply(mode = "plain", ask = "sky", reply = "Scattering."), EyeballReply(mode = "plain", ask = "count", reply = "1, 2, 3"),
        EyeballReply(mode = "@4", ask = "sky", reply = "Rayleigh.", note = APART_FROM_PLAIN), EyeballReply(mode = ":x", ask = "sky", reply = "Scattering."),
        EyeballReply(mode = ":x", ask = "count", reply = "1, 2, 4"), EyeballReply(mode = ":x", ask = "sum", reply = "4"),
        EyeballReply(mode = ":x@2", ask = "count", reply = "1, 2, 4"), EyeballReply(mode = ":x@2", ask = "sky", reply = "Scattering.", note = APART_FROM_PLAIN),
        EyeballReply(mode = ":y", ask = "count", reply = "7", why = "the numbers do not run on")]
    t |> equal(note_apart(ours.run), 3, "the plain wave's, the arm's, and the arm's wave that says what the arm said alone")
    t |> equal([for (r in ours.run.eyeball); r.note], ["", "", APART_FROM_PLAIN, "", APART_FROM_PLAIN, "", APART_FROM_PLAIN, "", ""])
    t |> equal(note_apart(ours.run), 3, "a second reading notes no more")
    var page = model_report("stub", ours, theirs)
    while (find(page, "  ") >= 0) {      // a table's cells are padded to its widest
        page = replace(page, "  ", " ")
    }
    t |> success(find(page, "## Replies that differ") >= 0 && find(page, "| :x count | {APART_FROM_PLAIN} | 1, 2, 4 |") >= 0
        && find(page, "| @4 sky | {APART_FROM_PLAIN} | Rayleigh. |") >= 0 && find(page, "| :x@2 count | {APART_FROM_PLAIN} | 1, 2, 4 |") >= 0
        && find(page, ":x@2 sky") < 0, page)
    t |> success(find(page, "| ... not the reply of one stream with no drafts | 3 | 0 |") >= 0, "the count among the sides' lines")
    ours.run.eyeball |> resize(2)
    t |> success(find(model_report("stub", ours, theirs), "## Replies that differ") < 0, "the control: none apart, no section")
    delete ours
    delete theirs
}

[test(description = "Beside a chat turn of the scene a lane the server refuses says why in its sample, read once its thread has gone")]
def test_scene_says_why(t : T?) {
    with_test_server(type<FakeChatServer>) $(url) {
        let load = LoadJob(url = url, model = "ok", question = "ask", budget = 8)
        var lanes <- [SceneJob(lane = 0, tts = true, url = url, payload = "hello", period_ms = 5000)]     // the fake speaks no speech
        var samples : array<SceneSample>
        scene_round(load, lanes, samples)
        var whys <- [for (smp in samples); smp.why; where smp.lane == 0]
        t |> equal(length(whys), 1, "one request a period")
        t |> equal(whys |> join(", "), "HTTP 501")
        delete whys
        delete samples
        delete lanes
    }
}

[test(description = "A gap past the usual one so many times is a stall: past the median of a plain turn, past the time of a round where the server drafts, whose median gap is next to nothing")]
def test_stalls(t : T?) {
    let plain = BenchTurn(gen_us = 5_000_000l, completion_tokens = 100l, median_gap_us = 50_000l, longest_gap_us = 600_000l)
    t |> success(has_stall(plain, 10.0), "twelve times the median")
    var slow = plain
    slow.median_gap_us = 100_000l
    t |> success(!has_stall(slow, 10.0), "control: six times it")
    var drafted = plain
    drafted.draft_n = 80l
    drafted.draft_n_accepted = 50l
    drafted.median_gap_us = 60l
    t |> success(!has_stall(drafted, 10.0), "six rounds, however short the median")
    drafted.longest_gap_us = 1_100_000l
    t |> success(has_stall(drafted, 10.0), "eleven rounds")
}

[test(description = "--full-card stands for the family, the wide pass and the load pass, and for no family beside a server of another engine")]
def test_full_card(t : T?) {
    var all <- spelled_out(RunnerArgs(full_card = true))
    t |> success(all.family && all.wide && all.load && !all.ultralong, "the whole card but its long prompts")
    var theirs <- spelled_out(RunnerArgs(full_card = true, llama_server = "l"))
    t |> success(!theirs.family && theirs.wide && theirs.load, "another engine has no family")
    var plain <- spelled_out(RunnerArgs())
    t |> success(!plain.family && !plain.wide && !plain.load, "control: nothing without the flag")
    delete all
    delete theirs
    delete plain
}

[test(description = "Runs of one model side by side: a column a run, a blank where a run has no such row, BROKEN where its replies read wrong, a wave with the seconds it took, and the draft models off the card's command lines")]
def test_runs_side_by_side(t : T?) {
    t |> equal(drafters_in("srv -m a.gguf --drafter d/one.gguf ; srv --drafter d/two.gguf ; srv --drafter e/one.gguf"), "one.gguf, two.gguf", "each once, by name")
    t |> equal(drafters_in("srv -m a.gguf --drafter"), "", "a flag with nothing after it")
    var sides : array<ReportSide>   // nolint:STYLE012 - a side holds a table, which an array literal does not take
    sides |> emplace(ReportSide(engine = "das fam", model = "a.gguf", run = RunOut(tests <- { "pp2048" => TestRow(tok_s = 900.0lf, check = "ok"),
        "tg128@2" => TestRow(tok_s = 50.0lf, done_ms = 5450.0lf, check = "stream 1: lost") })))
    sides |> emplace(ReportSide(engine = "other", model = "a.gguf", run = RunOut(tests <- { "pp2048" => TestRow(tok_s = 1000.0lf) })))
    let text = runs_table(["ours", "theirs"], sides)
    var inscope rows : table<string; string>
    for (line in split(text, "\n")) {
        var inscope cells <- [for (cell in split(line, "|")); strip(cell)]
        if (length(cells) > 3) {
            rows |> insert(cells[1], join([for (i in range(2, length(cells) - 1)); cells[i]], "/"))
        }
    }
    t |> equal(rows?["tok/s"] ?? "", "ours/theirs", "a column a run")
    t |> equal(rows?["server"] ?? "", "das fam/other")
    t |> equal(rows?["pp2048"] ?? "", "900.0/1000")
    t |> equal(rows?["tg128@2"] ?? "", "50.0 in 5.45 s BROKEN/", "a wrong reply is said, and a row the other run does not have is blank")
    delete sides
}

[test(description = "The compare script puts the runs it is given side by side, the reference's files of a folder where `:ref` asks for them; a run that names no folder, a folder with no row of the model and a config that does not read are each told by name")]
def test_compare_script(t : T?) {
    for (text, want in ["m5=logs/m5", "sg=logs/x:ref", "a=C:/b=c"], ["m5 logs/m5 ", "sg logs/x .ref", "a C:/b=c "]) {
        let asked = run_asked(text)
        t |> equal("{asked.name} {asked.dir} {asked.side}", want, "name, folder and side; a folder keeps its own colon and `=`")
    }
    for (bad in ["logs/m5", "=logs/m5", "m5="]) {
        t |> equal(run_asked(bad).name, "", "'{bad}'")
    }
    let dir = runner_test_dir("model_bench_compare")
    let config = bench_test_config(t, "model_bench_compare")
    write_side(dir, "stub", 100.0lf)
    write_side(dir, "stub.ref", 50.0lf)
    let empty_dir = path_join(dir, "none")
    mkdir_rec(empty_dir)
    var args = CompareArgs(model = "stub", config = config)
    for (runs, said in [["one={dir}", "other={dir}:ref"], [dir], ["one={dir}", "two={empty_dir}"], ["one={empty_dir}:ref"]],
            ["", "{dir} is not <name>=<folder>", "{empty_dir} has no row of stub", "{empty_dir} has no reference row of stub"]) {
        args.run := runs
        let res = compared(args)
        t |> success(empty(said) ? res.ok : !res.ok && find(res.text, said) >= 0, "{runs}: {res.text}")
        if (res.ok) {
            var inscope cells <- [for (cell in split(row_lines_of(res.text, "pp400"), "|")); strip(cell)]
            t |> equal(join(cells, "/"), "/pp400/100.0/50.0/", "a column a run, in the order they were asked for")
        }
    }
    args.config = path_join(dir, "none.json")
    t |> success(find(compared(args).text, "none.json does not read") >= 0, "a config that is not there")
    delete args
    runner_test_done(dir, config)
}

[test(description = "The runner's lines for an entry with a family, a projector and a load pass: our server takes the family and the projector under --family alone, at the starts that send pictures; without it a tree whose server picks a family by the file, as this one's does, is held to the shared engine; the load bench gets the entry's agents and pictures only where the server sees them; --as-reference names the files of the reference's side", timeout = 1200)]
def test_runner_family_lines(t : T?) {
    let dir = runner_test_dir("runner_family_lines")
    mkdir_rec(path_join(dir, "bin"))
    fwrite(path_join(dir, "bin/daslang"), "x")
    let plan = ServerPlan(ctx = 7, streams = 3)
    let none : array<string>
    var tree = RunnerArgs(server_tree = dir, models_dir = dir)
    let entry = Settings(projector = "p.gguf", load = LoadPlan(picture_agents = 4), server = ServerPlan(ctx = 32768, streams = 3))
    var shared_engine <- server_of(tree, "g.gguf", 9, plan, none, "fam")
    var no_eyes <- projector_flags(tree, entry, "off")
    t |> success(find(line_of(shared_engine.argv), "--family") < 0 && shared_engine.engine == "das" && empty(no_eyes), "without --family the entry's family is not used: the shared engine, and no projector")
    let picks = path_join(dir, "modules/dasLLAMA_LLM/dasllama_llm")
    mkdir_rec(picks)
    fwrite(path_join(picks, "dasllama_llm.das"), "def default_llm_family(path : string)")
    for (named in ["fam", ""]) {
        var held <- server_of(tree, "g.gguf", 9, plan, none, named)
        t |> success(find(line_of(held.argv), " --family none") >= 0 && held.engine == "das", "a tree whose server picks a family by the file is held to the shared engine, the entry's family '{named}'")
        delete held
    }
    t |> success(picks_families(get_das_root()), "this tree's server is such a one")
    tree.family = true
    var own <- server_of(tree, "g.gguf", 9, plan, none, "fam")
    t |> success(find(line_of(own.argv), " --family fam") >= 0 && own.engine == "das fam", "ours on the family's code, which its card names: {line_of(own.argv)}")
    var bare <- server_of(tree, "g.gguf", 9, plan, none, "")
    t |> success(find(line_of(bare.argv), " --family none") >= 0 && bare.engine == "das", "control: an entry with none runs on the shared engine")
    var no_file <- projector_flags(tree, entry, "off")
    t |> success(empty(no_file), "a projector that is not there: no flag")
    fwrite(path_join(dir, "p.gguf"), "x")
    var eyes <- projector_flags(tree, entry, "off")
    t |> equal(join(eyes, " "), "--image-mmproj {path_join(dir, "p.gguf")}")
    var load_eyes <- projector_flags(tree, entry, "load")
    var deep_eyes <- projector_flags(tree, entry, "behind")
    t |> success(length(load_eyes) == 2 && empty(deep_eyes), "the load pass gets it too; a pass that sends no picture does not")
    var whole <- entry_server(tree, Settings(family = "fam", server := plan), "g.gguf", 9, ["--e"], eyes)
    t |> success(find(line_of(whole.argv), "--family fam") >= 0 && find(line_of(whole.argv), " --e --image-mmproj ") >= 0, "a start's server has the entry's family, the arm's arguments and the projector: {line_of(whole.argv)}")
    delete whole
    delete load_eyes
    delete deep_eyes
    var load <- load_argv(tree, "stem", 8911, entry, true)
    t |> success(find(join(load, " "), "--agents 3 --minutes 3 --rows stem.bench.json --raw stem.requests.jsonl --context 32768 --picture-agents 3") >= 0, "the load: an agent a stream, no more picture agents than agents: {join(load, " ")}")
    var without <- load_argv(tree, "stem", 8911, Settings(projector = "p.gguf", load = LoadPlan(agents = 5, minutes = 0.5, picture_agents = 4)), false)
    t |> success(find(join(without, " "), "--agents 5 --minutes 0.5 ") >= 0 && find(join(without, " "), "--picture") < 0, "the entry's own plan, and no picture to a server that sees none: {join(without, " ")}")
    var blind <- bench_argv(tree, "e", "stem", "off", 8911, 0, [sees = false])
    var seeing <- bench_argv(tree, "e", "stem", "off", 8911, 0)
    t |> success(find(join(blind, " "), "--no-pictures") >= 0 && find(join(seeing, " "), "--no-pictures") < 0, "a server with no projector is asked for no picture row")
    delete blind
    delete seeing
    t |> equal(side_stem(tree, "e"), "e")
    tree.as_reference = true
    t |> equal(side_stem(tree, "e"), "e.ref", "--as-reference: any run in the reference's place")
    tree.family = false
    tree.llama_server = path_join(dir, "bin/daslang")
    var their_eyes <- projector_flags(tree, entry, "off")
    t |> success(their_eyes[0] == "--mmproj", "the reference exe's own name for the projector")
    t |> equal(only_unknown("load,image", none), "", "both passes are words of --only")
    delete own
    delete bare
    delete shared_engine
    delete no_file
    delete no_eyes
    delete eyes
    delete their_eyes
    delete load
    delete without
    runner_test_done(dir, path_join(dir, "p.gguf"))
}

[test(description = "A picture's answer names the color drawn, as a word of its own, and none of the others: a color inside another word names none, two colors are refused with the right one among them, and a turn that failed or reasoned with no answer says so")]
def test_picture_answers(t : T?) {
    for (said in ["Red", "**red**.", "The square is red, on gray.", "RED\n"]) {
        t |> equal(picture_why(BenchTurn(answer = said), "red"), "", "'{said}'")
    }
    for (said, names in ["I predicted blue", "blue or red", "Blue", "reddish"], ["blue", "red, blue", "", "no color"]) {
        let why = picture_why(BenchTurn(answer = said), "red")
        t |> success(find(why, empty(names) ? "holds none of" : "names {names}") >= 0, "'{said}': {why}")
    }
    t |> equal(picture_why(BenchTurn(answer = "red", error = "cut off"), "red"), "cut off")
    t |> success(!empty(picture_why(BenchTurn(), "red")), "no answer")
}

//! the run file `name` of a family check's side: a prefill row at `tok_s`, and one it refused where `refused` names it
def private write_side(dir, name : string; tok_s : double; refused : string = "") {
    var res : RunOut
    if (!empty(refused)) {
        res.refused |> push(Refusal(cell = refused, why = "w"))
    }
    res.tests |> insert("pp400", TestRow(tok_s = tok_s))
    fwrite(path_join(dir, "{name}.bench.json"), sprint_json(res, false))
    delete res
}

[test(description = "Against the fake chat server as a child process, the model bench runner starts the load pass alone under --only and cards its two rows; --family-check starts an entry's server twice, its shared engine's files beside its own, and passes a row a tenth slower, fails one that is more, fails where a side refused a row and where nothing compares, and refuses an entry with no family", timeout = 1200)]
def test_model_bench_runner_family(t : T?) {
    let dir = runner_test_dir("model_bench_runner_family")
    let config_path = path_join(dir, "family.json")
    fwrite(config_path, PICTURE_TEST_CONFIG)
    var config : BenchConfig
    t |> success(read_config(config_path, config), "the config reads")
    let sides = path_join(dir, "family_check")
    var sized <- ["--sized"]
    var load <- runner_args(dir, config_path, sized)
    load.only = "load"
    t |> equal(run_models(load, config), 0, "the load pass alone")
    let card = fread(path_join(dir, "stub.card.json"))
    t |> success(find(card, "\"load-pp@2\"") >= 0 && find(card, "\"load-tg@2\"") >= 0 && !fexist(path_join(dir, "stub.server.log")), "its two rows in the card, and no plain start")
    t |> success(find(fread(path_join(dir, "stub.md")), "## A standing load of agents") >= 0, "the page gains the section")
    remove(path_join(dir, "stub.load.bench.json"))
    var both <- runner_args(dir, config_path, sized)
    both.family_check = true
    both.only = "eyeball"
    write_side(dir, "stub.ref", 1.0lf)
    mkdir_rec(sides)
    write_side(sides, "stub", 100.0lf)
    write_side(sides, "stub.ref", 100.0lf)
    t |> equal(run_models(both, config), 1, "two starts that time nothing compare nothing, whatever files earlier runs left")
    t |> success(fexist(path_join(sides, "stub.server.log")) && fexist(path_join(sides, "stub.ref.server.log")) && fexist(path_join(dir, "stub.ref.bench.json")), "... but both sides started, the shared engine's files `.ref`, and the folder's own reference is left alone")
    both.report = true
    write_side(sides, "stub", 91.0lf)
    write_side(sides, "stub.ref", 100.0lf)
    t |> equal(run_models(both, config), 0, "a row under a tenth slower is a run's spread")
    write_side(sides, "stub", 89.0lf)
    t |> equal(run_models(both, config), 1, "... and one more than that fails the check")
    write_side(sides, "stub", 100.0lf, "pp800")
    t |> equal(run_models(both, config), 1, "a row the family refused fails it, with every row it ran as fast")
    write_side(sides, "stub", 100.0lf)
    write_side(sides, "stub.ref", 100.0lf, "pp800")
    t |> equal(run_models(both, config), 1, "... and so does one the shared engine refused")
    write_side(sides, "stub.ref", 100.0lf)
    t |> equal(run_models(both, config), 0, "control: neither refused, and it passes")
    var plain : BenchConfig
    let plain_path = bench_test_config(t, "model_bench_no_family")
    read_config(plain_path, plain)
    t |> equal(run_models(both, plain), 1, "an entry with no family has nothing to check")
    remove(plain_path)
    delete plain
    delete both
    delete load
    delete sized
    delete config
    runner_test_done(dir, config_path)
}
