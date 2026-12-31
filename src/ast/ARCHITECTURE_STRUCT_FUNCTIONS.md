# src/ast architecture notes - `finalize`, `clone`, `=` and `<-` of a struct

Companion to `ARCHITECTURE.md` in this folder.

## How `delete` goes through the levels of a derived struct (`ast_infer_type_function.cpp`, `ast_generate.cpp`) {#finalizer-chain}

A `finalize` written for a struct knows the fields of that struct and of its ancestors, and nothing of
the fields a derived struct adds. Overload resolution accepts it for a derived struct all the same, so
`delete` does not take its answer as it is: for a struct value `getFinalizeFunc` keeps only the
functions that take exactly that struct.

A struct with no function of its own gets a generated finalizer. When no ancestor has a written one,
the generated one deletes every field. When one has (`nearestFinalizedAncestor`), it deletes the
fields the struct adds and ends with `delete cast<Parent>(__this)`, which makes the same choice for the
parent (`generateStructureFinalizer`). `delete super.self` becomes the same delete of the immediate
parent. So the fields of each level are finalized once, a derived level before its parent, for structs
and classes, and for a `finalize` that is a free function or a class method.

- The fields up to the nearest ancestor with a written `finalize` are that function's to delete, so a
  pointer among them does not make the `delete` require `unsafe` (`isSafeToFinalize`).
- Collection at scope exit runs no user code, so a struct with such an ancestor is not collected
  (`isPodDelete`).
- A `finalize` that takes a pointer replaces the whole delete of the pointer, the release of the memory
  included. It serves a pointer to a derived struct too, and the generated finalizer does not run.
- The lint that asks a class's finalizer method for `delete super.self` counts the same ancestors
  (`findChainFinalizerAncestor`): a class method, or a free `finalize` that names the ancestor and is
  visible to the class, or sits in the ancestor's module and needs no default argument.

## Fields in generated functions (`ast_generate.cpp`) {#generated-field-access}

A function generated for the fields of a struct handles the storage of each, so it reads the field raw
(`makeRawField`): a property of the same name does not stand in for it. A constant field is written
through a `reinterpret` to its plain type (`makeMutable`). `:=` reads it as a constant, so an overload
that writes its source is not picked. A field that can be copied and has no `:=` of its own is copied when
its type can't be cloned from a constant (`copiesConstantField`): a constant pointer goes to one.

## Private fields in generated functions (`ast_infer_type_helper.cpp`) {#private-field-access}

A private field is open to the methods of its class. A generated function that handles every field of a
struct is not a method, so `verifyPrivateFieldLookup` also lets in a generated function whose first
argument is that struct.

## A generic `finalize` (`ast_infer_type_function.cpp`) {#generic-finalize}

`delete` generates a finalizer when it finds no function, and the generated one is a plain function,
which wins over a generic in every later call. So before it generates, and for every ancestor
`nearestFinalizedAncestor` looks at, `hasGenericFinalize` asks whether a call of `_::finalize` picks a
user's generic. Then the `delete` becomes that call, and the struct counts as one with a written
`finalize`.

- For a struct value, a generic whose parameter names another struct is not taken: it is an ancestor's,
  and leaves out the fields the derived struct adds. In a union `A | B` the first name that fits is the
  one that counts, because the parameter gets that type.
- One that names the struct wins over an ancestor's plain function, and one that takes any type wins
  over an ancestor's generic, not over an ancestor's plain function. The overload rules pick the
  ancestor's in the first two cases, so a search for `_::finalize` drops it (`preferOwnGeneric`).
- A structure the compiler makes, the capture frame of a lambda for one, takes no generic.
- One that takes any type is not taken for a class, whose finalizer is a method that chains to the
  parent class, nor for a pointer, where it would replace the release of the memory.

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