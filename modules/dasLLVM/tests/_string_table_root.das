options gen2

enum Shade {
    amber
    beige
    coral
    denim
    ebony
    fawn
    garnet
    hazel
}

[never_inline, hint(noinline)]
def shade_words(shade : Shade) : string {
    if (shade == Shade.amber) return "a warm yellow resin"
    if (shade == Shade.beige) return "a pale sandy brown"
    if (shade == Shade.coral) return "a pink that leans orange"
    if (shade == Shade.denim) return "a worn indigo blue"
    if (shade == Shade.ebony) return "a black with a brown cast"
    if (shade == Shade.fawn) return "a light yellowish tan"
    if (shade == Shade.garnet) return "a dark red"
    return "a light brown with green in it"
}

var g_opaque_start = 0

[export]
def main {
    var total = 0
    for (i in range(g_opaque_start, 8)) {
        total += length(shade_words(unsafe(reinterpret<Shade>(i))))
    }
    print("WORDS total={total}\n")
}
