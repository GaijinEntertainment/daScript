.. _options:

=======
Options
=======

.. index::
    single: Options

The ``options`` statement sets compilation options for the current file. Options control
compiler behavior — linting, optimization, logging, memory limits, and language features.

Syntax:

.. code-block:: das

    options name = value
    options name                    // shorthand for name = true
    options a = true, b = false     // multiple options, comma-separated

Option values can be ``bool``, ``int``, or ``string``, depending on the option.

Multiple ``options`` statements are allowed per file. They can appear before or after
``module`` and ``require`` declarations. By convention they are placed at the top of the file:

.. code-block:: das

    options gen2
    options no_unused_block_arguments = false

    module my_module shared public

    require daslib/strings_boost

.. note::
    The host application can restrict which options are allowed in which files via the
    ``isOptionAllowed`` method on the project's file access object.

An option is one file's override of a compile policy. The policy itself is the default
for every module of the compile, and it is set outside the sources: ``daslang -policy
name=value`` on the command line (repeatable; a bare ``name`` sets a bool to ``true``),
or ``project_policies`` in a :ref:`project file <embedding_project_files>`.

.. code-block:: text

    daslang -policy force_inscope_pod -policy stack=1048576 main.das

--------------------
Language and Syntax
--------------------

.. list-table::
   :header-rows: 1
   :widths: 30 10 10 50

   * - Option
     - Type
     - Default
     - Description
   * - ``gen2``
     - bool
     - true
     - Selects generation-2 syntax. Gen2 is the **default** parser: every file parses as
       gen2 unless it explicitly opts out with ``options gen2 = false``. Gen2 requires
       ``{ }`` braces for all blocks and disables legacy make syntax (``[[...]]`` for
       structs, ``[{...}]`` for arrays). Applied immediately during parsing — the parser
       scans the source text for this option before lexing, so it takes effect for the
       whole file regardless of where the ``options`` statement appears.
   * - ``indenting``
     - int
     - 0
     - Tab size for indentation-sensitive parsing. Valid values are ``0`` (use the default
       tab size, which is 4), ``2``, ``4``, ``8``. Applied immediately during parsing.
   * - ``always_export_initializer``
     - bool
     - false
     - Always exports initializer functions.
   * - ``infer_time_folding``
     - bool
     - true
     - Enables constant folding during type inference.
   * - ``disable_run``
     - bool
     - false
     - Disables compile-time execution (the ``[run]`` annotation has no effect).

--------------------
Lint Control
--------------------

.. list-table::
   :header-rows: 1
   :widths: 30 10 10 50

   * - Option
     - Type
     - Default
     - Description
   * - ``lint``
     - bool
     - true
     - When ``false``, turns off the lint macros and the compiler's style rules for this
       module: unused function and block arguments, calls to deprecated functions, writes to
       a nameless temporary. Errors such as a missing ``return``, a duplicate table key or an
       unknown option are reported either way.
   * - ``no_writing_to_nameless``
     - bool
     - true
     - Disallows writing to nameless (intermediate) variables on the stack.
   * - ``no_unused_function_arguments``
     - bool
     - false
     - Reports unused function arguments as errors.
   * - ``no_unused_block_arguments``
     - bool
     - false
     - Reports unused block arguments as errors.
   * - ``no_deprecated``
     - bool
     - false
     - Reports use of deprecated features as errors.
   * - ``no_aliasing``
     - bool
     - false
     - Reports aliasing as errors. When ``false``, aliasing only disables certain optimizations.
   * - ``strict_smart_pointers``
     - bool
     - true
     - Enables stricter safety checks for smart pointers.
   * - ``strict_properties``
     - bool
     - false
     - Enables strict property semantics. When ``true``, ``a.prop = b`` is not promoted to
       ``a.prop := b``.
   * - ``report_invisible_functions``
     - bool
     - true
     - Reports functions that are not visible from the current module.
   * - ``report_private_functions``
     - bool
     - true
     - Reports functions that are inaccessible due to private module visibility.

--------------------
Optimization
--------------------

