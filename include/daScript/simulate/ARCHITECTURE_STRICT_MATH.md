# Simulate headers architecture - the strict math functions

Companion of `ARCHITECTURE.md`. The functions a program with `options strict_math` calls in place of
the C library, vecmath and the CPU's estimates, so that it computes the same bits on every box.
Which calls go to them is decided in `src/ast/ARCHITECTURE_STRICT_MATH.md`.

## What makes the bits the same {#strict-math}

IEEE 754 fixes the result of `+`, `-`, `*`, `/` and the square root to the bit. Everything else is a
library's choice, and libraries differ. So a strict function is made of those five, `floor`,
comparisons and moves of bits, in an order the source fixes, and every platform runs that source.
The functions live in `namespace das::strict` and are called by the interpreter and by both JITs.
They run in the thread's floating-point state: a host that changes the rounding mode or flushes
denormals to zero gets other bits.

`DAS_STRICT_MATH_FN1` and `DAS_STRICT_MATH_FN2` (`strict_math.h`) list the functions of one and of
two numbers. The declarations and the registration in `math` both expand the lists, so a name added
there exists for `float`, `double` and every vector.

A sum over lanes has one order too: two are `x + y`, three are `(x + y) + z`, four are
`(x + y) + (z + w)`, and a wide vector adds the sums of its quarters from left to right.

A NaN stays a NaN, and which one is not promised: x86 and ARM make different ones.

## The flags of the two source files {#strict-source-flags}

A compiler may fuse a product with a sum, reorder a sum, or drop a test for NaN, if its flags let
it. MSVC obeys a pragma inside the file under any flags. clang and gcc do not: with
`-ffp-contract=fast` or `-ffinite-math-only` on the command line the code generator does it to the
whole file, whatever the source says. So the build gives `strict_math.cpp` and
`strict_math_matrix.cpp` flags of their own, `-fno-fast-math -ffp-contract=off`, and the files
refuse to compile under fast math.

32-bit x86 code may compute on the x87 stack, which keeps more bits than a `float` or a `double` has
and rounds again when it stores. There the two files also get SSE2: `/arch:SSE2` for MSVC,
`-msse2 -mfpmath=sse` for gcc and clang, and they refuse to compile without it. MSVC takes the stack
even then for a short function that returns a `float`, and the product of `a * b + c` stays there
unrounded; so `mad` and `lerp` multiply with a vector instruction (`rounded_product`).

A host that compiles the sources with its own build does the same; `nano/sources.cmake` sets them
for a host that includes it.

## The elementary functions {#strict-elementary}

`src/simulate/strict_math.cpp` computes a `double` with the classical steps: bring the argument into
a short range, run a polynomial there, put the result back. Where one double is too short, two carry
the value as an unevaluated sum (`dd`), and `product` splits its factors instead of using a fused
multiply-add, because a box without the instruction would take a slow path or another result.

- `sin`, `cos`, `tan` of a large number multiply by a table of the bits of 2/pi, so the angle is
  exact up to the largest double.
- A `float` function computes in `double` and rounds once at the end. The error left is just above
  half a unit in the last place. `sin`, `cos`, `tan`, `exp`, `exp2`, `log`, `log2` and `pow` have
  shorter polynomials of their own for speed; the rest call the `double` function.
- A `double` function is not correctly rounded. The largest error is about one unit in the last
  place, for `atan2`; the others stay below 0.85.

A changed coefficient or a changed order of two operations is a new result. It is a change of what
`strict_math` promises, and the saved values of `tests/math_bits` show it.

## Matrices and quaternions {#strict-matrices}

`src/simulate/strict_math_matrix.cpp` includes vecmath once more, inside the namespace
`das_strict_vecmath`, with its scalar backend. That backend is plain C++ on four floats, so under
the flags above it answers alike everywhere, and the algorithms stay vecmath's own. The file exports
functions over arrays of floats, since its vector type is not the one the rest of the runtime uses.

`dag_vecMath_scalar.h` opens with `float_control(precise)`, and in clang that pragma turns
contraction back on whatever the command line says. A second pragma after it turns it off again.

## The twins {#strict-twins}

`aot_builtin_strict_math.h` makes a function of `math` from a function of numbers: `map1`, `map2`
and `map3` run it on each lane, `reduce` and `reduce2` hand it all lanes, `whole1` turns a vector
into a vector. A lane's result therefore never depends on the width of the vector it stands in.
`module_builtin_math_strict.cpp` registers them. The header belongs to AOT code as well, which calls
the twins by these names.

`mad` is a product and a sum, rounded twice, on every box. `smoothstep` divides first, as the one of
`math` does, and with both edges at `x` it answers as that one too: NaN for a `float`, 1 for the
lane of a vector (`smoothstep_lane`). `lerp` has a twin because the one of `math` stands in a
header, under the flags of the host that includes it. Its three operations are one instruction each,
so both JITs emit it in place.
