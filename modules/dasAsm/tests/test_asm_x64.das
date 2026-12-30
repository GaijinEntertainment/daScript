options gen2
options indenting = 4

require dastest/testing_boost public
require asm/asm_x64
require asm/asm_x64_vec
require _sweep_x64
require jit
require daslib/rtti
require strings

var g_x = 40
var g_y = 2
var g_fx = 1.5
var g_fy = 2.25

//! the register a function's arguments arrive in: the second argument
//! of the host's C convention
let ARGUMENTS = host_is_win64() ? Reg.rdx : Reg.rsi

//! the stubs below get their bodies from the tests. A JIT
//! leaves them alone, so a call of one always goes through the
//! function's record, where the test installs the code
[export, sideeffects, no_jit, unused_argument(a, b)]
def native_add(a, b : int) : int => 0

[export, sideeffects, no_jit, unused_argument(n)]
def native_sum_below(n : int) : int => 0

[export, sideeffects, no_jit, unused_argument(a, b)]
def native_fadd(a, b : float) : float => 0.

[export, sideeffects, no_jit, unused_argument(a, b)]
def native_data(a, b : int) : int => 0

[export, sideeffects, no_jit, unused_argument(a)]
def native_bit_counts(a : int) : int => 0

[test(description = "an assembled function installed as a das function's body returns the sum of its two int arguments")]
def test_native_add(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var a : Asm
    a |> mov(Reg.eax, mem(ARGUMENTS))
    a |> alu(Alu.add, Reg.eax, mem(ARGUMENTS, 16))
    a |> movd(Reg.xmm0, Reg.eax)
    a |> ret()
    let code = make_native(a, this_context())
    unsafe(instrument_jit(code.code, @@native_add, get_line_info(), this_context()))
    t |> equal(native_add(g_x, g_y), 42)
    t |> equal(native_add(-7, g_y), -5)
    unsafe(remove_jit(@@native_add))
    t |> equal(native_add(g_x, g_y), 0)
}

[test(description = "a loop built of labels, a backward jump and a forward conditional jump sums the integers below n")]
def test_native_loop(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var a : Asm
    let top = new_label(a)
    let done = new_label(a)
    a |> mov(Reg.ecx, mem(ARGUMENTS))
    a |> alu(Alu.xor, Reg.eax, Reg.eax)
    a |> alu(Alu.xor, Reg.edx, Reg.edx)
    a |> bind(top)
    a |> alu(Alu.cmp, Reg.edx, Reg.ecx)
    a |> jcc(Cond.ge, done)
    a |> alu(Alu.add, Reg.eax, Reg.edx)
    a |> unary(Unary.inc, Reg.edx)
    a |> jmp(top)
    a |> bind(done)
    a |> movd(Reg.xmm0, Reg.eax)
    a |> ret()
    let code = make_native(a, this_context())
    unsafe(instrument_jit(code.code, @@native_sum_below, get_line_info(), this_context()))
    t |> equal(native_sum_below(g_x), 780)
    t |> equal(native_sum_below(0), 0)
    unsafe(remove_jit(@@native_sum_below))
}

[test(description = "an assembled scalar SSE function returns the sum of its two float arguments")]
def test_native_fadd(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var a : Asm
    a |> sse(Sse.movss, Reg.xmm0, mem(ARGUMENTS))
    a |> sse(Sse.addss, Reg.xmm0, mem(ARGUMENTS, 16))
    a |> ret()
    let code = make_native(a, this_context())
    unsafe(instrument_jit(code.code, @@native_fadd, get_line_info(), this_context()))
    t |> equal(native_fadd(g_fx, g_fy), 3.75)
    unsafe(remove_jit(@@native_fadd))
}

