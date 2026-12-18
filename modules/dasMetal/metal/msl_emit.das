options gen2
options indenting = 4
options stack = 8388608
options _cyclomatic_complexity = 0   // MSL emitter: exact-type is-ladders over the AST node classes — one arm per construct, and the census gate wants them all in one place
options _function_length = 0         // same ladders, measured by line

// MSL text emitter (Phase-4 subset: full scalar/vector arithmetic incl. the 16/8-bit lattice,
// comparisons, logical, control flow, threadgroup memory + barriers + simdgroup intrinsics,
// ctor/convert/saturating-narrow calls). generate_msl lowers one [metal_kernel] class method to a
// Metal compute kernel: @ssbo class members become device-pointer parameters (const when no
// statement writes them), @uniform members become constant-address-space reference parameters,
// @workgroup members become threadgroup declarations at the top of the kernel body, referenced
// builtin globals become attributed parameters, the body lowers by manual recursion. 3-lane
// buffer/uniform elements take MSL's packed_T3 spelling (das packs tightly; unified memory means
// the das array IS the buffer) — loads wrap in the plain-type ctor, stores must assign the whole
// element. Method calls FLATTEN: each (devirtualized) body splices inline at its call site, and a
// plain (unannotated) member becomes a kernel-entry thread-local every spliced body sees — the
// loop-carried rider state (carried pointer walks) a member-function emission cannot express.
// Every construct records a census kind at its emit site (gate B: the union across all
// test fixtures must equal declared_msl_census, both directions — text has no disassembler, so the
// census IS the emitter's coverage proxy).

module msl_emit shared public

require msl_types
require daslib/ast
require daslib/ast_boost
require daslib/rtti
require daslib/shader_emit_common
require daslib/strings_boost
require strings
require math
require daslib/cmp

struct public MslEmitConfig {
    kernel_name : string    // "" -> the method name (class-prefix stripped)
    max_threads : int       // > 0: the entry's [[max_total_threads_per_threadgroup(N)]]; 0 none
    float_a_ok : bool       // licenses a FLOAT A operand in tmm2d forms (the deliberate f32-X
                            // fallback stamps) — unlicensed float A is a compile error: the half
                            // twin is measured 8-11% faster per GEMM (matmul2d native half path)
}

struct private MslMember {
    msl_name : string
    elem : string           // layout-bearing spelling (packed_T3 for 3-lane buffer/uniform elements)
    value_elem : string     // plain value spelling — wraps packed loads back into operable form
    binding : int
    written : bool
    uniform : bool
    workgroup : bool
    packed : bool           // elem != value_elem: 3-lane element behind a packed_T3 param
    ustruct : bool          // @uniform STRUCT (kargs): one bound value holding many scalars
    wg_dim : int            // @workgroup/state fixed-array count; -1 = scalar/vector
    wg_bytes : uint64       // @workgroup member's MSL byte size (whole member)
    wg_off : uint64         // @workgroup member's offset inside the dynamic shmem buffer
    state : bool            // plain member: kernel-entry thread-local (flatten scope splicing)
    sptr : bool             // pointer-typed state — carried-pointer rider state
    sptr_space : string     // pointer state: address space resolved from its assignment sites
    sptr_const : bool       // pointer state: pointee const (the das `T const?` position)
    sptr_root : string      // pointer state: the ONE member buffer it points into
    init_text : string      // scalar/vector state: constant initializer text; "" = zero-init
}

// one discovered user function (Phase 0: free functions lower 1:1 as plain MSL functions;
// class methods never emit as functions — their bodies SPLICE inline at each call site, so a
// method's UserFn entry is scan bookkeeping only: recursion detection + the write-set walk)
struct private UserFn {
    @do_not_delete fn : FunctionPtr             // gc_node-owned AST — never finalized from here
    name : string
    is_method : bool            // spliced inline — no emitted function text
    builtins : table<string>    // gl_* this fn's OWN body reads (hidden trailing params; spliced methods read entry params)
    calls : array<int>          // ufn indices this fn's body calls (transitive builtin closure)
    proto : string
    text : string
}

struct private MslCtx {
    errors : array<string>
    float_a_ok : bool       // MslEmitConfig.float_a_ok, threaded for the tmm2d emit sites
    census : table<string>
    members : table<string; MslMember>          // das field name -> lowering
    builtins_used : table<string>               // referenced builtin globals (gl_*)
    renames : table<string; string>             // das identifier -> MSL-safe identifier
    ptrs : table<string; string>                // pointer local (addr(member[..])) -> its member (das names)
    ptr_space : table<string; string>           // pointer local/param -> "device" | "threadgroup" (call-site check)
    // @uniform struct name -> its MSL definition (preamble)
    arg_structs : table<string; string>
    helpers : table<string>                     // preamble helper functions referenced by lowered calls
    gen_helpers : table<string; string>         // GENERATED preamble helpers (tensor ops): mangled name -> text
    const_tables : table<string; string>        // hoisted program-scope constant arrays: MSL name -> definition text
    scan_ptrs : table<string; string>           // scan-time pointer local -> member (write-set resolution)
    tg_accs : table<string; string>             // staged-GEMM acc local -> "m|n|sgs|kk|at" (decl suppressed on GPU)
    mpp_used : bool                             // a tile_tg/rowscale-only kernel still needs the MPP include
    self_name : string
    user_fn_index : table<string; int>          // user_fn_key -> user_fns index
    user_fns : array<UserFn>
    scan_stack : array<string>                  // discovery stack — recursion is a compile error
    // ufn being scanned/emitted; -1 = the kernel itself
    cur_user_fn : int = -1
    fn_depth : int                              // > 0 while emitting a user function body
    @do_not_delete kcls : StructurePtr          // the CONCRETE kernel class (devirtualization table)
    tail_ok : bool = true                       // current statement is in kernel tail position (splice return gate)
    splice_depth : int                          // > 0 while emitting a spliced method body
    splice_seq : int                            // per-kernel counter naming hoisted binds / renamed locals
    splice_forbidden : table<string>            // single-identifier substituted arg texts of the CURRENT splice
}

// MSL reserves the C++14 keyword set plus its own address-space/type keywords; colliding
// identifiers get a trailing underscore
let private MSL_RESERVED : table<string> <- {
    "kernel", "device", "constant", "thread", "threadgroup", "vertex", "fragment",
    "half", "short", "char", "uchar", "ushort", "auto", "template", "typename",
    "using", "namespace", "constexpr", "new", "delete", "this", "class", "struct",
    "union", "signed", "unsigned", "void", "atomic_int", "atomic_uint"
}

def private msl_safe_name(name : string) : string => shader_safe_name(MSL_RESERVED, name)

// ===== builtin globals (name-keyed, mirroring spirv_emit's classifier) =====

def private builtin_msl_info(name : string) : tuple<ok : bool; mslType : string; attr : string> {
    if (name == "gl_GlobalInvocationID") {
        return (ok = true, mslType = "uint3", attr = "thread_position_in_grid")
    } elif (name == "gl_LocalInvocationID") {
        return (ok = true, mslType = "uint3", attr = "thread_position_in_threadgroup")
    } elif (name == "gl_WorkGroupID") {
        return (ok = true, mslType = "uint3", attr = "threadgroup_position_in_grid")
    } elif (name == "gl_NumWorkGroups") {
        return (ok = true, mslType = "uint3", attr = "threadgroups_per_grid")
    } elif (name == "gl_WorkGroupSize") {
        return (ok = true, mslType = "uint3", attr = "threads_per_threadgroup")
    } elif (name == "gl_LocalInvocationIndex") {
        return (ok = true, mslType = "uint", attr = "thread_index_in_threadgroup")
    } elif (name == "gl_SubgroupInvocationID") {
        return (ok = true, mslType = "uint", attr = "thread_index_in_simdgroup")
    } elif (name == "gl_SubgroupSize") {
        return (ok = true, mslType = "uint", attr = "threads_per_simdgroup")
    } elif (name == "gl_NumSubgroups") {
        return (ok = true, mslType = "uint", attr = "simdgroups_per_threadgroup")
    } elif (name == "gl_SubgroupID") {
        return (ok = true, mslType = "uint", attr = "simdgroup_index_in_threadgroup")
    }
    return (ok = false, mslType = "", attr = "")
}

// ===== member + builtin scans =====

def private scan_members(var ctx : MslCtx; fn : FunctionPtr) {
    for (fld in fn.classParent.fields) {
        if ((fld.name == "__rtti" || fld.name == "__finalize") ||
                (fld._type != null && (fld._type.baseType == Type.tFunction || fld._type.baseType == Type.tLambda))) {
            continue
        }
        var isSsbo = false
        var isUniform = false
        var isWorkgroup = false
        var binding = -1
        var setIdx = 0
        for (annDecl in fld.annotation) {
            if (annDecl.name == "ssbo") {
                isSsbo = true
            } elif (annDecl.name == "uniform") {
                isUniform = true
            } elif (annDecl.name == "workgroup") {
                isWorkgroup = true
            } elif (annDecl.name == "binding" && annDecl.basicType == Type.tInt) {
                binding = annDecl.iValue
            } elif (annDecl.name == "set" && annDecl.basicType == Type.tInt) {
                setIdx = annDecl.iValue
            }
        }
        if (!isSsbo && !isUniform && !isWorkgroup) {
            // plain member = STATE: a kernel-entry thread-local every spliced method body sees —
            // loop-carried rider state (carried pointer walks) from class-grade source
            if (binding >= 0) {
                shader_error(ctx, fld.at, "state member `{fld.name}` has @binding = {binding} - " +
                    "plain members are thread-locals, not bindable buffers")
                continue
            }
            let sName = string(fld.name)
            if (fld._type != null && fld._type.baseType == Type.tPointer) {
                let spt = fld._type.firstType
                if (spt == null) {
                    shader_error(ctx, fld.at,
                        "pointer member `{fld.name}` is a void pointer - MSL needs an element type")
                    continue
                }
                if (reject_cpu_only_width(ctx, fld.at, spt)) {
                    continue
                }
                let pelem = msl_buffer_elem_name(spt)
                if (empty(pelem) || pelem != msl_type_name(spt)) {
                    shader_error(ctx, fld.at, "pointer member `{fld.name}` pointee type " +
                        "{describe(spt)} has no MSL pointer form")
                    continue
                }
                if (fld.init != null) {
                    // the decl is always `= nullptr`: a pointer's address space (and its root
                    // buffer) resolve from the ASSIGNMENT sites, and there is no kernel-entry
                    // value to point at yet
                    shader_error(ctx, fld.at, "pointer state member `{fld.name}` takes no " +
                        "initializer - bind it inside a method (`{fld.name} = " +
                        "unsafe(addr(buffer[i]))`)")
                    continue
                }
                ctx.renames[sName] = msl_safe_name(sName)
                ctx.members[sName] = MslMember(msl_name = msl_safe_name(sName), elem = pelem, value_elem = pelem,
                    binding = -1, wg_dim = -1, state = true, sptr = true, sptr_const = spt.flags.constant)
                continue
            }
            if (fld._type != null && fld._type.baseType == Type.tFixedArray && fld._type.firstType != null &&
                    fld._type.firstType.baseType != Type.tFixedArray) {
                if (reject_cpu_only_width(ctx, fld.at, fld._type.firstType)) {
                    continue
                }
                let aelem = msl_type_name(fld._type.firstType)
                if (empty(aelem) || fld._type.fixedDim == 0) {
                    shader_error(ctx, fld.at,
                        "state member `{fld.name}` element type has no MSL form")
                    continue
                }
                if (fld.init != null) {
                    shader_error(ctx, fld.at, "state member `{fld.name}` takes no array " +
                        "initializer - das zero-init is the MSL form")
                    continue
                }
                ctx.renames[sName] = msl_safe_name(sName)
                ctx.members[sName] = MslMember(msl_name = msl_safe_name(sName), elem = aelem, value_elem = aelem,
                    binding = -1, wg_dim = fld._type.fixedDim, state = true)
                continue
            }
            if (reject_cpu_only_width(ctx, fld.at, fld._type)) {
                continue
            }
            let selem = fld._type != null ? msl_type_name(fld._type) : ""
            if (empty(selem)) {
                shader_error(ctx, fld.at, "member `{fld.name}` is neither @ssbo, @uniform, " +
                    "@workgroup, nor a state-capable thread-local (scalars, their vectors, T[N], " +
                    "T?); got {fld._type == null ? "?" : describe(fld._type)}")
                continue
            }
            var initText = ""
            if (fld.init != null) {
                var sie = unsafe(reinterpret<ExpressionPtr>(fld.init))
                if (sie is ExprRef2Value) {
                    sie = (sie as ExprRef2Value).subexpr
                }
                if (!(sie is ExprConstInt || sie is ExprConstUInt || sie is ExprConstInt64 ||
                        sie is ExprConstUInt64 || sie is ExprConstFloat ||
                        sie is ExprConstFloat16 || sie is ExprConstBool)) {
                    shader_error(ctx, fld.at, "state member `{fld.name}` initializer must be a " +
                        "scalar constant - complex init belongs in a method")
                    continue
                }
                initText = emit_value(ctx, sie)
            }
            ctx.renames[sName] = msl_safe_name(sName)
            ctx.members[sName] = MslMember(msl_name = msl_safe_name(sName), elem = selem, value_elem = selem,
                binding = -1, wg_dim = -1, state = true, init_text = initText)
            continue
        }
        if ((isSsbo ? 1 : 0) + (isUniform ? 1 : 0) + (isWorkgroup ? 1 : 0) > 1) {
            shader_error(ctx, fld.at,
                "member `{fld.name}` mixes @ssbo/@uniform/@workgroup - pick one")
            continue
        }
        if (setIdx != 0) {
            shader_error(ctx, fld.at, "member `{fld.name}` has @set = {setIdx} - Metal has no " +
                "descriptor sets; only @set = 0 (or none) is allowed")
        }
        if (isWorkgroup) {
            if (binding >= 0) {
                shader_error(ctx, fld.at, "@workgroup member `{fld.name}` has @binding = " +
                    "{binding} - threadgroup memory is not a bindable buffer")
                continue
            }
            var wgElem = ""
            var wgDim = -1
            var wgElemBytes = 0ul
            if (fld._type != null && fld._type.baseType == Type.tFixedArray && fld._type.firstType != null &&
                    fld._type.firstType.baseType != Type.tFixedArray) {
                if (reject_cpu_only_width(ctx, fld.at, fld._type.firstType)) {
                    continue
                }
                wgElem = msl_type_name(fld._type.firstType)
                wgElemBytes = msl_tg_elem_bytes(fld._type.firstType)
                wgDim = fld._type.fixedDim
            } else {
                if (reject_cpu_only_width(ctx, fld.at, fld._type)) {
                    continue
                }
                wgElem = msl_type_name(fld._type)
                wgElemBytes = msl_tg_elem_bytes(fld._type)
            }
            if (empty(wgElem) || (wgDim == 0)) {
                shader_error(ctx, fld.at, "@workgroup member `{fld.name}` must be a scalar, " +
                    "vector, or single-dimension fixed array of those (e.g. uint[64]); got " +
                    "{fld._type == null ? "?" : describe(fld._type)}")
                continue
            }
            let wgName = string(fld.name)
            ctx.renames[wgName] = msl_safe_name(wgName)
            ctx.members[wgName] = MslMember(msl_name = msl_safe_name(wgName), elem = wgElem, value_elem = wgElem,
                binding = -1, written = false, uniform = false, workgroup = true, packed = false, wg_dim = wgDim,
                wg_bytes = wgElemBytes * uint64(wgDim > 0 ? wgDim : 1))
            continue
        }
        if (binding < 0) {
            shader_error(ctx, fld.at, "member `{fld.name}` has no @binding - every buffer needs " +
                "an explicit [[buffer(N)]] index")
            continue
        }
        var elem = ""
        var valueElem = ""
        var isUstruct = false
        if (isSsbo) {
            if (fld._type == null || fld._type.baseType != Type.tArray) {
                shader_error(ctx, fld.at, "@ssbo member `{fld.name}` must be array<T>; got " +
                    "{fld._type == null ? "?" : describe(fld._type)}")
                continue
            }
            if (reject_cpu_only_width(ctx, fld.at, fld._type.firstType)) {
                continue
            }
            elem = msl_buffer_elem_name(fld._type.firstType)
            valueElem = msl_type_name(fld._type.firstType)
            if (empty(elem)) {
                shader_error(ctx, fld.at, "@ssbo member `{fld.name}` element type " +
                    "{describe(fld._type.firstType)} has no MSL form (int/uint/float scalars, " +
                    "the 16/8-bit lattice, their 2/3/4 vectors, int64/uint64)")
                continue
            }
        } elif (fld._type != null && fld._type.baseType == Type.tStructure) {
            // the kargs form: ONE bound value carrying many scalars, so a kernel with a dozen
            // uniforms costs one bind instead of a dozen
            elem = scalar_args_struct(ctx, fld._type.structType, fld.at, MSL_RESERVED,
                "@uniform", "MSL", "struct") $(t) => msl_type_name(t)
            if (empty(elem)) {
                continue
            }
            valueElem = elem
            isUstruct = true
        } else {
            if (fld._type != null && fld._type.baseType == Type.tArray) {
                shader_error(ctx, fld.at, "@uniform member `{fld.name}` must be a scalar, " +
                    "vector, or a struct of 4-byte scalars - array members are @ssbo buffers")
                continue
            }
            if (reject_cpu_only_width(ctx, fld.at, fld._type)) {
                continue
            }
            elem = msl_buffer_elem_name(fld._type)
            valueElem = msl_type_name(fld._type)
            if (empty(elem)) {
                shader_error(ctx, fld.at, "@uniform member `{fld.name}` type " +
                    "{fld._type == null ? "?" : describe(fld._type)} has no MSL form " +
                    "(int/uint/float scalars, the 16/8-bit lattice, their 2/3/4 vectors, " +
                    "int64/uint64)")
                continue
            }
        }
        let fldName = string(fld.name)
        for (existing, m in keys(ctx.members), values(ctx.members)) {
            if (m.binding == binding) {
                shader_error(ctx, fld.at, "members `{existing}` and `{fldName}` share @binding = " +
                    "{binding} - bindings must be unique within a kernel class")
            }
        }
        ctx.renames[fldName] = msl_safe_name(fldName)
        ctx.members[fldName] = MslMember(msl_name = msl_safe_name(fldName), elem = elem, value_elem = valueElem,
            binding = binding, written = false, uniform = isUniform, workgroup = false,
            packed = elem != valueElem, ustruct = isUstruct, wg_dim = -1)
    }
    var ssboCount = 0
    for (m in values(ctx.members)) {
        if (!m.uniform && !m.workgroup && !m.state) {
            ssboCount++
        }
    }
    if (empty(ctx.errors) && ssboCount == 0) {
        shader_error(ctx, fn.at, "kernel class `{fn.classParent.name}` has no @ssbo members - a " +
            "kernel with no buffers cannot observe or produce anything")
    }
}

// Walks an lvalue chain (ExprAt / ExprSwizzle / ExprRef2Value) down to the member ExprField and
// marks that member written; a write to anything else is reported by the emit pass, not here.
def private mark_write_target(var ctx : MslCtx; e : Expression?) {
    if (e == null) {
        return
    }
    if (e is ExprRef2Value) {
        mark_write_target(ctx, (e as ExprRef2Value).subexpr)
    } elif (e is ExprRef2Ptr) {   // `addr(member[i])` handed to a writable pointer parameter
        mark_write_target(ctx, (e as ExprRef2Ptr).subexpr)
    } elif (e is ExprCall && call_base_name("{(e as ExprCall).name}") == "i_das_ptr_add") {
        mark_write_target(ctx, (e as ExprCall).arguments[0])
    } elif (e is ExprAt) {
        mark_write_target(ctx, (e as ExprAt).subexpr)
    } elif (e is ExprSwizzle) {
        mark_write_target(ctx, (e as ExprSwizzle).value)
    } elif (e is ExprField) {
        let name = string((e as ExprField).name)
        if (key_exists(ctx.members, name)) {
            ctx.members[name].written = true
        }
    } elif (e is ExprVar) {
        // a pointer local (`var p = unsafe(addr(member[..]))`) writes through to its member
        let pn = string((e as ExprVar).name)
        if (key_exists(ctx.scan_ptrs, pn)) {
            let mem = ctx.scan_ptrs[pn]
            if (key_exists(ctx.members, mem)) {
                ctx.members[mem].written = true
            }
        }
    }
}

// A pointer STATE member's address space + root buffer resolve from what its assignments point
// into: `addr(member[..])` roots at member, `p + n` self-advances, a pointer local or another
// pointer member forwards its root. Returns the root's das member name, "" when unresolved.
def private state_ptr_root(var ctx : MslCtx; e : Expression?) : string {
    if (e == null) {
        return ""
    }
    if (e is ExprRef2Value) {
        return state_ptr_root(ctx, (e as ExprRef2Value).subexpr)
    }
    if (e is ExprCast) {
        return state_ptr_root(ctx, (e as ExprCast).subexpr)
    }
    if (e is ExprRef2Ptr && (e as ExprRef2Ptr).subexpr is ExprAt) {
        return member_lookup(ctx, ((e as ExprRef2Ptr).subexpr as ExprAt).subexpr)
    }
    if (e is ExprCall && call_base_name("{(e as ExprCall).name}") == "i_das_ptr_add") {
        return state_ptr_root(ctx, (e as ExprCall).arguments[0])
    }
    if (e is ExprField) {
        let mem = member_lookup(ctx, e)
        if (!empty(mem) && ctx.members[mem].sptr) {
            return ctx.members[mem].sptr_root       // another pointer member forwards its root
        }
        return mem
    }
    if (e is ExprVar) {
        return ctx.scan_ptrs?[string((e as ExprVar).name)] ?? ""
    }
    return ""
}

// Assignment INTO a pointer state member: bank space + root. ONE root buffer per pointer
// member; a mutable-pointee pointer marks its root written outright (no deref tracking —
// taking a writable pointer into a buffer IS the write declaration).
def private scan_state_ptr_assign(var ctx : MslCtx; left, right : Expression?) {
    let mem = member_lookup(ctx, left)
    if (empty(mem) || !ctx.members[mem].sptr) {
        return
    }
    let root = state_ptr_root(ctx, right)
    // "" = a self-advance seen before the binding site, or an unresolvable shape — the decl
    // pass errors on a member whose space never resolves, so staying quiet here is safe
    if (empty(root) || !key_exists(ctx.members, root)) {
        return
    }
    let rootIsState = ctx.members?[root]?.state ?? false
    let rootIsUniform = ctx.members?[root]?.uniform ?? false
    if (rootIsState || rootIsUniform) {
        return
    }
    let prevRoot = ctx.members?[mem]?.sptr_root ?? ""
    if (!empty(prevRoot) && prevRoot != root) {
        shader_error(ctx, left.at, "pointer member `{mem}` is assigned from both `{prevRoot}` " +
            "and `{root}` - one root buffer per pointer member")
        return
    }
    let rootWg = ctx.members?[root]?.workgroup ?? false
    let memConst = ctx.members?[mem]?.sptr_const ?? true
    ctx.members[mem].sptr_root = root
    ctx.members[mem].sptr_space = rootWg ? "threadgroup" : "device"
    if (!memConst) {
        ctx.members[root].written = true
    }
}

// Pre-scan pass over the body: collects the member write-set (drives device vs device const) and
// the referenced builtin set (drives the attributed parameters). Unhandled node classes are
// reported by the emit pass — this scan stays permissive.
// every das-coded name the emit ladders own — discovery must never lower these as user
// functions (their CPU stub bodies are not MSL); C++ builtIns and ctor spellings need no
// entry (the builtIn flag and the reserved type names already exclude them)
let private MSL_LADDER_OWNED : table<string> <- {
    "barrier", "memoryBarrierShared", "memoryBarrierBuffer", "simdgroup_barrier",
    "simdgroup_load", "simdgroup_store",
    "tg_store_half4", "tg_store_float4", "simdgroup_multiply", "simdgroup_multiply_accumulate",
    "sgmat_to_half", "sgmma_q8_blk2",
    "make_filled_simdgroup_float8x8", "make_filled_simdgroup_half8x8",
    "simd_sum", "simd_max", "simd_shuffle", "simd_shuffle_up", "simd_shuffle_down", "simd_shuffle_xor",
    "sdot4", "usdot4", "i_das_ptr_add",
    "tmm2d_f32_bf16_f32", "tmm2d_f16w_f32", "tmm2d_q8_f32", "tmm2d_q8_f16s", "tmm2d_q8b_f32", "tmm2d_q8u_f32",
    "tmm2d_tg_begin", "tmm2d_tg_step", "tmm2d_tg_store", "tmm2d_tg_store_bias", "tmm2d_tg_store_half",
    "tmm2d_tg_begin_deva", "tmm2d_tg_step_deva", "tmm2d_tile_tg", "tmm2d_tg_rowscale",
    "tmm2d_tg_begin_nt", "tmm2d_tg_step_nt", "tmm2d_tg_begin_devant", "tmm2d_tg_step_devant",
    "tmm2d_tg_begin_devab", "tmm2d_tg_step_devab", "tmm2d_tg_begin_devabnt", "tmm2d_tg_step_devabnt",
    "tmm2d_rx_begin", "tmm2d_rx_begin_i8", "tmm2d_rx_left", "tmm2d_rx_left2", "tmm2d_rx_left4",
    "tmm2d_rx_run", "tmm2d_rx_dest", "tmm2d_rx_dest_valid", "tmm2d_rx_left_count",
    "tmm2d_rx_dest_count", "tmm2d_rxp_begin", "tmm2d_rxp_begin_nt", "tmm2d_rxp_begin_tg",
    "tmm2d_rxp_begin_tg_nt", "tmm2d_rxp_run",
    "tmm2d_dt_begin", "tmm2d_dt_run", "tmm2d_rr_begin", "tmm2d_rr_right4", "tmm2d_rr_dest_put",
    "tmm2d_rr_run", "tg_copy_half8", "arena_step",
    "ushort_bits_to_half", "unpackHalf2x16", "unpack8",
    "uint_bits_to_float", "int_bits_to_float", "float_bits_to_uint", "float_bits_to_int",
    "atomicAdd"
}

// A call the builtin ladder does NOT own: everything emit_call_value handles is either a
// C++ builtIn (math, ctors, i_das_ptr_add), a ladder-owned das name, or lives in the marker
// modules (metal_builtins, shader_lingua_franca — checked through fromGeneric, since generic
// INSTANCES belong to the instantiating module) — anything else is the user's, and lowers 1:1
def private is_user_fn(fn : FunctionPtr) : bool {
    if (fn == null || fn.flags.builtIn || key_exists(MSL_LADDER_OWNED, call_base_name("{fn.name}"))) {
        return false
    }
    let origin = fn.fromGeneric != null ? fn.fromGeneric : fn
    let mname = origin._module != null ? string(origin._module.name) : ""
    return mname != "metal_builtins" && mname != "shader_lingua_franca"
}

def private discover_user_fn(var ctx : MslCtx; fn : FunctionPtr; at : LineInfo) : int {
    let key = user_fn_key(fn)
    let bn = call_base_name("{fn.name}")
    // the stack check comes FIRST: a function registers before its body scans, so a
    // recursive self-call would otherwise hit the fast path and lower silently
    for (s in ctx.scan_stack) {
        if (s == key) {
            shader_error(ctx, at, "function `{bn}` is recursive - MSL forbids recursion")
            return -1
        }
    }
    if (key_exists(ctx.user_fn_index, key)) {
        return ctx.user_fn_index[key]
    }
    if (fn.body == null) {
        shader_error(ctx, at, "function `{bn}` has no body to lower")
        return -1
    }
    let idx = length(ctx.user_fns)
    ctx.user_fn_index[key] = idx
    ctx.user_fns |> emplace <| UserFn(fn = unsafe(reinterpret<FunctionPtr>(fn)),
        name = unique_fn_name(ctx, MSL_RESERVED, bn))
    ctx.scan_stack |> push(key)
    let prev = ctx.cur_user_fn
    ctx.cur_user_fn = idx
    scan_body(ctx, fn.body)
    ctx.cur_user_fn = prev
    ctx.scan_stack |> pop()
    return idx
}

