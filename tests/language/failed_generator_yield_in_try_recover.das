//! Generators reject yields in try/recover and nested finally blocks.
options gen2
expect 30953:4, 30954:5

require daslib/async_boost

struct Pair {
    a : int
    b : int
}

def yield_in_try() : iterator<int> {
    return <- generator<int>() <| $() {
        try {
            yield 1
        } recover {
            yield 2
        }
        yield 3
        for (i in range(2)) {
            yield i
        } finally {
            yield 4
        }
        {
            feint("no yield\n")
        } finally {
            feint("finally\n")
        }
        return false
    }
}

def yield_in_outer_try_arm() : iterator<int> {
    return <- generator<int>() <| $() {
        try {
            try {
                feint("inner\n")
            } recover {
                pass
            }
            yield 5
        } recover {
            pass
        }
        return false
    }
}

def yield_in_block_finally() : iterator<int> {
    return <- generator<int>() <| $() {
        {
            yield 3
        } finally {
            feint("finally\n")
        }
        return false
    }
}

def yield_in_unsafe_finally() : iterator<int> {
    return <- generator<int>() <| $() {
        unsafe {
            yield 4
        } finally {
            feint("finally\n")
        }
        return false
    }
}

def yield_in_with_finally() : iterator<int> {
    return <- generator<int>() <| $() {
        var p = Pair(a = 5, b = 6)
        with (p) {
            yield a
        } finally {
            feint("finally\n")
        }
        return false
    }
}

def with_in_block_finally() : iterator<int> {
    return <- generator<int>() <| $() {
        var p = Pair(a = 7, b = 8)
        {
            with (p) {
                yield b
            }
        } finally {
            feint("finally\n")
        }
        return false
    }
}

[async]
def await_in_try() : void {
    try {
        await_next_frame()
    } recover {
        pass
    }
}

[async]
def await_in_block_finally() : void {
    {
        await_next_frame()
    } finally {
        feint("finally\n")
    }
}
