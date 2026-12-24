//! A field cannot be both always written and optional.
options gen2
expect 30100:2

struct ConflictingPolicy {
    @always @optional value : int
    @always = false @always @optional other : int
}
