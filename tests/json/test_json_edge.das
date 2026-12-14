options gen2
options persistent_heap
options no_unused_block_arguments = false
options no_unused_function_arguments = false
require dastest/testing_boost public
require daslib/json_boost
require daslib/strings_boost

def parse(json_str : string; t : T?) : JsonValue? {
    var error : string
    var js = read_json(json_str, error)
    t |> success(js != null)
    t |> equal(error, "")
    return js
}

def parse_expect_fail(json_str : string; t : T?) {
    var error : string
    let js = read_json(json_str, error)
    t |> equal(js == null, true)
    t |> equal(error != "", true)
}

// ============================================================
//  Parsing: scalars
// ============================================================

[test(description = "read_json parses null, booleans, integers, floats and strings to the matching variants")]
def test_parse_scalars(t : T?) {
    t |> run("null") @(t : T?) {
        var js = parse("null", t)
        t |> equal(js is _null, true)
    }
    t |> run("true") @(t : T?) {
        var js = parse("true", t)
        t |> equal(js is _bool, true)
        t |> equal(js as _bool, true)
    }
    t |> run("false") @(t : T?) {
        var js = parse("false", t)
        t |> equal(js is _bool, true)
        t |> equal(js as _bool, false)
    }
    t |> run("integer") @(t : T?) {
        var js = parse("42", t)
        t |> equal(js is _longint, true)
        t |> equal(int(js as _longint), 42)
    }
    t |> run("negative integer") @(t : T?) {
        var js = parse("-7", t)
        t |> equal(js is _longint, true)
        t |> equal(int(js as _longint), -7)
    }
    t |> run("zero") @(t : T?) {
        var js = parse("0", t)
        t |> equal(js is _longint, true)
        t |> equal(int(js as _longint), 0)
    }
    t |> run("float") @(t : T?) {
        var js = parse("3.14", t)
        t |> equal(js is _number, true)
        t |> equal(js as _number > 3.13lf && js as _number < 3.15lf, true)
    }
    t |> run("negative float") @(t : T?) {
        var js = parse("-0.5", t)
        t |> equal(js is _number, true)
        t |> equal(js as _number < -0.49lf && js as _number > -0.51lf, true)
    }
    t |> run("scientific notation") @(t : T?) {
        var js = parse("1.5e10", t)
        t |> equal(js is _number, true)
        t |> equal(js as _number > 1.4e10lf, true)
    }
    t |> run("scientific E notation") @(t : T?) {
        var js = parse("2.5E-3", t)
        t |> equal(js is _number, true)
        t |> equal(js as _number > 0.0024lf && js as _number < 0.0026lf, true)
    }
    t |> run("string") @(t : T?) {
        var js = parse("\"hello\"", t)
        t |> equal(js is _string, true)
        t |> equal(js as _string, "hello")
    }
    t |> run("empty string") @(t : T?) {
        var js = parse("\"\"", t)
        t |> equal(js is _string, true)
        t |> equal(js as _string, "")
    }
}

// ============================================================
//  Parsing: string escapes
// ============================================================

[test(description = "read_json decodes every string escape sequence")]
def test_parse_string_escapes(t : T?) {
    t |> run("escaped quote") @(t : T?) {
        let input = build_string() $(var w) {
            write(w, "\"a\\\"b\"")
        }
        var js = parse(input, t)
        t |> equal(js as _string, "a\"b")
    }
    t |> run("escaped backslash") @(t : T?) {
        let input = build_string() $(var w) {
            write(w, "\"a\\\\b\"")
        }
        var js = parse(input, t)
        t |> equal(js as _string, "a\\b")
    }
    t |> run("escaped newline") @(t : T?) {
        let input = build_string() $(var w) {
            write(w, "\"a\\nb\"")
        }
        var js = parse(input, t)
        t |> equal(js as _string, "a\nb")
    }
    t |> run("escaped tab") @(t : T?) {
        let input = build_string() $(var w) {
            write(w, "\"a\\tb\"")
        }
        var js = parse(input, t)
        t |> equal(js as _string, "a\tb")
    }
    t |> run("escaped slash") @(t : T?) {
        let input = build_string() $(var w) {
            write(w, "\"a\\/b\"")
        }
        var js = parse(input, t)
        t |> equal(js as _string, "a/b")
    }
    t |> run("unicode escape basic ASCII") @(t : T?) {
        let input = build_string() $(var w) {
            write(w, "\"\\u0041\"")
        }
        var js = parse(input, t)
        t |> equal(js as _string, "A")
    }
    t |> run("unicode escape space") @(t : T?) {
        let input = build_string() $(var w) {
            write(w, "\"\\u0020\"")
        }
        var js = parse(input, t)
        t |> equal(js as _string, " ")
    }
    t |> run("unicode escape uppercase hex") @(t : T?) {
        let input = build_string() $(var w) {
            write(w, "\"\\u004F\"")
        }
        var js = parse(input, t)
        t |> equal(js as _string, "O")
    }
    t |> run("unicode escape lowercase hex") @(t : T?) {
        let input = build_string() $(var w) {
            write(w, "\"\\u006f\"")
        }
        var js = parse(input, t)
        t |> equal(js as _string, "o")
    }
    t |> run("multiple escapes in one string") @(t : T?) {
        let input = build_string() $(var w) {
            write(w, "\"\\t\\n\\r\"")
        }
        var js = parse(input, t)
        t |> equal(js as _string, "\t\n\r")
    }
}

