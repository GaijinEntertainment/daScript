//! Module with cannot resume yields with optimizations disabled.
options gen2
options no_optimizations
expect 30955:1

require math as m

def yield_in_module_with() : iterator<int> {
    return <- generator<int>() <| $() {
        with (module m) {
            yield int(sqrt(4.0))
        }
        return false
    }
}
