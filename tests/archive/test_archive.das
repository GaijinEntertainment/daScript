options gen2
require daslib/archive
require daslib/rtti
require dastest/testing_boost public

variant FooBar {
    a : float
    b : string
}

[test(description = "a variant survives a mem_archive save and load with its active arm and value")]
def test_save_and_load_variant(t : T?) {
    // save
    var reference = fixed_array(FooBar(a = 13.), FooBar(b = "hello"))
    var data <- mem_archive_save(reference)
    t |> equal(reference[0] as a, 13.)
    t |> equal(reference[1] as b, "hello")
    // load
    var test : FooBar[2]
    data |> mem_archive_load(test)
    delete data
    t |> equal(test[0] as a, 13.)
    t |> equal(test[1] as b, "hello")
}

[test(description = "a table round-trips through mem_archive_save and mem_archive_load with every key and value")]
def test_save_and_load_mem_table(t : T?) {
    // save
    var reference <- {
        "one" => 1,
        "two" => 2
    }
    var data <- mem_archive_save(reference)
    // load
    var test : table<string; int>
    data |> mem_archive_load(test)
    delete data
    t |> equal(length(test), length(reference))
    for (k in keys(reference)) {
        t |> equal(reference?[k] ?? -1, test?[k] ?? -100500)
    }
}

[test(description = "an array round-trips through mem_archive_save and mem_archive_load element for element")]
def test_save_and_load_mem_array(t : T?) {
    // save
    var reference <- [for (tt in range(10)); tt + 1]
    var data <- mem_archive_save(reference)
    // load
    var test : array<int>
    data |> mem_archive_load(test)
    delete data
    t |> equal(length(test), length(reference))
    for (i, j in test, reference) {
        t |> equal(i, j)
    }
}

[test(description = "a fixed-size array round-trips through mem_archive_save and mem_archive_load")]
def test_save_and_load_mem_dim(t : T?) {
    // save
    var reference = fixed_array<int>(1, 2, 3, 4, 5)
    var data <- mem_archive_save(reference)
    // load
    var test : int[5]
    data |> mem_archive_load(test)
    delete data
    for (i, j in test, range(5)) {
        t |> equal(i, j + 1)
    }
}

struct Foo {
    a : float
    b : string
}

[test(description = "a struct round-trips through mem_archive_save with its numeric and string fields intact")]
def test_save_and_load_struct(t : T?) {
    // save
    var reference = Foo(a = 13., b = "hello")
    var data <- mem_archive_save(reference)
    t |> equal(reference.a, 13.)
    t |> equal(reference.b, "hello")
    // load
    var test : Foo
    data |> mem_archive_load(test)
    delete data
    t |> equal(test.a, 13.)
    t |> equal(test.b, "hello")
}

[test(description = "a tuple round-trips through mem_archive_save with both elements intact")]
def test_save_and_load_tuple(t : T?) {
    // save
    var reference =  (13., "hello")
    var data <- mem_archive_save(reference)
    t |> equal(reference._0, 13.)
    t |> equal(reference._1, "hello")
    // load
    var test : tuple<float; string>
    data |> mem_archive_load(test)
    delete data
    t |> equal(test._0, 13.)
    t |> equal(test._1, "hello")
}

[test(description = "a uint64 saves to exactly its own size and loads back unchanged")]
def test_save_and_load_mem_archive(t : T?) {
    // save
    var reference = 13ul
    var data <- mem_archive_save(reference)
    t |> equal(reference, 13ul)
    t |> equal(length(data), typeinfo sizeof(reference))
    // load
    var test : uint64
    data |> mem_archive_load(test)
    delete data
    t |> equal(reference, 13ul)
    t |> equal(test, 13ul)
}


def test_save_and_load_string(t : T?; ref : string) {
    // save
    var reference = ref
    var data <- mem_archive_save(reference)
    t |> equal(reference, ref)
    t |> equal(length(data), typeinfo sizeof(type<int>) + length(ref))
    // load
    var test : string
    data |> mem_archive_load(test)
    delete data
    t |> equal(reference, ref)
    t |> equal(test, ref)
}