// ============================================================
//  Parsing: arrays
// ============================================================

[test(description = "read_json parses empty, flat, nested and mixed arrays")]
def test_parse_arrays(t : T?) {
    t |> run("empty array") @(t : T?) {
        var js = parse("[]", t)
        t |> equal(js is _array, true)
        t |> equal(length(js as _array), 0)
    }
    t |> run("array of ints") @(t : T?) {
        var js = parse("[1, 2, 3]", t)
        t |> equal(js is _array, true)
        t |> equal(length(js as _array), 3)
    }
    t |> run("nested array") @(t : T?) {
        var js = parse("[[1, 2], [3, 4]]", t)
        t |> equal(js is _array, true)
        t |> equal(length(js as _array), 2)
        let inner = (js as _array)[0]
        t |> equal(inner is _array, true)
        t |> equal(length(inner as _array), 2)
    }
    t |> run("mixed types array") @(t : T?) {
        var js = parse("[1, \"two\", true, null, 3.14]", t)
        t |> equal(js is _array, true)
        t |> equal(length(js as _array), 5)
        t |> equal((js as _array)[0] is _longint, true)
        t |> equal((js as _array)[1] is _string, true)
        t |> equal((js as _array)[2] is _bool, true)
        t |> equal((js as _array)[3] is _null, true)
        t |> equal((js as _array)[4] is _number, true)
    }
    t |> run("single element array") @(t : T?) {
        var js = parse("[42]", t)
        t |> equal(js is _array, true)
        t |> equal(length(js as _array), 1)
    }
}

// ============================================================
//  Parsing: objects
// ============================================================

[test(description = "read_json parses empty, flat, nested and array-valued objects")]
def test_parse_objects(t : T?) {
    t |> run("empty object") @(t : T?) {
        var js = parse("\{\}", t)
        t |> equal(js is _object, true)
        t |> equal(length(js as _object), 0)
    }
    t |> run("single key object") @(t : T?) {
        let input = "\{ \"name\": \"john\" \}"
        var js = parse(input, t)
        t |> equal(js is _object, true)
        t |> equal(js?.name ?? "", "john")
    }
    t |> run("nested objects") @(t : T?) {
        let input = "\{ \"a\": \{ \"b\": 1 \} \}"
        var js = parse(input, t)
        t |> equal(js is _object, true)
        t |> equal(js?.a?.b ?? -1, 1)
    }
    t |> run("object with array value") @(t : T?) {
        let input = "\{ \"items\": [1, 2, 3] \}"
        var js = parse(input, t)
        t |> equal(js is _object, true)
        t |> equal(js?["items"] is _array, true)
    }
}

// ============================================================
//  Parsing: error handling
// ============================================================

[test(description = "read_json reports unexpected eos when the input ends where a value belongs")]
def test_parse_missing_value(t : T?) {
    t |> run("input that ends where a value belongs") @(t : T?) {
        for (text in ["\{\"a\":", "\{\"a\": ", "[\{\"a\":"]) {
            var error : string
            var js = read_json(text, error)
            t |> equal(js == null, true)
            t |> equal(error, "unexpected eos")
        }
    }
}

