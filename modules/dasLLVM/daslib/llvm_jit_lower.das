options gen2
options indenting = 4

module llvm_jit_lower shared private

require llvm/daslib/llvm_boost
require llvm/daslib/llvm_jit_common
require llvm/daslib/llvm_jit_intrin
require daslib/ast_boost
require daslib/lpipe

def private jit_append_bb(ctx : JitCtx; name : string) {
    let ffunc = LLVMGetBasicBlockParent(LLVMGetInsertBlock(ctx.builder))
    return LLVMAppendBasicBlockInContext(ctx.ctx, ffunc, name)
}

def private jit_select(ctx : JitCtx; cond : LLVMOpaqueValue?; typ : LLVMOpaqueType?;
                       if_true, if_false : block<LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    if (LLVMIsConstant(cond) != 0) {
        let val = LLVMConstIntGetZExtValue(cond)
        return val != 0ul ? invoke(if_true) : invoke(if_false)
    }
    var check_true = jit_append_bb(ctx, "check_true")
    var check_false = jit_append_bb(ctx, "check_false")
    var check_end = jit_append_bb(ctx, "check_end")
    var phi_true = jit_append_bb(ctx, "phi_true")
    var phi_false = jit_append_bb(ctx, "phi_false")
    LLVMBuildCondBr(ctx.builder, cond, check_true, check_false)
    LLVMPositionBuilderAtEnd(ctx.builder, check_true)
    var pt = invoke(if_true)
    LLVMBuildBr(ctx.builder, phi_true)
    LLVMPositionBuilderAtEnd(ctx.builder, phi_true)
    LLVMBuildBr(ctx.builder, check_end)
    LLVMPositionBuilderAtEnd(ctx.builder, check_false)
    var pf = invoke(if_false)
    LLVMBuildBr(ctx.builder, phi_false)
    LLVMPositionBuilderAtEnd(ctx.builder, phi_false)
    LLVMBuildBr(ctx.builder, check_end)
    LLVMPositionBuilderAtEnd(ctx.builder, check_end)
    var phi = LLVMBuildPhi(ctx.builder, typ, "select")
    LLVMAddIncoming(phi, fixed_array(pt, pf), fixed_array(phi_true, phi_false))
    return phi
}

def private lower_array_push_back(ctx : JitCtx; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>;
                                  slow : block<() : LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    let arr_ptr = arguments[0]
    let arrTy = type_to_llvm_type(expr.arguments[0]._type)
    var hdr = LLVMBuildLoad2(ctx.builder, arrTy, arr_ptr, "push.hdr")
    var size = LLVMBuildExtractValue(ctx.builder, hdr, uint(JIT_ARRAY.SIZE), "push.size")
    var cap = LLVMBuildExtractValue(ctx.builder, hdr, uint(JIT_ARRAY.CAPACITY), "push.cap")
    var lock = LLVMBuildExtractValue(ctx.builder, hdr, uint(JIT_ARRAY.LOCK), "push.lock")
    var unlocked = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntEQ, lock,
        LLVMConstInt(LLVMTypeOf(lock), 0ul, 0), "push.unlocked")
    var fits = LLVMBuildICmp(ctx.builder, LLVMIntPredicate.LLVMIntULT, size, cap, "push.fits")
    var fast = LLVMBuildAnd(ctx.builder, unlocked, fits, "push.fast")
    var res = jit_select(ctx, fast, ctx.types.t_int64) {
        var sizePtr = LLVMBuildStructGEP2(ctx.builder, arrTy, arr_ptr, uint(JIT_ARRAY.SIZE), "push.sizep")
        var next = LLVMBuildAdd(ctx.builder, size, LLVMConstInt(LLVMTypeOf(size), 1ul, 0), "push.next")
        LLVMBuildStore(ctx.builder, next, sizePtr)
        return size
    }
    lpipe() {
        return invoke(slow)
    }
    return res
}

def private gate_array_push_back(expr : ExprCallFunc?) : bool {
    if (length(expr.arguments) < 2) return false
    assume argT = expr.arguments[0]._type
    return argT != null && argT.isGoodArrayType
}

let private g_lower_lookup <- {
    "$::__builtin_array_push_back" => @@lower_array_push_back
}

let private g_lower_gate <- {
    "$::__builtin_array_push_back" => @@gate_array_push_back
}

def private lowering_name(expr : ExprCallFunc?) : string {
    if (expr.func == null) return ""
    return "{expr.func._module.name}::{expr.func.name}"
}

def public has_interop_lowering(expr : ExprCallFunc?) : bool {
    var result = false
    g_lower_gate |> get(lowering_name(expr)) $(pgate) {
        result = pgate |> invoke(expr)
    }
    return result
}

def public lookup_interop_lowering(target : JitTarget; var g_ctx : LLVMContextRef;
                                   var g_builder : LLVMOpaqueBuilder?;
                                   var types : PrimitiveTypes?; expr : ExprCallFunc?; arguments : array<LLVMOpaqueValue?>;
                                   slow : block<() : LLVMOpaqueValue?>) : LLVMOpaqueValue? {
    var result : LLVMOpaqueValue?
    g_lower_lookup |> get(lowering_name(expr)) $(pfun) {
        var jit = JitCtx(ctx = g_ctx, types = types, builder = g_builder, target = target)
        result = pfun |> invoke(jit, expr, arguments) {
            return invoke(slow)
        }
    }
    return result
}

