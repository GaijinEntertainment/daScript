# A literal or comprehension element that moves its source

This document follows `ARCHITECTURE_COMMON.md`.

## An element that moves a named value (`ast_infer_type_helper.cpp`, `ast_infer_type_make.cpp`) {#literal-element-move}

An array, fixed-array or tuple literal builds each element in place, and so does the `push` or
`emplace` a comprehension lowers to. An element whose type cannot be copied is moved in, which
empties its source. A table literal is an array literal of key-value tuples, so its values follow
the tuple rule.

`needsExplicitMove` reports such an element unless it is a temporary. A variable, a field, an
index, a dereference and a call that returns a reference are all reported; so is a field or an
index of a temporary. The element is an error at
`visitMakeArrayIndex`, `visitMakeTupleIndex` and the `visit` of an array or table comprehension,
each naming `<-`.
A temporary element is not reported (`isTemporaryElement`): what `isMovableTemporary` accepts -
a literal, a lambda or block, a `new`, a call or invoke that returns by value - and a `? :`
whose two arms are both temporary. `<- x` is not reported either: the move is written. In an element list, a
`k => <- v` pair and the element of an array or table comprehension the parser lowers it to a
call of
`builtin::consume_argument`, which `isConsumeArgumentCall` names. A `generated` element is
reported like any other: `force_generated` marks a macro's whole emission, the user's own
expressions spliced into it included.

The iterator form, `[iterator for (...); x]`, moves nothing and is not checked. Its generator
takes the element's type as written (`generateComprehensionIterator`, `ast_generate.cpp`): an
element that is a reference yields references, and only a value that cannot be copied - a
temporary - is yielded by move. The grammar takes no `<-` there.

A named tuple field keeps its value as written: `name <- v` and `name := v` set `userSaidMove`
and `userSaidClone` on the value (`ast_namedTupleValue`), and nothing wraps it. A macro that
takes a named tuple as its arguments reads the same values with either operator. A visitor can
replace the value - inference replaces a destructured variable with a field read - so
`ExprMakeTuple::visit` (`ast.cpp`) carries the two flags over to whatever stands in the element.
Both AST printers (`ast_print.cpp`, `daslib/ast_print.das`) print a `userSaidMove` element as
`<- v`, so printed source still says the move. A tuple that
reaches inference is not reported for a `userSaidMove` value, and a `userSaidClone` value becomes
a call of `clone_to_move` there, whatever its type - as a struct field written `:=` does - so a
type with its own `clone` runs it.

`relaxed_literal_move` (policy and option, off by default) turns the report and the clone off,
and every such element moves as written. A struct or variant field has its own check at its own
site: `=` on a type that cannot be copied is an error there unless `canRelaxAssign` accepts the
value.
