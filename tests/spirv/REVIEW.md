# tests/spirv Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
docs: `modules/dasSpirv/ARCHITECTURE.md`, `modules/dasSpirv/ARCHITECTURE_COOPMAT.md`. Shared
emitter rules: `modules/REVIEW_SHADER_EMITTERS.md` - apply that list with this one.

A fixture, in every rule below, is a `*_spv` global or a `*_words` function holding the SPIR-V words
a `[test]` asserts on.

**A diff that adds a fixture outside a file marked `options no_aot` adds its `add_set` row in
`uncategorized.das` - the list the opcode census sums - in the same change, and a diff that removes
a row removes the fixture with it.** A fixture with no row is outside the census, so an opcode
nothing declares can be emitted unnoticed.

**Weakening either direction of the census assert - every emitted opcode is in the declared
set, every declared opcode is emitted - is a defect.**

**Each `[test]` a diff adds or changes that validates a fixture's words, or the validate wrapper it
calls, asserts on the words, with `op_has_operand(words, SpvOp.Capability, ...)`, every capability
the emitted module must declare other than `Shader`.** `validate_spirv` skips where the tool is
absent or predates an extension, so a spirv-val-only assertion can check nothing.

**Each `[test]` a diff adds or changes that validates a fixture's words, or the validate wrapper it
calls, asserts the module version on `words[1]`.** `validate_spirv` checks the words against the
target env it was given, not against the version the fixture is expected to emit.

**Each `[test]` a diff adds or changes that validates a fixture's words, or the validate wrapper it
calls, passes a `target_env` that admits the module version the fixture emits: `vulkan1.1`, the
default, admits SPIR-V 1.3 and below; `vulkan1.2` up to 1.5; `vulkan1.3` up to 1.6.**

**A diff that adds a fixture over the marker structs - empty CPU stand-ins that name a device-side
tile - of a kernel under `modules/dasLLAMA/dasllama/` (repo root), when an existing fixture has the
same set, deletes the existing one, or changes it to a set some kernel there still instantiates, in
the same change.** Two fixtures over one set let one keep a set no kernel instantiates and still
report green.

**A diff that adds or changes a fixture, or a `[test]` asserting on one, runs `daslang
dastest/dastest.das -- --test tests/spirv --isolated-mode` from the repo root on a box that resolves
`spirv-val`, green - every `[test]` passes and none prints `spirv-val not found locally` - and names
the run in the PR.** CI resolves no `spirv-val`, so a module the validator rejects reds nowhere but
on that box.
