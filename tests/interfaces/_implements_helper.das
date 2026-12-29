options gen2
module _implements_helper shared public

require daslib/interfaces

[interface]
class ISized {
    def abstract size() : int
}

[implements(ISized)]
struct Sized {
    x : int
    def ISized`size() : int => x
}
