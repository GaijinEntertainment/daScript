options gen2
options no_coverage
module _struct_home_root shared public

var public g_finalize_log : array<string>

struct public Root {
    id : int
}

def public finalize(var self : Root) {
    g_finalize_log |> push("root {self.id}")
}

struct public Hub {
    id : int
}

struct public HubOther {
    id : int
}

def public clone(var dst : Hub | HubOther; src : auto) {
    dst.id = src.id + 1000
}

def public finalize(var self : Hub | HubOther) {
    g_finalize_log |> push("hub {self.id}")
}

def public take_finalize_log() : array<string> => <- g_finalize_log
