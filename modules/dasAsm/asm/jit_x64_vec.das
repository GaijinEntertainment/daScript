options gen2
options indenting = 4

module jit_x64_vec shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_frame public
require asm/jit_x64_ops
require daslib/ast_boost
require daslib/rtti

//! the operators and the constants of vectors: lanes of 32 bits in an
//! xmm register, wide vectors in memory, vectors of small lanes
class JitVec : JitFrame {
    //! a float3 or float4 constant is 16 bytes in the blob
    def wide_const(expr : Expression const?; x, y, z, w : float; lanes : int) {
        unsafe {
            wide_lanes(expr, reinterpret<uint>(x), reinterpret<uint>(y), reinterpret<uint>(z),
                       reinterpret<uint>(w), lanes)
        }
    }

    //! a vector constant of three or four lanes is 16 bytes in the blob;
    //! one of two lanes is a 64-bit value
    def wide_lanes(expr : Expression const?; x, y, z, w : uint; lanes : int) {
        if (lanes == 2) {
            set_loc(expr,
                    Loc(kind = LocKind.imm, imm = int64(uint64(x) | (uint64(y) << 32ul)), bits = 64,
                        fp = true, lanes = 2))
            return
        }
        set_loc(expr, blob(x, y, z, w, lanes))
    }

    //! a constant of two 64-bit integers is four lanes in the blob, the
    //! low half of each first
    def wide_quads(expr : Expression const?; x, y : uint64) {
        wide_lanes(expr, uint(x & 0xfffffffful), uint(x >> 32ul), uint(y & 0xfffffffful),
                   uint(y >> 32ul), 4)
    }

    //! true when the lanes a swizzle picks follow one another
    def lanes_in_a_row(expr : ExprSwizzle const?) : bool {
        let first = int(expr.fields[0])
        for (i in range(length(expr.fields))) {
            return false if (int(expr.fields[i]) != first + i)
        }
        return true
    }

    //! lanes of a vector of small lanes: the ones that follow one another
    //! are the same memory read as fewer lanes, any other pick is copied
    //! lane by lane into a slot
    def small_swizzle(expr : ExprSwizzle const?) {
        let lane = lane_bytes(expr.value._type)
        let count = length(expr.fields)
        let first = int(expr.fields[0])
        let l = in_memory(take_ref(expr.value))
        if (lanes_in_a_row(expr)) {
            set_loc(expr, typed(shifted(l, lane * first), expr._type))
            return
        }
        let s = alloc_slot()
        let src = direct(l)
        for (i in range(count)) {
            var from = shifted(src, lane * int(expr.fields[i]))
            from.bits = 8 * lane
            from.fp = false
            from.lanes = 0
            load(Reg.eax, from)
            prog.a |> mov(shifted(slot_mem(s), lane * i), gp(8 * lane, 0))
        }
        release(l)
        set_loc(expr, typed(Loc(kind = LocKind.mem, mem = slot_mem(s), slot = s), expr._type))
    }

    //! a lane of a vector by its index: four bytes a lane from where the
    //! vector is. A vector that is only a value goes to a slot first, and
    //! its lane is read at once
    def vector_at(expr : ExprAt const?; lanes : int; stride : int) {
        let index = take_operand(expr.index)
        var base = take_ref(expr.subexpr)
        //! a vector that waits in a slot is as much only a value as one in a
        //! register
        let value = !is_place(base) || base.slot >= 0
        base = in_memory(base)
        //! the lanes other reads left waiting in the pool go to slots when
        //! it is full
        let p = pool_reg(64, false)
        if (p == Reg.none || index.fp || index.bits < 32 || !is_place(base)) {
            fail("no register for the address of a lane, or an index of an unsupported type",
                 expr.at)
            return
        }
        address(p, base)
        if (!value) {
            release(base)
        }
        var res = Loc(kind = LocKind.ind, reg = p, bits = 8 * stride, fp = is_fp(expr._type))
        if (index.kind == LocKind.imm) {
            if (index.imm < 0l || index.imm >= int64(lanes)) {
                //! a constant past the last lane fails where the interpreter fails,
                //! when the index runs
                prog.a |> jmp(check("vector index out of range", expr.at))
            } else {
                res.offset = int(index.imm) * stride
            }
        } else {
            load(gp(index.bits, 0), index)
            release(index)
            prog.a |> alu(Alu.cmp, gp(index.bits, 0), lanes)
            prog.a |> jcc(Cond.ae, check("vector index out of range", expr.at))
            prog.a |> lea(p, mem(p, Reg.rax, stride))
        }
        if (!value) {
            set_loc(expr, res)
            return
        }
        let d = alloc(res.bits, res.fp)
        load(d, direct(res))
        release(res)
        release(base)
        finish(expr, d, res.bits)
    }