[test(description = "cpu_supports answers for LZCNT and BMI1 what the CPU does with the two instructions, on an operand of one, where every result is defined: lzcnt gives 31 where bsr gives 0, and tzcnt sets the zero flag where bsf clears it")]
def test_bit_count_features_are_the_cpus(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var a : Asm
    a |> mov(Reg.ecx, mem(ARGUMENTS))
    a |> lzcnt(Reg.eax, Reg.ecx)
    a |> alu(Alu.add, Reg.eax, Reg.eax)
    a |> tzcnt(Reg.edx, Reg.ecx)
    a |> setcc(Cond.e, Reg.dl)
    a |> alu(Alu.add, Reg.eax, Reg.edx)
    a |> movd(Reg.xmm0, Reg.eax)
    a |> ret()
    let code = make_native(a, this_context())
    unsafe(instrument_jit(code.code, @@native_bit_counts, get_line_info(), this_context()))
    let got = native_bit_counts(1)
    unsafe(remove_jit(@@native_bit_counts))
    t |> equal(got / 2 == 31, cpu_supports("lzcnt"), "lzcnt of one gave {got / 2}")
    t |> equal(got % 2 == 1, cpu_supports("bmi"), "tzcnt of one left the zero flag at {got % 2}")
}

[test(description = "code reads and writes the data area after its pages by labels: a store and an add of an immediate, an operand off a label, a word holding a label's address, a call through memory - and the data stays writable")]
def test_native_data_area(t : T?) {
    if (!host_is_x64()) {
        t |> skip("needs an x86-64 host")
        return
    }
    var a : Asm
    let cell = new_label(a)
    let cell_address = new_label(a)
    let helper_address = new_label(a)
    let helper = new_label(a)
    a |> mov(dword_ptr(mem(cell)), 5)
    a |> alu(Alu.add, dword_ptr(mem(cell)), 2)
    a |> alu(Alu.add, dword_ptr(mem(cell)), 1000)
    a |> mov(Reg.eax, mem(ARGUMENTS))
    a |> alu(Alu.add, Reg.eax, dword_ptr(mem(cell)))
    a |> alu(Alu.add, Reg.eax, dword_ptr(mem(cell, 4)))
    a |> mov(Reg.rcx, mem(cell_address))
    a |> alu(Alu.add, Reg.eax, dword_ptr(mem(Reg.rcx, 4)))
    a |> alu(Alu.sub, Reg.rsp, 8)
    a |> call(mem(helper_address))
    a |> alu(Alu.add, Reg.rsp, 8)
    a |> movd(Reg.xmm0, Reg.eax)
    a |> ret()
    a |> bind(helper)
    a |> alu(Alu.add, Reg.eax, 20000)
    a |> ret()
    let text = length(a.code)
    a |> align(PAGE_BYTES, false)
    a |> bind(cell)
    a |> dd(0u)
    a |> dd(100u)
    a |> bind(cell_address)
    a |> dq_address(cell)
    a |> bind(helper_address)
    a |> dq_address(helper)
    let code = make_native(a, this_context(), text)
    unsafe(instrument_jit(code.code, @@native_data, get_line_info(), this_context()))
    t |> equal(native_data(1, 0), 1 + 1007 + 100 + 100 + 20000)
    t |> equal(native_data(2, 0), 2 + 1007 + 100 + 100 + 20000, "the store runs again")
    unsafe(remove_jit(@@native_data))
}

[test(description = "jumps take the short form back to a bound label in reach and rel32 everywhere else, and lea of a label is rip-relative")]
def test_jump_forms(t : T?) {
    var a : Asm
    let self = new_label(a)
    a |> bind(self)
    a |> jmp(self)
    t |> equal(hex(a), "ebfe")
    var b : Asm
    let fwd = new_label(b)
    b |> jcc(Cond.e, fwd)
    b |> jmp(fwd)
    b |> call(fwd)
    b |> bind(fwd)
    b |> jcc(Cond.ne, fwd)
    t |> equal(hex(b), "0f840a000000e905000000e80000000075fe")
    var c : Asm
    let far = new_label(c)
    c |> bind(far)
    for (_i in range(200)) {
        c |> nop()
    }
    c |> jmp(far)
    c |> jcc(Cond.l, far)
    t |> equal(slice(hex(c), 400), "e933ffffff0f8c2dffffff")
    var d : Asm
    let data = new_label(d)
    d |> lea(Reg.rdi, data)
    d |> lea(Reg.r9, data)
    t |> success(!is_bound(d, data))
    d |> bind(data)
    t |> success(is_bound(d, data))
    t |> equal(hex(d), "488d3d070000004c8d0d00000000")
    var v : Asm
    let constant = new_label(v)
    v |> sse(Sse.movups, Reg.xmm2, constant)
    v |> sse(Sse.addss, Reg.xmm9, constant)
    v |> bind(constant)
    t |> equal(hex(v), "0f101509000000f3440f580d00000000",
               "an sse operand at a label is rip-relative")
    var e : Asm
    let earlier = new_label(e)
    e |> nop()
    e |> call(earlier)
    e |> bind_to(earlier, 0)
    t |> equal(hex(e), "90e8faffffff", "a label bound to an offset behind the code that named it")
}

