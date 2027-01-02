.. _finalizers:

=========
Finalizer
=========

Finalizers are special functions called in exactly two cases:

``delete`` is called explicitly on a data type:

.. code-block:: das

    var f <- [1,2,3,4]
    delete f

Lambda based iterator or generator is sequenced out:

.. code-block:: das

    var src <- [1,2,3,4]
    var gen <- generator<int&> capture (move(src)) ( $ {
        for ( w in src ) {
            yield w
        }
        return false
    })
    for ( t in gen ) {
        print("t = {t}\n")
    }
    // finalizer is called on captured version of src

By default finalizers are called recursively on subtypes.

If the memory model allows deallocation, standard finalizers also free the memory:

.. code-block:: das

    options persistent_heap = true

    var src <- [1,2,3,4]
    delete src                      // memory of src will be freed here

Custom finalizers can be defined for any type by overriding the ``finalize`` function:

.. code-block:: das

    struct Foo {
        a : int
    }
    def finalize ( var foo : Foo ) {
        print("we kill foo\n")
    }
    var f = Foo(a = 5)
    delete f                    // prints 'we kill foo' here

A custom finalizer can be generic. A plain function for the same type wins over it:

.. code-block:: das

    struct Cat {
        name : string
    }
    struct Dog {
        name : string
    }
    def finalize ( var pet : Cat | Dog ) {
        print("goodbye {pet.name}\n")
    }
    var cat = Cat(name = "Tom")
    delete cat                  // prints 'goodbye Tom' here

``delete`` of a class or a pointer calls a generic finalizer only when its argument names that class,
or is a pointer type. One that takes any type (``auto``) runs for tuples, variants, and structs with no
ancestor that has a plain ``finalize``.

--------------------------------
Rules and implementation details
--------------------------------

Finalizers obey the following rules:

If a custom ``finalize`` is available, it is called instead of default one.

``delete`` of a pointer or a lambda, or of a value that holds one, requires ``unsafe`` every time.
It does not when a custom ``finalize`` takes the value itself. For a struct, the fields that
the custom ``finalize`` of an ancestor covers do not count, and neither do ``@do_not_delete`` fields,
smart pointers and ``void?``.

For derived structs and classes, finalizers chain through the inheritance hierarchy — each level
finalizes its own fields and runs the parent's finalizer via ``delete super.self``
(written explicitly in user finalizers, generated automatically otherwise). See
:ref:`Classes <classes>`.

Pointer finalizers expand to calling ``finalize`` on the dereferenced pointer,
and then calling the native memory finalizer on the result:

.. code-block:: das

    var pf = new Foo
    unsafe {
        delete pf
    }

This expands to:

.. das-doc: skip
.. code-block:: das

    def finalize ( var __this:Foo?& explicit -const ) {
        if ( __this != null ) {
            _::finalize(deref(__this))
            delete /*native*/ __this
            __this = null
        }
    }

A custom ``finalize`` that takes the pointer replaces all of this, the release of the memory
included. It is also called for a pointer to a derived struct.

Static arrays call ``finalize_dim`` generically, which finalizes all its values:

.. code-block:: das

    var f : Foo[5]
    delete f

This expands to:

.. das-doc: skip
.. code-block:: das

    def builtin`finalize_dim ( var a:Foo aka TT[5] explicit ) {
        for ( aV in a ) {
            _::finalize(aV)
        }
    }

Dynamic arrays call ``finalize`` generically, which finalizes all its values:

.. code-block:: das

    var f : array<Foo>
    delete f

This expands to:

.. das-doc: skip
.. code-block:: das

    def builtin`finalize ( var a:array<Foo aka TT> explicit ) {
        for ( aV in a ) {
            _::finalize(aV)
        }
        __builtin_array_free(a,4,__context__,__lineinfo__)
    }

Tables call ``finalize`` generically, which finalizes all its values, but not its keys:

.. code-block:: das

    var f : table<string;Foo>
    delete f

