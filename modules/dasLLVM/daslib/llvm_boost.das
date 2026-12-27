options gen2
options force_inscope_pod
options indenting = 4
options no_unused_block_arguments = false
options no_unused_function_arguments = false
options no_global_variables = false

module llvm_boost shared

require llvm/bindings/llvm_func public
require llvm/bindings/llvm_struct public
require llvm/bindings/llvm_enum public

require daslib/safe_addr
require daslib/defer
require strings
require daslib/ast_boost

class PrimitiveTypes {
    private ctx : LLVMContextRef
    t_float : LLVMOpaqueType?
    t_double : LLVMOpaqueType?
    t_half : LLVMOpaqueType?
    t_int1 : LLVMOpaqueType?
    t_int8 : LLVMOpaqueType?
    t_int16 : LLVMOpaqueType?
    t_int32 : LLVMOpaqueType?
    t_int64 : LLVMOpaqueType?
    t_int128 : LLVMOpaqueType?
    t_void : LLVMOpaqueType?

    def PrimitiveTypes(var ctx_ : LLVMContextRef) {
        ctx = ctx_
        t_float = LLVMFloatTypeInContext(ctx)
        t_double = LLVMDoubleTypeInContext(ctx)
        t_half = LLVMHalfTypeInContext(ctx)
        t_int1 = LLVMInt1TypeInContext(ctx)
        t_int8 = LLVMInt8TypeInContext(ctx)
        t_int16 = LLVMInt16TypeInContext(ctx)
        t_int32 = LLVMInt32TypeInContext(ctx)
        t_int64 = LLVMInt64TypeInContext(ctx)
        t_int128 = LLVMInt128TypeInContext(ctx)
        t_void = LLVMVoidTypeInContext(ctx)
    }

    def PointerType(typ : LLVMOpaqueType?) => LLVMPointerType(typ, 0u)

    def const StructType(var fields : LLVMOpaqueType ??; len : uint; packed : int = 0) =>
        LLVMStructTypeInContext(ctx, fields, len, packed)

    def const LLVMFloat4Type => LLVMVectorType(t_float, 4u)

    def const LLVMFloat3Type => LLVMVectorType(t_float, 3u)

    def const LLVMFloat2Type => LLVMVectorType(t_float, 2u)

    def const LLVMInt4Type => LLVMVectorType(t_int32, 4u)

    def const LLVMInt3Type => LLVMVectorType(t_int32, 3u)

    def const LLVMInt2Type => LLVMVectorType(t_int32, 2u)

    def const LLVMRange64Type => LLVMVectorType(t_int64, 2u)

    // 16/8-bit lattice — byte-packed lane vectors match the das value layout exactly
    def const LLVMHalfVecType(lanes : uint) => LLVMVectorType(t_half, lanes)

    def const LLVMShortVecType(lanes : uint) => LLVMVectorType(t_int16, lanes)

    def const LLVMByteVecType(lanes : uint) => LLVMVectorType(t_int8, lanes)

    def const get_type_string : LLVMOpaqueType? => LLVMPointerType(t_int8, 0u)

    def LLVMIntPtrType : LLVMOpaqueType? {
        static_if (typeinfo sizeof(type<void?>) == 8) {
            return t_int64
        } else {
            return t_int32
        }
    }

    def const LLVMVoidPtrType : LLVMOpaqueType? => LLVMPointerType(t_int8, 0u)

    def const ConstI1(val : bool) => LLVMConstInt(t_int1, uint64(val ? 1 : 0), 0)

    def const ConstI8(val : int8) => LLVMConstInt(t_int8, uint64(val), 1)

    def const ConstI16(val : int16) => LLVMConstInt(t_int16, uint64(val), 1)

    def const ConstI32(val : int) => LLVMConstInt(t_int32, uint64(val), 1)

    def const ConstU32(val : uint) => LLVMConstInt(t_int32, uint64(val), 0)

    def const ConstI64(val : uint64) => LLVMConstInt(t_int64, val, 0)

