.. _annotations:

===========
Annotations
===========

.. index::
    single: Annotations

Annotations are metadata decorators attached to functions, structures, classes, enumerations,
and variables. They control compiler behavior — export, initialization, safety, optimization,
and macro registration.

An annotation is written in square brackets before the declaration it applies to:

.. code-block:: das

    [export]
    def main {
        print("hello\n")
    }

Multiple annotations can be combined with commas:

.. das-doc: alt
.. code-block:: das

    [export, no_aot]
    def main {
        print("hello\n")
    }

Some annotations accept arguments:

Decimal integer arguments may use the ``l`` suffix for signed 64-bit values or ``ul``
for unsigned 64-bit values. The same forms work in field metadata, for example
``@limit=4102444800l``. Reflection and macro argument access preserve both the
integer type and all 64 bits. Other unsigned literals - hexadecimal (``@offset=0xD0``),
``u`` or ``u8`` suffix - are stored as unsigned 64-bit values too.

.. das-doc: alt
.. code-block:: das

    [init(tag="db")]
    def init_database {
        pass
    }

    [unused_argument(x, y)]
    def foo(x, y : int) {
        pass
    }

Numeric annotation arguments accept negative integer and floating-point literals,
including field metadata and argument lists. For example, ``[comment(min=-2)]`` and
``@offset=-1.5`` preserve their signed values in annotation reflection. These are
literal values, not arbitrary constant expressions.

---------------------
Function Annotations
---------------------

^^^^^^^^^^^^^^^^^^^^^
Lifecycle
^^^^^^^^^^^^^^^^^^^^^

``[export]``
    Marks a function as callable from the host application. The host invokes exported functions
    by name through the context API:

    .. das-doc: alt
    .. code-block:: das

        [export]
        def main {
            print("hello\n")
        }

``[export_c]``
    An ``[export]`` that ``daslang -lib`` additionally surfaces as a C function in the header it
    generates. The annotation comes from ``require daslib/export_c``, in every tier. The
    function keeps working in each of them. Its signature
    has to be one C can spell: scalars, ``string``, raw pointers, enumerations, plain structures,
    the ``float2``..``uint4`` and ``range`` families, and ``fixed_array`` arguments; ``array``,
    ``table``, ``tuple``, ``variant``, lambdas, blocks, iterators and bound C++ types are not, and
    the build names the parameter it could not spell. A generic function cannot carry it.
    ``name="..."`` renames the C symbol, which is how two overloads reach C at all:

    .. das-doc: alt
    .. code-block:: das

        require daslib/export_c

        struct Vec3 {
            x : float
            y : float
            z : float
        }

        [export_c]
        def dot(a, b : Vec3) : float {
            return a.x * b.x + a.y * b.y + a.z * b.z
        }

        [export_c(name = "scale_by")]
        def scale(v : Vec3; k : float) : Vec3 {
            return Vec3(x = v.x * k, y = v.y * k, z = v.z * k)
        }

    A scalar result comes back directly, so ``dot`` becomes
    ``float p_dot(p_ctx *, const p_Vec3 *, const p_Vec3 *)``; a structure or vector result travels
    through a trailing out pointer, so ``scale`` becomes
    ``void p_scale_by(p_ctx *, const p_Vec3 *, float, p_Vec3 *)``.

    ``comment = "..."`` adds text above the entry point in the generated C header and daslang
    bindings, one ``//`` line per line of the string.

``[init]``
    Marks a function to run automatically during context initialization. The function must
    take no arguments and return ``void``:

    .. code-block:: das

        [init]
        def setup {
            pass
        }

    Ordering can be controlled with attributes:

    - ``tag`` — defines a named initialization pass
    - ``before`` — runs before the named pass
    - ``after`` — runs after the named pass

    All ordering attributes imply late initialization:

    .. code-block:: das

        [init(tag="db")]
        def init_database {
            pass
        }

        [init(after="db")]
        def init_cache {
            pass
        }

``[finalize]``
    Marks a function to run automatically during context shutdown. Same constraints as
    ``[init]`` — no arguments, no return value:

    .. code-block:: das

        [finalize]
        def cleanup {
            pass
        }

    Supports a ``late`` attribute for ordering.

