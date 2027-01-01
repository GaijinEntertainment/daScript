.. _tables:


=====
Table
=====

.. index::
    single: Tables

Tables are associative containers implemented as a set of key/value pairs:

.. das-doc: given var tab : table<string; int>
.. das-doc: given struct Bag { tab : table<string; int> }
.. das-doc: given var bag : Bag
.. das-doc: given var tab1 : table<string; int>
.. das-doc: given var tab2 : table<string; int>
.. code-block:: das

    var tab : table<string; int>
    tab["10"] = 10
    tab["20"] = 20
    tab["some"] = 10
    tab["some"] = 20  // replaces the value for 'some' key

Indexing a table is safe by default — it does not require an ``unsafe`` section (see
``unsafe_table_lookup`` below for the policy that changes this).

Daslang containers store unboxed values, so table lookups via the index operator (``tab[key]``) can
cause undefined behavior when the **same table** is referenced more than once in the **same expression**.
Consider the following example:

.. das-doc: expect error[30250]
.. code-block:: das

    tab["1"] = tab["2"]               // ERROR: potential table lookup collision

What happens is the table may get resized after either ``tab["1"]`` or ``tab["2"]`` if the key is missing
(similar to C++ STL hash_map), invalidating the reference returned by the other lookup.

The compiler detects this and reports ``error[30250]: potential table lookup collision``. The check
catches any expression where the same table appears in two or more index operations that keep the
result as a reference (assignments, moves, clones). Value lookups (where the result is immediately
copied out) are safe and not flagged. Setting ``CodeOfPolicies::temp_table_lint_warning`` downgrades
the error to a compiler-log warning.

Other dangerous patterns include:

.. das-doc: expect error[30250]
.. code-block:: das

    tab["1"] := tab["2"]              // ERROR: clone between two lookups
    tab["1"] <- tab["2"]              // ERROR: move between two lookups
    bag.tab["1"] = bag.tab["2"]       // ERROR: same table via field access

A single ``tab[key]`` in an expression is always safe. Multiple lookups of **different** tables in the
same expression are also safe:

.. code-block:: das

    tab1["1"] = tab2["2"]             // OK: different tables

It is possible to make **all** table lookups unsafe (requiring an ``unsafe`` block) via ``CodeOfPolicies``
or the following option:

.. das-doc: alt
.. code-block:: das

    options unsafe_table_lookup        // makes every tab[key] require unsafe

    var scores : table<string; int>
    unsafe {
        scores["one"] = 1              // now requires unsafe
    }

Safe navigation of the table is safe, since it does not create missing keys:

.. code-block:: das

    var tab <- { "one"=>1, "two"=>2 }
    let t = tab?["one"] ?? -1             // this is safe, since it does not create missing keys
    assert(t==1)

It can also be written to:

.. code-block:: das

    var tab <- { "one"=>1, "two"=>2 }
    var dummy = 0
    tab?["one"] ?? dummy = 10   // if "one" is not in the table, dummy will be set to 10

A collection of safe functions is available for working with tables, even if the table is empty or gets resized.

There are several relevant builtin functions: ``clear``, ``key_exists``, ``get``, and ``erase``.
``get`` works with block as last argument, and returns if value has been found. It can be used with the rbpipe operator:

.. code-block:: das

    let tab <- { "one"=>1, "two"=>2 }
    let found = get(tab,"one") $(val) {
        assert(val==1)
    }
    assert(found)

A non-constant version is available as well:

.. code-block:: das

    var tab <- { "one"=>1, "two"=>2 }
    let found = get(tab,"one") $(var val) {
        val = 123
    }
    let t = tab |> get_value("one")
    assert(t==123)

``insert``, ``insert_clone``, and ``emplace`` are safe ways to add elements to a table:

.. code-block:: das

    var tab <- { "one"=>1, "two"=>2 }
    tab |> insert("three",3)         // insert new key/value pair
    tab |> insert_clone("four",4)    // insert new key/value pair, but clone the value
    var five = 5
    tab |> emplace("five",five)      // insert new key/value pair, but move the value

The value of a table has to take up memory, as the element of an array does (see
:ref:`Arrays <arrays>`): a structure with no fields has size 0, and ``table<int; NoFields>`` is
error 30254. For keys without values use the set form, ``table<int>``.

Tables (as well as arrays, structs, and handled types) are passed to functions by reference only.

Tables cannot be assigned, only cloned or moved.

.. code-block:: das

    def clone_table(var a, b : table<string; int>) {
        a := b      // a is now a deep copy of b
        clone(a, b) // same as above
    }

    def move_table(var a, b : table<string; int>) {
        a <- b  // a now points to the same data as b, and b is empty
    }

Plain assignment is rejected:

.. das-doc: expect error[30950]
.. code-block:: das

    def assign_table(var a, b : table<string; int>) {
        a = b       // error[30950]: this type can't be copied
    }

A table literal can also be move-assigned to an existing variable:

.. code-block:: das

    var tab <- { "one"=>1, "two"=>2 }
    // ... use tab ...
    tab <- { "three"=>3, "four"=>4 }    // replaces contents via move

The same works with table comprehensions:

.. code-block:: das

    var tab <- { 0=>0 }
    tab <- { for(x in range(5)); x => x * x }  // move comprehension result into tab

Table keys can be not only strings, but any other 'workhorse' type as well.

Tables can be constructed inline:

.. code-block:: das

    let tab <- { "one"=>1, "two"=>2 }

This is syntax sugar for:

.. code-block:: das

    let tab : table<string; int> <- to_table_move(fixed_array<tuple<string; int>>(("one",1),("two",2)))

Alternative syntax is:

.. code-block:: das

    let tab <- table("one"=>1, "two"=>2)
    let tab <- table<string; int>("one"=>1, "two"=>2)

A table that holds no associative data can also be declared:

.. code-block:: das

    var tab : table<int>
    tab |> insert(1)        // this is how we insert a key into such table

A table can be iterated over with the ``for`` loop:

.. code-block:: das

    var tab <- { "one"=>1, "two"=>2 }
    for ( key, value in keys(tab), values(tab) ) {
        print("key: {key}, value: {value}\n")
    }

A table that holds no associative data only has keys.

The keys and the values of a temporary table are temporary as well (see :ref:`Temporary types
<temporary>`), and so is a tuple of ``each_kv``. A plain value - a number, a ``bool``, an
enumeration - holds no memory of the table and is as in any other table. Clone any other entry to
keep it:

.. das-doc: expect error[30341]
.. code-block:: das

    def remember(var names : array<string>; tab : table<int; string>#) {
        for ( name in values(tab) ) {
            names |> push_clone(name)       // copies the string
            names |> push(name)             // error, name is string#
        }
    }

.. seealso::

    :ref:`Datatypes <datatypes_and_values>` for a list of key and value types,
    :ref:`Iterators <iterators>` for ``keys`` and ``values`` iterator patterns,
    :ref:`Move, copy, and clone <clone_to_move>` for table move and clone semantics,
    :ref:`Locks <locks>` for table locking during iteration and find,
    :ref:`Unsafe <unsafe>` for ``unsafe_table_lookup`` and pointer-related operations,
    :ref:`Tuples <tuples>` for the inline table construction syntax.

