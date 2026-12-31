options gen2
options indenting = 4
options persistent_heap
options no_aot = true // a script a CMake target runs, not a test

//! Runs `_program.das` in the interpreter and in each other tier the
//! command line names, all on this box, and compares the bits. Exits
//! with 1 when any tier differs; a NaN equals every other NaN. Under
//! `--strict` the program has `options strict_math`, and the rows
//! `_strict_bits.txt` names also have to have its bits, `hypot` on
//! WebAssembly excepted. `--dumped` runs no tier: it compares a
//! folder another run dumped with `_strict_bits.txt`.

require daslib/clargs
require daslib/fio
require daslib/math_bits
require daslib/module_path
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

    @clarg_doc = "Keep the dumps in this folder"
    keep : string

    @clarg_doc = "Run the program under options strict_math; compare with _strict_bits.txt too"
    strict : bool

    @clarg_doc = "With --strict: put the interpreter's bits into _strict_bits.txt"
    save : bool

    @clarg_doc = "Compare this folder's rows with _strict_bits.txt; run no tier"
    dumped : string
}

let DIFFERS_IN_WASM_LIBC <- { "hypot" }

//! one way to run the program
struct Tier {
    name : string
    argv : array<string>
    dir : string
}

def add_tier(var tiers : array<Tier>; cfg : Config; root, name, mode : string;
             argv : array<string>) {
    let dir = path_join(root, name)
    mkdir_rec(dir)
    var tier = Tier(name = name, dir = dir, argv := argv)
    let program = path_join(get_this_module_dir(),
                            cfg.strict ? "_program_strict.das" : "_program.das")
    tier.argv |> push_from(["-no-module-cache", program, "--", mode, dir])
    tiers |> emplace(tier)
}

