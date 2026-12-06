options gen2
options indenting = 4
options _dasllama_internal = true

module dasllama_kernel_access shared public

require dasllama/dasllama_lint public
require daslib/ast
require daslib/ast_boost
require daslib/rtti
require math
require strings   // ends_with — generic-instance call names carry a module prefix
require daslib/strings_boost   // split / strip — the shared grid/params micro-format tokenizers
require daslib/templates_boost

// Interprocedural read/write classifier over a declared set of tracked module globals — the
// shared analysis half of the GPU dispatch lenses ([metal_dispatch] + [vk_dispatch]). Given a
// kernel function, it walks the body (recursing into same-module helpers) and reports which
// tracked globals are read and which are written. Anything it cannot prove — a tracked global
// passed whole as an argument to a call it does not model — lands in `err` so the lens can fail
// the compile instead of silently under-tracking (the strictness ratchet).

let private ACCESS_DEBUG = false   // flip for macro-time access-derivation prints

struct AccessResult {
    reads : table<string>
    writes : table<string>
    err : string   // non-empty = unanalyzable construct; the lens turns it into a compile error
}

def mk_alias_t(at : LineInfo; nm : string; is_const : bool) : TypeDeclPtr {
    var t = new TypeDecl(at = at, baseType = Type.alias, alias := nm)
    t.flags.constant = is_const
    return t
}

def mk_gvar(at : LineInfo; nm : string) : ExpressionPtr => new ExprVar(at = at, name := nm)

def mk_ret_bool(at : LineInfo; v : bool) : ExpressionPtr =>
    new ExprReturn(at = at, subexpr = new ExprConstBool(at = at, value = v))

def mk_if_ret(at : LineInfo; var cond : Expression?; ret_val : bool) : ExpressionPtr {
    var blk <- [mk_ret_bool(at, ret_val)]
    return new ExprIfThenElse(at = at, cond = cond, if_true = make_expression_block(blk))
}

def mk_if_do(at : LineInfo; var cond : Expression?; var stmt : Expression?) : ExpressionPtr {
    var blk <- [unsafe(reinterpret<ExpressionPtr>(stmt))]
    return new ExprIfThenElse(at = at, cond = cond, if_true = make_expression_block(blk))
}

def mk_not(at : LineInfo; var e : Expression?) : ExpressionPtr =>
    new ExprOp1(at = at, op := "!", subexpr = e)

//! a lens's refusal: the error text set, the access result and the tracked set released
def access_fail(var errors : das_string; msg : string; var res : AccessResult; var tracked : table<string>) : bool {
    errors := msg
    delete res
    delete tracked
    return false
}

//! a generated function of `body` added to the compiling module, `decorate` setting its flags first
def add_generated(at : LineInfo; name : string; var result : TypeDeclPtr; var body : array<ExpressionPtr>; decorate : block<(var fn : Function?) : void>) : bool {
    var fn = new Function(at = at, atDecl = at, name := name, flags = FunctionFlags.generated, result = result)
    invoke(decorate, fn)
    fn.body = make_expression_block(body)
    fn.body |> force_at(at)
    return compiling_module() |> add_function(fn)
}

// write-root of an assignment target: peel subscripts/fields/swizzles down to the base variable.
// In field mode the peel STOPS at the first ExprField whose name is tracked (a class-field
// buffer) and reports that name; `node` carries the claimable expression either way.
// an ExprField that names a tracked buffer AND whose base is the kernel class itself — the
// name check alone collides with float4 component access (`wv.y`), whose names shadow the
// classic buffer names (x/y/w)
// bodies are PRE-infer at lens time: buffer fields appear as bare ExprVar names, and member
// access is a parser-level ExprField with untyped base — so an ExprField counts as a buffer
// access only when written explicitly as self.<name> (float4 components like `wv.y` shadow the
// classic buffer names and must NOT match)
def private is_self_field(ef : ExprField const?; tracked : table<string>) : bool {
    if (!key_exists(tracked, string(ef.name))) {
        return false
    }
    var base = ef.value
    if (base is ExprRef2Value) {
        base = (base as ExprRef2Value).subexpr
    }
    return base is ExprVar && (base as ExprVar).name == "self"
}

// `self.<name>` regardless of tracking — the method-field-reference test (function-typed fields)
def private is_self_method_ref(ef : ExprField const?) : bool {
    var base = ef.value
    if (base is ExprRef2Value) {
        base = (base as ExprRef2Value).subexpr
    }
    return base is ExprVar && (base as ExprVar).name == "self"
}

def private write_root_name(e : Expression const?; tracked : table<string>; fieldMode : bool; var node : Expression const?&) : string {
    var cur = e
    while (true) {
        if (cur is ExprAt) {
            cur = (cur as ExprAt).subexpr
        } elif (cur is ExprSafeAt) {
            cur = (cur as ExprSafeAt).subexpr
        } elif (cur is ExprField) {
            let ef = cur as ExprField
            if (fieldMode && is_self_field(ef, tracked)) {
                node = cur
                return string(ef.name)
            }
            cur = ef.value
        } elif (cur is ExprSwizzle) {
            cur = (cur as ExprSwizzle).value
        } elif (cur is ExprRef2Value) {
            cur = (cur as ExprRef2Value).subexpr
        } elif (cur is ExprCall && (cur as ExprCall).name |> ends_with("i_das_ptr_add")) {
            cur = (cur as ExprCall).arguments[0]   // `(p + n)[i] = v` writes through p's buffer
        } else {
            break
        }
    }
    if (cur is ExprVar) {
        let ev = cur as ExprVar
        if (key_exists(tracked, string(ev.name))) {
            node = cur
            return string(ev.name)
        }
    }
    return ""
}