This expands to:

.. das-doc: skip
.. code-block:: das

    def builtin`finalize ( var a:table<string aka TK;Foo aka TV> explicit ) {
        for ( aV in values(a) ) {
            _::finalize(aV)
        }
        __builtin_table_free(a,8,4,__context__,__lineinfo__)
    }

Custom finalizers are generated for structures. A field annotated ``@do_not_delete`` is skipped
entirely — no ``finalize`` call is generated for it, and nothing it owns is freed.
``memzero`` clears structure memory at the end:

.. code-block:: das

    struct Goo {
        a : Foo
        @do_not_delete b : array<int>
    }

    var g <- default<Goo>
    delete g

This expands to:

.. das-doc: skip
.. code-block:: das

    def finalize ( var __this:Goo explicit ) {
        _::finalize(__this.a)
        memzero(__this)
    }

``b`` does not appear in the generated body at all. The trailing ``memzero`` still zeroes its
bytes together with the rest of the structure.

A ``const`` field is finalized like a mutable one: ``delete`` frees an ``array<int> const`` field,
and the struct that a ``Foo? const`` field points to. The same holds for a ``const`` element of a
tuple, a variant, an array, a table or a fixed array. Only a raw pointer to a constant struct,
tuple or variant (``Foo const?``) is left alone, as its finalizer would write the pointee. Mark a
``const`` field that borrows its data ``@do_not_delete``.

Tuples behave similarly to structures. There is no way to ignore individual fields:

.. code-block:: das

    var t : tuple<Foo; int>
    delete t

This expands to:

.. das-doc: skip
.. code-block:: das

    def finalize ( var __this:tuple<Foo;int> explicit -const ) {
        _::finalize(__this._0)
        memzero(__this)
    }

Variants behave similarly to tuples. Only the currently active variant is finalized:

.. code-block:: das

    var t : variant<f:Foo; i:int; ai:array<int>>
    delete t

This expands to:

.. das-doc: skip
.. code-block:: das

    def finalize ( var __this:variant<f:Foo;i:int;ai:array<int>> explicit -const ) {
        if ( __this is f ) {
            _::finalize(__this.f)
        } elif ( __this is ai ) {
            _::finalize(__this.ai)
        }
        memzero(__this)
    }

A member of a structure, tuple or variant is finalized through ``_::finalize``, so a module that
defines its own ``finalize`` for the member's type has it called. An ``array`` or ``table``
member reaches ``builtin`finalize`` only when the deleting module defines no such overload.

.. _finalizers_home_module:

A struct's own ``finalize`` is found from any module. When the deleting module sees no ``finalize``
for the struct, ``delete`` calls the one in the module that declares the struct. This works even when
the deleting module does not require that module, or when the function is private. A ``finalize`` that
needs a default argument to be filled in is not found this way.

The ``finalize`` of every ancestor is found the same way, so ``delete`` of a derived struct and
``delete super.self`` reach it from any module.

``clone``, ``operator =`` and ``operator <-`` are found the same way, from the type of the left side.
Between two values of a derived struct the one of an ancestor is found too, and it assigns the
ancestor's part (see :ref:`Copy, move and clone operators <functions_derived_assign>`).

Lambdas and generators have their capture structure finalized.
Lambdas can have custom finalizers defined as well (see :ref:`Lambdas <lambdas_finalizer>`).

Classes can define custom finalizers inside the class body (see :ref:`Classes <classes_finalizer>`).

.. seealso::

    :ref:`Structs <structs>` for struct finalizer expansion,
    :ref:`Tuples <tuples>` and :ref:`Variants <variants>` for composite type finalization,
    :ref:`Arrays <arrays>` and :ref:`Tables <tables>` for container finalization,
    :ref:`Move, copy, and clone <clone_to_move>` for delete-after-move semantics,
    :ref:`Options <options>` for ``persistent_heap`` and memory deallocation policies.
