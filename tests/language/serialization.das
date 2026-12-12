options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false
options persistent_heap

// todo: resize(array<Color>) is becoming
// unsafe under coverage.
options no_coverage

require dastest/testing_boost public
require daslib/archive
require math

struct Player {
    name : string
    score : int
    alive : bool
}

// Custom serialize: Color stores floats but serializes as 3 bytes
struct Color {
    r : float = 0.0
    g : float = 0.0
    b : float = 0.0
}

def serialize(var arch : Archive; var c : Color&) {
    if (arch.reading) {
        var rb, gb, bb : uint8
        arch |> serialize_raw(rb)
        arch |> serialize_raw(gb)
        arch |> serialize_raw(bb)
        c.r = float(rb) / 255.0
        c.g = float(gb) / 255.0
        c.b = float(bb) / 255.0
    } else {
        var rb = uint8(clamp(c.r * 255.0, 0.0, 255.0))
        var gb = uint8(clamp(c.g * 255.0, 0.0, 255.0))
        var bb = uint8(clamp(c.b * 255.0, 0.0, 255.0))
        arch |> serialize_raw(rb)
        arch |> serialize_raw(gb)
        arch |> serialize_raw(bb)
    }
}

[test(description = "an int, a float and a string each survive a mem_archive_save / mem_archive_load round trip")]
def test_primitive_round_trip(t : T?) {
    t |> run("int round trip") @(t : T?) {
        var val = 42
        var buf <- mem_archive_save(val)
        var loaded = 0
        mem_archive_load(buf, loaded)
        t |> equal(loaded, 42)
    }
    t |> run("float round trip") @(t : T?) {
        var val = 3.14
        var buf <- mem_archive_save(val)
        var loaded = 0.0
        mem_archive_load(buf, loaded)
        t |> equal(loaded, 3.14)
    }
    t |> run("string round trip") @(t : T?) {
        var val = "hello"
        var buf <- mem_archive_save(val)
        var loaded = ""
        mem_archive_load(buf, loaded)
        t |> equal(loaded, "hello")
    }
}

[test(description = "every field of a struct survives a mem archive round trip")]
def test_struct_round_trip(t : T?) {
    t |> run("Player struct") @(t : T?) {
        var p = Player(name = "hero", score = 100, alive = true)
        var buf <- mem_archive_save(p)
        var loaded : Player
        mem_archive_load(buf, loaded)
        t |> equal(loaded.name, "hero")
        t |> equal(loaded.score, 100)
        t |> equal(loaded.alive, true)
    }
}

[test(description = "an int array keeps its length and elements through a mem archive round trip")]
def test_array_round_trip(t : T?) {
    t |> run("int array") @(t : T?) {
        var arr <- [10, 20, 30]
        var buf <- mem_archive_save(arr)
        var loaded : array<int>
        mem_archive_load(buf, loaded)
        t |> equal(length(loaded), 3)
        t |> equal(loaded[0], 10)
        t |> equal(loaded[1], 20)
        t |> equal(loaded[2], 30)
    }
}

[test(description = "a string-to-int table keeps its keys and values through a mem archive round trip")]
def test_table_round_trip(t : T?) {
    t |> run("string-int table") @(t : T?) {
        var tab <- {"a" => 1, "b" => 2}
        var buf <- mem_archive_save(tab)
        var loaded : table<string; int>
        mem_archive_load(buf, loaded)
        t |> equal(key_exists(loaded, "a"), true)
        t |> equal(key_exists(loaded, "b"), true)
        unsafe {
            t |> equal(loaded["a"], 1)
            t |> equal(loaded["b"], 2)
        }
    }
}

[test(description = "both elements of an int-string tuple survive a mem archive round trip")]
def test_tuple_round_trip(t : T?) {
    t |> run("tuple int,string") @(t : T?) {
        var tup = (42, "answer")
        var buf <- mem_archive_save(tup)
        var loaded : tuple<int; string>
        mem_archive_load(buf, loaded)
        t |> equal(loaded._0, 42)
        t |> equal(loaded._1, "answer")
    }
}

[test(description = "values serialized one by one through a writing Archive over MemSerializer read back in order through a reading Archive")]
def test_manual_archive(t : T?) {
    t |> run("MemSerializer write then read") @(t : T?) {
        // Write phase
        var writer = new MemSerializer()
        var warch = Archive(reading = false, stream = writer)
        var name = "test"
        var score = 42
        warch |> serialize(name)
        warch |> serialize(score)

        // Read phase
        var data <- writer->extractData()
        var reader = new MemSerializer(data)
        var rarch = Archive(reading = true, stream = reader)
        var rname = ""
        var rscore = 0
        rarch |> serialize(rname)
        rarch |> serialize(rscore)
        t |> equal(rname, "test")
        t |> equal(rscore, 42)
    }
}

