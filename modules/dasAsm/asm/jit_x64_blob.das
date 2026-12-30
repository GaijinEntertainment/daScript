options gen2
options indenting = 4
options stack = 65536

module jit_x64_blob shared public

//! The native code of one JIT run saved on disk, and its load

require asm/asm_x64
require asm/jit_x64_externs
require daslib/archive
require daslib/ast_boost
require daslib/clargs
require daslib/fio
require daslib/jit_env
require daslib/rtti
require jit

//! the x64 JIT's switches the command line passes after `--`
[CommandLineArgs]
struct JitX64CliOptions {
    @clarg_name = "jit-dump"
    @clarg_doc = "x64 JIT: write each program's native code and a map of it under -output, or under .cache/daslang/jit_x64 when -output is not given (utils/jit_list.das lists them), and name the code for perf"
    dump : bool

    @clarg_name = "jit-align"
    @clarg_doc = "x64 JIT: start the head of every loop and every label a goto jumps to at a multiple of this many bytes, a power of two; 1 leaves them where they fall"
    align : int = -1

    @clarg_name = "jit-function-align"
    @clarg_doc = "x64 JIT: start every function at a multiple of this many bytes, a power of two; 1 leaves it right after the one before"
    function_align : int = -1
}

//! the layout of `BlobFile`; a blob of another layout is never read
let BLOB_FORMAT = 1u

//! the native code of one context: the image as laid, and every word
//! a load fills in
struct BlobFile {
    format : uint
    key : uint64
    image : array<uint8>
    code_size : int
    //! words that hold the address of an offset in the image
    address_at : array<int>
    address_target : array<int>
    //! words that hold the address an identity stands for
    slot_at : array<int>
    slot_ids : array<ExternId>
    //! words that hold the `FileInfo` of a source place, by file
    files : array<string>
    file_at : array<int>
    file_index : array<int>
    //! the compiled functions: mangled name hash, entry, source place
    entry_mnh : array<uint64>
    entry_at : array<int>
    entry_file : array<int>
    entry_line : array<int>
    entry_column : array<int>
    //! under Windows, where the frame table sits and its record count
    unwind_at : int
    unwind_records : int
}

//! the module of the LLVM JIT's driver
let private LLVM_JIT_DRIVER_MODULE = "just_in_time"

def private wants_macro_context(prog : Program?) : bool {
    let own = is_compiling_macros_in_module("jit_x64_link")
    return own ? prog.policies.jit_self : prog.policies.jit_macro_modules
}

[arch(at = "../ARCHITECTURE.md#jit-wanted")]
def jit_wanted(prog : Program?) : bool {
    return false if (is_in_completion() || is_folding()
                     || !prog.policies.jit_enabled
                     || get_jit_driver(compiling_program()) == LLVM_JIT_DRIVER_MODULE)
    if (!host_is_x64()) {
        if (host_is_x64_abi()) {
            to_log(LOG_WARNING, "jit_x64: the program stays interpreted: the CPU has no SSE4.2, " +
                "and the code this JIT writes needs the x86-64-v2 level\n")
        }
        return false
    }
    return !is_compiling_macros() || wants_macro_context(prog)
}

[arch(at = "../ARCHITECTURE.md#jit-wanted")]
def links_aot(prog : Program?) : bool => prog.policies.aot && has_aot_stubs()

[arch(at = "../ARCHITECTURE.md#blob-key")]
def can_cache_blob(prog : Program?) : bool =>
    prog.policies.jit_dll_mode && !(prog.getDebugger || prog.getProfiler) && !links_aot(prog)

//! the key of the blob of `prog`'s context, 0 when it has none
[arch(at = "../ARCHITECTURE.md#blob-key")]
def blob_key(prog : Program?) : uint64 {
    return 0ul if (!can_cache_blob(prog))
    let record_key = program_record_key(prog)
    return 0ul if (record_key == 0ul)
    let cli <- parse_args(type<JitX64CliOptions>, get_program_args())
    var switches = "format {BLOB_FORMAT} features {uint(host_features())}"
    if (cli |> is_ok()) {
        let o = cli |> unwrap
        switches = "{switches} dump {o.dump} align {o.align} function_align {o.function_align}"
    }
    return hash("{record_key:x} {switches}")
}

//! `_anon_` makes it a folder the JIT cache's sweep tends
let private BLOB_FOLDER = "_anon_jit_x64"

//! under the folder of `-output` when the program is given one
def private blob_artifact(prog : Program?; key : uint64) : string {
    let folder = string(prog.policies.jit_output_path)
    return path_join(empty(folder) ? ".cache/daslang" : folder, "{BLOB_FOLDER}/{key:x}")
}

def private blob_path(prog : Program?; key : uint64) : string => "{blob_artifact(prog, key)}.blob"

