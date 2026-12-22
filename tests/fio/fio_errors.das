options gen2
require dastest/testing_boost public

require daslib/fio
require strings

// ---- path manipulation (correctness, no error reporting) ----

[test(description = "extension returns the extension with its dot, null when absent, and the last of a double extension")]
def test_extension(t : T?) {
    t |> run("returns extension with dot") @(t : T?) {
        t |> equal(extension("foo.txt"), ".txt")
    }
    t |> run("returns null for no extension") @(t : T?) {
        t |> success(empty(extension("foo")))
    }
    t |> run("handles double extension") @(t : T?) {
        t |> equal(extension("archive.tar.gz"), ".gz")
    }
}

[test(description = "stem returns the file name without its extension")]
def test_stem(t : T?) {
    t |> run("returns stem") @(t : T?) {
        t |> equal(stem("foo.txt"), "foo")
    }
    t |> run("returns stem without extension") @(t : T?) {
        t |> equal(stem("bar"), "bar")
    }
}

[test(description = "replace_extension swaps an extension or adds one to a file without any")]
def test_replace_extension(t : T?) {
    t |> run("replaces extension") @(t : T?) {
        t |> equal(replace_extension("foo.txt", ".md"), "foo.md")
    }
    t |> run("adds extension to file without one") @(t : T?) {
        t |> equal(replace_extension("foo", ".md"), "foo.md")
    }
}

[test(description = "path_join joins two components")]
def test_path_join(t : T?) {
    t |> run("joins two components") @(t : T?) {
        let joined = path_join("a", "b")
        // Windows uses backslash, Unix uses forward slash
        t |> success(joined == "a/b" || joined == "a\\b", "expected a/b or a\\b, got {joined}")
    }
}

[test(description = "normalize collapses dot-dot components")]
def test_normalize(t : T?) {
    t |> run("normalizes dot-dot") @(t : T?) {
        let n = normalize("a/b/../c")
        t |> success(n == "a/c" || n == "a\\c", "expected a/c or a\\c, got {n}")
    }
}

[test(description = "is_absolute is false for a relative path")]
def test_is_absolute(t : T?) {
    t |> run("relative path is not absolute") @(t : T?) {
        t |> success(!is_absolute("foo/bar"))
    }
}

[test(description = "dir_name keeps the separator of a root directory and drops any other trailing one")]
def test_dir_name(t : T?) {
    t |> run("a relative path") @(t : T?) {
        t |> equal(dir_name("a/b"), "a")
        t |> equal(dir_name("a/b/c"), "a/b")
    }
    t |> run("a path under the root") @(t : T?) {
        t |> equal(dir_name("/a/b"), "/a")
        t |> equal(dir_name("/a"), "/")
        t |> equal(dir_name("/"), "/")
        t |> equal(to_generic_path(path_join(dir_name("/a"), "b")), "/b")
    }
    if (get_platform_name() == "windows") {
        t |> run("a path under a Windows root") @(t : T?) {
            t |> equal(dir_name("D:\\a\\b"), "D:\\a")
            t |> equal(dir_name("D:\\a"), "D:\\")
            t |> equal(dir_name("D:/a"), "D:/")
            t |> equal(dir_name("D:\\"), "D:\\")
            t |> equal(dir_name("\\a"), "\\")
        }
        t |> run("a drive-relative path names no root") @(t : T?) {
            t |> equal(dir_name("D:a"), "D:")
            t |> equal(dir_name("D:a\\b"), "D:a")
        }
    }
    t |> run("climbing from the working directory ends at an absolute root") @(t : T?) {
        var dir = getcwd()
        for (_ in range(64)) {
            dir = dir_name(dir)
        }
        t |> success(is_absolute(dir), dir)
        t |> equal(dir_name(dir), dir)
    }
}

[test(description = "parent returns the parent directory")]
def test_parent(t : T?) {
    t |> run("returns parent directory") @(t : T?) {
        let p = parent("a/b/c")
        t |> success(p == "a/b" || p == "a\\b", "expected a/b or a\\b, got {p}")
    }
}

// ---- filesystem functions with error reporting ----

