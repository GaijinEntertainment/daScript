options gen2

module _jit_children public

require daslib/ast
require daslib/fio
require strings
require dastest/testing_boost
require daslib/strings_boost

//! what the jit_tests files that start daslang children share: where
//! they write, how they run a child and read its lines, and the names
//! of the artifacts a build leaves

let OUTPUT_DIR = test_temp_dir()

//! true where the LLVM JIT compiles this program. These files build
//! what only that JIT writes, so under another JIT driver they skip
//! as they do interpreted
def llvm_jit_enabled() : bool => jit_enabled() && jit_driver() == "just_in_time"

let FIXTURE_DIR = "{get_das_root()}/tests/jit_tests"

let WASM_LOWERING_FIXTURE = "{get_das_root()}/tests/jit_tests/_wasm_lowering_fixture.das"

let TWO_POW_112 = "f0x77800000"

//! no DLL cache; module cache on, so the emitter compiles once a run
let NO_DLL_CACHE_JIT = "-dasroot \"{get_das_root()}\" -jit -jit-no-cache"

def spawn_child(cmd : string; var lines : array<string>; timeout_sec : float = 300.0) : int {
    let rc = unsafe(popen_timeout(shell_command("{cmd} 2>&1"), timeout_sec) $(f) {
        if (f == null) {
            return
        }
        while (!feof(f)) {
            let ln = strip(fgets(f))
            if (!empty(ln)) {
                lines |> push("{ln}")
            }
        }
    })
    return rc
}

def has(lines : array<string>; needle : string) : bool {
    for (ln in lines) {
        if (find(ln, needle) >= 0) return true
    }
    return false
}

//! the lines holding `needle`, and `also` when one is named
def count_with(lines : array<string>; needle : string; also : string = "") : int {
    var n = 0
    for (ln in lines) {
        if (find(ln, needle) >= 0 && (empty(also) || find(ln, also) >= 0)) {
            n++
        }
    }
    return n
}

//! runs `cmd` in `OUTPUT_DIR`, where the child's module cache lands
def spawn_in_temp(cmd : string; var lines : array<string>) : int {
    mkdir_rec(OUTPUT_DIR)
    return spawn_child("{shell_cd(OUTPUT_DIR)} && {cmd}", lines)
}

//! runs `cmd` in the das root, where a child resolves repo paths
def spawn_in_root(cmd : string; var lines : array<string>) : int {
    mkdir_rec(OUTPUT_DIR)
    return spawn_child("{shell_cd(get_das_root())} && {cmd}", lines, 600.0)
}

//! the IR lines `cmd`, run in the das root, dumps to `path`
def child_ir(t : T?; cmd, path : string) : array<string> {
    remove(path)
    var lines : array<string>
    let rc = spawn_in_root(cmd, lines)
    t |> equal(rc, 0, join(lines, "\n"))
    return <- split(fread(path), "\n")
}

def shared_artifact(stem : string) : string {
    let plat = get_platform_name()
    if (plat == "windows") {
        return "{stem}.dll"
    }
    return plat == "darwin" ? "{stem}.dylib" : "{stem}.so"
}


def static_artifact(stem : string) : string =>
    get_platform_name() == "windows" ? "{stem}.lib" : "{stem}.a"
