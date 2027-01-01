options gen2

// fields named like macros of the C library

struct Consts {
    M_PI : float
    errno : int
}

var g_consts : Consts

[export]
def read_pi : float {
    return g_consts.M_PI
}