[test(description = "file_size reports an error for a missing file and a valid size for an existing one")]
def test_file_size_error(t : T?) {
    t |> run("reports error for missing file") @(t : T?) {
        var error : string
        let sz = file_size("_no_such_file_99999.xyz", error)
        t |> equal(sz, -1l)
        t |> success(!empty(error), "error should be non-empty")
    }
    t |> run("returns valid size for existing file") @(t : T?) {
        var error : string
        let sz = file_size("{get_das_root()}/tests/fio/fio_errors.das", error)
        t |> success(sz > 0l, "size should be positive")
        t |> success(empty(error), "error should be empty, got: {error}")
    }
}

[test(description = "copy_file reports an error for a missing source")]
def test_copy_file_error(t : T?) {
    t |> run("reports error for missing source") @(t : T?) {
        var error : string
        let ok = copy_file("_no_such_source_99999.xyz", "_dest.xyz", false, error)
        t |> success(!ok, "copy_file should fail")
        t |> success(!empty(error), "error should be non-empty")
    }
}

[test(description = "equivalent reports an error for a missing file")]
def test_equivalent_error(t : T?) {
    t |> run("reports error for missing file") @(t : T?) {
        var error : string
        let ok = equivalent("_no_such_a_99999.xyz", "_no_such_b_99999.xyz", error)
        t |> success(!ok, "equivalent should fail")
        t |> success(!empty(error), "error should be non-empty")
    }
}

[test(description = "disk_space reports an error for a bad path")]
def test_disk_space_error(t : T?) {
    t |> run("reports error for bad path") @(t : T?) {
        var error : string
        disk_space("Z:\\no_such_drive_99999", error)
        t |> success(!empty(error), "error should be non-empty")
    }
}

[test(description = "remove reports an error for a missing file")]
def test_remove_error(t : T?) {
    t |> run("reports error for missing file") @(t : T?) {
        var error : string
        let ok = remove("_no_such_file_to_remove_99999.xyz", error)
        t |> success(!ok, "remove should fail")
        t |> success(!empty(error), "error should be non-empty")
    }
}

[test(description = "mkdir reports an error for an invalid path")]
def test_mkdir_error(t : T?) {
    t |> run("reports error for invalid path") @(t : T?) {
        var error : string
        let ok = mkdir("_no_such_parent_99999/child/deep", error)
        t |> success(!ok, "mkdir should fail")
        t |> success(!empty(error), "error should be non-empty")
    }
}

[test(description = "mkdir_rec creates every missing level, accepts an existing directory and an empty path, and its error overload reports a path under a file")]
def test_mkdir_rec(t : T?) {
    let root = test_temp_dir()
    t |> run("creates every missing level") @(t : T?) {
        let deep = path_join(root, "a/b/c")
        t |> success(mkdir_rec(deep), "mkdir_rec should create a/b/c")
        var st : FStat
        t |> success(stat(deep, st) && st.is_dir, "a/b/c should be a directory")
        t |> success(mkdir_rec(deep), "an existing directory is accepted")
        t |> success(mkdir_rec(""), "an empty path is accepted")
    }
    t |> run("the error overload names the failure") @(t : T?) {
        let blocker = path_join(root, "file.txt")
        fopen(blocker, "wb") $(f) {
            if (f != null) {
                f |> fwrite("x")
            }
        }
        var error : string
        let ok = mkdir_rec(path_join(blocker, "under"), error)
        t |> success(!ok, "a path under a file cannot be created")
        t |> success(!empty(error), "error should be non-empty")
    }
}

[test(description = "rmdir_rec succeeds for a missing directory")]
def test_rmdir_rec_error(t : T?) {
    t |> run("succeeds for missing directory") @(t : T?) {
        var error : string
        let ok = rmdir_rec("_no_such_dir_to_remove_99999", error)
        t |> success(ok, "rmdir_rec on non-existent path should succeed (remove_all semantics)")
        t |> success(empty(error), "error should be empty")
    }
}

