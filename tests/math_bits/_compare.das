options gen2
options indenting = 4
options persistent_heap
options no_aot = true // a script a CMake target runs, not a test

//! Runs `_program.das` in the interpreter and in each other tier the
//! command line names, all on this box, and compares the bits. Exits
//! with 1 when any tier differs; a NaN equals every other NaN.
//! Under `--strict` the program has `options strict_math`, each JIT
//! runs for the box and for the oldest x86-64, and the bits have to
//! be the ones in `_strict_bits.txt`.

require daslib/clargs
require daslib/fio
require daslib/math_bits
require daslib/strings_boost
require math
require ../../utils/common/parallel_workers.das

[CommandLineArgs]
struct Config {
    @clarg_doc = "Compare LLVM's JIT"
    llvm : bool

    @clarg_doc = "Compare dasAsm's JIT"
    dasasm : bool

    @clarg_doc = "Compare AOT: the binary _program.das is compiled into"
    aot : string

    @clarg_doc = "Compare strict math: the tiers, and the bits saved in _strict_bits.txt"
    strict : bool

    @clarg_doc = "With --strict: write _strict_bits.txt from the interpreter's bits"
    save : bool

    @clarg_doc = "Keep the dumps in this folder"
    keep : string
}

let HERE = path_join(get_das_root(), "tests/math_bits")

//! one way to run the program
struct Tier {
    name : string
    argv : array<string>
    dir : string
}

def add_tier(var tiers : array<Tier>; cfg : Config; root, name, mode : string;
             argv : array<string>; cpu_class : string = "") {
    let dir = path_join(root, name)
    mkdir_rec(dir)
    var tier = Tier(name = name, dir = dir, argv := argv)
    let program = cfg.strict ? "_program_strict.das" : "_program.das"
    tier.argv |> push_from(["-no-module-cache", path_join(HERE, program), "--"])
    if (!empty(cpu_class)) {
        tier.argv |> push_from(["--jit-target-arch", cpu_class])
    }
    tier.argv |> push_from([mode, dir])
    tiers |> emplace(tier)
}

let OLDEST_X64 = "x86-base"

def add_jit(var tiers : array<Tier>; cfg : Config; root, name : string; argv : array<string>) {
    tiers |> add_tier(cfg, root, name, "jit", argv)
    if (cfg.strict && get_architecture_name() == "x86_64") {
        tiers |> add_tier(cfg, root, "{name}-{OLDEST_X64}", "jit", argv, OLDEST_X64)
    }
}

def tiers_of(cfg : Config; root : string) : array<Tier> {
    let host = get_host_binary()
    var tiers : array<Tier>
    tiers |> add_tier(cfg, root, "interpreted", "interpreted", [host])
    if (cfg.llvm) {
        tiers |> add_jit(cfg, root, "llvm", [host, "-jit", "-jit-no-cache"])
    }
    if (cfg.dasasm) {
        let driver = path_join(get_das_root(), "modules/dasAsm/asm/just_in_time_x64_asm.das")
        tiers |> add_jit(cfg, root, "dasasm",
            [host, "-jit", "-jit-no-cache", "-jit-driver", driver])
    }
    if (!empty(cfg.aot)) {
        tiers |> add_tier(cfg, root, "aot", "aot", [cfg.aot])
    }
    return <- tiers
}

//! false when a tier's run failed, its output already printed
def run_all(tiers : array<Tier>) : bool {
    let results <- run_chunk_workers([for (tier in tiers); clone_to_move(tier.argv)])
    var ok = true
    for (tier, result in tiers, results) {
        if (result.exit_code != 0) {
            to_log(LOG_ERROR, "{tier.name}: exit code {result.exit_code}\n{result.stdout}\n")
            ok = false
        }
    }
    return ok
}

def load(path : string; _t : auto(TT)) : array<TT -const> {
    var values : array<TT -const>
    fopen(path, "rb") $(f) {
        panic("can't read {path}") if (f == null)
        values |> resize(int64(fstat(f).size) / int64(typeinfo sizeof(type<TT>)))
        fread(f, values)
    }
    return <- values
}

