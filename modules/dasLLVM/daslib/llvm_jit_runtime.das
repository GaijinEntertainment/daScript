options gen2

options indenting = 4
options no_unused_block_arguments = false
options no_unused_function_arguments = false
options relaxed_pointer_const

module llvm_jit_runtime shared private

require llvm/daslib/llvm_boost
require llvm/daslib/llvm_dsl
require llvm/daslib/llvm_jit_common
require llvm/daslib/ir_dsl
require jit

//! The runtime entry points jitted code calls that are plain IR, the twins of src/builtin/jit_runtime.cpp:
//! each keeps its old C++ name and signature and is an internal function of every module that calls it.

//! the IR runtime helpers; each value's name is the helper's symbol
enum public JitRuntime {
    jit_str_cmp
    jit_array_lock
    jit_array_unlock
    jit_table_lock
    jit_table_unlock
    jit_prologue
    jit_epilogue
    jit_half_to_float
    jit_float_to_half
    jit_enter_fast_call
    jit_leave_fast_call
    jit_enter_stack
    jit_leave_stack
    jit_check_stack
    jit_count_round
    jit_count_stretch
}

//! calls runtime helper `fn`, defining its body into g_mod on the module's first call
def public build_jit_runtime_call(b : LLVMBuilderRef; fn : JitRuntime; var args : LLVMOpaqueValue? []) : LLVMOpaqueValue? {
    var f = LLVMGetNamedFunction(g_mod, "{fn}")
    if (f == null) {
        f = define_jit_runtime_helper(fn)
    }
    return LLVMBuildCall2(b, LLVMGlobalGetValueType(f), f, args, "")
}

def private define_jit_runtime_helper(fn : JitRuntime) : LLVMOpaqueValue? {
    let name = "{fn}"
    if (fn == JitRuntime.jit_str_cmp) return define_str_cmp(name)
    if (fn == JitRuntime.jit_array_lock) return define_lock(name, "array")
    if (fn == JitRuntime.jit_table_lock) return define_lock(name, "table")
    if (fn == JitRuntime.jit_array_unlock) return define_unlock(name, "array")
    if (fn == JitRuntime.jit_table_unlock) return define_unlock(name, "table")
    if (fn == JitRuntime.jit_prologue) return define_prologue(name)
    if (fn == JitRuntime.jit_half_to_float) return define_half_to_float(name)
    if (fn == JitRuntime.jit_float_to_half) return define_float_to_half(name)
    if (fn == JitRuntime.jit_enter_fast_call) return define_enter_fast_call(name)
    if (fn == JitRuntime.jit_leave_fast_call) return define_leave_fast_call(name)
    if (fn == JitRuntime.jit_enter_stack) return define_enter_stack(name)
    if (fn == JitRuntime.jit_leave_stack) return define_leave_stack(name)
    if (fn == JitRuntime.jit_check_stack) return define_check_stack(name)
    if (fn == JitRuntime.jit_count_round) return define_count_round(name)
    if (fn == JitRuntime.jit_count_stretch) return define_count_stretch(name)
    return define_epilogue(name)
}

//! strcmp where a null string reads as ""
def private define_str_cmp(name : string) : LLVMOpaqueValue? {
    let strcmp_type = jit_fn_type($(sA, sB : void?) : int {})
    return ir_function(name, strcmp_type, -1, -1) {
        let a = select(is_null(arg(0)), text(""), arg(0))
        let b = select(is_null(arg(1)), text(""), arg(1))
        ret(ir(LLVMBuildCall2(ir_builder(), strcmp_type, declare_extern_fn("strcmp", strcmp_type), fixed_array(a.v, b.v), "")))
    }
}

//! a field of the lock header Array and Table share, on the helper's first argument
def private header(f : JIT_ARRAY) : Ir =>
    field(arg(0), jit_struct_type(type<tuple<data : void?; size : int64; capacity : int64; magic : int; lock : int; flags : int>>), int(f))

//! array_lock / table_lock (runtime_array.cpp, runtime_table.cpp)
def private define_lock(name, what : string) : LLVMOpaqueValue? {
    return ir_function(name, jit_fn_type($(arr, ctx, at : void?) : void {}), 1, 2) {
        return_if((load32(header(JIT_ARRAY.FLAGS)) & ir(ARRAY_LOCK_EXEMPT_FLAGS)) != ir(0u))
        let lock = load32(header(JIT_ARRAY.LOCK))
        let first = lock == ir(0u)
        throw_if(load32(header(JIT_ARRAY.MAGIC)) != select(first, ir(0u), ir(ARRAY_MAGIC)), select(first,
            text("{what} magic mismatch on first lock, was it moved or overwritten?"),
            text("{what} magic mismatch on lock, was it moved or overwritten?")))
        let counted = lock + ir(1u)
        store(header(JIT_ARRAY.LOCK), counted)
        throw_if(counted == ir(0u), text("{what} lock overflow, was it moved or overwritten?"))
        store(header(JIT_ARRAY.MAGIC), ir(ARRAY_MAGIC))
    }
}

