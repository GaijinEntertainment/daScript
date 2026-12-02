options gen2
options indenting = 4

module verified_download shared public

require daslib/fio
require strings
require daslib/strings_boost

//! How a verified download ended
enum DownloadEnd {
    //! the size and sha256 matched; the file and its sidecar are in place
    done
    //! curl is not on the box
    no_curl
    //! the partial file is off the pinned size; a rerun resumes it
    incomplete
    //! the bytes hash to another sha256; the partial file is removed
    sha_mismatch
    //! verified, and the partial file could not be renamed into place
    no_rename
}

//! A download's end, what the partial file held, and the HTTP status
//! of curl's last response (0: none, as for a `file://` source)
struct DownloadOutcome {
    end : DownloadEnd
    have_bytes : int64
    have_sha : string
    http : int
}

def private sha_cmd(path : string) : array<string> {
    if (get_platform_name() == "windows") {
        return <- ["certutil", "-hashfile", path, "SHA256"]
    }
    if (get_platform_name() == "darwin") {
        return <- ["shasum", "-a", "256", path]
    }
    return <- ["sha256sum", path]
}

//! the hex sha256 of `path` by the OS tool; "" on failure
def file_sha256(path : string) : string {
    var out = ""
    var captured = ""
    let rc = run_and_capture(sha_cmd(path), captured, 3600.0)
    return "" if (rc != 0)
    var inscope lines <- split(captured, "\n")
    if (get_platform_name() == "windows") {
        if (length(lines) >= 2) {
            out = to_lower(replace(strip(lines[1]), " ", ""))
        }
    } elif (!empty(lines)) {
        var inscope toks <- split(strip(lines[0]), " ")
        if (!empty(toks)) {
            out = to_lower(toks[0])
        }
    }
    return length(out) == 64 ? out : ""
}

//! the sidecar of `path` at `sha_path`, as dasLLAMA's `file_identity`
//! reads it back: `<sha>\t<size as stat prints it>\t<ISO mtime>`,
//! `sha` the file's sha256
def write_sha_sidecar(sha_path, path, sha : string) {
    fopen(sha_path, "wb") $(f) {
        if (f != null) {
            let st = stat(path)
            f |> fwrite("{sha}\t{st.size}\t{format_time(st.mtime, "%Y-%m-%dT%H:%M:%S")}")
        }
    }
}

//! the room a download leaves on its disk on top of its bytes
let DOWNLOAD_HEADROOM = 1l << 30l

//! the marker ahead of the HTTP status curl writes after the body
let private HTTP_MARK = "\nDOWNLOAD-HTTP "

//! the HTTP status in curl's output `out`, 0 where it names none
def download_http_status(out : string) : int {
    let at = find(out, HTTP_MARK)
    return 0 if (at < 0)
    let code = strip(slice(out, at + length(HTTP_MARK)))
    return length(code) >= 3 ? to_int(slice(code, 0, 3)) : 0
}

//! `url` downloaded into `partial` - curl resumes a partial file
//! there and retries what it deems transient -, accepted only at
//! `want_bytes` and `want_sha`, renamed to `final_path`, and its
//! sidecar written at `sha_path` (`write_sha_sidecar`). `on_verify`
//! runs once the size matched, ahead of the hash
def verified_download(url, partial, final_path, sha_path, want_sha : string;
                      want_bytes : int64; on_verify : block<() : void>) : DownloadOutcome {
    var out = ""
    let argv <- ["curl", "-sSL", "-C", "-", "--retry", "5", "--retry-delay", "10",
        "-o", partial, "-w", "{HTTP_MARK}%\{http_code\}\n", url]
    let spawned = run_and_capture(argv, out, 86400.0)
    return DownloadOutcome(end = DownloadEnd.no_curl) if (spawned == -1)
    let http = download_http_status(out)
    let st = stat(partial)
    let have = st.is_valid ? int64(st.size) : 0l
    if (have != want_bytes) {
        return DownloadOutcome(end = DownloadEnd.incomplete, have_bytes = have, http = http)
    }
    invoke(on_verify)
    var got = DownloadOutcome(have_bytes = have, have_sha = file_sha256(partial), http = http)
    if (got.have_sha != want_sha) {
        remove(partial)
        got.end = DownloadEnd.sha_mismatch
        return got
    }
    if (!rename(partial, final_path)) {
        got.end = DownloadEnd.no_rename
        return got
    }
    write_sha_sidecar(sha_path, final_path, want_sha)
    got.end = DownloadEnd.done
    return got
}
