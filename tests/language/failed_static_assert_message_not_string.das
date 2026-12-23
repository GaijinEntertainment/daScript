//! a static_assert whose message is not a string does not compile
options gen2
expect 30227

def bad_message() {
    static_assert(false, 5)
}
