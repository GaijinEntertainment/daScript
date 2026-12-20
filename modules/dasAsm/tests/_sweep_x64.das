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
            a |> pmulld(xmm(di), xmm(si))
            report(a, "pmulld {xmm(di)}, {xmm(si)}", blk)
            a |> sse(Sse.movmskps, gp(32, di), xmm(si))
            report(a, "movmskps {gp(32, di)}, {xmm(si)}", blk)
            a |> sse(Sse.pmovmskb, gp(32, di), xmm(si))
            report(a, "pmovmskb {gp(32, di)}, {xmm(si)}", blk)
        }
        for (op in fixed_array(Sse.pslld, Sse.psrld, Sse.psrad)) {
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
                a |> sse38(op, xmm(di), xmm(si))
                report(a, "{op} {xmm(di)}, {xmm(si)}", blk)
            }
            for (imm in fixed_array(0, 1, 2, 4)) {
                a |> cmppd(xmm(di), xmm(si), imm)
                report(a, "cmppd {xmm(di)}, {xmm(si)}, {imm}", blk)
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
}
