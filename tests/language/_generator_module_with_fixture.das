options gen2

require math as gm

[export]
def run {
    var gen <- generator<int> {
        for (i in range(3)) {
            with (module gm) {
                yield int(sqrt(float(i * i))) + 1
            }
        }
        return false
    }
    var count = 0
    for (x in gen) {
        count ++
        if (count > 3 || x != count) {
            panic("module with yielded {x} at position {count}")
        }
    }
    if (count != 3) {
        panic("module with yielded {count} values")
    }
}