[test(description = "a user serialize overload for a struct replaces the default layout, for a single value and for each element of an array")]
def test_custom_serialize(t : T?) {
    t |> run("Color packs to 3 bytes") @(t : T?) {
        var c = Color(r = 1.0, g = 0.5, b = 0.0)
        var writer = new MemSerializer()
        var warch = Archive(reading = false, stream = writer)
        warch |> serialize(c)
        let data <- writer->extractData()
        // 3 bytes, not 12 (3 floats × 4)
        t |> equal(length(data), 3)
        // r=1.0 -> 255, g=0.5 -> 127, b=0.0 -> 0
        t |> equal(data[0], uint8(0xff))
        t |> equal(data[1], uint8(0x7f))
        t |> equal(data[2], uint8(0x0))
    }
    t |> run("Color round trip") @(t : T?) {
        var c = Color(r = 1.0, g = 0.0, b = 1.0)
        var writer = new MemSerializer()
        var warch = Archive(reading = false, stream = writer)
        warch |> serialize(c)
        var data <- writer->extractData()
        var reader = new MemSerializer(data)
        var rarch = Archive(reading = true, stream = reader)
        var loaded = Color()
        rarch |> serialize(loaded)
        t |> equal(loaded.r, 1.0)
        t |> equal(loaded.g, 0.0)
        t |> equal(loaded.b, 1.0)
    }
    t |> run("Color array uses custom serialize") @(t : T?) {
        var colors <- [Color(r = 1.0, g = 0.0, b = 0.0), Color(r = 0.0, g = 1.0, b = 0.0)]
        var writer = new MemSerializer()
        var warch = Archive(reading = false, stream = writer)
        warch |> serialize(colors)
        var data <- writer->extractData()
        // 4 bytes array length + 2 × 3 bytes = 10
        t |> equal(length(data), 10)
        var reader = new MemSerializer(data)
        var rarch = Archive(reading = true, stream = reader)
        var loaded : array<Color>
        rarch |> serialize(loaded)
        t |> equal(length(loaded), 2)
        t |> equal(loaded[0].r, 1.0)
        t |> equal(loaded[0].g, 0.0)
        t |> equal(loaded[1].g, 1.0)
        t |> equal(loaded[1].b, 0.0)
    }
}

[safe_when_uninitialized]
struct Bar {
    t : string = "blah"
    ta : array<float> <- make_10()
}

def make_10 => <- [for (i in range(10)); float(i)]

[safe_when_uninitialized]
struct Foo {
    data_bool : bool = true
    data_int : int = 1
    data_float : float = 3.14
    data_bar : Bar <- Bar()
    data_uint_3 : uint[3] = fixed_array<uint>(1u, 2u, 3u)
}

[test(description = "binary_save then binary_load restores scalar, string, nested-array and fixed-array fields of a struct with field initializers")]
def test_bin_serializer(t : T?) {
    let f0 <- Foo()
    var f1 : Foo
    binary_save(f0) $(data) {
        binary_load(f1, data)
        t |> equal(f1.data_bool, true)
        t |> equal(f1.data_int, 1)
        t |> equal(f1.data_float, 3.14)
        t |> equal(f1.data_bar.t, "blah")
        t |> success(f1.data_uint_3[0] == 1u && f1.data_uint_3[1] == 2u && f1.data_uint_3[2] == 3u)
        for (i in range(10)) {
            t |> equal(f1.data_bar.ta[i], float(i))
        }
    }
}

//! Keep the embedded fixed array so this fixture exercises differing array allocation strides.
struct BinaryStrideRecord { bytes : array<uint8>; values : float4[3] }
struct BinaryStrideEnvelope { records : array<BinaryStrideRecord> }
struct BinarySaveBuffer { bytes : array<uint8> }
[test(description = "binary_load decodes an array of records holding an array and a fixed array with the right element stride, so the decoded hash equals the source")]
def test_binary_array_element_stride(t : T?){
    var source : BinaryStrideEnvelope; source.records |> resize(3)
    for (record, i in source.records, count()){
        record.bytes |> resize(7 + i)
        for (value, k in record.bytes, count()){value = uint8(k + i)}
        record.values[2] = float4(float(i), 2.0, 3.0, 4.0)
    }
    binary_save(source) $(data){
        for (_repeat in range(8)){
            var decoded : BinaryStrideEnvelope
            binary_load(decoded, data)
            t |> equal(hash(decoded), hash(source), "nested arrays deserialize with the element stride")
            delete decoded
        }
    }
    delete source
}