def private is_setop2(op : das_string) : bool {
    return (op == "+=" || op == "-=" || op == "*=" || op == "/=" || op == "%="
        || op == "&=" || op == "|=" || op == "^=" || op == "<<=" || op == ">>="
        || op == "&&=" || op == "||=" || op == "^^=")
}

def private is_setop1(op : das_string) : bool => op == "++" || op == "--" || op == "+++" || op == "---"

// tmm2d tensor builtins (dasMetal): pointer operands — C is written, the rest are read.
// Returns the C-argument index, or -1 for any other call. Suffix match, like the tg-protocol
// arms: resolved call names may carry a module/instance prefix.
def private tmm2d_c_arg(cname : string) : int {
    if (cname |> ends_with("tmm2d_f32_bf16_f32") || cname |> ends_with("tmm2d_f16w_f32") || cname |> ends_with("tmm2d_q8b_f32")) {
        return 7
    }
    if (cname |> ends_with("tmm2d_q8u_f32")) {
        return 8
    }
    return cname |> ends_with("tmm2d_q8_f32") || cname |> ends_with("tmm2d_q8_f16s") ? 11 : -1
}

// The plain function name behind a resolved call. Post-infer a call carries the mangled form —
// `__::<module>`<name>` for a plain function, plus a decimal instance hash for a generic
// instance — and every instance of one generic shares its parameters' constness.
def public callee_base_name(cname : string) : string {
    var n = cname
    let cc = find(n, "::")
    if (cc >= 0) {
        n = slice(n, cc + 2)
    }
    var tick = rfind(n, "`")
    if (tick >= 0 && is_digit_tok(slice(n, tick + 1))) {
        n = slice(n, 0, tick)
        tick = rfind(n, "`")
    }
    return tick >= 0 ? slice(n, tick + 1) : n
}

// Direction of the `idx`-th parameter of the helper `cname` - the compiling module's, else a
// required module's: "write" when the callee
// may store through it, "read" otherwise — the same rule the MSL and SPIR-V emitters lower to
// `device` vs `device const`. Every declaration matching the base name must AGREE; a genuine
// overload set that does not keeps the ratchet's refusal.
def private scan_param_dir(cfn : Function?; base : string; idx : int;
                           var dir : string&; var found : bool&; var conflict : bool&) {
    return if (callee_base_name("{cfn.name}") != base || idx >= length(cfn.arguments))
    let pt = cfn.arguments[idx]._type
    var d = pt != null && !pt.flags.constant ? "write" : "read"
    if (pt != null && pt.baseType == Type.tPointer) {
        // for a pointer the POINTEE's const decides — the pointer's own const only says whether
        // the callee may advance it, and an advancing read (`var p : T const?`) is still a read
        d = pt.firstType != null && !pt.firstType.flags.constant ? "write" : "read"
    }
    if (found && dir != d) {
        conflict = true
    }
    dir = d
    found = true
}

def private callee_param_dir(mod : Module?; cname : string; idx : int) : string {
    let base = callee_base_name(cname)
    var dir = ""
    var found = false
    var conflict = false
    scan_module_param_dir(mod, base, idx, false, dir, found, conflict)
    if (!found) {   //! a helper of a module the compiling one requires: the kernel calls it by its bare name all the same
        program_for_each_module(compiling_program()) $(other) {
            if (other != mod) {
                scan_module_param_dir(other, base, idx, true, dir, found, conflict)
            }
        }
    }
    return found && !conflict ? dir : ""
}

//! `scan_param_dir` over every function and generic of `mod` named
//! `base`; a `foreign` module's private ones are not callable here
def private scan_module_param_dir(mod : Module?; base : string; idx : int; foreign : bool;
                                  var dir : string&; var found : bool&; var conflict : bool&) {
    mod |> for_each_function(base) $(cfn) {
        if (!foreign || !cfn.flags.privateFunction) {
            scan_param_dir(cfn, base, idx, dir, found, conflict)
        }
    }
    mod |> for_each_generic(base) $(cfn) {
        if (!foreign || !cfn.flags.privateFunction) {
            scan_param_dir(cfn, base, idx, dir, found, conflict)
        }
    }
}

// one tracked buffer handed WHOLE to a helper — the driver resolves the direction, since the
// module handle it needs for that lookup does not survive into an AstVisitor field
struct private WholeArg {
    buf : string
    callee : string
    idx : int
    method : bool   // banked from an ExprInvoke: the callee IS a class method, not a free function
}

