# Memory and Lifetime

## The const model

| Spelling | Declared type |
|---|---|
| `var a = x` | `T` |
| `let a = x` | `T const` |
| `def f(a : T)` | `T const` (parameters are const by default) |
| `def f(var a : T)` | `T` |

**Dereference, index, and field access append the handle's const to the result:**

```das
var mp = unsafe(addr(pt))       // Point?        -> mp.x is writable
let cp = unsafe(addr(pt))       // Point? const  -> cp.x is float const
```

**A pointer type has two independent const positions.** `T const?` = the *pointee* is const;
`T? const` = the *pointer* is const (the trailing one `let` adds). To write through a pointer
parameter both must be absent: `def scale_into(var dst : float?; src : float const?)`.
`addr(arr[0])` binds to both `var T?` and `T const?` - add-const is implicit.

**Never strip const in order to write.** The type is what the optimizer reads - a const pointer or
reference parameter is read-only memory to it - so `var q = unsafe(reinterpret<P?>(p))` then
`q.x = 5` compiles and performs a write the declared type denies; routed through `intptr` and
back it vanishes in optimized builds. Declare the parameter `var P?`.

**Types alias by class under the JIT; same-class pointers alias unless promised otherwise.** A
`float` store cannot change what an `int?` points at (`float` and `double` are each a class; every
wider integer, pointer and `half` share one; bytes, bools, vectors and aggregates alias
everything), so a loop that reads its bound through an `int?` beside `float` stores hoists the
read. A function that reinterprets memory under another type - `reinterpret` to a pointer other
than `void?` or a byte pointer, or to a reference of another type - is taken out of the model
automatically, and so is every function the view reaches through a call, a return, an out
argument, a lambda, a callback or a shared global - not one that loads it from a heap object's
field: that reader takes
`[hint(no_strict_aliasing)]` by hand, and `[hint(strict_aliasing)]` keeps a function in despite a
`reinterpret`. Two
`float?` parameters still alias: `[hint(noalias = p)]` on the one the loop writes through is the
promise that they do not (`[hint(unsafe_alias)]` promises it for every parameter); a hint naming
no parameter is a compile error.

---

## Copy, move, clone

| Operator | Effect |
|---|---|
| `=` copy | bitwise copy; source unchanged |
| `<-` move | transfers ownership; **source is zeroed** |
| `:=` clone | deep copy; both sides valid and independent afterwards |

| Type | `=` | `<-` | `:=` |
|---|---|---|---|
| POD scalars (`int`, `float`, vectors, ...) | yes | yes | yes (becomes copy) |
| `string` | yes (pointer copy) | yes | yes (pointer copy, except from a `#` - see Strings) |
| `array<T>` / `table<K;V>` | **no** | yes | yes |
| struct, all-POD fields | yes | yes | yes (becomes copy) |
| struct with array/table fields | **no** | yes | yes |
| `tuple` / `variant` | per element | per element | per element |
| raw pointer `T?` | yes | yes | yes |
| `smart_ptr<T>` | **no** | yes | yes |
| `lambda<...>` | **yes** (aliases the capture frame) | yes | **no** |
| `block<...>` | no | no | no |
| `iterator<T>` | no | yes | no |

A struct, tuple, or variant supports an operation only if **all** its fields do. Because a lambda
copy aliases the capture frame, `push` into `array<lambda<...>>` needs no `push_clone`, and the
`unsafe` on `delete lam` cascades to any container or struct holding one.

### Relaxed assign (on by default)

`=` is promoted to `<-` when the right-hand side is a **temporary** (a literal, a `new`, a lambda,
or a call whose result is not a reference) and the type is moveable but not copyable - at variable
init, assignment, struct-literal fields, and `return`. A *named* source is never relaxed: `b = a`
on two arrays is `error[30950]`. `options relaxed_assign = false` requires explicit `<-` everywhere.

### Moving into a literal or a comprehension

