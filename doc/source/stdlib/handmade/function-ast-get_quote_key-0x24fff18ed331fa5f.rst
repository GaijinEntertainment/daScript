The key of ``quote`` in the table of AST constants of a context: the mangled-name hash of
``function`` folded with the source location of ``quote`` and its number among the quotes of
``function`` at that location. Compiled code passes the key to the runtime, which clones the
quoted expression the link stored under it. 0 when ``quote`` is not a ``quote( )`` of ``function``.
