//! delete super.self does not compile without a base class or a
//! finalizer above, outside operator delete, or in any other
//! misplaced form; delete of a struct needs unsafe for a pointer it
//! finalizes itself, not for one an ancestor's finalize deletes, and
//! needs it again after an unsafe delete of the same type, also in a
//! var inscope
options gen2
expect 30144:2, 30808:7, 30827, 30829, 30838:7, 30920:3, 31009:13

class Base {
}

// 1. no base class
class NoParent {
    def operator delete {
        delete super.self                           // 31002: no base class
    }
}

// 2. not inside a finalizer: regular class method
class DerivedA : Base {
    def bad_method() {
        delete super.self                           // 31002: not in operator delete
    }
}

// 3. not inside a finalizer: free function
def free_not_finalizer {
    delete super.self                               // 31002: not in operator delete
}

// 4. finalize with more than 1 argument
struct StructX {
    v : int
}

struct StructY : StructX {
    w : int
}

def finalize(var self : StructY, extra : int) {     // 2 args
    delete super.self                               // 31002: not a finalizer
}

// 5. first arg not named 'self'
struct StructZ : StructX {
    z : int
}

def operator delete(var x : StructZ) {              // arg name 'x'
    delete super.self                               // 31002: first arg must be 'self'
}

// 6. first arg isn't a structure type
def finalize(var self : int) {                      // int, not struct
    delete super.self                               // 31002: must be a structure type
}

struct Owner {
    held : StructX?
}

def finalize(var self : Owner) {
    unsafe {
        delete self.held
    }
}

struct QuietOwner : Owner {
    n : int
}

struct LoudOwner : Owner {
    own : StructX?
    @do_not_delete borrowed : StructX?
}

struct BorrowingOwner : Owner {
    @do_not_delete borrowed : StructX?
}

struct Plain {
    held : StructX?
}

struct DerivedPlain : Plain {
    n : int
}

struct Lone {
    held : StructX?
}

struct Unfinalized : Plain {
    n : int
}

def finalize(var self : Unfinalized) {
    delete super.self                               // 30829: no finalizer above
}

struct Nested {
    plain : Plain
}

variant Choice {
    held : StructX?
    n : int
}

def delete_again {
    var plain : Plain
    var nested : Nested
    var loud : LoudOwner
    var pair : tuple<int; StructX?>
    var choice : Choice
    var ptr : Plain?
    unsafe {
        delete plain
        delete nested
        delete loud
        delete pair
        delete choice
        delete ptr
    }
    delete plain                                    // 31009
    delete nested                                   // 31009
    delete loud                                     // 31009
    delete pair                                     // 31009
    delete choice                                   // 31009
    delete ptr                                      // 31009
    var quiet : QuietOwner
    delete quiet
    delete quiet
}

def inscope_deletes_too(var callback : lambda<() : void>) {
    unsafe {
        var inscope first : Plain?
    }
    var inscope second : Plain?                     // 31009
    var inscope holder : Plain                      // 31009
    var inscope quiet : QuietOwner
    var pair : tuple<int; lambda<() : void>>
    delete callback                                 // 31009
    delete pair                                     // 31009
}

[export]
def main {
    var quiet : QuietOwner
    delete quiet
    var borrowing : BorrowingOwner
    delete borrowing
    var loud : LoudOwner
    delete loud                                     // 31009: its own pointer
    var plain : Plain
    unsafe {
        delete plain
    }
    var derived : DerivedPlain
    delete derived                                  // 31009: the finalizer above is generated
    var lone : Lone
    delete lone                                     // 31009: a pointer, no ancestor
}