    def const ConstPtr(val : uint64; tp : LLVMOpaqueType?) =>
        LLVMConstIntToPtr(LLVMConstInt(t_int64, val, 0), tp)

    def const ConstReal(value : double) => LLVMConstReal(t_float, value)

    def const ConstHalf(value : double) => LLVMConstReal(t_half, value)

    def const ConstDouble(value : double) => LLVMConstReal(t_double, value)



    private interop_fn_type : LLVMTypeRef

    def LLVMInteropFunctionType {
        if (interop_fn_type == null) {
            interop_fn_type = LLVMFunctionType(LLVMFloat4Type(),
                fixed_array<LLVMTypeRef>(
                    LLVMVoidPtrType(),
                    LLVMVoidPtrType(),
                    LLVMPointerType(LLVMFloat4Type(), 0u)
                ))
        }
        return interop_fn_type
    }


}

def public array_data_ptr(var arr : auto(T)[]) : T? => unsafe(addr(arr[0]))

def public array_data_ptr(var arr : array<auto(T)>) : T? {
    if (arr |> empty()) {
        return null
    } else {
        return unsafe(addr(arr[0]))
    }
}

def StructType(types : PrimitiveTypes?; var fields : LLVMOpaqueType? []) =>
    types.StructType(array_data_ptr(fields), uint(length(fields)))

def StructType(types : PrimitiveTypes?; var fields : array<LLVMOpaqueType?>) =>
    types.StructType(array_data_ptr(fields), uint(length(fields)))


def LLVMIsVector3(typ : LLVMOpaqueType?) : bool =>
    (LLVMGetTypeKind(typ) == LLVMTypeKind.LLVMVectorTypeKind) && (LLVMGetVectorSize(typ) == 3u)

[unused_argument(name)]
def LLVMBuildLoadVector3(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; var typ : LLVMOpaqueType?; ptr : LLVMOpaqueValue?; name : string) {
    verify(LLVMGetVectorSize(typ) == 3u)
    let elemT = LLVMGetElementType(typ)
    var x = LLVMBuildLoad2(builder, elemT, ptr, "")
    var y = LLVMBuildLoad2(builder, elemT, LLVMBuildGEP2(builder, elemT, ptr, types.ConstI32(1), "",
        true), "")
    var z = LLVMBuildLoad2(builder, elemT, LLVMBuildGEP2(builder, elemT, ptr, types.ConstI32(2), "",
        true), "")
    var xyz = LLVMGetUndef(LLVMVectorType(elemT, 3u))
    xyz = LLVMBuildInsertElement(builder, xyz, x, types.ConstI32(0), "")
    xyz = LLVMBuildInsertElement(builder, xyz, y, types.ConstI32(1), "")
    xyz = LLVMBuildInsertElement(builder, xyz, z, types.ConstI32(2), "")
    return xyz
}

def LLVMBuildLoad2Aligned(builder : LLVMOpaqueBuilder?; typ : LLVMOpaqueType?; ptr : LLVMOpaqueValue?; alignment : uint; name : string) {
    var ld = LLVMBuildLoad2(builder, typ, ptr, name)   // var: return a non-const handle (let would constify every caller's value chain)
    LLVMSetAlignment(ld, alignment)
    return ld
}

//! a vec3 read as one four-lane load, last lane dropped:
//! it reads one element past the vector
def LLVMBuildLoadVector3Wide(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?;
                             typ : LLVMOpaqueType?; ptr : LLVMOpaqueValue?;
                             alignment : uint; name : string) {
    verify(LLVMGetVectorSize(typ) == 3u)
    let wide_type = LLVMVectorType(LLVMGetElementType(typ), 4u)
    var wide = LLVMBuildLoad2Aligned(builder, wide_type, ptr, alignment, "")
    return LLVMBuildShuffleVector(builder, types, wide, wide, [0, 1, 2], name)
}

