//! an abstract method called with an argument name it does not have
//! does not compile
options gen2
expect 30341

class Shape {
    def abstract area(scale : int) : int
}

def bad_call(var shape : Shape?) {
    return shape->area([factor = 1])
}