An element of an array, fixed-array, tuple or table literal, or of a comprehension, that names a
non-copyable value needs `<-`: `[<- a, <- b]`, `(<- a, 1)`, `(xs <- a, n = 1)`, `{ k => <- a }`,
`[for (x in src); <- x]`. The move empties the source. A temporary needs no marker
(`[make(), [1, 2]]`). Without `<-` it is `error[30908]` (array element), `error[30949]` (tuple
element, table value) or `error[30139]` (array comprehension element). To keep the source write
`[clone_to_move(a)]`, or `xs := a` in a named tuple. `options relaxed_literal_move = true` turns
the error off: the element then moves its source with no marker; `xs := a` still clones.
`<-` moves a copyable value too and leaves it empty: after `[<- name]` a string `name` is `""`,
after `(<- n, 1)` an int `n` is `0`; the source must be writable, a constant is an error.
`return <- x` does the same to a copyable `x` that outlives the call - an argument, a global, a
field, an element. A call argument is the one exception: `f(<- x)` lets `f` consume `x`, and
`x` is emptied only if `f` does. The
iterator form,
`[iterator for (x in src); x]`, moves no element - it yields references - and takes no `<-`. Like
any generator it captures a local `src`: that needs `unsafe` and moves the container into the
iterator.

`var x := y` (clone-init) expands to `var x <- clone_to_move(y)`. Cloning is allowed across the
regular/temporary (`#`) boundary. A `Name#` of `typedef distinct Name = string` follows the rules of
`string#`: refused by `=`, `push` and a `Name` argument, copied by `:=`, by `push_clone`, and as a
key of table `insert`. One of a distinct pointer follows those of `int?#`: `insert` refuses that key.
The keys and the values of a `table<K; V>#` in a loop over `keys`, `values` or `each_kv` are
temporary too, save for plain values: a number, a `bool`, an enumeration.

### Per-field and per-element modes

```das
var f = Foo(name = "hello", data <- items)   // items ends up empty
tab["k"] <- v                                // move into a table slot zeroes v
```

Lambda captures use the same four operators - `capture(= a, <- b, := c, & d)`; see the closures
reference.

### What clone does

Generated per type: arrays resize the destination and clone each element; tables clear it and
re-insert every key/value; structs clone non-POD fields and copy POD ones; tuples element-wise;
variants only the active element. A user-defined `def clone(var dest : T; src : T)` overrides all
of that, for a `T` inside another value too, and wins even for types not natively cloneable. For a struct derived from `T`, `:=` runs it
for the `T` part and clones the added fields; a call `clone(a, b)` runs it alone.

---

## Scope exit

`var inscope` adds an automatic `delete` to the enclosing scope's `finally`, covering anything
deletable - structs with finalizers, plain `array`/`table` locals, heap pointers, `smart_ptr`. A
plain `var arr : array<T>` does **not** free itself: declare it `var inscope`, `delete` it, or move
it out with `<-`. Where that `delete` needs `unsafe` (see *unsafe*), the `var inscope` line sits in an
`unsafe` block, and the cleanup runs at the end of that block.

A container a call returns is under the same rule and has no name to put `inscope` on. Passed
straight into another call, or left as a statement, it stays on the heap until the context's heap
is reset or collected (see *Heaps, contexts, threads*). Name it to free it:

```das
let n = count_rows(load_rows())         // the array load_rows() returned is never freed
load_rows()                             // nor is this one

var inscope rows <- load_rows()         // freed at scope exit
let m = count_rows(rows)
```

`daslib/defer` runs statements at scope exit in LIFO order:

```das
require daslib/defer

def work() {
    defer() { print("close A\n") }
    defer() { print("close B\n") }     // runs first
}
```

`defer` is **rejected** (`error[50503]`) directly inside a loop body - a loop's `finally` runs once,
not per iteration - and at the top level of a lambda or generator body, where it would land in the
`finally` that is the finalizer (run once, on `delete`), not a per-call cleanup. A wrapping
`{ }` block gives a per-iteration / per-call scope; a `$()`
block body fires at exit as expected. `var inscope` has no loop restriction - the loop body is its
own scope. (`defer_delete` is deprecated; use `var inscope`.)

**Panic skips `finally`** and everything built on it - `defer` and `inscope` cleanup does not run.

---

## delete and finalizers

`delete x` runs the finalizer for `x`, recursing into subtypes, and frees the memory if the memory
model allows.

