options gen2
options _dasllama_internal = true   // this file spawns fixtures; its own requires reach the audio_io leaf directly
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_audio_io
require dasllama/dasllama_gemma4a
require dasllama/dasllama_version
require daslib/fio
require daslib/strings_boost
require strings
require _compares
require _child_run   // ENTRY_REQUIRES, fixture_source, child_compile_cache, child_entry_program: the entry program the runner parsed

// Model-free contract cells for two facade-boundary pieces the escape-hatched suite cannot see
// from inside: the lint's ALLOWED set (a facade-only program with NO escape compiles), and
// load_audio_16k_mono's empty-on-failure contract that every caller must guard.

//! an engine-wide compile: the facade pulls every engine module, and the windows nightly runner compiles it in about two
//! minutes, so the cap sits well past that
let ENGINE_COMPILE_CAP_SEC = 480.0

def spawn_compile(requires : array<string>; tag : string) : tuple<rc : int; out : string> =>
    spawn_compile_only(fixture_source(requires), "lint_{tag}", ENGINE_COMPILE_CAP_SEC)

//! the entry program's compile: the file the runner compiled and its record where both stand, else the same text cold
def private spawn_entry_compile() : tuple<rc : int; out : string> {
    let cache = child_compile_cache()
    return spawn_compile([for (line in ENTRY_REQUIRES); line], "entries") if (empty(cache))
    return spawn_compile_file(child_entry_program(), ENGINE_COMPILE_CAP_SEC, cache)
}

//! a module requiring the macro module `macro_mod` beside the facade lint, holding `body`, compiled alone as `<macro_mod>_<tag>` (or
//! `file`) - in the run's temp folder, outside every test area, or in the folder `dir` below it where `dir` is set
def private spawn_macro_fixture(macro_mod, body, tag : string; dir : string = ""; file : string = "") : tuple<rc : int; out : string> {
    let lines = [
        "options gen2",
        "options _dasllama_internal = true",
        "",
        "require dasllama/dasllama_lint public",
        "require dasllama/{macro_mod}",
        "",
        body,
        "",
        "[export]",
        "def main() \{",
        "    print(\"ok\\n\")",
        "\}"]
    return spawn_compile_only(join(lines, "\n"), "{macro_mod}_{tag}", 120.0, dir, file)
}

//! the fixture `macro_mod` / `body`, compiled from `dir` / `file` as `spawn_macro_fixture` places it, must not compile, and its
//! refusal carries `want`
def private macro_refused(t : T?; macro_mod, body, tag, want : string; dir : string = ""; file : string = "") {
    let run = spawn_macro_fixture(macro_mod, body, tag, dir, file)
    t |> success(run.rc != 0, "{tag}: must not compile")
    t |> success(find(run.out, want) >= 0, "{tag}: the refusal says `{want}`: {run.out}")
}

//! a function global above the `[init, boot_restore]` function, and one below it where `below` is set: the annotation runs as the
//! parser reaches the function, so a global below it would get no guard - the macro refuses the module
def private boot_restore_body(below : bool) : string {
    let tail = below ? "\nvar private g_below = @@f_a" : ""
    return "def private f_a : int => 1\nvar private g_above = @@f_a\n\n[init, boot_restore]\ndef private restore_probe \{\}{tail}"
}

[test(description = "A spawned compile proves `[boot_restore]` refuses a module with a function-pointer global declared below the restore function, naming the order, and compiles the same module with every global above")]
def test_boot_restore_order_gate(t : T?) {
    t |> run("[boot_restore] refuses a function global declared below its restore function and compiles the module with every global above") @(t : T?) {
        macro_refused(t, "dasllama_boot_restore", boot_restore_body(true), "below", "is declared below the restore function")
        let good = spawn_macro_fixture("dasllama_boot_restore", boot_restore_body(false), "above")
        t |> equal(0, good.rc, "every global above the restore function compiles: {good.out}")
    }
}

[test(description = "A spawned compile proves `[lever]` refuses a getter that takes an argument and a getter with no declared result type, each naming the getter, and compiles a getter of no arguments and a declared result")]
def test_lever_getter_gate(t : T?) {
    t |> run("[lever] refuses a getter with an argument or an undeclared result, and compiles the declared form") @(t : T?) {
        macro_refused(t, "dasllama_lever", "[lever]\ndef probe(n : int) : bool => n > 0", "arg", "the getter `probe` takes no arguments")
        macro_refused(t, "dasllama_lever", "[lever]\ndef probe => true", "untyped", "the getter `probe` declares its result type")
        let good = spawn_macro_fixture("dasllama_lever", "[lever]\ndef probe() : bool => true", "good")
        t |> equal(0, good.rc, "a getter of no arguments and a declared result compiles: {good.out}")
    }
}