``[run]``
    Evaluates calls to the function at compile time and folds the result into the program.
    The function must be free of side effects and must return a foldable value — a call the
    compiler cannot fold is ``error[50500] function did not run at compilation time``:

    .. code-block:: das

        [run]
        def table_size(n : int) : int {
            return n * n + 1
        }

        let size = table_size(4)        // folded to 17 during compilation

    Disabled by the ``disable_run`` option (see :ref:`Options <options>`).

(see :ref:`Program Structure <program_structure>` for the full initialization lifecycle).

^^^^^^^^^^^^^^^^^^^^^
Visibility
^^^^^^^^^^^^^^^^^^^^^

Visibility is controlled with the ``private`` prefix keyword, not an annotation. Place
``private`` after ``def`` to make a function private to the current module:

.. code-block:: das

    def private helper {
        pass
    }

There is no ``[private]`` annotation form.

^^^^^^^^^^^^^^^^^^^^^
Safety
^^^^^^^^^^^^^^^^^^^^^

``[unsafe_deref]``
    A dereference in the function's body skips its null check. A null pointer is then
    undefined behavior, not a panic. The body of an ``[inline]`` function called here loses its
    null checks too. ``hint(unsafe_range_check)`` does the same and drops the bounds checks as
    well:

    .. code-block:: das

        [unsafe_deref]
        def read_ptr(p : int?) {
            return *p
        }

``[unsafe_operation]``
    Marks a function as an unsafe operation. Calling it requires an ``unsafe`` block, and so does
    taking its address with ``@@``, since a call through the address asks for none. On a class method
    the mark covers every call of the method, ``obj->method()``, a read of it as a value,
    ``obj.method``, and every override of it; an override cannot add the mark to a method whose base
    has none:

    .. code-block:: das

        [unsafe_operation]
        def dangerous_thing {
            pass
        }

        unsafe {
            dangerous_thing()
        }

``[unsafe_outside_of_for]``
    Marks a function as unsafe when called outside of a ``for`` loop body.

^^^^^^^^^^^^^^^^^^^^^
Lint Control
^^^^^^^^^^^^^^^^^^^^^

``[unused_argument]``
    Suppresses "unused argument" warnings for specific arguments:

    .. code-block:: das

        [unused_argument(x)]
        def handler(x : int) {
            pass
        }

    Multiple arguments can be listed: ``[unused_argument(x, y)]``.

``[nodiscard]``
    Errors if the return value of the function is discarded:

    .. das-doc: expect error[30166]
    .. code-block:: das

        [nodiscard]
        def compute : int {
            return 42
        }

        compute()       // error[30166]: call to compute result is discarded

``[deprecated]``
    Marks a function as deprecated. Produces a compile-time warning when called:

    .. code-block:: das

        [deprecated(message="use new_func instead")]
        def old_func {
            pass
        }

``[no_lint]``
    Disables all lint checks for this function.

``[sideeffects]``
    Declares that the function has side effects, even if the compiler cannot detect any.
    Prevents the optimizer from removing calls to this function. Best-effort inlining
    leaves such a function a call: a spliced body is ordinary code, and the optimizer
    removes ordinary code that has no visible effect.

^^^^^^^^^^^^^^^^^^^^^^
Generics and Contracts
^^^^^^^^^^^^^^^^^^^^^^

``[generic]``
    Marks a function as generic (a template that is instantiated for each unique set of
    argument types):

    .. code-block:: das

        [generic]
        def add(a, b : auto) {
            return a + b
        }

    (see :ref:`Generic Programming <generic_programming>`).

``[expect_ref]``
    Specialization contract: requires named arguments to be references:

    .. code-block:: das

        [expect_ref(arr)]
        def process(var arr : auto) {
            pass
        }

``[expect_dim]``
    Specialization contract: requires named arguments to be fixed-size arrays.

``[expect_any_vector]``
    Specialization contract: requires named arguments to be vector template types.

``[local_only]``
    Verifies that specific arguments are passed as local constructors. The argument value
    indicates the expected state — ``true`` means the argument must be a literal constructor,
    ``false`` means it must not be:

    .. code-block:: das

        [local_only(data=true)]
        def process(data : Foo) {
            pass
        }