[test(description = "read_json reports an error for malformed documents and accepts only JSON whitespace between tokens")]
def test_parse_errors(t : T?) {
    t |> run("empty input") @(t : T?) {
        var error : string
        var js = read_json("", error)
        t |> equal(js == null, true)
        t |> equal(error, "unexpected eos")
    }
    t |> run("just whitespace") @(t : T?) {
        var error : string
        var js = read_json("   ", error)
        t |> equal(js == null, true)
    }
    t |> run("RFC 8259 whitespace between tokens is accepted") @(t : T?) {
        for (name, ws in ["space", "tab", "newline", "carriage return"], [" ", "\t", "\n", "\r"]) {
            var error : string
            var js = read_json("[1,{ws}2]", error)
            t |> success(js != null, "{name} separates tokens")
            t |> equal(error, "")
        }
    }
    t |> run("form feed and vertical tab are NOT json whitespace") @(t : T?) {
        // the shared is_white_space classifier accepts both; the json lexer must not
        parse_expect_fail("[1,\f2]", t)
        parse_expect_fail("[1,\v2]", t)
    }
    t |> run("unterminated string") @(t : T?) {
        parse_expect_fail("\"hello", t)
    }
    t |> run("unterminated array") @(t : T?) {
        parse_expect_fail("[1, 2", t)
    }
    t |> run("unterminated object") @(t : T?) {
        parse_expect_fail("\{ \"a\": 1", t)
    }
    t |> run("missing colon in object") @(t : T?) {
        parse_expect_fail("\{ \"a\" 1 \}", t)
    }
    t |> run("comma instead of colon") @(t : T?) {
        parse_expect_fail("\{ \"a\", 1 \}", t)
    }
    t |> run("invalid token") @(t : T?) {
        parse_expect_fail("undefined", t)
    }
    t |> run("trailing comma in array rejected") @(t : T?) {
        parse_expect_fail("[1, 2, ]", t)
    }
    t |> run("a string that looks like a close bracket does not open an empty array") @(t : T?) {
        parse_expect_fail("[[1 \"]\"]", t)
        parse_expect_fail("[[1 \"] fake\"]]", t)
        parse_expect_fail("[\{\"a\":1 \"] fake\"}]", t)
    }
    t |> run("a value after an open bracket is still required") @(t : T?) {
        parse_expect_fail("[\{]", t)
        parse_expect_fail("[[\{]]", t)
    }
    t |> run("empty array nests and mixes") @(t : T?) {
        var js = parse("[[], \{\}, []]", t)
        t |> equal(length(js as _array), 3)
        t |> equal((js as _array)[0] is _array, true)
        t |> equal(length((js as _array)[0] as _array), 0)
        t |> equal((js as _array)[1] is _object, true)
    }
    t |> run("duplicate keys rejected by default") @(t : T?) {
        let input = "\{ \"a\": 1, \"a\": 2 \}"
        parse_expect_fail(input, t)
    }
    t |> run("duplicate keys allowed when set") @(t : T?) {
        let old = set_allow_duplicate_keys(true)
        let input = "\{ \"a\": 1, \"a\": 2 \}"
        var js = parse(input, t)
        t |> equal(js?.a ?? -1, 2)
        set_allow_duplicate_keys(old)
    }
}

// ============================================================
//  JV constructors (json.das)
// ============================================================

[test(description = "JV builds the matching JSON variant for each scalar type")]
def test_jv_constructors(t : T?) {
    t |> run("JV string") @(t : T?) {
        var js = JV("hello")
        t |> equal(js is _string, true)
        t |> equal(js as _string, "hello")
    }
    t |> run("JV int") @(t : T?) {
        var js = JV(42)
        t |> equal(js is _longint, true)
        t |> equal(int(js as _longint), 42)
    }
    t |> run("JV float") @(t : T?) {
        var js = JV(3.14)
        t |> equal(js is _number, true)
    }
    t |> run("JV double") @(t : T?) {
        var js = JV(1.0lf)
        t |> equal(js is _number, true)
    }
    t |> run("JV bool true") @(t : T?) {
        var js = JV(true)
        t |> equal(js is _bool, true)
        t |> equal(js as _bool, true)
    }
    t |> run("JV bool false") @(t : T?) {
        var js = JV(false)
        t |> equal(js is _bool, true)
        t |> equal(js as _bool, false)
    }
    t |> run("JVNull") @(t : T?) {
        var js = JVNull()
        t |> equal(js is _null, true)
    }
    t |> run("JV int64") @(t : T?) {
        var js = JV(9876543210l)
        t |> equal(js is _longint, true)
        t |> equal(js as _longint, 9876543210l)
    }
    t |> run("JV uint") @(t : T?) {
        var js = JV(100u)
        t |> equal(js is _longint, true)
    }
}

// ============================================================
//  write_json
// ============================================================

