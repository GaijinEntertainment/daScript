# daslib architecture notes - the shader rails: flatten, block layout, lingua franca

Companion to `ARCHITECTURE.md` in this folder.

## flatten {#flatten}

- **Predicated lowering carries one live-mask per exit flavor** - `__flat_live` for
  return, a per-loop break mask (persists across unrolled copies) and continue mask
  (re-minted per copy). A write's predicate ANDs every active mask plus the structural
  predicate; a narrow term excludes its own mask so it self-cancels. An inlined callee
  gets a fresh live mask and lowers with `ctx.loopMasks` moved OUT, so its break/continue
  can never reach the caller's loops.
- **`flatten_preshade_cse` is a joint fixpoint, not a pipeline** - extraction, regroup,
  CSE and alias elimination mutually enable each other; every run of the extraction or
  the CSE re-seeds its `_preshader_`/`_cse_` counter from the surviving suffixes (per-call
  numbering re-mints a live name).
- **A CSE/regroup tally counts only regions its rewrite can change** - a duplicate
  counted where the rewrite cannot reach never drops below 2 and runs the fixpoint to its
  iteration cap. The rewrite reaches further: a value that can panic in a skippable operand is
  not counted, and is replaced once two that always run are.
- **`__flat_ret` carries `safeWhenUninitialized` only while every write is a
  self-referential select** - a lowering change that makes the bare-decl read observable
  turns the flag into a real uninitialized read.
- **A local reference is a place, not a variable** - `referred_place` binds the indices of
  `var e & = a[i]` once, and `lower_list` puts that place where the name stands.
- **A global that shares its name with a local is spelled with its module in the whole twin**
  (`qualify_globals`) - the lowering renames and moves locals by name, and two spellings of one
  global are two variables to the optimizer. A global that keeps its name takes it from the
  locals: `find_names` puts it in `takenNames`, so `free_name` gives it to none.
- **An expression is pure: a write is a statement of its own.** The lowering makes a
  predicated store of a statement and lifts the calls inside a value ahead of it, so a write
  inside a value would run at another point than in the original, whose order of operands the
  language leaves open besides. `lift_expr` refuses `++` and `--` in a value and a read of a
  table element, which may add a key; `referred_place` refuses a reference to one and
  `inline_call` one passed by reference. `inline_value` refuses a call whose lowered steps
  write a variable they do not declare (`written_outside`): a global, or a variable of the
  caller through a reference argument. The same call made as a statement goes through
  `inline_call` alone and writes under the predicate of the statement. An element of an array
  literal that no copy of the loop reads is lifted all the same (`refuse_writing_elements`). A
  panic of the original is not kept either: a value nobody reads is dropped.
- **The twin never computes a skipped value that can panic** (`may_panic`): an index that is not a
  literal in bounds, or an integer division by anything but a literal with no lane of 0 or -1.
  `guard_panicking` holds such a value as `live ? value : 0`, and a skipped store takes index 0
  (`bind_indices`). An `array<T>` or a table may have no element 0, so `store_place` refuses a
  store there that may be skipped. A constant index out of bounds is a compile error even
  where it is skipped, and unrolling makes one of a counter, so `lift_expr` binds it the same
  way (`is_constant_out_of_bounds`). The preshader and the CSE move such a value out of a
  `?:`, `&&` or `||` only from an operand that always runs (`is_skippable`; the CSE keeps a
  depth, `CseTally.skippableDepth`).
- **An array literal is built once, before its loop.** Unrolling puts each element in place of
  the loop variable, so an element that reads a variable the body writes, or a global, which
  a called function may write, would be read again in every copy. `hold_changing_elements`
  holds such an element in a `__flat_elem` local ahead of the first copy. Any other element
  is pasted as it is, so a loop over constants and arguments lowers as before.
- **A constant condition is the fold's, never the select-chain fusion's**
  (`build_select_chain`). Inference folds a guard on the loop counter alone to a literal, so
  two skipped iterations share the condition `false`. If they fuse, the first one's true arm
  becomes a statement of its own that nothing reads, and a leaf the backend cannot drop (a
  texture sample) stays in the graph.
- **The fuse pass runs after the preshader pass, so `flatten_fuse` opens every round with
  the preshader extraction again** (`preshade_after_fuse`). Re-vectorizing
  `float2(p.x - a, p.y - b)` into `p - float2(a, b)` builds a vector of uniforms the first
  extraction never saw. The fuse entry without a barrier set cannot tell a per-pixel call
  from a uniform one, so it passes `BARRIER_EVERY_CALL` and the round takes call-free
  subtrees only; the overload that takes the caller's barrier set takes every uniform
  subtree. Either way the round is `extract_preshader` itself, so it has one gate with
  `flatten_opt_residuals` and never moves a read of a name the function writes.
