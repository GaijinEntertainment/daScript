options gen2

require dastest/testing_boost public
require strings
require daslib/fio
require daslib/strings_boost
require dastest/review_gate

[test(description = "findings accumulate with optional line anchors, drive the gate verdict, and clear on reset")]
def test_findings_accumulate_and_reset(t : T?) {
    gate_reset()
    gate_finding("a.das", "message one")
    gate_finding("b.das", 7, "line-anchored")
    gate_finding("c.das", 0, "zero line means no anchor")
    var inscope fs <- gate_findings()
    t |> equal(3, length(fs))
    t |> equal("a.das: message one", fs[0])
    t |> equal("b.das:7: line-anchored", fs[1])
    t |> equal("c.das: zero line means no anchor", fs[2])
    t |> equal(1, gate_verdict("fixture"))
    gate_reset()
    var inscope none <- gate_findings()
    t |> equal(0, length(none))
    t |> equal(0, gate_verdict("fixture"))
}

[test(description = "identifier bytes are letters, digits and underscore, and a word matches only as a whole identifier")]
def test_ident_bytes_and_whole_words(t : T?) {
    t |> success(is_ident_byte('a') && is_ident_byte('Z') && is_ident_byte('7') && is_ident_byte('_'))
    t |> success(!is_ident_byte('.') && !is_ident_byte(' ') && !is_ident_byte('('))
    t |> success(contains_word("remove(out)", "out"))
    t |> success(contains_word("out", "out"))
    t |> success(contains_word("about + out", "out"), "a later whole occurrence counts after a partial one")
    t |> success(!contains_word("about", "out"))
    t |> success(!contains_word("outer", "out"))
    t |> success(!contains_word("out_dir", "out"))
    t |> success(!contains_word("abc", ""), "an empty word matches nothing and returns")
}

[test(description = "kebab case accepts lowercase words joined by single dashes and rejects underscores, camel case and stray dashes")]
def test_kebab_case(t : T?) {
    t |> success(is_kebab_case("like-this"))
    t |> success(is_kebab_case("aot"))
    t |> success(is_kebab_case("gen1-to-gen2"))
    t |> success(!is_kebab_case("like_that"))
    t |> success(!is_kebab_case("likeThis"))
    t |> success(!is_kebab_case("-leading"))
    t |> success(!is_kebab_case("trailing-"))
    t |> success(!is_kebab_case("double--dash"))
    t |> success(!is_kebab_case(""))
}

[test(description = "find_line answers the 1-based line of a needle, including a multi-line needle, and 0 when absent")]
def test_find_line(t : T?) {
    let text = "one\ntwo\nthree\n"
    t |> equal(1, find_line(text, "one"))
    t |> equal(2, find_line(text, "two"))
    t |> equal(3, find_line(text, "three"))
    t |> equal(2, find_line(text, "two\nthree"))
    t |> equal(0, find_line(text, "absent"))
    t |> equal(0, find_line("", "x"))
}

[test(description = "quoted_segments returns each run between a quote pair in order, empty runs included, for any quote string")]
def test_quoted_segments(t : T?) {
    var inscope names <- quoted_segments("x = [\"a.das\", \"\", \"/b/c.das\"] // \"tail")
    t |> equal(4, length(names))
    t |> equal("a.das", names[0])
    t |> equal("", names[1])
    t |> equal("/b/c.das", names[2])
    t |> equal("tail", names[3], "an unclosed quote still opens a run")
    var inscope ticks <- quoted_segments("- `one` must, `two` may", "`")
    t |> equal(2, length(ticks))
    t |> equal("one", ticks[0])
    t |> equal("two", ticks[1])
    var inscope none <- quoted_segments("no quotes here")
    t |> equal(0, length(none))
}

[test(description = "das_requires lists the required module paths, skipping comments, indentation noise and ?guard tokens; with guarded off it leaves out the requires behind a guard")]
def test_das_requires(t : T?) {
    let dir_r = create_temp_directory_result("review_gate_req")
    t |> success(dir_r is value, "temp fixture directory created")
    if (!(dir_r is value)) {
        return
    }
    let root = unsafe(dir_r.value)
    let fixture = "{root}/req.das"
    let src = "options gen2\n\nrequire strings\nrequire daslib/fio public\nrequire utils_common // trailing comment\n// require commented_out\n    require indented/mod\nrequire tight//comment with no space\nrequire //nothing before the comment\nrequire ?das_metal dasllama/dasllama_metal_common   // the module-exists guard is not the path\nrequire ?lonely\n"
    t |> success(fwrite(fixture, src))
    var inscope reqs <- das_requires(fixture)
    t |> equal(6, length(reqs))
    t |> equal("strings", reqs[0])
    t |> equal("daslib/fio", reqs[1])
    t |> equal("utils_common", reqs[2])
    t |> equal("indented/mod", reqs[3])
    t |> equal("tight", reqs[4], "comment cut runs before the space split")
    t |> equal("dasllama/dasllama_metal_common", reqs[5], "a ?guard token is skipped, the path after it is the require; a guard with no path is nothing")
    var inscope hard <- das_requires(fixture, false)
    t |> equal(5, length(hard), "with guarded off the require behind a ?guard is left out")
    t |> equal("tight", hard[4])
    t |> success(rmdir_rec("{root}"))
}

[test(description = "runner_arm returns the string literals of the named arm of the named function up to its next arm, the last arm's up to the function's fallback, and none for an absent arm or function")]
def test_runner_arm(t : T?) {
    let run = ("def other(name : string) \{\n    if (name == \"a\") \{\n"
        + "        return <- [\"wrong.das\"]\n    \}\n\}\n\n"
        + "def suite_files(name : string) \{\n    if (name == \"a\") \{\n"
        + "        return <- [\"x/one.das\", \"x/two.das\"]\n"
        + "    \} elif (name == \"b\") \{\n        return <- [\"x/three.das\"]\n    \}\n"
        + "    var none : array<string>\n    return <- none   // \"past.das\"\n\}\n")
    var inscope a <- runner_arm(run, "def suite_files(", "name", "a")
    t |> equal(2, length(a), "the arm stops at the next arm")
    t |> equal("x/one.das", a[0])
    t |> equal("x/two.das", a[1])
    var inscope b <- runner_arm(run, "def suite_files(", "name", "b")
    t |> equal(1, length(b), "the last arm stops at the fallback")
    t |> equal("x/three.das", b[0])
    var inscope absent <- runner_arm(run, "def suite_files(", "name", "c")
    t |> equal(0, length(absent), "an arm the function does not hold")
    var inscope nofn <- runner_arm(run, "def area_tests(", "name", "a")
    t |> equal(0, length(nofn), "a function the text does not hold")
}