[test(description = "every label-free form assembles to the bytes llvm-mc gives for the same text: the pinned hash is of a sweep compared against llvm-mc")]
def test_sweep_matches_llvm_mc(t : T?) {
    var h = 14695981039346656037ul
    var count = 0
    sweep_x64() $(text, code) {
        h = (h ^ hash(text) ^ (hash(code) << 1ul)) * 1099511628211ul
        count ++
    }
    t |> equal(count, 332442)
    t |> equal(h, 0xec70a4e219cd48d9ul)
}

[test(description = "the old floating point stack's remainder loop and the packed comparison assemble to their bytes")]
def test_x87_and_cmpps(t : T?) {
    var a : Asm
    a |> fld(dword_ptr(mem(Reg.rsp, 8)))
    a |> fld(qword_ptr(mem(Reg.rbp, -16)))
    a |> fprem()
    a |> fnstsw_ax()
    a |> fstp_st1()
    a |> fstp(dword_ptr(mem(Reg.rsp, 8)))
    a |> fstp(qword_ptr(mem(Reg.r13, -32)))
    t |> equal(hex(a), "d9442408dd45f0d9f8dfe0ddd9d95c240841dd5de0")
    var b : Asm
    b |> cmpps(Reg.xmm2, Reg.xmm9, 0)
    t |> equal(hex(b), "410fc2d100")
}

[test(description = "a request for no executable memory answers null, and code with nothing in it is refused")]
def test_no_executable_memory(t : T?) {
    t |> success(alloc_jit_code(0ul, this_context()) == null)
    var a : Asm
    var refused = false
    try {
        make_native(a, this_context())
    } recover {
        refused = true
    }
    t |> success(refused)
}

[test(description = "the assembler refuses what the legacy encoding has no bytes for: a ymm register, and a row that has the VEX encoding alone; each panics where laying it would write another instruction's bytes")]
def test_legacy_encoding_refuses_vex_forms(t : T?) {
    var refused = 0
    var a : Asm
    a.vex = false
    try {
        a |> sse(Sse.movups, Reg.ymm0, Reg.ymm1)
    } recover {
        refused ++
    }
    try {
        a |> sse38(Sse38.psllvd, Reg.xmm0, Reg.xmm1)
    } recover {
        refused ++
    }
    t |> equal(refused, 2)
}

[test(description = "vinsertf128 of three registers panics when the one that gives the other half is no ymm register")]
def test_vinsertf128_takes_a_ymm_source(t : T?) {
    var a : Asm
    a.vex = true
    a |> vinsertf128(Reg.ymm0, Reg.ymm1, Reg.xmm2, 1)
    let size = length(a.code)
    t |> success(size > 0, "two ymm registers and an xmm one are encoded")
    var refused = false
    try {
        a |> vinsertf128(Reg.ymm0, Reg.xmm1, Reg.xmm2, 1)
    } recover {
        refused = true
    }
    t |> success(refused)
    t |> equal(length(a.code), size)
}

[test(description = "restore_labels drops every label made since note_labels and gives an earlier one the state it had then: a label jumped to twice since has only its earlier jump left to patch, and one bound since is not bound; a second note_labels forgets what the first one noted")]
def test_restore_labels(t : T?) {
    var a = Asm()
    let early = new_label(a)
    let other = new_label(a)
    a |> jmp(early)
    a |> note_labels()
    let mark = length(a.code)
    a |> jmp(early)
    a |> jmp(early)
    a |> bind(other)
    let late = new_label(a)
    a |> jmp(late)
    a.code |> resize(mark)
    a |> restore_labels()
    t |> equal(length(a.labels), 2)
    t |> success(!(a |> is_bound(other)), "bound since the note")
    a |> int3()
    a |> bind(early)
    t |> equal(length(a.code), 6)
    t |> success(a.code[1] == 0x01u8 && a.code[2] == 0x00u8 && a.code[3] == 0x00u8
        && a.code[4] == 0x00u8, "the earlier jump lands on the label")
    var b = Asm()
    let ahead = new_label(b)
    b |> note_labels()
    b |> jmp(ahead)
    b |> note_labels()
    b |> restore_labels()
    b |> bind(ahead)
    t |> success(b.code[1] == 0x00u8 && b.code[2] == 0x00u8 && b.code[3] == 0x00u8
        && b.code[4] == 0x00u8, "the jump made before the second note is still patched")
}

