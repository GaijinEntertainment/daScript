options gen2

struct ReportChild {
    x : int
    next : ReportChild?
}

struct ReportParent {
    value : int
    child : ReportChild?
}

struct ReportEnvelope {
    first : ReportParent
    child : ReportChild?
}

var a_alias : int?
var b_node : ReportParent?
var c_alias : ReportParent?
var d_node : ReportEnvelope?

[export]
def main() {
    b_node = new ReportParent(value = 7, child = new ReportChild(x = 5))
    d_node = new ReportEnvelope(child = new ReportChild(x = 9))
    unsafe {
        a_alias = addr(b_node.value)
    }
    unsafe {
        c_alias = addr(d_node.first)
    }
    memory_report(false)
}
