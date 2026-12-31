.. _arrays:


=====
Array
=====

.. index::
    single: Arrays

An array is a sequence of values indexed by an integer number from 0 to the size of the
array minus 1. An array's elements can be obtained by their index:

.. code-block:: das

  var a = fixed_array<int>(1, 2, 3, 4) // fixed size of array is 4, and content is [1, 2, 3, 4]
  assert(a[0] == 1)

  var b: array<int>
  push(b,1)
  assert(b[0] == 1)

Alternative syntax is:

.. code-block:: das

  var a = fixed_array(1,2,3,4)

An array literal takes its element type from its first element. A literal that starts with
``null`` takes the type of the first element that is not ``null``, and a fixed array or array
literal of ``null`` alone takes the pointer type of the variable, field, assignment or
``return`` it initializes:

.. code-block:: das

  var x = 1
  var px = unsafe(addr(x))
  var a = fixed_array(null, px)                     // int?[2]
  var b : int? [2] = fixed_array(null, null)        // int?[2]
  var c : array<int?> <- [null, null]               // array<int?>

With nothing to name the type, ``fixed_array(null, null)`` is ``void?[2]``. As a function
argument, write ``fixed_array<int?>(null, null)``.

There are static arrays (of fixed size, allocated on the stack), and dynamic arrays (size is dynamic, allocated on the heap):

.. code-block:: das

  var a = fixed_array(1, 2, 3, 4) // fixed size of array is 4, and content is [1, 2, 3, 4]
  var b: array<string>            // empty dynamic array
  push(b, "some")                 // now it is 1 element of "some"
  b |> push("some")               // same as above line, but using pipe operator

The element of an array, dynamic or fixed, has to take up memory. A structure with no fields and a tuple
with no elements have size 0. An array of a structure that holds one of them as a field is allowed, but
an array of the empty type itself does not compile:

.. das-doc: expect error[30112]
.. code-block:: das

  struct NoFields {}
  var a : array<NoFields>         // error[30112]: can't have an array of a type of size 0
  var b : NoFields[3]             // error[30112]: can't have a fixed array of a type of size 0

Dynamic sub-arrays can be created out of any array type via range indexing:

.. code-block:: das

  var a  = fixed_array(1,2,3,4)
  let b <- a[1..3]               //  b is [2,3]

In reality ``a[b]``, where b is a range, is equivalent to ``subarray(a, b)``.

Resizing, insertion, and deletion of dynamic arrays and array elements is done through a set of
standard functions (see :ref:`built-in functions <stdlib_builtin>`).

The relevant builtin functions are: ``push``, ``push_clone``, ``emplace``, ``reserve``, ``resize``, ``erase``, ``length``, ``clear``, ``empty`` and ``capacity``.

Arrays (as well as tables, structures, and handled types) are passed to functions by reference only.

Arrays cannot be copied; only cloned or moved.

.. code-block:: das

  def clone_array(var a, b: array<string>) {
    a := b      // a is now a deep copy of b
    clone(a, b) // same as above
  }

  def move_array(var a, b: array<string>) {
    a <- b  // a now points to the same data as b, and b is empty
  }

Arrays can be constructed inline:

.. code-block:: das

  let arr = fixed_array(1.,2.,3.,4.5)

This expands to:

.. code-block:: das

  let arr : float[4] = fixed_array<float>(1.,2.,3.,4.5)

Fixed-size arrays can be multi-dimensional. Dimensions read outermost first —
``float[4][4]`` is 4 rows of ``float[4]`` — and indexing peels one level at a time:

.. code-block:: das

  var m : float[4][4]
  m[1][2] = 5.0          // m[1] is a float[4] row; m[1][2] is a float
  var total = 0.0
  for ( row in m ) {     // iterates the 4 rows
    total += row[2]
  }

Fixed-size array types compose with type aliases, including arrays of aliased arrays:

.. code-block:: das

  typedef M4 = float[4][4]

  var stack : M4[10]       // 10 matrices
  stack[0][1][2] = 3.0

Unlike dynamic arrays, fixed-size arrays of copyable elements copy with plain
assignment:

.. code-block:: das

  var a = fixed_array(1, 2, 3, 4)
  var b = a       // b is a copy
  b[0] = 99       // a[0] is still 1

