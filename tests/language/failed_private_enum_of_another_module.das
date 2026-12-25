//! a value of a private enumeration or bitfield of another module
//! does not compile
options gen2
expect 30838:2, 30808:2

require _private_enum_helper

[export]
def main() {
    print("{int(HiddenMode.fast)} {int(HiddenFlags.second)}\n")
}
