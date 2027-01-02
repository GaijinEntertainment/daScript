options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_metal_kernel_table shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_kqformat
require daslib/ast public
require daslib/ast_boost
require daslib/macro_boost
require daslib/templates_boost
require daslib/enum_trait
require daslib/strings_boost
require strings

//! The table of the Metal kernels there are for each weight format, read off the kernel classes' names at compile time: a new
//! kernel class with its role's name is in the table, and a role no class is named for is a gap a driver logs.

//! what a kernel does with a weight plane; the comments give the class, `*` the format's name (`K4`, `Iq2xs`)
enum KernelRole {
    row             //!< MetalKqGemv*: one row
    row_short       //!< ... C, q8's Sg: its form for a short sum or few values out
    row_slab        //!< ... F4: its form where the box's race crowned it
    row_gate        //!< a gate and an up over one x in one dispatch, silu(gate) x up into one y
    row_gate_short  //!< ... its form for a short sum
    row_split       //!< ... Ks: a 32-block format's, a row's sum over several simdgroups
    row_wide        //!< ... W: a 32-block format's, for many values out
    two             //!< MetalKqMvB2*, MetalB32MvB2*: two rows, one walk of the weights
    two_half        //!< ... H, or MetalKqMvW2*H: over f16 rows
    two_split       //!< ... Ks
    two_tile        //!< MetalKqMvB2*R2: a thread takes two weight rows; its form where the box's race crowned it
    four            //!< MetalKqMvB4*, MetalB32MvB4*
    four_half
    four_split
    eight           //!< MetalKqMvB8*, MetalB32MvB8*
    eight_half
    eight_split
    matrix8         //!< MetalRows8*: tiles of eight rows on the matrix unit, up to four of them
    tile            //!< MetalKqMulMm*T: a window's 32-row tiles on the matrix unit
    tile_half       //!< ... THDb
    tile128         //!< ... T128
    tile128_half    //!< ... THDb128
    split           //!< ... TSk: the sum cut into ways
    split_half      //!< ... THSk
    split16         //!< ... TSk16
    split16_half    //!< ... THSk16
    tile8           //!< ... T8: eight rows
    split8          //!< ... TSk8
    plain_tile      //!< MetalKqMulMm*: a window's 32-row tiles on 8x8 simdgroup matrices, which every GPU has
    plain_split     //!< ... Sk: the sum cut into ways
    plain8          //!< MetalRows8Mma*: up to eight rows on those matrices
    unpack          //!< MetalDequant*H: the weights to f16, for the f16 tiles
    unpack_tiles    //!< MetalKqDequant*: ... 64 rows by 64 columns a threadgroup
    embed           //!< MetalEmbed*, MetalEmbedB32*: rows of a token table
    rows_norm       //!< MetalRowGrid*N: two rows, each by itself beside the other, normed and multiplied by up to three planes
    rows_add        //!< ... A: two rows multiplied and added to two others
    rows_gate       //!< ... NX: two rows normed, by a gate and an up plane, through SiLU
    rows_apart      //!< ... P: as `rows_norm`, over rows that are normed
    fused_norm      //!< MetalKqFat*N: one row normed and multiplied by up to three planes
    fused_add       //!< ... A: one row multiplied and added to another
    fused_gate      //!< ... NX: one row normed, by a gate and an up plane, through SiLU
    expert_row              //!< MetalMoeGemv*: rows, each through the experts it picked
    expert_row_slab         //!< ... F4: its form where the box's race crowned it
    expert_row_wide         //!< ... W: a 32-block format's, for many values out
    expert_gate             //!< MetalMoeGemvGu*, MetalMoeGu*: ... by a gate and an up stack, through SiLU
    expert_gate_slab        //!< ... F4
    expert_gate_kept        //!< MetalMoeGu*Live: ... of the first rows alone, as many as a word on the GPU says
    expert_down             //!< MetalMoeDown2*: ... summed by weight, with the shared expert's own multiply
    expert_down_q8          //!< ... ShQ8: whose shared expert is Q8_0
    expert_pairs            //!< MetalMoeDnTiles*: the rows two at a time by the expert they picked
    expert_tile             //!< MetalMoeMulMm*TH: a window's rows in expert order, 32-row tiles on the matrix unit over f16 rows
    expert_tile128          //!< ... TH128: an expert's whole 128s of rows
    expert_rest             //!< ... THW: ... and its rows past them, one tile
    expert_rest32           //!< ... THR: ... in 32-row tiles
    expert_plain            //!< MetalMoeMulMm*: 32-row tiles on 8x8 simdgroup matrices, over f32 rows; it looks a window's rows up itself
}