    //! a vector and a float: the float spreads to every lane, then the
    //! packed row applies
    def vec_scalar(expr : ExprOp2 const?; row : Op2; scalar_left : bool) {
        let r = take(expr.right)
        let l = row.stores ? direct(take_ref(expr.left)) : take(expr.left)
        let op = packed(row.sse)
        if (row.stores && (scalar_left || (l.kind != LocKind.mem && !l.homed))) {
            fail("operator {expr.op} on an unsupported target", expr.at)
        } elif (row.stores) {
            spread(Reg.xmm1, r)
            load(Reg.xmm0, l)
            prog.a |> sse(op, Reg.xmm0, Reg.xmm1)
            store_back(l, Reg.xmm0)
            assigned(expr, r, l)
        } elif (scalar_left) {
            let d = own_reg(l)
            prog.a |> shufps(d, d, 0)
            vec_loc(op, d, r)
            release(r)
            finish(expr, d, 32 * r.lanes, r.lanes)
        } else {
            let d = own_reg(l)
            spread(Reg.xmm1, r)
            prog.a |> sse(op, d, Reg.xmm1)
            release(r)
            finish(expr, d, 32 * l.lanes, l.lanes)
        }
    }

    //! two vectors are equal when every lane is; a NaN lane of floats is
    //! equal to nothing
    def lanes_equal(expr : ExprOp2 const?; cond : Cond; lanes : int; ints : bool) {
        let r = take(expr.right)
        let l = take(expr.left)
        let d = own_reg(l)
        if (ints) {
            prog.a |> sse(Sse.pcmpeqd, d, read_reg(r, 1))
        } else {
            prog.a |> cmpps(d, read_reg(r, 1), 0)
        }
        release(r)
        every_lane(expr, d, lanes, cond)
    }

    //! the answer of a lane by lane comparison left in `d`: true when
    //! every one of the `lanes` lanes is set
    def every_lane(expr : Expression const?; d : Reg; lanes : int; cond : Cond) {
        let all_set = (1 << lanes) - 1
        prog.a |> sse(Sse.movmskps, Reg.eax, d)
        release_reg(d)
        prog.a |> alu(Alu.and, Reg.eax, all_set)
        prog.a |> alu(Alu.cmp, Reg.eax, all_set)
        flags_value(expr, cond, false)
    }

    //! the packed instruction of an operator on integer lanes; movss for
    //! one that has none
    def ivec_row(row : Op2; signed : bool) : Sse {
        if (row.what == Do2.arith || row.what == Do2.assign) {
            return row.alu == Alu.add ? Sse.paddd : (
                                                     row.alu == Alu.sub ? Sse.psubd : (
                row.alu == Alu.and ? Sse.pand : (row.alu == Alu.or ? Sse.por : Sse.pxor)))
        }
        if ((row.what == Do2.shift || row.what == Do2.assign_shift)
            && (row.shift == Shift.shl || row.shift == Shift.shr)) {
            return row.shift == Shift.shl ? Sse.pslld : (signed ? Sse.psrad : Sse.psrld)
        }
        return Sse.pcmpeqd if (row.what == Do2.compare
                               && (row.cond == Cond.e || row.cond == Cond.ne))
        return Sse.movss
    }

