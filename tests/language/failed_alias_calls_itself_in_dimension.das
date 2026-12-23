//! an alias whose array dimension calls the alias itself does not
//! compile
options gen2
expect 30109:2, 30341:5

typedef Loop = int[(Loop(), Loop())]

def local_loop() {
    typedef Local = int[(Local(), Local())]
    return Local()
}
