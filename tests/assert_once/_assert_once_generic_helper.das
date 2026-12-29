options gen2
module _assert_once_generic_helper shared public

require daslib/assert_once
require daslib/static_let

def check_positive(x) {
    assert_once(x >= default<typedecl(x)>, "negative")
    static_let() {
        var calls = 0
    }
    calls ++
    return calls
}