//! array_unlock / table_unlock: the last unlock clears the magic
def private define_unlock(name, what : string) : LLVMOpaqueValue? {
    return ir_function(name, jit_fn_type($(arr, ctx, at : void?) : void {}), 1, 2) {
        return_if((load32(header(JIT_ARRAY.FLAGS)) & ir(ARRAY_LOCK_EXEMPT_FLAGS)) != ir(0u))
        throw_if(load32(header(JIT_ARRAY.MAGIC)) != ir(ARRAY_MAGIC), text("{what} magic mismatch on unlock, was it moved or overwritten?"))
        let lock = load32(header(JIT_ARRAY.LOCK))
        throw_if(lock == ir(0u), text("{what} lock underflow, was it moved or overwritten?"))
        let left = lock - ir(1u)
        store(header(JIT_ARRAY.LOCK), left)
        store(header(JIT_ARRAY.MAGIC), select(left == ir(0u), ir(0u), ir(ARRAY_MAGIC)))
    }
}

//! `__asan_poison_memory_region` / `__asan_unpoison_memory_region` over `size` bytes at `p` - the calls
//! StackAllocator's pop and push make on an asan host
def private asan_region(which : string; p, size : Ir) {
    let typ = jit_fn_type($(p : void?; size : uint64) : void {})
    LLVMBuildCall2(ir_builder(), typ, declare_extern_fn("__asan_{which}_memory_region", typ), fixed_array(p.v, size.v), "")
}

def private address(p : Ir) : Ir => ir(LLVMBuildPtrToInt(ir_builder(), p.v, g_prim_t.t_int64, ""))

//! how far the machine stack has grown: the address of a local of the
//! function being built
def private stack_address() : Ir => address(ir(LLVMBuildAlloca(ir_builder(), g_prim_t.t_int8, "")))

def private eval_top_offset() : Ir =>
    ir(context_offset_value(ir_builder(), "evalTop", CONTEXT_OFFSET_OF_EVAL_TOP))

//! StackAllocator::push (heap.h) into the caller's stack state, then the Prologue a stack walk reads (simulate.h);
//! StackAllocator's stack and stackTop are the pointers beside its evalTop
def private define_prologue(name : string) : LLVMOpaqueValue? {
    return ir_function(name, jit_fn_type($(funcName, funcLineInfo : void?; stackSize : int; stackState, ctx, at : void?) : void {}), 4, 5) {
        let evalTopP = offset(arg(4), eval_top_offset())
        let stackTopP = ptr_slot(evalTopP, 1)
        let top = load_ptr(stackTopP)
        let newTop = offset(top, -zext64(arg(2)))
        throw_if(below(newTop, load_ptr(ptr_slot(evalTopP, -1))), text("stack overflow"))
        store(field(arg(3), g_t_stack_state, 0), load_ptr(evalTopP))
        store(field(arg(3), g_t_stack_state, 1), top)
        store(stackTopP, newTop)
        store(evalTopP, newTop)
        if (JIT_HOST_ASAN) {
            asan_region("unpoison", newTop, zext64(arg(2)))
        }
        let pt = jit_struct_type(type<tuple<info : void?; fileName : void?; functionLine : void?; stackSize : int; flags : int>>)
        let is_jit = ir(1u)
        for (i, v in range(5), fixed_array(ir(LLVMConstNull(g_prim_t.LLVMVoidPtrType())), arg(0), arg(1), arg(2), is_jit)) {
            store(field(newTop, pt, i), v)
        }
    }
}

def private fast_call_depth_offset() : Ir =>
    ir(context_offset_value(ir_builder(), "fastCallDepth", CONTEXT_OFFSET_OF_FAST_CALL_DEPTH))

def private define_enter_fast_call(name : string) : LLVMOpaqueValue? {
    let fn_type = jit_fn_type($(message : void?; cap : int; ctx, at : void?) : void {})
    return ir_function(name, fn_type, 2, 3) {
        let depthP = offset(arg(2), fast_call_depth_offset())
        let depth = load32(depthP) + ir(1u)
        store(depthP, depth)
        throw_if(above(depth, arg(1)), arg(0))
    }
}

def private define_leave_fast_call(name : string) : LLVMOpaqueValue? {
    return ir_function(name, jit_fn_type($(ctx : void?) : void {}), 0, -1) {
        let depthP = offset(arg(0), fast_call_depth_offset())
        store(depthP, load32(depthP) - ir(1u))
    }
}