//! the converter `conv`, ahead of a mint-only fixture's declarations
let private MINT_CONV = "[mint_only(description = \"this converts a probe's x into its y\")]\ndef conv(x : int) : int => x + 1\n\n"

//! the mint-only fixture `{MINT_CONV}decls` must not compile, and its refusal carries `want`
def private mint_only_refused(t : T?; decls, tag, want : string; dir : string = ""; file : string = "") {
    macro_refused(t, "dasllama_mint_only", "{MINT_CONV}{decls}", tag, want, dir, file)
}

//! the mint-only fixture `{MINT_CONV}decls`, compiled from the folder `dir` (`file` named there where set), must compile
def private mint_only_compiles(t : T?; decls, tag : string; dir : string = ""; file : string = "") {
    let run = spawn_macro_fixture("dasllama_mint_only", "{MINT_CONV}{decls}", tag, dir, file)
    t |> equal(0, run.rc, "{tag}: compiles: {run.out}")
}

[test(description = "Spawned compiles prove `[mint_only]` refuses a bare annotation, a blank description, an argument it does not take and a known argument of the wrong type, and a call of a converter from a function without the annotation and its address taken there, each naming the function and the converter's description; and compiles a `[mint_only]` caller, a root's call and address-take of a converter, a lambda inside a root, a plain function calling the root and taking its address")]
def test_mint_only_gate(t : T?) {
    t |> run("[mint_only] refuses an annotation without a description, an argument it does not take, and a known argument of the wrong type") @(t : T?) {
        mint_only_refused(t, "[mint_only]\ndef bare(x : int) : int => x", "bare", "`bare` carries no description")
        mint_only_refused(t, "[mint_only(description = \"\")]\ndef blank(x : int) : int => x", "blank", "`blank` carries no description")
        mint_only_refused(t, "[mint_only(description = \"   \")]\ndef spaces(x : int) : int => x", "spaces", "`spaces` carries no description")
        mint_only_refused(t, "[mint_only(description = \"this converts x\", rot = true)]\ndef typo(x : int) : int => x", "typo", "`typo` carries the argument `rot`")
        mint_only_refused(t, "[mint_only(description = \"this converts x\", root = \"yes\")]\ndef rooty(x : int) : int => x", "root_type", "`rooty` carries the argument `root`")
        mint_only_refused(t, "[mint_only(description = 1)]\ndef numbered(x : int) : int => x", "desc_type", "`numbered` carries the argument `description`")
    }
    t |> run("a call or an address-take outside the mint is refused with the converter's description") @(t : T?) {
        mint_only_refused(t, "def serve(x : int) : int => conv(x)", "call", "`serve` calls `conv`, a [mint_only] function: this converts a probe's x into its y")
        mint_only_refused(t, "def grab : function<(x : int) : int> => @@conv", "addr", "`grab` takes the address of `conv`, a [mint_only] function")
    }
    t |> run("a [mint_only] caller, a root and a root's caller and address-taker compile") @(t : T?) {
        let decls = join([
            "[mint_only(description = \"this converts a probe's y into its z\")]",
            "def inner(x : int) : int => conv(x)",
            "[mint_only(root = true, description = \"this mints a probe\")]",
            "def mint(x : int) : int \{",
            "    let f = @@conv",
            "    let l = @(y : int) : int \{ return conv(y); \}",
            "    return inner(x) + invoke(f, x) + invoke(l, x)",
            "\}",
            "def serve(x : int) : int => mint(x)",
            "def take : function<(x : int) : int> => @@mint"], "\n")
        mint_only_compiles(t, decls, "good")
    }
}

//! a module declaring its own `mint_only` annotation, which the rule does not take for the mint
let private FAKE_MINT = "options gen2\nmodule fake_mint shared public\nrequire daslib/ast_boost\n[function_macro(name = \"mint_only\")]\nclass FakeMintOnly : AstFunctionAnnotation \{\}\n"

