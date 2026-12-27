options gen2
options indenting = 4
options multiple_contexts
options strict_smart_pointers = true
options no_aliasing = false
options no_global_variables = false

module decs shared public

//! daslang Entity Component System (DECS).
//!
//! A pure-daslang ECS runtime: entities with dynamic component
//! composition, archetypal storage, queries, commit/deferred
//! create/delete, and serialization. Use with ``decs_boost`` for
//! the query macro syntax.

require daslib/templates

require daslib/rtti public
require daslib/algorithm
// require daslib/sort_boost
require daslib/functional
require daslib/archive public
require daslib/apply
require daslib/contracts
require math
require strings
require daslib/defer
require daslib/cmp

typedef ComponentHash = uint64  //! Hash value of the ECS component type
typedef TypeHash = uint64       //! Hash value of the individual type

struct CTypeInfo {
    //! Type information for the individual component subtype.
    //! Consists of type name and collection of type-specific routines to control type values during its lifetime, serialization, etc.
    basicType : Type        //! basic type of the component
    mangledName : string    //! mangled name of the type
    fullName : string       //! full name of the type
    hash : TypeHash         //! hash of the type
    size : uint             //! size of the type
    eraser     : function<(var arr : array<uint8>) : void> //! function to erase component value
    clonner    : function<(var dst : array<uint8>; src : array<uint8>) : void> //! function to clone component value
    serializer : function<(var arch : Archive; var value : void?) : bool> //! function to save or load one component value; false if a part of the saved value is lost
    dumper     : function<(elem : void?) : string> //! function to dump component value as text
    mkTypeInfo : function<() : TypeInfo const?> //! function to make TypeInfo for the component type
    gc         : function<(var src : array<uint8>) : lambda> //! function to perform GC marking on the component value
}

struct public Component {
    //! Single ECS component. Contains component name, data, and data layout.
    name : string           //! name of the component
    hash : ComponentHash    //! hash of the component
    stride : int            //! stride of the component data
    data : array<uint8>     //! raw data of the component
    info : CTypeInfo        //! type information of the component
    gc_dummy : lambda       //! this is here so that GC can find real representation of data
}

struct public EntityId {
    //! Unique identifier of the entity. Consists of id (index in the data array) and generation.
    id : uint               //! index of the entity
    generation : int
}

struct public Archetype {
    //! ECS archetype. Archetype is unique combination of components.
    hash : ComponentHash            //! hash of the archetype (combination of component hashes)
    components : array<Component>   //! list of components in the archetype
    size : int64                    //! number of entities in the archetype (int64 — entity counts can exceed INT_MAX)
    eidIndex : int                  //! index of the 'eid' component in the components array
}

struct public ComponentValue {
    //! Value of the component during creation or transformation.
    name : string                   //! name of the component
    info : CTypeInfo                //! type information of the component
    data : float4[4]                //! raw data of the component
}

typedef DeferEval = lambda<(var act : DeferAction) : void>//! Lambda which holds deferred action. Typically creation of destruction of an entity.

struct private DeferAction {
    //! Individual deferred action.
    eid : EntityId              //! entity id involved in the action
    action : DeferEval          //! deferred action lambda
}

typedef ComponentMap = array<ComponentValue> //! Table of component values for individual entity.

struct EcsRequestPos {
    //! Location of the ECS request in the code (source file and line number).
    file : string           //! source file
    line : uint             //! line number
}

def private normalize_file_name(name : string) : string {
    //! Strips directory path, keeping only filename and extension.
    let s = replace(name, "\\", "/")
    let lastSlash = rfind(s, "/")
    if (lastSlash >= 0) return slice(s, lastSlash + 1)
    return s
}

def EcsRequestPos(at : rtti::LineInfo) : EcsRequestPos {
    //! Constructs EcsRequestPos from rtti::LineInfo.
    return EcsRequestPos(file = at.fileInfo != null ? normalize_file_name(string(at.fileInfo.name)) : "", line = at.line)
}

struct public EcsRequest {
    //! Individual ECS requests. Contains list of required components, list of components which are required to be absent.
    //! Caches list of archetypes, which match the request.
    hash : ComponentHash        //! hash of the request
    req : array<string>         //! required components
    reqn : array<string>        //! required components which are not present
    archetypes : array<int>     //! sorted list of matching archetypes
    at : EcsRequestPos          //! location of the request in the code
}

struct public DecsState {
    //! Entire state of the ECS system.
    //! Contains archetypes, entities and entity free-list, entity lookup table, all archetypes and archetype lookups, etc.
    archetypeLookup : table<ComponentHash; int>     //! lookup of archetype by its hash
    allArchetypes : array<Archetype>                //! all archetypes in the system
    entityFreeList : array<EntityId>                //! list of free entity IDs
    entityLookup : array<tuple<generation : int; archetype : ComponentHash; index : int64>>   //! lookup of entity by its ID (index : int64 — entity indices can exceed INT_MAX)
    componentTypeCheck : table<string; CTypeInfo>   //! lookup of component type info by its name
    ecsQueries : array<EcsRequest>                  //! all ECS requests
    queryLookup : table<ComponentHash; int>         //! lookup of ECS request by its hash
    waitingArchetypes : array<SavedArchetype>       //! saved entities of templates that the program does not have
}

typedef PassFunction = function<() : void>  //! One of the callbacks which form individual pass.

typedef DecsTemplateFunction = function<(var cmp : ComponentMap) : void>  //! Sets all components of a template to their defaults, also its marker component.

struct public DecsPass {
    //! Individual pass of the update of the ECS system.
    //! Contains pass name and list of all pass callbacks.
    name : string               //! name of the pass
    calls : array<PassFunction> //! list of all pass callbacks
}

var public decsState : DecsState    //! Full state of the ECS system.
var private deferActions : array<DeferAction>
var private decsPasses : array<DecsPass>
var private decsTemplates : table<string; DecsTemplateFunction>
var private insideQuery : int

let INVALID_ENTITY_ID = decs::EntityId()  //! Entity ID which represents invalid entity.

let private MAX_ENTITY_ID = int64(0xFFFF_FFFF_l)

def operator ==(a, b : decs::EntityId implicit) {
    //! Equality operator for entity IDs.
    return a.id == b.id && a.generation == b.generation
}

def operator !=(a, b : decs::EntityId implicit) {
    //! Inequality operator for entity IDs.
    return a.id != b.id || a.generation != b.generation
}

def public describe(info : CTypeInfo) {
    //! Returns textual description of the type.
    return "{info.fullName} {info.basicType} MNH={info.mangledName} hash={info.hash} size={info.size}"
}

def private type_mismatch(name : string; info, expected : CTypeInfo) {
    panic("decs: component {name} type mismatch, {describe(info)}, not {describe(expected)}")
}