def is_nan_bits(v : uint) : bool => is_nan(uint_bits_to_float(v))
def is_nan_bits(v : uint64) : bool => is_nan(uint64_bits_to_double(v))

//! a number's place in the order of all numbers, for a distance in
//! ulp
def place(v : uint) : int64 => (v & 0x80000000u) != 0u ? -int64(v & 0x7fffffffu) : int64(v)
def place(v : uint64) : int64 => (v >> 63ul) != 0ul ? -int64(v & 0x7ffffffffffffffful) : int64(v)

def as_text(v : uint; kind : string) : string =>
    kind == "i32" ? "{int(v)}" : "{uint_bits_to_float(v):.9g} ({v:08x})"
def as_text(v : uint64; _kind : string) : string =>
    "{uint64_bits_to_double(v):.17g} ({v:016x})"

//! what the row's function took to give its result number `index` of
//! `count`; `row` is its name, its shape and what its results are
def inputs_of(dir, row : string; index, count : int) : string {
    let shape = split(row, ".")[1]
    let of_ints = shape |> starts_with("i") || shape |> starts_with("u")
    let lanes = to_int(slice(shape, 1))
    return build_string() $(var w) {
        for (name in ["x", "y", "z"]) {
            w |> write(" {name}=")
            if (shape == "d1") {
                let path = path_join(dir, "in_{name}.d1.f64")
                w |> write("{load(path, type<double>)[index]:.17g}")
                continue
            }
            var inscope words <- load(path_join(dir, "in_{name}.v1.f32"), type<uint>)
            let element = index / max(1, count * lanes / length(words))
            for (lane in range(lanes)) {
                w |> write("|") if (lane > 0)
                let word = words[element * lanes + lane]
                w |> write(of_ints ? "{int(word)}" : "{uint_bits_to_float(word):.9g}")
            }
        }
    }
}

//! the line that says how a row differs, empty when it does not
def difference(base, other : Tier; row : string; expected, actual : array<auto(TT)>) : string {
    let count = length(expected)
    return "{row}: {count} values against {length(actual)}" if (length(actual) != count)
    let kind = slice(row, rfind(row, ".") + 1)
    var differs = 0
    var first = -1
    var worst = 0l
    for (a, b, i in expected, actual, count()) {
        continue if (a == b || (kind != "i32" && is_nan_bits(a) && is_nan_bits(b)))
        differs++
        if (first < 0) {
            first = i
        }
        worst = max(worst, abs(place(a) - place(b)))
    }
    return "" if (differs == 0)
    let inputs = (row |> starts_with("constant") ? " number {first}"
        : inputs_of(base.dir, row, first, count))
    return ("{row}: {differs} of {count} differ, by up to {worst} ulp; the first,{inputs}: " +
        "{as_text(expected[first], kind)} {base.name}, " +
        "{as_text(actual[first], kind)} {other.name}")
}

def compare_row(base, other : Tier; row : string) : string {
    let a = path_join(base.dir, row)
    let b = path_join(other.dir, row)
    return "{row}: missing" if (!fexist(b))
    if (row |> ends_with(".f64")) {
        return difference(base, other, row, load(a, type<uint64>), load(b, type<uint64>))
    }
    return difference(base, other, row, load(a, type<uint>), load(b, type<uint>))
}

//! the number of rows `other` gives different bits in
def compare(base, other : Tier; rows : array<string>) : int {
    var differs = 0
    for (row in rows) {
        let line = compare_row(base, other, row)
        continue if (empty(line))
        to_log(LOG_ERROR, "  {line}\n")
        differs++
    }
    to_log(differs == 0 ? LOG_INFO : LOG_ERROR,
        "{other.name}: {differs} of {length(rows)} rows differ from {base.name}\n")
    return differs
}

def rows_in(dir : string) : array<string> {
    var rows : array<string>
    dir(dir) $(name) {
        rows |> push(name) if (!(name |> starts_with(".")))
    }
    sort(rows)
    return <- rows
}

let VALUES_SHOWN_PER_ROW = 16

def with_canonical_nan(v : uint) : uint => is_nan_bits(v) ? 0x7fc00000u : v
def with_canonical_nan(v : uint64) : uint64 => is_nan_bits(v) ? 0x7ff8000000000000ul : v

