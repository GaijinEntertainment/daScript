options gen2
options force_inscope_pod
options indenting = 4

module jit_x64_hints shared private !inscope

//! Under dasAsm the hints an author wrote for LLVM reach the passes
//! of the compiler: a function with `hint(alwaysinline)` is spliced
//! into its callers as `[try_inline]` is, and a loop with
//! `[unroll_full]` unrolls, by `options loop_unroll_full`.

require daslib/ast
require daslib/ast_boost

let private ASM_JIT_DRIVER = "just_in_time_x64_asm"

[arch(at = "../ARCHITECTURE.md#loop-walk"), arch(at = "../ARCHITECTURE.md#llvm-hints")]
def public compiled_by_asm_jit(prog : ProgramPtr) : bool =>
    get_jit_driver(prog) == ASM_JIT_DRIVER

class private UseHints : AstVisitor {
    def override preVisitFunction(var fun : FunctionPtr) : void {
        if (fun.annotations |> has_hint_flag("alwaysinline")) {
            fun.moreFlags2.tryInline = true
        }
    }
}

[infer_macro(name = "use_llvm_hints"), arch(at = "../ARCHITECTURE.md#llvm-hints")]
class private UseHintsMacro : AstPassMacro {
    def override apply(prog : ProgramPtr; mod : Module?) : bool {
        return false if (!compiled_by_asm_jit(prog))
        if (prog._options |> find_arg("loop_unroll_full") is nothing) {
            compiling_program()._options |> add_annotation_argument("loop_unroll_full", true)
        }
        var v = new UseHints()
        make_visitor(*v) $(adapter) {
            visit_module(prog, adapter, mod)
        }
        unsafe {
            delete v
        }
        return false
    }
}