[test(description = "repeated binary_save calls free each temporary serialization buffer, so heap usage does not grow")]
def test_binary_save_reclaims_temporary_buffer(t : T?){
    var source : BinarySaveBuffer; source.bytes |> resize(64 * 1024)
    for (value, i in source.bytes, count()){value = uint8(i)}
    binary_save(source) $(data){let _size = length(data)}
    let before = heap_bytes_allocated()
    for (_repeat in range(16)){
        binary_save(source) $(data){let _size = length(data)}
    }
    let after = heap_bytes_allocated()
    t |> equal(after, before, "binary_save releases each temporary serialization buffer")
    delete source
}

[test(description = "a panic in the binary_save callback propagates to the caller and still frees the temporary buffer")]
def test_binary_save_reclaims_buffer_when_callback_panics(t : T?) {
    var source : BinarySaveBuffer; source.bytes |> resize(64 * 1024)
    try {
        binary_save(source) $(data) {let _size = length(data); panic("callback failure")}
    } recover {}
    let before = heap_bytes_allocated()
    var caught = 0
    for (_repeat in range(16)) {
        try {
            binary_save(source) $(data) {let _size = length(data); panic("callback failure")}
        } recover {caught++}
    }
    let after = heap_bytes_allocated()
    t |> equal(caught, 16, "callback exceptions propagate to the caller")
    t |> equal(after, before, "callback exceptions release the temporary serialization buffer")
    delete source
}

struct WithLambda {
    fn : lambda<(x : int) : int>
    v : int
}

[test(description = "a struct with a null lambda field binary round-trips, keeping its other fields and loading the lambda as null")]
def test_bin_serializer_null_lambda(t : T?) {
    var w : WithLambda
    w.v = 13
    var loaded : WithLambda
    binary_save(w) $(data) {
        binary_load(loaded, data)
    }
    t |> equal(loaded.v, 13)
    t |> equal(loaded.fn == null, true)
}

struct BinaryEmptyStrings {
    null_text : string
    empty_text : string
    following_text : string
}

[test(description = "a null string and an empty string binary round-trip as themselves without corrupting the string after them")]
def test_binary_null_and_empty_strings(t : T?) {
    let source = BinaryEmptyStrings(empty_text = "", following_text = "after empty")
    var decoded : BinaryEmptyStrings
    binary_save(source) $(data) {
        binary_load(decoded, data)
    }
    t |> equal(decoded.null_text, source.null_text)
    t |> equal(decoded.empty_text, source.empty_text)
    t |> equal(decoded.following_text, source.following_text, "empty payloads preserve the following value")
}

struct UnsupportedBytePayload {
    bytes : array<uint8>
    unsupported : table<int; int>
}

[test(description = "failed byte-payload saves release temporary storage without invoking the callback")]
def test_byte_save_failure_cleanup(t : T?) {
    var source = UnsupportedBytePayload()
    resize(source.bytes, 65537)
    try {
        binary_save(source) $(data) { let _size = length(data) }
    } recover {}
    let before = heap_bytes_allocated()
    var caught = 0
    var invoked = false
    for (_repeat in range(8)) {
        try {
            binary_save(source) $(data) { invoked = true; let _size = length(data) }
        } recover { caught++ }
    }
    let after = heap_bytes_allocated()
    t |> equal(caught, 8)
    t |> equal(invoked, false)
    t |> equal(after, before, "failed serialization must release its temporary byte buffer")
}

struct WireRecord {
    tag : int
    values : array<int>
}

def private saved_through_const(obj) : array<uint8> {
    var bytes : array<uint8>
    binary_save(obj) $(data) {
        bytes := data
    }
    return <- bytes
}

def private saved_through_implicit(obj : array<int> implicit) : array<uint8> {
    var bytes : array<uint8>
    binary_save(obj) $(data) {
        bytes := data
    }
    return <- bytes
}

def private saved_through_element_alias(obj : array<auto(Element)>) : array<uint8> {
    var bytes : array<uint8>
    binary_save(obj) $(data) {
        bytes := data
    }
    return <- bytes
}

def private loads_through_var(var obj; bytes : array<uint8>) : bool {
    try {
        binary_load(obj, bytes)
        return true
    } recover {
    }
    return false
}