``typeinfo dim`` returns the outermost dimension of a fixed-size array. See
:ref:`Generic Programming <generic_programming>` for how fixed-size arrays bind to
generic arguments (``auto(TT)`` binds the whole array, ``auto(TT)[]`` peels one
level, ``-[]`` removes one level).

Dynamic arrays can also be constructed inline:

.. code-block:: das

  let arr <- ["one", "two", "three"]

This is syntactic equivalent to:

.. code-block:: das

  let arr : array<string> <- array<string>("one","two","three")

Alternative syntax is:

.. code-block:: das

  let arr <- array(1., 2., 3., 4.5)
  let arr <- array<float>(1., 2., 3., 4.5)

Arrays of structures can be constructed inline:

.. code-block:: das

  struct Foo {
    x : int = 1
    y : int = 2
  }

  var a <- array struct<Foo>((x=11,y=22),(x=33),(y=44))    // dynamic array of Foo with 'construct' syntax (creates 3 different copies of Foo)

Arrays of variants can be constructed inline:

.. code-block:: das

  variant Bar {
    i : int
    f : float
    s : string
  }

  var a <- [Bar(i=1), Bar(f=2.), Bar(s="3")]    // dynamic array of Bar (creates 3 different copies of Bar)

Arrays of tuples can be constructed inline:

.. code-block:: das

  var a <- array tuple<i:int,s:string>((i=1,s="one"),(i=2,s="two"),(i=3,s="three"))    // dynamic array of tuples (creates 3 different copies of tuple)

When array elements can't be copied, use ``push_clone`` to insert a clone of a value, or ``emplace`` to move it in.

``resize`` can potentially create new array elements. Those elements are initialized with
``default<T>`` — zeros for plain types, and the declared field initializers for structures
that have them.

``reserve`` is there for performance reasons. Generally, array capacity doubles, if exceeded.
``reserve`` allows you to specify the exact known capacity and significantly reduce the overhead of multiple ``push`` operations.
``reserve`` is exact — the capacity you ask for is the capacity you get — which makes it the
right tool for large one-shot allocations: a ``resize`` that has to grow the array past
``max_unreserved_size`` bytes (64 MB by default) without a prior ``reserve`` panics, so huge
arrays are always sized deliberately instead of inheriting the doubling slack. For a buffer
that grows without a known final size, ``ensure_capacity`` grows the capacity geometrically
and keeps a following ``resize`` from ever tripping the limit.

``empty`` tells you if the dynamic array is empty.

``clear`` clears the array, but does not free the memory. It is equivalent to ``resize(0)``.

``length`` returns the number of elements in the array.

``capacity`` returns the number of elements that can be stored in the array without reallocating.

It's possible to iterate over an array via a regular ``for`` loop.

.. code-block:: das

  for ( x in [1,2,3,4] ) {
    print("x = {x}\n")
  }

An array literal written as the loop source is not allocated: when its elements own no heap
(numbers, strings, pointers) and it takes at most 1024 bytes, the loop iterates a fixed array
on the stack, as ``for ( x in fixed_array(1,2,3,4) )`` does.

Additionally, a collection of unsafe iterators is provided:

.. das-doc: signatures
.. code-block:: das

  [unsafe_outside_of_for] def each ( a : auto(TT)[] ) : iterator<TT&>
  [unsafe_outside_of_for] def each ( a : array<auto(TT)> ) : iterator<TT&>

The reason both are unsafe operations is that they do not capture the array.

Search functions are available for both static and dynamic arrays:

.. das-doc: signatures
.. code-block:: das

  def find_index ( arr : array<auto(TT)> | #; key : TT )
  def find_index ( arr : auto(TT)[] | #; key : TT )
  def find_index_if ( arr : array<auto(TT)> | #; blk : block<(key:TT):bool> )
  def find_index_if ( arr : auto(TT)[] | #; blk : block<(key:TT):bool> )

.. seealso::

    :ref:`Comprehensions <comprehensions>` for array and iterator comprehension syntax,
    :ref:`Iterators <iterators>` for iteration patterns over arrays,
    :ref:`Move, copy, and clone <clone_to_move>` for array copy, move, and clone rules,
    :ref:`Locks <locks>` for array locking during iteration,
    :ref:`Datatypes <datatypes_and_values>` for a list of element types.


