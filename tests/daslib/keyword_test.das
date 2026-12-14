options gen2
options no_aot
options no_unused_function_arguments = false
options no_unused_block_arguments = false

require ast_core
require dastest/testing_boost public

[test(description = "is_cpp_keyword accepts C++ keywords and rejects daslang-only words and the empty string")]
def test_is_cpp_keyword(t : T?) {
    // positive
    t |> success(is_cpp_keyword("int"), "int is a C++ keyword")
    t |> success(is_cpp_keyword("class"), "class is a C++ keyword")
    t |> success(is_cpp_keyword("virtual"), "virtual is a C++ keyword")
    t |> success(is_cpp_keyword("constexpr"), "constexpr is a C++ keyword")
    t |> success(is_cpp_keyword("co_await"), "co_await is a C++ keyword")
    t |> success(is_cpp_keyword("override"), "override is a C++ keyword")
    t |> success(is_cpp_keyword("nullptr"), "nullptr is a C++ keyword")
    t |> success(is_cpp_keyword("template"), "template is a C++ keyword")
    // negative
    t |> success(!is_cpp_keyword("foo"), "foo is not a C++ keyword")
    t |> success(!is_cpp_keyword(""), "empty string is not a C++ keyword")
    t |> success(!is_cpp_keyword("def"), "def is not a C++ keyword")
    t |> success(!is_cpp_keyword("yield"), "yield is not a C++ keyword")
    t |> success(!is_cpp_keyword("recover"), "recover is not a C++ keyword")
}

[test(description = "is_das_keyword accepts daslang keywords and rejects C++-only words and the empty string")]
def test_is_das_keyword(t : T?) {
    // positive
    t |> success(is_das_keyword("def"), "def is a daScript keyword")
    t |> success(is_das_keyword("let"), "let is a daScript keyword")
    t |> success(is_das_keyword("struct"), "struct is a daScript keyword")
    t |> success(is_das_keyword("yield"), "yield is a daScript keyword")
    t |> success(is_das_keyword("smart_ptr"), "smart_ptr is a daScript keyword")
    t |> success(is_das_keyword("static_if"), "static_if is a daScript keyword")
    t |> success(is_das_keyword("float4"), "float4 is a daScript keyword")
    for (name in ["vfloat8", "vfloat16", "vint8", "vint16", "vuint8", "vuint16",
            "float16", "half2", "half3", "half4", "half8",
            "short2", "short3", "short4", "short8", "ushort2", "ushort3", "ushort4", "ushort8",
            "byte2", "byte3", "byte4", "byte8", "byte16",
            "ubyte2", "ubyte3", "ubyte4", "ubyte8", "ubyte16",
            "byte32", "byte64", "ubyte32", "ubyte64", "short16", "short32",
            "ushort16", "ushort32", "half16", "half32"]) {
        t |> success(is_das_keyword(name), "{name} is a daslang keyword")
    }
    t |> success(is_das_keyword("recover"), "recover is a daScript keyword")
    t |> success(is_das_keyword("fixed_array"), "fixed_array is a daScript keyword")
    // negative
    t |> success(!is_das_keyword("foo"), "foo is not a daScript keyword")
    t |> success(!is_das_keyword(""), "empty string is not a daScript keyword")
    t |> success(!is_das_keyword("virtual"), "virtual is not a daScript keyword")
    t |> success(!is_das_keyword("constexpr"), "constexpr is not a daScript keyword")
    t |> success(!is_das_keyword("namespace"), "namespace is not a daScript keyword")
}

[test(description = "the keyword tables agree on shared words and keep C++-only and daslang-only words apart")]
def test_overlap_keywords(t : T?) {
    // keywords in both languages
    t |> success(is_cpp_keyword("class") && is_das_keyword("class"), "class is in both")
    t |> success(is_cpp_keyword("struct") && is_das_keyword("struct"), "struct is in both")
    t |> success(is_cpp_keyword("return") && is_das_keyword("return"), "return is in both")
    t |> success(is_cpp_keyword("enum") && is_das_keyword("enum"), "enum is in both")
    t |> success(is_cpp_keyword("template") && is_das_keyword("template"), "template is in both")
    // C++ only
    t |> success(is_cpp_keyword("virtual") && !is_das_keyword("virtual"), "virtual is C++ only")
    t |> success(is_cpp_keyword("namespace") && !is_das_keyword("namespace"), "namespace is C++ only")
    // daScript only
    t |> success(!is_cpp_keyword("def") && is_das_keyword("def"), "def is daScript only")
    t |> success(!is_cpp_keyword("recover") && is_das_keyword("recover"), "recover is daScript only")
    t |> success(!is_cpp_keyword("smart_ptr") && is_das_keyword("smart_ptr"), "smart_ptr is daScript only")
}
