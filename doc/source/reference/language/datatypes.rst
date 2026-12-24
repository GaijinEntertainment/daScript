.. _datatypes_and_values:

=====================
Values and Data Types
=====================

Daslang is a strong, statically typed language.  All variables have a type.
Daslang's basic POD (plain old data) data types are:

.. das-doc: skip
.. code-block:: das

    int, uint, float, bool, double, int64, uint64
    int2, int3, int4, uint2, uint3, uint4, float2, float3, float4,
    range, urange, range64, urange64

All PODs are represented with machine register/word. All PODs are passed to functions by value.

Daslang's storage types are:

.. das-doc: skip
.. code-block:: das

    int8, uint8, int16, uint16 - 8/16-bits signed and unsigned integers

They have no arithmetic of their own, but can be used as a storage type within structs, classes, etc.

Daslang's 16/8-bit vector lattice extends the storage tier with packed small-element vectors:

.. das-doc: skip
.. code-block:: das

    float16                                       - IEEE-754 binary16 scalar (`half` is an alias)
    half2, half3, half4, half8                    - packed float16 vectors
    short2, short3, short4, short8                - packed int16 vectors
    ushort2, ushort3, ushort4, ushort8            - packed uint16 vectors
    byte2, byte3, byte4, byte8, byte16            - packed int8 vectors (byte is SIGNED)
    ubyte2, ubyte3, ubyte4, ubyte8, ubyte16       - packed uint8 vectors

Lattice values are tightly packed (``half3`` is 6 bytes, ``byte3`` is 3 bytes; alignment equals
the element size) and pass by value like other PODs. A constructor takes one scalar per lane or
one scalar for every lane: a ``float``, ``double``, ``int``, ``uint`` or a value of the lane's
own type (``short2(int16(1), int16(-1))``, ``half4(1.5h)``). The fp16 family has closed arithmetic:
``a * b + c`` on ``half4`` yields ``half4``, computed by promoting each lane to ``float``,
computing, and rounding back — correctly rounded per operation, bit-identical to native fp16
hardware. Division follows IEEE (``1h / 0h`` is ``inf``; ``NaN != NaN``). ``float16`` literals
use the ``h`` suffix: ``1.5h``. The fp16 family converts to and from float per arity
(``half4(f4)`` rounds each lane, ``float4(h4)`` is exact) plus ``half8_lo`` / ``half8_hi``,
which unpack a ``half8`` into ``float4`` halves, and the two-argument compose
``half8(f4lo, f4hi)``, whose operands are both ``float4`` — there is no
``half8(half4, half4)`` form.

The integer families (``shortN``, ``ushortN``, ``byteN``, ``ubyteN``) add, subtract and
multiply lane by lane: ``+``, ``-``, ``*``, unary ``-`` and the compound ``+=``, ``-=``,
``*=``. Each lane wraps to its width: ``100 + 100`` in a ``byte`` lane is ``-56``.
Division is a compile error. Widen with the wider ctor of matching signedness (``int4(b4)``
sign-extends, ``short8(b8)``; unsigned lanes widen unsigned, ``uint4(us4)`` — the narrow
vectors have no cross-signed form such as ``int4(us4)``, while a wide ``vintN`` also takes
unsigned lanes, zero-extended), narrow with the ctor (C truncation, ``short4(i4)``) or
the saturating ``_sat`` forms (``short4_sat(i4)``, ``byte8_sat(s8)``), which clamp each lane to
the target range. The ctor of the other signedness at the same width keeps every lane's bits:
``ubyte8(b8)``, ``byte16(ub16)``, ``ushort4(s4)``, ``short8(us8)``. The bit surface matches the
32-bit vector families: ``<< >> & | ^`` and their compound assigns. Shifts take a scalar
``int`` count masked to the lane width (``b16 >> 9`` equals ``b16 >> 1``); signed lanes shift
right arithmetically, unsigned logically; ``<<`` wraps each lane — ``shuffle(lut, nib >> 4)``
is the nibble-unpack shape. ``abs`` (``require math``) works on ``byteN`` and ``shortN``; it
wraps like negation, so ``abs`` of ``-128`` in a byte lane is ``-128``. Unsigned lanes have
two more operations, both lane by lane: ``avg(a, b)`` is ``(a + b + 1) >> 1`` computed without
overflow, so it rounds up, and ``sub_sat(a, b)`` is ``a - b`` clamped at zero.