def private expect_type(name : string; info : CTypeInfo; value : auto(TT)?) {
    if (info.hash != unsafe(addr(typeinfo rtti_typeinfo(type<TT -const -& -#>))).hash) {
        type_mismatch(name, info, make_type_info(value))
    }
}

def public operator .(var cmp : ComponentMap; name : string) : ComponentValue& {
    //! Accesses a component value by name.
    let idx = lower_bound(cmp, ComponentValue(name = name)) <| cmp_by(_.name)
    if (!(idx < length(cmp) && cmp[idx].name == name)) {
        cmp |> push(ComponentValue(name = name), idx)
    }
    unsafe {
        return cmp[idx]
    }
}

def private release_moved(var value : auto(TT)) {
    static_if (!typeinfo can_copy(value)) {
        memzero(value)
    }
}

def public set(var cv : ComponentValue; val : auto(TT) ==const) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    concept_assert(typeinfo can_copy(val),
        "a component that can't be copied moves in; pass a mutable value")
    set_value(cv, val)
}

def public set(var cv : ComponentValue; var val : auto(TT) ==const) {
    //! Sets individual component value, verifying its type.
    //! A value that can't be copied moves in; `val` is left empty.
    set_value(cv, val)
    release_moved(val)
}

def private set_value(var cv : ComponentValue; val : auto) {
    let cval = make_component(cv.name, val)
    assert(cv.info.hash == 0ul || cv.info.hash == cval.info.hash)
    cv = cval
}

def public operator :=(var cv : ComponentValue; val : EntityId) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : bool) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val);
}

def public operator :=(var cv : ComponentValue; val : range) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : urange) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : range64) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : urange64) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : string) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : int) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : int8) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : int16) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : int64) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : int2) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : int3) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : int4) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : uint) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : uint8) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : uint16) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : uint64) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : uint2) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : uint3) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : uint4) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : float) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : float2) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : float3) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : float4) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : float3x3) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : float3x4) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : float4x4) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : vfloat8) {
    //! Sets individual component value. Verifies that the value is of
    //! the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : vfloat16) {
    //! Sets individual component value. Verifies that the value is of
    //! the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : vint8) {
    //! Sets individual component value. Verifies that the value is of
    //! the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : vint16) {
    //! Sets individual component value. Verifies that the value is of
    //! the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : vuint8) {
    //! Sets individual component value. Verifies that the value is of
    //! the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : vuint16) {
    //! Sets individual component value. Verifies that the value is of
    //! the correct type.
    set(cv, val)
}

def public operator :=(var cv : ComponentValue; val : double) {
    //! Sets individual component value. Verifies that the value is of the correct type.
    set(cv, val)
}

def public clone(var dst : Component; src : Component) {
    //! Clones component value.
    dst.name := src.name
    dst.hash = src.hash
    dst.stride = src.stride
    dst.info := src.info
    if (src.info.clonner != null) {
        invoke(src.info.clonner, dst.data, src.data)
    } else {
        dst.data := src.data
    }
}

def public serialize(var arch : Archive; var src : Component) {
    //! Serializes component value.
    arch |> serialize(src.name)
    arch |> serialize(src.hash)
    arch |> serialize(src.stride)
    arch |> serialize(src.info)
    if (src.info.serializer == null || invoke(src.info.mkTypeInfo).firstType.size != uint(src.stride)) {
        panic("decs: unable to serialize component '{src.name}'")
    }
    var size = long_length(src.data)
    arch |> serialize(size)
    if (arch.reading) src.data |> resize(size)
    for (offset in range64(0_l, size / int64(src.stride))) {
        if (!invoke(src.info.serializer, arch, unsafe(addr(src.data[offset * int64(src.stride)])))) {
            panic("decs: saved value of component '{src.name}' has another type")
        }
    }
}

def public register_decs_stage_call(name : string; pcall : PassFunction) {
    //! Registration of a single pass callback. This is a low-level function, used by decs_boost macros.
    var dpass <- DecsPass(name = name)
    let idx = lower_bound(decsPasses, dpass) <| cmp_by(_.name)
    if (idx < length(decsPasses) && decsPasses[idx].name == name) {
        decsPasses[idx].calls |> push(pcall)
    } else {
        dpass.calls |> push(pcall)
        decsPasses |> emplace(dpass, idx)
    }
}

def public register_decs_template(marker : string; apply_defaults : DecsTemplateFunction) {
    //! Registration of a template by its marker component. This is a low-level function, used by decs_boost macros.
    decsTemplates[marker] = apply_defaults
}

def public decs_stage(name : string) {
    //! Invokes specific ECS pass.
    //! `commit` is called before and after the invocation.
    commit()
    let idx = lower_bound(decsPasses, DecsPass(name = name)) <| cmp_by(_.name)
    if (idx < length(decsPasses) && decsPasses[idx].name == name) {
        for (cll in decsPasses[idx].calls) {
            invoke(cll)
        }
    }
    commit()
}

def operator delete(var cmp : Component) {
    //! Deletes component.
    if (cmp.info.eraser != null) {
        invoke(cmp.info.eraser, cmp.data)
    }
    delete cmp.data
    delete cmp.info
}

def public restart {
    //! Restarts ECS by erasing all deferred actions and entire state.
    if (insideQuery != 0) {
        panic("decs: can't call `restart` from inside query")
    }
    unsafe {
        delete deferActions
        delete decsState
    }
}

def private new_entity_id() {
    //! Creates new entity ID.
    var eid : EntityId
    if (!empty(decsState.entityFreeList)) {
        eid = decsState.entityFreeList[long_length(decsState.entityFreeList) - 1_l]
        decsState.entityFreeList |> pop
    } else {
        let next_id = long_length(decsState.entityLookup)
        if (next_id > MAX_ENTITY_ID) {
            panic("decs: entityLookup reached UINT_MAX entries ({next_id}); EntityId.id (uint) widening is required to allocate more")
        }
        eid.id = uint(next_id)
        decsState.entityLookup |> push((generation = 0, archetype = 0ul, index = 0_l))
    }
    eid.generation ++
    return eid
}

def public before_gc {
    //! Low level callback to be called before the garbage collection.
    //! This is a low-level function typically used by `live`.
    if (insideQuery != 0) {
        panic("decs: can't call 'before_gc' from inside query")
    }
    for (arch in decsState.allArchetypes) {
        if (arch.size > 0_l) {
            for (comp in arch.components) {
                if (comp.info.gc != null) {
                    comp.gc_dummy <- invoke(comp.info.gc, comp.data)
                }
            }
        }
    }
}

def public after_gc {
    //! Low level callback to be called after the garbage collection.
    //! This is a low-level function typically used by `live`.
    if (insideQuery != 0) {
        panic("decs: can't call 'after_gc' from inside query")
    }
    for (arch in decsState.allArchetypes) {
        if (arch.size > 0_l) {
            for (comp in arch.components) {
                if (comp.gc_dummy != null) {
                    unsafe { delete comp.gc_dummy; }
                }
            }
        }
    }
}

def public debug_dump_string : string {
    //! Returns state of the ECS system as a string.
    return build_string() $(var writer) {
        debug_dump_writer(writer)
    }
}

def public debug_dump_writer(var writer : StringBuilderWriter) {
    //! Writes state of the ECS system to a StringBuilderWriter.
    for (arch in decsState.allArchetypes) {
        writer |> write("archetype {arch.hash} : {arch.size}\n")
        for (index in range64(0_l, arch.size)) {
            writer |> write("\tentity[{index}]\n")
            for (c in arch.components) {
                if (c.info.dumper != null) {
                    let offset = index * int64(c.stride)
                    let dump = invoke(c.info.dumper, unsafe(addr(c.data[offset])))
                    writer |> write("\t\t{c.name} : {describe(c.info)} = {dump}\n")
                } else {
                    writer |> write("\t\t{c.name} : {describe(c.info)}\n")
                }
            }
        }
    }
    for (erq in decsState.ecsQueries) {
        writer |> write("query {erq.hash}\n")
        writer |> write("\treq = {erq.req}\n\treqn = {erq.reqn}\n\tarchetypes = {erq.archetypes}\n\tat = {erq.at.file}:{int(erq.at.line)}\n")
    }
}

