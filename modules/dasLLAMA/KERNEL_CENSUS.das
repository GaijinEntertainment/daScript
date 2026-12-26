options gen2
options indenting = 4
options rtti

require daslib/ast_boost
require daslib/rtti
require daslib/shader_emit_common   // kernel_global_name
require daslib/fio
require strings
require daslib/strings_boost
require dastest/review_gate

//! The kernel census, read from one compiled program (`ARCHITECTURE_GPU.md#gpu-backends`): every GPU kernel stamp of the
//! engine is used, and a used stamp has a kernel cell or a line in `KERNEL_CELLS_OWED.txt`. A check of the module's
//! `REVIEW.das`; alone, from the repo root: `bin/daslang modules/dasLLAMA/REVIEW.das -- --kernel-census`
//! (`--write-list` writes the owed list from this tree, `--dump <file>` every stamp's state).

let private ROOT = "modules/dasLLAMA"
let private MODELS = "modules/dasLLAMA_LLM"
let private OWED_LIST = "modules/dasLLAMA/KERNEL_CELLS_OWED.txt"
let private AT = "ARCHITECTURE_GPU.md#gpu-backends"

let private REF_ENGINE = 1u
let private REF_HARNESS = 2u
let private REF_BENCH = 4u
let private REF_PERF = 8u
let private REF_TESTS = 16u
let private REF_MODELS = 32u
let private REF_USE = REF_ENGINE | REF_HARNESS | REF_BENCH | REF_PERF | REF_MODELS

//! a C++ module a build may lack: the name a `require` spells, the folder its library modules are required from, and
//! whether it is a GPU home - a module whose kernels are stamps
struct private Home {
    name : string
    cpp : string
    lib : string
    stamped : bool = true
}

def private homes : array<Home> {
    return <- [Home(name = "vulkan", cpp = "vulkan", lib = "vulkan"),
               Home(name = "cuda", cpp = "cuda", lib = "cuda"),
               Home(name = "metal", cpp = "das_metal", lib = "metal"),
               Home(name = "accelerate", cpp = "das_accelerate", stamped = false)]
}

def private home_of_lens(lens : string) : string {
    return "vulkan" if (lens == "[vk_dispatch]")
    return "cuda" if (lens == "[cuda_dispatch]")
    return "metal" if (lens == "[metal_dispatch]" || lens == "[metal_rail_dispatch]")
    return ""
}

struct private Stamp {
    home : string
    name : string
    file : string
    line : int
    serves : string   //! the stamp whose slot a `wg_twin_of` / `alt_of` stamp is swapped into, "" for a primary
    twin : bool       //! a `wg_twin_of` stamp: the lens gives it no dispatch function, so no test can call it
    refs : uint
    via : string   //! the first function of the engine, the models, the harness or the benchmarks that references the stamp
    used : bool    //! `refs` holds a use, or the stamp this one `serves` is used (`read_refs`)
    covered : bool //! a kernel cell reaches one of its dispatching functions, or it is a twin of a stamp one reaches (`twin_cells`)
}

struct private Census {
    stamps : table<string; Stamp>
    texts : table<string; string>     //! the global a Metal kernel's source text is in -> its stamp's key
    live_homes : array<string>
    skipped : array<string>
    unread : array<string>
    ms_compile : int
    ms_refs : int
    ms_cells : int
}

//! the census key and the tag of a `[kernel_stamp]` function; `key` empty where `fn` carries no tag. `compile_only`: the
//! function only builds its stamp's pipeline (`tag_stamp`), so a reference to it uses no stamp
def private stamp_tag(fn : Function?) : tuple<key : string; name : string; home : string; serves : string; twin : bool; compile_only : bool> {
    if (fn != null) {
        for (ann in fn.annotations) {
            continue if (ann.annotation.name != "kernel_stamp")
            let name = find_arg(ann.arguments, "name") ?as tString ?? ""
            let home = home_of_lens(find_arg(ann.arguments, "lens") ?as tString ?? "")
            let twin = find_arg(ann.arguments, "wg_twin_of") ?as tString ?? ""
            let alt = find_arg(ann.arguments, "alt_of") ?as tString ?? ""
            return (key = "{home}:{name}", name = name, home = home, serves = empty(twin) ? alt : twin, twin = !empty(twin),
                compile_only = find_arg(ann.arguments, "compile_only") ?as tBool ?? false)
        }
    }
    return (key = "", name = "", home = "", serves = "", twin = false, compile_only = false)
}