class private AccessVisitor : AstVisitor {
    tracked : table<string>
    whole : array<WholeArg>        // buffers passed whole to a helper (see WholeArg)
    fieldMode : bool               // tracked names are class FIELDS (metal): match self.<name>
                                   // ExprField accesses only (see is_self_field)
    reads : table<string>
    writes : table<string>
    callees : table<string>        // non-intrinsic call names, for the driver's same-module recursion
    claimed : table<string>        // pure-write target tokens, keyed name:line:column — infer
                                   // CLONES subtrees during rewrites, so pointer identity misses
    ptrs : table<string; string>   // buffer-pointer local -> its tracked buffer; the init
                                   // (`var p = unsafe(addr(buf[..]))`) is claimed, and each USE
                                   // decides the direction: a modeled intrinsic arg reads or
                                   // writes precisely, anything else restores a conservative read
    err : string

    def is_tracked(name : das_string) : bool => key_exists(tracked, string(name))

    // record a write; `also_read` covers read-modify-write forms (+=, ++). A pure store claims
    // the target node so the generic read pass does not also count it as a read.
    def note_write(target : Expression?; also_read : bool) {
        var node : Expression const?
        let name = write_root_name(target, tracked, fieldMode, node)
        if (empty(name)) {
            return
        }
        writes |> insert(name)
        if (!also_read) {
            claimed |> insert("{name}:{node.at.line}:{node.at.column}")
        }
        if (ACCESS_DEBUG) {
            print("[access-dbg] write {name} at={int(node.at.line)}:{int(node.at.column)} also_read={also_read}\n")
        }
    }

    // record buffer-pointer locals: `var p = unsafe(addr(buf[..]))` (post-infer ExprRef2Ptr;
    // pre-infer a bare `addr` call). The buf node is claimed — its direction comes from p's uses.
    def override preVisitExprLet(expr : ExprLet?) : void {
        for (v in expr.variables) {
            var init = v.init
            if (init == null) {
                continue
            }
            if (init is ExprRef2Value) {
                init = (init as ExprRef2Value).subexpr
            }
            if (init is ExprUnsafe) {   // pre-infer bodies keep the unsafe() wrapper node
                init = (init as ExprUnsafe).body
            }
            var sub : Expression?
            if (init is ExprRef2Ptr) {
                sub = (init as ExprRef2Ptr).subexpr
            } elif (init is ExprCall && (init as ExprCall).name == "addr" && length((init as ExprCall).arguments) == 1) {
                sub = (init as ExprCall).arguments[0]
            }
            continue if (sub == null || !(sub is ExprAt))
            var node : Expression const?
            let name = write_root_name(sub, tracked, fieldMode, node)
            continue if (empty(name))
            ptrs[string(v.name)] = name
            claimed |> insert("{name}:{node.at.line}:{node.at.column}")
        }
    }

    // A POINTER into a tracked buffer handed to a helper — a pointer local, or an inline
    // `addr(buf[i])`. Direction comes from the callee's parameter, exactly as for a whole
    // buffer; the node is claimed so the conservative read does not also fire.
    def bank_ptr_arg(cur : Expression const?; cname : string; aidx : int; isMethod : bool) : bool {
        var e = cur
        if (e is ExprUnsafe) {   // pre-infer bodies keep the unsafe() wrapper node
            e = (e as ExprUnsafe).body
        }
        if (e is ExprVar && key_exists(ptrs, string((e as ExprVar).name))) {
            let pn = string((e as ExprVar).name)
            claimed |> insert("{pn}:{e.at.line}:{e.at.column}")
            whole |> emplace(WholeArg(buf = ptrs[pn], callee = cname, idx = aidx, method = isMethod))
            return true
        }
        var sub : Expression const?
        if (e is ExprRef2Ptr) {
            sub = (e as ExprRef2Ptr).subexpr
        } elif (e is ExprCall && (e as ExprCall).name == "addr" && length((e as ExprCall).arguments) == 1) {
            sub = (e as ExprCall).arguments[0]
        }
        return false if (sub == null || !(sub is ExprAt))
        var node : Expression const?
        let name = write_root_name(sub, tracked, fieldMode, node)
        return false if (empty(name))
        claimed |> insert("{name}:{node.at.line}:{node.at.column}")
        whole |> emplace(WholeArg(buf = name, callee = cname, idx = aidx, method = isMethod))
        return true
    }

    //! The tracked buffer behind a modeled intrinsic's pointer operand - a pointer local, a
    //! tracked buffer by name, or an inline `addr(buf[i])` - or "" for an untracked one. The
    //! node is claimed: the intrinsic's own arm records the direction.
    def claim_ptr_operand(arg : Expression const?) : string {
        var cur = arg
        if (cur is ExprRef2Value) {
            cur = (cur as ExprRef2Value).subexpr
        }
        if (cur is ExprUnsafe) {   // pre-infer bodies keep the unsafe() wrapper node
            cur = (cur as ExprUnsafe).body
        }
        if (cur is ExprVar) {
            let pn = string((cur as ExprVar).name)
            let bn = ptrs?[pn] ?? (key_exists(tracked, pn) ? pn : "")
            if (!empty(bn)) {
                claimed |> insert("{pn}:{cur.at.line}:{cur.at.column}")
            }
            return bn
        }
        var sub : Expression const?
        if (cur is ExprRef2Ptr) {
            sub = (cur as ExprRef2Ptr).subexpr
        } elif (cur is ExprCall && (cur as ExprCall).name == "addr" && length((cur as ExprCall).arguments) == 1) {
            sub = (cur as ExprCall).arguments[0]
        }
        return "" if (sub == null || !(sub is ExprAt))
        var node : Expression const?
        let name = write_root_name(sub, tracked, fieldMode, node)
        if (!empty(name)) {
            claimed |> insert("{name}:{node.at.line}:{node.at.column}")
        }
        return name
    }

