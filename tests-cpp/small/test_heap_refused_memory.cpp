#include <doctest/doctest.h>

#include "daScript/daScript.h"
#include "daScript/misc/memory_model.h"

#include <cstdint>
#include <cstring>

using namespace das;

#if !DAS_ASAN && !defined(DAGOR_TSAN_ENABLED)
namespace {
    const uint64_t REFUSED_BYTES = uint64_t(1) << 62;

    template <typename Tag, typename Tag::type member>
    struct ExposeMember {
        friend typename Tag::type memberOf ( Tag ) { return member; }
    };
    struct ObjectHeapModel {
        typedef MemoryModel PersistentHeapAllocator::* type;
        friend type memberOf ( ObjectHeapModel );
    };
    struct StringHeapModel {
        typedef MemoryModel PersistentStringAllocator::* type;
        friend type memberOf ( StringHeapModel );
    };
    template struct ExposeMember<ObjectHeapModel, &PersistentHeapAllocator::model>;
    template struct ExposeMember<StringHeapModel, &PersistentStringAllocator::model>;

    void checkMarkHandsTheRefusalOn ( AnyHeapAllocator & heap, MemoryModel & model ) {
        REQUIRE(heap.impl_allocate(32) != nullptr);
        Deck * deck = model.shoe.chunks[(32 >> 4) - 1];
        const uint64_t entries = deck->total;
        deck->total = REFUSED_BYTES;
        CHECK_FALSE(heap.mark());
        deck->total = entries;
        CHECK(heap.mark());
        heap.sweep();
        CHECK(heap.bytesAllocated() == 0);
    }
}

#if SIZE_MAX < UINT64_MAX
TEST_CASE("MemoryModel refuses a big block that does not fit size_t") {
    MemoryModel mm;
    CHECK(mm.allocate((uint64_t(1) << 32) + 1024) == nullptr);
    CHECK(mm.bytesAllocated() == 0);
    CHECK(mm.bigStuff.empty());
}

TEST_CASE("LinearChunkAllocator refuses a request that does not fit size_t") {
    LinearChunkAllocator heap;
    REQUIRE(heap.allocate(64) != nullptr);
    CHECK(heap.allocate((uint64_t(1) << 32) + 1024) == nullptr);
    CHECK(heap.bytesAllocated() == 64);
}
#endif

TEST_CASE("LinearChunkAllocator keeps the old block when a reallocation is refused") {
    LinearChunkAllocator heap;
    char * first = heap.allocate(64);
    REQUIRE(first != nullptr);
    memset(first, 7, 64);
    REQUIRE(heap.allocate(64) != nullptr);
    CHECK(heap.reallocate(first, 64, REFUSED_BYTES) == nullptr);
    CHECK(first[63] == 7);
    CHECK(heap.bytesAllocated() == 128);
}

TEST_CASE("a deck with a bitmap and no memory for its slots is not backed") {
    Deck deck(uint64_t(1) << 20, uint32_t(1) << 31, nullptr);
    CHECK(deck.data == nullptr);
    CHECK(deck.bits != nullptr);
    CHECK_FALSE(deck.isBacked());
}

TEST_CASE("MemoryModel hands out no small block when its first deck is refused") {
    MemoryModel mm;
    mm.setInitialSize(REFUSED_BYTES);
    CHECK(mm.allocate(32) == nullptr);
    CHECK(mm.bytesAllocated() == 0);
    CHECK(mm.totalAlignedMemoryAllocated() == 0);
    mm.setInitialSize(4096);
    CHECK(mm.allocate(32) != nullptr);
    CHECK(mm.bytesAllocated() == 32);
}

TEST_CASE("MemoryModel keeps the decks it has when a growth is refused") {
    MemoryModel mm;
    mm.setInitialSize(4096);
    mm.customGrow = []( uint64_t ) { return REFUSED_BYTES / 32; };
    uint64_t served = 0;
    while ( mm.allocate(32) ) ++served;
    CHECK(served == 4096 / 32);
    CHECK(mm.bytesAllocated() == 4096);
    CHECK(mm.shoe.totalChunks() == 1);
}

TEST_CASE("MemoryModel refuses a collection without a mark bitmap and runs the next one") {
    MemoryModel mm;
    mm.setInitialSize(4096);
    char * live = mm.allocate(32);
    char * dead = mm.allocate(32);
    REQUIRE(live != nullptr);
    REQUIRE(dead != nullptr);
    while ( mm.shoe.totalChunks() == 1 ) REQUIRE(mm.allocate(32) != nullptr);
    Deck * newest = mm.shoe.chunks[(32 >> 4) - 1];
    Deck * oldest = newest->next;
    const uint64_t entries = oldest->total;
    oldest->total = REFUSED_BYTES;
    CHECK_FALSE(mm.shoe.beforeGC());
    oldest->total = entries;
    CHECK(mm.isAllocatedPtr(live, 32));
    CHECK(mm.isAllocatedPtr(dead, 32));
    uint32_t * kept = newest->gc_bits;
    REQUIRE(kept != nullptr);
    REQUIRE(mm.shoe.beforeGC());
    CHECK(newest->gc_bits == kept);
    CHECK(mm.mark(live, 32));
    mm.sweep();
    CHECK(mm.isAllocatedPtr(live, 32));
    CHECK_FALSE(mm.isAllocatedPtr(dead, 32));
    CHECK(mm.bytesAllocated() == 32);
}

TEST_CASE("the persistent heaps hand a refused mark bitmap on to the collector") {
    PersistentHeapAllocator objects;
    PersistentStringAllocator strings;
    checkMarkHandsTheRefusalOn(objects, objects.*memberOf(ObjectHeapModel()));
    checkMarkHandsTheRefusalOn(strings, strings.*memberOf(StringHeapModel()));
}

TEST_CASE("MemoryModel serves a small block larger than its initial size") {
    MemoryModel mm;
    mm.setInitialSize(100);
    CHECK(mm.allocate(192) != nullptr);
    CHECK(mm.allocate(256) != nullptr);
    CHECK(mm.bytesAllocated() == 448);
}

#endif
