options gen2
options persistent_heap
options _dasllama_internal = true

module _metal_boxes shared public

require dasllama/dasllama_common
require dasllama/dasllama_kqformat
require dasllama/dasllama_lever   // with_put_back
require dasllama/dasllama_metal_pick
require daslib/strings_boost

//! the parts of a plan, for a message or an answer
def forms(p : MulPlan) : string => join([for (q in p.parts); "{q.form} {q.rows}"], ", ")

//! `box` where every race of tiles and the probe of the eight-row kernels went against the matrix unit
def off_the_unit(box : BoxPicks) : BoxPicks {
    var b = box
    b.rows8 = false
    for (r in b.raced) {
        r.plain_tiles = true
    }
    return b
}

//! `box` where the races of `f` ended as `raced`
def raced_box(box : BoxPicks; f : KqFmt; raced : FormatRace) : BoxPicks {
    var b = box
    b.raced[int(f)] = raced | (box.raced[int(f)] & FormatRace.plain_tiles)
    return b
}

//! `box` where `least` to `most` rows of a step in `f` go in one tile, and no others; `window` = eight rows at most, and that tile is a window's
def tiles_box(box : BoxPicks; f : KqFmt; least, most : int64; window : bool = false) : BoxPicks {
    var b = box
    var bits = 0u
    for (rows in range64(least, most + 1l)) {
        bits |= row_bit(rows)
    }
    if (window) {
        b.few_in_window_tile[int(f)] = bits
    } else {
        b.one_tile_rows[int(f)] = bits
    }
    return b
}

//! `blk` on a box whose tune file has `crowns`, a loser behind a minus. They are pinned: what a cell makes up of a race is in no file after it
def with_crowns(crowns : string; blk : block<void>) {
    let own = get_metal_tensor_crowns()
    let pinned = metal_tensor_crowns_pinned()
    pin_metal_tensor_crowns(crowns)
    with_put_back(${
        unpin_metal_tensor_crowns()
        if (pinned) {
            pin_metal_tensor_crowns(own)
        } else {
            set_metal_tensor_crowns(own)
        }
    }) {        // a cell that skips leaves by a panic
        invoke(blk)
    }
}

//! out of two Macs' records in `modules/dasLLAMA/performance/records`, some of the races each crowned: an M4 Pro's, and an M1 Max's, where the walks over
//! half floats won. The records are older than the attention's race: its loss is put in here
let OTHER_MACS = fixed_array("mulmm_bf16,kq_mvb2_k4_r2,kq_rows_k6,kq_rows_iq4xs,kq_rows_iq4nl,kq_rows_q40,-attn_flash_f16_256",
    "hmm_tall,attn_dev,kq_mvb2_k4_r2,kq_rows_iq4xs,kq_rows_half_k4,kq_rows_half_k6,-attn_flash_f16_256")