def public debug_dump {
    //! Prints out state of the ECS system to LOG_DEBUG.
    to_log(LOG_DEBUG, debug_dump_string())
}

def private with_archetype(hash : ComponentHash; cmp : ComponentMap; blk : block<(var arch : Archetype) : void>) {
    //! Invokes block for the archetype with specified hash, which has the components of the map.
    var afound & = unsafe(decsState.archetypeLookup[hash])
    if (afound == 0) {
        var arch = Archetype(hash = hash)
        arch |> create_archetype(cmp, length(decsState.allArchetypes))
        decsState.allArchetypes |> emplace(arch)
        afound = length(decsState.allArchetypes)
    } else {
        expect_types(decsState.allArchetypes[afound - 1], cmp)
    }
    ++insideQuery; invoke(blk, decsState.allArchetypes[afound - 1]); --insideQuery
}

def private expect_types(arch : Archetype; cmp : ComponentMap) {
    // an iterator leaves its lock after panic
    for (i in range(length(cmp))) {
        if (arch.components[i].info.hash != cmp[i].info.hash) {
            type_mismatch(cmp[i].name, cmp[i].info, arch.components[i].info)
        }
    }
}

def private create_archetype(var arch : Archetype; cmp : ComponentMap; idx : int) {
    //! Creates archetype from the component map.
    assert(empty(arch.components))
    arch.eidIndex = -1
    for (kv, kvi in cmp, count()) {
        var ct & = unsafe(decsState.componentTypeCheck[kv.name])
        if (ct.hash != 0ul) {
            if (kv.info.hash != ct.hash) {
                type_mismatch(kv.name, kv.info, ct)
            }
        } else {
            ct = kv.info
        }
        let chash = hash(kv.name)
        arch.components |> emplace <| Component(
            name = kv.name,
            hash = chash,
            stride = int(kv.info.size),
            info = kv.info
        )
        if (kv.name == "eid") {
            assert(arch.eidIndex == -1)
            arch.eidIndex = kvi
        }
    }
    assert(arch.eidIndex != -1)
    for (erq in decsState.ecsQueries) {
        if (erq |> can_process_request(arch)) {
            erq.archetypes |> push(idx)
        }
    }
}

def private get_eid(var arch : Archetype; index : int64) : EntityId& {
    //! Gets entity ID component for the specific entity index in the archetype.
    unsafe {
        var ceid & = arch.components[arch.eidIndex]
        return *(addr<EntityId?>(ceid.data[index * int64(ceid.stride)]))
    }
}

//! a value that can't be copied has one owner: the slot it sits in
def private owns_values(info : CTypeInfo) : bool {
    return false if (info.eraser == null || info.mkTypeInfo == null)
    let tinfo = invoke(info.mkTypeInfo)
    return tinfo.firstType != null && !tinfo.firstType.canCopy
}

def private release_value(var comp : Component; index : int64) {
    var one : array<uint8>
    unsafe {
        _builtin_make_temp_array(one, addr(comp.data[index * int64(comp.stride)]), comp.stride)
    }
    invoke(comp.info.eraser, one)
}

//! releases the row's owned values that `cmp` replaced or removed
def private release_dropped(var arch : Archetype; index : int64; cmp : ComponentMap) {
    for (c in arch.components) {
        continue if (!owns_values(c.info))
        let at = lower_bound(cmp, ComponentValue(name = c.name)) <| cmp_by(_.name)
        var kept = at < length(cmp) && cmp[at].name == c.name
        if (kept) {
            unsafe {
                let held = addr(c.data[index * int64(c.stride)])
                kept = memcmp(held, addr(cmp[at].data), c.stride) == 0
            }
        }
        if (!kept) {
            release_value(c, index)
        }
    }
}

def private remove_entity(var arch : Archetype; di : int64) {
    //! Removes entity at specified index from the archetype.
    arch.size --
    if (di != arch.size) {
        let eid_last_id = get_eid(arch, arch.size).id
        decsState.entityLookup[eid_last_id].index = di
        for (c in arch.components) {
            unsafe {
                memcpy(addr(c.data[di * int64(c.stride)]), addr(c.data[arch.size * int64(c.stride)]), c.stride)
            }
        }
    }
    for (c in arch.components) {
        c.data |> resize(arch.size * int64(c.stride))
    }
}

def private cmp_archetype_hash(cmp : ComponentMap) {
    //! Computes archetype hash from the component map.
    var ahash : ComponentHash
    for (kv in cmp) {
        ahash = (ahash <<< 2ul) ^ hash(kv.name)
    }
    return ahash
}

def private req_hash(erq : EcsRequest) {
    var ahash : ComponentHash
    for (kv in erq.req) {
        ahash = (ahash <<< 2ul) ^ hash(kv)
    }
    for (kv in erq.reqn) {
        ahash = (ahash <<< 2ul) ^ ~hash(kv)
    }
    return ahash
}

def public has(arch : Archetype; name : string) {
    //! Returns true if object has specified subobjec.
    return arch.components |> binary_search(Component(name = name)) <| cmp_by(_.name)
}

def private can_process_request(var erq : EcsRequest; arch : Archetype) {
    if (erq.hash == arch.hash) return true
    for (r in erq.req) {
        if (!arch |> has(r)) return false
    }
    for (r in erq.reqn) {
        if (arch |> has(r)) return false
    }
    return true
}

def public verify_request(var erq : EcsRequest) : tuple<ok : bool; error : string> {
    //! Verifies ECS request. Returns pair of boolean (true for OK) and error message.
    if (erq.hash == 0ul || (empty(erq.req) && empty(erq.reqn))) return (ok = true, error = "")
    for (N in erq.reqn) {
        if (erq.req |> binary_search(N)) return (ok = false, error = "duplicate req and neq {N}")
    }
    return (ok = true, error = "")
}

def public compile_request(var erq : EcsRequest) {
    //! Compiles ECS request, by creating request hash.
    sort_unique(erq.req)
    sort_unique(erq.reqn)
    erq.hash = req_hash(erq)
}

def public lookup_request(var erq : EcsRequest) {
    //! Looks up ECS request in the request cache.
    if (erq.hash == 0ul) {
        compile_request(erq)
    }
    var ql & = unsafe(decsState.queryLookup[erq.hash])
    if (ql == 0) {
        for (arch, archi in decsState.allArchetypes, count()) {
            if (erq |> can_process_request(arch)) {
                erq.archetypes |> push(archi)
            }
        }
        decsState.ecsQueries |> push_clone(erq)
        ql = length(decsState.ecsQueries)
    }
    return ql - 1
}

def public for_each_archetype(var erq : EcsRequest; blk : block<(arch : Archetype) : void>) {
    //! Invokes block for each entity of each archetype that can be processed by the request.
    let qi = lookup_request(erq)
    var inscope aclone := decsState.ecsQueries[qi].archetypes
    for (aidx in aclone) {
        var arch & = unsafe(decsState.allArchetypes[aidx])
        if (arch.size > 0_l) {
            ++insideQuery; invoke(blk, arch); --insideQuery
        }
    }
}

