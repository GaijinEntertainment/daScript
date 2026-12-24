# Simulate Headers Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc:
`ARCHITECTURE.md`.

**A diff that changes the signature, return type, overload set or existence of a C++ name
`daslib/aot_cpp.das` (repo root) writes into generated code, whole or built from a prefix, or what
that name does or returns, applies `daslib/REVIEW.md` (repo root) too; so does a diff that renames,
retypes or removes a flag or field a function under `daslib/` (repo root) reads.**

**A diff that adds, reorders or retypes a data member of a C++ type das binds through an annotation
applies `src/builtin/REVIEW.md` (repo root) too; so does a diff to a template in
`aot_builtin_jobque.h` that calls daslang code.**

**A diff that changes the layout of a struct or class a header under this folder declares - a
data member added, removed, reordered, renamed or retyped, a virtual overriding no base virtual
added, removed or reordered, or a base changed - names in the PR description the out-of-tree
modules it searched for a use of that type, and what it found.** Every header here ships with
the SDK.

**A diff that adds a virtual function overriding no base virtual, removes or reorders a virtual
function, or changes a virtual function's signature, in any class declared under this folder,
bumps `DAS_ABI_VERSION` (`include/daScript/ast/ast.h`) in the same change.** A slot added, moved
or re-signed in an existing vtable changes no class size, so only this counter makes the loader
refuse a shared module built against the old slot order.

**A diff that adds, removes, reorders or retypes a data member of a class declared under this
folder whose `sizeof` is listed in `das_abi_vintage` (`include/daScript/ast/ast.h`), of a base of
that class, or of a struct declared under this folder that the class holds by value, bumps
`DAS_ABI_VERSION` (same header) in the same change.** A member reordered, retyped, or added into
padding moves no size, so only that counter makes the loader refuse the stale shared module.

**A diff that adds a field to `CodeOfPolicies` (`code_of_policies.h`) adds it to
`DAS_MODULE_CACHE_POLICY_FIELDS` in `src/builtin/module_builtin_ast_serialize.cpp`, in the
same change** - that list drives both the module-cache record's policy stream and the compare
that refuses a record written under other policies, so a field missing from it is a policy the
cache silently ignores.

**A diff that adds a data member to a C++ type under this folder that das binds through an
annotation appends it after that type's last member, or bumps `LLVM_JIT_CODEGEN_VERSION`
(`modules/dasLLVM/daslib/llvm_jit_plan.das`) in the same change.** A cached JIT DLL binds the
members it read by offset; a member inserted before them moves every later one under code that
still uses the old offsets.

**A diff that changes `CodeOfPolicies`' layout or a field's meaning without changing its size - a
reorder, a repurpose, a member that lands in a padding pocket, the appended `bool` among them -
bumps `DAS_POLICIES_VERSION` (`code_of_policies.h`) in the same change.**
`CodeOfPolicies::expected_abi_stamp()` folds the version and the size alone, so a host built on
the old headers passes the stamp check and the library reads the new field off the host's
padding.

**A diff that hashes a table key hashes a builtin key type - one in `heap.h`'s
`makeTableKeyValueNode` list - as itself through `hash_function(context, key)` (`hash.h`),
and a handled key type as the value type its annotation's `makeValueType()` returns.** A
table grow rehashes every non-string key with `KeyHash` (`runtime_table.h`), so a site that
hashes a key type differently loses every key of that type at the first grow.

**A diff that changes `KeyHash` (`runtime_table.h`) or `WrapsBuiltinValue` (`cast.h`) states
in its own PR description which key types change hash value.**

**A diff that adds or changes a `cvt_*` inline in `aot.h` returns `vec4f` from it and gives it
a name no other `cvt_*` has - never an overload.** `vec4f` is the SIMD register; the
`vec2`/`vec3`/`vec4` types are structs of scalars, so a concrete return spills the lanes
through `v_extract_*` and the next conversion reloads them, and an overload set fed a `vec4f`
result is ambiguous - the emitter writes `cvt_pass(cvt_uint3(..))` for `x |> uint3 |> int3`.

The hot path, in the rules below, is a `SimNode::eval*` method, a helper such a method calls on
every evaluation, the dispatchers `Context::callOrFastcall` / `callWithCopyOnReturn` / `invoke` /
`invokeEx` (`simulate.h`), or a function or template under this folder that AOT-generated code calls
each time it evaluates the expression the call was generated for (`ARCHITECTURE.md#hot-path-model`).
Work that runs once per capacity change of a container is not on it.

**A diff that makes a hot-path body that already answered correctly cost more per evaluated
expression in the shipped build is a defect.**

**A diff that adds hot-path work - an added load, branch, call, copy or counter, a direct call
made indirect, a static dispatch made virtual, an unboxed value made a boxed round-trip, or an
operation replaced by one costlier in the shipped build - lands its entry under
`ARCHITECTURE_HOT_PATH.md#sanctioned-hot-path-additions` in the same diff: every piece of that work,
where it sits, why correctness requires it, and the rejected alternative, even when the
optimizer of the shipped build removes it.**

**A diff that adds hot-path work states in its PR description either that the compiled code of
the changed path is unchanged, or a measurement of that path against the code it replaces.**

**A diff whose added hot-path work costs more per evaluated expression only under a relaxed-math
or other non-default compiler flag states in its PR description which flag and how much.**

**A diff that makes a layout change to a `debug_info.h` struct states a per-consumer verdict
(updated / no change needed / rebuild required) in its own PR description: for the rtti binding
(`src/builtin/module_builtin_rtti.cpp`), for the AST serializer
(`src/builtin/module_builtin_ast_serialize.cpp`), for the das-side readers of the struct,
and for external-module rebuilds.**

**A `debug_info.h` layout change re-pins to the new layout every assertion in
`tests-cpp/small/test_debug_info_layout_pin.cpp` it makes false, and adds an `offsetof`
pin for each field it adds** - a field that lands in tail padding leaves `sizeof`
unchanged, so no other assertion in that file fails.
