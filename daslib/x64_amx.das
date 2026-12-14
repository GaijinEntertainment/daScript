options gen2

module x64_amx shared public

// The x86-64 matrix unit (AMX), raw: a tile is one of eight
// registers, named by a literal 0 .. 7 and shaped by the last
// `tile_config`. A tile has no value in the language, so each body
// panics where the LLVM JIT emits no instruction; call these only
// from a stamp whose perm requires the unit, after `tile_permission`
// answered true.

def private no_matrix_unit() {
    panic("x64_amx: the matrix unit runs only under the LLVM JIT, on a CPU that has it")
}

//! Ask for the tile state (Linux: `arch_prctl(ARCH_REQ_XCOMP_PERM,
//! XTILEDATA)`), once a process before any tile instruction runs.
//! False where it is refused or the target has no matrix unit.
[sideeffects]
def tile_permission() : bool => false

//! Load the tile shapes (LDTILECFG) from the 64-byte record at
//! `cfg`: palette 1 in byte 0, a tile's bytes a row as a 16-bit word
//! at 16 + 2 t, its rows as a byte at 48 + t.
[unused_argument(cfg)]
def tile_config(cfg : void?) {
    no_matrix_unit()
}

//! Zero tile `t` (TILEZERO).
[unused_argument(t)]
def tile_zero(t : int) {
    no_matrix_unit()
}

//! Load tile `t` (TILELOADD): its rows from `p`, `stride` bytes
//! apart.
[unused_argument(t, p, stride)]
def tile_load(t : int; p : void?; stride : int64) {
    no_matrix_unit()
}

//! Store tile `t` (TILESTORED): its rows to `p`, `stride` bytes
//! apart.
[unused_argument(t, p, stride)]
def tile_store(t : int; var p : void?; stride : int64) {
    no_matrix_unit()
}

//! Tile `sum` plus the bf16 matrix product of tiles `a` and `b`
//! (TDPBF16PS): each float of `sum` gains the dot of a row of bf16
//! pairs of `a` with a column of bf16 pairs of `b`.
[unused_argument(sum, a, b)]
def tile_dot_bf16(sum, a, b : int) {
    no_matrix_unit()
}