[test(description = "cmake_command_blocks returns whole multi-line command blocks by exact name, ignoring comments and parens inside quotes")]
def test_cmake_command_blocks(t : T?) {
    let text = "# install( inside a comment stays closed\nset(FOO bar)\ninstall(FILES a.das\n    DESTINATION utils/aot) # trailing\nmyinstall(x)\ninstall(PROGRAMS \"weird)name.exe\" DESTINATION bin)\n"
    var inscope blocks <- cmake_command_blocks(text, "install")
    t |> equal(2, length(blocks))
    t |> success(find(blocks[0], "DESTINATION utils/aot") >= 0, "first block spans lines")
    t |> success(find(blocks[1], "weird)name.exe") >= 0, "paren inside quotes does not close the block")
    var inscope sets <- cmake_command_blocks(text, "set")
    t |> equal(1, length(sets))
    t |> equal("set(FOO bar)", sets[0])
}

[test(description = "command block scanning survives escaped quotes, parens in comments, space before the paren and an unterminated block")]
def test_cmake_command_blocks_edges(t : T?) {
    // escaped quote inside a string, a paren inside an in-block comment,
    // whitespace before the paren, and an unterminated block at EOF
    let text = "install(FILES \"a\\\")b.das\" DESTINATION x)\ninstall(FILES a.das # comment with ) paren\n    DESTINATION y)\ninstall (PROGRAMS z)\ninstall(FILES never_closed"
    var inscope blocks <- cmake_command_blocks(text, "install")
    t |> equal(3, length(blocks), "the unterminated block yields nothing")
    t |> success(find(blocks[0], "DESTINATION x") >= 0, "escaped quote does not end the string")
    t |> success(find(blocks[1], "DESTINATION y") >= 0, "paren in an in-block comment does not close it")
    t |> success(find(blocks[2], "PROGRAMS z") >= 0, "whitespace before the paren is accepted")
}

[test(description = "cmake_words splits text into words with parens as their own words, quoted runs as one word and comments dropped")]
def test_cmake_words(t : T?) {
    let text = "add_test(NAME a # comment ) here\n    COMMAND \"c:/p a t h/x.exe\")\n"
    var inscope words <- cmake_words(text)
    t |> equal(7, length(words))
    t |> equal("add_test", words[0])
    t |> equal("(", words[1], "parens are words of their own")
    t |> equal("NAME", words[2])
    t |> equal("a", words[3])
    t |> equal("COMMAND", words[4], "the comment runs to end of line only")
    t |> equal("c:/p a t h/x.exe", words[5], "a quoted run is one word, quotes dropped")
    t |> equal(")", words[6])

    var inscope args <- cmake_args(text)
    t |> equal(4, length(args), "cmake_args drops the command name and the parens")
    t |> equal("NAME", args[0])
    t |> equal("c:/p a t h/x.exe", args[3])

    var inscope trailing <- cmake_words("set(A \"unterminated\\")
    t |> equal(4, length(trailing), "an escape at EOF terminates the scan")
    t |> equal("unterminated\\", trailing[3], "the unterminated run ends at EOF, not past it")

    var inscope escaped <- cmake_words("\"esc\\\"aped\" x")
    t |> equal(2, length(escaped))
    t |> equal("esc\\\"aped", escaped[0], "an escaped quote does not end the run")

    var inscope eof_comment <- cmake_words("# trailing comment, no newline")
    t |> equal(0, length(eof_comment))

    var inscope tight <- cmake_words("a\"b\" c")
    t |> equal(3, length(tight), "a quote breaks a word even with no space before it")
    t |> equal("a", tight[0])
    var inscope hashed <- cmake_words("a#b\nd")
    t |> equal(2, length(hashed), "a # breaks a word and opens a comment")
    t |> equal("a", hashed[0])
    t |> equal("d", hashed[1])
}

[test(description = "cmake_test_labels reads every LABELS value of any command, expanded lists included, and stops at its own command's end")]
def test_cmake_test_labels(t : T?) {
    let text = "add_test(NAME one COMMAND x)\nset_tests_properties(one PROPERTIES\n    LABELS \"big;style_lint\"\n    PASS_REGULAR_EXPRESSION \"STYLE014\")\ndoctest_discover_tests(exe PROPERTIES LABELS \"small\")\nset_tests_properties(two PROPERTIES LABELS big)\n"
    var inscope labels <- cmake_test_labels(text)
    t |> equal(3, length(labels))
    t |> equal("big", labels[0])
    t |> equal("style_lint", labels[1], "a semicolon list yields every label")
    t |> equal("small", labels[2], "any command's LABELS property counts")

    var inscope none <- cmake_test_labels("add_test(NAME x COMMAND y)\n# LABELS \"commented\"\n")
    t |> equal(0, length(none))

    var inscope dangling <- cmake_test_labels("set_tests_properties(x PROPERTIES LABELS")
    t |> equal(0, length(dangling), "a LABELS with no value reads past nothing")
    var inscope trailing_semi <- cmake_test_labels("set_tests_properties(x PROPERTIES LABELS \"big;\")")
    t |> equal(1, length(trailing_semi), "a trailing semicolon yields no empty label")
    t |> equal("big", trailing_semi[0])

    // an unquoted list variable expands to one argument per label - the shape the vendored
    // doctestAddTests.cmake writes as `LABELS ${labels}`
    var inscope expanded <- cmake_test_labels(
        "set_tests_properties(x PROPERTIES LABELS big style_lint PASS_REGULAR_EXPRESSION \"STYLE014\")\nadd_dependencies(test-big y)\n")
    t |> equal(2, length(expanded), "every label of an expanded list is read")
    t |> equal("big", expanded[0])
    t |> equal("style_lint", expanded[1])

    var inscope bounded <- cmake_test_labels("set_tests_properties(x PROPERTIES LABELS big)\nadd_dependencies(test-big y)\n")
    t |> equal(1, length(bounded), "the run stops at the end of its own command")
    t |> equal("big", bounded[0])
}

