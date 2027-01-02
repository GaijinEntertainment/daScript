options gen2
options persistent_heap
options _dasllama_internal = true

module _metal_few_rows shared public

require dasllama/dasllama_common
require dasllama/dasllama_metal_formats
require dasllama/dasllama_metal_mul
require dasllama/dasllama_metal_pick
require ../../../dasLLAMA/tests/_metal_boxes.das

//! `blk` on a box whose races of three to eight rows a window's tile won in every format; the other races of a step's rows ended as they did, or `alone` =
//! one tile lost them all
def few_in_window_tiles(alone : bool; blk : block<void>) {
    let own = get_metal_tensor_crowns()
    apply_box_profile_runtime()
    let of_box = get_metal_tensor_crowns()
    set_metal_tensor_crowns(own)        // what `with_crowns` puts back
    with_crowns(of_box) {
        for (f in metal_formats()) {
            for (rows in range64(3l, METAL_STEP_ROWS + 1l)) {
                if (alone) {
                    hold_metal_tensor_race(step_tile_crown(f, rows), false)
                }
                if (rows <= ROWS_A_PASS) {
                    hold_metal_tensor_race(step_tile_crown(f, StepRace(rows = rows, window = true)), true)
                }
            }
        }
        invoke(blk)
    }
}
