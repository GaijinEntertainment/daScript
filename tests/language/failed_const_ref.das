//! writing to const values, moving to or from const, copying
//! incompatible types, const pointer writes and const table indexing
//! do not compile
// const ref restrictions
// comprehensive const-correctness checks: writing to const values,
// moving to/from const, copying incompatible types, const pointers,
// const table indexing, and cross-module type incompatibility
options gen2
require _helper_foo

expect 30341:3, 30343, 30910, 30915:3, 30934, 30941:3, 30950, 30952:5     // passThrough

def const_iter(var a : table<string; int>) {
    for (k, v in keys(a), values(a)) {
        k = "foo"       // this is actually ok, its a temp variable
        v = 1           // this one okay
    }
}

def add(a : int const&; b : int) {
    a += b              // 30504: numeric operator += left side can't be constant.
}

def set(a : string const&; b : string) {
    // 30504: can't write to a constant value, string const& = string
    // const&
    a = b
}

def move_ar(a : array<int> const; b : array<int>) {
    // 30505: can't move to a constant value, array<int> const <-
    // array<int> const
    a <- b
}

struct Foo {
    a : int
    b : int const
}

struct TestObjectFoo {
    a : int
}

struct Pointing {
    to : int?
    items : array<int>
}

struct ConstPointing {
    pointing : Pointing const   // 30915: type can't be cloned from const type
}

def clone_const_field(var a, b : ConstPointing) {
    b := a
}

def setFoo(var f : Foo) {
    f.a = 0
}

def setFooPtr(var f : Foo?) {
    f.a = 0
}

def goodPassThrough(var a : int?) : int const? {
    return a            // fine
}

def passThrough(a : int? const) : int? {
    // error[30102]: incompatible return type, expecting int?, passing
    // int? const
    return a
}

def test {
    {
        var a : array<int> const
        a[0] = 5        // 30504: can't write to a constant value, int const& = int const
    }
    {
        var an : Foo
        an.a = 1
        an.b = 2        // 30504: can't write to a constant value, int const& = int const
    }
    {
        var ac : Foo const
        ac.a = 3        // 30504: can't write to a constant value, int const& = int const
        ac.b = 4        // 30504: can't write to a constant value, int const& = int const
    }
    {
        var pa : Foo const?
        var pb : Foo?
        setFoo(deref(pa))    // 30304: no matching functions or generics setFoo ( Foo const& )
        setFoo(deref(pb))
        // 30304: no matching functions or generics setFooPtr ( Foo const?&
        // -const )
        setFooPtr(pa)
        setFooPtr(pb)
    }
    {
        var a : table<string; int>
        var b : table<string; int> const
        unsafe(a["key"])++
        unsafe(b["key"])++      // 30106: can't index in the constant table, use find instead
    }
    {
        var a : int?
        var b : int const?
        a = b
    }
    {
        var a, b : table<string; int>
        var c : table<string; int> const
        var d : int
        // 30303: can only copy compatible type, int?& -const = int const?&
        // -const
        a = b
                        // 30507: this type can't be copied, table<string;int>& -const =
                        // table<string;int>& -const
        a <- b
        // 30505: can't move to a constant value, table<string;int> const&
        // -const <- table<string;int>& -const
        c <- a
        // 30508: can't move compatible type, table<string;int> const& -const
        // <- int& -const
        c <- d
    }
    {
        var a, b : int
        a <- b
        a = b
    }
    {
        var a : ::TestObjectFoo
        var b : _helper_foo::TestObjectFoo
        // 30303: can only copy compatible type, TestObjectFoo& -const =
        // _helper_foo::TestObjectFoo& -const
        a = b
    }
}

def push_through_const_ref {
    var a : array<int>
    let r & = a
    r |> push(5)        // 30341: no matching functions or generics
}