[test(description = "cmake_command_targets returns the first argument of each named command, even on the next line, and nothing for an empty block")]
def test_cmake_command_targets(t : T?) {
    let text = "add_dependencies(test-big test_a test_b)\n# add_dependencies(test-small ghost)\nadd_dependencies(\n    test-small test_c)\nadd_executable(other x.cpp)\n"
    var inscope deps <- cmake_command_targets(text, "add_dependencies")
    t |> equal(2, length(deps))
    t |> equal("test-big", deps[0])
    t |> equal("test-small", deps[1], "the target may sit on the next line")
    var inscope exes <- cmake_command_targets(text, "add_executable")
    t |> equal(1, length(exes))
    t |> equal("other", exes[0])

    var inscope argless <- cmake_command_targets("add_dependencies()\nadd_dependencies(x y)", "add_dependencies")
    t |> equal(1, length(argless), "an empty block names no target and does not index past it")
    t |> equal("x", argless[0])
    var inscope absent <- cmake_command_targets(text, "add_library")
    t |> equal(0, length(absent))
}

[test(description = "the cmake readers accept a command in any casing, as CMake itself does")]
def test_cmake_commands_are_case_insensitive(t : T?) {
    // CMake itself accepts any casing; a gate that only reads one spelling reports
    // a wiring defect that is not there, or misses one that is
    let text = "ADD_DEPENDENCIES(test-big test_a)\nAdd_Test(NAME m COMMAND test_a)\nset_tests_properties(m PROPERTIES LABELS \"big\")\n"
    var inscope deps <- cmake_command_targets(text, "add_dependencies")
    t |> equal(1, length(deps))
    t |> equal("test-big", deps[0], "an all-caps command opens a block")
    var inscope cmds <- cmake_test_commands(text)
    t |> equal(1, length(cmds))
    t |> equal("test_a", cmds[0], "mixed case opens a block too")
    var inscope labels <- cmake_test_labels(text)
    t |> equal(1, length(labels))
    t |> equal("big", labels[0])
}

[test(description = "cmake_test_commands returns each add_test COMMAND's program verbatim and skips an add_test without one")]
def test_cmake_test_commands(t : T?) {
    let text = "add_test(NAME a COMMAND test_a WORKING_DIRECTORY x)\nadd_test(\n    NAME b\n    COMMAND $<TARGET_FILE:daslang> script.das)\nadd_test(NAME c)\n"
    var inscope cmds <- cmake_test_commands(text)
    t |> equal(2, length(cmds), "a block with no COMMAND contributes nothing")
    t |> equal("test_a", cmds[0])
    t |> equal("$<TARGET_FILE:daslang>", cmds[1], "a generator expression comes back verbatim")
}

[test(description = "cmake_list_entries collects a list variable's entries from set and list(APPEND), once per command and in any casing")]
def test_cmake_list_entries(t : T?) {
    let text = "set(DAS_UTILS\n    aot\n    dascov  # a comment\n    internal/jit\n)\nif(NOT X)\n    list(APPEND DAS_UTILS benchctl)   # same gate\nendif()\nset(OTHER_LIST nope)\n"
    var inscope entries <- cmake_list_entries(text, "DAS_UTILS")
    t |> equal(4, length(entries))
    t |> equal("aot", entries[0])
    t |> equal("dascov", entries[1])
    t |> equal("internal/jit", entries[2])
    t |> equal("benchctl", entries[3])
    var inscope other <- cmake_list_entries(text, "OTHER_LIST")
    t |> equal(1, length(other))
    t |> equal("nope", other[0])
    var inscope missing <- cmake_list_entries(text, "NOT_THERE")
    t |> equal(0, length(missing))

    var inscope bare <- cmake_list_entries("set()\nset(EMPTY_LIST)\n", "EMPTY_LIST")
    t |> equal(0, length(bare), "a set with no entries neither crashes nor yields")

    var inscope shouty <- cmake_list_entries("SET(CAPS a)\nLIST(APPEND CAPS b)\n", "CAPS")
    t |> equal(2, length(shouty), "an uppercase command is read once, not twice")
}

[test(description = "url_host extracts the host of absolute and protocol-relative URLs and answers empty for relative paths and comments")]
def test_url_host(t : T?) {
    t |> equal(url_host("https://gc.zgo.at/count.js"), "gc.zgo.at")
    t |> equal(url_host("http://example.com"), "example.com")
    t |> equal(url_host("//gc.zgo.at/count.js"), "gc.zgo.at")
    t |> equal(url_host("https://example.com:8443/x"), "example.com", "port is dropped")
    t |> equal(url_host("https://user@example.com/x"), "example.com", "userinfo is dropped")
    t |> equal(url_host("https://example.com?q=1"), "example.com")
    t |> equal(url_host("https://example.com#frag"), "example.com")
    t |> equal(url_host("files/github-star.js"), "", "a relative URL has no host")
    t |> equal(url_host("/doc/index.html"), "", "a rooted path is not protocol-relative")
    t |> equal(url_host("// a trailing comment"), "", "a comment is not host-shaped")
    t |> equal(url_host(""), "")
}

[test(description = "script_urls finds quoted absolute and protocol-relative addresses and ignores comments and relative paths")]
def test_script_urls(t : T?) {
    let src = "var A = 'https://api.github.com/repos/x';\nvar B = \"//gc.zgo.at/count.js\";\n// var C = 'https://commented.example/x';\nfetch(\"http://plain.example/y\");\nvar D = 'files/local.js';\n"
    var inscope urls <- script_urls(src)
    t |> equal(3, length(urls), "the commented address and the relative path do not count")
    t |> equal("https://api.github.com/repos/x", urls[0])
    t |> equal("//gc.zgo.at/count.js", urls[1])
    t |> equal("http://plain.example/y", urls[2])
}