Additional contract annotations are available in ``daslib/contracts``
(see `Contract Annotations (daslib)`_ below).

^^^^^^^^^^^^^^^^^^^^^
Optimization and AOT
^^^^^^^^^^^^^^^^^^^^^

``[no_aot]``
    Disables AOT (ahead-of-time) compilation for this function.

``[no_jit]``
    Disables JIT compilation for this function. Module-wide, ``options no_jit``
    marks every function of the module ``[no_jit]``.

``[jit]``
    Requests JIT compilation for this function.

``[inline]``
    Splices the function body into every direct call site during compilation, in every
    execution tier (interpreter, JIT, AOT). This is a contract, not a hint: a function
    shape the inliner can't splice (by-reference or temporary ``#`` result, generators,
    lambdas, class methods, block/lambda literals or ``assume`` expressions in the body,
    recursion through other ``[inline]`` functions) is a compile-time error, as is taking
    the function's address with ``@@``, calling it from a global or field initializer, or
    calling it where the inliner cannot host a splice (the target of a computed ``goto``).

    .. code-block:: das

        require math

        [inline]
        def clamp01(x : float) : float {
            return saturate(x)
        }

    A call across float modes stays a call, with no error: a function of a module with
    ``options strict_math`` called from a module without it, and a function of a
    ``fast_math`` module called from a strict one (see :ref:`Options <options>`).
    Leaf arguments (constants and variables) substitute textually; pure single-use
    arguments substitute in place; everything else binds a temporary at the call site,
    preserving call-order evaluation of side effects.
    The values a statement computes before the call are kept in temporaries too. Two places
    have no room for one, and there the call is an error; write it as a statement of its own
    and use the result:

    * in a struct, tuple or array literal, after an element that copies a struct, when the call
      or anything evaluated before it has a side effect, and after an element that moves a
      variable;
    * in an arm of ``?:``, ``&&`` or ``||``, when the statement first evaluates, to the left of
      that operator, a side effect, a global, a string with ``{}`` or a variable the call
      changes.

    An argument that cannot be copied and may be storage the caller keeps - ``??``, or a
    ternary with a variable in one arm - is an error, because the temporary would move the
    caller's value out. So is such a value to the left of a call with a side effect, unless
    it is picked through local variables only.
    A block argument is a literal or a variable; a ternary over two blocks is an error,
    because a local of a block type takes a block literal only.
    Bodies may return from several
    places: every return becomes a store into the call site's result temporary — a
    return after which nothing executes rewrites in place at zero cost, and a return
    under a loop rides a generated boolean flag that breaks out of the spliced loops
    (``finally`` sections and iterator cleanup run exactly as they did for the real
    return). The one refused mix is an early return inside a ``finally``-carrying
    block with statements after it — the rewrite would separate the finally from
    declarations it references. Cross-module splices resolve exactly: a body that uses
    its home module's private symbols (or generic instances the caller cannot see)
    splices under a generated ``with (module ...)`` resolution scope, with argument
    temporaries bound outside it so caller expressions keep resolving at the caller.
    What cannot cross is user-spelled ``_::`` dispatch — it binds the program module
    at the call site, so a cross-module ``[inline]`` body carrying it is a compile-time
    error. Operator overloads (``+``, ``==``,
    ``+=``, unary ``-``, ...) take ``[inline]`` too - their operator sites splice exactly
    like calls, and so do the operators the compiler turns into a call: ``[]``, ``?[]``,
    ``??`` and property operators with their setters. ``options disable_inline`` (or the
    host-side ``CodeOfPolicies::disable_inline``) turns splicing off - calls stay regular
    calls - while the declaration-level contract checks (body shape, recursion, ``@@``)
    still run; call-site splice checks do not apply, since nothing splices.

    Separately from the ``[inline]`` contract, optimized builds also inline best-effort
    (silent declines, never errors): calls passing a block literal argument splice
    automatically, and so do plain calls and operator sites of small SAME-MODULE
    callees - loop-free bodies within the ``auto_inline_cost`` node budget
    (default 64), or private functions referenced exactly once, whose body moves rather
    than duplicates. The instance of a generic belongs to the module that called the generic,
    so a small generic helper splices like any other function. The heuristic tier never
    crosses modules: a transplanted body is
    not context-free by language design (``_::`` dispatch and generic-operator
    resolution consult the calling module), so a function is inlined
    across modules only when its author marks it ``[inline]`` or ``[try_inline]``.
    The plain-call tier is on by default;
    ``options auto_inline_functions = false`` (or the host-side
    ``CodeOfPolicies::auto_inline_functions``) turns just that tier off, and
    ``options disable_auto_inline`` turns all best-effort splicing off.

    A function that carries an annotation stays a call, and no plain call splices into it,
    because an annotation may change what a call means or read the body. Some
    annotations do neither and are ignored here: ``[export]``, ``[unused_argument]``,
    ``[nodiscard]``, ``[deprecated]``, ``[no_lint]``, ``[arch]``, ``[marker]`` and
    ``[tag_function]``. ``[inline]`` and ``[never_inline]`` decide what happens to calls of the
    function that carries them; other calls still splice into it. ``[hint]`` is compared: a
    plain call splices when both functions carry the same flags, ``alwaysinline`` left out,
    and stays when a flag is on one side only. A call that passes a block literal splices when
    the caller carries every flag of the callee.
    For every one of these calls, a callee that divides integers needs the same
    ``unsafe_division_check`` as the caller, and one that reads a 3-component vector from
    memory the same ``vec3_ldu``.
    ``hint(noinline)`` on the callee keeps the call. ``options log_optimization`` prints a line
    for each call the heuristic passed on, and one line for each function it found over the budget:
    ``AUTO-INLINE OVER BUDGET name at file:line:column: 71 nodes, budget 64 (auto_inline_cost)``.

