options gen2
options indenting = 4
options force_inscope_pod
module _swizzle_default_helper public

let private LANES = float4(0.25, 0.5, 0.75, 1.0)

def private default_lanes(on : bool; lanes : float3 = LANES.yzw) : float3 =>
    on ? lanes : float3(0.0)

def public lanes_of_late_call() : float3 => default_lanes(late_true())

// below its caller, so that call resolves in a later infer pass
def private late_true() => true