    //! an operator on vectors of integers: lane by lane, an integer on
    //! either side spread to every lane. The lanes shift by one count;
    //! two vectors are equal when every lane is
    //! `v << c` and `v >> c` with a count for every lane: each lane is
    //! shifted on its own by its count masked to 31, as the runtime's
    //! function does and as a shift by cl masks it - a logical shift
    //! left, and to the right an arithmetic or a logical one by the
    //! lanes' sign. The vector is copied to a slot of its own and
    //! shifted there a lane at a time
    def shift_lanes(expr : ExprOp2 const?; row : Op2; t : TypeDeclPtr) {
        let counts = in_memory(take_ref(expr.right))
        let l = take(expr.left)
        load(Reg.xmm0, l)
        release(l)
        let s = alloc_slot()
        let at = slot_mem(s)
        prog.a |> sse_store(Sse.movups, at, Reg.xmm0)
        let from = direct(counts)
        let op = expr.op == "<<" ? Shift.shl : (signed_lanes(t) ? Shift.sar : Shift.shr)
        for (i in range(lanes_of(t))) {
            prog.a |> mov(Reg.eax, dword_ptr(shifted(at, 4 * i)))
            prog.a |> mov(Reg.ecx, dword_ptr(shifted(from.mem, 4 * i)))
            prog.a |> shift(op, Reg.eax, Reg.cl)
            prog.a |> mov(dword_ptr(shifted(at, 4 * i)), Reg.eax)
        }
        release(counts)
        let d = alloc(32, true)
        prog.a |> sse(Sse.movups, d, at)
        slots[s] = false
        finish(expr, d, scalar_bits(t), lanes_of(t))
    }

    def ivec_op2(expr : ExprOp2 const?; row : Op2) { // nolint:STYLE038 one arm per kind of operator
        let t = is_int_vector(expr.left._type) ? expr.left._type : expr.right._type
        let shifting = row.what == Do2.shift || row.what == Do2.assign_shift
        let storing = (row.what == Do2.assign || row.what == Do2.assign_multiply
            || row.what == Do2.assign_shift)
        let multiplying = row.what == Do2.multiply || row.what == Do2.assign_multiply
        let op = ivec_row(row, signed_lanes(t))
        if (row.what == Do2.divide || row.what == Do2.assign_divide) {
            ivec_divide(expr, row, t)
            return
        }
        if (op == Sse.movss && !multiplying) {
            fail("operator {expr.op} on a vector of integers", expr.at)
            return
        }
        if (shifting && lanes_of(expr.right._type) != 0 && is_int_vector(expr.left._type)
                && !storing && (expr.op == "<<" || expr.op == ">>")) {
            shift_lanes(expr, row, t)
            return
        }
        if (shifting && (lanes_of(expr.right._type) != 0 || !is_int_vector(expr.left._type))) {
            fail("operator {expr.op} of these vectors", expr.at)
            return
        }
        let r = take(expr.right)
        var home = Loc()
        var d = Reg.xmm0
        if (storing) {
            home = assign_target(expr, true)
            return if (home.kind != LocKind.mem && !home.homed)
            load(Reg.xmm0, home)
        } else {
            let l = take(expr.left)
            if (l.lanes != 0) {
                d = own_reg(l)
            } else {
                d = alloc(32, true)
                spread(d, l)
                release(l)
            }
        }
        if (shifting && r.kind == LocKind.imm) {
            prog.a |> pshift(op, d, int(r.imm) & 31)
        } elif (shifting) {
            //! the count is taken modulo 32, as a scalar shift takes it; the
            //! instruction itself would clear every lane for a count past 31
            load_integer(r, false)
            prog.a |> alu(Alu.and, Reg.eax, 31)
            prog.a |> movd(Reg.xmm1, Reg.eax)
            prog.a |> sse(op, d, Reg.xmm1)
        } else {
            var other = Reg.xmm1
            if (r.lanes != 0) {
                other = read_reg(r, 1)
            } else {
                spread(Reg.xmm1, r)
            }
            if (multiplying) {
                prog.a |> pmulld(d, other)
            } else {
                prog.a |> sse(op, d, other)
            }
        }
        release(r)
        let lanes = lanes_of(t)
        if (row.what == Do2.compare) {
            every_lane(expr, d, lanes, row.cond)
        } elif (storing) {
            store_back(home, Reg.xmm0)
            release(home)
            done(expr)
        } else {
            finish(expr, d, scalar_bits(t), lanes)
        }
    }

