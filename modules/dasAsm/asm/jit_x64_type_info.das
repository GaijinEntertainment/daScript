options gen2
options indenting = 4

module jit_x64_type_info shared private

//! The blob's own copy of the runtime's description of a type: every
//! record of the graph `make_type_info_structure` builds - the type,
//! its structure with each field, its enumeration with each value,
//! the annotation of a handled type - laid in the data area in the C
//! layout the runtime reads, with every pointer a label of the blob

require asm/asm_x64
require asm/jit_x64_frame
require daslib/ast
require daslib/rtti

//! pads `r` to `size` bytes, the runtime's size of the structure it
//! copies; a record that ran past it does not match the runtime's
//! layout
def private pad_to_runtime_size(var r : DataRecord; size : int; what : string) {
    if (length(r.bytes) > size) {
        panic("jit_x64: a copy of {what} takes {length(r.bytes)} bytes, the runtime's {size}")
    }
    r.bytes |> resize(size)
}

//! a record of the addresses of `labels`, in their order
def public addresses_record(var prog : JitProgram; labels : array<Label>;
                            map_name : string) : Label {
    let l = late_label(prog)
    var r = DataRecord(target = l, map_name = map_name)
    for (x in labels) {
        r |> put_address(x)
    }
    prog.records |> emplace(r)
    return l
}

def private put_argument(var prog : JitProgram; var r : DataRecord; arg : AnnotationArgumentInfo) {
    r |> put(uint(arg.basicType))
    r |> put_address(text_of(prog, arg.name))
    r |> put_address(arg.basicType == Type.tString ? text_of(prog, arg.sValue) : Label())
    r |> put(arg.ulValue)
}

//! the flat array of the `count` arguments of an annotation or a
//! field; no label for none
def private arguments_record(var prog : JitProgram; info; count : int) : Label {
    return Label() if (count == 0)
    let l = late_label(prog)
    var r = DataRecord(target = l, map_name = "annotation arguments")
    for (i in range(count)) {
        put_argument(prog, r, get_annotation_argument(info, i))
    }
    prog.records |> emplace(r)
    return l
}

def private put_annotation(var prog : JitProgram; var r : DataRecord; name, module_name : string;
                           args : Label; count : uint) {
    r |> put_address(text_of(prog, name))
    r |> put_address(text_of(prog, module_name))
    r |> put_address(args)
    r |> put(count)
    r |> put(0ul)
}

//! the runtime finds the annotation by name on first use and keeps it
//! in the record's last word
def private annotation_of(var prog : JitProgram; ann : TypeAnnotation const?) : Label {
    return Label() if (ann == null)
    let key = "{ann._module.name}::{ann.name}"
    return late_of(prog, prog.annotation_infos, key) $(l) {
        var r = DataRecord(target = l, map_name = "annotation {key}")
        put_annotation(prog, r, string(ann.name), string(ann._module.name), Label(), 0u)
        pad_to_runtime_size(r, typeinfo sizeof(type<AnnotationInfo>), "AnnotationInfo")
        prog.records |> emplace(r)
    }
}

//! the annotations of a structure or an enumeration, one flat
//! array; no label for none
def private annotations_record(var prog : JitProgram; info) : Label {
    let count = int(info.annotation_count)
    return Label() if (count == 0)
    let l = late_label(prog)
    var r = DataRecord(target = l, map_name = "annotations")
    for (i in range(count)) {
        let ann & = get_annotation(*info, i)
        let args = arguments_record(prog, ann, int(ann.count))
        put_annotation(prog, r, string(ann.name), string(ann.module_name), args, ann.count)
    }
    prog.records |> emplace(r)
    return l
}

def private copy_type(var prog : JitProgram; ti : TypeInfo const?) : Label {
    return Label() if (ti == null)
    return late_of(prog, prog.rtti_copies, intptr(unsafe(reinterpret<void?>(ti)))) $(l) {
        var r = DataRecord(target = l, map_name = "type info")
        put_type(prog, r, ti)
        pad_to_runtime_size(r, typeinfo sizeof(type<TypeInfo>), "TypeInfo")
        prog.records |> emplace(r)
    }
}