    def override preVisitExprCopy(expr : ExprCopy?) : void {
        note_write(expr.left, false)
    }

    def override preVisitExprMove(expr : ExprMove?) : void {
        note_write(expr.left, false)
    }

    def override preVisitExprClone(expr : ExprClone?) : void {
        note_write(expr.left, false)
    }

    def override preVisitExprOp2(expr : ExprOp2?) : void {
        if (is_setop2(expr.op)) {
            note_write(expr.left, true)
        }
    }

    def override preVisitExprOp1(expr : ExprOp1?) : void {
        if (is_setop1(expr.op)) {
            note_write(expr.subexpr, true)
        }
    }

    def override preVisitExprCall(expr : ExprCall?) : void {   // nolint:STYLE037,STYLE038 — an intrinsic-name dispatch table; one arm per GPU builtin
        // POST-infer a resolved call carries its mangled name (`__::<module>`<name>`<hash>`), so
        // the intrinsic table below must match the base name or every entry misses on that pass
        let cname = callee_base_name("{expr.name}")
        // GPU intrinsics that take a whole array and write (or only read) through it:
        // dasSpirv coopmat pair (+ the cm2 tensor-addressed forms) + the dasMetal simdgroup
        // pair store through arg 1; tg_store_float4(dst, idx, v) stores through arg 0
        if (cname == "coopmatStore" || cname == "simdgroup_store" || cname == "coopmatStoreTensor") {
            if (length(expr.arguments) >= 2) {
                note_write(expr.arguments[1], false)
            }
            return
        }
        if (cname == "tg_store_float4") {
            if (!empty(expr.arguments)) {
                note_write(expr.arguments[0], false)
            }
            return
        }
        if (cname |> ends_with("tmm2d_tg_step_deva") || cname |> ends_with("tmm2d_tg_step_devant")) {
            // deva step: the device activation pointer (arg 1) is a tracked read; acc/tb stay
            // untracked locals/@workgroup like the plain step
            if (length(expr.arguments) == 7) {
                var cur = expr.arguments[1]
                if (cur is ExprRef2Value) {
                    cur = (cur as ExprRef2Value).subexpr
                }
                if (cur is ExprVar) {
                    let pn = string((cur as ExprVar).name)
                    let bn = ptrs?[pn] ?? (key_exists(tracked, pn) ? pn : "")
                    if (!empty(bn)) {
                        claimed |> insert("{pn}:{cur.at.line}:{cur.at.column}")
                        reads |> insert(bn)
                    }
                }
            }
            return
        }
        if (cname |> ends_with("tmm2d_tg_step_devab") || cname |> ends_with("tmm2d_tg_step_devabnt")) {
            if (length(expr.arguments) == 8) {
                for (ai in [1, 3]) {
                    let bn = claim_ptr_operand(expr.arguments[ai])
                    if (!empty(bn)) {
                        reads |> insert(bn)
                    }
                }
            }
            return
        }
        if (cname |> ends_with("tmm2d_rxp_run")) {   // arg 1 = the plane the run reads
            if (length(expr.arguments) == 3) {
                let bn = claim_ptr_operand(expr.arguments[1])
                if (!empty(bn)) {
                    reads |> insert(bn)
                }
            }
            return
        }
        if (cname |> ends_with("tmm2d_rxp_begin") || cname |> ends_with("tmm2d_rxp_begin_nt") || cname |> ends_with("tmm2d_rxp_begin_tg")
                || cname |> ends_with("tmm2d_rxp_begin_tg_nt")) {   // the lanes' registers alone
            return
        }
        if (cname |> ends_with("tmm2d_dt_run")) {   // arg 1 = the device table the run reads; its right operand is threadgroup memory
            if (length(expr.arguments) == 5) {
                let bn = claim_ptr_operand(expr.arguments[1])
                if (!empty(bn)) {
                    reads |> insert(bn)
                }
            }
            return
        }
        if (cname |> ends_with("arena_step")) {   // arg 0 = the member the step moves: no read of it and no write
            if (length(expr.arguments) == 2) {
                claim_ptr_operand(expr.arguments[0])
            }
            return
        }
        if (cname |> ends_with("tg_copy_half8")) {   // arg 2 = the device halves the copy reads
            if (length(expr.arguments) == 4) {
                let bn = claim_ptr_operand(expr.arguments[2])
                if (!empty(bn)) {
                    reads |> insert(bn)
                }
            }
            return
        }
        if (cname |> ends_with("tmm2d_dt_begin") || cname |> ends_with("tmm2d_rr_begin") || cname |> ends_with("tmm2d_rr_right4")
                || cname |> ends_with("tmm2d_rr_dest_put") || cname |> ends_with("tmm2d_rr_run")) {   // the lanes' registers and threadgroup memory alone
            return
        }
        if (cname |> ends_with("tmm2d_rx_begin") || cname |> ends_with("tmm2d_rx_begin_i8")) {   // arg 1 = the x table the runs read; the rest are the lanes' registers
            if (length(expr.arguments) == 6) {
                let bn = claim_ptr_operand(expr.arguments[1])
                if (!empty(bn)) {
                    reads |> insert(bn)
                }
            }
            return
        }
        if (cname == "coopmatLoad" || cname == "simdgroup_load"
                || cname |> ends_with("tmm2d_rx_left") || cname |> ends_with("tmm2d_rx_left2") || cname |> ends_with("tmm2d_rx_left4") || cname |> ends_with("tmm2d_rx_run") || cname |> ends_with("tmm2d_rx_dest")
                || cname |> ends_with("tmm2d_rx_dest_valid") || cname |> ends_with("tmm2d_rx_left_count") || cname |> ends_with("tmm2d_rx_dest_count")
                || cname == "coopmatLoadTensor" || cname == "coopmatLoadTensorDecode"
                || cname |> ends_with("tmm2d_tg_begin") || cname |> ends_with("tmm2d_tg_step")
                || cname |> ends_with("tmm2d_tg_begin_deva")
                || cname |> ends_with("tmm2d_tg_begin_devab") || cname |> ends_with("tmm2d_tg_begin_devabnt")
                || cname |> ends_with("tmm2d_tg_begin_nt") || cname |> ends_with("tmm2d_tg_step_nt")
                || cname |> ends_with("tmm2d_tile_tg") || cname |> ends_with("tmm2d_tg_rowscale")
                || cname |> ends_with("i_das_ptr_add")
                || cname == "cp_async_16" || cname == "ldmatrix"
                || cname == "q8_quad_dot" || cname == "q8_oct_dot") {
            // plain reads (the generic pass records them) — or, for the staged-GEMM protocol
            // begin/step, only untracked locals/@workgroup tiles. Pointer arithmetic is neither:
            // the RESULT's use decides, and write_root_name peels back through it
            return
        }
        if (cname |> ends_with("tmm2d_tg_store") || cname |> ends_with("tmm2d_tg_store_half")
                || cname |> ends_with("tmm2d_tg_store_bias")) {
            // arg 1 = C (write); store_bias arg 2 = the bias pointer (read)
            let nargs = cname |> ends_with("tmm2d_tg_store_bias") ? 6 : 5
            if (length(expr.arguments) == nargs) {
                for (ai in range(1, nargs == 6 ? 3 : 2)) {
                    let bn = claim_ptr_operand(expr.arguments[ai])
                    continue if (empty(bn))
                    if (ai == 1) {
                        writes |> insert(bn)
                    } else {
                        reads |> insert(bn)
                    }
                }
            }
            return
        }
        let tci = tmm2d_c_arg(cname)
        if (tci >= 0) {
            // pointer operands resolve through the ptr-map: C writes, the rest read
            for (i in range(3, length(expr.arguments))) {
                let bn = claim_ptr_operand(expr.arguments[i])
                continue if (empty(bn))
                if (i == tci) {
                    writes |> insert(bn)
                } else {
                    reads |> insert(bn)
                }
            }
            return
        }
        callees |> insert(cname)
        // A tracked buffer passed WHOLE takes its direction from the callee's parameter — that is
        // what the emitters lower it to — so it is banked for the driver to resolve. In field mode
        // `self` passed whole stays refused (a class-method helper could touch any field), and
        // field-mode analysis does NOT recurse into free callees (bare-name matching would collide
        // with their locals).
        for (aidx, a in range(length(expr.arguments)), expr.arguments) {
            // PRE-infer a method call is spelled as a bare ExprCall too, so this path cannot claim
            // the callee is a free function — only the ExprInvoke path knows that much
            bank_call_arg(a, cname, aidx, false)
        }
    }