The 16-lane 8-bit forms carry exact integer dot products — the hardware dot4 class (NEON
``sdot``/``usdot``, AVX-VNNI ``vpdpbusd``): ``idot4(a, b)`` dots ``byte16`` operands in groups
of four lanes into ``int4``, ``idot4(acc, a, b)`` accumulates, and ``idot(a, b)`` reduces all
16 lanes to one ``int``. The first operand may instead be ``ubyte16`` (lanes zero-extended, the
quantized-kernel shape); the result is always signed. ``idot2(a, b)`` dots ``short8`` operands
in pairs of lanes into ``int4`` (lane ``i`` is ``a[2i] * b[2i] + a[2i+1] * b[2i+1]``), and
``idot2(acc, a, b)`` adds that to ``acc``; a pair sum that leaves the ``int`` range wraps.
``shuffle(lut, idx)`` selects bytes from a 16-entry table (``lut[idx & 15]`` per lane, the
``tbl``/``pshufb`` semantic); ``lut`` is a ``byte16`` and the index operand must be a
``ubyte16`` (a ``byte16`` index does not match). Four built-in verbs interleave the bytes of
two ``byte16``, or of two ``ubyte16``, into one of the same type: ``zip_low(a, b)`` is
``a[0], b[0], a[1], b[1]`` up to ``a[7], b[7]``, ``zip_high(a, b)`` the same over lanes 8 to 15,
``unzip_even(a, b)`` is the even lanes of ``a`` then the even lanes of ``b``, and
``unzip_odd(a, b)`` the odd lanes (the NEON ``zip1``/``zip2``/``uzp1``/``uzp2`` semantic).
``prefetch(p)`` hints that the memory at the pointer ``p`` is about to be read; it reads nothing,
so a null or dangling ``p`` is harmless. For shader code, the packed single-group forms
``sdot4``/``usdot4`` (two ``uint`` words as 4+4 8-bit lanes) live in
``daslib/shader_lingua_franca`` and lower to native GPU ops.

A vector of the float, int, uint, half, short, ushort, byte or ubyte family, of any lane count,
compares lane by lane into a mask: ``cmp_eq``, ``cmp_ne``, ``cmp_lt``,
``cmp_le``, ``cmp_gt`` and ``cmp_ge`` take two vectors of one type and return the mask vector,
whose lane is all ones where the comparison holds and zero where it does not. The mask has the
operands' lane count and lane width: an integer vector's mask is its own type (``cmp_lt`` of two
``ubyte16`` is a ``ubyte16``), a ``floatN`` or ``vfloatN`` mask is ``intN`` or ``vintN``, and a
``halfN`` mask is ``shortN``. ``select(mask, a, b)`` takes each bit from ``a`` where the mask bit
is set and from ``b`` where it is clear, so with a compare's mask it picks whole lanes:
``select(cmp_gt(a, b), a, b)`` is the lane-wise maximum.

Daslang's wide vectors hold more lanes than a 16-byte register:

.. das-doc: skip
.. code-block:: das

    vfloat8, vfloat16                             - 8 and 16 float lanes
    vint8, vint16                                 - 8 and 16 int lanes
    vuint8, vuint16                               - 8 and 16 uint lanes
    byte32, byte64                                - 32 and 64 int8 lanes
    ubyte32, ubyte64                              - 32 and 64 uint8 lanes
    short16, short32                              - 16 and 32 int16 lanes
    ushort16, ushort32                            - 16 and 32 uint16 lanes
    half16, half32                                - 16 and 32 float16 lanes

