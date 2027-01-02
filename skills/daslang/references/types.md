# Types

Statically typed, everything zero-initialized.

## Type catalog

| Group | Types |
|---|---|
| Workhorse scalars | `bool`, `int`, `uint`, `int64`, `uint64`, `float`, `double`, `string` |
| Vectors | `int2/3/4`, `uint2/3/4`, `float2/3/4` |
| Ranges | `range`, `urange`, `range64`, `urange64` |
| Storage scalars | `int8`, `uint8`, `int16`, `uint16` - no arithmetic of their own |
| 16/8-bit lattice | `float16` (`half`), `half2/3/4/8`, `short2/3/4/8`, `ushort2/3/4/8`, `byte2/3/4/8/16`, `ubyte2/3/4/8/16` |
| Nominal | `enum`, `bitfield`, `struct`, `class`, `typedef distinct` |
| Structural | `tuple`, `variant`, fixed arrays `T[N]` |
| Containers | `array<T>`, `table<K;V>`, `table<T>` (set form) |
| Callable | `block`, `lambda`, `function` - see closures.md |
| Indirection | `T?` pointer, `T&` reference, `T?#` temporary, `smart_ptr<T>`, `iterator<T>` |
| Mutable string | `das_string`, a bound C++ `std::string`; compares with `string` directly, never wrapped in `string(...)` |

A struct with no fields and a tuple with no elements have size 0, and an element has to take up
memory: `array<NoFields>`, `NoFields[3]` (error 30112), `table<int; NoFields>` (30254) and
`tuple<int; NoFields>` (30260) do not compile. A set is `table<int>`. A struct field and a
`variant` case of such a type are fine.

The first five groups pass by value, everything else by reference; `string` is immutable, a
`const char*`.

## Literals

| Literal | Type |
|---|---|
| `34` | `int` |
| `075` | `int` - NOT octal, this is 75; leading zeros are insignificant |
| `0xFF00A120` | `uint` - hex is unsigned by default; write `int(0x3F)` for `int` |
| `'a'` | `int` - character literals are integers |
| `34u` / `13l` / `0xFF00A120ul` / `32u8` | `uint` / `int64` / `uint64` / `uint8` |
| `1.52`, `1.0f`, `1.e-2` | `float` |
| `1.52d`, `1.e2lf` | `double` |
| `1.5h` | `float16` |

Strings use `"..."`, may span lines, escapes `\a \b \f \n \r \t \v \\ \" \' \? \xHH`, octal
`\0`-`\377`, `\uHHHH \UHHHHHHHH`, and interpolate `{expr}` with an optional format spec (`"{pi:5.2f}"`). A nested
literal inside an interpolation stays plain - `"{s == "abc"}"`; escaping it (`"{s == \"abc\"}"`)
is a syntax error.

**Character literals take the same C escapes**, minus `\u` / `\U`: `'\0'` is `0`, `'\x41'` and
`'\101'` are `65`. A string is NUL-terminated, so `"a\0b"` is `"a"`.

## Conversions

**No implicit value-to-value conversion**: `int + float` is a compile error. Cast by calling the
target type - `float(i)`, `int(3.7)` truncates toward zero - any numeric to any numeric.

Bare *integer literals* promote to a known target type when the value fits: local/global
initializers, struct field declarations, struct-ctor field values, variant-arm and tuple-element
values, `=`, `:=`, compound assignment, either side of a binary operator, `return`. Call
arguments, parameter defaults, and `<-` do **not** promote - write `foo(1.0)`, never `foo(1)`.
In a binary operator a literal adapts first - `-1`, `~1`, `(1 + 1)` count, since they are built
from literals - so in `31 - clz(0xFF)` the `31` becomes uint and the result is uint.
In a shift or rotate only the count adapts: with `let N = 5`, `1u << N` is uint. A scalar shifted
by a runtime count of another type is an error - write `1u << uint(n)`.
When neither side is a literal and no operator accepts the two types as written, an int or uint
constant the compiler can evaluate - `int(2)`, a `typeinfo` result, a builtin called on
constants - takes the other operand's type: `f *= int(2)`, `long_length(a) * typeinfo sizeof(T)`.
A named constant counts (`let N = 3`: `f * N` is float); a runtime int never does.
`options promote_folded_int_constants = false` turns this off.

