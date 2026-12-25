options gen2

[cpp_layout]
struct HostLayout {
    Marker : int
    count : int
}

struct Marker {
    Marker : int
}

[export]
def layout_text(value : int) : string {
    let host = HostLayout(Marker = value, count = 2)
    let own = Marker(Marker = value)
    return "{host} {own}"
}
