options gen2
options no_unused_function_arguments = false

require dastest/testing_boost public
require daslib/ast_boost
require daslib/rtti
require _annotation64_builder
require daslib/ast
require daslib/ast_verify
require daslib/enum_trait

[wide_field_arguments(copied=4102444800l)]
struct BuiltWideArguments { field : int }
[test(description = "annotation arguments built by a macro or copied keep all 64 bits of signed and unsigned values")]
def macro_built_and_copied_annotation_values_keep_all_bits(t : T?) {
    let info = (typeinfo rtti_typeinfo(type<BuiltWideArguments>)).structType
    var seen = 0
    unsafe {
        for (field in *info) {
            for (arg in each_annotation_argument(field)) {
                let value = get_annotation_argument_value(arg)
                if (arg.name == "signed") { t |> equal(value as tInt64, -9007199254740991l); seen++ }
                elif (arg.name == "unsigned") { t |> equal(value as tUInt64, 18446744073709551615ul); seen++ }
                elif (arg.name == "copied") { t |> equal(value as tInt64, 4102444800l); seen++ }
            }
        }
    }
    t |> equal(seen, 3)
}

// Consumer test for the 64-bit size accessors: validates the any_*_long_size
// bindings end-to-end from daslang. The accessors take a pointer to the
// array/table header (same idiom as convert_to_expression in ast_boost).

[test(description = "the 64-bit size accessor reports the element count of an array inside an any value")]
def test_any_array_long_size(t : T?) {
    var arr <- [10, 20, 30, 40, 50]
    let p = unsafe(addr<uint8 const?>(arr))
    t |> equal(any_array_long_size(p), 5l)
}

[test(description = "the 64-bit size accessor reports the entry count of a table inside an any value")]
def test_any_table_long_size(t : T?) {
    var tab <- {1 => 100, 2 => 200, 3 => 300}
    let p = unsafe(addr<uint8 const?>(tab))
    t |> equal(any_table_long_size(p), 3l)
}

[test(description = "the AST verifier reports a child expression whose parsed range lies outside its parent or starts before its previous sibling ends")]
def test_parsed_ranges(t : T?) {
    ast_gc_guard() {
        var clean = quote(a + b * c)
        t |> equal(0, verify_parsed_expression(clean), "a parsed expression has no misplaced range")

        var escaped = quote(a + b) as ExprOp2
        escaped.right.at.last_line += 5u
        t |> success(verify_parsed_expression(escaped) > 0,
            "a child past its parent's end is not reported")

        var swapped = quote(a * b) as ExprOp2
        let left = swapped.left.at
        swapped.left.at = swapped.right.at
        swapped.right.at = left
        t |> success(verify_parsed_expression(swapped) > 0,
            "siblings out of source order are not reported")
    }
}

[test(description = "parse_mangled_name reads past the expression hash an unresolved dimension or typedecl carries")]
def parse_mangled_name_skips_expression_hash(t : T?) {
    ast_gc_guard() {
        using() $(var mg : ModuleGroup) {
            let dim = parse_mangled_name("[-2]<12345>i", mg, null)
            t |> equal(dim.baseType, Type.tFixedArray)
            t |> equal(dim.fixedDim, -2)
            t |> equal(dim.firstType.baseType, Type.tInt)
            let decl = parse_mangled_name("D<777>", mg, null)
            t |> equal(decl.baseType, Type.typeDecl)
            let nested = parse_mangled_name("1<[-2]<5>f>A", mg, null)
            t |> equal(nested.baseType, Type.tArray)
            t |> equal(nested.firstType.fixedDim, -2)
            t |> equal(nested.firstType.firstType.baseType, Type.tFloat)
        }
    }
}

[test(description = "parse_mangled_name reads back the name get_mangled_name writes for every base type except structures, handles, fixed arrays, distinct types and type macros, alone and as an array element, the 16-bit and 8-bit scalar and vector types among them")]
def parse_mangled_name_reads_every_plain_base_type(t : T?) {
    ast_gc_guard() {
        using() $(var mg : ModuleGroup) {
            for (bt in each(Type.none)) {
                continue if (bt == Type.none || bt == Type.typeMacro || bt == Type.tStructure
                    || bt == Type.tHandle || bt == Type.tFixedArray || bt == Type.tDistinct)
                var decl = new TypeDecl(baseType = bt)
                let name = get_mangled_name(decl)
                let parsed = parse_mangled_name(name, mg, null)
                t |> equal(parsed.baseType, bt, name)
                t |> equal(get_mangled_name(parsed), name)
                let element = parse_mangled_name("1<{name}>A", mg, null)
                t |> equal(element.baseType, Type.tArray, name)
                t |> equal(element.firstType.baseType, bt, name)
            }
        }
    }
}

[test(description = "find_enum_name of a null enumeration panics with a message")]
def find_enum_name_rejects_a_null_enumeration(t : T?) {
    var nothing : Enumeration?
    var caught = false
    try {
        t |> equal(length(find_enum_name(nothing, 0l)), 0)
    } recover {
        caught = true
    }
    t |> success(caught, "a null enumeration is reported, not read")
}