Integer and bitfield targets are range-checked (`var d : uint8 = 256` is an error);
`float`/`double` targets always accept, so a literal above 2^24 silently loses precision in a
`float`. Enums cast out with `int(e)`; back in needs `unsafe(reinterpret<Color>(1))`.

To text: `string(x)` or interpolation. There is no cast back - `int("123")` and `bool(x)` do
**not** exist; use `to_int` / `try_to_int` (strings.md) and `x != 0`.

## Vectors, swizzles, and the 16/8-bit lattice

Swizzles read in any order (`v.zyx`); only sequential ones are writable - `w.xy =
float2(9.0, 8.0)` on a `float4 w`.

`xyzw` caps at 4 lanes. Vectors also take OpenCL `.s` swizzles - `s` plus one hex lane digit per
output lane, repeats allowed (`v.s3210`, `b16.sf`); 8- and 16-lane forms add `.lo` / `.hi`. The
two namespaces never mix in one mask.

Lattice vectors are tightly packed (`half3` is 6 bytes) and pass by value. `byte` is **signed**
int8, `ubyte` unsigned. Up to 16 bytes a constructor takes one scalar per lane or one for
every lane - a `float`, `double`, `int`, `uint` or the lane's own type
(`short2(int16(1), int16(-1))`, `half4(1.5h)`). A wider one takes one scalar for every lane: an
`int`, `uint` or the lane's own type, and for half lanes a `float`, `double` or `float16`
(`byte32(int8(5))`, `half16(1.5)`).

- **fp16 arithmetic is closed**: `half4 * half4 + half4` is a `half4`, bit-identical to native
  fp16. `half4(f4)` / `float4(h4)` convert; `half8(lo_float4, hi_float4)` packs.
- **The integer families add, subtract and multiply**: `+ - *`, unary `-` and `+= -= *=`,
  each lane wrapping to its width; `/` is a compile error. Widen (`int4(b4)` sign-extends,
  `uint4(us4)`) and narrow (`short4(i4)`, C truncation) with the target constructor, or
  saturate (`short4_sat`, `byte8_sat`). The other signedness at the same width keeps the bits
  (`ubyte8(b8)`, `short4(us4)`). `<< >> & | ^` and compound assigns work, scalar `int` shift
  count masked to the lane width. `abs` (`require math`) takes `byteN` / `shortN` and wraps
  (`-128` stays `-128`).
- Unsigned lanes add `avg(a, b)` - `(a + b + 1) >> 1` without overflow, so it rounds up - and
  `sub_sat(a, b)` - `a - b` clamped at zero.
- 16-lane 8-bit forms carry exact dot products (`idot4(a, b)` -> `int4`, `idot4(acc, a, b)`
  accumulates, `idot(a, b)` reduces to one `int`) and `shuffle(lut, idx)` - bytes out of a
  16-entry `byte16` by `ubyte16` index. `idot2(a, b)` / `idot2(acc, a, b)` dot `short8` lanes
  in pairs into `int4`, wrapping.
- Built-in byte interleaves on two `byte16` or two `ubyte16`: `zip_low(a, b)` is `a[0], b[0],
  a[1], b[1], .. a[7], b[7]`, `zip_high(a, b)` the same over lanes 8-15, `unzip_even(a, b)` the
  even lanes of `a` then of `b`, `unzip_odd(a, b)` the odd lanes. `prefetch(p)` hints that
  memory at `p` is about to be read; it reads nothing, so any pointer is safe to pass.

Every float, int, uint, half, short, ushort, byte and ubyte vector compares lane by lane:
`cmp_eq`, `cmp_ne`, `cmp_lt`, `cmp_le`, `cmp_gt`, `cmp_ge` return a mask whose lane is all ones
where the comparison holds and zero where it does not. An integer vector's mask is its own
type; `floatN` / `vfloatN` give `intN` / `vintN`, `halfN` gives `shortN`. `select(mask, a, b)`
takes each bit from `a` where the mask bit is set, else from `b`:
`select(cmp_gt(a, b), a, b)` is the lane-wise maximum.

