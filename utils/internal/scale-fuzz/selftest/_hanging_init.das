options gen2

def hang() : int {
    var i = 0
    while (i >= 0) {
        i = (i + 1) % 1000
    }
    return i
}

var g_value = hang()

[export]
def main() {
    print("{g_value}\n")
}