def public for_eid_archetype(eid : EntityId implicit; hash : ComponentHash; var erq : function<() : EcsRequest>; blk : block<(arch : Archetype; index : int) : void>) {
    //! Invokes block for the specific entity id, given request.
    //! Request is returned by a specified function.
    let lookup = decsState.entityLookup[eid.id]
    if (lookup.generation != eid.generation) return false
    var qi = -1
    decsState.queryLookup |> get(hash) $(ql) {
        qi = ql - 1
    }
    if (qi == -1) {
        qi = lookup_request(invoke(erq))
    }
    let aidx = decsState.archetypeLookup[lookup.archetype]
    if (aidx == 0) return false
    if (binary_search(decsState.ecsQueries[qi].archetypes, aidx - 1)) {
        var arch & = unsafe(decsState.allArchetypes[aidx - 1])
        assert(arch.size > 0_l)
        if (lookup.index > int64(INT_MAX)) {
            panic("decs: for_eid_archetype index {lookup.index} exceeds INT_MAX (blk takes int); widening blk to int64 is a follow-up")
        }
        ++insideQuery; invoke(blk, arch, int(lookup.index)); -- insideQuery
        return true
    } else {
        return false
    }
}

def public for_each_archetype(hash : ComponentHash; var erq : function<() : EcsRequest>; blk : block<(arch : Archetype) : void>) {
    //! Invokes block for each entity of each archetype that can be processed by the request.
    //! Request is returned by a specified function.
    var qi = -1
    decsState.queryLookup |> get(hash) $(ql) {
        qi = ql - 1
    }
    if (qi == -1) {
        qi = lookup_request(invoke(erq))
    }
    var inscope aclone := decsState.ecsQueries[qi].archetypes
    for (aidx in aclone) {
        var arch & = unsafe(decsState.allArchetypes[aidx])
        if (arch.size > 0_l) {
            ++insideQuery; invoke(blk, arch); --insideQuery
        }
    }
}

def public for_each_archetype_find(hash : ComponentHash; var erq : function<() : EcsRequest>; blk : block<(arch : Archetype) : bool>) {
    //! Invokes block for each entity of each archetype that can be processed by the request.
    //! Request is returned by a specified function.
    //! If block returns true, iteration is stopped.
    var qi = -1
    decsState.queryLookup |> get(hash) $(ql) {
        qi = ql - 1
    }
    if (qi == -1) {
        qi = lookup_request(invoke(erq))
    }
    var inscope aclone := decsState.ecsQueries[qi].archetypes
    for (aidx in aclone) {
        var arch & = unsafe(decsState.allArchetypes[aidx])
        if (arch.size > 0_l) {
            ++insideQuery; let res = invoke(blk, arch); --insideQuery
            if (res) return true
        }
    }
    return false
}

[unsafe_operation]
def decs_array(atype : auto(TT); src : array<uint8>; capacity : int64) {
    //! Low level function returns temporary array of component given specific type of component.
    //! capacity is int64 — archetypes can hold >INT_MAX entities (Phase 8c widening).
    assert(!empty(src))
    var dest : array<TT -const -& -#>
    unsafe {
        _builtin_make_temp_array_i64(dest, addr(src[0]), capacity)
        return <- dest
    }
}

[unsafe_outside_of_for]
def public get(arch : Archetype; name : string; value : auto(TT)) {
    //! Creates temporary array of component given specific name and type of component.
    //! If component is not found - panic.
    let idx = arch.components |> lower_bound(Component(name = name)) <| $(x, y) => x.name < y.name
    if (idx < length(arch.components)) {
        let comp & = unsafe(arch.components[idx])
        if (comp.name == name) {
            expect_type(name, comp.info, default<TT -const -& -#?>)
            unsafe {
                return <- decs_array(type<TT>, comp.data, arch.size)
            }
        }
    }
    panic("decs: component array {name} not found")
}

[expect_dim(value), unsafe_outside_of_for]
def public get_ro(arch : Archetype; name : string; value : auto(TT)[]) : array<TT[typeinfo dim(value)] -const -& -#> const {
    //! Returns const temporary array of component given specific name and type of component for array components.
    unsafe {
        return <- get(arch, name, value)
    }
}

[!expect_dim(value), unsafe_outside_of_for]
def public get_ro(arch : Archetype; name : string; value : auto(TT)) : array<TT -const -& -#> const {
    //! Returns const temporary array of component given specific name and type of component for regular components.
    unsafe {
        return <- get(arch, name, value)
    }
}