Wide vectors - `vfloat8`, `vfloat16`, `vint8`, `vint16`, `vuint8`, `vuint16` - hold 8 or 16
lanes of 32 bits and pass by value. `vfloat8(1.0)` copies one scalar to every lane, the 8- or
16-argument form takes one scalar per lane (any numeric scalar is cast to the lane type),
`vfloat8()` is zeros, `vfloat8(lo4, hi4)` / `vfloat16(lo8, hi8)` / `vfloat16(q0, q1, q2, q3)`
join halves or quarters, and `v[i]` is one lane. `vint8(f8)` converts lane by lane, as do the
small-lane forms of the same lane count (`vint8(s8)`, `byte16(i16)`, `byte16_sat(i16)`,
`half8(f8)`). Two of one type take `+ - * /`, unary minus and plus, `==` and `!=`, lane by
lane, and integer lanes `& | ^` and `<< >>` by a scalar; `v * s`, `s * v`, `v / s`, `s / v`
take a scalar of the lane type, and every operator has its compound form (`+=`, `*= s`,
`&=`, `<<=`). Integer lanes wrap and an integer division by zero panics. `intN`, `uintN`, `vintN`
and `vuintN` also shift by a vector of counts (`v << counts`, each count masked to 31).
`math` works lane by lane as on `float4` / `int4` / `uint4` (`sin`, `min`,
`clamp`, `mad`, `floori`, ...); `dot`, `hadd`, `hmin`, `hmax`, `length`, `distance` and
`normalize` take all lanes. A swizzle that yields 8 or 16 lanes of `float` / `int` / `uint`
is the wide vector of that lane type, from any source (`v8.s76543210`, `f4.s01230123`,
`v16.hi`); the low or high half of a 16-lane variable is writable
(`v16.hi = vfloat8(0.0)`). `vfloat4`, `vint4` and `vuint4` are other names for
`float4`, `int4` and `uint4`. The JIT and AOT compile them like any other value type.

Wide small-lane vectors - `byte32`, `byte64`, `ubyte32`, `ubyte64`, `short16`, `short32`,
`ushort16`, `ushort32`, `half16`, `half32` - are 32 or 64 bytes and pass by value, but are not
table keys. `byte32()` is zeros, `byte32(x)` truncates one `int` / `uint` into every lane
(`half16(x)` takes a `float` / `double`), `byte32(lo, hi)` joins two halves (`byte16`,
`short8`, `half8`, ...). Integer ones take `+ - *`, unary `-`, `& | ^`, `<< >>` by a scalar
and the compound forms, all wrapping, plus the compares and, as on the narrow forms, `avg` /
`sub_sat` (unsigned) and `abs` (signed); there is no `==` - use `cmp_eq`. Same-lane-count converts: `short16(b16)`, `ushort32(ub32)`,
`vint16(s16)`, `vint16(ub16)`, `vuint16(us16)` widen; `byte16(s16)`, `ubyte32(us32)`,
`short16(i16)`, `ushort16(u16)` truncate and their `_sat` forms clamp; `half16(f16)` /
`vfloat16(h16)` convert floats. `half16` / `half32` have no arithmetic. `idot4` on `byte32` /
`byte64` (first operand also `ubyte32` / `ubyte64`) gives `vint8` / `vint16`, `idot2` on
`short16` / `short32` gives `vint8` / `vint16`, and `shuffle` on `byte32` / `byte64` with an
unsigned index looks up within each 16-byte block.

`vload(p, type<VT>)` reads a raw value of type `VT` - a vector, a scalar, a plain-data struct -
from the bytes at pointer `p`, and `vstore(p, v)` writes one through a `var` pointer; neither
needs alignment, and both are unsafe:
`let v = unsafe(vload(p, type<vfloat16>))`.

## Enumerations

```das
enum Numbers {
    zero            // 0
    one             // 1
    ten = 9 + 1     // explicit compile-time constant
}
enum private Chars : uint8 { ch_a = 'A' }  // storage: int/int8/int16/uint/uint8/uint16
```

