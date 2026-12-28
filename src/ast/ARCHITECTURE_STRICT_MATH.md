# src/ast architecture notes - strict math

Companion to `ARCHITECTURE.md` in this folder. What `options strict_math` does to a program before
any tier builds code for it. The functions it calls are in
`include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md`.

## A function is strict, fast or neither {#float-mode}

Without the option a program promises that the interpreter, dasAsm and dasLLVM agree on one box.
`strict_math` promises the same bits on every box. It is a module option, and
`CodeOfPolicies::strict_math` turns it on for the whole program. The two mark a module
(`Module::strictMath`); `options fast_math` marks its module too (`Module::fastMath`). One module
cannot ask for both, and the policy beats a module's `fast_math`.

`Function::getFloatMode` answers for one function:

- the module its source stands in decides. A copy of a function - an instance of a generic, a method
  of a `struct template` - belongs to the module that made it, so `Function::clone` writes the mode
  of the original into the copy (`Function::strictMath`, `Function::fastMath`). An original without
  a mode leaves the choice to the module that made the copy;
- a lambda, a generator, the finalizer of either and an `@@` function are made from a block, so they
  carry the mode of the function the block stood in, in the same two marks (`inheritFloatMode`);
- with no option anywhere the mode is unspecified. `options fast_math` of the main module is also a
  switch for the whole program, and it reaches the unspecified functions and no strict one.

The mode decides which `math` functions a call finds (`#twin-swap`), which folds the optimizer
makes, and which calls the inliner splices (`ARCHITECTURE_INLINE_PASS.md#float-mode-boundary`).
dasLLVM reads it too: it decides whether an instruction may round differently.

A strict function pins the sign of a zero as well, so `x + 0.0` stays an addition. The bits of a
NaN are pinned nowhere.

Under the policy a compile neither promotes nor reuses a shared module, because the body in the
process may be one that another compile made without the policy. A program that `make_program`
builds names a module by a pointer, and a shared one it takes from the process keeps the body it
has.

AOT is outside the promise. The flags of the host's C++ compiler decide whether `a * b + c` of the
generated code rounds once or twice, and nothing in the program can see them.

## A call from strict code finds the strict twin {#twin-swap}

`math` registers a second, private set of its functions under the prefix `__strict_`
(`STRICT_MATH_PREFIX`). Where inference resolves a call in a strict function to a builtin of
`math`, `Function::getStrictReplacement` looks up the twin with the same arguments and the call
takes it. The call keeps the name it was written with, which is what the shader emitters go by. A
function without a twin gives the same bits everywhere already, as `sqrt`, `floor` and `min` do.

An `_est` or `_std` function may answer an estimate from a table inside the CPU, so in strict code
it is the exact function of the same name: `rcp_est` is `rcp`, `atan_est` is `__strict_atan`.

Inference swaps the calls the strict function was written with. A splice copies calls that are
resolved already and nothing infers them again, so the inliner swaps them (`StrictTwinCalls`) when
it finishes a strict caller, ahead of the folding. That is how an unspecified helper becomes strict
where it was inlined. Called and not inlined, it stays as it was compiled.

A default argument is cloned into the caller, where `InferTypes::bindNames` has given its calls the
full names of the functions they resolved to. So a default argument of a strict library stays strict
in a plain caller, and `canCallPrivate` lets every module reach a twin by its name. An operator has
no name to keep: `m * v` in a default argument follows the caller. So does the whole initializer of
a field, which is copied without the names into a structure that another module derives, and into
the code that makes a `[no_default_initializer]` structure.