// Devirtualization: the concrete kernel class's method-field init IS the dispatch table — a
// kernel object is the one exact instance self ever names, so the field init (inherited or
// overriding) resolves every method call statically, matching the CPU vtable result.
def private resolve_method(var ctx : MslCtx; mname : string; at : LineInfo) : FunctionPtr {
    for (fld in ctx.kcls.fields) {
        if (fld.name == mname) {
            // an override's init casts the function address to the base field's signature —
            // peel value/cast wrappers down to the address
            var ie = fld.init
            while (ie != null) {
                if (ie is ExprRef2Value) {
                    ie = (ie as ExprRef2Value).subexpr
                } elif (ie is ExprCast) {
                    ie = (ie as ExprCast).subexpr
                } else {
                    break
                }
            }
            let ea = ie ?as ExprAddr
            if (ea != null && ea.func != null) {
                return unsafe(reinterpret<FunctionPtr>(ea.func))
            }
            shader_error(ctx, at, "method `{mname}` of `{ctx.kcls.name}` has no resolvable body " +
                "(abstract, or its field is not a plain method)")
            return null
        }
    }
    shader_error(ctx, at, "method `{mname}` is not a member of `{ctx.kcls.name}`")
    return null
}

def private discover_method(var ctx : MslCtx; mfn : FunctionPtr; mname : string; at : LineInfo) : int {
    let key = user_fn_key(mfn)
    for (s in ctx.scan_stack) {
        if (s == key) {
            shader_error(ctx, at, "method `{mname}` is recursive - MSL forbids recursion")
            return -1
        }
    }
    if (key_exists(ctx.user_fn_index, key)) {
        return ctx.user_fn_index[key]
    }
    if (mfn.body == null) {
        shader_error(ctx, at, "method `{mname}` has no body to lower")
        return -1
    }
    let idx = length(ctx.user_fns)
    ctx.user_fn_index[key] = idx
    ctx.user_fns |> emplace <| UserFn(fn = unsafe(reinterpret<FunctionPtr>(mfn)),
        name = unique_fn_name(ctx, MSL_RESERVED, mname), is_method = true)
    ctx.scan_stack |> push(key)
    let prev = ctx.cur_user_fn
    let prev_self = ctx.self_name
    ctx.cur_user_fn = idx
    ctx.self_name = !empty(mfn.arguments) ? string(mfn.arguments[0].name) : ""
    scan_body(ctx, mfn.body)
    ctx.self_name = prev_self
    ctx.cur_user_fn = prev
    ctx.scan_stack |> pop()
    return idx
}

//! the method a self call reaches, through the kernel class's own
//! table; a direct call naming another function - a base class's
//! method the class overrides - is refused
def private resolve_self_call(var ctx : MslCtx; sc : SelfCall; at : LineInfo) : FunctionPtr {
    var mfn = resolve_method(ctx, sc.mname, at)
    return mfn if (self_call_reaches(sc, mfn))
    let whose = "a kernel calls its own class's `{sc.mname}`"
    shader_error(ctx, at, "call `{sc.direct.name}` {SELF_CALL_BASE_REFUSAL} - {whose}")
    var none : FunctionPtr
    return none
}

//! the scan of a self call: the method discovered through the kernel
//! class's own table, its written parameters' arguments marked
//! written
def private scan_self_call(var ctx : MslCtx; call : ExprLooksLikeCall?; sc : SelfCall) {
    let mfn = resolve_self_call(ctx, sc, call.at)
    return if (mfn == null)
    let ui = discover_method(ctx, mfn, sc.mname, call.at)
    return if (ui < 0)
    if (ctx.cur_user_fn >= 0) {
        ctx.user_fns[ctx.cur_user_fn].calls |> push(ui)
    }
    // the method's parameters start past its self
    let np = min(length(call.arguments) - sc.base, length(mfn.arguments) - 1)
    for (i in range(np)) {
        if (param_is_written(mfn.arguments[i + 1]._type)) {
            mark_write_target(ctx, call.arguments[i + sc.base])
        }
    }
}

// a member passed to a callee's writable (non-const) array param is a write to that member
def private mark_call_arg_writes(var ctx : MslCtx; fn : FunctionPtr; ec : ExprCall?) {
    let na = length(ec.arguments)
    let np = length(fn.arguments)
    for (i in range(min(na, np))) {
        if (param_is_written(fn.arguments[i]._type)) {
            mark_write_target(ctx, ec.arguments[i])
        }
    }
}

def private scan_body(var ctx : MslCtx; e : Expression?) {
    if (e == null) {
        return
    }
    if (e is ExprRef2Value) {
        scan_body(ctx, (e as ExprRef2Value).subexpr)
    } elif (e is ExprBlock) {
        for (s in (e as ExprBlock).list) {
            scan_body(ctx, s)
        }
    } elif (e is ExprWith) {
        scan_body(ctx, (e as ExprWith).body)
    } elif (e is ExprLet) {
        for (v in (e as ExprLet).variables) {
            if (v.init != null && v.init is ExprRef2Ptr && (v.init as ExprRef2Ptr).subexpr is ExprAt) {
                let pat = (v.init as ExprRef2Ptr).subexpr as ExprAt
                if (pat.subexpr is ExprField) {
                    ctx.scan_ptrs[string(v.name)] = string((pat.subexpr as ExprField).name)
                }
            }
            scan_body(ctx, v.init)
        }
    } elif (e is ExprCopy) {
        scan_state_ptr_assign(ctx, (e as ExprCopy).left, (e as ExprCopy).right)
        mark_write_target(ctx, (e as ExprCopy).left)
        scan_body(ctx, (e as ExprCopy).left)
        scan_body(ctx, (e as ExprCopy).right)
    } elif (e is ExprOp2) {
        let o2 = e as ExprOp2
        if (o2._type != null && o2._type.baseType == Type.tVoid) {   // compound assignment writes its left side
            mark_write_target(ctx, o2.left)
        }
        scan_body(ctx, o2.left)
        scan_body(ctx, o2.right)
    } elif (e is ExprOp1) {
        let o1 = e as ExprOp1
        let op = string(o1.op)
        if (op == "++" || op == "--" || op == "+++" || op == "---") {
            mark_write_target(ctx, o1.subexpr)
        }
        scan_body(ctx, o1.subexpr)
    } elif (e is ExprOp3) {
        let o3 = e as ExprOp3
        if (o3.subexpr is ExprConstBool) {
            // compile-time select (stamped @template_constant cond) — untaken arm is dead text,
            // must not register builtins or write marks
            scan_body(ctx, (o3.subexpr as ExprConstBool).value ? o3.left : o3.right)
        } else {
            scan_body(ctx, o3.subexpr)
            scan_body(ctx, o3.left)
            scan_body(ctx, o3.right)
        }
    } elif (e is ExprIfThenElse) {
        scan_body(ctx, (e as ExprIfThenElse).cond)
        scan_body(ctx, (e as ExprIfThenElse).if_true)
        scan_body(ctx, (e as ExprIfThenElse).if_false)
    } elif (e is ExprWhile) {
        scan_body(ctx, (e as ExprWhile).cond)
        scan_body(ctx, (e as ExprWhile).body)
    } elif (e is ExprFor) {
        for (src in (e as ExprFor).sources) {
            scan_body(ctx, src)
        }
        scan_body(ctx, (e as ExprFor).body)
    } elif (e is ExprCall && self_call_of(ctx, e).base >= 0) {
        let ecm = e as ExprCall
        scan_self_call(ctx, unsafe(reinterpret<ExprLooksLikeCall?>(ecm)), self_call_of(ctx, e))
        for (i in range(1, length(ecm.arguments))) {
            scan_body(ctx, ecm.arguments[i])
        }
    } elif (e is ExprCall) {
        let ecs = e as ExprCall
        // simdgroup_store writes through its buffer argument — without this the write-set scan
        // would lower the parameter `device const`
        let scn = call_base_name("{ecs.name}")
        if (scn == "simdgroup_store" && length(ecs.arguments) == 4) {
            mark_write_target(ctx, ecs.arguments[1])
        }
        // the tensor GEMMs write through their C pointer (arg 7 for the 10-arg forms, 11 for q8xq8)
        if (((scn == "tmm2d_f32_bf16_f32" || scn == "tmm2d_f16w_f32") && length(ecs.arguments) == 10)
                || (scn == "tmm2d_q8b_f32" && length(ecs.arguments) == 11)) {
            mark_write_target(ctx, ecs.arguments[7])
        }
        if ((scn == "tmm2d_q8_f32" || scn == "tmm2d_q8_f16s") && length(ecs.arguments) == 14) {
            mark_write_target(ctx, ecs.arguments[11])
        }
        if (scn == "tmm2d_q8u_f32" && length(ecs.arguments) == 14) {
            mark_write_target(ctx, ecs.arguments[8])
        }
        if (scn == "atomicAdd" && length(ecs.arguments) == 2) {
            mark_write_target(ctx, ecs.arguments[0])
        }
        if ((scn == "tmm2d_tg_store" || scn == "tmm2d_tg_store_half") && length(ecs.arguments) == 5) {
            mark_write_target(ctx, ecs.arguments[1])
        }
        if (scn == "tmm2d_tg_store_bias" && length(ecs.arguments) == 6) {
            mark_write_target(ctx, ecs.arguments[1])
        }
        if (((scn == "tmm2d_tg_begin" || scn == "tmm2d_tg_begin_nt" || scn == "tmm2d_tg_begin_devant") && length(ecs.arguments) == 5)
                || (scn == "tmm2d_tg_begin_deva" && length(ecs.arguments) == 6)
                || ((scn == "tmm2d_rx_begin" || scn == "tmm2d_rx_begin_i8")
                    && length(ecs.arguments) == 6)
                || ((scn == "tmm2d_rxp_begin" || scn == "tmm2d_rxp_begin_nt"
                    || scn == "tmm2d_rxp_begin_tg" || scn == "tmm2d_rxp_begin_tg_nt"
                    || scn == "tmm2d_dt_begin" || scn == "tmm2d_rr_begin")
                    && length(ecs.arguments) == 4)
                || ((scn == "tmm2d_tg_begin_devab" || scn == "tmm2d_tg_begin_devabnt") && length(ecs.arguments) == 4)) {
            var acc0 = ecs.arguments[0]
            if (acc0 is ExprRef2Value) {
                acc0 = (acc0 as ExprRef2Value).subexpr
            }
            if (acc0 is ExprVar) {
                ctx.tg_accs[string((acc0 as ExprVar).name)] = ""   // params fill at emit time
            }
        }
        if (is_user_fn(ecs.func)) {
            let ui = discover_user_fn(ctx, ecs.func, ecs.at)
            if (ui >= 0) {
                if (ctx.cur_user_fn >= 0) {
                    ctx.user_fns[ctx.cur_user_fn].calls |> push(ui)
                }
                mark_call_arg_writes(ctx, ecs.func, ecs)
            }
        }
        for (arg in ecs.arguments) {
            scan_body(ctx, arg)
        }
    } elif (e is ExprInvoke) {
        let ei = e as ExprInvoke
        let sc = self_call_of(ctx, e)
        if (sc.base >= 0) {
            scan_self_call(ctx, unsafe(reinterpret<ExprLooksLikeCall?>(ei)), sc)
        }
        // args scan runs regardless — the emit pass reports unsupported invoke shapes
        for (i in range(2, length(ei.arguments))) {
            scan_body(ctx, ei.arguments[i])
        }
    } elif (e is ExprReturn) {
        scan_body(ctx, (e as ExprReturn).subexpr)
    } elif (e is ExprRef2Ptr) {
        scan_body(ctx, (e as ExprRef2Ptr).subexpr)
    } elif (e is ExprAt) {
        scan_body(ctx, (e as ExprAt).subexpr)
        scan_body(ctx, (e as ExprAt).index)
    } elif (e is ExprField) {
        scan_body(ctx, (e as ExprField).value)
    } elif (e is ExprSwizzle) {
        scan_body(ctx, (e as ExprSwizzle).value)
    } elif (e is ExprVar) {
        let ev = e as ExprVar
        if (!(ev.varFlags.local || ev.varFlags.argument || ev.varFlags._block)) {
            let bi = builtin_msl_info(string(ev.name))
            if (bi.ok) {
                ctx.builtins_used |> insert(string(ev.name))
                if (ctx.cur_user_fn >= 0) {   // hidden trailing param on this function
                    ctx.user_fns[ctx.cur_user_fn].builtins |> insert(string(ev.name))
                }
            }
        }
    }
}

// builtins a user function needs = its own reads + every callee's, transitively; hidden
// params thread them invisibly from the entry down. Sorted for a pinned signature order.
def private ufn_all_builtins(ctx : MslCtx; idx : int; var seen : table<int>; var out : table<string>) {
    if (key_exists(seen, idx)) {
        return
    }
    seen |> insert(idx)
    for (b in keys(ctx.user_fns[idx].builtins)) {
        out |> insert(b)
    }
    for (c in ctx.user_fns[idx].calls) {
        ufn_all_builtins(ctx, c, seen, out)
    }
}

def private ufn_hidden_builtins(ctx : MslCtx; idx : int) : array<string> {
    var seen : table<int>
    var out : table<string>
    ufn_all_builtins(ctx, idx, seen, out)
    var names <- [for (b in keys(out)); b]
    names |> sort()
    delete seen
    delete out
    return <- names
}

// ===== expression emission (returns text; records census + errors in ctx) =====

def private note(var ctx : MslCtx; kind : string) {
    ctx.census |> insert(kind)
}

// das prints integral floats bare ("{2f}" is "2"), and bare-int + suffix is not a valid MSL
// literal; `suffix` is "f" for float and "h" for half (the das float16 literal's MSL spelling)
def private msl_float_literal(var ctx : MslCtx; at : LineInfo; v : float; suffix : string) : string {
    if (!is_finite(v)) {
        shader_error(ctx, at, "non-finite float literal has no MSL form")
        return "0.0{suffix}"
    }
    let s = "{v}"
    if ((s |> find(".")) < 0 && (s |> find("e")) < 0) {
        return "{s}.0{suffix}"
    }
    return "{s}{suffix}"
}

def private emit_value(var ctx : MslCtx; e : Expression?) : string {
    if (e == null) {
        shader_error(ctx, LineInfo(), "internal: null expression")
        return "/*null*/"
    }
    if (e is ExprRef2Value) {
        return emit_value(ctx, (e as ExprRef2Value).subexpr)
    } elif (e is ExprConstInt) {
        note(ctx, "const.int")
        return "{(e as ExprConstInt).value}"
    } elif (e is ExprConstUInt) {
        note(ctx, "const.uint")
        return uint_literal((e as ExprConstUInt).value)
    } elif (e is ExprConstInt64) {
        let v = (e as ExprConstInt64).value
        // the most negative value has no literal of its own
        let lowest = v == -9223372036854775807l - 1l
        note(ctx, lowest ? "const.int64.min" : "const.int64")
        return lowest ? "(-9223372036854775807l - 1l)" : "{v}l"
    } elif (e is ExprConstUInt64) {
        let v = (e as ExprConstUInt64).value
        // das writes a uint64 past int64's range in hex: MSL reads it too
        let hex = v > 0x7ffffffffffffffful
        note(ctx, hex ? "const.uint64.hex" : "const.uint64")
        return hex ? "{v}ul" : "{int64(v)}ul"
    } elif (e is ExprConstFloat) {
        note(ctx, "const.float")
        return msl_float_literal(ctx, e.at, (e as ExprConstFloat).value, "f")
    } elif (e is ExprConstFloat16) {
        note(ctx, "const.float16")
        return msl_float_literal(ctx, e.at, float((e as ExprConstFloat16).value), "h")
    } elif (e is ExprConstBool) {
        note(ctx, "const.bool")
        return (e as ExprConstBool).value ? "true" : "false"
    } elif (e is ExprConstInt2) {
        note(ctx, "const.i32v")
        let v = (e as ExprConstInt2).value
        return "int2({v.x}, {v.y})"
    } elif (e is ExprConstInt3) {
        note(ctx, "const.i32v")
        let v = (e as ExprConstInt3).value
        return "int3({v.x}, {v.y}, {v.z})"
    } elif (e is ExprConstInt4) {
        note(ctx, "const.i32v")
        let v = (e as ExprConstInt4).value
        return "int4({v.x}, {v.y}, {v.z}, {v.w})"
    } elif (e is ExprConstUInt2) {
        note(ctx, "const.u32v")
        let v = (e as ExprConstUInt2).value
        return "uint2({uint_literal(v.x)}, {uint_literal(v.y)})"
    } elif (e is ExprConstUInt3) {
        note(ctx, "const.u32v")
        let v = (e as ExprConstUInt3).value
        return "uint3({uint_literal(v.x)}, {uint_literal(v.y)}, {uint_literal(v.z)})"
    } elif (e is ExprConstUInt4) {
        note(ctx, "const.u32v")
        let v = (e as ExprConstUInt4).value
        return ("uint4({uint_literal(v.x)}, {uint_literal(v.y)}, " +
            "{uint_literal(v.z)}, {uint_literal(v.w)})")
    } elif (e is ExprConstFloat2) {
        note(ctx, "const.f32v")
        let v = (e as ExprConstFloat2).value
        return "float2({msl_float_literal(ctx, e.at, v.x, "f")}, {msl_float_literal(ctx, e.at, v.y, "f")})"
    } elif (e is ExprConstFloat3) {
        note(ctx, "const.f32v")
        let v = (e as ExprConstFloat3).value
        return "float3({msl_float_literal(ctx, e.at, v.x, "f")}, {msl_float_literal(ctx, e.at, v.y, "f")}, {msl_float_literal(ctx, e.at, v.z, "f")})"
    } elif (e is ExprConstFloat4) {
        note(ctx, "const.f32v")
        let v = (e as ExprConstFloat4).value
        return "float4({msl_float_literal(ctx, e.at, v.x, "f")}, {msl_float_literal(ctx, e.at, v.y, "f")}, {msl_float_literal(ctx, e.at, v.z, "f")}, {msl_float_literal(ctx, e.at, v.w, "f")})"
    } elif (e is ExprVar) {
        let ev = e as ExprVar
        let name = string(ev.name)
        // renames also catches for-loop iterators, whose ExprVar flags are not `local`
        if (ev.varFlags.local || ev.varFlags.argument || ev.varFlags._block || key_exists(ctx.renames, name)) {
            if (name == ctx.self_name) {
                shader_error(ctx, ev.at,
                    "`self` used as a value - only member access (self.field) lowers to MSL")
                return "/*self*/"
            }
            note(ctx, "expr.var")
            return ctx.renames?[name] ?? name
        }
        let bi = builtin_msl_info(name)
        if (bi.ok) {
            note(ctx, "expr.builtin.{bi.attr}")
            return name
        }
        let gv = ev.variable
        if (gv != null && gv._type != null && gv._type.flags.constant && gv.init != null) {
            let ce = get_const_expr(compiling_program(), gv.init)
            if (ce != null) {
                note(ctx, "expr.global_const")
                return emit_value(ctx, ce)
            }
        }
        shader_error(ctx, ev.at, "global `{name}` is not a supported builtin - kernels reach " +
            "data only through @ssbo members, builtin IDs and module `let` constants")
        return "/*{name}*/"
    } elif (e is ExprField) {
        let ef = e as ExprField
        let fieldName = string(ef.name)
        if (base_is_self(ctx, ef.value) && key_exists(ctx.members, fieldName)) {
            let m = ctx.members[fieldName]
            if (m.packed && m.uniform) {
                // a packed 3-lane uniform reads back into its plain-type value form
                note(ctx, "expr.member.packed")
                return "{m.value_elem}({m.msl_name})"
            }
            note(ctx, "expr.member")
            return m.msl_name
        }
        let um = member_lookup(ctx, ef.value)   // `kargs.field` — one hop inside a @uniform struct
        if (!empty(um) && ctx.members[um].ustruct) {
            note(ctx, "expr.member.ustruct")
            return "{ctx.members[um].msl_name}.{msl_safe_name(fieldName)}"
        }
        shader_error(ctx, ef.at, "field access `.{fieldName}` is not a kernel-class member " +
            "access - only self.<@ssbo/@uniform member> and one hop into a @uniform struct " +
            "lower to MSL")
        return "/*.{fieldName}*/"
    } elif (e is ExprCall && call_base_name("{(e as ExprCall).name}") == "i_das_ptr_add") {
        // das pointer arithmetic (`p = unsafe(p + n)`): args = (ptr, elems, elem_size); MSL
        // pointer addition element-scales the same way
        let pc = e as ExprCall
        note(ctx, "op.ptr_add")
        return "({emit_value(ctx, pc.arguments[0])} + ({emit_value(ctx, pc.arguments[1])}))"
    } elif (e is ExprRef2Ptr) {
        // `addr(member[i])` spelled inline at a call site — the same lowering the pointer-local
        // declaration gets, minus the local. Address-space agreement is check_ptr_arg's job
        let sub = (e as ExprRef2Ptr).subexpr
        let pat = sub ?as ExprAt
        let pmem = pat != null ? member_lookup(ctx, pat.subexpr) : ""
        if (empty(pmem)) {
            shader_error(ctx, e.at,
                "addr() in a kernel must take a kernel-class member element (addr(member[expr]))")
            return "/*addr*/"
        }
        let pm = ctx.members[pmem]
        if (pm.uniform || pm.packed) {
            shader_error(ctx, e.at,
                "addr() over a @uniform or packed 3-lane member has no MSL pointer form")
            return "/*addr*/"
        }
        note(ctx, pm.workgroup ? "expr.addr.tg" : "expr.addr.dev")
        return "({pm.msl_name} + ({emit_value(ctx, pat.index)}))"
    } elif (e is ExprAt) {
        let ea = e as ExprAt
        let pm = member_lookup(ctx, ea.subexpr)
        let sub = emit_value(ctx, ea.subexpr)
        let idx = emit_value(ctx, ea.index)
        if (!empty(pm) && ctx.members[pm].packed) {
            // a packed 3-lane element loads back into its plain-type value form (packed types
            // have no arithmetic operators of their own)
            note(ctx, "expr.index.packed")
            return "{ctx.members[pm].value_elem}({sub}[{idx}])"
        }
        note(ctx, "expr.index")
        return "{sub}[{idx}]"
    } elif (e is ExprSwizzle) {
        let sw = e as ExprSwizzle
        let sub = emit_value(ctx, sw.value)
        let compName = fixed_array<string>("x", "y", "z", "w")
        var comps : array<string>
        for (fch in sw.fields) {
            let f = int(fch)
            if (f < 0 || f > 3) {
                shader_error(ctx, sw.at, "swizzle component {f} out of xyzw range")
                return "/*swizzle*/"
            }
            comps |> push(compName[f])
        }
        note(ctx, "expr.swizzle")
        return "{sub}.{join(comps, "")}"
    } elif (e is ExprOp2) {
        let op2 = e as ExprOp2
        let op = string(op2.op)
        if (op2._type != null && op2._type.baseType == Type.tVoid) {
            shader_error(ctx, op2.at, "compound assignment `{op}` used as a value")
            return "/*op {op}*/"
        }
        let cmp = cmp_census_name(op)
        if (!empty(cmp)) {
            let lcls = msl_census_class(op2.left._type)
            let l = emit_value(ctx, op2.left)
            let r = emit_value(ctx, op2.right)
            if (is_vec_class(lcls)) {
                // das vector ==/!= yields a scalar bool (all-equal / any-differ); MSL's yields boolN
                if (op == "==") {
                    note(ctx, "op.eq.{lcls}")
                    return "all({l} == {r})"
                } elif (op == "!=") {
                    note(ctx, "op.ne.{lcls}")
                    return "any({l} != {r})"
                }
                shader_error(ctx, op2.at,
                    "ordered comparison `{op}` on vectors has no scalar das form")
                return "/*op {op}*/"
            }
            note(ctx, "op.{cmp}.{lcls}")
            return "({l} {op} {r})"
        }
        if (op == "&&" || op == "||") {
            let l = emit_value(ctx, op2.left)
            let r = emit_value(ctx, op2.right)
            note(ctx, op == "&&" ? "op.land" : "op.lor")
            return "({l} {op} {r})"
        }
        let opName = op2_census_name(op)
        if (empty(opName)) {
            shader_error(ctx, op2.at, "operator `{op}` is not in the supported MSL set")
            return "/*op {op}*/"
        }
        let cls = msl_census_class(op2._type)
        if (cls == "?") {
            shader_error(ctx, op2.at,
                "operator `{op}` result type {describe(op2._type)} has no MSL form")
            return "/*op {op}*/"
        }
        let l = emit_value(ctx, op2.left)
        let r = emit_value(ctx, op2.right)
        note(ctx, "op.{opName}.{cls}")
        if (op == "%" && (cls == "f32" || cls == "f32v")) {
            return "fmod({l}, {r})"     // MSL % is integral-only
        }
        return "({l} {op} {r})"
    } elif (e is ExprOp1) {
        let op1 = e as ExprOp1
        let op = string(op1.op)
        if (op == "+") {
            return emit_value(ctx, op1.subexpr)     // unary plus is the identity
        }
        let sub = emit_value(ctx, op1.subexpr)
        if (op == "-") {
            note(ctx, "op.neg.{msl_census_class(op1._type)}")
            return "(-{sub})"
        } elif (op == "!") {
            note(ctx, "op.lnot")
            return "(!{sub})"
        } elif (op == "~") {
            note(ctx, "op.bnot.{msl_census_class(op1._type)}")
            return "(~{sub})"
        } elif (op == "++") {
            note(ctx, "op.preinc")
            return "(++{sub})"
        } elif (op == "--") {
            note(ctx, "op.predec")
            return "(--{sub})"
        } elif (op == "+++") {
            note(ctx, "op.postinc")
            return "({sub}++)"
        } elif (op == "---") {
            note(ctx, "op.postdec")
            return "({sub}--)"
        }
        shader_error(ctx, op1.at, "unary operator `{op}` is not in the supported MSL set")
        return "/*op {op}*/"
    } elif (e is ExprOp3) {
        let op3 = e as ExprOp3
        if (op3.op != "?") {
            shader_error(ctx, op3.at, "ternary operator `{op3.op}` is not supported")
            return "/*op {op3.op}*/"
        }
        if (op3.subexpr is ExprConstBool) {
            // compile-time select folds to the taken side — the value-position twin of the
            // static_if zero-trace invariant (stamped @template_constant conditions)
            return emit_value(ctx, (op3.subexpr as ExprConstBool).value ? op3.left : op3.right)
        }
        let c = emit_value(ctx, op3.subexpr)
        let tv = emit_value(ctx, op3.left)
        let fv = emit_value(ctx, op3.right)
        note(ctx, "op.select")
        return "({c} ? {tv} : {fv})"
    } elif (e is ExprInvoke) {
        return emit_invoke_value(ctx, e as ExprInvoke)
    } elif (e is ExprCall) {
        return emit_call_value(ctx, e as ExprCall)
    }
    shader_error(ctx, e.at, "expression {e.__rtti} is not in the supported MSL subset")
    return "/*{e.__rtti}*/"
}

// simdgroup_matrix reference structs (metal_builtins) — the das struct name IS the MSL spelling
def private sgmat_type_name(t : TypeDecl?) : string {
    if (t == null || t.baseType != Type.tStructure || t.structType == null ||
            "{t.structType._module.name}" != "metal_builtins") {
        return ""
    }
    let name = "{t.structType.name}"
    return (name == "simdgroup_float8x8" || name == "simdgroup_half8x8") ? name : ""
}

def private sgmat_census_class(sgname : string) : string =>
    sgname == "simdgroup_half8x8" ? "f16" : "f32"

def private sgmat_elem_name(sgname : string) : string =>
    sgname == "simdgroup_half8x8" ? "half" : "float"

// das zero-init has one sound MSL spelling for the opaque tile types: a zero fill (= {} does not
// construct a simdgroup_matrix)
def private sgmat_zero_fill(sgname : string) : string {
    let zero = sgname == "simdgroup_half8x8" ? "0.0h" : "0.0f"
    return "make_filled_simdgroup_matrix<{sgmat_elem_name(sgname)}, 8, 8>({zero})"
}