//! none under `-output`: the cache's sweep does not walk that folder
def private record_blob(prog : Program?; key : uint64) {
    let swept = empty(string(prog.policies.jit_output_path))
    jit_manifest_record(blob_artifact(prog, key), swept ? "{key:x}" : "")
}

//! writes through a temporary file and a rename, so a reader never
//! finds half a blob
def save_blob(prog : Program?; var blob : BlobFile) : bool {
    let path = blob_path(prog, blob.key)
    let folder = dir_name(path)
    return false if (!mkdir_rec(folder))
    var bytes <- mem_archive_save(blob)
    let temp = "{path}.{ref_time_ticks()}.tmp"
    var wrote = false
    fopen(temp, "wb") $(f) {
        if (f != null) {
            f |> fwrite(bytes)
            wrote = true
        }
    }
    return false if (!wrote)
    if (!rename(temp, path)) {
        remove(temp)
        return false
    }
    record_blob(prog, blob.key)
    return true
}

def private read_blob(prog : Program?; key : uint64; var blob : BlobFile) : bool {
    let path = blob_path(prog, key)
    let st = stat(path)
    return false if (!st.is_valid || st.size == 0ul)
    var bytes : array<uint8>
    bytes |> resize(int64(st.size))
    var read = false
    fopen(path, "rb") $(f) {
        if (f != null) {
            read = fread(f, bytes) == length(bytes)
        }
    }
    return false if (!read || !mem_archive_load(bytes, blob, true))
    return blob.format == BLOB_FORMAT && blob.key == key
}

def private fill_slots(var a : Asm; blob : BlobFile; var ctx : Context) : bool {
    for (at, id in blob.slot_at, blob.slot_ids) {
        var address : void?
        if (id.kind != ExternKind.late) {
            address = extern_address(unsafe(addr(ctx)), id)
            if (address == null) {
                to_log(LOG_INFO, "jit_x64: the saved code names {extern_name(id)}, " +
                    "which this process lacks\n")
                return false
            }
        }
        *unsafe(addr<uint64?>(a.code[at])) = intptr(address)
    }
    return true
}

[arch(at = "../ARCHITECTURE.md#blob-load")]
def load_blob(prog : Program?; var ctx : Context) : bool {
    let started = ref_time_ticks()
    let key = blob_key(prog)
    return false if (key == 0ul)
    var blob : BlobFile
    if (!read_blob(prog, key, blob)) {
        to_log(LOG_INFO, "jit_x64: no saved code under {key:x}\n")
        return false
    }
    var file_infos : array<uint64>
    file_infos |> reserve(length(blob.files))
    for (name in blob.files) {
        let file = program_file_info(prog, name)
        if (file == null) {
            to_log(LOG_INFO, "jit_x64: the saved code names the file {name}, " +
                "which the program does not see\n")
            return false
        }
        file_infos |> push(intptr(file))
    }
    var a : Asm
    a.code <- blob.image
    return false if (!fill_slots(a, blob, ctx))
    for (at, index in blob.file_at, blob.file_index) {
        *unsafe(addr<uint64?>(a.code[at])) = file_infos[index]
    }
    for (at, target, i in blob.address_at, blob.address_target, count()) {
        a.labels |> push(target)
        a.label_addresses |> push((at = at, target = Label(id = i)))
    }
    let code = make_native(a, ctx, blob.code_size)
    if (blob.unwind_records != 0 && !add_unwind(code, blob.unwind_at, blob.unwind_records, ctx)) {
        panic("jit_x64: Windows did not take the table of the code's frames")
    }
    for (mnh, at, file, line, column in blob.entry_mnh, blob.entry_at, blob.entry_file,
         blob.entry_line, blob.entry_column) {
        let simfun = get_function_by_mangled_name_hash(mnh, ctx)
        var place = LineInfo(line = uint(line), column = uint(column))
        unsafe {
            place.fileInfo = reinterpret<FileInfo?>(file_infos[file])
            instrument_jit(reinterpret<void?>(intptr(code.code) + uint64(at)), simfun, place, ctx)
        }
    }
    record_blob(prog, key)
    to_log(LOG_INFO, "jit_x64: loaded {length(blob.entry_mnh)} functions, " +
        "{blob.code_size} bytes of code, {data_bytes(code)} bytes of data, " +
        "in {get_time_usec(started)} usec\n")
    return true
}

[simulate_macro(name = "jit_x64_blob")]
class JitX64Blob : AstSimulateMacro {
    [arch(at = "../ARCHITECTURE.md#blob-load")]
    def override simulateFunctions(prog : Program?; var ctx : Context?) : bool =>
        jit_wanted(prog) && load_blob(prog, *ctx)
}