.. list-table::
   :header-rows: 1
   :widths: 30 10 10 50

   * - Option
     - Type
     - Default
     - Description
   * - ``optimize``
     - bool
     - true
     - Enables compiler optimizations.
   * - ``no_optimization``
     - bool
     - false
     - Disables compiler optimizations (inverse of ``optimize``).
   * - ``no_optimizations``
     - bool
     - false
     - Disables all optimizations unconditionally. Overrides all other optimization settings.
   * - ``strict_aliasing``
     - bool
     - true
     - Under the LLVM tiers a ``float`` or ``double`` access never aliases an integer or pointer
       access, so a loop that reads its bound through an ``int?`` beside ``float`` stores hoists the
       read. A function whose body reinterprets memory under another pointer or reference type is
       left out automatically, and so is every function that view reaches through a call, a return,
       an out argument, a lambda, a callback or a shared global; ``[hint(strict_aliasing)]`` and
       ``[hint(no_strict_aliasing)]`` override per function. The interpreter and C++ AOT ignore it.
   * - ``fast_math``
     - bool
     - false
     - Allows float optimizations that change results in a major way for inf/NaN inputs or rounding
       (``x*0`` and ``x-x`` to ``0``, division by a constant via reciprocal multiply, ``!(a<b)`` to
       ``a>=b``, constant reassociation), and lets the JIT stamp fast-math flags on all FP
       instructions. ``double`` stays bit-exact unless this is on; ``float`` identities with only
       sign-of-zero differences (``x+0.0``) fold regardless. Neither type pins the sign or payload
       of a NaN that an operation produces (``0.0 / 0.0``, ``x * -1.0`` with a NaN ``x``) - IEEE 754
       leaves them unspecified, and the interpreter, the JIT, AOT and the constant folder may differ
       there; a NaN constant keeps its bits in every tier. Also available as
       ``CodeOfPolicies::fast_math``.
   * - ``strict_math``
     - bool
     - false
     - Makes ``mad`` of a float, a double and a float vector of any width, ``sin``, ``cos`` and
       ``tan`` of a float and a float vector of any width, ``sincos`` of a float, ``tanh``,
       ``asin``, ``acos``, ``safe_asin``, ``safe_acos``, ``atan`` and ``atan2`` of a float
       vector of any width, and ``atan_est`` and ``atan2_est`` of a float and a float vector of
       any width give the same bits on every box, in the interpreter and both JITs. They round every product and
       sum apart instead of fusing them where the runtime was built to. So do ``*`` of a
       matrix by a matrix and by a vector, ``rotate``, ``orthonormal_inverse``, ``inverse`` of
       ``float4x4`` and ``float3x4``, ``determinant`` of ``float4x4``, ``quat_mul``,
       ``quat_mul_vec``, ``quat_from_unit_vec_ang``, ``quat_from_euler``, ``euler_from_quat``,
       ``quat_slerp``, ``compose`` and ``decompose``. Without the option the C library
       computes ``exp``, ``exp2``, ``log2``, ``pow``, ``tanh``, ``asin``, ``acos``,
       ``safe_asin``, ``safe_acos``, ``atan``, ``atan2`` and ``hypot`` of a float, and two
       libraries differ in the last bit. With it each has one body and gives the same bits
       on every box: the body of its vector form, and for ``hypot``, of a float vector of any
       width too, the square root of the sum of the squares in double. ``exp``, ``exp2``,
       ``log2`` and ``pow`` of a float are then the estimates the vectors have, with none of
       the special values of the C library: ``log2(0.0)`` is -127, ``pow(0.0, 0.5)`` is
       7.7e-20, and ``pow`` of a negative base and a fractional exponent is a number, not a
       NaN. Such a ``pow`` is off by up to 7e-6 of its value times the exponent: 0.07% at an
       exponent of 100, 40% at 1e5. ``atan2`` of a float is then for normal numbers and
       zeros: of two numbers both below 1.2e-38 in size it is not their angle, and of two
       infinities it is a NaN. A program that needs more takes the function of a ``double``.
       A sum over the lanes of a
       vector adds in one order on every box. It is (x + y) + z in ``dot``, ``length``, ``length_sq``,
       ``inv_length``, ``inv_length_sq``, ``distance``, ``distance_sq``, ``inv_distance``,
       ``inv_distance_sq``, ``normalize``, ``fast_normalize``, ``reflect`` and ``refract`` of
       ``float3``, in ``determinant`` of ``float3x3`` and ``float3x4``, ``inverse`` of
       ``float3x4``, ``look_at``, ``quat_from_unit_arc``, ``quat`` of a matrix and ``decompose``.
       It is (x + y) + (z + w) in ``hadd`` and ``normalize`` of ``float4``, in ``quat_slerp``,
       ``quat_from_unit_arc``, ``quat`` of a matrix and ``decompose``, and in ``hadd`` of a wide
       vector (``vfloat8``, ``vfloat16``). None of the rewrites of ``fast_math`` applies. These
       keep the bits of the box: the functions the C library computes (``sinh``, ``cosh``,
       ``asinh``, ``acosh``, ``atanh``, ``expm1``, ``log10``, ``log1p``, ``cbrt``,
       ``exp_std``, and every elementary function of a double), ``rcp_est`` and
       ``rsqrt_est``. So do ``sin``, ``cos`` and ``sincos`` of an angle of 2^31 and above, and
       ``quat_from_unit_vec_ang``, ``quat_from_euler`` and ``quat_slerp``, which are built on
       them. So does ``cross`` where a zero is multiplied by an infinity, and what is built on
       it: ``determinant`` of ``float3x3`` and ``float3x4``, ``inverse`` of ``float3x4``,
       ``look_at``, ``quat_mul_vec``, ``quat_from_unit_arc``, ``quat`` of a matrix and
       ``decompose``. Cannot
       be combined with ``fast_math``. The inline pass splices a function of a module with this
       option only into a module that has it too; elsewhere its call stays a call. AOT code is
       not covered. Also available as ``CodeOfPolicies::strict_math``, which makes every module
       of the program strict; a module that was compiled without the policy, and that a module
       group or the process still holds, is a compile error in such a program.
   * - ``fusion``
     - bool
     - true
     - Enables simulation node fusion for faster execution.
   * - ``remove_unused_symbols``
     - bool
     - true
     - Removes unused symbols from the compiled program. With ``false``, every non-generic
       function and every global of the program is kept and compiled as if it were used. Must be ``false`` for modules
       compiled for AOT, otherwise the AOT tool will not find all necessary symbols.
   * - ``no_fast_call``
     - bool
     - false
     - Disables the fastcall optimization.
   * - ``disable_sink``
     - bool
     - false
     - Disables the sink pass, which moves a local with a pure initializer into the one ``if`` arm
       that reads it, so an inlined check builds its message only when the check fails.
   * - ``disable_forward``
     - bool
     - false
     - Keeps a local with a pure initializer that is read once, in the statement right after it.
       Otherwise the read takes the initializer and the local goes away.
   * - ``loop_unroll_cost``
     - int
     - 8
     - Budget for unrolling a ``for`` loop whose passes are known at compile time (a constant
       range, an array literal of constants, a fixed array): the loop unrolls when passes times
       body statements fits the budget. A range also counts when it becomes constant only after
       the function is inlined into a caller that passes a constant. 0 turns it off.
       ``for [unroll]`` lifts the limit for one loop and ``for [unroll_disable]`` keeps one
       loop. It runs where automatic inlining runs: an optimized build with no debugger and
       ``disable_auto_inline`` off.
   * - ``loop_unroll_full``
     - bool
     - false
     - ``for [unroll_full]`` lifts the limit of ``loop_unroll_cost`` as ``for [unroll]`` does.
       The dasAsm JIT turns it on for a file that does not set it.
   * - ``max_fast_call_depth``
     - int
     - 0
     - Interpreter only. Caps how deep fastcall (frameless) calls may nest; past the cap the
       call panics with ``stack overflow, max_fast_call_depth <cap> exceeded while calling
       <function>``, which ``recover`` can catch, instead of exhausting the native stack. ``0``
       leaves fastcall unchecked and costs nothing. Calls through function pointers, lambdas
       and class methods push a regular frame and are already bounded by ``stack``.
   * - ``max_framed_call_depth``
     - int
     - 0
     - Interpreter only. Caps how deep framed calls to named functions may nest; past the cap
       the call panics with ``stack overflow, max_framed_call_depth <cap> exceeded while calling
       <function>``, which ``recover`` can catch. ``stack`` bounds the simulated stack only, so
       a recursion with a large ``stack`` reaches the native stack's end first and dies there;
       this cap is the diagnostic for that case, sized below the depth the native stack holds
       (an interpreted frame costs on the order of a hundred bytes of it). ``0`` leaves framed
       calls unchecked and costs nothing. A body the optimizer folds to a single ``return`` is a fastcall and answers to
       ``max_fast_call_depth`` instead; calls through function pointers, lambdas and class
       methods are not counted by either.
   * - ``jit_max_stack_size``
     - int
     - 0
     - JIT only. How many bytes of the native stack JIT code may use, counted from where the
       host enters it; past the limit a function panics with ``stack overflow,
       jit_max_stack_size <limit> exceeded in <function>``, which ``recover`` can catch,
       instead of running off the end of the native stack. It stops a recursion through
       function pointers, lambdas and class methods as well as one by name. Set it below the
       size of the thread's stack, with room for the runtime functions JIT code calls. ``0``
       emits no check.