def LLVMBuildFloat2Lane(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?;
                        vec : LLVMOpaqueValue?; lane : int) {
    var value = LLVMBuildExtractElement(builder, vec, types.ConstI32(lane), "")
    return value
}

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#float2-lanes")]
def LLVMBuildFloat2Op(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; op : LLVMOpcode;
                      a, b : LLVMOpaqueValue?; name : string) {
    //! a binary float operator on two float2 values
    var a_x = LLVMBuildFloat2Lane(builder, types, a, 0)
    var b_x = LLVMBuildFloat2Lane(builder, types, b, 0)
    var a_y = LLVMBuildFloat2Lane(builder, types, a, 1)
    var b_y = LLVMBuildFloat2Lane(builder, types, b, 1)
    var x = LLVMBuildBinOp(builder, op, a_x, b_x, "")
    var y = LLVMBuildBinOp(builder, op, a_y, b_y, "")
    return LLVMBuildFloat2_xy(builder, types, x, y, name)
}

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#float2-lanes")]
def LLVMBuildFloat2Neg(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?;
                       a : LLVMOpaqueValue?; name : string) {
    //! the negation of a float2 value
    var x = LLVMBuildFNeg(builder, LLVMBuildFloat2Lane(builder, types, a, 0), "")
    var y = LLVMBuildFNeg(builder, LLVMBuildFloat2Lane(builder, types, a, 1), "")
    return LLVMBuildFloat2_xy(builder, types, x, y, name)
}

[arch(at = "../ARCHITECTURE_VECTOR_MATH.md#float2-lanes")]
def LLVMBuildFloat2Dot(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?;
                       a, b : LLVMOpaqueValue?; name : string) {
    //! the dot product of two float2 values, a scalar
    var a_x = LLVMBuildFloat2Lane(builder, types, a, 0)
    var b_x = LLVMBuildFloat2Lane(builder, types, b, 0)
    var a_y = LLVMBuildFloat2Lane(builder, types, a, 1)
    var b_y = LLVMBuildFloat2Lane(builder, types, b, 1)
    var x = LLVMBuildFMul(builder, a_x, b_x, "")
    var y = LLVMBuildFMul(builder, a_y, b_y, "")
    return LLVMBuildFAdd(builder, x, y, name)
}

def LLVMBuildStoreAligned(builder : LLVMOpaqueBuilder?; val, ptr : LLVMOpaqueValue?; alignment : uint) {
    var st = LLVMBuildStore(builder, val, ptr)
    LLVMSetAlignment(st, alignment)
    return st
}

def LLVMBuildStore2(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; typ : LLVMOpaqueType?; val : LLVMOpaqueValue?; ptr : LLVMOpaqueValue?) {
    let tptr = LLVMBuildPointerCast(builder, ptr, types.PointerType(typ), "")
    return LLVMBuildStore(builder, val, tptr)
}

def LLVMBuildStore2Aligned(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; typ : LLVMOpaqueType?; val : LLVMOpaqueValue?; ptr : LLVMOpaqueValue?; alignment : uint) {
    let tptr = LLVMBuildPointerCast(builder, ptr, types.PointerType(typ), "")
    var st = LLVMBuildStore(builder, val, tptr)
    LLVMSetAlignment(st, alignment)
    return st
}

def LLVMGetEnumAttributeKindForName(attr_name : string) =>
    LLVMGetEnumAttributeKindForName(attr_name, uint64(long_length(attr_name)))

def LLVMGetEnumAttribute(ctx : LLVMContextRef; attr_name : string) : LLVMOpaqueAttributeRef? {
    let attr_id = LLVMGetEnumAttributeKindForName(attr_name)
    if (attr_id != 0u) {
        var attr = LLVMCreateEnumAttribute(ctx, attr_id, 0ul)
        return attr if (attr != null)
    }
    if (attr_name == "nocapture") {
        let captures_id = LLVMGetEnumAttributeKindForName("captures")
        if (captures_id != 0u) {
            return LLVMCreateEnumAttribute(ctx, captures_id, 0ul)   // CaptureComponents::None
        }
    }
    panic("{attr_name} attribute not found")
}

def LLVMAddAttributeToFunction(ffunc : LLVMOpaqueValue?; attr : LLVMOpaqueAttributeRef?) {
    LLVMAddAttributeAtIndex(ffunc, ~0u, attr)
}

