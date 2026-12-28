options gen2

options indenting = 4
options no_unused_block_arguments = false
options no_unused_function_arguments = false
options relaxed_pointer_const
options no_global_variables = false

module ir_dsl shared public

require llvm/daslib/llvm_boost
require llvm/daslib/llvm_dsl
require llvm/daslib/llvm_jit_common

//! A small DSL for writing an LLVM function body: Ir values and their operators build at the
//! insertion point of the function ir_function is filling, so a body reads like the C++ it mirrors.

struct Ir {
    v : LLVMOpaqueValue?
}

struct private IrHelper {
    fn : LLVMOpaqueValue?
    b : LLVMBuilderRef
    ctx : LLVMOpaqueValue?
    at : LLVMOpaqueValue?
}

var private g_ir : IrHelper

def ir(v : LLVMOpaqueValue?) : Ir => Ir(v = v)
def ir(v : uint) : Ir => Ir(v = g_prim_t.ConstU32(v))
def ir(v : uint64) : Ir => Ir(v = g_prim_t.ConstI64(v))
def arg(i : int) : Ir => ir(LLVMGetParam(g_ir.fn, uint(i)))
def text(s : string) : Ir => ir(build_string_constant(s))
def operator +(a, b : Ir) : Ir => ir(LLVMBuildAdd(g_ir.b, a.v, b.v, ""))
def operator -(a, b : Ir) : Ir => ir(LLVMBuildSub(g_ir.b, a.v, b.v, ""))
def operator -(a : Ir) : Ir => ir(LLVMBuildNeg(g_ir.b, a.v, ""))
def operator *(a, b : Ir) : Ir => ir(LLVMBuildMul(g_ir.b, a.v, b.v, ""))
def operator !(a : Ir) : Ir => ir(LLVMBuildNot(g_ir.b, a.v, ""))
def operator &(a, b : Ir) : Ir => ir(LLVMBuildAnd(g_ir.b, a.v, b.v, ""))
def operator |(a, b : Ir) : Ir => ir(LLVMBuildOr(g_ir.b, a.v, b.v, ""))
def operator ^(a, b : Ir) : Ir => ir(LLVMBuildXor(g_ir.b, a.v, b.v, ""))
def operator <<(a, b : Ir) : Ir => ir(LLVMBuildShl(g_ir.b, a.v, b.v, ""))
def operator >>(a, b : Ir) : Ir => ir(LLVMBuildLShr(g_ir.b, a.v, b.v, ""))
def operator ==(a, b : Ir) : Ir => ir(LLVMBuildICmp(g_ir.b, LLVMIntPredicate.LLVMIntEQ, a.v, b.v, ""))
def operator !=(a, b : Ir) : Ir => ir(LLVMBuildICmp(g_ir.b, LLVMIntPredicate.LLVMIntNE, a.v, b.v, ""))
def below(a, b : Ir) : Ir => ir(LLVMBuildICmp(g_ir.b, LLVMIntPredicate.LLVMIntULT, a.v, b.v, ""))
def above(a, b : Ir) : Ir => ir(LLVMBuildICmp(g_ir.b, LLVMIntPredicate.LLVMIntUGT, a.v, b.v, ""))
def at_least(a, b : Ir) : Ir => ir(LLVMBuildICmp(g_ir.b, LLVMIntPredicate.LLVMIntUGE, a.v, b.v, ""))
def zext64(a : Ir) : Ir => ir(LLVMBuildZExt(g_ir.b, a.v, g_prim_t.t_int64, ""))
def zext32(a : Ir) : Ir => ir(LLVMBuildZExt(g_ir.b, a.v, g_prim_t.t_int32, ""))
def sext(a : Ir; t : LLVMOpaqueType?) : Ir => ir(LLVMBuildSExt(g_ir.b, a.v, t, ""))
def zext(a : Ir; t : LLVMOpaqueType?) : Ir => ir(LLVMBuildZExt(g_ir.b, a.v, t, ""))
def trunc(a : Ir; t : LLVMOpaqueType?) : Ir => ir(LLVMBuildTrunc(g_ir.b, a.v, t, ""))
def bits_as(a : Ir; t : LLVMOpaqueType?) : Ir => ir(LLVMBuildBitCast(g_ir.b, a.v, t, ""))
def fptrunc(a : Ir; t : LLVMOpaqueType?) : Ir => ir(LLVMBuildFPTrunc(g_ir.b, a.v, t, ""))
def fpext(a : Ir; t : LLVMOpaqueType?) : Ir => ir(LLVMBuildFPExt(g_ir.b, a.v, t, ""))
def ptrtoint(a : Ir; t : LLVMOpaqueType?) : Ir => ir(LLVMBuildPtrToInt(g_ir.b, a.v, t, ""))
def fadd(a, b : Ir) : Ir => ir(LLVMBuildFAdd(g_ir.b, a.v, b.v, ""))
def fsub(a, b : Ir) : Ir => ir(LLVMBuildFSub(g_ir.b, a.v, b.v, ""))
def fmul(a, b : Ir) : Ir => ir(LLVMBuildFMul(g_ir.b, a.v, b.v, ""))
def fdiv(a, b : Ir) : Ir => ir(LLVMBuildFDiv(g_ir.b, a.v, b.v, ""))
def icmp(a, b : Ir; p : LLVMIntPredicate) : Ir => ir(LLVMBuildICmp(g_ir.b, p, a.v, b.v, ""))
def fcmp(a, b : Ir; p : LLVMRealPredicate) : Ir => ir(LLVMBuildFCmp(g_ir.b, p, a.v, b.v, ""))
def element(v, i : Ir) : Ir => ir(LLVMBuildExtractElement(g_ir.b, v.v, i.v, ""))
def with_element(v, e, i : Ir) : Ir => ir(LLVMBuildInsertElement(g_ir.b, v.v, e.v, i.v, ""))
//! `v` as the integer type `t`, or in every lane of a vector of one
def const_int(t : LLVMOpaqueType?; v : int) : Ir {
    let is_vector = LLVMGetTypeKind(t) == LLVMTypeKind.LLVMVectorTypeKind
    return ir(LLVMConstInt(t, uint64(v), 1)) if (!is_vector)
    var lane = LLVMConstInt(LLVMGetElementType(t), uint64(v), 1)
    var lanes <- [for (_i in urange(LLVMGetVectorSize(t))); lane]
    return ir(LLVMConstVector(array_data_ptr(lanes), uint(length(lanes))))
}
def const_real(t : LLVMOpaqueType?; v : double) : Ir => ir(LLVMConstReal(t, v))
def const_null(t : LLVMOpaqueType?) : Ir => ir(LLVMConstNull(t))
def shuffle(a, b : Ir; mask : array<int>) : Ir => ir(LLVMBuildShuffleVector(g_ir.b, g_prim_t,
    a.v, b.v, mask, ""))