//! the path of `at`'s file under `modules/dasLLAMA/`, `dasLLAMA_LLM/` and its path there for a model's, "" outside both
def private module_path(at : LineInfo) : string {
    return "" if (at.fileInfo == null)
    let full = to_generic_path("{at.fileInfo.name}")
    let cut = find(full, "/{ROOT}/")
    return slice(full, cut + length(ROOT) + 2) if (cut >= 0)
    let model = find(full, "/{MODELS}/")
    return model < 0 ? "" : "{base_name(MODELS)}/{slice(full, model + length(MODELS) + 2)}"
}

def private ref_kind(path : string) : uint {
    return REF_ENGINE if (starts_with(path, "dasllama/"))
    return REF_HARNESS if (starts_with(path, "harness/"))
    return REF_BENCH if (starts_with(path, "benchmarks/"))
    return REF_PERF if (starts_with(path, "performance/"))
    return REF_TESTS if (starts_with(path, "tests/") || starts_with(path, "dasLLAMA_LLM/tests/"))
    return REF_MODELS if (starts_with(path, "dasLLAMA_LLM/"))
    return 0u
}

//! the engine files a cell's walk follows besides the test folder: the kernel-class files, where the pick helpers live
def private is_kernel_file(path : string) : bool {
    return false if (!starts_with(path, "dasllama/"))
    let b = base_name(path)
    return find(b, "_classes") >= 0 || find(b, "_kernels") >= 0 || find(b, "_seams") >= 0
}

//! whether this build carries the C++ module `cpp` - a one-line program that requires it compiles
def private home_built(cpp : string) : bool {
    var inscope access <- make_file_access("")
    let probe = "{getcwd()}/{ROOT}/__kernel_census_probe.das"
    set_file_source(access, probe, "options gen2\nrequire {cpp}\n")
    var ok = false
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            compile_file(probe, access, unsafe(addr(mg)), cop) $(cok; _program; _issues) {
                ok = cok
            }
        }
    }
    return ok
}

//! whether the file `path` cannot compile without the module `h`: a `require` no `?guard` stands before names the module
//! or its library, in the file or in a file of this module it requires that way
def private needs_module(path : string; h : Home; by_stem : table<string; string>; var seen : table<string; bool>) : bool {
    return seen?[path] ?? false if (key_exists(seen, path))
    seen[path] = false
    for (r in das_requires(path, false)) {
        let dep = by_stem?[trim_suffix(base_name(r), ".das")] ?? ""
        if (r == h.cpp || (!empty(h.lib) && starts_with(r, "{h.lib}/")) || (!empty(dep) && needs_module(dep, h, by_stem, seen))) {
            seen[path] = true
            return true
        }
    }
    return false
}

//! whether the tracked file `f` is a root of the census program: a file of the engine's, the harness's or the test folder's
//! top level (the expected-failure compile tests aside), any file under `benchmarks/` or `performance/`, or a model's
def private is_root_file(f : string) : bool {
    return false if (base_name(f) == "REVIEW.das")
    return !starts_with(f, "{MODELS}/tests/") if (starts_with(f, "{MODELS}/"))
    let rel = slice(f, length(ROOT) + 1)
    return true if (starts_with(rel, "benchmarks/") || starts_with(rel, "performance/"))
    let top = dir_name(rel)
    return top == "dasllama" || top == "harness" || (top == "tests" && !starts_with(base_name(f), "failed_"))
}

