options gen2
options auto_inline_functions = false

def long_rows(var src : array<array<int>>) : array<array<int>> {
    var rows : array<array<int>>
    for (x in src) {
        if (length(x) > 1) {
            rows |> push_clone(x)
        }
    }
    return <- rows
}

def doubled_values(src : array<int>) : array<int> {
    var doubled : array<int>
    for (x in src) {
        if (x > 1) {
            doubled |> push_clone(x * 2)
        }
    }
    return <- doubled
}

def push(var rows : array<auto(T)>; var row : T&; moving : bool) {
    rows |> emplace(row)
}

def moved_rows(var src : array<array<int>>) : array<array<int>> {
    var moved : array<array<int>>
    for (x in src) {
        moved |> push(x, true)
    }
    return <- moved
}

struct Counter {
    id : int
}

def operator :=(var dst : Counter&; src : Counter) {
    dst.id = src.id + 100
}

struct NamedCounter {
    counter : Counter
}

def counted_rows(src : array<NamedCounter>) : array<NamedCounter> {
    var counted : array<NamedCounter>
    for (x in src) {
        counted |> push_clone(x)
    }
    return <- counted
}

def counter_pointers(var src : array<Counter?>) : array<Counter?> {
    var pointers : array<Counter?>
    for (x in src) {
        pointers |> push_clone(x)
    }
    return <- pointers
}

def copied_counters(src : array<Counter>) : array<Counter> {
    var copied : array<Counter>
    for (x in src) {
        copied |> push(x)
    }
    return <- copied
}

def operator :=(var dst : tuple<auto(TT); int>&; src : tuple<TT; int>) {
    dst._0 := src._0
    dst._1 = src._1 + 100
}