Values take a dot (`Numbers.one`). An enum name is its own strong type; out-of-range values
truncate to the storage type. `require daslib/enum_trait` enables `for (x in type<Chars>)`.
Enum and bitfield bodies separate entries by newline **or** comma (`enum E { A, B }`) but,
unlike struct and tuple bodies, reject `;`: `enum E { A; B }` is `error[30151] syntax error,
unexpected ';', expecting '}'`.

## Bitfields

Each named flag is one bit; storage is `uint` unless declared `uint8`/`uint16`/`uint64`.

```das
bitfield Perms {
    read
    write
    execute
    all  = Perms.read | Perms.write | Perms.execute
    none = bitfield(0)
}

var t : Perms = Perms.read | Perms.write
```

Flags read and write like `bool` fields: prefer `bf.flag` over `int(bf & T.flag) != 0`, and
`bf.flag = true` / `= false` over `|=` / `&= ~`. Build from an integer with `bitfield(1 << 1)` (or
`bitfield8` / `bitfield16` / `bitfield64`). Two bitfields are the same type only when flag list
**and** storage type match. Anonymous forms: `bitfield<one; two>`, `bitfield : uint8 <one; two>`.

The result of `|`, `&` or `^` carries the named type when both operands have the same flag list,
or when one of them is a bare `bitfield(...)`: `var t = Perms.read | Perms.write` then reads
`t.read`. Two operands with different flag lists give a bare `bitfield`, which has no named flags.

## Tuples

```das
var a = (1, 2.0, "3")                  // tuple<int;float;string>
a._0 = 42                              // positional access
var named : tuple<i:int; f:float> = (i = 1, f = 2.0)
named.i = 5                            // named access; named._1 also works
let pair = "one" => 1                  // '=>' builds a 2-tuple, in any context
var (x, y, z) = (1, 2.0, "3")          // destructuring declaration
let (_, _, third) = (1, 2.0, "3")      // `_` discards a position
for ((p, q) in arr) { ... }            // destructuring iteration
```

Each destructured name binds like a `let`: a name already in scope, or repeated in a pattern, is
`error[30704] can't destructure into <name>` (`error[30708]` in the `for` form); only `_`
repeats freely. `options allow_local_variable_shadowing = true` does not lift it, and names
taken by an `assume` alias are refused too ("name already taken by alias").

Field names are part of the type: `tuple<int;float>` and `tuple<i:int;f:float>` do not assign to
each other. A positional literal of *all* bare variable names may promote to a matching named
tuple (`(eid, distSq)` for `tuple<eid:int; distSq:float>`); a name mismatch is a compile error.
Mixing named and positional fields in one literal is unsupported.

## Variants

```das
variant Value {
    i : int
    f : float
    s : string
}

var v = Value(i = 42)
print("{v is i} {v as i}\n")        // true 42 - 'is' tests, 'as' extracts
v = Value(s = "hello")              // assigning a whole variant switches the case
let n = v ?as i ?? -1               // safe extract with fallback: -1
print("{variant_index(v)}\n")       // 2
```

`v as f` on the wrong case **panics**; `?as` yields a nullable, pair it with `??`. Compile-time
indices: `typeinfo variant_index<f>(v)` (compile error on an unknown name),
`typeinfo safe_variant_index<nope>(v)` (`-1` instead). A case-field write (`v.i = 7`) and
`set_variant_index(v, n)` each need `unsafe` and neither implies the other: a field write does
not change the index. Anonymous form `variant<i_value:uint; f_value:float>`; two variants match
when named cases, types, and order all match. A case value takes the struct-field sigils:
`=` copies a copyable value, `<-` moves, `:=` clones and leaves the source intact.

A case written without a type carries no value: `variant Maybe { nothing; value : int }`
(anonymous: `variant<nothing; value:int>`). Construct it by name alone, `Maybe(nothing)`; test with
`is`; inside a `match` (`require daslib/match`), the pattern `Maybe(nothing) => ...` tests it. It has
no `as`, `?as`, or field read (compile errors) and costs no bytes and no alignment (a variant whose
cases all lack a type is one `int`). A default-initialized variant is zeroed and so holds case 0:
list the case without a type first to make it the default. `apply` (`require daslib/apply`) does
not call its block for it; `print` writes `nothing`, `sprint_json` writes `{"nothing":null}` and
`sscan_json` reads it back.

