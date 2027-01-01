options gen2
options indenting = 4

require _flat_api_macro

var g_marks : int

def g_void_writer(x : int) {
    g_marks += x
}

[flat_api]
def marks_and_returns(x : int) : int {
    g_void_writer(x)
    return x
}

[export]
def main {
    print("{marks_and_returns(3)} {g_marks}\n")
}
