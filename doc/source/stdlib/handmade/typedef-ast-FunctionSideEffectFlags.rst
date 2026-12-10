side-effect properties of the `Function` object.
Function is unsafe.
User specified [sideeffects] annotation to indicate side effects.
Function may modify external state.
Function may modify argument values.
Function may access global state (variables and such).
Function is using 'invoke', so we don't know any additional side effects.
Function captures a string.
Function may raise: it can panic or throw when called, so an unused call is not deleted.
Function may not end: it holds a loop the compiler cannot count, so an unused call is not deleted.
