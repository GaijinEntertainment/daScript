//! a derived class finalizer that never calls delete super.self,
//! while an ancestor has a finalizer, a class method or a free
//! function, does not compile
// Derived finalizer must call `delete super.self` when an ancestor
// has a finalizer.
options gen2
expect 30308:3

class Base {
    def operator delete {
        feint("base finalizer\n")
    }
}

class Derived : Base {
    def operator delete {
        // 30308: class finalizer does not call delete super.self on every
        // control-flow path
        feint("derived finalizer\n")
    }
}

class FreeBase {
}

def finalize(var self : FreeBase) {
    feint("free finalizer {self.__rtti == null}\n")
}

class FreeDerived : FreeBase {
    def operator delete {                           // 30308: the same
        feint("derived finalizer\n")
    }
}

class DefaultedBase {
}

def finalize(var self : DefaultedBase; twice : bool = false) {
    feint("free finalizer {self.__rtti == null} {twice}\n")
}

class DefaultedDerived : DefaultedBase {
    def operator delete {                           // 30308: the same
        feint("derived finalizer\n")
    }
}

[export]
def main {
    var d = new Derived()
    unsafe {
        delete d
    }
}
