options gen2
options force_inscope_pod
options indenting = 4

module jit_x64_vec shared public

require asm/asm_x64
require asm/asm_x64_vec
require asm/jit_x64_frame public
require asm/jit_x64_ops
require daslib/ast_boost
require daslib/rtti
require math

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

    //! lanes of `lane` bytes picked out of the xmm register `x`, those
    //! `expr` names from lane `first` on, into the bottom of xmm0: one
    //! instruction of 32-bit lanes, or of 16-bit ones within the low four
    //! and to no more than four, else a pick of bytes
    def pick_lanes(expr : ExprSwizzle const?; x : Reg; lane, first : int) {
        let count = length(expr.fields)
        var order = 0
        var low = count <= 4
        for (i in range(4)) {
            order |= (int(expr.fields[min(i, count - 1)]) - first) << (2 * i)
        }
        for (field in expr.fields) {
            low &&= int(field) - first < 4
        }
        if (lane == 4) {
            prog.a |> pshufd(Reg.xmm0, x, order)
        } elif (lane == 2 && low) {
            prog.a |> pshuflw(Reg.xmm0, x, order)
        } else {
            var picks = fixed_array(0x80808080u, 0x80808080u, 0x80808080u, 0x80808080u)
            for (i in range(count * lane)) {
                let from = (int(expr.fields[i / lane]) - first) * lane + i % lane
                picks[i / 4] ^= uint(from ^ 0x80) << uint(8 * (i % 4))
            }
            load(Reg.xmm1, blob(picks[0], picks[1], picks[2], picks[3], 4))
            lane_op38(Sse38.pshufb, Reg.xmm0, x, Reg.xmm1)
        }
    }

    //! lanes picked out of the 16 bytes of a vector they are all in, to a
    //! result of 16 bytes or fewer, in registers. False, with nothing
    //! taken, for lanes that follow one another, which a place answers
    //! without a move, and for any other pick
    def picked_swizzle(expr : ExprSwizzle const?) : bool {
        let t = expr.value._type
        let lane = lane_bytes(t)
        let part = int(expr.fields[0]) * lane / 16
        return false if (lanes_in_a_row(expr) || isWideValue(expr._type))
        for (field in expr.fields) {
            return false if (int(field) * lane / 16 != part)
        }
        var o = Lanes(l = take_loc(expr.value))
        if (is_small3(t)) {
            o.l = small3_vector(o.l, t.sizeOf)
        } elif (is_place(o.l)) {
            let bytes = min(t.sizeOf, 16)
            o.l = shifted(direct(o.l), 16 * part)
            o.l.bits = 8 * bytes
            o.l.fp = bytes >= 4
            o.l.lanes = bytes == 16 ? 4 : 0
        }
        let x = bytes_at(o, is_ymm_value(o.l) ? 16 * part : 0, Reg.xmm0)
        pick_lanes(expr, x, lane, part * 16 / lane)
        release(o.l)
        lanes_out(expr, Reg.xmm0)
        return true
    }

    //! lanes of a vector of small lanes: the ones that follow one another
    //! are the same memory read as fewer lanes, any other pick is made in
    //! registers, or copied lane by lane into a slot, or into memory for
    //! a wide result
    def small_swizzle(expr : ExprSwizzle const?) {
        return if (picked_swizzle(expr))
        let lane = lane_bytes(expr.value._type)
        let count = length(expr.fields)
        let first = int(expr.fields[0])
        let l = in_memory(take_ref(expr.value))
        if (lanes_in_a_row(expr)) {
            set_loc(expr, typed(shifted(l, lane * first), expr._type))
            return
        }
        prog.by_lanes ++
        if (expr._type.isWideVectorType) {
            let home = wide_home(expr)
            address(Reg.rcx, l)
            address(Reg.rdx, home)
            for (i in range(count)) {
                let from = mem(Reg.rcx, lane * int(expr.fields[i]))
                load(Reg.eax, Loc(kind = LocKind.mem, mem = from, bits = 8 * lane))
                prog.a |> mov(mem(Reg.rdx, lane * i), gp(8 * lane, 0))
            }
            release(l)
            set_loc(expr, home)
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
        let r = take_operand(expr.right)
        var l = row.stores ? direct(take_ref(expr.left)) : take_operand(expr.left)
        let op = packed(row.sse)
        let answer = (!row.stores && !scalar_left && reads_in_place(l) ? pool_reg(128, true)
            : Reg.none)
        if (answer != Reg.none) {
            spread(Reg.xmm1, r)
            prog.a |> sse(op, answer, l.reg, Reg.xmm1)
            release(r)
            finish(expr, answer, 32 * l.lanes, l.lanes)
            return
        }
        if (!row.stores && l.homed && !l.stores) {
            l = valued(l)
        }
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
    //! every one of the `lanes` lanes is set. `mask` is the row that
    //! gathers the top bit of each lane: movmskps for 32-bit lanes,
    //! pmovmskb for bytes
    def every_lane(expr : Expression const?; d : Reg; lanes : int; cond : Cond;
                   mask : Sse = Sse.movmskps) {
        let all_set = (1 << lanes) - 1
        prog.a |> sse(mask, Reg.eax, d)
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
    //! lanes' sign: in one instruction of AVX2, and where the code is not
    //! built for that in a slot of its own a lane at a time
    def shift_lanes(expr : ExprOp2 const?; row : Op2; t : TypeDeclPtr) {
        return if (prog.features.avx2
                   && lanes_shift_each(expr, lane_do(string(expr.op), row), lane_kind(t)))
        prog.by_lanes ++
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
        let r = take_operand(expr.right)
        var home = Loc()
        var d = Reg.xmm0
        //! what the left side is read from: `d` itself, or the register a
        //! variable lives in when the answer is made in a fresh one
        var first = Reg.none
        if (storing) {
            home = assign_target(expr, true)
            return if (home.kind != LocKind.mem && !home.homed)
            load(Reg.xmm0, home)
        } else {
            var l = take_operand(expr.left)
            let answer = (!shifting && l.lanes != 0 && reads_in_place(l) ? pool_reg(128, true)
                : Reg.none)
            if (answer != Reg.none) {
                d = answer
                first = l.reg
            } elif (l.lanes != 0) {
                if (l.homed && !l.stores) {
                    l = valued(l)
                }
                d = own_reg(l)
            } else {
                if (l.homed && !l.stores) {
                    l = valued(l)
                }
                d = alloc(32, true)
                spread(d, l)
                release(l)
            }
        }
        if (first == Reg.none) {
            first = d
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
                lane_op38(Sse38.pmulld, d, first, other)
            } else {
                lane_op(op, d, first, other)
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

    //! two wide vectors are equal when every lane is: a step of each at
    //! a time, the answers of the lanes gathered in edx
    def wide_equal(expr : ExprOp2 const?; row : Op2; t : TypeDeclPtr) {
        var ops <- [lane_operand(expr.left), lane_operand(expr.right)]
        let lanes = gp(32, index_of(ADDR))
        let step = wide_step(wide_floats(t))
        let all_set = (1 << (step / 4)) - 1
        prog.a |> mov(Reg.edx, all_set)
        at_step(step) {
            settle_lanes(ops)
            lane_chunks(ops, Loc(), t.sizeOf, expr.at) $(o, k) {
                read_lanes(o[0], k, x0)
                read_lanes(o[1], k, x1)
                if (wide_floats(t)) {
                    prog.a |> cmpps(x0, x1, 0)
                } else {
                    prog.a |> sse(Sse.pcmpeqd, x0, x1)
                }
                prog.a |> sse(Sse.movmskps, lanes, x0)
                prog.a |> alu(Alu.and, Reg.edx, lanes)
                return x0
            }
        }
        for (o in ops) {
            release(o.l)
        }
        prog.a |> alu(Alu.cmp, Reg.edx, all_set)
        flags_value(expr, row.cond, false)
    }

    //! two wide vectors of integers divide a lane at a time, in the
    //! memory the result is written to, after the left side was
    //! copied there
    def wide_divide(expr : ExprOp2 const?; t : TypeDeclPtr; l, r : Loc) {
        lanes_in_home(expr, l, r, Reg.rcx) {
            divide_lanes(mem(Reg.rcx), mem(ADDR), t.sizeOf / 4, wide_signed(t), false, expr.at)
        }
    }

    //! an operator on two wide vectors worked a lane at a time in the
    //! memory its result is written to: the left side `l` is copied
    //! there, and `body` runs with that memory's address in `base` and
    //! the right side's in ADDR
    def lanes_in_home(expr : ExprOp2 const?; l, r : Loc; base : Reg; body : block) {
        let home = wide_home(expr)
        copy_bytes(home, l, expr.left._type.sizeOf)
        address(base, home)
        address(ADDR, r)
        invoke(body)
        release(l)
        release(r)
        set_loc(expr, home)
    }

    //! a wide vector with the sign of every lane changed
    def wide_negate(expr : ExprOp1 const?) {
        let t = expr.subexpr._type
        let floats = wide_floats(t)
        var ops <- [lane_operand(expr.subexpr)]
        lanes_over(expr, ops, Reg.xmm1, floats ? uint(INT_MIN) : 0u,
                   wide_step(floats)) $(o, k, _t) {
            if (floats) {
                read_lanes(o[0], k, x0)
                prog.a |> sse(Sse.xorps, x0, x1)
            } else {
                read_lanes(o[0], k, x1)
                prog.a |> sse(Sse.pxor, x0, x0)
                prog.a |> sse(Sse.psubd, x0, x1)
            }
            return x0
        }
    }

    //! lanes picked out of a vector when either side of the pick is wide.
    //! Lanes that follow one another in a vector that has a place are
    //! that place, read as fewer lanes; any other pick is made in
    //! registers, or gathered a lane at a time, into a register for four
    //! lanes or fewer and into memory for a wide result
    def wide_swizzle(expr : ExprSwizzle const?) {
        return if (picked_swizzle(expr))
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
        prog.by_lanes ++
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

    //! `float(h)` and `float16(f)`: vcvtph2ps and vcvtps2ph, rounded to
    //! the nearest with ties to even, where the code is built for F16C;
    //! elsewhere the runtime's own conversion, one call. The two give
    //! the same bits for every number
    def half_conversion(expr : ExprCall const?) : bool {
        return false if (length(expr.arguments) != 1)
        let from = value_base(expr.arguments[0]._type)
        let to = value_base(expr._type)
        let widen = from == Type.tFloat16 && to == Type.tFloat
        return false if (!widen && !(from == Type.tFloat && to == Type.tFloat16))
        if (prog.features.f16c) {
            let l = take(expr.arguments[0])
            if (widen) {
                half_to_float(expr, l)
            } else {
                float_to_half(expr, l, 16)
            }
            return true
        }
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

    //! true for an operator of half floats that code built for F16C
    //! computes itself, by the number the runtime knows it by: the sum,
    //! the difference, the product and the quotient, those of a vector
    //! and one half float, the negation, and the order of two half
    //! floats. The remainder is C's fmodf, and stays the runtime's
    def half_in_place(op, lanes : int) : bool =>
        prog.features.f16c && op != 4 && op != 10 && (op < 11 || lanes == 1)

    //! the operator `op` of the half floats `a` and `b`, `lanes` of
    //! them, into xmm0 as the runtime's `jit_half_op` leaves it: the
    //! answers in the low lanes and zeros above, or for an order all
    //! ones where it holds. Each lane is widened to a float, computed and
    //! rounded back, in ymm registers for eight; a negation flips the
    //! sign bits where they are
    def half_inline(a, b : Loc; op, lanes : int) {
        assume s = prog.a
        let wide = lanes == 8
        let f0 = wide ? Reg.ymm0 : Reg.xmm0
        let f1 = wide ? Reg.ymm1 : Reg.xmm1
        load(Reg.xmm0, a)
        if (op == 9) {
            release(a)
            spread(Reg.xmm1, half_lanes_of(0x8000u, lanes))
            s |> sse(Sse.pxor, Reg.xmm0, Reg.xmm1)
            return
        }
        load(Reg.xmm1, b)
        release(a)
        release(b)
        widen_halves(wide)
        if (op >= 11) {
            if (op >= 13) {
                s |> cmpps(Reg.xmm1, Reg.xmm0, op == 13 ? 1 : 2)
                s |> sse(Sse.movaps, Reg.xmm0, Reg.xmm1)
            } else {
                s |> cmpps(Reg.xmm0, Reg.xmm1, op == 11 ? 1 : 2)
            }
            return
        }
        if (op >= 5) {
            let one = op <= 6 ? Reg.xmm1 : Reg.xmm0
            s |> shufps(one, one, 0)
            both_halves(one, wide ? 32 : 16)
        }
        let row = (op == 0 ? Sse.addps : (op == 1 ? Sse.subps
            : (op == 3 || op == 6 || op == 8 ? Sse.divps : Sse.mulps)))
        s |> sse(row, f0, f1)
        s |> vcvtps2ph(Reg.xmm0, f0, 0)
        if (lanes < 4) {
            keep_half_lanes(lanes)
        }
        if (wide) {
            scratch_ymm_done()
        }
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

    //! true for a vector type whose lanes this JIT works where they are:
    //! a wide vector, or a vector of 8-bit or 16-bit integers. A
    //! reference to one counts only `as_target`, the left side of an
    //! operator that assigns
    def is_laned(t : TypeDeclPtr; as_target : bool = false) : bool =>
        ((t.isWideVectorType || is_small(t)) && !lane_kind(t).half && (as_target || !t.flags.ref))

    //! true when lanes of kind `k` have instructions for `what`
    def lanes_have(what : LaneDo; k : LaneKind) : bool {
        return false if (what == LaneDo.none || k.half
                         || (k.bytes != 1 && k.bytes != 2 && k.bytes != 4))
        return what != LaneDo.div if (!k.fp)
        return (what == LaneDo.add || what == LaneDo.sub || what == LaneDo.mul
            || what == LaneDo.div)
    }

    //! the products of the 8-bit lanes of `x` and `y`, into `x`; `y` and
    //! `t` are spent. No instruction multiplies bytes: the even bytes
    //! are the low bytes of the products of the 16-bit lanes, the odd
    //! ones those of the lanes shifted down a byte
    def byte_products(x, y, t : Reg) {
        assume a = prog.a
        a |> sse(Sse.movdqa, t, x)
        a |> sse(Sse.pmullw, t, y)
        a |> pshift(Sse.psrlw, x, 8)
        a |> pshift(Sse.psrlw, y, 8)
        a |> sse(Sse.pmullw, x, y)
        a |> pshift(Sse.psllw, x, 8)
        a |> pshift(Sse.psllw, t, 8)
        a |> pshift(Sse.psrlw, t, 8)
        a |> sse(Sse.por, x, t)
    }

    //! `what` of the lanes of kind `k` in `a` and `b`, into `d`: integers
    //! wrap within their lane. Neither source is changed, but for a
    //! product of 8-bit lanes, which is made in `d` and the second
    //! scratch register and spends `t`
    def lane_binary(what : LaneDo; k : LaneKind; d, a, b, t : Reg) {
        if (k.fp) {
            let row = (what == LaneDo.add ? Sse.addps : (what == LaneDo.sub ? Sse.subps
                : (what == LaneDo.mul ? Sse.mulps : Sse.divps)))
            lane_op(row, d, a, b)
        } elif (what == LaneDo.bit_and || what == LaneDo.bit_or || what == LaneDo.bit_xor) {
            let row = (what == LaneDo.bit_and ? Sse.pand
                : (what == LaneDo.bit_or ? Sse.por : Sse.pxor))
            lane_op(row, d, a, b)
        } elif (what == LaneDo.add) {
            lane_op(k.bytes == 1 ? Sse.paddb : (k.bytes == 2 ? Sse.paddw : Sse.paddd), d, a, b)
        } elif (what == LaneDo.sub) {
            lane_op(k.bytes == 1 ? Sse.psubb : (k.bytes == 2 ? Sse.psubw : Sse.psubd), d, a, b)
        } elif (k.bytes == 4) {
            lane_op38(Sse38.pmulld, d, a, b)
        } elif (k.bytes == 2) {
            lane_op(Sse.pmullw, d, a, b)
        } else {
            if (b != x1) {
                prog.a |> sse(Sse.movaps, x1, b)
            }
            if (a != d) {
                prog.a |> sse(Sse.movaps, d, a)
            }
            byte_products(d, x1, t)
        }
    }

    //! the vector of small lanes in xmm0 goes back to `home`, the place
    //! of a variable of type `t` that an operator assigns to
    def small_back(home : Loc; t : TypeDeclPtr) {
        if (is_small3(t)) {
            let back = into_slot(Reg.xmm0, 128, 4)
            copy_bytes(home, back, t.sizeOf)
            release(back)
            return
        }
        let m = direct(home)
        if (m.bits == 128) {
            put(m.mem, Reg.xmm0, 128)
        } else {
            prog.a |> movd(m.bits == 64 ? Reg.rax : Reg.eax, Reg.xmm0)
            prog.a |> mov(sized(m.mem, m.bits), gp(m.bits, 0))
        }
    }

    //! `body` over the operands of the operator `expr` a step at a time,
    //! as `lanes_over` runs it, with the answer written where the
    //! operator wants it: it is the value of `expr`, or with `storing`
    //! it goes back to the left side, which is a place. `rest` are the
    //! operands after the left one, taken already
    def operator_lanes(expr : ExprOp2 const?; storing : bool; var rest : array<Lanes>; t : Reg;
                       splat : uint; step : int;
                       body : block<(ops : array<Lanes>; k : int; t : Reg) : Reg>) {
        let lt = expr.left._type
        if (!storing) {
            var ops <- [lane_operand(expr.left)]
            ops |> push_from(rest)
            lanes_over(expr, ops, t, splat, step, body)
            return
        }
        let target = take_loc(expr.left)
        if (is_ymm_value(target)) {
            lanes_into_home(expr, target, rest, t, splat, step, body)
            return
        }
        if (!is_place(target)) {
            fail("operator {expr.op} on an unsupported target", expr.at)
            return
        }
        let home = settled(target)
        var now = home
        now.slot = -1
        var ops : array<Lanes>
        ops |> reserve(length(rest) + 1)
        let wide = lt.isWideVectorType
        if (wide) {
            ops |> push(Lanes(l = now, placed = true))
        } elif (is_small3(lt)) {
            let three = small3_vector(now, lt.sizeOf)
            ops |> push(Lanes(l = three, at = three.mem, placed = true))
        } else {
            ops |> push(Lanes(l = direct(now)))
        }
        ops |> push_from(rest)
        at_step(wide ? step : 16) {
            ready_lanes(ops, 1, t, splat, wide)
            let tt = t == Reg.none ? t : stepped(t)
            if (wide) {
                lane_chunks(ops, now, lt.sizeOf, expr.at) $(o, k) {
                    return invoke(body, o, k, tt)
                }
            } else {
                let x = invoke(body, ops, 0, tt)
                if (x != Reg.xmm0) {
                    prog.a |> sse(Sse.movaps, Reg.xmm0, x)
                }
                small_back(home, lt)
            }
        }
        for (o in ops) {
            release(o.l)
        }
        release(home)
        done(expr)
    }

    //! an operator that assigns to a wide variable that lives in the ymm
    //! register of `target`: one step over the whole of it, and the
    //! answer goes back to that register
    def lanes_into_home(expr : ExprOp2 const?; target : Loc; var rest : array<Lanes>; t : Reg;
                        splat : uint; step : int;
                        body : block<(ops : array<Lanes>; k : int; t : Reg) : Reg>) {
        var ops <- [Lanes(l = target)]
        ops |> push_from(rest)
        at_step(step) {
            //! the body makes the answer in `x0`, which is the variable's own
            //! register: an operator that reads it there writes it there
            x0 = target.reg
            ready_lanes(ops, 1, t, splat, true)
            let x = lane_chunks(ops, Loc(), 32, expr.at) $(o, k) {
                return invoke(body, o, k, t == Reg.none ? t : stepped(t))
            }
            load_wide(target.reg, ymm_value(x))
        }
        for (o in rest) {
            release(o.l)
        }
        done(expr)
    }

    //! an operator on a wide vector or on a vector of 8-bit or 16-bit
    //! integers, worked a step at a time where the lanes have
    //! instructions for it: `+ - *` and the `/` of floats, `& | ^`, a
    //! shift by one count or of 32-bit lanes by a count each, a wide
    //! vector of 32-bit lanes times or over a scalar, and the forms of
    //! them that assign. False for an operator this does not lower, with
    //! nothing taken
    def lanes_op2(expr : ExprOp2 const?; row : Op2) : bool {
        let what = lane_do(string(expr.op), row)
        let lt = expr.left._type
        let rt = expr.right._type
        let storing = (row.what == Do2.assign || row.what == Do2.assign_multiply
            || row.what == Do2.assign_divide || row.what == Do2.assign_shift)
        let left_laned = is_laned(lt, storing)
        let right_laned = is_laned(rt)
        return false if (!left_laned && !right_laned)
        let vt = left_laned ? lt : rt
        let k = lane_kind(vt)
        return false if (!lanes_have(what, k) || (storing && !left_laned))
        let both = left_laned && right_laned && lt.baseType == rt.baseType
        if (what == LaneDo.shl || what == LaneDo.shr) {
            return left_laned && (both ? lanes_shift_each(expr, what, k)
                : lanes_shift(expr, what, k, storing))
        }
        let scalar = k.fp ? Type.tFloat : (k.signed ? Type.tInt : Type.tUInt)
        let scales = (k.bytes == 4 && vt.isWideVectorType && left_laned != right_laned
            && (what == LaneDo.mul || what == LaneDo.div)
            && value_base(left_laned ? rt : lt) == scalar)
        return false if (!both && !scales)
        let takes_temp = scales || (what == LaneDo.mul && k.bytes == 1)
        let t = takes_temp ? pool_reg(128, true) : Reg.none
        return false if (takes_temp && t == Reg.none)
        var rest <- [lane_operand(expr.right)]
        let step = vt.isWideVectorType ? wide_step(k.fp) : 16
        operator_lanes(expr, storing, rest, t, 0u, step) $(o, c, tt) {
            let a = left_laned ? lane_reg(o[0], c, x0) : tt
            let b = right_laned ? lane_reg(o[1], c, x1) : tt
            lane_binary(what, k, x0, a, b, tt)
            return x0
        }
        if (takes_temp) {
            release_reg(t)
        }
        return true
    }

    //! what a shift of 8-bit lanes needs beside the shift of 16-bit lanes
    //! it is done with: in every byte of `keep`, the bits of a byte the
    //! shift leaves its own; and in every byte of `sign`, when there is
    //! one, the bit the top of a byte is shifted down to. The count is
    //! `by`, or with no `constant` the one in eax
    def byte_shift_masks(keep, sign : Reg; left, constant : bool; by, step : int) {
        if (constant) {
            let kept = left ? (255 << by) & 255 : 255 >> by
            spread(keep, every(uint(kept) * 0x01010101u))
            both_halves(keep, step)
            if (sign != Reg.none) {
                spread(sign, every(uint(128 >> by) * 0x01010101u))
                both_halves(sign, step)
            }
            return
        }
        prog.a |> mov(Reg.ecx, Reg.eax)
        prog.a |> mov(Reg.eax, 255)
        prog.a |> shift(left ? Shift.shl : Shift.shr, Reg.eax, Reg.cl)
        lane_in_every(keep, 1)
        both_halves(keep, step)
        if (sign != Reg.none) {
            prog.a |> mov(Reg.eax, 128)
            prog.a |> shift(Shift.shr, Reg.eax, Reg.cl)
            lane_in_every(sign, 1)
            both_halves(sign, step)
        }
    }

    //! `v << n` and `v >> n` of a vector's integer lanes by one count,
    //! taken modulo the bits of a lane as the runtime's functions take
    //! it; a shift to the right carries the sign of a signed lane. Lanes
    //! of 8 bits have no shift of their own: they shift as 16-bit lanes,
    //! a mask clears the bits that came in from the next byte, and a
    //! signed shift to the right spreads the sign back from the bit the
    //! top of the byte went to
    def lanes_shift(expr : ExprOp2 const?; what : LaneDo; k : LaneKind; storing : bool) : bool {
        let rt = expr.right._type
        return false if (k.fp || scalar_bits(rt) == 0 || is_fp(rt) || lanes_of(rt) != 0)
        let vt = expr.left._type
        let left = what == LaneDo.shl
        let bytes = k.bytes == 1
        let carries_sign = !left && k.signed
        let constant = peek(expr.right).kind == LocKind.imm
        let step = vt.isWideVectorType ? wide_step(false) : 16
        let keep = bytes ? pool_reg(128, true) : Reg.none
        let sign = bytes && carries_sign ? pool_reg(128, true) : Reg.none
        let counter = constant ? Reg.none : pool_reg(128, true)
        if ((bytes && keep == Reg.none) || (bytes && carries_sign && sign == Reg.none)
                || (!constant && counter == Reg.none)) {
            for (r in fixed_array(keep, sign, counter)) {
                if (r != Reg.none) {
                    release_reg(r)
                }
            }
            return false
        }
        let count = take(expr.right)
        let lane_bits = 8 * k.bytes
        let by = int(count.imm) & (lane_bits - 1)
        if (!constant) {
            load_integer(count, false)
            prog.a |> alu(Alu.and, Reg.eax, lane_bits - 1)
            prog.a |> movd(counter, Reg.eax)
        }
        release(count)
        if (bytes) {
            byte_shift_masks(keep, sign, left, constant, by, step)
        }
        let row = (k.bytes == 4 ? (left ? Sse.pslld : (carries_sign ? Sse.psrad : Sse.psrld))
            : (left ? Sse.psllw : (carries_sign && !bytes ? Sse.psraw : Sse.psrlw)))
        var rest : array<Lanes>
        operator_lanes(expr, storing, rest, Reg.none, 0u, step) $(o, c, _t) {
            read_lanes(o[0], c, x0)
            if (constant) {
                prog.a |> pshift(row, x0, by)
            } else {
                prog.a |> sse(row, x0, counter)
            }
            if (bytes) {
                prog.a |> sse(Sse.pand, x0, stepped(keep))
            }
            if (bytes && carries_sign) {
                prog.a |> sse(Sse.pxor, x0, stepped(sign))
                prog.a |> sse(Sse.psubb, x0, stepped(sign))
            }
            return x0
        }
        for (r in fixed_array(keep, sign, counter)) {
            if (r != Reg.none) {
                release_reg(r)
            }
        }
        return true
    }

    //! `v << c` and `v >> c` of two wide vectors of 32-bit lanes, a lane
    //! at a time in the memory the result is written to, after the left
    //! side was copied there: a shift by cl takes its count modulo 32, as
    //! the runtime's functions take it
    def wide_shift_each(expr : ExprOp2 const?; what : LaneDo; k : LaneKind) {
        let t = expr.left._type
        let r = take_ref(expr.right)
        let l = take_ref(expr.left)
        if (!is_place(l) || !is_place(r)) {
            fail("operator {expr.op} on a wide vector with no place in memory", expr.at)
            return
        }
        prog.by_lanes ++
        let op = what == LaneDo.shl ? Shift.shl : (k.signed ? Shift.sar : Shift.shr)
        lanes_in_home(expr, l, r, Reg.rdx) {
            for (i in range(t.sizeOf / 4)) {
                prog.a |> mov(Reg.eax, dword_ptr(mem(Reg.rdx, 4 * i)))
                prog.a |> mov(Reg.ecx, dword_ptr(mem(ADDR, 4 * i)))
                prog.a |> shift(op, Reg.eax, Reg.cl)
                prog.a |> mov(dword_ptr(mem(Reg.rdx, 4 * i)), Reg.eax)
            }
        }
    }

    //! `v << c` and `v >> c` of 32-bit lanes with a count for every
    //! lane, each masked to 31 as the runtime's functions mask it: one
    //! instruction of AVX2 a step, and where the code is not built for
    //! that a wide vector a lane at a time. False for lanes of another
    //! width
    def lanes_shift_each(expr : ExprOp2 const?; what : LaneDo; k : LaneKind) : bool {
        return false if (k.fp || k.bytes != 4)
        if (!prog.features.avx2) {
            return false if (!expr.left._type.isWideVectorType)
            wide_shift_each(expr, what, k)
            return true
        }
        let t = pool_reg(128, true)
        return false if (t == Reg.none)
        let row = (what == LaneDo.shl ? Sse38.psllvd
            : (k.signed ? Sse38.psravd : Sse38.psrlvd))
        var rest <- [lane_operand(expr.right)]
        let step = expr.left._type.isWideVectorType ? wide_step(false) : 16
        operator_lanes(expr, false, rest, t, 31u, step) $(o, c, tt) {
            read_lanes(o[0], c, x0)
            read_lanes(o[1], c, x1)
            prog.a |> sse(Sse.pand, x1, tt)
            prog.a |> sse38(row, x0, x1)
            return x0
        }
        release_reg(t)
        return true
    }

    //! a vector of integer lanes with every lane negated, wrapping within
    //! the lane. False for a vector this does not lower
    def lanes_negate(expr : ExprOp1 const?) : bool {
        let t = expr.subexpr._type
        let k = lane_kind(t)
        return false if (!is_laned(t) || k.fp || !lanes_have(LaneDo.sub, k))
        var ops <- [lane_operand(expr.subexpr)]
        let step = t.isWideVectorType ? wide_step(false) : 16
        lanes_over(expr, ops, Reg.none, 0u, step) $(o, c, _t) {
            let v = lane_reg(o[0], c, x1)
            prog.a |> sse(Sse.pxor, x0, x0)
            lane_binary(LaneDo.sub, k, x0, x0, v, Reg.none)
            return x0
        }
        return true
    }
}
