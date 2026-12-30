options gen2

require dastest/testing_boost public
require ../text_lines.das
require ../arch_citations.das
require ../parallel_workers.das
require ../cmake_cache.das
require ../verified_download.das
require ../disk_room.das
require ../verify_pool.das
require _gzip_fixture
require daslib/fio
require daslib/strings_boost
require strings

[test(description = "non_empty_lines keeps the non-blank lines of a text")]
def test_non_empty_lines(t : T?) {
    t |> equal(non_empty_lines("a.txt\r\nb/c.txt\n"), ["a.txt", "b/c.txt"],
        "CR and the trailing newline dropped")
    t |> equal(length(non_empty_lines("")), 0, "empty output is no lines")
    t |> equal(length(non_empty_lines("\n\r\n   \n")), 0, "blank and whitespace-only lines dropped")
}

[test(description = "cmake_cache_value reads an entry of any type, a CRLF line end included, and answers empty for a missing entry or a longer name")]
def test_cmake_cache_value(t : T?) {
    let cache_text = ("CMAKE_GENERATOR_INSTANCE:INTERNAL=C:/VS\n" +
        "CMAKE_GENERATOR:INTERNAL=Ninja Multi-Config\r\n" +
        "DAS_HOST:UNINITIALIZED=C:/sdk/bin/daslang.exe\nBROKEN:BOOL\n")
    t |> equal(cmake_cache_value(cache_text, "CMAKE_GENERATOR"), "Ninja Multi-Config",
        "the entry, not the longer name before it")
    t |> equal(cmake_cache_value(cache_text, "DAS_HOST"), "C:/sdk/bin/daslang.exe",
        "an entry of another type")
    t |> equal(cmake_cache_value(cache_text, "DAS_OTHER"), "", "no such entry")
    t |> equal(cmake_cache_value(cache_text, "BROKEN"), "", "a line with no value")
    t |> equal(cmake_cache_value("", "CMAKE_GENERATOR"), "", "an empty cache")
}

[test(description = "cmake_build_generator reads the generator a build directory was configured with, answers empty without a cache, and only the multi-config generators are told apart")]
def test_cmake_build_generator(t : T?) {
    var err : string
    let build_dir = create_temp_directory("das_cmake_cache", err)
    if (empty(build_dir)) {
        t |> failure("create_temp_directory: {err}")
        return
    }
    t |> equal(cmake_build_generator(build_dir), "", "a directory with no cache")
    fwrite(path_join(build_dir, "CMakeCache.txt"),
        "CMAKE_BUILD_TYPE:STRING=Release\nCMAKE_GENERATOR:INTERNAL=Visual Studio 18 2026\n")
    t |> equal(cmake_build_generator(build_dir), "Visual Studio 18 2026", "the cache's generator")
    for (multi in ["Visual Studio 18 2026", "Xcode", "Ninja Multi-Config"]) {
        t |> success(is_multi_config_generator(multi), "{multi} builds a folder per configuration")
    }
    for (single in ["Ninja", "Unix Makefiles", ""]) {
        t |> success(!is_multi_config_generator(single), "'{single}' builds one configuration")
    }
    remove(path_join(build_dir, "CMakeCache.txt"))
    rmdir(build_dir)
}

[test(description = "split_trimmed splits a text on a separator and trims each piece")]
def test_split_trimmed(t : T?) {
    t |> equal(split_trimmed(" a.bin, ,b.gguf ,", ","), ["a.bin", "b.gguf"],
        "pieces stripped, empty ones dropped, in order")
    t |> equal(length(split_trimmed("", ",")), 0, "an empty text is no pieces")
    t |> equal(split_trimmed("x", ","), ["x"], "no separator is one piece")
}

[test(description = "run_chunk_workers runs every argv as a child at once and returns each one's exit code, output and wall seconds in input order")]
def test_run_chunk_workers(t : T?) {
    var err : string
    let tmp = create_temp_directory("das_chunk_workers", err)
    if (empty(tmp)) {
        t |> failure("create_temp_directory: {err}")
        return
    }
    let script = path_join(tmp, "child.das")
    let body = ("options gen2\nrequire strings\n[export]\ndef main() : int \{\n"
        + "    let args <- get_command_line_arguments()\n"
        + "    let last = args[length(args) - 1]\n"
        + "    print(\"child \{last\}\\n\")\n    return to_int(last)\n\}\n")
    fwrite(script, body)
    let exe = get_command_line_arguments()[0]
    let runs <- run_chunk_workers([[exe, script, "--", "0"], [exe, script, "--", "3"]])
    t |> equal(length(runs), 2, "one result an argv")
    t |> equal(runs[0].exit_code, 0, "the first child's exit code")
    t |> equal(runs[1].exit_code, 3, "the second child's, in input order")
    t |> success(find(runs[0].stdout, "child 0") >= 0, "the first child's output")
    t |> success(find(runs[1].stdout, "child 3") >= 0, "the second child's output")
    let timed = runs[0].seconds > 0.0 && runs[1].seconds > 0.0
    t |> success(timed, "each child's wall time is measured")
    rmdir_rec(tmp, err)
}