    //! an end of a range of 64-bit ends, or its ends picked again: in
    //! memory an end is the integer at its offset; a value has its two
    //! halves reordered in its register
    def range64_swizzle(expr : ExprSwizzle const?) {
        var l = take_ref(expr.value)
        let count = length(expr.fields)
        let first = int(expr.fields[0])
        let second = int(expr.fields[count - 1])
        if (count == 1 && is_place(l)) {
            l = shifted(l, 8 * first)
            l.bits = 64
            l.lanes = 0
            l.fp = false
            set_loc(expr, l)
            return
        }
        if (l.kind == LocKind.ind) {
            l = valued(l)
        }
        let d = own_reg(l)
        let pick = ((2 * first) | ((2 * first + 1) << 2) | ((2 * second) << 4)
            | ((2 * second + 1) << 6))
        if (pick != 0xe4) {
            prog.a |> pshufd(d, d, pick)
        }
        if (count == 1) {
            let g = alloc(64, false)
            prog.a |> movd(g, d)
            release_reg(d)
            finish(expr, g, 64)
        } else {
            finish(expr, d, 128, 4)
        }
    }

    //! two wide vectors are equal when every lane is: 16 bytes of each at
    //! a time, the answers of the lanes gathered in edx
    def wide_equal(expr : ExprOp2 const?; row : Op2; t : TypeDeclPtr; l, r : Loc) {
        var ops <- [Lanes(l = l, placed = true), Lanes(l = r, placed = true)]
        let lanes = gp(32, index_of(ADDR))
        prog.a |> mov(Reg.edx, 15)
        lane_chunks(ops, Loc(), t.sizeOf / 16, expr.at) $(o, k) {
            read_lanes(o[0], k, Reg.xmm0)
            read_lanes(o[1], k, Reg.xmm1)
            if (wide_floats(t)) {
                prog.a |> cmpps(Reg.xmm0, Reg.xmm1, 0)
            } else {
                prog.a |> sse(Sse.pcmpeqd, Reg.xmm0, Reg.xmm1)
            }
            prog.a |> sse(Sse.movmskps, lanes, Reg.xmm0)
            prog.a |> alu(Alu.and, Reg.edx, lanes)
            return Reg.xmm0
        }
        release(l)
        release(r)
        prog.a |> alu(Alu.cmp, Reg.edx, 15)
        flags_value(expr, row.cond, false)
    }

    //! `+ - * /` of two wide vectors, into the memory the result is
    //! written to. Floats and the first three of integers go 16 bytes at
    //! a time; integers divide a lane at a time, in the result, after the
    //! left side was copied there
    def wide_binary(expr : ExprOp2 const?; row : Op2; t : TypeDeclPtr; l, r : Loc) {
        let floats = wide_floats(t)
        if (row.what != Do2.divide || floats) {
            var ops <- [Lanes(l = l, placed = true), Lanes(l = r, placed = true)]
            lanes_over(expr, ops, Reg.none, 0u) $(o, k, _t) {
                read_lanes(o[0], k, Reg.xmm0)
                read_lanes(o[1], k, Reg.xmm1)
                if (floats) {
                    prog.a |> sse(packed(row.sse), Reg.xmm0, Reg.xmm1)
                } elif (row.what == Do2.multiply) {
                    prog.a |> pmulld(Reg.xmm0, Reg.xmm1)
                } else {
                    prog.a |> sse(row.alu == Alu.add ? Sse.paddd : Sse.psubd, Reg.xmm0, Reg.xmm1)
                }
                return Reg.xmm0
            }
            return
        }
        let home = wide_home(expr)
        copy_bytes(home, l, t.sizeOf)
        address(Reg.rcx, home)
        address(ADDR, r)
        divide_lanes(mem(Reg.rcx), mem(ADDR), t.sizeOf / 4, wide_signed(t), false, expr.at)
        release(l)
        release(r)
        set_loc(expr, home)
    }

