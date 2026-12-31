options gen2

require daslib/export_c

// built as `fileinfo`: the C names are then fileinfo_constructor and
// fileinfo_destructor

[export_c]
def constructor(n : int) : int => 100 / n

[export_c]
def destructor(n : int) : int => 200 / n
