options gen2
options auto_inline_functions = false
// lint-skip-file: test_lint038_sites expects each marked line

struct Cell {
    a : int
    b : int
}

struct Layer {
    rows : array<int>
}

struct Net {
    layers : array<Layer>
    cells : array<Cell>
    spare : array<Cell>
}

def bad_push(var cells : array<Cell>) {
    cells |> push(cells[0])                     // LINT038
}

def bad_push_at(var cells : array<Cell>) {
    cells |> push(cells[1], 0)                  // LINT038
}

def bad_push_clone(var layers : array<Layer>) {
    layers |> push_clone(layers[0])             // LINT038
}

def bad_field(var net : Net) {
    net.layers |> push_clone(net.layers[0])     // LINT038
}

def bad_pointer(var net : Net?) {
    net.cells |> push(net.cells[0])             // LINT038
}

def bad_loop(var net : Net; n : int) {
    for (i in range(n)) {
        net.cells |> push(net.cells[i])         // LINT038
    }
}

def bad_inner_array(var rows : array<array<Cell>>) {
    rows[0] |> push(rows[0][1])                 // LINT038
}

def bad_long_index(var rows : array<array<Cell>>) {
    rows[0l] |> push(rows[0l][1])               // LINT038
    rows[1ul] |> push(rows[1ul][0])             // LINT038
}

def bad_emplace(var layers : array<Layer>) {
    layers |> emplace(layers[0])                // LINT038
}

def bad_emplace_int(var xs : array<int>) {
    xs |> emplace(xs[0])                        // LINT038
}

def bad_resize_and_init(var cells : array<Cell>) {
    cells |> resize_and_init(8, cells[0])       // LINT038
}

def ok_resize_and_init(var cells : array<Cell>; var xs : array<int>) {
    let first = cells[0]
    cells |> resize_and_init(8, first)
    xs |> resize_and_init(8, xs[0])
}

def ok_push_local(var cells : array<Cell>) {
    let first = cells[0]
    cells |> push(first)
}

def ok_push_clone_local(var layers : array<Layer>) {
    var inscope first := layers[0]
    layers |> push_clone(first)
}

def ok_emplace_local(var layers : array<Layer>) {
    var first <- layers[0]
    layers |> emplace(first)
}

def ok_by_value(var xs : array<int>; var names : array<string>) {
    xs |> push(xs[0])
    names |> push(names[0])
}

def ok_other_array(var cells : array<Cell>; from : array<Cell>) {
    cells |> push(from[0])
}

def ok_other_variable(var net : Net; other : Net) {
    net.cells |> push(other.cells[0])
}

def ok_other_field(var net : Net) {
    net.cells |> push(net.spare[0])
}

def ok_other_inner_array(var rows : array<array<Cell>>) {
    rows[0] |> push(rows[1][0])
}

//! a push of this module, not the builtin one: it copies the cell
//! before it grows the array
def push(var cells : array<Cell>; cell : Cell; twice : bool) {
    let copy = cell
    cells |> push(copy)
    if (twice) {
        cells |> push(copy)
    }
}

def ok_own_push(var cells : array<Cell>) {
    cells |> push(cells[0], true)
}

//! the rule reads the pushed expression itself: a reference local
//! bound to the element is the same defect and is not reported
def not_traced(var cells : array<Cell>) {
    unsafe {
        var first & = cells[0]
        cells |> push(first)
    }
}