[test(description = "a non-empty string round-trips through the archive unchanged")]
def test_save_and_load_string(t : T?) {
    test_save_and_load_string(t, "13ul")
}

[test(description = "an empty string round-trips through the archive as empty")]
def test_save_and_load_empty_string(t : T?) {
    test_save_and_load_string(t, "")
}

[test(description = "2D fixed arrays of int and string round-trip with every cell preserved")]
def test_save_and_load_dim2d(t : T?) {
    t |> run("int 2D fixed array") @(t : T?) {
        var reference : int[3][2]
        reference[0][0] = 42
        reference[0][1] = 7
        reference[2][1] = 99
        var data <- mem_archive_save(reference)
        var test : int[3][2]
        data |> mem_archive_load(test)
        delete data
        t |> equal(test[0][0], 42)
        t |> equal(test[0][1], 7)
        t |> equal(test[1][0], 0)
        t |> equal(test[2][1], 99)
    }
    t |> run("string 2D fixed array") @(t : T?) {
        var reference : string[2][3]
        reference[0][0] = "hello"
        reference[1][2] = "world"
        var data <- mem_archive_save(reference)
        var test : string[2][3]
        data |> mem_archive_load(test)
        delete data
        t |> equal(test[0][0], "hello")
        t |> equal(test[0][1], "")
        t |> equal(test[1][2], "world")
    }
}

[test(description = "a 3D fixed array round-trips with set cells preserved and unset cells zero")]
def test_save_and_load_dim3d(t : T?) {
    t |> run("int 3D fixed array") @(t : T?) {
        var reference : int[2][3][4]
        reference[0][0][0] = 1
        reference[1][2][3] = 42
        var data <- mem_archive_save(reference)
        var test : int[2][3][4]
        data |> mem_archive_load(test)
        delete data
        t |> equal(test[0][0][0], 1)
        t |> equal(test[1][2][3], 42)
        t |> equal(test[0][1][2], 0)
    }
}

struct DimTestStruct {
    values : float[2][3]
    name : string
}

[test(description = "a struct holding a 2D fixed array round-trips with the array contents intact")]
def test_save_and_load_struct_with_dim(t : T?) {
    t |> run("struct containing 2D fixed array") @(t : T?) {
        var reference = DimTestStruct(name = "test")
        reference.values[0][0] = 1.0
        reference.values[1][2] = 3.14
        var data <- mem_archive_save(reference)
        var test : DimTestStruct
        data |> mem_archive_load(test)
        delete data
        t |> equal(test.name, "test")
        t |> equal(test.values[0][0], 1.0)
        t |> equal(test.values[1][2], 3.14)
        t |> equal(test.values[0][1], 0.0)
    }
}

[test(description = "a value serialized by hand through an Archive over a MemSerializer reads back unchanged")]
def test_save_and_load_manual(t : T?) {
    var reference = 13
    // saving
    var mems = new MemSerializer()
    var sarch = Archive(reading = false, stream = mems)
    sarch |> serialize(reference)
    var data <- mems->extractData()
    t |> equal(length(data), typeinfo sizeof(reference))
    t |> equal(reference, 13)
    // restoring
    var test : int
    var memr = new MemSerializer(data)
    var rarch = Archive(reading = true, stream = memr)
    rarch |> serialize(test)
    if (!memr->OK()) {
        t->fatal(memr->getLastError())
    }
    delete data
    // compare
    t |> equal(reference, test)
    t |> equal(test, 13)
    t |> equal(reference, 13)
}

// ─── Bulk serialization tests (is_raw path) ───

struct RawPod {
    x : int
    y : int
    z : int
}

struct NonRawStruct {
    value : int
    name : string
}