``[try_inline]``
    Splices the function body into its call sites where that can be done, and leaves the
    call where it cannot. It is ``[inline]`` without the contract: a function shape or a call
    site the inliner refuses is not an error, and ``@@`` and recursion are allowed.
    There is no size budget, a loop in the body does not matter, and the function may be in
    another module. For example:

    .. code-block:: das

        [try_inline]
        def sum_of(a : array<int>; n : int) : int {
            var total = 0
            for (i in range(n)) {
                total += a[i]
            }
            return total
        }

    A function that indexes, or reads through a pointer, splices only into a caller with the
    same ``[unsafe_deref]`` and the same ``hint(unsafe_range_check)``, so no access gains or
    loses its check. The same goes for ``hint(unsafe_division_check)`` when the function divides
    integers, and for ``hint(vec3_ldu)`` when it reads a 3-component vector from memory.
    ``hint(strict_aliasing)`` and ``hint(no_strict_aliasing)`` must be the same
    on both too. ``hint(noinline)`` on the function keeps every call. ``options
    disable_auto_inline`` turns the splicing off, ``options auto_inline_functions = false``
    does not, and ``options log_optimization`` prints a line with the reason for each call the
    inliner tried and left. Like ``[inline]``, it does not keep other calls from being spliced
    into the function that carries it. Combining it with ``[inline]``, ``[never_inline]`` or
    ``[never_fast_math]`` is a compile-time error.

``[never_inline]``
    Keeps the function out of best-effort (automatic) inlining - block-literal call-site
    splicing and the heuristic ``auto_inline_functions`` tier both skip it. Combining it
    with ``[inline]`` or ``[try_inline]`` is a compile-time error: the contracts are
    contradictory.
    On a block literal (``$ [never_inline] (args) { ... }``) it keeps that block from
    invoke-block inlining. Module-wide, ``options never_inline`` takes the whole module
    out of the game: the pass skips its bodies (instances of its generics included,
    wherever they land), and its functions refuse as callees everywhere - an
    ``[inline]`` call to one degrades to a plain call. As with ``disable_inline``,
    the declaration-level contract checks (body shape, recursion, ``@@``) still run.

``[never_fast_math]``
    Keeps the function's floating-point arithmetic exact under ``options fast_math``: the
    LLVM tiers (JIT, LLVM-AOT, ``-exe``) emit it, and the block literals written in its body,
    without the ``reassoc``, ``nsz`` and ``contract`` flags every other function gets. The
    flags stay off after LLVM inlines the function into a caller; the annotation implies
    ``[never_inline]``, since daslang's own inliner would move the arithmetic into the caller
    first, and combining it with ``[inline]`` or ``[try_inline]`` is a compile-time error. It is meant for a
    recurrence whose feedback gain is above one, such as an IIR filter tick: fast-math lets the
    optimizer keep two copies of the filter state that round differently, and the recurrence
    amplifies the gap between them every step. The interpreter never reassociates, and C++ AOT
    follows the host compiler's own fast-math flag, so neither changes.

