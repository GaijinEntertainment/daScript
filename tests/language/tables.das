options gen2
options no_unused_function_arguments = false
require dastest/testing_boost public
require UnitTest
require daslib/fuzzer
require daslib/faker
require _string_clone_init_helper

let {
    TA_TOTAL = 100
}

struct TaTestStruct {
    test : string
}

struct TaTableContainer {
    t : table<string; TaTestStruct>
}

def ta_check(var tc : TaTableContainer; deletedEntries : array<int>) {
    for (i in range(1, TA_TOTAL)) {
        var deleted : bool
        for (x in deletedEntries) {
            if (x == i) {
                deleted = true
                break
            }
        }
        if (deleted) {
            continue
        }
        let n = "name_{i}"
        if (tc.t |> get_value(n).test != n) {
            return false
        }
    }
    return true
}

[sideeffects]
def ta_test_find(t : T?) {
    let const_tab <- { "one" => 1, "two" => 2 }
    get(const_tab, "one") $(num) {
        t |> equal(num, 1)
    }
    t |> equal(const_tab?["one"] ?? 100500, 1)
    var tab <- { "one" => 1, "two" => 2 }
    get(tab, "one") $(var num) {
        num = 3
    }
    t |> equal(tab?["one"] ?? 100500, 3)
    get(tab, "one") $(var num) {
        t |> equal(num, 3)
        num = 4
    }
    t |> equal(tab?["one"] ?? 100500, 4)
    get(tab, "one") $(var num) {
        t |> equal(num, 4)
        num = 5
    }
    t |> equal(tab?["one"] ?? 100500, 5)
    unsafe {
        var dummy = 0
        tab?["one"] ?? dummy = 1
        t |> equal(tab?["one"] ?? 100500, 1)
        t |> equal(dummy, 0)
    }
}

[sideeffects]
def ta_test_erase_collision(t : T?) {
    var tc : TaTableContainer
    var names <- [for (i in range(1, TA_TOTAL)); "name_{i}"]
    for (n in names) {
        tc.t |> emplace(n, TaTestStruct(test = n))
    }
    var deletedEntries : array<int>
    deletedEntries |> reserve(TA_TOTAL)
    verify(ta_check(tc, deletedEntries))
    for (i in range(1, TA_TOTAL)) {
        let x = "name_{i}"
        push(deletedEntries, i)
        erase(tc.t, x)
        verify(ta_check(tc, deletedEntries))
    }
    t |> success(true)
}

[sideeffects]
def ta_test_lock_panic(t : T?) {
    var tab <- { "one" => 1, "two" => 2 }
    var failed = false
    try {
        get(tab, "one") $(_lv) {
            tab |> insert("three", 3)
        }
    } recover {
        failed = true
    }
    t |> success(failed)
    t |> success(!key_exists(tab, "three"))
    failed = false
    try {
        get(tab, "three") $(_lv) {
            erase(tab, "three")
        }
    } recover {
        failed = true
    }
    t |> success(!failed)
}

[sideeffects]
def ta_test_insert_default(t : T?) {
    var td : table<string; int>
    td |> insert_default("one", 1)
    t |> equal(td?["one"] ?? 100500, 1)
    td |> insert_default("one", 2) // no effect
    t |> equal(td?["one"] ?? 100500, 1)
    t |> success(!key_exists(td, "zero"))
    td |> insert_default("zero")
    t |> equal(td?["zero"] ?? 100500, 0)

    var tmap : table<int; array<int>>
    tmap |> emplace(1, [1])
    tmap |> emplace(2, [2, 2])
    tmap |> emplace_default(1) // no effect
    tmap |> emplace_default(2) // no effect
    tmap |> emplace_default(0)
    tmap |> emplace_default(3)
    verify(length(tmap) == 4)
    for (i in range(0, 4)) {
        let found = get(tmap, i) $(val) {
            if (i == 0 || i == 3) {
                assert(empty(val))
            } elif (i == 1) {
                assert(length(val) == 1 && val[0] == 1)
            } elif (i == 2) {
                assert(length(val) == 2 && val[0] == 2 && val[1] == 2)
            }
        }
        verify(found)
    }
    t |> success(true)
}

[sideeffects]
def ta_test_get_with_default(t : T?) {
    var tab <- { 1 => "1", 2 => "2", 3 => "3" }
    get_with_default(tab, 2) $(val) {
        verify(val == "2")
    }
    get_with_default(tab, 1) $(val) {
        verify(val == "1")
        val += " modified"
    }
    t |> equal(tab?[1] ?? "", "1 modified")
    // add new entry with default value
    get_with_default(tab, 4) $(val) {
        verify(val == "")
        val += "four"
    }
    t |> equal(tab?[4] ?? "", "four")
    modify(tab, 2) <| $(val) => val + " modified"
    t |> equal(tab?[2] ?? "", "2 modified")
    modify(tab, 4) <| $(val) => "'{val}'"
    t |> equal(tab?[4] ?? "", "'four'")
    // modify non-existing entry, add it with default value
    modify(tab, 5) <| $(val) => "{val}five"
    t |> equal(tab?[5] ?? "", "five")
}