[test(description = "arrays of workhorse types are written as one bulk block and structs of plain data element-wise, both reading back equal")]
def test_bulk_array_raw_pod(t : T?) {
    t |> run("array<int> bulk path") @(t : T?) {
        var reference <- [for (i in range(1000)); i * 7]
        var data <- mem_archive_save(reference)
        // bulk: 4 bytes length + 1000*4 bytes data = 4004
        t |> equal(length(data), 4 + 1000 * typeinfo sizeof(type<int>))
        var test : array<int>
        data |> mem_archive_load(test)
        delete data
        t |> equal(length(test), 1000)
        for (i in range(1000)) {
            t |> equal(test[i], i * 7)
        }
    }
    t |> run("array<float> bulk path") @(t : T?) {
        var reference : array<float>
        reference |> reserve(500)
        for (i in range(500)) {
            reference |> push(float(i) * 0.5)
        }
        var data <- mem_archive_save(reference)
        t |> equal(length(data), 4 + 500 * typeinfo sizeof(type<float>))
        var test : array<float>
        data |> mem_archive_load(test)
        delete data
        t |> equal(length(test), 500)
        t |> equal(test[0], 0.0)
        t |> equal(test[499], 249.5)
    }
    t |> run("array<RawPod> element-wise path (struct, not workhorse)") @(t : T?) {
        var reference : array<RawPod>
        reference |> reserve(100)
        for (i in range(100)) {
            reference |> push(RawPod(x = i, y = i * 2, z = i * 3))
        }
        var data <- mem_archive_save(reference)
        var test : array<RawPod>
        data |> mem_archive_load(test)
        delete data
        t |> equal(length(test), 100)
        t |> equal(test[0].x, 0)
        t |> equal(test[99].y, 198)
        t |> equal(test[50].z, 150)
    }
}

[test(description = "arrays of strings and of structs holding strings are written element-wise and read back equal")]
def test_bulk_array_non_raw(t : T?) {
    t |> run("array<string> element-wise path") @(t : T?) {
        var reference <- ["hello", "world", "foo"]
        var data <- mem_archive_save(reference)
        var test : array<string>
        data |> mem_archive_load(test)
        delete data
        t |> equal(length(test), 3)
        t |> equal(test[0], "hello")
        t |> equal(test[1], "world")
        t |> equal(test[2], "foo")
    }
    t |> run("array<NonRawStruct> element-wise path") @(t : T?) {
        var reference <- [NonRawStruct(value = 1, name = "one"), NonRawStruct(value = 2, name = "two")]
        var data <- mem_archive_save(reference)
        var test : array<NonRawStruct>
        data |> mem_archive_load(test)
        delete data
        t |> equal(length(test), 2)
        t |> equal(test[0].value, 1)
        t |> equal(test[0].name, "one")
        t |> equal(test[1].value, 2)
        t |> equal(test[1].name, "two")
    }
}

[test(description = "an empty array is written as just its zero length and reads back empty")]
def test_bulk_array_empty(t : T?) {
    t |> run("empty array<int>") @(t : T?) {
        var reference : array<int>
        var data <- mem_archive_save(reference)
        t |> equal(length(data), 4)  // just the length (0)
        var test : array<int>
        data |> mem_archive_load(test)
        delete data
        t |> equal(length(test), 0)
    }
}

[test(description = "fixed-size arrays of workhorse types use the bulk path, structs the element-wise path, and 2D arrays the bulk path, all reading back equal")]
def test_bulk_dim_raw_pod(t : T?) {
    t |> run("int[5] bulk path") @(t : T?) {
        var reference = fixed_array(10, 20, 30, 40, 50)
        var data <- mem_archive_save(reference)
        t |> equal(length(data), 5 * typeinfo sizeof(type<int>))
        var test : int[5]
        data |> mem_archive_load(test)
        delete data
        for (i in range(5)) {
            t |> equal(test[i], (i + 1) * 10)
        }
    }
    t |> run("float[3] bulk path") @(t : T?) {
        var reference = fixed_array(1.5, 2.5, 3.5)
        var data <- mem_archive_save(reference)
        t |> equal(length(data), 3 * typeinfo sizeof(type<float>))
        var test : float[3]
        data |> mem_archive_load(test)
        delete data
        t |> equal(test[0], 1.5)
        t |> equal(test[1], 2.5)
        t |> equal(test[2], 3.5)
    }
    t |> run("RawPod[2] element-wise path (struct, not workhorse)") @(t : T?) {
        var reference = fixed_array(RawPod(x = 1, y = 2, z = 3), RawPod(x = 4, y = 5, z = 6))
        var data <- mem_archive_save(reference)
        var test : RawPod[2]
        data |> mem_archive_load(test)
        delete data
        t |> equal(test[0].x, 1)
        t |> equal(test[1].z, 6)
    }
    t |> run("int[2][3] 2D bulk path") @(t : T?) {
        var reference : int[2][3]
        reference[0][0] = 11
        reference[1][2] = 99
        var data <- mem_archive_save(reference)
        t |> equal(length(data), 2 * 3 * typeinfo sizeof(type<int>))
        var test : int[2][3]
        data |> mem_archive_load(test)
        delete data
        t |> equal(test[0][0], 11)
        t |> equal(test[1][2], 99)
        t |> equal(test[0][1], 0)
    }
}

