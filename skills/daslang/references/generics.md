# Generic programming

Omit an argument type and the function becomes *generic*: it is instantiated per distinct
combination of call-site argument types, as a private function in the **calling** module.

## Declaring a generic

| Form | Meaning |
|---|---|
| `def f(a)` | `a` is any type |
| `def f(a, b)` | `a` and `b` are *independent* types |
| `def f(a, b : auto)` | `a` and `b` must be the **same** type |
| `def f(a : auto)` | same as `def f(a)` |
| `def f(a : auto(TT)) : TT` | names the bound type `TT`, usable in the signature and body |
| `def f(a : array<auto(TT)>; b : TT)` | `b` must match `a`'s element type |
| `def f(a : auto(TT)[])` | fixed array; `TT` binds the element, one level peeled |
| `[generic] def f(a : int)` | forces generic instantiation even with fully concrete arguments |

Constrain in the signature, not the body: unconstrained, a mismatch surfaces deep inside the body
with an obscure message instead of at the call.

`type<TT>` refers to the bound alias as a type, and the strip contracts apply to it
(`typeinfo typename(type<TT -const>)` is `int` where `TT` is `int const`). A non-`var` parameter
binds the alias const, a `var` parameter mutable. Plain `auto(TT)` binds the **whole** matched type
including fixed-array dimensions (`int[4]` -> `TT` is `int const[4]`).

**Generic tuples work; generic structs do not.** A `tuple` may declare `auto(T)` members, and a
generic taking it refers to it as `type<Name>`; an `auto` field in a `struct` is a compile error
("structure field type can't be inferred").

```das
tuple Handle {
    h : auto(HandleType)
    i : int
}

def make_handle(t : auto(HandleType)) : Handle {
    var h : type<Handle>
    return h
}
```

## Type contracts

Contracts modify how a parameter type *matches*; they are consumed during inference.

**They belong on a parameter, not on a cast.** `-const`, `-&`, `-[]`, `-#` and `==const` act on
the head of the type expression they sit on, and are load-bearing only while a generic alias is
binding. On a concrete cast target they are inert (`reinterpret<Foo? -const>(p)` is
`reinterpret<Foo?>(p)`), and never reach a nested qualifier: with `typedef CI = int const`,
`CI? -const` is still `int const?`. For a writable pointer declare the parameter `var T?`
(memory.md).

| Contract | Accepts |
|---|---|
| `Foo` | `Foo` and anything inheriting from `Foo` (a non-`var` parameter also implies `const`) |
| `Foo const` | both `Foo` and `Foo const` |
| `Foo ==const` | exact constness match only |
| `auto -const` | matches, then removes `const` from the bound type |
| `Foo#` | temporary `Foo#` only |
| `auto -#` | matches, then removes the temporary qualifier |
| `Foo implicit` | both `Foo` and `Foo#`, treated as written - **unsafe** |
| `Foo \|#` | `Foo` then `Foo#`, in that order |
| `auto&` | passed by reference |
| `auto ==&` / `auto& ==&` | exact by-value / by-reference match |
| `auto -&` | matches, then removes the reference |
| `auto[]` | a fixed array of any element type and size |
| `TT -[]` | removes one fixed-array level |
| `Foo explicit` | exactly `Foo`; no substitution of derived types |
| `int \| float` | OR type (see below) |

`==const` is **exact**, not "accepts either": `def f(a : Foo ==const)` takes only const arguments,
`def f(var a : Foo ==const)` only mutable ones. Write the *pair*, so the result's constness follows
the argument's.

`-#` lets a generic own a copy of a possibly-temporary argument: `var owned : TT -# := a` clones a
temporary into an owned value.

`-#` with `==const` on **two or more** parameters sharing one alias breaks matching - a plain
`array<int>` is then rejected. For multi-source signatures use plain `array<TT>`.

## OR types

