options gen2
options indenting = 4

module _sweep_x64 shared public

require asm/asm_x64
require asm/asm_x64_vec
require daslib/enum_trait
require strings
require daslib/strings_boost

let private GP_IDX = fixed_array(0, 1, 3, 4, 5, 6, 7, 8, 12, 13, 15)
let private FEW_IDX = fixed_array(0, 2, 6, 9)
let private BITS = fixed_array(8, 16, 32, 64)

def hex(a : Asm) : string {
    return build_string() $(var w) {
        for (b in a.code) {
            w |> write(fmt(":02x", int(b)))
        }
    }
}

def private report(var a : Asm; text : string; blk : block<(text : string; code : string) : void>) {
    invoke(blk, text, hex(a))
    a.code |> clear()
}

def private size_text(bits : int) : string {
    return bits == 8 ? "byte ptr " : (bits == 16 ? "word ptr " : (bits == 32 ? "dword ptr "
        : (bits == 64 ? "qword ptr " : "")))
}

def private mem_text(m : Mem) : string {
    var parts : array<string>
    if (m.base != Reg.none) {
        parts |> push("{m.base}")
    }
    if (m.index != Reg.none) {
        parts |> push("{m.scale}*{m.index}")
    }
    var s = join(parts, " + ")
    if (empty(s)) {
        s = "{m.disp}"
    } elif (m.disp > 0) {
        s = "{s} + {m.disp}"
    } elif (m.disp < 0) {
        s = "{s} - {-m.disp}"
    }
    return "{size_text(m.bits)}[{s}]"
}

//! every addressing shape: plain bases with each displacement width,
//! base + scaled index, index alone, absolute
def private all_mems() : array<Mem> {
    let plain = fixed_array(Reg.rax, Reg.rcx, Reg.rsp, Reg.rbp, Reg.rsi, Reg.r8, Reg.r12,
                            Reg.r13, Reg.r15)
    var mems : array<Mem>
    mems |> reserve(9 * 8 + 5 * 6 * 4 * 3 + 3 * 3 + 1)
    for (base in plain) {
        for (disp in fixed_array(0, 8, -8, 127, -128, 128, -129, 74565)) {
            mems |> push(mem(base, disp))
        }
    }
    for (base in fixed_array(Reg.rax, Reg.rbp, Reg.rsp, Reg.r12, Reg.r13)) {
        for (index in fixed_array(Reg.rcx, Reg.rbp, Reg.r8, Reg.r12, Reg.r13, Reg.r15)) {
            for (scale in fixed_array(1, 2, 4, 8)) {
                for (disp in fixed_array(0, 16, 1000)) {
                    mems |> push(mem(base, index, scale, disp))
                }
            }
        }
    }
    for (index in fixed_array(Reg.rcx, Reg.r9, Reg.r13)) {
        for (scale in fixed_array(2, 4, 8)) {
            mems |> push(Mem(index = index, scale = scale, disp = 64))
        }
    }
    mems |> push(Mem(disp = 4096))
    return <- mems
}

def private few_mems() : array<Mem> {
    return <- [mem(Reg.rax), mem(Reg.rsp, 8), mem(Reg.rbp, -8), mem(Reg.r13), mem(Reg.r12, 1000),
        mem(Reg.rsi, Reg.rcx, 4, 16), mem(Reg.r8, Reg.r15, 8), Mem(disp = 4096)]
}

def private imms_of(bits : int) : array<int> {
    return <- [1, -1, 127, -128] if (bits == 8)
    return <- [1, -1, 127, -128, 128, 1000, -1000] if (bits == 16)
    return <- [1, -1, 127, -128, 128, 1000, -1000, 74565, -74565]
}