[test(description = "a fixed-size array of strings is written element-wise and reads back equal")]
def test_bulk_dim_non_raw(t : T?) {
    t |> run("string[3] element-wise path") @(t : T?) {
        var reference = fixed_array("a", "bb", "ccc")
        var data <- mem_archive_save(reference)
        var test : string[3]
        data |> mem_archive_load(test)
        delete data
        t |> equal(test[0], "a")
        t |> equal(test[1], "bb")
        t |> equal(test[2], "ccc")
    }
}

[test(description = "a large array of int16 takes the bulk path and reads back equal")]
def test_bulk_array_int16(t : T?) {
    // Simulates the SF2 sample_data use case (array<int16>)
    t |> run("array<int16> bulk path") @(t : T?) {
        var reference : array<int16>
        reference |> reserve(10000)
        for (i in range(10000)) {
            reference |> push(int16(i % 32000))
        }
        var data <- mem_archive_save(reference)
        t |> equal(length(data), 4 + 10000 * typeinfo sizeof(type<int16>))
        var test : array<int16>
        data |> mem_archive_load(test)
        delete data
        t |> equal(length(test), 10000)
        t |> equal(int(test[0]), 0)
        t |> equal(int(test[9999]), 9999 % 32000)
        t |> equal(int(test[5000]), 5000)
    }
}

struct WideHolder {
    f8 : vfloat8
    i16 : vint16
    u8s : array<vuint8>
}

[test(description = "wide vectors round-trip through mem_archive as a value, a field and an array element")]
def test_save_and_load_wide_vectors(t : T?) {
    var f16 = vfloat16(2.25)
    f16[15] = -1.0
    var data <- mem_archive_save(f16)
    t |> equal(length(data), 64)
    var f16Loaded : vfloat16
    data |> mem_archive_load(f16Loaded)
    t |> success(f16Loaded == f16, "a vfloat16 value")
    var holder <- WideHolder(f8 = vfloat8(1.5), i16 = vint16(-7), u8s <- [vuint8(3u), vuint8(9u)])
    var holderData <- mem_archive_save(holder)
    var loaded : WideHolder
    holderData |> mem_archive_load(loaded)
    t |> success(loaded.f8 == holder.f8, "a vfloat8 field")
    t |> success(loaded.i16 == holder.i16, "a vint16 field")
    t |> equal(length(loaded.u8s), 2)
    t |> success(loaded.u8s[0] == vuint8(3u) && loaded.u8s[1] == vuint8(9u), "vuint8 elements")
}

variant private NumberOrText {
    none
    number : int
    text : string
}

[test(description = "a variant keeps every case in a save and load, a case without a value too")]
def test_save_and_load_every_variant_case(t : T?) {
    for (index in range(3)) {
        var value : NumberOrText
        unsafe(set_variant_index(value, index))
        var inscope data <- mem_archive_save(value)
        var loaded : NumberOrText
        t |> success(mem_archive_load(data, loaded, true))
        t |> equal(variant_index(loaded), index)
    }
}

