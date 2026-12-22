options gen2

class ReportNode {
    value : int
    left : ReportNode?
    right : ReportNode?
}

var g_dag : ReportNode?
var g_ring : ReportNode?
var g_callbacks : array<lambda<() : int>>

[export]
def main() {
    for (i in range(6)) {
        var node = new ReportNode(value = i, left = g_dag, right = g_dag)
        g_dag = node
    }
    var a = new ReportNode(value = 100)
    var b = new ReportNode(value = 101)
    a.left = b
    b.left = a
    g_ring = a
    let captured = 123
    var callback <- @() : int { return captured; }
    g_callbacks |> push(callback)
    g_callbacks |> push(callback)
    heap_report()
    memory_report(false)
}