def private sweep_alu(var a : Asm; mems : array<Mem>; few : array<Mem>;
                      blk : block<(text : string; code : string) : void>) {
    for (op in each(Alu.add)) {
        for (bits in BITS) {
            for (di in GP_IDX) {
                let dst = gp(bits, di)
                for (si in GP_IDX) {
                    let src = gp(bits, si)
                    a |> alu(op, dst, src)
                    report(a, "{op} {dst}, {src}", blk)
                }
                for (imm in imms_of(bits)) {
                    a |> alu(op, dst, imm)
                    report(a, "{op} {dst}, {imm}", blk)
                }
            }
            for (ri in FEW_IDX) {
                let r = gp(bits, ri)
                for (m in few) {
                    a |> alu(op, r, m)
                    report(a, "{op} {r}, {mem_text(sized(m, bits))}", blk)
                    a |> alu(op, m, r)
                    report(a, "{op} {mem_text(sized(m, bits))}, {r}", blk)
                }
            }
            for (m in few) {
                for (imm in imms_of(bits)) {
                    a |> alu(op, sized(m, bits), imm)
                    report(a, "{op} {mem_text(sized(m, bits))}, {imm}", blk)
                }
            }
        }
    }
    for (bits in BITS) {
        for (ri in GP_IDX) {
            let r = gp(bits, ri)
            for (m in mems) {
                a |> alu(Alu.add, r, m)
                report(a, "add {r}, {mem_text(sized(m, bits))}", blk)
                a |> alu(Alu.cmp, m, r)
                report(a, "cmp {mem_text(sized(m, bits))}, {r}", blk)
            }
        }
    }
}

def private sweep_mov(var a : Asm; mems : array<Mem>;
                      blk : block<(text : string; code : string) : void>) {
    for (bits in BITS) {
        for (di in GP_IDX) {
            let dst = gp(bits, di)
            for (si in GP_IDX) {
                let src = gp(bits, si)
                a |> mov(dst, src)
                report(a, "mov {dst}, {src}", blk)
                a |> test(dst, src)
                report(a, "test {dst}, {src}", blk)
            }
            for (imm in imms_of(bits)) {
                a |> mov(dst, imm)
                report(a, "mov {dst}, {imm}", blk)
                a |> test(dst, imm)
                report(a, "test {dst}, {imm}", blk)
            }
        }
        for (ri in FEW_IDX) {
            let r = gp(bits, ri)
            for (m in mems) {
                a |> mov(r, m)
                report(a, "mov {r}, {mem_text(sized(m, bits))}", blk)
                a |> mov(m, r)
                report(a, "mov {mem_text(sized(m, bits))}, {r}", blk)
                if (bits != 8) {
                    a |> lea(r, m)
                    report(a, "lea {r}, {mem_text(m)}", blk)
                }
            }
        }
        for (m in mems) {
            for (imm in imms_of(bits)) {
                a |> mov(sized(m, bits), imm)
                report(a, "mov {mem_text(sized(m, bits))}, {imm}", blk)
            }
        }
    }
    for (di in GP_IDX) {
        let dst = gp(64, di)
        for (
             imm in fixed_array(2147483647l, 2147483648l, -2147483648l, -2147483649l,
                                81985529216486895l)) {
            a |> mov(dst, imm)
            report(a, "mov {dst}, {imm}", blk)
        }
    }
}

def private sweep_mul_shift(var a : Asm; few : array<Mem>;
                            blk : block<(text : string; code : string) : void>) {
    for (bits in BITS) {
        for (di in GP_IDX) {
            let dst = gp(bits, di)
            for (op in each(Unary.neg)) {
                a |> unary(op, dst)
                report(a, "{op} {dst}", blk)
            }
            for (op in each(Shift.shl)) {
                for (imm in fixed_array(1, 5, 31)) {
                    a |> shift(op, dst, imm)
                    report(a, "{op} {dst}, {imm}", blk)
                }
                a |> shift(op, dst, Reg.cl)
                report(a, "{op} {dst}, cl", blk)
            }
            if (bits != 8) {
                for (si in GP_IDX) {
                    let src = gp(bits, si)
                    a |> imul(dst, src)
                    report(a, "imul {dst}, {src}", blk)
                    for (imm in fixed_array(5, -5, 1000)) {
                        a |> imul(dst, src, imm)
                        report(a, "imul {dst}, {src}, {imm}", blk)
                    }
                }
                for (m in few) {
                    a |> imul(dst, m)
                    report(a, "imul {dst}, {mem_text(sized(m, bits))}", blk)
                }
            }
        }
        for (m in few) {
            for (op in each(Unary.neg)) {
                a |> unary(op, sized(m, bits))
                report(a, "{op} {mem_text(sized(m, bits))}", blk)
            }
        }
    }
}

