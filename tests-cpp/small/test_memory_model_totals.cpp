#include <doctest/doctest.h>

#include "daScript/misc/platform.h"
#include "daScript/misc/memory_model.h"

#include <cstdint>
#include <vector>

using namespace das;

namespace {
    uint64_t walkReserved ( const MemoryModel & mm ) {
        uint64_t mem = 0;
        for ( auto head : mm.shoe.chunks ) {
            for ( auto ch=head; ch; ch=ch->next ) mem += ch->totalBytes + ch->total/32*4;
        }
        for ( const auto & it : mm.bigStuff ) mem += it.second;
        return mem;
    }
    void checkReservedTotal ( uint64_t alignMask ) {
        CAPTURE(alignMask);
        MemoryModel mm;
        mm.alignMask = alignMask;
        mm.setInitialSize(4096);
        CHECK(mm.totalAlignedMemoryAllocated() == 0);

        std::vector<char *> small;
        for ( int i=0; i!=200; ++i ) small.push_back(mm.allocate(32));
        const uint64_t smallReserved = mm.totalAlignedMemoryAllocated();
        CHECK(smallReserved >= 200 * 32);
        CHECK(smallReserved == walkReserved(mm));

        char * resized = mm.allocate(1024);
        char * freed = mm.allocate(5008);
        char * kept = mm.allocate(2048);
        char * dead = mm.allocate(3008);
        CHECK(mm.totalAlignedMemoryAllocated() == smallReserved + 1024 + 5008 + 2048 + 3008);

        resized = mm.reallocate(resized, 1024, 4096);
        CHECK(mm.totalAlignedMemoryAllocated() == smallReserved + 4096 + 5008 + 2048 + 3008);
        resized = mm.reallocate(resized, 4096, 32);
        REQUIRE(resized != nullptr);
        CHECK(mm.totalAlignedMemoryAllocated() == walkReserved(mm));

        CHECK(mm.free(freed, 5008));
        CHECK(mm.totalAlignedMemoryAllocated() == walkReserved(mm));

        mm.shoe.beforeGC();
        REQUIRE(mm.mark(small.back(), 32));
        REQUIRE(mm.mark(kept, 2048));
        CHECK_FALSE(mm.mark(kept, 2048));
        mm.sweep();
        CHECK_FALSE(mm.isAllocatedPtr(dead, 3008));
        CHECK(mm.isAllocatedPtr(kept, 2048));
        CHECK(mm.bytesAllocated() == 32 + 2048);
        CHECK(mm.totalAlignedMemoryAllocated() == walkReserved(mm));

        mm.shrink();
        CHECK(mm.totalAlignedMemoryAllocated() == walkReserved(mm));
        CHECK(mm.free(kept, 2048));
        CHECK(mm.totalAlignedMemoryAllocated() == walkReserved(mm));
    }
}

// src/misc/ARCHITECTURE_HEAP.md#heap-totals
TEST_CASE("MemoryModel reserved total equals a walk over the decks and the big blocks") {
    checkReservedTotal(15);
    checkReservedTotal(3);
}

TEST_CASE("MemoryModel reset returns the used total to zero and keeps the decks reserved") {
    MemoryModel mm;
    REQUIRE(mm.allocate(32) != nullptr);
    REQUIRE(mm.allocate(1024) != nullptr);
    const uint64_t deckBytes = mm.shoe.totalBytesAllocated();
    mm.reset();
    CHECK(mm.bytesAllocated() == 0);
    CHECK(mm.totalAlignedMemoryAllocated() == deckBytes);
    REQUIRE(mm.allocate(1024) != nullptr);
    CHECK(mm.bytesAllocated() == 1024);
    CHECK(mm.totalAlignedMemoryAllocated() == deckBytes + 1024);
}

#if !DAS_ASAN && !defined(DAGOR_TSAN_ENABLED)
TEST_CASE("MemoryModel counts nothing for a big block the system refuses") {
    const uint64_t refused = uint64_t(SIZE_MAX) & ~uint64_t(0xffff);
    MemoryModel mm;
    char * kept = mm.allocate(1024);
    REQUIRE(kept != nullptr);
    CHECK(mm.allocate(refused) == nullptr);
    CHECK(mm.reallocate(kept, 1024, refused) == nullptr);
    CHECK(mm.bytesAllocated() == 1024);
    CHECK(mm.maxBytesAllocated() == 1024);
    CHECK(mm.totalAlignedMemoryAllocated() == 1024);
    CHECK(mm.bigStuff.size() == 1);
    CHECK(mm.isAllocatedPtr(kept, 1024));
}
#endif