let KERNEL_ROLES = int(KernelRole.expert_plain) + 1

//! a role over a stack of experts' planes: `expert_row` and every one after it, so another kind of role goes ahead of it
def is_expert_role(r : KernelRole) : bool => int(r) >= int(KernelRole.expert_row)

struct KernelCell {
    source : string             //!< "" = there is no such kernel
    entry : string
    fastmath : bool
    tgmem : uint64
    threads : int64             //!< of a threadgroup
    per : int64                 //!< the weight rows a threadgroup takes, where the kernel's own grid says it
}

def put_cell(var table_ : array<KernelCell>; f : KqFmt; r : KernelRole; source, entry : string; fastmath : bool; tgmem : uint64; threads, per : int64) {
    table_[int(f) * KERNEL_ROLES + int(r)] = KernelCell(source = source, entry = entry, fastmath = fastmath, tgmem = tgmem, threads = threads, per = per)
}

def private expert_names(f : KqFmt; r : KernelRole) : array<string> {
    let low = "{f}"
    let up = capitalize(low)
    let gemv = "MetalMoeGemv"
    let down = "MetalMoeDown2{up}"
    let tile = "MetalMoeMulMm{up}"
    if (r == KernelRole.expert_row) return <- ["{gemv}{up}", "metal_moe_gemv_{low}"]
    if (r == KernelRole.expert_row_slab) return <- ["{gemv}{up}F4", "metal_moe_gemv_{low}_f4"]
    if (r == KernelRole.expert_row_wide) return <- ["{gemv}{up}W"]
    if (r == KernelRole.expert_gate) return <- ["{gemv}Gu{up}", "metal_moe_gemv_gu_{low}", "MetalMoeGu{up}"]
    if (r == KernelRole.expert_gate_slab) return <- ["{gemv}Gu{up}F4", "metal_moe_gemv_gu_{low}_f4"]
    if (r == KernelRole.expert_gate_kept) return <- ["MetalMoeGu{up}Live"]
    if (r == KernelRole.expert_down) return <- [down, "metal_moe_down2_{low}"]
    if (r == KernelRole.expert_down_q8) return <- ["{down}ShQ8", "metal_moe_down2_{low}_shq8"]
    if (r == KernelRole.expert_pairs) return <- ["MetalMoeDnTiles{up}", "metal_moe_dn_tiles_{low}"]
    if (r == KernelRole.expert_tile) return <- ["{tile}TH"]
    if (r == KernelRole.expert_tile128) return <- ["{tile}TH128"]
    if (r == KernelRole.expert_rest) return <- ["{tile}THW"]
    if (r == KernelRole.expert_rest32) return <- ["{tile}THR"]
    return <- [tile, "metal_moe_mulmm_{low}"]
}