--------------------
Memory
--------------------

.. list-table::
   :header-rows: 1
   :widths: 30 10 10 50

   * - Option
     - Type
     - Default
     - Description
   * - ``stack``
     - int
     - 16384
     - Size of the simulated stack in bytes; set to ``0`` for a unique stack per context. It
       bounds only the simulated frames - a recursion deep enough to exhaust the native stack
       is caught by ``max_framed_call_depth`` / ``max_fast_call_depth``, not by this size.
   * - ``heap_size_hint``
     - int
     - 65536
     - Initial heap size hint in bytes.
   * - ``string_heap_size_hint``
     - int
     - 65536
     - Initial string heap size hint in bytes.
   * - ``heap_size_limit``
     - int
     - 0
     - Maximum heap allocation in bytes. ``0`` means unlimited.
   * - ``string_heap_size_limit``
     - int
     - 0
     - Maximum string heap allocation in bytes. ``0`` means unlimited.
   * - ``max_unreserved_size``
     - int
     - 67108864
     - A ``resize`` that has to grow an array past this many bytes without a prior
       ``reserve`` panics; ``reserve`` the exact size first, or raise the limit.
       Entry-program option (like ``stack``); also settable at runtime via
       ``set_max_unreserved_size()``. Unlike the limits above, ``0`` is not
       "unlimited" — it makes every growing ``resize`` panic; there is no unlimited
       setting, use a large value.
   * - ``persistent_heap``
     - bool
     - false
     - Uses a persistent (non-releasing) heap. Old allocations are never freed — useful
       with garbage collection.
   * - ``gc``
     - bool
     - false
     - Enables garbage collection for the context.
   * - ``intern_strings``
     - bool
     - false
     - Enables string interning lookup for the regular string heap.
   * - ``very_safe_context``
     - bool
     - false
     - Context does not release old memory from array or table growth (leaves it to the GC).
   * - ``gc_infer_collect``
     - bool
     - true
     - Collects the compiler's working AST root during type inference — moves the live tree
       into a fresh root, swaps it in, and sweeps the rest — capping compile-time memory.
       Set to ``false`` to keep all infer-time nodes until the module finishes compiling.
   * - ``gc_infer_collect_nodes``
     - int
     - 25000
     - Collect once the working root has grown by this many nodes since the last collect
       (roughly 2 MB worth).
   * - ``gc_infer_collect_pct``
     - int
     - 50
     - ...or once it has grown by this percent of the live set, whichever comes first.