[test(description = "rmdir_rec removes nothing for an empty path or a path ending in '.' or '..', in both of its forms")]
def test_rmdir_rec_refuses_dot_paths(t : T?) {
    // every refused path here names a temp directory, never the
    // working directory: a build without the refusal removes the temp
    // directory and fails the test, and nothing else
    var terr = ""
    let root = create_temp_directory("fio_rmdir_dot_", terr)
    assert(!empty(root), "temp dir created")
    let inner = path_join(root, "inner")
    let kept = path_join(root, "kept.txt")
    mkdir_rec(inner)
    fwrite(kept, "must survive")
    for (path in [path_join(root, "."), "{root}/./", path_join(inner, ".."), "{inner}/../", ""]) {
        let null_note = " - an empty das string, which reaches C++ as a null pointer"
        let how = empty(path) ? null_note : ""
        var error : string
        t |> success(!rmdir_rec(path, error), "'{path}' is refused{how}")
        let reasoned = starts_with(error, "rmdir_rec refuses '{path}': ")
        t |> success(reasoned, "... with a reason ({error})")
        t |> success(!rmdir_rec(path), "'{path}' is refused by the form with no error")
        let intact = stat(kept).is_reg && stat(inner).is_dir
        t |> success(intact, "... and nothing under the directory is gone")
    }
    var error : string
    t |> success(rmdir_rec(inner, error) && empty(error), "the directory's own name removes it")
    t |> success(rmdir_rec(root, error), "the temp directory goes by its own name")
}

[test(description = "rmdir_rec removes a symlink and leaves its target in place", timeout = 1200)]
def test_rmdir_rec_does_not_follow_symlinks(t : T?) {
    // `rm -rf`'s rule: a symlink is unlinked, never descended into. Following
    // one deletes whatever it points at, OUTSIDE the tree being removed —
    // which turns "clean up a directory someone else wrote" into arbitrary
    // deletion. Anything that removes an untrusted tree depends on this.
    var terr = ""
    let root = create_temp_directory("fio_rmdir_link_", terr)
    assert(!empty(root), "temp dir created")
    let keep_dir = path_join(root, "keep")
    let victim = path_join(keep_dir, "precious.txt")
    let doomed = path_join(root, "doomed")
    mkdir_rec(keep_dir)
    mkdir_rec(doomed)
    fwrite(victim, "must survive")
    let link = path_join(doomed, "link_to_keep")
    var out = ""
    let rc = unsafe(popen_argv(["ln", "-s", keep_dir, link], 30.0) $(f) {
        if (f != null) {
            out = fread(f)
        }
    })
    // Gate on what landed, not the exit code: Windows `ln` reports success
    // while copying, so an exit-code-only check would test nothing there.
    var lerr = ""
    if (rc != 0 || !is_symlink(link, lerr)) {
        print("skipping: this platform did not create a symlink\n")
        rmdir_rec(root)
        return
    }
    t |> run("the link is removed, its target is not") @(tt : T?) {
        var rerr = ""
        tt |> success(rmdir_rec(doomed, rerr), "the tree holding the link is removed")
        tt |> success(!stat(doomed).is_valid, "tree gone")
        tt |> success(stat(victim).is_valid, "the link target survived")
        tt |> equal(fread(victim), "must survive")
    }
    rmdir_rec(root)
}

[test(description = "relative reports no error for valid paths")]
def test_relative_error(t : T?) {
    t |> run("works for valid paths") @(t : T?) {
        var error : string
        let r = relative("{get_das_root()}/tests/fio/fio_errors.das", "{get_das_root()}/tests", error)
        t |> success(r == "fio/fio_errors.das" || r == "fio\\fio_errors.das", "expected fio/fio_errors.das, got {r}")
        t |> success(empty(error), "error should be empty, got: {error}")
    }
}

// ---- _result variant wrappers ----

[test(description = "file_size_result returns a value on success and an error on failure")]
def test_file_size_result(t : T?) {
    t |> run("success returns value") @(t : T?) {
        let r = file_size_result("{get_das_root()}/tests/fio/fio_errors.das")
        t |> success(r is value, "expected value variant")
        t |> success(unsafe(r.value) > 0l, "size should be positive")
    }
    t |> run("failure returns error") @(t : T?) {
        let r = file_size_result("_no_such_file_99999.xyz")
        t |> success(r is error, "expected error variant")
        t |> success(!empty(unsafe(r.error)), "error should be non-empty")
    }
}

[test(description = "equivalent_result returns an error on failure")]
def test_equivalent_result(t : T?) {
    t |> run("failure returns error") @(t : T?) {
        let r = equivalent_result("_no_such_a_99999.xyz", "_no_such_b_99999.xyz")
        t |> success(r is error, "expected error variant")
        t |> success(!empty(unsafe(r.error)), "error should be non-empty")
    }
}