    def bank_call_arg(a : Expression const?; cname : string; aidx : int; isMethod : bool) {
        var cur = a
        if (cur is ExprRef2Value) {
            cur = (cur as ExprRef2Value).subexpr
        }
        return if (bank_ptr_arg(cur, cname, aidx, isMethod))
        var bname = ""
        if (cur is ExprVar && is_tracked((cur as ExprVar).name)) {
            bname = string((cur as ExprVar).name)
        } elif (fieldMode && cur is ExprField && is_self_field(cur as ExprField, tracked)) {
            bname = string((cur as ExprField).name)
        } elif (fieldMode && cur is ExprVar && (cur as ExprVar).name == "self") {
            err = "'self' passed whole to call '{cname}' - the classifier cannot see through method helpers; use access_force with declared roles"
        }
        return if (empty(bname))
        claimed |> insert("{bname}:{cur.at.line}:{cur.at.column}")
        whole |> emplace(WholeArg(buf = bname, callee = cname, idx = aidx, method = isMethod))
    }

    // POST-infer a method call is an ExprInvoke, not an ExprCall — the kernel body's `run()`
    // never reaches preVisitExprCall. Record the method name so the driver follows it.
    def override preVisitExprInvoke(expr : ExprInvoke?) : void {
        if (!fieldMode || !expr.isInvokeMethod || empty(expr.arguments)) {
            return
        }
        var a0 = expr.arguments[0]
        if (a0 is ExprRef2Value) {
            a0 = (a0 as ExprRef2Value).subexpr
        }
        let ef = a0 ?as ExprField
        if (ef != null) {
            callees |> insert(string(ef.name))
            // splice-method args: a tracked buffer passed whole resolves through the method's
            // parameter direction, exactly like a free-helper call
            var aidx = 0
            for (a in expr.arguments) {
                if (aidx > 1) {
                    // post-infer invoke shape is [method-field, self, args...] — bank with the
                    // self-free arg base the pre-infer ExprCall path uses
                    bank_call_arg(a, string(ef.name), aidx - 2, true)
                }
                aidx++
            }
        }
    }

