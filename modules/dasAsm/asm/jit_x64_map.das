options gen2
options force_inscope_pod
options indenting = 4

module jit_x64_map shared public

require daslib/fio
require daslib/strings_boost
require daslib/strings_convert
require math
require strings

//! what a row of the map names. A function, a thunk, a text, a
//! constant and a data record stand alone; every other kind sits
//! inside the function before it
enum MapKind {
    func        //! the entry of a compiled function
    body        //! the body of a block, compiled in the middle of its function
    resume      //! the function's own code going on after a block body
    stub        //! the code a failed runtime check jumps to
    thunk       //! hands a call of a function that did not compile to the interpreter
    data        //! a record of the data area after the code
    text        //! the bytes of a string
    wide        //! a 16-byte vector constant
    //! the entry the interpreter calls for a function whose own entry
    //! takes its parameters in registers
    wrapper
}

let private KIND_NAMES = fixed_array("function", "block", "resume", "check", "thunk", "data",
                                     "text", "const", "wrapper")

struct MapRow {
    offset : int
    //! a function's covers everything inside it; any other row ends where
    //! the next row starts
    size : int
    kind : MapKind
    name : string
    at : string     //! file:line of a function, else empty
}

//! what sits at every offset of one program's native code
struct JitMap {
    base : uint64   //! where the code was loaded in the process that wrote the map
    size : int
    source : string
    rows : array<MapRow>
    externs : table<uint64; string>     //! the runtime addresses the code loads, by name
    error : string  //! why a map that was read is not usable, else empty
}

def kind_name(kind : MapKind) : string => KIND_NAMES[int(kind)]

def is_data(kind : MapKind) : bool =>
    kind == MapKind.data || kind == MapKind.text || kind == MapKind.wide

def stands_alone(kind : MapKind) : bool =>
    (kind == MapKind.func || kind == MapKind.thunk || kind == MapKind.text || kind == MapKind.wide
        || kind == MapKind.wrapper || kind == MapKind.data)

//! where the row `index` stops being code or data of its own: the
//! offset of the row after it
def row_end(map : JitMap; index : int) : int =>
    index + 1 < length(map.rows) ? map.rows[index + 1].offset : map.size

//! fills the size of every row of a map whose rows are in offset
//! order
def size_rows(var map : JitMap) {
    var stop = map.size
    var whole = map.size
    for (i in range(length(map.rows))) {
        let at = length(map.rows) - 1 - i
        var row & = unsafe(map.rows[at])
        row.size = (row.kind == MapKind.func ? whole : stop) - row.offset
        stop = row.offset
        if (stands_alone(row.kind)) {
            whole = row.offset
        }
    }
}

//! the row whose bytes hold `offset`, or -1
def row_at(map : JitMap; offset : int) : int {
    return -1 if (offset < 0 || offset >= map.size)
    var found = -1
    for (i, row in count(), map.rows) {
        break if (row.offset > offset)
        found = i
    }
    return found
}

//! the row that stands alone and holds the row `index`: the function
//! of a check, a block body or a source place
def owner_of(map : JitMap; index : int) : int {
    var at = index
    while (at > 0 && !stands_alone(map.rows[at].kind)) {
        at --
    }
    return at
}

//! the map as text: four header lines, a line a row of offset, size,
//! kind, name and place, then a line a runtime address of the word
//! extern, the address and its name; all tab-separated
def map_text(map : JitMap) : string {
    return build_string() $(w) {
        w |> write("jit_x64 map\nbase\t0x{map.base:x}\nsize\t{map.size:x}\nsource\t{map.source}\n")
        for (row in map.rows) {
            let kind = kind_name(row.kind)
            w |> write("{row.offset:06x}\t{row.size:06x}\t{kind}\t{row.name}\t{row.at}\n")
        }
        var addresses <- [for (address in keys(map.externs)); address]
        sort(addresses)
        for (address in addresses) {
            w |> write("extern\t0x{address:x}\t{map.externs?[address] ?? ""}\n")
        }
    }
}

def private hex(text : string) : int => try_to_int(text, true) |> unwrap_or(-1)

//! reads what `map_text` wrote; `error` of the result says why when
//! the text is not a map
def parse_map(text : string) : JitMap {
    var map = JitMap()
    var lines <- split(text, "\n")
    if (length(lines) < 4 || lines[0] != "jit_x64 map") {
        map.error = "not a jit_x64 map"
        return <- map
    }
    for (n, line in count(), lines) {
        continue if (n == 0 || empty(line))
        var inscope cells <- split(line, "\t")
        if (n == 1 && length(cells) == 2) {
            map.base = try_to_uint64(cells[1], true) |> unwrap_or(0ul)
        } elif (n == 2 && length(cells) == 2) {
            map.size = hex(cells[1])
        } elif (n == 3 && !empty(cells)) {
            map.source = length(cells) > 1 ? cells[1] : ""
        } elif (n > 3 && length(cells) == 3 && cells[0] == "extern") {
            map.externs |> insert(try_to_uint64(cells[1], true) |> unwrap_or(0ul), cells[2])
        } elif (n > 3 && length(cells) == 5) {
            let kind = find_index(KIND_NAMES, cells[2])
            if (kind < 0 || hex(cells[0]) < 0) {
                map.error = "line {n + 1}: not a row"
                break
            }
            map.rows |> push(
                             MapRow(offset = hex(cells[0]), size = hex(cells[1]),
                                    kind = unsafe(reinterpret<MapKind>(kind)), name = cells[3],
                at = cells[4]))
        } else {
            map.error = "line {n + 1}: not a row"
            break
        }
    }
    return <- map
}

//! the dump path of `source`, sans extension: `dir`, else the cache
def dump_prefix(source : string; dir : string = "") : string =>
    path_join(empty(dir) ? path_join(get_das_root(), ".cache/daslang/jit_x64") : dir, stem(source))

//! writes `prefix`.bin, the code as loaded, and `prefix`.map, the map
//! of it
def write_dump(map : JitMap; code : array<uint8>; prefix : string) : bool {
    mkdir_rec(dir_name(prefix))
    var done = false
    fopen("{prefix}.bin", "wb") $(f) {
        if (f != null) {
            f |> fwrite(code)
            done = true
        }
    }
    return done && fwrite("{prefix}.map", map_text(map))
}

//! adds the functions of `map` to the file `perf` reads the names of
//! this process's JIT code from
def append_perf_map(map : JitMap) {
    var pid = ""
    fopen("/proc/self/stat", "rb") $(f) {
        if (f != null) {
            let line = fgets(f)
            pid = slice(line, 0, max(find(line, " "), 0))
        }
    }
    return if (empty(pid))
    fopen("/tmp/perf-{pid}.map", "ab") $(f) {
        if (f != null) {
            for (row in map.rows) {
                if (row.kind == MapKind.func || row.kind == MapKind.thunk
                    || row.kind == MapKind.wrapper) {
                    f |> fprint("{map.base + uint64(row.offset):x} {row.size:x} {row.name}\n")
                }
            }
        }
    }
}
