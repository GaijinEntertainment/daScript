# src/ast architecture notes - static members

Companion to `ARCHITECTURE.md` in this folder.

## A static method through the class name (`ast_infer_type.cpp`, `ast_infer_type_helper.cpp`) {#static-member-dot}

A static method of a class or a structure is an ordinary function named ``Class`name``.
`Class.name(args)` reaches it with no grammar rule of its own. The parser reads `Class` as a variable and the call
as a method call on it, so the form arrives at inference as a method invoke or a
named-argument method call whose receiver is an `ExprVar` that names no variable.

Inference turns that receiver into the type expression `type<Class>` and changes nothing else
(`findQualifiedClass`). A type expression before a method call already had one meaning, and it
keeps it: `a.name(args)` is `name(a, args)`, so `type<Class>.name(args)` first looks for a
function `name` that takes the type as its first argument. Only when there is none does the
call go to the static method. `Class.name(args)` and `type<Class>.name(args)` are therefore one
path, and a program that compiled before compiles to the same calls. A generic's own type
alias is not a class name: `type<TT>.name(args)` is its spelling.

The name is taken for a class only when nothing else can claim it. `findQualifiedClass`
refuses a name that is a variable, also one whose type is not resolved yet; a name two visible
modules declare as a global, which stays the ambiguity error it was; a name an enclosing `with`
binds once its object has a type, or an enclosing `for` iterates and has not declared yet
(`nameMayBindLater`), because a receiver that became a type expression is never looked up as a
variable again; an enumeration or a bitfield of that
name, which keeps `Name.value`; and a name that spells no class or more than one. The class
lookup goes through the library's own structure, alias and enumeration lookups, so a private
class or typedef of another module does not compete.

The static call drops the receiver and walks the parent chain, nearest class first. A
positional call takes the first class whose ``Class`name`` accepts the arguments. Before that
lookup, every function and generic the name and the arguments match has to belong to that very
class (`anotherClassAnswers`): when one of a same-named class of another module matches too,
the call is an error that says the static method is hidden, never a call of the other class.
The test runs before the lookup because a lookup that picks a generic has already made its
instance. A named-argument call picks the class by name (`findStaticMethodOwner`: the
nearest class that declares a static method of that name which the code being inferred can
see and call - in a generic instance that is the generic's own module too) and becomes a plain
named call. Both follow a lookup that found nothing, so both wait while a candidate's signature
is pending (`ARCHITECTURE_INFER.md#pending-signature`): the free function, or a nearer class's
method, may still take the call.

A member of an instance is not called through the class. A class method is a function-typed
field, so `type<Class>.method` has a type and the invoke would pass the type expression as
`self`; the receiver block reports it instead.

`staticMethodName` spells the function so the lookup lands in the class's module: `__::` for a
class of the module being compiled, the module's name when the code being inferred can see
that module, `_::` otherwise - a generic instanced here from another module is the case.

A read through a class name is not rewritten: `Class.count` does not reach a static variable.
`reportClassMember` says which of three things the name is - a static variable, with its
backtick name; a static method that is not called, with its address ``@@Class`name``; or no
static member. A call whose arguments match no static method reports the ordinary mismatch with
its candidates (`reportClassMethodCall`), and the field under that call reports nothing
(`pendingMethodCallee` marks it for its one visit). `pendingDotQualifier` marks the name before
a dot the same way, so a read through a class name is reported once and not also as a missing
variable.

An instance before the dot is not a class name. `object.name(args)` passes the object as the
first argument, and `object.count` reads the static variable, as `type<Class>.count` does.