//! the float of an unsigned 32-bit value
def to_float(a : Ir) : Ir => ir(LLVMBuildUIToFP(g_ir.b, a.v, g_prim_t.t_float, ""))
//! signed integers as the floats of `t`
def from_int(a : Ir; t : LLVMOpaqueType?) : Ir => ir(LLVMBuildSIToFP(g_ir.b, a.v, t, ""))
//! `a` cut toward zero to the signed integers of `t`, which hold it
def to_int(a : Ir; t : LLVMOpaqueType?) : Ir => ir(LLVMBuildFPToSI(g_ir.b, a.v, t, ""))
//! the bits of a float as a 32-bit value, and back
def as_bits(a : Ir) : Ir => ir(LLVMBuildBitCast(g_ir.b, a.v, g_prim_t.t_int32, ""))
def as_float(a : Ir) : Ir => ir(LLVMBuildBitCast(g_ir.b, a.v, g_prim_t.t_float, ""))
def is_null(p : Ir) : Ir => ir(LLVMBuildIsNull(g_ir.b, p.v, ""))
def select(c, a, b : Ir) : Ir => ir(LLVMBuildSelect(g_ir.b, c.v, a.v, b.v, ""))
def offset(p : Ir; var bytes : Ir; inbounds : bool = false) : Ir =>
    ir(LLVMBuildGEP2(g_ir.b, g_prim_t.t_int8, p.v, bytes.v, "", inbounds))
def offset(p : Ir; bytes : uint; inbounds : bool = false) : Ir => offset(p, ir(bytes), inbounds)
//! the pointer-sized slot `i` slots away from `p`, stepped by the target's pointer size
def ptr_slot(p : Ir; i : int; inbounds : bool = false) : Ir {
    return ir(LLVMBuildGEP2(g_ir.b, g_prim_t.LLVMVoidPtrType(), p.v, g_prim_t.ConstI32(i), "",
        inbounds))
}
def field(p : Ir; st : LLVMOpaqueType?; index : int) : Ir => ir(LLVMBuildStructGEP2(g_ir.b, st, p.v, uint(index), ""))
def load(p : Ir; t : LLVMOpaqueType?) : Ir => ir(LLVMBuildLoad2(g_ir.b, t, p.v, ""))
def load(p : Ir; t : LLVMOpaqueType?; alignment : uint) : Ir =>
    ir(LLVMBuildLoad2Aligned(g_ir.b, t, p.v, alignment, ""))
