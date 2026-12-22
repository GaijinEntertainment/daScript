options gen2
options indenting = 4
options strict_smart_pointers = true

module dasllama_lint shared private

//! dasLLAMA facade lint - default-on, required by every dasllama engine module.
//! DASLLAMA001 (macro_error, code 50503): a consumer requires a dasLLAMA internal
//! directly - by name, or by a path that resolves into the module tree. The public entry
//! points are ``dasllama/dasllama`` (the facade) and ``dasllama/dasllama_core`` (the facade without file decoders), ``dasllama/dasllama_host`` (a C host surface's state), ``dasllama/dasllama_scheduler`` (serving),
//! ``dasllama/dasllama_exchange`` (the tune-sidecar exchange), ``dasllama/dasllama_bench``
//! (the benchmark rows) and, by path, ``performance/box_ident.das`` (the engine-free box probes:
//! the box tag, the CPU brand, the RAM, the WMI query). Engine files, in-module tests and harnesses
//! opt out per file via ``options _dasllama_internal = true``.

require daslib/ast_boost
require strings
require daslib/fio

let private ALLOWED_DASLLAMA : table<string> <- {
    "dasllama", "dasllama_core", "dasllama_host", "dasllama_llm", "dasllama_llm_engine", "dasllama_llm_adapter", "dasllama_scheduler", "dasllama_exchange", "dasllama_exchange_schema", "dasllama_bench", "dasllama_lint", "box_ident"
}

[lint_macro]
class DasllamaLintMacro : AstPassMacro {
    def override apply(prog : ProgramPtr; mod : Module?) : bool {
        let opted_out = prog._options |> find_arg("_dasllama_internal") ?as tBool ?? false
        if (opted_out) return true
        let tm = prog.getThisModule
        if (tm == null) return true
        // requires parsed from other source-compiled modules in the same program are theirs to answer for
        var module_files : table<string>
        let primary = string(tm.fileName)
        if (!empty(primary)) module_files |> insert(primary)
        for_each_function(tm, "") $(fn) {
            if (fn.at.fileInfo != null && fn._module == tm) {
                module_files |> insert(string(fn.at.fileInfo.name))
            }
        }
        prog |> for_each_require_declaration() $ [unused_argument(req_name, file, pub)] (rmod, req_name, file, pub, at) {
            if (rmod == null || at.fileInfo == null || !key_exists(module_files, string(at.fileInfo.name))) return
            let mname = string(rmod.name)
            if (key_exists(ALLOWED_DASLLAMA, mname)) return
            // the tree is the boundary, not the name: a path-require resolving into
            // modules/dasLLAMA is the same breach through the side door (case-folded: Windows
            // and macOS resolve a lowercased path, and a user's own dasllama_* module outside
            // the tree is theirs)
            let inside_tree = find(to_lower(to_generic_path(string(rmod.fileName))), "modules/dasllama/") >= 0
            if (!inside_tree) return
            prog |> macro_error(at,
                "DASLLAMA001: require of dasLLAMA internal '{mname}' - the public surface is require dasllama/dasllama or dasllama/dasllama_core (+ dasllama/dasllama_llm_adapter for serving, dasllama/dasllama_exchange for the sidecar exchange, dasllama/dasllama_bench for the benchmark rows, performance/box_ident.das by path for the box probes). A symbol the facade lacks means the facade is missing it: add it to dasllama_core.das. Engine/test escape: options _dasllama_internal = true.")
        }
        return true
    }
}
