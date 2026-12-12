options gen2

require dastest/testing_boost public
require daslib/faker
require daslib/fuzzer
require daslib/strings_boost
require daslib/fio
require daslib/defer

let TOTAL_FUZZ_FILES = 100

def operator ==(a, b : array<uint8> implicit) {
    if (length(a) != length(b)) {
        return false
    }
    for (A, B in a, b) {
        if (A != B) {
            return false
        }
    }
    return true
}

[test(description = "fwrite and fread of an empty array are 0-byte no-ops and not out-of-bounds addresses")]
def test_empty_array_io(t : T?) {
    t |> run("fwrite/fread of an empty array is a 0-byte no-op, not an OOB addr") @(t : T?) {
        let fname = path_join(test_temp_dir(), "empty_array.bin")
        var none : array<int>
        var wrote = false
        fopen(fname, "wb") $(f) {
            if (f != null) {
                t |> equal(fwrite(f, none), 0)
                t |> equal(long_fwrite(f, none), 0l)
                wrote = true
            }
        }
        t |> success(wrote, "opened for write")
        var read_back = false
        fopen(fname, "rb") $(f) {
            if (f != null) {
                t |> equal(fread(f, none), 0)
                t |> equal(long_fread(f, none), 0l)
                read_back = true
            }
        }
        t |> success(read_back, "opened for read")
        t |> success(remove(fname))
        delete none
    }
}

[test(description = "stat reports the execute bit: a data file has none and an executable has it")]
def test_stat_is_exec(t : T?) {
    t |> run("stat reports the execute bit: a data file has none, an executable has it") @(t : T?) {
        let dir = test_temp_dir()
        let plain = path_join(dir, "exec_probe.txt")
        t |> success(fwrite(plain, "x"), "the probe file is written")
        let st_plain = stat(plain)
        t |> success(st_plain.is_valid && st_plain.is_reg && !st_plain.is_exec, "a data file is not executable")
        if (get_platform_name() == "windows") {
            let exe = path_join(dir, "exec_probe.exe")
            t |> success(fwrite(exe, "x"), "the .exe probe is written")
            t |> success(stat(exe).is_exec, "Windows: the .exe extension is the execute bit")
            t |> success(remove(exe))
        } else {
            var out = ""
            t |> equal(0, run_and_capture(["chmod", "755", plain], out, 10.0), "chmod runs")
            t |> success(stat(plain).is_exec, "chmod 755 sets the bit stat reports")
            t |> equal(0, run_and_capture(["chmod", "610", plain], out, 10.0), "chmod runs")
            t |> success(stat(plain).is_exec, "a group-only execute bit counts too")
            t |> equal(0, run_and_capture(["chmod", "600", plain], out, 10.0), "chmod runs")
            t |> success(!stat(plain).is_exec, "and no execute bit at all reads false")
            t |> success(stat(dir).is_exec && stat(dir).is_dir, "a directory carries the bit, so a program test pairs it with is_reg")
        }
        t |> success(remove(plain))
    }
}

[test(description = "fopen, fread and fmap survive fuzzed arguments without crashing")]
def test_fopen(t : T?) {
    t |> run("fuzz fopen") @@(t : T?) {
        var fake <- Faker()
        fuzz(TOTAL_FUZZ_FILES) {
            let fname = path_join(test_temp_dir(), fake |> any_file_name)
            var stat : FStat
            if (!stat(fname, stat) && !stat.is_valid) {
                var f = fopen(fname, "w")
                if (f != null) {
                    fclose(f)
                    var written = false
                    fopen(fname, "a") $(ff) {
                        fwrite(ff, "test")
                        written = true
                    }
                    t |> success(written)
                    t |> success(remove(fname))
                }
            }
        }
    }

    t |> run("fuzz fread") @@(t : T?) {
        var fake <- Faker()
        fuzz(TOTAL_FUZZ_FILES) {
            let fname = path_join(test_temp_dir(), fake |> any_file_name)
            var stat : FStat
            if (!stat(fname, stat) && !stat.is_valid) {
                fopen(fname, "wb") $(f) {
                    fwrite(f, "test")
                }
                fopen(fname, "rb") $(f) {
                    t |> equal(fread(f), "test")
                }
                t |> success(remove(fname))
            }
        }
    }

    t |> run("fuzz fmap") @@(t : T?) {
        var fake <- Faker()
        fuzz(TOTAL_FUZZ_FILES) {
            let fname = path_join(test_temp_dir(), fake |> any_file_name)
            var stat : FStat
            if (!stat(fname, stat) && !stat.is_valid) {
                fopen(fname, "wb") $(f) {
                    fwrite(f, "test")
                }
                fopen(fname, "rb") $(f) {
                    fmap(f) $(arr1) {
                        peek_data("test") $(arr2) {
                            t |> equal(arr1, arr2)
                        }
                    }
                }
                t |> success(remove(fname))
            }
        }
    }
}

[test(description = "stat and fstat agree on the mode and type of a directory and an open file")]
def stat_mode_matches_open_file_and_type(t : T?) {
    let made = create_temp_directory_result("stat-mode-")
    verify(made is value)
    let root = made as value
    {
        var directory : FStat
        t |> success(stat(root, directory))
        t |> success(directory.is_dir)
        t |> success(directory.mode != 0u)
        fopen("{root}/file", "wb") $(file) {
            verify(file != null)
            var opened, named : FStat
            fstat(file, opened)
            t |> success(stat("{root}/file", named))
            t |> success(opened.is_reg && named.is_reg)
            t |> equal(opened.mode, named.mode)
            t |> success(opened.mode != directory.mode, "file type bits are retained")
        }
    } finally { rmdir_rec(root) }
}

