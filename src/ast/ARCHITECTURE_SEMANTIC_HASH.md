# src/ast architecture notes - semantic hashes

Companion to `ARCHITECTURE.md` in this folder.

## The hash of the data a type holds (`ast_typedecl.cpp`, `ast.cpp`) {#data-semantic-hash}

`getOwnSemanticHash` walks a type, the structures, enumerations and handled types it reaches, and
answers one hash of their content. AOT asks for everything: `const`, every other type flag, a
structure's typedefs. `TypeDecl::getDataSemanticHash` runs the same walk with
`HashBuilder::dataOnly` set, which leaves out what does not change the stored data, so a value has
one hash whatever call path its type came through:

- of the type flags, only `ref`, `smartPtr` and `smartPtrNative` go in - `const`, temporary,
  implicit, explicit and the rest do not. `typeinfo semantic_hash` clears `ref` on the outermost
  type; a `ref` left below it is part of a function signature.
- the expression a fixed array's size came from and a structure's typedefs do not go in. The alias
  name of a type is in neither form of the hash.
- the module-qualified name of a structure, enumeration or handled type goes in, so a renamed or
  moved type has another hash.
- the names, order and types of structure fields go in, and so do the names of tuple, variant and
  bitfield members, the names and values of an enumeration, and the content a handled type reports
  through `TypeAnnotation::getOwnSemanticHash`. A distinct type is not its underlying type.
- the argument names of a function, lambda or block type do not go in: they are not part of the type.

A count or an index goes in as `uint64_t`, not `size_t`: `HashBuilder::update` hashes the
bytes of its argument, and wasm32 loads data a 64-bit build saved.

A structure or a handled type the walk meets again writes its name, which ends the recursion and
still tells `tuple<P; Q; P>` from `tuple<P; Q; Q>`.

`typeinfo semantic_hash` folds during inference, when a field type, a fixed array's size or an
enumeration value can still be unresolved. The walk clears `HashBuilder::inferred` then, and the trait reports "not fully
inferred yet" and folds on a later pass. `TypeDecl::isFullyInferred`, which every trait checks
first, does not see the fields of a structure inside a container, or enumeration values.

`binary_save` and `binary_load` pass the folded hash to their builtins. The serializer writes it
once, ahead of the data, and `binary_load` refuses data whose hash differs, so the data itself
carries no types - except a function, which stores its mangled name hash, because it is looked up
in the loading context. `binary_save` refuses a lambda that is not null: its capture is named by the
lambda's place in the source, which the saved type does not describe. A null lambda stores nothing
and loads as null.
A variant stores the index of its active member. A load that changes the active member zeroes the
variant first, so the new member never reads the old one's bytes.
