options gen2
options force_inscope_pod
options indenting = 4

module jit_type_info shared public

//! The runtime's description of a type as a graph a JIT lays out as
//! its own data: every record `make_type_info_structure` builds, read
//! once, each value in the field order of the runtime's C structure.
//! The graph names no layout - a JIT lays each record the way its
//! target lays the structure

require daslib/rtti

//! what a record of the graph is
enum TypeInfoRecordKind {
    type_info       //! a `TypeInfo`
    var_info        //! a `VarInfo`: the fields of a `TypeInfo`, then its own
    struct_info     //! a `StructInfo`
    enum_info       //! an `EnumInfo`
    enum_value      //! an `EnumValueInfo`
    annotation      //! an `AnnotationInfo`
    annotations     //! `count` `AnnotationInfo`s, one after the other
    arguments       //! `count` `AnnotationArgumentInfo`s, one after the other
    pointers        //! `count` addresses of records
    names           //! `count` addresses of texts
    dims            //! `count` 32-bit dimensions
}

//! what a value of a record is
enum TypeInfoValueKind {
    record      //! the address of the record `record`, null for -1
    text        //! the address of the bytes of `text`
    word32      //! `bits` in 32 bits
    word64      //! `bits` in 64 bits
    vector      //! VarInfo constant index, string relocation, or zero.
}

struct TypeInfoValue {
    kind : TypeInfoValueKind
    record : int = -1
    text : string
    bits : uint64
}

struct TypeInfoRecord {
    kind : TypeInfoRecordKind
    //! what the record describes, for a map or a dump; may be empty
    name : string
    count : int
    values : array<TypeInfoValue>
}

//! the records of every description a JIT asked for, each read once
struct TypeInfoGraph {
    emit_defaults : bool
    constants : array<uint4>
    records : array<TypeInfoRecord>
    by_address : table<uint64; int>
    by_annotation : table<string; int>
}

//! how many values one element of a record of `kind` takes when the
//! record holds `count` of them
def type_info_values_per_element(kind : TypeInfoRecordKind) : int {
    return 5 if (kind == TypeInfoRecordKind.annotations)
    return 4 if (kind == TypeInfoRecordKind.arguments)
    return 1
}

//! the record's kind, then what it describes when the graph knows
def record_name(r : TypeInfoRecord) : string => empty(r.name) ? "{r.kind}" : "{r.kind} {r.name}"

//! the index of the record of `ti`, -1 for null
def type_info_record(var g : TypeInfoGraph; ti : TypeInfo const?) : int {
    return -1 if (ti == null)
    let key = intptr(unsafe(reinterpret<void?>(ti)))
    return known_or_new(g, key, TypeInfoRecordKind.type_info, "") $(var values) {
        put_type_info_fields(g, values, ti)
    }
}

def private record_at(index : int) : TypeInfoValue =>
    TypeInfoValue(kind = TypeInfoValueKind.record, record = index)

def private text(s : string) : TypeInfoValue =>
    TypeInfoValue(kind = TypeInfoValueKind.text, text = s)

def private word32_of(v : uint) : TypeInfoValue =>
    TypeInfoValue(kind = TypeInfoValueKind.word32, bits = uint64(v))

def private word64_of(v : uint64) : TypeInfoValue =>
    TypeInfoValue(kind = TypeInfoValueKind.word64, bits = v)

//! the index is registered before `fill` runs, so a description that
//! refers back to itself finds it
def private known_or_new(var g : TypeInfoGraph; key : uint64; kind : TypeInfoRecordKind;
                         name : string;
                         fill : block<(var values : array<TypeInfoValue>) : void>) : int {
    let known = g.by_address?[key] ?? -1
    return known if (known >= 0)
    let index = new_record(g, kind, 1)
    g.records[index].name = name
    g.by_address |> insert(key, index)
    var values : array<TypeInfoValue>
    fill |> invoke(values)
    g.records[index].values <- values
    return index
}

def private new_record(var g : TypeInfoGraph; kind : TypeInfoRecordKind; count : int) : int {
    let index = length(g.records)
    g.records |> emplace(TypeInfoRecord(kind = kind, count = count))
    return index
}

