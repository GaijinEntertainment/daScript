Fills the table of AST constants of ``context`` for ``function``, where native code finds by
key what the interpreter holds as a node: the type of a ``typeinfo ast_typedecl``. A JIT calls it
for every function it gives native code, as the ahead-of-time link does.
