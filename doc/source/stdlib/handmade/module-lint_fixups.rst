The lint_fixups module holds what the lint passes share: the source
text of a node or a range, the ``--fix`` edits with the checks a rewrite
must pass, and the tests of an expression's shape.

All functions and symbols are in "lint_fixups" module, use require to get access to it.

.. code-block:: das

    require daslib/lint_fixups
