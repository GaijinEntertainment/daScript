options gen2
options indenting = 4

module jit_x64_unwind shared public

//! what Windows needs to walk the stack through native code: for
//! every stretch of code, how the frame it runs in was laid down. A
//! function and each block body compiled inside it have frames of
//! their own, so a function with a block in it is three stretches:
//! its start, the block, and the rest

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
