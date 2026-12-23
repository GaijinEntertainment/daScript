//! a local typedef whose dimension does not resolve is an error, also
//! when nothing uses it
options gen2
expect 30109:2, 30838:2

def unknown_name() {
    typedef Alias = Elem[Elem[Index]]
}

def unknown_loop_source() {
    typedef Alias = int[[for(x in Elem); x]]
}
