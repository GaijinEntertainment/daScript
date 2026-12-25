# templates architecture

## The body of a `[template]` clone still names the arguments it lost {#erased-argument}

`[template]` replaces a call to a generic's instance with a call to a clone that has no template
arguments. The instance's body was inferred at least once with the arguments in place, so most
uses of an argument's type are already folded. A `static_if` that waits for the type of a generic
call has branches no pass has visited, and those still name the argument and its aliases.

The clone keeps both as types, in generated locals at the top of its body: `` `alias`TT `` for an
alias and `` `erased`t `` for an argument. Each is a function pointer whose one parameter has the
kept type, so the type may be one a local variable can not have.

The locals serve inference only. `dropTypeCarriers` (`src/ast/ast_parse.cpp`, repo root) removes
them when a module has inferred without an error, before any annotation's `patch`: the shader
emitters read a body before the optimizer runs, and they refuse a local of a function type. A
later inference of the same body needs none of them, because every type in it is resolved.

`InferTypes::findErasedArgumentType` (`src/ast/ast_infer_type.cpp`, repo root) reads the second
kind in an instance of a generic: a name that is no `assume`, local or block argument, and no
argument the clone kept, becomes `type<T>` of the erased one. The lookup stands where the
argument's own lookup stood, so the name hides a global or a `with` field, and a lambda, a local
function or a `match` arm that binds the same name reads its own. A rewrite of the names in the
clone can not do that: it has to repeat every scope rule of inference, and a macro that has not
expanded yet binds names only the macro knows. An argument's `aka` name gets a local of its own.

Inference makes `ref2value(type<T>)` a zero value, so a read of the argument's value would compile
and give 0. The clone therefore drops that node around the name, and the read is an error.

An alias is looked up from the last local that has it, and the type of an erased argument carries
aliases too. The `` `erased` `` locals therefore stand in front of the `` `alias` `` ones, and the
clone also keeps the aliases that its remaining arguments bind.
