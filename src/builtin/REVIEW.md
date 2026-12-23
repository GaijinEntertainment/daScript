# Builtin Modules Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
docs: `ARCHITECTURE.md`, `ARCHITECTURE_DASBIND.md`, `ARCHITECTURE_JOBQUE.md`.

**Weakening the bind-flavor scan in `review_nttp.das`, which `REVIEW.das` runs, is a defect - a
diff after which the scan flags fewer binds of the same tree weakens it.**

**A diff that adds a module under this folder adds it to the `require` list of `review_nttp.das`
in the same change - directly, or through the daslib wrapper that requires it.** The list sets
the modules the scan covers.

**A diff after which a module-cache record an older build wrote no longer matches what this
build writes bumps `getVersion()` (`include/daScript/ast/ast_serializer.h`) in the same change -
a field added, removed, reordered or re-typed in `module_builtin_ast_serialize.cpp`, an encoding
changed there, or a streamed annotation, function or type moved to another module.** Only the
version detects a change in record layout, an explicit `-module-cache <path>` record included. A
C++ layout change to a handled type or an AST class is not a record byte.

**A diff that streams or compares a `CodeOfPolicies` field in `module_builtin_ast_serialize.cpp`
outside `DAS_MODULE_CACHE_POLICY_FIELDS` is a defect - put the field on the list instead.** The
list drives both the record's policy stream and the compare that refuses a record written under
other policies, so a field handled outside it is written without being compared, or compared
without being written.

**A diff that stops a `DAS_MODULE_CACHE_POLICY_FIELDS` field from deciding which module-cache
record a compile reads clears the field in `keyedPolicies` (`module_builtin_ast_serialize.cpp`),
never where a caller uses the policies.** `keyedPolicies`
feeds the compare that refuses a record, the policy hash in the cache path of a script's
`compile_file` call, and the key of each module's record, which the JIT cache keys fold. A field
cleared for only some of them is keyed without being compared, or compared without being keyed.

**A diff that adds to `AstSerializer::serializeProgram`, `AstSerializer::serializeProgramImpl`
or `ModuleFileCache` (`module_builtin_ast_serialize.cpp`) a diagnostic the default build
compiles, without the serializer's `quietCache` gate - or drops that gate from one already
there - is a defect** - the module cache is on by default, so an ungated line prints on an
ordinary run.

**A diff that adds an `addExtern*` or `addInterop` call passes a `SideEffects` bit for every
effect its C++ function has - `modifyArgument` for a write through an argument, `modifyExternal`
for a read or write of state outside its arguments, `invoke` for a call of a block or function it
was handed - and `none` only when it has none.** The optimizer drops, or runs at compile time, a
call to a `none` function, so a wrong `none` loses a write.

**A diff that adds a builtin a `.das_module` descriptor can call, whose effect is a row in a
process-wide registration table, records each call between `begin_dynamic_module_recording`
and `end_dynamic_module_recording` (`module_builtin_fio.cpp`) as a manifest row that
`read_manifest` reads back and `init_dyn_modules` replays (`src/ast/dyn_modules.cpp`), in the
same change.** A warm start - one that replays the recorded manifest instead of running the
descriptor - lacks every effect the recorder did not see.

**A diff that moves a bind between modules - any `addExtern*` call whose module changes, or a
builtin whose `vector<T>` functions follow a type to another module - or changes the name a
bind registers under, the name string a `ManagedVectorAnnotation` or
`ManagedStructureAnnotation` is constructed with included, bumps `LLVM_JIT_CODEGEN_VERSION` in
`modules/dasLLVM/daslib/llvm_jit_plan.das` (repo root), in the same change.** The JIT's DLL
cache key folds the codegen version and each function's AST hash, never the module an extern
lives in or the name it binds under, so a cached DLL binds the old name and crashes on the hit.

**A diff that changes any flag a bind sets on its `Function` - `sideEffectFlags` included -
bumps `LLVM_JIT_CODEGEN_VERSION` in `modules/dasLLVM/daslib/llvm_jit_plan.das` (repo root), in
the same change.** A caller's JIT cache key folds the hashes of the functions
it calls but skips every builtin one, so a cached DLL keeps the code the old flag produced.

**A diff that changes how an `[extern]` call reaches its bind - `bindDynamicLibrary`, the
`FastCallWrapper` tables, the `systemV_extra` list (`generate_x86_64_calls.das`),
`Arm64Layout`, the `das_arm64_call` trampoline, or when `transformCall` declines, registers the
`__dasbind__` proxy, or retargets the call - updates
`ARCHITECTURE_DASBIND.md#interpreter-extern-call` in the same change.**