## Fixed arrays

`T[N]` is one type node per dimension, outermost first: `float[4][4]` is 4 rows of `float[4]`.

```das
var m : float[4][4]
m[1][2] = 5.0                      // m[1] is a float[4] row; 'for (row in m)' walks the 4 rows
typedef M4 = float[4][4]
var stack : M4[10]                 // float[10][4][4]
```

Operations act on the **outermost level only** (the one-peel rule): `typeinfo dim(x)` is the
outermost dimension; in generics `auto(TT)` binds the whole array while `auto(TT)[]` peels one
level and `TT - []` in a return type removes one; `safe_addr(arr)` decays to a pointer to the
first element (`int[4]` -> `int?#`).

Unlike `array<T>`, a fixed array of copyable elements copies with plain assignment. Build with
`fixed_array(1, 2, 3, 4)` or `fixed_array<float>(1.0, 2.0)`. Range indexing yields a dynamic
sub-array: `let b <- a[1..3]` is `array<int>`. A fixed array of pointers needs a space,
`var a : int? [2]`: `int?[2]` is a syntax error, because `?[` is the safe-index operator.

## Pointers

| Spelling | Meaning |
|---|---|
| `T?` | nullable pointer, `null` by default |
| `T const?` | the **pointee** is const |
| `T? const` | the **pointer** is const - this is what `let` / a non-`var` parameter adds |
| `T?#` | temporary pointer, cannot escape its scope |
| `void?` | untyped; `reinterpret` before use |

```das
var pt = new Point(x = 1.0, y = 2.0)   // heap allocation; pt is Point?
print("{pt.x}\n")                       // '.' auto-dereferences; '->' is only the method arrow
print("{*pt} {deref(pt)}\n")            // both panic on null
print("{pt?.x ?? -1.0}\n")              // '?.' yields null instead of panicking
unsafe { delete pt }                    // frees and nulls
```

Safe without `unsafe`: `new`, `*p` / `deref(p)`, `p.field`, `p?.field`, `p ?? default`,
`safe_addr(x)` (from `daslib/safe_addr`; `x` must be a local or global), `intptr(p)` (address as
`uint64`; also takes a function or lambda value, and is the portable spelling of that handle -
`reinterpret<uint64>(f)` reads past a 4-byte slot on a 32-bit host), `p - q`. Needs `unsafe`:
`addr(x)`, `delete p`, `p[i]`, `++p` / `p += n`, `reinterpret<T>(x)`.

**`p - q` counts the elements between two pointers into one array.** The result is `int64`,
negative when `p` is the lower address. For two pointers that are not a whole number of elements
apart - two separate `new` objects, or a pointer moved by a byte offset - the result is undefined.