[test(description = "write_json writes scalars, empty containers and null pointers and sorts object keys on request")]
def test_write_json(t : T?) {
    t |> run("write null") @(t : T?) {
        var js = JVNull()
        t |> equal(write_json(js), "null")
    }
    t |> run("write true") @(t : T?) {
        var js = JV(true)
        t |> equal(write_json(js), "true")
    }
    t |> run("write false") @(t : T?) {
        var js = JV(false)
        t |> equal(write_json(js), "false")
    }
    t |> run("write int") @(t : T?) {
        var js = JV(42)
        t |> equal(write_json(js), "42")
    }
    t |> run("write string") @(t : T?) {
        var js = JV("hello")
        t |> equal(write_json(js), "\"hello\"")
    }
    t |> run("write empty array") @(t : T?) {
        var arr : array<JsonValue?>
        var js = JV(arr)
        t |> equal(write_json(js), "[]")
    }
    t |> run("write empty object") @(t : T?) {
        var tab : table<string; JsonValue?>
        var js = JV(tab)
        t |> equal(write_json(js), "\{\}")
    }
    t |> run("write null pointer") @(t : T?) {
        var js : JsonValue?
        t |> equal(write_json(js), "null")
    }
    t |> run("sort_keys sorts an object's keys, nested too; the default round-trips") @(t : T?) {
        var js = parse("\{\"zeta\":1,\"alpha\":\{\"y\":2,\"x\":3\},\"mid\":4\}", t)
        let sorted = ("\{\n\t\"alpha\" : \{\n\t\t\"x\" : 3,\n\t\t\"y\" : 2\n\t\},\n" +
            "\t\"mid\" : 4,\n\t\"zeta\" : 1\n\}")
        t |> equal(write_json(js, true), sorted)
        var error : string
        var back = read_json(write_json(js), error)
        t |> equal(error, "")
        t |> equal(int(back?["alpha"]?["y"] ?? 0lf), 2)
        t |> equal(length(write_json(js)), length(write_json(js, true)))
        let compact = "\{\"zeta\": 1, \"alpha\": \{\"y\": 2, \"x\": 3\}, \"mid\": 4\}"
        t |> equal(length(write_json_compact(js)), length(compact))
    }
    t |> run("no trailing zeros") @(t : T?) {
        let old = set_no_trailing_zeros(true)
        var js = JV(1.0lf)
        let written = write_json(js)
        t |> equal(written, "1")
        set_no_trailing_zeros(old)
    }
    t |> run("roundtrip string with escapes") @(t : T?) {
        var js = JV("line1\nline2\ttab")
        let written = write_json(js)
        var error : string
        var parsed = read_json(written, error)
        t |> equal(parsed as _string, "line1\nline2\ttab")
    }
}

// ============================================================
//  roundtrip: parse → write → parse
// ============================================================

[test(description = "write_json then read_json gives back the same scalars, objects and nesting")]
def test_roundtrip(t : T?) {
    t |> run("roundtrip scalars") @(t : T?) {
        let inputs = array<string>("42", "3.14", "true", "false", "null", "\"hello\"")
        for (input in inputs) {
            var error : string
            var js1 = read_json(input, error)
            let written = write_json(js1)
            var js2 = read_json(written, error)
            t |> equal(write_json(js2), written)
        }
    }
    t |> run("roundtrip object") @(t : T?) {
        let input = "\{ \"x\": 1, \"y\": \"test\" \}"
        var error : string
        var js1 = read_json(input, error)
        let written = write_json(js1)
        var js2 = read_json(written, error)
        t |> equal(js2?.x ?? -1, 1)
        t |> equal(js2?.y ?? "", "test")
    }
    t |> run("every control character writes as a JSON escape") @(t : T?) {
        for (code in range(1, 32)) {
            let text = to_char(code)
            let written = write_json(JV(text))
            var error : string
            var js = read_json(written, error)
            t |> success(js != null, "U+{code} writes as {written}: <{error}>")
            t |> equal(js ?? "", text)
        }
    }
    t |> run("roundtrip nested") @(t : T?) {
        let input = "\{ \"a\": [1, 2], \"b\": \{ \"c\": true \} \}"
        var error : string
        var js1 = read_json(input, error)
        let written = write_json(js1)
        var js2 = read_json(written, error)
        t |> equal(js2?.b?.c ?? false, true)
    }
}

// ============================================================
//  json_boost: safe access operators
// ============================================================

def nested_text(open, inner, close : string; depth : int) : string {
    return build_string() $(var w) {
        for (_ in range(depth)) {
            write(w, open)
        }
        write(w, inner)
        for (_ in range(depth)) {
            write(w, close)
        }
    }
}

[test(description = "delete frees a tree nested far deeper than the context stack fits a recursive walk")]
def test_delete_deep_tree(t : T?) {
    for (open, close in ["[", "\{\"a\":"], ["]", "\}"]) {
        var error : string
        var js = read_json(nested_text(open, "1", close, 100000), error)
        t |> equal(error, "")
        t |> equal(js != null, true)
        delete_json(js)
    }
}