`def f(a : int | float | double)` accepts any listed alternative and always makes the function
generic. **Not** a runtime tagged union: it is monomorphized per concrete argument type, so in the
body `a` simply *is* an `int`. Alternatives are tried in the order listed (`Bar explicit | Foo`
tries exact `Bar` first).

## typeinfo

`typeinfo <trait>(expr)` or `typeinfo <trait>(type<T>)` - compile-time reflection, folded to a
constant. Every trait takes exactly one argument; a few take extra names in angle brackets.

**Names** - `typename`, `fulltypename`, `stripped_typename`, `undecorated_typename`, `modulename`,
`struct_name`, `struct_modulename`, `mangled_name`

**Identity** - `semantic_hash`: a `uint64` hash of the type's description, not of a value - type
names, field names and types, enumeration values, nested types. `const`, temporary, a typedef's
name and an outer `ref` do not change it. `binary_save` stores it, and `binary_load` panics when
the stored hash differs from the hash of the type it loads into

**Size and layout** - `sizeof`, `alignof`, `dim`, `dim_table_value`, `vector_dim`, `offsetof<field>`

**Kind queries** - `is_pod`, `is_raw`, `is_struct`, `is_class`, `is_handle`, `is_distinct`,
`is_tuple`, `is_variant`, `is_enum`, `is_bitfield`, `is_lambda`, `is_function`, `is_iterator`,
`is_iterable`, `is_string`, `is_numeric`, `is_numeric_comparable`, `is_int`, `is_int64`, `is_float`,
`is_double`, `is_vector`, `is_any_vector`, `is_array`, `is_table`, `is_dim`, `is_pointer`,
`is_smart_ptr`, `is_void`, `is_void_pointer`, `is_ref`, `is_ref_type`, `is_ref_value`, `is_const`,
`is_temp`, `is_temp_type`, `is_local`, `is_workhorse`, `is_argument`

`is_int`/`is_int64`/`is_float`/`is_double` are exact scalar checks, not "numeric".

**Capabilities** - `can_copy`, `can_move`, `can_clone`, `can_clone_from_const`, `has_user_clone`, `can_new`,
`can_delete`, `can_delete_ptr`, `can_be_placed_in_container`, `need_delete`, `need_inscope`,
`has_nontrivial_ctor`, `has_nontrivial_dtor`, `has_nontrivial_copy`,
`is_unsafe_when_uninitialized`, `is_safe_to_delete`, `is_pod_delete`, `needs_nontrivial_init`,
`needs_container_init`, `needs_container_finalize`

**Fields, annotations, variants** - `has_field<name>`, `safe_has_field<name>`,
`struct_has_annotation<ann>`, `struct_safe_has_annotation<ann>`,
`struct_has_annotation_argument<ann; arg>`, `struct_safe_has_annotation_argument<ann; arg>`,
`struct_get_annotation_argument<ann; arg>`, `variant_index<name>`, `safe_variant_index<name>`

`has_user_clone` is true when the type, a part, an array element or a table value has an `operator :=`
of the program. Ask it before a `memcpy` in place of `:=`.

`is_unsafe_when_uninitialized` tells a generic whether a bare `var x : TT` is legal for the bound
type: `static_if (typeinfo is_unsafe_when_uninitialized(type<TT>)) { unsafe { ... } }`. The
`@safe_when_uninitialized` field annotation and the `[safe_when_uninitialized]` struct annotation
flip it (structs-and-classes.md).

Annotation traits all carry the `struct_` prefix - plain `has_annotation` does not exist. The
`safe_` forms return `false` / `-1` instead of raising a compile error; `has_field` requires the
argument to already be a struct or handled type, `safe_has_field` does not. `<name>` takes the
bare field name, not a string: `typeinfo safe_has_field<hp>(obj)`.

