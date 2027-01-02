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
- A generated finalizer stays in the module, and the next `delete` of the type finds it as it would a
  written one. Only a written one lifts the need for `unsafe`, so `verifySafeDelete` runs for a
  generated one too.
- Collection at scope exit runs no user code, so a struct with such an ancestor is not collected
  (`isPodDelete`).
- A `finalize` that takes a pointer replaces the whole delete of the pointer, the release of the memory
  included. It serves a pointer to a derived struct too, and the generated finalizer does not run.
- The lint that asks a class's finalizer method for `delete super.self` counts the same ancestors
  (`findChainFinalizerAncestor`): a class method, or a free `finalize` that names the ancestor and is
  visible to the class, or sits in the ancestor's module and needs no default argument.

## How `=`, `<-` and `:=` go through the levels of a derived struct (`ast_infer_type_function.cpp`, `ast_generate.cpp`) {#assign-chain}

An operator written for a struct leaves out the fields a derived struct adds, as a `finalize` does, and
overload resolution accepts it for two values of the derived struct. So before the usual lookup
`chainAssignToAncestor` compares two levels. The first is the deepest struct that both sides are or
derive from. The second is the nearest struct, from the left one up, that has an operator for this
source (`findAncestorAssign`). When the second is above the first, the ancestor's operator would drop
fields that both sides have. Then the assignment becomes a call of a generated function
(`generateDerivedAssign`): it does the same assignment with `cast<Parent>` on the left, which makes the
same choice for the parent, and then assigns the fields the struct adds. In every other case, a source
that is the ancestor itself or no struct at all included, the usual lookup decides.

- The generated function is named `` copy`derived ``, `` move`derived `` or `` clone`derived ``, not
  `clone` or `=`. An overload of those names would answer explicit calls too, and only in a module that
  happens to contain such an assignment.
- `=` and `<-` assign the added fields raw, as the built-in copy or move of a whole struct does; `:=`
  clones each with `:=`, as the generated clone does. Methods of a class are skipped, so the destination
  stays an object of its own class.
- What the user has to know is reported where the assignment stands, not in the generated function
  (`verifyDerivedFields`): a field that can't be copied, moved or cloned, from a constant or a temporary
  value too, and an operator or a field that needs `unsafe`. The generated assignments are marked safe,
  and the function an unsafe operation when one of them is, which is what the lint reads.
- An added field whose type is not inferred yet makes the lookup pending
  (`ARCHITECTURE_INFER.md#pending-signature`).
- A raw `!:=` skips the ancestor's operator as it skips the struct's own.
- `promoteInitToAssign` makes the same choice for an initializer. It returns the initializer itself when
  it has reported an error, so the caller does not go on to the built-in initialization, which can turn
  into a move and drop the error.

## The generated `clone` of a struct, tuple or variant (`ast_infer_type_function.cpp`) {#fieldwise-clone}

`:=` picks its operator by overload resolution, as a call picks a function. For a part of a cloned value
that holds only when the clone of the whole passes its source on as it is: in a function that takes a
constant source every part is constant. So a type gets two generated clones, one for a constant source
and one for a writable one, each `==const` (`makeFieldwiseClone`). The `clone` of an array and `clone_dim`
in `daslib/builtin.das` are pairs for the same reason.

A type that can be copied gets no clone and is copied whole, unless an operator of a part runs
(`#clone-of-parts`). A temporary value that holds a string can't be copied, so it is cloned.

When no operator takes the source and the type has one for a regular value (`hasUserClone`), its own or
an ancestor's, `:=` becomes an ordinary call of `clone`, which reports what does not match. The built-in
copy would pass the operator by.

For a temporary source an operator for temporaries counts too. A type that has only such operators leaves
a regular source to the built-in clone.

## A copyable type with an operator in a part (`ast_infer_type_function.cpp`) {#clone-of-parts}

A raw copy of a whole value passes the operators of its parts by, so each place that would make one
asks `partHasUserClone` first: `:=` itself, and the copy of a constant field (`copiesConstantField`).
The `memcpy` of plain elements in `clone` of an array and in `clone_dim` (`daslib/builtin.das`) asks
`typeinfo has_user_clone`, which gives the same answer for the type and its parts together. They ask with
`? :`, because a program can declare its own `operator !` and `&&`.

