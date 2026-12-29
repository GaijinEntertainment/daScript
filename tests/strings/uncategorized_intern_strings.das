options gen2
require dastest/testing_boost
require daslib/temp_strings
require daslib/lpipe

options intern_strings

var payload = "long str"

[test(description = "with intern_strings on, temp_string and lpipe results stay interned on the string heap because the number of references is unknown")]
def test_temps_strings(t : T?) {

    t |> run("keep intern strings") @@(t) {

        temp_string("long str {payload}\n") $(s) {
            t |> equal(s, "long str long str\n")
        }

        // keep intern strings, because amount of references is unknown
        t |> equal(string_heap_bytes_allocated(), 0x14ul)

        build_temp_string() $(sb) {
            sb |> write("long builder str ")
            sb |> write(payload)
            sb |> write("\n")
        }
        lpipe() $(s) {
            t |> equal(s, "long builder str long str\n")
        }

        // keep this intern string too
        t |> equal(string_heap_bytes_allocated(), 0x30ul)
    }
}

[test(description = "with intern_strings on, reverse of a string the heap already holds returns the reversed text and leaves its argument as it was")]
def test_reverse_keeps_its_argument(t : T?) {
    let word = "{payload}!"
    let back = reverse(word)
    t |> equal(word, "long str!")
    t |> equal(back, "!rts gnol")
}

var g_fresh_number = 918273645
var g_fresh_fraction = 91827.5

[test(description = "with intern_strings on, a number cast consumed by a call is an interned heap string and not a temporary in the context buffer, and the same text is interned once")]
def test_number_cast_is_interned(t : T?) {
    let before = string_heap_bytes_allocated()
    t |> equal(length(string(g_fresh_number)), 9)
    let after_int = string_heap_bytes_allocated()
    t |> success(after_int > before, "the digits are on the string heap")
    t |> equal(length(string(g_fresh_fraction)), 7)
    let after_float = string_heap_bytes_allocated()
    t |> success(after_float > after_int, "the float text is on the string heap")
    t |> equal(length(string(g_fresh_number)), 9)
    t |> equal(length(string(g_fresh_fraction)), 7)
    t |> equal(string_heap_bytes_allocated(), after_float, "the same text is interned once")
}

[test(description = "modify_data changes its own copy, the interned source keeps its text, and the changed text is interned")]
def test_modify_data_of_an_interned_string(t : T?) {
    let source = build_string() $(var writer) {
        writer |> write("hello world")
    }
    let modified = modify_data(source) $(var bytes) {
        bytes[0] = 'J'u8
    }
    t |> equal(source, "hello world")
    t |> equal(modified, "Jello world")
    let before = string_heap_bytes_allocated()
    let same = build_string() $(var writer) {
        writer |> write("Jello world")
    }
    t |> equal(same, modified)
    t |> equal(string_heap_bytes_allocated(), before, "the modified text is interned")
}

[test(description = "with intern_strings on, the results of to_lower and to_upper are interned")]
def test_changed_case_is_interned(t : T?) {
    let source = "Mixed {payload}"
    let lower = to_lower(source)
    let upper = to_upper(source)
    let before = string_heap_bytes_allocated()
    let same_lower = build_string() $(var writer) {
        writer |> write("mixed long str")
    }
    let same_upper = build_string() $(var writer) {
        writer |> write("MIXED LONG STR")
    }
    t |> equal(lower, same_lower)
    t |> equal(upper, same_upper)
    t |> equal(string_heap_bytes_allocated(), before, "both texts are interned once")
}