def LLVMAddAttributesToFunction(ffunc : LLVMOpaqueValue?; attr : LLVMOpaqueAttributeRef? []) {
    for (a in attr) {
        LLVMAddAttributeAtIndex(ffunc, ~0u, a)
    }
}

def LLVMAddAttributeToFunctionResult(ffunc : LLVMOpaqueValue?; attr : LLVMOpaqueAttributeRef?) {
    LLVMAddAttributeAtIndex(ffunc, 0u, attr)
}

def LLVMAddAttributeToFunctionArgument(ffunc : LLVMOpaqueValue?; ai : uint; attr : LLVMOpaqueAttributeRef?) {
    LLVMAddAttributeAtIndex(ffunc, ai + 1u, attr)
}

def LLVMBuildShuffleVector(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; v1, v2 : LLVMOpaqueValue?; mask : array<int>; name : string) {
    var elem : array<LLVMOpaqueValue?>
    for (m in mask) {
        if (m != -1) {
            elem |> push(types.ConstI32(m))
        } else {
            elem |> push(LLVMGetUndef(types.t_int32))
        }
    }
    return LLVMBuildShuffleVector(builder, v1, v2, LLVMConstVector(array_data_ptr(elem), uint(length(elem))), name)
}

def LLVMAddIncoming(phi : LLVMOpaqueValue?; var phi_vals : LLVMOpaqueValue? []; var phi_blocks : LLVMOpaqueBasicBlock? []) {
    static_if (typeinfo dim(phi_vals) != typeinfo dim(phi_blocks)) {
        concept_assert(false, "LLVMAddIncoming: phi_vals and phi_blocks must have the same length")
    }
    LLVMAddIncoming(phi, array_data_ptr(phi_vals), array_data_ptr(phi_blocks), uint(length(phi_vals)))
}

def LLVMAddIncoming(phi : LLVMOpaqueValue?; var phi_vals : array<LLVMOpaqueValue?>; var phi_blocks : array<LLVMOpaqueBasicBlock?>) {
    assert(length(phi_vals) == length(phi_blocks), "LLVMAddIncoming: phi_vals and phi_blocks must have the same length")
    LLVMAddIncoming(phi, array_data_ptr(phi_vals), array_data_ptr(phi_blocks), uint(length(phi_vals)))
}

[arch(at = "../ARCHITECTURE.md#gep-constant-fold")]
def LLVMBuildGEP2(builder : LLVMOpaqueBuilder?; ty : LLVMOpaqueType?; ptr : LLVMOpaqueValue?; var index : LLVMOpaqueValue?; name : string; inbounds : bool = true) {
    if (inbounds) {
        return LLVMBuildInBoundsGEP2(builder, ty, ptr, unsafe(addr(index)), 1u, name)
    }
    return LLVMBuildGEP2(builder, ty, ptr, unsafe(addr(index)), 1u, name)
}

def LLVMFunctionType(ret_type : LLVMTypeRef; var param_types : LLVMTypeRef[]; isVariadic : bool = false) =>
    LLVMFunctionType(ret_type, array_data_ptr(param_types), uint(length(param_types)), isVariadic ? 1 : 0)

def LLVMFunctionType(ret_type : LLVMTypeRef; var param_types : array<LLVMTypeRef>; isVariadic : bool = false) {
    let nparam = length(param_types)
    if (nparam == 0) {
        return LLVMFunctionType(ret_type, null, 0u, isVariadic ? 1 : 0)
    } else {
        return LLVMFunctionType(ret_type, array_data_ptr(param_types), uint(nparam), isVariadic ? 1 : 0)
    }
}

def LLVMFunctionType(ret_type : LLVMTypeRef; isVariadic : bool = false) =>
    LLVMFunctionType(ret_type, null, 0u, isVariadic ? 1 : 0)