    def override visitExprVar(var expr : ExprVar?) : ExpressionPtr {
        if (is_tracked(expr.name) && !key_exists(claimed, "{expr.name}:{expr.at.line}:{expr.at.column}")) {
            reads |> insert(string(expr.name))
            if (ACCESS_DEBUG) {
                print("[access-dbg] read {expr.name} at={int(expr.at.line)}:{int(expr.at.column)}\n")
            }
        } elif (key_exists(ptrs, string(expr.name)) && !key_exists(claimed, "{expr.name}:{expr.at.line}:{expr.at.column}")) {
            // unmodeled use of a buffer-pointer local — conservative read of its buffer
            reads |> insert(ptrs[string(expr.name)])
        }
        return expr
    }

    def override visitExprField(var expr : ExprField?) : ExpressionPtr {
        if (fieldMode && is_self_field(expr, tracked) && !key_exists(claimed, "{expr.name}:{expr.at.line}:{expr.at.column}")) {
            reads |> insert(string(expr.name))
            if (ACCESS_DEBUG) {
                print("[access-dbg] read {expr.name} at={int(expr.at.line)}:{int(expr.at.column)} (field)\n")
            }
        } elif (fieldMode && is_self_method_ref(expr)) {
            // a method-FIELD read (`self.<method>` — the cm2 decode-method reference): follow the
            // method like an invoke would, so its member accesses classify (the driver's
            // class_method gate filters non-method names, so untracked data members are harmless)
            callees |> insert(string(expr.name))
        }
        return expr
    }
}

def private analyze_one(fn : Function?; mod : Module?; st : StructurePtr; tracked : table<string>; fieldMode : bool; var res : AccessResult; var callees : table<string>) {
    var astVisitor = new AccessVisitor()
    astVisitor.tracked := tracked
    astVisitor.fieldMode = fieldMode
    make_visitor(*astVisitor) $(adapter) {
        visit(fn, adapter)
    }
    for (r in keys(astVisitor.reads)) {
        res.reads |> insert(r)
    }
    for (w in keys(astVisitor.writes)) {
        res.writes |> insert(w)
    }
    // buffers handed whole to a helper: the callee's parameter decides. A name that does not
    // resolve to exactly one declaration keeps the ratchet — it could be written through.
    for (wa in astVisitor.whole) {
        let freeDir = callee_param_dir(mod, wa.callee, wa.idx)
        let methodDir = fieldMode ? method_param_dir(mod, st, wa.callee, wa.idx) : ""
        // An entry banked from an ExprInvoke IS a method call, so the method's parameter decides:
        // a same-named free function must not steal the direction verdict that decides hazard
        // staging. Everything else (free calls, and the pre-infer shape where a method call is
        // still spelled as a plain ExprCall) asks the free functions first, methods as fallback.
        var dir = wa.method && !empty(methodDir) ? methodDir : freeDir
        if (empty(dir)) {
            dir = methodDir
        }
        if (ACCESS_DEBUG) {
            print("[access-dbg] whole {wa.buf} -> {wa.callee}[{wa.idx}] free='{freeDir}' method='{methodDir}' (invoke={wa.method}) -> '{dir}'\n")
        }
        if (empty(dir)) {
            let escape = fieldMode ? "declare the @role (access_force)" : "declare [vk_access]"
            astVisitor.err = ("tracked buffer '{wa.buf}' passed whole to call '{wa.callee}', whose parameter the classifier cannot read - a helper is declared above the class that calls it or in a required module, and its overloads agree on that parameter's constness; " +
                "else teach the intrinsic table or {escape}")
        } elif (dir == "write") {
            res.writes |> insert(wa.buf)
        } else {
            res.reads |> insert(wa.buf)
        }
    }
    for (c in keys(astVisitor.callees)) {
        callees |> insert(c)
    }
    if (!empty(astVisitor.err) && empty(res.err)) {
        res.err = "{fn.name}: {astVisitor.err}"
    }
    unsafe {
        delete astVisitor
    }
}

// Direction of a class METHOD's parameter at the invoke's `idx`-th argument. "" when the name is
// not a resolvable method, or when the declarations do not agree.
def private method_param_dir(mod : Module?; st : StructurePtr; mname : string; idx : int) : string {
    // class (splice) methods: the parameter lives on the method function itself
    let mfn = class_method(mod, st, mname)
    if (mfn == null) {
        return ""
    }
    var dir = ""
    var found = false
    var conflict = false
    // + 1: the method function's arguments count self at 0, the banked idx does not
    scan_param_dir(mfn, callee_base_name("{mfn.name}"), idx + 1, dir, found, conflict)
    return found && !conflict ? dir : ""
}

