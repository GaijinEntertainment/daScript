options gen2
options persistent_heap = true
options gc
options relaxed_pointer_const

require daslib/decs_boost
require dastest/testing_boost public
require daslib/apply
require strings

[test(description = "an entity created with set holds the given component")]
def test_create_object(t : T?) {
    restart()
    create_entity() @(eid, cmp) {   // create one entity
        cmp |> set("pos", float3(1, 2, 3))
    }
    commit()
    var count = 0
    query() $(pos : float3) {
        count ++
        t |> equal(pos, float3(1, 2, 3))
    }
    t |> success(count == 1)                           // make sure its the right one
}

[test(description = "the clone-assign syntax sets the same components as set")]
def test_clone_syntax(t : T?) {
    restart()
    create_entity() @(eid, cmp) {   // create one entity
        cmp.pos := float3(1, 2, 3)                  // same thing as in the text above, just different notation
    }
    commit()
    var count = 0
    query() $(pos : float3) {
        count ++
        t |> equal(pos, float3(1, 2, 3))
    }
    t |> success(count == 1)
}

[test(description = "a mismatched set or get type is rejected at run time and a get with the right type returns the stored value")]
def test_type_mismatch(t : T?) {
    restart()
    create_entity() @(eid, cmp) {
        cmp.pos := float3(1, 2, 3)
        t |> success(stops("pos type mismatch") { cmp |> set("pos", 13); })
        t |> success(stops("pos type mismatch") { cmp |> get("pos", default<int>); })
        let f123 = cmp |> get("pos", float3(13))
        t |> equal("1{VEC_SEP}2{VEC_SEP}3", "{f123}")
    }
    commit()
}

typedef distinct Name = string

struct Item {
    name : Name
    parts : array<int>
}

def finalize(var item : Item explicit) {
    if (empty(item.parts)) panic("an item without parts")
    delete item.parts
}

[test(description = "a load keeps a distinct string and finalizes no value that it did not load")]
def test_load_distinct_and_finalizer(t : T?) {
    restart()
    create_entity(@(eid, cmp) { cmp |> set("item", Item(name = Name("sword"), parts <- [1])); })
    let losses <- load_state(save_state())
    t |> equal(length(losses), 0)
    var names : array<string>
    query() $(item : Item) {
        names |> push(*item.name)
    }
    t |> equal("{names}", "[ sword]")
    restart()
}

def private stops(text : string; blk : block<() : void>) : bool {
    var stopped = false
    try {
        invoke(blk)
        commit()
    } recover {
        stopped = find(this_context().last_exception, text) != -1
    }
    return stopped
}

[test(description = "a value of another type never goes into a column, and the old values stay")]
def test_archetype_type_mismatch(t : T?) {
    restart()
    let hero = create_entity(@(eid, cmp) { cmp |> set("hp", "full"); })
    let pet = create_entity(@(eid, cmp) { cmp |> set("hp", "low"); cmp |> set("owner", 1); })
    commit()
    t |> success(stops("hp type mismatch") { create_entity(@(eid, cmp) { cmp |> set("hp", 1ul); }); })
    for (_ in range(2)) {
        t |> success(stops("hp type mismatch") { create_entity(@(eid, cmp) { cmp |> set("hp", 1ul); cmp |> set("new", 1); }); })
    }
    t |> success(stops("hp type mismatch") { update_entity(hero, @(eid, cmp) { cmp |> remove("hp"); cmp |> set("hp", 1ul); }); })
    t |> success(stops("owner type mismatch") { update_entity(hero, @(eid, cmp) { cmp |> set("owner", 1.0); }); })
    var values : table<uint; string>
    query() $(eid : EntityId; hp : string) {
        values[eid.id] = hp
    }
    t |> equal(length(values), 2)
    t |> equal(values?[hero.id] ?? "", "full")
    t |> equal(values?[pet.id] ?? "", "low")
    restart()
}

[decs_template]
struct Particle {
    pos, vel : float3
}

[test(description = "entities are created from decs templates")]
def test_create_from_templates(t : T?) {
    restart()
    for (i in range(3)) {
        create_entity() @(eid, cmp) {
            apply_decs_template(cmp, Particle(pos = float3(i), vel = float3(i + 1)))
        }
    }
    commit()
    var count = 0
    query() $(p : Particle) {
        t |> equal(p.pos + float3(1), p.vel)
        count ++
    }
    t |> success(count == 3)
}

[decs_template(prefix)]
struct Prefixless {
    value : int
}

[test(description = "entities are created from templates with no prefix")]
def test_create_from_prefixless_templates(t : T?) {
    restart()
    for (i in range(3)) {
        create_entity() @(eid, cmp) {
            apply_decs_template(cmp, Prefixless(value = i))
        }
    }
    commit()
    var count = 0
    query() $(p : Prefixless; value : int) {// access the same thing as template, and as value
        t |> equal(p.value, value)
        count ++
    }
    t |> success(count == 3)
}

struct Foo {
    pos : float3
    name : string
    eid : EntityId
    foobar : int
}

def test_create_via_apply(t : T?) {
    restart()
    create_entity() @(eid, cmp) {
        var foo = Foo(pos = float3(1.), name = "from template", eid = eid)
        apply(foo) $(n, v) {
            cmp |> set(n, v)
        }
    }
    commit()
    query() $(name : string) {
        t |> equal(name, "from template")
    }
}