- The walk goes through struct fields, tuple and variant elements, fixed arrays, array elements and
  table values, and stops at a pointer. A key of a table is never cloned by an operator.
- A part is temporary when the whole value is, or when its own type says so (`Part#`): an operator for
  temporaries counts for it then. That holds for the target as for the source, so under a field `Part#` an
  operator that takes a regular target does not count. A struct is walked once for each pair of the two.
- An operator whose signature is not resolved yet and a part whose type is not are counted as pending, so
  the answer waits for both.
- When a type or its ancestor has an operator of its own, a raw `!:=` of a copyable value is a raw copy:
  inside that operator a call of `clone` would reach it again.
- The clone of a variant (`makeCloneVariant`, `ast_generate.cpp`) zeroes the value before it sets another
  alternative, copyable ones included: an operator may read its destination.

## `:=` as an initializer (`ast_infer_type_helper.cpp`, `ast_infer_type_function.cpp`) {#clone-init}

An initializer with `:=` becomes a call of `clone_to_move`, which assigns with `:=` inside. For a variable
of a simple type - a number, a string, an enumeration, a distinct type - that call is made only when the
assignment would reach a user's operator or report that none matches (`promoteCloneInit`,
`userCloneDecides`). Otherwise the value is copied, and a string that `:=` copies goes through
`clone_string`. `clone_to_move` takes a simple value by value, so a writable source goes to
`clone_to_move_ref`: an operator that writes its source then writes the caller's variable. That call is
right with no operator too, so it is also made while the signature of one is pending.

A variable declared with `:=` and no type takes the type of its source without the `#`
(`inferLetInitType`): the clone makes a regular value, as it does for a variable whose type is written.
A pointer keeps its `#`: its clone copies the address, and what it points at lives no longer for it.

## A clone of a temporary (`ast_infer_type_function.cpp`) {#clone-from-temporary}

A parameter `T` does not take a `T#`. So a temporary source gets a generated `clone` of its own, with the
same body and the source as `T#`, which makes every part of it temporary in turn: strings are copied, and
the operator of a part is picked for a temporary (`makeFieldwiseClone`). A temporary target gets one the
same way, with the target as `T#`. No generated `clone` takes its
source as `implicit`: it would take a temporary too, compete with an operator written for `T#`, and hide
from the parts that they are temporary. The entries of a temporary table come marked from `keys` and
`values`, save for plain values such as numbers.

An operator that takes the temporary sees temporary parts in its own body, so `:=` copies the strings
there, and `=` of one is an error.

## An unsafe operator inside a clone (`ast_infer_type_function.cpp`) {#unsafe-clone}

An assignment often runs a function the user did not write: a generated `clone` or `` clone`derived ``,
a `` copy`derived `` or `` move`derived ``, or a generic of `daslib/builtin.das`: `clone` of an array or
a table, or `clone_to_move` for an initialization. When such a generated function
(`isGeneratedAssign`), or an instance of any generic that is not `[unsafe_operation]` itself
(`takesUnsafeMark`), calls an `operator :=`, `=` or `<-` marked `[unsafe_operation]`, it gets the mark
too, and `inheritedUnsafe` beside it (`markCallerUnsafe`). So the error stands where the user wrote the
assignment or the call, and an `unsafe` block there is enough.

- Only a mark with `inheritedUnsafe` goes further up. `resize` of elements that can't stay uninitialized
  is unsafe for its own reason, and the `unsafe` block of the array clone that calls it answers for it.
- The mark follows the call that inference resolved. No second lookup guesses which operator runs, so an
  inherited operator, one whose signature resolves late and two that fit equally well all behave as in
  an assignment. An initialization through `=` or `<-` becomes a call of a builtin helper, and the
  helper's mark goes up the same way.
- An operator inherited from an ancestor is checked at once (`#assign-chain`). In these functions
  `chainAssignToAncestor` takes the need for `unsafe` as answered and marks the generated function, and
  the mark goes up from there.
- A caller may be finished by the time the mark appears, so setting it sends every function, global and
  structure of the module through inference again.
