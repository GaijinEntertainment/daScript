options gen2
options multiple_contexts
// AOT does not compile the two programs
options no_aot

require dastest/testing_boost public
require daslib/ast
require daslib/decs_boost
require daslib/debugger
require daslib/rtti

var private state : uint8[65536]

def private run_program(t : T?; name : string; blk : block<(var context : Context) : void>) {
    var inscope access <- make_file_access("")
    using() $(var group : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            compile_file("{get_das_root()}/tests/decs/{name}", access, unsafe(addr(group)), cop) $(ok; program; issues) {
                t |> success(ok, "{issues}")
                return if (!ok)
                simulate(program) $(sok; context; errors) {
                    t |> success(sok, "{errors}")
                    return if (!sok)
                    invoke(blk, *context)
                }
            }
        }
    }
}

def private load(t : T?; name : string; var size : int&; expected : string) {
    run_program(t, name) $(var context) {
        var text : string
        unsafe {
            invoke_in_context(context, "load", addr(state[0]), addr(size), addr(text))
        }
        t |> equal(expected, text)
    }
}

[test(description = "another program keeps the values, follows its templates and lets entities of a removed template wait")]
def test_reload(t : T?) {
    t |> run("save in one program, load in the next, go back") @(t : T?) {
        var size = 0
        run_program(t, "_reload_before.das") $(var context) {
            unsafe {
                invoke_in_context(context, "save", addr(state[0]), addr(size))
            }
        }
        return if (t.failed)
        load(t, "_reload_after.das", size, "target 7 1{VEC_SEP}2{VEC_SEP}3 9007199254740993 3
numbers [ 1, 2, 3]
body ( new, 5000000001, [ ( arm, 2, 0.5)])
limbs ( [ 8, 9], [ ( , 1, 0.5), ( leg, 0, 0.5)])
broken ( ( , 0, 0.5)) ( other, 1.5, [ ( , 4, 0.5)]) ( \{\})
marks ( \{ m => 6\}) ( ( 2, 1)) 2 7 0 0 [ small, small] true true true
loot [] []
enemy 0x2 9{VEC_SEP}9{VEC_SEP}9 200 4 \{\} 10
enemy 0x3 9{VEC_SEP}9{VEC_SEP}9 50 3 \{ x => 4\} 10
slow enemy 0x5 30 10
bullet false
next ( 0x1, 2) 1
component 'Enemy_place' lost values, 'string' is now another type
component 'broken' lost values, '_reload_program::Broken' is now another type
component 'color' is removed, no component uses its type 'string'
component 'cut' lost values, '_reload_program::Cut' is now another type
component 'ids' lost values, '_reload_program::Ids' is now another type
component 'keys' lost values, '_reload_program::Keys' is now another type
component 'kinds' lost values, '_reload_program::Kinds' is now another type
component 'loot' lost values, 'variant<sizes:array<_reload_program::Size>;part:_reload_program::Part>' is now another type
component 'pair' lost values, '_reload_program::Pair' is now another type
component 'purse' lost values, '_reload_program::Purse' is now another type
component 'sizes' lost values, 'array<_reload_program::Size>' is now another type
component 'spoils' lost values, 'variant<sizes:array<_reload_program::Size>;part:_reload_program::Part>' is now another type
decs_template _reload_program::Bullet is removed, its entities wait for it
decs_template _reload_program::Trail is removed, its entities wait for it")
        load(t, "_reload_before.das", size, "bullet 0x4 7 0.5 true true
enemy 0x2 here 100 2 \{\} 5
enemy 0x3 here 50 3 \{ x => 4\} 5
slow enemy 0x5 30
component 'broken' lost values, '_reload_program::Broken' is now another type
component 'kinds' lost values, '_reload_program::Kinds' is now another type
component 'loot' lost values, 'variant<sizes:array<_reload_program::Size>;part:_reload_program::Part>' is now another type
component 'new' is removed, no component uses its type '_reload_program::New'
component 'pair' lost values, '_reload_program::Pair' is now another type
component 'purse' lost values, '_reload_program::Purse' is now another type
component 'sizes' lost values, 'array<_reload_program::Size>' is now another type
component 'spoils' lost values, 'variant<sizes:array<_reload_program::Size>;part:_reload_program::Part>' is now another type
component 'value' is removed, no component uses its type 'double'")
    }
}
