//! a generic that takes auto(TT)# does not take a regular value: the
//! call finds no function
options gen2
expect 30341:2

struct Part {
    text : string
}

def takes_a_temporary(_from : auto(TT)#) {
    print("temporary\n")
}

[export]
def main {
    var part : Part
    takes_a_temporary(part)
    let list <- [Part()]
    takes_a_temporary(list)
    part.text = "used"
}