A wide vector is 32 or 64 bytes, aligned to 16, and passes by value: it is a local, a field, an
array element, an argument and a result of a function or a block like any other value.
``v[i]`` reads and writes one lane. A wide vector of 32-bit lanes is also a table key; one of
8- or 16-bit lanes is not.

The 32-bit lane types are built from scalars and halves: ``vfloat8(x)`` copies one scalar to
every lane and ``vfloat8(x0, x1, x2, x3, x4, x5, x6, x7)`` takes one scalar per lane; a scalar
of another numeric type is cast to the lane type. ``vfloat8()`` is zeros. ``vfloat8(lo, hi)``
joins two ``float4``, and ``vfloat16`` joins two ``vfloat8`` or four ``float4``. The 8- and
16-bit lane types copy one scalar to every lane: ``byte32`` .. ``ushort32`` take an
``int``, ``uint`` or the lane's own type (``byte32(int8(5))``), ``half16`` and ``half32`` a
``float``, ``double`` or ``float16``. A wide vector
of another lane type converts lane by lane (``vint8(f8)``, ``vfloat16(u16)``), and so does a
small-lane vector of the same lane count (``vint8(s8)``, ``vint8(us8)``, ``byte16(i16)``,
``byte16_sat(i16)``, ``half8(f8)``). Two of them of one type support ``+ - * /``, unary
minus and plus, ``==`` and ``!=``, and integer lanes also ``& | ^``, and ``<< >>`` by a scalar
count. A wide vector multiplies and divides with a scalar of its lane type in either order
(``v * 2.0``, ``1.0 / v``), and every operator has its compound form (``+=``, ``*= 2.0``,
``&=``, ``<<=``). Integer lanes wrap, and an integer division by zero panics. The ``math``
functions of ``float4``, ``int4`` and ``uint4`` work on the wide types lane by lane (``sin``,
``sqrt``, ``min``, ``clamp``, ``mad``, ``floori``, ...), and ``dot``, ``hadd``, ``hmin``,
``hmax``, ``length``, ``distance`` and ``normalize`` take all 8 or 16 lanes.

The ``intN``, ``uintN``, ``vintN`` and ``vuintN`` types also shift by a vector of counts:
``v << counts`` and ``v >> counts`` shift each lane by the matching lane of ``counts``, a value
of the same type, masked to 31.

The 8- and 16-bit lane types are built as ``byte32()`` (zeros), ``byte32(x)`` (one ``int`` or
``uint`` truncated into every lane; ``half16(x)`` takes a ``float`` or a ``double``) and
``byte32(lo, hi)``, which joins two halves (two ``byte16``, two ``short8``, two ``half8``, and
so on). The integer ones add, subtract, multiply and negate with wrapping lanes, and carry
``& | ^`` and ``<< >>`` by a scalar count, each with its compound form; ``avg``, ``sub_sat``,
``abs`` and the compares work on them as on the narrow forms. These types have no ``==``
operator; ``cmp_eq`` compares them lane by lane. The other signedness at the same
width keeps the bits (``ubyte32(b32)``, ``short16(us16)``). They convert lane by lane at the
same lane count: ``short16(b16)``, ``short32(b32)``, ``ushort16(ub16)``, ``ushort32(ub32)`` and
``vint16(s16)``, ``vint16(us16)``, ``vint16(ub16)``, ``vuint16(us16)`` widen; ``byte16(s16)``,
``byte32(s32)``, ``ubyte16(us16)``, ``ubyte32(us32)``, ``short16(i16)`` and ``ushort16(u16)``
narrow by truncation, and the same names with ``_sat`` narrow by clamping. ``half16(f16)``
rounds 16 floats to fp16 and ``vfloat16(h16)`` widens them back exactly; ``half16`` and
``half32`` have no arithmetic. ``idot4(acc, a, b)`` on ``byte32`` (or ``ubyte32`` for ``a``)
gives a ``vint8``, and on ``byte64`` / ``ubyte64`` a ``vint16``; ``idot2`` on ``short16`` gives
a ``vint8`` and on ``short32`` a ``vint16``; the forms without ``acc`` start from zero.
``shuffle(lut, idx)`` on ``byte32`` / ``byte64`` with a ``ubyte32`` / ``ubyte64`` index looks
up within each 16-byte block: lane ``i`` reads ``lut`` at the start of its block plus
``idx[i] & 15``.