| Type | Generated finalizer |
|---|---|
| pointer `T?` | finalize the pointee, free it, null the pointer (needs `unsafe`) |
| fixed array `T[N]` | finalize each element |
| `array<T>` | finalize each element, then free the buffer |
| `table<K;V>` | finalize each **value** (keys are not finalized), then free |
| struct | finalize each field in declaration order, then `memzero`; under an ancestor with its own `finalize`: the fields the struct adds, then the parent part |
| tuple | finalize each element, then `memzero` |
| variant | finalize only the active element, then `memzero` |
| lambda / generator | finalize the capture frame |

Define `def finalize(var x : T)` for any type to replace the generated one, generic (`A | B`,
`auto`) included - for a class only a generic that names it, and `auto` not ahead of an ancestor's
plain `finalize`; `@do_not_delete` on a
struct field excludes it entirely (nothing finalized, nothing freed) - how a struct holds a
*borrowed* reference:

```das
struct Holder {
    owned : Leaf
    @do_not_delete borrowed : Leaf      // skipped by delete Holder
}
```

`const` does not keep a field or an element from `delete`: an `array<int> const` field is freed and
the pointee of a `T? const` field is deleted, in a struct, tuple, variant or container alike. Only a
raw pointer to a const struct, tuple or variant (`T const?`) is left alone. A const field that
borrows its data takes `@do_not_delete`.

### delete vs erase / clear

**`delete` runs user finalizers; `erase`, `clear`, `pop`, and shrinking `resize` do not** - those
release the slot with generated teardown only.

### The `array<T?>` trap

`delete` on a container of raw pointers **frees the pointees**, not just the buffer - correct for
owned pointers, heap corruption for borrowed ones:

```das
unsafe { delete owned }         // owned array<Foo?>: finalizes + frees each Foo, then the buffer

view |> clear()                 // borrowed view: clear never touches pointees
unsafe { delete view }          // frees only the buffer
```

Interpreted, the bad free reports `deleting <ptr>, which is not a chunk pointer` at the delete;
optimized and JIT-ed, it corrupts the heap silently and crashes later at an unrelated allocation.

The pointee-free happens only when `T` lives on the das heap. A **handled** (C++-bound) pointee -
every `daslib/ast` node is one - is not a heap chunk, so the same `delete` frees the buffer alone
and the pointees outlive it under their own ownership. Read the element type before trusting the
spelling: on das-heap pointers the `delete` is load-bearing, on handled ones it claims an
ownership the language never honors.

---

## Heaps, contexts, threads

A compiled program is simulated into a **context** owning its own stack, heap, string heap, and
globals; `new Foo()` allocates on the *current* one.

- **Contexts cannot retain another context's data**, only copy it - a pointer into context A's heap
  is meaningless in context B.
- **Threads run in separate contexts.** `new_thread` clones the context and the lambda; captured
  values arrive as copies.
- **Channel payloads arrive as temporary references** (`T#`) - clone or copy what you need before
  the callback returns. `var copy := payload` declares a regular variable, and an array
  comprehension over a temporary array (`[for (x in payload.items); x]`) clones its strings and
  structures; a table comprehension clones its keys and values. A temporary pointer stays temporary.

```das
require daslib/jobque_boost

with_job_que() {
    with_channel(1) $(ch) {
        new_thread() @() {
            ch |> push_clone(Msg(v = 6 * factor))
            ch |> notify_and_release
        }
        ch |> for_each_clone() $(m : Msg#) { print("got {m.v}\n") }
    }
}
```

### Strings

`string` is a pointer into the context's string heap; `var b = a` copies the pointer. `var c := a`
clones only when the source is a temporary (`#`) string, alone or anywhere inside a temporary struct,
tuple, variant, array or table that is cloned, or `options multiple_contexts` is set -
otherwise it is the same pointer copy as `=`; the reliable cross-context copy is `clone_string(a)`,
which allocates in the *current* context's heap. An `operator :=` is picked as
a function is: one that takes `T` does not take a `T#`, neither as a whole value nor as a part of one, and
the clone does not compile. Declare the source as `T | #`. A `var s : string` parameter is a writable local
copy that does not propagate; `var s : string&` writes through to the caller. Interpolation
(`"x = {x}"`) compiles to writes into one temporary string; an all-constant one folds at compile
time.