- **A constant's reciprocal is the same in every host build** - `recip_const` divides each
  lane in double and narrows the result. A float vector division in a fast-math host goes
  through a reciprocal estimate, so `1 / 8` folds to `0.12499999f` there and the flattened
  source differs by build.
- **CSE is local value numbering over one converged basic block, and it is complete** but for
  a skipped value that can panic -
  pure subtrees keyed by `describe()`; value-stability = reads no reassigned name; a store
  through index/field/swizzle destabilizes its base; an unrecognized node fails closed as
  mutable-reading. Uniform duplicates route to the preshader.
- **The copy-prop/CSE walks stay O(size)** - one name-to-statement index, one structural
  walk. A `string` materialized per `ExprVar` in a visitor callback breaks that: each
  `describe()` allocates a string that lives to the end of the pass, so the walk goes
  quadratic in heap bytes, not only in time.
- **`MutCollect` is what CSE trusts to say whether a name is stable, so it counts every
  store spelling, not the one the lowering emits.** CSE treats a name outside its set as
  constant for the whole block; a missed store is a shared subexpression across a mutation.
  Copies are only the visible half - `<-` also zeroes its SOURCE, `:=` lowers to a
  `builtin`clone`(dst, src)` CALL rather than an `ExprClone`, `++`/`+=` are their own
  nodes, and a by-reference
  argument writes with no assignment node anywhere. Hence the argument arm keys on the
  callee's parameter type (non-const and `ref` or a ref type), not on a node kind.
- **`delete` on a container of `ExpressionPtr` frees the BUFFER, never the nodes** -
  `delete array<T?>` frees the pointees only for das-heap `T`, and `Expression` is a
  handled C++ type whose instances are not heap chunks at all (the
  measurement: an `array<S?>` of das structs returns its pointees to `heap_bytes_allocated`,
  an `array<ExpressionPtr>` returns only the buffer and the nodes surface in the exit GC
  report). That is why `make_float_ctor`'s const-fold early return may leave its lanes
  un-consumed while the ctor path `emplace`s them away, why every `unsafe { delete args }`
  after it is sound over borrowed tree nodes, and why a struct field holding a borrowed
  node needs no `@do_not_delete`. Node lifetime belongs to the AST GC: a lane the const
  fold drops is unreachable and collected at the enclosing `ast_gc_guard`.
- **The whitelist admits value-returning primitives only.** An expression
  statement is dropped once the calls inside it are lifted, which is correct exactly while every
  surviving call is pure - so `lift_expr` refuses a whitelisted call that writes through a
  by-reference argument (`sincos`) rather than let the drop delete the store. Predicating such a
  write would need per-out-param temps the lowering does not own.
- **`[flatten]` inlines a listed function that has a body** (`inlineListed`): its list names
  builtins, and a program's own `saturate` is not one of them. A backend's list names its own
  helpers, which have bodies, so `flatten_function` keeps a listed call unless told otherwise.
- **No statement leaves the twin silently.** `try`, `goto`, a `finally` section and an `invoke`
  have no branchless form, so the lowering refuses them, and a kind of statement `lower_stmt`
  has no arm for too. The checks leave by design: a shader cannot stop at an `assert` or a
  `verify`, and the compiler has already applied an `assume`, a `static_assert` and a
  `concept_assert`. The condition of a `verify` that may write is still lowered, as any value
  is. A whitelisted call that returns nothing can only write, and is refused. The body of an
  `unsafe` block is lowered like a plain block: its statements leave the block, so
  `marked_safe` marks each expression on its own.

## shader_block_layout

- **Two rails, deliberately separate** - the LAYOUT rail admits int64/uint64 as block
  members (`compute_block_layout` special-cases them) while the ARITHMETIC rail rejects
  64-bit INT (`arith_width_ok` allows width 64 only for floats); `cpu_only_lattice_width`
  keys both emitters' fail-closed diagnostic.

## shader_lingua_franca {#shader-lingua-franca}

- **Every symbol is either an exact CPU mirror of its GPU semantics or a `[sideeffects]`
  dummy every rail lowers by name** - the dummies return zero on the host, so a CPU replay
  reproduces GPU semantics only for the real-bodied set. Unsigned overloads never fold into
  signed twins (glslang picks the unsigned opcode).
- **A width-variant of a lowered-by-name symbol is one more overload here, never an emitter
  arm.** `unpack8` carries `int16 -> byte2` and `uint16 -> ubyte2` beside the 32-bit pair; every
  overload is the same `reinterpret` on the host and the same single `OpBitcast` on the SPIR-V
  rail, so the emitter matches the name and reads the width off the operand type.
- **`atomicAdd` (int and uint) returns the OLD value on every rail**: the CPU body adds and
  returns what the element held, the SPIR-V rail lowers it to `OpAtomicIAdd` and the MSL rail
  to a relaxed `atomic_fetch_add_explicit` - both return the old value; a kernel that reads the
  return (a compaction slot) computes the same on a CPU run, and `tests/metal/test_metal_simd.das`
  holds the returned values on both halves.

