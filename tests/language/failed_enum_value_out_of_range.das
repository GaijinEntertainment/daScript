//! an enumeration value its base type can not hold, written or
//! counted on, does not compile
options gen2
expect 30147:9

enum Written : uint8 {
    first
    second = 256
}

enum Counted : uint8 {
    last = 255
    after_last
}

enum SignedByte : int8 {
    high = 200
}

enum NegativeByte : uint8 {
    minus = -1
}

enum NegativeWord : uint {
    minus = -1
}

enum CountedSignedByte : int8 {
    last = 127
    after_last
}

enum CountedWord : uint {
    last = 0xffffffff
    after_last
}

enum CountedLong : int64 {
    last = 9223372036854775807l
    after_last
}

enum CountedUnsignedLong : uint64 {
    last = 0xfffffffffffffffful
    after_last
}