// scalar/vector math builtins with a 1:1 MSL spelling (das math-module names). Unary set is
// float-family (abs also signed-int); the binary set and clamp take any numeric class, mad lowers
// to fma on the float classes only (MSL has no integer fma). Metal's atan2(0, 0) is NaN where
// libm answers 0: a kernel that can reach the origin guards it itself. Fastmath is a kernel-level property; single ops stay correctly rounded under
// MTLMathModeSafe.
let private MSL_MATH_UNARY : table<string> <- {
    "exp", "log", "exp2", "log2", "sqrt", "rsqrt", "sin", "cos", "tanh", "abs", "saturate", "round", "floor", "ceil", "atan"
}

let private MSL_MATH_BINARY : table<string> <- {
    "min", "max", "atan2", "pow", "fmod"
}

//! das spelling -> MSL spelling for the three-argument builtins
let private MSL_MATH_TERNARY : table<string; string> <- {
    "clamp" => "clamp", "mad" => "fma"
}

// daslib/math_bits' same-size bit reinterprets (scalar + 2/3/4-lane) — MSL as_type<T>(x)
let private MSL_BITCASTS : table<string> <- {
    "uint_bits_to_float", "int_bits_to_float", "float_bits_to_uint", "float_bits_to_int"
}

// shader_lingua_franca's packed 4x8-bit integer dots — MSL has no dp4a builtin, so each lowers
// to a preamble helper (single evaluation of the operands; the Metal compiler vectorizes freely)
let private MSL_DOT_HELPERS : table<string; string> <- {
    "sdot4" => "static inline int __das_sdot4(uint a, uint b) \{\n    char4 va = as_type<char4>(a), vb = as_type<char4>(b);\n    return int(va.x) * int(vb.x) + int(va.y) * int(vb.y) + int(va.z) * int(vb.z) + int(va.w) * int(vb.w);\n\}",
    "usdot4" => "static inline int __das_usdot4(uint a, uint b) \{\n" +
        "    uchar4 va = as_type<uchar4>(a);\n" +
        "    char4 vb = as_type<char4>(b);\n" +
        "    return int(va.x) * int(vb.x) + int(va.y) * int(vb.y) + int(va.z) * int(vb.z) + " +
        "int(va.w) * int(vb.w);\n" +
        "\}",
    "sgmma_q8_blk2" => "static inline float4 __das_sgmma_q8_blk2(const device uchar* q0, const " +
        "device uchar* q1, const device float* x0, const device float* x1, ushort l) \{\n" +
        "    const ushort fm = ((l / 4) & 4) + ((l / 2) % 4);\n" +
        "    const ushort fn = ((l / 4) & 2) * 2 + (l % 2) * 2;\n" +
        "    const ushort bo = 8 * (fm / 2) + 2 * (fm % 2);\n" +
        "    const ushort4 a0 = ushort4(*(const device packed_ushort4*)(q0 + 4 * fn)) ^ " +
        "ushort4(0x8080);\n" +
        "    const ushort4 a1 = ushort4(*(const device packed_ushort4*)(q1 + 4 * fn)) ^ " +
        "ushort4(0x8080);\n" +
        "    const float2 u0 = float2(*(const device packed_float2*)(x0 + bo));\n" +
        "    const float2 u1 = float2(*(const device packed_float2*)(x0 + bo + 4));\n" +
        "    const float2 v0 = float2(*(const device packed_float2*)(x1 + bo));\n" +
        "    const float2 v1 = float2(*(const device packed_float2*)(x1 + bo + 4));\n" +
        "    simdgroup_float8x8 p0 = make_filled_simdgroup_matrix<float, 8>(0.0f);\n" +
        "    simdgroup_float8x8 p1 = make_filled_simdgroup_matrix<float, 8>(0.0f);\n" +
        "    for (ushort s = 0; s < 4; ++s) \{\n" +
        "        const float2 bu = s >= 2 ? u1 : u0;\n" +
        "        const float2 bv = s >= 2 ? v1 : v0;\n" +
        "        simdgroup_float8x8 mb;\n" +
        "        mb.thread_elements()[0] = (s & 1) != 0 ? bu.y : bu.x;\n" +
        "        mb.thread_elements()[1] = (s & 1) != 0 ? bv.y : bv.x;\n" +
        "        const ushort2 w0 = s < 2 ? a0.xy : a0.zw;\n" +
        "        const ushort2 w1 = s < 2 ? a1.xy : a1.zw;\n" +
        "        const half2 h0 = as_type<half2>(ushort2((((s & 1) != 0 ? (w0 >> 8) : w0) & " +
        "ushort2(0x00FF)) | ushort2(0x6400))) - half2(1152.0h);\n" +
        "        const half2 h1 = as_type<half2>(ushort2((((s & 1) != 0 ? (w1 >> 8) : w1) & " +
        "ushort2(0x00FF)) | ushort2(0x6400))) - half2(1152.0h);\n" +
        "        simdgroup_half8x8 ma;\n" +
        "        ma.thread_elements()[0] = h0.x;\n" +
        "        ma.thread_elements()[1] = h0.y;\n" +
        "        simdgroup_multiply_accumulate(p0, ma, mb, p0);\n" +
        "        ma.thread_elements()[0] = h1.x;\n" +
        "        ma.thread_elements()[1] = h1.y;\n" +
        "        simdgroup_multiply_accumulate(p1, ma, mb, p1);\n" +
        "    \}\n" +
        "    return float4(p0.thread_elements()[0], p0.thread_elements()[1], " +
        "p1.thread_elements()[0], p1.thread_elements()[1]);\n" +
        "\}"
}

[arch(at="../ARCHITECTURE_MATRIX_UNIT.md#sgmma-q8-blk2")]
def private emit_sgmma_q8_blk2(var ctx : MslCtx; ec : ExprCall?) : string {
    let wmem = member_lookup(ctx, ec.arguments[0])
    let xmem = member_lookup(ctx, ec.arguments[3])
    var device = !empty(wmem) && !empty(xmem)
    var wn = ""
    var xn = ""
    var welem = ""
    var xelem = ""
    if (device) {
        let wm = ctx.members[wmem]
        device = !wm.uniform && !wm.workgroup
        wn = wm.msl_name
        welem = wm.elem
    }
    if (device) {
        let xm = ctx.members[xmem]
        device = !xm.uniform && !xm.workgroup
        xn = xm.msl_name
        xelem = xm.elem
    }
    if (!device) {
        shader_error(ctx, ec.at, "sgmma_q8_blk2 reads its weights and its rows from @ssbo members")
        return "/*call sgmma_q8_blk2*/"
    }
    if (welem != "char" || xelem != "float") {
        shader_error(ctx, ec.at,
            "sgmma_q8_blk2 takes int8 weights and float rows (got {welem} and {xelem})")
        return "/*call sgmma_q8_blk2*/"
    }
    let q0 = emit_value(ctx, ec.arguments[1])
    let q1 = emit_value(ctx, ec.arguments[2])
    let x0 = emit_value(ctx, ec.arguments[4])
    let x1 = emit_value(ctx, ec.arguments[5])
    let lane = emit_value(ctx, ec.arguments[6])
    ctx.helpers |> insert("sgmma_q8_blk2")
    note(ctx, "call.sgmma_q8_blk2")
    return ("__das_sgmma_q8_blk2((const device uchar*){wn} + ({q0}), " +
        "(const device uchar*){wn} + ({q1}), (const device float*){xn} + ({x0}), " +
        "(const device float*){xn} + ({x1}), ushort({lane}))")
}

// simdgroup intrinsics, the math whitelist, + the ctor/convert/saturating-narrow family are the
// only calls with a VALUE lowering (metal_builtins declares the simd set for float/int/uint; the
// identity stub bodies never matter here — only the call AST is read)
def private emit_call_value(var ctx : MslCtx; ec : ExprCall?) : string {
    let sc = self_call_of(ctx, ec)
    if (sc.base >= 0) {
        return emit_self_call_value(ctx, unsafe(reinterpret<ExprLooksLikeCall?>(ec)), sc)
    }
    let cname = call_base_name("{ec.name}")
    let na = length(ec.arguments)
    if (key_exists(MSL_MATH_UNARY, cname)) {
        if (na != 1) {
            shader_error(ctx, ec.at, "{cname} takes exactly one argument")
            return "/*call {cname}*/"
        }
        if (reject_cpu_only_width(ctx, ec.at, ec.arguments[0]._type)) {
            return "/*call {cname}*/"
        }
        let acls = msl_census_class(ec.arguments[0]._type)
        let ok = (acls |> starts_with("f")) || (cname == "abs" && (acls |> starts_with("i")))
        if (!ok) {
            shader_error(ctx, ec.at, "{cname} lowers for " +
                "float{cname == "abs" ? "/signed-int" : ""} classes only - argument is {acls}")
            return "/*call {cname}*/"
        }
        let v = emit_value(ctx, ec.arguments[0])
        note(ctx, "call.math.{cname}.{acls}")
        return "{cname}({v})"
    }
    if (key_exists(MSL_BITCASTS, cname)) {
        if (na != 1) {
            shader_error(ctx, ec.at, "{cname} takes exactly one argument")
            return "/*call {cname}*/"
        }
        if (reject_cpu_only_width(ctx, ec.at, ec._type)) {
            return "/*call {cname}*/"
        }
        let v = emit_value(ctx, ec.arguments[0])
        let src_cls = msl_census_class(ec.arguments[0]._type)
        note(ctx, "call.bitcast.{src_cls}.{msl_census_class(ec._type)}")
        return "as_type<{msl_type_name(ec._type)}>({v})"
    }
    if (cname == "unpackHalf2x16" || cname == "unpack8") {
        if (na != 1) {
            shader_error(ctx, ec.at, "{cname} takes exactly one argument")
            return "/*call {cname}*/"
        }
        let v = emit_value(ctx, ec.arguments[0])
        if (cname == "unpackHalf2x16") {
            note(ctx, "call.unpackHalf2x16")
            return "float2(as_type<half2>(uint({v})))"
        }
        note(ctx, "call.unpack8.{msl_type_name(ec._type)}")
        return "as_type<{msl_type_name(ec._type)}>({v})"
    }
    if (cname == "ushort_bits_to_half") {
        if (na != 1) {
            shader_error(ctx, ec.at, "ushort_bits_to_half takes exactly one argument")
            return "/*call {cname}*/"
        }
        let v = emit_value(ctx, ec.arguments[0])
        note(ctx, "call.ushort_bits_to_half")
        return "as_type<half>(ushort({v}))"
    }
    if (cname == "tmm2d_rx_dest" || cname == "tmm2d_rx_dest_valid") {
        if (na != 2) {
            shader_error(ctx, ec.at, "{cname} takes exactly two arguments")
            return "/*call {cname}*/"
        }
        return "/*call {cname}*/" if (!rx_begun_ok(ctx, ec, cname))
        let acc = tg_acc_name(ctx, ec.arguments[0])
        let i = emit_value(ctx, ec.arguments[1])
        note(ctx, "call.{cname}")
        return cname == "tmm2d_rx_dest" ? "__tgf_{acc}[{i}]" : "__tgf_{acc}.is_valid_element({i})"
    }
    if (cname == "tmm2d_rx_left_count" || cname == "tmm2d_rx_dest_count") {
        if (na != 1) {
            shader_error(ctx, ec.at, "{cname} takes exactly one argument")
            return "/*call {cname}*/"
        }
        return "/*call {cname}*/" if (!rx_begun_ok(ctx, ec, cname))
        let acc = tg_acc_name(ctx, ec.arguments[0])
        note(ctx, "call.{cname}")
        let tens = cname == "tmm2d_rx_left_count" ? "__tgl_{acc}" : "__tgf_{acc}"
        return "uint({tens}.get_capacity())"
    }
    if (cname == "sgmma_q8_blk2") {
        return emit_sgmma_q8_blk2(ctx, ec)
    }
    if (key_exists(MSL_DOT_HELPERS, cname)) {
        if (na != 2) {
            shader_error(ctx, ec.at, "{cname} takes exactly two arguments")
            return "/*call {cname}*/"
        }
        let a = emit_value(ctx, ec.arguments[0])
        let b = emit_value(ctx, ec.arguments[1])
        ctx.helpers |> insert(cname)
        note(ctx, "call.{cname}")
        return "__das_{cname}({a}, {b})"
    }
    if (key_exists(MSL_MATH_BINARY, cname)) {
        if (na != 2) {
            shader_error(ctx, ec.at, "{cname} takes exactly two arguments")
            return "/*call {cname}*/"
        }
        if (reject_cpu_only_width(ctx, ec.at, ec.arguments[0]._type)) {
            return "/*call {cname}*/"
        }
        let acls = msl_census_class(ec.arguments[0]._type)
        if (!(acls |> starts_with("f")) && !(acls |> starts_with("i")) && !(acls |> starts_with("u"))) {
            shader_error(ctx, ec.at, "{cname} lowers for numeric classes only - argument is {acls}")
            return "/*call {cname}*/"
        }
        let a = emit_value(ctx, ec.arguments[0])
        let b = emit_value(ctx, ec.arguments[1])
        note(ctx, "call.math.{cname}.{acls}")
        return "{cname}({a}, {b})"
    }
    if (key_exists(MSL_MATH_TERNARY, cname)) {
        if (na != 3) {
            shader_error(ctx, ec.at, "{cname} takes exactly three arguments")
            return "/*call {cname}*/"
        }
        if (reject_cpu_only_width(ctx, ec.at, ec.arguments[0]._type)) {
            return "/*call {cname}*/"
        }
        let acls = msl_census_class(ec.arguments[0]._type)
        if (!(acls |> starts_with("f")) && !(acls |> starts_with("i")) && !(acls |> starts_with("u"))) {
            shader_error(ctx, ec.at, "{cname} lowers for numeric classes only - argument is {acls}")
            return "/*call {cname}*/"
        }
        if (cname == "mad" && !(acls |> starts_with("f"))) {
            shader_error(ctx, ec.at,
                "mad lowers for float classes only (MSL has no integer fma) - argument is {acls}")
            return "/*call {cname}*/"
        }
        let a = emit_value(ctx, ec.arguments[0])
        let b = emit_value(ctx, ec.arguments[1])
        let c = emit_value(ctx, ec.arguments[2])
        note(ctx, "call.math.{cname}.{acls}")
        return "{MSL_MATH_TERNARY?[cname] ?? cname}({a}, {b}, {c})"
    }
    if (cname == "simd_sum" || cname == "simd_max") {
        if (na != 1) {
            shader_error(ctx, ec.at, "{cname} takes exactly one argument")
            return "/*call {cname}*/"
        }
        return "/*call {cname}*/" if (!scalar_operand_ok(ctx, ec, cname))
        let v = emit_value(ctx, ec.arguments[0])
        note(ctx, "call.{cname}.{msl_census_class(ec._type)}")
        return "{cname}({v})"
    } elif (cname == "simd_shuffle" || cname == "simd_shuffle_up" ||
            cname == "simd_shuffle_down" || cname == "simd_shuffle_xor") {
        if (na != 2) {
            shader_error(ctx, ec.at, "{cname} takes exactly two arguments")
            return "/*call {cname}*/"
        }
        return "/*call {cname}*/" if (!scalar_operand_ok(ctx, ec, cname))
        let v = emit_value(ctx, ec.arguments[0])
        let l = emit_value(ctx, ec.arguments[1])
        note(ctx, "call.{cname}.{msl_census_class(ec._type)}")
        return "{cname}({v}, {l})"
    } elif (cname == "atomicAdd") {
        if (na != 2) {
            shader_error(ctx, ec.at,
                "atomicAdd takes exactly two arguments (the lvalue, the addend)")
            return "/*call {cname}*/"
        }
        //! u32 or i32: the two overloads the shared builtins declare
        let acls = msl_census_class(ec._type)
        let a0 = ec.arguments[0]
        let tgt : Expression? = a0 is ExprRef2Value ? (a0 as ExprRef2Value).subexpr : a0
        let mem = tgt is ExprAt ? member_lookup(ctx, (tgt as ExprAt).subexpr) : ""
        if (empty(mem) || (ctx.members?[mem]?.state ?? false)) {
            shader_error(ctx, ec.at, "atomicAdd's target must be an element of an @ssbo"
                + " or @workgroup member")
            return "/*call {cname}*/"
        }
        if (acls != "i32" && acls != "u32") {
            shader_error(ctx, ec.at, "atomicAdd lowers an int or uint element only, not {acls}")
            return "/*call {cname}*/"
        }
        let wg = ctx.members?[mem]?.workgroup ?? false
        let space = wg ? "threadgroup" : "device"
        let aty = acls == "i32" ? "atomic_int" : "atomic_uint"
        let tv = emit_value(ctx, tgt)
        let v = emit_value(ctx, ec.arguments[1])
        note(ctx, "call.atomic_add.{wg ? "tg" : "dev"}.{acls}")
        return "atomic_fetch_add_explicit(({space} {aty}*)&({tv}), {v}, memory_order_relaxed)"
    } elif (cname == "make_filled_simdgroup_float8x8" || cname == "make_filled_simdgroup_half8x8") {
        if (na != 1) {
            shader_error(ctx, ec.at, "{cname} takes exactly one fill value")
            return "/*call {cname}*/"
        }
        let sgname = cname == "make_filled_simdgroup_half8x8" ? "simdgroup_half8x8" : "simdgroup_float8x8"
        let v = emit_value(ctx, ec.arguments[0])
        note(ctx, "call.sgmat_fill.{sgmat_census_class(sgname)}")
        return "make_filled_simdgroup_matrix<{sgmat_elem_name(sgname)}, 8, 8>({v})"
    }
    // ctor / convert / saturating-narrow calls: the call name IS the das spelling of the result
    // type, optionally + "_sat" for the clamping narrows. A CPU-only-width ctor (half8(...),
    // byte16(...)) gets the dedicated 8/16-lane diagnostic.
    if (ec._type != null && reject_cpu_only_width(ctx, ec.at, ec._type)) {
        return "/*call {cname}*/"
    }
    let spell = ec._type != null ? msl_type_spelling(ec._type.baseType) : ""
    if (!empty(spell) && na >= 1 && (cname == spell || (cname == "half" && spell == "float16"))) {
        // lanes / splat / lane-wise convert — MSL's own conversion-ctor semantics (C-truncation
        // on integer narrowing, RNE on float->half) match das
        var args : array<string>
        args |> reserve(na)
        for (arg in ec.arguments) {
            args |> push(emit_value(ctx, arg))
        }
        let dst = msl_census_class(ec._type)
        if (na > 1) {
            note(ctx, "ctor.{dst}")
        } else {
            let src = msl_census_class(ec.arguments[0]._type)
            if ("{src}v" == dst) {
                note(ctx, "ctor.splat.{dst}")
            } elif (src == dst) {
                note(ctx, "ctor.{dst}")
            } else {
                note(ctx, "cvt.{src}.{dst}")
            }
        }
        return "{msl_type_name(ec._type)}({join(args, ", ")})"
    }
    if (!empty(spell) && na == 1 && cname == "{spell}_sat") {
        let cls = scalar_class(ec._type.baseType)
        let w = scalar_width(ec._type.baseType)
        if ((cls == 0 || cls == 1) && w < 32) {     // fp16 never saturates by design
            let v = emit_value(ctx, ec.arguments[0])
            var lo = "0u"
            var hi = w == 16 ? "65535u" : "255u"
            if (cls == 0) {
                lo = w == 16 ? "-32768" : "-128"
                hi = w == 16 ? "32767" : "127"
            }
            let src_cls = msl_census_class(ec.arguments[0]._type)
            note(ctx, "cvt_sat.{src_cls}.{msl_census_class(ec._type)}")
            return "{msl_type_name(ec._type)}(clamp({v}, {lo}, {hi}))"
        }
    }
    if (is_user_fn(ec.func)) {
        // Phase 0: a user function lowers 1:1 as a plain MSL function (emitted in the preamble);
        // gl_* builtins it reaches thread through as hidden trailing arguments
        let ui = ctx.user_fn_index?[user_fn_key(ec.func)] ?? -1
        if (ui < 0) {
            shader_error(ctx, ec.at,
                "internal: user function `{cname}` was not discovered at scan time")
            return "/*call {cname}*/"
        }
        var args : array<string>
        args |> reserve(na + 4)
        for (i in range(na)) {
            if (i < length(ec.func.arguments)) {
                let pt = ec.func.arguments[i]._type
                let wm = member_lookup(ctx, ec.arguments[i])
                if (!empty(wm) && (ctx.members?[wm]?.workgroup ?? false) && pt != null && pt.flags.ref) {
                    shader_error(ctx, ec.at, "@workgroup member `{wm}` bound to a `&` parameter " +
                        "- address spaces differ; pass the fixed array itself")
                }
                check_ptr_arg(ctx, ec.func.arguments[i], ec.arguments[i], ec.at)
            }
            args |> push(emit_value(ctx, ec.arguments[i]))
        }
        var hidden <- ufn_hidden_builtins(ctx, ui)
        args |> push_from(hidden)   // in scope by the same name in the entry and in every helper
        delete hidden
        note(ctx, "call.user")
        return "{ctx.user_fns[ui].name}({join(args, ", ")})"
    }
    shader_error(ctx, ec.at, "call `{cname}` is not a supported MSL builtin and not a lowerable " +
        "user function - kernels reach only the MSL subset")
    return "/*call {cname}*/"
}

// method call: mname(args) — inside the flat struct every method is a member function, and
// the kernel body itself emits as one, so a plain call resolves in scope
// ===== method splicing (flatten) =====
// A method call inlines its (devirtualized) body at the call site. das scoping means a method
// body names only its params + members — never caller locals — so the frame swap mirrors
// emit_one_ufn: renames/ptrs move out, param bindings move in, restore after.

struct private SpliceBind {
    hoists : array<string>              // decl lines emitted at the top of the splice block
    binds : table<string; string>       // param das name -> substituted MSL text
    forbidden : table<string>           // single-identifier substituted texts (local shadow guard)
    ok : bool
}

// walks Block/With wrappers down to the single real statement; null when there are several
def private lone_stmt(e : Expression?) : Expression? {
    var cur = unsafe(reinterpret<ExpressionPtr>(e))
    while (cur != null) {
        if (cur is ExprWith) {
            cur = (cur as ExprWith).body
        } elif (cur is ExprBlock) {
            if (length((cur as ExprBlock).list) != 1) {
                return null
            }
            cur = (cur as ExprBlock).list[0]
        } else {
            return cur
        }
    }
    return null
}

def private stmt_has_return(e : Expression?) : bool {
    if (e == null) {
        return false
    }
    if (e is ExprReturn) {
        return true
    }
    if (e is ExprBlock) {
        for (s in (e as ExprBlock).list) {
            if (stmt_has_return(s)) {
                return true
            }
        }
        return false
    }
    if (e is ExprWith) {
        return stmt_has_return((e as ExprWith).body)
    }
    if (e is ExprIfThenElse) {
        return stmt_has_return((e as ExprIfThenElse).if_true) || stmt_has_return((e as ExprIfThenElse).if_false)
    }
    if (e is ExprWhile) {
        return stmt_has_return((e as ExprWhile).body)
    }
    if (e is ExprFor) {
        return stmt_has_return((e as ExprFor).body)
    }
    return false
}

// ExprVar references to `name` in an expression tree — the value-splice multi-use gate
def private count_var_refs(e : Expression?; name : string) : int {
    if (e == null) {
        return 0
    }
    if (e is ExprVar) {
        return (e as ExprVar).name == name ? 1 : 0
    }
    if (e is ExprRef2Value) {
        return count_var_refs((e as ExprRef2Value).subexpr, name)
    }
    if (e is ExprRef2Ptr) {
        return count_var_refs((e as ExprRef2Ptr).subexpr, name)
    }
    if (e is ExprCast) {
        return count_var_refs((e as ExprCast).subexpr, name)
    }
    if (e is ExprOp1) {
        return count_var_refs((e as ExprOp1).subexpr, name)
    }
    if (e is ExprOp2) {
        return count_var_refs((e as ExprOp2).left, name) + count_var_refs((e as ExprOp2).right, name)
    }
    if (e is ExprOp3) {
        let o3 = e as ExprOp3
        if (o3.subexpr is ExprConstBool) {
            // emit folds a const-cond select to the taken arm — count what the TEXT names, or a
            // parameter spelled once per arm reads as two uses and the splice is refused
            return count_var_refs((o3.subexpr as ExprConstBool).value ? o3.left : o3.right, name)
        }
        return count_var_refs(o3.subexpr, name) + (count_var_refs(o3.left, name) + count_var_refs(o3.right, name))
    }
    if (e is ExprAt) {
        return count_var_refs((e as ExprAt).subexpr, name) + count_var_refs((e as ExprAt).index, name)
    }
    if (e is ExprField) {
        return count_var_refs((e as ExprField).value, name)
    }
    if (e is ExprSwizzle) {
        return count_var_refs((e as ExprSwizzle).value, name)
    }
    if (e is ExprCall) {
        var n = 0
        for (a in (e as ExprCall).arguments) {
            n += count_var_refs(a, name)
        }
        return n
    }
    if (e is ExprInvoke) {
        var n = 0
        for (i in range(2, length((e as ExprInvoke).arguments))) {
            n += count_var_refs((e as ExprInvoke).arguments[i], name)
        }
        return n
    }
    return 0
}

// count_var_refs over every real statement of a body (value bodies are single-return, but the
// writable-param check wants the whole tree)
def private body_var_refs(e : Expression?; name : string) : int {
    if (e == null) {
        return 0
    }
    if (e is ExprBlock) {
        var n = 0
        for (s in (e as ExprBlock).list) {
            n += body_var_refs(s, name)
        }
        return n
    }
    if (e is ExprWith) {
        return body_var_refs((e as ExprWith).body, name)
    }
    if (e is ExprLet) {
        var n = 0
        for (v in (e as ExprLet).variables) {
            n += count_var_refs(v.init, name)
        }
        return n
    }
    if (e is ExprCopy) {
        return count_var_refs((e as ExprCopy).left, name) + count_var_refs((e as ExprCopy).right, name)
    }
    if (e is ExprIfThenElse) {
        let ite = e as ExprIfThenElse
        return count_var_refs(ite.cond, name) + (body_var_refs(ite.if_true, name) + body_var_refs(ite.if_false, name))
    }
    if (e is ExprWhile) {
        return count_var_refs((e as ExprWhile).cond, name) + body_var_refs((e as ExprWhile).body, name)
    }
    if (e is ExprFor) {
        var n = body_var_refs((e as ExprFor).body, name)
        for (src in (e as ExprFor).sources) {
            n += count_var_refs(src, name)
        }
        return n
    }
    if (e is ExprReturn) {
        return count_var_refs((e as ExprReturn).subexpr, name)
    }
    return count_var_refs(e, name)
}

// arg emits as one bare identifier (variable, plain member) — substitution needs no hoist and
// the text joins the spliced body's local-shadow forbidden set
def private arg_single_ident(ctx : MslCtx; e : Expression?) : bool {
    if (e == null) {
        return false
    }
    if (e is ExprRef2Value) {
        return arg_single_ident(ctx, (e as ExprRef2Value).subexpr)
    }
    if (e is ExprVar) {
        return true
    }
    if (e is ExprField) {
        let m = member_lookup(ctx, e)
        return !empty(m) && !(ctx.members?[m]?.packed ?? true) && !(ctx.members?[m]?.ustruct ?? true)
    }
    return false
}

def private arg_pure_text(ctx : MslCtx; e : Expression?) : bool {
    if (e == null) {
        return false
    }
    if (e is ExprRef2Value) {
        return arg_pure_text(ctx, (e as ExprRef2Value).subexpr)
    }
    return (arg_single_ident(ctx, e) || e is ExprConstInt || e is ExprConstUInt ||
        e is ExprConstInt64 || e is ExprConstUInt64 ||
        e is ExprConstFloat || e is ExprConstFloat16 || e is ExprConstBool)
}

// lvalue shapes a `&` parameter may alias by substitution (variable / member / element / lane)
def private arg_lvalue_shape(e : Expression?) : bool {
    if (e == null) {
        return false
    }
    if (e is ExprRef2Value) {
        return arg_lvalue_shape((e as ExprRef2Value).subexpr)
    }
    if (e is ExprAt) {
        return arg_lvalue_shape((e as ExprAt).subexpr)
    }
    if (e is ExprSwizzle) {
        return arg_lvalue_shape((e as ExprSwizzle).value)
    }
    return e is ExprVar || e is ExprField
}