def LLVMVerifyModule(mod : LLVMOpaqueModule?; action : LLVMVerifierFailureAction; fail : bool = true) {
    var error : string
    if (LLVMVerifyModule(mod, action, safe_addr(error)) != 0) {
        if (fail) {
            let msg = clone_string(error)
            LLVMDisposeMessage(error)
            panic(msg)
        } else {
            LLVMDisposeMessage(error)
        }
        return false
    }
    LLVMDisposeMessage(error) // Here we have 1 byte message anyway
    return true
}

def LLVMVerifyFunction(fn : LLVMOpaqueValue?; action : LLVMVerifierFailureAction; fail : bool) {
    if (LLVMVerifyFunction(fn, action) != 0) {
        if (fail) {
            panic("Failed to verify")
        } else {
        }
        return false
    }
    return true
}

def LLVMCreateJITCompilerForModule(var engine : LLVMExecutionEngineRef&; mod : LLVMOpaqueModule?; optlevel : uint = 2u) {
    var error : string
    if (LLVMCreateJITCompilerForModule(unsafe(addr(engine)), mod, optlevel, safe_addr(error)) != 0) {
        let msg = clone_string(error)
        LLVMDisposeMessage(error)
        panic(msg)
    }
}

def LLVMCreateExecutionEngineForModule(var engine : LLVMExecutionEngineRef&; mod : LLVMOpaqueModule?) {
    var error : string
    if (LLVMCreateExecutionEngineForModule(unsafe(addr(engine)), mod, safe_addr(error)) != 0) {
        let msg = clone_string(error)
        LLVMDisposeMessage(error)
        panic(msg)
    }
}

def LLVMBuildAnyInt2_xy(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; int2type : LLVMOpaqueType?; x, y : LLVMOpaqueValue?; name : string) {
    var vres = LLVMGetUndef(int2type)
    vres = LLVMBuildInsertElement(builder, vres, x, types.ConstI32(0), "")
    return LLVMBuildInsertElement(builder, vres, y, types.ConstI32(1), name)
}

def LLVMBuildInt2_xy(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; x, y : LLVMOpaqueValue?; name : string) {
    var vres = LLVMGetUndef(types.LLVMInt2Type())
    vres = LLVMBuildInsertElement(builder, vres, x, types.ConstI32(0), "")
    return LLVMBuildInsertElement(builder, vres, y, types.ConstI32(1), name)
}

def LLVMBuildInt3_xyz(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; x, y, z : LLVMOpaqueValue?; name : string) {
    var vres = LLVMGetUndef(types.LLVMInt3Type())
    vres = LLVMBuildInsertElement(builder, vres, x, types.ConstI32(0), "")
    vres = LLVMBuildInsertElement(builder, vres, y, types.ConstI32(1), "")
    return LLVMBuildInsertElement(builder, vres, z, types.ConstI32(2), name)
}

def LLVMBuildInt4_xyzw(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; x, y, z, w : LLVMOpaqueValue?; name : string) {
    var vres = LLVMGetUndef(types.LLVMInt4Type())
    vres = LLVMBuildInsertElement(builder, vres, x, types.ConstI32(0), "")
    vres = LLVMBuildInsertElement(builder, vres, y, types.ConstI32(1), "")
    vres = LLVMBuildInsertElement(builder, vres, z, types.ConstI32(2), "")
    return LLVMBuildInsertElement(builder, vres, w, types.ConstI32(3), name)
}

def LLVMBuildFloat2_xy(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; x, y : LLVMOpaqueValue?; name : string) {
    var vres = LLVMGetUndef(types.LLVMFloat2Type())
    vres = LLVMBuildInsertElement(builder, vres, x, types.ConstI32(0), "")
    return LLVMBuildInsertElement(builder, vres, y, types.ConstI32(1), name)
}

def LLVMBuildFloat3_xyz(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; x, y, z : LLVMOpaqueValue?; name : string) {
    var vres = LLVMGetUndef(types.LLVMFloat3Type())
    vres = LLVMBuildInsertElement(builder, vres, x, types.ConstI32(0), "")
    vres = LLVMBuildInsertElement(builder, vres, y, types.ConstI32(1), "")
    return LLVMBuildInsertElement(builder, vres, z, types.ConstI32(2), name)
}