[test(description = "write_json and write_json_compact write a tree nested far deeper than the context stack fits a recursive walk")]
def test_write_deep_tree(t : T?) {
    for (open, compact, close in ["[", "\{\"a\":"], ["[", "\{\"a\": "], ["]", "\}"]) {
        var error : string
        var js = read_json(nested_text(open, "1", close, 3000), error)
        t |> equal(write_json_compact(js), nested_text(compact, "1", close, 3000))
        var back = read_json(write_json(js), error)
        t |> equal(error, "")
        t |> equal(write_json_compact(back), nested_text(compact, "1", close, 3000))
        delete_json(js)
        delete_json(back)
    }
}

[test(description = "the safe operators read present values, return null for missing keys and indices, and apply defaults and coercions")]
def test_safe_access(t : T?) {
    t |> run("?[] on object") @(t : T?) {
        let input = "\{ \"x\": 10 \}"
        var error : string
        var js = read_json(input, error)
        t |> equal(js?["x"] ?? -1, 10)
    }
    t |> run("?[] missing key returns null") @(t : T?) {
        let input = "\{ \"x\": 10 \}"
        var error : string
        var js = read_json(input, error)
        t |> equal(js?["missing"] is _null, true)
    }
    t |> run("?. on object") @(t : T?) {
        let input = "\{ \"name\": \"test\" \}"
        var error : string
        var js = read_json(input, error)
        t |> equal(js?.name ?? "", "test")
    }
    t |> run("?[] on array") @(t : T?) {
        var error : string
        var js = read_json("[10, 20, 30]", error)
        t |> equal(js?[0] ?? -1, 10)
        t |> equal(js?[1] ?? -1, 20)
        t |> equal(js?[2] ?? -1, 30)
    }
    t |> run("?[] out of bounds returns null") @(t : T?) {
        var error : string
        var js = read_json("[1]", error)
        t |> equal(js?[99] is _null, true)
    }
    t |> run("?? with default on missing") @(t : T?) {
        let input = "\{ \"x\": 10 \}"
        var error : string
        var js = read_json(input, error)
        t |> equal(js?.missing ?? 42, 42)
    }
    t |> run("?? coercion int from longint") @(t : T?) {
        var js = JV(100)
        t |> equal(js ?? -1, 100)
    }
    t |> run("?? coercion float from number") @(t : T?) {
        var js = JV(3.14)
        t |> equal(js ?? 0.0 > 3.0, true)
    }
    t |> run("?? bool default") @(t : T?) {
        var js = JVNull()
        t |> equal(js ?? true, true)
    }
    t |> run("?? string default") @(t : T?) {
        var js = JVNull()
        t |> equal(js ?? "fallback", "fallback")
    }
    t |> run("chained safe access") @(t : T?) {
        let input = "\{ \"a\": \{ \"b\": \{ \"c\": 42 \} \} \}"
        var error : string
        var js = read_json(input, error)
        t |> equal(js?.a?.b?.c ?? -1, 42)
    }
    t |> run("chained safe access missing middle") @(t : T?) {
        let input = "\{ \"a\": 1 \}"
        var error : string
        var js = read_json(input, error)
        t |> equal(js?.a?.b?.c ?? -1, -1)
    }
    t |> run("null pointer safe access") @(t : T?) {
        var js : JsonValue?
        t |> equal(js?.anything ?? "nope", "nope")
        t |> equal(js?[0] ?? -1, -1)
    }
}

// ============================================================
//  json_boost: from_JV conversions
// ============================================================

struct TestStruct {
    name : string
    value : int
    score : float
}

def operator ==(a, b : TestStruct) => a.name == b.name && a.value == b.value && a.score == b.score