[test(description = "table find, get, insert, erase, key_exists, insert_default, emplace_default and get_with_default behave, an erase survives a hash collision, and modifying a locked table panics")]
def test_table_operations(t : T?) {  // nolint:STYLE038 - flat list of independent test arms
    t |> run("table find and get") @(t : T?) {
        ta_test_find(t)
    }
    t |> run("table insert delete verify") @(t : T?) {
        var tab : table<string; int>
        let total : int = 32
        verify(!erase(tab, "0"))
        var i = 0
        while (i != total) {
            tab |> insert(string(i), i)
            i++
        }
        t |> equal(length(tab), total)
        i = 0
        while (i != total) {
            verify(tab |> get_value(string(i)) == i)
            i++
        }
        t |> equal(length(tab), total)
        var del = 0
        i = 0
        while (i < total) {
            verify(erase(tab, string(i)))
            verify(!erase(tab, string(i)))
            del ++
            i += 7
        }
        t |> equal(length(tab), total - del)
        i = 0
        while (i < total) {
            let found = get(tab, string(i)) $(pValue) {
                assert(pValue == i)
            }
            assert(!found == (i % 7 == 0))
            i ++
        }
        {
            var j = 0
            var k = 0
            i = 0
            while (i < total) {
                get(tab, string(i)) $(pVal) {
                    j += pVal
                }
                if (i % 7 != 0) {
                    k += i
                } else {
                    assert(i % 7 == 0)
                }
                i ++
            }
            t |> equal(j, k)
        }
        i = 0
        while (i < total) {
            tab |> insert(string(i), i)
            i += 7
        }
        t |> equal(length(tab), total)
        i = 0
        while (i != total) {
            verify(tab |> get_value(string(i)) == i)
            i++
        }
        t |> equal(length(tab), total)
        var cnt = 0
        for (ky, vl in keys(tab), values(tab)) {
            assert(ky == string(vl))
            cnt ++
        }
        t |> equal(cnt, total)
        verify(erase(tab, "1"))
        verify(!erase(tab, "-1"))
    }
    t |> run("table key_exists for various types") @(t : T?) {
        var tab_bool : table<bool; int>
        t |> success(!key_exists(tab_bool, false))
        t |> success(!key_exists(tab_bool, true))
        tab_bool |> insert(true, 0)
        t |> success(key_exists(tab_bool, true))
        tab_bool |> insert(false, -1)
        t |> success(key_exists(tab_bool, false))

        let tab_rng = {0 .. 5}
        t |> success(key_exists(tab_rng, 0 .. 5))

        var tab_int : table<int; int>
        t |> success(!key_exists(tab_int, -1))
        tab_int |> insert(-1, -1)
        t |> success(key_exists(tab_int, -1))
        erase(tab_int, -1)
        t |> success(!key_exists(tab_int, -1))

        var tab_string : table<string; int>
        t |> success(!key_exists(tab_string, "---"))
        tab_string |> insert("---", -1)
        t |> success(key_exists(tab_string, "---"))
        erase(tab_string, "---")
        t |> success(!key_exists(tab_string, "---"))
        t |> success(!key_exists(tab_string, " "))
        tab_string |> insert(" ", -1)
        t |> success(key_exists(tab_string, " "))
        erase(tab_string, " ")
        t |> success(!key_exists(tab_string, " "))
        tab_string |> insert("", -2)
        t |> success(key_exists(tab_string, ""))
        verify(tab_string |> get_value("") == -2)
        erase(tab_string, "")
        t |> success(!key_exists(tab_string, ""))
    }
    t |> run("table erase collision") @(t : T?) {
        ta_test_erase_collision(t)
    }
    t |> run("table lock panic") @(t : T?) {
        ta_test_lock_panic(t)
    }
    t |> run("table insert_default and emplace_default") @(t : T?) {
        ta_test_insert_default(t)
    }
    t |> run("table get_with_default and modify") @(t : T?) {
        ta_test_get_with_default(t)
    }
}

struct Pt {
    x : int
    y : int
}

[test(description = "each_kv visits every key-value pair of int, string and struct-valued tables, nothing for an empty one, agrees with zipped keys and values, and yields copies")]
def test_each_kv(t : T?) {
    t |> run("int keys, int values") @(t : T?) {
        let tab <- {for (i in range(10)); i => i * 10}
        var n = 0
        var ksum = 0
        var vsum = 0
        for (kv in each_kv(tab)) {
            n++
            ksum += kv.key
            vsum += kv.value
        }
        t |> equal(n, 10)
        t |> equal(ksum, 45)
        t |> equal(vsum, 450)
    }
    t |> run("string keys, float values") @(t : T?) {
        let tab <- {"a" => 1.5, "b" => 2.5}
        var s = 0.0
        for (kv in each_kv(tab)) {
            s += kv.value
        }
        t |> equal(s, 4.0)
    }
    t |> run("struct values") @(t : T?) {
        let tab <- {1 => Pt(x = 10, y = 20), 2 => Pt(x = 30, y = 40)}
        var xs = 0
        var ys = 0
        for (kv in each_kv(tab)) {
            xs += kv.value.x
            ys += kv.value.y
        }
        t |> equal(xs, 40)
        t |> equal(ys, 60)
    }
    t |> run("empty table yields nothing") @(t : T?) {
        let tab : table<int; int>
        var n = 0
        for (_kv in each_kv(tab)) {
            n++
        }
        t |> equal(n, 0)
    }
    t |> run("agrees with zipped keys/values") @(t : T?) {
        var tab <- {1 => "one", 2 => "two", 3 => "three"}
        let roundTrip <- {for (kv in each_kv(tab)); kv.key => kv.value}
        t |> equal(length(roundTrip), length(tab))
        for (k, v in keys(tab), values(tab)) {
            t |> success(key_exists(roundTrip, k))
            t |> equal(roundTrip?[k] ?? "", v)
        }
    }
    t |> run("element is a copy - table unchanged") @(t : T?) {
        var tab : table<int; Pt>
        tab |> insert(1, Pt(x = 10, y = 20))
        for (kv in each_kv(tab)) {
            var local = kv
            local.value.x = 999
        }
        t |> equal((tab?[1] ?? Pt()).x, 10)
    }
}

[test(description = "get_key on a value of an int-keyed table returns the key that value is stored under")]
def test_get_key_int_float(t : T?) {
    t |> run("basic int->float table") @(t : T?) {
        var tab <- {10 => 1.0, 20 => 2.0, 30 => 3.0}
        var sum_keys = 0
        var sum_vals = 0.0
        for (v in values(tab)) {
            let k = get_key(tab, v)
            sum_keys += k
            sum_vals += v
        }
        t |> equal(sum_keys, 60)
        t |> equal(sum_vals, 6.0)
    }
}

[test(description = "get_key on a value of a string-keyed table returns that value's string key")]
def test_get_key_string_int(t : T?) {
    t |> run("string->int table") @(t : T?) {
        var tab <- {"alpha" => 1, "beta" => 2}
        var found : table<string; int>
        for (v in values(tab)) {
            let k = get_key(tab, v)
            found[k] = v
        }
        t |> equal(found["alpha"], 1)
        t |> equal(found["beta"], 2)
    }
}

[test(description = "get_key works on a table passed as a const parameter")]
def test_get_key_const_table(t : T?) {
    t |> run("const table parameter") @(t : T?) {
        var tab : table<int; int>
        tab[100] = 42
        check_const(t, tab)
    }
}

def check_const(t : T?; tab : table<int; int>) {
    for (v in values(tab)) {
        let k = get_key(tab, v)
        t |> equal(k, 100)
        t |> equal(v, 42)
    }
}

[test(description = "get_key returns the right key for every surviving value after erases leave tombstones")]
def test_get_key_after_erase(t : T?) {
    t |> run("tombstones after erase") @(t : T?) {
        var tab <- {for (i in range(10)); i => i * 10}
        tab |> erase(3)
        tab |> erase(5)
        tab |> erase(7)
        var count = 0
        for (v in values(tab)) {
            let k = get_key(tab, v)
            t |> equal(v, k * 10)
            count++
        }
        t |> equal(count, 7)
    }
}

[test(description = "iterating an empty table's values with get_key runs zero times")]
def test_get_key_empty_table(t : T?) {
    t |> run("empty table iterates zero times") @(t : T?) {
        var tab : table<int; int>
        var count = 0
        for (v in values(tab)) {
            let _ = get_key(tab, v)
            count++
        }
        t |> equal(count, 0)
    }
}

[test(description = "get_key on a one-entry table returns its only key")]
def test_get_key_single_entry(t : T?) {
    t |> run("single entry") @(t : T?) {
        var tab : table<int; string>
        tab[42] = "hello"
        for (v in values(tab)) {
            let k = get_key(tab, v)
            t |> equal(k, 42)
            t |> equal(v, "hello")
        }
    }
}