[test(description = "a nop parts a jump from the call before it: at a return address the unwinder of Windows reads a jump out of the range as the end of a function")]
def test_jump_after_call(t : T?) {
    var a : Asm
    let over = new_label(a)
    a |> call(Reg.rax)
    a |> jmp(over)
    a |> jmp(over)
    a |> bind(over)
    t |> equal(hex(a), "ffd090e905000000e900000000")
}

[test(description = "drop_jump takes back a jump that is the last thing in the code and leaves its label to be bound later, with the nop that parts it from a call and not with padding of the same byte; it leaves a jump with a byte after it, one with a label bound after it and one to a label already bound; align pads code that is never reached with int3")]
def test_drop_jump(t : T?) {
    var a = Asm()
    a |> int3()
    let ahead = new_label(a)
    a |> jmp(ahead)
    t |> equal(length(a.code), 6)
    t |> success(a |> drop_jump(ahead), "the last thing in the code")
    t |> equal(length(a.code), 1)
    a |> jmp(ahead)
    a |> int3()
    t |> success(!(a |> drop_jump(ahead)), "a byte follows the jump")
    a |> bind(ahead)
    t |> equal(length(a.code), 7, "the label still binds")
    var b = Asm()
    let far = new_label(b)
    let here = new_label(b)
    b |> jmp(far)
    b |> bind(here)
    t |> success(!(b |> drop_jump(far)), "a label is bound after the jump")
    var c = Asm()
    let back = new_label(c)
    c |> bind(back)
    c |> int3()
    c |> jmp(back)
    t |> success(!(c |> drop_jump(back)), "the label is bound already")
    var d = Asm()
    let after = new_label(d)
    d |> call(Reg.rax)
    d |> jmp(after)
    t |> success(d |> drop_jump(after), "a jump after a call")
    t |> equal(hex(d), "ffd0", "the nop before it goes too")
    var e = Asm()
    let start = new_label(e)
    let leave = new_label(e)
    e |> int3()
    e |> call(Reg.rax)
    e |> align(4)
    e |> bind(start)
    e |> jmp(leave)
    t |> success(e |> drop_jump(leave), "a jump at a label after padding")
    t |> equal(hex(e), "ccffd090", "the padding before the label stays")
    var f = Asm()
    let out = new_label(f)
    f |> int3()
    f |> call(Reg.rax)
    f |> align(4)
    f |> jmp(out)
    t |> success(f |> drop_jump(out), "a jump after padding with no label")
    t |> equal(hex(f), "ccffd090", "the padding stays with no label at the jump too")
    c |> align(8, false)
    t |> equal(length(c.code), 8)
    t |> success(c.code[3] == 0xccu8 && c.code[7] == 0xccu8, "padding that never runs is int3")
}

[test(description = "align pads the code to a multiple of a power of two with the longest instructions that do nothing, and adds nothing to code already there")]
def test_align(t : T?) {
    var a = Asm()
    for (_ in range(3)) {
        a |> db(0xcc)
    }
    a |> align(16)
    let padded <- [for (b in a.code); uint(b)]
    t |> equal(length(padded), 16)
    let want = [0xcc, 0xcc, 0xcc, 0x66, 0x0f, 0x1f, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0f, 0x1f,
                0x40, 0x00]
    for (got, expected, at in padded, want, count()) {
        t |> equal(got, expected, "byte {at}")
    }
    a |> align(16)
    t |> equal(length(a.code), 16, "sixteen bytes are a multiple of sixteen already")
    a |> db(0xcc)
    a |> align(2)
    t |> equal(length(a.code), 18)
    t |> equal(uint(a.code[17]), 0x90, "one byte of padding is the one-byte instruction")
}
