# scale-fuzz - does the compiler scale with code size?

Compiles and simulates existing programs with every statement repeated N times, or every
expression nested N deep, and flags the ones whose compile or simulate time grows faster than
the code, or that stop compiling once they are bigger.

```
daslang utils/internal/scale-fuzz/main.das -- --dir tests --factors 1,10,100 --threads 8
daslang utils/internal/scale-fuzz/main.das -- --file tests/language/control_flow.das --factors 1,1000
```

Each file is compiled once per factor, smallest first, in a subprocess capped by `--timeout`
and `--memcap`. A file that fails unscaled is skipped - it is a negative test or needs a
project. The summary lists:

| Finding | Meaning |
|---|---|
| `SCALED-FAIL` / `SCALED-CRASH` / `SCALED-TIMEOUT` | compiles at 1, fails at a larger factor: a fixed limit, a stack or a crash that size reaches |
| `SCALED-SIMFAIL` | compiles and simulates at 1; at a larger factor it compiles but `simulate` fails |
| `SUPERLINEAR slope S` | between the two largest factors the compile time grew as `factor^S`, `S` over `--slope` (default 1.15), and took at least `--min-time` seconds |
| `SUPERLINEAR-MEM slope S` | the compile's peak memory above the first factor grew as `factor^S` between the two largest factors, `S` over `--mem-slope` (default 1.15), by at least `--min-mem` MB (default 32); Linux only, read from `/proc/self/status` |
| `SUPERLINEAR-SIM` / `SUPERLINEAR-SIM-MEM` | the same two tests on `simulate` of the compiled program, measured on their own: building the SimNode tree and running the init script |

A failed `simulate` never hides a compile result: the compile tests still run on every factor
that compiled, and the `-SIM` tests use only the factors that also simulated. `simulate` runs
the program's init script, so a `-SIM` finding can be the program's own init code doing more
work at a larger factor; profile one before blaming the SimNode build.

One JSON line per file - every factor's status, seconds and first error - goes to
`--out` (default `utils/internal/scale-fuzz/__results.jsonl`).

## How a file is scaled

Nothing is rewritten on disk. The driver compiles the file with `scale_fuzz_macro.das` added
as an extra module (`add_extra_module`), so every program can be scaled without a `require`.
The macro is a `[dirty_infer_macro]`: after the first inference pass it repeats every
statement of every block of the module named by `DAS_SCALE_FUZZ_FILE`, `DAS_SCALE_FUZZ` times,
and marks the functions for inference again. Copy k of a block is a renamed lane - a local `v`
declared in copy k is `v_scaleK` and copy k of the later statements reads `v_scaleK` - so each
lane keeps the original's data flow: a run of lets in front of an `if` becomes N times longer,
not N times wider.

Not copied: `return`, `break`, `continue`, `goto`, a label, `assume`, a statement that holds a
label or a `goto` (labels are unique per function), and in an `[inline]` function a statement
that holds a `return` (its early returns are part of the `[inline]` contract), a statement
that holds a `delete`, and the statements of a `while` body - a copied step can restart
what the loop's condition tests, and a pure function the optimizer folds at compile time
would then never return. Class constructors and finalizers and instances of other modules'
generics are not scaled.

Because the copies are made after the first inference pass, a lowered form - a lambda's
generated function, an expanded macro - is shared by the copies rather than generated again
for each. A finding that does not reproduce in plain source is a macro artifact; repeat the
statements by hand to confirm one before chasing it.

## What is repeated

`--kinds` (`DAS_SCALE_FUZZ_KINDS`) picks it, comma-separated; the default is `stmts`:

| Kind | Copies |
|---|---|
| `stmts` | every statement of every block, as renamed lanes (above) |
| `funcs` | every plain function, as `f_scaleK` - not generated, not an instance, method, lambda, constructor, finalizer, init or shutdown, and with no annotation but `export`, `test` or `unused_argument` |
| `structs` | every plain structure, as `S_scaleK` - not a class, not annotated, and outside any inheritance |
| `fields` | every field of those structures, as `f_scaleK` - not one that carries annotations, which a macro cannot copy |
| `globals` | every global, as `g_scaleK` - not an annotated one, nor one whose initializer holds a label |
| `exprs` | the outermost scalar `+`, `-` or `*` of each expression, as that expression repeated under the operator - not one that holds a label or a call, which would run once per copy |
| `depth` | every typed value expression nested inside itself: its shallowest subexpression of the same type is replaced by the whole expression, N times, so `p.n` becomes `p.n.n.n`, `a[i]` becomes `a[a[a[i]]]`, `f(x)` becomes `f(f(f(x)))` |
| `chain` | a dependency chain N long: each plain structure gets `S_scale_chainK` copies that each hold the previous one by value, and each plain function, generic and instance of such a generic forwards its call through N renamed wrappers, the last of which keeps the original body |
| `all` | all of the above |

`depth` grows the nesting, not the width: a cost exponential in the depth of some expression
form shows up as a timeout or a slope far over 2 at small factors - use factors like `1,4,8,12`.
It nests only expressions built from value forms (field, index, call, operator, cast, literal and
the like), never into a block or a lambda, and an expression whose type the first inference pass
left unresolved stays as it is. A reference subexpression is replaced only by a reference, or by
a value where the called function takes that argument by value. The nested program is compiled
and simulated, never run, so what it would compute does not matter; `[init]` and `[finalize]`
functions are not nested, since `simulate` runs the init script. Nesting can still trip a
check whose answer depends on values: a lint like the table-lookup collision, or constant
folding that now evaluates an invalid input - read a `SCALED-FAIL` before chasing it.

`chain` grows how many declarations depend on each other in a row, so it finds the costs that
grow with the length of a dependency chain: a pass per link, or a query that walks the whole
chain from each link.

A function under a macro annotation (anything but `export`, `test` and `unused_argument`), or
generated by a macro (a lambda's function aside), is left alone by every kind: the macro owns its
shape. Declarations are copied from the untouched originals and nothing refers to a copy, so each
kind grows the program by the factor and the kinds do not multiply each other.

## Narrowing a finding down

- `--no-inline` turns off the `[inline]` and auto inliners, to tell inliner growth from the rest.
- `--log-optimization` prints the optimizer log of the compile - which callee splices how often.
- `DAS_SCALE_FUZZ_LINES=<from>-<to>` limits the copies to the functions declared on those lines,
  lambdas included; bisect it when a finding needs no single named function.
- `DAS_SCALE_FUZZ_DUMP=1` prints every scaled function as source.
- `DAS_SCALE_FUZZ_FUNC=<name>` limits the copies to the functions of that name:
  ```
  DAS_SCALE_FUZZ=8 DAS_SCALE_FUZZ_FUNC=guarded_first DAS_SCALE_FUZZ_FILE=<file> \
      daslang utils/internal/scale-fuzz/main.das -- --compile <file> --result r.json
  ```
  `--compile` is the child mode the driver runs: one compile and one `simulate`, the result
  written as JSON.

A loop of the compiler whose rounds grow with the code (an infer pass, an optimizer or an
inline round) shows up as a superlinear time slope; a structure that grows with the code it
sees - a copy per use, a table per node - as a superlinear memory slope.