// shapes that emit as pointer text for a buffer/pointer parameter
def private arg_ptrish(e : Expression?) : bool {
    if (e == null) {
        return false
    }
    if (e is ExprRef2Value) {
        return arg_ptrish((e as ExprRef2Value).subexpr)
    }
    if (e is ExprCast) {
        return arg_ptrish((e as ExprCast).subexpr)
    }
    if (e is ExprRef2Ptr || (e is ExprCall && call_base_name("{(e as ExprCall).name}") == "i_das_ptr_add")) {
        return true
    }
    return e is ExprVar || e is ExprField
}

// MSL declaration type for a hoisted pointer-parameter copy: `<space>[ const] <elem>*`. das `T?`
// carries no address space, so it comes from what the ARGUMENT points into — an untraceable
// argument has no declarable local and fails closed. "" = error already reported.
def private splice_ptr_local_type(var ctx : MslCtx; pt : TypeDecl?; arg : Expression?;
                                  mname, pname : string; at : LineInfo) : string {
    let pointee = pt.firstType
    if (pointee == null) {
        shader_error(ctx, at,
            "method `{mname}` parameter `{pname}` is a void pointer - MSL needs an element type")
        return ""
    }
    if (reject_cpu_only_width(ctx, at, pointee)) {
        return ""
    }
    let elem = msl_buffer_elem_name(pointee)
    if (empty(elem) || elem != msl_type_name(pointee)) {
        shader_error(ctx, at, "method `{mname}` parameter `{pname}` pointee type " +
            "{describe(pointee)} has no MSL pointer form")
        return ""
    }
    let space = ptr_arg_space(ctx, arg)
    if (empty(space)) {
        shader_error(ctx, at, "method `{mname}` pointer parameter `{pname}` has no traceable " +
            "address space - pass `addr(member[i])`, a pointer local, or a pointer parameter")
        return ""
    }
    return pointee.flags.constant ? "{space} const {elem}*" : "{space} {elem}*"
}

// Per-parameter binding, argument texts emitted under the CALLER's frame. Substitution when
// the shape allows it; a hoisted `_s<N>` decl otherwise (statement position only).
def private bind_method_args(var ctx : MslCtx; mfn : FunctionPtr; mname : string;
                             ei : ExprLooksLikeCall?; base : int; value_pos : bool;
                             var bind : SpliceBind) {
    bind.ok = true
    // infer pads defaulted arguments before the emitter sees the invoke, so the two counts always
    // agree and a defaulted parameter splices like any other — min() is bounds hygiene, not a gate
    let np = min(length(ei.arguments) - base, length(mfn.arguments) - 1)
    for (i in range(np)) {
        let pv = mfn.arguments[i + 1]
        let pt = pv._type
        let pname = string(pv.name)
        let arg = ei.arguments[i + base]
        if (pt == null) {
            shader_error(ctx, ei.at, "method `{mname}` parameter `{pname}` has no type")
            bind.ok = false
            continue
        }
        // das passes a POINTER by value — a `var` parameter walks its OWN copy. Substituting the
        // caller's text would advance the caller's pointer instead, and keep it advanced across
        // calls; so a writable pointer parameter takes a hoisted copy. A buffer parameter
        // (array / fixed array) is a reference either way and still substitutes.
        if (pt.baseType == Type.tPointer && !pt.flags.constant && !pt.flags.ref) {
            if (!arg_ptrish(arg)) {
                shader_error(ctx, ei.at, "method `{mname}` buffer/pointer parameter `{pname}` " +
                    "needs a member, pointer local, or addr() argument to splice")
                bind.ok = false
                continue
            }
            if (value_pos) {
                shader_error(ctx, ei.at, "method `{mname}` writable parameter `{pname}` cannot " +
                    "splice in value position - call it as a statement")
                bind.ok = false
                continue
            }
            let ptn = splice_ptr_local_type(ctx, pt, arg, mname, pname, ei.at)
            if (empty(ptn)) {
                bind.ok = false
                continue
            }
            let hn = "{msl_safe_name(pname)}_s{ctx.splice_seq}"
            note(ctx, "splice.param.hoist")
            bind.hoists |> push("{ptn} {hn} = {emit_value(ctx, arg)};")
            bind.binds[pname] = hn
            continue
        }
        if (pt.baseType == Type.tArray || pt.baseType == Type.tFixedArray || pt.baseType == Type.tPointer) {
            if (!arg_ptrish(arg)) {
                shader_error(ctx, ei.at, "method `{mname}` buffer/pointer parameter `{pname}` " +
                    "needs a member, pointer local, or addr() argument to splice")
                bind.ok = false
                continue
            }
            bind.binds[pname] = emit_value(ctx, arg)
            if (arg_single_ident(ctx, arg)) {
                bind.forbidden |> insert(bind.binds[pname])
            }
            continue
        }
        if (pt.flags.ref && !pt.flags.constant) {
            if (!arg_lvalue_shape(arg)) {
                shader_error(ctx, ei.at, "method `{mname}` `&` parameter `{pname}` needs an " +
                    "lvalue argument (variable, member, element)")
                bind.ok = false
                continue
            }
            bind.binds[pname] = emit_value(ctx, arg)
            if (arg_single_ident(ctx, arg)) {
                bind.forbidden |> insert(bind.binds[pname])
            }
            continue
        }
        let writable = !pt.flags.constant && !pt.flags.ref
        if (writable && value_pos) {
            shader_error(ctx, ei.at, "method `{mname}` writable parameter `{pname}` cannot " +
                "splice in value position - call it as a statement")
            bind.ok = false
            continue
        }
        if (reject_cpu_only_width(ctx, ei.at, pt)) {
            bind.ok = false
            continue
        }
        let tn = msl_type_name(pt)
        if (empty(tn)) {
            shader_error(ctx, ei.at, "method `{mname}` parameter `{pname}` type has no MSL form")
            bind.ok = false
            continue
        }
        if (!writable && arg_pure_text(ctx, arg)) {
            bind.binds[pname] = emit_value(ctx, arg)
            if (arg_single_ident(ctx, arg)) {
                bind.forbidden |> insert(bind.binds[pname])
            }
        } elif (value_pos) {
            if (body_var_refs(mfn.body, pname) > 1) {
                shader_error(ctx, ei.at, "method `{mname}` names parameter `{pname}` more than " +
                    "once - a computed argument cannot splice in value position; hoist it to " +
                    "a local first")
                bind.ok = false
                continue
            }
            bind.binds[pname] = "({emit_value(ctx, arg)})"
        } else {
            let hn = "{msl_safe_name(pname)}_s{ctx.splice_seq}"
            note(ctx, "splice.param.hoist")
            bind.hoists |> push(writable ? "{tn} {hn} = {emit_value(ctx, arg)};" : "const {tn} {hn} = {emit_value(ctx, arg)};")
            bind.binds[pname] = hn
        }
    }
}

// value-position splice: the (devirtualized) body must be a single `return <expr>` — the
// result is that expression under the param bindings, parenthesized
def private emit_invoke_value(var ctx : MslCtx; ei : ExprInvoke?) : string {
    let sc = self_call_of(ctx, ei)
    if (sc.base < 0) {
        shader_error(ctx, ei.at,
            "invoke has no MSL lowering - only method calls on the kernel's own self lower")
        return "/*invoke*/"
    }
    return emit_self_call_value(ctx, unsafe(reinterpret<ExprLooksLikeCall?>(ei)), sc)
}

def private emit_self_call_value(var ctx : MslCtx; ei : ExprLooksLikeCall?;
                                 sc : SelfCall) : string {
    let mname = sc.mname
    let mfn = resolve_self_call(ctx, sc, ei.at)
    if (mfn == null) {
        return "/*invoke {mname}*/"
    }
    let ret = lone_stmt(mfn.body) ?as ExprReturn
    if (ret == null || ret.subexpr == null) {
        shader_error(ctx, ei.at, "method `{mname}` used in value position must be a single " +
            "`return <expr>` body (arrow form) - call it as a statement instead")
        return "/*invoke {mname}*/"
    }
    ctx.splice_seq++
    var inscope bind = SpliceBind()
    bind_method_args(ctx, mfn, mname, ei, sc.base, true, bind)
    if (!bind.ok) {
        return "/*invoke {mname}*/"
    }
    var save_renames <- ctx.renames
    var save_forbidden <- ctx.splice_forbidden
    let save_self = ctx.self_name
    ctx.self_name = !empty(mfn.arguments) ? string(mfn.arguments[0].name) : ""
    ctx.renames <- bind.binds
    ctx.splice_forbidden <- bind.forbidden
    ctx.splice_depth++
    note(ctx, "splice.method.value")
    let text = "({emit_value(ctx, ret.subexpr)})"
    ctx.splice_depth--
    ctx.self_name = save_self
    ctx.renames <- save_renames
    ctx.splice_forbidden <- save_forbidden
    return text
}

// statement-position splice: `{ <hoisted binds>; <body> }`. Braces always — sequential splices
// may reuse local names. A body containing `return` splices only at a kernel tail-position
// site (a spliced return exits the whole kernel — correct exactly there).
def private emit_method_splice(var ctx : MslCtx; ei : ExprInvoke?; indent : string; var lines : array<string>) {
    let sc = self_call_of(ctx, ei)
    if (sc.base < 0) {
        shader_error(ctx, ei.at,
            "invoke has no MSL lowering - only method calls on the kernel's own self lower")
        return
    }
    emit_self_call_splice(ctx, unsafe(reinterpret<ExprLooksLikeCall?>(ei)), sc, indent, lines)
}

def private emit_self_call_splice(var ctx : MslCtx; ei : ExprLooksLikeCall?; sc : SelfCall;
                                  indent : string; var lines : array<string>) {
    let mname = sc.mname
    let mfn = resolve_self_call(ctx, sc, ei.at)
    if (mfn == null) {
        return
    }
    if (mfn.result != null && mfn.result.baseType != Type.tVoid) {
        shader_error(ctx, ei.at, "method `{mname}` returns a value its statement call discards - " +
            "splice it in value position, or make it void")
        return
    }
    if (!ctx.tail_ok && stmt_has_return(mfn.body)) {
        shader_error(ctx, ei.at, "method `{mname}` contains `return` but the call is not in " +
            "kernel tail position - a spliced return would exit the whole kernel")
        return
    }
    ctx.splice_seq++
    var inscope bind = SpliceBind()
    bind_method_args(ctx, mfn, mname, ei, sc.base, false, bind)
    if (!bind.ok) {
        return
    }
    var save_renames <- ctx.renames
    var save_ptrs <- ctx.ptrs
    var save_ptr_space <- ctx.ptr_space
    var save_forbidden <- ctx.splice_forbidden
    let save_self = ctx.self_name
    ctx.self_name = !empty(mfn.arguments) ? string(mfn.arguments[0].name) : ""
    ctx.renames <- bind.binds
    ctx.splice_forbidden <- bind.forbidden
    ctx.splice_depth++
    note(ctx, "splice.method")
    lines |> reserve(length(lines) + length(bind.hoists) + 2)
    lines |> push("{indent}\{")
    for (h in bind.hoists) {
        lines |> push("{indent}    {h}")
    }
    emit_stmt(ctx, mfn.body, indent + "    ", lines)
    lines |> push("{indent}\}")
    ctx.splice_depth--
    ctx.self_name = save_self
    ctx.renames <- save_renames
    ctx.ptrs <- save_ptrs
    ctx.ptr_space <- save_ptr_space
    ctx.splice_forbidden <- save_forbidden
}

def private base_is_self(ctx : MslCtx; e : Expression?) : bool {
    if (e == null) {
        return false
    }
    if (e is ExprRef2Value) {
        return base_is_self(ctx, (e as ExprRef2Value).subexpr)
    }
    let ev = e ?as ExprVar
    return ev != null && ev.name == ctx.self_name
}

// das field name when `e` is a self.<member> access, else ""
def private member_lookup(ctx : MslCtx; e : Expression?) : string {
    if (e == null) {
        return ""
    }
    if (e is ExprRef2Value) {
        return member_lookup(ctx, (e as ExprRef2Value).subexpr)
    }
    let ef = e ?as ExprField
    if (ef == null || !base_is_self(ctx, ef.value)) {
        return ""
    }
    let name = string(ef.name)
    return key_exists(ctx.members, name) ? name : ""
}

// The address space a pointer ARGUMENT actually points into, "" when the shape says nothing.
// Walks the three ways a kernel spells one: an inline `addr(member[i])`, a pointer local or
// parameter already banked in ptr_space, and `p + n` on top of either.
def private ptr_arg_space(ctx : MslCtx; e : Expression?) : string {
    if (e == null) {
        return ""
    }
    if (e is ExprRef2Value) {
        return ptr_arg_space(ctx, (e as ExprRef2Value).subexpr)
    }
    if (e is ExprCast) {
        return ptr_arg_space(ctx, (e as ExprCast).subexpr)
    }
    if (e is ExprRef2Ptr) {
        let sub = (e as ExprRef2Ptr).subexpr
        let mem = member_lookup(ctx, sub is ExprAt ? (sub as ExprAt).subexpr : sub)
        if (empty(mem)) {
            return ""
        }
        return (ctx.members?[mem]?.workgroup ?? false) ? "threadgroup" : "device"
    }
    if (e is ExprCall && call_base_name("{(e as ExprCall).name}") == "i_das_ptr_add") {
        return ptr_arg_space(ctx, (e as ExprCall).arguments[0])
    }
    if (e is ExprVar) {
        return ctx.ptr_space?[string((e as ExprVar).name)] ?? ""
    }
    return ""
}

// A pointer parameter declares its address space (unmarked = device); the argument's provenance
// derives one. They must agree — MSL has no conversion between spaces, and a mismatch would
// otherwise surface as a null pipeline at model load instead of a das error here.
def private check_ptr_arg(var ctx : MslCtx; pv : VariablePtr; arg : Expression?; at : LineInfo) {
    let pt = pv._type
    if (pt == null || pt.baseType != Type.tPointer) {
        return
    }
    let want = ptr_param_space(pv)
    let got = ptr_arg_space(ctx, arg)
    if (empty(got)) {
        shader_error(ctx, at, "argument bound to pointer parameter `{pv.name}` has no traceable " +
            "address space - pass `addr(member[i])`, a pointer local, or a pointer parameter")
    } elif (got != want) {
        shader_error(ctx, at, "pointer parameter `{pv.name}` is `{want}` but the argument points " +
            "into {got} memory - " +
            "{want == "device" ? "mark it `@threadgroup`" : "drop the `@threadgroup`"} " +
            "or pass a {want} pointer")
    }
}

// true when `e` (Ref2Value-peeled) indexes a packed 3-lane buffer member
def private is_packed_elem_at(ctx : MslCtx; e : Expression?) : bool {
    if (e == null) {
        return false
    }
    if (e is ExprRef2Value) {
        return is_packed_elem_at(ctx, (e as ExprRef2Value).subexpr)
    }
    if (!(e is ExprAt)) {
        return false
    }
    let pm = member_lookup(ctx, (e as ExprAt).subexpr)
    return ctx.members?[pm]?.packed ?? false
}

// true when a store target reaches INTO a packed 3-lane element (swizzle / component / nested
// index) — those have no sound MSL lowering through a packed_T3 lvalue, so they fail closed
def private lvalue_touches_packed(ctx : MslCtx; e : Expression?) : bool {
    if (e == null) {
        return false
    }
    if (e is ExprRef2Value) {
        return lvalue_touches_packed(ctx, (e as ExprRef2Value).subexpr)
    }
    if (e is ExprSwizzle) {
        return lvalue_touches_packed(ctx, (e as ExprSwizzle).value)
    }
    if (e is ExprAt) {
        return is_packed_elem_at(ctx, e) || lvalue_touches_packed(ctx, (e as ExprAt).subexpr)
    }
    return false
}

// Store-target emission: a WHOLE packed element is assignable (packed_T3 = T3 converts
// implicitly), so it emits raw — without this the value path would wrap the load in a plain-type
// ctor and the store would silently hit a temporary. Anything reaching INTO a packed element
// fails closed; everything else is the ordinary value path.
def private emit_store_target(var ctx : MslCtx; e : Expression?) : string {
    if (e != null && e is ExprRef2Value) {
        return emit_store_target(ctx, (e as ExprRef2Value).subexpr)
    }
    if (e != null && e is ExprAt && is_packed_elem_at(ctx, e)) {
        let ea = e as ExprAt
        let sub = emit_value(ctx, ea.subexpr)
        let idx = emit_value(ctx, ea.index)
        note(ctx, "store.packed")
        return "{sub}[{idx}]"
    }
    if (lvalue_touches_packed(ctx, e)) {
        shader_error(ctx, e.at, "component or swizzle writes into a packed 3-lane buffer element " +
            "are not supported - assign the whole element")
        return "/*packed store*/"
    }
    return emit_value(ctx, e)
}

// simdgroup_load(m, src, offset, stride) / simdgroup_store(m, dst, offset, stride): the buffer
// argument must be a kernel-class member — @ssbo (device) or @workgroup (threadgroup) for
// both — and lowers as `name + offset`. Element-type agreement is
// enforced upstream by the das overloads (the reference body indexes src/dst with the matrix's
// element type). A das pointer local (`var p = unsafe(addr(member[..]))`) is also accepted as
// the source/destination and lowers through the pointer.
def private emit_sgmat_load_store(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    let cname = call_base_name("{ec.name}")
    let isLoad = cname == "simdgroup_load"
    let nargs = length(ec.arguments)
    if (!(nargs == 4 || (isLoad && nargs == 5))) {
        shader_error(ctx, ec.at,
            "{cname} takes (matrix, buffer, offset, stride{isLoad ? "[, transpose]" : ""})")
        return
    }
    let sgname = sgmat_type_name(ec.arguments[0]._type)
    if (empty(sgname)) {
        shader_error(ctx, ec.at, "{cname} first argument must be a simdgroup matrix")
        return
    }
    // pointer-local source: simdgroup_load(m, p, off, stride) where p = unsafe(addr(member[..]))
    var parg = ec.arguments[1]
    if (parg != null && parg is ExprRef2Value) {
        parg = (parg as ExprRef2Value).subexpr
    }
    if (parg != null && parg is ExprVar && key_exists(ctx.ptrs, "{(parg as ExprVar).name}")) {
        let pn0 = "{(parg as ExprVar).name}"
        let pmem0 = ctx.ptrs[pn0]
        let pmm = ctx.members[pmem0]
        if (!isLoad) {
            shader_error(ctx, ec.at, "simdgroup_store through a das pointer is not supported - " +
                "store to the @ssbo member directly")
            return
        }
        let pmv = emit_value(ctx, ec.arguments[0])
        let poff = emit_value(ctx, ec.arguments[2])
        let pstride = emit_value(ctx, ec.arguments[3])
        let pcls = sgmat_census_class(sgmat_type_name(ec.arguments[0]._type))
        if (nargs == 5) {
            let ptv = emit_value(ctx, ec.arguments[4])
            note(ctx, "call.sgmat_load_ptr_t.{pcls}")
            lines |> push("{indent}{cname}({pmv}, {ctx.renames[pn0]} + ({poff}), {pstride}, ulong2(0), {ptv});")
            return
        }
        note(ctx, "call.sgmat_load_ptr.{pcls}")
        lines |> push("{indent}{cname}({pmv}, {ctx.renames[pn0]} + ({poff}), {pstride});")
        return
    }
    let mem = member_lookup(ctx, ec.arguments[1])
    if (empty(mem)) {
        shader_error(ctx, ec.at, "{cname} {isLoad ? "source" : "destination"} must be an @ssbo " +
            "or @workgroup member, or a das pointer local over one")
        return
    }
    let m = ctx.members[mem]
    if (m.uniform) {
        shader_error(ctx, ec.at, "{cname} cannot address a @uniform member - use an @ssbo buffer")
        return
    }
    let mv = emit_value(ctx, ec.arguments[0])
    let cls = sgmat_census_class(sgname)
    let off = emit_value(ctx, ec.arguments[2])
    let stride = emit_value(ctx, ec.arguments[3])
    if (nargs == 5) {   // the transpose-flag load: MSL's 5-arg form (origin 0, transpose_matrix)
        note(ctx, m.workgroup ? "call.sgmat_load_tg_t.{cls}" : "call.sgmat_load_t.{cls}")
        let tv = emit_value(ctx, ec.arguments[4])
        lines |> push("{indent}{cname}({mv}, {m.msl_name} + {off}, {stride}, ulong2(0), {tv});")
        return
    }
    if (isLoad) {
        note(ctx, m.workgroup ? "call.sgmat_load_tg.{cls}" : "call.sgmat_load.{cls}")
    } else {
        note(ctx, m.workgroup ? "call.sgmat_store_tg.{cls}" : "call.sgmat_store.{cls}")
    }
    lines |> push("{indent}{cname}({mv}, {m.msl_name} + {off}, {stride});")
}

// sgmat_to_half(d, s): f32 accumulator -> f16 matrix via the public thread_elements() view —
// simdgroup_store is same-type-only, so half stores of float accumulators convert through this
def private emit_sgmat_to_half(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 2
            || sgmat_type_name(ec.arguments[0]._type) != "simdgroup_half8x8"
            || sgmat_type_name(ec.arguments[1]._type) != "simdgroup_float8x8") {
        shader_error(ctx, ec.at, "sgmat_to_half takes (simdgroup_half8x8, simdgroup_float8x8)")
        return
    }
    let d = emit_value(ctx, ec.arguments[0])
    let s = emit_value(ctx, ec.arguments[1])
    note(ctx, "call.sgmat_to_half")
    // per-lane elementwise (8x8 over 32 lanes = 2 owned elements): the whole-vector
    // storage_type conversion crashes Apple's shader compiler (XPC_ERROR_CONNECTION_INTERRUPTED)
    lines |> push("{indent}for (ushort __sgh = 0; __sgh < 2; ++__sgh) \{ {d}.thread_elements()[__sgh] = half({s}.thread_elements()[__sgh]); \}")
}

// tg_store_half4(dst, idx, v): one aligned half4 vector store into a float16 @workgroup array —
// `*(threadgroup half4*)(dst + idx) = half4(v);` (idx % 4 == 0 by contract; 8-byte alignment)
def private emit_tg_store_half4(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 3) {
        shader_error(ctx, ec.at, "tg_store_half4 takes (workgroup array, index, float4)")
        return
    }
    let mem = member_lookup(ctx, ec.arguments[0])
    if (empty(mem)) {
        shader_error(ctx, ec.at, "tg_store_half4 destination must be a @workgroup member")
        return
    }
    let m = ctx.members[mem]
    if (!m.workgroup) {
        shader_error(ctx, ec.at, "tg_store_half4 destination must be a @workgroup member")
        return
    }
    if (m.elem != "half") {
        shader_error(ctx, ec.at,
            "tg_store_half4 destination must be a float16 workgroup array (got {m.elem})")
        return
    }
    let idx = emit_value(ctx, ec.arguments[1])
    let v = emit_value(ctx, ec.arguments[2])
    note(ctx, "call.tg_store_half4")
    lines |> push("{indent}*(threadgroup half4*)({m.msl_name} + ({idx})) = half4({v});")
}

// tg_store_float4(dst, idx, v): the float twin — `*(threadgroup float4*)(dst + idx) = v;`
// (idx % 4 == 0 by contract; 16-byte alignment)
def private emit_tg_store_float4(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 3) {
        shader_error(ctx, ec.at, "tg_store_float4 takes (workgroup array, index, float4)")
        return
    }
    let mem = member_lookup(ctx, ec.arguments[0])
    if (empty(mem)) {
        shader_error(ctx, ec.at, "tg_store_float4 destination must be a @workgroup member")
        return
    }
    let m = ctx.members[mem]
    if (!m.workgroup) {
        shader_error(ctx, ec.at, "tg_store_float4 destination must be a @workgroup member")
        return
    }
    if (m.elem != "float") {
        shader_error(ctx, ec.at,
            "tg_store_float4 destination must be a float workgroup array (got {m.elem})")
        return
    }
    let idx = emit_value(ctx, ec.arguments[1])
    let v = emit_value(ctx, ec.arguments[2])
    note(ctx, "call.tg_store_float4")
    lines |> push("{indent}*(threadgroup float4*)({m.msl_name} + ({idx})) = {v};")
}

// simdgroup_multiply_accumulate(d, a, b, c) / simdgroup_multiply(d, a, b) — argument-type combos
// are enforced upstream by the das overload set (all-f32, all-f16, and mac's mixed f32-acc/f16-ab)
def private emit_sgmat_multiply(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    let cname = call_base_name("{ec.name}")
    let isMac = cname == "simdgroup_multiply_accumulate"
    let want = isMac ? 4 : 3
    if (length(ec.arguments) != want) {
        shader_error(ctx, ec.at, "{cname} takes {want} simdgroup-matrix arguments")
        return
    }
    var classes, parts : array<string>
    for (arg in ec.arguments) {
        let sgname = sgmat_type_name(arg._type)
        if (empty(sgname)) {
            shader_error(ctx, arg.at, "{cname} arguments must be simdgroup matrices")
            return
        }
        classes |> push(sgmat_census_class(sgname))
        parts |> push(emit_value(ctx, arg))
    }
    let combo = (isMac && classes[0] == "f32" && classes[1] == "f16") ? "mixed" : classes[0]
    note(ctx, isMac ? "call.sgmat_mac.{combo}" : "call.sgmat_mul.{combo}")
    lines |> push("{indent}{cname}({join(parts, ", ")});")
}

// ===== statement emission =====

// ===== Metal-4 tensor ops (mpp::tensor_ops::matmul2d) =====
// Each tmm2d_* call lowers to ONE generated preamble helper (mangled by kind/m/n/sgs) holding
// the tensor_inline views + matmul2d op, and a plain call at the site. m/n/sgs must be
// call-site constants (the simdgroup-lane precedent). Layout contract in metal_builtins.das.
// Every descriptor sets relaxed_precision=true: false keeps the op off the tensor-unit fast
// path (measured 2-3x on M5); the int8 W sides are exact either way, the float-A bf/q8b
// sides ride the same measured-green flip. A future false reds REVIEW.das's descriptor
// cell - flip it only with that gate updated in the same change.

def private tmm2d_const_uint(var ctx : MslCtx; e : Expression?; what : string) : uint {
    var v = e
    if (v is ExprRef2Value) {
        v = (v as ExprRef2Value).subexpr
    }
    if (v is ExprConstUInt) {
        return (v as ExprConstUInt).value
    }
    shader_error(ctx, e.at, "tmm2d: {what} must be a compile-time uint constant")
    return 0u
}

