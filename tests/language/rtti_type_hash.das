options gen2

require dastest/testing_boost public
require daslib/ast
require daslib/rtti
require daslib/debugger
require daslib/fio

def private state_source(fields : string; annotation : string = "";
                         colors : string = "red, green") : string {
    return ("options gen2\n" +
        "require daslib/rtti\n" +
        "{annotation}\n" +
        "struct State \{\n" +
        "{fields}" +
        "\}\n" +
        "enum Color \{ {colors} \}\n" +
        "struct Node \{\n" +
        "    next : Node?\n" +
        "    state : State?\n" +
        "\}\n" +
        "var public g_state : uint64\n" +
        "var public g_states : uint64\n" +
        "var public g_node : uint64\n" +
        "var public g_color : uint64\n" +
        "[export]\n" +
        "def fill \{\n" +
        "    unsafe \{\n" +
        "        g_state = typeinfo rtti_typeinfo(type<State>).hash\n" +
        "        g_states = typeinfo rtti_typeinfo(type<array<State>>).hash\n" +
        "        g_node = typeinfo rtti_typeinfo(type<Node>).hash\n" +
        "        g_color = typeinfo rtti_typeinfo(type<Color>).hash\n" +
        "    \}\n" +
        "\}\n")
}

struct StateHashes {
    state : uint64
    states : uint64
    node : uint64
    color : uint64
}

def private hashes_of(t : T?; name, source : string) : StateHashes {
    var res : StateHashes
    let path = path_join(test_temp_dir(), name)
    fwrite(path, source)
    var inscope access <- make_file_access("")
    using() $(var mg : ModuleGroup) {
        using() $(var cop : CodeOfPolicies) {
            cop.threadlock_context = true
            compile_file(path, access, unsafe(addr(mg)), cop) $(ok; program; issues) {
                t |> success(ok, "{name} compiles: {issues}")
                if (ok) {
                    simulate(program) $(sok; ctx; serrors) {
                        t |> success(sok, "{name} simulates: {serrors}")
                        if (sok) {
                            unsafe {
                                invoke_in_context(ctx, "fill")
                                res.state = *reinterpret<uint64?>(
                                    get_context_global_variable(ctx, "g_state"))
                                res.states = *reinterpret<uint64?>(
                                    get_context_global_variable(ctx, "g_states"))
                                res.node = *reinterpret<uint64?>(
                                    get_context_global_variable(ctx, "g_node"))
                                res.color = *reinterpret<uint64?>(
                                    get_context_global_variable(ctx, "g_color"))
                            }
                        }
                    }
                }
            }
        }
    }
    return res
}

def private base_hashes(t : T?) : StateHashes => hashes_of(t, "type_hash_base.das",
                                                          state_source("    a : int\n"))

[test(description = "the same type definition in two programs has one type hash")]
def test_type_hash_same_definition(t : T?) {
    let base = base_hashes(t)
    let same = hashes_of(t, "type_hash_same.das", state_source("    a : int\n"))
    t |> success(base.state != 0ul && base.states != 0ul && base.node != 0ul && base.color != 0ul)
    t |> equal(same.state, base.state)
    t |> equal(same.states, base.states)
    t |> equal(same.node, base.node)
    t |> equal(same.color, base.color)
}

[test(description = "a new field changes the type hash of every type that reaches the struct")]
def test_type_hash_new_field(t : T?) {
    let base = base_hashes(t)
    let more = hashes_of(t, "type_hash_more.das", state_source("    a : int\n    b : float\n"))
    t |> success(more.state != base.state)
    t |> success(more.states != base.states)
    t |> success(more.node != base.node)
}

[test(description = "a renamed field changes the type hash")]
def test_type_hash_renamed_field(t : T?) {
    let base = base_hashes(t)
    let renamed = hashes_of(t, "type_hash_renamed.das", state_source("    c : int\n"))
    t |> success(renamed.state != base.state)
}

[test(description = "a struct annotation changes the type hash of the struct and of its users")]
def test_type_hash_annotation(t : T?) {
    let base = base_hashes(t)
    let annotated = hashes_of(t, "type_hash_annotated.das",
                              state_source("    a : int\n", "[safe_when_uninitialized]"))
    t |> success(annotated.state != base.state)
    t |> success(annotated.node != base.node)
}

[test(description = "an enum value changes the type hash of the enum only")]
def test_type_hash_enum_value(t : T?) {
    let base = base_hashes(t)
    let recolored = hashes_of(t, "type_hash_recolored.das",
                              state_source("    a : int\n", "", "red = 5, green"))
    t |> success(recolored.color != base.color)
    t |> equal(recolored.state, base.state)
}

struct WalkedA {
    a : int
}

struct WalkedB {
    b : float
    c : float
}

struct WalkedV {
    a : WalkedA?
    b : WalkedB?
}

[test(description = "types that differ only in a struct the hash walk met before differ in hash")]
def test_type_hash_names_a_walked_struct(t : T?) {
    let to_a = typeinfo rtti_typeinfo(type<tuple<WalkedV; WalkedA?>>).hash
    let to_b = typeinfo rtti_typeinfo(type<tuple<WalkedV; WalkedB?>>).hash
    t |> success(to_a != to_b)
}
