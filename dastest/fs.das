options gen2
options indenting = 4

module fs shared

require daslib/fio
require strings


//! a `cant_*`, `failed_*` or `invalid_*` test is an expected-failure
//! compile test: it runs alone and never shares a program
def is_expected_failure_test(path : string) : bool {
    let base = base_name(path)
    return ((base |> starts_with("cant_")) || (base |> starts_with("failed_"))
        || (base |> starts_with("invalid_")))
}

def scan_dir(path : string; var cache : table<string; void?>; var res : array<string>; suffix = ".das") : bool {
    return scan_dir(path, cache, res, suffix) $(_n) {
        return true
    }
}

def scan_dir(path : string; var cache : table<string; void?>; var res : array<string>; suffix = ".das";
             dir_filter : block<(name : string) : bool>) : bool {
    let dirStat = stat(path)
    if (!dirStat.is_dir) {
        return false
    }
    var names : array<string>
    fio::dir(path) $(n) {
        if (n != "." && n != "..") {
            names |> push(n)
        }
    }
    sort(names)
    for (n in names) {
        let f = normalize(path_join(path, n))
        let fStat = stat(f)
        if (!fStat.is_valid) continue
        if (fStat.is_dir) {
            if (n |> starts_with("_") || !invoke(dir_filter, n)) continue
            f |> scan_dir(cache, res, suffix, dir_filter)
        } elif (fStat.is_reg && f |> ends_with(suffix) && !(n |> starts_with("_")) && !cache |> key_exists(f)) {
            cache |> insert(f, null)
            res |> push(f)
        }
    }
    return true
}