--------------------
AOT
--------------------

.. list-table::
   :header-rows: 1
   :widths: 30 10 10 50

   * - Option
     - Type
     - Default
     - Description
   * - ``no_aot``
     - bool
     - false
     - Disables AOT (ahead-of-time) compilation for this module.
   * - ``aot_prologue``
     - bool
     - false
     - Generates AOT prologue code (enables AOT export even when not strictly required).
   * - ``aot_lib``
     - bool
     - false
     - Compiles module in AOT library mode.
   * - ``standalone_context``
     - bool
     - false
     - Generates a standalone context class in AOT mode.
   * - ``only_fast_aot``
     - bool
     - false
     - Only allows fast AOT functions.
   * - ``aot_order_side_effects``
     - bool
     - false
     - Orders AOT side effects for deterministic evaluation.

----------------------
Safety and Strictness
----------------------

.. list-table::
   :header-rows: 1
   :widths: 30 10 10 50

   * - Option
     - Type
     - Default
     - Description
   * - ``no_init``
     - bool
     - false
     - Disallows ``[init]`` functions in any form.
   * - ``no_global_variables``
     - bool
     - false
     - Disallows module-level global variables (shared variables are still allowed).
   * - ``no_global_variables_at_all``
     - bool
     - false
     - Disallows all global variables, including shared ones.
   * - ``no_global_heap``
     - bool
     - false
     - Disallows global heap allocation.
   * - ``no_unsafe_uninitialized_structures``
     - bool
     - true
     - Disallows ``unsafe``-ly uninitialized structures.
   * - ``default_init_containers``
     - bool
     - true
     - Containers own their elements' lifetime, in both directions.
       **Construct**: a new array slot from ``resize``, and a freshly inserted
       ``tab[key]`` slot, are given ``default<T>`` of the element/value type — so a
       struct gets its field initializers, and ``resize`` no longer needs ``unsafe``
       for such element types. Note this is ``default<T>`` semantics, not "run every
       initializer reachable inside T": a ``tuple`` or ``variant`` whose members carry
       field initializers is still zero-initialized, because ``default<>`` of a
       composite is zero. Direct stores (``tab[key] = / <- / :=``) and
       ``addr(tab[key])`` keep the raw zeroed slot.
       The collect half of container lifetime — erase/clear/shrink freeing the owned
       heap of dropped elements — rides ``force_inscope_pod``, not this option.
       When ``false``, construction reverts to the pre-0.6.5 behavior: zeroed slots,
       and ``resize`` of init-carrying element types requires ``unsafe``.
   * - ``unsafe_table_lookup``
     - bool
     - false
     - Makes table lookup (``tab[key]``) an unsafe operation. When ``false`` (default),
       table lookups are safe but the compiler still detects dangerous patterns where
       the same table is indexed multiple times in a single expression
       (``table_lookup_collision`` lint error).
   * - ``relaxed_pointer_const``
     - bool
     - false
     - Relaxes const correctness on pointers.
   * - ``relaxed_assign``
     - bool
     - true
     - Allows the ``=`` operator to be silently promoted to ``<-`` when the right-hand side
       is a temporary value or function call result and the type cannot be copied.
       See :ref:`Move, Copy, and Clone <move_copy_clone>`.
   * - ``relaxed_literal_move``
     - bool
     - false
     - Lets an element of an array, fixed array, tuple or table literal, or of an array or
       table comprehension, move a named non-copyable value with no ``<-`` written; the value
       is left empty. When ``false``, such an element is an error. ``name := value`` in a
       named tuple clones under either setting.
       See :ref:`Move, Copy, and Clone <move_copy_clone>`.
   * - ``relaxed_void_pointer``
     - bool
     - false
     - Lets a ``void?`` value pass to a typed pointer parameter of a function, an operator or
       an invoked block with no ``reinterpret``. When ``false``, such an argument is
       ``error[30107]``. See :ref:`Pointers <pointers>`.
   * - ``promote_folded_int_constants``
     - bool
     - true
     - Lets an ``int`` or ``uint`` constant the compiler can evaluate (``int(1)``,
       ``typeinfo sizeof(type<int>)``, a named ``let N = 3``) take the type of the other operand in a numeric
       operator or a compound assignment, where no operator accepts the two types as
       written. A literal on the other side still adapts first. When ``false``, only a
       literal adapts. See :ref:`Integer literal promotion <integer_literal_promotion>`.
   * - ``strict_unsafe_delete``
     - bool
     - true
     - Makes ``delete`` of types that contain ``unsafe`` delete an unsafe operation.
   * - ``no_local_class_members``
     - bool
     - true
     - Struct and class members cannot be class types.