def private sweep_widen(var a : Asm; few : array<Mem>;
                        blk : block<(text : string; code : string) : void>) {
    for (src_bits in fixed_array(8, 16)) {
        for (dst_bits in fixed_array(16, 32, 64)) {
            if (dst_bits > src_bits) {
                for (di in GP_IDX) {
                    let dst = gp(dst_bits, di)
                    for (si in GP_IDX) {
                        let src = gp(src_bits, si)
                        a |> movzx(dst, src)
                        report(a, "movzx {dst}, {src}", blk)
                        a |> movsx(dst, src)
                        report(a, "movsx {dst}, {src}", blk)
                    }
                    for (m in few) {
                        a |> movzx(dst, sized(m, src_bits))
                        report(a, "movzx {dst}, {mem_text(sized(m, src_bits))}", blk)
                        a |> movsx(dst, sized(m, src_bits))
                        report(a, "movsx {dst}, {mem_text(sized(m, src_bits))}", blk)
                    }
                }
            }
        }
    }
    for (di in GP_IDX) {
        let dst = gp(64, di)
        for (si in GP_IDX) {
            a |> movsxd(dst, gp(32, si))
            report(a, "movsxd {dst}, {gp(32, si)}", blk)
        }
        for (m in few) {
            a |> movsxd(dst, m)
            report(a, "movsxd {dst}, {mem_text(sized(m, 32))}", blk)
        }
    }
}

def private sweep_cond(var a : Asm; few : array<Mem>;
                       blk : block<(text : string; code : string) : void>) {
    for (cond in each(Cond.e)) {
        for (di in GP_IDX) {
            a |> setcc(cond, gp(8, di))
            report(a, "set{cond} {gp(8, di)}", blk)
        }
        for (bits in fixed_array(16, 32, 64)) {
            for (di in FEW_IDX) {
                let dst = gp(bits, di)
                for (si in GP_IDX) {
                    a |> cmov(cond, dst, gp(bits, si))
                    report(a, "cmov{cond} {dst}, {gp(bits, si)}", blk)
                }
                for (m in few) {
                    a |> cmov(cond, dst, m)
                    report(a, "cmov{cond} {dst}, {mem_text(sized(m, bits))}", blk)
                }
            }
        }
    }
}

def private sweep_misc(var a : Asm; blk : block<(text : string; code : string) : void>) {
    for (i in range(16)) {
        let r = gp(64, i)
        a |> push(r)
        report(a, "push {r}", blk)
        a |> pop(r)
        report(a, "pop {r}", blk)
        a |> call(r)
        report(a, "call {r}", blk)
        a |> jmp(r)
        report(a, "jmp {r}", blk)
    }
    a |> ret()
    report(a, "ret", blk)
    a |> nop()
    report(a, "nop", blk)
    a |> int3()
    report(a, "int3", blk)
    a |> cdq()
    report(a, "cdq", blk)
    a |> cqo()
    report(a, "cqo", blk)
}

