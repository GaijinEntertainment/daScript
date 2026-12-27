options gen2
options no_aot

module _reload_program

require daslib/decs_boost
require daslib/strings_boost
require _reload_io

struct New {
    value : float
}

struct Part {
    title : string
    count : float
    weight : float = 0.5
}

struct Body {
    extra : string = "new"
    height : int64 = 1_l
    parts : array<Part>
}

struct Ids {
    ids : table<int; int>
}

struct Broken {
    @safe_when_uninitialized part : Part
}

enum Kind {
    plain
    other
}

enum Size : uint8 {
    small
    big
}

typedef distinct Coins = int
typedef distinct Purse = float

struct Cut {
    kind : Kind
    half : float16
    @safe_when_uninitialized parts : Part[1]
}

struct Marks {
    marks : table<string; float>
}

struct Spot {
    point : tuple<y : float; x : int>
}

struct Keys {
    keys : table<int; int>
}

struct Pair {
    pair : table<string; int>
}

struct Kinds {
    kinds : table<Kind; Kind>
}

struct Limbs {
    cells : int[2]
    @safe_when_uninitialized pair : Part[2]
}

def greet {
    pass
}

struct Cleared {
    greeting : function<() : void> = @@greet
    part : Part? = new Part()
}

variant Loot {
    sizes : array<Size>
    part : Part
}

[decs_template(prefix)]
struct Unused {
    hp : float
}

[decs_template]
struct Enemy {
    place : float3 = float3(9.0)
    hp : int = 200
    speed : float = 4.0
    ages : table<string; float>
    armor : int = 10
}

[export]
def load(var data : uint8?; var size : int?; var text : string?) {
    create_entity(@(eid, cmp) { cmp |> set("value", 2.0lf); })
    let losses <- read_state(data, size)
    *text = build_string() $(var out) {
        query() $(target : EntityId; numbers : array<int>; body : Body; limbs : Limbs; broken : Broken; cut : Cut; ids : Ids; marks : Marks; spot : Spot; keys : Keys; pair : Pair; kinds : Kinds; sizes : array<Size>; coins : Coins; purse : Purse; cleared : Cleared; loot, spoils : Loot) {
            query(target) $ [REQUIRE_NOT(color)] (hp : int; place : float3; wide : int64; Enemy_speed : float) {
                out |> write("target {hp} {place} {wide} {Enemy_speed}\n")
            }
            out |> write("numbers {numbers}\nbody {body}\nlimbs {limbs}\nbroken {broken} {cut} {ids}\nmarks {marks} {spot} {length(keys.keys)} {keys.keys?[2] ?? -1} {length(pair.pair)} {length(kinds.kinds)} {sizes} {coins == Coins(7)} {purse == Purse(0.0)} {cleared.greeting == null && cleared.part == null}\nloot {loot} {spoils}\n")
        }
        query() $(eid : EntityId; enemy : Enemy) {
            out |> write("enemy {eid.id} {enemy.place} {enemy.hp} {enemy.speed} {enemy.ages} {enemy.armor}\n")
        }
        query() $ [REQUIRE_NOT(Enemy_speed)] (eid : EntityId; Enemy_hp, Enemy_armor : int) {
            out |> write("slow enemy {eid.id} {Enemy_hp} {Enemy_armor}\n")
        }
        out |> write("bullet {is_alive(EntityId(id = 4u, generation = 1))}\n")
        create_entity(@(eid, cmp) {
            cmp |> set("new", New())
            cmp |> set("value", 1.0lf)
        })
        commit()
        query() $(eid : EntityId; value : double) {
            out |> write("next {eid} {value}\n")
        }
        out |> write(join(losses, "\n"))
    }
    var raw <- mem_archive_save(decsState)
    restart()
    raw |> mem_archive_load(decsState)
    write_state(data, size)
}
