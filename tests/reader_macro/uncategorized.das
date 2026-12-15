options gen2

require dastest/testing_boost public
require daslib/ast
require daslib/rtti
require strings

def private compile_issues(t : T?; name : string) : string {
    var text = ""
    using() $(var cop : CodeOfPolicies) {
        using() $(var mg : ModuleGroup) {
            var inscope access <- make_file_access("")
            let path = "{get_das_root()}/tests/reader_macro/{name}"
            compile_file(path, access, unsafe(addr(mg)), cop) $(ok; _program; issues) {
                t |> success(!ok, "{name} must not compile")
                text = clone_string(string(issues))
            }
        }
    }
    return text
}

[test(description = "a macro module that registers one reader macro name twice fails to compile with a message, not a crash")]
def test_duplicate_reader_macro(t : T?) {
    let issues = compile_issues(t, "_dup_reader_main.das")
    t |> success(find(issues, "can't add reader macro dup to module _dup_reader") >= 0, issues)
}

[test(description = "a macro module that registers one typeinfo macro name twice fails to compile with a message, not a crash")]
def test_duplicate_typeinfo_macro(t : T?) {
    let issues = compile_issues(t, "_dup_typeinfo_main.das")
    t |> success(find(issues, "can't add type info macro dup to module _dup_typeinfo") >= 0, issues)
}