[test(description = "copy_file_result returns an error on failure")]
def test_copy_file_result(t : T?) {
    t |> run("failure returns error") @(t : T?) {
        let r = copy_file_result("_no_such_source_99999.xyz", "_dest.xyz", false)
        t |> success(r is error, "expected error variant")
        t |> success(!empty(unsafe(r.error)), "error should be non-empty")
    }
}

[test(description = "temp_directory_result returns a value on success")]
def test_temp_directory_result(t : T?) {
    t |> run("success returns value") @(t : T?) {
        let r = temp_directory_result()
        t |> success(r is value, "expected value variant")
        t |> success(!empty(unsafe(r.value)), "temp directory should be non-empty")
    }
}

[test(description = "create_temp_file_result returns a value on success")]
def test_create_temp_file_result(t : T?) {
    t |> run("success returns value") @(t : T?) {
        let r = create_temp_file_result("dastest", ".tmp")
        t |> success(r is value, "expected value variant")
        let path = unsafe(r.value)
        t |> success(!empty(path), "path should be non-empty")
        t |> success(fexist(path), "file should exist")
        remove(path)
    }
}

[test(description = "create_temp_directory_result returns a value on success")]
def test_create_temp_directory_result(t : T?) {
    t |> run("success returns value") @(t : T?) {
        let r = create_temp_directory_result("dastest")
        t |> success(r is value, "expected value variant")
        let path = unsafe(r.value)
        t |> success(!empty(path), "path should be non-empty")
        t |> success(fexist(path), "directory should exist")
        rmdir(path)
    }
}

[test(description = "relative_result returns a value on success")]
def test_relative_result(t : T?) {
    t |> run("success returns value") @(t : T?) {
        let r = relative_result("{get_das_root()}/tests/fio/fio_errors.das", "{get_das_root()}/tests")
        t |> success(r is value, "expected value variant")
        let v = unsafe(r.value)
        t |> success(v == "fio/fio_errors.das" || v == "fio\\fio_errors.das", "expected fio/fio_errors.das, got {v}")
    }
}

[test(description = "remove_result returns an error on failure")]
def test_remove_result(t : T?) {
    t |> run("failure returns error") @(t : T?) {
        let r = remove_result("_no_such_file_to_remove_99999.xyz")
        t |> success(r is error, "expected error variant")
        t |> success(!empty(unsafe(r.error)), "error should be non-empty")
    }
}

[test(description = "mkdir_result returns an error on failure")]
def test_mkdir_result(t : T?) {
    t |> run("failure returns error") @(t : T?) {
        let r = mkdir_result("_no_such_parent_99999/child/deep")
        t |> success(r is error, "expected error variant")
        t |> success(!empty(unsafe(r.error)), "error should be non-empty")
    }
}

// ---- fopen mode validation ----

def expect_fopen_throws(t : T?; mode : string) {
    var threw = false
    try {
        let f = fopen("_fopen_bad_mode_test_99999.tmp", mode)
        if (f != null) {
            fclose(f)
        }
    } recover {
        threw = true
    }
    t |> success(threw, "fopen with mode '{mode}' should throw, not fail silently")
}

[test(description = "fopen throws on an empty, unknown or garbage mode and accepts a valid one")]
def test_fopen_invalid_mode(t : T?) {
    t |> run("empty mode throws") @(t : T?) {
        expect_fopen_throws(t, "")
    }
    t |> run("unknown first char throws") @(t : T?) {
        expect_fopen_throws(t, "q")
    }
    t |> run("unknown modifier throws") @(t : T?) {
        expect_fopen_throws(t, "rX")
    }
    t |> run("garbage mode throws") @(t : T?) {
        expect_fopen_throws(t, "zzz")
    }
    t |> run("valid mode does not throw") @(t : T?) {
        var threw = false
        try {
            let f = fopen("_no_such_file_for_fopen_test_99999.xyz", "rb")
            // missing file returns null, but must not throw
            if (f != null) {
                fclose(f)
            }
        } recover {
            threw = true
        }
        t |> success(!threw, "valid mode should not throw even when file is missing")
    }
}
