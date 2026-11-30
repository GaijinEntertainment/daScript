//! an iterator comprehension element takes no <-: the form yields
//! references and moves nothing
options gen2
expect 30151

[export]
def main {
    var src <- [[1], [2, 3]]
    var total = 0
    unsafe {
        for (x in [iterator for(y in src); <- y]) {
            total += length(x)
        }
    }
    print("{total}\n")
}