--------------------
Multiple Contexts
--------------------

.. list-table::
   :header-rows: 1
   :widths: 30 10 10 50

   * - Option
     - Type
     - Default
     - Description
   * - ``multiple_contexts``
     - bool
     - false
     - Indicates that the code supports multiple context safety.
   * - ``solid_context``
     - bool
     - false
     - All variable and function lookup is context-dependent (via index): a function address
       is its index and a global is read at its offset, with no name-hash lookup. Slightly
       faster, but prohibits patches. A standalone AOT context (``-ctx``) reads its globals at
       the same fixed offsets; a regular AOT unit still looks them up by name.

------------------------
Debugging and Profiling
------------------------

.. list-table::
   :header-rows: 1
   :widths: 30 10 10 50

   * - Option
     - Type
     - Default
     - Description
   * - ``debugger``
     - bool
     - false
     - Enables debugger support. Disables fastcall and auto-inlining (the debugger
       needs true frames and true lines) and adds a context mutex.
   * - ``profiler``
     - bool
     - false
     - Enables profiler support. Disables fastcall.
   * - ``debug_infer_flag``
     - bool
     - false
     - Enables debugging of macro "not_inferred" issues.
   * - ``threadlock_context``
     - bool
     - false
     - Adds a mutex to the context for thread-safe access.
   * - ``log_compile_time``
     - bool
     - false
     - Prints compile time at the end of compilation.
   * - ``log_gc_time``
     - bool
     - false
     - Prints the mark time, the sweep time and the live heap bytes of each heap collection.
   * - ``log_total_compile_time``
     - bool
     - false
     - Prints detailed compile time breakdown at the end of compilation.
   * - ``log_module_compile_time``
     - bool
     - false
     - Prints per-module compile-time breakdown (parse / infer with pass count / optimize / macro (in infer) / macro mods) plus function count for each required module. Also enables per-context simulate timing logs and the top-level aggregate summary. CLI: ``-log-compile-time``.