[test(description = "html_resource_urls returns only addresses a page loads - src, href of resources, data attributes and inline scripts - not links or meta")]
def test_html_resource_urls(t : T?) {
    let page = "<link rel=\"stylesheet\" href=\"https://cdn.example/a.css\" />\n<a href=\"https://clicked.example/page\">link</a>\n<meta property=\"og:image\" content=\"https://meta.example/i.png\" />\n<script data-goatcounter=\"https://beacon.example/count\"\n        async src=\"//gc.zgo.at/count.js\"></script>\n<img src=\"files/local.png\" />\n<script>fetch(\"https://inline.example/x\");</script>\n"
    var inscope urls <- html_resource_urls(page)
    var inscope hosts : array<string>
    hosts |> reserve(length(urls))
    for (u in urls) {
        hosts |> push(url_host(u))
    }
    t |> equal(4, length(hosts), "an <a> link and a <meta> address are not loads")
    t |> equal("cdn.example", hosts[0])
    t |> equal("beacon.example", hosts[1], "a beacon endpoint travels in a data-* attribute")
    t |> equal("gc.zgo.at", hosts[2])
    t |> equal("inline.example", hosts[3], "an inline script body is scanned too")
}

[test(description = "the web third-party gate reports a disallowed host and document.cookie use, and skips allowed hosts, skipped directories and other file kinds")]
def test_gate_web_third_party(t : T?) {
    let dir_r = create_temp_directory_result("review_gate_web")
    t |> success(dir_r is value, "temp fixture directory created")
    if (!(dir_r is value)) {
        return
    }
    let root = unsafe(dir_r.value)
    t |> success(mkdir("{root}/skipped"))
    t |> success(fwrite("{root}/ok.html", "<script src=\"https://allowed.example/a.js\"></script>\n"))
    t |> success(fwrite("{root}/bad.html", "<x>\n<script src=\"https://tracker.example/t.js\"></script>\n"))
    t |> success(fwrite("{root}/bad.js", "\ndocument.cookie = 'a=1';\n"))
    t |> success(fwrite("{root}/skipped/ignored.js", "var u = 'https://tracker.example/t.js';\n"))
    t |> success(fwrite("{root}/notes.txt", "https://tracker.example/t.js\n"))
    gate_reset()
    gate_web_third_party([root], {"skipped"}, {"allowed.example"})
    var inscope fs <- gate_findings()
    gate_reset()
    t |> equal(2, length(fs), "only the two scanned files with a defect report")
    let joined = join(fs, "\n")
    t |> success(find(joined, "bad.html:2: reaches tracker.example") >= 0, joined)
    t |> success(find(joined, "bad.js:2: uses document.cookie") >= 0, joined)
    t |> success(rmdir_rec("{root}"))
}

[test(description = "the web third-party gate over a file list reads only the listed files, and drops a listed file of another kind or under a skipped directory")]
def test_gate_web_third_party_files(t : T?) {
    let dir_r = create_temp_directory_result("review_gate_web_files")
    t |> success(dir_r is value, "temp fixture directory created")
    if (!(dir_r is value)) {
        return
    }
    let root = replace(unsafe(dir_r.value), "\\", "/")
    t |> success(mkdir("{root}/skipped"))
    let tracker = "<x>\n<script src=\"https://tracker.example/t.js\"></script>\n"
    t |> success(fwrite("{root}/listed.html", tracker))
    t |> success(fwrite("{root}/unlisted.html", tracker))
    t |> success(fwrite("{root}/skipped/listed.html", tracker))
    t |> success(fwrite("{root}/notes.txt", "var u = 'https://tracker.example/t.js';\n"))
    gate_reset()
    gate_web_third_party_files(
        ["{root}/listed.html", "{root}/skipped/listed.html", "{root}/notes.txt"],
        {"skipped"}, {"allowed.example"})
    var inscope fs <- gate_findings()
    gate_reset()
    let joined = join(fs, "\n")
    t |> equal(1, length(fs), joined)
    t |> success(find(joined, "{root}/listed.html:2: reaches tracker.example") >= 0, joined)
    t |> success(rmdir_rec("{root}"))
}

[test(description = "the first error line of a compiler's output is its first line saying error, stripped, and a fixed note when no line does")]
def test_first_error_line(t : T?) {
    let output = "compiling x.das\n  error[30151]: syntax error\nerror: second\n"
    t |> equal("error[30151]: syntax error", first_error_line(output))
    t |> equal("(no error line captured)", first_error_line("compiling x.das\nok\n"))
    t |> equal("(no error line captured)", first_error_line(""))
}

[test(description = "a path is under a named directory only when one of its directory parts carries the name, never its file name or a longer part")]
def test_path_under_dirs(t : T?) {
    let dirs <- { "tests", "wasm" }
    t |> success(path_under_dirs("site/tests/a.js", dirs))
    t |> success(path_under_dirs("site/files/wasm/deep/a.js", dirs))
    t |> success(!path_under_dirs("site/files/a.js", dirs))
    t |> success(!path_under_dirs("site/tests", dirs), "the last part is the file name")
    t |> success(!path_under_dirs("site/tests2/a.js", dirs), "a longer part is another directory")
    t |> success(!path_under_dirs("a.js", dirs))
}

[test(description = "the tracked-file listing of a repository leaves out a file git ignores, so the web gate over it reports the tracked page alone", timeout = 1200)]
def test_tracked_files_leave_out_ignored(t : T?) {
    let dir_r = create_temp_directory_result("review_gate_tracked")
    t |> success(dir_r is value, "temp fixture directory created")
    if (!(dir_r is value)) {
        return
    }
    let root = replace(unsafe(dir_r.value), "\\", "/")
    var git_out = ""
    if (run_and_capture(["git", "-C", root, "init", "-q"], git_out, 60.0) != 0) {
        t |> success(rmdir_rec("{root}"))
        t |> skip("git cannot make a repository here: {git_out}")
        return
    }
    let tracker = "<x>\n<script src=\"https://tracker.example/t.js\"></script>\n"
    t |> success(fwrite("{root}/.gitignore", "preview.html\n"))
    t |> success(fwrite("{root}/page.html", tracker))
    t |> success(fwrite("{root}/preview.html", tracker))
    let add_rc = run_and_capture(["git", "-C", root, "add", "-A"], git_out, 60.0)
    t |> equal(0, add_rc, git_out)
    gate_reset()
    var inscope tracked <- tracked_files_in(root, ["."], "fixture")
    tracked |> sort
    t |> equal(2, length(tracked), join(tracked, " "))
    t |> equal(".gitignore", tracked[0])
    t |> equal("page.html", tracked[1])
    var inscope paths <- [for (name in tracked); "{root}/{name}"]
    let no_skipped_dirs : table<string>
    gate_web_third_party_files(paths, no_skipped_dirs, {"allowed.example"})
    var inscope fs <- gate_findings()
    gate_reset()
    let joined = join(fs, "\n")
    t |> equal(1, length(fs), joined)
    t |> success(find(joined, "{root}/page.html:2: reaches tracker.example") >= 0, joined)
    t |> success(rmdir_rec("{root}"))
}

