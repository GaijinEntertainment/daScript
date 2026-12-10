options gen2
options indenting = 4

//! lists what `daslang -jit script.das -- --jit-dump` wrote: every
//! function of the program's native code, disassembled, with calls
//! and data named
//!
//!     daslang modules/dasAsm/utils/jit_list.das -- fib_recursive
//!     daslang modules/dasAsm/utils/jit_list.das -- dastest \
//!         --function clone_to_move
//!     daslang modules/dasAsm/utils/jit_list.das -- dastest \
//!         --at 0x7ffff7fbd1e8

require asm/jit_x64_map
require daslib/clargs
require daslib/fio
require daslib/strings_boost
require daslib/strings_convert
require math
require strings

[CommandLineArgs]
struct Config {
    @clarg_positional
    @clarg_required
    @clarg_doc = "the dump: a script's name, looked up under .cache/daslang/jit_x64, or the path of a .map file"
    dump : string

    @clarg_name = "function"
    @clarg_doc = "list only the functions whose name holds this text"
    only : string

    @clarg_doc = "an address in the code, or an offset into it, as hex: say what is there and list that function"
    at : string

    @clarg_doc = "the disassembler to run (default objdump)"
    objdump : string
}

//! `name` of the row a jump, a call or a rip-relative operand of
//! `text` lands on, as a comment; "" when the instruction names no
//! offset, or one inside the function it is in
def private target_note(map : JitMap; text : string; owner : int) : string {
    let mnemonic = slice(text, 0, max(find(text, " "), 0))
    if (mnemonic == "movabs") {
        let name = map.externs?[try_to_uint64(slice(text, find(text, "0x") + 2) |> strip(),
                                              true) |> unwrap_or(0ul)] ?? ""
        return empty(name) ? "" : "    ; {name}"
    }
    let rip = find(text, "# 0x")
    let branch = mnemonic == "call" || mnemonic |> starts_with("j")
    return "" if (rip < 0 && !branch)
    let from = rip >= 0 ? rip + 4 : find(text, "0x") + 2
    return "" if (from < 2)
    let offset = try_to_int(slice(text, from) |> strip(), true) |> unwrap_or(-1)
    let index = row_at(map, offset)
    return "" if (index < 0)
    let row = map.rows[index]
    let home = owner_of(map, index)
    return "" if (home == owner && !is_data(row.kind) && row.kind != MapKind.stub)
    let inside = offset == row.offset ? "" : "+0x{offset - row.offset:x}"
    let named = empty(row.name) ? map.rows[home].name : row.name
    return "    ; {kind_name(row.kind)} {named}{inside}"
}

//! prints the instructions of the bytes [`from`, `to`) of the code
//! file
def private list_code(cfg : Config; map : JitMap; bin : string; from, to, owner, mark : int) {
    let tool = empty(cfg.objdump) ? "objdump" : cfg.objdump
    let command = ("{tool} -D -b binary -mi386:x86-64 -M intel --no-show-raw-insn " +
        "--start-address=0x{from:x} --stop-address=0x{to:x} \"{bin}\"")
    var last = ""
    var last_at = -1
    unsafe {
        popen(command) $(f) {
            while (f != null && !feof(f)) {
                let line = strip(fgets(f))
                let colon = find(line, ":\t")
                continue if (colon < 0)
                let offset = try_to_int(slice(line, 0, colon), true) |> unwrap_or(-1)
                continue if (offset < 0)
                if (last_at >= 0) {
                    print("{mark >= last_at && mark < offset ? "=>" : "  "}{last}\n")
                }
                let text = slice(line, colon + 2)
                last = "  {offset:06x}  {text}{target_note(map, text, owner)}"
                last_at = offset
            }
        }
    }
    if (last_at >= 0) {
        print("{mark >= last_at && mark < to ? "=>" : "  "}{last}\n")
    }
}

//! prints one function, or one thunk, with everything inside it
def private list_function(cfg : Config; map : JitMap; bin : string; index, mark : int) {
    let head = map.rows[index]
    print("\n{head.name}    +0x{head.offset:x}, {head.size} bytes    {head.at}\n")
    var at = index
    while (at < length(map.rows) && (at == index || !stands_alone(map.rows[at].kind))) {
        let row = map.rows[at]
        if (at != index) {
            print("  {kind_name(row.kind)} {row.name}\n")
        }
        if (is_data(row.kind)) {
            print("    {row.offset:06x}  {row.size} bytes\n")
        } else {
            list_code(cfg, map, bin, row.offset, row_end(map, at), index, mark)
        }
        at ++
    }
}

[export]
def main : int {
    var cfg = Config()
    let rc = parse_args_with_help(cfg, "jit_list")
    return rc if (rc >= 0)
    let path = cfg.dump |> ends_with(".map") ? cfg.dump : "{dump_prefix(cfg.dump)}.map"
    let bin = replace_extension(path, ".bin")
    var map <- parse_map(fread(path))
    if (!empty(map.error)) {
        to_log(LOG_ERROR, "jit_list: {path}: {map.error}\n")
        return 1
    }
    var mark = -1
    var wanted = -1
    if (!empty(cfg.at)) {
        let given = try_to_uint64(cfg.at, true) |> unwrap_or(~0ul)
        mark = (given >= map.base && given - map.base < uint64(map.size) ? int(given - map.base)
            : given < uint64(map.size) ? int(given) : -1)
        let index = row_at(map, mark)
        if (index < 0) {
            to_log(LOG_ERROR, "jit_list: {cfg.at} is not in the code: it is {map.size} bytes, " +
                "loaded at 0x{map.base:x}\n")
            return 1
        }
        wanted = owner_of(map, index)
        let row = map.rows[index]
        let kind = kind_name(row.kind)
        print("{cfg.at} is +0x{mark:x}: {kind} {row.name} +0x{mark - row.offset:x}, " +
            "in {map.rows[wanted].name} +0x{mark - map.rows[wanted].offset:x}\n")
    }
    print("{map.source}: {map.size} bytes at 0x{map.base:x}\n")
    for (i, row in count(), map.rows) {
        if (is_data(row.kind) && stands_alone(row.kind) && wanted < 0 && empty(cfg.only)) {
            print("\n{kind_name(row.kind)} {row.name}    +0x{row.offset:x}, {row.size} bytes\n")
        }
        continue if (row.kind != MapKind.func && row.kind != MapKind.thunk
                     && row.kind != MapKind.wrapper
                     || (wanted >= 0 ? i != wanted : !empty(cfg.only)
                         && find(row.name, cfg.only) < 0))
        list_function(cfg, map, bin, i, mark)
    }
    return 0
}
