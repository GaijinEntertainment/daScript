options gen2

var g_list : array<int>

def fill() : int {
    var sum = 0
    g_list |> reserve(length(g_list) + 2000)
    for (i in range(2000)) {
        g_list |> push(i)
    }
    for (x in g_list) {
        sum += x
    }
    return sum
}

var g_sum = fill()

[export]
def main() {
    print("{g_sum}\n")
}