``[hybrid]``
    Marks a function as an AOT hybrid — it can call interpreted code from AOT context.

``[alias_cmres]``
    Allows aliasing of the copy-on-move return value.

``[never_alias_cmres]``
    Prevents aliasing of the copy-on-move return value.

``[pinvoke]``
    Marks a function for platform invoke (external function call).

``[type_function]``
    Registers the function as usable in type expressions.

^^^^^^^^^^^^^^^^^^^^^
Macros
^^^^^^^^^^^^^^^^^^^^^

``[_macro]``
    Marks a function as macro initialization code (runs during macro compilation pass).

``[macro_function]``
    Marks a function as existing only in the macro context — excluded from the regular
    program.

``[macro]``
    Defined in ``daslib/ast_boost``. Like ``[_macro]`` but wraps the function body in a
    module-ready check. Requires ``require daslib/ast_boost``, and — like every macro
    registration — a file that declares a ``module``:

    .. das-doc: alt
    .. code-block:: das

        module my_macros
        require daslib/ast_boost

        [macro]
        def setup_macros {
            print("registering macros\n")
        }

``[tag_function]``
    Defined in ``daslib/ast_boost``. Tags a function with string tags for retrieval via
    ``for_each_tag_function``:

    .. code-block:: das

        require daslib/ast_boost

        [tag_function(my_tag)]
        def tagged_func {
            pass
        }

^^^^^^^^^^^^^^^^^^^^^
Markers and Hints
^^^^^^^^^^^^^^^^^^^^^

``[hint]``
    Carries key-value arguments for optimization hints. The compiler and the backends read
    the keys they know and ignore the rest. A flag is on when it is named, and
    ``hint(<flag> = false)`` leaves it off:

    - ``unsafe_range_check`` - every index expression (``a[i]``) in the function skips its
      bounds check (interpreter and JIT), and every dereference skips its null check, as under
      ``[unsafe_deref]``. An out-of-range index then reads or writes past the container, and a
      null pointer is undefined behavior. The body of an ``[inline]`` function called here
      loses the same checks, since it becomes part of this function.
    - ``unsafe_division_check`` - every integer ``/`` and ``%`` in the function skips its
      division-by-zero and ``INT_MIN / -1`` guards (JIT). Those inputs are then undefined
      behavior in the emitted code - never a daslang panic: x86 traps the process, ARM's
      ``sdiv`` yields 0 with no trap. The body of an ``[inline]`` function called here loses its
      guards too.
    - ``vec3_ldu`` - a 3-component vector (``float3``, ``int3``, ``uint3``) is read from memory as
      four lanes, 4 bytes past its end (JIT). A read that crosses into unmapped memory crashes
      the process. ``options _jit_vec3_ldu`` is the default of every function that does not say,
      and ``hint(vec3_ldu = false)`` keeps the exact read. The body of an ``[inline]`` function
      called here is read as this function says.

    The JIT also reads ``alwaysinline``, ``noinline``, ``optnone``, ``hot``, ``cold`` and the
    other LLVM attribute keys spelled in ``modules/dasLLVM/daslib/llvm_jit.das``. Under the
    dasAsm JIT ``alwaysinline`` works as ``[try_inline]`` does.

``[marker]``
    A generic function marker annotation. Does not change behavior.

-------------------------------
Structure and Class Annotations
-------------------------------

``[cpp_layout]``
    Uses C++ memory layout (matching C++ struct alignment rules):

    .. code-block:: das

        [cpp_layout]
        struct CppInterop {
            x : int
            y : float
        }

    Pass ``pod=false`` to allow non-POD layouts: ``[cpp_layout(pod=false)]``.

``[safe_when_uninitialized]``
    Marks the struct as safe even when fields are uninitialized (zero-filled memory is
    a valid state):

    .. code-block:: das

        [safe_when_uninitialized]
        struct Vec2 {
            x : float
            y : float
        }

