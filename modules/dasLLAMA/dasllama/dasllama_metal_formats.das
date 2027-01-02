options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_metal_formats shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_metal_kernel_table public
require dasllama/dasllama_metal_pick public
require dasllama/dasllama_metal_kernels public
require dasllama/dasllama_metal_prefill public
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat
require dasllama/dasllama_env   // g_env_metal
require daslib/enum_trait

//! What a Metal driver can do with each weight format: the kernels there are, and what goes the slow way for want of one.

def private read_cells : array<KernelCell> {
    var cells : array<KernelCell>
    cells |> resize(KQ_FMT_COUNT * KERNEL_ROLES)
    metal_kernel_cells(cells)
    return <- cells
}

let private CELLS <- read_cells()

def kernel_cell(f : KqFmt; r : KernelRole) : KernelCell => CELLS[int(f) * KERNEL_ROLES + int(r)]

def has_kernel(f : KqFmt; r : KernelRole) : bool => !empty(CELLS[int(f) * KERNEL_ROLES + int(r)].source)

//! the forms of its rows a format's matrix-unit kernel reads as plain halves; the others read the eight-row table
def private matrix8_reads_halves(f : KqFmt) : bool => f == KqFmt.k6 || f == KqFmt.iq4xs

//! the special forms `pick_mul` may name for a format
def mul_has(f : KqFmt) : MulHas {
    var h : MulHas
    h.unpack = has_kernel(f, KernelRole.unpack) || has_kernel(f, KernelRole.unpack_tiles)
    h.matrix8 = has_kernel(f, KernelRole.matrix8)
    h.matrix8_half = matrix8_reads_halves(f)
    h.tiles8 = has_kernel(f, KernelRole.tile8) && has_kernel(f, KernelRole.split8)
    h.two_half = has_kernel(f, KernelRole.two_half)
    h.two_tile = has_kernel(f, KernelRole.two_tile)
    h.walk_half = has_kernel(f, KernelRole.four_half) && has_kernel(f, KernelRole.eight_half)
    h.plain8 = has_kernel(f, KernelRole.plain8)
    return h
}

def mul_ask(f : KqFmt; d, n, rows : int64; decode : bool = false; x_free : bool = true) : MulAsk =>
    MulAsk(fmt = f, d = d, n = n, rows = rows, decode = decode, x_free = x_free, has = mul_has(f))

//! every multiply of a format can be done, one way or another
def metal_serves(f : KqFmt) : bool {
    for (r in [KernelRole.row, KernelRole.two, KernelRole.tile, KernelRole.tile_half, KernelRole.split, KernelRole.split_half,
               KernelRole.split16, KernelRole.split16_half, KernelRole.plain_tile, KernelRole.plain_split, KernelRole.embed]) {
        return false if (!has_kernel(f, r))
    }
    return (has_kernel(f, KernelRole.matrix8) && has_kernel(f, KernelRole.plain8)) || (has_kernel(f, KernelRole.four) && has_kernel(f, KernelRole.eight))
}

//! a box has a use for a role's kernels: `tiles` = the format's race crowned the matrix unit's tiles, `few_tile_won` = another its tile of eight for a few rows,
//! `rows8` = those of eight rows passed their probe
def role_runs(r : KernelRole; tiles, few_tile_won, rows8 : bool) : bool {
    let at = int(r)
    return rows8 if (r == KernelRole.matrix8)
    return !tiles || !rows8 if (r == KernelRole.plain8)
    return tiles || few_tile_won if (r == KernelRole.tile8 || r == KernelRole.split8)
    return !tiles if (r == KernelRole.plain_tile || r == KernelRole.plain_split)
    return tiles || at < int(KernelRole.tile) || at > int(KernelRole.split8)
}

def metal_formats : array<KqFmt> => <- [for (f in type<KqFmt>); f; where metal_serves(f)]

//! one row's norm, multiplies and sum in one dispatch each
def metal_fuses(f : KqFmt) : bool =>
    metal_kq_fat_mode() >= 2 && has_kernel(f, KernelRole.fused_norm) && has_kernel(f, KernelRole.fused_add) && has_kernel(f, KernelRole.fused_gate)

//! the most rows the kernels of `metal_fuses` take in a format; 0 = it has none
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain")]
def metal_fused_rows(f : KqFmt) : int64 {
    return 0l if (!metal_fuses(f))
    let two = has_kernel(f, KernelRole.rows_norm) && has_kernel(f, KernelRole.rows_add) && has_kernel(f, KernelRole.rows_gate)
    return two && metal_kq_fat_mode() >= 3 ? 2l : 1l
}

//! `rows` normed rows go by up to three planes of this format in one launch, each row by itself
[arch(at="../ARCHITECTURE_GPU_QUANT_PLANES.md#metal-row-grid-gemv")]
def metal_rows_apart(f : KqFmt; rows : int64) : bool => rows > 1l && rows <= int64(g_env_metal.rowgrid_rows) && has_kernel(f, KernelRole.rows_apart)

//! the format's name as model files and logs spell it
def format_name(f : KqFmt) : string => ggml_type_name(kq_ggml_type(f))

//! what a multiply goes without, one line a kernel, for the driver's log
def missing_words(m : MulHas) : array<string> {
    var out : array<string>
    if (m.unpack) {
        out |> push("no kernel unpacks its weights to halves for a long prefill: the plain tiles multiply it")
    }
    if (m.matrix8) {
        out |> push("no matrix-unit kernel for a step of three rows and up: walks of the weights, tiles of eight rows and, where the races have it so, the tiles of a prompt multiply it")
    }
    if (m.plain8) {
        out |> push("no kernel for a step of three rows and up on 8x8 simdgroup matrices: walks of the weights and, where the races have it so, the tiles of a prompt multiply it")
    }
    return <- out
}
