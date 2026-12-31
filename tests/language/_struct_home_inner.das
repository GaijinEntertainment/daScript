options gen2
options no_coverage
module _struct_home_inner shared public

require _struct_home_root
require _struct_home_generic // nolint:STYLE030 - its clone must be seen here and not run

var public g_default_extra = 77

struct public Handle {
    id : int
    data : array<int>
}

def public finalize(var self : Handle) {
    g_finalize_log |> push("handle {self.id}")
    delete self.data
}

def public clone(var dst : Handle; src : Handle) {
    dst.id = src.id + 100
}

struct public Sealed {
    id : int
    data : array<int>
}

def private finalize(var self : Sealed) {
    g_finalize_log |> push("sealed {self.id}")
    delete self.data
}

def private clone(var dst : Sealed; src : Sealed) {
    dst.id = src.id + 100
}

struct public Base {
    id : int
    data : array<int>
}

def public finalize(var self : Base) {
    g_finalize_log |> push("base {self.id}")
    delete self.data
}

struct public Stamp {
    id : int
}

def private operator =(var dst : Stamp; src : Stamp) {
    dst.id = src.id + 100
}

struct public Parcel {
    id : int
    data : array<int>
}

def private operator <-(var dst : Parcel&; src : Parcel&) {
    dst.id = src.id + 100
}

struct public Middle : Root {
    more : int
}

def public finalize(var self : Middle) {
    g_finalize_log |> push("middle {self.id}")
}

struct public Tagged {
    id : int
}

def public clone(var dst : Tagged; src : auto) {
    dst.id = src.id + 100
}

struct public LongTagged : Tagged {
    extra : int
}

struct public Defaulted {
    id : int
}

def public finalize(var self : Defaulted; extra : int = g_default_extra) {
    g_finalize_log |> push("defaulted {self.id} {extra}")
}

struct public LongSealed : Sealed {
    extra : int
}

struct public Walker {
    id : int
    steps : iterator<int>
}

def public clone(var dst : Walker; src : Walker) {
    dst.id = src.id + 100
}

struct public Strider {
    id : int
    steps : iterator<int>
}

def public clone(var dst : Strider; src : auto) {
    dst.id = src.id + 100
}

def private finalize(var self : Walker | Strider) {
    g_finalize_log |> push("steps {self.id}")
    delete self.steps
}

struct public HubLeaf : Hub {
    extra : int
}

struct public HubLeafOther : Hub {
    extra : int
}

def private clone(var dst : HubLeaf | HubLeafOther; src : auto) {
    dst.id = src.id + 100
}

def private finalize(var self : HubLeaf | HubLeafOther) {
    g_finalize_log |> push("hub leaf {self.id}")
}

struct public Pinned {
    id : int
}

def public finalize(var self : Pinned?&) {
    g_finalize_log |> push("pinned {self.id}")
    self = null
}

struct public Shared {
    id : int
}

def public finalize(var self : Shared) {
    g_finalize_log |> push("inner {self.id}")
}

def public clone(var dst : Shared; src : Shared) {
    dst.id = src.id + 100
}

struct public Plain {
    id : int
    foreign : int
}