``[persistent]``
    Makes a structure persistent (survives context reset). All fields must be POD unless
    ``mixed_heap=true`` is specified:

    .. code-block:: das

        [persistent]
        struct Config {
            value : int
        }

``[no_default_initializer]``
    Suppresses generation of the default constructor for this structure.

``[macro_interface]``
    Marks a structure as a macro interface (for the macro system).

``[comment]``
    A dummy annotation for attaching comment metadata to a structure.

``[tag_structure]``
    Defined in ``daslib/ast_boost``. Tags a structure with string tags for later retrieval.

------------------------------------------
Macro Registration Annotations (daslib)
------------------------------------------

These annotations are defined in ``daslib/ast_boost`` and applied to ``class`` declarations that
inherit from the appropriate AST base class. They auto-register the class as a macro during
module compilation.

All accept an optional ``name`` argument. If omitted, the class name is used.

.. list-table::
   :header-rows: 1
   :widths: 30 35 35

   * - Annotation
     - Base class
     - Purpose
   * - ``[function_macro]``
     - ``AstFunctionAnnotation``
     - Custom function decorator
   * - ``[block_macro]``
     - ``AstBlockAnnotation``
     - Custom block decorator
   * - ``[structure_macro]``
     - ``AstStructureAnnotation``
     - Custom struct/class decorator
   * - ``[enumeration_macro]``
     - ``AstEnumerationAnnotation``
     - Custom enum decorator
   * - ``[contract]``
     - ``AstFunctionAnnotation``
     - Specialization constraint
   * - ``[reader_macro]``
     - ``AstReaderMacro``
     - Custom literal/expression reader
   * - ``[comment_reader]``
     - ``AstCommentReader``
     - Custom comment reader
   * - ``[call_macro]``
     - ``AstCallMacro``
     - Intercepts function-like calls
   * - ``[typeinfo_macro]``
     - ``AstTypeInfoMacro``
     - Custom ``typeinfo(...)`` handler
   * - ``[variant_macro]``
     - ``AstVariantMacro``
     - Custom variant type processing
   * - ``[for_loop_macro]``
     - ``AstForLoopMacro``
     - Custom for-loop behavior
   * - ``[capture_macro]``
     - ``AstCaptureMacro``
     - Custom closure capture handling
   * - ``[type_macro]``
     - ``AstTypeMacro``
     - Custom type expression processing
   * - ``[simulate_macro]``
     - ``AstSimulateMacro``
     - Custom simulation node generation
   * - ``[infer_macro]``
     - ``AstPassMacro``
     - Runs during type inference
   * - ``[dirty_infer_macro]``
     - ``AstPassMacro``
     - Runs during dirty inference passes
   * - ``[optimization_macro]``
     - ``AstPassMacro``
     - Runs during optimization
   * - ``[post_rewrite_macro]``
     - ``AstPassMacro``
     - Runs after every user macro that reported it rewrote the tree
   * - ``[lint_macro]``
     - ``AstPassMacro``
     - Runs during linting
   * - ``[global_lint_macro]``
     - ``AstPassMacro``
     - Runs after all modules are compiled
   * - ``[post_compile_macro]``
     - ``AstPassMacro``
     - Runs once the module is compiled and its gc root collected
   * - ``[tag_function_macro(tag="...")]``
     - ``AstFunctionAnnotation``
     - Attaches the macro to every function tagged with ``[tag_function]``

Every pass macro — ``[infer_macro]``, ``[dirty_infer_macro]``, ``[optimization_macro]``,
``[post_rewrite_macro]``, ``[lint_macro]``, ``[global_lint_macro]``,
``[post_compile_macro]`` —
derives from the single ``AstPassMacro`` base class and overrides
``apply(prog : ProgramPtr; mod : Module?) : bool``. There is no per-pass base class.

``[tag_function_macro]`` additionally requires a ``tag`` argument; unlike the other
annotations here, that one is not optional.

Example — macro registration runs during module compilation, so the file declares a ``module``:

