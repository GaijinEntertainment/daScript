//! STYLE030 is reported for: non-public 'require X' that is entirely
//! unused - no symbol from X (or anything it re-exports) is
//! referenced - and stays silent on a module whose typedef is the
//! only thing the file names from it, on a module whose type is named
//! only inside typeinfo or in a compiled-out static_if branch, and on
//! a module whose function,
//! generic, global, enumeration, bitfield or typedef is named only in
//! a generic body nothing instantiates.
options gen2
options auto_inline_functions = false   // lint fixtures assert SOURCE shapes; splices rewrite them
options _nolint = "STYLE042"
// STYLE030: non-public 'require X' that is entirely unused — no symbol from X
// (or anything it re-exports) is referenced. Drop it.
//
// This is the fully-unused sibling of STYLE029 (transitive-only). The same
// pessimistic guards suppress false positives:
//   * direct use of any of X's own symbols
//   * X provides any compile-time macro (call/reader/variant/for_loop/typeinfo/
//     type/pass/capture/simulate) — fires by syntax / installs a pass, leaving
//     no traceable symbol reference
//   * X has an [init] function (side effects on load)
//   * a lifecycle hook is reachable only through X (dropping X drops it)
//   * builtin facade re-exports (no source file) don't count as "used"
//
// Without a recompile-verify (which a lint pass can't do), the macro guard is
// what makes this safe: e.g. `require daslib/style_lint` below installs a
// [lint_macro] and references nothing, yet must NOT be flagged.

expect 31209:1

require daslib/style_lint       // [lint_macro] module — pass-macro guard must NOT flag it
require daslib/ast_verify       // [post_rewrite_macro]/[post_compile_macro]/[simulate_macro] module — the pass-macro guard covers those lists too, must NOT flag it
require _style030_unused        // genuinely unused source module (FIRES)
require _style029_direct        // used directly — must NOT fire
require _style030_finalize_only // lifecycle-hook-only module ([finalize]) — must NOT fire
require _style030_hook_umbrella // nothing referenced, but its [init] dependency is reached only through it — must NOT fire
require _style030_alias_target  // the struct both facades alias, used by type — must NOT fire
require _style030_alias_facade  // only its typedef is named, as a declared type — must NOT fire
require _style030_alias_ctor_facade // only its typedef is named, as a constructor — must NOT fire
require _style030_body_function // named only in an uninstanced generic body — must NOT fire
require _style030_body_generic  // named only in an uninstanced generic body — must NOT fire
require _style030_body_global   // named only in an uninstanced generic body — must NOT fire
require _style030_body_enum     // named only in an uninstanced generic body — must NOT fire
require _style030_body_bitfield // named only in an uninstanced generic body — must NOT fire
require _style030_body_tuple    // named only in an uninstanced generic body — must NOT fire
require _style030_typeinfo_struct // its struct is named only inside typeinfo — must NOT fire
require _style030_typeinfo_enum // its enumeration is named only inside typeinfo — must NOT fire
require jobque                  // its handled type is named only inside typeinfo — must NOT fire
require _style030_dead_branch   // its struct is named only in a branch not taken — must NOT fire

[export]
def use_them() : int {
    var declared : Style030Alias
    declared.x = style029_direct_value()
    let made = Style030CtorAlias()
    return declared.x + made.x
}

[export]
def names_the_tree_loses() : int {
    static_if (typeinfo builtin_module_exists(no_such_module)) {
        var gone : Style030DeadBranch
        return gone.x
    }
    return (typeinfo sizeof(type<Style030TypeinfoStruct>)
        + typeinfo sizeof(type<Style030TypeinfoEnum>)
        + typeinfo sizeof(type<JobStatus>))
}

def body_names(x) {
    let t = Style030BodyTuple(x, 1.0)
    let b = Style030BodyBits.a
    return (style030_body_function_value(x) + style030_body_generic_value(x)
        + STYLE030_BODY_GLOBAL + int(Style030BodyEnum.one) + t._0 + (b.a ? 1 : 0))
}