[arch(at="../ARCHITECTURE_MATRIX_UNIT.md#tmm2d-staging")]
def private tmm2d_helper_text(kind : string; m, n, sgs : uint; bk : uint = 32u) : string {
    let name = bk == 32u ? "__das_tmm2d_{kind}_{int(m)}_{int(n)}_{int(sgs)}" : "__das_tmm2d_{kind}_{int(m)}_{int(n)}_{int(sgs)}_k{int(bk)}"
    let ct = "tensor<device int8_t, dextents<int32_t, 2>, tensor_inline>"
    if (kind == "bf" || kind == "bfh") {
        // bfh streams HALF activations — same operand-type contract as q8uh
        let bat = kind == "bfh" ? "half" : "float"
        return build_string() $(var w) {
            w |> write("static void {name}(device const {bat} * a, uint lda, device const ushort * bw, uint ldw, device float * c, uint ldc, uint kk) \{\n")
            w |> write("    auto A = tensor<device {bat}, dextents<int32_t, 2>, tensor_inline>((device {bat} *)a, dextents<int32_t, 2>(int(kk), {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
            w |> write("    auto W = tensor<device bfloat, dextents<int32_t, 2>, tensor_inline>((device bfloat *)bw, dextents<int32_t, 2>(int(kk), {int(n)}), metal::array<int32_t, 2>\{1, int(ldw)\});\n")
            w |> write("    auto C = tensor<device float, dextents<int32_t, 2>, tensor_inline>(c, dextents<int32_t, 2>({int(n)}, {int(m)}), metal::array<int32_t, 2>\{1, int(ldc)\});\n")
            w |> write("    constexpr auto d = matmul2d_descriptor({int(m)}, {int(n)}, static_cast<int>(dynamic_extent), false, true, true);\n")
            w |> write("    matmul2d<d, execution_simdgroups<{int(sgs)}>> op;\n")
            w |> write("    auto cT = op.get_destination_cooperative_tensor<decltype(A), decltype(W), float>();\n")
            w |> write("    op.run(A, W, cT);\n")
            w |> write("    cT.store(C);\n")
            w |> write("\}")
        }
    }
    if (kind == "hw" || kind == "hwh") {
        // all-device f16-W form (a pre-dequantized half panel): same single-run shape as bf,
        // W typed device half — no threadgroup staging anywhere, so the tg operand tax is out
        let bat = kind == "hwh" ? "half" : "float"
        return build_string() $(var w) {
            w |> write("static void {name}(device const {bat} * a, uint lda, device const half * wv, uint ldw, device float * c, uint ldc, uint kk) \{\n")
            w |> write("    auto A = tensor<device {bat}, dextents<int32_t, 2>, tensor_inline>((device {bat} *)a, dextents<int32_t, 2>(int(kk), {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
            w |> write("    auto W = tensor<device half, dextents<int32_t, 2>, tensor_inline>((device half *)wv, dextents<int32_t, 2>(int(kk), {int(n)}), metal::array<int32_t, 2>\{1, int(ldw)\});\n")
            w |> write("    auto C = tensor<device float, dextents<int32_t, 2>, tensor_inline>(c, dextents<int32_t, 2>({int(n)}, {int(m)}), metal::array<int32_t, 2>\{1, int(ldc)\});\n")
            w |> write("    constexpr auto d = matmul2d_descriptor({int(m)}, {int(n)}, static_cast<int>(dynamic_extent), false, true, true);\n")
            w |> write("    matmul2d<d, execution_simdgroups<{int(sgs)}>> op;\n")
            w |> write("    auto cT = op.get_destination_cooperative_tensor<decltype(A), decltype(W), float>();\n")
            w |> write("    op.run(A, W, cT);\n")
            w |> write("    cT.store(C);\n")
            w |> write("\}")
        }
    }
    if (kind == "q8b") {
        // interleaved-q8_0 W blocks (34B stride, quants pre-offset +2) x raw f32 activations:
        // f32 chunk accumulate, per-(col,chunk) W scale folded between chunks
        return build_string() $(var w) {
            w |> write("static void {name}(device const half * ws, device const char * wq, device const float * a, uint lda, device float * c, uint ldc, uint kk, uint ldwb) \{\n")
            w |> write("    constexpr auto d = matmul2d_descriptor({int(m)}, {int(n)}, 32, false, true, true);\n")
            w |> write("    matmul2d<d, execution_simdgroups<{int(sgs)}>> op;\n")
            w |> write("    auto C = tensor<device float, dextents<int32_t, 2>, tensor_inline>(c, dextents<int32_t, 2>({int(n)}, {int(m)}), metal::array<int32_t, 2>\{1, int(ldc)\});\n")
            w |> write("    const uint nb = kk / 32u;\n")
            w |> write("    auto A0 = tensor<device float, dextents<int32_t, 2>, tensor_inline>((device float *)a, dextents<int32_t, 2>(32, {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
            w |> write("    auto W0 = {ct}((device int8_t *)wq, dextents<int32_t, 2>(32, {int(n)}), metal::array<int32_t, 2>\{1, int(ldwb * 34u)\});\n")
            w |> write("    auto fT = op.get_destination_cooperative_tensor<decltype(A0), decltype(W0), float>();\n")
            w |> write("    for (uint16_t i = 0; i < fT.get_capacity(); ++i) \{ if (fT.is_valid_element(i)) fT[i] = 0.0f; \}\n")
            w |> write("    for (uint b = 0; b < nb; ++b) \{\n")
            w |> write("        auto A = tensor<device float, dextents<int32_t, 2>, tensor_inline>((device float *)(a + b * 32u), dextents<int32_t, 2>(32, {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
            w |> write("        auto W = {ct}((device int8_t *)(wq + b * 34u), dextents<int32_t, 2>(32, {int(n)}), metal::array<int32_t, 2>\{1, int(ldwb * 34u)\});\n")
            w |> write("        auto cT = op.get_destination_cooperative_tensor<decltype(A), decltype(W), float>();\n")
            w |> write("        op.run(A, W, cT);\n")
            w |> write("        for (uint16_t i = 0; i < cT.get_capacity(); ++i) \{ if (cT.is_valid_element(i)) \{\n")
            w |> write("            auto ids = cT.get_multidimensional_index(i);\n")
            w |> write("            fT[i] += cT[i] * float(ws[(uint(ids[0]) * ldwb + b) * 17u]);\n")
            w |> write("        \} \}\n")
            w |> write("    \}\n")
            w |> write("    fT.store(C);\n")
            w |> write("\}")
        }
    }
    if (kind == "q8u" || kind == "q8uh") {
        // interleaved-q8_0 W x raw activations, upstream-geometry walk: W dequantized to a
        // threadgroup f16 tile per 32-K chunk (scale folded AT STAGING, amortized over the m
        // activation rows), activations streamed straight from device memory, and ONE
        // multiply_accumulate cooperative C held across the whole K loop — no per-element
        // index/fold work anywhere in the hot path. q8uh streams HALF activations: a float A
        // operand keeps matmul2d off the native half x half path (measured 8-11% per GEMM)
        let at = kind == "q8uh" ? "half" : "float"
        if (bk == 128u) {
            return build_string() $(var w) {
                w |> write("static void {name}(threadgroup half * wt, device const half * ws, device const char * wq, device const {at} * a, uint lda, device float * c, uint ldc, uint kk, uint ldwb, uint tid) \{\n")
                w |> write("    constexpr auto d = matmul2d_descriptor({int(m)}, {int(n)}, static_cast<int>(dynamic_extent), false, true, true, matmul2d_descriptor::mode::multiply_accumulate);\n")
                w |> write("    matmul2d<d, execution_simdgroups<{int(sgs)}>> op;\n")
                w |> write("    using AT = tensor<device {at}, dextents<int32_t, 2>, tensor_inline>;\n")
                w |> write("    using WT = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;\n")
                w |> write("    auto cT = op.get_destination_cooperative_tensor<AT, WT, float>();\n")
                w |> write("    const uint nb = kk / 64u;\n")
                w |> write("    if (nb > 0u) \{\n")
                w |> write("        for (uint work = tid; work < {int(n)}u * 4u; work += {int(sgs * 32u)}u) \{\n")
                w |> write("            const uint col = work >> 2;\n")
                w |> write("            const uint sub = work & 3u;\n")
                w |> write("            const uint blk = col * ldwb + (sub >> 1);\n")
                w |> write("            const uint kh = (sub & 1u) * 16u;\n")
                w |> write("            const float sc = float(ws[blk * 17u]);\n")
                w |> write("            device const char * q = wq + blk * 34u + kh;\n")
                w |> write("            threadgroup half * dstp = wt + col * 72u + sub * 16u;\n")
                w |> write("            _Pragma(\"clang loop unroll(full)\") for (short i = 0; i < 16; ++i) \{ dstp[i] = half(float(q[i]) * sc); \}\n")
                w |> write("        \}\n")
                w |> write("    \}\n")
                w |> write("    for (uint b = 0; b < nb; ++b) \{\n")
                w |> write("        threadgroup_barrier(mem_flags::mem_threadgroup);\n")
                w |> write("        if (b + 1u < nb) \{\n")
                w |> write("            threadgroup half * nxt = wt + ((b + 1u) & 1u) * {int(n)}u * 72u;\n")
                w |> write("            for (uint work = tid; work < {int(n)}u * 4u; work += {int(sgs * 32u)}u) \{\n")
                w |> write("                const uint col = work >> 2;\n")
                w |> write("                const uint sub = work & 3u;\n")
                w |> write("                const uint blk = col * ldwb + (b + 1u) * 2u + (sub >> 1);\n")
                w |> write("                const uint kh = (sub & 1u) * 16u;\n")
                w |> write("                const float sc = float(ws[blk * 17u]);\n")
                w |> write("                device const char * q = wq + blk * 34u + kh;\n")
                w |> write("                threadgroup half * dstp = nxt + col * 72u + sub * 16u;\n")
                w |> write("                _Pragma(\"clang loop unroll(full)\") for (short i = 0; i < 16; ++i) \{ dstp[i] = half(float(q[i]) * sc); \}\n")
                w |> write("            \}\n")
                w |> write("        \}\n")
                w |> write("        auto A = AT((device {at} *)(a + b * 64u), dextents<int32_t, 2>(64, {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
                w |> write("        auto W = WT((threadgroup half *)(wt + (b & 1u) * {int(n)}u * 72u), dextents<int32_t, 2>(64, {int(n)}), metal::array<int32_t, 2>\{1, 72\});\n")
                w |> write("        op.run(A, W, cT);\n")
                w |> write("    \}\n")
                w |> write("    if ((kk & 32u) != 0u) \{\n")
                w |> write("        const uint b32 = nb * 2u;\n")
                w |> write("        threadgroup half * tail = wt + (nb & 1u) * {int(n)}u * 72u;\n")
                w |> write("        for (uint work = tid; work < {int(n)}u * 2u; work += {int(sgs * 32u)}u) \{\n")
                w |> write("            const uint col = work >> 1;\n")
                w |> write("            const uint kh = (work & 1u) * 16u;\n")
                w |> write("            const uint blk = col * ldwb + b32;\n")
                w |> write("            const float sc = float(ws[blk * 17u]);\n")
                w |> write("            device const char * q = wq + blk * 34u + kh;\n")
                w |> write("            threadgroup half * dstp = tail + col * 40u + kh;\n")
                w |> write("            _Pragma(\"clang loop unroll(full)\") for (short i = 0; i < 16; ++i) \{ dstp[i] = half(float(q[i]) * sc); \}\n")
                w |> write("        \}\n")
                w |> write("        threadgroup_barrier(mem_flags::mem_threadgroup);\n")
                w |> write("        auto A = AT((device {at} *)(a + nb * 64u), dextents<int32_t, 2>(32, {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
                w |> write("        auto W = WT((threadgroup half *)tail, dextents<int32_t, 2>(32, {int(n)}), metal::array<int32_t, 2>\{1, 40\});\n")
                w |> write("        op.run(A, W, cT);\n")
                w |> write("    \}\n")
                w |> write("    auto C = tensor<device float, dextents<int32_t, 2>, tensor_inline>(c, dextents<int32_t, 2>({int(n)}, {int(m)}), metal::array<int32_t, 2>\{1, int(ldc)\});\n")
                w |> write("    cT.store(C);\n")
                w |> write("\}")
            }
        }
        if (bk == 64u) {
            // 64-deep staged chunks: half the barriers per K walk (raced 5-11% per GEMM on
            // M5); wt is n*64; a kk % 64 == 32 K width finishes with one classic 32-chunk
            return build_string() $(var w) {
                w |> write("static void {name}(threadgroup half * wt, device const half * ws, device const char * wq, device const {at} * a, uint lda, device float * c, uint ldc, uint kk, uint ldwb, uint tid) \{\n")
                w |> write("    constexpr auto d = matmul2d_descriptor({int(m)}, {int(n)}, static_cast<int>(dynamic_extent), false, true, true, matmul2d_descriptor::mode::multiply_accumulate);\n")
                w |> write("    matmul2d<d, execution_simdgroups<{int(sgs)}>> op;\n")
                w |> write("    using AT = tensor<device {at}, dextents<int32_t, 2>, tensor_inline>;\n")
                w |> write("    using WT = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;\n")
                w |> write("    auto cT = op.get_destination_cooperative_tensor<AT, WT, float>();\n")
                w |> write("    const uint nb = kk / 64u;\n")
                w |> write("    for (uint b = 0; b < nb; ++b) \{\n")
                w |> write("        for (uint work = tid; work < {int(n)}u * 4u; work += {int(sgs * 32u)}u) \{\n")
                w |> write("            const uint col = work >> 2;\n")
                w |> write("            const uint sub = work & 3u;\n")
                w |> write("            const uint blk = col * ldwb + b * 2u + (sub >> 1);\n")
                w |> write("            const uint kh = (sub & 1u) * 16u;\n")
                w |> write("            const float sc = float(ws[blk * 17u]);\n")
                w |> write("            device const char * q = wq + blk * 34u + kh;\n")
                w |> write("            threadgroup half * dstp = wt + col * 72u + sub * 16u;\n")
                w |> write("            _Pragma(\"clang loop unroll(full)\") for (short i = 0; i < 16; ++i) \{ dstp[i] = half(float(q[i]) * sc); \}\n")
                w |> write("        \}\n")
                w |> write("        threadgroup_barrier(mem_flags::mem_threadgroup);\n")
                w |> write("        auto A = AT((device {at} *)(a + b * 64u), dextents<int32_t, 2>(64, {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
                w |> write("        auto W = WT((threadgroup half *)wt, dextents<int32_t, 2>(64, {int(n)}), metal::array<int32_t, 2>\{1, 72\});\n")
                w |> write("        op.run(A, W, cT);\n")
                w |> write("        threadgroup_barrier(mem_flags::mem_threadgroup);\n")
                w |> write("    \}\n")
                w |> write("    if ((kk & 32u) != 0u) \{\n")
                w |> write("        const uint b32 = nb * 2u;\n")
                w |> write("        for (uint work = tid; work < {int(n)}u * 2u; work += {int(sgs * 32u)}u) \{\n")
                w |> write("            const uint col = work >> 1;\n")
                w |> write("            const uint kh = (work & 1u) * 16u;\n")
                w |> write("            const uint blk = col * ldwb + b32;\n")
                w |> write("            const float sc = float(ws[blk * 17u]);\n")
                w |> write("            device const char * q = wq + blk * 34u + kh;\n")
                w |> write("            threadgroup half * dstp = wt + col * 40u + kh;\n")
                w |> write("            _Pragma(\"clang loop unroll(full)\") for (short i = 0; i < 16; ++i) \{ dstp[i] = half(float(q[i]) * sc); \}\n")
                w |> write("        \}\n")
                w |> write("        threadgroup_barrier(mem_flags::mem_threadgroup);\n")
                w |> write("        auto A = AT((device {at} *)(a + nb * 64u), dextents<int32_t, 2>(32, {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
                w |> write("        auto W = WT((threadgroup half *)wt, dextents<int32_t, 2>(32, {int(n)}), metal::array<int32_t, 2>\{1, 40\});\n")
                w |> write("        op.run(A, W, cT);\n")
                w |> write("        threadgroup_barrier(mem_flags::mem_threadgroup);\n")
                w |> write("    \}\n")
                w |> write("    auto C = tensor<device float, dextents<int32_t, 2>, tensor_inline>(c, dextents<int32_t, 2>({int(n)}, {int(m)}), metal::array<int32_t, 2>\{1, int(ldc)\});\n")
                w |> write("    cT.store(C);\n")
                w |> write("\}")
            }
        }
        return build_string() $(var w) {
            w |> write("static void {name}(threadgroup half * wt, device const half * ws, device const char * wq, device const {at} * a, uint lda, device float * c, uint ldc, uint kk, uint ldwb, uint tid) \{\n")
            w |> write("    constexpr auto d = matmul2d_descriptor({int(m)}, {int(n)}, static_cast<int>(dynamic_extent), false, true, true, matmul2d_descriptor::mode::multiply_accumulate);\n")
            w |> write("    matmul2d<d, execution_simdgroups<{int(sgs)}>> op;\n")
            w |> write("    using AT = tensor<device {at}, dextents<int32_t, 2>, tensor_inline>;\n")
            w |> write("    using WT = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;\n")
            w |> write("    auto cT = op.get_destination_cooperative_tensor<AT, WT, float>();\n")
            w |> write("    const uint nb = kk / 32u;\n")
            w |> write("    for (uint b = 0; b < nb; ++b) \{\n")
            w |> write("        for (uint work = tid; work < {int(n)}u * 2u; work += {int(sgs * 32u)}u) \{\n")
            w |> write("            const uint col = work >> 1;\n")
            w |> write("            const uint kh = (work & 1u) * 16u;\n")
            w |> write("            const uint blk = col * ldwb + b;\n")
            w |> write("            const float sc = float(ws[blk * 17u]);\n")
            w |> write("            device const char * q = wq + blk * 34u + kh;\n")
            w |> write("            threadgroup half * dstp = wt + col * 32u + kh;\n")
            w |> write("            _Pragma(\"clang loop unroll(full)\") for (short i = 0; i < 16; ++i) \{ dstp[i] = half(float(q[i]) * sc); \}\n")
            w |> write("        \}\n")
            w |> write("        threadgroup_barrier(mem_flags::mem_threadgroup);\n")
            w |> write("        auto A = AT((device {at} *)(a + b * 32u), dextents<int32_t, 2>(32, {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
            w |> write("        auto W = WT((threadgroup half *)wt, dextents<int32_t, 2>(32, {int(n)}));\n")
            w |> write("        op.run(A, W, cT);\n")
            w |> write("        threadgroup_barrier(mem_flags::mem_threadgroup);\n")
            w |> write("    \}\n")
            w |> write("    auto C = tensor<device float, dextents<int32_t, 2>, tensor_inline>(c, dextents<int32_t, 2>({int(n)}, {int(m)}), metal::array<int32_t, 2>\{1, int(ldc)\});\n")
            w |> write("    cT.store(C);\n")
            w |> write("\}")
        }
    }
    // q8 / q8_f16s: per-32-block exact int accumulate + scale fold in a float cooperative acc
    let wst = kind == "q8h" ? "device const ushort" : "device const float"
    let wsread = kind == "q8h" ? "float(as_type<half>(ws[uint(ids[0]) * ldws + b]))" : "ws[uint(ids[0]) * ldws + b]"
    return build_string() $(var w) {
        w |> write("static void {name}(device const char * aq, uint lda, device const float * as, uint ldas, device const char * wq, uint ldw, {wst} * ws, uint ldws, device float * c, uint ldc, uint kk) \{\n")
        w |> write("    constexpr auto d = matmul2d_descriptor({int(m)}, {int(n)}, 32, false, true, true);\n")
        w |> write("    matmul2d<d, execution_simdgroups<{int(sgs)}>> op;\n")
        w |> write("    auto C = tensor<device float, dextents<int32_t, 2>, tensor_inline>(c, dextents<int32_t, 2>({int(n)}, {int(m)}), metal::array<int32_t, 2>\{1, int(ldc)\});\n")
        w |> write("    auto A0 = {ct}((device int8_t *)aq, dextents<int32_t, 2>(32, {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
        w |> write("    auto W0 = {ct}((device int8_t *)wq, dextents<int32_t, 2>(32, {int(n)}), metal::array<int32_t, 2>\{1, int(ldw)\});\n")
        w |> write("    auto fT = op.get_destination_cooperative_tensor<decltype(A0), decltype(W0), float>();\n")
        w |> write("    for (uint16_t i = 0; i < fT.get_capacity(); ++i) \{ if (fT.is_valid_element(i)) fT[i] = 0.0f; \}\n")
        w |> write("    const uint nb = kk / 32u;\n")
        w |> write("    for (uint b = 0; b < nb; ++b) \{\n")
        w |> write("        auto A = {ct}((device int8_t *)(aq + b * 32u), dextents<int32_t, 2>(32, {int(m)}), metal::array<int32_t, 2>\{1, int(lda)\});\n")
        w |> write("        auto W = {ct}((device int8_t *)(wq + b * 32u), dextents<int32_t, 2>(32, {int(n)}), metal::array<int32_t, 2>\{1, int(ldw)\});\n")
        w |> write("        auto iT = op.get_destination_cooperative_tensor<decltype(A), decltype(W), int32_t>();\n")
        w |> write("        op.run(A, W, iT);\n")
        w |> write("        for (uint16_t i = 0; i < iT.get_capacity(); ++i) \{ if (iT.is_valid_element(i)) \{\n")
        w |> write("            auto ids = iT.get_multidimensional_index(i);\n")
        w |> write("            fT[i] += float(iT[i]) * as[uint(ids[1]) * ldas + b] * {wsread};\n")
        w |> write("        \} \}\n")
        w |> write("    \}\n")
        w |> write("    fT.store(C);\n")
        w |> write("\}")
    }
}

// acc arg (position 0 of every tg-protocol call) -> the das variable name, MSL-mangled
def private tg_acc_name(var ctx : MslCtx; e : Expression?) : string {
    var a = e
    if (a is ExprRef2Value) {
        a = (a as ExprRef2Value).subexpr
    }
    if (a is ExprVar) {
        return msl_safe_name(string((a as ExprVar).name))
    }
    shader_error(ctx, e.at, "tmm2d_tg_*: acc must be a plain local variable")
    return "__bad_acc"
}

def private emit_tmm2d_tg_begin(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 5) {
        shader_error(ctx, ec.at, "tmm2d_tg_begin takes exactly 5 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let m = tmm2d_const_uint(ctx, ec.arguments[1], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[2], "n (tile cols)")
    let sgs = tmm2d_const_uint(ctx, ec.arguments[3], "sgs (simdgroups)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[4], "kk (chunk K width)")
    if (m == 0u || n == 0u || sgs == 0u || kk == 0u) {
        return
    }
    var a0 = ec.arguments[0]
    if (a0 is ExprRef2Value) {
        a0 = (a0 as ExprRef2Value).subexpr
    }
    if (a0 is ExprVar) {
        ctx.tg_accs[string((a0 as ExprVar).name)] = "{int(m)}|{int(n)}|{int(sgs)}|{int(kk)}"
    }
    note(ctx, "call.tmm2d_tg_begin")
    lines |> push("{indent}constexpr auto __tgd_{acc} = matmul2d_descriptor({int(m)}, {int(n)}, {int(kk)}, false, true, true, matmul2d_descriptor::mode::multiply_accumulate);")
    lines |> push("{indent}matmul2d<__tgd_{acc}, execution_simdgroups<{int(sgs)}>> __tgop_{acc};")
    lines |> push("{indent}using __tgt_{acc} = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;")
    lines |> push("{indent}auto __tgf_{acc} = __tgop_{acc}.template get_destination_cooperative_tensor<__tgt_{acc}, __tgt_{acc}, float>();")
}

// one whole tile matmul with the result landing in THREADGROUP scratch (the fused-attention
// score tile: computed, softmaxed, and consumed without touching device memory). Fresh
// overwrite-mode op per call; both operands staged f16 tiles, kk a call-site constant.
def private emit_tmm2d_tile_tg(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 7) {
        shader_error(ctx, ec.at, "tmm2d_tile_tg takes exactly 7 arguments")
        return
    }
    let ta = emit_value(ctx, ec.arguments[0])
    let tb = emit_value(ctx, ec.arguments[1])
    let so = emit_value(ctx, ec.arguments[2])
    let m = tmm2d_const_uint(ctx, ec.arguments[3], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[4], "n (tile cols)")
    let sgs = tmm2d_const_uint(ctx, ec.arguments[5], "sgs (simdgroups)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[6], "kk (K width)")
    if (m == 0u || n == 0u || sgs == 0u || kk == 0u) {
        return
    }
    ctx.mpp_used = true
    note(ctx, "call.tmm2d_tile_tg")
    lines |> push("{indent}\{")
    lines |> push("{indent}    constexpr auto __tld = matmul2d_descriptor({int(m)}, {int(n)}, {int(kk)}, false, true, true);")
    lines |> push("{indent}    matmul2d<__tld, execution_simdgroups<{int(sgs)}>> __tlop;")
    lines |> push("{indent}    using __tlt = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;")
    lines |> push("{indent}    auto __A = __tlt((threadgroup half *){ta}, dextents<int32_t, 2>({int(kk)}, {int(m)}));")
    lines |> push("{indent}    auto __B = __tlt((threadgroup half *){tb}, dextents<int32_t, 2>({int(kk)}, {int(n)}));")
    lines |> push("{indent}    auto __c = __tlop.get_destination_cooperative_tensor<decltype(__A), decltype(__B), float>();")
    lines |> push("{indent}    __tlop.run(__A, __B, __c);")
    lines |> push("{indent}    auto __S = tensor<threadgroup float, dextents<int32_t, 2>, tensor_inline>((threadgroup float *){so}, dextents<int32_t, 2>({int(n)}, {int(m)}));")
    lines |> push("{indent}    __c.store(__S);")
    lines |> push("{indent}\}")
}

// per-row scale of the held accumulator: acc[r][j] *= f[r] — the online-softmax rescale and
// the final 1/sum in one primitive; each lane touches only elements it owns, no barrier
def private emit_tmm2d_tg_rowscale(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 4) {
        shader_error(ctx, ec.at, "tmm2d_tg_rowscale takes exactly 4 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let fp = emit_value(ctx, ec.arguments[1])
    let m = tmm2d_const_uint(ctx, ec.arguments[2], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[3], "n (tile cols)")
    if (m == 0u || n == 0u) {
        return
    }
    ctx.mpp_used = true
    note(ctx, "call.tmm2d_tg_rowscale")
    lines |> push("{indent}for (uint16_t __i = 0; __i < __tgf_{acc}.get_capacity(); ++__i) \{ if (__tgf_{acc}.is_valid_element(__i)) \{")
    lines |> push("{indent}    auto __ids = __tgf_{acc}.get_multidimensional_index(__i);")
    lines |> push("{indent}    __tgf_{acc}[__i] *= ({fp})[__ids[1]];")
    lines |> push("{indent}\} \}")
}

// the nt flavor: transpose_right=false — the B tile is staged in its NATURAL [kk][n] memory
// order (V rows land with coalesced copies, no transpose gather); pairs begin_nt/step_nt
def private emit_tmm2d_tg_begin_nt(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 5) {
        shader_error(ctx, ec.at, "tmm2d_tg_begin_nt takes exactly 5 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let m = tmm2d_const_uint(ctx, ec.arguments[1], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[2], "n (tile cols)")
    let sgs = tmm2d_const_uint(ctx, ec.arguments[3], "sgs (simdgroups)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[4], "kk (chunk K width)")
    if (m == 0u || n == 0u || sgs == 0u || kk == 0u) {
        return
    }
    var a0 = ec.arguments[0]
    if (a0 is ExprRef2Value) {
        a0 = (a0 as ExprRef2Value).subexpr
    }
    if (a0 is ExprVar) {
        ctx.tg_accs[string((a0 as ExprVar).name)] = "{int(m)}|{int(n)}|{int(sgs)}|{int(kk)}"
    }
    note(ctx, "call.tmm2d_tg_begin_nt")
    lines |> push("{indent}constexpr auto __tgd_{acc} = matmul2d_descriptor({int(m)}, {int(n)}, {int(kk)}, false, false, true, matmul2d_descriptor::mode::multiply_accumulate);")
    lines |> push("{indent}matmul2d<__tgd_{acc}, execution_simdgroups<{int(sgs)}>> __tgop_{acc};")
    lines |> push("{indent}using __tgt_{acc} = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;")
    lines |> push("{indent}auto __tgf_{acc} = __tgop_{acc}.template get_destination_cooperative_tensor<__tgt_{acc}, __tgt_{acc}, float>();")
}

def private emit_tmm2d_tg_step_nt(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 6) {
        shader_error(ctx, ec.at, "tmm2d_tg_step_nt takes exactly 6 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let ta = emit_value(ctx, ec.arguments[1])
    let tb = emit_value(ctx, ec.arguments[2])
    let m = tmm2d_const_uint(ctx, ec.arguments[3], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[4], "n (tile cols)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[5], "kk (chunk K width)")
    if (m == 0u || n == 0u || kk == 0u) {
        return
    }
    note(ctx, "call.tmm2d_tg_step_nt")
    lines |> push("{indent}\{")
    lines |> push("{indent}    auto __A = __tgt_{acc}((threadgroup half *){ta}, dextents<int32_t, 2>({int(kk)}, {int(m)}));")
    lines |> push("{indent}    auto __B = __tgt_{acc}((threadgroup half *){tb}, dextents<int32_t, 2>({int(n)}, {int(kk)}));")
    lines |> push("{indent}    __tgop_{acc}.run(__A, __B, __tgf_{acc});")
    lines |> push("{indent}\}")
}


// deva+nt: A streams from device f32 (row stride lda), B staged NATURAL [kk][n] tg f16 —
// the AV-shape step (P streamed, V rows coalesced)
def private emit_tmm2d_tg_begin_devant(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (!ctx.float_a_ok) {
        shader_error(ctx, ec.at, "tmm2d_tg_begin_devant: this flavor streams a FLOAT A operand " +
            "by construction (off the native half path, measured 8-11% per GEMM) - license the " +
            "deliberate f32 form with [metal_kernel(float_a_ok=true)], or use the deva flavor " +
            "with an f16 stream")
    }
    if (length(ec.arguments) != 5) {
        shader_error(ctx, ec.at, "tmm2d_tg_begin_devant takes exactly 5 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let m = tmm2d_const_uint(ctx, ec.arguments[1], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[2], "n (tile cols)")
    let sgs = tmm2d_const_uint(ctx, ec.arguments[3], "sgs (simdgroups)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[4], "kk (chunk K width)")
    if (m == 0u || n == 0u || sgs == 0u || kk == 0u) {
        return
    }
    var a0 = ec.arguments[0]
    if (a0 is ExprRef2Value) {
        a0 = (a0 as ExprRef2Value).subexpr
    }
    if (a0 is ExprVar) {
        ctx.tg_accs[string((a0 as ExprVar).name)] = "{int(m)}|{int(n)}|{int(sgs)}|{int(kk)}"
    }
    note(ctx, "call.tmm2d_tg_begin_devant")
    lines |> push("{indent}constexpr auto __tgd_{acc} = matmul2d_descriptor({int(m)}, {int(n)}, static_cast<int>(dynamic_extent), false, false, true, matmul2d_descriptor::mode::multiply_accumulate);")
    lines |> push("{indent}matmul2d<__tgd_{acc}, execution_simdgroups<{int(sgs)}>> __tgop_{acc};")
    lines |> push("{indent}using __tgt_{acc} = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;")
    lines |> push("{indent}using __tgta_{acc} = tensor<device float, dextents<int32_t, 2>, tensor_inline>;")
    lines |> push("{indent}auto __tgf_{acc} = __tgop_{acc}.template get_destination_cooperative_tensor<__tgta_{acc}, __tgt_{acc}, float>();")
}

def private emit_tmm2d_tg_step_devant(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 7) {
        shader_error(ctx, ec.at, "tmm2d_tg_step_devant takes exactly 7 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let ap = emit_value(ctx, ec.arguments[1])
    let lda = emit_value(ctx, ec.arguments[2])
    let tb = emit_value(ctx, ec.arguments[3])
    let m = tmm2d_const_uint(ctx, ec.arguments[4], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[5], "n (tile cols)")
    let kk = emit_value(ctx, ec.arguments[6])   // RUNTIME K — the begin_devant descriptor is dynamic_extent
    if (m == 0u || n == 0u) {
        return
    }
    note(ctx, "call.tmm2d_tg_step_devant")
    lines |> push("{indent}\{")
    lines |> push("{indent}    auto __A = __tgta_{acc}((device float *)({ap}), dextents<int32_t, 2>(int({kk}), {int(m)}), metal::array<int32_t, 2>\{1, int({lda})\});")
    lines |> push("{indent}    auto __B = __tgt_{acc}((threadgroup half *){tb}, dextents<int32_t, 2>({int(n)}, int({kk})));")
    lines |> push("{indent}    __tgop_{acc}.run(__A, __B, __tgf_{acc});")
    lines |> push("{indent}\}")
}

// the A-stream element type of a deva-family call: the das overload resolves by the pointer's
// pointee, and the emitted operand tensor follows it — float16 = the converted half panel
// (a float A operand keeps matmul2d off the native half x half path)
//! the A stream's pointee picks the half or float lowering; any other pointee is refused -
//! the generic builtins bind any pointer type, the emitter is the gate
def private tmm2d_a_elem(var ctx : MslCtx; e : Expression?) : string {
    let t = e._type
    if (t != null && t.firstType != null && t.firstType.baseType == Type.tFloat16) {
        return "half"
    }
    if (t == null || t.firstType == null || t.firstType.baseType != Type.tFloat) {
        shader_error(ctx, e.at, "tmm2d: the A operand streams float or float16 activations, not " +
            "{t != null && t.firstType != null ? describe(t.firstType) : "an untyped pointer"}")
    }
    return "float"
}

// the deva flavor: destination typed <device A, threadgroup-half B> — activations stream
// straight from device memory (the measured M5 fast path), only W is staged. Arg 1 is the A
// TYPE WITNESS: the destination cooperative tensor's layout is parameterized by the A element
// type, so the begin must type the operand the steps will stream.
def private emit_tmm2d_tg_begin_deva(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (tmm2d_a_elem(ctx, ec.arguments[1]) == "float" && !ctx.float_a_ok) {
        shader_error(ctx, ec.at, "tmm2d_tg_begin_deva: FLOAT A operand keeps matmul2d off the " +
            "native half path (measured 8-11% per GEMM) - stamp a float16 XT twin, or license " +
            "the deliberate f32 fallback with [metal_kernel(float_a_ok=true)]")
    }
    if (length(ec.arguments) != 6) {
        shader_error(ctx, ec.at, "tmm2d_tg_begin_deva takes exactly 6 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let at = tmm2d_a_elem(ctx, ec.arguments[1])
    let m = tmm2d_const_uint(ctx, ec.arguments[2], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[3], "n (tile cols)")
    let sgs = tmm2d_const_uint(ctx, ec.arguments[4], "sgs (simdgroups)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[5], "kk (chunk K width)")
    if (m == 0u || n == 0u || sgs == 0u || kk == 0u) {
        return
    }
    var a0 = ec.arguments[0]
    if (a0 is ExprRef2Value) {
        a0 = (a0 as ExprRef2Value).subexpr
    }
    if (a0 is ExprVar) {
        ctx.tg_accs[string((a0 as ExprVar).name)] = "{int(m)}|{int(n)}|{int(sgs)}|{int(kk)}|{at}"
    }
    note(ctx, "call.tmm2d_tg_begin_deva")
    lines |> push("{indent}constexpr auto __tgd_{acc} = matmul2d_descriptor({int(m)}, {int(n)}, {int(kk)}, false, true, true, matmul2d_descriptor::mode::multiply_accumulate);")
    lines |> push("{indent}matmul2d<__tgd_{acc}, execution_simdgroups<{int(sgs)}>> __tgop_{acc};")
    lines |> push("{indent}using __tgt_{acc} = tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;")
    lines |> push("{indent}using __tgta_{acc} = tensor<device {at}, dextents<int32_t, 2>, tensor_inline>;")
    lines |> push("{indent}auto __tgf_{acc} = __tgop_{acc}.template get_destination_cooperative_tensor<__tgta_{acc}, __tgt_{acc}, float>();")
}

[arch(at="../ARCHITECTURE_MATRIX_UNIT.md#tmm2d-staging")]
def private emit_tmm2d_tg_step_deva(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 7) {
        shader_error(ctx, ec.at, "tmm2d_tg_step_deva takes exactly 7 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let at = tmm2d_a_elem(ctx, ec.arguments[1])
    let ap = emit_value(ctx, ec.arguments[1])
    let lda = emit_value(ctx, ec.arguments[2])
    let tb = emit_value(ctx, ec.arguments[3])
    let m = tmm2d_const_uint(ctx, ec.arguments[4], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[5], "n (tile cols)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[6], "kk (chunk K width)")
    if (m == 0u || n == 0u || kk == 0u) {
        return
    }
    let witness = ctx.tg_accs?[acc] ?? ""
    if (!empty(witness) && !(witness |> ends_with("|{at}"))) {
        // begin typed the destination's A operand from ITS pointer; a step streaming the other
        // element type emits an MSL template error at PSO compile with no das-level trace
        shader_error(ctx, ec.at, "tmm2d_tg_step_deva: A stream is {at} but tmm2d_tg_begin_deva's " +
            "witness typed {witness} - begin and steps must stream the same element type")
    }
    note(ctx, "call.tmm2d_tg_step_deva")
    let ldb = kk == 64u ? 72u : kk
    lines |> push("{indent}\{")
    lines |> push("{indent}    auto __A = __tgta_{acc}((device {at} *)({ap}), dextents<int32_t, 2>({int(kk)}, {int(m)}), metal::array<int32_t, 2>\{1, int({lda})\});")
    lines |> push("{indent}    auto __B = __tgt_{acc}((threadgroup half *){tb}, dextents<int32_t, 2>({int(kk)}, {int(n)}), metal::array<int32_t, 2>\{1, {int(ldb)}\});")
    lines |> push("{indent}    __tgop_{acc}.run(__A, __B, __tgf_{acc});")
    lines |> push("{indent}\}")
}

//! a devab operand streams float16 and nothing else: the flavor exists for the native half x half path
def private tmm2d_devab_half(var ctx : MslCtx; e : Expression?; what : string) {
    let t = e._type
    if (t == null || t.firstType == null || t.firstType.baseType != Type.tFloat16) {
        shader_error(ctx, e.at, "tmm2d devab: the {what} operand is a device float16 stream, not " +
            "{t != null && t.firstType != null ? describe(t.firstType) : "an untyped pointer"} - " +
            "write the operand's half twin first")
    }
}

[arch(at="../ARCHITECTURE_MATRIX_UNIT.md#tmm2d-device-pair")]
def private emit_tmm2d_tg_begin_devab(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>; natural_b : bool) {
    let cname = natural_b ? "tmm2d_tg_begin_devabnt" : "tmm2d_tg_begin_devab"
    if (length(ec.arguments) != 4) {
        shader_error(ctx, ec.at, "{cname} takes exactly 4 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let m = tmm2d_const_uint(ctx, ec.arguments[1], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[2], "n (tile cols)")
    let sgs = tmm2d_const_uint(ctx, ec.arguments[3], "sgs (simdgroups)")
    if (m == 0u || n == 0u || sgs == 0u) {
        return
    }
    var a0 = ec.arguments[0]
    if (a0 is ExprRef2Value) {
        a0 = (a0 as ExprRef2Value).subexpr
    }
    if (a0 is ExprVar) {
        ctx.tg_accs[string((a0 as ExprVar).name)] = "{int(m)}|{int(n)}|{int(sgs)}|dyn"
    }
    note(ctx, "call.{cname}")
    lines |> push("{indent}constexpr auto __tgd_{acc} = matmul2d_descriptor({int(m)}, {int(n)}, static_cast<int>(dynamic_extent), false, {natural_b ? "false" : "true"}, true, matmul2d_descriptor::mode::multiply_accumulate);")
    lines |> push("{indent}matmul2d<__tgd_{acc}, execution_simdgroups<{int(sgs)}>> __tgop_{acc};")
    lines |> push("{indent}using __tgta_{acc} = tensor<device half, dextents<int32_t, 2>, tensor_inline>;")
    lines |> push("{indent}auto __tgf_{acc} = __tgop_{acc}.template get_destination_cooperative_tensor<__tgta_{acc}, __tgta_{acc}, float>();")
}

[arch(at="../ARCHITECTURE_MATRIX_UNIT.md#tmm2d-device-pair")]
def private emit_tmm2d_tg_step_devab(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>; natural_b : bool) {
    let cname = natural_b ? "tmm2d_tg_step_devabnt" : "tmm2d_tg_step_devab"
    if (length(ec.arguments) != 8) {
        shader_error(ctx, ec.at, "{cname} takes exactly 8 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    tmm2d_devab_half(ctx, ec.arguments[1], "A")
    tmm2d_devab_half(ctx, ec.arguments[3], "B")
    let ap = emit_value(ctx, ec.arguments[1])
    let lda = emit_value(ctx, ec.arguments[2])
    let bp = emit_value(ctx, ec.arguments[3])
    let ldb = emit_value(ctx, ec.arguments[4])
    let m = tmm2d_const_uint(ctx, ec.arguments[5], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[6], "n (tile cols)")
    let kk = emit_value(ctx, ec.arguments[7])
    if (m == 0u || n == 0u) {
        return
    }
    note(ctx, "call.{cname}")
    let bext = natural_b ? "{int(n)}, int({kk})" : "int({kk}), {int(n)}"
    lines |> push("{indent}\{")
    lines |> push("{indent}    auto __A = __tgta_{acc}((device half *)({ap}), dextents<int32_t, 2>(int({kk}), {int(m)}), metal::array<int32_t, 2>\{1, int({lda})\});")
    lines |> push("{indent}    auto __B = __tgta_{acc}((device half *)({bp}), dextents<int32_t, 2>({bext}), metal::array<int32_t, 2>\{1, int({ldb})\});")
    lines |> push("{indent}    __tgop_{acc}.run(__A, __B, __tgf_{acc});")
    lines |> push("{indent}\}")
}

[arch(at="../ARCHITECTURE_MATRIX_UNIT.md#tmm2d-register-left")]
def private emit_tmm2d_rx_begin(var ctx : MslCtx; ec : ExprCall?; indent : string;
                                var lines : array<string>; int8_left : bool) {
    let cname = int8_left ? "tmm2d_rx_begin_i8" : "tmm2d_rx_begin"
    if (length(ec.arguments) != 6) {
        shader_error(ctx, ec.at, "{cname} takes exactly 6 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    tmm2d_devab_half(ctx, ec.arguments[1], "x table")
    let xp = emit_value(ctx, ec.arguments[1])
    let kd = emit_value(ctx, ec.arguments[2])
    let m = tmm2d_const_uint(ctx, ec.arguments[3], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[4], "n (tile cols)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[5], "kk (product depth)")
    if (m == 0u || n == 0u || kk == 0u) {
        shader_error(ctx, ec.at,
            "{cname}: m, n and kk must be non-zero compile-time uint constants")
        return
    }
    var a0 = ec.arguments[0]
    if (a0 is ExprRef2Value) {
        a0 = (a0 as ExprRef2Value).subexpr
    }
    if (a0 is ExprVar) {
        let flavor = int8_left ? "rx8" : "rx"
        ctx.tg_accs[string((a0 as ExprVar).name)] = "{int(m)}|{int(n)}|{int(kk)}|{flavor}"
    }
    note(ctx, "call.{cname}")
    let left_t = int8_left ? "int8_t" : "half"
    let mode = "matmul2d_descriptor::mode::multiply"
    let desc = "matmul2d_descriptor({int(m)}, {int(n)}, {int(kk)}, false, true, true, {mode})"
    lines |> push("{indent}constexpr auto __tgd_{acc} = {desc};")
    lines |> push("{indent}matmul2d<__tgd_{acc}, execution_simdgroup> __tgop_{acc};")
    lines |> push("{indent}auto __tgl_{acc} = __tgop_{acc}.template " +
        "get_left_input_cooperative_tensor<{left_t}, half, float>();")
    lines |> push("{indent}auto __tgx_{acc} = tensor<device half, dextents<int32_t, 2>, " +
        "tensor_inline>((device half *)({xp}), dextents<int32_t, 2>(int({kd}), {int(n)}));")
    lines |> push("{indent}auto __tgs_{acc} = __tgx_{acc}.template " +
        "slice<{int(kk)}, {int(n)}>(0, 0);")
    lines |> push("{indent}auto __tgf_{acc} = __tgop_{acc}.template " +
        "get_destination_cooperative_tensor<decltype(__tgl_{acc}), " +
        "decltype(__tgs_{acc}), float>();")
}

//! the begin witness of the rx product `a`: its "m|n|kk|flavor"
//! fields, empty where no rx begin opened it
def private rx_witness(ctx : MslCtx; a : Expression?) : array<string> {
    var a0 = a
    if (a0 is ExprRef2Value) {
        a0 = (a0 as ExprRef2Value).subexpr
    }
    let witness = a0 is ExprVar ? (ctx.tg_accs?[string((a0 as ExprVar).name)] ?? "") : ""
    var parts <- split(witness, "|")
    if (length(parts) != 4 || (parts[3] != "rx" && parts[3] != "rx8"
            && !starts_with(parts[3], "rxp") && parts[3] != "dt" && parts[3] != "rr")) {
        parts |> clear()
    }
    return <- parts
}

//! false, after a shader error, where `cname`'s accumulator was not
//! begun by an rx begin (`tmm2d_rx_begin` / `_i8`)
def private rx_begun_ok(var ctx : MslCtx; ec : ExprCall?; cname : string) : bool {
    var inscope parts <- rx_witness(ctx, ec.arguments[0])
    if (length(parts) != 4) {
        let acc0 = tg_acc_name(ctx, ec.arguments[0])
        shader_error(ctx, ec.at, "{cname}: `{acc0}` was not begun by tmm2d_rx_begin")
        return false
    }
    return true
}

//! false, after a shader error, where the fill `cname`'s rx product
//! was not begun, or was begun with left elements other than `flavor`
//! ("rx" half, "rx8" int8)
def private rx_fill_flavor_ok(var ctx : MslCtx; ec : ExprCall?; cname, flavor : string) : bool {
    return false if (!rx_begun_ok(ctx, ec, cname))
    var inscope parts <- rx_witness(ctx, ec.arguments[0])
    if (parts[3] == "dt") {
        let acc0 = tg_acc_name(ctx, ec.arguments[0])
        shader_error(ctx, ec.at, ("{cname}: `{acc0}` was begun by tmm2d_dt_begin, " +
            "whose left operand is a device table"))
        return false
    }
    if ((parts[3] == "rx8" ? "rx8" : "rx") != flavor) {
        let begun = parts[3] == "rx8" ? "int8" : "half"
        let acc0 = tg_acc_name(ctx, ec.arguments[0])
        shader_error(ctx, ec.at, "{cname}: `{acc0}` was begun with {begun} left elements")
        return false
    }
    return true
}

//! the rxp begin: the rx product's operator and left operand, its
//! right operand a strided device tensor a run names
def private emit_tmm2d_rxp_begin(var ctx : MslCtx; ec : ExprCall?; indent : string;
                                 var lines : array<string>; natural_b, tg_b : bool) {
    let cname = "tmm2d_rxp_begin{tg_b ? "_tg" : ""}{natural_b ? "_nt" : ""}"
    if (length(ec.arguments) != 4) {
        shader_error(ctx, ec.at, "{cname} takes exactly 4 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let m = tmm2d_const_uint(ctx, ec.arguments[1], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[2], "n (tile cols)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[3], "kk (product depth)")
    if (m == 0u || n == 0u || kk == 0u) {
        shader_error(ctx, ec.at,
            "{cname}: m, n and kk must be non-zero compile-time uint constants")
        return
    }
    var a0 = ec.arguments[0]
    if (a0 is ExprRef2Value) {
        a0 = (a0 as ExprRef2Value).subexpr
    }
    if (a0 is ExprVar) {
        ctx.tg_accs[string((a0 as ExprVar).name)] = ("{int(m)}|{int(n)}|{int(kk)}|rxp" +
            "{tg_b ? "t" : ""}{natural_b ? "n" : ""}")
    }
    ctx.mpp_used = true
    note(ctx, "call.{cname}")
    let tb = natural_b ? "false" : "true"
    lines |> push("{indent}constexpr auto __tgd_{acc} = " +
        "matmul2d_descriptor({int(m)}, {int(n)}, {int(kk)}, false, {tb}, true, " +
        "matmul2d_descriptor::mode::multiply);")
    lines |> push("{indent}matmul2d<__tgd_{acc}, execution_simdgroup> __tgop_{acc};")
    lines |> push("{indent}auto __tgl_{acc} = __tgop_{acc}.template " +
        "get_left_input_cooperative_tensor<half, half, float>();")
    lines |> push("{indent}using __tgx_{acc} = tensor<{tg_b ? "threadgroup" : "device"} half, " +
        "dextents<int32_t, 2>, tensor_inline>;")
    lines |> push("{indent}auto __tgf_{acc} = __tgop_{acc}.template " +
        "get_destination_cooperative_tensor<decltype(__tgl_{acc}), __tgx_{acc}, float>();")
}

def private emit_tmm2d_rxp_run(var ctx : MslCtx; ec : ExprCall?; indent : string;
                               var lines : array<string>) {
    if (length(ec.arguments) != 3) {
        shader_error(ctx, ec.at, "tmm2d_rxp_run takes exactly 3 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    var inscope parts <- rx_witness(ctx, ec.arguments[0])
    if (length(parts) != 4 || !starts_with(parts[3], "rxp")) {
        shader_error(ctx, ec.at, "tmm2d_rxp_run: `{acc}` was not begun by tmm2d_rxp_begin")
        return
    }
    let space = starts_with(parts[3], "rxpt") ? "threadgroup" : "device"
    //! a staged tile is halves under whatever words the threadgroup
    //! copied it in
    if (space == "device") {
        tmm2d_devab_half(ctx, ec.arguments[1], "right")
    }
    let bp = emit_value(ctx, ec.arguments[1])
    let ldb = emit_value(ctx, ec.arguments[2])
    note(ctx, "call.tmm2d_rxp_run")
    let bext = ends_with(parts[3], "n") ? "{parts[1]}, {parts[2]}" : "{parts[2]}, {parts[1]}"
    lines |> push("{indent}\{")
    lines |> push("{indent}    auto __B = __tgx_{acc}(({space} half *)({bp}), " +
        "dextents<int32_t, 2>({bext}), metal::array<int32_t, 2>\{1, int({ldb})\});")
    lines |> push("{indent}    __tgop_{acc}.run(__tgl_{acc}, __B, __tgf_{acc});")
    lines |> push("{indent}\}")
}

//! the dt and rr begins: the operator, the operand types a run binds
//! or the lanes fill, and the destination
[arch(at="../ARCHITECTURE_MATRIX_UNIT.md#tmm2d-register-left")]
def private emit_tmm2d_dtrr_begin(var ctx : MslCtx; ec : ExprCall?; indent : string;
                                  var lines : array<string>; rr : bool) {
    let cname = rr ? "tmm2d_rr_begin" : "tmm2d_dt_begin"
    if (length(ec.arguments) != 4) {
        shader_error(ctx, ec.at, "{cname} takes exactly 4 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let m = tmm2d_const_uint(ctx, ec.arguments[1], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[2], "n (tile cols)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[3], "kk (product depth)")
    if (m == 0u || n == 0u || kk == 0u) {
        shader_error(ctx, ec.at,
            "{cname}: m, n and kk must be non-zero compile-time uint constants")
        return
    }
    if (rr && m != 32u && n != 32u && kk != 32u) {
        shader_error(ctx, ec.at,
            "{cname}: a product of two register operands needs a 32 among m, n and kk")
        return
    }
    var a0 = ec.arguments[0]
    if (a0 is ExprRef2Value) {
        a0 = (a0 as ExprRef2Value).subexpr
    }
    if (a0 is ExprVar) {
        ctx.tg_accs[string((a0 as ExprVar).name)] = "{int(m)}|{int(n)}|{int(kk)}|{rr ? "rr" : "dt"}"
    }
    ctx.mpp_used = true
    note(ctx, "call.{cname}")
    let mode = rr ? "multiply_accumulate" : "multiply"
    let tb = rr ? "false" : "true"
    lines |> push("{indent}constexpr auto __tgd_{acc} = " +
        "matmul2d_descriptor({int(m)}, {int(n)}, {int(kk)}, false, {tb}, true, " +
        "matmul2d_descriptor::mode::{mode});")
    lines |> push("{indent}matmul2d<__tgd_{acc}, execution_simdgroup> __tgop_{acc};")
    if (rr) {
        lines |> push("{indent}auto __tgl_{acc} = __tgop_{acc}.template " +
            "get_left_input_cooperative_tensor<half, half, float>();")
        lines |> push("{indent}auto __tgr_{acc} = __tgop_{acc}.template " +
            "get_right_input_cooperative_tensor<half, half, float>();")
        lines |> push("{indent}auto __tgf_{acc} = __tgop_{acc}.template " +
            "get_destination_cooperative_tensor<decltype(__tgl_{acc}), " +
            "decltype(__tgr_{acc}), float>();")
    } else {
        lines |> push("{indent}using __tga_{acc} = " +
            "tensor<device half, dextents<int32_t, 2>, tensor_inline>;")
        lines |> push("{indent}using __tgx_{acc} = " +
            "tensor<threadgroup half, dextents<int32_t, 2>, tensor_inline>;")
        lines |> push("{indent}auto __tgf_{acc} = __tgop_{acc}.template " +
            "get_destination_cooperative_tensor<__tga_{acc}, __tgx_{acc}, float>();")
    }
}

//! false, after a shader error, where `cname`'s product was not begun
//! by the `flavor` begin ("dt" or "rr")
def private dtrr_begun_ok(var ctx : MslCtx; ec : ExprCall?; cname, flavor : string) : bool {
    var inscope parts <- rx_witness(ctx, ec.arguments[0])
    if (length(parts) != 4 || parts[3] != flavor) {
        let acc0 = tg_acc_name(ctx, ec.arguments[0])
        shader_error(ctx, ec.at, "{cname}: `{acc0}` was not begun by tmm2d_{flavor}_begin")
        return false
    }
    return true
}

def private emit_tmm2d_dt_run(var ctx : MslCtx; ec : ExprCall?; indent : string;
                              var lines : array<string>) {
    if (length(ec.arguments) != 5) {
        shader_error(ctx, ec.at, "tmm2d_dt_run takes exactly 5 arguments")
        return
    }
    return if (!dtrr_begun_ok(ctx, ec, "tmm2d_dt_run", "dt"))
    var inscope parts <- rx_witness(ctx, ec.arguments[0])
    let acc = tg_acc_name(ctx, ec.arguments[0])
    tmm2d_devab_half(ctx, ec.arguments[1], "left")
    let ap = emit_value(ctx, ec.arguments[1])
    let lda = emit_value(ctx, ec.arguments[2])
    let bp = emit_value(ctx, ec.arguments[3])
    let ldb = emit_value(ctx, ec.arguments[4])
    note(ctx, "call.tmm2d_dt_run")
    lines |> push("{indent}\{")
    lines |> push("{indent}    auto __A = __tga_{acc}((device half *)({ap}), " +
        "dextents<int32_t, 2>({parts[2]}, {parts[0]}), " +
        "metal::array<int32_t, 2>\{1, int({lda})\});")
    lines |> push("{indent}    auto __B = __tgx_{acc}((threadgroup half *)({bp}), " +
        "dextents<int32_t, 2>({parts[2]}, {parts[1]}), " +
        "metal::array<int32_t, 2>\{1, int({ldb})\});")
    lines |> push("{indent}    __tgop_{acc}.run(__A, __B, __tgf_{acc});")
    lines |> push("{indent}\}")
}

def private emit_tmm2d_rr_right4(var ctx : MslCtx; ec : ExprCall?; indent : string;
                                 var lines : array<string>) {
    if (length(ec.arguments) != 3) {
        shader_error(ctx, ec.at, "tmm2d_rr_right4 takes exactly 3 arguments")
        return
    }
    return if (!dtrr_begun_ok(ctx, ec, "tmm2d_rr_right4", "rr"))
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let i0 = emit_value(ctx, ec.arguments[1])
    let p = emit_value(ctx, ec.arguments[2])
    note(ctx, "call.tmm2d_rr_right4")
    lines |> push("{indent}\{")
    lines |> push("{indent}    const half4 __h4 = *(const threadgroup half4 *)({p});")
    lines |> push("{indent}    __tgr_{acc}[{i0}] = __h4.x;")
    lines |> push("{indent}    __tgr_{acc}[({i0}) + 1u] = __h4.y;")
    lines |> push("{indent}    __tgr_{acc}[({i0}) + 2u] = __h4.z;")
    lines |> push("{indent}    __tgr_{acc}[({i0}) + 3u] = __h4.w;")
    lines |> push("{indent}\}")
}

def private emit_tmm2d_rr_dest_put(var ctx : MslCtx; ec : ExprCall?; indent : string;
                                   var lines : array<string>) {
    if (length(ec.arguments) != 3) {
        shader_error(ctx, ec.at, "tmm2d_rr_dest_put takes exactly 3 arguments")
        return
    }
    return if (!dtrr_begun_ok(ctx, ec, "tmm2d_rr_dest_put", "rr"))
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let i = emit_value(ctx, ec.arguments[1])
    let v = emit_value(ctx, ec.arguments[2])
    note(ctx, "call.tmm2d_rr_dest_put")
    lines |> push("{indent}__tgf_{acc}[{i}] = {v};")
}

def private emit_tmm2d_rr_run(var ctx : MslCtx; ec : ExprCall?; indent : string;
                              var lines : array<string>) {
    if (length(ec.arguments) != 1) {
        shader_error(ctx, ec.at, "tmm2d_rr_run takes exactly 1 argument")
        return
    }
    return if (!dtrr_begun_ok(ctx, ec, "tmm2d_rr_run", "rr"))
    let acc = tg_acc_name(ctx, ec.arguments[0])
    note(ctx, "call.tmm2d_rr_run")
    lines |> push("{indent}__tgop_{acc}.run(__tgl_{acc}, __tgr_{acc}, __tgf_{acc});")
}

// tg_copy_half8(dst, idx, src, live): one 16-byte word of eight
// halves from a device half stream into a float16 @workgroup array -
// `*(threadgroup uint4*)(dst + idx) =
//     live ? *(const device uint4*)(src) : uint4(0u);`
def private emit_tg_copy_half8(var ctx : MslCtx; ec : ExprCall?; indent : string;
                               var lines : array<string>) {
    if (length(ec.arguments) != 4) {
        shader_error(ctx, ec.at,
            "tg_copy_half8 takes (workgroup array, index, device half pointer, live)")
        return
    }
    let mem = member_lookup(ctx, ec.arguments[0])
    if (empty(mem)) {
        shader_error(ctx, ec.at, "tg_copy_half8 destination must be a float16 @workgroup member")
        return
    }
    let m = ctx.members[mem]
    if (!m.workgroup || m.elem != "half") {
        shader_error(ctx, ec.at, "tg_copy_half8 destination must be a float16 @workgroup member")
        return
    }
    tmm2d_devab_half(ctx, ec.arguments[2], "source")
    let idx = emit_value(ctx, ec.arguments[1])
    let src = emit_value(ctx, ec.arguments[2])
    let live = emit_value(ctx, ec.arguments[3])
    note(ctx, "call.tg_copy_half8")
    lines |> push("{indent}*(threadgroup uint4*)({m.msl_name} + ({idx})) = " +
        "({live}) ? *(const device uint4*)({src}) : uint4(0u);")
}

// arena_step(buf, units): the kernel's own buffer argument moved on
// in 64 bits - `buf += size_t(units) * (32 / sizeof(buf[0]));`
def private emit_arena_step(var ctx : MslCtx; ec : ExprCall?; indent : string;
                            var lines : array<string>) {
    let mem = length(ec.arguments) == 2 ? member_lookup(ctx, ec.arguments[0]) : ""
    if (empty(mem)) {
        shader_error(ctx, ec.at, "arena_step takes (buffer member, units)")
        return
    }
    let m = ctx.members[mem]
    if (m.workgroup || m.uniform || m.ustruct || m.state || m.packed) {
        shader_error(ctx, ec.at, "arena_step moves a plain buffer member: `{mem}` is not one")
        return
    }
    let units = emit_value(ctx, ec.arguments[1])
    note(ctx, "call.arena_step")
    lines |> push("{indent}{m.msl_name} += size_t({units}) * (32 / sizeof({m.msl_name}[0]));")
}

def private emit_tmm2d_rx_left(var ctx : MslCtx; ec : ExprCall?; indent : string;
                               var lines : array<string>) {
    if (length(ec.arguments) != 3) {
        shader_error(ctx, ec.at, "tmm2d_rx_left takes exactly 3 arguments")
        return
    }
    return if (!rx_fill_flavor_ok(ctx, ec, "tmm2d_rx_left", "rx"))
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let i = emit_value(ctx, ec.arguments[1])
    let v = emit_value(ctx, ec.arguments[2])
    note(ctx, "call.tmm2d_rx_left")
    lines |> push("{indent}__tgl_{acc}[{i}] = half({v});")
}

def private emit_tmm2d_rx_left2(var ctx : MslCtx; ec : ExprCall?; indent : string;
                                var lines : array<string>) {
    if (length(ec.arguments) != 4) {
        shader_error(ctx, ec.at, "tmm2d_rx_left2 takes exactly 4 arguments")
        return
    }
    return if (!rx_fill_flavor_ok(ctx, ec, "tmm2d_rx_left2", "rx"))
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let i0 = emit_value(ctx, ec.arguments[1])
    let i1 = emit_value(ctx, ec.arguments[2])
    let u = emit_value(ctx, ec.arguments[3])
    note(ctx, "call.tmm2d_rx_left2")
    lines |> push("{indent}\{")
    lines |> push("{indent}    half2 __h2 = as_type<half2>(uint({u}));")
    lines |> push("{indent}    __tgl_{acc}[{i0}] = __h2.x;")
    lines |> push("{indent}    __tgl_{acc}[{i1}] = __h2.y;")
    lines |> push("{indent}\}")
}

def private emit_tmm2d_rx_left4(var ctx : MslCtx; ec : ExprCall?; indent : string;
                                var lines : array<string>) {
    if (length(ec.arguments) != 3) {
        shader_error(ctx, ec.at, "tmm2d_rx_left4 takes exactly 3 arguments")
        return
    }
    var inscope parts <- rx_witness(ctx, ec.arguments[0])
    if (length(parts) != 4 || parts[3] != "rx8") {
        let acc0 = tg_acc_name(ctx, ec.arguments[0])
        shader_error(ctx, ec.at, "tmm2d_rx_left4: `{acc0}` was not begun by tmm2d_rx_begin_i8")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let i0 = emit_value(ctx, ec.arguments[1])
    let u = emit_value(ctx, ec.arguments[2])
    note(ctx, "call.tmm2d_rx_left4")
    lines |> push("{indent}\{")
    lines |> push("{indent}    char4 __c4 = as_type<char4>(uint({u}));")
    lines |> push("{indent}    __tgl_{acc}[{i0}] = __c4.x;")
    lines |> push("{indent}    __tgl_{acc}[({i0}) + 1u] = __c4.y;")
    lines |> push("{indent}    __tgl_{acc}[({i0}) + 2u] = __c4.z;")
    lines |> push("{indent}    __tgl_{acc}[({i0}) + 3u] = __c4.w;")
    lines |> push("{indent}\}")
}

def private emit_tmm2d_rx_run(var ctx : MslCtx; ec : ExprCall?; indent : string;
                              var lines : array<string>) {
    if (length(ec.arguments) != 2) {
        shader_error(ctx, ec.at, "tmm2d_rx_run takes exactly 2 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    var inscope parts <- rx_witness(ctx, ec.arguments[0])
    if (length(parts) != 4) {
        shader_error(ctx, ec.at, "tmm2d_rx_run: `{acc}` was not begun by tmm2d_rx_begin")
        return
    }
    let koff = emit_value(ctx, ec.arguments[1])
    note(ctx, "call.tmm2d_rx_run")
    lines |> push("{indent}\{")
    lines |> push("{indent}    auto __B = __tgx_{acc}.template slice<{parts[2]}, {parts[1]}>" +
        "(int({koff}), 0);")
    lines |> push("{indent}    __tgop_{acc}.run(__tgl_{acc}, __B, __tgf_{acc});")
    lines |> push("{indent}\}")
}

def private emit_tmm2d_tg_step(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 6) {
        shader_error(ctx, ec.at, "tmm2d_tg_step takes exactly 6 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let ta = emit_value(ctx, ec.arguments[1])
    let tb = emit_value(ctx, ec.arguments[2])
    let m = tmm2d_const_uint(ctx, ec.arguments[3], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[4], "n (tile cols)")
    let kk = tmm2d_const_uint(ctx, ec.arguments[5], "kk (chunk K width)")
    if (m == 0u || n == 0u || kk == 0u) {
        return
    }
    note(ctx, "call.tmm2d_tg_step")
    lines |> push("{indent}\{")
    lines |> push("{indent}    auto __A = __tgt_{acc}((threadgroup half *){ta}, dextents<int32_t, 2>({int(kk)}, {int(m)}));")
    lines |> push("{indent}    auto __B = __tgt_{acc}((threadgroup half *){tb}, dextents<int32_t, 2>({int(kk)}, {int(n)}));")
    lines |> push("{indent}    __tgop_{acc}.run(__A, __B, __tgf_{acc});")
    lines |> push("{indent}\}")
}

def private emit_tmm2d_tg_store(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 5) {
        shader_error(ctx, ec.at, "tmm2d_tg_store takes exactly 5 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let cp = emit_value(ctx, ec.arguments[1])
    let m = tmm2d_const_uint(ctx, ec.arguments[2], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[3], "n (tile cols)")
    let ldc = emit_value(ctx, ec.arguments[4])
    if (m == 0u || n == 0u) {
        return
    }
    note(ctx, "call.tmm2d_tg_store")
    lines |> push("{indent}\{")
    lines |> push("{indent}    auto __C = tensor<device float, dextents<int32_t, 2>, tensor_inline>({cp}, dextents<int32_t, 2>({int(n)}, {int(m)}), metal::array<int32_t, 2>\{1, int({ldc})\});")
    lines |> push("{indent}    __tgf_{acc}.store(__C);")
    lines |> push("{indent}\}")
}

// half-destination store: the cooperative store() is same-type-only, so each lane narrows the
// elements it owns (RNE) and writes them through the device half pointer directly
def private emit_tmm2d_tg_store_half(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 5) {
        shader_error(ctx, ec.at, "tmm2d_tg_store_half takes exactly 5 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let cp = emit_value(ctx, ec.arguments[1])
    let m = tmm2d_const_uint(ctx, ec.arguments[2], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[3], "n (tile cols)")
    let ldc = emit_value(ctx, ec.arguments[4])
    if (m == 0u || n == 0u) {
        return
    }
    note(ctx, "call.tmm2d_tg_store_half")
    lines |> push("{indent}\{")
    lines |> push("{indent}    for (uint16_t __i = 0; __i < __tgf_{acc}.get_capacity(); ++__i) \{ if (__tgf_{acc}.is_valid_element(__i)) \{")
    lines |> push("{indent}        auto __ids = __tgf_{acc}.get_multidimensional_index(__i);")
    lines |> push("{indent}        ({cp})[uint(__ids[1]) * ({ldc}) + uint(__ids[0])] = half(__tgf_{acc}[__i]);")
    lines |> push("{indent}    \} \}")
    lines |> push("{indent}\}")
}

// store with a per-output-column bias folded into the cooperative elements first — each lane
// edits only elements it owns, so no cross-thread visibility is needed before the store
def private emit_tmm2d_tg_store_bias(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    if (length(ec.arguments) != 6) {
        shader_error(ctx, ec.at, "tmm2d_tg_store_bias takes exactly 6 arguments")
        return
    }
    let acc = tg_acc_name(ctx, ec.arguments[0])
    let cp = emit_value(ctx, ec.arguments[1])
    let bp = emit_value(ctx, ec.arguments[2])
    let m = tmm2d_const_uint(ctx, ec.arguments[3], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[4], "n (tile cols)")
    let ldc = emit_value(ctx, ec.arguments[5])
    if (m == 0u || n == 0u) {
        return
    }
    note(ctx, "call.tmm2d_tg_store_bias")
    lines |> push("{indent}\{")
    lines |> push("{indent}    for (uint16_t __i = 0; __i < __tgf_{acc}.get_capacity(); ++__i) \{ if (__tgf_{acc}.is_valid_element(__i)) \{")
    lines |> push("{indent}        auto __ids = __tgf_{acc}.get_multidimensional_index(__i);")
    lines |> push("{indent}        __tgf_{acc}[__i] += ({bp})[__ids[0]];")
    lines |> push("{indent}    \} \}")
    lines |> push("{indent}    auto __C = tensor<device float, dextents<int32_t, 2>, tensor_inline>({cp}, dextents<int32_t, 2>({int(n)}, {int(m)}), metal::array<int32_t, 2>\{1, int({ldc})\});")
    lines |> push("{indent}    __tgf_{acc}.store(__C);")
    lines |> push("{indent}\}")
}

def private emit_tmm2d(var ctx : MslCtx; ec : ExprCall?; indent : string; var lines : array<string>) {
    let cname = call_base_name("{ec.name}")
    var kind = cname == "tmm2d_f32_bf16_f32" ? "bf" : (cname == "tmm2d_f16w_f32" ? "hw" : (cname == "tmm2d_q8b_f32" ? "q8b" : (cname == "tmm2d_q8u_f32" ? "q8u" : (cname == "tmm2d_q8_f16s" ? "q8h" : "q8"))))
    if (kind == "q8u" && length(ec.arguments) == 14) {
        // the overload resolves by the activation pointer's pointee: float16 = the half-A stream
        if (tmm2d_a_elem(ctx, ec.arguments[6]) == "half") {
            kind = "q8uh"
        }
    }
    if ((kind == "bf" || kind == "hw") && length(ec.arguments) == 10 && tmm2d_a_elem(ctx, ec.arguments[3]) == "half") {
        kind = kind == "bf" ? "bfh" : "hwh"
    }
    if ((kind == "q8u" || kind == "bf" || kind == "hw" || kind == "q8b") && !ctx.float_a_ok) {
        let fix = kind == "q8b" ? "this form has no half-A twin - license it with [metal_kernel(float_a_ok=true)] or move to tmm2d_q8u_f32" : "pass the f16 activation panel (the overload picks the half helper by pointee), or license the deliberate f32 fallback with [metal_kernel(float_a_ok=true)]"
        shader_error(ctx, ec.at, "{cname}: FLOAT A operand keeps matmul2d off the native half " +
            "path (measured 8-11% per GEMM) - {fix}")
    }
    let want_args = kind == "bf" || kind == "bfh" || kind == "hw" || kind == "hwh" ? 10 : (kind == "q8b" ? 11 : 14)
    if (length(ec.arguments) != want_args) {
        shader_error(ctx, ec.at, "{cname} takes exactly {want_args} arguments")
        return
    }
    let m = tmm2d_const_uint(ctx, ec.arguments[0], "m (tile rows)")
    let n = tmm2d_const_uint(ctx, ec.arguments[1], "n (tile cols)")
    let sgs = tmm2d_const_uint(ctx, ec.arguments[2], "sgs (simdgroups)")
    if (m == 0u || n == 0u || sgs == 0u) {
        return
    }
    // q8u/q8uh: trailing bk constant = the resident staging footprint (32 = the classic body);
    // compile-time only — it names the helper and never reaches the emitted call
    var bk = 32u
    var nvals = length(ec.arguments)
    if (kind == "q8u" || kind == "q8uh") {
        bk = tmm2d_const_uint(ctx, ec.arguments[13], "bk (resident staging footprint)")
        if (bk != 32u && bk != 64u && bk != 128u) {
            shader_error(ctx, ec.at, "{cname}: bk must be 32, 64, or 128 (= 64-deep " +
                "double-buffered: two ping-pong tiles, an n*144-half wt)")
            return
        }
        nvals = 13
    }
    let hname = bk == 32u ? "__das_tmm2d_{kind}_{int(m)}_{int(n)}_{int(sgs)}" : "__das_tmm2d_{kind}_{int(m)}_{int(n)}_{int(sgs)}_k{int(bk)}"
    if (!key_exists(ctx.gen_helpers, hname)) {
        ctx.gen_helpers[hname] = tmm2d_helper_text(kind, m, n, sgs, bk)
    }
    let vals <- [for (i in range(3, nvals)); emit_value(ctx, ec.arguments[i])]
    // each bk is a distinct helper body, so each carries its own census kind
    note(ctx, bk == 32u ? "call.{cname}" : "call.{cname}.k{int(bk)}")
    lines |> push("{indent}{hname}({join(vals, ", ")});")
}

// A local that would shadow a substituted single-identifier argument takes the splice suffix.
// A local that would shadow a MEMBER is suffixed too: under flatten members are kernel-scope
// names, and a caller-frame local must not capture a member reference emitted inside a nested
// splice (e.g. run()'s `wb` local vs a rider's `wb` buffer).
def private local_msl_name(ctx : MslCtx; name : string) : string {
    let base = msl_safe_name(name)
    if (ctx.splice_depth > 0 && key_exists(ctx.splice_forbidden, base)) {
        return "{base}_s{ctx.splice_seq}"
    }
    return key_exists(ctx.members, name) ? "{base}_l" : base
}

// A `let` fixed-array local with an all-literal `fixed_array<T>(...)` initializer lowers to a
// program-scope `constant` array - the codebook/grid-table shape quant kernels stage from.
// Anything else with an initializer stays rejected: das zero-init is the only local form.
def private hoist_const_table(var ctx : MslCtx; v : VariablePtr) {
    let et = v._type.firstType
    let n = v._type.fixedDim
    if (!v._type.flags.constant) {
        shader_error(ctx, v.at, "fixed-array local `{v.name}` initializer hoists to a " +
            "program-scope constant table - it must be a `let` (a written table has no " +
            "constant form)")
        return
    }
    if (reject_cpu_only_width(ctx, v.at, et)) {
        return
    }
    let ename = msl_type_name(et)
    if (empty(ename)) {
        shader_error(ctx, v.at,
            "local array `{v.name}` element type {describe(et)} has no MSL form")
        return
    }
    var mk : ExprMakeArray?
    if (v.init is ExprMakeArray) {
        mk = v.init as ExprMakeArray
    } elif (v.init is ExprCall) {
        let ec = v.init as ExprCall
        if (length(ec.arguments) == 1 && ec.arguments[0] is ExprMakeArray) {
            mk = ec.arguments[0] as ExprMakeArray
        }
    }
    if (mk == null || length(mk.values) != n) {
        shader_error(ctx, v.at, "fixed-array local `{v.name}` hoists to a program-scope constant " +
            "table - its initializer must be a `fixed_array<T>(...)` of exactly {n} elements")
        return
    }
    var vals : array<string>
    vals |> reserve(n)
    for (el in mk.values) {
        if (!(el is ExprConstInt || el is ExprConstUInt || el is ExprConstInt64 || el is ExprConstUInt64 ||
                el is ExprConstFloat || el is ExprConstDouble || el is ExprConstInt8 || el is ExprConstUInt8 ||
                el is ExprConstInt16 || el is ExprConstUInt16)) {
            shader_error(ctx, v.at, "fixed-array local `{v.name}` hoists to a program-scope " +
                "constant table - every element must be an integer or float scalar literal " +
                "(bool, half and vector literals do not hoist)")
            return
        }
        vals |> push(emit_value(ctx, el))
    }
    let vtxt = build_string() $(var w) {
        for (i in range(n)) {
            if (i % 8 == 0) {
                w |> write("    ")
            }
            w |> write(vals[i])
            if (i != n - 1) {
                w |> write(",")
            }
            if (i % 8 == 7 || i == n - 1) {
                w |> write("\n")
            } else {
                w |> write(" ")
            }
        }
    }
    let aname = string(v.name)
    var an = local_msl_name(ctx, aname)
    var txt = "constant {ename} {an}[{n}] = \{\n{vtxt}\};"
    if (key_exists(ctx.const_tables, an) && ctx.const_tables[an] != txt) {
        var cand = "{an}_c{ctx.splice_seq}"   // a same-named table with different content in another helper
        while (key_exists(ctx.const_tables, cand)) {   // a helper's own table may already hold the generated name
            ctx.splice_seq++
            cand = "{an}_c{ctx.splice_seq}"
        }
        ctx.splice_seq++
        an = cand
        txt = "constant {ename} {an}[{n}] = \{\n{vtxt}\};"
        note(ctx, "stmt.let.const_table.renamed")
    }
    ctx.renames[aname] = an
    ctx.const_tables[an] = txt
    note(ctx, "stmt.let.const_table")
}

def private emit_stmt(var ctx : MslCtx; e : Expression?; indent : string; var lines : array<string>) {
    if (e == null) {
        return
    }
    if (e is ExprBlock) {
        // tail tracking (the splice return gate): a statement is in kernel tail position iff
        // it is the last of its block and the block itself sits in tail position
        let bl = e as ExprBlock
        let n = length(bl.list)
        let save_tail = ctx.tail_ok
        for (i in range(n)) {
            ctx.tail_ok = save_tail && (i == n - 1)
            emit_stmt(ctx, bl.list[i], indent, lines)
        }
        ctx.tail_ok = save_tail
    } elif (e is ExprWith) {
        // the typer's with(self) scope wrapper: member access inside is already explicit
        // (self.a[i]), so the wrapper itself is transparent — and census-silent, or the gate
        // would depend on whether the optimizer already dropped it
        emit_stmt(ctx, (e as ExprWith).body, indent, lines)
    } elif (e is ExprLet) {
        for (v in (e as ExprLet).variables) {
            if (key_exists(ctx.tg_accs, string(v.name))) {
                continue   // staged-GEMM accumulator: CPU-replay state only — the GPU uses a cooperative tensor
            }
            let sgname = sgmat_type_name(v._type)
            if (!empty(sgname)) {
                let sgVarName = string(v.name)
                ctx.renames[sgVarName] = local_msl_name(ctx, sgVarName)
                if (v.init == null) {
                    note(ctx, "stmt.var.sgmat.zero")
                    lines |> push("{indent}{sgname} {ctx.renames[sgVarName]} = {sgmat_zero_fill(sgname)};")
                } else {
                    let init = emit_value(ctx, v.init)
                    note(ctx, "stmt.var.sgmat")
                    lines |> push("{indent}{sgname} {ctx.renames[sgVarName]} = {init};")
                }
                continue
            }
            if (v.init != null && v.init is ExprRef2Ptr && (v.init as ExprRef2Ptr).subexpr is ExprAt) {
                // `var p = unsafe(addr(member[expr]))` — a das pointer INTO a kernel member.
                // Lowers to a real MSL pointer in the member's address space; the spelling
                // exists because pointer-vs-index register-allocates differently on AGX and
                // the winner is shape-dependent — both stay writable, plain das either way
                let pat = (v.init as ExprRef2Ptr).subexpr as ExprAt
                let pmem = member_lookup(ctx, pat.subexpr)
                if (empty(pmem)) {
                    shader_error(ctx, v.at, "addr() in a kernel must take a kernel-class member " +
                        "element (addr(member[expr]))")
                    continue
                }
                let pm = ctx.members[pmem]
                if (pm.uniform || pm.packed) {
                    shader_error(ctx, v.at,
                        "addr() over a @uniform or packed 3-lane member has no MSL pointer form")
                    continue
                }
                let pname0 = string(v.name)
                ctx.renames[pname0] = local_msl_name(ctx, pname0)
                ctx.ptrs[pname0] = pmem
                let base = emit_value(ctx, pat.index)
                let space = pm.workgroup ? "threadgroup" : (pm.written ? "device" : "device const")
                ctx.ptr_space[pname0] = pm.workgroup ? "threadgroup" : "device"
                note(ctx, pm.workgroup ? "decl.ptr.tg" : "decl.ptr.dev")
                lines |> push("{indent}{space} {pm.elem} * {ctx.renames[pname0]} = {pm.msl_name} + ({base});")
                continue
            }
            if (v._type != null && v._type.baseType == Type.tFixedArray && v._type.firstType != null &&
                    v._type.firstType.baseType != Type.tFixedArray) {
                // single-dim fixed-array local; das zero-init semantics. A `let` with an
                // all-literal initializer hoists to a program-scope `constant` table instead.
                if (v.init != null) {
                    hoist_const_table(ctx, v)
                    continue
                }
                let et = v._type.firstType
                let n = v._type.fixedDim
                let aname = string(v.name)
                ctx.renames[aname] = local_msl_name(ctx, aname)
                let an = ctx.renames[aname]
                let asg = sgmat_type_name(et)
                if (!empty(asg)) {
                    // the opaque tile type: `= {}` does not construct it — zero-fill in a
                    // rolled pragma'd loop (the array form exists exactly for rolled math)
                    note(ctx, "stmt.var.sgmat_array.{sgmat_census_class(asg)}")
                    lines |> push("{indent}{asg} {an}[{n}];")
                    lines |> push("{indent}#pragma clang loop unroll(full)")
                    lines |> push("{indent}for (int {an}_zi = 0; {an}_zi < {n}; ++{an}_zi) \{")
                    lines |> push("{indent}    {an}[{an}_zi] = {sgmat_zero_fill(asg)};")
                    lines |> push("{indent}\}")
                    continue
                }
                if (reject_cpu_only_width(ctx, v.at, et)) {
                    continue
                }
                let ename = msl_type_name(et)
                if (empty(ename)) {
                    shader_error(ctx, v.at,
                        "local array `{v.name}` element type {describe(et)} has no MSL form")
                    continue
                }
                note(ctx, "stmt.var.array")
                lines |> push("{indent}{ename} {an}[{n}] = \{\};")
                continue
            }
            if (reject_cpu_only_width(ctx, v.at, v._type)) {
                continue
            }
            let tname = msl_type_name(v._type)
            if (empty(tname)) {
                shader_error(ctx, v.at, "local `{v.name}` type {describe(v._type)} has no MSL form")
                continue
            }
            let vname = string(v.name)
            ctx.renames[vname] = local_msl_name(ctx, vname)
            if (v.init == null) {
                // das zero-initializes locals declared without an initializer; = {} is MSL's spelling
                note(ctx, "stmt.var.zero")
                lines |> push("{indent}{tname} {ctx.renames[vname]} = \{\};")
            } else {
                let init = emit_value(ctx, v.init)
                note(ctx, v._type.flags.constant ? "stmt.let" : "stmt.var")
                lines |> push("{indent}{tname} {ctx.renames[vname]} = {init};")
            }
        }
    } elif (e is ExprCopy) {
        let ec = e as ExprCopy
        let l = emit_store_target(ctx, ec.left)
        let r = emit_value(ctx, ec.right)
        note(ctx, "stmt.assign")
        lines |> push("{indent}{l} = {r};")
    } elif (e is ExprOp2) {
        let op2 = e as ExprOp2
        let op = string(op2.op)
        let base = compound_base(op)
        if (op2._type == null || op2._type.baseType != Type.tVoid || empty(base)) {
            shader_error(ctx, op2.at, "operator `{op}` as a statement is not an assignment")
            return
        }
        if (is_packed_elem_at(ctx, op2.left) || lvalue_touches_packed(ctx, op2.left)) {
            shader_error(ctx, op2.at, "compound assignment into a packed 3-lane buffer element " +
                "is not supported - load into a local, compute, then assign the whole element")
            return
        }
        let l = emit_value(ctx, op2.left)
        let r = emit_value(ctx, op2.right)
        let cls = msl_census_class(op2.left._type)
        note(ctx, "op.{op2_census_name(base)}_assign.{cls}")
        if (base == "%" && (cls == "f32" || cls == "f32v")) {
            lines |> push("{indent}{l} = fmod({l}, {r});")      // MSL % is integral-only
        } else {
            lines |> push("{indent}{l} {op} {r};")
        }
    } elif (e is ExprOp1) {
        let op1 = e as ExprOp1
        let op = string(op1.op)
        let sub = emit_value(ctx, op1.subexpr)
        if (op == "++") {
            note(ctx, "op.preinc")
            lines |> push("{indent}++{sub};")
        } elif (op == "--") {
            note(ctx, "op.predec")
            lines |> push("{indent}--{sub};")
        } elif (op == "+++") {
            note(ctx, "op.postinc")
            lines |> push("{indent}{sub}++;")
        } elif (op == "---") {
            note(ctx, "op.postdec")
            lines |> push("{indent}{sub}--;")
        } else {
            shader_error(ctx, op1.at, "unary `{op}` is not a statement")
        }
    } elif (e is ExprIfThenElse) {
        emit_if(ctx, e as ExprIfThenElse, indent, lines, "")
    } elif (e is ExprWhile) {
        let wh = e as ExprWhile
        let c = emit_value(ctx, wh.cond)
        emit_loop_hints(ctx, wh.annotations, wh.at, indent, lines)
        note(ctx, "stmt.while")
        lines |> push("{indent}while ({c}) \{")
        let save_tail = ctx.tail_ok
        ctx.tail_ok = false     // loop bodies are never tail — iteration continues after
        emit_stmt(ctx, wh.body, indent + "    ", lines)
        ctx.tail_ok = save_tail
        lines |> push("{indent}\}")
    } elif (e is ExprFor) {
        let save_tail = ctx.tail_ok
        ctx.tail_ok = false
        emit_for(ctx, e as ExprFor, indent, lines)
        ctx.tail_ok = save_tail
    } elif (e is ExprInvoke) {
        emit_method_splice(ctx, e as ExprInvoke, indent, lines)
    } elif (e is ExprCall && self_call_of(ctx, e).base >= 0) {
        let call = unsafe(reinterpret<ExprLooksLikeCall?>(e))
        emit_self_call_splice(ctx, call, self_call_of(ctx, e), indent, lines)
    } elif (e is ExprCall) {
        let ec = e as ExprCall
        let cname = call_base_name("{ec.name}")
        // both lower to Metal's one threadgroup rendezvous+fence: MSL has no execution-free
        // threadgroup memory fence (pre-MSL-3.2), so memoryBarrierShared() strengthens to the full
        // barrier — the same lowering SPIRV-Cross ships under MoltenVK
        if (cname == "barrier" || cname == "memoryBarrierShared") {
            if (!empty(ec.arguments)) {
                shader_error(ctx, ec.at, "{cname}() takes no arguments")
                return
            }
            note(ctx, cname == "barrier" ? "call.barrier" : "call.memory_barrier_shared")
            lines |> push("{indent}threadgroup_barrier(mem_flags::mem_threadgroup);")
        } elif (cname == "simdgroup_barrier") {
            if (!empty(ec.arguments)) {
                shader_error(ctx, ec.at, "{cname}() takes no arguments")
                return
            }
            note(ctx, "call.simdgroup_barrier")
            lines |> push("{indent}simdgroup_barrier(mem_flags::mem_threadgroup);")
        } elif (cname == "memoryBarrierBuffer") {
            // the device-memory rendezvous: a threadgroup's own device writes
            // (a cooperative store among them) read back by its other threads
            if (!empty(ec.arguments)) {
                shader_error(ctx, ec.at, "{cname}() takes no arguments")
                return
            }
            note(ctx, "call.memory_barrier_buffer")
            lines |> push("{indent}threadgroup_barrier(mem_flags::mem_device);")
        } elif (cname == "simdgroup_load" || cname == "simdgroup_store") {
            emit_sgmat_load_store(ctx, ec, indent, lines)
        } elif (cname == "sgmat_to_half") {
            emit_sgmat_to_half(ctx, ec, indent, lines)
        } elif (cname == "tg_store_half4") {
            emit_tg_store_half4(ctx, ec, indent, lines)
        } elif (cname == "tg_store_float4") {
            emit_tg_store_float4(ctx, ec, indent, lines)
        } elif (cname == "simdgroup_multiply_accumulate" || cname == "simdgroup_multiply") {
            emit_sgmat_multiply(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_f32_bf16_f32" || cname == "tmm2d_f16w_f32" || cname == "tmm2d_q8_f32" || cname == "tmm2d_q8_f16s" || cname == "tmm2d_q8b_f32" || cname == "tmm2d_q8u_f32") {
            emit_tmm2d(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_begin") {
            emit_tmm2d_tg_begin(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_begin_deva") {
            emit_tmm2d_tg_begin_deva(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_begin_nt") {
            emit_tmm2d_tg_begin_nt(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_begin_devant") {
            emit_tmm2d_tg_begin_devant(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_step_devant") {
            emit_tmm2d_tg_step_devant(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_begin_devab" || cname == "tmm2d_tg_begin_devabnt") {
            emit_tmm2d_tg_begin_devab(ctx, ec, indent, lines, cname == "tmm2d_tg_begin_devabnt")
        } elif (cname == "tmm2d_tg_step_devab" || cname == "tmm2d_tg_step_devabnt") {
            emit_tmm2d_tg_step_devab(ctx, ec, indent, lines, cname == "tmm2d_tg_step_devabnt")
        } elif (cname == "tmm2d_rx_begin" || cname == "tmm2d_rx_begin_i8") {
            emit_tmm2d_rx_begin(ctx, ec, indent, lines, cname == "tmm2d_rx_begin_i8")
        } elif (cname == "tmm2d_rxp_begin" || cname == "tmm2d_rxp_begin_nt"
                || cname == "tmm2d_rxp_begin_tg" || cname == "tmm2d_rxp_begin_tg_nt") {
            emit_tmm2d_rxp_begin(ctx, ec, indent, lines, ends_with(cname, "_nt"),
                                 cname |> find("_tg") >= 0)
        } elif (cname == "tmm2d_rxp_run") {
            emit_tmm2d_rxp_run(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_dt_begin" || cname == "tmm2d_rr_begin") {
            emit_tmm2d_dtrr_begin(ctx, ec, indent, lines, cname == "tmm2d_rr_begin")
        } elif (cname == "tmm2d_dt_run") {
            emit_tmm2d_dt_run(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_rr_right4") {
            emit_tmm2d_rr_right4(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_rr_dest_put") {
            emit_tmm2d_rr_dest_put(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_rr_run") {
            emit_tmm2d_rr_run(ctx, ec, indent, lines)
        } elif (cname == "tg_copy_half8") {
            emit_tg_copy_half8(ctx, ec, indent, lines)
        } elif (cname == "arena_step") {
            emit_arena_step(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_rx_left") {
            emit_tmm2d_rx_left(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_rx_left2") {
            emit_tmm2d_rx_left2(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_rx_left4") {
            emit_tmm2d_rx_left4(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_rx_run") {
            emit_tmm2d_rx_run(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_step_nt") {
            emit_tmm2d_tg_step_nt(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_step") {
            emit_tmm2d_tg_step(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_step_deva") {
            emit_tmm2d_tg_step_deva(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_store") {
            emit_tmm2d_tg_store(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_store_half") {
            emit_tmm2d_tg_store_half(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_store_bias") {
            emit_tmm2d_tg_store_bias(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tile_tg") {
            emit_tmm2d_tile_tg(ctx, ec, indent, lines)
        } elif (cname == "tmm2d_tg_rowscale") {
            emit_tmm2d_tg_rowscale(ctx, ec, indent, lines)
        } elif (is_user_fn(ec.func)) {
            note(ctx, "stmt.call_user")
            lines |> push("{indent}{emit_call_value(ctx, ec)};")
        } else {
            shader_error(ctx, ec.at, "call `{cname}` as a statement has no MSL lowering - only " +
                "barrier()/memoryBarrierShared() sync and the simdgroup_matrix ops are supported")
        }
    } elif (e is ExprBreak) {
        note(ctx, "stmt.break")
        lines |> push("{indent}break;")
    } elif (e is ExprContinue) {
        note(ctx, "stmt.continue")
        lines |> push("{indent}continue;")
    } elif (e is ExprReturn) {
        let er = e as ExprReturn
        if (er.subexpr != null) {
            if (ctx.fn_depth == 0) {
                shader_error(ctx, er.at, "kernels return void - `return <value>` has no MSL form")
                return
            }
            note(ctx, "stmt.return_value")
            lines |> push("{indent}return {emit_value(ctx, er.subexpr)};")
            return
        }
        note(ctx, "stmt.return")
        lines |> push("{indent}return;")
    } else {
        shader_error(ctx, e.at, "statement {e.__rtti} is not in the supported MSL subset")
    }
}

// if/elif/else chain: an if_false that is itself an ExprIfThenElse continues the chain as
// `} else if (...) {` — `opener` carries the closing brace of the previous arm
def private emit_if(var ctx : MslCtx; ite : ExprIfThenElse?; indent : string; var lines : array<string>; opener : string) {
    let c = emit_value(ctx, ite.cond)
    note(ctx, empty(opener) ? "stmt.if" : "stmt.elif")
    lines |> push("{indent}{opener}if ({c}) \{")
    emit_stmt(ctx, ite.if_true, indent + "    ", lines)
    if (ite.if_false == null) {
        lines |> push("{indent}\}")
    } elif (ite.if_false is ExprIfThenElse) {
        emit_if(ctx, ite.if_false as ExprIfThenElse, indent, lines, "\} else ")
    } else {
        note(ctx, "stmt.else")
        lines |> push("{indent}\} else \{")
        emit_stmt(ctx, ite.if_false, indent + "    ", lines)
        lines |> push("{indent}\}")
    }
}

// for (i in range(lo, hi)) -> for (T i = lo, _end_i = hi; i < _end_i; ++i). das evaluates range
// endpoints ONCE at loop entry, so a non-constant end is hoisted into a loop-scoped local (the
// comma-declaration keeps sequential same-name loops from colliding); a body that mutates memory
// the end expression reads stays das-exact. Constant ranges inline the bounds.
// Per-loop hint annotations (`for [unroll_full] (...)`) — the SAME AnnotationArgumentList
// surface the JIT lowers to !llvm.loop.* metadata (llvm_jit.das append_loop_hint_operand);
// here each recognized hint lowers to its clang loop pragma. The pragma'd loop reaches the
// Metal frontend ROLLED and the GPU backend unrolls late, register-budget-aware — the
// hand-unrolled spelling costs an occupancy tier (mul_mm: max_threads 1024 -> 832, -13%).
def private emit_loop_hints(var ctx : MslCtx; anns : AnnotationArgumentList; at : LineInfo; indent : string; var lines : array<string>) {
    for (a in anns) {
        if (a.name == "unroll") {
            note(ctx, "stmt.for.unroll")
            lines |> push("{indent}#pragma clang loop unroll(enable)")
        } elif (a.name == "unroll_full") {
            note(ctx, "stmt.for.unroll")
            lines |> push("{indent}#pragma clang loop unroll(full)")
        } elif (a.name == "unroll_disable") {
            note(ctx, "stmt.for.unroll")
            lines |> push("{indent}#pragma clang loop unroll(disable)")
        } elif (a.name == "unroll_count" && a.basicType == Type.tInt) {
            note(ctx, "stmt.for.unroll")
            lines |> push("{indent}#pragma clang loop unroll_count({a.iValue})")
        } else {
            shader_error(ctx, at, "loop hint `{a.name}` has no MSL lowering - supported: unroll, " +
                "unroll_full, unroll_disable, unroll_count=N")
        }
    }
}

def private emit_for(var ctx : MslCtx; fr : ExprFor?; indent : string; var lines : array<string>) {
    if (length(fr.iteratorVariables) != 1 || length(fr.sources) != 1) {
        shader_error(ctx, fr.at, "only a single `for (i in range(...))` loop lowers to MSL")
        return
    }
    let iv = fr.iteratorVariables[0]
    if (iv._type == null || (iv._type.baseType != Type.tInt && iv._type.baseType != Type.tUInt)) {
        shader_error(ctx, iv.at,
            "for-loop induction variable `{iv.name}` must be int or uint (range/urange source)")
        return
    }
    let isU = iv._type.baseType == Type.tUInt
    let tname = isU ? "uint" : "int"
    var lo = ""
    var hi = ""
    var hiIsConst = false
    // infer may already have folded a literal range(...) into a const-range node — handle both shapes
    if (fr.sources[0] is ExprConstRange) {
        let fromto = unsafe(reinterpret<int2>((fr.sources[0] as ExprConstRange).value))
        lo = "{fromto.x}"
        hi = "{fromto.y}"
        hiIsConst = true
    } elif (fr.sources[0] is ExprConstURange) {
        let fromto = unsafe(reinterpret<uint2>((fr.sources[0] as ExprConstURange).value))
        lo = "{fromto.x}u"
        hi = "{fromto.y}u"
        hiIsConst = true
    } else {
        let src = fr.sources[0] ?as ExprCall
        if (src == null || (src.name != "range" && src.name != "urange")) {
            shader_error(ctx, fr.at, "for-loop source must be range(...) or urange(...)")
            return
        }
        let na = length(src.arguments)
        if (na != 1 && na != 2) {
            shader_error(ctx, fr.at, "range with a step is not supported")
            return
        }
        lo = na == 2 ? emit_value(ctx, src.arguments[0]) : (isU ? "0u" : "0")
        hi = emit_value(ctx, src.arguments[na - 1])
        hiIsConst = src.arguments[na - 1] is ExprConstInt || src.arguments[na - 1] is ExprConstUInt
    }
    let ivName = string(iv.name)
    // the induction variable is a local like any other: inside a splice it must not capture a
    // substituted argument's text (an outer `i` passed as an argument, an inner `for (i ...)`)
    ctx.renames[ivName] = local_msl_name(ctx, ivName)
    let mn = ctx.renames[ivName]
    emit_loop_hints(ctx, fr.annotations, fr.at, indent, lines)
    note(ctx, "stmt.for")
    if (hiIsConst) {
        lines |> push("{indent}for ({tname} {mn} = {lo}; {mn} < {hi}; ++{mn}) \{")
    } else {
        let en = local_msl_name(ctx, "{mn}_end")     // the derived bound is a local too
        lines |> push("{indent}for ({tname} {mn} = {lo}, {en} = {hi}; {mn} < {en}; ++{mn}) \{")
    }
    emit_stmt(ctx, fr.body, indent + "    ", lines)
    lines |> push("{indent}\}")
}

// ===== user-function emission (Phase 0) =====

// The address space a pointer PARAMETER declares: unmarked is `device`, `@threadgroup` opts into
// threadgroup memory. das `T?` carries no space of its own, and every call site is cross-checked
// against this against the provenance of the pointer it passes.
def private ptr_param_space(v : VariablePtr) : string {
    for (a in v.annotation) {
        if (a.name == "threadgroup") {
            return "threadgroup"
        }
    }
    return "device"
}

def private ufn_param_ptr(var ctx : MslCtx; v : VariablePtr; t : TypeDecl?;
                          dname, name : string; at : LineInfo) : string {
    let pt = t.firstType
    if (pt == null) {
        shader_error(ctx, at, "parameter `{dname}` is a void pointer - MSL needs an element type")
        return ""
    }
    if (reject_cpu_only_width(ctx, at, pt)) {
        return ""
    }
    let elem = msl_buffer_elem_name(pt)
    if (empty(elem)) {
        shader_error(ctx, at, "parameter `{dname}` pointee type has no MSL form")
        return ""
    }
    if (elem != msl_type_name(pt)) {
        shader_error(ctx, at,
            "parameter `{dname}`: 3-lane packed elements do not lower through pointer parameters")
        return ""
    }
    let space = ptr_param_space(v)
    ctx.ptr_space[dname] = space
    // the POINTEE's const is the MSL const — `T const?` is read-only, `T?` may be stored through
    let isc = pt.flags.constant
    note(ctx, isc ? "ufn.param.ptr.{space}_const" : "ufn.param.ptr.{space}")
    return isc ? "{space} const {elem}* {name}" : "{space} {elem}* {name}"
}

// MSL parameter for one das helper argument; "" = error already reported. Address space is
// fully determined by the das type: array<T> can only be an @ssbo member (device), a fixed
// array only a @workgroup member (threadgroup), everything else travels by value or thread-ref
def private ufn_param(var ctx : MslCtx; v : VariablePtr; at : LineInfo) : string {
    let dname = string(v.name)
    let name = msl_safe_name(dname)
    ctx.renames[dname] = name
    let t = v._type
    if (t == null) {
        shader_error(ctx, at, "parameter `{dname}` has no type")
        return ""
    }
    if (t.baseType == Type.tArray) {
        if (reject_cpu_only_width(ctx, at, t.firstType)) {
            return ""
        }
        let elem = msl_buffer_elem_name(t.firstType)
        if (empty(elem)) {
            shader_error(ctx, at, "parameter `{dname}` element type has no MSL form")
            return ""
        }
        if (elem != msl_type_name(t.firstType)) {
            shader_error(ctx, at,
                "parameter `{dname}`: 3-lane packed elements do not lower through parameters")
            return ""
        }
        note(ctx, t.flags.constant ? "ufn.param.buffer_const" : "ufn.param.buffer")
        return t.flags.constant ? "device const {elem}* {name}" : "device {elem}* {name}"
    }
    if (t.baseType == Type.tFixedArray) {
        if (reject_cpu_only_width(ctx, at, t.firstType)) {
            return ""
        }
        let elem = msl_type_name(t.firstType)
        if (empty(elem)) {
            shader_error(ctx, at, "parameter `{dname}` element type has no MSL form")
            return ""
        }
        note(ctx, t.flags.constant ? "ufn.param.tg_const" : "ufn.param.tg")
        return t.flags.constant ? "threadgroup const {elem}* {name}" : "threadgroup {elem}* {name}"
    }
    if (t.baseType == Type.tPointer) {
        return ufn_param_ptr(ctx, v, t, dname, name, at)
    }
    if (reject_cpu_only_width(ctx, at, t)) {
        return ""
    }
    let tn = msl_type_name(t)
    if (empty(tn)) {
        shader_error(ctx, at, "parameter `{dname}` type has no MSL form (scalars, their 2/3/4 " +
            "vectors, array<T>, T[N])")
        return ""
    }
    if (t.flags.ref && !t.flags.constant) {
        note(ctx, "ufn.param.ref")
        return "thread {tn}& {name}"
    }
    note(ctx, "ufn.param.value")
    return "{tn} {name}"   // const refs on scalars degrade to by-value — semantically equal
}

def private emit_one_ufn(var ctx : MslCtx; idx : int) {
    // per-function scope: the local-name state swaps out around the body emission
    var save_renames <- ctx.renames
    var save_ptrs <- ctx.ptrs
    var save_ptr_space <- ctx.ptr_space
    let save_self = ctx.self_name
    let fn = ctx.user_fns[idx].fn
    ctx.self_name = ""
    var params : array<string>
    params |> reserve(length(fn.arguments) + 4)
    for (v in fn.arguments) {
        let p = ufn_param(ctx, v, fn.at)
        if (!empty(p)) {
            params |> push(p)
        }
    }
    var hidden <- ufn_hidden_builtins(ctx, idx)
    for (b in hidden) {
        let bi = builtin_msl_info(b)
        note(ctx, "ufn.param.hidden_builtin")
        params |> push("{bi.mslType} {b}")
    }
    delete hidden
    var ret = "void"
    if (fn.result != null && fn.result.baseType != Type.tVoid) {
        if (!reject_cpu_only_width(ctx, fn.at, fn.result)) {
            ret = msl_type_name(fn.result)
            if (empty(ret)) {
                shader_error(ctx, fn.at,
                    "return type of `{ctx.user_fns[idx].name}` has no MSL form")
                ret = "void"
            }
        }
    }
    var body_lines : array<string>
    ctx.fn_depth++
    emit_stmt(ctx, fn.body, "    ", body_lines)
    ctx.fn_depth--
    note(ctx, "decl.user_fn")
    let sig = "{ret} {ctx.user_fns[idx].name}({join(params, ", ")})"
    ctx.user_fns[idx].proto = "{sig};"
    ctx.user_fns[idx].text = build_string() $(var w) {
        w |> write(sig)
        w |> write(" \{\n")
        w |> write(join(body_lines, "\n"))
        w |> write("\n\}")
    }
    delete params
    delete body_lines
    ctx.self_name = save_self
    ctx.renames <- save_renames
    ctx.ptrs <- save_ptrs
    ctx.ptr_space <- save_ptr_space
}

// free functions: prototypes first, then bodies, in pinned (name-sorted) order — call order
// can't bite. Methods never emit as functions — their bodies splice at each call site.
def private emit_user_fns(var ctx : MslCtx) : string {
    if (empty(ctx.user_fns)) {
        return ""
    }
    var order <- [for (i in range(length(ctx.user_fns))); i; where !ctx.user_fns[i].is_method]
    order |> sort() <| cmp_by(ctx.user_fns[_].name)
    for (i in order) {
        emit_one_ufn(ctx, i)
    }
    return build_string() $(var w) {
        for (i in order) {
            w |> write(ctx.user_fns[i].proto)
            w |> write("\n")
        }
        for (i in order) {
            w |> write(ctx.user_fns[i].text)
            w |> write("\n")
        }
    }
}

// ===== kernel signature + driver =====

[macro_function]
def public kernel_entry_name(fn : FunctionPtr; cfg : MslEmitConfig) : string =>
    shader_entry_name(fn, cfg.kernel_name, MSL_RESERVED)

//! Lower a [metal_kernel] class method to MSL text. On any error the return is "" and `errors`
//! explains; `census` collects the construct kinds emitted (gate B).
[macro_function]
def public generate_msl(fn : FunctionPtr; var errors : array<string>; cfg : MslEmitConfig; var census : table<string>; var tgmem : uint64&) : string {
    var ctx = MslCtx()
    ctx.float_a_ok = cfg.float_a_ok
    if (fn == null) {
        errors |> push("generate_msl: null function")
        return ""
    }
    if (fn.classParent == null) {
        errors |> push("[metal_kernel] `{fn.name}` is not a class method - kernels are methods of a class whose @ssbo members declare the buffers")
        return ""
    }
    if ((fn.arguments |> length) != 1) {
        errors |> push("[metal_kernel] `{fn.name}` must take no parameters beyond self - kernels read/write only @ssbo/@uniform members")
        return ""
    }
    ctx.self_name = string(fn.arguments[0].name)
    ctx.kcls = unsafe(reinterpret<StructurePtr>(fn.classParent))   // the devirtualization table
    scan_members(ctx, fn)
    scan_body(ctx, fn.body)
    // The emit pass RE-walks what the scan just refused, and a splice emits by recursion — a
    // recursive method the scan already reported would blow the emitter's own stack and lose the
    // clean diagnostic. Nothing below can un-refuse a scan error, so stop here.
    if (!empty(ctx.errors)) {
        errors |> push_from(ctx.errors)
        return ""
    }

    // @workgroup members lower to ONE dynamic [[threadgroup(0)]] buffer + derived pointers, NOT
    // static threadgroup arrays: the AGX backend constant-folds tile pointers into a static
    // array's absolute addresses, and the large offsets re-materialize as integer adds inside
    // the math-bound loop phase (ISA-measured on mul_mm: 40 vs 24 iadds/iteration, the das
    // kernel's whole residual vs llama.cpp). The opaque dynamic base keeps small carried
    // offsets. Layout: name-sorted, each member 16B-aligned; the total ships as the `_tgmem`
    // companion and the dispatch sets setThreadgroupMemoryLength(index 0) with it.
    var tg_lines : array<string>
    var wg_names <- [for (name, m in keys(ctx.members), values(ctx.members)); name; where m.workgroup]
    wg_names |> sort()
    tg_lines |> reserve(length(wg_names))
    tgmem = 0ul
    for (name in wg_names) {
        let moff = tgmem
        ctx.members[name].wg_off = moff
        let m = ctx.members[name]
        tgmem = (moff + m.wg_bytes + 15ul) & ~15ul
        let base = moff == 0ul ? "(shmem)" : "(shmem + {int64(moff)})"
        var pname = m.msl_name
        if (m.wg_dim > 0) {
            note(ctx, "decl.shmem_ptr_array")
        } else {
            // scalar member: the pointer takes a derived name and every access dereferences it
            note(ctx, "decl.shmem_ptr")
            pname = "{m.msl_name}_wg"
            ctx.members[name].msl_name = "(*{pname})"
        }
        tg_lines |> push("    threadgroup {m.elem} * {pname} = (threadgroup {m.elem} *){base};")
    }

    // plain (state) members: kernel-entry thread-locals, declared after the threadgroup
    // pointers — every spliced method body reads/writes them by name (scope splicing)
    var state_lines : array<string>
    var st_names <- [for (name, m in keys(ctx.members), values(ctx.members)); name; where m.state]
    st_names |> sort()
    state_lines |> reserve(length(st_names))
    for (name in st_names) {
        let m = ctx.members[name]
        if (m.sptr) {
            if (empty(m.sptr_space)) {
                shader_error(ctx, fn.at, "pointer member `{name}` is never assigned from a " +
                    "kernel buffer - its address space cannot be resolved")
                continue
            }
            note(ctx, "decl.state.ptr")
            state_lines |> push("    {m.sptr_space}{m.sptr_const ? " const" : ""} {m.elem} * {m.msl_name} = nullptr;")
        } elif (m.wg_dim > 0) {
            note(ctx, "decl.state.arr")
            state_lines |> push("    {m.elem} {m.msl_name}[{m.wg_dim}] = \{\};")
        } else {
            note(ctx, "decl.state")
            state_lines |> push("    {m.elem} {m.msl_name} = {empty(m.init_text) ? "\{\}" : m.init_text};")
        }
    }

    // user functions discovered by the scan emit after the tg rewrite (scalar-wg member reads
    // inside method bodies need the derived-pointer spelling), before the kernel body
    let user_fn_text = emit_user_fns(ctx)

    var body_lines : array<string>
    ctx.tail_ok = true
    emit_stmt(ctx, fn.body, "    ", body_lines)

    var params : array<string>
    params |> reserve((ctx.members |> length) + (ctx.builtins_used |> length))
    var ordered <- [for (name, m in keys(ctx.members), values(ctx.members)); name; where !m.workgroup && !m.state]
    ordered |> sort() <| cmp_by(ctx.members?[_]?.binding ?? 0)
    for (name in ordered) {
        let m = ctx.members[name]
        if (m.uniform) {
            if (m.written) {
                shader_error(ctx, fn.at, "@uniform member `{name}` is written - uniforms are " +
                    "read-only; outputs are @ssbo buffers")
                continue
            }
            note(ctx, m.packed ? "param.uniform_packed" : "param.uniform")
            params |> push("constant {m.elem}& {m.msl_name} [[buffer({m.binding})]]")
        } elif (m.written) {
            note(ctx, m.packed ? "param.buffer_packed" : "param.buffer")
            params |> push("device {m.elem}* {m.msl_name} [[buffer({m.binding})]]")
        } else {
            note(ctx, m.packed ? "param.buffer_const_packed" : "param.buffer_const")
            params |> push("device const {m.elem}* {m.msl_name} [[buffer({m.binding})]]")
        }
    }
    var bnames <- [for (name in keys(ctx.builtins_used)); name]
    bnames |> sort()
    for (name in bnames) {
        let bi = builtin_msl_info(name)
        note(ctx, "param.builtin.{bi.attr}")
        params |> push("{bi.mslType} {name} [[{bi.attr}]]")
    }
    if (!empty(wg_names)) {
        note(ctx, "param.shmem")
        params |> push("threadgroup char * shmem [[threadgroup(0)]]")
    }

    if (!empty(ctx.errors)) {
        errors |> push_from(ctx.errors)
        return ""
    }

    note(ctx, "preamble")
    note(ctx, "kernel_sig")
    var helper_text = ""
    if (!empty(ctx.helpers)) {
        var hs <- [for (h in keys(ctx.helpers)); MSL_DOT_HELPERS?[h] ?? ""]
        hs |> sort()    // table iteration order is hash-based — pin the emitted order
        helper_text = join(hs, "\n") + "\n"
    }
    if (!empty(ctx.const_tables)) {
        var cts <- [for (v in values(ctx.const_tables)); v]
        cts |> sort()   // pinned order, same reason
        helper_text = join(cts, "\n") + "\n" + helper_text
    }
    if (!empty(ctx.arg_structs)) {
        // @uniform struct definitions come first — the kernel signature names them.
        // Sorted: table order is hash-based
        var us <- [for (v in values(ctx.arg_structs)); v]
        us |> sort()
        note(ctx, "decl.uniform_struct")
        helper_text = join(us, "\n") + "\n" + helper_text
    }
    var mpp_include = ""
    if (!empty(ctx.gen_helpers) || !empty(ctx.tg_accs) || ctx.mpp_used) {
        // Metal-4 tensor ops: the MPP include + namespace (the tg protocol emits inline —
        // no helpers, include still required), then generated helpers in pinned (sorted) order
        mpp_include = "#include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>\nusing namespace mpp::tensor_ops;\n"
        var gh <- [for (k in keys(ctx.gen_helpers)); k]
        gh |> sort()
        helper_text += build_string() $(var w) {
            for (k in gh) {
                w |> write(ctx.gen_helpers[k])
                w |> write("\n")
            }
        }
    }
    var entry_attr = ""
    if (cfg.max_threads > 0) {
        note(ctx, "kernel.max_threads")
        entry_attr = "[[max_total_threads_per_threadgroup({cfg.max_threads})]] "
    }
    let entry_name = kernel_entry_name(fn, cfg)
    let chunks = [
        "#include <metal_stdlib>\nusing namespace metal;\n{mpp_include}{helper_text}{user_fn_text}",
        "{entry_attr}kernel void {entry_name}(",
        join(params, ",\n        "),
        ") \{\n",
        empty(tg_lines) ? "" : join(tg_lines, "\n") + "\n",
        empty(state_lines) ? "" : join(state_lines, "\n") + "\n",
        join(body_lines, "\n"),
        "\n\}\n"
    ]
    for (kind in keys(ctx.census)) {
        census |> insert(kind)
    }
    return join(chunks, "")
}