def LLVMBuildFloat4_xyzw(builder : LLVMOpaqueBuilder?; var types : PrimitiveTypes?; x, y, z, w : LLVMOpaqueValue?; name : string) {
    var vres = LLVMGetUndef(types.LLVMFloat4Type())
    vres = LLVMBuildInsertElement(builder, vres, x, types.ConstI32(0), "")
    vres = LLVMBuildInsertElement(builder, vres, y, types.ConstI32(1), "")
    vres = LLVMBuildInsertElement(builder, vres, z, types.ConstI32(2), "")
    return LLVMBuildInsertElement(builder, vres, w, types.ConstI32(3), name)
}

def LLVMBuildCall2(builder : LLVMOpaqueBuilder?; typ : LLVMOpaqueType?; func : LLVMOpaqueValue?; var args : LLVMOpaqueValue? []; name : string) =>
    LLVMBuildCall2(builder, typ, func, array_data_ptr(args), uint(length(args)), name)

def LLVMBuildCall2(builder : LLVMOpaqueBuilder?; typ : LLVMOpaqueType?; func : LLVMOpaqueValue?; name : string) =>
    LLVMBuildCall2(builder, typ, func, null, 0u, name)

def LLVMBuildCall2(builder : LLVMOpaqueBuilder?; typ : LLVMOpaqueType?; func : LLVMOpaqueValue?; var args : array<LLVMOpaqueValue?>; name : string) {
    let nparams = length(args)
    if (nparams != 0) {
        return LLVMBuildCall2(builder, typ, func, array_data_ptr(args), uint(nparams), name)
    } else {
        return LLVMBuildCall2(builder, typ, func, null, 0u, name)
    }
}

def LLVMLookupIntrinsicID(name : string) => LLVMLookupIntrinsicID(name, uint64(long_length(name)))

//! Looks up an intrinsic name the emitter BUILT, and panics naming it when LLVM has none. A built name that does not resolve is an emitter defect - a table row, a stem, or a type suffix - and no caller can recover from it. A target-specific literal a trimmed LLVM may genuinely lack keeps the raw lookup and its own fallback.
def public intrinsic_id(name : string) : uint {
    let id = LLVMLookupIntrinsicID(name, uint64(long_length(name)))
    panic("no LLVM intrinsic named '{name}'") if (id == 0u)
    return id
}

//! Panics on intrinsic id 0. LLVMLookupIntrinsicID answers 0 only for a name that is no intrinsic - an emitter that built the name wrongly, never a target LLVM lacks - and the C API dereferences the id.
def private declare_intrinsic(mod : LLVMOpaqueModule?; id : uint; var argTypes : LLVMOpaqueType ??;
                              count : uint64) : LLVMOpaqueValue? {
    panic("LLVM intrinsic id is 0 - the emitter asked for a name LLVM has no intrinsic for") if (id == 0u)
    return LLVMGetIntrinsicDeclaration(mod, id, argTypes, count)
}

def LLVMGetIntrinsicDeclaration(mod : LLVMOpaqueModule?; id : uint;
                                var argTypes : LLVMOpaqueType? []) : LLVMOpaqueValue? =>
    declare_intrinsic(mod, id, array_data_ptr(argTypes), uint64(length(argTypes)))

def LLVMGetIntrinsicDeclaration(mod : LLVMOpaqueModule?; id : uint;
                                var argTypes : array<LLVMOpaqueType?>) : LLVMOpaqueValue? =>
    declare_intrinsic(mod, id, array_data_ptr(argTypes), uint64(long_length(argTypes)))

def describe(typ : LLVMOpaqueType?) {
    return "null" if (typ == null)
    let st = LLVMPrintTypeToString(typ)
    let stc = clone_string(st)
    LLVMDisposeMessage(st)
    return stc
}

def describe(typ : LLVMOpaqueValue?) {
    return "null" if (typ == null)
    let st = LLVMPrintValueToString(typ)
    let stc = clone_string(st)
    LLVMDisposeMessage(st)
    return stc
}