//! the names a role's class may have for a format, the first there is wins; a name in lower case is the source global's own
def private role_names(f : KqFmt; r : KernelRole) : array<string> {   // nolint:STYLE037 - one arm a role
    if (is_expert_role(r)) return <- expert_names(f, r)
    let low = "{f}"
    let q8 = f == KqFmt.q8
    let up = capitalize(low)
    let mv = kq_dense_b32(f) ? "MetalB32MvB" : q8 ? "MetalQ8MvB" : "MetalKqMvB"
    let mv_of = q8 ? "" : up
    let mm = q8 ? "MetalQ8MulMm" : "MetalKqMulMm{up}"
    let fat = q8 ? "MetalQ8Fat" : "MetalKqFat{up}"
    let gemv = q8 ? "MetalQ8Gemv" : "MetalKqGemv{up}"
    if (r == KernelRole.row) return <- [gemv, "metal_kq_gemv_{low}"]
    if (r == KernelRole.row_short) return <- ["{gemv}{q8 ? "Sg" : "C"}", "metal_kq_gemv_{low}c"]
    if (r == KernelRole.row_slab) return <- ["{gemv}F4", "metal_kq_gemv_{low}_f4"]
    if (r == KernelRole.row_gate) return <- q8 ? ["MetalQ8GemvW13Sw"] : array<string>()
    if (r == KernelRole.row_gate_short) return <- q8 ? ["MetalQ8GemvW13SwSg"] : array<string>()
    if (r == KernelRole.row_split) return <- ["{gemv}Ks", "metal_kq_gemv_{low}_ks"]
    if (r == KernelRole.row_wide) return <- ["{gemv}W"]
    if (r == KernelRole.two) return <- ["{mv}2{mv_of}", "metal_{low}_mv_b2"]
    if (r == KernelRole.two_half) return <- ["MetalKqMvW2{up}H", "{mv}2{mv_of}H"]
    if (r == KernelRole.two_split) return <- ["{mv}2{mv_of}Ks"]
    if (r == KernelRole.two_tile) return <- ["MetalKqMvB2{up}R2", "metal_kq_mv_{low}_r2"]
    if (r == KernelRole.four) return <- q8 ? array<string>() : ["{mv}4{mv_of}"]
    if (r == KernelRole.four_half) return <- ["MetalKqMvW4{up}H", "{mv}4{mv_of}H"]
    if (r == KernelRole.four_split) return <- ["{mv}4{mv_of}Ks"]
    if (r == KernelRole.eight) return <- ["{mv}8{mv_of}"]
    if (r == KernelRole.eight_half) return <- ["MetalKqMvW8{up}H", "{mv}8{mv_of}H"]
    if (r == KernelRole.eight_split) return <- ["{mv}8{mv_of}Ks"]
    if (r == KernelRole.matrix8) return <- ["MetalRows8{up}"]
    if (r == KernelRole.tile) return <- ["{mm}T"]
    if (r == KernelRole.tile_half) return <- ["{mm}THDb"]
    if (r == KernelRole.tile128) return <- ["{mm}T128"]
    if (r == KernelRole.tile128_half) return <- ["{mm}THDb128"]
    if (r == KernelRole.split) return <- ["{mm}TSk"]
    if (r == KernelRole.split_half) return <- ["{mm}THSk"]
    if (r == KernelRole.split16) return <- ["{mm}TSk16"]
    if (r == KernelRole.split16_half) return <- ["{mm}THSk16"]
    if (r == KernelRole.tile8) return <- ["{mm}T8"]
    if (r == KernelRole.split8) return <- ["{mm}TSk8"]
    if (r == KernelRole.plain_tile) return <- [mm]
    if (r == KernelRole.plain_split) return <- ["{mm}Sk"]
    if (r == KernelRole.plain8) return <- ["MetalRows8Mma{up}"]
    if (r == KernelRole.unpack) return <- ["MetalDequant{up}H", "metal_dequant_{low}h"]
    if (r == KernelRole.unpack_tiles) return <- ["MetalKqDequant{up}"]
    if (r == KernelRole.embed) return <- [kq_dense_b32(f) ? "MetalEmbedB32{up}" : "MetalEmbed{up}", "metal_embed_{low}"]
    if (r == KernelRole.fused_norm) return <- ["{fat}N"]
    if (r == KernelRole.fused_add) return <- ["{fat}A"]
    if (r == KernelRole.fused_gate) return <- ["{fat}NX"]
    if (r == KernelRole.rows_norm) return <- ["MetalRowGrid{up}N"]
    if (r == KernelRole.rows_add) return <- ["MetalRowGrid{up}A"]
    if (r == KernelRole.rows_gate) return <- ["MetalRowGrid{up}NX"]
    return <- ["MetalRowGrid{up}P"]
}