[test(description = "the lane census reports a test file that no CMake lane names, ignoring commented lanes, fixtures and files without tests, and reports a missing lane file")]
def test_gate_lane_census(t : T?) {
    let dir_r = create_temp_directory_result("review_gate_lanes")
    t |> success(dir_r is value, "temp fixture directory created")
    if (!(dir_r is value)) {
        return
    }
    let root = unsafe(dir_r.value)
    let tests = "{root}/tests"
    t |> success(mkdir(tests))
    t |> success(fwrite("{tests}/named.das", "[test]\ndef test_a(t : T?) \{\}\n"))
    t |> success(fwrite("{tests}/named_jit.das", "[test(slow)]\ndef test_a(t : T?) \{\}\n"))
    t |> success(fwrite("{tests}/unnamed.das", "\n[test]\ndef test_a(t : T?) \{\}\n"))
    t |> success(fwrite("{tests}/commented.das", "// [test] in prose only\ndef helper() \{\}\n"))
    t |> success(fwrite("{tests}/client.das", "def helper() \{\}\n"))
    t |> success(fwrite("{tests}/_fixture.das", "[test]\ndef test_a(t : T?) \{\}\n"))
    let cmake = "{root}/CMakeLists.txt"
    t |> success(fwrite(cmake, "das_lane_dastest_target(lane_a FILES {tests}/named.das)\n# das_lane_dastest_target(lane_off FILES {tests}/unnamed.das)\nDAS_LANE_DASTEST_TARGET(lane_b COMMENT \"x\"\n    JIT_FILES {tests}/named_jit.das)\n"))
    gate_reset()
    gate_lane_census(cmake, tests)
    var inscope fs <- gate_findings()
    gate_reset()
    t |> equal(1, length(fs), join(fs, "\n"))
    t |> success(length(fs) == 1 && find(fs[0], "{tests}/unnamed.das: declares [test] functions") == 0, join(fs, "\n"))
    gate_lane_census("{root}/absent.txt", tests)
    var inscope missing <- gate_findings()
    gate_reset()
    t |> equal(1, length(missing))
    t |> success(rmdir_rec("{root}"))
}

[test(description = "css_urls finds @import and url() addresses, including bare protocol-relative ones, and ignores local paths and comments")]
def test_css_urls(t : T?) {
    let sheet = "@import url(\"https://fonts.googleapis.com/css2?family=Inter\");\n@font-face \{ src: url(//cdn.example/a.woff2) format('woff2'); \}\nbody \{ background: url('files/local.png'); \}\n/* see http://ie.microsoft.com/testdrive/ for the prefix history */\n"
    var inscope urls <- css_urls(sheet)
    t |> equal(2, length(urls), "a local path and an address inside a /* */ comment do not count")
    t |> equal("https://fonts.googleapis.com/css2?family=Inter", urls[0])
    t |> equal("//cdn.example/a.woff2", urls[1], "a bare protocol-relative url() counts")
}

[test(description = "the web third-party gate scans rst, md and css files but not rule documents or READMEs")]
def test_gate_web_third_party_file_kinds(t : T?) {
    let dir_r = create_temp_directory_result("review_gate_kinds")
    t |> success(dir_r is value, "temp fixture directory created")
    if (!(dir_r is value)) {
        return
    }
    let root = unsafe(dir_r.value)
    t |> success(fwrite("{root}/page.rst", ".. raw:: html\n\n   <script src=\"https://tracker.example/t.js\"></script>\n"))
    t |> success(fwrite("{root}/post.md", "text\n<img src=\"https://tracker.example/pixel.png\" />\n"))
    t |> success(fwrite("{root}/theme.css", "@import url(\"https://tracker.example/f.css\");\n"))
    t |> success(fwrite("{root}/REVIEW.md", "**A page that writes document.cookie is a defect.**\n"))
    t |> success(fwrite("{root}/README.md", "<script src=\"https://tracker.example/t.js\"></script>\n"))
    gate_reset()
    let no_skipped_dirs : table<string>
    gate_web_third_party([root], no_skipped_dirs, {"allowed.example"})
    var inscope fs <- gate_findings()
    gate_reset()
    t |> equal(3, length(fs), "rst, md and css are scanned; a rule document is not a page")
    let joined = join(fs, "\n")
    t |> success(find(joined, "page.rst:3: reaches tracker.example") >= 0, joined)
    t |> success(find(joined, "post.md:2: reaches tracker.example") >= 0, joined)
    t |> success(find(joined, "theme.css:1: reaches tracker.example") >= 0, joined)
    t |> success(rmdir_rec("{root}"))
}

[test(description = "html_resource_urls reads unquoted attribute values and every entry of a srcset")]
def test_html_resource_urls_edges(t : T?) {
    let page = "<script src=https://bare.example/a.js></script>\n<source srcset=\"https://first.example/a 1x, https://second.example/b 2x\" />\n<img src='https://quoted.example/c.png' />\n"
    var inscope urls <- html_resource_urls(page)
    var inscope hosts : array<string>
    hosts |> reserve(length(urls))
    for (u in urls) {
        hosts |> push(url_host(u))
    }
    t |> equal(4, length(hosts), "an unquoted value and every entry of a srcset count")
    t |> equal("bare.example", hosts[0], "HTML permits an unquoted attribute value")
    t |> equal("first.example", hosts[1])
    t |> equal("second.example", hosts[2], "a srcset carries more than one address")
    t |> equal("quoted.example", hosts[3])
}

[test(description = "script_urls reads addresses inside a template literal as it does inside quotes")]
def test_script_urls_template_literal(t : T?) {
    let src = "fetch(`//tpl.example/a`);\nfetch(`https://tpl2.example/b`);\n"
    var inscope urls <- script_urls(src)
    t |> equal(2, length(urls), "a template literal opens a protocol-relative address too")
    t |> equal("//tpl.example/a", urls[0])
    t |> equal("https://tpl2.example/b", urls[1])
}