def private sweep_sse(var a : Asm; mems : array<Mem>; // nolint:STYLE037 one arm per operand form
                      blk : block<(text : string; code : string) : void>) {
    for (op in each(Sse.movss)) {
        let from_gp = op == Sse.cvtsi2ss || op == Sse.cvtsi2sd
        let to_gp = op == Sse.cvttss2si || op == Sse.cvttsd2si
        continue if (op == Sse.movmskps || op == Sse.pmovmskb)
        for (di in GP_IDX) {
            for (si in GP_IDX) {
                for (bits in fixed_array(32, 64)) {
                    let dst = to_gp ? gp(bits, di) : xmm(di)
                    let src = from_gp ? gp(bits, si) : xmm(si)
                    if ((bits == 32 || from_gp || to_gp) && op != Sse.movlps) {
                        a |> sse(op, dst, src)
                        report(a, "{op} {dst}, {src}", blk)
                    }
                }
            }
        }
        if (!from_gp) {
            for (di in FEW_IDX) {
                for (bits in fixed_array(32, 64)) {
                    if (bits == 32 || to_gp) {
                        let dst = to_gp ? gp(bits, di) : xmm(di)
                        for (m in mems) {
                            a |> sse(op, dst, m)
                            report(a, "{op} {dst}, {mem_text(m)}", blk)
                        }
                    }
                }
            }
        }
        if ((uint(op) >> 16u) != 0u) {
            for (si in FEW_IDX) {
                for (m in mems) {
                    a |> sse_store(op, m, xmm(si))
                    report(a, "{op} {mem_text(m)}, {xmm(si)}", blk)
                }
            }
        }
    }
    for (di in GP_IDX) {
        for (si in GP_IDX) {
            for (imm in fixed_array(0, 0x55, 0xe4, 0xff)) {
                a |> shufps(xmm(di), xmm(si), imm)
                report(a, "shufps {xmm(di)}, {xmm(si)}, {imm}", blk)
                a |> pshufd(xmm(di), xmm(si), imm)
                report(a, "pshufd {xmm(di)}, {xmm(si)}, {imm}", blk)
            }
            a |> sse(Sse.movmskps, gp(32, di), xmm(si))
            report(a, "movmskps {gp(32, di)}, {xmm(si)}", blk)
            a |> sse(Sse.pmovmskb, gp(32, di), xmm(si))
            report(a, "pmovmskb {gp(32, di)}, {xmm(si)}", blk)
        }
        for (op in fixed_array(Sse.pslld, Sse.psrld, Sse.psrad, Sse.psllw, Sse.psrlw, Sse.psraw)) {
            for (imm in fixed_array(0, 1, 16, 31)) {
                a |> pshift(op, xmm(di), imm)
                report(a, "{op} {xmm(di)}, {imm}", blk)
            }
        }
    }
    for (xi in GP_IDX) {
        for (gi in GP_IDX) {
            a |> movd(xmm(xi), gp(32, gi))
            report(a, "movd {xmm(xi)}, {gp(32, gi)}", blk)
            a |> movd(gp(32, gi), xmm(xi))
            report(a, "movd {gp(32, gi)}, {xmm(xi)}", blk)
            a |> movd(xmm(xi), gp(64, gi))
            report(a, "movq {xmm(xi)}, {gp(64, gi)}", blk)
            a |> movd(gp(64, gi), xmm(xi))
            report(a, "movq {gp(64, gi)}, {xmm(xi)}", blk)
        }
    }
}

def private sweep_count_and_hint(var a : Asm; mems : array<Mem>;
                                 blk : block<(text : string; code : string) : void>) {
    for (bits in fixed_array(32, 64)) {
        for (di in GP_IDX) {
            for (si in GP_IDX) {
                a |> popcnt(gp(bits, di), gp(bits, si))
                report(a, "popcnt {gp(bits, di)}, {gp(bits, si)}", blk)
                a |> tzcnt(gp(bits, di), gp(bits, si))
                report(a, "tzcnt {gp(bits, di)}, {gp(bits, si)}", blk)
                a |> lzcnt(gp(bits, di), gp(bits, si))
                report(a, "lzcnt {gp(bits, di)}, {gp(bits, si)}", blk)
            }
        }
    }
    for (m in mems) {
        a |> prefetcht0(m)
        report(a, "prefetcht0 {mem_text(sized(m, 8))}", blk)
    }
}