// A kernel class's method, resolved the way the emitter resolves it: through the CONCRETE
// class's field init, so an override wins over the base it replaces. Returns null for a name
// that is not a method (a free call) or an abstract one.
def private class_method(mod : Module?; st : StructurePtr; mname : string) : Function? {
    if (st == null) {
        return null
    }
    // a method call is spelled bare pre-infer (`run`) and mangled after (`Class`run`), and this
    // classifier runs at both times — match the field against either
    var short = mname
    let tick = find(short, "`")
    if (tick >= 0) {
        short = slice(short, tick + 1)
    }
    for (fld in st.fields) {
        continue if (fld.name != mname && fld.name != short)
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
        // at structure-macro time the address is still unresolved — only the target NAME is
        // set (`_::Class`method`), so the lookup goes through the module by name
        let ea = ie ?as ExprAddr
        return null if (ea == null)
        var nm = string(ea.target)
        let sep = find(nm, "::")
        var owner = ""
        if (sep >= 0) {
            owner = slice(nm, 0, sep)
            nm = slice(nm, sep + 2)
        }
        let other = (!empty(owner) && owner != "_" && owner != mod.name) ? find_module(owner) : null
        var found : Function?
        (other != null ? other : mod) |> for_each_function(nm) $(cfn) {
            if (cfn.name == nm) {
                found = cfn
            }
        }
        //! an unresolved name (`_::`) of a base class's method lives in the base's module - a hoisted base under a Vulkan or CUDA leaf
        var base = st.parent
        while (found == null && base != null) {
            if (base._module != null && base._module != mod) {
                base._module |> for_each_function(nm) $(cfn) {
                    if (cfn.name == nm) {
                        found = cfn
                    }
                }
            }
            base = base.parent
        }
        return found
    }
    return null
}

def private classify_access(fn : Function?; mod : Module?; st : StructurePtr; tracked : table<string>; fieldMode : bool) : AccessResult {
    var res : AccessResult
    var pending, visited, callees : table<string>
    analyze_one(fn, mod, st, tracked, fieldMode, res, callees)
    visited |> insert(string(fn.name))
    // Field mode does not recurse into FREE callees — shader intrinsics have das shims whose
    // locals would false-positive on bare-name matching. It DOES recurse into the kernel class's
    // own METHODS: they touch members directly, so without this a method-shaped kernel body
    // derives an empty access set and the lens stages no hazards at all.
    for (c in keys(callees)) {
        if (!fieldMode || class_method(mod, st, c) != null) {
            pending |> insert(c)
        }
    }
    while (!empty(pending)) {
        var name = ""
        for (p in keys(pending)) {
            name = p
            break
        }
        pending |> erase(name)
        if (key_exists(visited, name)) {
            continue
        }
        visited |> insert(name)
        var inscope next : table<string>
        let mfn = fieldMode ? class_method(mod, st, name) : null
        if (mfn != null) {
            analyze_one(mfn, mod, st, tracked, fieldMode, res, next)
        } else {
            mod |> for_each_function(name) $(cfn) {
                if (cfn.name == name) {
                    analyze_one(cfn, mod, st, tracked, fieldMode, res, next)
                }
            }
        }
        for (c in keys(next)) {
            if (!key_exists(visited, c) && (!fieldMode || class_method(mod, st, c) != null)) {
                pending |> insert(c)
            }
        }
        delete next
    }
    delete pending
    delete visited
    delete callees
    return <- res
}

//! Classify which `tracked` globals `fn` reads and writes, recursing into same-module callees
//! (helpers access the globals directly; passing a tracked global BY ARGUMENT is refused — see
//! AccessResult.err). Recursion is name-keyed over `mod`'s functions with a visited-set guard.
def classify_global_access(fn : Function?; mod : Module?; tracked : table<string>) : AccessResult {
    var none : StructurePtr
    return <- classify_access(fn, mod, none, tracked, false)
}

//! The field-mode twin for class-shaped kernels (metal): `tracked` names are the class's buffer
//! FIELDS — pre-infer bodies spell them as bare names (or explicit self.<name>); member access
//! on anything else (float4 components like wv.y) never matches. `st` is the kernel class, so a
//! body that delegates to its own METHODS is followed through them (an override resolves against
//! the concrete class, like the emitter does); free callees stay intra-body.
def classify_field_access(fn : Function?; mod : Module?; st : StructurePtr; tracked : table<string>) : AccessResult =>
    <- classify_access(fn, mod, st, tracked, true)

//! the lensed class `st`'s kernel method - a method of `mod` annotated `kernel_ann` - the body the classifier walks: `want` names
//! the method of a multi-kernel class, a trailing '*' making it a prefix; "" counts every kernel method in `nmatch` and answers the first
def find_kernel_fn(st : StructurePtr; mod : Module?; kernel_ann, want : string; var nmatch : int&) : Function? {
    var kfn : Function?
    let byPrefix = want |> ends_with("*")
    let stem = byPrefix ? chop(want, 0, length(want) - 1) : want
    let wanted = empty(want) ? "" : "{st.name}`{stem}"
    mod |> for_each_function("") $(fn) {
        if (!empty(fn.arguments) && fn.arguments[0]._type.structType == st) {
            for (ann in fn.annotations) {
                if (ann.annotation.name == kernel_ann) {
                    if (empty(wanted)) {
                        nmatch++
                        if (kfn == null) {
                            kfn = fn
                        }
                    } elif (byPrefix ? ("{fn.name}" |> starts_with(wanted)) : fn.name == wanted) {
                        nmatch++
                        kfn = fn
                    }
                }
            }
        }
    }
    return kfn
}