// vector-, range- and handled-keyed tables past their first grow (8
// slots): a second hash definition for a key type shows up exactly
// here - the rehash re-buckets with it and lookups miss. A builtin
// key hashes as itself, a handled key as its workhorse; Point3 (12
// bytes, workhorse vec4f) is the handled type whose raw bytes and
// workhorse differ
let N = 40

[test(description = "a table keyed by int2 keeps every key findable, erasable and countable across its grows")]
def test_int2_keys(t : T?) {
    var tab : table<int2; string>   // nolint:STYLE027 - one insert at a time is the point: the table must grow and rehash
    for (i in range(N)) {
        tab[int2(i, i * 7)] = "v{i}"
    }
    t |> equal(N, length(tab))
    for (i in range(N)) {
        t |> equal("v{i}", tab?[int2(i, i * 7)] ?? "", "int2 key {i} after the grows")
        t |> success(key_exists(tab, int2(i, i * 7)), "key_exists on int2 key {i}")
    }
    for (h in range(N / 2)) {
        let i = h * 2
        t |> success(tab |> erase(int2(i, i * 7)), "erase of int2 key {i}")
    }
    t |> equal(N / 2, length(tab))
    for (h in range(N / 2)) {
        let i = h * 2 + 1
        t |> equal("v{i}", tab?[int2(i, i * 7)] ?? "", "odd int2 key {i} survives the erases")
    }
}

[test(description = "a table keyed by float3 finds every key across its grows")]
def test_float3_keys(t : T?) {
    var tab : table<float3; int>   // nolint:STYLE027 - one insert at a time is the point: the table must grow and rehash
    for (i in range(N)) {
        tab[float3(float(i), 0.5, -1.0)] = i
    }
    t |> equal(N, length(tab))
    for (i in range(N)) {
        t |> equal(i, tab?[float3(float(i), 0.5, -1.0)] ?? -1, "float3 key {i} after the grows")
    }
}

[test(description = "tables keyed by uint2 and by range find every key across their grows")]
def test_uint2_and_range_keys(t : T?) {
    var tab2 : table<uint2; int>
    var tabr : table<range; int>
    for (i in range(N)) {
        tab2[uint2(uint(i), 3u)] = i
        tabr[range(i, i + 10)] = i
    }
    t |> equal(N, length(tab2))
    t |> equal(N, length(tabr))
    for (i in range(N)) {
        t |> equal(i, tab2?[uint2(uint(i), 3u)] ?? -1, "uint2 key {i} after the grows")
        t |> equal(i, tabr?[range(i, i + 10)] ?? -1, "range key {i} after the grows")
    }
}

[test(description = "tables keyed by handled value types (EntityId, Point3) find every key across their grows")]
def test_handled_keys(t : T?) {
    var ids : table<EntityId; int>
    var pts : table<Point3; int>
    for (i in range(N)) {
        ids[EntityId(i + 100)] = i
        pts[Point3(float(i), 2.0, 3.0)] = i
    }
    t |> equal(N, length(ids))
    t |> equal(N, length(pts))
    for (i in range(N)) {
        t |> equal(i, ids?[EntityId(i + 100)] ?? -1, "EntityId key {i} after the grows")
        t |> equal(i, pts?[Point3(float(i), 2.0, 3.0)] ?? -1, "Point3 key {i} after the grows")
    }
}

[test(description = "a table keyed by int4 finds every key across its grows")]
def test_int4_keys(t : T?) {
    var tab : table<int4; int>   // nolint:STYLE027 - one insert at a time is the point: the table must grow and rehash
    for (i in range(N)) {
        tab[int4(i, 1, 2, 3)] = i
    }
    t |> equal(N, length(tab))
    for (i in range(N)) {
        t |> equal(i, tab?[int4(i, 1, 2, 3)] ?? -1, "int4 key {i} after the grows")
    }
}

// an integer key's bytes are not a float: int2 components in
// [-8388607, -1] spell NaNs, which a float compare never matches, and
// small-magnitude bytes spell denormals an FTZ/DAZ host reads as zero
[test(description = "integer vector keys compare by bits, not as floats: NaN-patterned keys stay findable and erasable, and the +0.0 and -0.0 patterns stay two keys")]
def test_key_bit_patterns(t : T?) {
    var neg : table<int2; int>   // nolint:STYLE027 - one insert at a time is the point: the table must grow and rehash
    for (i in range(N)) {
        neg[int2(-i - 1, -i * 7 - 1)] = i
    }
    t |> equal(N, length(neg))
    for (i in range(N)) {
        t |> equal(i, neg?[int2(-i - 1, -i * 7 - 1)] ?? -1, "negative int2 key {i} after the grows")
        t |> success(key_exists(neg, int2(-i - 1, -i * 7 - 1)),
                     "key_exists on negative int2 key {i}")
    }
    for (i in range(N)) {
        t |> success(neg |> erase(int2(-i - 1, -i * 7 - 1)), "erase of negative int2 key {i}")
    }
    t |> equal(0, length(neg))

    var r : table<range; int>   // nolint:STYLE027 - one insert at a time is the point: the table must grow and rehash
    for (i in range(N)) {
        r[range(-i - 1, i + 1)] = i
    }
    t |> equal(N, length(r))
    for (i in range(N)) {
        t |> equal(i, r?[range(-i - 1, i + 1)] ?? -1, "negative range key {i} after the grows")
    }

    var u : table<uint4; int>   // nolint:STYLE027 - one insert at a time is the point: the table must grow and rehash
    for (i in range(N)) {
        u[uint4(0xFFFFFF00u + uint(i), 1u, 2u, 3u)] = i
    }
    t |> equal(N, length(u))
    for (i in range(N)) {
        t |> equal(i, u?[uint4(0xFFFFFF00u + uint(i), 1u, 2u, 3u)] ?? -1, "NaN-patterned uint4 key {i}")
    }

    // 0 and the sign bit alone spell +0.0 and -0.0, which a float compare
    // ties; they stay two keys
    var z : table<int2; int>   // nolint:STYLE031 - two statements, because the pair is the point
    z[int2(0, 0)] = 1
    z[int2(1 << 31, 0)] = 2
    t |> equal(2, length(z))
    t |> equal(1, z?[int2(0, 0)] ?? -1, "the +0.0-patterned key")
    t |> equal(2, z?[int2(1 << 31, 0)] ?? -1, "the -0.0-patterned key")
}

[test(description = "iterating the keys of int4- and float4-keyed tables with bool values yields every key intact")]
def test_vector_keys_iterate_past_bool_values(t : T?) {
    t |> run("int4 keys, bool values") @(t : T?) {
        let tab := {int4(1, 2, 3, 4) => true, int4(5, 6, 7, 8) => false}
        var sum = int4(0)
        for (k in keys(tab)) {
            sum += k
        }
        t |> equal(sum, int4(6, 8, 10, 12))
    }
    t |> run("float4 keys, bool values") @(t : T?) {
        let tab := {float4(1.0) => true}
        var n = 0
        for (k in keys(tab)) {
            t |> equal(k, float4(1.0))
            n++
        }
        t |> equal(n, 1)
    }
}

