// Fixture for uncategorized_no_aot.das - fails to compile:
// [try_inline] on a function that another annotation splices always,
// or never, in either order.
expect 20800:4

options gen2

[try_inline, inline]
def always(x : int) : int => x + 1

[inline, try_inline]
def always_first(x : int) : int => x + 1

[try_inline, never_inline]
def never(x : int) : int => x + 1

[never_inline, try_inline]
def never_first(x : int) : int => x + 1

[export]
def main() {
    print("{always(1)} {always_first(1)} {never(1)} {never_first(1)}\n")
}
