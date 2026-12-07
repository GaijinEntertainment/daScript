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
    //! the source is gzipped and the tool that unpacks it (`gunzip_tool`)
    //! is not on the box; nothing was downloaded
    no_gunzip
    //! the `.gz` curl held whole did not unpack - truncated or corrupt;
    //! it is removed with what it unpacked to
    bad_gzip
    //! the `.gz` unpacked to another size than the pin; both are removed
    unpacked_size
}

//! A download's end, what the partial file held - the unpacked file's
//! size for `unpacked_size` -, the HTTP status of curl's last
//! response (0: none, as for a `file://` source), and what the unpack
//! tool said for `bad_gzip`
struct DownloadOutcome {
    end : DownloadEnd
    have_bytes : int64
    have_sha : string
    http : int
    unpack_said : string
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

//! the status of a resumed request whose range starts at the end of
//! the file: the partial file holds every byte
let private HTTP_RANGE_PAST_END = 416

//! the HTTP status in curl's output `out`, 0 where it names none
def download_http_status(out : string) : int {
    let at = find(out, HTTP_MARK)
    return 0 if (at < 0)
    let code = strip(slice(out, at + length(HTTP_MARK)))
    return length(code) >= 3 ? to_int(slice(code, 0, 3)) : 0
}

//! the size of the file at `path`, 0 where there is none
def private file_bytes(path : string) : int64 {
    let st = stat(path)
    return st.is_valid ? int64(st.size) : 0l
}

//! curl's exit (-1: it did not start) and the HTTP status of its last
//! response, `url` downloaded into `partial` - a partial file there
//! resumed, what curl deems transient retried
def private curl_resume(url, partial : string) : tuple<rc : int; http : int> {
    var out = ""
    let argv <- ["curl", "-sSL", "-C", "-", "--retry", "5", "--retry-delay", "10",
        "-o", partial, "-w", "{HTTP_MARK}%\{http_code\}\n", url]
    let rc = run_and_capture(argv, out, 86400.0)
    return (rc = rc, http = download_http_status(out))
}

//! `file` of `have` bytes accepted only at `want_sha`, `on_verify`
//! run ahead of the hash, renamed to `final_path` and its sidecar
//! written at `sha_path`; a file off the hash is removed
def private accept_verified(file, final_path, sha_path, want_sha : string; have : int64; http : int;
                            on_verify : block<() : void>) : DownloadOutcome {
    invoke(on_verify)
    var got = DownloadOutcome(have_bytes = have, have_sha = file_sha256(file), http = http)
    if (got.have_sha != want_sha) {
        remove(file)
        got.end = DownloadEnd.sha_mismatch
        return got
    }
    if (!rename(file, final_path)) {
        got.end = DownloadEnd.no_rename
        return got
    }
    write_sha_sidecar(sha_path, final_path, want_sha)
    got.end = DownloadEnd.done
    return got
}

//! `url` downloaded into `partial` - curl resumes a partial file
//! there and retries what it deems transient -, accepted only at
//! `want_bytes` and `want_sha`, renamed to `final_path`, and its
//! sidecar written at `sha_path` (`write_sha_sidecar`). `on_verify`
//! runs once the size matched, ahead of the hash
def verified_download(url, partial, final_path, sha_path, want_sha : string;
                      want_bytes : int64; on_verify : block<() : void>) : DownloadOutcome {
    let dl = curl_resume(url, partial)
    return DownloadOutcome(end = DownloadEnd.no_curl) if (dl.rc == -1)
    let have = file_bytes(partial)
    if (have != want_bytes) {
        return DownloadOutcome(end = DownloadEnd.incomplete, have_bytes = have, http = dl.http)
    }
    return accept_verified(partial, final_path, sha_path, want_sha, have, dl.http, on_verify)
}

//! the program that unpacks a gzipped download on this box: Windows
//! PowerShell (its .NET `GZipStream`) on Windows, gzip elsewhere
def gunzip_tool() : string => get_platform_name() == "windows" ? "powershell" : "gzip"

//! whether curl's transfer of a `.gz` holds the whole file: curl
//! ended clean on no HTTP error, or a resumed request's range started
//! past the end (HTTP 416) - the partial file already held every byte
def gz_transfer_whole(rc, http : int) : bool
    => (rc == 0 && http < 400) || http == HTTP_RANGE_PAST_END

//! the file the `.gz` at `packed` unpacks to: its path less the `.gz`
def private gz_unpacked_path(packed : string) : string {
    if (!ends_with(packed, ".gz")) {
        panic("verified_gz_download: the partial file {packed} does not end in .gz")
    }
    return slice(packed, 0, length(packed) - 3)
}

//! `s` as a PowerShell single-quoted string
def private ps_quoted(s : string) : string => "'{replace(s, "'", "''")}'"

//! the argv that unpacks the `.gz` at `packed` into `unpacked`
//! (`gz_unpacked_path`) with no shell: gzip in place, the `.gz`
//! removed on success; or PowerShell's `GZipStream`, which reads a
//! cut file to its cut silently - its script holds the unpacked size
//! to the trailer's, as gzip does
def private gunzip_argv(packed, unpacked : string) : array<string> {
    return <- ["gzip", "-d", "-f", "-n", packed] if (gunzip_tool() != "powershell")
    let script = ("$r = 0; $i = [IO.File]::OpenRead({ps_quoted(packed)}); "
        + "$o = [IO.File]::Create({ps_quoted(unpacked)}); "
        + "try \{ (New-Object IO.Compression.GZipStream($i, "
        + "[IO.Compression.CompressionMode]::Decompress)).CopyTo($o) \} "
        + "catch \{ $_.Exception.Message; $r = 1 \}; "
        + "$n = $o.Length; $o.Close(); $t = New-Object byte[] 4; "
        + "if ($r -eq 0 -and $i.Length -ge 4) \{ $i.Position = $i.Length - 4; "
        + "[void]$i.Read($t, 0, 4) \}; $i.Close(); "
        + "$want = [BitConverter]::ToUInt32($t, 0); "
        + "if ($r -eq 0 -and $want -ne ($n % 4294967296)) \{ "
        + "'unpacked ' + $n + ' bytes, the gzip trailer says ' + $want; $r = 1 \}; "
        + "exit $r")
    return <- ["powershell", "-NoProfile", "-NonInteractive", "-Command", script]
}

//! `verified_download` for a source served gzipped: the `.gz` resumes
//! into `packed` (a name ending in `.gz`) and unpacks beside it once
//! whole, the pins `want_bytes` and `want_sha` the unpacked file's;
//! nothing is fetched without `gunzip_tool`
def verified_gz_download(url, packed, final_path, sha_path, want_sha : string;
                         want_bytes : int64; on_verify : block<() : void>) : DownloadOutcome {
    let unpacked = gz_unpacked_path(packed)
    return DownloadOutcome(end = DownloadEnd.no_gunzip) if (!executable_on_path(gunzip_tool()))
    let dl = curl_resume(url, packed)
    return DownloadOutcome(end = DownloadEnd.no_curl) if (dl.rc == -1)
    let have = file_bytes(packed)
    if (!gz_transfer_whole(dl.rc, dl.http)) {
        return DownloadOutcome(end = DownloadEnd.incomplete, have_bytes = have, http = dl.http)
    }
    remove(unpacked)
    var said = ""
    let rc = run_and_capture(gunzip_argv(packed, unpacked), said, 86400.0)
    remove(packed)
    if (rc != 0 || !stat(unpacked).is_valid) {
        remove(unpacked)
        return DownloadOutcome(end = DownloadEnd.bad_gzip, have_bytes = have, http = dl.http,
            unpack_said = strip(said))
    }
    let size = file_bytes(unpacked)
    if (size != want_bytes) {
        remove(unpacked)
        return DownloadOutcome(end = DownloadEnd.unpacked_size, have_bytes = size, http = dl.http)
    }
    return accept_verified(unpacked, final_path, sha_path, want_sha, size, dl.http, on_verify)
}
