#include <doctest/doctest.h>
#include "daScript/daScript.h"

#include <map>
#include <new>
#include <random>
#include <set>
#include <stdexcept>
#include <string>

using namespace das;

namespace {

template <class V> V make_value ( unsigned x ) {
    if constexpr ( is_same<V, std::string>::value ) return "v" + std::to_string(x);
    else return V(x);
}

uint64_t make_u64 ( unsigned x ) { return uint64_t(x) * 0x9E3779B97F4A7C15ull; }
std::string make_str ( unsigned x ) { return "k" + std::to_string(x); }
void * make_ptr ( unsigned x ) { return (void *)(uintptr_t)((x + 1) * 16); }

struct alignas(64) Wide {
    uint64_t v = 0;
    bool operator == ( const Wide & o ) const { return v == o.v; }
};
struct WideHash {
    uint64_t operator () ( const Wide & w ) const { return make_u64(unsigned(w.v)); }
};
bool aligned_64 ( const void * p ) { return (uintptr_t(p) & 63) == 0; }

template <class M, class R>
void check_same_map ( const M & m, const R & expected ) {
    REQUIRE(m.size() == expected.size());
    size_t n = 0;
    for ( auto && kv : m ) {
        auto it = expected.find(kv.first);
        REQUIRE(it != expected.end());
        CHECK(it->second == kv.second);
        ++n;
    }
    CHECK(n == expected.size());
    for ( auto & kv : expected ) CHECK(m.count(kv.first) == 1);
}

template <class S, class R>
void check_same_set ( const S & s, const R & expected ) {
    REQUIRE(s.size() == expected.size());
    size_t n = 0;
    for ( auto & k : s ) {
        CHECK(expected.count(k) == 1);
        ++n;
    }
    CHECK(n == expected.size());
}

template <class K, class V, class MakeKey>
void fuzz_map ( MakeKey make_key, unsigned seed ) {
    std::mt19937 rng(seed);
    daslang_hash_map<K, V> m;
    std::map<K, V> expected;
    for ( int step = 0; step != 20000; ++step ) {
        K k = make_key(rng() % 300);
        switch ( rng() % 8 ) {
            case 0: case 1: { V v = make_value<V>(rng() % 7); m[k] = v; expected[k] = v; break; }
            case 2: CHECK(m[k] == expected[k]); break;
            case 3: CHECK(m.erase(k) == expected.erase(k)); break;
            case 4: CHECK(m.insert({k, make_value<V>(1)}).second == expected.insert({k, make_value<V>(1)}).second); break;
            case 5: { auto c = m; check_same_map(c, expected); m = c; break; }
            case 6: if ( rng() % 50 == 0 ) { m.clear(); expected.clear(); } break;
            case 7: CHECK(m.count(k) == expected.count(k)); break;
        }
        if ( step % 997 == 0 ) check_same_map(m, expected);
    }
    check_same_map(m, expected);
    daslang_insert_only_hash_map<K, V> insert_only;
    std::map<K, V> insert_only_expected;
    for ( int step = 0; step != 5000; ++step ) {
        K k = make_key(rng() % 3000);
        if ( rng() % 2 ) { V v = make_value<V>(rng() % 7); insert_only[k] = v; insert_only_expected[k] = v; }
        else CHECK(insert_only[k] == insert_only_expected[k]);
    }
    check_same_map(insert_only, insert_only_expected);
    auto copy = insert_only;
    check_same_map(copy, insert_only_expected);
}

template <class K, class MakeKey>
void fuzz_set ( MakeKey make_key, unsigned seed ) {
    std::mt19937 rng(seed);
    daslang_hash_set<K> s;
    std::set<K> expected;
    for ( int step = 0; step != 20000; ++step ) {
        K k = make_key(rng() % 300);
        switch ( rng() % 5 ) {
            case 0: case 1: CHECK(s.insert(k).second == expected.insert(k).second); break;
            case 2: CHECK(s.erase(k) == expected.erase(k)); break;
            case 3: { auto c = s; check_same_set(c, expected); s = das::move(c); break; }
            case 4: CHECK(s.count(k) == expected.count(k)); break;
        }
    }
    check_same_set(s, expected);
    daslang_insert_only_hash_set<K> insert_only;
    std::set<K> insert_only_expected;
    for ( int step = 0; step != 5000; ++step ) {
        K k = make_key(rng() % 3000);
        insert_only.insert(k);
        insert_only_expected.insert(k);
    }
    check_same_set(insert_only, insert_only_expected);
    auto copy = insert_only;
    check_same_set(copy, insert_only_expected);
}

}

