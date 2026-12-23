//! a struct method whose default argument calls the method itself
//! does not compile: the recursive default cannot resolve
expect 30161
struct v {
    def var0(var0 = 0; r = var0([var0=0])) {}
}
