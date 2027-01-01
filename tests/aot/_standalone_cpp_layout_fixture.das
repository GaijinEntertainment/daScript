options gen2

[cpp_layout]
struct HostLayout {
    Marker : int
    count : int
}

struct Marker {
    Marker : int
}

[cpp_layout]
class Stepper {
    def Marker(x : int) : int {
        return x + 1
    }
}

[export]
def layout_text(value : int) : string {
    let host = HostLayout(Marker = value, count = 2)
    let own = Marker(Marker = value)
    var stepper = new Stepper()
    return "{host} {own} {stepper->Marker(value)}"
}
