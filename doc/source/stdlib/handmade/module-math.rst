The MATH module contains floating point math functions and constants
(trigonometry, exponentials, clamping, interpolation, noise, and vector/matrix operations).
Floating point results are rounded, and how depends on the build and the box. A build for
aarch64 has a fused multiply-add. So has a build for x86-64, unless the CMake option
``DAS_AVX2_FMA`` (on by default) is off. Such a build rounds ``mad`` and the multiply-adds inside
``sin``, ``cos``, ``tan``, ``sincos``, ``atan_est`` and ``atan2_est``, inside ``tanh``, ``asin``,
``acos``, ``safe_asin``, ``safe_acos``, ``atan`` and ``atan2`` of a vector, inside the matrix
products, ``rotate``, ``inverse``, ``orthonormal_inverse`` and ``determinant`` of ``float4x4``,
and inside the quaternion functions, ``compose`` and ``decompose`` once. Any other build
rounds them twice. In a module with ``options strict_math`` the interpreter and the JITs round
them twice on every box. There they also add the lanes of a vector in one order on
every box in ``dot``,
``normalize``, ``fast_normalize``, ``reflect``, ``refract`` and the ``length`` and ``distance``
functions of ``float3``, in ``normalize`` of ``float4``, in ``hadd`` of ``float4`` and of
a wide vector, in ``determinant`` of ``float3x3`` and ``float3x4``, ``inverse`` of
``float3x4`` and ``look_at``, and in ``quat_from_unit_arc``, ``quat`` of a matrix,
``quat_slerp`` and ``decompose``. ``rcp_est`` and ``rsqrt_est`` start from the CPU's own
table. ``exp`` and ``pow`` of a ``float`` or a ``double``, among others, come from the C
library of the platform. In the interpreter and the JITs, under ``options strict_math``,
``exp``, ``exp2``, ``log2``, ``pow``, ``tanh``, the inverse trigonometric functions and
``hypot`` of a ``float``, and ``hypot`` of a float vector, do not: they have one body on
every box, which for ``exp``, ``exp2``, ``log2`` and ``pow`` is the estimate the vectors
have, without the C library's answers at 0: ``log2(0.0)`` is -127 and ``pow(0.0, 0.5)`` is 7.7e-20. On
one box the interpreter, the LLVM JIT and the x86-64 JIT give
the same bits, the sign and payload of a NaN aside, unless the program sets
``options fast_math`` or is compiled for a CPU class other than the box's. ``log`` of a
``float`` and the vector ``exp``, ``exp2``, ``log``, ``log2`` and ``pow`` are estimates; for
the last bits of precision use ``double``.

Common scalar and vectorized families include:

- Trigonometric and inverse trigonometric: ``sin``, ``cos``, ``tan``, ``asin``, ``acos``, ``atan``, ``atan2``
- Hyperbolic and inverse hyperbolic: ``sinh``, ``cosh``, ``tanh``, ``asinh``, ``acosh``, ``atanh``
- Exponential and logarithmic: ``exp``, ``exp2``, ``expm1``, ``log``, ``log2``, ``log10``, ``log1p``, ``pow``
- Core numeric helpers: ``sqrt``, ``cbrt``, ``hypot``, ``trunc``, ``floor``, ``ceil``, ``round``, ``fract``

Remainder note for floating point values:

- ``a % b`` and ``fmod(a, b)`` follow truncation-style remainder (sign follows dividend ``a``).
- ``remainder(a, b)`` follows IEEE remainder rules and can differ from ``%``/``fmod`` for the same inputs.

All functions and symbols are in "math" module, use require to get access to it.

.. code-block:: das

    require math

Example:

.. code-block:: das

    require math

    [export]
    def main() {
        print("sin(PI/2) = {sin(PI / 2.0)}\n")
        print("cos(0)    = {cos(0.0)}\n")
        print("sqrt(16)  = {sqrt(16.0)}\n")
        print("abs(-5)   = {abs(-5)}\n")
        print("clamp(15, 0, 10) = {clamp(15, 0, 10)}\n")
        print("min(3, 7) = {min(3, 7)}\n")
        print("max(3, 7) = {max(3, 7)}\n")
        print("tanh(1) = {tanh(1.0)}\n")
        print("log10(1000) = {log10(1000.0)}\n")
        let v = float3(1, 0, 0)
        print("length = {length(v)}\n")
    }
    // output:
    // sin(PI/2) = 1
    // cos(0)    = 1
    // sqrt(16)  = 4
    // abs(-5)   = 5
    // clamp(15, 0, 10) = 10
    // min(3, 7) = 3
    // max(3, 7) = 7
    // tanh(1) = 0.7615942
    // log10(1000) = 3
    // length = 1