//! a local path as the file:// url curl reads on every platform:
//! forward slashes, a drive letter after a third slash, a space
//! (a Windows profile folder holds one) and a percent sign escaped
def private file_url(path : string) : string {
    let p = replace(replace(replace(path, "\\", "/"), "%", "%25"), " ", "%20")
    return p |> starts_with("/") ? "file://{p}" : "file:///{p}"
}

[test(description = "The download rail fetches a file:// source into place at its pinned size and sha256 with the file_identity sidecar beside it and no partial left, refuses bytes off the pin and removes them, keeps a short partial for the resume, and reads curl's HTTP status off its output", timeout = 1200)]
def test_fetch_download_offline(t : T?) {
    let dir = path_join(test_temp_dir(), "das_fetch_offline")
    var why : string
    rmdir_rec(dir, why)
    mkdir_rec(dir)
    let src = path_join(dir, "src.bin")
    fopen(src, "wb") $(f) {
        f |> fwrite("the pinned bytes of a small model file")
    }
    let bytes = int64(stat(src).size)
    let sha = file_sha256(src)
    t |> equal(length(sha), 64, "the OS tool hashes the source")
    let dest = path_join(dir, "got.gguf")
    var verified = 0
    let got = verified_download(file_url(src), "{dest}.partial", dest, "{dest}.sha", sha, bytes) $ {
        verified++
    }
    t |> equal(got.end, DownloadEnd.done, "the pinned source lands")
    t |> equal(verified, 1, "the verify hook ran once")
    t |> equal(int64(stat(dest).size), bytes, "at its size")
    t |> success(!stat("{dest}.partial").is_valid, "no partial file is left")
    let side = fread("{dest}.sha")
    t |> success(side |> starts_with("{sha}\t") && length(split(side, "\t")) == 3,
        "the sidecar is `<sha>\\t<size>\\t<mtime>`: {side}")
    let off = path_join(dir, "off.gguf")
    let wrong = verified_download(file_url(src), "{off}.partial", off, "{off}.sha",
        "00{slice(sha, 2)}", bytes) $ {
        pass
    }
    t |> equal(wrong.end, DownloadEnd.sha_mismatch, "bytes off the pin are refused")
    t |> equal(wrong.have_sha, sha, "naming the hash they carry")
    t |> success(!stat(off).is_valid && !stat("{off}.partial").is_valid, "and removed")
    let short = path_join(dir, "short.gguf")
    let cut = verified_download(file_url(src), "{short}.partial", short, "{short}.sha",
        sha, bytes + 10l) $ {
        pass
    }
    t |> equal(cut.end, DownloadEnd.incomplete, "a size off the pin is incomplete")
    t |> equal(cut.have_bytes, bytes, "naming what arrived")
    t |> success(stat("{short}.partial").is_valid, "the partial stays for the resume")
    t |> equal(download_http_status("body\nDOWNLOAD-HTTP 403\n"), 403,
        "the status curl writes after the body")
    t |> equal(download_http_status("curl: (6) Could not resolve host"), 0,
        "no status where curl wrote none")
    rmdir_rec(dir, why)
}

typedef GzFixture = tuple<dir : string; src : string; sha : string; bytes : int64>

//! the gzipped rail's fixture in the test's scratch folder `name`: a
//! 5000-byte file's .gz as `src.bin.gz`, a whole copy of it as the
//! partial `again.bin.partial.gz`, the .gz cut inside its trailer as
//! `cut.bin.gz` and with its magic byte broken as `bad.bin.gz`; the
//! folder, the source, and the file's sha256 and size
def private gz_fixture(name : string) : GzFixture {
    let dir = path_join(test_temp_dir(), name)
    var why : string
    rmdir_rec(dir, why)
    mkdir_rec(dir)
    let raw <- [for (i in range(5000)); uint8(i * 7 % 251)]
    let raw_path = path_join(dir, "raw.bin")
    write_fixture_bytes(raw_path, raw)
    var packed <- gzip_stored(raw)
    let src = path_join(dir, "src.bin.gz")
    write_fixture_bytes(src, packed)
    write_fixture_bytes(path_join(dir, "again.bin.partial.gz"), packed)
    write_fixture_bytes(path_join(dir, "cut.bin.gz"),
        [for (b, i in packed, count()); b; where i < length(packed) - 6])
    packed[0] = 0u8
    write_fixture_bytes(path_join(dir, "bad.bin.gz"), packed)
    return (dir = dir, src = src, sha = file_sha256(raw_path), bytes = long_length(raw))
}