//! the source global of the kernel a class is in the table for: the classes of tiles carry kernels of other roles too
def private class_kernel(all : array<string>; r : KernelRole) : string {
    return all[0] if (length(all) == 1)
    if (is_expert_role(r)) {        // the plain multiply's kernels come down to a class of tiles beside its own
        let own = find_index_if(all) $(n) => find(n, "_metal_moe_") >= 0
        return own < 0 ? "" : all[own]
    }
    let tail = (r == KernelRole.unpack_tiles ? "_dequant_msl" : r == KernelRole.tile || r == KernelRole.tile8 ? "_t_msl"
        : r == KernelRole.plain_tile || r == KernelRole.plain_split ? "_mulmm_msl" : "_db_msl")
    let at = find_index_if(all) $(n) => n |> ends_with(tail)
    return at < 0 ? "" : all[at]
}

struct private ClassGrid {
    threads : int64
    per : int64
}

//! a `metal_dispatch` grid's first word: "rows/4, gcols" is 4 rows a threadgroup, "rows" one; 0 where it is a count the caller works out
def private rows_per(grid : string) : int64 {
    let first = strip(split(grid, ",")[0])
    let at = find(first, "/")
    let what = at < 0 ? first : slice(first, 0, at)
    return 0l if (what != "rows" && what != "d" && what != "hidden")
    return at < 0 ? 1l : to_int64(slice(first, at + 1), false)
}

def private class_grid(st : Structure?) : ClassGrid {
    var g = ClassGrid()
    for (ann in st.annotations) {
        continue if (ann.annotation.name != "metal_dispatch")
        for (arg in ann.arguments) {
            if (arg.name == "tg") {
                g.threads = int64(arg.iValue)
            } elif (arg.name == "grid") {
                g.per = rows_per("{arg.sValue}")
            }
        }
    }
    return g
}

[call_macro(name = "metal_kernel_cells")]
class MetalKernelCells : AstCallMacro {
    //! ``metal_kernel_cells(cells)`` - a ``put_cell`` into ``cells`` for every format and role some kernel of the program is named for
    def override visit(prog : ProgramPtr; mod : Module?; var expr : ExprCallMacro?) : ExpressionPtr {
        macro_verify(length(expr.arguments) == 1, prog, expr.at, "expecting metal_kernel_cells(cells)")
        var inscope stems : table<string; array<string>>    // a kernel's class, or its source global's own name, to its globals
        var inscope grids : table<string; ClassGrid>
        get_ptr(prog) |> for_each_module() $(m) {
            return if (!("{m.name}" |> starts_with("dasllama_metal")))
            for_each_global(m) $(v) {
                let name = "{v.name}"
                if (name |> ends_with("_msl")) {
                    let bare = slice(name, 0, length(name) - 4)
                    let key = bare |> starts_with("Metal") ? slice(bare, 0, find(bare, "_")) : bare
                    stems[key] |> push(name)
                }
            }
            for_each_structure(m) $(st) {
                let name = "{st.name}"
                if (name |> starts_with("Metal")) {
                    grids[name] = class_grid(st)
                }
            }
        }
        var blk = new ExprBlock(at = expr.at)
        for (f in type<KqFmt>) {
            for (r in type<KernelRole>) {
                var inscope names <- role_names(f, r)
                let at = find_index_if(names) $(n) => key_exists(stems, n)
                continue if (at < 0)
                let stem = class_kernel(stems[names[at]], r)
                macro_verify(!empty(stem), prog, expr.at, "{names[at]} has {length(stems[names[at]])} kernels: which one is {f}'s {r}?")
                let has = find_index_if(names) $(n) => key_exists(grids, n)
                let g = has < 0 ? ClassGrid() : (grids?[names[has]] ?? ClassGrid())
                blk.list |> emplace_new <| qmacro(put_cell($e(expr.arguments[0]), $v(f), $v(r), $i(stem), $i("{stem}_entry"), $i("{stem}_fastmath"),
                    $i("{stem}_tgmem"), $v(g.threads), $v(g.per)))
            }
        }
        return <- blk
    }
}