--------------------
RTTI
--------------------

.. list-table::
   :header-rows: 1
   :widths: 30 10 10 50

   * - Option
     - Type
     - Default
     - Description
   * - ``rtti``
     - bool
     - false
     - Creates extended RTTI (runtime type information). Required for reflection, ``typeinfo``,
       and the ``rtti`` module.

--------------------
Logging
--------------------

The following options control diagnostic output during compilation. All are ``bool`` type,
default ``false``.

.. list-table::
   :header-rows: 1
   :widths: 30 70

   * - Option
     - Description
   * - ``log``
     - Logs the program AST after compilation.
   * - ``log_optimization_passes``
     - Logs each optimization pass.
   * - ``log_optimization``
     - Logs optimization results.
   * - ``log_stack``
     - Logs stack allocation.
   * - ``log_init``
     - Logs initialization.
   * - ``log_symbol_use``
     - Logs symbol usage information.
   * - ``log_var_scope``
     - Logs variable scoping.
   * - ``log_nodes``
     - Logs simulation nodes.
   * - ``log_nodes_aot_hash``
     - Logs AOT hash values for simulation nodes.
   * - ``log_mem``
     - Logs memory usage after simulation.
   * - ``log_debug_mem``
     - Logs debug memory information.
   * - ``log_aot``
     - Logs AOT output.
   * - ``log_infer_passes``
     - Logs type inference passes.
   * - ``log_require``
     - Logs module resolution.
   * - ``log_compile_dag``
     - Logs the module dependency DAG: per-module compile times, the critical path, the simulated parallel compile time for 2 to 32 workers, and the graph's width (the most modules that can compile at once).
   * - ``log_generics``
     - Logs generic function instantiation.
   * - ``log_mn_hash``
     - Logs mangled name hashes.
   * - ``log_gmn_hash``
     - Logs global mangled name hashes.
   * - ``log_ad_hash``
     - Logs annotation data hashes.
   * - ``log_aliasing``
     - Logs aliasing analysis.
   * - ``log_inscope_pod``
     - Logs the ``force_inscope_pod`` pass: one line for each variable, loop source, move
       and array literal it rewrote, and one for each it left alone, with the reason.
       A module read from the module cache is not compiled again and logs nothing, so run
       with ``-no-module-cache``.

