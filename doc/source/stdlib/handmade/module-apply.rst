The APPLY module provides the ``apply`` macro for iterating over struct, tuple,
and variant fields at compile time. Each field is visited with its name and
a reference to its value, enabling generic per-field operations like
serialization, printing, and validation.

All functions and symbols are in "apply" module, use require to get access to it.

.. code-block:: das

    require daslib/apply

Example:

.. code-block:: das

    require daslib/apply

    struct Foo {
        a : int
        b : float
        c : string
    }

    [export]
    def main() {
        var foo = Foo(a = 42, b = 3.14, c = "hello")
        apply(foo) $(name, field) {
            print("{name} = {field}\n")
        }
    }
    // output:
    // a = 42
    // b = 3.14
    // c = hello

When the block has no function-escaping ``return``, it runs inline once per field — no helper function
and no per-field block invoke — so it is cheap enough for hot paths like serialization. The value
is evaluated once, and ``field`` is a reference to the field. A block that uses ``return`` to skip a field falls back
transparently to a generated per-field helper, where ``return`` keeps its block-local "skip this field"
meaning; nothing the caller writes changes.

For a struct, a typed block argument after the field is a *mark*: it is bound to the field annotation
of its name as a compile-time constant, so ``static_if`` can branch on it.

.. code-block:: das

    struct Record {
        @column = "user_name" name : string
        @skip id : int
    }

    var record = Record(name = "bob", id = 7)
    apply(record) $(name, field; column : string; skip : bool) {
        static_if (!skip) {
            print("{empty(column) ? name : column} = {field}\n")
        }
    }

``apply(value, other)`` walks two values of one struct type, with one field argument per value. The
compiler rejects a ``return`` in the block of this form.

``apply_inline`` always pastes the block in place, so ``return``, ``break`` and ``continue`` in it
belong to the code around the call: ``return`` leaves the function. ``apply_imm`` is a struct-only
variant that always inlines as well, and rejects a block that uses ``return``.

.. seealso::

   :ref:`tutorial_apply` — comprehensive tutorial covering structs,
   tuples, variants, ``static_if`` dispatch, mutation, generic
   ``describe``, the 3-argument annotation form, field marks,
   two values and ``apply_inline``.
