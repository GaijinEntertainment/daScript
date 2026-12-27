options gen2
options force_inscope_pod
options indenting = 4

module jit_x64_unwind shared public

//! how one frame is laid down by its first instructions: the
//! registers pushed, then one `sub rsp`
struct UnwindFrame {
    begin : int         //! where the frame's code starts in the blob
    push_at : int[10]   //! the offset from `begin` after each push
    push_reg : int[10]  //! the register each push saved, by its number
    pushes : int
    //! the offset from `begin` after `sub rsp`: the length of the
    //! prologue
    alloc_at : int
    alloc : int         //! the bytes `sub rsp` takes
    //! the xmm registers saved in the frame after that: each one's
    //! number, the offset from `begin` after its save, and where it is
    //! kept, in bytes above rsp
    xmm_reg : int[10]
    xmm_at : int[10]
    xmm_off : int[10]
    xmm_saves : int
}

//! a stretch of code and the frame it runs in; `entry` when the
//! stretch starts with the frame's prologue
struct UnwindRange {
    begin : int
    end : int = -1
    frame : int
    entry : bool
}

//! the UNWIND_INFO record of a frame: a 4-byte header, then 16-bit
//! slots that undo the prologue last step first, padded to 4 bytes. A
//! stretch that does not start with the prologue names every step at
//! offset 0, so all of them count wherever in the stretch the walk
//! starts
def unwind_info(frame : UnwindFrame; entry : bool) : array<uint8> {
    var slots : array<uint>
    slots |> reserve(frame.pushes + 3)
    for (i in range(frame.xmm_saves)) {
        //! UWOP_SAVE_XMM128: the register, then its place in 16-byte units
        let k = frame.xmm_saves - 1 - i
        slots |> push((entry ? uint(frame.xmm_at[k]) : 0u)
            | ((8u | (uint(frame.xmm_reg[k]) << 4u)) << 8u))
        slots |> push(uint(frame.xmm_off[k] / 16))
    }
    let after_alloc = entry ? uint(frame.alloc_at) : 0u
    if (frame.alloc > 0 && frame.alloc <= 128) {
        slots |> push(after_alloc | ((2u | (uint(frame.alloc / 8 - 1) << 4u)) << 8u))
    } elif (frame.alloc > 0 && frame.alloc < 524280) {
        slots |> push(after_alloc | (1u << 8u))
        slots |> push(uint(frame.alloc / 8))
    } elif (frame.alloc > 0) {
        slots |> push(after_alloc | (0x11u << 8u))
        slots |> push(uint(frame.alloc) & 0xffffu)
        slots |> push(uint(frame.alloc) >> 16u)
    }
    for (i in range(frame.pushes)) {
        let k = frame.pushes - 1 - i
        slots |> push((entry ? uint(frame.push_at[k]) : 0u) | (uint(frame.push_reg[k]) << 12u))
    }
    var res : array<uint8>
    res |> reserve(8 + 2 * length(slots))
    res |> push(1u8)
    let prologue = frame.xmm_saves != 0 ? frame.xmm_at[frame.xmm_saves - 1] : frame.alloc_at
    res |> push(uint8(entry ? prologue : 0))
    res |> push(uint8(length(slots)))
    res |> push(0u8)
    for (slot in slots) {
        res |> push(uint8(slot & 0xffu))
        res |> push(uint8((slot >> 8u) & 0xffu))
    }
    while ((length(res) & 3) != 0) {
        res |> push(0u8)
    }
    return <- res
}

let private DWARF_REG = fixed_array(0u, 2u, 1u, 3u, 7u, 6u, 4u, 5u,
                                    8u, 9u, 10u, 11u, 12u, 13u, 14u, 15u)

let private CFA_ADVANCE_LOC4 = 0x04u
let private CFA_DEF_CFA = 0x0cu
let private CFA_DEF_CFA_OFFSET = 0x0eu
let private CFA_OFFSET = 0x80u
let private CFA_RETURN_ADDRESS = 16u
let private EH_PE_PCREL_SDATA4 = 0x1bu

def private put(var res : array<uint8>; bytes : uint[]) {
    res |> ensure_capacity(length(res) + length(bytes))
    for (b in bytes) {
        res |> push(uint8(b))
    }
}

def private put_word(var res : array<uint8>; v : uint) {
    res |> ensure_capacity(length(res) + 4)
    for (i in range(4)) {
        res |> push(uint8((v >> uint(8 * i)) & 0xffu))
    }
}

def private put_uleb(var res : array<uint8>; value : uint) {
    var v = value
    while (v >= 0x80u) {
        res |> push(uint8((v & 0x7fu) | 0x80u))
        v >>= 7u
    }
    res |> push(uint8(v))
}

def private end_entry(var res : array<uint8>; at : int) {
    while (((length(res) - at) & 7) != 0) {
        res |> push(0u8)
    }
    let size = uint(length(res) - at - 4)
    for (i in range(4)) {
        res[at + i] = uint8((size >> uint(8 * i)) & 0xffu)
    }
}

def private put_frame(var res : array<uint8>; frame : UnwindFrame; entry : bool) {
    var at = 0
    var pushed = 8u
    for (i in range(frame.pushes)) {
        if (entry) {
            res |> put(fixed_array(CFA_ADVANCE_LOC4))
            res |> put_word(uint(frame.push_at[i] - at))
            at = frame.push_at[i]
        }
        pushed += 8u
        res |> put(fixed_array(CFA_DEF_CFA_OFFSET))
        res |> put_uleb(pushed)
        res |> put(fixed_array(CFA_OFFSET | DWARF_REG[frame.push_reg[i]]))
        res |> put_uleb(pushed / 8u)
    }
    if (frame.alloc != 0) {
        if (entry) {
            res |> put(fixed_array(CFA_ADVANCE_LOC4))
            res |> put_word(uint(frame.alloc_at - at))
        }
        res |> put(fixed_array(CFA_DEF_CFA_OFFSET))
        res |> put_uleb(pushed + uint(frame.alloc))
    }
}

def eh_frame(frames : array<UnwindFrame>; ranges : array<UnwindRange>; at : int) : array<uint8> {
    var res : array<uint8>
    res |> reserve(32 + 64 * length(ranges))
    res |> put(fixed_array(0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 1u))
    res |> put(fixed_array(0x7au, 0x52u, 0u, 1u, 0x78u, CFA_RETURN_ADDRESS, 1u, EH_PE_PCREL_SDATA4))
    res |> put(fixed_array(CFA_DEF_CFA, 7u, 8u, CFA_OFFSET | CFA_RETURN_ADDRESS, 1u))
    res |> end_entry(0)
    for (r in ranges) {
        continue if (r.end <= r.begin)
        let begin = length(res)
        res |> put_word(0u)
        res |> put_word(uint(begin + 4))
        res |> put_word(uint(r.begin - (at + begin + 8)))
        res |> put_word(uint(r.end - r.begin))
        res |> push(0u8)
        res |> put_frame(frames[r.frame], r.entry)
        res |> end_entry(begin)
    }
    res |> put_word(0u)
    return <- res
}
