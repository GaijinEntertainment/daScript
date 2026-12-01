options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_mint_only shared public

require dasllama/dasllama_lint public
require daslib/ast
require daslib/ast_boost
require daslib/ast_cursor
require daslib/fio
require strings

//! `[mint_only(description = "this converts <what> into <what>")]` on a function that writes weight bytes from one layout
//! into another; `[mint_only(root = true, description = "...")]` on a function that IS a mint - it writes one home's image
//! or lane off the source file. A `[mint_only]` function is called, or has its address taken, only from inside a
//! `[mint_only]` function (a root or not); a root is callable from anywhere. The description is required and names what
//! the function converts, for the refusal a caller outside the mint reads. A caller in a test area (`TEST_AREAS`) is
//! not checked.
[function_macro(name = "mint_only")]
class private MintOnlyMacro : AstFunctionAnnotation {
    def override apply(var func : FunctionPtr; var group : ModuleGroup; args : AnnotationArgumentList; var errors : das_string) : bool {
        for (arg in args) {
            let known = (arg.name == "description" && arg.basicType == Type.tString) || (arg.name == "root" && arg.basicType == Type.tBool)
            if (!known) {
                errors := "mint_only: `{func.name}` carries the argument `{arg.name}` - the annotation takes `description` (a string) and `root` (a bool)"
                return false
            }
        }
        if (empty(strip(find_arg(args, "description") ?as tString ?? ""))) {
            errors := "mint_only: `{func.name}` carries no description - write [mint_only(description = \"this converts <what> into <what>\")], the sentence a caller outside the mint is refused with"
            return false
        }
        return true
    }

    [arch(at = "../ARCHITECTURE_IMAGE_SERVING.md#serving-image-mint-only")]
    def override verifyCall(var call : ExprCallFunc?; var args : AnnotationArgumentList; progArgs : AnnotationArgumentList; var errors : das_string) : bool {
        return true if (find_arg(args, "root") ?as tBool ?? false)
        let caller = mint_caller(call.at)
        return true if (caller.mint || in_test_area(call.at))
        errors := mint_refusal(caller.name, "calls", call.func, args)
        return false
    }
}

//! the files whose code the rule does not check, as globs over the lowercased `/`-separated path: tests, harnesses and
//! benchmarks sit on no load path, so a fixture there may call a converter
let private TEST_AREAS = ["**/modules/dasllama/tests/**", "**/modules/dasllama/harness/**", "**/modules/dasllama/benchmarks/**",
                          "**/utils/dasllama-server/test_*.das", "**/utils/dasllama-server/**/tests/**",
                          "**/utils/dasllama-convert/test_*.das", "**/utils/dasllama-convert/**/tests/**"]

//! true where the file holding `at` - the caller's own file, the function whose declaration holds the use - sits in a test area
def private in_test_area(at : LineInfo) : bool {
    return false if (at.fileInfo == null)
    let path = to_lower(to_generic_path(string(at.fileInfo.name)))
    for (area in TEST_AREAS) {
        return true if (match_glob(area, path))
    }
    return false
}

//! the `[mint_only]` declaration on `fn`, or null
def private mint_only_decl(var fn : Function?) : AnnotationDeclaration const? {
    let ann = find_annotation(fn, "mint_only")
    return ann != null && ann.annotation._module.name == "dasllama_mint_only" ? ann : null
}

//! true where `at` lies inside the declaration `fn` spans, in its own file
def private spans(fn : Function?; at : LineInfo) : bool =>
    fn.atDecl.fileInfo != null && fn.atDecl.fileInfo == at.fileInfo && cursor_inside(int(at.line), int(at.column), fn.atDecl)

//! the function of the module being compiled whose declaration holds `at` - the outermost, the earliest start and on a tie the
//! latest end, so a lambda's call answers to the function it is written in - and whether any function holding it is `[mint_only]`
def private mint_caller(at : LineInfo) : tuple<name : string; mint : bool> {
    var name = ""
    var start = 0xfffffffffffffffful
    var finish = 0ul
    var mint = false
    for_each_function(compiling_module(), "") $(fn) {
        if (spans(fn, at)) {
            mint ||= mint_only_decl(fn) != null
            let d = fn.atDecl
            let fs = (uint64(d.line) << 32ul) | uint64(d.column)
            let fe = (uint64(d.last_line) << 32ul) | uint64(d.last_column)
            if (fs < start || (fs == start && fe > finish)) {
                start = fs
                finish = fe
                name = string(root_generic(fn).name)
            }
        }
    }
    return (name = name, mint = mint)
}

//! the refusal a use of the `[mint_only]` function `callee` outside the mint reads
def private mint_refusal(caller, verb : string; callee : Function?; args : AnnotationArgumentList) : string {
    let who = empty(caller) ? "top-level code" : "`{caller}`"
    let what = find_arg(args, "description") ?as tString ?? ""
    return "{who} {verb} `{root_generic(callee).name}`, a [mint_only] function: {what}. A .dlim is served as stored and weights are converted in the mint alone, so a [mint_only] function is reached only from another [mint_only] function. Where {who} writes weight bytes inside a mint, annotate it [mint_only(description = ...)], or [mint_only(root = true, description = ...)] where it is the mint itself; otherwise serve the image's bytes as stored (ARCHITECTURE_IMAGE_SERVING.md#serving-image-mint-only)"
}

//! a non-root `[mint_only]` function's address taken outside a `[mint_only]` function: `@@fn`, a hook registration
class private MintOnlyAddrScan : AstVisitor {
    def override preVisitExprAddr(var expr : ExprAddr?) : void {
        return if (expr.func == null)
        let decl = mint_only_decl(expr.func)
        return if (decl == null || (find_arg(decl.arguments, "root") ?as tBool ?? false))
        let caller = mint_caller(expr.at)
        return if (caller.mint || in_test_area(expr.at))
        compiling_program() |> macro_error(expr.at, mint_refusal(caller.name, "takes the address of", expr.func, decl.arguments))
    }
}

[lint_macro]
class private MintOnlyLint : AstPassMacro {
    def override apply(prog : ProgramPtr; mod : Module?) : bool {
        var scan = new MintOnlyAddrScan()
        make_visitor(*scan) $(adapter) {
            visit(prog, adapter)
        }
        unsafe {
            delete scan
        }
        return true
    }
}