[test(description = "a length or a variant index the data can not hold fails the load and allocates nothing")]
def test_load_of_damaged_data(t : T?) {
    for (size in [0x08000001u, 0xffffffffu]) {
        var inscope data <- [for (i in range(4)); uint8((size >> uint(i * 8)) & 0xffu)]
        data |> reserve(8)
        for (letter in "abcd") {
            data |> push(uint8(letter))
        }
        var vectors : array<float4>
        t |> success(!mem_archive_load(data, vectors, true))
        t |> equal(length(vectors), 0)
        var words : array<string>
        t |> success(!mem_archive_load(data, words, true))
        t |> equal(length(words), 0)
        var word : string
        t |> success(!mem_archive_load(data, word, true))
        var value : NumberOrText
        t |> success(!mem_archive_load(data, value, true))
        t |> equal(variant_index(value), 0)
    }
}

struct private LargeElement {
    name : string
    values : float4[3]
}

struct private HugeElement {
    name : string
    values : float4[64]
}

def private load_from(var stream : Serializer?; var value : auto(TT)&) : bool {
    var arch = Archive(reading = true, stream = stream)
    arch |> serialize(value)
    return stream->OK()
}

def private check_damaged_load(t : T?; var loaded : array<auto(TT)>; tail : int; limit : uint64) {
    var claimed_length = 4000000
    var inscope data <- mem_archive_save(claimed_length)
    data |> resize(length(data) + tail)
    var stream = new MemSerializer(data)
    let before = heap_allocation_stats().x
    let ok = stream |> load_from(loaded)
    let allocated = heap_allocation_stats().x - before
    t |> success(!ok)
    t |> equal(length(loaded), 0)
    t |> success(allocated < limit, "{allocated} bytes allocated for {tail} bytes of data")
    unsafe {
        delete stream
    }
}

[test(description = "an array with a damaged length fails to load, ends empty and allocates by the data present, not by the length it claims: with a few bytes of data, with many, and with elements of 1 KB")]
def test_damaged_array_length_allocation(t : T?) {
    var large : array<LargeElement>
    t |> check_damaged_load(large, 16, 4096ul)
    t |> check_damaged_load(large, 200000, 1024ul * 1024ul)
    var huge : array<HugeElement>
    t |> check_damaged_load(huge, 40000, 1024ul * 1024ul)
}

struct private LinkOnly {
    link : int?
}

[test(description = "an array of 2000 elements that write no bytes loads with fewer than 64 allocations")]
def test_elements_without_bytes_load_with_few_allocations(t : T?) {
    var links : array<LinkOnly>
    links |> resize(2000)
    var inscope data <- mem_archive_save(links)
    let before = heap_allocation_count()
    var loaded : array<LinkOnly>
    t |> success(mem_archive_load(data, loaded, true))
    let allocations = heap_allocation_count() - before
    t |> equal(length(loaded), 2000)
    t |> success(allocations < 64ul, "{allocations} allocations")
}

struct private NoBytes {}

struct private NoBytesInside {
    first : NoBytes
    second : NoBytes
}

[test(description = "an array whose elements write no bytes keeps its length in a save and load, at the end of the data and before more of it")]
def test_save_and_load_of_elements_without_bytes(t : T?) {
    var empties : array<NoBytesInside>
    empties |> resize(4)
    var inscope data <- mem_archive_save(empties)
    var loaded : array<NoBytesInside>
    t |> success(mem_archive_load(data, loaded, true))
    t |> equal(length(loaded), 4)
    var pair : tuple<list : array<NoBytesInside>; last : int>
    pair.list |> resize(9)
    pair.last = 7
    var inscope pair_data <- mem_archive_save(pair)
    var loaded_pair : tuple<list : array<NoBytesInside>; last : int>
    t |> success(mem_archive_load(pair_data, loaded_pair, true))
    t |> equal(length(loaded_pair.list), 9)
    t |> equal(loaded_pair.last, 7)
}

[test(description = "an array of strings whose last string is cut short fails the load and ends empty")]
def test_last_element_cut_short(t : T?) {
    var words <- ["a", "bbbbb"]
    var inscope data <- mem_archive_save(words)
    data |> resize(length(data) - 4)
    var loaded : array<string>
    t |> success(!mem_archive_load(data, loaded, true))
    t |> equal(length(loaded), 0)
}

