options gen2
options rtti
options no_aot     // the stack walk reads interpreter frames

require dastest/testing_boost public
require daslib/rtti
require daslib/ast
require daslib/debugger
require strings

class ArgumentWalker : DapiStackWalker {
    seen : array<string>
    frames : array<string>
    def override canWalkArguments : bool => true
    def override canWalkVariables : bool => false
    def override canWalkOutOfScopeVariables : bool => false
    def override onBeforeCall(pp : Prologue; sp : void?) : void {}
    def override onCallAOT(pp : Prologue; fileName : string#) : void {}
    def override onCallJIT(pp : Prologue; fileName : string#) : void {}
    def override onCallAt(pp : Prologue; info : FuncInfo; at : LineInfo) : void {
        frames |> push("{info.name}")
    }
    def override onCall(pp : Prologue; info : FuncInfo) : void {
        frames |> push("{info.name}")
    }
    def override onAfterPrologue(pp : Prologue; sp : void?) : void {}
    def override onArgument(info : FuncInfo; index : int; vinfo : VarInfo; arg : float4) : void {
        let value = sprint_data(arg, type_info(vinfo), print_flags.singleLine)
        seen |> push("{info.name}|{index}|{vinfo.name}|{value}")
    }
    def override onBeforeVariables : void {}
    def override onVariable(inf : FuncInfo; vinfo : LocalVariableInfo; arg : void?;
                            inScope : bool) : void {}
    def override onAfterCall(pp : Prologue) : bool => true
    def override onCorruptStack(pp : Prologue) : void {}
}

def private lanes(text : string) : string => replace(text, ",", VEC_SEP)

//! the stack walk reads arguments from interpreter frames, so the
//! workers of both stack walk tests stay interpreted under the JIT
[never_inline, no_jit]
def private walk_from(tag : int; v : vfloat8; mid : int; w : vint16; tail : string;
                      var walker : ArgumentWalker?) : int {
    make_stack_walker(walker) $(adapter) {
        adapter |> walk_stack(this_context(), LineInfo())
    }
    return tag + mid + int(v[0]) + w[0] + length(tail)
}

[never_inline, no_jit]
def private walk_from_block(blk : block<(first : int; v : vint8; last : int) : int>) : int {
    var v : vint8
    for (i in range(8)) {
        v[i] = 40 + i
    }
    return invoke(blk, 1, v, 2)
}

[never_inline, no_jit]
def private walk_inside_block(var walker : ArgumentWalker?) : int {
    return walk_from_block() $(first : int; v : vint8; last : int) : int {
        make_stack_walker(walker) $(adapter) {
            adapter |> walk_stack(this_context(), LineInfo())
        }
        return first + v[7] + last
    }
}

[test(description = "A stack walk reports every argument of a frame that takes wide vectors by value: the wide ones whole, and the ones after them from their own slots, for a function and for a block.")]
def test_wide_stack_walk_arguments(t : T?) {
    t |> run("function frame") @(t : T?) {
        var walker = new ArgumentWalker()
        var w : vint16
        w[0] = 5
        w[15] = 6
        t |> equal(walk_from(1, vfloat8(1.5), 2, w, "end", walker), 1 + 2 + 1 + 5 + 3)
        t |> success(has_value(walker.seen, "walk_from|0|tag|1"), "tag")
        t |> success(has_value(walker.seen,
                               "walk_from|1|v|{lanes("1.5,1.5,1.5,1.5,1.5,1.5,1.5,1.5")}"), "v")
        t |> success(has_value(walker.seen, "walk_from|2|mid|2"), "mid")
        t |> success(has_value(walker.seen,
                               "walk_from|3|w|{lanes("5,0,0,0,0,0,0,0,0,0,0,0,0,0,0,6")}"), "w")
        t |> success(has_value(walker.seen, "walk_from|4|tail|end"), "tail")
        unsafe {
            delete walker
        }
    }
    t |> run("block frame") @(t : T?) {
        var walker = new ArgumentWalker()
        t |> equal(walk_inside_block(walker), 1 + 47 + 2)
        var first, wide, last : bool
        for (s in walker.seen) {
            first ||= ends_with(s, "|0|first|1")
            wide ||= ends_with(s, "|1|v|{lanes("40,41,42,43,44,45,46,47")}")
            last ||= ends_with(s, "|2|last|2")
        }
        t |> success(first, "first")
        t |> success(wide, "v")
        t |> success(last, "last")
        unsafe {
            delete walker
        }
    }
}

[never_inline, no_jit]
def private walk_and_make(var walker : ArgumentWalker?; base : int) : vint8 {
    make_stack_walker(walker) $(adapter) {
        adapter |> walk_stack(this_context(), LineInfo())
    }
    return vint8(base)
}

[never_inline, no_jit]
def private fast_wide_result(var walker : ArgumentWalker?; base : int) : vint8 =>
    walk_and_make(walker, base)

[test(description = "A function whose body is one expression with a wide result is a fast call: it pushes no frame, so a stack walk from its callee shows the callee and not it.")]
def test_wide_fast_call_has_no_frame(t : T?) {
    var walker = new ArgumentWalker()
    let r = fast_wide_result(walker, 9)
    t |> success(r == vint8(9), "the result comes back")
    t |> equal(has_value(walker.frames, "walk_and_make"), true)
    t |> equal(has_value(walker.frames, "fast_wide_result"), false)
    unsafe {
        delete walker
    }
}

[test(description = "A wide vector type answers the type predicates the JIT reads: it is a wide vector type, it takes 2 or 4 argument slots, and the integer vector predicates follow the sign of its lanes.")]
def test_wide_type_predicates(t : T?) {
    ast_gc_guard() {
        let f4 = typeinfo ast_typedecl(type<float4>)
        let f8 = typeinfo ast_typedecl(type<vfloat8>)
        var i8 = typeinfo ast_typedecl(type<vint8>)
        var i16 = typeinfo ast_typedecl(type<vint16>)
        var u8 = typeinfo ast_typedecl(type<vuint8>)
        var u16 = typeinfo ast_typedecl(type<vuint16>)
        t |> success(!f4.isWideVectorType, "float4 is not a wide vector type")
        t |> success(f8.isWideVectorType && i16.isWideVectorType, "wide types")
        t |> success(u8.isWideVectorType, "an unsigned wide type")
        t |> equal(f4.argumentSlots, 1)
        t |> equal(f8.argumentSlots, 2)
        t |> equal(i16.argumentSlots, 4)
        for (signedType in [i8, i16]) {
            t |> success(signedType.isSignedIntegerOrIntVec, "signed lanes")
            t |> success(!signedType.isUnsignedIntegerOrIntVec, "signed is not unsigned")
        }
        for (unsignedType in [u8, u16]) {
            t |> success(unsignedType.isUnsignedIntegerOrIntVec, "unsigned lanes")
            t |> success(!unsignedType.isSignedIntegerOrIntVec, "unsigned is not signed")
        }
        t |> success(!f8.isSignedIntegerOrIntVec, "float lanes are not signed integers")
        t |> success(!f8.isUnsignedIntegerOrIntVec, "float lanes are not unsigned integers")
    }
}
