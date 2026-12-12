# dasLLVM module instructions

dasLLVM is the LLVM backend of daslang: the JIT, LLVM AOT objects, `-exe` and `-lib`, and
`[llvm_code]`. **How it is built and why is the `ARCHITECTURE*.md` set beside this file** - read
the section you are about to work in before writing code here. The rules that bind a diff are
`REVIEW.md` and its gates in `REVIEW.das`; planned work is `LEDGER.md`; `ENVIRONMENT.md` lists
every knob.

## Build IR with ir_dsl

**IR code that takes more than one line is written with `daslib/ir_dsl.das`, not with the raw
LLVM C API.** An `Ir` value carries its operators (`+`, `==`, `&`, ...) and the operations a
body needs - `field`, `load`, `load_ptr`, `store`, `offset`, `select`, `call`, `if_value`,
`ir_loop`, `throw_if`, `return_if` - so the code reads like the C++ it mirrors. `ir_at` builds
at the insertion point of a builder already in use (the emitter's `g_builder`); `ir_function`
defines a new internal function.

```das
// raw API: one expression over three lines
ann_data = LLVMBuildCall2(g_builder, g_fn_types[FN_JIT_AD_BY_SID],
    LLVMGetNamedFunction(g_mod, FN_JIT_AD_BY_SID),
    fixed_array(sid, get_context_param()), "")

// ir_dsl
ir_at(g_builder, null, null) {
    ann_data = call(FN_JIT_AD_BY_SID, [ir(sid), ir(get_context_param())]).v
}
```

- **The shape to replace**: raw `LLVMBuild*` or `LLVMConst*` calls that take more than one
  line - one expression wrapped over several lines, or two or more raw statements in a row
  that build at the same insertion point. A single raw statement on one line, alone, stays as
  it is: wrapping it in `ir_at` buys nothing.
- **When ir_dsl has no operation for the job, add one to `ir_dsl.das`** - a one-line `def` over
  the raw call, like the ones there - and use it. An existing helper serves as well:
  `build_jit_runtime_call`, `get_line_info_ptr`, `get_string_constant_ptr`, the `jit_fn_type`
  macro of `daslib/llvm_dsl.das`.
- **Outside the rule**: the bodies of `ir_dsl.das` and of the helpers above, the generated
  `bindings/`, and code that builds no instruction - types, attributes, metadata, debug info,
  module and function setup.

Every PR whose diff changes code under `daslib/` here runs the `ir-dsl-auditor` agent
(`skills/internal/make_pr.md`, the IR DSL audit row).
