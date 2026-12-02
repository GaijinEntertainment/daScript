//! A postfix ++ on a constant must not compile, and the error names
//! the operator as written.
options gen2

expect 30905

[export]
def main {
    let fixed = 5
    fixed++
    print("{fixed}\n")
}
