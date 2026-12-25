options gen2

require daslib/fio

struct pair {
    a : int
}

struct builtin_print {
    a : int
}

struct builtin_sort {
    a : int
}

struct das_local {
    a : int
}

struct DAS_LOCAL {
    a : int
}

struct v_local {
    a : int
}

struct FILE {
    a : int
}

struct Point {
    a : int
}

enum Context {
    one
}

enum EOF {
    NAN
    last
}

struct Shape {
    a : int
}

def Shape(x : int) : int => x

[export]
def main() {
    let total = (pair(a = 1).a + builtin_print(a = 2).a + das_local(a = 3).a + DAS_LOCAL(a = 4).a
        + v_local(a = 5).a + Point(a = 6).a + int(Context.one) + builtin_sort(a = 7).a)
    fopen("{get_das_root()}/daslib/fio.das", "rb") $(f) {
        print("{total} {f != null}\n")
    }
}