def private reinterpret_is_ptr(t : LLVMOpaqueType?) =>
    LLVMGetTypeKind(t) == LLVMTypeKind.LLVMPointerTypeKind

def private reinterpret_has_bits(t : LLVMOpaqueType?) : bool {
    let kind = LLVMGetTypeKind(t)
    return (kind == LLVMTypeKind.LLVMIntegerTypeKind || kind == LLVMTypeKind.LLVMHalfTypeKind
        || kind == LLVMTypeKind.LLVMFloatTypeKind || kind == LLVMTypeKind.LLVMDoubleTypeKind
        || kind == LLVMTypeKind.LLVMVectorTypeKind || kind == LLVMTypeKind.LLVMPointerTypeKind
        || t == g_t_function)
}

def private reinterpret_bit_width(t : LLVMOpaqueType?) : uint {
    let kind = LLVMGetTypeKind(t)
    return LLVMGetIntTypeWidth(t) if (kind == LLVMTypeKind.LLVMIntegerTypeKind)
    return 16u if (kind == LLVMTypeKind.LLVMHalfTypeKind)
    return 32u if (kind == LLVMTypeKind.LLVMFloatTypeKind)
    if (kind == LLVMTypeKind.LLVMVectorTypeKind) {
        return LLVMGetVectorSize(t) * reinterpret_bit_width(LLVMGetElementType(t))
    }
    return 64u  // double, pointer, function
}

def private reinterpret_to_bits(jit : JitCtx;
                                var value : LLVMOpaqueValue?) : LLVMOpaqueValue? {
    let t = LLVMTypeOf(value)
    let kind = LLVMGetTypeKind(t)
    return value if (kind == LLVMTypeKind.LLVMIntegerTypeKind)
    if (t == g_t_function) {
        let fn_ptr = LLVMBuildExtractValue(jit.builder, value, 0u, "fn_ptr")
        return LLVMBuildPtrToInt(jit.builder, fn_ptr, jit.types.t_int64, "reinterpret_fn_i")
    }
    if (kind == LLVMTypeKind.LLVMPointerTypeKind) {
        return LLVMBuildPtrToInt(jit.builder, value, jit.types.t_int64, "reinterpret_p_i")
    }
    let bitsT = LLVMIntTypeInContext(jit.ctx, reinterpret_bit_width(t))
    return LLVMBuildBitCast(jit.builder, value, bitsT, "reinterpret_bits")
}

def private reinterpret_resize(jit : JitCtx; var bits : LLVMOpaqueValue?;
                               width : uint) : LLVMOpaqueValue? {
    let have = LLVMGetIntTypeWidth(LLVMTypeOf(bits))
    return bits if (have == width)
    let resT = LLVMIntTypeInContext(jit.ctx, width)
    return (have < width ? LLVMBuildZExt(jit.builder, bits, resT, "reinterpret_zext")
        : LLVMBuildTrunc(jit.builder, bits, resT, "reinterpret_trunc"))
}

def private reinterpret_from_bits(jit : JitCtx; var bits : LLVMOpaqueValue?;
                                  dst : LLVMOpaqueType?) : LLVMOpaqueValue? {
    let kind = LLVMGetTypeKind(dst)
    if (kind == LLVMTypeKind.LLVMIntegerTypeKind) {
        return bits if (LLVMGetIntTypeWidth(dst) != 1u)
        let zero = LLVMConstNull(LLVMTypeOf(bits))
        return LLVMBuildICmp(jit.builder, LLVMIntPredicate.LLVMIntNE, bits, zero, "reinterpret_b")
    }
    if (dst == g_t_function) {
        let fn_ptr = LLVMBuildIntToPtr(jit.builder, bits, jit.types.LLVMVoidPtrType(), "fn_ptr")
        return LLVMBuildInsertValue(jit.builder, LLVMGetUndef(dst), fn_ptr, 0u, "reinterpret_fn")
    }
    if (kind == LLVMTypeKind.LLVMPointerTypeKind) {
        return LLVMBuildIntToPtr(jit.builder, bits, dst, "reinterpret_i_p")
    }
    return LLVMBuildBitCast(jit.builder, bits, dst, "reinterpret")
}

//! The bits of a value read as the target type. As in the
//! interpreter, the bits above the source are zero and a bool reads
//! the low byte. Null when a type has no bits form.
def public jit_reinterpret(jit : JitCtx; var value : LLVMOpaqueValue?;
                           dst : LLVMOpaqueType?) : LLVMOpaqueValue? {
    let src = LLVMTypeOf(value)
    return value if (src == dst)
    return null if (!reinterpret_has_bits(src) || !reinterpret_has_bits(dst))
    if (reinterpret_is_ptr(src) && reinterpret_is_ptr(dst)) {
        return LLVMBuildPointerCast(jit.builder, value, dst, "reinterpret_p")
    }
    let is_bool = (LLVMGetTypeKind(dst) == LLVMTypeKind.LLVMIntegerTypeKind
        && LLVMGetIntTypeWidth(dst) == 1u)
    let width = is_bool ? 8u : reinterpret_bit_width(dst)
    var bits = reinterpret_resize(jit, reinterpret_to_bits(jit, value), width)
    return reinterpret_from_bits(jit, bits, dst)
}