--------------------
Print Control
--------------------

The following options affect how the AST is printed (for ``log`` output). All are ``bool`` type,
default ``false``.

.. list-table::
   :header-rows: 1
   :widths: 30 70

   * - Option
     - Description
   * - ``print_ref``
     - Prints reference information in AST output.
   * - ``print_var_access``
     - Prints variable access flags in AST output.
   * - ``print_c_style``
     - Uses C-style formatting for AST output.
   * - ``print_use``
     - Prints symbol usage flags.

--------------------
Miscellaneous
--------------------

.. list-table::
   :header-rows: 1
   :widths: 30 10 10 50

   * - Option
     - Type
     - Default
     - Description
   * - ``max_infer_passes``
     - int
     - 50
     - Maximum number of type inference passes before the compiler gives up.
   * - ``scoped_stack_allocator``
     - bool
     - true
     - Reuses stack memory after variables go out of scope.
   * - ``lifetime_stack_allocator``
     - bool
     - true
     - Reuses a local's stack slot after its last use, not at block exit. A local keeps its slot to
       the end of the block when its address is taken, in the function itself or in a function it
       is passed to by reference.
   * - ``force_inscope_pod``
     - bool
     - false
     - Forces inscope lifetime semantics for POD-like types: move-assign and scope exit
       collect the old contents via ``builtin_collect_local_and_zero``, and the container
       collect banner arms — ``erase`` / ``erase_if`` / ``clear`` / shrinking ``resize`` /
       ``pop`` (arrays) and ``erase`` / ``clear`` (tables) free the owned heap of the
       elements they drop via ``builtin_collect_local`` (the GcPod walk, which cannot run
       user code). The banner fires only when collection is fully generated, frees heap the
       element owns, and deletes no pointees (``typeinfo is_pod_delete`` and
       ``is_safe_to_delete``); user finalizers never run implicitly — ``delete`` remains the
       full teardown that runs them. An array literal whose elements own no heap is built on
       the stack, with no allocation, where it binds to a constant ``array<T>`` parameter
       of a function whose result cannot hold the array.
   * - ``keep_alive``
     - bool
     - false
     - Calls the host while the program runs, so the host can stop a program that does not
       end. The program counts the rounds of its loops, every ``goto``, every invoke and
       every call that can recurse, all together, and calls the host once in 256 of them. AOT
       code never does. How a host uses it: :ref:`embedding_keep_alive`. This is the
       host's choice: it sets ``CodeOfPolicies::keep_alive`` (``daslang -policy keep_alive``),
       and the option in a script changes nothing.
   * - ``serialize_main_module``
     - bool
     - true
     - Serializes the main module instead of recompiling it each time.

--------------------------
Module-Registered Options
--------------------------

Any module can register custom options via its ``getOptionType`` method.
These are validated during lint alongside the built-in options.
If a module defines its own option, any file that requires that module can use it.

If you set an option that is not recognized by either the built-in list, the policy list, or any
loaded module, the compiler reports:

.. code-block:: text

    invalid option 'unknown_name'

If the option exists but you provide the wrong value type, the compiler reports:

.. code-block:: text

    invalid option type for 'name', unexpected 'float', expecting 'bool'

.. seealso::

    :ref:`Contexts <contexts>` for memory and stack allocation options,
    :ref:`Annotations <annotations>` for annotation-based equivalents,
    :ref:`Unsafe <unsafe>` for ``unsafe_table_lookup`` option,
    :ref:`Program structure <program_structure>` for overall file layout and ``options`` placement.