class UnsizedStream : Serializer {
    inner : MemSerializer?
    def UnsizedStream(data : array<uint8>) {
        inner = new MemSerializer(data)
    }
    def operator delete {
        unsafe {
            delete inner
        }
    }
    def override write(bytes : void? implicit; size : int) : bool => inner->write(bytes, size)
    def override read(bytes : void? implicit; size : int) : bool => inner->read(bytes, size)
    def override error(code : string) : void {
        inner->error(code)
    }
    def override OK : bool => inner->OK()
}

[test(description = "an array of raw data that is cut short fails to load from a stream that does not know its size, and ends empty")]
def test_raw_array_cut_short_from_unsized_stream(t : T?) {
    var inscope items <- [for (i in range(100)); i]
    var inscope data <- mem_archive_save(items)
    data |> resize(length(data) - 4)
    var stream = new UnsizedStream(data)
    var inscope loaded : array<int>
    t |> success(!load_from(stream, loaded))
    t |> equal(length(loaded), 0)
    unsafe {
        delete stream
    }
}

enum private StreamSize {
    known
    unknown
}

class private CountingStream : UnsizedStream {
    remaining_calls : int
    stream_size : StreamSize
    def CountingStream(data : array<uint8>; size : StreamSize) {
        super(data)
        stream_size = size
    }
    def override remaining : int {
        remaining_calls++
        return stream_size == StreamSize.known ? inner->remaining() : Serializer`remaining(self)
    }
}

def private passes_of_load(t : T?; data : array<uint8>; size : StreamSize;
                           var value : auto(TT)&) : int {
    var stream = new CountingStream(data, size)
    t |> success(load_from(stream, value))
    // the length check makes one call, each pass makes one
    let passes = stream.remaining_calls - 1
    unsafe {
        delete stream
    }
    return passes
}

[test(description = "an array of elements that write no bytes loads in a few passes, not in one pass for each element, also before more data")]
def test_elements_without_bytes_load_in_few_passes(t : T?) {
    var links : array<LinkOnly>
    links |> resize(2000)
    var inscope data <- mem_archive_save(links)
    var loaded : array<LinkOnly>
    let passes = passes_of_load(t, data, StreamSize.known, loaded)
    t |> equal(length(loaded), 2000)
    t |> success(passes < 64, "{passes} passes")
    var pair : tuple<list : array<LinkOnly>; last : int>
    pair.list |> resize(2000)
    pair.last = 7
    var inscope pair_data <- mem_archive_save(pair)
    var loaded_pair : tuple<list : array<LinkOnly>; last : int>
    let pair_passes = passes_of_load(t, pair_data, StreamSize.known, loaded_pair)
    t |> equal(length(loaded_pair.list), 2000)
    t |> equal(loaded_pair.last, 7)
    t |> success(pair_passes < 64, "{pair_passes} passes before more data")
}

[test(description = "elements worth 32 passes of 64 KB load in no fewer passes: with bytes from a stream that knows its size, in fewer than 20 allocations, and without bytes from a stream that does not")]
def test_load_passes_stay_within_64_kb(t : T?) {
    let min_passes = 32
    var pods : array<RawPod>
    pods |> resize(min_passes * (65536 / typeinfo sizeof(type<RawPod>)))
    var inscope pod_data <- mem_archive_save(pods)
    var loaded_pods : array<RawPod>
    let before = heap_allocation_count()
    let pod_passes = passes_of_load(t, pod_data, StreamSize.known, loaded_pods)
    let allocations = heap_allocation_count() - before
    t |> success(pod_passes >= min_passes, "{pod_passes} passes of elements with bytes")
    t |> success(allocations < 20ul, "{allocations} allocations")
    var links : array<LinkOnly>
    links |> resize(min_passes * (65536 / typeinfo sizeof(type<LinkOnly>)))
    var inscope link_data <- mem_archive_save(links)
    var loaded_links : array<LinkOnly>
    let link_passes = passes_of_load(t, link_data, StreamSize.unknown, loaded_links)
    t |> success(link_passes >= min_passes,
        "{link_passes} passes from a stream of unknown size")
}