[test(description = "from_JV converts JSON values to scalars, structs and arrays and gives the default for null")]
def test_from_jv(t : T?) {
    t |> run("from_JV int") @(t : T?) {
        var js = JV(42)
        t |> equal(from_JV(js, type<int>), 42) // nolint:STYLE020 from_JV is the subject; ?? would assert its own default
    }
    t |> run("from_JV float") @(t : T?) {
        var js = JV(3.14)
        t |> equal(from_JV(js, type<float>) > 3.0, true) // nolint:STYLE020 from_JV is the subject
    }
    t |> run("from_JV string") @(t : T?) {
        var js = JV("hello")
        t |> equal(from_JV(js, type<string>), "hello") // nolint:STYLE020 from_JV is the subject
    }
    t |> run("from_JV bool") @(t : T?) {
        var js = JV(true)
        t |> equal(from_JV(js, type<bool>), true) // nolint:STYLE020 from_JV is the subject
    }
    t |> run("from_JV null returns default") @(t : T?) {
        var js : JsonValue?
        t |> equal(from_JV(js, type<int>), 0) // nolint:STYLE020 from_JV's own default is the subject
        t |> equal(from_JV(js, type<string>), "") // nolint:STYLE020 from_JV's own default is the subject
        t |> equal(from_JV(js, type<bool>), false) // nolint:STYLE020 from_JV's own default is the subject
    }
    t |> run("from_JV struct") @(t : T?) {
        let input = "\{ \"name\": \"test\", \"value\": 42, \"score\": 3.14 \}"
        var error : string
        var js = read_json(input, error)
        let result = from_JV(js, type<TestStruct>)
        t |> equal(result.name, "test")
        t |> equal(result.value, 42)
        t |> equal(result.score > 3.0, true)
    }
    t |> run("from_JV array") @(t : T?) {
        var error : string
        var js = read_json("[1, 2, 3]", error)
        let result = from_JV(js, type<array<int>>)
        t |> equal(length(result), 3)
        t |> equal(result[0], 1)
        t |> equal(result[1], 2)
        t |> equal(result[2], 3)
    }
}

// ============================================================
//  json_boost: JV for complex types
// ============================================================

[test(description = "JV converts structs, arrays, tables, tuples and vectors and round-trips them")]
def test_jv_complex(t : T?) {
    t |> run("JV struct roundtrip") @(t : T?) {
        let s = TestStruct(name = "test", value = 42, score = 1.5)
        var js = JV(s)
        let result = from_JV(js, type<TestStruct>)
        t |> equal(result, s)
    }
    t |> run("JV array") @(t : T?) {
        let arr <- array<int>(1, 2, 3)
        var js = JV(arr)
        t |> equal(js is _array, true)
        t |> equal(length(js as _array), 3)
    }
    t |> run("JV table") @(t : T?) {
        let tab <- {"one" => 1, "two" => 2}
        var js = JV(tab)
        t |> equal(js is _object, true)
    }
    t |> run("JV tuple") @(t : T?) {
        let tup = (1, "two", 3.0)
        var js = JV(tup)
        t |> equal(js is _object, true)
    }
    t |> run("JV vector float2") @(t : T?) {
        var js = JV(float2(1.0, 2.0))
        t |> equal(js is _object, true)
        t |> equal(js?.x ?? 0.0, 1.0)
        t |> equal(js?.y ?? 0.0, 2.0)
    }
    t |> run("JV vector float3") @(t : T?) {
        var js = JV(float3(1.0, 2.0, 3.0))
        t |> equal(js?.z ?? 0.0, 3.0)
    }
    t |> run("JV multi-value shorthand") @(t : T?) {
        var js = JV(1, "two", true)
        t |> equal(js is _array, true)
        t |> equal(length(js as _array), 3)
    }
}

// ============================================================
//  json_boost: enum conversions
// ============================================================

enum Color {
    red
    green
    blue
}

[test(description = "an enum converts to a JSON name and back")]
def test_enum_json(t : T?) {
    t |> run("enum to JV") @(t : T?) {
        var js = JV(Color.green)
        t |> equal(js is _string, true)
        t |> equal(js as _string, "green")
    }
    t |> run("enum from JV string") @(t : T?) {
        var js = JV("blue")
        t |> equal(from_JV(js, type<Color>), Color.blue)
    }
    t |> run("enum roundtrip") @(t : T?) {
        var js = JV(Color.red)
        t |> equal(from_JV(js, type<Color>), Color.red)
    }
}

// ============================================================
//  json reader macro (%json~...%%)
// ============================================================

[test(description = "the json reader macro builds object, array and nested literals")]
def test_json_reader_macro(t : T?) {
    t |> run("simple object literal") @(t : T?) {
        var js = %json~
        {
            "name": "test",
            "count": 42
        }
        %%
        t |> equal(js is _object, true)
        t |> equal(js?.name ?? "", "test")
        t |> equal(js?.count ?? -1, 42)
    }
    t |> run("array literal") @(t : T?) {
        var js = %json~ [1, 2, 3] %%
        t |> equal(js is _array, true)
        t |> equal(length(js as _array), 3)
    }
    t |> run("nested literal") @(t : T?) {
        var js = %json~
        {
            "items": [1, 2],
            "nested": { "ok": true }
        }
        %%
        t |> equal(js?.nested?.ok ?? false, true)
        t |> equal(js?["items"]?[0] ?? -1, 1)
    }
}

