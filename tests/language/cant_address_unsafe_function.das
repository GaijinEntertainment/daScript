//! `@@` of a function marked [unsafe_operation], and of a generic
//! instance that got the mark from an unsafe `operator :=`, does not
//! compile outside an unsafe block
expect 31013:3

options gen2

[unsafe_operation]
def wipe(var x : int&) {
    x = 0
}

struct Vault {
    v : int
}

[unsafe_operation]
def operator :=(var a : Vault; b : Vault) {
    a.v = b.v
}

[export]
def main {
    var a = 5
    let plain = @@wipe
    let typed = @@ < (var x : int&) : void > wipe
    let cloner = @@ < (var d : array<Vault>; s : array<Vault>) : void > clone
    var from, to : array<Vault>
    invoke(plain, a)
    invoke(typed, a)
    invoke(cloner, to, from)
    print("{a} {length(to)}\n")
}
