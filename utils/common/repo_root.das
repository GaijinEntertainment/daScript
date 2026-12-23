options gen2
options indenting = 4

module repo_root shared public

require daslib/fio
require strings

//! The root of the repository the working folder is in. "" after an
//! error in `tool`'s name: outside a repository, or where git prints
//! a root this program cannot open, as an msys2 git's `/d/...` is to
//! a Windows program - every file looked up under it reads as missing
def repo_root(tool : string) : string {
    var out = ""
    if (run_and_capture(["git", "rev-parse", "--show-toplevel"], out, 0.0) != 0) {
        to_log(LOG_ERROR, "{tool}: not inside a git repository\n{out}")
        return ""
    }
    let root = strip(out)
    return root if (stat(root).is_dir)
    to_log(LOG_ERROR, "{tool}: git names {root} as the repository root, which this program "
        + "cannot open - on Windows, put Git for Windows ahead of msys2's git on PATH\n")
    return ""
}