def private scratch(name : string) : string {
    var terr : string
    let tmp = temp_directory(terr)
    return path_join(empty(tmp) ? "." : tmp, "{name}_{ref_time_ticks()}.txt")
}

[test(description = "fwrite_if_changed leaves a file and its timestamp alone when the text is identical")]
def test_identical_text_is_not_written(t : T?) {
    let path = scratch("fio_wic_same")
    defer() {
        var err : string
        remove(path, err)
    }
    t |> success(fwrite_if_changed(path, "one\n"), "a file that does not exist yet is written")
    let stamp = stat(path).mtime
    t |> success(!fwrite_if_changed(path, "one\n"), "the same text is not written again")
    t |> equal(stat(path).mtime, stamp, "so the timestamp does not move")
    t |> equal(fread(path), "one\n", "and the text is still there")
}

[test(description = "fwrite_if_changed replaces a file whose text differs")]
def test_different_text_is_written(t : T?) {
    let path = scratch("fio_wic_diff")
    defer() {
        var err : string
        remove(path, err)
    }
    fwrite(path, "one\n")
    t |> success(fwrite_if_changed(path, "two\n"), "different text is written")
    t |> equal(fread(path), "two\n", "and it replaces what was there")
}

let FULL_DEVICE = "/dev/full"

[test(description = "fwrite of a path answers false where the file opens and the device refuses the text, on a box with /dev/full")]
def test_refused_text_write_is_reported(t : T?) {
    if (!stat(FULL_DEVICE).is_valid) {
        t |> skip("no {FULL_DEVICE} on this box - nothing here refuses a write after the open")
        return
    }
    var opened = false
    fopen(FULL_DEVICE, "wb") $(f) {
        opened = f != null
    }
    t |> success(opened, "the device opens for writing")
    t |> success(!fwrite(FULL_DEVICE, "text the device has no room for"), "and refuses the text")
}

[test(description = "fsave answers -1 where the device refuses the payload - one the stream's buffer holds, one past it - on a box with /dev/full")]
def test_refused_save_is_reported(t : T?) {
    if (!stat(FULL_DEVICE).is_valid) {
        t |> skip("no {FULL_DEVICE} on this box - nothing here refuses a write after the open")
        return
    }
    for (bytes in [100, 100000]) {
        var payload <- [for (i in range(bytes)); uint8(i)]
        var wrote = 0
        fopen(FULL_DEVICE, "wb") $(f) {
            t |> success(f != null, "the device opens")
            wrote = fsave(f, payload)
        }
        t |> equal(wrote, -1, "a payload of {bytes} bytes does not reach the device")
        delete payload
    }
}

struct SavedRecord {
    tag : int
    numbers : array<int>
}

[test(description = "fload answers false for a file cut inside its header or inside its payload, and the block form hands its block an empty array on a short read")]
def test_fload_of_a_cut_file(t : T?) {
    let fname = path_join(test_temp_dir(), "fload_cut.bin")
    var record = SavedRecord(tag = 7, numbers <- [for (i in range(64)); i * 3])
    var wrote = 0
    fopen(fname, "wb") $(f) {
        wrote = fsave(f, record)
    }
    t |> success(wrote > 64 * 4, "fsave reports the header and the payload it wrote")
    var whole : array<uint8>
    whole |> resize(wrote)
    fopen(fname, "rb") $(f) {
        fread(f, whole)
    }
    var back : SavedRecord
    var loaded = false
    fopen(fname, "rb") $(f) {
        loaded = fload(f, back)
    }
    let same = back.tag == 7 && length(back.numbers) == 64 && back.numbers[63] == 189
    t |> success(loaded && same, "the whole file loads back")
    let header_bytes = typeinfo sizeof(type<df_header>)
    for (cut in [wrote - 1, header_bytes + 4, header_bytes - 2]) {
        var head <- [for (i in range(cut)); whole[i]]
        fopen(fname, "wb") $(f) {
            fwrite(f, head)
        }
        var cut_back : SavedRecord
        var cut_loaded = true
        fopen(fname, "rb") $(f) {
            cut_loaded = fload(f, cut_back)
        }
        t |> success(!cut_loaded, "a file cut at byte {cut} of {wrote} does not load")
        delete head
        delete cut_back
    }
    var seen = -1
    fopen(fname, "rb") $(f) {
        fload(f, int64(wrote)) $(data) {
            seen = length(data)
        }
    }
    t |> equal(seen, 0, "the whole record asked of the cut file comes as an empty array")
    delete record
    delete whole
    delete back
}

[test(description = "fsave and fload round-trip a top-level array and a top-level fixed array through a file")]
def test_fsave_fload_of_an_array(t : T?) {
    let fname = path_join(test_temp_dir(), "fsave_array.bin")
    let numbers <- [for (i in range(64)); i * 3]
    var wrote = 0
    fopen(fname, "wb") $(f) {
        wrote = fsave(f, numbers)
    }
    t |> success(wrote > 64 * 4, "the array is saved")
    var back : array<int>
    var loaded = false
    fopen(fname, "rb") $(f) {
        loaded = fload(f, back)
    }
    t |> success(loaded, "and loads")
    t |> equal(back, numbers, "with its elements")
    let fixed = fixed_array(4, 5, 6, 7)
    fopen(fname, "wb") $(f) {
        wrote = fsave(f, fixed)
    }
    var fixed_back : int[4]
    var fixed_loaded = false
    fopen(fname, "rb") $(f) {
        fixed_loaded = fload(f, fixed_back)
    }
    t |> success(wrote > 4 * 4 && fixed_loaded, "a fixed array is saved and loads")
    t |> success(fixed_back[0] == 4 && fixed_back[3] == 7, "with its first and last element")
}