// ===== the dispatch-lens micro-grammar =====
// The spec-token predicates + AST-emission core both lenses ([metal_dispatch] / [vk_dispatch])
// share; one owner so the grid/tg/params grammars cannot drift apart again.

//! every character is a digit — a "4l"/"4x" typo falls through to the name path, where the
//! generated surface fails loudly (unresolved variable) instead of silently truncating via to_int
def is_digit_tok(s : string) : bool {
    if (empty(s)) {
        return false
    }
    var ok = true
    peek_data(s) $(arr) {
        for (c in arr) {
            if (!is_number(int(c))) {
                ok = false
                break
            }
        }
    }
    return ok
}

//! the legal @role spellings. alias = a second view of a buffer another field already declares
//! (hazard lives there); weight = never written during a step (untracked by design); "" = derived
//! from the body. read/write/readwrite stay legal as cross-checked overrides of the derivation.
def role_ok(role : string) : bool {
    return (role == "" || role == "read" || role == "write" || role == "readwrite" ||
        role == "weight" || role == "alias")
}

//! derived direction of one tracked field off the classifier result
def derived_role(res : AccessResult; name : string) : string {
    let r = key_exists(res.reads, name)
    let w = key_exists(res.writes, name)
    return w ? (r ? "readwrite" : "write") : (r ? "read" : "")
}

//! wrap an expression in uint(...)
def mk_uint_cast(at : LineInfo; var inner : Expression?) : Expression? {
    var c = new ExprCall(at = at, name := "uint")
    c.arguments |> emplace_new <| inner
    return c
}

//! one-argument call: nm(a0), with a0 a variable reference
def mk_call1(at : LineInfo; nm, a0 : string) : ExpressionPtr {
    var c = new ExprCall(at = at, name := nm)
    c.arguments |> emplace_new <| new ExprVar(at = at, name := a0)
    return c
}

//! One grid dim: int literal -> uint const ; "name" -> uint(name) ; "name/cov" -> ceil-divide.
//! A literal coverage folds the bias — uint((name + 255l) / 256l) — matching the hand-written
//! spelling; a named coverage (global or param) emits uint((name + cov - 1l) / cov).
def mk_grid_dim(at : LineInfo; spec : string) : Expression? {
    let s = strip(spec)
    if (is_digit_tok(s)) {
        return new ExprConstUInt(at = at, value = uint(to_int(s)))
    }
    let parts <- split(s, "/")
    if (length(parts) == 1) {
        return mk_uint_cast(at, new ExprVar(at = at, name := s))
    }
    let nm = strip(parts[0])
    let cov = strip(parts[1])
    var div : Expression?
    if (is_digit_tok(cov)) {
        let cv = to_int64(cov, false)
        var add = new ExprOp2(at = at, op := "+", left = new ExprVar(at = at, name := nm), right = new ExprConstInt64(at = at, value = cv - 1l))
        div = new ExprOp2(at = at, op := "/", left = add, right = new ExprConstInt64(at = at, value = cv))
    } else {
        var add = new ExprOp2(at = at, op := "+", left = new ExprVar(at = at, name := nm), right = new ExprVar(at = at, name := cov))
        var sub = new ExprOp2(at = at, op := "-", left = add, right = new ExprConstInt64(at = at, value = 1l))
        div = new ExprOp2(at = at, op := "/", left = sub, right = new ExprVar(at = at, name := cov))
    }
    return mk_uint_cast(at, div)
}

//! map a params-string type token to a fresh TypeDecl (the size/offset scalars a generated
//! dispatch surface takes as parameters); ok = false on an unsupported token
def param_type(at : LineInfo; tok : string; var ok : bool&) : TypeDeclPtr {
    if (tok == "int64") { return new TypeDecl(at = at, baseType = Type.tInt64) }
    if (tok == "uint64") { return new TypeDecl(at = at, baseType = Type.tUInt64) }
    if (tok == "int") { return new TypeDecl(at = at, baseType = Type.tInt) }
    if (tok == "uint") { return new TypeDecl(at = at, baseType = Type.tUInt) }
    ok = false
    return new TypeDecl(at = at, baseType = Type.tInt64)
}

//! A shared kernel's argument struct is a `@kargs` member: each dispatch lens gives it the annotation its own
//! shader emitter reads (`as_ann`), before the kernel method is emitted. Under `bind` it takes the binding past
//! the class's highest, where a lens binds its arguments beside the buffers. A class under two dispatch annotations
//! passes through the lens twice: a member that carries `as_ann` already keeps the binding its first pass gave it.
[arch(at="../ARCHITECTURE_GPU_SHARED_KERNELS.md#gpu-shared-kernels")]
def public kargs_as(var st : StructurePtr; as_ann : string; bind : bool = false) {
    var top = -1
    for (field in st.fields) {
        top = max(top, find_arg(field.annotation, "binding") ?as tInt ?? -1)
    }
    for (field in st.fields) {
        if (field.annotation |> find_arg("kargs") is tBool && !(field.annotation |> find_arg(as_ann) is tBool)) {
            field.annotation |> add_annotation_argument(as_ann, true)
            if (bind) {
                field.annotation |> add_annotation_argument("binding", top + 1)
            }
        }
    }
}