def tiers_of(cfg : Config; root : string) : array<Tier> {
    let host = get_host_binary()
    var tiers : array<Tier>
    tiers |> add_tier(cfg, root, "interpreted", "interpreted", [host])
    if (cfg.llvm) {
        tiers |> add_tier(cfg, root, "llvm", "jit", [host, "-jit", "-jit-no-cache"])
    }
    if (cfg.dasasm) {
        let driver = path_join(get_das_root(), "modules/dasAsm/asm/just_in_time_x64_asm.das")
        tiers |> add_tier(cfg, root, "dasasm", "jit",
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
    let has_inputs = !(row |> starts_with("constant") || row |> starts_with("running"))
    let inputs = (has_inputs ? inputs_of(base.dir, row, first, count) : " number {first}")
    return ("{row}: {differs} of {count} differ, by up to {worst} ulp; the first,{inputs}: " +
        "{as_text(expected[first], kind)} {base.name}, " +
        "{as_text(actual[first], kind)} {other.name}")
}

//! the rows of the sine and the cosine
let BY_ANGLE <- {
    "sin", "cos", "sin_loop", "cos_loop", "sine_beside_cosine", "sine_beside_cosine_loop",
    "sincos_sine", "sincos_cosine", "sincos_sine_loop", "sincos_cosine_loop"
}

//! by input, whether a row of `BY_ANGLE` goes unchecked at it
[arch(at = "../ARCHITECTURE.md#math-bits-strict")]
def unchecked_inputs(cfg : Config; tier : Tier) : array<bool> {
    var none : array<bool>
    return <- none if (!cfg.strict)
    var inscope angles <- load(path_join(tier.dir, "in_x.v1.f32"), type<uint>)
    return <- [for (word in angles); !(abs(uint_bits_to_float(word)) < 2147483648.0)]
}

//! the floats of a row, zero at a `BY_ANGLE` row's unchecked input
def floats_of(tier : Tier; row : string; unchecked : array<bool>) : array<uint> {
    var values <- load(path_join(tier.dir, row), type<uint>)
    return <- values if (!(BY_ANGLE |> key_exists(split(row, ".")[0])))
    for (value, is_unchecked in values, unchecked) {
        value = is_unchecked ? 0u : value
    }
    return <- values
}

def compare_row(base, other : Tier; row : string; unchecked : array<bool>) : string {
    let a = path_join(base.dir, row)
    let b = path_join(other.dir, row)
    return "{row}: missing" if (!fexist(b))
    if (row |> ends_with(".f64")) {
        return difference(base, other, row, load(a, type<uint64>), load(b, type<uint64>))
    }
    return difference(base, other, row, floats_of(base, row, unchecked),
                      floats_of(other, row, unchecked))
}

//! the number of rows `other` gives different bits in
def compare(base, other : Tier; rows : array<string>; unchecked : array<bool>) : int {
    var differs = 0
    for (row in rows) {
        let line = compare_row(base, other, row, unchecked)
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

//! a row on one line: its name, a hash of its values, some values
def line_of(row : string; values : array<auto(TT)>) : string {
    let floats = !(row |> ends_with(".i32"))
    let kept <- [for (v in values); floats ? with_canonical_nan(v) : v]
    var hash = 14695981039346656037ul
    for (v in kept) {
        hash = (hash ^ uint64(v)) * 1099511628211ul
        hash ^= hash >> 32ul
    }
    let step = max(1, length(kept) / VALUES_SHOWN_PER_ROW)
    return build_string() $(var w) {
        w |> write("{row} {hash:016x}")
        for (i in range(min(VALUES_SHOWN_PER_ROW, length(kept)))) {
            w |> write(typeinfo sizeof(type<TT>) == 8 ? " {kept[i * step]:016x}"
                : " {kept[i * step]:08x}")
        }
    }
}

def line_of_row(tier : Tier; row : string; unchecked : array<bool>) : string {
    let path = path_join(tier.dir, row)
    return "{row} is not a row of the program" if (!fexist(path))
    return line_of(row, load(path, type<uint64>)) if (row |> ends_with(".f64"))
    return line_of(row, floats_of(tier, row, unchecked))
}

def strict_bits_path() : string => path_join(get_this_module_dir(), "_strict_bits.txt")

//! the rows of `_strict_bits.txt` and their lines; none without it
def saved_rows() : array<tuple<row : string; line : string>> {
    var none : array<tuple<row : string; line : string>>
    return <- none if (!fexist(strict_bits_path()))
    let lines <- split(replace(fread(strict_bits_path()), "\r", ""), "\n")
    return <- [for (line in lines); (row = split(line, " ")[0], line = line); where !empty(line)]
}

//! writes the bits of `tier` for the rows of `_strict_bits.txt`, for
//! every row of `rows` without the file
def save_strict_bits(tier : Tier; rows : array<string>; unchecked : array<bool>) {
    var names <- [for (saved in saved_rows()); saved.row]
    if (empty(names)) {
        names := rows
    }
    let lines <- [for (row in names); line_of_row(tier, row, unchecked);
        where fexist(path_join(tier.dir, row))]
    let path = strict_bits_path()
    panic("can't write {path}") if (!fwrite(path, "{join(lines, "\n")}\n"))
    to_log(LOG_INFO, "{length(lines)} rows are in {path}\n")
}

//! how many of the `_strict_bits.txt` rows checked on this platform
//! have other bits in `tier`
def compare_strict_bits(tier : Tier; unchecked : array<bool>) : int {
    let saved <- saved_rows()
    if (empty(saved)) {
        to_log(LOG_ERROR, "no saved rows in {strict_bits_path()}\n")
        return 1
    }
    let on_wasm = get_running_platform_name() == "emscripten"
    var differs = 0
    var compared = 0
    for (expected in saved) {
        continue if (on_wasm && DIFFERS_IN_WASM_LIBC |> key_exists(split(expected.row, ".")[0]))
        compared++
        let line = line_of_row(tier, expected.row, unchecked)
        continue if (expected.line == line)
        to_log(LOG_ERROR, "  saved: {expected.line}\n  here:  {line}\n")
        differs++
    }
    to_log(differs == 0 ? LOG_INFO : LOG_ERROR,
        "{tier.name}: {differs} of {compared} saved rows differ\n")
    return differs
}

[arch(at = "../ARCHITECTURE.md#math-bits-strict")]
def compare_dumped_rows(cfg : Config) : int {
    let tier = Tier(name = cfg.dumped, dir = cfg.dumped)
    return compare_strict_bits(tier, unchecked_inputs(cfg, tier)) == 0 ? 0 : 1
}

def run_and_compare(cfg : Config; root : string) : int {
    let tiers <- tiers_of(cfg, root)
    if (length(tiers) < 2 && !cfg.strict) {
        to_log(LOG_ERROR, "nothing to compare: name --llvm, --dasasm or --aot\n")
        return 1
    }
    return 1 if (!run_all(tiers))
    let rows <- rows_in(tiers[0].dir)
    let unchecked <- unchecked_inputs(cfg, tiers[0])
    var differs = 0
    for (i in range(1, length(tiers))) {
        differs += compare(tiers[0], tiers[i], rows, unchecked)
    }
    if (cfg.strict && cfg.save) {
        save_strict_bits(tiers[0], rows, unchecked)
    } elif (cfg.strict) {
        differs += compare_strict_bits(tiers[0], unchecked)
    }
    return differs == 0 ? 0 : 1
}

[export, arch(at = "../ARCHITECTURE.md#math-bits")]
def main() : int {
    var cfg : Config
    let rc = parse_args_with_help(cfg, "tests/math_bits/_compare.das")
    return rc if (rc >= 0)
    if (!empty(cfg.dumped)) {
        cfg.strict = true
        return compare_dumped_rows(cfg)
    }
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
