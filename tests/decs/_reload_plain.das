options gen2
options no_aot

require daslib/decs_boost

def make_plain() : EntityId {
    return create_entity(@(eid, cmp) {
        cmp |> set("hp", 7)
        cmp |> set("color", "red")
        cmp |> set("wide", 9007199254740993_l)
        cmp |> set("Enemy_speed", 3)
        cmp |> set("place", float3(1.0, 2.0, 3.0))
    })
}