[test(description = "url_host lowercases the host and accepts a scheme in any case")]
def test_url_host_is_case_insensitive(t : T?) {
    t |> equal(url_host("HTTPS://Tracker.Example/x.js"), "tracker.example", "a scheme is case-insensitive")
    t |> equal(url_host("HtTp://EXAMPLE.COM"), "example.com", "a host is case-insensitive")
}

[test(description = "an uppercase script tag still bounds an inline script body")]
def test_html_resource_urls_uppercase_script(t : T?) {
    let page = "<SCRIPT>fetch(\"https://inline.example/x\");</SCRIPT>\n"
    var inscope urls <- html_resource_urls(page)
    t |> equal(1, length(urls), "an uppercase closing tag still bounds the inline body")
    t |> equal("inline.example", url_host(urls[0]))
}

[test(description = "url_host treats a bracketed IPv6 literal as a host, drops the port after it and rejects an unclosed bracket")]
def test_url_host_ipv6_literal(t : T?) {
    t |> equal(url_host("http://[::1]/t.js"), "[::1]", "a bracketed IPv6 literal is a host")
    t |> equal(url_host("https://[2001:DB8::1]:8443/x"), "[2001:db8::1]", "the port after the bracket is dropped")
    t |> equal(url_host("http://[::1"), "", "an unclosed bracket is not host-shaped")
}

[test(description = "script_urls keeps scanning the later lines of a multi-line template literal while a plain comment still does not count")]
def test_script_urls_multiline_template_literal(t : T?) {
    let src = "const s = `//tpl.example/a\nhttps://tpl2.example/b\n`;\nconst u = \"x\"; // https://commented.example/c\n"
    var inscope urls <- script_urls(src)
    t |> equal(2, length(urls), "the second line of a template literal is still inside it; a plain comment still does not count")
    t |> equal("//tpl.example/a", urls[0])
    t |> equal("https://tpl2.example/b", urls[1])
}

[test(description = "only a real script end tag closes an inline script body, not a longer tag name inside a string")]
def test_html_resource_urls_script_end_tag_exact(t : T?) {
    let page = "<script>var a = \"</scriptx>\"; fetch(\"https://after.example/x\");</script >\n"
    var inscope urls <- html_resource_urls(page)
    t |> equal(1, length(urls), "only a real end tag - `</script` then whitespace, `/` or `>` - closes the body")
    t |> equal("after.example", url_host(urls[0]))
}

[test(description = "the web third-party gate reports an unreadable file as a finding instead of passing it silently")]
def test_gate_web_third_party_unreadable_file(t : T?) {
    let dir_r = create_temp_directory_result("review_gate_unreadable")
    t |> success(dir_r is value, "temp fixture directory created")
    if (!(dir_r is value)) {
        return
    }
    let root = unsafe(dir_r.value)
    t |> success(fwrite("{root}/empty.js", ""))
    t |> success(fwrite("{root}/locked.js", "var u = 'https://tracker.example/t.js';\n"))
    unsafe(system("chmod 000 {root}/locked.js"))
    if (!empty(fread("{root}/locked.js"))) {
        unsafe(system("chmod 644 {root}/locked.js"))
        t |> success(rmdir_rec("{root}"))
        t |> skip("this platform or user reads a file whose permission bits say no")
        return
    }
    gate_reset()
    let no_skipped_dirs : table<string>
    gate_web_third_party([root], no_skipped_dirs, {"allowed.example"})
    var inscope fs <- gate_findings()
    gate_reset()
    unsafe(system("chmod 644 {root}/locked.js"))
    t |> success(rmdir_rec("{root}"))
    t |> equal(1, length(fs), "an empty file is scanned and clean; an unreadable one is a finding, never a silent pass")
    t |> success(find(join(fs, "\n"), "locked.js: unreadable") >= 0, join(fs, "\n"))
}

[test(description = "a script with no end tag is scanned to the end of the file, as a browser runs it")]
def test_html_resource_urls_unclosed_script(t : T?) {
    let page = "<p>x</p>\n<script>fetch(\"https://open.example/x\");\n"
    var inscope urls <- html_resource_urls(page)
    t |> equal(1, length(urls), "a script with no end tag runs to end of file in a browser, so it is scanned to end of file")
    t |> equal("open.example", url_host(urls[0]))
}

[test(description = "shell_cp_sources lists every source of each cp into the site tree, dropping flags and quotes and skipping other destinations")]
def test_shell_cp_sources(t : T?) {
    let sh = "set -eux\ncp -r web/examples/ui/src/* _site/playground/\ncp \"web/output64/examples/$g/$g.html\" \"_site/examples/$g/\"\ncp -r site/playground/samples _site/playground/samples 2>/dev/null || true\ncp web/a.js web/b.js _site/x/\ncp web/elsewhere.js build/out/\n"
    var inscope srcs <- shell_cp_sources(sh, "_site/")
    t |> equal(5, length(srcs), "flags dropped, quotes removed, a shell operator ends the argument list, a non-site destination is skipped")
    t |> equal("web/examples/ui/src/*", srcs[0])
    t |> equal("web/output64/examples/$g/$g.html", srcs[1])
    t |> equal("site/playground/samples", srcs[2])
    t |> equal("web/a.js", srcs[3])
    t |> equal("web/b.js", srcs[4], "every source of a multi-source cp")
}

[test(description = "cmake_copy_sources lists every source of each copy command whose destination carries the marker and skips the rest")]
def test_cmake_copy_sources(t : T?) {
    let cm = "add_custom_target(stage ALL\n    COMMAND $\{CMAKE_COMMAND} -E copy_directory\n        $\{CMAKE_CURRENT_SOURCE_DIR\}/examples/ui/src\n        $\{SITE_PLAYGROUND_DIR\}\n    COMMAND $\{CMAKE_COMMAND} -E copy\n        $\{DAS_WEB_OUTPUT_DIR\}/a.js\n        $\{DAS_WEB_OUTPUT_DIR\}/a.wasm\n        $\{SITE_FILES_WASM_DIR\}/\n    COMMAND $\{CMAKE_COMMAND} -E copy_directory\n        $\{CMAKE_CURRENT_SOURCE_DIR\}/examples/ui\n        $\{DAS_WEB_OUTPUT_DIR\}\n    COMMENT \"stage\"\n)\n"
    var inscope srcs <- cmake_copy_sources(cm, "SITE_")
    t |> equal(3, length(srcs), "a copy whose destination lacks the marker is skipped")
    t |> equal("$\{CMAKE_CURRENT_SOURCE_DIR\}/examples/ui/src", srcs[0])
    t |> equal("$\{DAS_WEB_OUTPUT_DIR\}/a.js", srcs[1])
    t |> equal("$\{DAS_WEB_OUTPUT_DIR\}/a.wasm", srcs[2], "every source of a multi-source copy")
}

