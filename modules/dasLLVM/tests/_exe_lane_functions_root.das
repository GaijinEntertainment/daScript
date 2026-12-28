options gen2
require math
require _exe_lane_functions_mod

// two partitions of a split build each hold the lane functions

[export]
def main {
    let words <- [for (i in range(3)); "word {i}"]
    let here = rcp_est(float(length(words)))
    print("RCP {int(here * 300.0 + 0.5)} {int(estimate_there(words) * 300.0 + 0.5)}\n")
}
