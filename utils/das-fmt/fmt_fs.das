options gen2
options indenting = 4

module fmt_fs

require daslib/fio
require strings


def scan_dir(path : string; var cache : table<string; void?>; var res : array<string>; suffix = ".das") : bool {
    let dirStat = stat(path)
    if (!dirStat.is_dir) return false
    fio::dir(path) $(n) {
        if (n == "." || n == "..") return
        let f = normalize(path_join(path, n))
        let fStat = stat(f)
        if (!fStat.is_valid) return
        if (fStat.is_dir) {
            f |> scan_dir(cache, res, suffix)
        } elif (fStat.is_reg && f |> ends_with(suffix) && !cache |> key_exists(f)) {
            cache.insert(f, null)
            res |> push(f)
        }
    }
    return true
}