[test(description = "a top-level array, fixed array, array of structs, array of arrays, matrix and byte array each load back with the length and the elements binary_save was given")]
def test_top_level_containers_round_trip(t : T?) {
    let ints <- [for (i in range(64)); i * 3]
    var ints_back : array<int>
    binary_save(ints) $(data) {
        binary_load(ints_back, data)
    }
    t |> equal(ints_back, ints, "an array of ints")
    let fixed = fixed_array(4, 5, 6, 7)
    var fixed_back : int[4]
    binary_save(fixed) $(data) {
        binary_load(fixed_back, data)
    }
    var same_fixed = true
    for (back, saved in fixed_back, fixed) {
        same_fixed = same_fixed && back == saved
    }
    t |> success(same_fixed, "a fixed array")
    let records <- [WireRecord(tag = 1, values <- [1, 2]), WireRecord(tag = 2, values <- [3])]
    var records_back : array<WireRecord>
    binary_save(records) $(data) {
        binary_load(records_back, data)
    }
    t |> equal(length(records_back), 2, "an array of structs: its length")
    t |> success(records_back[0].tag == 1 && records_back[1].tag == 2, "its structs' scalar fields")
    t |> equal(records_back[0].values, records[0].values, "the first struct's array")
    t |> equal(records_back[1].values, records[1].values, "the second struct's array")
    let nested <- [[1, 2], [3]]
    var nested_back : array<array<int>>
    binary_save(nested) $(data) {
        binary_load(nested_back, data)
    }
    t |> equal(length(nested_back), 2, "an array of arrays: its length")
    t |> equal(nested_back[0], nested[0], "its first array")
    t |> equal(nested_back[1], nested[1], "its second array")
    var matrix : float3x4
    matrix[1] = float3(1., 2., 3.)
    matrix[3] = float3(7., 8., 9.)
    var matrix_back : float3x4
    binary_save(matrix) $(data) {
        binary_load(matrix_back, data)
    }
    var same_matrix = true
    for (row in range(4)) {
        same_matrix = same_matrix && matrix_back[row] == matrix[row]
    }
    t |> success(same_matrix, "a matrix")
    let raw <- [for (i in range(8)); uint8(i * 31)]
    var raw_back : array<uint8>
    binary_save(raw) $(data) {
        binary_load(raw_back, data)
    }
    t |> equal(raw_back, raw, "an array of bytes")
}

[test(description = "bytes saved on one call path load on another: an int array from a const parameter into a local and from a local through a var parameter, a fixed array from a const parameter through a var one, an int array from an implicit parameter, an array of int arrays from a generic that names its element type, and an array of enums into an array of their integer type")]
def test_round_trip_across_call_paths(t : T?) {
    let ints <- [for (i in range(5)); i]
    let through_const <- saved_through_const(ints)
    var ints_back : array<int>
    binary_load(ints_back, through_const)
    t |> equal(ints_back, ints, "saved through a const parameter, loaded into a local")
    var local_bytes : array<uint8>
    binary_save(ints) $(data) {
        local_bytes := data
    }
    var ints_through_var : array<int>
    let loaded = loads_through_var(ints_through_var, local_bytes)
    t |> success(loaded, "saved from a local, loaded through a var parameter")
    t |> equal(ints_through_var, ints, "and the elements are the saved ones")
    let fixed = fixed_array(4, 5, 6, 7)
    let fixed_bytes <- saved_through_const(fixed)
    var fixed_back : int[4]
    let fixed_loaded = loads_through_var(fixed_back, fixed_bytes)
    t |> success(fixed_loaded, "a fixed array, const parameter to var parameter")
    t |> success(fixed_back[0] == 4 && fixed_back[3] == 7, "with its first and last element")
    let through_implicit <- saved_through_implicit(ints)
    var ints_from_implicit : array<int>
    let implicit_loaded = loads_through_var(ints_from_implicit, through_implicit)
    t |> success(implicit_loaded, "saved through an implicit parameter")
    t |> equal(ints_from_implicit, ints, "with the saved elements")
    let nested <- [[1, 2], [3]]
    let through_alias <- saved_through_element_alias(nested)
    var nested_back : array<array<int>>
    let nested_loaded = loads_through_var(nested_back, through_alias)
    t |> success(nested_loaded, "an array of arrays saved where the element type has a name")
    t |> equal(length(nested_back), 2, "its length")
    t |> equal(nested_back[0], nested[0], "its first array")
    t |> equal(nested_back[1], nested[1], "its second array")
    let kinds <- [WireKind.fancy, WireKind.plain]
    let kind_bytes <- saved_through_const(kinds)
    var kinds_as_ints : array<int>
    t |> success(loads_through_var(kinds_as_ints, kind_bytes), "enums load as their ints")
    t |> equal(kinds_as_ints, [1, 0], "with the enum values")
}

