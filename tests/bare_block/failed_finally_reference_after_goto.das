//! A `finally` cannot use a reference or a block that a `goto` may
//! jump over.
options gen2
expect 30956:4

var g_source = 5

def jumped_over(skip : bool) {
    unsafe {
        if (skip) {
            goto label 1
        }
        var source & = g_source
        source ++
        label 1:
        pass
    } finally {
        source += 10
    }
}

def computed(to : int) {
    unsafe {
        goto to
        var source & = g_source
        source ++
        label 2:
        pass
    } finally {
        source += 10
    }
}

def computed_out_of_a_block(to : int) {
    unsafe {
        {
            goto to
            var source & = g_source
            source ++
        } finally {
            source += 10
        }
        label 4:
        pass
    }
}

def jumped_over_a_block(skip : bool) {
    {
        if (skip) {
            goto label 3
        }
        var bump <- $() {
            g_source ++
        }
        invoke(bump)
        label 3:
        pass
    } finally {
        invoke(bump)
    }
}

[export]
def main() {
    jumped_over_a_block(false)
    jumped_over(false)
    computed(2)
    computed_out_of_a_block(4)
}