def public get_default_ro(arch : Archetype; name : string; value : auto(TT)) : iterator<TT const&> {
    //! Returns const iterator of component given specific name and type of component.
    //! If component is not found - iterator will keep returning the specified value.
    let idx = arch.components |> lower_bound(Component(name = name)) <| $(x, y) => x.name < y.name
    if (idx < length(arch.components)) {
        let comp & = unsafe(arch.components[idx])
        if (comp.name == name) {
            expect_type(name, comp.info, default<TT -const -& -#?>)
            unsafe {
                var it : iterator<TT const&>
                _builtin_make_fixed_array_iterator(it, addr(comp.data[0]), arch.size, comp.stride)
                return <- it
            }
        }
    }
    if (arch.size > int64(INT_MAX)) {
        panic("decs: get_default_ro fallback over {arch.size} entities exceeds INT_MAX (repeat_ref int64 widening is a follow-up)")
    }
    return <- repeat_ref(value, int(arch.size))
}

def public get_optional(arch : Archetype; name : string; value : auto(TT)?) : iterator<TT -const -& -#?> {
    //! Returns const iterator of component given specific name and type of component.
    //! If component is not found - iterator will keep returning default value for the component type.
    let idx = arch.components |> lower_bound(Component(name = name)) <| $(x, y) => x.name < y.name
    if (idx < length(arch.components)) {
        let comp & = unsafe(arch.components[idx])
        if (comp.name == name) {
            expect_type(name, comp.info, default<TT -const -& -#?>)
            var it : iterator<TT -const -& -#?>
            unsafe {
                _builtin_make_fixed_array_iterator(it, addr(comp.data[0]), arch.size, comp.stride)
            }
            return <- it
        }
    }
    if (arch.size > int64(INT_MAX)) {
        panic("decs: get_optional fallback over {arch.size} entities exceeds INT_MAX (repeat int64 widening is a follow-up)")
    }
    return <- repeat(default<TT -const -& -#?>, int(arch.size))
}

def private update_entity_imm(eid : EntityId; blk : lambda<(eid : EntityId; var cmp : ComponentMap) : void>) {
    let lookup = decsState.entityLookup[eid.id]
    if (lookup.generation != eid.generation) return
    var cmp : ComponentMap
    let arch_index = unsafe(decsState.archetypeLookup[lookup.archetype]) - 1
    let eidx = decsState.entityLookup[eid.id].index
    var old_ahash = 0ul    // nolint:LINT010 — written inside the inner scope below, but must outlive that scope
    {
        var arch & = unsafe(decsState.allArchetypes[arch_index])
        cmp |> reserve(length(arch.components))
        for (c in arch.components) {
            var value = ComponentValue(name = c.name, info = c.info)
            unsafe {
                memcpy(addr(value.data), addr(c.data[eidx * int64(c.stride)]), c.stride)
            }
            cmp |> push(value)
        }
        old_ahash = arch.hash
    }
    invoke(blk, eid, cmp)
    cmp |> set("eid", eid)
    let new_ahash = cmp_archetype_hash(cmp)
    if (old_ahash == new_ahash) {
        expect_types(decsState.allArchetypes[arch_index], cmp)
        release_dropped(decsState.allArchetypes[arch_index], eidx, cmp)
        store_entity_row(decsState.allArchetypes[arch_index], cmp, eidx, eid)
    } else {
        add_entity(eid, cmp, new_ahash)
        release_dropped(decsState.allArchetypes[arch_index], eidx, cmp)
        remove_entity(decsState.allArchetypes[arch_index], eidx)
    }
    delete cmp
}

def private create_entity_imm(eid : EntityId; blk : lambda<(eid : EntityId; var cmp : ComponentMap) : void>) {
    var cmp : ComponentMap
    cmp |> push <| make_component("eid", eid)
    invoke(blk, eid, cmp)
    cmp |> set("eid", eid)
    add_entity(eid, cmp, cmp_archetype_hash(cmp))
    delete cmp
}

def private add_entity(eid : EntityId; cmp : ComponentMap; ahash : ComponentHash) {
    with_archetype(ahash, cmp) $(var arch) {
        arch |> grow_components(1)
        store_entity_row(arch, cmp, arch.size++, eid)
    }
}

def private delete_entity_imm(eid : EntityId) {
    let lookup = decsState.entityLookup[eid.id]
    if (lookup.generation == eid.generation) {
        let di = decsState.entityLookup[eid.id].index
        decsState.entityLookup[eid.id].generation = 0
        decsState.entityFreeList |> push(eid)
        let arch_index = unsafe(decsState.archetypeLookup[lookup.archetype]) - 1
        var arch & = unsafe(decsState.allArchetypes[arch_index])
        for (c in arch.components) {
            if (owns_values(c.info)) {
                release_value(c, di)
            }
        }
        remove_entity(arch, di)
    }
}

def public update_entity(entityid : EntityId implicit; var blk : lambda<(eid : EntityId; var cmp : ComponentMap) : void>) {
    //! Creates deferred action to update entity specified by id.
    var deval <- @  capture(<- blk) (var act : DeferAction) {
        update_entity_imm(act.eid, blk)
    }
    deferActions |> emplace(DeferAction(action <- deval, eid = entityid))
}

def public create_entity(var blk : lambda<(eid : EntityId; var cmp : ComponentMap) : void>) {
    //! Creates deferred action to create entity.
    var deval <- @  capture(<- blk) (var act : DeferAction) {
        create_entity_imm(act.eid, blk)
    }
    let eid = new_entity_id()
    deferActions |> emplace(DeferAction(action <- deval, eid = eid))
    return eid
}

def private store_entity_row(var arch : Archetype; cmp : ComponentMap; index : int64; eid : EntityId) {
    for (c, comp in arch.components, cmp) {
        unsafe {
            memcpy(addr(c.data[index * int64(c.stride)]), addr(comp.data), c.stride)
        }
    }
    decsState.entityLookup[eid.id] = (generation = eid.generation, archetype = arch.hash, index = index)
}

def private grow_components(var arch : Archetype; entity_count : int) {
    for (c in arch.components) {
        let newSize = long_length(c.data) + int64(c.stride) * int64(entity_count)
        c.data |> ensure_capacity(newSize)
        c.data |> resize(newSize)
    }
}

def public create_entities(count : int; blk : block<(eid : EntityId; i : int; var cmp : ComponentMap) : void>) {
    //! Creates `count` entities in bulk. All entities must have the same archetype (same set of components). This is much faster than calling `create_entity` in a loop because it does a single archetype lookup and a single resize per component array for the entire batch.
    if (count <= 0) return
    if (insideQuery != 0) {
        panic("decs: can't call `create_entities` from inside query")
    }
    var cmp : ComponentMap
    var first_eid = new_entity_id()
    cmp |> push <| make_component("eid", first_eid)
    invoke(blk, first_eid, 0, cmp)
    cmp |> set("eid", first_eid)
    let ahash = cmp_archetype_hash(cmp)
    with_archetype(ahash, cmp) $(var arch) {
        let base = arch.size
        arch |> grow_components(count)
        store_entity_row(arch, cmp, base, first_eid)
        for (i in range(1, count)) {
            var eid = new_entity_id()
            cmp |> set("eid", eid)
            invoke(blk, eid, i, cmp)
            cmp |> set("eid", eid)
            if (cmp_archetype_hash(cmp) != ahash) {
                panic("decs: create_entities - all entities must have the same components (entity {i} differs from entity 0)")
            }
            expect_types(arch, cmp)
            let eidx = base + int64(i)
            store_entity_row(arch, cmp, eidx, eid)
        }
        arch.size += int64(count)
    }
    delete cmp
}

def public create_entities_from_cmp(count : int; var cmp : ComponentMap;
                                    fill_blk : block<(var arch : Archetype; eidx : int; eid : EntityId; i : int) : void>) {
    //! Creates `count` entities in bulk with maximum performance. Takes a pre-built ComponentMap (used once to establish the archetype shape), then calls `fill_blk` for each entity to write directly into archetype storage, bypassing ComponentMap.
    if (count <= 0) return
    if (insideQuery != 0) {
        panic("decs: can't call `create_entities_from_cmp` from inside query")
    }
    cmp |> set("eid", INVALID_ENTITY_ID)
    let ahash = cmp_archetype_hash(cmp)
    with_archetype(ahash, cmp) $(var arch) {
        let base = arch.size
        arch |> grow_components(count)
        let id_base_long = long_length(decsState.entityLookup)
        if (id_base_long + int64(count) - 1_l > MAX_ENTITY_ID) {
            panic("decs: create_entities_from_cmp would push entityLookup past UINT_MAX (current = {id_base_long}, count = {count}); EntityId.id (uint) widening is required")
        }
        let id_base = uint(id_base_long)
        decsState.entityLookup |> ensure_capacity(id_base_long + int64(count))
        decsState.entityLookup |> resize(id_base_long + int64(count))
        if (base + int64(count) - 1_l > int64(INT_MAX)) {
            panic("decs: create_entities_from_cmp eidx range [{base} .. {base + int64(count)}) exceeds INT_MAX (fill_blk takes int); widening fill_blk to int64 is a follow-up")
        }
        for (i in range(count)) {
            let eid = EntityId(id = id_base + uint(i), generation = 1)
            let eidx = base + int64(i)
            invoke(fill_blk, arch, int(eidx), eid, i)
            decsState.entityLookup[eid.id] = (generation = eid.generation, archetype = ahash, index = eidx)
        }
        arch.size += int64(count)
    }
}

def public delete_entity(entityid : EntityId implicit) {
    //! Creates deferred action to delete entity specified by id.
    var deval <- @(var act : DeferAction) {
        delete_entity_imm(act.eid)
    }
    deferActions |> emplace(DeferAction(action <- deval, eid = entityid))
}

def public commit {
    //! Finishes all deferred actions.
    if (insideQuery != 0) {
        panic("decs: can't call `commit` from inside query")
    }
    var actions <- deferActions
    for (da in actions) {
        da.action |> invoke(da)
    }
    unsafe { delete actions; }
}

def public is_alive(eid : EntityId) : bool {
    //! Returns true if the entity is alive (exists and has not been deleted).
    //! An entity is alive when its id is within bounds and its generation matches the lookup table.
    if (eid == INVALID_ENTITY_ID || int64(eid.id) >= long_length(decsState.entityLookup)) return false
    return decsState.entityLookup[eid.id].generation == eid.generation
}

def public entity_count() : int {
    //! Returns the total number of alive entities across all archetypes.
    //! Panics if the total exceeds INT_MAX — use ``long_entity_count`` for the
    //! int64-safe accessor. Mirrors the ``length`` / ``long_length`` contract.
    var total = 0_l
    for (arch in decsState.allArchetypes) {
        total += arch.size
    }
    if (total > int64(INT_MAX)) {
        panic("decs: entity_count() overflows INT_MAX (total = {total}); use long_entity_count() for int64-safe access")
    }
    return int(total)
}

def public long_entity_count() : int64 {
    //! int64-safe variant of ``entity_count``. Returns the total number of
    //! alive entities across all archetypes without panicking past INT_MAX.
    var total = 0_l
    for (arch in decsState.allArchetypes) {
        total += arch.size
    }
    return total
}

def public get_component(eid : EntityId; name : string; defval : auto(TT)) : TT -const -& -# {
    //! Returns a copy of the named component for the given entity.
    if (!is_alive(eid)) return defval
    let lookup = decsState.entityLookup[eid.id]
    let arch_index = unsafe(decsState.archetypeLookup[lookup.archetype]) - 1
    var arch & = unsafe(decsState.allArchetypes[arch_index])
    let cidx = arch.components |> lower_bound(Component(name = name)) <| $(x, y) => x.name < y.name
    if (cidx < length(arch.components)) {
        var comp & = unsafe(arch.components[cidx])
        if (comp.name == name) {
            unsafe {
                let cvinfo = addr(typeinfo rtti_typeinfo(type<TT -const -& -#>))
                if (comp.info.hash != cvinfo.hash) {
                    type_mismatch(name, comp.info, make_type_info(default<TT -const -& -#?>))
                }
                var result : TT -const -& -#
                memcpy(addr(result), addr(comp.data[lookup.index * int64(comp.stride)]), comp.stride)
                return result
            }
        }
    }
    return defval
}

def public get(var cmp : ComponentMap; name : string; var value : auto(TT)) {
    //! Gets component value specified by name and type.
    //! Will panic if name matches but type does not.
    let idx = lower_bound(cmp, ComponentValue(name = name)) <| $(x, y) => x.name < y.name
    if (idx < length(cmp) && cmp[idx].name == name) {
        unsafe {
            let cvinfo = addr(typeinfo rtti_typeinfo(type<TT -const -& -#>))
            if (cmp[idx].info.hash != cvinfo.hash) {
                type_mismatch(name, cmp[idx].info, make_type_info(default<TT -const -& -#?>))
            }
            memcpy(addr(value), addr(cmp[idx].data), typeinfo sizeof(type<TT const -&>))
        }
    }
    return value
}

struct private SavedValue {
    //! Value that a program with other types can read: a struct by the names of its fields, a number as any number.
    typeName : string
    isNumber : bool
    number : double
    bytes : array<uint8>
    names : array<string>
    parts : array<SavedValue>
}

def private to_bytes(blk : block<(var arch : Archive) : void>) : array<uint8> {
    var stream = new MemSerializer()
    var arch = Archive(reading = false, stream = stream)
    invoke(blk, arch)
    var bytes <- stream->extractData()
    unsafe { delete stream; }
    return <- bytes
}

def private from_bytes(bytes : array<uint8>; blk : block<(var arch : Archive) : void>) : bool {
    var stream = new MemSerializer(bytes)
    var arch = Archive(reading = true, stream = stream)
    invoke(blk, arch)
    let ok = stream->OK()
    unsafe { delete stream; }
    return ok
}

def private serialize_plain(var arch : Archive; var value : auto(TT)&) {
    static_if (typeinfo is_distinct(type<TT>)) {
        arch |> _::serialize(*value)
    } else {
        arch |> _::serialize(value)
    }
}

def private plain_type_name(value : auto(TT)) : string {
    static_if (typeinfo is_variant(type<TT>) || typeinfo is_distinct(type<TT>)) {
        return "{typeinfo fulltypename(type<TT -const -& -#>)} {typeinfo semantic_hash(type<TT -const -& -#>)}"
    } else {
        return "{typeinfo fulltypename(type<TT -const -& -#>)} {typeinfo sizeof(type<TT>)}"
    }
}

def private save_plain(var value : auto(TT)&) : SavedValue {
    var saved = SavedValue(typeName = plain_type_name(value))
    static_if (typeinfo is_numeric(type<TT>) && typeinfo fulltypename(type<TT -const -& -#>) != "float16") {
        saved.isNumber = true
        saved.number = double(value)
    }
    saved.bytes <- to_bytes($(var arch) { arch |> serialize_plain(value); })
    return <- saved
}

def private load_plain(saved : SavedValue; var value : auto(TT)&) : bool {
    if (saved.typeName == plain_type_name(value)) {
        static_if (!typeinfo is_array(value)) {
            memzero(value)
        }
        return from_bytes(saved.bytes, $(var arch) { arch |> serialize_plain(value); })
    }
    static_if (typeinfo is_numeric(type<TT>) && typeinfo fulltypename(type<TT -const -& -#>) != "float16") {
        if (saved.isNumber) {
            value = TT(saved.number)
            return true
        }
    }
    return false
}

def private save_value(var value : auto(TT)&) : SavedValue {
    var saved : SavedValue
    static_if (typeinfo is_struct(type<TT>) || typeinfo is_tuple(type<TT>)) {
        apply(value) $(name : string; field) {
            saved.names |> push(name)
            saved.parts |> emplace(save_value(field))
        }
    } else {
        saved <- save_plain(value)
    }
    return <- saved
}

def private save_value(var value : array<auto(TT)> | auto(TT)[]) : SavedValue {
    var saved : SavedValue
    static_if (typeinfo is_workhorse(type<TT>) && !typeinfo is_enum(type<TT>) && !typeinfo is_distinct(type<TT>)) {
        saved <- save_plain(value)
    } else {
        saved.parts |> reserve(length(value))
        for (element in value) {
            saved.parts |> emplace(save_value(element))
        }
    }
    return <- saved
}

def private save_value(var value : table<auto(KT); auto(VT)>&) : SavedValue {
    var saved = SavedValue(typeName = "table")
    for (k, v in keys(value), values(value)) {
        var key = k
        saved.parts |> emplace(save_plain(key))
        saved.parts |> emplace(save_value(v))
    }
    return <- saved
}

def private load_value(saved : SavedValue; var value : auto(TT)&) : bool {
    static_if (typeinfo is_struct(type<TT>) || typeinfo is_tuple(type<TT>)) {
        value <- default<TT -const -& -#>  // nolint:PERF030,LINT019 - a finalizer must not see an empty value
        var fits = empty(saved.typeName) && length(saved.names) == length(saved.parts)
        apply(value) $(name : string; field) {
            let at = find_index(saved.names, name)
            if (at >= 0 && !load_value(saved.parts[at], field)) {
                fits = false
            }
        }
        return fits
    } else {
        return load_plain(saved, value)
    }
}

def private load_value(saved : SavedValue; var value : array<auto(TT)> | auto(TT)[]) : bool {
    static_if (typeinfo is_workhorse(type<TT>) && !typeinfo is_enum(type<TT>) && !typeinfo is_distinct(type<TT>)) {
        return load_plain(saved, value)
    } else {
        return false if (!empty(saved.typeName) || !empty(saved.names))
        static_if (typeinfo is_array(value)) {
            unsafe {
                delete value
                value |> reserve(length(saved.parts))
                value |> resize(length(saved.parts))
            }
        }
        var fits = length(saved.parts) <= length(value)
        for (part, element in saved.parts, value) {
            fits = load_value(part, element) && fits
        }
        return fits
    }
}

def private load_value(saved : SavedValue; var value : table<auto(KT); auto(VT)>&) : bool {
    return false if (saved.typeName != "table")
    unsafe { delete value; }
    var fits = true
    for (at in range(length(saved.parts) / 2)) {
        var key : KT -const -& -#
        fits = load_plain(saved.parts[at * 2], key) && load_value(saved.parts[at * 2 + 1], unsafe(value[key])) && fits
    }
    return fits && length(value) * 2 == length(saved.parts)
}

// load_state finds instances by name
[never_inline]
def private make_type_info(value : auto(TT)?) : CTypeInfo {
    concept_assert(typeinfo sizeof(type<TT>) <= typeinfo sizeof(type<ComponentValue>.data), "component type {typeinfo typename(type<TT>)} is too big for ComponentValue.data, which holds float4[4]")
    let tinfo = unsafe(addr(typeinfo rtti_typeinfo(type<TT -const -& -#>)))
    var info = CTypeInfo(basicType = tinfo.basicType, mangledName = get_mangled_name(tinfo),
        fullName = typeinfo fulltypename(type<TT -const -& -#>), hash = tinfo.hash, size = tinfo.size)
    info.mkTypeInfo = @@() : TypeInfo const? {
        return unsafe(addr(typeinfo rtti_typeinfo(type<array<TT -const -& -#>>)))
    }
    info.dumper = @@(elem : void?) {
        if (elem == null) return ""
        var pTT = unsafe(reinterpret<TT -const -& -#?>(elem))
        return "{*pTT}"
    }
    info.gc = @@(var src : array<uint8>) : lambda {
        var gc_dummy : array<TT -const -& -#>
        let stride = typeinfo sizeof(type<TT -const -& -#>)
        let size = length(src) / stride
        unsafe {
            _builtin_make_temp_array(gc_dummy, addr(src[0]), size)
        }
        return <- @  capture(<- gc_dummy) {
            pass
        } finally {
            memzero(gc_dummy)
        }
    }
    info.clonner = @@(var dst : array<uint8>; src : array<uint8>) {
        if (empty(src)) return
        let stride = typeinfo sizeof(type<TT -const -& -#>)
        dst |> resize(length(src))
        let size = length(src) / stride
        var dsrc, ssrc : array<TT -const -& -#>
        unsafe {
            _builtin_make_temp_array(dsrc, addr(dst[0]), size)
            _builtin_make_temp_array(ssrc, addr(src[0]), size)
        }
        for (d, s in dsrc, ssrc) {
            d := s
        }
    }
    info.serializer = @@(var arch : Archive; var value : void?) {
        var typed = unsafe(reinterpret<TT -const -& -#?>(value))
        var inscope saved : SavedValue
        if (arch.reading) {
            arch |> serialize(saved)
            return load_value(saved, *typed)
        }
        saved <- save_value(*typed)  // nolint:PERF030,LINT019 - fresh target
        arch |> serialize(saved)
        return true
    }
    static_if (typeinfo can_delete(type<TT -const -& -#>)) {
        info.eraser = @@(var arr : array<uint8>) {
            if (empty(arr)) return
            let stride = typeinfo sizeof(type<TT -const -& -#>)
            for (i in range(length(arr) / stride)) {
                let offset = i * stride
                unsafe {
                    var adel = addr<TT -const -& -#?>(arr[offset])
                    delete *adel
                }
            }
        }
    }
    return info
}

def private make_component(name : string; value : auto(TT)) {
    var cv = ComponentValue(name = name, info = make_type_info(default<TT -const -& -#?>))
    unsafe {
        memcpy(addr(cv.data), addr(value), typeinfo sizeof(value))
    }
    return cv
}

def public set(var cmp : ComponentMap; name : string; value : auto(TT) ==const) {
    //! Set component value specified by name and type.
    //! If value already exists, it is overwritten. If already existing value type is not the same - panic.
    concept_assert(typeinfo can_copy(value),
        "a component that can't be copied moves in; pass a mutable value")
    set_named(cmp, name, value)
}

def public set(var cmp : ComponentMap; name : string; var value : auto(TT) ==const) {
    //! Set component value specified by name and type; an existing
    //! value is overwritten, and one of another type panics.
    //! A value that can't be copied moves in; `value` is left empty.
    set_named(cmp, name, value)
    release_moved(value)
}

def private set_named(var cmp : ComponentMap; name : string; value : auto(TT)) {
    let cv = make_component(name, value)
    let idx = lower_bound(cmp, ComponentValue(name = name)) <| cmp_by(_.name)
    if (idx < length(cmp) && cmp[idx].name == name) {
        if (cmp[idx].info.hash != cv.info.hash) {
            type_mismatch(name, cmp[idx].info, cv.info)
        }
        cmp[idx] = cv
    } else {
        cmp |> push(cv, idx)
    }
}

def public find_component_index(arch : Archetype; name : string) : int {
    //! Returns the index of a named component within the archetype's component array.
    //! Used to resolve component locations once, then write many entities via `set_direct_at`.
    for (i in range(length(arch.components))) {
        if (arch.components[i].name == name) return i
    }
    panic("decs: find_component_index - component '{name}' not found in archetype")
}

def public set_direct_at(var arch : Archetype; comp_idx : int; eidx : int;
                         value : auto(TT) ==const) {
    //! Writes a component value directly into archetype storage by pre-resolved component index.
    //! O(1) per write — use `find_component_index` once, then this for each entity.
    concept_assert(typeinfo can_copy(value),
        "a component that can't be copied moves in; pass a mutable value")
    write_direct_at(arch, comp_idx, eidx, value)
}

def public set_direct_at(var arch : Archetype; comp_idx : int; eidx : int;
                         var value : auto(TT) ==const) {
    //! Writes a component value into archetype storage by
    //! pre-resolved component index.
    //! A value that can't be copied moves in; `value` is left empty.
    write_direct_at(arch, comp_idx, eidx, value)
    release_moved(value)
}

def private write_direct_at(var arch : Archetype; comp_idx : int; eidx : int; value : auto(TT)) {
    //! releases what the slot holds; a fresh slot is zero
    let offset = eidx * arch.components[comp_idx].stride
    unsafe {
        static_if (!typeinfo can_copy(value) && typeinfo can_delete(type<TT -const -& -#>)) {
            var held = addr<TT -const -& -#?>(arch.components[comp_idx].data[offset])
            delete *held
        }
        memcpy(addr(arch.components[comp_idx].data[offset]), addr(value), typeinfo sizeof(value))
    }
}

def public set_direct(var arch : Archetype; name : string; eidx : int; value : auto(TT) ==const) {
    //! Writes a component value directly into archetype storage at the given entity index.
    //! Convenience wrapper — does a name lookup per call. For bulk writes, prefer
    //! `find_component_index` + `set_direct_at` to resolve the name once.
    set_direct_at(arch, find_component_index(arch, name), eidx, value)
}

def public set_direct(var arch : Archetype; name : string; eidx : int;
                      var value : auto(TT) ==const) {
    //! Writes a component value into archetype storage at the given
    //! entity index, with a name lookup per call.
    //! A value that can't be copied moves in; `value` is left empty.
    set_direct_at(arch, find_component_index(arch, name), eidx, value)
}

struct private SavedColumn {
    name : string
    typeName : string
    isTemplate : bool
    inTemplate : bool
    values : array<array<uint8>>  //! an empty value is the default of the template, no values: removed from the entity
}

typedef private SavedArchetype = array<SavedColumn>

struct private SavedState {
    numIds : int64
    freeList : array<EntityId>
    archetypes : array<SavedArchetype>
}

def private save_component(info : CTypeInfo; var value : void?) : array<uint8> =>
    <- to_bytes($(var arch) { invoke(info.serializer, arch, value); })

def private load_component(info : CTypeInfo; bytes : array<uint8>; var value : void?) : bool {
    var fits = false
    return from_bytes(bytes, $(var arch) { fits = invoke(info.serializer, arch, value); }) && fits
}

def public save_state() : array<uint8> {
    //! Commits, then saves all entities for `load_state`, also of a program with other types. Not for use inside a query.
    for (_ in range(16)) {
        commit()
        break if (empty(deferActions))
    }
    var inscope state <- SavedState(numIds = long_length(decsState.entityLookup))
    state.freeList := decsState.entityFreeList
    state.archetypes := decsState.waitingArchetypes
    for (arch in decsState.allArchetypes) {
        continue if (arch.size == 0_l)
        var inscope defaults : ComponentMap
        for (c in arch.components) {
            decsTemplates |> get(c.name) $(apply_defaults) {
                invoke(apply_defaults, defaults)
            }
        }
        var columns : SavedArchetype
        columns |> reserve(length(arch.components))
        for (c in arch.components) {
            columns |> emplace(SavedColumn(name = c.name, typeName = c.info.fullName,
                isTemplate = decsTemplates |> key_exists(c.name),
                values <- [for (row in range64(arch.size)); save_component(c.info, unsafe(addr(c.data[row * int64(c.stride)])))]))
        }
        for (cv in defaults) {
            let at = find_index_if(columns) $(c) => c.name == cv.name
            if (at < 0) {
                columns |> emplace(SavedColumn(name = cv.name))
                continue
            }
            var inscope initial <- save_component(cv.info, unsafe(addr(cv.data)))
            columns[at].inTemplate = true
            for (saved in columns[at].values) {
                continue if (length(saved) != length(initial))
                unsafe {
                    if (memcmp(addr(saved[0]), addr(initial[0]), length(initial)) == 0) {
                        delete saved
                    }
                }
            }
        }
        state.archetypes |> emplace(columns)
    }
    return <- mem_archive_save(state)
}

def private program_types() : table<string; CTypeInfo> {
    var types : table<string; CTypeInfo>
    context_for_each_function() $(info) {
        if (starts_with(info.name, "decs`make_type_info`")) {
            let maker = unsafe(reinterpret<function<(value : void?) : CTypeInfo>>(get_function_by_mangled_name_hash(info.hash)))
            let made = invoke(maker, null)
            types[made.fullName] = made
        }
    }
    return <- types
}

def public load_state(var data : array<uint8>) : array<string> {
    //! Does `restart`, then loads the entities of `save_state` by the names of components and fields. Not for use inside a query.
    //! A value equal to the default of its template follows the new default. Entities of a removed template wait until it is back.
    //! Returns a text for each removed template and each component that lost values, but not for a removed field.
    var losses : array<string>
    var inscope state : SavedState
    data |> mem_archive_load(state)
    restart()
    decsState.entityFreeList <- state.freeList
    decsState.entityLookup |> reserve(state.numIds)
    decsState.entityLookup |> resize(state.numIds)
    var inscope types <- program_types()
    for (columns in state.archetypes) {
        var inscope removed <- [for (c in columns); "{c.name} is removed, its entities wait for it"; where c.isTemplate && !(decsTemplates |> key_exists(c.name))]
        if (!empty(removed)) {
            losses |> push_from(removed)
            decsState.waitingArchetypes |> emplace(columns)
            continue
        }
        for (column in columns) {
            decsTemplates |> get(column.name) $(apply_defaults) {
                var inscope defaults : ComponentMap
                invoke(apply_defaults, defaults)
                for (cv in defaults) {
                    decsState.componentTypeCheck[cv.name] = cv.info
                }
            }
        }
    }
    decsState.componentTypeCheck["eid"] = make_type_info(default<EntityId?>)
    for (columns in state.archetypes) {
        continue if (empty(columns))
        var inscope entities : array<ComponentMap>
        entities |> reserve(length(columns[0].values))
        entities |> resize(length(columns[0].values))
        for (column in columns) {
            decsTemplates |> get(column.name) $(apply_defaults) {
                for (cmp in entities) {
                    invoke(apply_defaults, cmp)
                }
            }
        }
        for (column in columns) {
            if (empty(column.values)) {
                for (cmp in entities) {
                    cmp |> remove(column.name)
                }
                continue
            }
            let at = lower_bound(entities[0], ComponentValue(name = column.name)) <| cmp_by(_.name)
            if (at == length(entities[0]) || entities[0][at].name != column.name) {
                continue if (column.inTemplate && column.name != "eid")
                let info = decsState.componentTypeCheck?[column.name] ?? types?[column.typeName] ?? CTypeInfo()
                if (info.hash == 0ul) {
                    losses |> push("component '{column.name}' is removed, no component uses its type '{column.typeName}'")
                    continue
                }
                for (cmp in entities) {
                    cmp |> push(ComponentValue(name = column.name, info = info), at)
                }
            }
            var fits = true
            for (cmp, saved in entities, column.values) {
                if (!empty(saved)) {
                    fits = load_component(cmp[at].info, saved, unsafe(addr(cmp[at].data))) && fits
                }
            }
            if (!fits) {
                losses |> push("component '{column.name}' lost values, '{column.typeName}' is now another type")
            }
        }
        for (cmp in entities) {
            let eid = *unsafe(addr<EntityId?>(cmp.eid.data))
            add_entity(eid, cmp, cmp_archetype_hash(cmp))
        }
    }
    sort_unique(losses)
    return <- losses
}

def public has(cmp : ComponentMap; name : string) {
    //! Returns true if component map has specified component.
    return binary_search(cmp, ComponentValue(name = name)) <| cmp_by(_.name)
}

def public remove(var cmp : ComponentMap; name : string) {
    //! Removes specified value from the component map.
    let idx = lower_bound(cmp, ComponentValue(name = name)) <| cmp_by(_.name)
    if (idx < length(cmp) && cmp[idx].name == name) {
        cmp |> erase(idx)
    }
}

