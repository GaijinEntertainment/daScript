options gen2
options no_aot // a child program of the lookup test: nothing to AOT

require dasbind

[extern(cdecl, name="dasbind_probe_decoy_marker", library="dasbind_probe")]
def probe_decoy_marker : int64 => 0l

[export]
def main : int => probe_decoy_marker() == 1l ? 0 : 3