// ============================================================
//  settings: no_trailing_zeros, no_empty_arrays
// ============================================================

[test(description = "the write settings suppress empty arrays and trailing zeros without changing fractions")]
def test_write_settings(t : T?) {
    t |> run("no_empty_arrays suppresses empty arrays") @(t : T?) {
        let old = set_no_empty_arrays(true)
        let input = "\{ \"items\": [], \"name\": \"test\" \}"
        var error : string
        var js = read_json(input, error)
        let written = write_json(js)
        // "items" should be omitted from output
        t |> equal(written |> find("items") == -1, true)
        t |> equal(written |> find("name") != -1, true)
        set_no_empty_arrays(old)
    }
    t |> run("no_trailing_zeros for floats") @(t : T?) {
        let old = set_no_trailing_zeros(true)
        var js = JV(2.0lf)
        let written = write_json(js)
        t |> equal(written, "2")
        set_no_trailing_zeros(old)
    }
    t |> run("no_trailing_zeros preserves fractional") @(t : T?) {
        let old = set_no_trailing_zeros(true)
        var js = JV(3.14lf)
        let written = write_json(js)
        t |> equal(written |> starts_with("3.14"), true)
        set_no_trailing_zeros(old)
    }
}

// ============================================================
//  is/as variant checks via BetterJsonMacro
// ============================================================

[test(description = "is and as select the JSON variant of a value")]
def test_is_as_variant(t : T?) {
    t |> run("is _string") @(t : T?) {
        var js = JV("hello")
        t |> equal(js is _string, true)
        t |> equal(js is _number, false)
        t |> equal(js is _bool, false)
        t |> equal(js is _null, false)
    }
    t |> run("as _string") @(t : T?) {
        var js = JV("world")
        t |> equal(js as _string, "world")
    }
    t |> run("is _number for double") @(t : T?) {
        var js = JV(1.5lf)
        t |> equal(js is _number, true)
        t |> equal(js is _longint, false)
    }
    t |> run("is _longint for int") @(t : T?) {
        var js = JV(42)
        t |> equal(js is _longint, true)
        t |> equal(js is _number, false)
    }
    t |> run("is _object") @(t : T?) {
        let input = "\{ \"a\": 1 \}"
        var error : string
        var js = read_json(input, error)
        t |> equal(js is _object, true)
    }
    t |> run("is _array") @(t : T?) {
        var error : string
        var js = read_json("[1]", error)
        t |> equal(js is _array, true)
    }
}

// ============================================================
//  try_fixing_broken_json
// ============================================================

[test(description = "try_fixing_broken_json repairs trailing commas, string concatenation and the listed malformed tails")]
def test_fix_broken_json(t : T?) {
    t |> run("fix trailing comma in object") @(t : T?) {
        let bad = "\{ \"a\": 1, \}"
        let fixed = try_fixing_broken_json(bad)
        var error : string
        var js = read_json(fixed, error)
        t |> success(js != null)
    }
    t |> run("fix trailing comma in array") @(t : T?) {
        let bad = "[1, 2, ]"
        let fixed = try_fixing_broken_json(bad)
        var error : string
        var js = read_json(fixed, error)
        t |> success(js != null)
    }
    t |> run("fix string concatenation") @(t : T?) {
        let bad = build_string() $(var w) {
            write(w, "\{ \"msg\": \"hello\" + \"world\" \}")
        }
        let fixed = try_fixing_broken_json(bad)
        var error : string
        var js = read_json(fixed, error)
        t |> success(js != null)
    }
    t |> run("input ending in a backslash outside a string") @(t : T?) {
        let backslash = "\\"
        t |> equal(try_fixing_broken_json(backslash), backslash)
        t |> equal(try_fixing_broken_json("[1,2]" + backslash), "[1,2]" + backslash)
        t |> equal(try_fixing_broken_json("\{\}" + backslash), "\{\}" + backslash)
    }
    t |> run("a unicode escape outside a string is still skipped") @(t : T?) {
        let backslash = "\\"
        t |> equal(try_fixing_broken_json("[1," + backslash + "u0020 2]"), "[1, 2]")
    }
}

// ============================================================
//  variant serialization
// ============================================================

variant Shape {
    circle : float
    rect : float2
}

def operator ==(a, b : Shape) {
    if ((a is circle) && (b is circle)) {
        return (a as circle) == (b as circle)
    } elif ((a is rect) && (b is rect)) {
        return (a as rect) == (b as rect)
    }
    return false
}