//! the fields a `TypeInfo` and a `VarInfo` share, at the head of both
def private put_type(var prog : JitProgram; var r : DataRecord; ti : TypeInfo const?) {
    let bt = ti.basicType
    if (bt == Type.tHandle) {
        r |> put_address(annotation_of(prog, ti.annotation_or_name))
    } elif (bt == Type.tStructure) {
        r |> put_address(copy_struct(prog, ti.structType))
    } elif (bt == Type.tEnumeration || bt == Type.tEnumeration8 || bt == Type.tEnumeration16
            || bt == Type.tEnumeration64) {
        r |> put_address(copy_enum(prog, ti.enumType))
    } else {
        r |> put_address(Label())
    }
    r |> put_address(copy_type(prog, ti.firstType))
    r |> put_address(copy_type(prog, ti.secondType))
    let n = int(ti.argCount)
    var arg_types = Label()
    if (ti.argTypes != null) {
        let labels <- [for (i in range(n)); copy_type(prog, unsafe(ti.argTypes[i]))]
        arg_types = addresses_record(prog, labels, "argument types")
    }
    r |> put_address(arg_types)
    var arg_names = Label()
    if (ti.argNames != null) {
        let labels <- [for (i in range(n)); text_of(prog, unsafe(ti.argNames[i]))]
        arg_names = addresses_record(prog, labels, "argument names")
    }
    r |> put_address(arg_names)
    var dim = Label()
    if (ti.dimSize != 0u) {
        dim = late_label(prog)
        var d = DataRecord(target = dim, map_name = "dimensions")
        for (i in range(int(ti.dimSize))) {
            d |> put(unsafe(ti.dim[i]))
        }
        prog.records |> emplace(d)
    }
    r |> put_address(dim)
    r |> put(ti.hash)
    r |> put(uint(bt))
    r |> put(uint(ti.flags))
    r |> put(ti.size)
    r |> put(ti.argCount)
    r |> put(ti.dimSize)
}

def private copy_struct(var prog : JitProgram; si : StructInfo const?) : Label {
    return Label() if (si == null)
    return late_of(prog, prog.rtti_copies, intptr(unsafe(reinterpret<void?>(si)))) $(l) {
        let fields <- [for (i in range(int(si.count))); copy_field(prog, unsafe(si.fields[i]))]
        var r = DataRecord(target = l, map_name = "struct info {si.name}")
        r |> put_address(text_of(prog, si.name))
        r |> put_address(text_of(prog, si.module_name))
        r |> put_address(addresses_record(prog, fields, "fields"))
        r |> put_address(annotations_record(prog, si))
        r |> put(si.hash)
        r |> put(si.init_mnh)
        r |> put(uint(si.flags))
        r |> put(si.count)
        r |> put(si.size)
        r |> put(si.firstGcField)
        r |> put(si.annotation_count)
        pad_to_runtime_size(r, typeinfo sizeof(type<StructInfo>), "StructInfo")
        prog.records |> emplace(r)
    }
}

def private copy_field(var prog : JitProgram; vi : VarInfo const?) : Label {
    let l = late_label(prog)
    var r = DataRecord(target = l, map_name = "field {vi.name}")
    put_type(prog, r, unsafe(reinterpret<TypeInfo const?>(vi)))
    let no_initial_value = float4(0.0)
    r |> put(no_initial_value)
    r |> put_address(text_of(prog, vi.name))
    r |> put_address(arguments_record(prog, *vi, int(vi.annotation_argument_count)))
    r |> put(vi.annotation_argument_count)
    r |> put(vi.offset)
    r |> put(vi.nextGcField)
    pad_to_runtime_size(r, typeinfo sizeof(type<VarInfo>), "VarInfo")
    prog.records |> emplace(r)
    return l
}

def private copy_enum(var prog : JitProgram; ei : EnumInfo const?) : Label {
    return Label() if (ei == null)
    return late_of(prog, prog.rtti_copies, intptr(unsafe(reinterpret<void?>(ei)))) $(l) {
        var values : array<Label>
        values |> reserve(int(ei.count))
        for (i in range(int(ei.count))) {
            let ev = unsafe(ei.fields[i])
            let v = late_label(prog)
            var e = DataRecord(target = v, map_name = "enum value {ev.name}")
            e |> put_address(text_of(prog, ev.name))
            e |> put(uint64(ev.value))
            pad_to_runtime_size(e, typeinfo sizeof(type<EnumValueInfo>), "EnumValueInfo")
            prog.records |> emplace(e)
            values |> push(v)
        }
        var r = DataRecord(target = l, map_name = "enum info {ei.name}")
        r |> put_address(text_of(prog, ei.name))
        r |> put_address(text_of(prog, ei.module_name))
        r |> put_address(addresses_record(prog, values, "enum values"))
        r |> put(ei.count)
        r |> put(ei.hash)
        r |> put(ei.flags)
        r |> put_address(annotations_record(prog, ei))
        r |> put(ei.annotation_count)
        pad_to_runtime_size(r, typeinfo sizeof(type<EnumInfo>), "EnumInfo")
        prog.records |> emplace(r)
    }
}

//! the label of the blob's copy of the runtime's description of the
//! type `t`
def public type_info_of(var prog : JitProgram; t : TypeDecl const?) : Label =>
    copy_type(prog, make_type_info_structure(*prog.ctx, unsafe(reinterpret<TypeDecl?>(t))))