[test(description = "a table and a set keyed by a handled value type (EntityId) insert, erase, get, key_exists, index and iterate by value")]
def test_value_table_key(t : T?) {
    var tab : table<EntityId; string>  // nolint:STYLE031 - insert with value keys is under test
    tab |> insert(EntityId(1), "hello")
    tab |> insert(EntityId(2), "world")
    tab |> insert(EntityId(3), "!")
    t |> equal(length(tab), 3)
    tab |> erase(EntityId(3))
    t |> equal(length(tab), 2)

    var found = tab |> get(EntityId(2)) $(val) {
        t |> equal(val, "world")
    }
    t |> success(found)

    found = tab |> get(EntityId(1)) $(val) {
        t |> equal(val, "hello")
    }
    t |> success(found)

    t |> success(tab |> key_exists(EntityId(1)))
    t |> success(!(tab |> key_exists(EntityId(3))))

    let val = tab ?[EntityId(1)] ?? "goodbye"
    t |> equal(val, "hello")
    let ptab = unsafe(addr(tab))
    let q = ptab ?[EntityId(2)] ?? "goodbye"
    t |> equal(q, "world")

    var count = 0
    for (k, v in keys(tab), values(tab)) {
        if (int(k) == 1) {
            t |> equal(v, "hello")
        }
        if (int(k) == 2) {
            t |> equal(v, "world")
        }
        count ++
    }
    t |> equal(count, 2)

    var set : table<EntityId>  // nolint:STYLE031 - set insert with value keys is under test
    set |> insert(EntityId(1))
    set |> insert(EntityId(2))
    set |> insert(EntityId(3))
    t |> equal(length(set), 3)
    t |> success(set |> key_exists(EntityId(3)))
    t |> success(!(set |> key_exists(EntityId(4))))
}

// a value type whose workhorse is vec4f: das compares the workhorse,
// so the C++ type needs no operator ==
[test(description = "a table keyed by a vec4f-workhorse value type inserts, finds and erases keys by their workhorse")]
def test_wide_value_table_key(t : T?) {
    let a = unsafe(reinterpret<BigEntityId>(int4(1, 2, 3, 4)))
    let b = unsafe(reinterpret<BigEntityId>(int4(9, 8, 7, 6)))
    var tab : table<BigEntityId; string>  // nolint:STYLE031 - insert with value keys is under test
    tab |> insert(a, "alpha")
    tab |> insert(b, "beta")
    t |> equal(length(tab), 2)
    t |> success(tab |> key_exists(a))
    t |> success(tab |> key_exists(b))
    t |> success(!(tab |> key_exists(BigEntityId())))
    let va = tab ?[a] ?? "none"
    t |> equal(va, "alpha")
    let vb = tab ?[b] ?? "none"
    t |> equal(vb, "beta")
    tab |> erase(a)
    t |> equal(length(tab), 1)
    t |> success(!(tab |> key_exists(a)))
}

var g_tab : table<EntityId; int>
var g_vec : table<int2; int>
var g_pts : table<Point3; int>

let TCT_N = 40

// one table reached by both tiers in one program: [no_aot] keeps the
// write interpreted inside the AOT binary, while the read is AOT; the
// index is written here directly, not through a daslib generic, so
// the hashing happens in this function. A value type is hashed by its
// workhorse in every tier; a builtin vector key the other direction
// (the interpreter hashes the int2 itself)
[no_aot, no_jit]
def write_interpreted {
    g_tab[EntityId(7)] = 42
    for (i in range(TCT_N)) {
        g_vec[int2(i, i * 7)] = i
        g_pts[Point3(float(i), 2.0, 3.0)] = i
    }
}

def read_aot : int => g_tab ?[EntityId(7)] ?? -1

def read_aot_misses : int {
    var misses = 0
    for (i in range(TCT_N)) {
        misses += (g_vec ?[int2(i, i * 7)] ?? -1) != i ? 1 : 0
        misses += (g_pts ?[Point3(float(i), 2.0, 3.0)] ?? -1) != i ? 1 : 0
    }
    return misses
}

[test(description = "keys an interpreted function writes into a table are found by an AOT function reading it, for value-type, int2 and Point3 keys")]
def test_cross_tier_table_hash(t : T?) {
    write_interpreted()
    t |> equal(length(g_tab), 1)
    t |> equal(read_aot(), 42)
    t |> equal(length(g_vec), TCT_N)
    t |> equal(length(g_pts), TCT_N)
    t |> equal(read_aot_misses(), 0,
               "every int2 and Point3 key the interpreter wrote is found from AOT")
}

enum private KeyLevel : uint8 {
    low
    high = 100
}

enum private KeyMode : int16 {
    off = 200
    on = 300
}

bitfield private KeyFlags8 : uint8 {
    a
    b
}

bitfield private KeyFlags16 : uint16 {
    a
    b
}

bitfield private KeyFlags64 : uint64 {
    a
    b
}

struct private IntegerKeyed {
    levels : table<KeyLevel; int>
    modes : table<KeyMode; int>
    flags8 : table<KeyFlags8; int>
    flags16 : table<KeyFlags16; int>
    flags64 : table<KeyFlags64; int>
}

[no_aot, no_jit]
def private fill_interpreted(var tables : IntegerKeyed) {
    tables.levels |> insert(KeyLevel.high, 1)
    tables.modes |> insert(KeyMode.on, 2)
    tables.flags8 |> insert(KeyFlags8.b, 3)
    tables.flags16 |> insert(KeyFlags16.b, 4)
    tables.flags64 |> insert(KeyFlags64.b, 5)
}

def private read_integer_keyed(tables : IntegerKeyed) : int[5] {
    return fixed_array(
        tables.levels?[KeyLevel.high] ?? 0,
        tables.modes?[KeyMode.on] ?? 0,
        tables.flags8?[KeyFlags8.b] ?? 0,
        tables.flags16?[KeyFlags16.b] ?? 0,
        tables.flags64?[KeyFlags64.b] ?? 0
    )
}

[test(description = "an enumeration or bitfield key written by an interpreted function is found by the other tiers, and after a reserve")]
def test_enumeration_and_bitfield_keys(t : T?) {
    var tables : IntegerKeyed
    fill_interpreted(tables)
    for (value, expected in read_integer_keyed(tables), range(1, 6)) {
        t |> equal(value, expected)
    }
    tables.levels |> reserve(64)
    tables.modes |> reserve(64)
    tables.flags8 |> reserve(64)
    tables.flags16 |> reserve(64)
    tables.flags64 |> reserve(64)
    for (value, expected in read_integer_keyed(tables), range(1, 6)) {
        t |> equal(value, expected)
    }
}

enum private SignedKey8 : int8 {
    low = -5
    high = 5
}

enum private SignedKey16 : int16 {
    low = -300
    high = 300
}

enum private TopBitKey8 : uint8 {
    low
    high = 200
}

enum private TopBitKey16 : uint16 {
    low
    high = 60000
}

bitfield private Bits8 : uint8 {
    a
    b
}

bitfield private Bits16 : uint16 {
    a
    b
}

var private wider_than_a_small_key = 0x1fff5

