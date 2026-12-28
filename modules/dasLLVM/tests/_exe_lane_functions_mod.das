options gen2
module _exe_lane_functions_mod

require math

//! rcp_est in a partition of its own, beside the root's
[never_inline]
def public estimate_there(words : array<string>) : float => rcp_est(float(length(words)))
