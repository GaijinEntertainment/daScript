.. _clone:

=====
Clone
=====

Clone is designed to create a deep copy of the data.

For an overview of when to use copy (``=``), move (``<-``), and clone (``:=``),
see :ref:`Move, Copy, and Clone <move_copy_clone>`.

Cloning is invoked via the clone operator ``:=``:

.. das-doc: given var a, b, y : array<int>
.. code-block:: das

    a := b

Cloning can be also invoked via the clone initializer in a variable declaration:

.. code-block:: das

    var x := y

This in turn expands into ``clone_to_move``:

.. das-doc: alt
.. code-block:: das

    var x <- clone_to_move(y)

(see :ref:`clone_to_move <clone_to_move>`).

----------------------------------------
Cloning rules and implementation details
----------------------------------------

Cloning obeys the following rules.

Certain types like blocks, lambdas, and iterators can't be cloned at all.

However, if a custom clone function exists, it is immediately called regardless of the type's cloneability:

.. code-block:: das

    struct Foo {
        a : int
    }

    def clone ( var x : Foo; y : Foo ) {
        x.a = y.a
        print("cloned\n")
    }

    var l = Foo(a=1)
    var cl : Foo
    cl := l                 // invokes clone(cl,l)

A ``clone`` in the module that declares the struct is found even when the cloning module does not
require that module (see :ref:`Finalizers <finalizers_home_module>`). A derived struct with no ``clone``
of its own is cloned by the ``clone`` of its ancestor and then field by field for the fields it adds
(see :ref:`Copy, move and clone operators <functions_derived_assign>`).

An ``operator :=`` is chosen as a function is chosen for a call, for the whole value and for each field, element or table value
in it, at an assignment and at an initialization alike. One that takes ``var src`` does not take a constant. When a type has an
``operator :=`` and none of its overloads takes the source, the clone does not compile.

A value that can be copied is copied whole when no ``operator :=`` of the program takes part in its clone, except one that
holds a string and is temporary or is cloned under ``options multiple_contexts``. Otherwise it is cloned part by part, as a
value that can't be copied is:

.. code-block:: das

    struct Counter {
        id : int
    }

    def operator := ( var dst : Counter&; src : Counter ) {
        dst.id = src.id + 100
    }

    struct Named {
        counter : Counter
        name : string
    }

    def duplicate ( from : Named ) : Named {
        var to : Named
        to := from      // runs the operator for to.counter, copies to.name
        return to
    }

``typeinfo has_user_clone(type<Named>)`` is true when the type, a part of it, an element of an array or a value of a table
has an ``operator :=`` of the program. A key of a table is always copied.

Cloning is permitted across the regular/temporary boundary: a temporary value can be cloned into a regular one and vice versa (see :ref:`Temporary types <temporary>`).
A clone of a temporary value copies every string in it, however deep; a pointer is copied as a pointer. A clone of a regular
value copies the string pointers, unless ``options multiple_contexts`` is on.

An ``operator :=`` that takes ``T`` does not take a temporary ``T#``. Declare the source as ``T | #`` to take both, or write a
second operator for ``T#``:

.. code-block:: das

    struct Part {
        text : string
    }

    def operator := ( var dst : Part&; src : Part | # ) {
        dst.text := src.text    // copies the string of a temporary source
    }

A type whose only ``operator :=`` takes ``T#`` keeps the built-in clone for a regular source.

POD types with no ``operator :=`` in them are copied instead of cloned:

.. code-block:: das

    var a,b : int
    var c,d : int[10]
    a := b
    c := d

This expands to:

.. code-block:: das

    a = b
    c = d

Handled types provide their own clone functionality via ``canClone``, ``simulateClone``,
and appropriate ``das_clone`` C++ infrastructure (see :ref:`Handles <handles>`).

For static arrays, the ``clone_dim`` generic is called,
and for dynamic arrays, the ``clone`` generic is called.
Those in turn clone each of the array elements:

.. code-block:: das

    struct Foo {
        a : array<int>
        b : int
    }

    var a, b : array<Foo>
    b := a
    var c, d : Foo[10]
    c := d