def private small_key_round_trip(t : T?; name : string; key) {
    var tab : table<typedecl(key); int>
    tab |> insert(key, 1)
    t |> equal(tab?[key] ?? 0, 1, "{name}: found after the insert")
    tab[key] = 2
    t |> equal(length(tab), 1, "{name}: a second write finds the same slot")
    tab |> reserve(64)
    t |> equal(tab?[key] ?? 0, 2, "{name}: found after a reserve")
    tab |> erase(key)
    t |> equal(length(tab), 0, "{name}: erased")
}

[test(description = "an 8 or 16-bit key with its top bit set, a number or an enumeration value, is found, survives a reserve and is erased")]
def test_small_keys_with_the_top_bit_set(t : T?) {
    small_key_round_trip(t, "int8", int8(-5))
    small_key_round_trip(t, "int16", int16(-300))
    small_key_round_trip(t, "uint8", 200u8)
    small_key_round_trip(t, "uint16", uint16(60000))
    small_key_round_trip(t, "int8 enumeration", SignedKey8.low)
    small_key_round_trip(t, "int16 enumeration", SignedKey16.low)
    small_key_round_trip(t, "uint8 enumeration", TopBitKey8.high)
    small_key_round_trip(t, "uint16 enumeration", TopBitKey16.high)
}

[test(description = "an 8 or 16-bit unsigned or bitfield key cut from a wider number at run time is found, survives a reserve and is erased")]
def test_small_keys_cut_from_a_wider_number(t : T?) {
    small_key_round_trip(t, "uint8", uint8(wider_than_a_small_key))
    small_key_round_trip(t, "uint16", uint16(wider_than_a_small_key))
    small_key_round_trip(t, "8-bit bitfield", Bits8(uint8(wider_than_a_small_key)))
    small_key_round_trip(t, "16-bit bitfield", Bits16(uint16(wider_than_a_small_key)))
}

// tables and sets are unordered; contents are compared sorted
def sorted_keys(tab : table<int>) : array<int> {
    var got <- [for (k in keys(tab)); k]
    sort(got)
    return <- got
}

def check(t : T?; tab : table<int>; expected : array<int>) {
    var got <- sorted_keys(tab)
    t |> equal(length(got), length(expected))
    if (length(got) == length(expected)) {
        for (a, b in got, expected) {
            t |> equal(a, b)
        }
    }
    delete got
}

[test(description = "a set table inserts, erases, clones, and builds from a literal or to_table with exactly the expected members")]
def test_set_table(t : T?) {
    t |> run("insert and iterate") @(t : T?) {
        var tab : table<int>
        t |> equal(length(tab), 0)
        for (i in 3..6) {
            tab |> insert(i)
        }
        check(t, tab, [3, 4, 5])
    }
    t |> run("erase and iterate") @(t : T?) {
        var tab : table<int>
        for (i in 3..6) {
            tab |> insert(i)
        }
        tab |> erase(4)
        check(t, tab, [3, 5])
    }
    t |> run("clone set") @(t : T?) {
        var tab : table<int>
        for (i in 3..6) {
            tab |> insert(i)
        }
        tab |> erase(4)
        let tc := tab
        check(t, tc, [3, 5])
        t |> success(tc |> key_exists(3))
        t |> success(!tc |> key_exists(4))
    }
    t |> run("literal and to_table") @(t : T?) {
        let ttt <- {1, 2, 3, 4}
        check(t, ttt, [1, 2, 3, 4])
        let qqq <- to_table(fixed_array<int>(1, 2, 3, 4))
        check(t, qqq, [1, 2, 3, 4])
    }
}

[test(description = "to_table over a fixed array of key-value tuples maps every key to its value")]
def test_to_table(t : T?) {
    t |> run("from fixed_array of tuples") @(t : T?) {
        let a = fixed_array((1, "one"), (2, "two"), (3, "three"))
        let b <- to_table(fixed_array((1, "one"), (2, "two"), (3, "three")))
        for (tup in a) {
            t |> equal(b?[tup._0] ?? "", tup._1)
        }
    }
}

def not_empty_hash(t : T?, val) {
    if (hash(val) == 0x1234567890abcdeful) {
        t.failure("Hash of value is empty:")
        debug(val)
    }
}
def empty_hash(t : T?, val) {
    if (hash(val) != 0x1234567890abcdeful) {
        t.failure("Hash of value is not empty:")
        debug(val)
    }
}

struct TVoid {
    a : void?
}

[test(description = "a void pointer hashes like a struct holding it, and not to the empty hash")]
def test_hash_void(t : T?) {
    var a : void?

    t.equal(hash(a), hash(TVoid()))
    t.not_empty_hash(a)
    t.not_empty_hash(TVoid())
}

struct TInt8 {
    a : int8
}

[test(description = "an int8 hashes like a struct holding it, and never to the empty hash, on fuzzed values")]
def test_hash_int8(t : T?) {
    var fake <- Faker()
    fuzz() $ {
        let a = fake |> random_int8()
        t.equal(hash(a), hash(TInt8(a = a)))
        t.not_empty_hash(a)
        t.not_empty_hash(TInt8(a = a))
    }
}

struct TUint8 {
    a : uint8
}

[test(description = "a uint8 hashes like a struct holding it, and never to the empty hash, on fuzzed values")]
def test_hash_uint8(t : T?) {
    var fake <- Faker()
    fuzz() $ {
        let a = fake |> random_uint8()
        t.equal(hash(a), hash(TUint8(a = a)))
        t.not_empty_hash(a)
        t.not_empty_hash(TUint8(a = a))
    }
}

struct TInt16 {
    a : int16
}

struct TInt8_8 {
    a : int8
    b : int8
}

[test(description = "an int16 hashes like a struct holding it, and never to the empty hash, on fuzzed values")]
def test_hash_int16(t : T?) {
    var fake <- Faker()
    fuzz() $ {
        let a = fake |> random_int16()
        t.equal(hash(a), hash(TInt16(a = a)))
        t.not_empty_hash(a)
        t.not_empty_hash(TInt16(a = a))
    }
}

struct TUint16 {
    a : uint16
}

[test(description = "a uint16 hashes like a struct holding it, and never to the empty hash, on fuzzed values")]
def test_hash_uint16(t : T?) {
    var fake <- Faker()
    fuzz() $ {
        let a = fake |> random_uint16()
        t.equal(hash(a), hash(TUint16(a = a)))
        t.not_empty_hash(a)
        t.not_empty_hash(TUint16(a = a))
    }
}

struct TFunction {
    a : function<void>
}

[export] def nada() {} [test(description = "a null function pointer hashes to the empty hash and a real one does not, alone or inside a struct")]
def test_hash_function(t : T?) {
    let a : function<void>
    t.equal(hash(a), hash(TFunction(a = a)))
    t.empty_hash(a)
    t.empty_hash(TFunction(a = a))

    let b = @@nada
    t.equal(hash(b), hash(TFunction(a = b)))
    t.not_empty_hash(b)
    t.not_empty_hash(TFunction(a = b))
}

