//! reading a private field or calling a private method of a class
//! from outside it does not compile
// private member access violations
// verifies the compiler rejects direct access to private fields and
// methods from outside the class
options gen2
expect 30805, 30900:4

class A {
    private name : string
    def A(n : string) {
        name = n
    }
    def private func() {
        feint("123")
    }
    def bang {
        func()
    }
}

[export]
def main {
    var a = new A()
    // 30503: can't access private field name of A? outside of member
    // functions.
    a.name = "boo"
    // 30503: can't access private field name of A? outside of member
    // functions.
    let name = a?.name ?? "boo"
    // 30503: can't access private field func of A? outside of member
    // functions.
    a->func()
                                    //  30301: casting to undefined type auto
    a->bang()
}

struct PrivateInStruct {
    private secret : int
    items : array<int>
}

def poke_through_local_function(var s : PrivateInStruct) {
    let poke = @@(var s2 : PrivateInStruct) : void {
        s2.secret = 5           // 30900: a @@ function is not a generated clone
    }
    poke |> invoke(s)
}
