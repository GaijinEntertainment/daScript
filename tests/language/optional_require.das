options gen2
options _nolint = "STYLE030"   // every guarded require here IS the test, used or not
require dastest/testing_boost public

// Optional require: `require ?guard target` loads *target* when
// *guard* is available. A plain-name guard is STRICT: available = the
// guard module is registered (a linked C++ module) — never the
// target's resolvability (module source dirs exist in every checkout,
// so a fallback would defeat "loaded only when <mod> is linked"
// guards like sql_boost's `require ?sqlite`). A skipped require is
// silent — even if *target* does not exist. The
// guard-present-but-target-missing case still errors with 20605
// (verified by hand; module-resolution failures fire before the
// `expect` line parses, so that case is not expressible as a cant_
// test).
require ?math math                                  // guard present (a builtin) -> target loaded
require ?no_such_guard_xyz no_such_target_also_xyz  // guard absent, target unresolvable -> skipped
// guard absent -> SKIPPED even though the target resolves (strict
// plain guards); the non-load IS the test
require ?no_such_guard_pkg _optional_require_fixture
// PATH guard (contains '/'): availability = the guard's OWN file
// resolves; the rail for pure-das packages (nothing C++ to guard on)
// and cross-package dependency witnesses.
// path guard resolves -> target loaded
require ?daslib/fio _optional_require_fixture_pathguard
// path guard unresolvable -> SKIPPED even though the target file
// resolves
require ?daslib/no_such_file_xyz _optional_require_fixture_skipme
// %/-rooted guards: grammar-legal require_module_name forms the
// pre-parse require scanner must scan identically to
// ast_requireModule (it once stopped at '%', mangling guard AND
// target) %/ guard resolves -> loaded; referenced under static_if
// alone, whose builtin_module_exists is true once a run promoted the
// fixture
require ?%/tests/language/_optional_require_fixture.das _optional_require_fixture_pctguard
// %/ guard unresolvable -> SKIPPED, target file resolves
require ?%/tests/language/no_such_file_xyz.das _optional_require_fixture_pctskip
// NEGATED guard: `require ?!guard target` loads the target when the
// guard is ABSENT - the else branch of a guarded require, for a
// fallback that must not load beside the thing it stands in for.
// guard absent -> target loaded
require ?!no_such_guard_xyz _optional_require_fixture_negated
// guard present -> SKIPPED, silently: the target does not resolve
require ?!math no_such_target_negated_xyz
// a negated PATH guard reads the same way: resolves -> skipped
require ?!daslib/fio no_such_target_negated_path_xyz
// unresolvable -> loaded
require ?!daslib/no_such_file_xyz _optional_require_fixture_negated_path
// requires _optional_require_fixture_hidden PRIVATELY: the
// module_exists visibility pin below
require _optional_require_fixture_private

[test(description = "a present plain guard loads its target, and static_if over an absent guard drops its branch before names resolve")]
def test_optional_require_guard(t : T?) {
    // builtin_module_exists is the same availability primitive the
    // require guard uses.
    t |> success(typeinfo builtin_module_exists(math))
    t |> success(!typeinfo builtin_module_exists(no_such_guard_xyz))
    // static_if over an absent guard drops its branch *before name
    // resolution*, so the undefined symbol below is never resolved. This
    // is the invariant that lets a guarded require pair safely with a
    // guarded use of the (possibly-unloaded) target's symbols.
    static_if (typeinfo builtin_module_exists(no_such_guard_xyz)) {
        undefined_symbol_in_dead_branch_xyz()
    } else {
        t |> success(true)
    }
}