TEST_CASE("das_hash_map: an empty map or set is one pointer") {
    CHECK(sizeof(daslang_hash_set<void *>) == sizeof(void *));
    CHECK(sizeof(daslang_hash_map<void *, void *>) == sizeof(void *));
    CHECK(sizeof(daslang_insert_only_hash_set<void *>) == sizeof(void *));
    CHECK(sizeof(daslang_insert_only_hash_map<void *, void *>) == sizeof(void *));
}

TEST_CASE("das_hash_map: maps match std::map under random insert, erase, copy and clear") {
    fuzz_map<uint64_t, int>(make_u64, 1);
    fuzz_map<uint64_t, bool>(make_u64, 2);
    fuzz_map<std::string, std::string>(make_str, 3);
    fuzz_map<void *, int>(make_ptr, 4);
    fuzz_map<std::string, int>(make_str, 5);
}

TEST_CASE("das_hash_map: sets match std::set under random insert, erase and copy") {
    fuzz_set<uint64_t>(make_u64, 6);
    fuzz_set<std::string>(make_str, 7);
    fuzz_set<void *>(make_ptr, 8);
}

TEST_CASE("das_hash_map: a new key reads a zero value in a reused or regrown slot") {
    daslang_hash_map<uint64_t, uint64_t> m;
    for ( uint64_t k = 1; k != 64; ++k ) m[k] = ~uint64_t(0);
    for ( uint64_t k = 1; k != 64; ++k ) m.erase(k);
    for ( uint64_t k = 1; k != 64; ++k ) CHECK(m[k] == 0);
    for ( uint64_t k = 64; k != 4096; ++k ) CHECK(m[k] == 0);
    daslang_hash_map<uint64_t, bool> b;
    b[7] = true;
    b.erase(7);
    CHECK(b[7] == false);
    auto copy = m;
    for ( uint64_t k = 1; k != 4096; ++k ) CHECK(copy.count(k) == 1);
}

TEST_CASE("das_hash_map: keys and values aligned past operator new's default stay aligned") {
    daslang_hash_map<Wide, Wide, WideHash> m;
    daslang_hash_set<Wide, WideHash> s;
    for ( uint64_t k = 1; k != 1000; ++k ) {
        m[Wide{k}] = Wide{k * 3};
        s.insert(Wide{k});
    }
    for ( uint64_t k = 1; k < 1000; k += 2 ) {
        m.erase(Wide{k});
        s.erase(Wide{k});
    }
    CHECK(m.size() == 499);
    CHECK(s.size() == 499);
    for ( auto && kv : m ) {
        CHECK(aligned_64(&kv.first));
        CHECK(aligned_64(&kv.second));
        CHECK(kv.second.v == kv.first.v * 3);
    }
    for ( auto & k : s ) CHECK(aligned_64(&k));
    for ( uint64_t k = 2; k < 1000; k += 2 ) {
        CHECK(m.count(Wide{k}) == 1);
        CHECK(s.count(Wide{k}) == 1);
    }
}