def load32(p : Ir) : Ir => load(p, g_prim_t.t_int32)
def load_ptr(p : Ir) : Ir => load(p, g_prim_t.LLVMVoidPtrType())
def ir_builder : LLVMBuilderRef => g_ir.b

def ret(v : Ir) {
    LLVMBuildRet(g_ir.b, v.v)
}

def store(p, v : Ir) {
    LLVMBuildStore(g_ir.b, v.v, p.v)
}

def alloca(t : LLVMOpaqueType?; name : string) : Ir => ir(LLVMBuildAlloca(g_ir.b, t, name))

def cond_br(cond : Ir; yes, no : LLVMOpaqueBasicBlock?) : LLVMOpaqueValue? =>
    LLVMBuildCondBr(g_ir.b, cond.v, yes, no)

//! branches to a fresh block when `cond` holds; the builder continues in the returned fall-through
def private split_on(cond : Ir) : LLVMOpaqueBasicBlock? {
    let taken = LLVMAppendBasicBlockInContext(g_ctx, g_ir.fn, "")
    let rest = LLVMAppendBasicBlockInContext(g_ctx, g_ir.fn, "")
    cond_br(cond, taken, rest)
    LLVMPositionBuilderAtEnd(g_ir.b, taken)
    return rest
}

def throw_if(cond, message : Ir) {
    let rest = split_on(cond)
    LLVMBuildCall2(g_ir.b, g_fn_types[FN_JIT_EXCEPTION], LLVMGetNamedFunction(g_mod, FN_JIT_EXCEPTION), fixed_array(message.v, g_ir.ctx, g_ir.at), "")
    LLVMBuildUnreachable(g_ir.b)
    LLVMPositionBuilderAtEnd(g_ir.b, rest)
}

def return_if(cond : Ir) {
    let rest = split_on(cond)
    LLVMBuildRetVoid(g_ir.b)
    LLVMPositionBuilderAtEnd(g_ir.b, rest)
}

def return_if(cond, v : Ir) {
    let rest = split_on(cond)
    LLVMBuildRet(g_ir.b, v.v)
    LLVMPositionBuilderAtEnd(g_ir.b, rest)
}

//! calls `f`, a function of this module
def call(f : LLVMOpaqueValue?; args : array<Ir>) : Ir {
    var vs <- [for (a in args); unsafe(reinterpret<LLVMOpaqueValue?>(a.v))]
    return ir(LLVMBuildCall2(g_ir.b, LLVMGlobalGetValueType(f), f, vs, ""))
}

def call(name : string; args : array<Ir>) : Ir => call(LLVMGetNamedFunction(g_mod, name), args)

//! calls the intrinsic `name`, declared for the types `overloads`
def intrinsic(name : string; var overloads : array<LLVMOpaqueType?>; args : array<Ir>) : Ir =>
    call(LLVMGetIntrinsicDeclaration(g_mod, intrinsic_id(name), overloads), args)

def add_call_attribute(call_inst : Ir; name, value : string) {
    LLVMAddCallSiteAttribute(call_inst.v, ~0u, LLVMCreateStringAttribute(g_ctx,
        name, uint(length(name)), value, uint(length(value))))
}

//! calls the intrinsic `name`; `overload` is the type an overloaded
//! intrinsic is declared for, null for one that is not
def intrinsic(name : string; var overload : LLVMOpaqueType?; args : array<Ir>) : Ir {
    var types : array<LLVMOpaqueType?>
    if (overload != null) {
        types |> push(overload)
    }
    return intrinsic(name, types, args)
}

//! `a` cut toward zero to the integers of `t`, a number past their
//! range to the nearest one and a NaN to 0
def to_int_sat(a : Ir; t : LLVMOpaqueType?; signed : bool) : Ir {
    var types <- [unsafe(reinterpret<LLVMOpaqueType?>(t)), LLVMTypeOf(a.v)]
    return intrinsic(signed ? "llvm.fptosi.sat" : "llvm.fptoui.sat", types, [a])
}

def call(t : LLVMOpaqueType?; f : Ir; args : array<Ir>) : Ir {
    var vs <- [for (a in args); unsafe(reinterpret<LLVMOpaqueValue?>(a.v))]
    return ir(LLVMBuildCall2(g_ir.b, t, f.v, vs, ""))
}