[test(description = "a variant value round-trips through JSON")]
def test_variant_json(t : T?) {
    t |> run("variant circle roundtrip") @(t : T?) {
        let s = Shape(circle = 5.0)
        var js = JV(s)
        t |> equal(js is _object, true)
        let result = from_JV(js, type<Shape>)
        t |> equal(result, s)
    }
    t |> run("variant rect roundtrip") @(t : T?) {
        let s = Shape(rect = float2(3.0, 4.0))
        var js = JV(s)
        let result = from_JV(js, type<Shape>)
        t |> equal(result, s)
    }
}

struct WideJsonHolder {
    f8 : vfloat8
    u16 : vuint16
}

[test(description = "a wide vector converts to a JSON array of its lanes and back, alone and as a field")]
def test_wide_vector_json(t : T?) {
    var f8 = vfloat8(1.5)
    f8[7] = -2.
    let js = JV(f8)
    t |> equal(js is _array, true)
    t |> equal(length(js as _array), 8)
    t |> equal((js as _array)[7] ?? 0., -2.)
    t |> success(from_JV(js, type<vfloat8>) == f8, "a vfloat8 comes back lane for lane")
    var i16 : vint16
    for (i in range(16)) {
        i16[i] = i - 8
    }
    t |> success(from_JV(JV(i16), type<vint16>) == i16, "a vint16 comes back lane for lane")
    let shortArray = JV([1, 2, 3])
    var padded = vint8(0)
    padded[0] = 1
    padded[1] = 2
    padded[2] = 3
    t |> success(from_JV(shortArray, type<vint8>) == padded, "a short array leaves lanes zero")
    let notArray = JV("text")
    t |> success(from_JV(notArray, type<vuint8>) == vuint8(0u), "no array gives zero lanes")
    let holder = WideJsonHolder(f8 = f8, u16 = vuint16(7u))
    let back = from_JV(JV(holder), type<WideJsonHolder>)
    t |> success(back.f8 == holder.f8 && back.u16 == holder.u16, "wide fields of a struct")
}

struct WideSmallLaneJsonHolder {
    b64 : byte64
    us16 : ushort16
}

def private small_lanes_equal(a, b : auto(VT)) : bool {
    for (i in range(typeinfo vector_dim(type<VT>))) {
        return false if (a[i] != b[i])
    }
    return true
}

[test(description = "an integer vector of 32 or 64 lanes of 8 or 16 bits (byte32, ubyte64, short16, ushort32, and byte64 and ushort16 struct fields) converts through JV to a JSON array of its lanes and back through from_JV lane for lane, edge values included; sprint_json and sscan_json round-trip a byte32 and a half16, which has no JV form")]
def test_wide_small_lane_json(t : T?) {
    var b32 = byte32(-128)
    b32[31] = int8(127)
    let js = JV(b32)
    t |> equal(length(js as _array), 32)
    t |> equal((js as _array)[0] ?? 0, -128)
    t |> equal((js as _array)[31] ?? 0, 127)
    t |> success(small_lanes_equal(from_JV(js, type<byte32>), b32), "byte32")
    var ub64 = ubyte64(255u)
    ub64[63] = 0u8
    t |> success(small_lanes_equal(from_JV(JV(ub64), type<ubyte64>), ub64), "ubyte64")
    var s16 = short16(-32768)
    s16[15] = int16(32767)
    t |> success(small_lanes_equal(from_JV(JV(s16), type<short16>), s16), "short16")
    let us32 = ushort32(65535u)
    t |> success(small_lanes_equal(from_JV(JV(us32), type<ushort32>), us32), "ushort32")
    let holder = WideSmallLaneJsonHolder(b64 = byte64(-5), us16 = ushort16(7u))
    let back = from_JV(JV(holder), type<WideSmallLaneJsonHolder>)
    t |> success(small_lanes_equal(back.b64, holder.b64), "byte64 field")
    t |> success(small_lanes_equal(back.us16, holder.us16), "ushort16 field")
    t |> equal(sprint_json(b32, false), "[-128{repeat(",-128", 30)},127]")
    var scanned : byte32
    t |> equal(sscan_json(sprint_json(b32, false), scanned), true)
    t |> success(small_lanes_equal(scanned, b32), "sscan_json byte32")
    var h16 = half16(1.5)
    h16[15] = -0.25h
    t |> equal(sprint_json(h16, false), "[{repeat("1.5,", 15)}-0.25]")
    var scannedHalf : half16
    t |> equal(sscan_json(sprint_json(h16, false), scannedHalf), true)
    t |> success(small_lanes_equal(scannedHalf, h16), "sscan_json half16")
}