//! a list record of `values`, `count` elements long; -1 for none
def private list_record(var g : TypeInfoGraph; kind : TypeInfoRecordKind; count : int;
                        var values : array<TypeInfoValue>) : int {
    return -1 if (count == 0)
    let index = new_record(g, kind, count)
    g.records[index].values <- values
    return index
}

//! the fields a `TypeInfo` and a `VarInfo` share
[arch(at = "ARCHITECTURE.md#jit-type-info")]
def private put_type_info_fields(var g : TypeInfoGraph; var values : array<TypeInfoValue>;
                                 ti : TypeInfo const?) {
    let bt = ti.basicType
    if (bt == Type.tHandle) {
        values |> push(record_at(annotation_record(g, ti.annotation_or_name)))
    } elif (bt == Type.tStructure) {
        values |> push(record_at(struct_record(g, ti.structType)))
    } elif (bt == Type.tEnumeration || bt == Type.tEnumeration8 || bt == Type.tEnumeration16
            || bt == Type.tEnumeration64) {
        values |> push(record_at(enum_record(g, ti.enumType)))
    } else {
        values |> push(record_at(-1))
    }
    values |> push(record_at(type_info_record(g, ti.firstType)))
    values |> push(record_at(type_info_record(g, ti.secondType)))
    let n = int(ti.argCount)
    var arg_types = -1
    if (ti.argTypes != null) {
        var refs <- [for (i in range(n)); record_at(type_info_record(g, unsafe(ti.argTypes[i])))]
        arg_types = list_record(g, TypeInfoRecordKind.pointers, n, refs)
    }
    values |> push(record_at(arg_types))
    var arg_names = -1
    if (ti.argNames != null) {
        var names <- [for (i in range(n)); text(unsafe(ti.argNames[i]))]
        arg_names = list_record(g, TypeInfoRecordKind.names, n, names)
    }
    values |> push(record_at(arg_names))
    var dims <- [for (i in range(int(ti.dimSize))); word32_of(unsafe(ti.dim[i]))]
    values |> push(record_at(list_record(g, TypeInfoRecordKind.dims, int(ti.dimSize), dims)))
    values |> push(word64_of(ti.hash))
    values |> push(word32_of(uint(bt)))
    values |> push(word32_of(uint(emitted_type_flags(ti.flags, g.emit_defaults))))
    values |> push(word32_of(ti.size))
    values |> push(word32_of(ti.argCount))
    values |> push(word32_of(ti.dimSize))
}

[arch(at = "ARCHITECTURE.md#jit-type-info")]
def private struct_record(var g : TypeInfoGraph; si : StructInfo const?) : int {
    return -1 if (si == null)
    let key = intptr(unsafe(reinterpret<void?>(si)))
    return known_or_new(g, key, TypeInfoRecordKind.struct_info, si.name) $(var values) {
        let n = int(si.count)
        var fields <- [for (i in range(n)); record_at(field_record(g, unsafe(si.fields[i])))]
        values |> push(text(si.name))
        values |> push(text(si.module_name))
        values |> push(record_at(list_record(g, TypeInfoRecordKind.pointers, n, fields)))
        values |> push(record_at(annotations_record(g, si)))
        values |> push(word64_of(si.hash))
        values |> push(word64_of(si.init_mnh))
        values |> push(word32_of(uint(si.flags)))
        values |> push(word32_of(si.count))
        values |> push(word32_of(si.size))
        values |> push(word32_of(si.firstGcField))
        values |> push(word32_of(si.annotation_count))
    }
}

