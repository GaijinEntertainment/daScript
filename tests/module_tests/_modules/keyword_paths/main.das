//! Each require path below has a keyword as one of its pieces.
options gen2

require struct/kwpath_first
require sub/include/kwpath_middle
require include.kwpath_include
require sub.options.kwpath_dotted
require sub/var

[export]
def test {
    assert(kwpath_first::value() == 1)
    assert(kwpath_middle::value() == 2)
    assert(kwpath_include::value() == 4)
    assert(kwpath_dotted::value() == 8)
    assert(last_piece_value() == 16)
    return true
}