def private stack_floor_offset() : Ir =>
    ir(context_offset_value(ir_builder(), "jitStackFloor", CONTEXT_OFFSET_OF_JIT_STACK_FLOOR))

//! the floor an entry from outside JIT code found; with none set, the
//! machine stack ends `size` bytes below that entry from here on
def private define_enter_stack(name : string) : LLVMOpaqueValue? {
    return ir_function(name, jit_fn_type($(size : int; ctx : void?) : void? {}), 1, -1) {
        let floorP = offset(arg(1), stack_floor_offset())
        let was = load_ptr(floorP)
        store(floorP, select(is_null(was), stack_address() - zext64(arg(0)), address(was)))
        ret(was)
    }
}

def private define_leave_stack(name : string) : LLVMOpaqueValue? {
    return ir_function(name, jit_fn_type($(was, ctx : void?) : void {}), 1, -1) {
        store(offset(arg(1), stack_floor_offset()), arg(0))
    }
}

def private define_check_stack(name : string) : LLVMOpaqueValue? {
    return ir_function(name, jit_fn_type($(message, ctx, at : void?) : void {}), 1, 2) {
        let floor = address(load_ptr(offset(arg(1), stack_floor_offset())))
        throw_if(below(stack_address(), floor), arg(0))
    }
}

def private count_down(rounds, ctx : Ir) {
    let offs = context_offset_value(ir_builder(), "keepAliveLeft", CONTEXT_OFFSET_OF_KEEP_ALIVE)
    let leftP = offset(ctx, ir(offs))
    let left = zext64(load32(leftP))
    store(leftP, trunc(left - rounds, g_prim_t.t_int32))
    return_if(below(rounds, left))
    call(FN_JIT_KEEP_ALIVE, [ctx])
}

def private define_count_round(name : string) : LLVMOpaqueValue? {
    return ir_function(name, jit_fn_type($(ctx : void?) : void {}), 0, -1) {
        count_down(ir(1ul), arg(0))
    }
}

[arch(at="../ARCHITECTURE_KEEP_ALIVE.md#keep-alive-stretches")]
def private define_count_stretch(name : string) : LLVMOpaqueValue? {
    let fnType = jit_fn_type($(rounds, uncounted : int64; ctx : void?) : void {})
    return ir_function(name, fnType, 2, -1) {
        let known = intrinsic("llvm.is.constant", g_prim_t.t_int64, [arg(0)])
        return_if(known & !above(arg(0), arg(1)))
        count_down(arg(0), arg(2))
    }
}

//! StackAllocator::pop back to the state jit_prologue saved
def private define_epilogue(name : string) : LLVMOpaqueValue? {
    return ir_function(name, jit_fn_type($(stackState, ctx : void?) : void {}), 1, -1) {
        let evalTopP = offset(arg(1), eval_top_offset())
        if (JIT_HOST_ASAN) {
            let top = load_ptr(ptr_slot(evalTopP, 1))
            let saved = load_ptr(field(arg(0), g_t_stack_state, 1))
            asan_region("poison", top, address(saved) - address(top))
        }
        store(evalTopP, load_ptr(field(arg(0), g_t_stack_state, 0)))
        store(ptr_slot(evalTopP, 1), load_ptr(field(arg(0), g_t_stack_state, 1)))
    }
}

//! das_float16_to_float (vectypes.h); inlined, so a vector convert vectorizes
def private define_half_to_float(name : string) : LLVMOpaqueValue? {
    let fn = ir_function(name, LLVMFunctionType(g_prim_t.t_float, [g_prim_t.t_half]), -1, -1) {
        let h = zext32(ir(LLVMBuildBitCast(ir_builder(), arg(0).v, g_prim_t.t_int16, "")))
        let sign = (h & ir(0x8000u)) << ir(16u)
        let em = h & ir(0x7fffu)
        // a subnormal half is its mantissa times 2^-24, exact in float
        let subnormal = as_bits(to_float(em)) - ir(24u << 23u)
        let normal = (em + ir((127u - 15u) << 10u)) << ir(13u)
        let inf_nan = ir(0x7f800000u) | ((em & ir(0x3ffu)) << ir(13u))
        let r = select(at_least(em, ir(31u << 10u)), inf_nan,
            select(at_least(em, ir(1u << 10u)), normal, select(em != ir(0u), subnormal, ir(0u))))
        ret(as_float(sign | r))
    }
    LLVMAddAttributeToFunction(fn, LLVMGetEnumAttribute(g_ctx, "alwaysinline"))
    return fn
}