    //! a wide vector with the sign of every lane changed
    def wide_negate(expr : ExprOp1 const?) {
        let t = expr.subexpr._type
        let l = place_ref(expr.subexpr,
                          "operator {expr.op} on a wide vector with no place in memory", expr.at)
        return if (!is_place(l))
        let floats = wide_floats(t)
        var ops <- [Lanes(l = l, placed = true)]
        lanes_over(expr, ops, Reg.xmm1, floats ? uint(INT_MIN) : 0u) $(o, k, _t) {
            if (floats) {
                read_lanes(o[0], k, Reg.xmm0)
                prog.a |> sse(Sse.xorps, Reg.xmm0, Reg.xmm1)
            } else {
                read_lanes(o[0], k, Reg.xmm1)
                prog.a |> sse(Sse.pxor, Reg.xmm0, Reg.xmm0)
                prog.a |> sse(Sse.psubd, Reg.xmm0, Reg.xmm1)
            }
            return Reg.xmm0
        }
    }

    //! lanes picked out of a vector when either side of the pick is wide.
    //! Lanes that follow one another in a vector that has a place are
    //! that place, read as fewer lanes; any other pick is gathered a lane
    //! at a time, into a register for four lanes or fewer and into memory
    //! for a wide result
    def wide_swizzle(expr : ExprSwizzle const?) {
        var src = parked(take_ref(expr.value))
        if (!is_place(src)) {
            fail("swizzle of an unsupported shape", expr.at)
            return
        }
        let count = length(expr.fields)
        let first = int(expr.fields[0])
        let in_a_row = lanes_in_a_row(expr)
        let ints = !wide_floats(expr.value._type) && !is_fp(expr.value._type)
        let small = !expr._type.isWideVectorType
        if (in_a_row && src.slot < 0) {
            src = shifted(src, 4 * first)
            src.bits = small ? (count == 1 ? 32 : scalar_bits(expr._type)) : 0
            src.lanes = small && count > 1 ? count : 0
            src.fp = small && (count > 1 || !ints)
            set_loc(expr, src)
            return
        }
        var home = Loc()
        var gathered = -1
        if (small) {
            gathered = alloc_slot()
            home = Loc(kind = LocKind.mem, mem = slot_mem(gathered))
        } else {
            home = wide_home(expr)
        }
        address(Reg.rcx, src)
        address(Reg.rdx, home)
        for (i in range(count)) {
            prog.a |> mov(Reg.eax, dword_ptr(mem(Reg.rcx, 4 * int(expr.fields[i]))))
            prog.a |> mov(dword_ptr(mem(Reg.rdx, 4 * i)), Reg.eax)
        }
        release(src)
        if (!small) {
            set_loc(expr, home)
        } elif (count == 1 && ints) {
            let g = alloc(32, false)
            prog.a |> mov(g, dword_ptr(slot_mem(gathered)))
            slots[gathered] = false
            finish(expr, g, 32)
        } else {
            let d = alloc(32, true)
            prog.a |> sse(Sse.movups, d, slot_mem(gathered))
            slots[gathered] = false
            finish(expr, d, count == 1 ? 32 : scalar_bits(expr._type), count == 1 ? 0 : count)
        }
    }

    //! a half float or a vector of small lanes as the 16 bytes a function
    //! of the runtime takes: its bytes at the bottom of a vector
    //! register, kept in a slot
    def small_vector(v : Loc) : Loc {
        return v if (v.fp && v.lanes != 0 && v.kind != LocKind.ind)
        let m = direct(v)
        in_xmm(Reg.xmm0, m, m.fp && m.lanes != 0)
        release(v)
        return into_slot(Reg.xmm0, 128, 4)
    }