//! the root files, less the files that cannot compile without a module this build lacks
def private root_files(var census : Census) : array<string> {
    let tracked <- tracked_files(["{ROOT}/*.das", "{MODELS}/*.das"], "the kernel census")
    var files <- [for (f in tracked); f; where is_root_file(f)]
    let by_stem <- {for (f in tracked); trim_suffix(base_name(f), ".das") => f}
    for (h in homes()) {
        if (home_built(h.cpp)) {
            census.live_homes |> push(h.name) if (h.stamped)
            continue
        }
        var inscope seen : table<string; bool>
        let before = length(files)
        files |> erase_if() $(f) => needs_module(f, h, by_stem, seen)
        census.skipped |> push("this build has no '{h.cpp}' module - {before - length(files)} files that require it are not read")
    }
    sort(files)
    return <- files
}

def private root_text(files : array<string>) : string {
    return build_string() $(var w) {
        w |> write("options gen2\noptions _dasllama_internal = true\n")
        for (f in files) {
            let folder = length(starts_with(f, "{MODELS}/") ? MODELS : ROOT) + 1
            w |> write("require {slice(f, folder, length(f) - 4)}\n")
        }
    }
}

//! the root files an error of `issues` sits in - the location line under each `error[` line - for the next compile to leave out
def private failed_roots(files : array<string>; issues : string) : array<string> {
    let lines <- split(issues, "\n")
    let at <- [for (l, i in lines, count()); lines[i + 1]; where starts_with(l, "error[") && i + 1 < length(lines)]
    return <- [for (f in files); f; where find_index_if(at, $(l) => find(l, "/{f}:") >= 0) >= 0]
}

//! the census over one program of every root file; a root file that does not compile is left out, named in `unread`
def private compile_census(var census : Census; blk : block<(program : ProgramPtr) : void>) {
    var files <- root_files(census)
    let root = "{getcwd()}/{ROOT}/__kernel_census_root.das"
    var done = false
    while (!done) {
        var inscope access <- make_file_access("")
        set_file_source(access, root, root_text(files))
        using() $(var mg : ModuleGroup) {
            using() $(var cop : CodeOfPolicies) {
                cop.threadlock_context = true
                cop.ignore_shared_modules = true
                cop.auto_inline_functions = false
                cop.no_optimizations = true
                cop.export_all = true
                compile_file(root, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                    if (ok) {
                        invoke(blk, program)
                        done = true
                        return
                    }
                    var inscope bad <- failed_roots(files, string(issues))
                    if (empty(bad)) {
                        gate_finding(OWED_LIST, "the census program did not compile, and no root file is named in its errors: {first_error_line(string(issues))} ({AT})")
                        census.live_homes |> clear()
                        done = true
                        return
                    }
                    census.unread |> push_from(bad)
                    files |> erase_if() $(f) => has_value(bad, f)
                }
            }
        }
    }
}

//! every stamp of the engine: a `[kernel_stamp]` function whose class sits under `dasllama/`
def private read_universe(program : ProgramPtr; var census : Census) {
    program_for_each_module(program) $(mod) {
        for_each_function(mod, "") $(fn) {
            let tag = stamp_tag(fn)
            return if (empty(tag.key) || !starts_with(module_path(fn.at), "dasllama/"))
            if (!key_exists(census.stamps, tag.key)) {
                census.stamps[tag.key] = Stamp(home = tag.home, name = tag.name, file = "{ROOT}/{module_path(fn.at)}", line = int(fn.at.line))
            }
            if (!empty(tag.serves)) {
                census.stamps[tag.key].serves = tag.serves
                census.stamps[tag.key].twin = tag.twin
            }
        }
    }
}

