options gen2
options multiple_contexts

require UnitTest
require dastest/testing_boost public
require _string_clone_init_helper

typedef distinct Root = string

var global_source = get_das_root()
var global_clone := global_source

[test(description = "under multiple_contexts a local string or distinct string initialized with := gets its own copy of the bytes, not the source pointer")]
def test_string_clone_local_init_multiple_contexts(t : T?) {
    t |> run("string := local initialization clones with multiple_contexts") @(t : T?) {
        let source = get_das_root()
        let cloned := source
        t |> equal(cloned, source)
        t |> success(!same_string_storage(cloned, source))
    }
    t |> run("a distinct string") @(t : T?) {
        let source = Root(get_das_root())
        let cloned := source
        t |> equal(*cloned, *source)
        t |> success(!same_string_storage(*cloned, *source))
    }
}

[test(description = "under multiple_contexts a global string initialized with := gets its own copy of the bytes, not the source pointer")]
def test_string_clone_global_init_multiple_contexts(t : T?) {
    t |> run("string := global initialization clones with multiple_contexts") @(t : T?) {
        t |> equal(global_clone, global_source)
        t |> success(!same_string_storage(global_clone, global_source))
    }
}

[test(description = "under multiple_contexts a clone of a table, temporary or not, gets its own copy of every string key, a distinct string included")]
def test_table_clone_copies_string_keys_multiple_contexts(t : T?) {
    let source = get_das_root()
    let by_text <- { source => 1 }
    let by_root <- { Root(source) => 1 }
    let texts <- { source }
    unsafe {
        let text_clones <- [clone_to_move(by_text),
            clone_to_move(reinterpret<table<string; int>#>(by_text))]
        for (copy in text_clones) {
            for (key in keys(copy)) {
                t |> equal(key, source)
                t |> success(!same_string_storage(key, source))
            }
        }
        let root_clones <- [clone_to_move(by_root),
            clone_to_move(reinterpret<table<Root; int>#>(by_root))]
        for (copy in root_clones) {
            for (key in keys(copy)) {
                t |> equal(*key, source)
                t |> success(!same_string_storage(*key, source), "a distinct string")
            }
        }
    }
    let set_clone := texts
    for (key in keys(set_clone)) {
        t |> success(!same_string_storage(key, source), "a table without values")
    }
}