//! the gzipped rail over the file:// source `<dir>/<name>.bin.gz`,
//! which does not unpack: `bad_gzip`, the tool's words, and no file
//! left
def private bad_gz_case(t : T?; dir, name : string; sha : string; bytes : int64) {
    let from = path_join(dir, "{name}.bin.gz")
    let dest = path_join(dir, "{name}.bin")
    let got = verified_gz_download(file_url(from), "{dest}.partial.gz", dest, "{dest}.sha", sha,
        bytes) $ {
        pass
    }
    t |> equal(got.end, DownloadEnd.bad_gzip, "the {name} .gz does not unpack")
    t |> success(!empty(got.unpack_said), "the tool says why: {got.unpack_said}")
    t |> success(!stat(dest).is_valid && !stat("{dest}.partial.gz").is_valid
        && !stat("{dest}.partial").is_valid, "nothing left of the {name} one")
}

[test(description = "The gzipped download rail fetches a file:// .gz and accepts what it unpacks to at the pinned size and sha256 with its sidecar, no .gz and no unpacked partial left; a whole .gz partial met again unpacks over a stale unpacked one; an unpacked size or sha256 off the pin ends by name with every file removed", timeout = 1200)]
def test_gz_download_offline(t : T?) {
    let fx = gz_fixture("das_fetch_gz")
    t |> run("a .gz unpacks into place at the unpacked file's pins") @(t : T?) {
        let dest = path_join(fx.dir, "got.bin")
        var verified = 0
        let got = verified_gz_download(file_url(fx.src), "{dest}.partial.gz", dest, "{dest}.sha",
            fx.sha, fx.bytes) $ {
            verified++
        }
        t |> equal(got.end, DownloadEnd.done, "the unpacked file lands: {got.unpack_said}")
        t |> equal(verified, 1, "the verify hook ran once")
        t |> equal(file_sha256(dest), fx.sha, "at the unpacked file's sha256")
        t |> success(fread("{dest}.sha") |> starts_with("{fx.sha}\t"),
            "its sidecar names that sha256")
        t |> success(!stat("{dest}.partial.gz").is_valid && !stat("{dest}.partial").is_valid,
            "no .gz and no unpacked partial left")
    }
    t |> run("a whole .gz partial met again unpacks over a stale unpacked one") @(t : T?) {
        let dest = path_join(fx.dir, "again.bin")
        write_fixture_bytes("{dest}.partial", [for (i in range(9000)); uint8(i % 7)])
        let got = verified_gz_download(file_url(fx.src), "{dest}.partial.gz", dest, "{dest}.sha",
            fx.sha, fx.bytes) $ {
            pass
        }
        t |> equal(got.end, DownloadEnd.done, "the whole partial unpacks: {got.unpack_said}")
        t |> equal(file_sha256(dest), fx.sha, "at the pinned sha256")
    }
    t |> run("an unpacked size off the pin ends by name, every file removed") @(t : T?) {
        let dest = path_join(fx.dir, "long.bin")
        let got = verified_gz_download(file_url(fx.src), "{dest}.partial.gz", dest, "{dest}.sha",
            fx.sha, fx.bytes + 1l) $ {
            pass
        }
        t |> equal(got.end, DownloadEnd.unpacked_size, "the size off the pin")
        t |> equal(got.have_bytes, fx.bytes, "naming what it unpacked to")
        t |> success(!stat(dest).is_valid && !stat("{dest}.partial.gz").is_valid
            && !stat("{dest}.partial").is_valid, "nothing left")
    }
    t |> run("an unpacked sha256 off the pin ends by name, every file removed") @(t : T?) {
        let dest = path_join(fx.dir, "off.bin")
        let got = verified_gz_download(file_url(fx.src), "{dest}.partial.gz", dest, "{dest}.sha",
            "00{slice(fx.sha, 2)}", fx.bytes) $ {
            pass
        }
        t |> equal(got.end, DownloadEnd.sha_mismatch, "the hash off the pin")
        t |> equal(got.have_sha, fx.sha, "naming the hash it carries")
        t |> success(!stat(dest).is_valid && !stat("{dest}.partial.gz").is_valid
            && !stat("{dest}.partial").is_valid, "nothing left")
    }
    var why : string
    rmdir_rec(fx.dir, why)
}