[arch(at = "ARCHITECTURE.md#jit-type-info")]
def private field_record(var g : TypeInfoGraph; vi : VarInfo const?) : int {
    let index = new_record(g, TypeInfoRecordKind.var_info, 1)
    g.records[index].name = vi.name
    var values : array<TypeInfoValue>
    put_type_info_fields(g, values, unsafe(reinterpret<TypeInfo const?>(vi)))
    var init = TypeInfoValue(kind = TypeInfoValueKind.vector)
    if (g.emit_defaults && (vi.flags.hasInitValue || vi.flags.defaultStruct)) {
        if (vi.basicType == Type.tString) {
            init.text = vi.sValue
        } else {
            let lanes = *unsafe(addr<uint4 const?>(vi.value))
            if (lanes != uint4(0)) {
                init.record = length(g.constants)
                g.constants |> push(lanes)
            }
        }
    }
    values |> push(init)
    values |> push(text(vi.name))
    values |> push(record_at(arguments_record(g, *vi, int(vi.annotation_argument_count))))
    values |> push(word32_of(vi.annotation_argument_count))
    values |> push(word32_of(vi.offset))
    values |> push(word32_of(vi.nextGcField))
    g.records[index].values <- values
    return index
}

[arch(at = "ARCHITECTURE.md#jit-type-info")]
def private enum_record(var g : TypeInfoGraph; ei : EnumInfo const?) : int {
    return -1 if (ei == null)
    let key = intptr(unsafe(reinterpret<void?>(ei)))
    return known_or_new(g, key, TypeInfoRecordKind.enum_info, ei.name) $(var values) {
        var refs : array<TypeInfoValue>
        refs |> reserve(int(ei.count))
        for (i in range(int(ei.count))) {
            let ev = unsafe(ei.fields[i])
            var pair <- [text(ev.name), word64_of(uint64(ev.value))]
            refs |> push(record_at(list_record(g, TypeInfoRecordKind.enum_value, 1, pair)))
        }
        values |> push(text(ei.name))
        values |> push(text(ei.module_name))
        values |> push(record_at(list_record(g, TypeInfoRecordKind.pointers, int(ei.count), refs)))
        values |> push(word32_of(ei.count))
        values |> push(word64_of(ei.hash))
        values |> push(word32_of(ei.flags))
        values |> push(record_at(annotations_record(g, ei)))
        values |> push(word32_of(ei.annotation_count))
    }
}

[arch(at = "ARCHITECTURE.md#jit-type-info")]
def private annotation_record(var g : TypeInfoGraph; ann : TypeAnnotation const?) : int {
    return -1 if (ann == null)
    let key = "{ann._module.name}::{ann.name}"
    let known = g.by_annotation?[key] ?? -1
    return known if (known >= 0)
    var values : array<TypeInfoValue>
    put_annotation(values, string(ann.name), string(ann._module.name), -1, 0u)
    let index = list_record(g, TypeInfoRecordKind.annotation, 1, values)
    g.records[index].name = key
    g.by_annotation |> insert(key, index)
    return index
}

//! the annotations of a structure or an enumeration
def private annotations_record(var g : TypeInfoGraph; struct_or_enum) : int {
    let count = int(struct_or_enum.annotation_count)
    var values : array<TypeInfoValue>
    for (i in range(count)) {
        let ann & = get_annotation(*struct_or_enum, i)
        let args = arguments_record(g, ann, int(ann.count))
        put_annotation(values, string(ann.name), string(ann.module_name), args, ann.count)
    }
    return list_record(g, TypeInfoRecordKind.annotations, count, values)
}

//! the `count` arguments of an annotation or a field
[arch(at = "ARCHITECTURE.md#jit-type-info")]
def private arguments_record(var g : TypeInfoGraph; annotation_or_field; count : int) : int {
    var values : array<TypeInfoValue>
    values |> reserve(count * type_info_values_per_element(TypeInfoRecordKind.arguments))
    for (i in range(count)) {
        let arg = get_annotation_argument(annotation_or_field, i)
        values |> push(word32_of(uint(arg.basicType)))
        values |> push(text(string(arg.name)))
        values |> push(arg.basicType == Type.tString ? text(string(arg.sValue)) : record_at(-1))
        values |> push(word64_of(arg.ulValue))
    }
    return list_record(g, TypeInfoRecordKind.arguments, count, values)
}

[arch(at = "ARCHITECTURE.md#jit-type-info")]
def private put_annotation(var values : array<TypeInfoValue>; name, module_name : string;
                           args : int; count : uint) {
    values |> push(text(name))
    values |> push(text(module_name))
    values |> push(record_at(args))
    values |> push(word32_of(count))
    values |> push(record_at(-1))
}
