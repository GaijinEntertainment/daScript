//! two functions whose default arguments call each other do not
//! compile
options gen2
expect 30161:4

def ping(x : int = pong(); y : int = pong()) : int {
    return x + y
}

def pong(x : int = ping(); y : int = ping()) : int {
    return x + y
}