**A typed pointer becomes `void?` without a cast; the reverse needs `reinterpret`.** A `void?`
value does not assign to a typed pointer variable or pass to a typed pointer parameter
(`error[30107]` at a call). `null` has no pointer type of its own: it takes the type of the
variable, parameter, other ternary branch (`c ? null : p` is `p`'s type) or other `return` it
meets, and is `void?` only when nothing else names a type. A typed pointer variable binds to a
`var p : void?&` parameter only inside `unsafe` (`error[31013]`). In a container literal,
`fixed_array(null, p)` and `[null, p]` take `p`'s type, and a literal of nulls alone takes the
pointer type of the variable, field, assignment or `return` it initializes
(`var a : int? [2] = fixed_array(null, null)`); as a call argument it stays `void?[2]` - write
`fixed_array<int?>(null, null)`. `options relaxed_void_pointer = true` lets a `void?` argument
pass to a typed pointer parameter, as code written before `error[30107]` expects.

**A `void?` carries no stride, so arithmetic on one is refused outright** - `error[30950]
operations on 'void' pointers are prohibited`, even inside `unsafe`. Do byte math on `intptr(p)`,
or reinterpret to `uint8?` first.

**Writing through a pointer needs both const positions open** - a non-const pointee *and* a
`var` handle: `def f(var p : float?)` stores, while a plain `p : float?` parameter is
`float? const` and rejects the store. Const flows from the handle through deref, index, and
field access. Never take a writable pointer as `T const?` and `reinterpret` the const away -
declare `var T?` (memory.md).

`addr<T?>(x)` is sugar for `reinterpret<T?>(addr(x))` under one `unsafe` gate; the target must
be a pointer type. Casts are call-style - `reinterpret<int>(f)`, never `reinterpret<int> f` (a
syntax error). A non-const `T?` is accepted where the parameter is `T const?` (one-directional,
top level only; also for a pointer field of a tuple passed directly as an argument).

`smart_ptr<T>` is reference-counted, exists only for C++-registered handled types (never for
daslang structs or classes), moves with `<-`, and is declared `var inscope`. Compiler AST node
types are *not* smart pointers - they are garbage-collected raw pointers (macros.md).

## Temporary types

A `#` marks a value borrowed from C++ that must not outlive its scope - `string#`, `int?#`,
`array<uint8>#`. Temporaries cannot be copied (`s = boo` errors), moved, returned, or passed
where a regular value is expected; they *can* be cloned with `:=`, which is how a value escapes.
A parameter marked `implicit` takes both flavors, on the promise it never caches the value
(generics.md).

## Distinct types

A nominal newtype over a workhorse type: identical ABI, no interconversion, fully erased at
runtime.

```das
typedef distinct EntityId = int
typedef distinct Meters   = float

var id = EntityId(5)      // only way in: one arg of exactly the underlying type
print("{*id}\n")          // only way out: '*' peels one distinct level, yields a reference
*id = 7                   // a 'var' handle derefs writable

def operator + (a, b : Meters) : Meters => Meters(*a + *b)
```

Only `==` and `!=` are borrowed (same distinct both sides), and an `operator ==` / `operator !=`
you define for the distinct type wins over the borrow; define the rest yourself. Overloads
on a distinct and on its underlying type coexist. Two distincts over the same underlying type
are unrelated, as are same-named distincts in two modules. `var id : EntityId` and
`default<EntityId>` zero-initialize. A distinct keys a table when its underlying type can (it
hashes as the underlying value; `table<EntityId; string>` still refuses an `int` key and a key of
any other distinct over `int`), and works
as array elements, struct fields, and tuple/variant members. Printing and RTTI show the
underlying value.
For a distinct over a pointer, `*` peels the distinct, not the pointer.
`typedef private distinct Foo = int` limits visibility to the declaring module.
The wall opens only through an operator you write: `def operator = (var dst : EntityId&; src : int)`
makes `var id : EntityId = 0`, `id = 0` and a field default `id : EntityId = 0` compile (see
"Copy, move and clone" in functions.md); `def operator != (a : EntityId; z : int)` covers `id != 0`.

## Type aliases

`typedef Registry = table<string; array<int>>` is a transparent name, interchangeable with what
it names, not a new type. Without explicit `typedef public` / `typedef private` an alias inherits
the module's publicity. Aliases may be declared inside a function body (scoped to the block) or a
struct/class body. `tuple Name { ... }`, `variant Name { ... }`, and `bitfield Name { ... }` are
shorthand aliases to the corresponding anonymous forms.

## Compile-time type expressions

| Form | Meaning |
|---|---|
| `type<T>` | a no-storage type tag; may be passed to a daslang function that does not read it. Reading it, or passing it to a function bound from C++ (`length`, `int`), is an error ("type expression result is used, and not just passed") |
| `default<T>` | a real value: zeros **plus** field initializers (`default<Foo>.x` is `7` for `struct Foo { x : int = 7 }`); of a tuple/variant it is plain zero, not a deep initialize |
| `typedecl(expr)` | the type of an expression, usable in type positions: `var t : table<typedecl(key); string>` |
| `typeinfo <trait>(x)` | compile-time query; the trait name goes *outside* the parens: `typeinfo typename(x)`, `typeinfo sizeof(type<Foo>)`, `typeinfo dim(arr)` |

`var f : Foo` is rejected ("uninitialized variable is unsafe") when `Foo` has field initializers
 - write `var f = Foo()`; a struct with none declares fine and is zeroed.

Trait catalog, `static_if`, and generic type contracts (`-const`, `-&`, `-[]`, `==const`,
`explicit`, `implicit`, OR-types): generics.md.
