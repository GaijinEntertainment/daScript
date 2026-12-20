options gen2
options log_nodes = true

require daslib/apply

struct NodePair {
    a : int
    b : int
}

[sideeffects]
def only_b(p : NodePair) : int {
    var sum = 0
    apply(p) $(name, field) {
        static_if (name == "b") {
            sum += field
        }
    }
    return sum
}

[sideeffects]
def only_b_annotated(p : NodePair) : int {
    var sum = 0
    apply(p) $ [unused_argument(name)] (name, field) {
        static_if (name == "b") {
            sum += field
        }
    }
    return sum
}

[export]
def main() {
    print("only_b {only_b(NodePair(a = 3, b = 4))}\n")
    print("only_b_annotated {only_b_annotated(NodePair(a = 5, b = 6))}\n")
}