[test(description = "a resolvable path guard loads its target, an unresolvable one skips it, and module_exists answers only for modules this module can see")]
def test_optional_require_path_guard(t : T?) {
    // path guard resolved (daslib/fio is always mounted): the target
    // loaded and its symbols work
    t |> equal(_optional_require_fixture_pathguard::pathguard_marker(), 43)
    t |> success(typeinfo builtin_module_exists(_optional_require_fixture_pathguard))
    //! module_exists is scoped to what THIS module can see, not the
    //! process registry - a loaded das target and a required builtin
    //! answer true, a skipped target and an unrequired name answer false
    t |> success(typeinfo module_exists(_optional_require_fixture_pathguard))
    t |> success(typeinfo module_exists(math))
    t |> success(!typeinfo module_exists(_optional_require_fixture_skipme))
    t |> success(!typeinfo module_exists(no_such_guard_xyz))
    static_if (typeinfo module_exists(_optional_require_fixture_pathguard)) {
        t |> equal(_optional_require_fixture_pathguard::pathguard_marker(), 43)
    } else {
        this_symbol_must_never_resolve_module_exists_xyz()
    }
    //! the half that separates module_exists from builtin_module_exists:
    //! a module another module requires privately is IN the program (the
    //! registry says so) and NOT visible from here
    t |> equal(_optional_require_fixture_private::private_marker(), 46)
    t |> success(typeinfo builtin_module_exists(_optional_require_fixture_hidden),
                 "a privately required module is in the process registry")
    t |> success(!typeinfo module_exists(_optional_require_fixture_hidden),
                 "and module_exists answers for THIS module's view, where it is not visible")
    static_if (typeinfo module_exists(_optional_require_fixture_hidden)) {
        this_symbol_must_never_resolve_hidden_xyz()
    } else {
        t |> success(true)
    }
    // path guard unresolvable: the require was SKIPPED even though the
    // target file exists on disk — the pin for path-guard semantics (a
    // plain-name guard would have loaded it via the fallback)
    t |> success(!typeinfo builtin_module_exists(_optional_require_fixture_skipme))
    static_if (typeinfo builtin_module_exists(_optional_require_fixture_skipme)) {
        this_symbol_must_never_resolve_xyz()
    } else {
        t |> success(true)
    }
}

[test(description = "a %/-rooted path guard loads its target when the root is mounted and skips it when the guard file does not resolve")]
def test_optional_require_pct_path_guard(t : T?) {
    // %/-rooted guards resolve only when the harness mounts the source
    // root (the wasm suite runs from a different root, where the require
    // self-skips) — so the positive assertions ride the static_if
    // pairing. The scanner-parity pin does NOT live here: a regressed
    // collector mangles guard AND target and fails LOUDLY with 20605 at
    // require time on native lanes, before any static_if is seen.
    static_if (typeinfo builtin_module_exists(_optional_require_fixture_pctguard)) {
        t |> equal(_optional_require_fixture_pctguard::pctguard_marker(), 44)
    } else {
        t |> success(true)   // %/ mount absent on this harness — the require self-skipped
    }
    // %/-rooted path guard unresolvable: skipped despite the target file
    // existing on disk
    t |> success(!typeinfo builtin_module_exists(_optional_require_fixture_pctskip))
    static_if (typeinfo builtin_module_exists(_optional_require_fixture_pctskip)) {
        this_symbol_must_never_resolve_pct_xyz()
    } else {
        t |> success(true)
    }
}

[test(description = "an absent plain-name guard skips its target even though the target file resolves")]
def test_optional_require_strict_plain_guard(t : T?) {
    // plain guard absent -> the require was SKIPPED even though the
    // target file resolves — the pin for strict plain-name guards (the
    // old resolvability fallback loaded it, which defeated "loaded only
    // when <mod> is linked" guards on module-less builds)
    t |> success(!typeinfo builtin_module_exists(_optional_require_fixture))
    static_if (typeinfo builtin_module_exists(_optional_require_fixture)) {
        this_symbol_must_never_resolve_strict_xyz()
    } else {
        t |> success(true)
    }
}

[test(description = "a negated guard loads its target when the guard is absent and skips it when the guard is present, for a plain guard and a path guard")]
def test_optional_require_negated_guard(t : T?) {
    t |> equal(_optional_require_fixture_negated::negated_marker(), 48)
    t |> success(typeinfo module_exists(_optional_require_fixture_negated))
    t |> equal(_optional_require_fixture_negated_path::negated_path_marker(), 49)
    t |> success(!typeinfo module_exists(no_such_target_negated_xyz))
    t |> success(!typeinfo module_exists(no_such_target_negated_path_xyz))
}
