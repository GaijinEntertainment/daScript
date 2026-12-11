options gen2
options log_nodes = true

struct FusedLink {
    pad : int
    x : int
}

[sideeffects]
def fused_add(a, b : int) : int => a + b

[sideeffects, unsafe_deref]
def fused_field_less(a, b : FusedLink?) : bool => a.x < b.x

[sideeffects, unsafe_deref]
def fused_field_through_reference(p : FusedLink?&) : int => p.x

[sideeffects]
def fused_if_less(a, b : int) : int {
    if (a < b) {
        return 1
    } else {
        return 2
    }
}

[sideeffects]
def fused_element_copy(var dst : array<int>; src : array<int>; i, j : int) {
    dst[i + 1] = src[j + 1]
}

enum FusedKind {
    one
    two
}

enum FusedSmall : uint8 {
    one
    two
}

[sideeffects]
def fused_enum_equal(a, b : FusedKind) : bool => a == b

[sideeffects]
def fused_enum_if(a : FusedSmall) : int {
    if (a != FusedSmall.two) {
        return 1
    } else {
        return 2
    }
}

enum FusedSigned8 : int8 {
    one
    two
}

enum FusedSigned16 : int16 {
    one
    two
}

enum FusedUnsigned16 : uint16 {
    one
    two
}

enum FusedSigned64 : int64 {
    one
    two
}

enum FusedUnsigned64 : uint64 {
    one
    two
}

[sideeffects]
def fused_kind_differs(a : FusedKind) : bool => a != FusedKind.two

[sideeffects]
def fused_signed8_equal(a, b : FusedSigned8) : bool => a == b

[sideeffects]
def fused_signed8_differ(a, b : FusedSigned8) : bool => a != b

[sideeffects]
def fused_unsigned8_is_two(a : FusedSmall) : bool => a == FusedSmall.two

[sideeffects]
def fused_signed16_equal(a, b : FusedSigned16) : bool => a == b

[sideeffects]
def fused_signed16_differ(a, b : FusedSigned16) : bool => a != b

[sideeffects]
def fused_unsigned16_is_two(a : FusedUnsigned16) : bool => a == FusedUnsigned16.two

[sideeffects]
def fused_unsigned16_is_not_two(a : FusedUnsigned16) : bool => a != FusedUnsigned16.two

[sideeffects]
def fused_signed64_equal(a, b : FusedSigned64) : bool => a == b

[sideeffects]
def fused_signed64_differ(a, b : FusedSigned64) : bool => a != b

[sideeffects]
def fused_unsigned64_is_two(a : FusedUnsigned64) : bool => a == FusedUnsigned64.two

[sideeffects]
def fused_unsigned64_is_not_two(a : FusedUnsigned64) : bool => a != FusedUnsigned64.two

[export]
def main {
    var first = FusedLink(x = 1)
    var second = FusedLink(x = 2)
    var p = unsafe(addr(first))
    var dst <- [1, 2, 3]
    let src <- [4, 5, 6]
    fused_element_copy(dst, src, 0, 1)
    let less = fused_field_less(p, unsafe(addr(second)))
    let field = fused_field_through_reference(p)
    let kinds = fused_enum_equal(FusedKind.two, FusedKind.two)
    print("fused {fused_add(1, 2)} {less} {field} {fused_if_less(1, 2)} {dst[1]}\n")
    print("enums {kinds} {fused_enum_if(FusedSmall.one)}\n")
    var widths = 0
    if (fused_kind_differs(FusedKind.one)) {
        widths ++
    }
    if (fused_signed8_equal(FusedSigned8.two, FusedSigned8.two)) {
        widths ++
    }
    if (fused_signed8_differ(FusedSigned8.one, FusedSigned8.two)) {
        widths ++
    }
    if (fused_unsigned8_is_two(FusedSmall.two)) {
        widths ++
    }
    if (fused_signed16_equal(FusedSigned16.two, FusedSigned16.two)) {
        widths ++
    }
    if (fused_signed16_differ(FusedSigned16.one, FusedSigned16.two)) {
        widths ++
    }
    if (fused_unsigned16_is_two(FusedUnsigned16.two)) {
        widths ++
    }
    if (fused_unsigned16_is_not_two(FusedUnsigned16.one)) {
        widths ++
    }
    if (fused_signed64_equal(FusedSigned64.two, FusedSigned64.two)) {
        widths ++
    }
    if (fused_signed64_differ(FusedSigned64.one, FusedSigned64.two)) {
        widths ++
    }
    if (fused_unsigned64_is_two(FusedUnsigned64.two)) {
        widths ++
    }
    if (fused_unsigned64_is_not_two(FusedUnsigned64.one)) {
        widths ++
    }
    print("widths {widths}\n")
}
