//! := on a simple type picks its operator as a call does, at an
//! initialization too: one that writes its source takes neither a
//! constant nor a temporary, and a string is not copied instead
options gen2
options multiple_contexts
expect 30341:3

typedef distinct Handle = int

def operator :=(var dst : Handle&; var src : Handle&) {
    dst = src
    src = Handle(0)
}

typedef distinct Title = string

def operator :=(var dst : Title&; var src : Title&) {
    dst = Title("{*src}")
    src = Title("")
}

def titles(title : Title; brief : Title#) {
    var copy : Title
    copy := title                       // 30341
    copy := brief                       // 30341
    let made := title                   // 30341
    let made_of_brief := brief          // 30341
    print("{*copy} {*made} {*made_of_brief}\n")
}

[export]
def main {
    let handle = Handle(1)
    let made := handle                  // 30341
    print("{*made}\n")
}