[test(description = "The gzipped download rail ends a corrupt or cut .gz by name with the tool's words and every file removed, a source that does not answer as incomplete, and with no unpack tool on the box fetches nothing; curl's transfer of a .gz is whole on a clean exit under no HTTP error, or on HTTP 416", timeout = 1200)]
def test_gz_download_refusals(t : T?) {
    let fx = gz_fixture("das_fetch_gz_refusals")
    t |> run("a corrupt .gz ends by name, every file removed") @(t : T?) {
        bad_gz_case(t, fx.dir, "bad", fx.sha, fx.bytes)
    }
    t |> run("a cut .gz ends by name, every file removed") @(t : T?) {
        bad_gz_case(t, fx.dir, "cut", fx.sha, fx.bytes)
    }
    t |> run("a source that does not answer is incomplete") @(t : T?) {
        let dest = path_join(fx.dir, "gone.bin")
        let got = verified_gz_download(file_url(path_join(fx.dir, "no-such.bin.gz")),
            "{dest}.partial.gz", dest, "{dest}.sha", fx.sha, fx.bytes) $ {
            pass
        }
        t |> equal(got.end, DownloadEnd.incomplete, "nothing whole arrived")
    }
    t |> run("with no unpack tool on the box nothing is fetched") @(t : T?) {
        let dest = path_join(fx.dir, "notool.bin")
        var got : DownloadOutcome
        with_env_variables([(name = "PATH", value = "")]) {
            got = verified_gz_download(file_url(fx.src), "{dest}.partial.gz", dest, "{dest}.sha",
                fx.sha, fx.bytes) $ {
                pass
            }
        }
        t |> equal(got.end, DownloadEnd.no_gunzip, "{gunzip_tool()} is not on the emptied PATH")
        t |> success(!stat("{dest}.partial.gz").is_valid, "and nothing was downloaded")
    }
    t |> run("a .gz transfer is whole on a clean exit with no HTTP error, or on 416") @(t : T?) {
        t |> success(gz_transfer_whole(0, 0), "a file:// source, curl clean")
        t |> success(gz_transfer_whole(0, 200) && gz_transfer_whole(0, 206),
            "a clean transfer and a clean resume")
        t |> success(gz_transfer_whole(0, 416) && gz_transfer_whole(33, 416),
            "a range past the end: the partial is whole")
        t |> success(!gz_transfer_whole(0, 404), "an HTTP error's body is no .gz")
        t |> success(!gz_transfer_whole(18, 206), "a transfer cut short")
    }
    var why : string
    rmdir_rec(fx.dir, why)
}

[test(description = "space_refusal refuses bytes plus headroom past the free room by how much, in GB to a decimal, and refuses nothing where they fit exactly or the room is unread")]
def test_space_refusal(t : T?) {
    let gb = 1000000000l
    t |> equal(space_refusal("the plan", "under /m", "5.0 GB of files", "free it",
        5l * gb, gb, 6l * gb), "", "the bytes and the headroom fit exactly")
    t |> equal(space_refusal("the plan", "under /m", "5.0 GB of files", "free it",
        5l * gb, gb, -1l), "", "an unread room refuses nothing")
    t |> equal(space_refusal("the plan", "under /m", "5.0 GB of files", "free it",
        5l * gb, gb, 5l * gb),
        ("the plan needs 6.0 GB under /m (5.0 GB of files, 1.0 GB to spare)"
            + " and 5.0 GB is free: 1.0 GB short - free it"), "short by the headroom")
    t |> equal(gb_text(1500000000l), "1.5", "GB of 10^9 bytes, one decimal")
}

[test(description = "an empty verify set says which empty it is: nothing changed, or every changed file was left out, with the count and the kinds left out")]
def test_ast_verify_empty_detail(t : T?) {
    t |> equal(ast_verify_empty_detail(0, "origin/master"),
        "no .das files changed vs origin/master", "nothing changed")
    let left_out = ast_verify_empty_detail(2, "origin/master")
    t |> success(left_out |> starts_with("2 changed .das left out vs origin/master"),
        "the count of files the filter dropped: {left_out}")
    t |> success(find(left_out, "dasllama") >= 0, "... and the kinds it drops")
    t |> success(find(left_out, "no .das files changed") < 0,
        "control: a filtered set never reads as an unchanged tree")
}

[test(description = "cpp_citer_roots names src, include and each module's src with one separator, under a root written with or without its own")]
def test_cpp_citer_roots(t : T?) {
    t |> equal(in_folder("D:/", "src"), "D:/src")
    t |> equal(in_folder("/", "src"), "/src")
    t |> equal(in_folder("a/b", "src"), "a/b/src")
    var terr = ""
    let made = create_temp_directory("das_citers_", terr)
    t |> success(!empty(made), "temp dir created: {terr}")
    return if (empty(made))
    let root = to_generic_path(made)
    for (folder in ["src", "include", "modules/one/src", "modules/two"]) {
        t |> success(mkdir_rec(path_join(root, folder)), folder)
    }
    let expected = ["{root}/src", "{root}/include", "{root}/modules/one/src"]
    t |> equal(cpp_citer_roots(root), expected)
    t |> equal(cpp_citer_roots("{root}/"), expected)
    t |> success(rmdir_rec(made))
}