This expands to (as printed by ``daslang -log``, which shows the instantiated generics):

.. das-doc: skip
.. code-block:: das

    def builtin`clone ( var a:array<Foo aka TT> explicit; var b:array<Foo aka TT> ==const ) {
        let ln = length(b)
        resize(a,ln)
        return if ( ln == 0 )
        for ( aV,bV in a,b ) {
            aV := bV
        }
    }

    def builtin`clone_dim ( var a:Foo[10] explicit; b:Foo const[10] explicit ) {
        for ( aV,bV in a,b ) {
            aV := bV
        }
    }

When the element type is POD and has no ``operator :=``, its own or of a part, both generics substitute a
single ``memcpy`` for the element-by-element loop.

For tables, the ``clone`` generic is called, which in turn clones its values:

.. code-block:: das

    var a, b : table<string;Foo>
    b := a

This expands to:

.. das-doc: skip
.. code-block:: das

    def builtin`clone ( var a:table<string;Foo aka VT> explicit; var b:table<string;Foo aka VT> ==const ) {
        clear(a)
        for ( k,v in keys(b),values(b) ) {
            kk !:= k        // the string-key overload clones the key as well, never through an operator
            a[kk] := v
        }
    }

For structures, the default ``clone`` function is generated, in which each element is cloned:

.. code-block:: das

    struct Foo {
        a : array<int>
        b : int
    }

This expands to:

.. das-doc: skip
.. code-block:: das

    def clone ( var a:Foo explicit; b:Foo const ==const ) {
        a.a := b.a
        a.b = b.b   // note copy instead of clone
    }

A second one with ``var b`` is generated for a source that is not constant, so that an ``operator :=`` of a field
gets the source as it is. The same goes for tuples and variants.
A temporary source gets a clone of its own, with ``b:Foo#``.

For tuples, each individual element is cloned:

.. code-block:: das

    var a, b : tuple<int;array<int>;string>
    b := a

This expands to:

.. das-doc: skip
.. code-block:: das

    def clone ( var dest:tuple<int;array<int>;string> -const; var src:tuple<int;array<int>;string> ==const -const ) {
        dest._0 = src._0
        dest._1 := src._1
        dest._2 = src._2
    }

For variants, only the currently active element is cloned:

.. code-block:: das

    var a, b : variant<i:int;a:array<int>;s:string>
    b := a

This expands to:

.. das-doc: skip
.. code-block:: das

    def clone ( var dest:variant<i:int;a:array<int>;s:string> -const; var src:variant<i:int;a:array<int>;s:string> ==const -const ) {
        if ( src is i ) {
            set_variant_index(dest,0)
            dest.i = src.i
        } elif ( src is a ) {
            set_variant_index(dest,1)
            dest.a := src.a
        } elif ( src is s ) {
            set_variant_index(dest,2)
            dest.s = src.s
        }
    }

When the active element changes, ``dest`` is zeroed before its index is set.

.. _clone_to_move:

----------------------------
clone_to_move implementation
----------------------------

``clone_to_move`` is implemented via regular generics as part of the builtin module.
The ``| #`` in the argument type accepts a temporary source, and ``-#`` on the return
type makes the result a regular (non-temporary) value:

.. das-doc: signatures
.. code-block:: das

    def clone_to_move(clone_src : auto(TT) ==const | #) : TT -const -# {
        unsafe {
            var clone_dest : TT -#
            clone_dest := clone_src
            return <- clone_dest
        }
    }

A second overload with a ``var`` source exists, so that a mutable value can be cloned too.

Note that for non-cloneable types, Daslang will not promote ``:=`` initialize into ``clone_to_move``,
unless the type or its ancestor has a custom ``clone``.

.. seealso::

    :ref:`Move, copy, and clone <move_copy_clone>` for move, copy, and assignment rules,
    :ref:`Finalizers <finalizers>` for delete and finalization semantics,
    :ref:`Structs <structs>` and :ref:`Variants <variants>` for custom clone expansion.
