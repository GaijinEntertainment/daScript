//! an entry of a temporary table is temporary in a loop, as an
//! element of a temporary array is: it can't be stored by =, pushed
//! or passed to an argument of the regular type; a number can. The
//! helper that copies a key for the clone of a table is private
options gen2
expect 30915:7, 30341:4, 30343:1, 31025:1

struct Item {
    text : string
}

var g_text : string
var g_item : Item
var g_number : int
var g_pair : tuple<int; string>

def takes_an_item(_item : Item) {
    print("item\n")
}

def keeps_entries(tab : table<string; Item>#) {
    var texts : array<string>
    for (key, value in keys(tab), values(tab)) {
        g_text = key
        g_item = value
        texts |> push(key)
        takes_an_item(value)
    }
    for (entry in each_kv(tab)) {
        g_text = entry.key
        g_item = entry.value
    }
}

def keeps_an_entry_beside_a_number(tab : table<int; string>#) : array<string> {
    for (entry in each_kv(tab)) {
        g_text = entry.value
    }
    for (value in values(tab)) {
        g_pair = (1, value)
    }
    return <- [for (value in values(tab)); value]
}

def keeps_from_a_set(names : table<string>#) {
    for (name in keys(names)) {
        g_text = name
    }
}

def keeps_numbers(tab : table<int; int>#) {
    for (key, value in keys(tab), values(tab)) {
        g_number = key + value
    }
}

def keeps_an_item(item : Item#) : Item {
    return _table_key_clone(item)
}

[export]
def main {
    unsafe {
        keeps_entries(reinterpret<table<string; Item>#>({ "a" => Item(text = "b") }))
        print("{keeps_an_entry_beside_a_number(reinterpret<table<int; string>#>({ 1 => "a" }))}\n")
        keeps_from_a_set(reinterpret<table<string>#>({ "a" }))
        keeps_numbers(reinterpret<table<int; int>#>({ 1 => 2 }))
    }
}
