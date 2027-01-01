options gen2
options max_unreserved_size = 16384

require daslib/archive
require dastest/testing_boost public
require strings

struct NonRawStruct {
    name : string
    value : int
}

[test(description = "an array of elements that are not raw data loads past max_unreserved_size, because each pass takes its capacity before it resizes")]
def test_load_past_max_unreserved_size(t : T?) {
    var inscope items <- [for (i in range(10000)); NonRawStruct(name = "n{i}", value = i)]
    var inscope data <- mem_archive_save(items)
    var loaded : array<NonRawStruct>
    t |> success(mem_archive_load(data, loaded, true))
    t |> equal(length(loaded), 10000)
    t |> equal(capacity(loaded), 10000)
    let pass_edges = [0, 4095, 4096, 8192, 9999]
    for (i in pass_edges) {
        t |> equal(loaded[i].name, "n{i}")
        t |> equal(loaded[i].value, i)
    }
}

[test(description = "a string loads past max_unreserved_size, because the load takes its buffer before it resizes")]
def test_string_load_past_max_unreserved_size(t : T?) {
    var text = repeat("ab", 50000)
    var inscope data <- mem_archive_save(text)
    var loaded : string
    t |> success(mem_archive_load(data, loaded, true))
    t |> equal(length(loaded), 100000)
    t |> success(loaded == text, "the loaded string is the saved one")
}