TEST_CASE("das_hash_map: inserting into a moved-from or cleared container leaves new ones empty") {
    daslang_hash_map<uint64_t, uint64_t> a;
    a[1] = 1;
    auto b = das::move(a);
    a[2] = 2;
    b.clear();
    b[3] = 3;
    daslang_insert_only_hash_set<uint64_t> s;
    s.insert(4);
    auto s2 = das::move(s);
    s.insert(5);
    daslang_hash_map<uint64_t, uint64_t> fresh;
    CHECK(fresh.size() == 0);
    CHECK(fresh.bucket_count() == 0);
    CHECK(fresh.count(2) == 0);
    CHECK(fresh.count(3) == 0);
    daslang_insert_only_hash_set<uint64_t> fresh_set;
    CHECK(fresh_set.count(5) == 0);
    CHECK(a.count(2) == 1);
    CHECK(b.count(3) == 1);
    CHECK(s.count(5) == 1);
    CHECK(s2.count(4) == 1);
}

TEST_CASE("das_hash_map: move, clear, reserve, erase by iterator and list construction") {
    daslang_hash_map<std::string, int> m = { {"a", 1}, {"b", 2}, {"c", 3} };
    CHECK(m.size() == 3);
    auto moved = das::move(m);
    CHECK(m.size() == 0);
    CHECK(m.count("a") == 0);
    m["z"] = 26;
    CHECK(moved.size() == 3);
    CHECK(moved["b"] == 2);
    moved.erase(moved.find("b"));
    CHECK(moved.size() == 2);
    CHECK(moved.count("b") == 0);
    moved.reserve(1000);
    CHECK(moved.bucket_count() >= 2000);
    CHECK(moved["a"] == 1);
    CHECK(moved["c"] == 3);
    moved.clear();
    CHECK(moved.size() == 0);
    CHECK(moved.bucket_count() == 0);
    moved["a"] = 5;
    CHECK(moved["a"] == 5);

    daslang_hash_set<std::string> s = { "x", "y" };
    s.erase(s.find("x"));
    CHECK(s.size() == 1);
    CHECK(s.count("y") == 1);
    s.reserve(100);
    CHECK(s.count("y") == 1);
    s.clear();
    CHECK(s.size() == 0);
    s.insert("w");
    CHECK(s.count("w") == 1);

    daslang_insert_only_hash_map<uint64_t, uint64_t> iom = { {1, 10}, {2, 20} };
    iom.reserve(100);
    CHECK(iom[2] == 20);
    iom.clear();
    CHECK(iom.size() == 0);
    CHECK(iom[1] == 0);

    daslang_insert_only_hash_set<uint64_t> ios = { 1, 2, 3 };
    auto ios_moved = das::move(ios);
    CHECK(ios.size() == 0);
    CHECK(ios_moved.size() == 3);
    ios_moved.clear();
    CHECK(ios_moved.count(1) == 0);
    ios_moved.insert(4);
    CHECK(ios_moved.size() == 1);
}

namespace {

template <class C>
void check_refuses_unrepresentable ( C & c, size_t n ) {
    CHECK_THROWS_AS(c.reserve(n), std::bad_alloc);
    CHECK(c.size() == 0);
    CHECK(c.bucket_count() == 0);
}

template <class C>
void check_refuses_unrepresentable_sizes () {
    const size_t wraps = size_t(1) << (sizeof(size_t) * 8 - 5);
    C c;
    check_refuses_unrepresentable(c, wraps);
    check_refuses_unrepresentable(c, wraps * 8);
    check_refuses_unrepresentable(c, SIZE_MAX);
}

}

TEST_CASE("das_hash_map: a capacity whose block does not fit in size_t is refused before allocating") {
    check_refuses_unrepresentable_sizes<daslang_hash_map<uint32_t, uint32_t>>();
    check_refuses_unrepresentable_sizes<daslang_insert_only_hash_map<uint32_t, uint32_t>>();
    check_refuses_unrepresentable_sizes<daslang_hash_set<uint64_t>>();
    check_refuses_unrepresentable_sizes<daslang_insert_only_hash_set<uint64_t>>();
    daslang_hash_map<uint32_t, uint32_t> m;
    check_refuses_unrepresentable(m, SIZE_MAX);
    m[7] = 42;
    CHECK(m[7] == 42);
}