//! das_float_to_float16 (vectypes.h): round to nearest even; inlined, so a vector convert vectorizes
def private define_float_to_half(name : string) : LLVMOpaqueValue? {
    let fn = ir_function(name, LLVMFunctionType(g_prim_t.t_half, [g_prim_t.t_float]), -1, -1) {
        let x = as_bits(arg(0))
        let sign = (x >> ir(16u)) & ir(0x8000u)
        let em = x & ir(0x7fffffffu)
        let nan_mant = select(above(em, ir(0x7f800000u)), ((em >> ir(13u)) & ir(0x3ffu)) | ir(1u), ir(0u))
        let to_subnormal = below(em, ir((127u - 14u) << 23u))
        let sh = select(to_subnormal, ir(126u) - (em >> ir(23u)), ir(13u))
        let base = select(to_subnormal, (em & ir(0x7fffffu)) | ir(0x800000u), em - ir((127u - 15u) << 23u))
        let rem = base & ((ir(1u) << sh) - ir(1u))
        let q = base >> sh
        let halfway = ir(1u) << (sh - ir(1u))
        let up = above(rem, halfway) | ((rem == halfway) & ((q & ir(1u)) != ir(0u)))
        let r = select(at_least(em, ir(0x7f800000u)), ir(31u << 10u) | nan_mant,
            select(at_least(em, ir((127u + 16u) << 23u)), ir(31u << 10u),
            select(below(em, ir((127u - 25u) << 23u)), ir(0u), q + zext32(up))))
        let bits = LLVMBuildTrunc(ir_builder(), (sign | r).v, g_prim_t.t_int16, "")
        ret(ir(LLVMBuildBitCast(ir_builder(), bits, g_prim_t.t_half, "")))
    }
    LLVMAddAttributeToFunction(fn, LLVMGetEnumAttribute(g_ctx, "alwaysinline"))
    return fn
}

def private fp_lane_bits(t : LLVMOpaqueType?) : int {
    let lane = LLVMGetTypeKind(t) == LLVMTypeKind.LLVMVectorTypeKind ? LLVMGetElementType(t) : t
    let kind = LLVMGetTypeKind(lane)
    return kind == LLVMTypeKind.LLVMHalfTypeKind ? 16 : (kind == LLVMTypeKind.LLVMFloatTypeKind ? 32 : 64)
}

//! one scalar lane between half and float or double, through the helpers
def private soft_fp_lane(b : LLVMBuilderRef; val : LLVMOpaqueValue?; dstType : LLVMOpaqueType?) : LLVMOpaqueValue? {
    if (fp_lane_bits(LLVMTypeOf(val)) == 16) {
        let f = build_jit_runtime_call(b, JitRuntime.jit_half_to_float, fixed_array(val))
        return fp_lane_bits(dstType) == 32 ? f : LLVMBuildFPExt(b, f, dstType, "")
    }
    let f = fp_lane_bits(LLVMTypeOf(val)) == 32 ? val : LLVMBuildFPTrunc(b, val, g_prim_t.t_float, "")
    return build_jit_runtime_call(b, JitRuntime.jit_float_to_half, fixed_array(f))
}

//! fpext / fptrunc between half, float and double, scalar or vector. Without hardware half converts
//! (x86-64 without F16C) LLVM would lower a half convert to a compiler-rt call the JIT does not link,
//! so there each half lane converts through jit_half_to_float / jit_float_to_half.
def public build_fp_convert(target : JitTarget; b : LLVMBuilderRef; val : LLVMOpaqueValue?;
                            dstType : LLVMOpaqueType?; name : string) : LLVMOpaqueValue? {
    let srcType = LLVMTypeOf(val)
    let srcBits = fp_lane_bits(srcType)
    let dstBits = fp_lane_bits(dstType)
    if (srcBits == dstBits) return val
    if (target_has_half_converts(target) || (srcBits != 16 && dstBits != 16)) {
        return srcBits < dstBits ? LLVMBuildFPExt(b, val, dstType, name) : LLVMBuildFPTrunc(b, val, dstType, name)
    }
    if (LLVMGetTypeKind(srcType) != LLVMTypeKind.LLVMVectorTypeKind) return soft_fp_lane(b, val, dstType)
    let dstLane = LLVMGetElementType(dstType)
    var res = LLVMGetUndef(dstType)
    for (i in range(int(LLVMGetVectorSize(srcType)))) {
        let lane = LLVMBuildExtractElement(b, val, g_prim_t.ConstI32(i), "")
        res = LLVMBuildInsertElement(b, res, soft_fp_lane(b, lane, dstLane), g_prim_t.ConstI32(i),
            "")
    }
    return res
}
