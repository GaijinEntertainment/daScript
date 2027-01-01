//! a temporary value of a distinct string or pointer is refused where
//! a temporary string or pointer is, and a regular one by an argument
//! that takes a temporary one; a distinct number is not. The helpers
//! of the table functions, which go around these checks, are private
options gen2
expect 30915:3, 30932:3, 30341:5, 30343:1

typedef distinct Name = string
typedef distinct Handle = int?
typedef distinct Number = int

struct Record {
    name : Name
    handle : Handle
}

def takes_a_name(_name : Name) {
    print("name\n")
}

def takes_a_temporary_name(_name : Name#) {
    print("temporary name\n")
}

def returns_a_name(name : Name#) : Name {
    return name
}

def stores_a_name(name : Name#) {
    var record : Record
    record.name = name
    var copy : Name
    copy = name
    var names : array<Name>
    names |> push(name)
    var by_name : table<Name; int>
    unsafe(by_name[name]) = 1
    takes_a_name(name)
}

def stores_a_handle(handle : Handle#) {
    var record : Record
    record.handle = handle
    var handles : table<Handle; int>
    unsafe(handles[handle]) = 1
    handles |> insert(handle, 1)
}

def stores_a_number(number : Number#) : Number {
    var numbers : table<Number; int>
    unsafe(numbers[number]) = 1
    return number
}

def slot_of_a_local_table() : int? {
    var tab : table<string; int>
    _table_temp_key_plain("key")
    return _table_temp_key_slot(tab, "key")
}

[export]
def main {
    unsafe {
        stores_a_name(reinterpret<Name#>(Name("name")))
        takes_a_temporary_name(Name("name"))
        print("{*returns_a_name(reinterpret<Name#>(Name("name")))}\n")
        stores_a_handle(reinterpret<Handle#>(Handle(null)))
        print("{*stores_a_number(reinterpret<Number#>(Number(1)))}\n")
    }
}
