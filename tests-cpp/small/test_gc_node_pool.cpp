#include <doctest/doctest.h>
#include "daScript/daScript.h"

#include <mutex>
#include <random>
#include <thread>
#include <algorithm>

using namespace das;

namespace {

struct PoolProbe : gc_node {
    virtual size_t payloadSize () const = 0;
    virtual uint8_t * payload () = 0;
    void fill ( uint32_t seed ) {
        auto p = payload();
        for ( size_t i = 0, n = payloadSize(); i != n; ++i ) p[i] = uint8_t(seed + i * 31);
    }
    bool check ( uint32_t seed ) {
        auto p = payload();
        for ( size_t i = 0, n = payloadSize(); i != n; ++i ) if ( p[i] != uint8_t(seed + i * 31) ) return false;
        return true;
    }
    uint32_t seed = 0;
};

template <size_t N>
struct Blob final : PoolProbe {
    size_t payloadSize () const override { return N; }
    uint8_t * payload () override { return data; }
    uint8_t data[N];
};

template <size_t N>
struct alignas(16) Blob16 final : PoolProbe {
    size_t payloadSize () const override { return N; }
    uint8_t * payload () override { return data; }
    uint8_t data[N];
};

struct Maker {
    PoolProbe * (*make)();
    size_t size;
    size_t align;
};

template <typename T>
Maker makerOf () {
    return { []() -> PoolProbe * { return new T(); }, sizeof(T), alignof(T) };
}

template <size_t... I>
vector<Maker> makersFor ( std::index_sequence<I...> ) {
    return { makerOf<Blob<I * 8 + 1>>()..., makerOf<Blob16<I * 8 + 1>>()... };
}

const vector<Maker> & allMakers () {
    static vector<Maker> makers = makersFor(std::make_index_sequence<90>());
    return makers;
}

PoolProbe * makeChecked ( const Maker & m, uint32_t seed ) {
    PoolProbe * n = m.make();
    REQUIRE((uintptr_t(n) % m.align) == 0);
    n->seed = seed;
    n->fill(seed);
    return n;
}

}

TEST_CASE("gc_node pool: every size gets an aligned slot, including sizes past the pool") {
    vector<PoolProbe *> live;
    uint32_t seed = 1;
    size_t maxSize = 0;
    for ( auto & m : allMakers() ) {
        maxSize = das::max(maxSize, m.size);
        for ( int k = 0; k != 64; ++k ) live.push_back(makeChecked(m, seed++));
    }
    CHECK(maxSize > 640);
    for ( auto n : live ) {
        CHECK(n->check(n->seed));
        delete n;
    }
}

TEST_CASE("gc_node pool: random allocate and free keeps every live node intact") {
    std::mt19937 rng(20261209);
    auto & makers = allMakers();
    vector<PoolProbe *> live;
    uint32_t seed = 1;
    int64_t corrupt = 0;
    for ( int op = 0; op != 400000; ++op ) {
        bool doFree = !live.empty() && (rng() % 100) < (live.size() > 20000 ? 70u : 45u);
        if ( doFree ) {
            size_t i = rng() % live.size();
            PoolProbe * n = live[i];
            if ( !n->check(n->seed) ) corrupt++;
            live[i] = live.back();
            live.pop_back();
            delete n;
        } else {
            live.push_back(makeChecked(makers[rng() % makers.size()], seed++));
        }
    }
    for ( auto n : live ) {
        if ( !n->check(n->seed) ) corrupt++;
        delete n;
    }
    CHECK(corrupt == 0);
}

TEST_CASE("gc_node pool: a node freed on another thread goes back intact") {
    auto & makers = allMakers();
    std::mutex lock;
    vector<PoolProbe *> handoff;
    std::atomic<int64_t> corrupt { 0 };
    std::atomic<int> producersLeft { 4 };
    vector<std::thread> threads;
    for ( int t = 0; t != 4; ++t ) {
        threads.emplace_back([&, t]() {
            std::mt19937 rng(uint32_t(1000 + t));
            vector<PoolProbe *> mine;
            for ( int op = 0; op != 60000; ++op ) {
                auto & m = makers[rng() % makers.size()];
                PoolProbe * n = m.make();
                n->gc_unlink();
                n->seed = uint32_t(t * 1000000 + op);
                n->fill(n->seed);
                if ( rng() % 2 ) {
                    std::lock_guard<std::mutex> guard(lock);
                    handoff.push_back(n);
                } else {
                    mine.push_back(n);
                }
                if ( mine.size() > 500 ) {
                    for ( auto x : mine ) { if ( !x->check(x->seed) ) corrupt++; delete x; }
                    mine.clear();
                }
                if ( rng() % 4 == 0 ) {
                    PoolProbe * other = nullptr;
                    {
                        std::lock_guard<std::mutex> guard(lock);
                        if ( !handoff.empty() ) { other = handoff.back(); handoff.pop_back(); }
                    }
                    if ( other ) { if ( !other->check(other->seed) ) corrupt++; delete other; }
                }
            }
            for ( auto x : mine ) { if ( !x->check(x->seed) ) corrupt++; delete x; }
            producersLeft--;
        });
    }
    for ( auto & th : threads ) th.join();
    CHECK(producersLeft == 0);
    for ( auto n : handoff ) { if ( !n->check(n->seed) ) corrupt++; delete n; }
    CHECK(corrupt == 0);
}

#if !DAS_GC_DEBUG && !defined(__EMSCRIPTEN__) && (defined(_WIN32) || defined(__linux__) || defined(__APPLE__))
TEST_CASE("gc_node pool: memory freed by one size is reused by another size") {
    const int count = 40000;
    vector<PoolProbe *> wave;
    vector<uintptr_t> freed;
    for ( int i = 0; i != count; ++i ) {
        PoolProbe * n = new Blob<200>();
        n->gc_unlink();
        freed.push_back(uintptr_t(n));
        wave.push_back(n);
    }
    for ( auto n : wave ) delete n;
    wave.clear();
    std::sort(freed.begin(), freed.end());
    const uintptr_t span = sizeof(Blob<200>);
    int reused = 0;
    for ( int i = 0; i != count; ++i ) {
        PoolProbe * n = new Blob<104>();
        n->gc_unlink();
        auto it = std::upper_bound(freed.begin(), freed.end(), uintptr_t(n));
        if ( it != freed.begin() && uintptr_t(n) < *(it - 1) + span ) reused++;
        wave.push_back(n);
    }
    for ( auto n : wave ) delete n;
    CHECK(reused > count / 2);
}
#endif