#ifndef DOCTEST_CONFIG_NO_EXCEPTIONS
namespace {

struct Fragile {
    static inline int live = 0;
    static inline int budget = -1;
    static void spend () {
        if ( budget == 0 ) throw std::runtime_error("out of budget");
        if ( budget > 0 ) --budget;
    }
    uint64_t v = 0;
    Fragile () { spend(); ++live; }
    explicit Fragile ( uint64_t x ) : v(x) { ++live; }
    Fragile ( const Fragile & o ) : v(o.v) { spend(); ++live; }
    Fragile & operator = ( const Fragile & o ) { spend(); v = o.v; return *this; }
    ~Fragile () { --live; }
    bool operator == ( const Fragile & o ) const { return v == o.v; }
};
struct FragileHash {
    uint64_t operator () ( const Fragile & f ) const { return make_u64(unsigned(f.v)); }
};

template <class F>
void check_no_leak_at_every_throw ( F && f ) {
    int throws = 0;
    for ( int budget = 0; ; ++budget ) {
        const int live_before = Fragile::live;
        Fragile::budget = budget;
        bool threw = false;
        try {
            f();
        } catch ( const std::runtime_error & ) {
            threw = true;
        }
        Fragile::budget = -1;
        CHECK(Fragile::live == live_before);
        if ( !threw ) break;
        ++throws;
    }
    CHECK(throws > 0);
}

}

TEST_CASE("das_hash_map: a throw while building or copying a block leaves no element alive") {
    using Map = daslang_hash_map<Fragile, Fragile, FragileHash>;
    using Set = daslang_hash_set<Fragile, FragileHash>;
    check_no_leak_at_every_throw([] { Map m; m.reserve(10); });
    check_no_leak_at_every_throw([] { Set s; s.reserve(10); });
    Map m;
    Set s;
    for ( uint64_t k = 0; k != 6; ++k ) {
        m.insert({ Fragile(k), Fragile(k * 10) });
        s.insert(Fragile(k));
    }
    check_no_leak_at_every_throw([&] { Map copy(m); CHECK(copy.size() == m.size()); });
    check_no_leak_at_every_throw([&] { Set copy(s); CHECK(copy.size() == s.size()); });
    check_no_leak_at_every_throw([&] { Map copy; copy = m; });
    CHECK(m.size() == 6);
    CHECK(m[Fragile(3)].v == 30);
}
#endif

namespace {

struct SeededHash {
    static inline uint64_t next_seed = 1;
    uint64_t seed = next_seed++;
    uint64_t operator () ( uint64_t k ) const { return make_u64(unsigned(k)) ^ (seed << 32); }
};

template <class C, class Add>
void check_finds_with_own_hasher ( Add && add ) {
    C c;
    for ( uint64_t k = 0; k != 100; ++k ) add(c, k);
    C copy(c);
    C moved(das::move(copy));
    for ( uint64_t k = 0; k != 100; ++k ) {
        CHECK(c.count(k) == 1);
        CHECK(moved.count(k) == 1);
    }
    CHECK(c.count(100) == 0);
}

}

TEST_CASE("das_hash_map: a container hashes with its own hasher object, kept on copy and move") {
    auto add_kv = [] ( auto & m, uint64_t k ) { m[k] = k + 1; };
    auto add_k = [] ( auto & s, uint64_t k ) { s.insert(k); };
    check_finds_with_own_hasher<daslang_hash_map<uint64_t, uint64_t, SeededHash>>(add_kv);
    check_finds_with_own_hasher<daslang_insert_only_hash_map<uint64_t, uint64_t, SeededHash>>(add_kv);
    check_finds_with_own_hasher<daslang_hash_set<uint64_t, SeededHash>>(add_k);
    check_finds_with_own_hasher<daslang_insert_only_hash_set<uint64_t, SeededHash>>(add_k);
    daslang_hash_map<uint64_t, uint64_t, SeededHash> m;
    m[7] = 42;
    CHECK(m.count(7) == 1);
    CHECK(m[7] == 42);
}