enum TEnumValue {
    A, B, C
}

struct TEnum {
    a : TEnumValue
}

[test(description = "an enum value hashes like a struct holding it, and never to the empty hash, on fuzzed values")]
def test_hash_enum(t : T?) {
    var fake <- Faker()
    fuzz() $ {
        let a = fake |> any_enum(TEnumValue.A)
        t.equal(hash(a), hash(TEnum(a = a)))
        t.not_empty_hash(a)
        t.not_empty_hash(TEnum(a = a))
    }
}

struct LookupMember {
    linked : bool
    root : string
}

struct LookupCtx {
    members : table<string; LookupMember>
}

def lookup_root_of(var ctx : LookupCtx; k : string) : string {
    if (ctx.members[k].linked) {
        return ctx.members[k].root
    }
    return k
}

def lookup_link(var ctx : LookupCtx; dst, src : string) {
    let root = lookup_root_of(ctx, src)
    ctx.members[dst].root = root
}

[test(description = "a ternary's condition and its arms may each look up one table, written out or produced by an inlined call")]
def test_ternary_table_lookups(t : T?) {
    var ctx : LookupCtx
    ctx.members["a"] = LookupMember(linked = true, root = "r")
    lookup_link(ctx, "b", "a")
    t |> equal(ctx.members["b"].root, "r", "the inlined callee's two lookups")
    let k = "a"
    let direct = ctx.members[k].linked ? ctx.members[k].root : k
    t |> equal(direct, "r", "condition and arm")
    let either = k == "a" ? ctx.members["a"].root : ctx.members["b"].root
    t |> equal(either, "r", "both arms")
}

def lookup_first_linked(var ctx : LookupCtx; a, b : string) : string {
    if (ctx.members[a].linked) {
        return ctx.members[a].root
    } elif (ctx.members[b].linked) {
        return ctx.members[b].root
    }
    return ""
}

[test(description = "an if and its elif conditions may each look up one table")]
def test_elif_table_lookups(t : T?) {
    var ctx : LookupCtx
    ctx.members["a"] = LookupMember(linked = false, root = "ra")
    ctx.members["b"] = LookupMember(linked = true, root = "rb")
    t |> equal(lookup_first_linked(ctx, "a", "b"), "rb")
}

def make_name_set(n : int) : table<string> {
    return <- {for (i in range(n)); "name{i}"}
}

def make_squares(n : int) : table<int; int> {
    return <- {for (i in range(n)); i => i * i}
}

def make_const_squares(n : int) : table<int; int> const {
    return <- {for (i in range(n)); i => i * i}
}

def same_table(var tab : table<int; int>) : table<int; int>& {
    unsafe {
        return tab
    }
}

[test(description = "a table made in the loop header - by a call, by a literal - stays alive for the whole loop over its keys, values or pairs while the body declares locals of its own")]
def test_loop_over_a_temporary_table(t : T?) {
    t |> run("keys of a returned table, the body allocates") @(t : T?) {
        var total = 0
        for (_ in range(20)) {
            for (k in keys(make_name_set(50))) {
                var inscope other : table<string>
                other |> insert(k + "x")
                total += length(k)
            }
        }
        t |> equal(total, 5800)
    }
    t |> run("values of a returned table, the body holds a local array") @(t : T?) {
        var total = 0
        for (v in values(make_squares(10))) {
            var pad : int[16]
            pad[0] = v
            total += pad[0]
        }
        t |> equal(total, 285)
    }
    t |> run("pairs of a returned table") @(t : T?) {
        var total = 0
        for (kv in each_kv(make_squares(10))) {
            var pad : int[16]
            pad[0] = kv.key
            total += kv.value - pad[0]
        }
        t |> equal(total, 240)
    }
    t |> run("two sources, each over its own returned table") @(t : T?) {
        var total = 0
        for (k, v in keys(make_squares(10)), values(make_squares(10))) {
            var pad : int[16]
            pad[0] = k
            total += v - pad[0]
        }
        t |> equal(total, 240)
    }
    t |> run("keys of a table literal") @(t : T?) {
        var total = 0
        for (k in keys({ "a" => 1, "bb" => 2, "ccc" => 3 })) {
            var pad : int[16]
            pad[0] = length(k)
            total += pad[0]
        }
        t |> equal(total, 6)
    }
}

[test(description = "a loop over a table the header receives by reference, as a const value or inside a generator sees every entry, and the table's owner keeps its contents")]
def test_loop_over_a_table_the_header_does_not_own(t : T?) {
    t |> run("a table returned by reference is not moved out of its owner") @(t : T?) {
        var held <- make_squares(10)
        var total = 0
        for (v in values(same_table(held))) {
            total += v
        }
        t |> equal(total, 285)
        t |> equal(length(held), 10)
    }
    t |> run("a const table returned by value is still a loop source") @(t : T?) {
        var count = 0
        for (_ in values(make_const_squares(10))) {
            count++
        }
        t |> equal(count, 10)
    }
    t |> run("inside a generator, in a loop that does not yield") @(t : T?) {
        var gen <- generator<int> {
            var inner = 0
            for (v in values(make_squares(4))) {
                var pad : int[16]
                pad[0] = v
                inner += pad[0]
            }
            yield inner
            return false
        }
        var total = 0
        for (v in gen) {
            total += v
        }
        t |> equal(total, 14)
    }
}