Swizzles work on the 32-bit lane types as on other vectors (``v.s7``, ``v.s7531``, ``v.lo`` of
an 8-lane vector), and a swizzle that yields 8 or 16 lanes of ``float``, ``int`` or ``uint`` is
the wide vector of that lane type, whatever its source: ``v8.s76543210``, ``f4.s01230123``,
``v16.hi``. A swizzle that yields 16 lanes of 16 bits is a ``short16``, a ``ushort16`` or a
``half16`` in the same way: ``s8.s0123456701234567``, ``s16.s0000000011111111``. The low or the high half of a 16-lane variable (``.lo``, ``.hi``, or the same eight
lanes as digits) can be stored into. ``vfloat4``, ``vint4`` and ``vuint4`` are aliases of
``float4``, ``int4`` and ``uint4``, so code written over a lane count names all three widths
alike.

``vload(p, type<VT>)`` reads a value of type ``VT`` — any raw value: a vector of any lane type
and count, a scalar, or a plain-data struct, tuple or fixed array — from the bytes at the pointer ``p``, and ``vstore(p, v)`` writes ``v`` there. Neither
needs ``p`` to be aligned. Both are unsafe operations, so a call sits in ``unsafe``:
``let v = unsafe(vload(p, type<vfloat16>))`` reads sixteen floats.

The LLVM JIT and AOT compile a function that uses wide vectors as they compile any other function.
The dasAsm JIT does not compile a function that touches a wide vector of 8-bit or 16-bit lanes; the
interpreter runs it.

Beyond ``xyzw`` (which stays capped at 4 lanes), all vectors support OpenCL-style ``.s``
swizzles — ``s`` followed by one hex lane digit per output lane, repeats allowed: ``v.s0``,
``v.s3210``, ``b16.sf``, ``h8.s0246``. The 8/16-lane forms add ``.lo`` / ``.hi`` for their
half-vectors. Sequential swizzles are writable (``v.xy = half2(1h, 2h)``; ``v.s0 = 9h``); the
two namespaces never mix in one mask.

Daslang's other types are:

.. das-doc: skip
.. code-block:: das

    string, das_string, struct, pointers, references, block, lambda, function pointer,
    array, table, tuple, variant, iterator, bitfield


All Daslang's types are initialized with zeroed memory by default.

.. _userdata-index:

--------
Integer
--------

An integer represents a 32-bit (un)signed number:

.. code-block:: das

    let a = 123    // decimal, integer
    let u = 123u   // decimal, unsigned integer
    let h = 0x0012 // hexadecimal, unsigned integer

    let a = int2(123, 124)    // two integers type
    let u = uint2(123u, 124u) // two unsigned integer type

--------
Float
--------

A float represents a 32-bit floating point number:

.. code-block:: das

    let a = 1.0
    let b = 0.234
    let a = float2(1.0, 2.0)

--------
Bool
--------

A bool is a two-valued (Boolean) data type. Its literals are ``true``
and ``false``. A bool value expresses the validity of a condition
(tells whether the condition is true or false):

.. code-block:: das

    let a = true
    let b = false

All conditionals (if, elif, while) work only with the bool type.

--------
String
--------

Strings are an immutable sequence of characters. In order to modify a
string, it is necessary to create a new one.