## Color output boundaries {#color-output-boundaries}

`tone_reinhard` and `tone_aces_fit` take exposed scene-linear Rec.709 RGB and
return display-linear Rec.709 RGB. Their tutorial consumers own presentation:

- `tone_aces_fit` and `composite_fs` in `tutorials/opengl/11_hdr/11_hdr.das`
  and `tutorials/opengl/12_gltf/12_gltf.das` agree that composition applies the
  approximate 2.2 display transfer after the shared operator.
- `tone_aces_fit` and `hdr_composite_fs` in
  `modules/dasVulkan/tutorials/11_hdr/hdr_tut_shaders.das` agree that composition
  writes linear values. `render_hdr_frame` in the sibling `hdr_tut.das` performs the
  sRGB readback conversion through its destination format; the window blit also
  targets an sRGB attachment.
- `tone_reinhard` and `sdf_main` in
  `modules/dasVulkan/tutorials/03_sdf/sdf_tut_shaders.das` agree that the storage
  image receives linear values. The sibling `render_sdf_frame` readback uses an sRGB
  intermediate image.
- `tone_reinhard` and `fs_main` in `tutorials/opengl/03_sdf/03_sdf.das` agree on
  the existing direct mapped output: that tutorial has no additional shader
  transfer step. Sharing the curve does not change its presentation convention.

The operator/consumer boundaries have no default-suite end-to-end display check.
The shared source does not make the OpenGL and Vulkan presentation targets equivalent.

## Kernel class retirement {#kernel-class-retirement}

- **A kernel class is a template once the shader of its last kernel exists.** A `[spirv_kernel]`,
  `[cuda_kernel]` or `[metal_kernel]` class is the emitter's input: after emission no compiled
  code reads its methods. `retire_kernel_class` (`shader_emit_common.das`), which each
  annotation's `fixup` calls after it fills the kernel's shader global, marks the class, its own
  methods, its constructors, its finalizers and the same-module generic instances those methods
  stamped over it as templates. Every later stage of the compile skips a template - the optimizer,
  the stack allocation, the module cache's code, the JIT - so a module of kernel classes compiles
  in the time its emission takes.
- **A class retires with its last kernel.** `fixup` runs once a kernel and never on a template
  function, so a class retired at its first kernel would leave its other kernels' shaders empty.
  A kernel is pending while the global its shader lands in holds nothing or is missing; each
  annotation names that global for the rail, and a name the rail cannot find keeps the class.
  A class whose kernels belong to two emitters is kept: one emitter's rail cannot tell when the
  other's shaders exist.
- **A same-module ancestor that owns no kernel retires with the last class derived from it.** While
  a class of the module that is not a template derives from the ancestor - a kernel class still
  to retire, or a class compiled code builds on - the ancestor stays. An ancestor that owns
  kernels retires at its own last one, the walk passes over it once it has, and a base class in
  another module is that module's. The
  bodies stay: a derived class's kernel emits after its ancestor retired and reads the ancestor's
  methods.
- **Compiled code that uses a retired class does not compile.** Its constructor is a template,
  and a compiled function or global that uses a template function is error 30903 at the module's
  last use marking (`reportTemplateFunctionUse`, `src/ast/ast_parse.cpp`) - the call has no
  target. A compiled function or global whose type names the class is error 30241 there, as the
  retired class itself is in another module. A generic instance whose signature names a template
  structure, or that uses a template function, is a template itself by then: it was stamped for
  a retired class or one of its retired ancestors, and only a function written in the module
  can be the error.
- **Code that runs a kernel's body on the CPU stamps the body's template without a kernel.** A
  class with no kernel annotation never retires, so a CPU reference of a kernel is a second
  stamp of the same class template, the kernel left off. A module whose own kernel classes run
  on the CPU, a test fixture that declares the classes it checks, says
  `options _keep_kernel_classes = true`, which keeps every class the module declares.

## fp4_cvt

- **PTX mirror pair**: `f32_to_e2m1`, `e2m1_to_f16`, `f32_to_ue4m3` and `e4m3_to_f16` <-> the instructions
  `modules/dasCUDA/cuda/cuda_emit.das` writes for `cvt_e2m1x2` (`cvt.rn.satfinite.e2m1x2.f32`),
  `cvt_e2m1x2_f16x2` (`cvt.rn.f16x2.e2m1x2`), `cvt_ue4m3` (`cvt.rn.satfinite.e4m3x2.f32` over
  max(x, 0)) and `cvt_e4m3x2_f16x2` (`cvt.rn.f16x2.e4m3x2`), whose CPU forms in `modules/dasCUDA/cuda/cuda_intrinsics.das` are these bodies. Only
  `test_intrin_fp4_gpu` (`tests/cuda/test_cuda_oracle.das`) compares the two sides, and it skips
  without an sm_120a device.