def private sweep_sse_rows(var a : Asm; blk : block<(text : string; code : string) : void>) {
    for (di in GP_IDX) {
        for (si in GP_IDX) {
            for (op in each(Sse38.pshufb)) {
                continue if (is_vex_only(op))
                a |> sse38(op, xmm(di), xmm(si))
                report(a, "{op} {xmm(di)}, {xmm(si)}", blk)
            }
            for (imm in fixed_array(0, 1, 2, 4)) {
                a |> cmppd(xmm(di), xmm(si), imm)
                report(a, "cmppd {xmm(di)}, {xmm(si)}, {imm}", blk)
            }
            for (imm in fixed_array(0, 0x1b)) {
                a |> pshuflw(xmm(di), xmm(si), imm)
                report(a, "pshuflw {xmm(di)}, {xmm(si)}, {imm}", blk)
            }
            for (imm in fixed_array(0, 1, 2, 3, 8, 9)) {
                a |> roundps(xmm(di), xmm(si), imm)
                report(a, "roundps {xmm(di)}, {xmm(si)}, {imm}", blk)
                a |> roundsd(xmm(di), xmm(si), imm)
                report(a, "roundsd {xmm(di)}, {xmm(si)}, {imm}", blk)
            }
        }
    }
}

//! the inserts of one lane of `width` bits: `pinsr` from a general
//! register and from memory, and `insertps`
def private sweep_inserts(var a : Asm; mems : array<Mem>;
                          blk : block<(text : string; code : string) : void>) {
    for (di in GP_IDX) {
        let d = xmm(di)
        let into = a.vex ? "{d}, {d}" : "{d}"
        let v = a.vex ? "v" : ""
        for (bits, letter in fixed_array(8, 16, 32, 64), fixed_array("b", "w", "d", "q")) {
            let last = 128 / bits - 1
            for (si in GP_IDX) {
                a |> pinsr(d, gp(32, si), bits, last)
                report(a, "{v}pinsr{letter} {into}, {gp(bits == 64 ? 64 : 32, si)}, {last}", blk)
            }
            for (m in mems) {
                a |> pinsr(d, m, bits, last)
                report(a, "{v}pinsr{letter} {into}, {mem_text(sized(m, bits))}, {last}", blk)
            }
        }
        for (si in GP_IDX) {
            a |> insertps(d, xmm(si), 3, 2)
            report(a, "{v}insertps {into}, {xmm(si)}, {(2 << 6) | (3 << 4)}", blk)
        }
        for (m in mems) {
            a |> insertps(d, m, 1)
            report(a, "{v}insertps {into}, {mem_text(sized(m, 32))}, {1 << 4}", blk)
        }
    }
}

//! how many bits a row that widens lanes reads to fill a register of
//! `width` bits; 0 for a row that reads a whole register
def private widened_bits(op : Sse38; width : int) : int {
    return width / 4 if (op == Sse38.pmovsxbd || op == Sse38.pmovzxbd)
    return (op == Sse38.pmovsxbw || op == Sse38.pmovzxbw || op == Sse38.pmovsxwd
        || op == Sse38.pmovzxwd) ? width / 2 : 0
}

//! the text of `op dst, src` in the VEX encoding: its destination is
//! named twice where the instruction reads it
def private vex_text(name : string; reads_dst : bool; dst, src : string) : string =>
    reads_dst ? "v{name} {dst}, {dst}, {src}" : "v{name} {dst}, {src}"

//! true for a sum or a product of every float lane: its sources are
//! never exchanged
def private keeps_order(op : Sse) : bool =>
    op == Sse.addps || op == Sse.mulps

let private LANE_SHIFTS = fixed_array(Sse.pslld, Sse.psrld, Sse.psrad, Sse.psllw, Sse.psrlw,
                                      Sse.psraw)