    //! an operand of a half float operator as the 16 bytes the runtime
    //! takes
    def half_operand(e : Expression const?) : Loc =>
        is_small3(e._type) ? small3_vector(take_ref(e), e._type.sizeOf) : small_vector(take(e))

    //! which of the runtime's half float operators an operator of the
    //! language is, -1 for one that is a function with an address:
    //! equality above all, and everything on a vector of small integers
    def half_operator(row : Op2; left, right : int) : int {
        let same = left == right
        let scaled = left > 1 && right == 1
        if ((row.what == Do2.arith || row.what == Do2.assign) && same
            && (row.alu == Alu.add || row.alu == Alu.sub)) {
            return row.alu == Alu.add ? 0 : 1
        }
        if (row.what == Do2.multiply || row.what == Do2.assign_multiply) {
            return same ? 2 : (scaled ? 5 : (left == 1 && row.what == Do2.multiply ? 7 : -1))
        }
        if (row.what == Do2.divide || row.what == Do2.assign_divide) {
            return 4 if (row.rem && same)
            return -1 if (row.rem)
            return same ? 3 : (scaled ? 6 : (left == 1 && row.what == Do2.divide ? 8 : -1))
        }
        if (row.what == Do2.compare && same) {
            return 11 if (row.cond == Cond.l)
            return 12 if (row.cond == Cond.le)
            return 13 if (row.cond == Cond.g)
            return 14 if (row.cond == Cond.ge)
        }
        return -1
    }

    //! `float(h)` and `float16(f)`: the runtime's own conversion, one
    //! call
    def half_conversion(expr : ExprCall const?) : bool {
        return false if (length(expr.arguments) != 1)
        let from = value_base(expr.arguments[0]._type)
        let to = value_base(expr._type)
        let widen = from == Type.tFloat16 && to == Type.tFloat
        return false if (!widen && !(from == Type.tFloat && to == Type.tFloat16))
        let v = parked(take(expr.arguments[0]))
        spill_pool()
        load(widen ? c_reg(*prog, 0, 32) : Reg.xmm0, v)
        release(v)
        if (widen) {
            call_runtime(runtime_extern("jit_half_to_float"))
            result(expr, Reg.xmm0, 32)
        } else {
            call_runtime(runtime_extern("jit_float_to_half"))
            prog.a |> movzx(Reg.eax, Reg.ax)
            result(expr, Reg.eax, 16)
        }
        return true
    }

    //! one side of an operator in `x`: a vector as it is, and with
    //! `scalar_spread` an integer in every lane
    def lanes_in(x : Reg; l : Loc; scalar_spread : bool) {
        if (l.lanes != 0 || !scalar_spread) {
            load(x, l)
        } else {
            spread(x, l)
        }
    }

    //! `lanes` integers at `what` are each divided by the one beside it
    //! at `by`, and the quotient or the remainder is left in its place.
    //! Every lane is checked before any is divided, as the interpreter
    //! checks them: a zero divisor first, then the smallest integer
    //! divided by -1. The remainder of anything by -1 is 0. Neither
    //! address is in rax or rdx, which the division itself takes
    def divide_lanes(what, by : Mem; lanes : int; signed, rem : bool; at : LineInfo) {
        for (i in range(lanes)) {
            prog.a |> alu(Alu.cmp, dword_ptr(mem(by.base, by.disp + 4 * i)), 0)
            prog.a |> jcc(Cond.e, check("division by zero", at))
        }
        if (signed && !rem) {
            for (i in range(lanes)) {
                let fine = new_label(prog.a)
                prog.a |> alu(Alu.cmp, dword_ptr(mem(what.base, what.disp + 4 * i)), INT_MIN)
                prog.a |> jcc(Cond.ne, fine)
                prog.a |> alu(Alu.cmp, dword_ptr(mem(by.base, by.disp + 4 * i)), -1)
                prog.a |> jcc(Cond.e, check("division overflow", at))
                prog.a |> bind(fine)
            }
        }
        for (i in range(lanes)) {
            let divisor = dword_ptr(mem(by.base, by.disp + 4 * i))
            let lane = dword_ptr(mem(what.base, what.disp + 4 * i))
            let after = new_label(prog.a)
            prog.a |> mov(Reg.eax, lane)
            if (signed && rem) {
                let plain = new_label(prog.a)
                prog.a |> alu(Alu.cmp, divisor, -1)
                prog.a |> jcc(Cond.ne, plain)
                prog.a |> alu(Alu.xor, Reg.edx, Reg.edx)
                prog.a |> jmp(after)
                prog.a |> bind(plain)
            }
            if (signed) {
                prog.a |> cdq()
                prog.a |> unary(Unary.idiv, divisor)
            } else {
                prog.a |> alu(Alu.xor, Reg.edx, Reg.edx)
                prog.a |> unary(Unary.div, divisor)
            }
            prog.a |> bind(after)
            prog.a |> mov(lane, rem ? Reg.edx : Reg.eax)
        }
    }

