options gen2
options force_inscope_pod
options indenting = 4

module jit_x64_type_info shared private

//! The blob's own copy of the runtime's description of a type: each
//! record of the graph `daslib/jit_type_info` reads, laid in the data
//! area in the C layout the runtime reads, with every pointer a label
//! of the blob

require asm/asm_x64
require asm/jit_x64_frame
require daslib/ast
require daslib/jit_type_info
require daslib/rtti

//! the label of the blob's copy of the runtime's description of `t`
def public type_info_of(var prog : JitProgram; t : TypeDecl const?) : Label {
    let ti = make_type_info_structure(*prog.ctx, unsafe(reinterpret<TypeDecl?>(t)))
    return record_label(prog, type_info_record(prog.type_graph, ti))
}

//! the record `index` of the graph, laid on the first ask; no label
//! for -1
def private record_label(var prog : JitProgram; index : int) : Label {
    return Label() if (index < 0)
    return late_of(prog, prog.rtti_copies, index) $(l) {
        let kind = prog.type_graph.records[index].kind
        var r = DataRecord(target = l, map_name = record_name(prog.type_graph.records[index]))
        let value_count = length(prog.type_graph.records[index].values)
        let values_per_element = (prog.type_graph.records[index].count > 1
            ? type_info_values_per_element(kind) : value_count)
        let size = runtime_size(kind)
        for (v, i in prog.type_graph.records[index].values, count()) {
            put_value(prog, r, v)
            if (size != 0 && (i + 1) % values_per_element == 0) {
                pad_to_runtime_size(r, size * ((i + 1) / values_per_element), "{kind}")
            }
        }
        prog.records |> emplace(r)
    }
}

def private put_value(var prog : JitProgram; var r : DataRecord; v : TypeInfoValue) {
    if (v.kind == TypeInfoValueKind.record) {
        r |> put_address(record_label(prog, v.record))
    } elif (v.kind == TypeInfoValueKind.text) {
        r |> put_address(text_of(prog, v.text))
    } elif (v.kind == TypeInfoValueKind.word32) {
        r |> put(uint(v.bits))
    } elif (v.kind == TypeInfoValueKind.word64) {
        r |> put(v.bits)
    } elif (!empty(v.text)) {
        r |> align(16)
        r |> put_address(text_of(prog, v.text))
        r |> put(0ul)
    } elif (v.record >= 0) {
        r |> put(prog.type_graph.constants[v.record])
    } else {
        r |> put(uint4(0))
    }
}

//! 0 for a list of plain words or pointers, which carries no padding
def private runtime_size(kind : TypeInfoRecordKind) : int {
    return typeinfo sizeof(type<TypeInfo>) if (kind == TypeInfoRecordKind.type_info)
    return typeinfo sizeof(type<VarInfo>) if (kind == TypeInfoRecordKind.var_info)
    return typeinfo sizeof(type<StructInfo>) if (kind == TypeInfoRecordKind.struct_info)
    return typeinfo sizeof(type<EnumInfo>) if (kind == TypeInfoRecordKind.enum_info)
    return typeinfo sizeof(type<EnumValueInfo>) if (kind == TypeInfoRecordKind.enum_value)
    return typeinfo sizeof(type<AnnotationInfo>) if (kind == TypeInfoRecordKind.annotation
                                                     || kind == TypeInfoRecordKind.annotations)
    return typeinfo sizeof(type<AnnotationArgumentInfo>) if (kind == TypeInfoRecordKind.arguments)
    return 0
}

[arch(at = "../ARCHITECTURE.md#runtime-records")]
def private pad_to_runtime_size(var r : DataRecord; size : int; what : string) {
    if (length(r.bytes) > size) {
        panic("jit_x64: a copy of {what} takes {length(r.bytes)} bytes, the runtime's {size}")
    }
    r.bytes |> resize(size)
}