[test(description = "the web third-party gate scans an .assets.json sidecar entry by entry and leaves other json files alone")]
def test_gate_web_third_party_assets_json(t : T?) {
    let dir_r = create_temp_directory_result("review_gate_assets")
    t |> success(dir_r is value, "temp fixture directory created")
    if (!(dir_r is value)) {
        return
    }
    let root = unsafe(dir_r.value)
    t |> success(fwrite("{root}/demo.das.assets.json", "[\"tutorials/_assets/cat/cat.obj\",\n \"https://cdn.example/tex.jpg\"]\n"))
    t |> success(fwrite("{root}/records.json", "[\{\"link\": \"https://tracker.example/not-a-load\"\}]\n"))
    gate_reset()
    let no_skipped_dirs : table<string>
    gate_web_third_party([root], no_skipped_dirs, {"allowed.example"})
    var inscope fs <- gate_findings()
    gate_reset()
    t |> success(rmdir_rec("{root}"))
    t |> equal(1, length(fs), "an .assets.json sidecar is scanned - every entry is a fetch; any other .json is not")
    t |> success(find(join(fs, "\n"), "demo.das.assets.json:2: reaches cdn.example") >= 0, join(fs, "\n"))
}

[test(description = "the home-path gate reports unix and drive home directories by line and passes a path already spelled with ~")]
def test_gate_home_paths(t : T?) {
    let fixture_r = create_temp_file_result("review_gate_home", ".json")
    t |> success(fixture_r is value, "temp fixture file created")
    if (!(fixture_r is value)) {
        return
    }
    let fixture = unsafe(fixture_r.value)
    t |> success(fwrite(fixture, "[\n \"cmd\": \"-m ~/models/x.gguf\",\n \"env\": \"D=/Users/ci/models\",\n \"bin\": \"C:\\\\Users\\\\ci\\\\x.exe\"\n]\n"))
    gate_reset()
    gate_home_paths(fixture)
    var inscope fs <- gate_findings()
    gate_reset()
    t |> success(remove(fixture))
    t |> equal(2, length(fs), "a line already spelled ~ is clean; a unix home and a drive home each report")
    t |> success(find(fs[0], ":3: names a home directory") >= 0, fs[0])
    t |> success(find(fs[1], ":4: names a home directory") >= 0, fs[1])
}

[test(description = "prefixed_tokens collects whole tokens with the prefix, including double-dash modifiers, and skips glued prefixes and bare prefixes in prose")]
def test_prefixed_tokens(t : T?) {
    let text = "<tr class=\"dl-row dl-row--noted\">.dl-table--bench tbody tr.dl-row--flat \{ \} var x = 'dl-win'; model-dl-x; the dl-* names"
    var inscope toks <- prefixed_tokens(text, "dl-")
    t |> equal(5, length(toks), "a prefix glued to a longer token (model-dl-x) and the bare prefix in prose (dl-*) are not tokens")
    t |> success(key_exists(toks, "dl-row"))
    t |> success(key_exists(toks, "dl-row--noted"), "a double-dash modifier is one token")
    t |> success(key_exists(toks, "dl-table--bench"))
    t |> success(key_exists(toks, "dl-row--flat"))
    t |> success(key_exists(toks, "dl-win"))
}

[test(description = "markdown_table_rows returns a section's table rows as cells, dropping the alignment row and backticks, and nothing for an absent section")]
def test_markdown_table_rows(t : T?) {
    let md = "# title\n\n## INTERP\n\nprose\n\n| Benchmark | A (m1) | B (m2) |\n|---|---:|---:|\n| `fam_one` | 1.5 | - |\n| `fam_two` | 2.0 | 3.5 |\n\ntrailing prose\n\n## JIT\n\n| Benchmark | A (m1) |\n|---|---:|\n| `fam_one` | 0.5 |\n"
    var inscope rows <- markdown_table_rows(md, "INTERP")
    t |> equal(3, length(rows), "header plus two body rows; the alignment row is dropped")
    let header = join(rows[0], "|")
    let first = join(rows[1], "|")
    let second = join(rows[2], "|")
    t |> equal("Benchmark|A (m1)|B (m2)", header)
    t |> equal("fam_one|1.5|-", first, "backticks removed")
    t |> equal("fam_two|2.0|3.5", second)
    var inscope jit <- markdown_table_rows(md, "JIT")
    t |> equal(2, length(jit), "a second section has its own table")
    t |> equal("fam_one|0.5", join(jit[1], "|"))
    var inscope none <- markdown_table_rows(md, "ABSENT")
    t |> equal(0, length(none))
}

[test(description = "html_ids collects bare id attributes only, not data-id or look-alike attributes")]
def test_html_ids(t : T?) {
    var inscope ids <- html_ids("<span id=\"dl-hero-x\">6</span> <div data-id=\"not-one\" uid=\"nor-this\"><b id=\"plain\">")
    t |> equal(2, length(ids), "only a bare id attribute counts")
    t |> success(key_exists(ids, "dl-hero-x"))
    t |> success(key_exists(ids, "plain"))
}

[test(description = "html_code_blocks returns blocks of the named class with entities decoded, the offset after the close tag and the opening tag")]
def test_html_code_blocks(t : T?) {
    let page = "<pre><code class=\"language-daslang\">if (a &lt; b &amp;&amp; c) \{ \}</code></pre>\n<a href=\"/playground/\">try</a>\n<code class=\"language-js\">x</code>\n<code class=\"language-daslang\" data-playground=\"none\">second</code>"
    var inscope blocks <- html_code_blocks(page, "language-daslang")
    t |> equal(2, length(blocks), "only blocks of the named class")
    t |> equal("if (a < b && c) \{ \}", blocks[0].source, "entities decoded")
    t |> success(find(slice(page, blocks[0].after), "playground") >= 0, "the offset lands after the block's close tag")
    t |> equal("second", blocks[1].source, "a block with an extra attribute is still a block")
    t |> success(find(blocks[1].tag, "data-playground=\"none\"") >= 0, "the opening tag is carried whole")
}