.. das-doc: alt
.. code-block:: das

    module my_macros
    require daslib/ast_boost

    [function_macro(name="my_decorator")]
    class MyDecorator : AstFunctionAnnotation {
        def override apply(var func : FunctionPtr; var group : ModuleGroup;
                           var args : AnnotationArgumentList; var errors : das_string) : bool {
            print("decorating {func.name}\n")
            return true
        }
    }

(see :ref:`Macros <macros>` for details on writing macros).

------------------------------------------
Contract Annotations (daslib)
------------------------------------------

These annotations are defined in ``daslib/contracts`` and used as specialization constraints
on generic function arguments. Each accepts one or more argument names to constrain.

Requires ``require daslib/contracts``.

.. list-table::
   :header-rows: 1
   :widths: 30 70

   * - Annotation
     - Constraint
   * - ``[expect_any_array(arg)]``
     - Argument must be a dynamic array
   * - ``[expect_any_enum(arg)]``
     - Argument must be an enum
   * - ``[expect_any_bitfield(arg)]``
     - Argument must be a bitfield
   * - ``[expect_any_vector_type(arg)]``
     - Argument must be a vector template type
   * - ``[expect_any_struct(arg)]``
     - Argument must be a struct
   * - ``[expect_any_numeric(arg)]``
     - Argument must be a numeric type
   * - ``[expect_any_workhorse(arg)]``
     - Argument must be a "workhorse" type (int, float, etc.)
   * - ``[expect_any_workhorse_raw(arg)]``
     - Argument must be a raw workhorse type — one with a ``T(x)`` constructor, or ``bool``.
       Narrower than ``expect_any_workhorse``: pointers and enums are rejected
   * - ``[expect_any_tuple(arg)]``
     - Argument must be a tuple
   * - ``[expect_any_variant(arg)]``
     - Argument must be a variant
   * - ``[expect_any_function(arg)]``
     - Argument must be a function type
   * - ``[expect_any_lambda(arg)]``
     - Argument must be a lambda
   * - ``[contracts::expect_ref(arg)]``
     - Argument must be a reference. The name collides with the built-in ``[expect_ref]``
       above, so in a file that requires ``daslib/contracts`` this one is written
       module-qualified — the bare name is ``error[30600] too many options for annotation``
   * - ``[expect_pointer(arg)]``
     - Argument must be a pointer
   * - ``[expect_class(arg)]``
     - Argument must be a class pointer
   * - ``[expect_value_handle(arg)]``
     - Argument must be a value handle type

Example:

.. das-doc: alt
.. code-block:: das

    require daslib/contracts

    [expect_any_array(arr)]
    def first_element(arr : auto) {
        return arr[0]
    }

------------------------------------------
Annotation Syntax Details
------------------------------------------

Annotations can be combined with logical operators for contract composition:

.. code-block:: das

    [expect_ref(a) && expect_dim(b)]
    def process(var a : auto; b : auto) {
        pass
    }

Negation is also supported:

.. code-block:: das

    [!expect_ref(a)]
    def no_ref(a : auto) {
        pass
    }

Annotations on struct/class fields use the ``@`` metadata syntax and appear before the field
declaration:

.. code-block:: das

    class Foo {
        @big
        @min = 13
        @max = 42
        value : int
    }

These ``@`` decorators attach metadata to the field. Macros read them from the structure's
field declarations at compile time. At runtime they are reachable through ``rtti`` — the
field's ``VarInfo`` carries ``annotation_argument_count`` and ``get_annotation_argument``,
under ``options rtti``. A bare ``@big`` is a ``bool`` argument set to ``true``; ``@min = 13``
carries the value.

The same ``@`` metadata goes on variables — globals, locals and function parameters — written
after ``let``/``var`` (and after ``inscope``), before the name:

.. das-doc: given struct Row { a : int }
.. code-block:: das

    var @exact_size g_frames : array<float>

    def sized(@exact_size var out : array<float>&; n : int) {
        var @exact_size local : array<Row>
        let @debug_name = "count" @important total = n
        out |> reserve(n)
        out |> resize(n)
        print("{total} {length(local)}\n")
    }

Variable metadata reaches macros and lints through ``Variable.annotation`` on the AST; it has no
runtime effect of its own. ``@exact_size`` is the lint contract PERF032 checks
(:ref:`lint <perf_lint>`); ``@scratch`` is read by the hot-path rules.