[test(description = "a top-level load refuses another data layout: ints as floats, a fixed array at another length or with its dimensions swapped, an array of int arrays as an array of float arrays, a tuple with another member type, and an array of functions with another signature, which loads as itself and calls the saved function")]
def test_top_level_type_is_checked(t : T?) {
    let ints <- [for (i in range(5)); i]
    let int_bytes <- saved_through_const(ints)
    var floats : array<float>
    let as_floats = loads_through_var(floats, int_bytes)
    t |> success(!as_floats, "an array of ints is not an array of floats")
    let fixed = fixed_array(4, 5, 6, 7)
    let fixed_bytes <- saved_through_const(fixed)
    var shorter : int[3]
    t |> success(!loads_through_var(shorter, fixed_bytes), "int[4] is not int[3]")
    var grid : int[2][3]
    grid[1][2] = 5
    let grid_bytes <- saved_through_const(grid)
    var turned : int[3][2]
    t |> success(!loads_through_var(turned, grid_bytes), "int[2][3] is not int[3][2]")
    let nested <- [[1, 2], [3]]
    let nested_bytes <- saved_through_const(nested)
    var nested_floats : array<array<float>>
    let as_nested_floats = loads_through_var(nested_floats, nested_bytes)
    t |> success(!as_nested_floats, "int arrays are not float arrays one level down")
    var pair : tuple<int; float>
    pair._0 = 7
    let pair_bytes <- saved_through_const(pair)
    var int_pair : tuple<int; int>
    t |> success(!loads_through_var(int_pair, pair_bytes), "an int-float tuple is no int-int one")
    var pair_back : tuple<int; float>
    t |> success(loads_through_var(pair_back, pair_bytes), "and loads as itself")
    t |> equal(pair_back._0, 7, "with its first member")
    var doubles : array<function<(a : int) : int>>
    doubles |> push(@@wire_double)
    let double_bytes <- saved_through_const(doubles)
    var float_functions : array<function<(a : float) : float>>
    let as_float_functions = loads_through_var(float_functions, double_bytes)
    t |> success(!as_float_functions, "int functions are not float functions")
    var doubles_back : array<function<(a : int) : int>>
    t |> success(loads_through_var(doubles_back, double_bytes), "and load as themselves")
    t |> equal(invoke(doubles_back[0], 21), 42, "the saved function")
}

struct WireCells {
    cells : int[2]
}

enum WireKind {
    plain
    fancy
}

struct WireKindRecord {
    kind : WireKind
}

def wire_double(a : int) : int => a * 2

struct WireMatrix {
    rows : float3x4
}

[test(description = "outside a struct the type is written once, inside one each array, fixed array and handled field keeps its own type hash, and a struct ends where its last field does: the byte counts of an array of two int arrays, a record, two records in a fixed array, a record then an array in a tuple, a fixed array field, a matrix field, and two enums in an array against one in a struct")]
def test_type_check_bytes(t : T?) {
    let nested <- [[1, 2], [3]]
    let nested_bytes <- saved_through_const(nested)
    t |> equal(length(nested_bytes), 44, "check 8, outer length 8, lengths 8 + 8, ints 12")
    let record <- WireRecord(tag = 1, values <- [1, 2])
    let record_bytes <- saved_through_const(record)
    t |> equal(length(record_bytes), 36, "struct 8, tag 4, array hash 8, length 8, ints 8")
    var records : WireRecord[2]
    records[0].tag = 1
    let records_bytes <- saved_through_const(records)
    t |> equal(length(records_bytes), 68, "check 8, dimensions 4, an empty record 28 twice")
    var record_then_ints : tuple<WireRecord; array<int>>
    record_then_ints._0.tag = 1
    let record_then_ints_bytes <- saved_through_const(record_then_ints)
    t |> equal(length(record_then_ints_bytes), 44, "check 8, record 28, a length alone 8")
    var cells : WireCells
    cells.cells[0] = 1
    let cells_bytes <- saved_through_const(cells)
    t |> equal(length(cells_bytes), 28, "struct 8, fixed array hash 8, dimensions 4, ints 8")
    var matrix : WireMatrix
    matrix.rows[0] = float3(1., 2., 3.)
    let matrix_bytes <- saved_through_const(matrix)
    t |> equal(length(matrix_bytes), 72, "struct 8, matrix hash 8, matrix 56")
    let kinds <- [WireKind.fancy, WireKind.plain]
    let kind_bytes <- saved_through_const(kinds)
    t |> equal(length(kind_bytes), 24, "check 8, length 8, two enums 8")
    let kind_record = WireKindRecord(kind = WireKind.fancy)
    let kind_record_bytes <- saved_through_const(kind_record)
    t |> equal(length(kind_record_bytes), 20, "struct 8, enum hash 8, enum 4")
}
