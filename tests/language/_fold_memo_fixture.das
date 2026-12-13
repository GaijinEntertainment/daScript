options gen2
options gc_infer_collect_nodes = 0
options gc_infer_collect_pct = 0

require _fold_memo_consts

def first() : int64 {
    var a : uint8[int(FOLD_DERIVED)]
    a[0] = 1u8
    return int64(a[0]) + FOLD_DERIVED
}

def second() : int64 {
    var b : uint8[int(FOLD_DERIVED)]
    b[1] = 2u8
    return int64(b[1]) + FOLD_DERIVED
}

def third() : int64 {
    var c : uint8[int(FOLD_DERIVED)]
    c[2] = 3u8
    return int64(c[2]) + FOLD_DERIVED
}

[export]
def main {
    print("{first() + second() + third()}\n")
}
