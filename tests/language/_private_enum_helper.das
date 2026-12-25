options gen2
module _private_enum_helper shared public

enum private HiddenMode {
    fast = 3
}

bitfield private HiddenFlags {
    first
    second
}

def hidden_total() : int => int(HiddenMode.fast) + int(HiddenFlags.second)
