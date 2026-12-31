# src/ast architecture notes - `finalize`, `clone`, `=` and `<-` of a struct

Companion to `ARCHITECTURE.md` in this folder.

## Where `finalize`, `clone`, `=` and `<-` of a struct are found (`ast_infer_type_function.cpp`) {#struct-home-lookup}

These four names have a built-in form, so a lookup that misses the user's function is usually silent:
the built-in form finalizes, clones, copies or moves the value, and the struct's own function never
runs. A module misses it in two ways: the function is private, or the value came through a module that
requires the struct's module without `public`.

So after the usual search over the visible modules, `addHomeFunctions` takes the struct of the first
argument, looking through one pointer. It stops when the first parameter of a function already found is
exactly that struct. Otherwise it searches the module that declares the struct, private functions
included. It does not go on to the struct's ancestors, whose functions leave out the fields the derived
struct adds. The one exception is a `finalize` that takes a pointer, which has the whole object and its
memory in hand: there each ancestor follows in the same way, and the nearest one that has a function
wins, whichever search found it. The functions of a farther ancestor, which `applyLSP` would rank as
equal, are dropped.

- Only functions the struct's module itself declares are taken, not what that module can see, and not a
  finalizer or clone the compiler generated there.
- A function that needs a default argument is not taken: a default is inferred at the call, where the
  names it uses may be out of reach.
- A generic of the struct's own module joins when its first parameter names no other struct and the
  usual search found no such generic; it then replaces the ones found for an ancestor. No generic is
  taken from an ancestor's module. As everywhere, a plain function wins over a generic.
- The search runs for the `_::` spelling, which `delete`, `:=`, `=`, `<-` and the generated bodies use
  (`findStructFunc`, `findMatchingFunctionsAndGenerics`). A call that names its module, or names none,
  does not use it.
- A generic found this way is instantiated in the module being compiled, which may not see the generic's
  module. `isVisibleInstanceFunc` accepts such an instance, so the call resolves.