[test(description = "Spawned compiles prove the `[mint_only]` caller rule: a lambda in an unannotated one-line function is refused naming that function, a global initializer as top-level code, an unannotated generic by its own name, and a function carrying another module's `mint_only` annotation; an annotated generic called from a root and an unannotated overload of a converter's name compile")]
def test_mint_only_callers(t : T?) {
    t |> run("a lambda, a global initializer and an unannotated generic are refused, each named") @(t : T?) {
        mint_only_refused(t, "def wrap(x : int) : int => invoke(@(y : int) : int => conv(y), x)", "lambda", "`wrap` calls `conv`")
        mint_only_refused(t, "let private G = conv(1)", "global", "top-level code calls `conv`")
        mint_only_refused(t, "def gw(x) => conv(x)\ndef use_gw(x : int) : int => gw(x)", "generic", "`gw` calls `conv`")
    }
    t |> run("an annotated generic called from a root, and an unannotated overload, compile") @(t : T?) {
        mint_only_compiles(t, "[mint_only(description = \"this converts a probe's g\")]\ndef gm(x) => conv(x)\n[mint_only(root = true, description = \"this mints a probe\")]\ndef mint(x : int) : int => gm(x)", "annotated_generic")
        mint_only_compiles(t, "def conv(x : float) : float => x\ndef serve(x : float) : float => conv(x)", "overload")
    }
    t |> run("another module's `mint_only` annotation does not make its function part of the mint") @(t : T?) {
        let dir = path_join(test_temp_dir(), "fake_mint")
        mkdir_rec(dir)
        t |> success(fwrite(path_join(dir, "fake_mint.das"), FAKE_MINT), "the fake annotation's module is written")
        let body = join([
            "require fake_mint",
            "[dasllama_mint_only::mint_only(description = \"this converts a probe's x into its y\")]",
            "def conv(x : int) : int => x + 1",
            "[fake_mint::mint_only]",
            "def faker(x : int) : int => conv(x)"], "\n")
        macro_refused(t, "dasllama_mint_only", body, "fake", "`faker` calls `conv`", "fake_mint")
    }
}

[test(description = "Spawned compiles prove a caller in each test area - the tests, harness and benchmarks folders at any depth, a tool's tests folder and a tool's test_*.das file - is not checked, while near misses - a test_*.das below a tool's subfolder, a folder named like tests - and the same caller from the temp root are refused")]
def test_mint_only_test_areas(t : T?) {
    let decls = "def fixture(x : int) : int => conv(x)\ndef fixture_addr : function<(x : int) : int> => @@conv"
    t |> run("a caller in a test area compiles") @(t : T?) {
        mint_only_compiles(t, decls, "tests", "modules/dasLLAMA/tests")
        mint_only_compiles(t, decls, "harness", "modules/dasLLAMA/harness")
        mint_only_compiles(t, decls, "bench", "modules/dasLLAMA/benchmarks/sub")
        mint_only_compiles(t, decls, "tool_tests", "utils/dasllama-server/tests")
        mint_only_compiles(t, decls, "tool_file", "utils/dasllama-convert", "test_x.das")
    }
    t |> run("a near miss and the temp root are refused") @(t : T?) {
        let want = "`fixture` calls `conv`, a [mint_only] function"
        mint_only_refused(t, decls, "outside", want)
        mint_only_refused(t, decls, "tool_sub", want, "utils/dasllama-server/sub", "test_x.das")
        mint_only_refused(t, decls, "mytests", want, "modules/dasLLAMA/mytests")
    }
}

[test(description = "With `options _dasllama_internal` set, a file requiring the engine module `dasllama_version` directly compiles and reads `DASLLAMA_RELEASE`")]
def test_lint_escape(t : T?) {
    t |> run("options _dasllama_internal admits a direct engine require") @(t : T?) {
        t |> success(DASLLAMA_RELEASE >= 4, "engine version constant readable through the direct require")
    }
}

[test(description = "Spawned compiles prove the DASLLAMA001 allowed set: a program requiring the facade, scheduler, exchange schema and bench entries compiles clean, while a direct engine-internal require is refused with DASLLAMA001")]
def test_allowed_set_admits_the_entry_modules(t : T?) {
    t |> run("a program on the facade, scheduler, exchange and bench entries with no escape compiles") @(t : T?) {
        let r = spawn_entry_compile()
        t |> equal(0, r.rc, "facade + scheduler + exchange_schema + bench allowed: {r.out}")
        t |> success(find(r.out, "DASLLAMA001") < 0, "no lint finding on the entry modules")
    }
    t |> run("an engine internal with no escape does not compile") @(t : T?) {
        let r = spawn_compile(["require dasllama/dasllama_gguf"], "internal")
        t |> success(r.rc != 0, "internal require refused")
        t |> success(find(r.out, "DASLLAMA001") >= 0, "the finding names the rule: {r.out}")
    }
}