def ta_with_temp_key(text : string; blk : block<(key : string#) : void>) {
    //! Runs `blk` on a temporary string, then zeroes its bytes.
    var inscope bytes <- [for (c in text); uint8(c)]
    bytes |> push(0u8)
    unsafe {
        invoke(blk, reinterpret<string#>(addr(bytes[0])))
    }
    for (b in bytes) {
        b = 0u8
    }
}

def ta_length_at(tab : table<string; array<int>>; key : string) : int {
    var found = -1
    tab |> get(key) $(values) {
        found = length(values)
    }
    return found
}

[test(description = "a table stores its own copy of a temporary string key through every function that can add one, so each key is whole after the bytes it was read from are zeroed")]
def test_temp_string_key_is_copied_into_the_table(t : T?) {
    var ints : table<string; int>
    ta_with_temp_key("insert") $(key) {
        ints |> insert(key, 1)
    }
    ta_with_temp_key("insert_var") $(key) {
        var value = 1
        value++
        ints |> insert(key, value)
    }
    ta_with_temp_key("insert_default_value") $(key) {
        ints |> insert_default(key, 3)
    }
    ta_with_temp_key("insert_default") $(key) {
        ints |> insert_default(key)
    }
    ta_with_temp_key("get_with_default") $(key) {
        ints |> get_with_default(key) $(var slot) {
            slot = 5
        }
    }
    ta_with_temp_key("modify") $(key) {
        ints |> modify(key) $(slot) => slot + 6
    }
    ta_with_temp_key("get_value") $(key) {
        t |> equal(0, ints |> get_value(key))
    }
    t |> equal(1, ints?["insert"] ?? -1)
    t |> equal(2, ints?["insert_var"] ?? -1)
    t |> equal(3, ints?["insert_default_value"] ?? -1)
    t |> equal(0, ints?["insert_default"] ?? -1)
    t |> equal(5, ints?["get_with_default"] ?? -1)
    t |> equal(6, ints?["modify"] ?? -1)
    t |> equal(0, ints?["get_value"] ?? -1)
    t |> equal(7, length(ints))

    var arrays : table<string; array<int>>
    ta_with_temp_key("insert_clone") $(key) {
        var source <- [1, 2]
        arrays |> insert_clone(key, source)
    }
    ta_with_temp_key("insert_clone_const") $(key) {
        let source <- [3, 4, 5]
        arrays |> insert_clone(key, source)
    }
    ta_with_temp_key("emplace") $(key) {
        var source <- [6]
        arrays |> emplace(key, source)
    }
    ta_with_temp_key("emplace_default") $(key) {
        arrays |> emplace_default(key)
    }
    t |> equal(2, arrays |> ta_length_at("insert_clone"))
    t |> equal(3, arrays |> ta_length_at("insert_clone_const"))
    t |> equal(1, arrays |> ta_length_at("emplace"))
    t |> equal(0, arrays |> ta_length_at("emplace_default"))
    t |> equal(4, length(arrays))

    var names : table<string>
    ta_with_temp_key("set") $(key) {
        names |> insert(key)
    }
    t |> success(names |> key_exists("set"))
    t |> equal(1, length(names))
}

[test(description = "a table copies a temporary string key when its value is a smart pointer, and when insert_clone clones a temporary string as the value beside it")]
def test_temp_string_key_beside_a_smart_pointer_or_temp_value(t : T?) {
    var inscope objects : table<string; smart_ptr<TestObjectSmart>>
    ta_with_temp_key("emplace_smart") $(key) {
        var inscope object <- new TestObjectSmart
        objects |> emplace(key, object)
    }
    ta_with_temp_key("clone_value") $(key) {
        var inscope absent <- objects |> clone_value(key)
        t |> success(absent == null)
    }
    t |> success(objects |> key_exists("emplace_smart"))
    t |> success(objects |> key_exists("clone_value"))
    t |> equal(2, length(objects))

    var texts : table<string; string>
    ta_with_temp_key("key_and_value") $(key) {
        texts |> insert_clone(key, key)
    }
    t |> equal("key_and_value", texts?["key_and_value"] ?? "")
}

[test(description = "a temporary string key the table already holds is not copied again, a read by a temporary key copies nothing, and a key the table did not hold is copied once")]
def test_temp_string_key_is_copied_once(t : T?) {
    var ints : table<string; int>
    var names : table<string>
    ints |> insert("held", 1)
    names |> insert("held")
    var found, missed, erased = false
    var looked_up = 0
    let before = string_heap_bytes_allocated()
    ta_with_temp_key("held") $(key) {
        ints |> insert(key, 2)
        ints |> insert_default(key, 3)
        ints |> modify(key) $(slot) => slot + 1
        names |> insert(key)
        found = key_exists(ints, key)
        looked_up = ints?[key] ?? -1
    }
    ta_with_temp_key("absent") $(key) {
        missed = !key_exists(ints, key) && !key_exists(names, key)
        erased = erase(ints, key)
    }
    let after_held = string_heap_bytes_allocated()
    ta_with_temp_key("fresh") $(key) {
        ints |> insert(key, 9)
    }
    let after_fresh = string_heap_bytes_allocated()
    ta_with_temp_key("fresh") $(key) {
        ints |> insert(key, 10)
    }
    let after_again = string_heap_bytes_allocated()
    t |> equal(before, after_held, "a held key and a read allocate no string")
    t |> success(after_fresh > after_held, "a key the table did not hold is copied")
    t |> equal(after_fresh, after_again, "the key just added is held, so it is not copied twice")
    t |> success(found && missed && !erased)
    t |> equal(3, looked_up)
    t |> equal(10, ints?["fresh"] ?? -1)
    ta_with_temp_key("held") $(key) {
        erased = erase(ints, key)
    }
    t |> success(erased && !key_exists(ints, "held"))
}

struct TaSeeded {
    value : int = 7
}

[test(description = "get_value on a missing key runs the value type's field initializers for a temporary string key as it does for a permanent one")]
def test_temp_string_key_get_value_initializes_a_fresh_slot(t : T?) {
    var seeded : table<string; TaSeeded>
    let permanent = seeded |> get_value("permanent")
    var temporary, stored = -1
    ta_with_temp_key("temporary") $(key) {
        temporary = (seeded |> get_value(key)).value
    }
    seeded |> get("temporary") $(entry) {
        stored = entry.value
    }
    t |> equal(7, permanent.value)
    t |> equal(7, temporary)
    t |> equal(7, stored)
}

[test(description = "a temporary string key cannot be added to a table or a set locked by iteration: the insert panics and nothing is added")]
def test_temp_string_key_into_a_locked_table(t : T?) {
    var ints : table<string; int>
    var names : table<string>
    ints |> insert("held", 1)
    names |> insert("held")
    var map_refused, set_refused = false
    ta_with_temp_key("late") $(key) {
        try {
            for (_value in values(ints)) {
                ints |> insert(key, 2)
            }
        } recover {
            map_refused = true
        }
        try {
            for (_name in keys(names)) {
                names |> insert(key)
            }
        } recover {
            set_refused = true
        }
    }
    t |> success(map_refused && set_refused)
    t |> success(!key_exists(ints, "late") && !key_exists(names, "late"))
}

[test(description = "a float table keeps 0.0 and -0.0 as two keys and finds a NaN key at every size")]
def test_float_keys_compare_by_bits(t : T?) {
    var zero = 0.0 // nolint:LINT003
    let minus_zero = -zero
    let nan = zero / zero // nolint:LINT007
    for (count in [1, 7, 15, 31, 61, 125]) {
        for (seed in range(200)) {
            var inscope tab : table<float; int>
            tab |> insert(zero, 1)
            tab |> insert(nan, 2)
            tab |> insert(nan, 3)
            for (i in range(count)) {
                tab |> insert(float(seed * 131 + i * 7 + 1), i)
            }
            if (!HOST_FAST_MATH) { // fast math folds -0.0 to 0.0
                t |> success(!key_exists(tab, minus_zero), "-0.0 is another key")
            }
            t |> equal(tab?[nan] ?? 0, 3)
            t |> equal(length(tab), count + 2)
        }
    }
}

var g_entry_number = 7      // a variable, so no text below folds into a constant

struct EntryCopies {
    keys : array<string>
    values : array<string>
    pairs : array<tuple<key : string; value : string>>
    collected : array<string>
}

def copy_entries(tab : table<string; string>#) : EntryCopies {
    var copies : EntryCopies
    for (key, value in keys(tab), values(tab)) {
        let key_copy := key
        copies.keys |> push(key_copy)
        copies.values |> push_clone(value)
    }
    for (entry in each_kv(tab)) {
        copies.pairs |> push_clone(entry)
    }
    copies.collected <- to_array(unsafe(values(tab)))
    return <- copies
}

[test(description = "the keys and the values of a temporary table are temporary in a loop over keys, values and each_kv: :=, push_clone and to_array copy their strings")]
def test_entries_of_a_temporary_table(t : T?) {
    let key = "key {g_entry_number}"
    let value = "value {g_entry_number}"
    let tab <- { key => value }
    let copies <- copy_entries(unsafe(reinterpret<table<string; string>#>(tab)))
    let wanted = [key, value, key, value, value]
    let copied = [
        copies.keys[0],
        copies.values[0],
        copies.pairs[0].key,
        copies.pairs[0].value,
        copies.collected[0]
    ]
    let entry = ["a key", "a value", "the key of a pair", "the value of a pair", "to_array"]
    for (from, to, which in wanted, copied, entry) {
        t |> equal(to, from, which)
        t |> success(!same_string_storage(to, from), which)
    }
}

def add_numbers(tab : table<int; int>#; var into : table<int; int>) : array<int> {
    var seen : array<int>
    for (key, value in keys(tab), values(tab)) {
        into |> insert(key, value)
        seen |> push(key)
    }
    for (entry in each_kv(tab)) {
        seen |> push(entry.value)
    }
    return <- seen
}

def double_numbers(var tab : table<int; int>#) : array<int> {
    var seen : array<int>
    for (key, value in keys(tab), values(tab)) {
        value *= 2
        seen |> push_from([key, value])
    }
    return <- seen
}

[test(description = "the keys and the values of a temporary table of numbers are plain numbers: they are pushed, inserted, and collected by a comprehension")]
def test_numbers_of_a_temporary_table(t : T?) {
    var into : table<int; int>
    let tab <- { 3 => 4 }
    lock(tab) $(temporary) {
        let seen <- add_numbers(temporary, into)
        t |> equal(seen[0], 3)
        t |> equal(seen[1], 4)
        let numbers : array<int> <- [for (key in keys(temporary)); key]
        t |> equal(numbers[0], 3)
        let pairs : array<tuple<key : int; value : int>> <- [for (kv in each_kv(temporary)); kv]
        t |> equal(pairs[0].value, 4)
    }
    t |> equal(into?[3] ?? 0, 4)
    var writable <- { 5 => 6 }
    let doubled <- double_numbers(unsafe(reinterpret<table<int; int>#>(writable)))
    t |> equal(doubled[0], 5)
    t |> equal(doubled[1], 12)
    t |> equal(writable?[5] ?? 0, 12, "written through the value")
}

struct NamedRow {
    name : string
    cells : array<int>
}

def regular_length_of(lengths : table<string; int>; name : string) : int => lengths?[name] ?? -1
def regular_set_has(names : table<string>; name : string) : bool => key_exists(names, name)
def regular_cell_count(cells : table<string; array<int>>) : int {
    var count = 0
    for (row_cells in values(cells)) {
        count += length(row_cells)
    }
    return count
}

def regular_first_row_name(rows : table<int; NamedRow>) : string {
    for (row in values(rows)) {
        return row.name
    }
    return ""
}

def regular_paired_name(paired : table<int; tuple<string; int>>; count : int) : string {
    var name = ""
    paired |> get(count) $(pair) {
        name = pair._0
    }
    return name
}

def titles_to_keys(titles : table<string; string>#) : table<string; string> {
    return <- {for (key, title in keys(titles), values(titles)); title => key}
}

[test(description = "a table comprehension over a temporary array or table clones a temporary key or value into a regular table or set, a value that cannot be copied or sits in a nested tuple included, and the source keeps its elements")]
def test_regular_table_of_a_temporary_array(t : T?) {
    let names <- ["one {1}", "three {3}"]
    lock(names) $(temporary_names) {
        let lengths <- {for (name in temporary_names); name => length(name)}
        t |> equal(regular_length_of(lengths, "three 3"), 7)
        for (key in keys(lengths)) {
            t |> success(!same_string_storage(key, names[0]) && !same_string_storage(key, names[1]),
                "the key is copied")
        }
        let unique <- {for (name in temporary_names); name}
        t |> success(regular_set_has(unique, "one 1"))
        let longer <- {for (name in temporary_names); name => 1; where length(name) > 5}
        t |> equal(length(longer), 1)
        let paired <- {for (name in temporary_names); length(name) => (name, 2)}
        t |> equal(regular_paired_name(paired, 5), "one 1")
    }
    let rows <- [NamedRow(name = "row {1}", cells <- [1, 2, 3])]
    lock(rows) $(temporary_rows) {
        let cells <- {for (row in temporary_rows); row.name => row.cells}
        t |> equal(regular_cell_count(cells), 3)
        let by_count <- {for (row in temporary_rows); length(row.cells) => row}
        t |> equal(regular_first_row_name(by_count), "row 1")
    }
    t |> equal(length(rows[0].cells), 3, "the source keeps its cells")
    let titles <- { "key {1}" => "title {1}" }
    let by_title <- titles_to_keys(unsafe(reinterpret<table<string; string>#>(titles)))
    t |> equal(by_title?["title 1"] ?? "", "key 1")
    for (title, key in keys(by_title), values(by_title)) {
        for (from_key, from_title in keys(titles), values(titles)) {
            t |> success(!same_string_storage(title, from_title), "a value is copied into a key")
            t |> success(!same_string_storage(key, from_key), "a key is copied into a value")
        }
    }
}

def sum_implicit(tab : table<int; int> implicit) : int {
    var sum = 0
    for (key, value in keys(tab), values(tab)) {
        sum += key + value
    }
    for (entry in each_kv(tab)) {
        sum += entry.key * entry.value
    }
    return sum
}

struct Tally {
    count : int
}

typedef TallyEntry = tuple<key : string; value : Tally>

def operator =(var into : TallyEntry&; _from : TallyEntry | #) {
    into.key = "assigned"
}

[test(description = "each_kv yields the entries as the table holds them, for a temporary table too: an operator = of the pair does not run")]
def test_each_kv_runs_no_assignment_operator(t : T?) {
    let tallies <- { "one" => Tally(count = 4) }
    for (entry in each_kv(tallies)) {
        t |> equal(entry.key, "one")
    }
    lock(tallies) $(temporary) {
        for (entry in each_kv(temporary)) {
            t |> equal(entry.key, "one", "a temporary table")
            t |> equal(entry.value.count, 4)
        }
    }
}

def count_up(var tab : table<string; Tally>#) {
    for (value in values(tab)) {
        value.count++
    }
}

[test(description = "keys, values and each_kv take a table argument declared implicit, and values of a writable temporary table writes into the table")]
def test_entries_of_implicit_and_writable_tables(t : T?) {
    let tab <- { 3 => 4 }
    t |> equal(sum_implicit(tab), 19)
    lock(tab) $(temporary) {
        t |> equal(sum_implicit(temporary), 19, "a temporary table")
    }
    var tallies <- { "one" => Tally(count = 4) }
    count_up(unsafe(reinterpret<table<string; Tally>#>(tallies)))
    for (tally in values(tallies)) {
        t |> equal(tally.count, 5)
    }
}