### Garbage collection

Collecting from inside a context needs both options:

```das
options persistent_heap     // garbage-collectable heap
options gc                  // track stack variables for the collector

unsafe { heap_collect(true, false) }    // collect_string_heap, validate_after_collect
```

`options gc` must be declared by the **program being run** - it does not cascade up from a required
module.

### Locks

Arrays and tables are locked while iterated (tables also during `keys`/`values` and lookups), so
mutating one panics. Lock checks cover `<-`, `return <-`, `resize`, `reserve`, `push`,
`push_clone`, `emplace`, `pop`, `erase`, `clear`, and `insert`.

---

## unsafe

Prefer `unsafe(expr)` over `unsafe { ... }` - it authorizes exactly the operation that needs it.

**It does not propagate into nested call arguments.** `unsafe(f(addr(x)))` still reports
`error[31000]` at the inner `addr` - wrap the operation itself, `f(unsafe(addr(x)))`, or fall back
to `unsafe { f(addr(x)) }` for several nested ones.

`unsafe` is inherited by local blocks, **not** by lambdas, generators, or local functions - those
need their own.

| Requires unsafe | Why |
|---|---|
| `addr(x)` | creates a raw pointer to a reference |
| `p[i]`, `p += n` on a pointer | no bounds check |
| `reinterpret<T>(e)`, `upcast<T>(e)` | arbitrary retyping |
| `delete p` (any pointer, class, or lambda, and a struct, tuple, variant or container that holds one), unless a written `finalize` takes that very value, or an ancestor's covers the field | other aliases may still be live |
| `each(fixedArray)` outside a `for` | the iterator does not capture the array |
| capture by reference / implicit capture by move | lifetime is not provable |
| moving from a `smart_ptr` that is not a fresh `new` | lifetime is not obvious |
| copying or moving a class value | may slice a derived class |
| a local class variable (`var g = Goo()`) | lifetime issues |
| variant `.field` write, `set_variant_index` | effectively a reinterpret |
| `?as` / `?.field` / `?[]` **not** followed by `??` | yields a pointer to a temporary |
| `let r & = expr` binding a reference to a **non-local** expression | the referent's lifetime is not provable from this frame |
| returning a reference or a temporary (`#`) value | escaping the frame |
| `implicit` parameters, `heap_collect` | policy-level escapes |

Reading a variant through `is` + `as` is safe; so is a table lookup `tab[k]` (the
`unsafe_table_lookup` policy exists, off by default).

The local-reference rule turns on *where the referent lives*, not on the syntax: `let r & = s.a` is
fine when `s` is a stack local; with `s` a heap pointer it is
`error[31019] local reference to non-local expression is unsafe`.

`addr<T?>(x)` is sugar for `reinterpret<T?>(addr(x))` under a **single** `unsafe`; the target must
be a pointer type.

---

## assume

`assume name = expr` substitutes the expression at each use - no variable, no copy, so writes go
straight through. `typedef name = Type` is the type-level equivalent.

---

## Quick diagnosis

| Message | Meaning |
|---|---|
| `error[30950] this type can't be copied` | non-copyable source; use `<-` or `:=` |
| `error[30197] local variable X can only be move-initialized` | use `var x <- ...` (or `:=`) |
| `error[30952] can't write to a constant value` | the handle is `let`, or a parameter missing `var` |
| `error[31000] address of reference requires unsafe` | wrap the `addr` itself, not the enclosing call |
| `error[31023] index of the pointer must be inside the 'unsafe' block` | pointer indexing needs its own `unsafe` |
| `EXCEPTION: can't resize locked array` | mutating a container while iterating it |
| `EXCEPTION: array resize ... grows past max_unreserved_size` | a growing `resize` past the byte limit (64 MB default); `reserve` the exact size first, `ensure_capacity` for appends, or raise `options max_unreserved_size` |
| leak reported at exit | a local container or `new` with no `inscope`, `delete`, or `<-` out |