def describe(blk : LLVMOpaqueBasicBlock?) {
    return "null" if (blk == null)
    let st = clone_string(LLVMGetBasicBlockName(blk))
    return st
}

// 16/8-bit lattice types (contiguous appended block in the Type enum)
def public is_lattice_small_type(t : Type) =>
    int(t) >= int(Type.tFloat16) && int(t) <= int(Type.tUByte16)

[arch(at = "../ARCHITECTURE_WIDE_VECTORS.md#small-lane-externs")]
def public is_lattice_small_value(t : TypeDeclPtr) : bool =>
    t != null && !t.flags.ref && is_lattice_small_type(t.baseType)

//! a wide vector by value: an SSA vector, two or four argument slots
def public is_wide_value(t : TypeDeclPtr) : bool => t != null && !t.flags.ref && t.isWideVectorType

def public is_wide_base_type(t : Type) : bool =>
    int(t) >= int(Type.tVFloat8) && int(t) <= int(Type.tVUInt16)

//! a vector of more than 128 bits
def public is_wide_llvm_vector(t : LLVMOpaqueType?) : bool {
    return false if (LLVMGetTypeKind(t) != LLVMTypeKind.LLVMVectorTypeKind)
    let lane = LLVMGetElementType(t)
    let lane_kind = LLVMGetTypeKind(lane)
    let lane_bits = (lane_kind == LLVMTypeKind.LLVMIntegerTypeKind ? LLVMGetIntTypeWidth(lane)
        : lane_kind == LLVMTypeKind.LLVMHalfTypeKind ? 16u
        : lane_kind == LLVMTypeKind.LLVMFloatTypeKind ? 32u : 64u)
    return LLVMGetVectorSize(t) * lane_bits > 128u
}

// the fp16 sub-family (scalar float16 + half2/3/4/8)
def public is_f16_small_type(t : Type) => int(t) >= int(Type.tFloat16) && int(t) <= int(Type.tHalf8)

def isExprOp2_Func(expr : ExprOp2?) {
    if (!expr.func.flags.builtIn) {
        return true     // user-defined operator (incl. on lattice types) — always the function path
    }
    if (is_lattice_small_type(expr.left._type.baseType)
            || is_lattice_small_type(expr.right._type.baseType)) {
        return false    // every builtin lattice operator is lowered in IR; the emitter fails on one it does not know
    }
    return expr.left._type.isHandle || expr.right._type.isHandle
}

def isExprOp1_Func(expr : ExprOp1?) {
    if (!expr.func.flags.builtIn) {
        return true     // user-defined operator (incl. on lattice types) — always the function path
    }
    assume sbt = expr.subexpr._type.baseType
    if (is_lattice_small_type(sbt)) {
        return false    // every builtin lattice operator is lowered in IR; the emitter fails on one it does not know
    }
    return expr.subexpr._type.isHandle
}

def LLVMSetFunctionCallConv(ofunc : LLVMOpaqueValue?; conv : LLVMCallConv) {
    LLVMSetFunctionCallConv(ofunc, uint(conv))
}

def LLVMSetInstructionCallConv(ccall : LLVMOpaqueValue?; conv : LLVMCallConv) {
    LLVMSetInstructionCallConv(ccall, uint(conv))
}

def set_meta_dereferenceable(g_ctx : LLVMContextRef; var types : PrimitiveTypes?; instr : LLVMOpaqueValue?; bytes : int; nil : bool) {
    var values : LLVMOpaqueValue? [1]
    values[0] = LLVMConstInt(types.t_int64, uint64(bytes), 0)
    let msg = nil ? "dereferenceable_or_null" : "dereferenceable"
    LLVMSetMetadata(
        instr,
        LLVMGetMDKindIDInContext(g_ctx, msg, uint(length(msg))),
        LLVMMDNodeInContext(g_ctx, array_data_ptr(values), 1u))
}

def LLVMAddAttributeToFunctionArgumentRange(func : LLVMOpaqueValue?; rng : urange; attr : LLVMOpaqueAttributeRef?) {
    for (t in rng) {
        LLVMAddAttributeToFunctionArgument(func, t, attr)
    }
}