**A diff that changes what `ModuleFileCache::defaultPath`, `hostStamp`,
`ModuleFileCache::embeddedHostOptions` or `ModuleFileCache::unkeyedHostArgc` folds into the
module-cache key - the binary, the command
line, the environment names, or which script arguments count - updates
`ARCHITECTURE.md#default-module-cache-path` in the same change.** The key is what stops a native-compiled module serving a cross compile, so a
wrong description of it gets trusted.

**A diff that adds a `std::filesystem` call in `module_builtin_fio.cpp` passes every path into
it through `das_to_path` and every path out of it through `path_to_das`.** On Windows a path
built from a narrow string decodes through the ANSI codepage, so a UTF-8 name the codepage
cannot represent is misread on the way in and throws on the way out.

**A diff that adds a namespace-scope function not marked `static` to the `#else` branch of a
`DAS_NO_FILEIO` conditional in `module_builtin_fio.cpp` defines the same signature in that
conditional's `#if DAS_NO_FILEIO` branch, in the same change, as a stub that either returns
the answer the function gives when its operation fails or, if the function takes a
`Context *`, calls `throw_error_at` on that context.** The no-file-io build compiles only the
`#if` branches into a static library, so a missing stub passes CI's compile and fails only
when a console build, or the virtual host of `ci/build_eastl_config.sh no_fileio`, links a
caller.

**A diff that changes a C++ type das binds through an annotation with `addField` in this folder
and leaves a member whose type is a standard-library class other than `std::string`, or a
platform struct (a struct an OS or C runtime header declares) embedded by value, before the
last das-visible field (a field an `addField` call names) is a defect - declare that member
after that field.** A cross-compiled exe bakes the host's field offsets into the code it
generates, and the target's standard library sizes such a member differently, so every
das-visible field behind one is read at the wrong address.

**A diff that adds a member whose type is a standard-library class other than `std::string`, or
a platform struct (a struct an OS or C runtime header declares) embedded by value, to a type das
holds by value (`isLocal`, `canCopy` or `canMove` true in its annotation), or makes a type
holding one by-value, is a defect - build the type from fixed-width scalars and `std::string`,
and copy what das needs out of a platform struct instead of embedding one.** The exe bakes the
host's `sizeof` for such a type, so a target that sizes an embedded member differently gives
every das local of it the wrong length.

**A diff that changes the data-member order or data-member set of a C++ type das binds
through an annotation states its `--jit-check-abi` result for a cross target in its own PR
description.** `--jit-check-abi` compares each bound type's size and field offsets against the
cross target's; a native build and test never shows the mismatch.

**A `string` streamed in `module_builtin_ast_serialize.cpp` whose storage does not outlive the
module-cache record being written or read - a computed mangled name, a lookup key, a container
element, a field of a local - goes through `serializeTemp`, never plain `operator<<`.** The
string table holds pointers into the caller's own bytes, so an entry left pointing at a dead
local is what every later mention of that string writes or reads.

**A diff that adds a per-record table or vector the serializer numbers into
(`module_builtin_ast_serialize.cpp`) clears it in `AstSerializer::clearNodeIds`, in the same
change.** A later compile reuses a freed address, so a table that outlives its record answers a
new node with the old node's number or name.

**A diff that reads a writing `SerializationStorageVector`'s `buffer` outside
`AstSerializer::serializeProgram` (`module_builtin_ast_serialize.cpp`) - to hand the bytes out,
hash them, or write them - calls `flush()` first.** The writer grows the vector by doubling and
counts the bytes in `writePos`, so before a flush the vector is longer than the stream.

**A diff to `module_builtin_jobque.cpp` or to a template in
`include/daScript/simulate/aot_builtin_jobque.h` (repo root) that calls daslang code (a block, a
lambda, a callback) while its C++ frame holds an object whose destructor unlocks a mutex, returns
a jobserver token, unlinks a `JobStatus` from the tracking list, or frees items a container owns
runs that call under `context->runWithCatch`, calls `context->rethrow()` only after that object's
scope has closed, and never throws from a destructor.** With exceptions off a panic is a longjmp
that runs no destructor (`ARCHITECTURE_JOBQUE.md#invoke-under-catch`,
`ARCHITECTURE_JOBQUE.md#with-block-references`).