Daslang's strings are similar to strings in C or C++.  They are
delimited by quotation marks(``"``) and can contain escape
sequences (``\t``, ``\a``, ``\b``, ``\n``, ``\r``, ``\v``, ``\f``,
``\\``, ``\"``, ``\'``, ``\0``, ``\x<hh>``, ``\u<hhhh>`` and
``\U<hhhhhhhh>``):

.. code-block:: das

    let a = "I'm a string\n"
    let a = "I'm also
        a multi-line
             string\n"

Strings type can be thought of as a 'pointer to the actual string', like a 'const char \*' in C.
As such, they will be passed to functions by value (but this value is just a reference to the immutable string in memory).

``das_string`` is a mutable string, whose content can be changed. It is simply a builtin handled type, i.e., a std::string bound to Daslang.
As such, it passed as reference.

.. _type_conversions:

------------------------------
Type Conversion and Casting
------------------------------

.. index::
    single: Type Conversion
    single: Casting

Daslang has **no implicit type conversions between values** — non-literal int and
float operands always need explicit casts. For example, with two named variables,
``int + float`` is a compilation error and you must convert explicitly:

.. code-block:: das

    let i = 42
    let f = float(i) + 1.0     // explicit int -> float
    let i2 = i + int(1.0)      // explicit float -> int

Bare integer literals are a narrow exception to this rule — see
*Integer literal promotion* below.

Explicit numeric casts
^^^^^^^^^^^^^^^^^^^^^^

Any numeric type can be explicitly converted to any other numeric type using
the target type name as a function:

.. code-block:: das

    float(42)           // int -> float              (42.0)
    int(3.7)            // float -> int, truncates   (3)
    double(3.14)        // float -> double
    float(3.14lf)       // double -> float
    uint(42)            // int -> uint
    int64(42)           // int -> int64
    uint64(42)          // int -> uint64
    int8(42)            // int -> int8 (storage type)
    uint8(42)           // int -> uint8 (storage type)
    int16(42)           // int -> int16 (storage type)
    uint16(42)          // int -> uint16 (storage type)

Float-to-integer conversion truncates toward zero (like C).

.. _integer_literal_promotion:

Integer literal promotion
^^^^^^^^^^^^^^^^^^^^^^^^^

A bare integer literal (``1``, ``-13``, ``0xFF``) is implicitly promoted to a
matching numeric target type when the literal's value fits. This eliminates
boilerplate ``float(...)`` / ``uint8(...)`` casts on small constants without
opening the door to general implicit conversions.

Where promotion applies
~~~~~~~~~~~~~~~~~~~~~~~

Promotion is **not** a general "the compiler already knows the target type" rule.
It fires in a fixed set of contexts, and nowhere else:

.. das-doc: given variant V { arm : float; other : int }
.. code-block:: das

    var a : float = 1                 // local var init
    var g : uint8 = 250               // global var init   (module scope)
    struct Foo { x : float = 7 }      // struct field decl init
    var f = Foo(x = 3)                // struct ctor field init
    var v = V(arm = 42)               // variant arm init
    var b : float ; b = 1             // copy
    var c : float ; c := 1            // clone
    var d : float ; d += 1            // compound assignment
    var e : float = a + 1             // binary operator (either side)
    def fn() : uint8 { return 200 }   // return statement

Folded integer constants
~~~~~~~~~~~~~~~~~~~~~~~~

In a binary operator and a compound assignment, a literal adapts first. In
``31 - clz(0xFF)`` the literal ``31`` becomes ``uint``, and the result is ``uint``, the same
as ``31 - clz(bits)``.

A shift or a rotate (``<<``, ``>>``, ``<<<``, ``>>>``) adapts only its right side, the count. The
result has the type of the value on the left:

.. code-block:: das

    let LAYER = 5
    let mask = 1u << LAYER                   // uint << uint

When the value is a scalar, a runtime count of another type is an error, whether the value is a
literal, a named constant or a variable: with ``var n = 5``, write ``1u << uint(n)``.

When neither operand is a literal, an ``int`` or ``uint`` constant the compiler can evaluate
takes the type of the other operand. Such a constant is a cast of a literal, a ``typeinfo``
result, a builtin called on constants, or a named constant - a ``let`` whose initializer is
one of these or a literal:

.. code-block:: das

    var f = 1.5
    f *= int(2)                              // float *= float
    let bytes = 4l * typeinfo sizeof(f)      // int64 * int64

This applies only where no operator accepts the two types as written. An operator a program
declares for the mixed pair, such as ``operator +(a : float; b : int)``, is still the one
called.

With ``let N = 3``, ``f * N`` is ``float * float`` and ``uint8(3) == N`` compares two
``uint8`` values. A constant that does not fit the other operand is an error. A runtime ``int``
does not promote. ``options promote_folded_int_constants = false`` turns this rule off, and
then only a literal adapts: ``f * N`` and ``f * (N + 0)`` are both errors.

Where promotion does not apply
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

Function-call arguments, function-parameter default values, and ``ExprMove``
(``<-``) are intentionally **not** promoted, even though the target type is
plainly visible in each case:

.. das-doc: expect error[30341]
.. code-block:: das

    def take_f(a : float) {}
    def f(a : float = 1) {}    // error[30161]: function argument default value
                               //     type mismatch; 'float const' vs 'int const'

    take_f(1)                  // error[30341]: no matching functions or generics:
                               //     take_f(int const)
    var m : float ; m <- 1     // error[30941]: can only move compatible type;
                               //     float& -const = int const

Spell the literal in the target type instead: ``take_f(1.0f)`` (or
``take_f(float(1))``), and ``def f(a : float = 1.0f)``.

Only *integer* literals promote. A float literal never promotes to ``double``:

.. das-doc: expect error[30344]
.. code-block:: das

    var d : double = 1.0   // error[30344]: local variable d initialization
                           //     type mismatch; double -const = float const

Spell the double literal instead:

.. code-block:: das

    var d : double = 1.0lf // ok — double literal

Accepted target types: ``int8`` / ``int16`` / ``int`` / ``int64``,
``uint8`` / ``uint16`` / ``uint`` / ``uint64``,
``bitfield8`` / ``bitfield16`` / ``bitfield`` / ``bitfield64``,
``float``, ``double``. Out of scope: enum, pointer, string, struct.

Range checks for integer/bitfield targets
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

For integer and bitfield targets, the literal is range-checked against the
target's exact range. A value that doesn't fit raises a single
``error[30515] exceeds_constant_range`` and **no** downstream type-mismatch
error:

.. das-doc: expect error[30515]
.. code-block:: das

    var too_big : uint8 = 256
    // error[30515]: constant value 256 does not fit in uint8
    //     expected range [0..255]

    var too_small : int8 = -129       // out of range
    var negative : uint8 = -1         // negative literal, unsigned target

Float and double — precision is a lint warning
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

Promotion to ``float`` or ``double`` always succeeds at infer time, regardless
of value. ``float`` can exactly represent every int in ``[-2^24, 2^24]``;
above that range some ints round during the cast. The precision check is
deferred to ``daslib/lint`` as **LINT011** so general code keeps compiling:

.. code-block:: das

    let exact   : float = 16777216    // 2^24      — exact, no warning
    let inexact : float = 16777217    // 2^24 + 1  — LINT011 fires
    let suppr   : float = 16777219    // nolint:LINT011

``double`` can represent every int up to ``2^53``; since promotion sources
top out at ``uint32`` (``2^32 - 1``), LINT011 never fires on ``double``
targets — the check is wired symmetrically so future broader sources stay
covered.

Enumeration casts
^^^^^^^^^^^^^^^^^

Enumerations can be converted to their underlying integer type:

.. code-block:: das

    enum Color {
        red
        green
        blue
    }

    let c = Color.green
    let i = int(c)              // 1

Converting an integer back to an enumeration requires ``unsafe`` and ``reinterpret``:

.. code-block:: das

    unsafe {
        let c2 = reinterpret<Color>(1)  // Color.green
    }

String conversion
^^^^^^^^^^^^^^^^^

Any type can be converted to a string via the ``string`` function:

.. code-block:: das

    let s = string(42)          // "42"
    let s2 = string(3.14)      // "3.14"

String interpolation (``{expr}`` inside string literals) also converts expressions to text automatically.

To parse strings into numbers, use the functions from ``require strings``:

.. code-block:: das

    require strings
    let i = to_int("123")       // 123
    let f = to_float("3.14")   // 3.14

There is no ``int(string)`` — use ``to_int`` instead.

What is NOT allowed
^^^^^^^^^^^^^^^^^^^

* **No implicit value-to-value numeric conversion:** with two named variables
  ``i : int`` and ``f : float``, ``i + f`` is a compile error — wrap one side
  with ``float(i)`` / ``int(f)``. Bare integer literals are the only
  exception (see *Integer literal promotion* above).
* **No bool(int):** use a comparison like ``x != 0`` instead
* **No int(string):** use ``to_int`` from the ``strings`` module

--------
Table
--------

Tables are associative containers implemented as a set of key/value pairs:

.. code-block:: das

    var tab: table<string; int>
    tab["10"] = 10
    tab["20"] = 20
    tab["some"] = 10
    tab["some"] = 20 // replaces the value for 'some' key

(see :ref:`Tables <tables>`).

--------
Array
--------

Arrays are simple sequences of objects. There are static arrays (fixed size) and dynamic arrays (container, size is dynamic).  The index always starts from 0:

.. code-block:: das

    var a = fixed_array(1, 2, 3, 4) // fixed size of array is 4, and content is [1, 2, 3, 4]
    var b: array<string>            // empty dynamic array
    push(b,"some")                  // now it is 1 element of "some"

(see :ref:`Arrays <arrays>`).

--------
Struct
--------

Structs are records of data of other types (including structs), similar to C.
All structs (as well as other non-POD types, except strings) are passed by reference.

(see :ref:`Structs <structs>`).

--------
Classes
--------

Classes are similar to structures, but they additionally allow built-in methods and rtti.

(see :ref:`Classes <classes>`).

--------
Variant
--------

Variant is a special anonymous data type similar to a struct, however only one field exists at a time.
It is possible to query or assign to a variant type, as well as the active field value.

(see :ref:`Variants <variants>`).

--------
Tuple
--------

Tuples are anonymous records of data of other types (including structs), similar to a C++ std::tuple.
All tuples (as well as other non-POD types, except strings) are passed by reference.

(see :ref:`Tuples <tuples>`).

-----------
Enumeration
-----------

An enumeration binds a specific integer value to a name, similar to C++ enum classes.

(see :ref:`Enumerations <enumerations>`).

--------
Bitfield
--------

Bitfields are an anonymous data type, similar to enumerations. Each field explicitly represents one bit,
and the storage type is always a uint. Queries on individual bits are available on bitfields,
as well as binary logical operations.

(see :ref:`Bitfields <bitfields>`).

--------
Function
--------

Functions are similar to those in most other languages:

.. code-block:: das

    def twice(a: int): int {
        return a + a
    }

However, there are generic (templated) functions, which will be 'instantiated' during function calls by type inference:

.. code-block:: das

    def twice(a) {
        return a + a
    }

    let f = twice(1.0) // 2.0 float
    let i = twice(1)   // 2 int

(see :ref:`Functions <functions>`).

--------------
Reference
--------------

References are types that 'reference' (point to) some other data:

.. code-block:: das

    def twice(var a: int&) {
        a = a + a
    }
    var a = 1
    twice(a) // a value is now 2

All structs are always passed to functions arguments as references.


--------------
Pointers
--------------

Pointers are types that 'reference' (point to) some other data, but can be null (point to nothing)
(see :ref:`Pointers <pointers>`).
In order to work with actual value, one need to dereference it using the dereference or safe navigation operators.
Dereferencing will panic if a null pointer is passed to it.
Pointers can be created using the new operator, or with the C++ environment.

.. code-block:: das

    def twice(var a: int&) {
        a = a + a
    }
    def twicePointer(var a: int?) {
        twice(*a)
    }

    struct Foo {
        x: int
    }

    def getX(foo: Foo?) { // it returns either foo.x or -1, if foo is null
       return foo?.x ?? -1
    }

--------------
Smart Pointers
--------------

Smart pointers (``smart_ptr<T>``) are reference-counted pointers to C++-managed (handled) types.
They are **not** available for regular Daslang structs or classes — only for types registered
as handled types from the C++ side.

.. note::

    Most AST node types (``Expression``, ``Function``, ``Structure``, ``Enumeration``,
    ``Variable``, ``MakeFieldDecl``, ``MakeStruct``) are **not** smart pointers.
    They are garbage-collected (``gc_node``) types — ``new`` returns a raw pointer (``T?``)
    and the GC manages their lifetime.  Use plain assignment (``=``) and plain ``return``,
    not ``var inscope``, ``<-``, or ``return <-``.

    Smart pointers are still used for a few non-GC types such as ``Context``.

Smart pointers in AST code:

.. das-doc: given class DocVisitor : AstVisitor {}
.. das-doc: given var visitor : DocVisitor?
.. das-doc: given var program : ProgramPtr
.. code-block:: das

    require daslib/ast

    // GC types — plain assignment, no inscope, no <-
    var expr = new ExprConstInt(value=42)       // Expression is gc_node
    var fn = new ExprCall(at=expr.at, name:="foo")

    // Visitor adapter — use block-based make_visitor
    make_visitor(*visitor) $ (adapter) {     // adapter alive inside the block
        visit(program, adapter)
    }

The key properties of smart pointers:

* They maintain a reference count and automatically release the object when the count reaches zero
* They can be moved with ``<-``, but never copied with ``=``
* Dereferencing works the same as regular pointers (``*ptr`` and ``ptr.field``)
* Move-**assignment** into a variable that is already live requires ``unsafe``
  (``error[31029]``); move-**initialization** of a fresh ``var inscope`` does not

Because ``strict_smart_pointers`` is enabled by default, smart pointer variables must be
declared with ``inscope`` to ensure automatic cleanup — a plain ``var`` raises
``error[31018] requires var inscope to be safe``:

.. code-block:: das

    require daslib/ast

    var inscope a <- make_file_access("")     // create — safe, no unsafe needed
    var inscope b <- a                        // move-initialize — safe, a becomes null
    unsafe {
        b <- a                                // move-assign into a live variable — unsafe
    }

Ownership transfer functions
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

Daslang provides built-in functions for safe smart pointer ownership transfer.
These avoid the need for ``unsafe`` blocks when reassigning smart pointers that
already hold a value:

``move(dest, src)``
    Transfers ownership from ``src`` into ``dest``. If ``dest`` already holds a value,
    its reference count is decremented. After the call, ``src`` becomes null.

``smart_ptr_clone(dest, src)``
    Clones (increments the reference count of) ``src`` into ``dest``. Both ``dest`` and
    ``src`` remain valid after the call. If ``dest`` already held a value, it is released.

``smart_ptr_use_count(ptr)``
    Returns the current reference count of the smart pointer as a ``uint``.

-----------
Iterators
-----------

Iterators are a sequence which can be traversed, and associated data retrieved.
They share some similarities with C++ iterators.

(see :ref:`Iterators <iterators>`).

.. seealso::

    :ref:`Structs <structs>`, :ref:`Tuples <tuples>`, and :ref:`Variants <variants>` for composite types,
    :ref:`Arrays <arrays>` and :ref:`Tables <tables>` for container types,
    :ref:`Aliases <aliases>` for type alias declarations,
    :ref:`Bitfields <bitfields>` for the bitfield type.

