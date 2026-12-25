options gen2
require dastest/testing_boost public

require daslib/cuckoo_hash_table public
require daslib/flat_hash_table public

typedef FlatInts = $TFlatHashTable<int; int>
typedef CuckooInts = $TCuckooHashTable<int; int>

[test(description = "the cuckoo hash function never returns 0, the empty-slot marker, for any of 65536 inputs")]
def test_cuckoo_hash_never_returns_the_empty_marker(t : T?) {
    var zeros = 0
    for (i in range(0, 65536)) {
        if (hash0(i) == 0ul) {
            zeros ++
        }
        if (hash_extra(i) == 0ul) {
            zeros ++
        }
    }
    t |> equal(zeros, 0, "0 marks an empty slot, so neither cuckoo hash may return it")
}

[test(description = "hash_extra rotates the hash by 32 bits instead of shifting, so a hash that fits in 32 bits cannot collapse to 0")]
def test_hash_extra_rotates_rather_than_shifts(t : T?) {
    for (i in range(0, 256)) {
        let h = hash(i)
        let rotated = (h >> 32ul) | (h << 32ul)
        t |> equal(hash_extra(i), rotated, "hash_extra keeps the low 32 bits, so a hash that fits in 32 cannot collapse to 0")
    }
}

[test(description = "a key inserted again after erase or clear starts from the default value")]
def test_inserted_again_starts_from_the_default(t : T?) {
    var flat <- FlatInts()
    var cuckoo <- CuckooInts()
    flat[1] = 100
    cuckoo[1] = 100
    t |> success(flat.erase(1) && cuckoo.erase(1))
    flat[1] ++
    cuckoo[1] ++
    t |> equal(flat[1], 1)
    t |> equal(cuckoo[1], 1)
    flat.clear()
    cuckoo.clear()
    flat[1] += 2
    cuckoo[1] += 2
    t |> equal(flat[1], 2)
    t |> equal(cuckoo[1], 2)
}

[test(description = "a lookup in a table with no slots or with every slot used ends")]
def test_lookup_in_an_empty_or_full_table(t : T?) {
    let empty_flat : FlatInts
    let empty_cuckoo : CuckooInts
    t |> success(!empty_flat.key_exists(3) && !empty_cuckoo.key_exists(3))
    let source <- [(k = 1, v = 10)]
    var flat <- FlatInts(source)
    unsafe(flat[2]) = 20
    t |> success(!flat.key_exists(3))
    t |> equal(flat.length(), 2)
    t |> success(flat.key_exists(1) && flat.key_exists(2))
}