**Existence** - `builtin_module_exists(name)` (a module registered in the process - how a
C++ binding is made optional; a `shared` das module that an optimizing compile in the process
required, this one included, counts too, unless this compile sets the `ignore_shared_modules`
policy), `module_exists(name)` (a module visible from the
compiling module, C++ or das - the check behind a guarded require's target, same answer inside a
tool's nested compile),
`builtin_annotation_exists(type<T>)` (true for registered native types),
`builtin_function_exists(@@<sig> name)` (native functions only - a daslang-defined function is a
compile error here).

No `is_same_type(A, B)`; compare identity with
`typeinfo stripped_typename(a) == typeinfo stripped_typename(b)`.

Any trait name not on this list is dispatched to the user-extensible typeinfo-macro system.

## static_if, static_assert, concept_assert

`static_if (cond) { } static_elif (cond) { } else { }` - parentheses required; only the selected
branch is compiled, so the others may be invalid for the current types. Each arm is a lexical
scope: a `let` inside an arm is not visible after the block, so declare the variable before the
`static_if` and assign in the arms.

Statement form only. A value-position ternary `cond ? a : b` infers BOTH arms even when `cond`
is a compile-time constant, so arms whose types diverge (or where one arm is invalid for the
current types) must select via statement `static_if` into a variable, never a ternary.

- `static_assert(cond, "message")` - reports **at the assert**, inside the generic.
- `concept_assert(cond, "message")` - reports **at the call site**; prefer it for preconditions a
  caller can act on.

## Recursive (variadic) generics

To accept `array<T>`, `array<array<T>>`, ... at any nesting, add an **untyped** source parameter
next to the concrete one and recurse under `static_if`:

```das
def flat_push(var dest : array<auto(numT)>; src : array<numT>) {    // flat fast path
    dest |> push_from(src)
}

def flat_push(var dest : array<auto(numT)>; src) {                  // deeper nesting, or a scalar
    static_if (typeinfo is_array(src)) {
        for (x in src) {
            dest |> flat_push(x)
        }
    } else {
        dest |> push(numT(src))
    }
}
```

A bare untyped parameter is *less* specialized than `array<numT>`, so the concrete overload wins.

## Specialization and ambiguity

`array<numT>` (an already-bound alias) and `array<auto(TT)>` (a fresh binding) are **equally**
specialized: two same-name overloads differing only in that produce
`error[30341] too many matching functions`. Distinguish them by a concrete element type, or make
one the untyped form above.

## Name resolution inside a generic

| Prefix | Resolves in |
|---|---|
| *(none)* | the module where the generic is **defined**; the caller's overloads are invisible |
| `_::` | as if written in the **instantiating** module - the caller's overloads *and* everything it requires |
| `__::` | the instantiating module's **own** symbols only, nothing imported |

Inside a library generic, an unprefixed call to a function the caller defines fails with
`module is not visible directly from <the generic's module>`. `:=` and `delete` are emitted as
`_::clone` / `_::finalize` for the same reason. `_::clone`, `_::finalize`, `=` and `<-` also find the
function in the module that declares the (left) struct, required here or not, private or not;
`delete`, and an assignment between two derived values, also search the modules of its ancestors.

## Types built from expressions

`typedecl(expr)` yields the compile-time type of an expression, usable anywhere a type is expected:

```das
def table_by_id(t : auto(T)) {
    var tab : table<typedecl(t.id); T>
    return <- tab
}
// for struct A { id : string } -> table<string const; A const>
```

In an argument's type, a named dimension and a `typedecl(expr)` are resolved from the module,
before any call is matched. They may read constants and globals, never the generic's own
`auto(T)` or another argument - that is a compile error, because no call could match it:

```das
let N = 3
let sample = 1.0

def scaled_first(a : int[N]; scale : auto) => a[0] * scale   // takes int[3] only

def like_sample(a : typedecl(sample)) => a * 2.0             // takes float only
```

## Pattern matching

`require daslib/match` adds `match` and `static_match` - macros
matching a value against structural patterns, binding parts of it. Each arm is `pattern => body`;
the first arm that matches runs. A body of several statements is a `$ { }` block - `return` inside
it returns from the enclosing function; an assignment body always needs the block
(`n => $ { total += n }`), and a bare `{ }` after `=>` is a table literal, not a block.

| Pattern | Matches |
|---|---|
| `_` | anything (also any single element inside a sequence) |
| `...` | zero or more elements inside a sequence |
| `n` (a bare name) | anything, binding it to a new variable `n` - it never compares against an existing `n` |
| `IF(f = x)` / `f(x)` | variant case `f`, binding its value; `x as f` is the same test; a case without a value is `nada()`. In a pattern `f(x)` is always the alternative, even with a function `f` in scope - `match_expr(f(x))` calls it |
| `Foo(a = 13)` / `Foo(a = n)` | struct field equal to a value / bound |
| `Color.Red` | enum value (dotted form) |
| `(1, _, "3")`, `(13, ...)`, `(..., "13")` | tuple by position |
| `fixed_array(a, b)`, `fixed_array(0, ...)` | fixed-size array |
| `[a, b]`, `[..., 1, 2]` | dynamic array (element count is checked) |
| `pattern && cond` | guard - extra condition using the bound names |
| `whole & Foo(a = 0)` | both patterns; a bare name on one side binds the whole value |
| `({ "k" => v, "n" => 1 })` / `({ "a", "b" })` | a table with those keys, values matching (other keys allowed) / a set with those keys; reading never inserts |
| `(length(_) => (1..10))`, `(token(_) => num(n))` | view: matches the pattern against `f(value)` (`_` is the value), as the type `f` returns; `f` runs each time an arm tests the view, so it must be pure |
| `"GET " + path` / `name + ".das"` / `"<" + s + ">"` | string prefix / suffix / both - a view over `match_strip_prefix` / `match_strip_suffix`; the rest is a pattern, a name binds it as a new string |
| `(0..10)` | `0 <= value && value < 10` - half-open; parentheses required outside a tuple; `int` for `range`, `uint` for `urange` |
| `pattern \| pattern` | either; both sides must bind the same names, possibly from different fields - `V(a = n) \| V(b = n)` takes `n` from the side that matched |
| `match_expr(limit)`, `match_expr(x + 1)` | equals an expression - an existing variable, or names bound earlier |
| `match_type(type<int>, e)` | matches on the type of the value |

`match (a, b) { (pa, pb) => ... }` matches several values at once, one tuple element per value.

In value position `match` is an expression: every body is an expression and the arms must cover
every value. Coverage is checked at compile time: an arm an earlier one already covers (a repeated
value, anything after `_`, a `_` after every enum value) is an error, and so is a match over an
enum, `bool`, variant or struct pointer that misses a value - statement or value. Tuples and
struct patterns are checked field by field, and the error names up to three missing combinations. A match used as a
value over any other type needs a `_` arm. A guarded arm covers nothing, except that arms with the
same pattern whose guards compare the same two int / enum / string values (or test a bool and its
negation) cover that pattern once together they cover every outcome - `(x, y) && x > y` plus
`(x, y) && x <= y`; float comparisons never combine (NaN). The value being matched is evaluated once; a bound name is a
read-only copy of the part it names (a part that does not copy is read in place). A field read or call in a pattern is
an error - compare against it with `match_expr(...)`.

```das
def quadrant(x, y : int) : string {
    return match (x, y) {
        (0, 0) => "origin"
        (0, _) | (_, 0) => "on an axis"
        (a, b) && a > 0 && b > 0 => "first"
        _ => "elsewhere"
    }
}
```

**`static_match`** silently drops arms whose pattern cannot possibly match the argument type, so
it compiles for any type - the matcher to use inside a generic:

```das
def static_kind(what) : string {
    return static_match (what) {
        Color.Red => "red"
        match_type(type<int>, n) => "int {n}"
        _ => "other"
    }
}
```

Matching values of unrelated struct types requires opting the struct in: `[match_as_is]` plus
user-defined `operator is` / `operator as`, or `[match_copy, safe_when_uninitialized]` plus a
`match_copy` function returning `true` on a successful conversion.

`match` also decomposes compiler AST node pointers by node type and field, with nested patterns.