//! the Metal kernels' source texts, each under the stamp its class makes: the lens puts a stamp's functions on the class's own line
def private read_texts(program : ProgramPtr; var census : Census) {
    let by_line <- {for (k, st in keys(census.stamps), values(census.stamps)); "{st.file}:{st.line}" => k; where st.home == "metal"}
    program_for_each_module(program) $(mod) {
        for_each_function(mod, "") $(fn) {
            return if (fn.classParent == null)
            for (ann in fn.annotations) {
                continue if (ann.annotation.name != "metal_kernel")
                let key = by_line?["{ROOT}/{module_path(fn.classParent.at)}:{int(fn.classParent.at.line)}"] ?? ""
                if (!empty(key)) {
                    census.texts[kernel_global_name(fn, ann.arguments, "_msl")] = key
                }
            }
        }
    }
}

//! the kind of the file a module is, by most of its own functions (a macro may add a function whose source is elsewhere): a generic instance lives in the module that instantiates it, and its references are
//! that module's, not the generic's
def private module_kind(mod : Module?) : uint {
    var votes : table<uint; int>
    for_each_function(mod, "") $(fn) {
        if (fn.fromGeneric == null) {
            votes[ref_kind(module_path(fn.at))]++
        }
    }
    var kind = 0u
    var most = 0
    for (k, n in keys(votes), values(votes)) {
        if (n > most) {
            kind = k
            most = n
        }
    }
    return kind
}

//! the references to stamps: every function and global initializer of the program, a stamp's own functions aside. A model's driver
//! names a kernel's source text: it compiles the kernels it dispatches into a kit of its own
def private read_refs(program : ProgramPtr; var census : Census) {
    program_for_each_module(program) $(mod) {
        let home_kind = module_kind(mod)
        for_each_function(mod, "") $(fn) {
            let kind = fn.fromGeneric != null ? home_kind : ref_kind(module_path(fn.at))
            return if (kind == 0u)
            let own = stamp_tag(fn).key
            let site = "{fn.name} at {module_path(fn.at)}:{int(fn.at.line)}"
            get_use_functions(fn) $(callee) {
                note_ref(census, callee, kind, own, site)
            }
            return if (kind != REF_MODELS)
            get_use_global_variables(fn) $(gv) {
                note_use(census, census.texts?["{gv.name}"] ?? "", kind, site)
            }
        }
        for_each_global(mod) $(gv) {
            let kind = ref_kind(module_path(gv.at))
            return if (kind == 0u)
            let site = "global {gv.name} at {module_path(gv.at)}:{int(gv.at.line)}"
            get_use_functions(gv) $(callee) {
                note_ref(census, callee, kind, "", site)
            }
        }
    }
    for (st in values(census.stamps)) {
        st.used = (st.refs & REF_USE) != 0u
    }
    for (st in values(census.stamps)) {
        continue if (st.used || empty(st.serves))
        st.used = (served_stamp(census, st).refs & REF_USE) != 0u
    }
}

//! the stamp a `wg_twin_of` / `alt_of` stamp serves, an empty one where the census holds none of that name
def private served_stamp(census : Census; st : Stamp) : Stamp =>
    census.stamps?["{st.home}:{st.serves}"] ?? Stamp()

def private note_ref(var census : Census; callee : Function?; kind : uint; own, site : string) {
    let tag = stamp_tag(callee)
    return if (empty(tag.key) || tag.key == own || ((kind & REF_USE) != 0u && tag.compile_only))
    note_use(census, tag.key, kind, site)
}

def private note_use(var census : Census; key : string; kind : uint; site : string) {
    census.stamps |> get(key) $(var st) {
        st.refs |= kind
        if (empty(st.via) && (kind & REF_USE) != 0u) {
            st.via = site
        }
    }
}