    //! the processor divides one integer at a time, so the two vectors go
    //! to memory and each lane is divided there
    def ivec_divide(expr : ExprOp2 const?; row : Op2; t : TypeDeclPtr) {
        let lanes = lanes_of(t)
        let signed = signed_lanes(t)
        divide_in_slots(expr, row, scalar_bits(t), lanes) $(what, by) {
            divide_lanes(what, by, lanes, signed, row.rem, expr.at)
        }
    }

    //! the two sides of a division the processor does not do in registers
    //! go to slots, an integer spread to every lane of a vector, and
    //! `core` divides the one at `what` by the one at `by` in place. The
    //! answer, of `bits` and `lanes`, is the value of `expr`, or is
    //! stored back by an assignment
    def divide_in_slots(expr : ExprOp2 const?; row : Op2; bits, lanes : int;
                        core : block<(what : Mem; by : Mem) : void>) {
        let width = lanes != 0 ? 128 : bits
        let r = take(expr.right)
        lanes_in(Reg.xmm1, r, lanes != 0)
        release(r)
        let by = alloc_slot()
        put(slot_mem(by), Reg.xmm1, width)
        var home = Loc()
        if (row.what == Do2.assign_divide) {
            home = assign_target(expr, true)
            return if (home.kind != LocKind.mem && !home.homed)
            load(Reg.xmm0, home)
        } else {
            let l = take(expr.left)
            lanes_in(Reg.xmm0, l, lanes != 0)
            release(l)
        }
        let what = alloc_slot()
        put(slot_mem(what), Reg.xmm0, width)
        invoke(core, slot_mem(what), slot_mem(by))
        slots[by] = false
        slots[what] = false
        let answer = Loc(kind = LocKind.mem, mem = slot_mem(what), bits = width, fp = true)
        if (home.kind == LocKind.mem || home.homed) {
            load(Reg.xmm0, answer)
            store_back(home, Reg.xmm0)
            release(home)
            done(expr)
        } else {
            let d = alloc(width, true)
            load(d, answer)
            finish(expr, d, bits, lanes)
        }
    }

    //! a vector of floats changes sign by flipping the sign bit of every
    //! lane; a vector of integers is taken from zero, or has every bit
    //! flipped by `~`
    def vnegate(expr : ExprOp1 const?; floats : bool) {
        let l = take(expr.subexpr)
        let d = own_reg(l)
        if (floats) {
            spread(Reg.xmm1, every(uint(INT_MIN)))
            prog.a |> sse(Sse.xorps, d, Reg.xmm1)
        } elif (expr.op == "~") {
            invert(d, Reg.xmm1)
        } else {
            prog.a |> sse(Sse.pxor, Reg.xmm1, Reg.xmm1)
            prog.a |> sse(Sse.psubd, Reg.xmm1, d)
            prog.a |> sse(Sse.movaps, d, Reg.xmm1)
        }
        finish(expr, d, l.bits, l.lanes)
    }
}