[test(description = "`load_audio_16k_mono` on a missing file returns an empty array rather than panicking")]
def test_load_audio_16k_mono_contract(t : T?) {
    t |> run("a missing or unreadable file decodes to an EMPTY array, never a panic") @(t : T?) {
        let samples <- load_audio_16k_mono("this-file-does-not-exist.wav")
        t |> equal(0, length(samples), "empty on a missing file")
    }
}

def private put_le(var b : array<uint8>; off : int; v : uint; nbytes : int) {
    for (i in range(nbytes)) {
        b[off + i] = uint8((v >> uint(i * 8)) & 0xFFu)
    }
}

//! A mono 8-bit PCM WAV of `data_bytes` samples at `rate` Hz. A rate of 1 is the decompression
//! bomb — miniaudio resamples it to 16 kHz, so a tiny file inflates into hours of PCM.
def fill_wav(var b : array<uint8>; rate : uint; data_bytes : int) {
    b |> resize(44 + data_bytes)
    b[0] = uint8('R'); b[1] = uint8('I'); b[2] = uint8('F'); b[3] = uint8('F')
    put_le(b, 4, uint(36 + data_bytes), 4)
    b[8] = uint8('W'); b[9] = uint8('A'); b[10] = uint8('V'); b[11] = uint8('E')
    b[12] = uint8('f'); b[13] = uint8('m'); b[14] = uint8('t'); b[15] = uint8(' ')
    put_le(b, 16, 16u, 4)
    put_le(b, 20, 1u, 2)
    put_le(b, 22, 1u, 2)
    put_le(b, 24, rate, 4)
    put_le(b, 28, rate, 4)
    put_le(b, 32, 1u, 2)
    put_le(b, 34, 8u, 2)
    b[36] = uint8('d'); b[37] = uint8('a'); b[38] = uint8('t'); b[39] = uint8('a')
    put_le(b, 40, uint(data_bytes), 4)
}

[test(description = "`decode_audio_16k_mono` decodes a short 8 kHz WAV within the frame cap, refuses a 1 Hz decompression-bomb WAV to empty before decoding, and treats cap 0 as unbounded")]
def test_decode_audio_frame_cap(t : T?) {
    t |> run("a well-formed clip under the cap decodes; a bomb over the cap decodes to EMPTY") @(t : T?) {
        let cap = 16000 * 10
        var ok : array<uint8>
        fill_wav(ok, 8000u, 8000)
        let good <- decode_audio_16k_mono(ok, cap)
        t |> success(!empty(good), "a short clip decodes ({length(good)} frames)")
        t |> success(length(good) <= cap, "the decode never exceeds the cap")
        var bomb : array<uint8>
        fill_wav(bomb, 1u, 4096)
        let refused <- decode_audio_16k_mono(bomb, cap)
        t |> equal(0, length(refused), "the length-probe refuses the bomb before decoding it")
        let uncapped <- decode_audio_16k_mono(ok, 0)
        t |> success(!empty(uncapped), "cap 0 is unbounded (the trusted-local-file path)")
        delete ok
        delete bomb
    }
}

[test(description = "`gemma4a_probe_proj_dim` returns 0 without panicking on a .dlim path, a missing file, and a file of non-GGUF bytes")]
def test_gemma4a_probe_rejects_non_gguf(t : T?) {
    t |> run("the audio probe returns 0 (never panics) on a .dlim path and on non-GGUF bytes") @(t : T?) {
        t |> equal(0l, gemma4a_probe_proj_dim("some-prepared-image.dlim"), "a .dlim is not a gguf")
        t |> equal(0l, gemma4a_probe_proj_dim("this-file-does-not-exist.gguf"), "a missing file is 0")
        let dir_r = create_temp_directory_result("dasllama_probe")
        if (dir_r is value) {
            let dir = unsafe(dir_r.value)
            let junk = path_join(dir, "junk.gguf")
            fwrite(junk, "not a gguf at all")
            t |> equal(0l, gemma4a_probe_proj_dim(junk), "non-GGUF bytes are 0, not a panic")
            rmdir_rec_result(dir)
        }
    }
}