//! the kernel cells: each `[test]` of a cell-host file, walked through the test folder and the kernel-class files to the
//! stamp functions it reaches; one that only builds a pipeline is no cell
def private read_cells(program : ProgramPtr; hosts : array<string>; var census : Census) {
    var seen : table<uint64>
    var todo : array<Function?>
    program_for_each_module(program) $(mod) {
        for_each_function(mod, "") $(fn) {
            return if (!has_value(hosts, module_path(fn.at)))
            for (ann in fn.annotations) {
                if (ann.annotation.name == "test" && !key_exists(seen, intptr(fn))) {
                    seen |> insert(intptr(fn))
                    todo |> push(fn)
                }
            }
        }
    }
    while (!empty(todo)) {
        var fn = todo |> back()
        todo |> pop()
        get_use_functions(fn) $(c) {
            let tag = stamp_tag(c)
            if (!empty(tag.key)) {
                return if (tag.compile_only)
                census.stamps |> get(tag.key) $(var st) {
                    st.covered = true
                }
                return
            }
            let path = module_path(c.at)
            return if (key_exists(seen, intptr(c)) || !(starts_with(path, "tests/") || is_kernel_file(path)))
            seen |> insert(intptr(c))
            todo |> push(c)
        }
    }
}

//! a workgroup twin has its base stamp's kernel cell: the twin is the base's body on a smaller workgroup footprint, and the lens
//! gives it no function a test can dispatch. An alternate keeps a dispatch surface of its own and a cell of its own
def private twin_cells(var census : Census) {
    for (st in values(census.stamps)) {
        continue if (st.covered || !st.twin)
        st.covered = served_stamp(census, st).covered
    }
}

//! the cell-host files - the runner's `kernels`, `gpu-kernels` and `model-free` suites, the paths `suite_files` of
//! `tests/run.das` lists for each - as paths under `modules/dasLLAMA/`
def private cell_hosts : array<string> {
    let run = fread("{ROOT}/tests/run.das")
    var files : array<string>
    for (suite in ["kernels", "gpu-kernels", "model-free"]) {
        var inscope segs <- runner_arm(run, "def suite_files(", "name", suite)
        files |> push_from([for (s in segs); slice(s, length(ROOT) + 1); where ends_with(s, ".das") && starts_with(s, "{ROOT}/")])
    }
    if (empty(files)) {
        gate_finding("{ROOT}/tests/run.das", "the census reads no model-free suite file off suite_files - no stamp has a kernel cell ({AT})")
    }
    return <- files
}

//! the owed list's entries, `home:name` each; a `[home]` line opens a home's group
def private read_list(path : string) : array<string> {
    var out : array<string>
    return <- out if (!fexist(path))
    var home = ""
    for (raw in split(fread(path), "\n")) {
        let line = strip(raw)
        continue if (empty(line) || starts_with(line, "#"))
        if (starts_with(line, "[")) {
            home = slice(line, 1, length(line) - 1)
        } else {
            out |> push("{home}:{line}")
        }
    }
    return <- out
}

def private owed_keys(census : Census) : array<string> {
    var out <- [for (k, st in keys(census.stamps), values(census.stamps)); k; where st.used && !st.covered]
    sort(out)
    return <- out
}

//! the owed list of this tree written; a skipped home keeps the entries it had
def private write_list(census : Census; listed : array<string>) {
    var keep <- [for (k in listed); k; where !has_value(census.live_homes, split(k, ":")[0])]
    keep |> push_from(owed_keys(census))
    let text = build_string() $(var w) {
        w |> write("# The used kernel stamps with no kernel cell (KERNEL_CENSUS.das). A change to a listed stamp adds its cell and\n")
        w |> write("# removes its line; a line is added only with a new stamp.\n")
        for (h in homes()) {
            continue if (!h.stamped)
            w |> write("\n[{h.name}]\n")
            for (k in keep) {
                var inscope parts <- split(k, ":")
                w |> write("{parts[1]}\n") if (parts[0] == h.name)
            }
        }
    }
    if (!fwrite(OWED_LIST, text)) {
        gate_finding(OWED_LIST, "cannot write the owed list ({AT})")
    }
}

def private refs_word(refs : uint) : string => (refs & REF_TESTS) != 0u ? "only tests reference it" : "nothing references it"

