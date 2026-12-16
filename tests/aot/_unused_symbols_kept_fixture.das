options gen2
options remove_unused_symbols = false

def twice(x : int) : int {
    return x * 2
}

def doubled(x : auto) {
    return x + x
}

def show(i : int; f : float) {
    print("{doubled(i)} {doubled(f)}\n")
}

def half(x : int) : int {
    return x / 2
}

def half(x : float) : float {
    return x / 2.0
}

var g_unused = @@twice

[export]
def main() {
    print("ok\n")
}
