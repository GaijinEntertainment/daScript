options gen2
options no_unused_function_arguments = false
require daslib/ast
require daslib/rtti
require daslib/debugger
require math
require UnitTest
require strings
require daslib/strings_boost
require dastest/testing_boost public

// note: this is var because we want "sample" global variable to show up.
// The sample is gen2 and compiles under a DEFAULT CodeOfPolicies — this test
// is the in-tree witness that version_2_syntax defaults to true.
var {
    sample = "
require math
require UnitTest

let \{
    one_two = 12
\}

enum TestEnum \{
    foo
    bar
\}

[checkRange (foo=5)]
struct TestStruct \{
    a : int = 5
    b : string = \"something\"
    c : float[3][4]
    d : array<int>
    e : table<float; string>
    f : TestStruct?
    g : tuple<int; float; string>
    h : variant<i : int; f : float>
    fn : function<(a:int;b:float):string>
    lm : lambda<(a:int;b:float):string>
\}

[export]
def bar(blk : block<(a:int):float>) \{
    pass
\}

[export]
def main \{
    feint(\"hello world!\n\")
    return true
\}
"
}

def describeType(info) { // nolint:STYLE037 — one arm per reflected Type class; the ladder is the test
    var res : string
    if (info.basicType == Type.tHandle) {
        res = string(info.annotation.name)
    } elif (info.basicType == Type.tStructure) {
        res = info.structType?.name ?? "structure"
    } elif (info.basicType == Type.tEnumeration || info.basicType == Type.tEnumeration8 || info.basicType == Type.tEnumeration16 || info.basicType == Type.tEnumeration64) {
        res = info.enumType?.name ?? "enumeration"
    } elif (info.basicType == Type.tPointer) {
        res = info.firstType != null ? "{describeType(*(info.firstType))}?" : "void?"
    } elif (info.basicType == Type.tArray) {
        res = info.firstType != null ? "array<{describeType(*(info.firstType))}>" : "array"
    } elif (info.basicType == Type.tTable) {
        if (info.firstType != null && info.secondType != null) {
            res = "table<{describeType(deref(info.firstType))};{describeType(deref(info.secondType))}>"
        } else {
            res = "table"
        }
    } elif (info.basicType == Type.tTuple) {
        if (info.argTypes != null) {
            res = "tuple<" + join([for (argtype in arg_types(info)); describeType(argtype)], ";") + ">"
        } else {
            res += "tuple"
        }
    } elif (info.basicType == Type.tVariant) {
        if (info.argTypes != null && info.argNames != null) {
            res = "variant<" +  join([for (argname, argtype in arg_names(info), arg_types(info)); "{argname}:{describeType(argtype)}"], ";") + ">"
        } else {
            res += "variant"
        }
    } elif (info.basicType == Type.tFunction || info.basicType == Type.tLambda || info.basicType == Type.tBlock) {
        res = "{get_das_type_name(info.basicType)}<"
        if (info.argTypes != null) {
            res += "(" + join([for (argtype in arg_types(info)); describeType(argtype)], ";") + ")"
        }
        if (info.firstType != null) {
            if (info.argTypes != null) {
                res += ":"
            }
            res += "{describeType(*(info.firstType))}"
        }
        res += ">"
    } else {
        res = get_das_type_name(info.basicType)
    }
    res += join([for (d in each_dim(info)); d != -1 ? "[{d}]" : "[]"], "")
    if (info.isConst) {
        res += " const"
    }
    if (info.isRef) {
        res += " &"
    }
    if (info.isTemp) {
        res += "#"
    }
    if (info.isImplicit) {
        res += " implicit"
    }
    return res
}

def describeFunction(finfo) {
    feint("def {finfo.name} ")
    if (finfo.count != 0u) {
        let argT = join([for (arg in finfo); "{arg.name}:{describeType(arg)}"], "; ")
        feint("( {argT} ) ")
    }
    if (finfo.result != null) {
        feint(": {describeType(*(finfo.result))}")
    }
    feint("\n")
}

def describeValue(value) {
    if (value is nothing) {
        return ""
    } elif (value is tString) {
        return "=\"{value}\""
    } else {
        return "={value}"
    }
}

def describeVariable(glob; extra = "") {
    feint("{extra}{glob.name} : {describeType(glob)}{describeValue(get_variable_value(glob))}\n")
}

def describeStructure(sinfo) {
    var _anyAnn = false
    structure_for_each_annotation(sinfo) $(ann; annArgs) {
        let argT = join([for (arg in annArgs); "{arg.name}{describeValue(get_annotation_argument_value(arg))}"], ",")
        feint("[{ann.name}({argT})]\n")
    }
    feint("struct {sinfo.name}\n")
    for (sfield in sinfo) {
        describeVariable(sfield, "\t")
    }
}

def describeEnumeration(einfo) {
    feint("enum {einfo.name}\n")
    for (eitem in einfo) {
        feint("\t{eitem.name} = {eitem.value}\n")
    }
}

def describeAnnotation(ann) {
    if (ann.isBasicStructureAnnotation) {
        unsafe {
            let sann & = reinterpret<BasicStructureAnnotation&>(ann)
            feint("struct {sann.name} // {sann.fieldCount} {sann.cppName}\n")
            basic_struct_for_each_field(sann) $(name, cppName, xtype, offset) {
                feint("\t{name}:{describeType(xtype)} // {cppName} at {offset}\n")
            }
        }
    } elif (ann.isTypeAnnotation) {
        unsafe {
            let tann & = reinterpret<TypeAnnotation&>(ann)
            feint("{tann.name} // {tann.cppName}\n")
        }
    } else {
        feint("{ann.name}\n")
    }
}

def describeModule(mod) {
    module_for_each_enumeration(mod) $(einfo) {
        describeEnumeration(einfo)
    }
    module_for_each_structure(mod) $(sinfo) {
        describeStructure(sinfo)
    }
    module_for_each_annotation(mod) $(ann) {
        describeAnnotation(ann)
    }
    module_for_each_function(mod) $(finfo) {
        describeFunction(finfo)
    }
    module_for_each_generic(mod) $(finfo) {
        describeFunction(finfo)
    }
    module_for_each_global(mod) $(glob) {
        describeVariable(glob)
    }
}

// note: do_reflection iterates all registered modules including generics.
// module_for_each_generic crashes on dastest's suite module generics (dangling RTTI),
// so we skip full registered-module iteration and test safe subsets instead.

[test(description = "a gen2 sample program compiles under a default CodeOfPolicies and its module's enums, structs, annotations, functions and globals are walkable through reflection")]
def test_compile_sample(t : T?) {
    var compiled_ok = false
    compile("sample", sample, CodeOfPolicies()) $(ok; prog; errors) {
        if (ok) {
            compiled_ok = true
            let thisMod = get_this_module(prog)
            program_for_each_module(prog) $(mod) {
                if (mod == thisMod) {
                    describeModule(mod)
                }
            }
        } else {
            feint("failed to compile:\n{errors}\n")
        }
    }
    t |> success(compiled_ok, "sample program should compile")
}

[test(description = "walking every enum, struct, annotation, function, generic and global of the builtin $ module completes without a crash")]
def test_dollar_module(t : T?) {
    // describe the builtin "$" module — enums, structs, annotations, functions, globals
    describeModule(get_module("$"))
    t |> success(true)
}

[test(description = "the running context enumerates its own functions and global variables through debug info")]
def test_context_reflection(t : T?) {
    var fcount = 0
    context_for_each_function() $(finfo) {
        describeFunction(finfo)
        fcount++
    }
    var vcount = 0
    context_for_each_variable() $(vinfo) {
        describeVariable(vinfo)
        vcount++
    }
    t |> success(fcount > 0, "should have context functions")
    t |> success(vcount > 0, "should have context variables")
}

[test(description = "every registered module's enums, structs, annotations, functions and globals can be walked without a crash")]
def test_registered_modules_safe(t : T?) {
    // iterate registered modules — enums, structs, annotations, functions, globals
    // skip generics: module_for_each_generic can crash on some module RTTI
    var modCount = 0
    program_for_each_registered_module() $(mod) {
        module_for_each_enumeration(mod) $(einfo) {
            describeEnumeration(einfo)
        }
        module_for_each_structure(mod) $(sinfo) {
            describeStructure(sinfo)
        }
        module_for_each_annotation(mod) $(ann) {
            describeAnnotation(ann)
        }
        module_for_each_function(mod) $(finfo) {
            describeFunction(finfo)
        }
        module_for_each_global(mod) $(glob) {
            describeVariable(glob)
        }
        modCount++
    }
    t |> success(modCount > 0, "should iterate registered modules")
}

[test(description = "names cloned out of a module_for_each_function and a module_for_each_global walk are still those names after the walks return")]
def test_walk_names_cloned_during_the_walk_outlive_it(t : T?) {
    var functions : array<string>
    module_for_each_function(get_module("$")) $(info) {
        functions |> push(clone_string(info.name))
    }
    var globals : array<string>
    module_for_each_global(get_module("math")) $(info) {
        globals |> push(clone_string(info.name))
    }
    t |> success(functions |> has_value("clone_string"), "the $ module declares clone_string")
    t |> success(globals |> has_value("PI"), "the math module declares PI")
}

[test(description = "a walk's temporary name keys a table and a set without a clone_string: the table copies it, and the names are whole after the walk returns")]
def test_walk_names_keyed_into_tables_outlive_the_walk(t : T?) {
    var cpp_names : table<string; string>
    var seen : table<string>
    module_for_each_function(get_module("$")) $(info) {
        cpp_names |> insert(info.name, clone_string(info.cppName))
        seen |> insert(info.name)
    }
    t |> success(cpp_names |> key_exists("clone_string"), "the $ module declares clone_string")
    t |> success(seen |> key_exists("clone_string"))
    t |> success(length(seen) > 1)
    t |> equal(length(seen), length(cpp_names))
}

[test(description = "each module walk and basic_struct_for_each_field hands its block a temporary info, so the info cannot outlive the block")]
def test_module_walks_hand_out_a_temporary_info(t : T?) {
    var functions, generics, globals, structures, enumerations, fields = 0
    var function_info, generic_info, global_info, structure_info, enumeration_info, field_info = ""
    module_for_each_function(get_module("math")) $(_info) {
        functions++
        function_info = typeinfo typename(_info)
    }
    module_for_each_generic(get_module("rtti")) $(_info) {
        generics++
        generic_info = typeinfo typename(_info)
    }
    module_for_each_global(get_module("math")) $(_info) {
        globals++
        global_info = typeinfo typename(_info)
    }
    module_for_each_structure(get_module("ast")) $(_info) {
        structures++
        structure_info = typeinfo typename(_info)
    }
    module_for_each_enumeration(get_module("rtti_core")) $(_info) {
        enumerations++
        enumeration_info = typeinfo typename(_info)
    }
    module_for_each_annotation(get_module("rtti_core")) $(ann) {
        if (ann.isBasicStructureAnnotation) {
            unsafe {
                let sann & = reinterpret<BasicStructureAnnotation&>(ann)
                basic_struct_for_each_field(sann) $(_name, _cppName, _xtype, _offset) {
                    fields++
                    field_info = typeinfo typename(_xtype)
                }
            }
        }
    }
    t |> success(functions > 0 && generics > 0 && globals > 0, "each walk visits something")
    t |> success(structures > 0 && enumerations > 0 && fields > 0, "each walk visits something")
    t |> equal(function_info, "rtti_core::FuncInfo const#")
    t |> equal(generic_info, "rtti_core::FuncInfo const#")
    t |> equal(global_info, "rtti_core::VarInfo const#")
    t |> equal(structure_info, "rtti_core::StructInfo const#")
    t |> equal(enumeration_info, "rtti_core::EnumInfo const#")
    t |> equal(field_info, "rtti_core::TypeInfo const#")
}

[test(description = "the daslib/rtti helpers accept the temporary info a module walk hands out: each_annotation, each_annotation_argument, is_same_type, is_compatible_cast and type_info")]
def test_rtti_helpers_accept_a_walk_info(t : T?) {
    var annotations = 0
    var checked = 0
    module_for_each_function(get_module("math")) $(info) {
        for (ann in each_annotation(info)) {
            annotations += int(ann.count)
        }
        checked++
    }
    module_for_each_enumeration(get_module("rtti_core")) $(info) {
        for (ann in each_annotation(info)) {
            annotations += int(ann.count)
        }
        checked++
    }
    var casts = 0
    module_for_each_structure(get_module("ast")) $(info) {
        for (ann in each_annotation(info)) {
            annotations += int(ann.count)
        }
        if (is_compatible_cast(info, info)) {
            casts++
        }
        checked++
    }
    var typed_globals = 0
    module_for_each_global(get_module("math")) $(info) {
        for (_arg in each_annotation_argument(info)) {
            annotations++
        }
        if (type_info(info) != null) {
            typed_globals++
        }
        checked++
    }
    var same_fields, all_fields = 0
    module_for_each_annotation(get_module("math")) $(ann) {
        if (ann.isBasicStructureAnnotation) {
            unsafe {
                let sann & = reinterpret<BasicStructureAnnotation&>(ann)
                basic_struct_for_each_field(sann) $(_name, _cppName, xtype, _offset) {
                    all_fields++
                    if (is_same_type(xtype, xtype)) {
                        same_fields++
                    }
                }
            }
        }
    }
    t |> success(checked > 0, "the walks visit something")
    t |> success(casts > 0, "a structure info casts to itself")
    t |> success(typed_globals > 0, "a global's info has a type info")
    t |> success(all_fields > 0 && same_fields == all_fields, "a field's type equals itself")
}

[comment(i=1, f=2.0, s="three", b=false)]
struct TiEvent {
    i : int
}

[test(description = "typeinfo sizeof, has_field and struct_get_annotation_argument fold to the declared size, field presence and annotation value")]
def test_typeinfo(t : T?) {
    let _arg : int
    let a = typeinfo sizeof(_arg)
    t |> equal(4, a)
    let b = typeinfo has_field<i>(type<TiEvent>)
    t |> equal(true, b)
    let c = typeinfo struct_get_annotation_argument<comment; s>(type<TiEvent>)
    t |> equal("three", c)
}

struct SimpleStruct {
    x : int
    y : float
}

class SimpleClass {
    value : int
}

[test(description = "typeinfo traits report int, float3 and string as local, copyable and container-placeable, and string as clonable")]
def test_typeinfo_traits_value_types(t : T?) {
    t |> run("int is local") @(t : T?) {
        t |> equal(typeinfo is_local(type<int>), true)
    }
    t |> run("int can copy") @(t : T?) {
        t |> equal(typeinfo can_copy(type<int>), true)
    }
    t |> run("int can be placed in container") @(t : T?) {
        t |> equal(typeinfo can_be_placed_in_container(type<int>), true)
    }
    t |> run("float3 is local") @(t : T?) {
        t |> equal(typeinfo is_local(type<float3>), true)
    }
    t |> run("string can copy") @(t : T?) {
        t |> equal(typeinfo can_copy(type<string>), true)
    }
    t |> run("string can clone") @(t : T?) {
        t |> equal(typeinfo can_clone(type<string>), true)
    }
}

[test(description = "typeinfo traits report a plain POD struct as local, copyable, movable and newable, with no nontrivial ctor or dtor")]
def test_typeinfo_traits_structs(t : T?) {
    t |> run("struct is local") @(t : T?) {
        t |> equal(typeinfo is_local(type<SimpleStruct>), true)
    }
    t |> run("struct can copy") @(t : T?) {
        t |> equal(typeinfo can_copy(type<SimpleStruct>), true)
    }
    t |> run("struct can move") @(t : T?) {
        t |> equal(typeinfo can_move(type<SimpleStruct>), true)
    }
    t |> run("struct can new") @(t : T?) {
        t |> equal(typeinfo can_new(type<SimpleStruct>), true)
    }
    t |> run("struct has no nontrivial ctor") @(t : T?) {
        t |> equal(typeinfo has_nontrivial_ctor(type<SimpleStruct>), false)
    }
    t |> run("struct has no nontrivial dtor") @(t : T?) {
        t |> equal(typeinfo has_nontrivial_dtor(type<SimpleStruct>), false)
    }
}

[test(description = "a pointer to a C++ handled type (FileAccess?) is local, copyable and movable but cannot be deleted")]
def test_typeinfo_traits_handled_types(t : T?) {
    t |> run("FileAccess? is local") @(t : T?) {
        t |> equal(typeinfo is_local(type<FileAccess?>), true)
    }
    t |> run("FileAccess? can copy") @(t : T?) {
        t |> equal(typeinfo can_copy(type<FileAccess?>), true)
    }
    t |> run("FileAccess? can move") @(t : T?) {
        t |> equal(typeinfo can_move(type<FileAccess?>), true)
    }
    t |> run("FileAccess? cannot delete ptr") @(t : T?) {
        t |> equal(typeinfo can_delete_ptr(type<FileAccess?>), false)
    }
}

[test(description = "typeinfo traits report arrays as local, movable and clonable, and tables as movable")]
def test_typeinfo_traits_containers(t : T?) {
    t |> run("array is local") @(t : T?) {
        t |> equal(typeinfo is_local(type<array<int>>), true)
    }
    t |> run("array can move") @(t : T?) {
        t |> equal(typeinfo can_move(type<array<int>>), true)
    }
    t |> run("array can clone") @(t : T?) {
        t |> equal(typeinfo can_clone(type<array<int>>), true)
    }
    t |> run("table can move") @(t : T?) {
        t |> equal(typeinfo can_move(type<table<string; int>>), true)
    }
}

struct TnFoo {
    bar : int
}

def tn_testInfT(var a : auto(numT)) => typeinfo typename(type<numT>)

def tn_testVarRefT(var a) => typeinfo typename(a)

def tn_testVarValT(var a) => typeinfo typename(a + 0)

def tn_arrType(var a : array<auto(arrT)>) => typeinfo typename(type<arrT>)

def tn_tabTypes(var a : table<auto(key); auto(value)>) =>
    typeinfo typename(type<key>) + ":" + typeinfo typename(type<value>)

[test(description = "typeinfo typename names auto-inferred, argument, expression, array element and table key and value types")]
def test_typename(t : T?) {
    t |> run("typeinfo typename for various types") @(t : T?) {
        var _x : auto(numT) = 3
        t |> equal(typeinfo typename(type<numT>), "int")
        t |> equal(tn_testInfT(3), "int")
        t |> equal(tn_testVarRefT(3), "int")
        t |> equal(tn_testVarValT(3), "int const")
        var y : table<string; int>
        t |> equal(tn_tabTypes(y), "string:int")
        var z : array<float>
        var zz : array<TnFoo>
        t |> equal(tn_arrType(z), "float")
        t |> equal(tn_arrType(zz), "TnFoo")
    }
}

var {
    ty_g_var_i : int = 1
    ty_g_var_f : float = 3.14
    ty_g_var_s : string = "blah"
}

def ty_test_global_var(t : T?) {
    t |> equal(ty_g_var_i, 1)
    ty_g_var_i = ty_g_var_i + 1
    t |> equal(ty_g_var_i, 2)
    t |> equal(ty_g_var_f, 3.14)
    ty_g_var_f = ty_g_var_f * 2.0
    t |> equal(ty_g_var_f, 6.28)
    t |> equal(ty_g_var_s, "blah")
    ty_g_var_s += "_blah"
    t |> equal(ty_g_var_s, "blah_blah")
}

def ty_test_local_var(t : T?) {
    var l_var_i : int = 1
    var l_var_f : float = 3.14
    var l_var_s : string = "blah"
    t |> equal(l_var_i, 1)
    l_var_i = l_var_i + 1
    t |> equal(l_var_i, 2)
    t |> equal(l_var_f, 3.14)
    l_var_f = l_var_f * 2.0
    t |> equal(l_var_f, 6.28)
    t |> equal(l_var_s, "blah")
    l_var_s += "_blah"
    t |> equal(l_var_s, "blah_blah")
}

def ty_test_arg(t : T?; var a_var_i : int = 1; var a_var_f : float = 3.14; var a_var_s : string = "blah") {
    t |> equal(a_var_i, 1)
    a_var_i = a_var_i + 1
    t |> equal(a_var_i, 2)
    t |> equal(a_var_f, 3.14)
    a_var_f = a_var_f * 2.0
    t |> equal(a_var_f, 6.28)
    t |> equal(a_var_s, "blah")
    a_var_s += "_blah"
    t |> equal(a_var_s, "blah_blah")
}

def ty_test_block_invoke(b : block<(var b_var_i : int; var b_var_f : float; var b_var_s : string) : void>) {
    invoke(b, 1, 3.14, "blah")
}

def ty_test_block_var(t : T?) {
    ty_test_block_invoke() $(var b_var_i : int; var b_var_f : float; var b_var_s : string) {
        t |> equal(b_var_i, 1)
        b_var_i = b_var_i + 1
        t |> equal(b_var_i, 2)
        t |> equal(b_var_f, 3.14)
        b_var_f = b_var_f * 2.0
        t |> equal(b_var_f, 6.28)
        t |> equal(b_var_s, "blah")
        b_var_s += "_blah"
        t |> equal(b_var_s, "blah_blah")
    }
}

[test(description = "int, float and string variables read and update the same way as globals, locals, defaulted arguments and block arguments")]
def test_types(t : T?) {
    ty_g_var_i = 1
    ty_g_var_f = 3.14
    ty_g_var_s = "blah"
    t |> run("global variables") @(t : T?) {
        ty_test_global_var(t)
    }
    t |> run("local variables") @(t : T?) {
        ty_test_local_var(t)
    }
    t |> run("argument variables") @(t : T?) {
        ty_test_arg(t)
    }
    t |> run("block variables") @(t : T?) {
        ty_test_block_var(t)
    }
}

struct StStorage {
    i8 : int8
    ui8 : uint8
    i16 : int16
    ui16 : uint16
}

[test(description = "a struct of int8, uint8, int16 and uint16 fields packs into 6 bytes and every field round-trips its value")]
def test_storage_types(t : T?) {
    t |> run("storage types sizeof and roundtrip") @(t : T?) {
        var st, sq : StStorage
        t |> equal(typeinfo sizeof(type<StStorage>), 6)
        st.i8 = int8(1)
        st.ui8 = 2u8
        st.i16 = int16(3)
        st.ui16 = uint16(4)
        t |> success(int(st.i8) == 1 && uint(st.ui8) == 2u && int(st.i16) == 3 && uint(st.ui16) == 4u)
        let i8 = st.i8
        sq.i8 = i8
        t |> equal(int(sq.i8), 1)
    }
}

typedef HashInts = array<int>

struct HashFirst {
    x : int
}

struct HashSecond {
    x : int
}

[test(description = "typeinfo semantic_hash is the same for a type under const, temporary, an outer reference, a typedef or other function argument names")]
def test_semantic_hash_ignores_qualifiers(t : T?) {
    let base = typeinfo semantic_hash(type<array<int>>)
    t |> equal(typeinfo semantic_hash(type<array<int> const>), base)
    t |> equal(typeinfo semantic_hash(type<array<int const>>), base)
    t |> equal(typeinfo semantic_hash(type<array<int>#>), base)
    t |> equal(typeinfo semantic_hash(type<array<int>&>), base)
    t |> equal(typeinfo semantic_hash(type<HashInts>), base)
    t |> equal(typeinfo semantic_hash(type<function<(a : int) : int>>),
        typeinfo semantic_hash(type<function<(b : int) : int>>))
    t |> equal(typeinfo semantic_hash(type<lambda<(a : int) : int>>),
        typeinfo semantic_hash(type<lambda<(b : int) : int>>))
}

[test(description = "typeinfo semantic_hash tells apart two names over the same fields, a reference argument, a smart pointer, and which structure or handled type repeats in a tuple")]
def test_semantic_hash_tells_types_apart(t : T?) {
    t |> success(typeinfo semantic_hash(type<HashFirst>)
        != typeinfo semantic_hash(type<HashSecond>), "structure name")
    t |> success(typeinfo semantic_hash(type<function<(x : int&) : int>>)
        != typeinfo semantic_hash(type<function<(x : int) : int>>), "reference argument")
    t |> success(typeinfo semantic_hash(type<smart_ptr<Context>>)
        != typeinfo semantic_hash(type<Context?>), "smart pointer")
    t |> success(typeinfo semantic_hash(type<tuple<HashFirst; HashSecond; HashFirst>>)
        != typeinfo semantic_hash(type<tuple<HashFirst; HashSecond; HashSecond>>),
        "repeated structure")
    t |> success(typeinfo semantic_hash(type<tuple<float4x4; float3x4; float4x4>>)
        != typeinfo semantic_hash(type<tuple<float4x4; float3x4; float3x4>>),
        "repeated handled type")
}

[test(description = "typeinfo semantic_hash of a structure and of a handled structure is one number on every platform, 32-bit ones included")]
def test_semantic_hash_is_portable(t : T?) {
    t |> equal(typeinfo semantic_hash(type<HashFirst>), 0xa26366e4dcd2f8a2ul)
    t |> equal(typeinfo semantic_hash(type<TestObjectNotLocal>), 0xf80df3969360b344ul)
}

def private record_hash(t : T?; declarations : string) : uint64 {
    var result = 0ul
    let options_text = "options gen2\noptions threadlock_context\n"
    let body = "unsafe \{ *p = typeinfo semantic_hash(type<array<Record>>); \}"
    let probe = "[export]\ndef probe(var p : uint64?) \{ {body} \}\n"
    let text = "{options_text}{declarations}\n{probe}"
    compile("record", text, CodeOfPolicies()) $(ok; program; errors) {
        t |> success(ok, "{errors}")
        return if (!ok)
        simulate(program) $(simulated; context; simulate_errors) {
            t |> success(simulated, "{simulate_errors}")
            return if (!simulated)
            unsafe { invoke_in_context(context, "probe", addr(result)) }
        }
    }
    return result
}

[test(description = "the semantic hash of an array of structs is the same however the same field types and enum values are spelled, and changes with a field's type, order or count, a fixed array size or an enum value")]
def test_semantic_hash_follows_declaration(t : T?) {
    let kind = "enum Kind \{\n a = 1\n b = 2\n\}\n"
    let fields = "x : int; y : int; k : Kind;"
    let record = "struct Record \{ {fields} \}"
    let base = record_hash(t, "{kind}{record}")
    let typedefed = "{kind}typedef Num = int\nstruct Record \{ x : Num; y = 5; k = Kind.a; \}"
    t |> equal(record_hash(t, typedefed), base, "typedef and inferred field types")
    let inner_typedef = "{kind}struct Record \{ typedef Num = float; {fields} \}"
    t |> equal(record_hash(t, inner_typedef), base, "typedef inside the structure")
    let late_field = "{kind}def five() => 5\nstruct Record \{ x : int; y = five(); k : Kind; \}"
    t |> equal(record_hash(t, late_field), base, "field type known on a later pass")
    let late_enum = "enum Kind \{\n a = 1\n b = int(Other.z) + 1\n\}\nenum Other \{\n z = 1\n\}\n"
    t |> equal(record_hash(t, "{late_enum}{record}"), base, "enum value known on a later pass")
    let late_size = "struct Record \{ x : int[N]; \}\nlet N = "
    let two = record_hash(t, "{late_size}2")
    t |> equal(two, record_hash(t, "let N = 2\nstruct Record \{ x : int[N]; \}"), "late array size")
    t |> success(two != record_hash(t, "{late_size}3"), "fixed array size")
    let field_type = "{kind}struct Record \{ x : float; y : int; k : Kind; \}"
    t |> success(base != record_hash(t, field_type), "field type")
    let field_order = "{kind}struct Record \{ y : int; x : int; k : Kind; \}"
    t |> success(base != record_hash(t, field_order), "field order")
    let added_field = "{kind}struct Record \{ {fields} z : int; \}"
    t |> success(base != record_hash(t, added_field), "added field")
    let enum_value = "enum Kind \{\n a = 1\n b = 3\n\}\n"
    t |> success(base != record_hash(t, "{enum_value}{record}"), "enum value")
}
