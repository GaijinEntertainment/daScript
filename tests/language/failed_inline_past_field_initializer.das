//! an [inline] call in a struct literal cannot splice when it, or
//! a value to its left, sees what a field initializer changes
options gen2
expect 30100:2

var g_step = 1

[never_inline]
def next_step() : int {
    g_step ++
    return g_step
}

struct Stamped {
    id : int = next_step()
    after : int
}

[inline]
def step_times(x : int) : int {
    let step = g_step
    return step * x
}

[inline]
def doubled(x : int) : int {
    let y = x
    return y + y
}

[export]
def main() {
    let a = Stamped(after = step_times(10))
    let b = Stamped(after = next_step() + doubled(10))
    print("{a.after} {b.after}\n")
}
