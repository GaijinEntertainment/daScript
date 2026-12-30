options gen2
options persistent_heap
options _dasllama_internal = true

module _metal_boxes shared public

require dasllama/dasllama_common
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_pick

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

//! `blk` on a box whose tune file has `crowns`, a loser behind a minus
def with_crowns(crowns : string; blk : block<void>) {
    let own = get_metal_tensor_crowns()
    set_metal_tensor_crowns(crowns)
    invoke(blk)
    set_metal_tensor_crowns(own)
}
