# daslib architecture notes - the apply macros

Companion to `ARCHITECTURE.md` in this folder.

## apply {#apply}

- **`field` is a reference local, not the expression `value.field`.** With the expression, a
  lambda in the block copies the value - also one another macro makes after `apply` has
  run. `apply_imm` binds the expression and has that limit.
- **The value is bound by reference by node kind**: a variable, a field, an index, a swizzle,
  a pointer dereference, or a call whose function declares a `&` result. Anything else is
  copied once. The ref flag of the expression's type does not decide it: a struct function
  argument is a reference and carries no flag.
- **The block is inferred only where the macro puts it**: pasted per field, or passed to the
  helper when it uses `return`. Inferred as an argument (`canVisitArgument`), a `@@` or
  lambda literal in it is cut into a function before the macro binds the names it reads.
- **A block `apply_inline` pastes is marked generated**, so folding keeps it as a scope. Merged
  into one scope, the `field` locals of two fields are misread by the x64 JIT of dasAsm.
- **The six mark types are named by hand in four places**: `mark_zero`, `mark_expr`, the
  error text in `apply_shape`, and the `ApplyMacro` doc.