//! true for a row that shifts lanes by a count in an xmm register,
//! whatever the width of the lanes' register
def private shifts_by_register(op : Sse) : bool => LANE_SHIFTS |> has_value(op)

//! true for an `Sse` row that has a 256-bit form
def private has_wide_form(op : Sse) : bool {
    let prefix = (uint(op) >> 8u) & 0xff
    return op == Sse.movdqu || op == Sse.cvttps2dq if (prefix == 0xf3)
    return (prefix != 0xf2 && op != Sse.movlps && op != Sse.ucomiss && op != Sse.ucomisd
        && !shifts_by_register(op))
}

def private sweep_vex_rows(var a : Asm; mems : array<Mem>; // nolint:STYLE037,STYLE038 arm per form
                           blk : block<(text : string; code : string) : void>) {
    for (op in each(Sse.movss)) {
        let from_gp = op == Sse.cvtsi2ss || op == Sse.cvtsi2sd
        let to_gp = (op == Sse.cvttss2si || op == Sse.cvttsd2si || op == Sse.movmskps
            || op == Sse.pmovmskb)
        let widths = has_wide_form(op) ? fixed_array(128, 256) : fixed_array(128, 128)
        for (width, round in widths, count()) {
            continue if (round == 1 && width == 128)
            for (di in GP_IDX) {
                for (si in GP_IDX) {
                    for (bits in fixed_array(32, 64)) {
                        let narrow = !to_gp || op == Sse.movmskps || op == Sse.pmovmskb
                        continue if ((bits == 64 && !from_gp && narrow) || op == Sse.movlps)
                        let dst = to_gp ? gp(bits, di) : vec_of(xmm(di), width)
                        let src = from_gp ? gp(bits, si) : vec_of(xmm(si), width)
                        a |> sse(op, dst, src)
                        //! llvm-mc exchanges the sources of a float sum or product
                        //! for the short prefix, which answers the other NaN of
                        //! two; the long prefix is asked for by name
                        let kept = keeps_order(op) && si > 7 && di < 8 ? "\{vex3\} " : ""
                        report(a, kept + vex_text("{op}", takes_first(op, false), "{dst}", "{src}"),
                               blk)
                    }
                }
            }
            continue if (from_gp || op == Sse.movmskps || op == Sse.pmovmskb)
            for (di in FEW_IDX) {
                let dst = to_gp ? gp(32, di) : vec_of(xmm(di), width)
                for (m in mems) {
                    a |> sse(op, dst, m)
                    report(a, vex_text("{op}", takes_first(op, true), "{dst}", mem_text(m)), blk)
                }
            }
            continue if ((uint(op) >> 16u) == 0u)
            for (si in FEW_IDX) {
                for (m in mems) {
                    a |> sse_store(op, m, vec_of(xmm(si), width))
                    report(a, "v{op} {mem_text(m)}, {vec_of(xmm(si), width)}", blk)
                }
            }
        }
    }
    for (width in fixed_array(128, 256)) {
        for (di in GP_IDX) {
            let d = vec_of(xmm(di), width)
            for (si in GP_IDX) {
                let s = vec_of(xmm(si), width)
                for (op in LANE_SHIFTS) {
                    a |> sse(op, d, xmm(si))
                    report(a, "v{op} {d}, {d}, {xmm(si)}", blk)
                }
                for (imm in fixed_array(0, 0x55, 0xe4, 0xff)) {
                    a |> shufps(d, s, imm)
                    report(a, "vshufps {d}, {d}, {s}, {imm}", blk)
                    a |> pshufd(d, s, imm)
                    report(a, "vpshufd {d}, {s}, {imm}", blk)
                    a |> pshuflw(d, s, imm)
                    report(a, "vpshuflw {d}, {s}, {imm}", blk)
                }
                for (op in each(Sse38.pshufb)) {
                    let from = widened_bits(op, width) != 0 ? xmm(si) : s
                    a |> sse38(op, d, from)
                    report(a, vex_text("{op}", takes_first(2u, 0x66, uint(op), false), "{d}",
                                       "{from}"), blk)
                }
                for (imm in fixed_array(0, 1, 2, 4)) {
                    a |> cmpps(d, s, imm)
                    report(a, "vcmpps {d}, {d}, {s}, {imm}", blk)
                    a |> cmppd(d, s, imm)
                    report(a, "vcmppd {d}, {d}, {s}, {imm}", blk)
                }
                for (imm in fixed_array(0, 1, 2, 3, 8, 9)) {
                    a |> roundps(d, s, imm)
                    report(a, "vroundps {d}, {s}, {imm}", blk)
                }
            }
            for (op in LANE_SHIFTS) {
                for (imm in fixed_array(0, 1, 16, 31)) {
                    a |> pshift(op, d, imm)
                    report(a, "v{op} {d}, {d}, {imm}", blk)
                }
            }
        }
    }
    for (xi in GP_IDX) {
        for (gi in GP_IDX) {
            for (imm in fixed_array(0, 1, 2, 3, 8, 9)) {
                a |> roundsd(xmm(xi), xmm(gi), imm)
                report(a, "vroundsd {xmm(xi)}, {xmm(xi)}, {xmm(gi)}, {imm}", blk)
            }
            a |> movd(xmm(xi), gp(32, gi))
            report(a, "vmovd {xmm(xi)}, {gp(32, gi)}", blk)
            a |> movd(gp(32, gi), xmm(xi))
            report(a, "vmovd {gp(32, gi)}, {xmm(xi)}", blk)
            a |> movd(xmm(xi), gp(64, gi))
            report(a, "vmovq {xmm(xi)}, {gp(64, gi)}", blk)
            a |> movd(gp(64, gi), xmm(xi))
            report(a, "vmovq {gp(64, gi)}, {xmm(xi)}", blk)
        }
    }
    for (di in FEW_IDX) {
        for (m in mems) {
            for (op in each(Sse38.pshufb)) {
                for (width in fixed_array(128, 256)) {
                    let d = vec_of(xmm(di), width)
                    a |> sse38(op, d, m)
                    let bits = widened_bits(op, width)
                    let from = bits == 128 ? "xmmword ptr {mem_text(m)}" : mem_text(sized(m, bits))
                    report(a, vex_text("{op}", takes_first(2u, 0x66, uint(op), true), "{d}", from),
                           blk)
                }
            }
        }
    }
    for (yi in GP_IDX) {
        for (xi in GP_IDX) {
            for (imm in fixed_array(0, 0xd8)) {
                a |> vpermq(ymm(yi), ymm(xi), imm)
                report(a, "vpermq {ymm(yi)}, {ymm(xi)}, {imm}", blk)
            }
            for (imm in fixed_array(0, 1)) {
                a |> vinsertf128(ymm(yi), xmm(xi), imm)
                report(a, "vinsertf128 {ymm(yi)}, {ymm(yi)}, {xmm(xi)}, {imm}", blk)
                a |> vinsertf128(ymm(yi), ymm(xi), xmm(yi), imm)
                report(a, "vinsertf128 {ymm(yi)}, {ymm(xi)}, {xmm(yi)}, {imm}", blk)
                a |> vextractf128(xmm(xi), ymm(yi), imm)
                report(a, "vextractf128 {xmm(xi)}, {ymm(yi)}, {imm}", blk)
            }
        }
    }
    sweep_three_operands(a, mems, blk)
    for (di in GP_IDX) {
        for (si in GP_IDX) {
            for (floats in fixed_array(xmm(di), ymm(di))) {
                a |> vcvtph2ps(floats, xmm(si))
                report(a, "vcvtph2ps {floats}, {xmm(si)}", blk)
                for (imm in fixed_array(0, 3)) {
                    a |> vcvtps2ph(xmm(si), floats, imm)
                    report(a, "vcvtps2ph {xmm(si)}, {floats}, {imm}", blk)
                }
            }
        }
    }
    a |> vzeroupper()
    report(a, "vzeroupper", blk)
}

