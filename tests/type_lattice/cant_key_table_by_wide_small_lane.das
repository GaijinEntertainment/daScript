//! A table keyed by a wide vector of 8- or 16-bit lanes must not
//! compile: only the 32-bit lane wide vectors hash as table keys.
options gen2
expect 30254

[export]
def main() {
    var tab : table<byte64; int>
    tab[byte64(1)] = 1
    print("{length(tab)}\n")
}
