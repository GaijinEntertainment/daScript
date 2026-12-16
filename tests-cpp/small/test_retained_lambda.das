options gen2
options gc
options persistent_heap = true

[export]
def make_greeter() : lambda<() : string> {
    let name = "rooted " + string(42)
    return <- @() : string {
        return name
    }
}

[export]
def make_garbage() {
    for (i in range(64)) {
        var junk <- @() : string {
            return "junk {i}"
        }
        unsafe {
            delete junk
        }
    }
}