//! the VEX forms that name three operands: a destination and two
//! sources, the second a register or memory
def private sweep_three_operands(var a : Asm; mems : array<Mem>; // nolint:STYLE037 arm per form
                                 blk : block<(text : string; code : string) : void>) {
    for (op in each(Sse.movss)) {
        let prefix = (uint(op) >> 8u) & 0xff
        let moves = op == Sse.movss || op == Sse.movsd || op == Sse.movlps
        continue if (!takes_first(op, false) || moves || shifts_by_register(op)
                     || op == Sse.cvtsi2ss || op == Sse.cvtsi2sd)
        let widths = has_wide_form(op) ? fixed_array(128, 256) : fixed_array(128, 128)
        for (width, round in widths, count()) {
            continue if (round == 1 && width == 128)
            for (di in FEW_IDX) {
                let d = vec_of(xmm(di), width)
                for (fi in FEW_IDX) {
                    let f = vec_of(xmm(fi), width)
                    for (si in FEW_IDX) {
                        let src = vec_of(xmm(si), width)
                        a |> sse(op, d, f, src)
                        let every_lane = prefix == 0u || prefix == 0x66
                        let long_prefix = every_lane && keeps_order(op) && si > 7 && fi < 8
                        let kept = long_prefix ? "\{vex3\} " : ""
                        report(a, "{kept}v{op} {d}, {f}, {src}", blk)
                    }
                    for (m in mems) {
                        a |> sse(op, d, f, m)
                        report(a, "v{op} {d}, {f}, {mem_text(m)}", blk)
                    }
                }
            }
        }
    }
    for (width in fixed_array(128, 256)) {
        for (di in FEW_IDX) {
            let d = vec_of(xmm(di), width)
            for (fi in FEW_IDX) {
                let f = vec_of(xmm(fi), width)
                for (si in FEW_IDX) {
                    let src = vec_of(xmm(si), width)
                    for (op in each(Fma.madd213ps)) {
                        let lanes = op != Fma.madd213ss
                        continue if (!lanes && width == 256)
                        let stem = (op == Fma.nmadd231ps ? "vfnmadd231"
                            : (op == Fma.madd231ps ? "vfmadd231" : "vfmadd213"))
                        for (doubles in fixed_array(false, true)) {
                            a |> fma(op, d, f, src, doubles)
                            let row = "{stem}{lanes ? "p" : "s"}{doubles ? "d" : "s"}"
                            report(a, "{row} {d}, {f}, {src}", blk)
                        }
                    }
                    for (op in each(Sse38.pshufb)) {
                        continue if (!takes_first(2u, 0x66, uint(op), false))
                        a |> sse38(op, d, f, src)
                        report(a, "v{op} {d}, {f}, {src}", blk)
                    }
                }
                for (m in mems) {
                    a |> fma(Fma.madd231ps, d, f, m)
                    report(a, "vfmadd231ps {d}, {f}, {mem_text(m)}", blk)
                }
            }
        }
    }
}

//! every label-free form the assembler has, as Intel-syntax text and
//! the bytes it assembled
def sweep_x64(blk : block<(text : string; code : string) : void>) {
    var a : Asm
    let mems <- all_mems()
    let few <- few_mems()
    sweep_alu(a, mems, few, blk)
    sweep_mov(a, mems, blk)
    sweep_mul_shift(a, few, blk)
    sweep_widen(a, few, blk)
    sweep_cond(a, few, blk)
    sweep_misc(a, blk)
    sweep_sse(a, mems, blk)
    sweep_count_and_hint(a, mems, blk)
    sweep_sse_rows(a, blk)
    sweep_inserts(a, few, blk)
    a.vex = true
    sweep_vex_rows(a, few, blk)
    sweep_inserts(a, few, blk)
}