//! a row on one line: its name, the hash of all its values, some of
//! them, evenly spaced
def line_of(row : string; values : array<auto(TT)>) : string {
    let floats = !(row |> ends_with(".i32"))
    var hash = 14695981039346656037ul
    for (v in values) {
        hash = (hash ^ uint64(floats ? with_canonical_nan(v) : v)) * 1099511628211ul
        hash ^= hash >> 32ul
    }
    let step = max(1, length(values) / VALUES_SHOWN_PER_ROW)
    return build_string() $(var w) {
        w |> write("{row} {hash:016x}")
        for (i in range(min(VALUES_SHOWN_PER_ROW, length(values)))) {
            let v = floats ? with_canonical_nan(values[i * step]) : values[i * step]
            w |> write(typeinfo sizeof(type<TT>) == 8 ? " {v:016x}" : " {v:08x}")
        }
    }
}

//! a float too large for an int converts as the CPU likes
def is_saved(row : string) : bool {
    let fn = split(row, ".")[0]
    return !(fn == "floori" || fn == "ceili" || fn == "roundi" || fn == "trunci")
}

def lines_of(tier : Tier; rows : array<string>) : array<string> {
    var lines : array<string>
    for (row in rows) {
        continue if (!is_saved(row))
        let path = path_join(tier.dir, row)
        lines |> push(row |> ends_with(".f64") ? line_of(row, load(path, type<uint64>))
            : line_of(row, load(path, type<uint>)))
    }
    return <- lines
}

def save_bits(path : string; lines : array<string>) {
    panic("can't write {path}") if (!fwrite(path, "{join(lines, "\n")}\n"))
    to_log(LOG_INFO, "{length(lines)} rows are in {path}\n")
}

//! the number of rows whose bits are not the saved ones
def compare_with_saved(path : string; lines : array<string>) : int {
    let text = replace(fread(path), "\r", "")
    var saved <- {for (line in split(text, "\n")); split(line, " ")[0] => line; where !empty(line)}
    var differs = 0
    for (line in lines) {
        let row = split(line, " ")[0]
        let expected = saved?[row] ?? "{row} is not saved"
        saved |> erase(row)
        continue if (expected == line)
        to_log(LOG_ERROR, "  saved: {expected}\n  here:  {line}\n")
        differs++
    }
    for (row in keys(saved)) {
        to_log(LOG_ERROR, "  {row}: saved, but the program has no such row\n")
        differs++
    }
    to_log(differs == 0 ? LOG_INFO : LOG_ERROR,
        "{differs} of {length(lines)} rows differ from the saved bits\n")
    return differs
}

def run_and_compare(cfg : Config; root : string) : int {
    let tiers <- tiers_of(cfg, root)
    if (length(tiers) < 2 && !cfg.strict) {
        to_log(LOG_ERROR, "nothing to compare: name --llvm, --dasasm or --aot\n")
        return 1
    }
    return 1 if (!run_all(tiers))
    let rows <- rows_in(tiers[0].dir)
    var differs = 0
    for (i in range(1, length(tiers))) {
        differs += compare(tiers[0], tiers[i], rows)
    }
    if (cfg.strict) {
        let path = path_join(HERE, "_strict_bits.txt")
        let lines <- lines_of(tiers[0], rows)
        if (cfg.save) {
            save_bits(path, lines)
        } else {
            differs += compare_with_saved(path, lines)
        }
    }
    return differs == 0 ? 0 : 1
}

[export, arch(at = "../ARCHITECTURE.md#math-bits")]
def main() : int {
    var cfg : Config
    let rc = parse_args_with_help(cfg, "tests/math_bits/_compare.das")
    return rc if (rc >= 0)
    return run_and_compare(cfg, cfg.keep) if (!empty(cfg.keep))
    let root = create_temp_directory_result("math_bits")
    if (root is error) {
        to_log(LOG_ERROR, "{root as error}\n")
        return 1
    }
    let result = run_and_compare(cfg, root as value)
    rmdir_rec(root as value)
    return result
}
