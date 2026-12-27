options gen2
options no_aot

module _reload_program

require daslib/decs_boost
require daslib/strings_boost
require _reload_io
require _reload_plain

struct Part {
    count : int
    title : string
}

struct Body {
    height : double = 1.0lf
    parts : array<Part>
    old_field : int
}

struct Ids {
    ids : table<string; int>
}

struct Broken {
    part : array<Part>
}

enum Kind {
    plain
    other
}

enum Size {
    small
    big
}

typedef distinct Coins = int
typedef distinct Purse = int

struct Cut {
    kind : Kind
    half : float16
    @safe_when_uninitialized parts : Part[2]
}

struct Marks {
    marks : table<string; int>
}

struct Spot {
    point : tuple<x : int; y : int>
}

struct Keys {
    keys : table<float; int>
}

struct Pair {
    pair : tuple<name : string; value : int>
}

struct Kinds {
    kinds : array<Kind>
}

struct Limbs {
    @safe_when_uninitialized pair : Part[2]
    cells : int[2]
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

[decs_template]
struct Enemy {
    hp : int = 100
    speed : int = 2
    place : string = "here"
    ages : table<string; int>
    old_field : int = 5
}

class Gun {
    shots : int
}

[decs_template]
struct Bullet {
    power : int = 1
    gun : Gun?
}

[decs_template(prefix)]
struct Unused {
    hp : int
}

[decs_template]
struct Trail {
    width : float = 0.5
    owner : Part?
}

[export]
def save(var data : uint8?; var size : int?) {
    create_entity(@(eid, cmp) {
        cmp |> set("target", make_plain())
        cmp |> set("cleared", Cleared(greeting = default<function<() : void>>, part = new Part(count = 1)))
        cmp |> set("numbers", [1, 2, 3])
        cmp |> set("body", Body(height = 5000000001.0lf, parts <- [Part(count = 2, title = "arm")]))
        cmp |> set("ids", Ids(ids <- {"i" => 1}))
        cmp |> set("marks", Marks(marks <- {"m" => 6}))
        cmp |> set("spot", Spot(point = (x = 1, y = 2)))
        cmp |> set("keys", Keys(keys <- {0.4 => 1, 0.6 => 2, 2.0 => 7}))
        cmp |> set("pair", Pair(pair = (name = "a", value = 1)))
        cmp |> set("kinds", Kinds(kinds <- [Kind.other, Kind.plain]))
        cmp |> set("sizes", [Size.small, Size.big])
        cmp |> set("coins", Coins(7))
        cmp |> set("purse", Purse(7))
        cmp |> set("loot", Loot(sizes <- [Size.small, Size.big]))
        cmp |> set("spoils", Loot(part = Part(count = 3)))
        cmp |> set("cut", Cut(kind = Kind.other, half = float16(1.5), parts = fixed_array(Part(count = 4), Part(count = 5))))
        cmp |> set("broken", Broken(part <- [Part(count = 3)]))
        cmp |> set("limbs", Limbs(pair = fixed_array(Part(count = 1), Part(title = "leg")), cells = fixed_array(8, 9)))
    })
    let dead = create_entity(@(eid, cmp) { cmp |> set("hp", 0); })
    delete_entity(dead)
    create_entity(Enemy())
    create_entity(Enemy(hp = 50, speed = 3, place = "there", ages <- {"x" => 4}, old_field = 9))
    create_entity(@(eid, cmp) {
        apply_decs_template(cmp, Bullet(power = 7, gun = new Gun()))
        apply_decs_template(cmp, Trail(owner = new Part()))
        apply_decs_template(cmp, Unused(hp = 1))
    })
    create_entity(@(eid, cmp) {
        apply_decs_template(cmp, Enemy(hp = 30))
        cmp |> remove("Enemy_speed")
    })
    write_state(data, size)
}

[export]
def load(var data : uint8?; var size : int?; var text : string?) {
    let losses <- read_state(data, size)
    *text = build_string() $(var out) {
        query() $(eid : EntityId; bullet : Bullet; trail : Trail) {
            out |> write("bullet {eid.id} {bullet.power} {trail.width} {is_alive(EntityId(id = 4u, generation = 1))} {bullet.gun == null && trail.owner == null}\n")
        }
        query() $(eid : EntityId; enemy : Enemy) {
            out |> write("enemy {eid.id} {enemy.place} {enemy.hp} {enemy.speed} {enemy.ages} {enemy.old_field}\n")
        }
        query() $ [REQUIRE_NOT(Enemy_speed)] (eid : EntityId; Enemy_hp : int) {
            out |> write("slow enemy {eid.id} {Enemy_hp}\n")
        }
        out |> write(join(losses, "\n"))
    }
}