[test(description = "markdown_fences returns fences of the exact language tag with the offset after the closing fence")]
def test_markdown_fences(t : T?) {
    let md = "prose\n```das\nlet x = 1\n```\nmore\n```dasx\nnot this\n```\n```das\nlet y = 2\n```\n"
    var inscope fences <- markdown_fences(md, "das")
    t |> equal(2, length(fences), "a longer language tag is another language")
    t |> equal("let x = 1\n", fences[0].source)
    t |> equal("let y = 2\n", fences[1].source)
    t |> success(find(slice(md, fences[0].after), "more") >= 0, "the offset lands after the closing fence")
}

[test(description = "md_fenced_line marks a fence's opener, body and closer for backtick and tilde fences, keeps a longer fence open over a shorter run, and takes neither an inline backtick run nor an indented run for an opener")]
def test_md_fenced_line(t : T?) {
    var fence = ""
    for (line, fenced, i in ["prose", "```sh", "## in", "```", "after", "~~~", "x", "~~~",
            "````", "```", "still", "````", "```` a ```` b", "    ```", "end"],
            [false, true, true, true, false, true, true, true,
            true, true, true, true, false, false, false], count()) {
        t |> equal(md_fenced_line(line, fence), fenced, "line {i}: {line}")
    }
    t |> equal(fence, "", "every fence is closed at the end")
}

[test(description = "css_selector_tokens counts a class as defined only by a selector, including those nested in group at-rules, not by comments, values or descriptors")]
def test_css_selector_tokens(t : T?) {
    let sheet = "/* dl-ghost is only mentioned here */\n.dl-row, .dl-table--bench tbody tr.dl-row--flat \{ content: \"dl-value\"; \}\n@media (max-width: 600px) \{ .dl-narrow \{ color: red; \} @supports (gap: 1px) \{ .dl-gapped \{ gap: 1px; \} \} \}\n@font-face \{ font-family: dl-face; src: url(x.woff); \}\n@keyframes dl-spin \{ from \{ opacity: 0; \} to \{ opacity: 1; \} \}\n.dl-after \{ color: blue; \}\n"
    var inscope defined <- css_selector_tokens(sheet, "dl-")
    t |> equal(6, length(defined), "a comment mention, a property value and a descriptor inside @font-face define nothing; a selector under @media or @supports does")
    t |> success(key_exists(defined, "dl-row"))
    t |> success(key_exists(defined, "dl-table--bench"))
    t |> success(key_exists(defined, "dl-row--flat"))
    t |> success(key_exists(defined, "dl-narrow"), "a rule nested in @media styles the narrow viewport")
    t |> success(key_exists(defined, "dl-gapped"), "nesting goes as deep as the group at-rules do")
    t |> success(key_exists(defined, "dl-after"), "the census resumes after a group at-rule closes")
    t |> success(!key_exists(defined, "dl-face"), "@font-face holds descriptors, not rules")
}

[test(description = "shell_cp_sources ends the argument list at a # comment, ignores a commented-out cp and keeps a quoted source with a space whole")]
def test_shell_cp_sources_comments_and_quotes(t : T?) {
    let sh = "cp web/a.js _site/   # a trailing comment names no destination\ncp \"web/my dir/b.js\" _site/x/\n# cp web/c.js _site/\n"
    var inscope srcs <- shell_cp_sources(sh, "_site/")
    t |> equal(2, length(srcs), "a # comment ends the argument list and a commented-out cp is no cp")
    t |> equal("web/a.js", srcs[0])
    t |> equal("web/my dir/b.js", srcs[1], "a quoted source with a space is one token")
}

[test(description = "the home-path gate reports an unreadable file as a finding instead of passing it")]
def test_gate_home_paths_unreadable_file(t : T?) {
    let fixture_r = create_temp_file_result("review_gate_home_locked", ".json")
    t |> success(fixture_r is value, "temp fixture file created")
    if (!(fixture_r is value)) {
        return
    }
    let fixture = unsafe(fixture_r.value)
    t |> success(fwrite(fixture, "\{\"cmd\": \"-m /Users/ci/x\"\}\n"))
    unsafe(system("chmod 000 {fixture}"))
    if (!empty(fread(fixture))) {
        unsafe(system("chmod 644 {fixture}"))
        t |> success(remove(fixture))
        t |> skip("this platform or user reads a file whose permission bits say no")
        return
    }
    gate_reset()
    gate_home_paths(fixture)
    var inscope fs <- gate_findings()
    gate_reset()
    unsafe(system("chmod 644 {fixture}"))
    t |> success(remove(fixture))
    t |> equal(1, length(fs), "a file the gate could not read is a finding, never a pass")
    t |> success(find(fs[0], "unreadable") >= 0, fs[0])
}

[test(description = "the home-path gate reports a path that does not exist as a finding instead of passing it")]
def test_gate_home_paths_missing_file(t : T?) {
    gate_reset()
    gate_home_paths("/nonexistent/review_gate_probe/records.json")
    var inscope fs <- gate_findings()
    gate_reset()
    t |> equal(1, length(fs), "a path that does not exist is a finding, never a pass")
    t |> success(find(fs[0], "missing or unreadable") >= 0, fs[0])
}

[test(description = "doctest_case_names reads the quoted name of every TEST_CASE, TEST_CASE_FIXTURE and SCENARIO line with its line number, and nothing from other lines")]
def test_doctest_case_names(t : T?) {
    let text = ("#include <doctest/doctest.h>\n" +
        "TEST_CASE(\"first, plain\") \{\n" +
        "    int x = 0; const char * s = \"body; text\";\n" +
        "\}\n" +
        "TEST_CASE_FIXTURE(Fx, \"second; split\") \{\}\n" +
        "SCENARIO (\"third\") \{\}\n" +
        "TEST_CASE(bare)\n")
    var inscope cases <- doctest_case_names(text)
    t |> equal(length(cases), 3)
    return if (length(cases) != 3)
    t |> equal(cases[0].name, "first, plain")
    t |> equal(cases[0].line, 2)
    t |> equal(cases[1].name, "second; split")
    t |> equal(cases[1].line, 5)
    t |> equal(cases[2].name, "third")
    t |> equal(cases[2].line, 6)
}