//! the census's findings: an unused stamp, a used stamp with no cell off the list, and a list line the tree outgrew
def private check(census : Census; listed : array<string>) {
    for (u in census.unread) {
        gate_finding(u, "does not compile in the census program - its references are not read ({AT})")
    }
    var keys_sorted <- [for (k in keys(census.stamps)); k]
    sort(keys_sorted)
    for (k in keys_sorted) {
        let st = census.stamps?[k] ?? Stamp()
        if (!st.used) {
            gate_finding(st.file, st.line, "{st.home} stamp '{st.name}' is unused - the engine, the models, the harness and the benchmarks reference none of its functions and no model's driver compiles its source text, {refs_word(st.refs)}: delete it with its tests ({AT})")
        } elif (!st.covered && !has_value(listed, k)) {
            let what = st.twin ? "its base stamp '{st.serves}'" : "it"
            gate_finding(st.file, st.line, "{st.home} stamp '{st.name}' has no kernel cell - add a [test] to a model-free kernel file that dispatches {what} on synthetic data ({AT})")
        }
    }
    for (k in listed) {
        let home = split(k, ":")[0]
        continue if (!has_value(census.live_homes, home))
        let st = census.stamps?[k] ?? Stamp()
        if (empty(st.name)) {
            gate_finding(OWED_LIST, "'{k}' names no stamp of the engine - remove the line ({AT})")
        } elif (!st.used) {
            gate_finding(OWED_LIST, "'{k}' is unused - remove the line with the stamp ({AT})")
        } elif (st.covered) {
            gate_finding(OWED_LIST, "'{k}' has a kernel cell now - remove the line ({AT})")
        }
    }
}

def private summary(census : Census; listed : array<string>) {
    for (s in census.skipped) {
        to_log(LOG_WARNING, "kernel census: {s}\n")
    }
    for (h in census.live_homes) {
        var n = 0
        var used = 0
        var covered = 0
        var owed = 0
        var listed_n = 0
        for (k, st in keys(census.stamps), values(census.stamps)) {
            continue if (st.home != h)
            n++
            used += st.used ? 1 : 0
            covered += st.covered ? 1 : 0
            owed += st.used && !st.covered ? 1 : 0
            listed_n += has_value(listed, k) ? 1 : 0
        }
        to_log(LOG_INFO, "kernel census: {h} - {n} stamps, {used} used, {n - used} unused, {covered} covered, {owed} owed ({listed_n} listed)\n")
    }
    to_log(LOG_INFO, "kernel census: compile {census.ms_compile} ms, references {census.ms_refs} ms, cells {census.ms_cells} ms\n")
}

//! every stamp on a line of `path`: home, name, used, covered, what references it and where it is declared
def private dump_census(census : Census; path : string) {
    var keys_sorted <- [for (k in keys(census.stamps)); k]
    sort(keys_sorted)
    let text = build_string() $(var w) {
        for (k in keys_sorted) {
            let st = census.stamps?[k] ?? Stamp()
            let used = st.used ? "used" : "unused"
            let cell = st.covered ? "cell" : "no-cell"
            let serves = empty(st.serves) ? "" : " serves={st.serves}"
            w |> write("{st.home} {st.name} {used} {cell} refs={int(st.refs)}{serves} via={st.via} at={st.file}:{st.line}\n")
        }
    }
    fwrite(path, text)
}

//! the kernel census of this tree, its findings recorded; `write` writes the owed list instead of checking it, `dump` names a
//! file every stamp's state is written to ("" none)
def check_kernel_census(write : bool; dump : string = "") {
    var census : Census
    var t0 = ref_time_ticks()
    compile_census(census) $(program) {
        census.ms_compile = get_time_usec(t0) / 1000
        t0 = ref_time_ticks()
        read_universe(program, census)
        read_texts(program, census)
        read_refs(program, census)
        census.ms_refs = get_time_usec(t0) / 1000
        t0 = ref_time_ticks()
        read_cells(program, cell_hosts(), census)
        twin_cells(census)
        census.ms_cells = get_time_usec(t0) / 1000
    }
    let listed <- read_list(OWED_LIST)
    if (write) {
        write_list(census, listed)
    } else {
        check(census, listed)
    }
    dump_census(census, dump) if (!empty(dump))
    summary(census, listed)
}