- An `unsafe` block inside a builtin generic does not answer for the operator. It is there for the
  generic's own reasons, an uninitialized local for example. A generic of any other module is ordinary
  code, and its `unsafe` block answers for what is in it (`ownUnsafeAnswers`).
- A lambda, a generator and a local function of a generic take no mark, because no call by name reaches
  them. The error stands at the assignment inside, and so does the `unsafe` block.
- A `:=` in the initializer of a global, a field default, a default argument of a plain function or a
  `static_let` variable stands outside any `unsafe` block, so there it is always an error.
  `= unsafe(clone(x))` is the way out.

## The address of an unsafe function (`ast_infer_type_function.cpp`, `parser_impl.cpp`) {#unsafe-function-address}

`@@` of a function marked `[unsafe_operation]`, by hand or by `#unsafe-clone`, asks for `unsafe` where the
address is taken (`reportUnsafeAddr`): the type of a function pointer does not carry the mark, so no call
through it can ask. A class method is a function-pointer field, and the parser writes the `@@` that fills
it. The user has no place to put `unsafe` there, so that address is `alwaysSafe`.

## A call of an unsafe method (`ast_infer_type_function.cpp`) {#unsafe-method-call}

A method call is an invoke of the method field, and the type of that field carries no mark. So the invoke
looks at the function the field holds in the class the call names: `obj->method()` asks for `unsafe` when
that function is marked `[unsafe_operation]` (`reportUnsafeMethodCall`). A read of the field as a value,
`obj.method` or `obj?.method`, asks for the same reason `@@` does (`reportUnsafeMethodField`).

A call through a base class names the base's function and runs the override. So the function of an
override of a marked method is marked by inference, written there or not (`markUnsafeOverride`), and a
direct call of it, `super.method()` and `@@` of it ask as for any marked function. An override that adds
the mark to a method whose base has none, an abstract one included, is an error: a call through the base
would ask for nothing.

## Fields in generated functions (`ast_generate.cpp`) {#generated-field-access}

A function generated for the fields of a struct handles the storage of each, so it reads the field raw
(`makeRawField`): a property of the same name does not stand in for it. A constant field is written
through a `reinterpret` to its plain type (`makeMutable`). `:=` reads it as a constant, so an overload
that writes its source is not picked. A field that can be copied and has no `:=`, its own or of a part, is
copied when its type can't be cloned from a constant (`copiesConstantField`): a constant pointer goes to one.

## A generic that names the struct (`ast_infer_type_function.cpp`) {#own-generic}

A plain function wins over a generic, so an ancestor's plain function would win over a generic that
names the derived struct. For a struct value a search for one of the four names with `_::` drops the
ancestor's function then (`preferOwnGeneric`). A generic that takes any type wins over an ancestor's
generic, not over an ancestor's plain function. Generics of the builtin module do not count.

## Private fields in generated functions (`ast_infer_type_helper.cpp`) {#private-field-access}

A private field is open to the methods of its class. A generated function that handles every field of a
struct is not a method, so `verifyPrivateFieldLookup` also lets in a generated function whose first
argument is that struct.

## A generic `finalize` (`ast_infer_type_function.cpp`) {#generic-finalize}

`delete` generates a finalizer when it finds no function, and the generated one is a plain function,
which wins over a generic in every later call. So before it generates, and for every ancestor
`nearestFinalizedAncestor` looks at, `hasGenericFinalize` asks whether a call of `_::finalize` picks a
user's generic. Then the `delete` becomes that call, and the struct counts as one with a written
`finalize` (`hasWrittenFinalize`).

- For a struct value, a generic whose parameter names another struct is not taken: it is an ancestor's,
  and leaves out the fields the derived struct adds. In a union `A | B` the first name that fits is the
  one that counts, because the parameter gets that type.
- One that names the struct, or takes any type, is ranked against an ancestor's function as
  `#own-generic` says.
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
struct adds: `#finalizer-chain` and `#assign-chain` ask for each ancestor on its own. The one exception
is a `finalize` that takes a pointer, which has the whole object and its memory in hand: there each
ancestor follows in the same way, and the nearest one that has a function wins, whichever search found
it. The functions of a farther ancestor, which `applyLSP` would rank as equal, are dropped.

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