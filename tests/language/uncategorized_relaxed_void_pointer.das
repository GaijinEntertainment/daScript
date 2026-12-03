options gen2
options relaxed_void_pointer = true
require dastest/testing_boost public

struct RelaxedFoo {
    x : int
}

def relaxed_read_x(p : RelaxedFoo?) : int => p != null ? p.x : -1

def operator +(a, b : RelaxedFoo?) : int => a.x + b.x

[test(description = "under relaxed_void_pointer a void? value passes to a typed pointer parameter of a function, a user operator and an invoked block, and arrives as the same pointer")]
def test_relaxed_void_pointer(t : T?) {
    var q = new RelaxedFoo(x = 3)
    var v : void? = q
    t |> run("function argument") @(t : T?) {
        t |> equal(relaxed_read_x(v), 3)
    }
    t |> run("user operator argument") @(t : T?) {
        t |> equal(q + v, 6)
    }
    t |> run("invoked block argument") @(t : T?) {
        let read_x = $(p : RelaxedFoo?) : int {
            return p != null ? p.x : -1
        }
        t |> equal(invoke(read_x, v), 3)
    }
    t |> run("a null void? value arrives as null") @(t : T?) {
        var nv : void? = null
        t |> equal(relaxed_read_x(nv), -1)
    }
    unsafe {
        delete q
    }
}
