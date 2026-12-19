options gen2

var g_empty : array<int>

def fail_init() : int => g_empty[1]

var g_value = fail_init()

[export]
def main() {
    print("{g_value}\n")
}