//! `then_v` when `cond` holds, else `else_v`; the code of each side
//! runs only on its own branch
def if_value(cond : Ir; then_v, else_v : block<() : Ir>) : Ir {
    let yes = LLVMAppendBasicBlockInContext(g_ctx, g_ir.fn, "")
    let no = LLVMAppendBasicBlockInContext(g_ctx, g_ir.fn, "")
    let join = LLVMAppendBasicBlockInContext(g_ctx, g_ir.fn, "")
    LLVMBuildCondBr(g_ir.b, cond.v, yes, no)
    LLVMPositionBuilderAtEnd(g_ir.b, yes)
    let tv = invoke(then_v)
    let tb = LLVMGetInsertBlock(g_ir.b)
    LLVMBuildBr(g_ir.b, join)
    LLVMPositionBuilderAtEnd(g_ir.b, no)
    let ev = invoke(else_v)
    let eb = LLVMGetInsertBlock(g_ir.b)
    LLVMBuildBr(g_ir.b, join)
    LLVMPositionBuilderAtEnd(g_ir.b, join)
    var phi = LLVMBuildPhi(g_ir.b, LLVMTypeOf(tv.v), "")
    LLVMAddIncoming(phi, fixed_array(tv.v, ev.v), fixed_array(tb, eb))
    return ir(phi)
}

//! runs `body` for i = 0 .. count-1; `count` is of any integer type
//! and `i` of the same type; nothing runs when count is 0
def ir_loop(count : Ir; body : block<(i : Ir) : void>) {
    let t = LLVMTypeOf(count.v)
    let zero = LLVMConstInt(t, 0ul, 0)
    let pre = LLVMGetInsertBlock(g_ir.b)
    let head = LLVMAppendBasicBlockInContext(g_ctx, g_ir.fn, "loop")
    let done = LLVMAppendBasicBlockInContext(g_ctx, g_ir.fn, "loop_end")
    let empty = LLVMBuildICmp(g_ir.b, LLVMIntPredicate.LLVMIntEQ, count.v, zero, "")
    LLVMBuildCondBr(g_ir.b, empty, done, head)
    LLVMPositionBuilderAtEnd(g_ir.b, head)
    var i = LLVMBuildPhi(g_ir.b, t, "i")
    invoke(body, ir(i))
    let next = LLVMBuildAdd(g_ir.b, i, LLVMConstInt(t, 1ul, 0), "")
    LLVMAddIncoming(i, fixed_array(zero, next), fixed_array(pre, LLVMGetInsertBlock(g_ir.b)))
    let more = LLVMBuildICmp(g_ir.b, LLVMIntPredicate.LLVMIntNE, next, count.v, "")
    LLVMBuildCondBr(g_ir.b, more, head, done)
    LLVMPositionBuilderAtEnd(g_ir.b, done)
}

//! builds `body` at the insertion point of an existing builder, in
//! the function it is filling; `ctx` and `at` are what throw_if
//! passes on
def ir_at(b : LLVMBuilderRef; ctx, at : LLVMOpaqueValue?; body : block<void>) {
    let saved = g_ir
    let fn = LLVMGetBasicBlockParent(LLVMGetInsertBlock(b))
    let fresh = IrHelper(fn = fn, b = b, ctx = ctx, at = at)
    g_ir = fresh
    invoke(body)
    g_ir = saved
}

//! defines internal function `name` into g_mod and returns it; `ctx` and `at` are the parameter indices throw_if passes on, and a body that falls off the end returns void
def ir_function(name : string; typ : LLVMTypeRef; ctx, at : int;
                body : block<void>) : LLVMOpaqueValue? =>
    ir_function(g_mod, name, typ, ctx, at, body)

//! ir_function into module `mod`, such as the one a lowering is
//! emitting into
def ir_function(mod : LLVMOpaqueModule?; name : string; typ : LLVMTypeRef; ctx, at : int;
                body : block<void>) : LLVMOpaqueValue? {
    let saved = g_ir
    g_ir.fn = LLVMAddFunctionWithType(mod, name, typ)
    LLVMSetLinkage(g_ir.fn, LLVMLinkage.LLVMInternalLinkage)
    g_ir.b = LLVMCreateBuilderInContext(g_ctx)
    LLVMPositionBuilderAtEnd(g_ir.b, LLVMAppendBasicBlockInContext(g_ctx, g_ir.fn, "entry"))
    g_ir.ctx = ctx >= 0 ? LLVMGetParam(g_ir.fn, uint(ctx)) : null
    g_ir.at = at >= 0 ? LLVMGetParam(g_ir.fn, uint(at)) : null
    invoke(body)
    if (LLVMGetBasicBlockTerminator(LLVMGetInsertBlock(g_ir.b)) == null) {
        LLVMBuildRetVoid(g_ir.b)
    }
    LLVMDisposeBuilder(g_ir.b)
    let fn = g_ir.fn
    g_ir = saved
    return fn
}
