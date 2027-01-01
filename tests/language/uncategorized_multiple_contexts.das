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
